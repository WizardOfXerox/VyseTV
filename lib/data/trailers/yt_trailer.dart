// A trailer's address, so it plays in VyseTV's own player.
//
// TMDB and AniList name a trailer by its YouTube id. YouTube's own apps ask one address (the
// "InnerTube" player call) what a video can be played from; this asks it the same way, as the
// upstream app does: the video's page once for the key and the visitor id it gives any browser,
// then the visionOS, Android and iOS apps' questions in that order. The first answer is a stream
// in every size up to 1080p with its sound. When YouTube wants to know that nobody here is a bot
// it is left at that: the trailer opens on YouTube instead.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../mpv/mpv.dart' show Media;
import '../net.dart';
import '../playback/stream_proxy.dart';

/// Where a trailer plays from. [hls]: a playlist of every size, not one file.
typedef TrailerStream = ({String url, bool hls, Map<String, String> headers});

class _Client {
  const _Client(this.id, this.name, this.version, this.agent, this.context);
  final int id;
  final String name, version, agent;
  final Map<String, Object> context;
}

abstract final class YtTrailer {
  static const _page = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  static const _clients = [
    _Client(101, 'VISIONOS', '1.02', 'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15', {
      'deviceMake': 'Apple',
      'deviceModel': 'RealityDevice17,1',
      'osName': 'visionOS',
      'osVersion': '26.5.23O471',
    }),
    _Client(3, 'ANDROID', '20.10.35', 'com.google.android.youtube/20.10.35 (Linux; U; Android 14; en_US) gzip', {
      'osName': 'Android',
      'osVersion': '14',
      'platform': 'MOBILE',
      'androidSdkVersion': 34,
    }),
    _Client(5, 'IOS', '20.10.1', 'com.google.ios.youtube/20.10.1 (iPhone16,2; U; CPU iOS 17_4 like Mac OS X)', {
      'deviceModel': 'iPhone16,2',
      'osName': 'iPhone',
      'osVersion': '17.4.0.21E219',
      'platform': 'MOBILE',
    }),
  ];

  /// Tests: answers in place of YouTube.
  @visibleForTesting
  static Future<(int, String)> Function(String method, Uri url, Map<String, String> headers, String? body)? debugHttp;

  static final _found = <String, (DateTime, TrailerStream)>{};
  static final _refused = <String>{}, _empty = <String>{};
  static ({String key, String? visitor, DateTime at})? _config;

  /// Whether YouTube itself said, last time it was asked, that [id] doesn't play here: taken down,
  /// or not shown in this country. Its own page has nothing else to show.
  static bool refused(String id) => _refused.contains(id);

  /// Whether YouTube answered about [id] and gave nothing to play: [refused], for a signed-in
  /// account's age only, or with no stream. That is this one trailer's; the next may well play.
  static bool empty(String id) => _empty.contains(id);

  @visibleForTesting
  static void debugReset() {
    _found.clear();
    _refused.clear();
    _empty.clear();
    _config = null;
  }

  /// [id]'s stream, or null when there is none to be had.
  static Future<TrailerStream?> of(String id) async {
    if (!RegExp(r'^[A-Za-z0-9_-]{6,20}$').hasMatch(id)) return null;
    final kept = _found[id];
    // (an address holds for six hours)
    if (kept != null && DateTime.now().difference(kept.$1) < const Duration(hours: 4)) return kept.$2;
    try {
      final c = await _ask(id);
      if (c == null) return null;
      TrailerStream? file;
      var no = 0, answers = 0;
      for (final client in _clients) {
        final (status, text) = await _send('POST', Uri.https('www.youtube.com', '/youtubei/v1/player', {'key': c.key}), {
          'Content-Type': 'application/json',
          'Origin': 'https://www.youtube.com',
          'User-Agent': client.agent,
          'X-YouTube-Client-Name': '${client.id}',
          'X-YouTube-Client-Version': client.version,
          'X-Goog-Visitor-Id': ?c.visitor,
        }, jsonEncode({
          'videoId': id,
          'contentCheckOk': true,
          'racyCheckOk': true,
          'context': {
            'client': {'clientName': client.name, 'clientVersion': client.version, ...client.context, 'hl': 'en', 'gl': 'US'},
          },
          'playbackContext': {
            'contentPlaybackContext': {'html5Preference': 'HTML5_PREF_WANTS'},
          },
        }));
        if (status != 200) continue;
        answers++;
        final r = read(text, client.agent);
        if (r == null) {
          if (RegExp(r'"status"\s*:\s*"(UNPLAYABLE|ERROR)"').hasMatch(text)) no++;
          continue;
        }
        if (r.hls) return _keep(id, r);
        file ??= r;
      }
      if (no == _clients.length) _refused.add(id);
      if (file == null && answers == _clients.length) _empty.add(id);
      return file == null ? null : _keep(id, file);
    } on _Checked {
      return null;
    } catch (e) {
      debugPrint('[YtTrailer] $id: $e');
      return null;
    }
  }

