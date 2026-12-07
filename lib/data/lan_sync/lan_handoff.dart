import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../core/logs/app_logger.dart';
import '../catalog/tmdb.dart' show Media;
import 'lan_bubble_sync.dart';
import 'lan_sync_models.dart';

enum LanRemoteCommandType {
  togglePause,
  play,
  pause,
  seekByMs,
  seekToMs,
  setSubDelay,
  setRate,
  nextEpisode,
  previousEpisode,
  stop,
}

class LanRemoteCommand {
  const LanRemoteCommand({required this.type, this.numValue});

  final LanRemoteCommandType type;
  final double? numValue;

  Map<String, Object?> toJson() => {
    'type': type.name,
    if (numValue != null) 'v': numValue,
  };

  static LanRemoteCommand? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = '${raw['type'] ?? ''}'.trim();
    final type = LanRemoteCommandType.values.where((t) => t.name == name).firstOrNull;
    if (type == null) return null;
    return LanRemoteCommand(type: type, numValue: (raw['v'] as num?)?.toDouble());
  }
}

/// Complete playback state transferred when switching devices inside a LAN bubble.
class HandoffPayload {
  const HandoffPayload({
    required this.id,
    required this.kind,
    required this.profileId,
    required this.fromDeviceId,
    required this.fromDeviceName,
    required this.title,
    this.subtitle = '',
    this.mediaJson,
    this.season,
    this.episode,
    this.episodeName,
    this.positionMs = 0,
    this.durationMs = 0,
    this.rate = 1.0,
    this.playing = true,
    this.subtitleTrack,
    this.subDelay = 0.0,
    this.source,
    this.server,
    this.outside = false,
    this.directStreamUrl,
    this.directStreamHeaders,
    this.directStreamHls,
    this.lanStreamPath,
    this.sentAtMs = 0,
  });

  final String id;
  final String kind; // 'video', 'live_tv', 'music', 'audiobook', 'radio'
  final String profileId;
  final String fromDeviceId;
  final String fromDeviceName;
  final String title;
  final String subtitle;
  final Map<String, dynamic>? mediaJson;
  final int? season;
  final int? episode;
  final String? episodeName;
  final int positionMs;
  final int durationMs;
  final double rate;
  final bool playing;
  final Map<String, dynamic>? subtitleTrack;
  final double subDelay;
  final Map<String, dynamic>? source;
  final String? server;

  /// True when the sender was playing an [OutsidePlayback] stream (local download, pasted link,
  /// or Plex/Jellyfin/Emby), so the receiver uses [lanStreamPath]/[directStreamUrl] directly
  /// instead of searching public film servers with a synthetic media id.
  final bool outside;

  /// Only non-loopback HTTP(S) URLs; local proxy URLs (`127.0.0.1`) are stripped by [sanitizeDirectUrl].
  final String? directStreamUrl;
  final Map<String, String>? directStreamHeaders;
  final bool? directStreamHls;

  /// Authenticated LAN stream route path (`/v1/handoff/stream/<token>`) when handing off a local file.
  final String? lanStreamPath;
  final int sentAtMs;

  Media? get media {
    final m = mediaJson;
    if (m == null) return null;
    final tv = m['tv'] == true;
    final date = '${m['date'] ?? ''}';
    return Media.fromJson({...m, tv ? 'first_air_date' : 'release_date': date}, tv: tv);
  }

  /// Strips sender-local loopback proxy URLs (`127.0.0.1` / `localhost` / `[::1]`) so the
  /// target device re-resolves from [source] cleanly instead of calling its own dead localhost port.
  static String? sanitizeDirectUrl(String? raw) {
    if (raw == null) return null;
    final u = Uri.tryParse(raw.trim());
    if (u == null || !(u.isScheme('http') || u.isScheme('https'))) return null;
    final h = u.host.toLowerCase();
    if (h == '127.0.0.1' || h == 'localhost' || h == '::1' || h == '0.0.0.0') return null;
    return raw.trim();
  }

