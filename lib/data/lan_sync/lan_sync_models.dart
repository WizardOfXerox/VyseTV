import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import '../../core/lang.dart';

/// Persistent identity for this VyseTV installation on the local network.
class LanDeviceIdentity {
  const LanDeviceIdentity({
    required this.deviceId,
    required this.deviceName,
    required this.platform,
  });

  final String deviceId;
  final String deviceName;
  final String platform;

  LanDeviceIdentity copyWith({String? deviceName, String? platform}) => LanDeviceIdentity(
    deviceId: deviceId,
    deviceName: deviceName ?? this.deviceName,
    platform: platform ?? this.platform,
  );

  Map<String, Object?> toJson() => {
    'id': deviceId,
    'name': deviceName,
    'platform': platform,
  };

  static LanDeviceIdentity? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String) return null;
    final id = (j['id'] as String).trim();
    if (id.isEmpty) return null;
    return LanDeviceIdentity(
      deviceId: id,
      deviceName: '${j['name'] ?? 'VyseTV Device'}'.trim(),
      platform: '${j['platform'] ?? 'unknown'}'.trim(),
    );
  }
}

/// Metadata and mapping for user-togglable LAN Bubble sync categories.
class LanSyncCategory {
  const LanSyncCategory({
    required this.id,
    required String title,
    required String subtitle,
  }) : _title = title, _subtitle = subtitle;

  final String id;
  final String _title;
  String get title => tr(_title);
  final String _subtitle;
  String get subtitle => tr(_subtitle);
  String get english => _subtitle;
}

abstract final class LanSyncCategories {
  static const video = 'video';
  static const manga = 'manga';
  static const novels = 'novels';
  static const liveTv = 'live_tv';
  static const music = 'music';
  static const radio = 'radio';
  static const audiobooks = 'audiobooks';
  static const settings = 'settings';

  static const List<LanSyncCategory> all = [
    LanSyncCategory(
      id: video,
      title: 'Movies, TV Shows, Anime & Shorts',
      subtitle: 'Syncs Continue Watching progress, episode marks, resume timestamps & My List for films, shows, anime & Shorts. Offline downloads stay local.',
    ),
    LanSyncCategory(
      id: manga,
      title: 'Manga',
      subtitle: 'Syncs favorites, read chapters & page history, pinned sites, 18+ toggle & cross-source links. Downloaded chapters stay local.',
    ),
    LanSyncCategory(
      id: novels,
      title: 'Novels',
      subtitle: 'Syncs favorites, chapter & scroll progress, pinned sources, language filter & merged links. Cached chapters stay local.',
    ),
    LanSyncCategory(
      id: liveTv,
      title: 'Live TV & IPTV',
      subtitle: 'Syncs favorite channels, Xtream/MAC portals, M3U playlists, spotlight & channel grid settings.',
    ),
    LanSyncCategory(
      id: music,
      title: 'Music',
      subtitle: 'Syncs liked songs, custom & saved playlists, saved albums/artists & play history. Offline audio downloads stay local.',
    ),
    LanSyncCategory(
      id: radio,
      title: 'Radio',
      subtitle: 'Syncs favorite stations, custom streams (My Streams) & recently played stations.',
    ),
    LanSyncCategory(
      id: audiobooks,
      title: 'Audiobooks',
      subtitle: 'Syncs chapter positions, exact millisecond resume points, playback speed & recent books. Downloaded audio stays local.',
    ),
    LanSyncCategory(
      id: settings,
      title: 'App Settings & Addons',
      subtitle: 'Syncs theme, UI layout, player & subtitle defaults, source order, debrid/torrent/usenet prefs, addons & user-only mode. Profile/device names stay local.',
    ),
  ];

