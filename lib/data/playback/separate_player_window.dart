import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../screens/player/player_page.dart' show PlayerEpisode, PlayerPage;
import '../catalog/tmdb.dart' show Media;
import '../lan_sync/lan_bubble_sync.dart' show LanBubbleSync;
import '../lan_sync/lan_sync_models.dart' show LanBubbleConfig, LanDeviceIdentity, LanPeerInfo;
import '../sources/addons.dart' show AddonStream;
import '../sources/cloudstream/cs_host.dart' show CsHost;
import '../subtitles/subtitles.dart' show SubtitleTrack, streamSubtitle;
import 'outside_play.dart' show DirectPlayback;

/// Serializable launch parameters handed from the main VyseTV app to a separate
/// OS window (desktop child process) or separate Android Activity task (`:player`).
class PlayerWindowPayload {
  const PlayerWindowPayload({
    required this.mediaJson,
    this.season,
    this.episode,
    this.episodeName,
    this.episodeRuntime,
    this.runtime,
    this.animeId,
    this.streamUrl,
    this.streamHeaders = const {},
    this.streamHls,
    this.streamTitle,
    this.streamSubtitles = const [],
    this.startAtMs,
    this.initialSubDelay,
    this.initialRate,
    this.initialServer,
    this.lanIdentity,
    this.lanConfig,
    this.lanPeers = const [],
  });

  final Map<String, dynamic> mediaJson;
  final int? season;
  final int? episode;
  final String? episodeName;
  final int? episodeRuntime;
  final int? runtime;
  final int? animeId;

  /// Optional pre-resolved direct HTTP(S) stream (e.g. from addon/plugin pick or media server).
  final String? streamUrl;
  final Map<String, String> streamHeaders;
  final bool? streamHls;
  final String? streamTitle;
  final List<Map<String, dynamic>> streamSubtitles;

  final int? startAtMs;
  final double? initialSubDelay;
  final double? initialRate;
  final String? initialServer;
  final Map<String, Object?>? lanIdentity;
  final Map<String, Object?>? lanConfig;
  final List<Map<String, Object?>> lanPeers;

  LanDeviceIdentity? get parsedLanIdentity =>
      lanIdentity == null ? null : LanDeviceIdentity.fromJson(lanIdentity);

  LanBubbleConfig? get parsedLanConfig =>
      lanConfig == null ? null : LanBubbleConfig.fromJson(lanConfig);

  List<LanPeerInfo> get parsedLanPeers {
    final out = <LanPeerInfo>[];
    for (final p in lanPeers) {
      final devId = '${p['id'] ?? ''}'.trim();
      final host = '${p['host'] ?? ''}'.trim();
      final port = (p['port'] as num?)?.toInt() ?? 0;
      if (devId.isEmpty || host.isEmpty || port <= 0) continue;
      out.add(LanPeerInfo(
        deviceId: devId,
        deviceName: '${p['name'] ?? ''}'.trim(),
        platform: '${p['platform'] ?? ''}'.trim(),
        host: host,
        port: port,
        bubbleId: '${p['bubbleId'] ?? ''}'.trim(),
        lastSeenMs: (p['lastSeenMs'] as num?)?.toInt() ?? 0,
        manual: p['manual'] == true,
      ));
    }
    return out;
  }

  Media get media {
    final tv = mediaJson['tv'] == true;
    final date = '${mediaJson['date'] ?? ''}';
    return Media.fromJson({...mediaJson, tv ? 'first_air_date' : 'release_date': date}, tv: tv);
  }

  PlayerEpisode? get playerEpisode => episode == null
      ? null
      : PlayerEpisode(season: season ?? 1, number: episode!, name: episodeName, runtime: episodeRuntime);

  DirectPlayback? get directPlayback {
    final u = streamUrl;
    if (u == null || u.trim().isEmpty) return null;
    final subs = <SubtitleTrack>[];
    for (final (i, s) in streamSubtitles.indexed) {
      final su = '${s['url'] ?? ''}'.trim();
      if (!su.startsWith('http')) continue;
      subs.add(streamSubtitle(
        i,
        '${s['provider'] ?? 'Stream'}',
        '${s['lang'] ?? 'eng'}',
        su,
        release: '${s['release'] ?? ''}',
        format: '${s['format'] ?? 'srt'}',
        headers: s['headers'] is Map
            ? {for (final e in (s['headers'] as Map).entries) '${e.key}': '${e.value}'}
            : const {},
      ));
    }
    return DirectPlayback(
      title: streamTitle?.isNotEmpty == true ? streamTitle! : media.shown,
      url: u,
      headers: streamHeaders,
      hls: streamHls,
      subtitles: subs,
    );
  }