  HandoffPayload copyWith({
    int? positionMs,
    bool? playing,
    double? rate,
    double? subDelay,
    String? lanStreamPath,
  }) => HandoffPayload(
    id: id,
    kind: kind,
    profileId: profileId,
    fromDeviceId: fromDeviceId,
    fromDeviceName: fromDeviceName,
    title: title,
    subtitle: subtitle,
    mediaJson: mediaJson,
    season: season,
    episode: episode,
    episodeName: episodeName,
    positionMs: positionMs ?? this.positionMs,
    durationMs: durationMs,
    rate: rate ?? this.rate,
    playing: playing ?? this.playing,
    subtitleTrack: subtitleTrack,
    subDelay: subDelay ?? this.subDelay,
    source: source,
    server: server,
    outside: outside,
    directStreamUrl: directStreamUrl,
    directStreamHeaders: directStreamHeaders,
    directStreamHls: directStreamHls,
    lanStreamPath: lanStreamPath ?? this.lanStreamPath,
    sentAtMs: sentAtMs,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind,
    'profileId': profileId,
    'fromDeviceId': fromDeviceId,
    'fromDeviceName': fromDeviceName,
    'title': title,
    if (subtitle.isNotEmpty) 'subtitle': subtitle,
    if (mediaJson != null) 'media': mediaJson,
    if (season != null) 'season': season,
    if (episode != null) 'episode': episode,
    if (episodeName != null) 'episodeName': episodeName,
    'positionMs': positionMs,
    'durationMs': durationMs,
    'rate': rate,
    'playing': playing,
    if (subtitleTrack != null) 'subTrack': subtitleTrack,
    if (subDelay != 0) 'subDelay': subDelay,
    if (source != null) 'source': source,
    if (server != null) 'server': server,
    if (outside) 'outside': true,
    if (directStreamUrl != null) 'directUrl': directStreamUrl,
    if (directStreamHeaders != null && directStreamHeaders!.isNotEmpty) 'directHeaders': directStreamHeaders,
    if (directStreamHls != null) 'directHls': directStreamHls,
    if (lanStreamPath != null) 'lanStreamPath': lanStreamPath,
    'sentAtMs': sentAtMs,
  };