  static String categoryForKind(String kind) => switch (kind) {
    'progress' || 'mylist' => video,
    'manga_fav' || 'manga_read' || 'manga_sites' || 'manga_merged' => manga,
    'novel_fav' || 'novel_read' || 'novel_prefs' || 'novel_merged' => novels,
    'live_fav' || 'iptv_settings' || 'iptv_portals' || 'iptv_m3u' => liveTv,
    'music_like' || 'music_pl' || 'music_album' || 'music_artist' || 'music_savedpl' || 'music_history' => music,
    'radio_fav' || 'radio_custom' || 'radio_recents' => radio,
    'audiobooks' => audiobooks,
    'settings' => settings,
    _ => kind,
  };

  static bool isKindEnabled(String kind, Set<String> disabledCategories) =>
      !disabledCategories.contains(categoryForKind(kind));
}

/// Public VyseTV account identity shared inside a household LAN bubble.
/// Deliberately contains NO auth token, email, password, or session secret.
class LanAccountSummary {
  const LanAccountSummary({
    required this.id,
    this.username = '',
    this.name = '',
  });

  final String id;
  final String username;
  final String name;

  String get label {
    final cleanName = name.trim();
    if (cleanName.isNotEmpty) return cleanName;
    final cleanUser = username.trim();
    if (cleanUser.isNotEmpty) return '@$cleanUser';
    return id;
  }

  String get shortHandle {
    final cleanUser = username.trim();
    if (cleanUser.isNotEmpty) return '@$cleanUser';
    return label;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    if (username.trim().isNotEmpty) 'username': username.trim(),
    if (name.trim().isNotEmpty) 'name': name.trim(),
  };

  static LanAccountSummary? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = '${j['id'] ?? ''}'.trim();
    if (id.isEmpty) return null;
    return LanAccountSummary(
      id: id,
      username: '${j['username'] ?? ''}'.trim(),
      name: '${j['name'] ?? ''}'.trim(),
    );
  }

  /// Resolves the bubble ledger bucket key: account-scoped (`acct:<id>`) when signed in so
  /// two devices signed into the same account converge even if their local profile IDs differ,
  /// otherwise falls back to the local [profileId] (or `'default'`).
  static String bucketKeyFor({String? profileId, String? accountId}) {
    final acct = accountId?.trim() ?? '';
    if (acct.isNotEmpty) return 'acct:$acct';
    final prof = profileId?.trim() ?? '';
    return prof.isNotEmpty ? prof : 'default';
  }

  static bool isAccountBucket(String key) => key.startsWith('acct:') && key.length > 5;

  static String? accountIdFromBucket(String key) => isAccountBucket(key) ? key.substring(5) : null;
}

/// Persisted household LAN bubble membership and network settings (`device.lan.bubble`).
class LanBubbleConfig {
  const LanBubbleConfig({
    this.enabled = true,
    this.autoDiscovery = true,
    this.bubbleId = '',
    this.secretHex = '',
    this.pairedAtMs = 0,
    this.manualPeers = const [],
    this.preferredPort = 47832,
    this.disabledCategories = const {},
    this.selectiveSync = true,
    this.backgroundSync = false,
  });

  final bool enabled;
  final bool autoDiscovery;
  final String bubbleId;
  final String secretHex;
  final int pairedAtMs;
  final List<String> manualPeers;
  final int preferredPort;
  final Set<String> disabledCategories;

  /// When true (Netflix-style), this device only requests and stores sync buckets for profiles
  /// and accounts present on this device (plus the household account login directory).
  final bool selectiveSync;

  /// When true on Android, keeps a quiet `dataSync` foreground service alive while paired.
  final bool backgroundSync;

  bool get paired => bubbleId.isNotEmpty && secretHex.length >= 32;

