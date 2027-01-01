// Tiered background source coordinator ("Hybrid mode"): keeps Built-in Tier 0 startup instant
// while querying Stremio stream addons, JS plugins, CloudStream extensions, Knaben/Torrents, and
// Usenet asynchronously into the in-player Sources menu with ServerHealth cooldowns, a TTL cache,
// StreamMatch wrong-movie/episode guards, and clean cancellation.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../app_settings.dart';
import 'addons.dart';
import 'cloudstream/cs_host.dart' show CsHost;
import 'debrid/debrid.dart';
import 'server_health.dart';
import 'stream_match.dart';

/// 3-way playback source strategy stored in [AppSettings.sourceMode], keeping legacy
/// [AppSettings.streamingMode] synchronized for older synced devices and background helpers.
enum SourceMode {
  builtIn,
  hybrid,
  picker;

  static SourceMode fromRaw(String raw, {required bool legacyStreamingMode}) {
    return switch (raw.trim().toLowerCase()) {
      'builtin' || 'built-in' => SourceMode.builtIn,
      'hybrid' => SourceMode.hybrid,
      'picker' => SourceMode.picker,
      _ => legacyStreamingMode ? SourceMode.hybrid : SourceMode.picker,
    };
  }

  String get raw => name;
}

SourceMode get effectiveSourceMode => SourceMode.fromRaw(
      AppSettings.sourceMode.value,
      legacyStreamingMode: AppSettings.streamingMode.value,
    );

void setSourceMode(SourceMode mode) {
  AppSettings.sourceMode.set(mode.raw);
  // Keep legacy boolean aligned so older devices and episode_batch respect Picker vs auto-start.
  AppSettings.streamingMode.set(mode != SourceMode.picker);
}

@immutable
class HybridState {
  const HybridState({
    this.items = const [],
    this.pending = const {},
    this.errors = const {},
    this.rejected = 0,
    this.done = false,
    this.fromCache = false,
  });

  final List<AddonPick> items;
  final Set<String> pending;
  final Map<String, String> errors;
  final int rejected;
  final bool done;
  final bool fromCache;

  bool get loading => !done && pending.isNotEmpty;
}

typedef HybridStreamFetcher = Future<({List<AddonStream> streams, int torrents})?> Function(
  Addon addon,
  AddonTarget target, {
  void Function(List<AddonStream> soFar)? onSome,
  bool crossPlugins,
  Future<void>? stop,
  Duration timeout,
});

class _CacheEntry {
  _CacheEntry({required this.items, required this.at});
  final List<AddonPick> items;
  final DateTime at;
}

class HybridSourcesCoordinator {
  HybridSourcesCoordinator({
    required this.target,
    required this.wantedTitles,
    required this.isMovie,
    this.wantedYear,
    this.wantedSeason,
    this.wantedEpisode,
    this.maxConcurrent = 4,
    this.maxHeavy = 2,
    this.stremioTimeout = const Duration(seconds: 8),
    this.heavyTimeout = const Duration(seconds: 10),
    this.cloudStreamTimeout = const Duration(seconds: 30),
    this.fetcher = _defaultFetcher,
    this.health,
    this.cloudStreamReady,
    this.usenetReady,
    this.torrentsReady,
    this.addonsOverride,
    this.includeStremio,
    this.includePlugins,
    this.includeCloudStream,
    this.includeTorrents,
    this.includeUsenet,
    this.bypassFilter = false,
  });

  final AddonTarget target;
  final List<String> wantedTitles;
  final bool isMovie;
  final int? wantedYear;
  final int? wantedSeason;
  final int? wantedEpisode;
  final int maxConcurrent;
  final int maxHeavy;
  final Duration stremioTimeout;
  final Duration heavyTimeout;
  final Duration cloudStreamTimeout;
  final HybridStreamFetcher fetcher;
  final ServerHealth? health;
  final bool? cloudStreamReady;
  final bool? usenetReady;
  final bool? torrentsReady;
  final List<Addon>? addonsOverride;
  final bool? includeStremio;
  final bool? includePlugins;
  final bool? includeCloudStream;
  final bool? includeTorrents;
  final bool? includeUsenet;
  final bool bypassFilter;

  final state = ValueNotifier<HybridState>(const HybridState());
  final _stop = Completer<void>();
  bool _started = false;
  bool _disposed = false;

  static final _cache = <String, _CacheEntry>{};
  static const _maxCacheEntries = 40;
  static const _hitTtl = Duration(minutes: 10);
  static const _emptyTtl = Duration(seconds: 90);

  @visibleForTesting
  static void clearCache() => _cache.clear();

  static Future<({List<AddonStream> streams, int torrents})?> _defaultFetcher(
    Addon addon,
    AddonTarget target, {
    void Function(List<AddonStream> soFar)? onSome,
    bool crossPlugins = false,
    Future<void>? stop,
    Duration timeout = const Duration(seconds: 8),
  }) =>
      Addons.streams(
        addon,
        target,
        onSome: onSome,
        crossPlugins: crossPlugins,
        stop: stop,
        timeout: timeout,
      );