  /// The first of [ids] that plays here, and its stream; null when none of the first few does.
  static Future<(String, TrailerStream)?> firstOf(Iterable<String> ids) async {
    for (final id in ids.take(4)) {
      if (await of(id) case final s?) return (id, s);
      // (not a word about this one trailer: YouTube can't be asked, or wants to know who asks)
      if (!empty(id)) return null;
    }
    return null;
  }

  /// [s] in one size, at most [height] tall, with its sound, for a player that is to be quick:
  /// given all of them, mpv opens every one before it shows anything (19 seconds, against 1).
  static Future<Media> one(TrailerStream s, {int height = 1080}) async {
    if (!s.hls) return Media(s.url, headers: s.headers);
    final proxy = StreamProxy.instance..useHeaders(s.url, s.headers, exact: true);
    final all = await proxy.variants(s.url);
    var url = s.url;
    if (all.isNotEmpty) {
      final fits = all.where((v) => v.height <= height).toList();
      final best = (fits.isEmpty ? all : fits).reduce((a, b) => b.height > a.height ? b : a);
      url = StreamProxy.narrow(s.url, best.url);
    }
    return Media(await proxy.wrap(url));
  }

  static TrailerStream _keep(String id, TrailerStream s) {
    _found[id] = (DateTime.now(), s);
    if (_found.length > 40) _found.remove(_found.keys.first);
    return s;
  }

  /// The key and the visitor id on a video's page, kept for the day.
  static Future<({String key, String? visitor, DateTime at})?> _ask(String id) async {
    final now = DateTime.now(), kept = _config;
    if (kept != null && now.difference(kept.at) < const Duration(hours: 12)) return kept;
    final (status, page) = await _send('GET', Uri.https('www.youtube.com', '/watch', {'v': id, 'hl': 'en'}), {'User-Agent': _page, 'Accept-Language': 'en-US,en;q=0.9'}, null);
    if (status != 200) return null;
    final key = RegExp(r'"INNERTUBE_API_KEY":"([^"]+)"').firstMatch(page)?[1];
    if (key == null) return null;
    return _config = (key: key, visitor: RegExp(r'"VISITOR_DATA":"([^"]+)"').firstMatch(page)?[1], at: now);
  }

  /// What one answer gives: its playlist, else its best file with picture and sound in one.
  @visibleForTesting
  static TrailerStream? read(String text, String agent) {
    final j = jsonDecode(text);
    if (j is! Map) return null;
    final play = j['playabilityStatus'];
    if (play is Map && play['status'] != 'OK') {
      if (RegExp(r'\bbot\b', caseSensitive: false).hasMatch('${play['reason'] ?? ''}')) throw const _Checked();
      return null;
    }
    final s = j['streamingData'];
    if (s is! Map) return null;
    final headers = {'User-Agent': agent};
    if (s['hlsManifestUrl'] case final String url when url.startsWith('https://')) return (url: url, hls: true, headers: headers);
    Map<Object?, Object?>? best;
    for (final f in s['formats'] is List ? s['formats'] as List : const []) {
      if (f is! Map || f['url'] is! String) continue;
      if (best == null || ((f['height'] as num?) ?? 0) > ((best['height'] as num?) ?? 0)) best = f;
    }
    return best == null ? null : (url: best['url'] as String, hls: false, headers: headers);
  }

  static Future<(int, String)> _send(String method, Uri url, Map<String, String> headers, String? body) async {
    final hook = debugHttp;
    if (hook != null) return hook(method, url, headers, body);
    final r = await (method == 'POST' ? netClient.post(url, headers: headers, body: body) : netClient.get(url, headers: headers)).timeout(const Duration(seconds: 12));
    return (r.statusCode, utf8.decode(r.bodyBytes, allowMalformed: true));
  }
}

/// YouTube asked whether this is a bot: nobody else is asked.
class _Checked implements Exception {
  const _Checked();
}