  LanBubbleConfig copyWith({
    bool? enabled,
    bool? autoDiscovery,
    String? bubbleId,
    String? secretHex,
    int? pairedAtMs,
    List<String>? manualPeers,
    int? preferredPort,
    Set<String>? disabledCategories,
    bool? selectiveSync,
    bool? backgroundSync,
  }) => LanBubbleConfig(
    enabled: enabled ?? this.enabled,
    autoDiscovery: autoDiscovery ?? this.autoDiscovery,
    bubbleId: bubbleId ?? this.bubbleId,
    secretHex: secretHex ?? this.secretHex,
    pairedAtMs: pairedAtMs ?? this.pairedAtMs,
    manualPeers: manualPeers ?? this.manualPeers,
    preferredPort: preferredPort ?? this.preferredPort,
    disabledCategories: disabledCategories ?? this.disabledCategories,
    selectiveSync: selectiveSync ?? this.selectiveSync,
    backgroundSync: backgroundSync ?? this.backgroundSync,
  );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'autoDiscovery': autoDiscovery,
    'bubbleId': bubbleId,
    'secretHex': secretHex,
    'pairedAtMs': pairedAtMs,
    'manualPeers': manualPeers,
    'preferredPort': preferredPort,
    if (disabledCategories.isNotEmpty) 'disabledCategories': (disabledCategories.toList()..sort()),
    if (!selectiveSync) 'selectiveSync': false,
    if (backgroundSync) 'backgroundSync': true,
  };

  static LanBubbleConfig fromJson(Object? j) {
    if (j is! Map) return const LanBubbleConfig();
    return LanBubbleConfig(
      enabled: j['enabled'] != false,
      autoDiscovery: j['autoDiscovery'] != false,
      bubbleId: '${j['bubbleId'] ?? ''}'.trim(),
      secretHex: '${j['secretHex'] ?? ''}'.trim(),
      pairedAtMs: (j['pairedAtMs'] as num?)?.toInt() ?? 0,
      manualPeers: j['manualPeers'] is List
          ? [for (final p in j['manualPeers'] as List) if ('$p'.trim().isNotEmpty) '$p'.trim()]
          : const [],
      preferredPort: ((j['preferredPort'] as num?)?.toInt() ?? 47832).clamp(1024, 65535),
      disabledCategories: j['disabledCategories'] is List
          ? {for (final c in j['disabledCategories'] as List) if ('$c'.trim().isNotEmpty) '$c'.trim()}
          : const {},
      selectiveSync: j['selectiveSync'] != false,
      backgroundSync: j['backgroundSync'] == true,
    );
  }
}

/// Paired or discovered VyseTV peer on the local network.
class LanPeerInfo {
  const LanPeerInfo({
    required this.deviceId,
    required this.deviceName,
    required this.platform,
    required this.host,
    required this.port,
    required this.bubbleId,
    this.lamport = 0,
    this.lastSeenMs = 0,
    this.lastSyncedMs = 0,
    this.clockOffsetMs = 0,
    this.manual = false,
    this.status,
    this.account,
  });

  final String deviceId;
  final String deviceName;
  final String platform;
  final String host;
  final int port;
  final String bubbleId;
  final int lamport;
  final int lastSeenMs;
  final int lastSyncedMs;
  final int clockOffsetMs;
  final bool manual;

  /// Optional metadata published by the peer (e.g. active playback presence for handoff).
  final Map<String, dynamic>? status;

  /// Optional public account identity currently signed in on this peer (never contains tokens).
  final LanAccountSummary? account;

  String get endpoint => '$host:$port';
  Uri get baseUri => Uri.parse('http://$host:$port');

  bool isOnline(int nowMs, {Duration ttl = const Duration(seconds: 25)}) =>
      lastSeenMs > 0 && (nowMs - lastSeenMs).abs() <= ttl.inMilliseconds;

