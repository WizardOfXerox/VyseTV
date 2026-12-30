// KOReader progress sync (`kosync`) client modeled after Caye's Kobo / KOReader sync support.
// Uses the standard KOReader HTTP API:
// - Auth headers: `x-auth-user`, `x-auth-key` (lowercase MD5 hex of password), `Accept: application/vnd.koreader.v1+json`
// - Push: `PUT /syncs/progress`
// - Pull: `GET /syncs/progress/{document}`

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

/// Connection settings for a KOReader `kosync`-compatible server.
class KoReaderConfig {
  const KoReaderConfig({
    this.serverUrl = 'https://sync.koreader.rocks',
    required this.username,
    required this.password,
    this.deviceName = 'VyseTV',
    this.deviceId = 'vysetv-client',
  });

  final String serverUrl;
  final String username;
  final String password;
  final String deviceName;
  final String deviceId;

  String get normalizedBase {
    final trimmed = serverUrl.trim();
    return trimmed.endsWith('/') ? trimmed.substring(0, trimmed.length - 1) : trimmed;
  }

  Map<String, String> authHeaders() => {
        'x-auth-user': username,
        'x-auth-key': koreaderPasswordHash(password),
        'Accept': 'application/vnd.koreader.v1+json',
        'Content-Type': 'application/json',
      };
}

/// Computes the standard lowercase MD5 key KOReader servers expect in `x-auth-key`.
String koreaderPasswordHash(String password) => md5.convert(utf8.encode(password)).toString();

/// Computes a deterministic document digest for matching books across devices.
String koreaderDocumentDigest(List<int> bytes) => md5.convert(bytes).toString();

/// Progress record exchanged with a `kosync` server.
class KoReaderProgress {
  const KoReaderProgress({
    required this.document,
    required this.progress,
    required this.percentage,
    required this.device,
    this.deviceId,
    this.timestamp,
  });

  final String document;
  final String progress; // e.g. XPointer / chapter position
  final double percentage; // 0.0 .. 1.0
  final String device;
  final String? deviceId;
  final int? timestamp;

  Map<String, Object?> toJson() => {
        'document': document,
        'progress': progress,
        'percentage': percentage.clamp(0.0, 1.0),
        'device': device,
        if (deviceId != null) 'device_id': deviceId,
      };

  static KoReaderProgress? fromJson(String jsonBody, {required String fallbackDocument}) {
    final decoded = jsonDecode(jsonBody);
    if (decoded is! Map) return null;
    final pct = (decoded['percentage'] as num?)?.toDouble();
    final prog = decoded['progress']?.toString();
    if (pct == null || prog == null) return null;
    return KoReaderProgress(
      document: (decoded['document']?.toString() ?? '').isNotEmpty ? decoded['document'].toString() : fallbackDocument,
      progress: prog,
      percentage: pct.clamp(0.0, 1.0),
      device: decoded['device']?.toString() ?? '',
      deviceId: decoded['device_id']?.toString(),
      timestamp: (decoded['timestamp'] as num?)?.toInt(),
    );
  }
}

/// Client for pushing and pulling reading progress with KOReader / `kosync` servers.
class KoReaderSyncClient {
  KoReaderSyncClient(this.config, {http.Client? client}) : _client = client ?? http.Client();

  final KoReaderConfig config;
  final http.Client _client;

  Future<bool> pushProgress({
    required String document,
    required String progress,
    required double percentage,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final uri = Uri.parse('${config.normalizedBase}/syncs/progress');
    final body = KoReaderProgress(
      document: document,
      progress: progress,
      percentage: percentage,
      device: config.deviceName,
      deviceId: config.deviceId,
    ).toJson();
    final res = await _client
        .put(uri, headers: config.authHeaders(), body: jsonEncode(body))
        .timeout(timeout);
    return res.statusCode >= 200 && res.statusCode < 300;
  }

  Future<KoReaderProgress?> pullProgress(
    String document, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final uri = Uri.parse('${config.normalizedBase}/syncs/progress/${Uri.encodeComponent(document)}');
    final res = await _client.get(uri, headers: config.authHeaders()).timeout(timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) return null;
    return KoReaderProgress.fromJson(res.body, fallbackDocument: document);
  }

  void close() => _client.close();
}
