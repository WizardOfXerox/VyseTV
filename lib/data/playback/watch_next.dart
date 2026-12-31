// VyseTV: Android TV Watch Next (Continue Watching) integration.
//
// Publishes in-progress movies, shows, anime, addon titles, and downloaded local videos (plus
// resolved "Up next" episodes for finished shows) to Android TV's Watch Next content provider
// via `vyse/watch_next` (WatchNextManager.kt).
//
// On non-Android platforms and Android phones/tablets without TvProvider, this safely no-ops.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/platform/tizen_tv.dart';
import '../../screens/home/up_next.dart';
import '../../screens/player/player_page.dart' show PlayerEpisode;
import '../app_settings.dart';
import '../catalog/tmdb.dart' show Media, episodeLabel;
import '../downloads/downloads.dart' show DownloadItem, DownloadKind, DownloadState;
import 'watch_progress.dart';

/// Parsed target of a `vysetv://play?...` deep link from an Android TV Watch Next card.
class WatchNextTarget {
  const WatchNextTarget({this.key, this.season, this.episode, this.downloadId});

  /// Stable catalogue identity (`Media.key`, e.g. `movie/550`, `tv/1399`, `anime/21`, `meta/tt0944947`).
  final String? key;
  final int? season;
  final int? episode;

  /// Downloaded local video ID (`DownloadItem.id`).
  final String? downloadId;

  bool get isDownload => downloadId != null && downloadId!.isNotEmpty;
}

class _Published {
  const _Published({
    required this.signature,
    required this.positionMs,
    required this.sentAt,
  });

  final String signature;
  final int positionMs;
  final DateTime sentAt;
}

abstract final class WatchNext {
  static const _channel = MethodChannel('vyse/watch_next');

  /// Minimum playback position or fraction before a started title is published to Watch Next.
  static const minPosition = Duration(seconds: 30);
  static const minFraction = 0.02;

  /// Maximum number of catalogue Watch Next cards maintained at once (most recent first).
  static const maxPrograms = 20;

  /// Minimum interval between periodic in-playback position updates for the same card.
  static const _periodicThrottle = Duration(seconds: 30);

  static bool _started = false;
  static bool _supported = false;
  static bool _remoteLoaded = false;
  static bool _draining = false;
  static bool _dirty = false;
  static bool _forceFlush = false;
  static bool _clearRequested = false;

  /// Whether Android TV Watch Next is supported on this device (Android with TvProvider).
  /// Updated once [start] completes its native capability probe.
  static bool get supported => _supported;

  /// Whether the Android TV Watch Next toggle should be offered in Settings.
  static bool get offered => _supported;

  static final _published = <String, _Published>{};
  static final _knownRemoteIds = <String>{};
  static final _downloadPayloads = <String, Map<String, Object?>>{};

  /// Optional clock override for deterministic unit tests.
  @visibleForTesting
  static DateTime Function() debugNow = DateTime.now;

  static bool get _isAndroidHost =>
      !kIsWeb && !LinuxTv.isTv && defaultTargetPlatform == TargetPlatform.android;

  /// Probes native TvProvider availability and begins keeping Watch Next in sync.
  /// Safe to call on every platform; non-TV devices no-op cleanly.
  static Future<void> start() async {
    if (_started || !_isAndroidHost) return;
    _started = true;
    final ok = await _quiet(() => _channel.invokeMethod<bool>('isSupported'));
    if (ok != true) {
      _supported = false;
      return;
    }
    _supported = true;
    WatchProgress.entries.addListener(_onWatchProgressChanged);
    UpNext.answered.addListener(_onUpNextChanged);
    AppSettings.androidTvWatchNext.addListener(_onSettingChanged);
    _schedule(force: true);
  }

  /// Forces an immediate sync of the latest Watch Progress and downloaded video state
  /// (called when pausing, stopping, or leaving the player so the exact position is saved).
  static void flush() {
    if (!_supported) return;
    _schedule(force: true);
  }

  /// Updates or removes a downloaded local video card in Watch Next.
  static void syncDownload(DownloadItem item) {
    if (!_supported) return;
    final id = downloadProviderId(item.id);
    final payload = buildDownloadPayload(item, now: debugNow());
    if (payload == null) {
      _downloadPayloads.remove(id);
    } else {
      _downloadPayloads[id] = payload;
    }
    _schedule();
  }

  /// Replaces the known downloaded video cards from [items] (keeps cards across TV restarts).
  static void syncAllDownloads(Iterable<DownloadItem> items) {
    if (!_supported) return;
    final now = debugNow();
    for (final item in items) {
      final id = downloadProviderId(item.id);
      final payload = buildDownloadPayload(item, now: now);
      if (payload != null) _downloadPayloads[id] = payload;
    }
    _schedule();
  }