  LanPeerInfo copyWith({
    String? deviceName,
    String? platform,
    String? host,
    int? port,
    int? lamport,
    int? lastSeenMs,
    int? lastSyncedMs,
    int? clockOffsetMs,
    bool? manual,
    Map<String, dynamic>? status,
    LanAccountSummary? account,
    bool clearAccount = false,
  }) => LanPeerInfo(
    deviceId: deviceId,
    deviceName: deviceName ?? this.deviceName,
    platform: platform ?? this.platform,
    host: host ?? this.host,
    port: port ?? this.port,
    bubbleId: bubbleId,
    lamport: lamport ?? this.lamport,
    lastSeenMs: lastSeenMs ?? this.lastSeenMs,
    lastSyncedMs: lastSyncedMs ?? this.lastSyncedMs,
    clockOffsetMs: clockOffsetMs ?? this.clockOffsetMs,
    manual: manual ?? this.manual,
    status: status ?? this.status,
    account: clearAccount ? null : (account ?? this.account),
  );
}

/// Paired household bubble discovered passively over UDP on the same LAN.
class NearbyBubbleBeacon {
  const NearbyBubbleBeacon({
    required this.bubbleId,
    required this.deviceId,
    required this.deviceName,
    required this.platform,
    required this.host,
    required this.port,
    this.inviteOpen = false,
    this.lastSeenMs = 0,
  });

  final String bubbleId;
  final String deviceId;
  final String deviceName;
  final String platform;
  final String host;
  final int port;
  final bool inviteOpen;
  final int lastSeenMs;

  String get endpoint => '$host:$port';

  bool isOnline(int nowMs, {Duration ttl = const Duration(seconds: 25)}) =>
      lastSeenMs > 0 && (nowMs - lastSeenMs).abs() <= ttl.inMilliseconds;
}

/// Unpaired VyseTV device listening on the same Wi-Fi/LAN that can receive a 1-tap bubble invite.
class UnpairedLanDevice {
  const UnpairedLanDevice({
    required this.deviceId,
    required this.deviceName,
    required this.platform,
    required this.host,
    required this.port,
    this.lastSeenMs = 0,
  });

  final String deviceId;
  final String deviceName;
  final String platform;
  final String host;
  final int port;
  final int lastSeenMs;

  String get endpoint => '$host:$port';

  bool isOnline(int nowMs, {Duration ttl = const Duration(seconds: 25)}) =>
      lastSeenMs > 0 && (nowMs - lastSeenMs).abs() <= ttl.inMilliseconds;
}

/// Active short-lived 6-digit numeric invite window opened on an already-paired device.
class LanPairPinSession {
  const LanPairPinSession({
    required this.pin,
    required this.token,
    required this.expiresAtMs,
    this.remainingAttempts = 5,
  });

  final String pin;
  final LanPairingToken token;
  final int expiresAtMs;
  final int remainingAttempts;

  String get formattedPin => pin.length == 6 ? '${pin.substring(0, 3)} ${pin.substring(3)}' : pin;

  bool isExpired(int nowMs) => nowMs >= expiresAtMs || remainingAttempts <= 0;

  LanPairPinSession copyWith({int? remainingAttempts}) => LanPairPinSession(
    pin: pin,
    token: token,
    expiresAtMs: expiresAtMs,
    remainingAttempts: remainingAttempts ?? this.remainingAttempts,
  );
}

/// Incoming 1-tap household bubble invite awaiting explicit TV/device confirmation.
class PendingBubbleOffer {
  const PendingBubbleOffer({
    required this.senderDeviceId,
    required this.senderDeviceName,
    required this.senderPlatform,
    required this.senderHost,
    required this.confirmCode,
    required this.token,
    required this.expiresAtMs,
  });

  final String senderDeviceId;
  final String senderDeviceName;
  final String senderPlatform;
  final String senderHost;
  final String confirmCode;
  final LanPairingToken token;
  final int expiresAtMs;

  bool isExpired(int nowMs) => nowMs >= expiresAtMs;
}

/// Ephemeral local web pairing page hosted by an unpaired TV/device so a phone camera can push an invite.
class WebPairSession {
  const WebPairSession({
    required this.code,
    required this.url,
    required this.expiresAtMs,
    this.remainingAttempts = 5,
  });

  final String code;
  final String url;
  final int expiresAtMs;
  final int remainingAttempts;