  String get windowTitle {
    final ep = playerEpisode;
    final base = media.shown;
    if (ep == null) return '$base — VyseTV Player';
    final tag = ep.season == 0 ? 'E${ep.number}' : 'S${ep.season} E${ep.number}';
    return '$base · $tag — VyseTV Player';
  }

  Map<String, Object?> toJson() => {
    'media': mediaJson,
    if (season != null) 'season': season,
    if (episode != null) 'episode': episode,
    if (episodeName != null) 'epName': episodeName,
    if (episodeRuntime != null) 'epRuntime': episodeRuntime,
    if (runtime != null) 'runtime': runtime,
    if (animeId != null) 'animeId': animeId,
    if (streamUrl != null) 'streamUrl': streamUrl,
    if (streamHeaders.isNotEmpty) 'streamHeaders': streamHeaders,
    if (streamHls != null) 'streamHls': streamHls,
    if (streamTitle != null) 'streamTitle': streamTitle,
    if (streamSubtitles.isNotEmpty) 'streamSubtitles': streamSubtitles,
    if (startAtMs != null) 'startAtMs': startAtMs,
    if (initialSubDelay != null) 'initialSubDelay': initialSubDelay,
    if (initialRate != null) 'initialRate': initialRate,
    if (initialServer != null) 'initialServer': initialServer,
    if (lanIdentity != null) 'lanIdentity': lanIdentity,
    if (lanConfig != null) 'lanConfig': lanConfig,
    if (lanPeers.isNotEmpty) 'lanPeers': lanPeers,
  };

  static PlayerWindowPayload? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final m = raw['media'];
    if (m is! Map) return null;
    final rawHeaders = raw['streamHeaders'];
    final headers = <String, String>{};
    if (rawHeaders is Map) {
      for (final e in rawHeaders.entries) {
        headers['${e.key}'] = '${e.value}';
      }
    }
    final subs = <Map<String, dynamic>>[];
    if (raw['streamSubtitles'] is List) {
      for (final s in raw['streamSubtitles'] as List) {
        if (s is Map) subs.add(Map<String, dynamic>.from(s));
      }
    }
    final lanPeers = <Map<String, Object?>>[];
    if (raw['lanPeers'] is List) {
      for (final item in raw['lanPeers'] as List) {
        if (item is Map) lanPeers.add(Map<String, Object?>.from(item));
      }
    }
    return PlayerWindowPayload(
      mediaJson: Map<String, dynamic>.from(m),
      season: (raw['season'] as num?)?.toInt(),
      episode: (raw['episode'] as num?)?.toInt(),
      episodeName: raw['epName'] as String?,
      episodeRuntime: (raw['epRuntime'] as num?)?.toInt(),
      runtime: (raw['runtime'] as num?)?.toInt(),
      animeId: (raw['animeId'] as num?)?.toInt(),
      streamUrl: raw['streamUrl'] as String?,
      streamHeaders: headers,
      streamHls: raw['streamHls'] as bool?,
      streamTitle: raw['streamTitle'] as String?,
      streamSubtitles: subs,
      startAtMs: (raw['startAtMs'] as num?)?.toInt(),
      initialSubDelay: (raw['initialSubDelay'] as num?)?.toDouble(),
      initialRate: (raw['initialRate'] as num?)?.toDouble(),
      initialServer: raw['initialServer'] as String?,
      lanIdentity: raw['lanIdentity'] is Map ? Map<String, Object?>.from(raw['lanIdentity'] as Map) : null,
      lanConfig: raw['lanConfig'] is Map ? Map<String, Object?>.from(raw['lanConfig'] as Map) : null,
      lanPeers: lanPeers,
    );
  }

  static PlayerWindowPayload fromPlayerPage(PlayerPage page) {
    final m = page.media;
    final mediaJson = <String, dynamic>{
      'id': m.id,
      'title': m.title,
      'tv': m.isTv,
      'overview': m.overview,
      'poster_path': m.posterPath,
      'backdrop_path': m.backdropPath,
      'vote_average': m.rating,
      'genre_ids': m.genreIds,
      'date': m.date.isNotEmpty ? m.date : (m.year ?? ''),
      if (m.anime) 'anime': true,
      ...m.addonFields,
    };

    String? streamUrl;
    Map<String, String> streamHeaders = const {};
    bool? streamHls;
    String? streamTitle;
    var streamSubs = const <Map<String, dynamic>>[];

    final AddonStream? pickStream = page.pick?.stream;
    if (pickStream != null && pickStream.playable && pickStream.url.startsWith('http')) {
      streamUrl = pickStream.url;
      streamHeaders = pickStream.headers;
      streamHls = pickStream.hls ?? pickStream.url.toLowerCase().contains('.m3u8');
      streamTitle = m.shown;
      streamSubs = [
        for (final s in pickStream.subtitles)
          {
            'provider': s.provider,
            'lang': s.lang,
            'url': s.url,
            'release': s.release,
            'format': s.format,
            if (s.headers.isNotEmpty) 'headers': s.headers,
          },
      ];
    } else if (page.server is DirectPlayback) {
      final d = page.server! as DirectPlayback;
      if (d.url.startsWith('http')) {
        streamUrl = d.url;
        streamHeaders = d.headers;
        streamHls = d.hls;
        streamTitle = d.media.title;
      }
    }

    final sync = LanBubbleSync.instance;
    final lanCfg = sync.config.value;
    final lanId = sync.identity.value;
    final peerSnapshots = [
      for (final p in sync.peers.value)
        <String, Object?>{
          'id': p.deviceId,
          'name': p.deviceName,
          'platform': p.platform,
          'host': p.host,
          'port': p.port,
          'bubbleId': p.bubbleId,
          'lastSeenMs': p.lastSeenMs,
          if (p.manual) 'manual': true,
        },
    ];
    return PlayerWindowPayload(
      mediaJson: mediaJson,
      season: page.episode?.season,
      episode: page.episode?.number,
      episodeName: page.episode?.name,
      episodeRuntime: page.episode?.runtime,
      runtime: page.runtime,
      animeId: page.anime?.anime.id,
      streamUrl: streamUrl,
      streamHeaders: streamHeaders,
      streamHls: streamHls,
      streamTitle: streamTitle,
      streamSubtitles: streamSubs,
      startAtMs: page.startAt?.inMilliseconds,
      initialSubDelay: page.initialSubDelay,
      initialRate: page.initialRate,
      initialServer: page.initialServer,
      lanIdentity: lanId.deviceId.isNotEmpty ? lanId.toJson() : null,
      lanConfig: lanCfg.paired ? lanCfg.toJson() : null,
      lanPeers: peerSnapshots,
    );
  }
}