  /// Removes a deleted downloaded local video from Watch Next.
  static void removeDownload(String downloadId) {
    if (!_supported || downloadId.isEmpty) return;
    final id = downloadProviderId(downloadId);
    _downloadPayloads.remove(id);
    if (_knownRemoteIds.contains(id) || _published.containsKey(id)) {
      _schedule(force: true);
    } else {
      unawaited(_quiet(() => _channel.invokeMethod<bool>('removeWatchNext', id)));
    }
  }

  /// Removes a single card by its `internalProviderId` (e.g. a stale card whose target is gone).
  static Future<void> removeById(String internalProviderId) async {
    if (!_supported || internalProviderId.isEmpty) return;
    _published.remove(internalProviderId);
    _knownRemoteIds.remove(internalProviderId);
    _downloadPayloads.remove(internalProviderId);
    await _quiet(() => _channel.invokeMethod<bool>('removeWatchNext', internalProviderId));
  }

  /// Clears all Watch Next entries owned by VyseTV.
  static Future<void> clearAll() async {
    if (!_supported) return;
    _clearRequested = true;
    _downloadPayloads.clear();
    _schedule(force: true);
  }

  /// Stable `internalProviderId` for a downloaded local video.
  static String downloadProviderId(String downloadId) => 'download/$downloadId';

  /// Deep-link URI to resume a catalogue title (and optional episode) in VyseTV.
  static String buildPlayUri({required String key, int? season, int? episode}) =>
      Uri(
        scheme: 'vysetv',
        host: 'play',
        queryParameters: {
          'key': key,
          if (season != null && episode != null) ...{
            's': '$season',
            'e': '$episode',
          },
        },
      ).toString();

  /// Deep-link URI to resume a downloaded local video in VyseTV.
  static String buildDownloadPlayUri(String downloadId) =>
      Uri(
        scheme: 'vysetv',
        host: 'play',
        queryParameters: {'download': downloadId},
      ).toString();

  /// Parses a `vysetv://play?...` deep link; returns `null` for any other URI.
  static WatchNextTarget? parsePlayUri(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;
    if (uri.scheme.toLowerCase() != 'vysetv' || uri.host.toLowerCase() != 'play') {
      return null;
    }
    final download = uri.queryParameters['download']?.trim();
    if (download != null && download.isNotEmpty) {
      return WatchNextTarget(downloadId: download);
    }
    final key = uri.queryParameters['key']?.trim();
    if (key == null || key.isEmpty) return null;
    final season = int.tryParse(uri.queryParameters['s'] ?? '');
    final episode = int.tryParse(uri.queryParameters['e'] ?? '');
    return WatchNextTarget(
      key: key,
      season: season != null && episode != null ? season : null,
      episode: season != null && episode != null ? episode : null,
    );
  }

  /// Whether [entry] has enough playback progress to appear as a Continue Watching card.
  @visibleForTesting
  static bool isContinueEligible(WatchEntry entry) {
    if (!entry.inContinue) return false;
    if (entry.duration <= Duration.zero) return false;
    return entry.position >= minPosition || entry.fraction >= minFraction;
  }

  /// Builds the native Watch Next payload for a [WatchEntry] (in-progress or resolved Up Next),
  /// or `null` when the title should not have a Watch Next card.
  @visibleForTesting
  static Map<String, Object?>? buildEntryPayload(WatchEntry entry, {PlayerEpisode? nextEpisode}) {
    if (entry.hidden) return null;

    if (isContinueEligible(entry)) {
      return _payloadForMedia(
        media: entry.media,
        watchNextType: 'continue',
        season: entry.season,
        episode: entry.episode,
        episodeName: entry.episodeName,
        durationMs: entry.duration.inMilliseconds,
        positionMs: entry.position.inMilliseconds.clamp(0, entry.duration.inMilliseconds),
        engagementMs: entry.updated.millisecondsSinceEpoch,
      );
    }

    if (entry.finished) {
      final next = nextEpisode ?? UpNext.of(entry);
      if (next != null) {
        return _payloadForMedia(
          media: entry.media,
          watchNextType: 'next',
          season: next.season,
          episode: next.number,
          episodeName: next.name,
          durationMs: next.runtime != null && next.runtime! > 0 ? next.runtime! * 60 * 1000 : 0,
          positionMs: null,
          engagementMs: entry.updated.millisecondsSinceEpoch,
        );
      }
    }

    return null;
  }