  String get formattedCode => code.length == 6 ? '${code.substring(0, 3)} ${code.substring(3)}' : code;

  bool isExpired(int nowMs) => nowMs >= expiresAtMs || remainingAttempts <= 0;

  WebPairSession copyWith({int? remainingAttempts}) => WebPairSession(
    code: code,
    url: url,
    expiresAtMs: expiresAtMs,
    remainingAttempts: remainingAttempts ?? this.remainingAttempts,
  );
}

/// One replicated sync entry or deletion tombstone scoped to `(profileId, kind, key)`.
class LanSyncRecord {
  const LanSyncRecord({
    required this.profileId,
    required this.kind,
    required this.key,
    required this.data,
    required this.updatedMs,
    required this.lamport,
    required this.deviceId,
    this.deleted = false,
    this.hash = 0,
  });

  final String profileId;
  final String kind;
  final String key;
  final Map<String, dynamic> data;
  final int updatedMs;
  final int lamport;
  final String deviceId;
  final bool deleted;
  final int hash;

  String get compositeKey => '$profileId/$kind/$key';

  Map<String, Object?> toJson() => {
    'p': profileId,
    'k': kind,
    'key': key,
    if (!deleted) 'd': data,
    'u': updatedMs,
    'l': lamport,
    'dev': deviceId,
    if (deleted) 'del': true,
    'h': hash,
  };

  static LanSyncRecord? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final profileId = '${raw['p'] ?? ''}'.trim();
    final kind = '${raw['k'] ?? ''}'.trim();
    final key = '${raw['key'] ?? ''}'.trim();
    if (profileId.isEmpty || kind.isEmpty || key.isEmpty) return null;
    final deleted = raw['del'] == true;
    final data = !deleted && raw['d'] is Map ? Map<String, dynamic>.from(raw['d'] as Map) : const <String, dynamic>{};
    return LanSyncRecord(
      profileId: profileId,
      kind: kind,
      key: key,
      data: data,
      updatedMs: (raw['u'] as num?)?.toInt() ?? 0,
      lamport: (raw['l'] as num?)?.toInt() ?? 0,
      deviceId: '${raw['dev'] ?? ''}',
      deleted: deleted,
      hash: (raw['h'] as num?)?.toInt() ?? (deleted ? 0 : LanSyncCrypto.canonicalHash(data)),
    );
  }
}

/// Parsed bubble pairing invite token (`vysetv://bubble?...` or JSON string).
class LanPairingToken {
  const LanPairingToken({
    required this.bubbleId,
    required this.secretHex,
    this.host,
    this.port,
    this.deviceName,
  });

  final String bubbleId;
  final String secretHex;
  final String? host;
  final int? port;
  final String? deviceName;

  String encode() => Uri(
    scheme: 'vysetv',
    host: 'bubble',
    queryParameters: {
      'id': bubbleId,
      'k': secretHex,
      if (host != null && host!.isNotEmpty) 'h': host!,
      if (port != null && port! > 0) 'p': '$port',
      if (deviceName != null && deviceName!.isNotEmpty) 'n': deviceName!,
    },
  ).toString();

  static LanPairingToken? parse(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return null;
    if (s.startsWith('{')) {
      try {
        final m = json.decode(s) as Map;
        final id = '${m['id'] ?? ''}'.trim();
        final k = '${m['k'] ?? ''}'.trim();
        if (id.isEmpty || !LanSyncCrypto.isValidSecretHex(k)) return null;
        return LanPairingToken(
          bubbleId: id,
          secretHex: k,
          host: m['h'] is String ? m['h'] as String : null,
          port: (m['p'] as num?)?.toInt(),
          deviceName: m['n'] is String ? m['n'] as String : null,
        );
      } catch (_) {
        return null;
      }
    }
    final uri = Uri.tryParse(s);
    if (uri == null || uri.scheme != 'vysetv' || uri.host != 'bubble') return null;
    final id = (uri.queryParameters['id'] ?? '').trim();
    final k = (uri.queryParameters['k'] ?? '').trim();
    if (id.isEmpty || !LanSyncCrypto.isValidSecretHex(k)) return null;
    return LanPairingToken(
      bubbleId: id,
      secretHex: k,
      host: uri.queryParameters['h'],
      port: int.tryParse(uri.queryParameters['p'] ?? ''),
      deviceName: uri.queryParameters['n'],
    );
  }
}