  static HandoffPayload? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = '${raw['id'] ?? ''}'.trim();
    final title = '${raw['title'] ?? ''}'.trim();
    if (id.isEmpty || title.isEmpty) return null;
    final rawHeaders = raw['directHeaders'];
    final parsedHeaders = rawHeaders is Map && rawHeaders.isNotEmpty
        ? <String, String>{for (final e in rawHeaders.entries) '${e.key}': '${e.value}'}
        : null;
    return HandoffPayload(
      id: id,
      kind: '${raw['kind'] ?? 'video'}',
      profileId: '${raw['profileId'] ?? 'default'}',
      fromDeviceId: '${raw['fromDeviceId'] ?? ''}',
      fromDeviceName: '${raw['fromDeviceName'] ?? 'VyseTV Device'}',
      title: title,
      subtitle: '${raw['subtitle'] ?? ''}',
      mediaJson: raw['media'] is Map ? Map<String, dynamic>.from(raw['media'] as Map) : null,
      season: (raw['season'] as num?)?.toInt(),
      episode: (raw['episode'] as num?)?.toInt(),
      episodeName: raw['episodeName'] as String?,
      positionMs: (raw['positionMs'] as num?)?.toInt() ?? 0,
      durationMs: (raw['durationMs'] as num?)?.toInt() ?? 0,
      rate: (raw['rate'] as num?)?.toDouble() ?? 1.0,
      playing: raw['playing'] != false,
      subtitleTrack: raw['subTrack'] is Map ? Map<String, dynamic>.from(raw['subTrack'] as Map) : null,
      subDelay: (raw['subDelay'] as num?)?.toDouble() ?? 0.0,
      source: raw['source'] is Map ? Map<String, dynamic>.from(raw['source'] as Map) : null,
      server: raw['server'] as String?,
      outside: raw['outside'] == true,
      directStreamUrl: sanitizeDirectUrl(raw['directUrl'] as String?),
      directStreamHeaders: parsedHeaders,
      directStreamHls: raw['directHls'] is bool ? raw['directHls'] as bool : null,
      lanStreamPath: raw['lanStreamPath'] is String ? raw['lanStreamPath'] as String : null,
      sentAtMs: (raw['sentAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Active playback advertisement attached to a bubble peer's discovery/status frame.
class LanPlaybackPresence {
  const LanPlaybackPresence({
    required this.peer,
    required this.title,
    required this.subtitle,
    required this.positionMs,
    required this.durationMs,
    required this.playing,
    required this.updatedMs,
    this.kind = 'video',
  });

  final LanPeerInfo peer;
  final String kind;
  final String title;
  final String subtitle;
  final int positionMs;
  final int durationMs;
  final bool playing;
  final int updatedMs;

  static LanPlaybackPresence? fromPeer(LanPeerInfo peer) {
    final st = peer.status?['handoff'];
    if (st is! Map) return null;
    final title = '${st['title'] ?? ''}'.trim();
    if (title.isEmpty) return null;
    return LanPlaybackPresence(
      peer: peer,
      kind: '${st['kind'] ?? 'video'}',
      title: title,
      subtitle: '${st['subtitle'] ?? ''}',
      positionMs: (st['positionMs'] as num?)?.toInt() ?? 0,
      durationMs: (st['durationMs'] as num?)?.toInt() ?? 0,
      playing: st['playing'] == true,
      updatedMs: (st['updatedMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Hooks provided by the active player screen so incoming takeovers & remote commands act on live playback.
class HandoffPlayerDelegate {
  const HandoffPlayerDelegate({
    required this.capturePayload,
    required this.pauseOrYield,
    required this.applyCommand,
  });

  final Future<HandoffPayload?> Function() capturePayload;
  final Future<void> Function() pauseOrYield;
  final Future<LanPlaybackPresence?> Function(LanRemoteCommand command) applyCommand;
}

class _SharedFileGrant {
  const _SharedFileGrant({required this.file, required this.expiresAtMs});
  final File file;
  final int expiresAtMs;
}

/// Cross-device playback switching ("Cast / Take over") and LAN companion remote control.
class LanHandoffService {
  LanHandoffService(this.node);

  static final LanHandoffService instance = LanHandoffService(LanBubbleSync.instance);

  final LanBubbleNode node;
  final _sharedFiles = <String, _SharedFileGrant>{};

  Future<bool> Function(HandoffPayload payload)? _onIncomingHandoff;
  HandoffPlayerDelegate? _activeDelegate;
  HandoffPlayerDelegate? _standbyAudioDelegate;
  VoidCallback? _onPrimaryDetached;
  HandoffPayload? _localPlayback;

  bool get hasActiveDelegate => _activeDelegate != null;
  HandoffPlayerDelegate? get _effectiveDelegate => _activeDelegate ?? _standbyAudioDelegate;

  final activeControlledPeer = ValueNotifier<LanPeerInfo?>(null);
  final activeRemotePresence = ValueNotifier<LanPlaybackPresence?>(null);
  final remotePresences = ValueNotifier<List<LanPlaybackPresence>>(const []);
  bool _started = false;

  void start({
    required Future<bool> Function(HandoffPayload payload) onIncomingHandoff,
    VoidCallback? onPrimaryDetached,
  }) {
    _onIncomingHandoff = onIncomingHandoff;
    _onPrimaryDetached = onPrimaryDetached;
    if (_started) return;
    _started = true;
    node.peers.addListener(_recomputeRemotePresences);
    node.registerRoute('/v1/handoff/push', _handlePush);
    node.registerRoute('/v1/handoff/takeover', _handleTakeover);
    node.registerRoute('/v1/handoff/control', _handleControl);
    node.registerRoute('/v1/handoff/stream/', _handleFileStream);
    _recomputeRemotePresences();
  }

  void attachActivePlayer(HandoffPlayerDelegate delegate, {HandoffPayload? initialPresence}) {
    _activeDelegate = delegate;
    if (initialPresence != null) {
      publishLocalPlayback(initialPresence);
    }
  }

  void detachActivePlayer(HandoffPlayerDelegate delegate) {
    if (identical(_activeDelegate, delegate)) {
      _activeDelegate = null;
      publishLocalPlayback(null);
      _onPrimaryDetached?.call();
    }
  }

  /// Registers a fallback background audio delegate (Music / Audiobook / Radio) used when
  /// no foreground video or Live TV player is attached.
  void attachStandbyAudioDelegate(HandoffPlayerDelegate? delegate) {
    _standbyAudioDelegate = delegate;
  }

  /// Advertises (or clears) what this device is currently playing to the LAN bubble.
  void publishLocalPlayback(HandoffPayload? payload, {bool fromStandbyAudio = false}) {
    if (fromStandbyAudio && _activeDelegate != null) return;
    _localPlayback = payload;
    if (payload == null) {
      node.updateLocalStatus(null);
      return;
    }
    node.updateLocalStatus({
      'handoff': {
        'kind': payload.kind,
        'title': payload.title,
        'subtitle': payload.subtitle,
        'positionMs': payload.positionMs,
        'durationMs': payload.durationMs,
        'playing': payload.playing,
        'updatedMs': DateTime.now().millisecondsSinceEpoch,
      },
    });
  }

  /// Registers a local downloaded video/audio file for byte-range streaming inside the bubble.
  String registerLocalFileStream(File file, {Duration ttl = const Duration(hours: 12)}) {
    final now = DateTime.now().millisecondsSinceEpoch;
    _sharedFiles.removeWhere((_, g) => g.expiresAtMs < now);
    final token = LanSyncCrypto.randomHex(16);
    _sharedFiles[token] = _SharedFileGrant(file: file, expiresAtMs: now + ttl.inMilliseconds);
    return '/v1/handoff/stream/$token';
  }

  void _recomputeRemotePresences() {
    final now = DateTime.now().millisecondsSinceEpoch;
    final list = <LanPlaybackPresence>[];
    for (final p in node.peers.value) {
      if (!p.isOnline(now, ttl: const Duration(minutes: 2))) continue;
      final pres = LanPlaybackPresence.fromPeer(p);
      if (pres != null) list.add(pres);
    }
    remotePresences.value = list;
  }

  /// Transfers playback from this device to [peer], yielding local playback once [peer] accepts.
  Future<bool> pushToPeer(LanPeerInfo peer, HandoffPayload payload) async {
    try {
      final clean = payload.copyWith();
      final reply = await node.signedPost(peer, '/v1/handoff/push', clean.toJson());
      final accepted = reply['accepted'] == true;
      if (accepted) {
        activeControlledPeer.value = peer;
        activeRemotePresence.value = LanPlaybackPresence(
          peer: peer,
          kind: clean.kind,
          title: clean.title,
          subtitle: clean.subtitle,
          positionMs: clean.positionMs,
          durationMs: clean.durationMs,
          playing: true,
          updatedMs: DateTime.now().millisecondsSinceEpoch,
        );
        await _effectiveDelegate?.pauseOrYield();
      }
      return accepted;
    } catch (e, st) {
      appLogger.w('Handoff push to ${peer.deviceName} failed', error: e, stackTrace: st);
      return false;
    }
  }

  /// Pulls active playback from [peer] onto this device ("Take over here") and pauses [peer].
  Future<HandoffPayload?> pullFromPeer(LanPeerInfo peer) async {
    try {
      final reply = await node.signedPost(peer, '/v1/handoff/takeover', {
        'requesterId': node.identity.value.deviceId,
        'requesterName': node.identity.value.deviceName,
      });
      final payload = HandoffPayload.fromJson(reply['payload']);
      if (payload == null) return null;
      final incoming = _onIncomingHandoff;
      if (incoming != null) {
        await incoming(payload);
      }
      return payload;
    } catch (e, st) {
      appLogger.w('Handoff takeover from ${peer.deviceName} failed', error: e, stackTrace: st);
      return null;
    }
  }

  /// Sends a companion remote control command to [peer].
  Future<LanPlaybackPresence?> sendRemoteCommand(LanPeerInfo peer, LanRemoteCommand cmd) async {
    try {
      final reply = await node.signedPost(peer, '/v1/handoff/control', cmd.toJson());
      if (reply['stopped'] == true) {
        if (activeControlledPeer.value?.deviceId == peer.deviceId) {
          activeControlledPeer.value = null;
          activeRemotePresence.value = null;
        }
        return null;
      }
      if (reply['presence'] is Map) {
        final st = Map<String, dynamic>.from(reply['presence'] as Map);
        final updated = LanPlaybackPresence(
          peer: peer,
          kind: '${st['kind'] ?? 'video'}',
          title: '${st['title'] ?? ''}',
          subtitle: '${st['subtitle'] ?? ''}',
          positionMs: (st['positionMs'] as num?)?.toInt() ?? 0,
          durationMs: (st['durationMs'] as num?)?.toInt() ?? 0,
          playing: st['playing'] == true,
          updatedMs: DateTime.now().millisecondsSinceEpoch,
        );
        activeRemotePresence.value = updated;
        return updated;
      }
      return activeRemotePresence.value;
    } catch (e, st) {
      appLogger.w('Handoff remote command to ${peer.deviceName} failed', error: e, stackTrace: st);
      return null;
    }
  }

  Future<void> _handlePush(HttpRequest req, List<int> bodyBytes, String senderId) async {
    final decoded = json.decode(utf8.decode(bodyBytes));
    final payload = HandoffPayload.fromJson(decoded);
    if (payload == null) {
      await _writeJson(req.response, HttpStatus.badRequest, {'accepted': false, 'error': 'Invalid payload'});
      return;
    }
    final handler = _onIncomingHandoff;
    final accepted = handler == null ? false : await handler(payload);
    await _writeJson(req.response, HttpStatus.ok, {'accepted': accepted});
  }

  Future<void> _handleTakeover(HttpRequest req, List<int> bodyBytes, String senderId) async {
    final delegate = _effectiveDelegate;
    HandoffPayload? payload = delegate != null ? await delegate.capturePayload() : _localPlayback;
    if (payload == null) {
      await _writeJson(req.response, HttpStatus.notFound, {'error': 'Nothing active to hand off'});
      return;
    }
    if (delegate != null) {
      await delegate.pauseOrYield();
    }
    publishLocalPlayback(null);
    await _writeJson(req.response, HttpStatus.ok, {'payload': payload.toJson()});
  }

  Future<void> _handleControl(HttpRequest req, List<int> bodyBytes, String senderId) async {
    final decoded = json.decode(utf8.decode(bodyBytes));
    final cmd = LanRemoteCommand.fromJson(decoded);
    if (cmd == null) {
      await _writeJson(req.response, HttpStatus.badRequest, {'error': 'Invalid remote command'});
      return;
    }
    final delegate = _effectiveDelegate;
    if (delegate == null) {
      await _writeJson(req.response, HttpStatus.conflict, {'stopped': true});
      return;
    }
    final updated = await delegate.applyCommand(cmd);
    if (cmd.type == LanRemoteCommandType.stop || updated == null) {
      await _writeJson(req.response, HttpStatus.ok, {'stopped': true});
      return;
    }
    await _writeJson(req.response, HttpStatus.ok, {
      'stopped': false,
      'presence': {
        'kind': updated.kind,
        'title': updated.title,
        'subtitle': updated.subtitle,
        'positionMs': updated.positionMs,
        'durationMs': updated.durationMs,
        'playing': updated.playing,
      },
    });
  }

  Future<void> _handleFileStream(HttpRequest req, List<int> bodyBytes, String senderId) async {
    final token = req.uri.path.substring('/v1/handoff/stream/'.length).trim();
    final now = DateTime.now().millisecondsSinceEpoch;
    final grant = _sharedFiles[token];
    if (grant == null || grant.expiresAtMs < now || !await grant.file.exists()) {
      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
      return;
    }
    final file = grant.file;
    final len = await file.length();
    final rangeHeader = req.headers.value(HttpHeaders.rangeHeader);
    var start = 0;
    var end = len - 1;
    var partial = false;
    if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
      final parts = rangeHeader.substring(6).split('-');
      final s = int.tryParse(parts[0].trim());
      final e = parts.length > 1 ? int.tryParse(parts[1].trim()) : null;
      if (s != null && s >= 0 && s < len) {
        start = s;
        if (e != null && e >= start && e < len) end = e;
        partial = true;
      }
    }
    req.response.statusCode = partial ? HttpStatus.partialContent : HttpStatus.ok;
    req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    req.response.headers.contentType = ContentType('video', 'mp4');
    req.response.headers.contentLength = end - start + 1;
    if (partial) {
      req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$len');
    }
    await req.response.addStream(file.openRead(start, end + 1));
    await req.response.close();
  }

  void dispose() {
    node.peers.removeListener(_recomputeRemotePresences);
    node.unregisterRoute('/v1/handoff/push');
    node.unregisterRoute('/v1/handoff/takeover');
    node.unregisterRoute('/v1/handoff/control');
    node.unregisterRoute('/v1/handoff/stream/');
    _sharedFiles.clear();
  }

  static Future<void> _writeJson(HttpResponse res, int status, Map<String, Object?> data) async {
    res.statusCode = status;
    res.headers.contentType = ContentType.json;
    res.write(json.encode(data));
    await res.close();
  }
}