  /// Builds the native Watch Next payload for a downloaded local video, or `null` if ineligible.
  @visibleForTesting
  static Map<String, Object?>? buildDownloadPayload(DownloadItem item, {DateTime? now}) {
    if (item.state != DownloadState.done) return null;
    if (item.bookId != null) return null;
    if (item.meta['adult'] == true && !AppSettings.animeAdult.value) return null;
    final isVideo = item.kind == DownloadKind.file ||
        item.kind == DownloadKind.hls ||
        item.kind == DownloadKind.torrent;
    if (!isVideo) return null;
    if (item.durationMs <= 0 || item.positionMs <= 0) return null;

    final fraction = (item.positionMs / item.durationMs).clamp(0.0, 1.0);
    if (fraction >= WatchProgress.finishedAt) return null;
    if (item.positionMs < minPosition.inMilliseconds && fraction < minFraction) return null;

    final title = item.title.trim();
    if (title.isEmpty) return null;

    final lookup = item.subtitleLookup;
    final hasTmdb = lookup != null && lookup['tmdb'] is num;
    final isTv = lookup != null && lookup['tv'] == true;
    final season = lookup?['season'] is num ? (lookup!['season'] as num).toInt() : null;
    final episode = lookup?['episode'] is num ? (lookup!['episode'] as num).toInt() : null;

    final String type;
    if (isTv && season != null && episode != null) {
      type = 'tv_episode';
    } else if (hasTmdb) {
      type = 'movie';
    } else {
      type = 'clip';
    }

    final detail = item.detail.trim();
    final art = _validArtUri(item.poster);

    return <String, Object?>{
      'internalProviderId': downloadProviderId(item.id),
      'type': type,
      'watchNextType': 'continue',
      'title': title,
      if (type == 'tv_episode' && detail.isNotEmpty) 'episodeTitle': detail,
      if (type != 'tv_episode' && detail.isNotEmpty) 'description': detail,
      if (type == 'tv_episode' && season != null && season > 0) 'seasonNumber': season,
      if (type == 'tv_episode' && episode != null && episode > 0) 'episodeNumber': episode,
      'posterArtUri': ?art,
      if (art != null) 'posterArtAspectRatio': '2_3',
      'durationMillis': item.durationMs,
      'lastPlaybackPositionMillis': item.positionMs.clamp(0, item.durationMs),
      'lastEngagementTimeUtcMillis': (now ?? DateTime.now()).millisecondsSinceEpoch,
      'intentUri': buildDownloadPlayUri(item.id),
    };
  }

  static Map<String, Object?>? _payloadForMedia({
    required Media media,
    required String watchNextType,
    required int? season,
    required int? episode,
    required String? episodeName,
    required int durationMs,
    required int? positionMs,
    required int engagementMs,
  }) {
    final title = (media.shown.trim().isNotEmpty ? media.shown : media.title).trim();
    if (title.isEmpty) return null;

    final isEpisode = season != null && episode != null;
    final String type;
    if (isEpisode) {
      type = 'tv_episode';
    } else if (media.isAddon && media.addonType == 'channel') {
      type = 'clip';
    } else {
      type = 'movie';
    }

    final cleanedEpisodeName = episodeName?.trim();
    final resolvedEpisodeTitle = isEpisode
        ? (cleanedEpisodeName != null && cleanedEpisodeName.isNotEmpty
            ? cleanedEpisodeName
            : (season == 0 ? episodeLabel(season, episode) : null))
        : null;

    final description = media.overview.trim();
    final backdrop = _validArtUri(media.backdrop('w780'));
    final poster = _validArtUri(media.poster('w500'));
    final artUri = backdrop ?? poster;
    final artAspectRatio = backdrop != null ? '16_9' : (poster != null ? '2_3' : null);

    return <String, Object?>{
      'internalProviderId': media.key,
      'type': type,
      'watchNextType': watchNextType,
      'title': title,
      if (resolvedEpisodeTitle != null && resolvedEpisodeTitle.isNotEmpty)
        'episodeTitle': resolvedEpisodeTitle,
      if (isEpisode && season > 0) 'seasonNumber': season,
      if (isEpisode && episode > 0) 'episodeNumber': episode,
      if (description.isNotEmpty) 'description': description,
      'posterArtUri': ?artUri,
      'posterArtAspectRatio': ?artAspectRatio,
      if (durationMs > 0) 'durationMillis': durationMs,
      if (positionMs != null && durationMs > 0) 'lastPlaybackPositionMillis': positionMs,
      'lastEngagementTimeUtcMillis': engagementMs,
      'intentUri': buildPlayUri(key: media.key, season: season, episode: episode),
    };
  }

  static String? _validArtUri(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    return (scheme == 'http' || scheme == 'https' || scheme == 'content') ? trimmed : null;
  }

