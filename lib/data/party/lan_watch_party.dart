import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../account/account.dart' show Account;
import '../catalog/tmdb.dart' show Media;
import '../lan_sync/lan_bubble_sync.dart';
import '../lan_sync/lan_sync_models.dart';

class LanPartyMember {
  const LanPartyMember({
    required this.deviceId,
    required this.deviceName,
    required this.displayName,
    this.isHost = false,
  });

  final String deviceId;
  final String deviceName;
  final String displayName;
  final bool isHost;

  Map<String, Object?> toJson() => {
    'devId': deviceId,
    'devName': deviceName,
    'name': displayName,
    if (isHost) 'host': true,
  };

  static LanPartyMember? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final devId = '${raw['devId'] ?? ''}'.trim();
    if (devId.isEmpty) return null;
    return LanPartyMember(
      deviceId: devId,
      deviceName: '${raw['devName'] ?? ''}'.trim(),
      displayName: '${raw['name'] ?? ''}'.trim(),
      isHost: raw['host'] == true,
    );
  }
}

class LanPartyChatMessage {
  const LanPartyChatMessage({
    required this.id,
    required this.senderId,
    required this.senderName,
    required this.body,
    required this.atMs,
  });

  final String id;
  final String senderId;
  final String senderName;
  final String body;
  final int atMs;

  Map<String, Object?> toJson() => {
    'id': id,
    'sid': senderId,
    'sname': senderName,
    'body': body,
    'at': atMs,
  };

  static LanPartyChatMessage? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = '${raw['id'] ?? ''}'.trim();
    final body = '${raw['body'] ?? ''}'.trim();
    if (id.isEmpty || body.isEmpty) return null;
    return LanPartyChatMessage(
      id: id,
      senderId: '${raw['sid'] ?? ''}'.trim(),
      senderName: '${raw['sname'] ?? ''}'.trim(),
      body: body,
      atMs: (raw['at'] as num?)?.toInt() ?? 0,
    );
  }
}

class LanWatchState {
  const LanWatchState({
    required this.mediaJson,
    this.season,
    this.episode,
    this.episodeName,
    this.positionSec = 0,
    this.playing = false,
    this.rate = 1.0,
    this.subDelay = 0.0,
    this.seq = 0,
    this.atMs = 0,
    this.updatedBy = '',
  });

  final Map<String, dynamic> mediaJson;
  final int? season;
  final int? episode;
  final String? episodeName;
  final double positionSec;
  final bool playing;
  final double rate;
  final double subDelay;
  final int seq;
  final int atMs;
  final String updatedBy;

  Media get media {
    final tv = mediaJson['tv'] == true;
    final date = '${mediaJson['date'] ?? ''}';
    return Media.fromJson({...mediaJson, tv ? 'first_air_date' : 'release_date': date}, tv: tv);
  }

  /// Estimated playback position now in seconds, advancing by elapsed wall clock while playing.
  double expectedPositionSeconds({int? nowMs}) {
    if (!playing || atMs <= 0) return positionSec < 0 ? 0 : positionSec;
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final elapsedSec = math.max(0, now - atMs) / 1000.0;
    return math.max(0, positionSec + elapsedSec * rate);
  }

  LanWatchState copyWith({
    double? positionSec,
    bool? playing,
    double? rate,
    double? subDelay,
    int? seq,
    int? atMs,
    String? updatedBy,
  }) => LanWatchState(
    mediaJson: mediaJson,
    season: season,
    episode: episode,
    episodeName: episodeName,
    positionSec: positionSec ?? this.positionSec,
    playing: playing ?? this.playing,
    rate: rate ?? this.rate,
    subDelay: subDelay ?? this.subDelay,
    seq: seq ?? this.seq,
    atMs: atMs ?? this.atMs,
    updatedBy: updatedBy ?? this.updatedBy,
  );