/// Cryptographic signing, canonical hashing, and bubble secret helpers.
abstract final class LanSyncCrypto {
  static String generateDeviceId([Random? rng]) => randomHex(12, rng);

  static String generateSecretHex([Random? rng]) => randomHex(32, rng);

  static String generateDigits(int length, [Random? rng]) {
    final r = rng ?? Random.secure();
    return List.generate(length, (_) => r.nextInt(10).toString()).join();
  }

  static String randomHex(int byteCount, [Random? rng]) {
    final r = rng ?? Random.secure();
    final bytes = [for (var i = 0; i < byteCount; i++) r.nextInt(256)];
    return [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')].join();
  }

  static bool isValidSecretHex(String hex) =>
      RegExp(r'^[0-9a-fA-F]{32,128}$').hasMatch(hex.trim());

  static String deriveBubbleId(String secretHex) {
    final digest = sha256.convert(utf8.encode('vyse-lan-bubble-v1:$secretHex')).bytes;
    return [for (final b in digest.take(8)) b.toRadixString(16).padLeft(2, '0')].join();
  }

  static List<int> _hexBytes(String hex) {
    final clean = hex.trim();
    final out = <int>[];
    for (var i = 0; i + 1 < clean.length; i += 2) {
      out.add(int.parse(clean.substring(i, i + 2), radix: 16));
    }
    return out;
  }

  /// Produces an HMAC-SHA256 hex tag covering method, request path, timestamp, nonce, and body.
  static String signRequest({
    required String secretHex,
    required String method,
    required String path,
    required int tsMs,
    required String nonce,
    required List<int> bodyBytes,
  }) {
    final key = _hexBytes(secretHex);
    final bodyDigest = sha256.convert(bodyBytes).toString();
    final canonical = '${method.toUpperCase()}\n$path\n$tsMs\n$nonce\n$bodyDigest';
    return Hmac(sha256, key).convert(utf8.encode(canonical)).toString();
  }

  /// Constant-time HMAC verification with replay window enforcement.
  static bool verifyRequest({
    required String secretHex,
    required String method,
    required String path,
    required int tsMs,
    required String nonce,
    required List<int> bodyBytes,
    required String signatureHex,
    required int nowMs,
    Duration maxSkew = const Duration(minutes: 10),
  }) {
    if (!isValidSecretHex(secretHex) || nonce.length < 8) return false;
    if ((nowMs - tsMs).abs() > maxSkew.inMilliseconds) return false;
    final expected = signRequest(
      secretHex: secretHex,
      method: method,
      path: path,
      tsMs: tsMs,
      nonce: nonce,
      bodyBytes: bodyBytes,
    );
    return constantTimeEquals(expected.toLowerCase(), signatureHex.trim().toLowerCase());
  }

  static bool constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  /// Deterministic FNV-1a canonical JSON fingerprint (key order normalized).
  static int canonicalHash(Map<String, dynamic> data) {
    final s = json.encode(_canon(data));
    var h = 0x811c9dc5;
    for (final c in utf8.encode(s)) {
      h = ((h ^ c) * 0x01000193) & 0xFFFFFFFF;
    }
    return h;
  }

  static Object? _canon(Object? v) {
    if (v is Map) {
      final keys = v.keys.map((k) => '$k').toList()..sort();
      return {for (final k in keys) k: _canon(v[k])};
    }
    if (v is List) return v.map(_canon).toList();
    if (v is double && v == v.roundToDouble() && v.abs() < 1e15) return v.toInt();
    return v;
  }
}