  static void _onWatchProgressChanged() {
    if (WatchProgress.entries.value.isEmpty && _downloadPayloads.isEmpty) {
      _clearRequested = true;
    }
    _schedule();
  }

  static void _onUpNextChanged() => _schedule(force: true);

  static void _onSettingChanged() {
    if (!AppSettings.androidTvWatchNext.value) {
      _clearRequested = true;
    }
    _schedule(force: true);
  }

  static void _schedule({bool force = false}) {
    if (!_supported) return;
    _dirty = true;
    if (force) _forceFlush = true;
    if (_draining) return;
    _draining = true;
    scheduleMicrotask(_drain);
  }

  static Future<void> _drain() async {
    try {
      while (_dirty) {
        _dirty = false;
        final force = _forceFlush;
        _forceFlush = false;
        final clearAllNow = _clearRequested;
        _clearRequested = false;

        if (!_supported) return;

        if (!AppSettings.androidTvWatchNext.value) {
          await _clearRemote();
          continue;
        }

        if (!_remoteLoaded) {
          final existing = await _quiet(() => _channel.invokeListMethod<String>('listWatchNextIds'));
          _knownRemoteIds
            ..clear()
            ..addAll(existing ?? const []);
          _remoteLoaded = true;
        }

        final desired = <String, Map<String, Object?>>{};
        var count = 0;
        for (final entry in WatchProgress.entries.value) {
          final payload = buildEntryPayload(entry);
          if (payload == null) continue;
          desired[entry.media.key] = payload;
          if (++count >= maxPrograms) break;
        }
        for (final e in _downloadPayloads.entries) {
          desired[e.key] = e.value;
        }

        if (clearAllNow && desired.isEmpty) {
          await _clearRemote();
          continue;
        }

        final stale = [
          for (final id in {..._knownRemoteIds, ..._published.keys})
            if (!desired.containsKey(id)) id,
        ];
        for (final id in stale) {
          await _quiet(() => _channel.invokeMethod<bool>('removeWatchNext', id));
          _published.remove(id);
          _knownRemoteIds.remove(id);
        }

        final now = debugNow();
        for (final MapEntry(key: id, value: payload) in desired.entries) {
          final prev = _published[id];
          final sig = _signature(payload);
          final posMs = (payload['lastPlaybackPositionMillis'] as int?) ?? 0;
          final shouldSend = prev == null ||
              prev.signature != sig ||
              (force && prev.positionMs != posMs) ||
              (prev.positionMs != posMs &&
                  (now.difference(prev.sentAt) >= _periodicThrottle ||
                      (posMs - prev.positionMs).abs() >= _periodicThrottle.inMilliseconds));
          if (!shouldSend) continue;

          final ok = await _quiet(() => _channel.invokeMethod<bool>('upsertWatchNext', payload));
          if (ok == true) {
            _published[id] = _Published(signature: sig, positionMs: posMs, sentAt: now);
            _knownRemoteIds.add(id);
          }
        }
      }
    } finally {
      _draining = false;
      if (_dirty && _supported) {
        _draining = true;
        scheduleMicrotask(_drain);
      }
    }
  }

  static Future<void> _clearRemote() async {
    await _quiet(() => _channel.invokeMethod<bool>('clearAllWatchNext'));
    _published.clear();
    _knownRemoteIds.clear();
  }

  static String _signature(Map<String, Object?> payload) => [
    payload['internalProviderId'],
    payload['type'],
    payload['watchNextType'],
    payload['title'],
    payload['episodeTitle'],
    payload['seasonNumber'],
    payload['episodeNumber'],
    payload['description'],
    payload['posterArtUri'],
    payload['posterArtAspectRatio'],
    payload['durationMillis'],
    payload['intentUri'],
  ].join('\u001f');

  static Future<T?> _quiet<T>(Future<T?> Function() call) async {
    try {
      return await call();
    } catch (_) {
      return null;
    }
  }

  /// Resets in-memory state and detaches listeners (tests only).
  @visibleForTesting
  static void debugReset() {
    if (_supported) {
      WatchProgress.entries.removeListener(_onWatchProgressChanged);
      UpNext.answered.removeListener(_onUpNextChanged);
      AppSettings.androidTvWatchNext.removeListener(_onSettingChanged);
    }
    _started = false;
    _supported = false;
    _remoteLoaded = false;
    _draining = false;
    _dirty = false;
    _forceFlush = false;
    _clearRequested = false;
    _published.clear();
    _knownRemoteIds.clear();
    _downloadPayloads.clear();
    debugNow = DateTime.now;
  }
}