  Map<String, Object?> toJson() => {
    'media': mediaJson,
    if (season != null) 'season': season,
    if (episode != null) 'episode': episode,
    if (episodeName != null) 'epName': episodeName,
    'pos': positionSec,
    'playing': playing,
    'rate': rate,
    'subDelay': subDelay,
    'seq': seq,
    'at': atMs,
    'by': updatedBy,
  };

  static LanWatchState? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final m = raw['media'];
    if (m is! Map) return null;
    return LanWatchState(
      mediaJson: Map<String, dynamic>.from(m),
      season: (raw['season'] as num?)?.toInt(),
      episode: (raw['episode'] as num?)?.toInt(),
      episodeName: raw['epName'] as String?,
      positionSec: (raw['pos'] as num?)?.toDouble() ?? 0,
      playing: raw['playing'] == true,
      rate: ((raw['rate'] as num?)?.toDouble() ?? 1.0).clamp(0.25, 4.0),
      subDelay: (raw['subDelay'] as num?)?.toDouble() ?? 0,
      seq: (raw['seq'] as num?)?.toInt() ?? 0,
      atMs: (raw['at'] as num?)?.toInt() ?? 0,
      updatedBy: '${raw['by'] ?? ''}',
    );
  }

  static Map<String, dynamic> mediaToJson(Media m) => {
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
}

class LanPartyRoom {
  const LanPartyRoom({
    required this.id,
    required this.code,
    required this.name,
    required this.hostDeviceId,
    required this.hostDeviceName,
    this.everyoneControls = true,
    this.members = const [],
    this.watch,
    this.updatedAtMs = 0,
  });

  final String id;
  final String code;
  final String name;
  final String hostDeviceId;
  final String hostDeviceName;
  final bool everyoneControls;
  final List<LanPartyMember> members;
  final LanWatchState? watch;
  final int updatedAtMs;

  bool isHost(String deviceId) => hostDeviceId == deviceId;
  bool canControl(String deviceId) => everyoneControls || isHost(deviceId);

  LanPartyRoom copyWith({
    List<LanPartyMember>? members,
    LanWatchState? watch,
    bool clearWatch = false,
    int? updatedAtMs,
  }) => LanPartyRoom(
    id: id,
    code: code,
    name: name,
    hostDeviceId: hostDeviceId,
    hostDeviceName: hostDeviceName,
    everyoneControls: everyoneControls,
    members: members ?? this.members,
    watch: clearWatch ? null : (watch ?? this.watch),
    updatedAtMs: updatedAtMs ?? this.updatedAtMs,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'code': code,
    'name': name,
    'hostId': hostDeviceId,
    'hostName': hostDeviceName,
    'everyoneControls': everyoneControls,
    'members': [for (final m in members) m.toJson()],
    if (watch != null) 'watch': watch!.toJson(),
    'updatedAt': updatedAtMs,
  };