/// Launches playback in a genuinely separate OS window (desktop child process) or a
/// separate Android Activity task (`PlayerWindowActivity` in its own `:player` process).
abstract final class SeparatePlayerWindow {
  static const _channel = MethodChannel('vyse/player_window');
  static const flag = '--player-window';
  static Process? _lastDesktopProcess;

  static bool get supported =>
      !kIsWeb &&
      !PlatformDetector.isTV() &&
      (Platform.isWindows || Platform.isLinux || Platform.isMacOS || Platform.isAndroid);

  /// Returns the payload file path passed after `--player-window`, or null for normal app launch.
  static String? argPath(List<String> args) {
    final i = args.indexOf(flag);
    if (i < 0 || i + 1 >= args.length) return null;
    final p = args[i + 1].trim();
    return p.isEmpty ? null : p;
  }

  /// Reads and removes the temporary payload file created by the launcher process.
  static Future<PlayerWindowPayload?> readAndDelete(String path) async {
    final file = File(path);
    try {
      if (!await file.exists()) return null;
      final text = await file.readAsString();
      final decoded = json.decode(text);
      return PlayerWindowPayload.fromJson(decoded);
    } catch (_) {
      return null;
    } finally {
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
  }

  /// Closes the Android `PlayerWindowActivity` task and brings the main VyseTV app back to front.
  static Future<bool> closeAndroidWindow() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('closeWindow');
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> open(PlayerPage page) async {
    if (!supported) return false;
    final payload = PlayerWindowPayload.fromPlayerPage(page);
    try {
      final stamp = DateTime.now().microsecondsSinceEpoch;
      final file = File('${Directory.systemTemp.path}${Platform.pathSeparator}vyse_player_$stamp.json');
      await file.writeAsString(json.encode(payload.toJson()), flush: true);

      if (Platform.isAndroid) {
        // EngineService (`:cloudstream`) allows only one bound client process at a time.
        // Release it here so PlayerWindowActivity (`:player`) can bind cleanly.
        if (CsHost.ready) {
          try {
            await CsHost.stop();
          } catch (_) {}
        }
        final ok = await _channel.invokeMethod<bool>('openWindow', {'path': file.path});
        return ok == true;
      }

      // Close previous spawned player window so you get one clean app window + one player window.
      final prev = _lastDesktopProcess;
      if (prev != null) {
        try {
          prev.kill();
        } catch (_) {}
        _lastDesktopProcess = null;
      }
      _lastDesktopProcess = await Process.start(
        Platform.resolvedExecutable,
        [flag, file.path],
        mode: ProcessStartMode.detached,
      );
      return true;
    } catch (e) {
      debugPrint('SeparatePlayerWindow.open failed: $e');
      return false;
    }
  }
}