  ServerHealth get _health => health ?? ServerHealth.instance;

  static String _providerKey(Addon a) {
    if (a.cloudstream) return 'cs:${a.manifestUrl}';
    if (a.plugins) return 'plugin:${a.manifestUrl}';
    if (a.manifestUrl == Addon.usenet.manifestUrl) return 'builtin:usenet';
    if (a.builtIn) return 'builtin:${a.id}';
    final u = Uri.tryParse(a.base);
    return (u != null && u.host.isNotEmpty) ? u.host : a.manifestUrl;
  }

  static bool _isHeavy(Addon a) => a.cloudstream || a.plugins || a.builtIn;

  static bool _isTorrentAddon(Addon a) => a.builtIn && a.manifestUrl != Addon.usenet.manifestUrl;

  bool _allowAddon(Addon a) {
    if (a.cloudstream) {
      final on = includeCloudStream ?? AppSettings.hybridIncludeCloudStream.value;
      final ready = cloudStreamReady ?? CsHost.ready;
      return on && ready && a.picked.isNotEmpty;
    }
    if (a.plugins) {
      return includePlugins ?? AppSettings.hybridIncludePlugins.value;
    }
    if (a.manifestUrl == Addon.usenet.manifestUrl) {
      final on = includeUsenet ?? AppSettings.hybridIncludeUsenet.value;
      final ready = usenetReady ?? (Addons.usenetReady && Addons.usenetOn);
      return on && ready;
    }
    if (_isTorrentAddon(a)) {
      final on = includeTorrents ?? AppSettings.hybridIncludeTorrents.value;
      final ready = torrentsReady ?? (!AppSettings.disableTorrentDebrid.value && (Debrid.active || AppSettings.p2pStreaming.value));
      return on && ready;
    }
    return includeStremio ?? AppSettings.hybridIncludeStremio.value;
  }

  List<Addon> _selectAddons({required bool bypassCooldown}) {
    final owner = addonsOverride == null ? Addons.owningPluginAddon(target) : null;
    final pool = owner != null ? <Addon>[owner] : (addonsOverride ?? Addons.streamAddons);
    final allowed = <Addon>[];
    for (final a in pool) {
      if (!a.enabled) continue;
      if (owner == null && !_allowAddon(a)) continue;
      if (!bypassCooldown && _health.isCoolingDown(_providerKey(a))) continue;
      allowed.add(a);
    }
    return _health.rank(allowed, _providerKey);
  }

  String _cacheKey(List<Addon> addons) {
    final ids = addons.map((a) => '${a.id}:${a.picked.length}').join(',');
    return '${target.type}|${target.imdb ?? ''}|${target.tmdb ?? ''}|${target.season ?? ''}|${target.episode ?? ''}|$ids';
  }

  static String _dedupKey(AddonStream s) {
    if (s.url.isNotEmpty) return 'u:${s.url.trim()}';
    if (s.infoHash != null && s.infoHash!.isNotEmpty) return 'h:${s.infoHash!.toLowerCase()}:${s.fileIdx ?? ''}';
    if (s.nzbUrl != null && s.nzbUrl!.isNotEmpty) return 'n:${s.nzbUrl!.trim()}';
    return 'p:${s.addon.id}:${s.name}:${s.text}:${s.filename ?? ''}';
  }

  bool _isAllowedStream(AddonStream s) {
    if (ReportedBadStreams.isBad(s)) return false;
    if (s.torrent) {
      final tReady = torrentsReady ?? (!AppSettings.disableTorrentDebrid.value && (Debrid.active || AppSettings.p2pStreaming.value));
      if (!tReady) return false;
      final tOn = includeTorrents ?? AppSettings.hybridIncludeTorrents.value;
      if (!tOn) return false;
    }
    if (s.usenet) {
      final uReady = usenetReady ?? Addons.usenetReady;
      final uOn = includeUsenet ?? AppSettings.hybridIncludeUsenet.value;
      if (!uReady || !uOn) return false;
    }
    return true;
  }

  ({List<AddonPick> picks, int rejected}) _mergeAndRank(Iterable<AddonStream> all) {
    final seen = <String>{};
    final scored = <(AddonPick pick, int score)>[];
    var rejected = 0;
    for (final s in all) {
      if (!_isAllowedStream(s)) continue;
      final dk = _dedupKey(s);
      if (!seen.add(dk)) continue;
      if (!bypassFilter) {
        final text = [s.filename ?? '', s.text, s.description, s.name].where((x) => x.trim().isNotEmpty).join(' ');
        final trustedId = !s.addon.plugins && !s.addon.cloudstream && !s.addon.builtIn;
        final verdict = StreamMatch.evaluateCandidate(
          candidateText: text,
          wantedTitles: wantedTitles,
          isMovie: isMovie,
          wantedYear: wantedYear,
          wantedSeason: wantedSeason,
          wantedEpisode: wantedEpisode,
          trustedIdMatch: trustedId,
        );
        if (verdict.rejected) {
          rejected++;
          continue;
        }
        scored.add((AddonPick(s, target), verdict.scoreDelta));
      } else {
        scored.add((AddonPick(s, target), 0));
      }
    }
    // Preserve Addons.byBest tie-breaking while boosting exact identity matches first.
    final order = {for (final (i, e) in scored.indexed) e.$1: i};
    scored.sort((a, b) {
      final cmp = Addons.byBest(a.$1.stream, b.$1.stream);
      if (cmp != 0) return cmp;
      if (a.$2 != b.$2) return b.$2.compareTo(a.$2);
      return order[a.$1]!.compareTo(order[b.$1]!);
    });
    return (picks: [for (final e in scored) e.$1], rejected: rejected);
  }