  static LanPartyRoom? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = '${raw['id'] ?? ''}'.trim();
    final hostId = '${raw['hostId'] ?? ''}'.trim();
    if (id.isEmpty || hostId.isEmpty) return null;
    final members = <LanPartyMember>[];
    final ml = raw['members'];
    if (ml is List) {
      for (final item in ml) {
        final parsed = LanPartyMember.fromJson(item);
        if (parsed != null) members.add(parsed);
      }
    }
    return LanPartyRoom(
      id: id,
      code: '${raw['code'] ?? ''}'.trim().toUpperCase(),
      name: '${raw['name'] ?? 'Watch Party'}'.trim(),
      hostDeviceId: hostId,
      hostDeviceName: '${raw['hostName'] ?? ''}'.trim(),
      everyoneControls: raw['everyoneControls'] != false,
      members: members,
      watch: LanWatchState.fromJson(raw['watch']),
      updatedAtMs: (raw['updatedAt'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Server-free peer-to-peer Watch Party built on top of [LanBubbleNode]'s
/// HMAC-authenticated HTTP channel. Works across home Wi-Fi, Tailscale, or ZeroTier.
class LanWatchParty {
  LanWatchParty(this.node);

  static final LanWatchParty instance = LanWatchParty(LanBubbleSync.instance);

  final LanBubbleNode node;

  final rooms = ValueNotifier<List<LanPartyRoom>>(const []);
  final current = ValueNotifier<LanPartyRoom?>(null);
  final chat = ValueNotifier<List<LanPartyChatMessage>>(const []);

  final _remoteSync = StreamController<LanWatchState>.broadcast();
  Stream<LanWatchState> get remoteSync => _remoteSync.stream;

  final _seenChatIds = <String>{};
  final _roomById = <String, LanPartyRoom>{};
  Timer? _heartbeat;
  bool _started = false;
  int _seq = 0;

  static const _alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  static const _maxChat = 120;
  static const _roomTtlMs = 45000;

  String get myDeviceId => node.identity.value.deviceId;
  String get myDeviceName => node.identity.value.deviceName;
  String get myDisplayName {
    final u = Account.user.value;
    if (u != null && u.name.trim().isNotEmpty) return u.name.trim();
    if (myDeviceName.trim().isNotEmpty) return myDeviceName.trim();
    return 'Guest';
  }

  bool get iAmHost => current.value?.isHost(myDeviceId) ?? false;
  bool get canControl => current.value?.canControl(myDeviceId) ?? false;

  void start() {
    if (_started) return;
    _started = true;
    node.registerRoute('/v1/party/room', _handleRoom);
    node.registerRoute('/v1/party/join', _handleJoin);
    node.registerRoute('/v1/party/leave', _handleLeave);
    node.registerRoute('/v1/party/sync', _handleSync);
    node.registerRoute('/v1/party/chat', _handleChat);
    _heartbeat = Timer.periodic(const Duration(seconds: 10), (_) {
      _pruneStaleRooms();
      final r = current.value;
      if (r != null && r.isHost(myDeviceId)) {
        unawaited(_broadcastRoom(r));
      }
    });
  }

  void stop() {
    if (!_started) return;
    _started = false;
    _heartbeat?.cancel();
    _heartbeat = null;
    node.unregisterRoute('/v1/party/room');
    node.unregisterRoute('/v1/party/join');
    node.unregisterRoute('/v1/party/leave');
    node.unregisterRoute('/v1/party/sync');
    node.unregisterRoute('/v1/party/chat');
  }

  static String generateCode() {
    final rng = math.Random.secure();
    return List.generate(6, (_) => _alphabet[rng.nextInt(_alphabet.length)]).join();
  }

  void _emitRooms() {
    final list = _roomById.values.toList()
      ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    rooms.value = list;
  }

  void _pruneStaleRooms() {
    final now = DateTime.now().millisecondsSinceEpoch;
    final myRoomId = current.value?.id;
    var changed = false;
    _roomById.removeWhere((id, r) {
      if (id == myRoomId && r.isHost(myDeviceId)) return false;
      final stale = now - r.updatedAtMs > _roomTtlMs;
      if (stale) changed = true;
      return stale;
    });
    if (changed) _emitRooms();
  }

  LanPeerInfo? _peerById(String devId) =>
      node.peers.value.where((p) => p.deviceId == devId).firstOrNull;

  Future<LanPartyRoom> createRoom({
    required String name,
    bool everyoneControls = true,
  }) async {
    start();
    final now = DateTime.now().millisecondsSinceEpoch;
    final room = LanPartyRoom(
      id: 'lan-${LanSyncCrypto.randomHex(8)}',
      code: generateCode(),
      name: name.trim().isEmpty ? '$myDisplayName\'s Room' : name.trim(),
      hostDeviceId: myDeviceId,
      hostDeviceName: myDeviceName,
      everyoneControls: everyoneControls,
      members: [
        LanPartyMember(
          deviceId: myDeviceId,
          deviceName: myDeviceName,
          displayName: myDisplayName,
          isHost: true,
        ),
      ],
      updatedAtMs: now,
    );
    _seenChatIds.clear();
    chat.value = const [];
    _seq = 0;
    current.value = room;
    _roomById[room.id] = room;
    _emitRooms();
    unawaited(_broadcastRoom(room));
    return room;
  }

  Future<LanPartyRoom?> joinByCode(String code) async {
    final want = code.trim().toUpperCase();
    if (want.isEmpty) return null;
    final match = _roomById.values.where((r) => r.code == want).firstOrNull;
    if (match == null) return null;
    return joinRoom(match);
  }

  Future<LanPartyRoom?> joinRoom(LanPartyRoom room) async {
    start();
    if (room.isHost(myDeviceId)) {
      current.value = room;
      return room;
    }
    final hostPeer = _peerById(room.hostDeviceId);
    if (hostPeer == null) {
      throw StateError('Host device (${room.hostDeviceName}) is not reachable on your LAN');
    }
    final reply = await node.signedPost(hostPeer, '/v1/party/join', {
      'roomId': room.id,
      'member': LanPartyMember(
        deviceId: myDeviceId,
        deviceName: myDeviceName,
        displayName: myDisplayName,
      ).toJson(),
    });
    final joined = LanPartyRoom.fromJson(reply['room']);
    if (joined == null) throw StateError('Invalid room response from host');
    _seenChatIds.clear();
    final msgs = <LanPartyChatMessage>[];
    if (reply['chat'] is List) {
      for (final raw in reply['chat'] as List) {
        final m = LanPartyChatMessage.fromJson(raw);
        if (m != null && _seenChatIds.add(m.id)) msgs.add(m);
      }
    }
    chat.value = msgs;
    _seq = joined.watch?.seq ?? 0;
    current.value = joined;
    _roomById[joined.id] = joined;
    _emitRooms();
    return joined;
  }

  Future<void> leaveRoom() async {
    final room = current.value;
    if (room == null) return;
    current.value = null;
    chat.value = const [];
    _seenChatIds.clear();
    if (room.isHost(myDeviceId)) {
      _roomById.remove(room.id);
      _emitRooms();
      for (final p in node.peers.value) {
        unawaited(
          node.signedPost(p, '/v1/party/leave', {
            'roomId': room.id,
            'devId': myDeviceId,
            'closed': true,
          }).catchError((Object _) => <String, dynamic>{}),
        );
      }
    } else {
      final hostPeer = _peerById(room.hostDeviceId);
      if (hostPeer != null) {
        unawaited(
          node.signedPost(hostPeer, '/v1/party/leave', {
            'roomId': room.id,
            'devId': myDeviceId,
          }).catchError((Object _) => <String, dynamic>{}),
        );
      }
    }
  }

  Future<void> broadcastWatch(LanWatchState state) async {
    final room = current.value;
    if (room == null || !room.canControl(myDeviceId)) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final next = LanWatchState(
      mediaJson: state.mediaJson,
      season: state.season,
      episode: state.episode,
      episodeName: state.episodeName,
      positionSec: state.positionSec,
      playing: state.playing,
      rate: state.rate,
      subDelay: state.subDelay,
      seq: ++_seq,
      atMs: now,
      updatedBy: myDisplayName,
    );
    final updated = room.copyWith(watch: next, updatedAtMs: now);
    current.value = updated;
    _roomById[updated.id] = updated;
    _emitRooms();

    final payload = {'roomId': room.id, 'watch': next.toJson()};
    await _fanOut(room, '/v1/party/sync', payload);
  }

  Future<void> stopWatching() async {
    final room = current.value;
    if (room == null || !room.canControl(myDeviceId)) return;
    final updated = room.copyWith(
      clearWatch: true,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    current.value = updated;
    _roomById[updated.id] = updated;
    _emitRooms();
    await _fanOut(room, '/v1/party/sync', {'roomId': room.id, 'watch': null});
  }

  Future<void> sendChat(String text) async {
    final room = current.value;
    final body = text.trim();
    if (room == null || body.isEmpty) return;
    final msg = LanPartyChatMessage(
      id: 'm-${LanSyncCrypto.randomHex(8)}',
      senderId: myDeviceId,
      senderName: myDisplayName,
      body: body,
      atMs: DateTime.now().millisecondsSinceEpoch,
    );
    _appendChat(msg);
    await _fanOut(room, '/v1/party/chat', {'roomId': room.id, 'msg': msg.toJson()});
  }

  void _appendChat(LanPartyChatMessage msg) {
    if (!_seenChatIds.add(msg.id)) return;
    final next = [...chat.value, msg];
    if (next.length > _maxChat) next.removeRange(0, next.length - _maxChat);
    chat.value = next;
  }

  Future<void> _broadcastRoom(LanPartyRoom room) async {
    if (!node.config.value.paired) return;
    final payload = {'room': room.toJson()};
    for (final p in node.peers.value) {
      unawaited(
        node.signedPost(p, '/v1/party/room', payload).catchError((Object e) {
          debugPrint('LanWatchParty room announce failed for ${p.deviceName}: $e');
          return <String, dynamic>{};
        }),
      );
    }
  }

  Future<void> _fanOut(LanPartyRoom room, String path, Map<String, dynamic> body) async {
    if (!node.config.value.paired) return;
    if (room.isHost(myDeviceId)) {
      for (final m in room.members) {
        if (m.deviceId == myDeviceId) continue;
        final peer = _peerById(m.deviceId);
        if (peer == null) continue;
        unawaited(
          node.signedPost(peer, path, body).catchError((Object _) => <String, dynamic>{}),
        );
      }
    } else {
      final host = _peerById(room.hostDeviceId);
      if (host != null) {
        unawaited(
          node.signedPost(host, path, body).catchError((Object _) => <String, dynamic>{}),
        );
      }
    }
  }

  Future<void> _handleRoom(HttpRequest req, List<int> bodyBytes, String senderId) async {
    final j = _decode(bodyBytes);
    final room = LanPartyRoom.fromJson(j?['room']);
    if (room == null) {
      await _json(req.response, HttpStatus.badRequest, {'error': 'Invalid room'});
      return;
    }
    _roomById[room.id] = room.copyWith(updatedAtMs: DateTime.now().millisecondsSinceEpoch);
    if (current.value?.id == room.id && !room.isHost(myDeviceId)) {
      current.value = room;
    }
    _emitRooms();
    await _json(req.response, HttpStatus.ok, {'ok': true});
  }

  Future<void> _handleJoin(HttpRequest req, List<int> bodyBytes, String senderId) async {
    final j = _decode(bodyBytes);
    final roomId = '${j?['roomId'] ?? ''}';
    final member = LanPartyMember.fromJson(j?['member']);
    final room = current.value;
    if (room == null || room.id != roomId || !room.isHost(myDeviceId) || member == null) {
      await _json(req.response, HttpStatus.notFound, {'error': 'Room not found'});
      return;
    }
    final nextMembers = [
      for (final m in room.members)
        if (m.deviceId != member.deviceId) m,
      member,
    ];
    final updated = room.copyWith(
      members: nextMembers,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    current.value = updated;
    _roomById[updated.id] = updated;
    _emitRooms();
    unawaited(_broadcastRoom(updated));
    await _json(req.response, HttpStatus.ok, {
      'ok': true,
      'room': updated.toJson(),
      'chat': [for (final c in chat.value) c.toJson()],
    });
  }

  Future<void> _handleLeave(HttpRequest req, List<int> bodyBytes, String senderId) async {
    final j = _decode(bodyBytes);
    final roomId = '${j?['roomId'] ?? ''}';
    final devId = '${j?['devId'] ?? senderId}';
    final closed = j?['closed'] == true;
    if (closed) {
      _roomById.remove(roomId);
      if (current.value?.id == roomId) {
        current.value = null;
        chat.value = const [];
        _seenChatIds.clear();
      }
      _emitRooms();
      await _json(req.response, HttpStatus.ok, {'ok': true});
      return;
    }
    final room = current.value;
    if (room != null && room.id == roomId && room.isHost(myDeviceId)) {
      final updated = room.copyWith(
        members: room.members.where((m) => m.deviceId != devId).toList(),
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      current.value = updated;
      _roomById[updated.id] = updated;
      _emitRooms();
      unawaited(_broadcastRoom(updated));
    }
    await _json(req.response, HttpStatus.ok, {'ok': true});
  }

  Future<void> _handleSync(HttpRequest req, List<int> bodyBytes, String senderId) async {
    final j = _decode(bodyBytes);
    final roomId = '${j?['roomId'] ?? ''}';
    final room = current.value;
    if (room == null || room.id != roomId) {
      await _json(req.response, HttpStatus.ok, {'ok': false});
      return;
    }
    final rawWatch = j?['watch'];
    if (rawWatch == null) {
      current.value = room.copyWith(
        clearWatch: true,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      await _json(req.response, HttpStatus.ok, {'ok': true});
      return;
    }
    final incoming = LanWatchState.fromJson(rawWatch);
    if (incoming == null || incoming.seq < _seq) {
      await _json(req.response, HttpStatus.ok, {'ok': true, 'stale': true});
      return;
    }
    _seq = incoming.seq;
    final updated = room.copyWith(
      watch: incoming,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    current.value = updated;
    _roomById[updated.id] = updated;
    _emitRooms();
    _remoteSync.add(incoming);
    // If we're the host relaying a member's control change, fan it out to everyone else.
    if (room.isHost(myDeviceId) && room.everyoneControls && senderId != myDeviceId) {
      for (final m in room.members) {
        if (m.deviceId == myDeviceId || m.deviceId == senderId) continue;
        final peer = _peerById(m.deviceId);
        if (peer == null) continue;
        unawaited(
          node.signedPost(peer, '/v1/party/sync', {
            'roomId': room.id,
            'watch': incoming.toJson(),
          }).catchError((Object _) => <String, dynamic>{}),
        );
      }
    }
    await _json(req.response, HttpStatus.ok, {'ok': true});
  }

  Future<void> _handleChat(HttpRequest req, List<int> bodyBytes, String senderId) async {
    final j = _decode(bodyBytes);
    final roomId = '${j?['roomId'] ?? ''}';
    final msg = LanPartyChatMessage.fromJson(j?['msg']);
    final room = current.value;
    if (room == null || room.id != roomId || msg == null) {
      await _json(req.response, HttpStatus.ok, {'ok': false});
      return;
    }
    _appendChat(msg);
    if (room.isHost(myDeviceId) && senderId != myDeviceId) {
      for (final m in room.members) {
        if (m.deviceId == myDeviceId || m.deviceId == senderId) continue;
        final peer = _peerById(m.deviceId);
        if (peer == null) continue;
        unawaited(
          node.signedPost(peer, '/v1/party/chat', {
            'roomId': room.id,
            'msg': msg.toJson(),
          }).catchError((Object _) => <String, dynamic>{}),
        );
      }
    }
    await _json(req.response, HttpStatus.ok, {'ok': true});
  }

  static Map<String, dynamic>? _decode(List<int> bytes) {
    try {
      final parsed = json.decode(utf8.decode(bytes));
      return parsed is Map ? Map<String, dynamic>.from(parsed) : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _json(HttpResponse res, int status, Map<String, Object?> body) async {
    res.statusCode = status;
    res.headers.contentType = ContentType.json;
    res.write(json.encode(body));
    await res.close();
  }
}
