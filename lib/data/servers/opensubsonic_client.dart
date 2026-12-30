// OpenSubsonic / Subsonic REST API v1.16.1 client (compatible with Caye, Navidrome,
// Airsonic, Gonic, Symfonium/Feishin ecosystem).
// Uses salted MD5 token authentication (`t = md5(password + salt)`, `s = salt`) rather than
// sending plaintext passwords on the wire.

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

/// Connection settings for an OpenSubsonic / Subsonic music server.
class OpenSubsonicConfig {
  const OpenSubsonicConfig({
    required this.baseUrl,
    required this.username,
    required this.password,
    this.clientName = 'VyseTV',
    this.apiVersion = '1.16.1',
  });

  final String baseUrl;
  final String username;
  final String password;
  final String clientName;
  final String apiVersion;

  String get normalizedBase {
    final trimmed = baseUrl.trim();
    return trimmed.endsWith('/') ? trimmed.substring(0, trimmed.length - 1) : trimmed;
  }
}

/// Computes standard Subsonic salted MD5 auth parameters.
({String token, String salt}) buildSubsonicAuth(String password, {String? salt}) {
  final effectiveSalt = salt ?? _randomSalt();
  final digest = md5.convert(utf8.encode('$password$effectiveSalt')).toString();
  return (token: digest, salt: effectiveSalt);
}

String _randomSalt() {
  final rng = Random.secure();
  const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
  return List.generate(12, (_) => chars[rng.nextInt(chars.length)]).join();
}

/// Lightweight OpenSubsonic album record.
class SubsonicAlbum {
  const SubsonicAlbum({
    required this.id,
    required this.name,
    this.artist,
    this.year,
    this.coverArt,
    this.songCount = 0,
    this.durationSeconds = 0,
  });

  final String id;
  final String name;
  final String? artist;
  final int? year;
  final String? coverArt;
  final int songCount;
  final int durationSeconds;
}

/// Lightweight OpenSubsonic track record.
class SubsonicTrack {
  const SubsonicTrack({
    required this.id,
    required this.title,
    this.artist,
    this.album,
    this.albumId,
    this.trackNumber,
    this.durationSeconds = 0,
    this.coverArt,
    this.suffix,
    this.bitRate,
  });

  final String id;
  final String title;
  final String? artist;
  final String? album;
  final String? albumId;
  final int? trackNumber;
  final int durationSeconds;
  final String? coverArt;
  final String? suffix;
  final int? bitRate;
}

/// Parses the `subsonic-response` envelope, returning `null` if status != `'ok'`.
Map<String, dynamic>? parseSubsonicResponse(String jsonBody) {
  final decoded = jsonDecode(jsonBody);
  if (decoded is! Map<String, dynamic>) return null;
  final body = decoded['subsonic-response'];
  if (body is! Map<String, dynamic>) return null;
  if (body['status'] != 'ok') return null;
  return body;
}

/// Pure parser for `getAlbumList2` responses.
List<SubsonicAlbum> parseSubsonicAlbums(String jsonBody) {
  final body = parseSubsonicResponse(jsonBody);
  final list = body?['albumList2'] is Map ? (body!['albumList2'] as Map)['album'] : null;
  if (list is! List) return const [];
  return [
    for (final raw in list)
      if (raw is Map && raw['id'] != null)
        SubsonicAlbum(
          id: '${raw['id']}',
          name: '${raw['name'] ?? raw['title'] ?? ''}',
          artist: raw['artist']?.toString(),
          year: (raw['year'] as num?)?.toInt(),
          coverArt: raw['coverArt']?.toString(),
          songCount: (raw['songCount'] as num?)?.toInt() ?? 0,
          durationSeconds: (raw['duration'] as num?)?.toInt() ?? 0,
        ),
  ];
}

/// Pure parser for `getAlbum` tracks.
List<SubsonicTrack> parseSubsonicAlbumTracks(String jsonBody) {
  final body = parseSubsonicResponse(jsonBody);
  final album = body?['album'];
  final songs = album is Map ? album['song'] : null;
  if (songs is! List) return const [];
  return [
    for (final raw in songs)
      if (raw is Map && raw['id'] != null)
        SubsonicTrack(
          id: '${raw['id']}',
          title: '${raw['title'] ?? ''}',
          artist: raw['artist']?.toString(),
          album: raw['album']?.toString(),
          albumId: raw['albumId']?.toString(),
          trackNumber: (raw['track'] as num?)?.toInt(),
          durationSeconds: (raw['duration'] as num?)?.toInt() ?? 0,
          coverArt: raw['coverArt']?.toString(),
          suffix: raw['suffix']?.toString(),
          bitRate: (raw['bitRate'] as num?)?.toInt(),
        ),
  ];
}

/// Client for OpenSubsonic / Subsonic compatible servers (including Caye).
class OpenSubsonicClient {
  OpenSubsonicClient(this.config, {http.Client? client}) : _client = client ?? http.Client();

  final OpenSubsonicConfig config;
  final http.Client _client;

  Uri buildEndpoint(String method, [Map<String, String> extra = const {}]) {
    final auth = buildSubsonicAuth(config.password);
    final query = <String, String>{
      'u': config.username,
      't': auth.token,
      's': auth.salt,
      'v': config.apiVersion,
      'c': config.clientName,
      'f': 'json',
      ...extra,
    };
    return Uri.parse('${config.normalizedBase}/rest/$method.view').replace(queryParameters: query);
  }

  String streamUrl(String trackId, {int? maxBitRate, String? format}) => buildEndpoint(
        'stream',
        {
          'id': trackId,
          if (maxBitRate != null && maxBitRate > 0) 'maxBitRate': '$maxBitRate',
          if (format != null && format.isNotEmpty) 'format': format,
        },
      ).toString();

  String coverArtUrl(String coverId, {int size = 512}) =>
      buildEndpoint('getCoverArt', {'id': coverId, 'size': '$size'}).toString();

  Future<bool> ping({Duration timeout = const Duration(seconds: 8)}) async {
    try {
      final res = await _client.get(buildEndpoint('ping')).timeout(timeout);
      if (res.statusCode < 200 || res.statusCode >= 300) return false;
      return parseSubsonicResponse(res.body) != null;
    } catch (_) {
      return false;
    }
  }

  Future<List<SubsonicAlbum>> getAlbumList({
    String type = 'newest',
    int size = 30,
    int offset = 0,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final res = await _client
        .get(buildEndpoint('getAlbumList2', {
          'type': type,
          'size': '$size',
          'offset': '$offset',
        }))
        .timeout(timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) return const [];
    return parseSubsonicAlbums(res.body);
  }

  Future<List<SubsonicTrack>> getAlbumTracks(
    String albumId, {
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final res = await _client.get(buildEndpoint('getAlbum', {'id': albumId})).timeout(timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) return const [];
    return parseSubsonicAlbumTracks(res.body);
  }

  void close() => _client.close();
}