  Future<List<AddonPick>> start({bool bypassCache = false, bool bypassCooldown = false}) async {
    if (_disposed) return const [];
    if (_started && !bypassCache && !bypassCooldown) return state.value.items;
    _started = true;

    final owner = addonsOverride == null ? Addons.owningPluginAddon(target) : null;
    final addons = _selectAddons(bypassCooldown: bypassCooldown);
    if (addons.isEmpty) {
      state.value = const HybridState(done: true);
      return const [];
    }

    final cKey = _cacheKey(addons);
    if (!bypassCache && _cache.containsKey(cKey)) {
      final entry = _cache[cKey]!;
      final ttl = entry.items.isEmpty ? _emptyTtl : _hitTtl;
      if (DateTime.now().difference(entry.at) <= ttl) {
        final filtered = [for (final p in entry.items) if (!ReportedBadStreams.isBad(p.stream)) p];
        state.value = HybridState(items: filtered, done: true, fromCache: true);
        return filtered;
      }
    }

    final pending = {for (final a in addons) a.name};
    final errors = <String, String>{};
    final byAddon = <String, List<AddonStream>>{};
    state.value = HybridState(pending: {...pending});

    var running = 0;
    var runningHeavy = 0;
    final queue = <Addon>[...addons];
    final doneCompleter = Completer<void>();

    void publish({bool done = false}) {
      if (_disposed || _stop.isCompleted) return;
      final merged = _mergeAndRank([for (final l in byAddon.values) ...l]);
      state.value = HybridState(
        items: merged.picks,
        pending: {...pending},
        errors: {...errors},
        rejected: merged.rejected,
        done: done,
      );
      if (done) {
        _cache.remove(cKey);
        _cache[cKey] = _CacheEntry(items: merged.picks, at: DateTime.now());
        while (_cache.length > _maxCacheEntries) {
          _cache.remove(_cache.keys.first);
        }
        if (!doneCompleter.isCompleted) doneCompleter.complete();
      }
    }

    void pump() {
      if (_disposed || _stop.isCompleted) {
        if (!doneCompleter.isCompleted) doneCompleter.complete();
        return;
      }
      if (queue.isEmpty && running == 0) {
        publish(done: true);
        return;
      }
      while (running < maxConcurrent && queue.isNotEmpty) {
        final idx = queue.indexWhere((a) => !_isHeavy(a) || runningHeavy < maxHeavy);
        if (idx < 0) break;
        final a = queue.removeAt(idx);
        final heavy = _isHeavy(a);
        running++;
        if (heavy) runningHeavy++;
        final limit = a.cloudstream ? cloudStreamTimeout : (heavy ? heavyTimeout : stremioTimeout);
        final sw = Stopwatch()..start();
        unawaited(() async {
          try {
            final res = await fetcher(
              a,
              target,
              crossPlugins: owner == null,
              stop: _stop.future,
              timeout: limit,
              onSome: (soFar) {
                if (_disposed || _stop.isCompleted) return;
                byAddon[a.manifestUrl] = soFar;
                publish();
              },
            ).timeout(limit + const Duration(seconds: 2));
            sw.stop();
            if (!_disposed && !_stop.isCompleted) {
              byAddon[a.manifestUrl] = res?.streams ?? const [];
              _health.recordSuccess(_providerKey(a), latencyMs: sw.elapsedMilliseconds);
            }
          } catch (e) {
            sw.stop();
            if (!_disposed && !_stop.isCompleted) {
              _health.recordFailure(_providerKey(a));
              errors[a.name] = '$e'.split('\n').first;
            }
          } finally {
            running--;
            if (heavy) runningHeavy--;
            pending.remove(a.name);
            if (!_disposed && !_stop.isCompleted) {
              publish(done: queue.isEmpty && running == 0);
              pump();
            } else if (!doneCompleter.isCompleted) {
              doneCompleter.complete();
            }
          }
        }());
      }
    }

    pump();
    await doneCompleter.future;
    return state.value.items;
  }

  /// Stops in-flight searches immediately; further callbacks become no-ops.
  void cancel() {
    if (_disposed) return;
    _disposed = true;
    if (!_stop.isCompleted) _stop.complete();
  }
}
