import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../models/reels/reel_item.dart';
import '../net.dart';
import '../sources/addons.dart';
import '../sources/plugins/js_plugins.dart';

const _ua = 'VyseTV/1.0 (Android; Mobile)';
const _ytWebUa =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0.0.0 Safari/537.36';
const _ytVisionUa =
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15';
const _ytFallbackKey = 'AIzaSyAO_FJ2SlqU8Q4STEHLGCilw_Y9_11qcW8';

/// Contract for any VyseTV short-video feed source (built-in HTTP adapters or JS plugins).
abstract class ReelSource {
  String get id;
  String get name;
  String get badge;
  List<String> get categories;
  bool get supportsSearch;
  bool get supportsCreatorFeed;

  Future<ReelFeedPage> getFeed({required int page, String? cursor, String? category});

  Future<ReelFeedPage> searchFeed({
    required String query,
    required int page,
    String? cursor,
    String? category,
  }) => getFeed(page: page, cursor: cursor, category: category);

  Future<ReelFeedPage> creatorFeed({
    required String creator,
    required int page,
    String? cursor,
  }) async => const ReelFeedPage(items: [], hasNextPage: false);

  /// Optional lazy video URL resolver (FEED_CONTRACT v25 `AnimeFeedVideoResolverSource`).
  Future<ReelItem> resolvePlayable(ReelItem item) async => item;
}

/// YouTube Shorts (`gl: US`, `hl: en`): English-first vertical #shorts via Innertube search & VISIONOS HLS playback.
class YoutubeShortsReelSource extends ReelSource {
  static String? _apiKey;
  static String? _visitorData;
  static DateTime? _configAt;
  static Future<({String key, String? visitorData})>? _configFlight;
  static int _preferredClientIdx = 0;

  @override
  String get id => 'yt_shorts';

  @override
  String get name => 'YouTube Shorts';

  @override
  String get badge => 'Shorts';

  @override
  List<String> get categories => const ['Anime', 'Trending', 'Gaming', 'AMV', 'Comedy', 'Tech'];

  @override
  bool get supportsSearch => true;

  @override
  bool get supportsCreatorFeed => true;

  @override
  Future<ReelFeedPage> getFeed({required int page, String? cursor, String? category}) {
    final q = switch ((category ?? 'Anime').toLowerCase()) {
      'trending' => '#shorts viral trending',
      'gaming' => 'gaming clips #shorts',
      'amv' => 'anime amv edit #shorts',
      'comedy' => 'funny memes #shorts',
      'tech' => 'tech gadgets #shorts',
      _ => 'anime moments #shorts',
    };
    return _search(q, page: page, cursor: cursor);
  }

  @override
  Future<ReelFeedPage> searchFeed({
    required String query,
    required int page,
    String? cursor,
    String? category,
  }) {
    final clean = query.trim();
    if (clean.isEmpty) return getFeed(page: page, cursor: cursor, category: category);
    final q = clean.toLowerCase().contains('short') ? clean : '$clean #shorts';
    return _search(q, page: page, cursor: cursor);
  }

  @override
  Future<ReelFeedPage> creatorFeed({required String creator, required int page, String? cursor}) {
    final clean = creator.trim();
    if (clean.isEmpty) return Future.value(const ReelFeedPage(items: [], hasNextPage: false));
    return _search('$clean #shorts', page: page, cursor: cursor);
  }

  Future<({String key, String? visitorData})> _ensureConfig({bool blockIfCold = false}) async {
    final now = DateTime.now();
    if (_apiKey != null && _configAt != null && now.difference(_configAt!) < const Duration(hours: 2)) {
      return (key: _apiKey!, visitorData: _visitorData);
    }
    if (!blockIfCold) {
      _configFlight ??= _fetchConfig().whenComplete(() => _configFlight = null);
      return (key: _apiKey ?? _ytFallbackKey, visitorData: _visitorData);
    }
    return _configFlight ??= _fetchConfig().whenComplete(() => _configFlight = null);
  }

  Future<({String key, String? visitorData})> _fetchConfig() async {
    var key = _ytFallbackKey;
    String? vd;
    try {
      final res = await netClient
          .get(Uri.parse('https://www.youtube.com/'), headers: const {'User-Agent': _ytWebUa, 'Accept-Language': 'en-US,en;q=0.9'})
          .timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        final html = utf8.decode(res.bodyBytes, allowMalformed: true);
        final km = RegExp(r'"INNERTUBE_API_KEY"\s*:\s*"([^"]+)"').firstMatch(html);
        if (km != null) key = km.group(1)!;
        final vm = RegExp(r'"VISITOR_DATA"\s*:\s*"([^"]+)"').firstMatch(html);
        if (vm != null) vd = vm.group(1);
      }
    } catch (_) {}
    _apiKey = key;
    _visitorData = vd;
    _configAt = DateTime.now();
    return (key: key, visitorData: vd);
  }

  Future<ReelFeedPage> _search(String query, {required int page, String? cursor}) async {
    final cfg = await _ensureConfig();
    final body = {
      'context': {
        'client': {
          'clientName': 'WEB',
          'clientVersion': '2.20250217.03.00',
          'hl': 'en',
          'gl': 'US',
          if (cfg.visitorData != null) 'visitorData': cfg.visitorData,
        },
      },
      if (page > 1 && cursor != null && cursor.isNotEmpty) 'continuation': cursor else 'query': query,
    };
    final res = await netClient
        .post(
          Uri.parse('https://www.youtube.com/youtubei/v1/search?key=${cfg.key}'),
          headers: const {'Content-Type': 'application/json', 'User-Agent': _ytWebUa, 'Accept-Language': 'en-US,en;q=0.9'},
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 14));
    if (res.statusCode != 200) throw StateError('YouTube Shorts search returned HTTP ${res.statusCode}');
    return parseYoutubeSearchJson(jsonDecode(utf8.decode(res.bodyBytes)), page);
  }

  @visibleForTesting
  static ReelFeedPage parseYoutubeSearchJson(Object? root, int page) {
    final items = <ReelItem>[];
    final seen = <String>{};
    String? continuation;

    void walk(Object? node) {
      if (node is List) {
        for (final e in node) {
          walk(e);
        }
        return;
      }
      if (node is! Map) return;

      if (continuation == null && node['continuationCommand'] is Map) {
        final tok = '${(node['continuationCommand'] as Map)['token'] ?? ''}'.trim();
        if (tok.isNotEmpty) continuation = tok;
      }

      if (node['shortsLockupViewModel'] is Map) {
        final vm = node['shortsLockupViewModel'] as Map;
        final tap = vm['onTap'];
        final id = _deepVideoId(tap);
        if (id != null && seen.add(id)) {
          final meta = vm['overlayMetadata'] is Map ? vm['overlayMetadata'] as Map : const {};
          final title = _ytText(meta['primaryText']) ?? '${vm['accessibilityText'] ?? ''}'.split(',').first.trim();
          final poster = _ytThumb(vm['thumbnail']) ?? 'https://i.ytimg.com/vi/$id/hqdefault.jpg';
          items.add(ReelItem(
            id: 'yt_shorts:$id',
            ownId: id,
            sourceId: 'yt_shorts',
            sourceName: 'YouTube Shorts',
            videoUrl: '',
            posterUrl: poster,
            title: title,
            hasAudio: true,
            webUrl: 'https://www.youtube.com/shorts/$id',
            resolveRef: id,
          ));
        }
      }

      if (node['videoRenderer'] is Map) {
        final vr = node['videoRenderer'] as Map;
        final id = '${vr['videoId'] ?? ''}'.trim();
        final isShortUrl = '${(vr['navigationEndpoint'] as Map?)?['commandMetadata']?['webCommandMetadata']?['url'] ?? ''}'
            .contains('/shorts/');
        final durSec = _parseDurationSec(_ytText(vr['lengthText']));
        if (id.isNotEmpty && (isShortUrl || (durSec != null && durSec <= 120)) && seen.add(id)) {
          final title = _ytText(vr['title']) ?? '';
          final author = _ytText(vr['ownerText']) ?? _ytText(vr['shortBylineText']) ?? '';
          final poster = _ytThumb(vr['thumbnail']) ?? 'https://i.ytimg.com/vi/$id/hqdefault.jpg';
          items.add(ReelItem(
            id: 'yt_shorts:$id',
            ownId: id,
            sourceId: 'yt_shorts',
            sourceName: 'YouTube Shorts',
            videoUrl: '',
            posterUrl: poster,
            title: title,
            author: author,
            authorDisplay: author,
            durationSec: durSec,
            hasAudio: true,
            webUrl: 'https://www.youtube.com/shorts/$id',
            resolveRef: id,
          ));
        }
      }

      for (final v in node.values) {
        if (v is Map || v is List) walk(v);
      }
    }

    walk(root);
    return ReelFeedPage(
      items: items,
      hasNextPage: items.isNotEmpty && continuation != null,
      nextCursor: continuation,
    );
  }

  static String? _deepVideoId(Object? node) {
    if (node is Map) {
      if (node['videoId'] is String && RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(node['videoId'] as String)) {
        return node['videoId'] as String;
      }
      for (final v in node.values) {
        final found = _deepVideoId(v);
        if (found != null) return found;
      }
    } else if (node is List) {
      for (final v in node) {
        final found = _deepVideoId(v);
        if (found != null) return found;
      }
    }
    return null;
  }

  static String? _ytText(Object? obj) {
    if (obj is! Map) return null;
    if (obj['simpleText'] is String) return (obj['simpleText'] as String).trim();
    if (obj['content'] is String) return (obj['content'] as String).trim();
    if (obj['runs'] is List) {
      final joined = [for (final r in obj['runs'] as List) if (r is Map && r['text'] != null) '${r['text']}'].join().trim();
      return joined.isEmpty ? null : joined;
    }
    return null;
  }

  static String? _ytThumb(Object? obj) {
    if (obj is! Map) return null;
    final list = obj['thumbnails'] is List ? obj['thumbnails'] as List : (obj['sources'] is List ? obj['sources'] as List : null);
    if (list == null || list.isEmpty) return null;
    final last = list.last;
    if (last is Map && '${last['url'] ?? ''}'.startsWith('http')) return '${last['url']}';
    return null;
  }

  static double? _parseDurationSec(String? label) {
    if (label == null || label.isEmpty) return null;
    final parts = label.split(':').map((e) => int.tryParse(e.trim())).toList();
    if (parts.any((p) => p == null) || parts.isEmpty) return null;
    var total = 0;
    for (final p in parts) {
      total = total * 60 + p!;
    }
    return total.toDouble();
  }

  @override
  Future<ReelItem> resolvePlayable(ReelItem item) async {
    if (item.videoUrl.isNotEmpty) return item;
    final videoId = (item.resolveRef ?? item.ownId).trim();
    if (videoId.isEmpty) throw StateError('Missing YouTube Shorts videoId');
    final cfg = await _ensureConfig();
    final clients = [
      (
        ua: _ytVisionUa,
        ctx: {
          'clientName': 'VISIONOS',
          'clientVersion': '1.02',
          'deviceMake': 'Apple',
          'deviceModel': 'RealityDevice17,1',
          'osName': 'visionOS',
          'osVersion': '26.5.23O471',
          'hl': 'en',
          'gl': 'US',
        },
      ),
      (
        ua: 'com.google.ios.youtube/20.10.1 (iPhone16,2; U; CPU iOS 17_4 like Mac OS X)',
        ctx: {
          'clientName': 'IOS',
          'clientVersion': '20.10.1',
          'deviceModel': 'iPhone16,2',
          'osName': 'iPhone',
          'osVersion': '17.4.0.21E219',
          'platform': 'MOBILE',
          'hl': 'en',
          'gl': 'US',
        },
      ),
      (
        ua: 'com.google.android.youtube/20.10.35 (Linux; U; Android 14; en_US) gzip',
        ctx: {
          'clientName': 'ANDROID',
          'clientVersion': '20.10.35',
          'osName': 'Android',
          'osVersion': '14',
          'androidSdkVersion': 34,
          'platform': 'MOBILE',
          'hl': 'en',
          'gl': 'US',
        },
      ),
    ];

    final order = [
      for (var offset = 0; offset < clients.length; offset++) (_preferredClientIdx + offset) % clients.length,
    ];

    for (final ci in order) {
      final c = clients[ci];
      try {
        final res = await netClient
            .post(
              Uri.parse('https://www.youtube.com/youtubei/v1/player?key=${cfg.key}'),
              headers: {
                'Content-Type': 'application/json',
                'User-Agent': c.ua,
                if (cfg.visitorData != null) 'X-Goog-Visitor-Id': cfg.visitorData!,
              },
              body: jsonEncode({
                'context': {'client': c.ctx},
                'videoId': videoId,
                'contentCheckOk': true,
                'racyCheckOk': true,
              }),
            )
            .timeout(const Duration(seconds: 7));
        if (res.statusCode != 200) continue;
        final decoded = jsonDecode(utf8.decode(res.bodyBytes));
        final parsed = parsePlayerResponse(decoded, item, userAgent: c.ua);
        if (parsed != null) {
          _preferredClientIdx = ci;
          return parsed;
        }
      } catch (_) {}
    }
    throw StateError('Unable to resolve YouTube Shorts stream for $videoId');
  }

  /// Extracts progressive MP4 (`videoUrl`) and HLS (`videoUrlHd`) from an Innertube player payload.
  @visibleForTesting
  static ReelItem? parsePlayerResponse(Object? j, ReelItem item, {required String userAgent}) {
    if (j is! Map) return null;
    final sd = j['streamingData'];
    if (sd is! Map) return null;
    final vd = j['videoDetails'] is Map ? j['videoDetails'] as Map : const {};
    final author = '${vd['author'] ?? item.author}'.trim();
    final title = '${vd['title'] ?? item.title}'.trim();

    final hls = '${sd['hlsManifestUrl'] ?? ''}'.trim();
    final fmts = sd['formats'] is List
        ? (sd['formats'] as List)
              .whereType<Map>()
              .where((f) => '${f['url'] ?? ''}'.startsWith('http'))
              .toList()
        : const <Map>[];

    if (fmts.isNotEmpty) {
      final baseUrl = '${fmts.first['url']}';
      final hdUrl = hls.startsWith('http') ? hls : (fmts.length > 1 ? '${fmts.last['url']}' : null);
      return ReelItem(
        id: item.id,
        ownId: item.ownId,
        sourceId: item.sourceId,
        sourceName: item.sourceName,
        videoUrl: baseUrl,
        videoUrlHd: hdUrl,
        posterUrl: item.posterUrl,
        title: title,
        author: author,
        authorDisplay: author,
        durationSec: item.durationSec,
        hasAudio: true,
        webUrl: item.webUrl,
        headers: {'User-Agent': userAgent},
        resolveRef: item.resolveRef,
      );
    }

    if (hls.startsWith('http')) {
      return ReelItem(
        id: item.id,
        ownId: item.ownId,
        sourceId: item.sourceId,
        sourceName: item.sourceName,
        videoUrl: hls,
        posterUrl: item.posterUrl,
        title: title,
        author: author,
        authorDisplay: author,
        durationSec: item.durationSec,
        hasAudio: true,
        webUrl: item.webUrl,
        headers: {'User-Agent': userAgent},
        resolveRef: item.resolveRef,
      );
    }
    return null;
  }
}

/// Coub (`coub.com/api/v2`): curated looping anime, gaming, music, art, and comedy clips with audio.
class CoubReelSource extends ReelSource {
  @override
  String get id => 'coub';

  @override
  String get name => 'Coub Shorts';

  @override
  String get badge => 'Shorts';

  @override
  List<String> get categories => const ['Anime', 'Gaming', 'Art', 'Music', 'Memes', 'Explore', 'Hot'];

  @override
  bool get supportsSearch => true;

  @override
  bool get supportsCreatorFeed => true;

  @override
  Future<ReelFeedPage> getFeed({required int page, String? cursor, String? category}) async {
    final cat = (category ?? 'Anime').toLowerCase();
    final endpoint = switch (cat) {
      'hot' => 'https://coub.com/api/v2/timeline/hot',
      'explore' => 'https://coub.com/api/v2/timeline/explore',
      'gaming' => 'https://coub.com/api/v2/timeline/tag/gaming',
      'music' => 'https://coub.com/api/v2/timeline/tag/music',
      'art' => 'https://coub.com/api/v2/timeline/tag/art',
      'memes' => 'https://coub.com/api/v2/timeline/tag/memes',
      _ => 'https://coub.com/api/v2/timeline/tag/anime',
    };
    final uri = Uri.parse(endpoint).replace(queryParameters: {
      'per_page': '16',
      'page': '$page',
    });
    return _fetchCoubPage(uri, page);
  }

  @override
  Future<ReelFeedPage> searchFeed({
    required String query,
    required int page,
    String? cursor,
    String? category,
  }) async {
    final q = query.trim();
    if (q.isEmpty) return getFeed(page: page, cursor: cursor, category: category);
    final uri = Uri.parse('https://coub.com/api/v2/search/coubs').replace(queryParameters: {
      'q': q,
      'per_page': '16',
      'page': '$page',
    });
    return _fetchCoubPage(uri, page);
  }

  @override
  Future<ReelFeedPage> creatorFeed({
    required String creator,
    required int page,
    String? cursor,
  }) async {
    final slug = creator.trim();
    if (slug.isEmpty) return const ReelFeedPage(items: [], hasNextPage: false);
    final uri = Uri.parse('https://coub.com/api/v2/timeline/channel/${Uri.encodeComponent(slug)}').replace(
      queryParameters: {'per_page': '16', 'page': '$page'},
    );
    return _fetchCoubPage(uri, page);
  }

  Future<ReelFeedPage> _fetchCoubPage(Uri uri, int page) async {
    final r = await netClient
        .get(uri, headers: const {'User-Agent': _ua, 'Accept': 'application/json'})
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) throw StateError('Coub returned HTTP ${r.statusCode}');
    return parseCoubJson(jsonDecode(utf8.decode(r.bodyBytes)), page);
  }

  @visibleForTesting
  static ReelFeedPage parseCoubJson(Object? decoded, int page) {
    if (decoded is! Map) return const ReelFeedPage(items: [], hasNextPage: false);
    final list = decoded['coubs'] is List ? decoded['coubs'] as List : const [];
    final totalPages = decoded['total_pages'] is num ? (decoded['total_pages'] as num).toInt() : page + 1;
    final items = <ReelItem>[];
    final seen = <String>{};

    for (final raw in list) {
      if (raw is! Map) continue;
      final permalink = '${raw['permalink'] ?? raw['id'] ?? ''}'.trim();
      if (permalink.isEmpty || !seen.add(permalink)) continue;

      final fv = raw['file_versions'] is Map ? raw['file_versions'] as Map : const {};
      final share = fv['share'] is Map ? '${(fv['share'] as Map)['default'] ?? ''}'.trim() : '';
      final html5 = fv['html5'] is Map ? fv['html5'] as Map : const {};
      final vid = html5['video'] is Map ? html5['video'] as Map : const {};
      final hdUrl = vid['high'] is Map ? '${(vid['high'] as Map)['url'] ?? ''}'.trim() : '';
      final medUrl = vid['med'] is Map ? '${(vid['med'] as Map)['url'] ?? ''}'.trim() : '';

      // `coub-share.mp4` carries muxed video+audio; fall back cleanly to HTML5 MP4 if absent.
      final baseUrl = share.isNotEmpty ? share : (medUrl.isNotEmpty ? medUrl : hdUrl);
      if (baseUrl.isEmpty) continue;

      final firstFrame = raw['first_frame_versions'] is Map ? raw['first_frame_versions'] as Map : const {};
      final imgVers = raw['image_versions'] is Map ? raw['image_versions'] as Map : const {};
      var poster = '${firstFrame['template'] ?? imgVers['template'] ?? ''}'.trim();
      if (poster.contains('%{version}')) {
        poster = poster.replaceAll('%{version}', 'big');
      } else if (poster.isEmpty) {
        poster = '${raw['picture'] ?? ''}'.trim();
      }

      final chan = raw['channel'] is Map ? raw['channel'] as Map : const {};
      final author = '${chan['permalink'] ?? ''}'.trim();
      final authorDisplay = '${chan['title'] ?? author}'.trim();
      final tags = <String>[
        for (final t in raw['tags'] is List ? raw['tags'] as List : const [])
          if (t is Map && '${t['title'] ?? ''}'.trim().isNotEmpty) '${t['title']}'.trim(),
      ];

      items.add(ReelItem(
        id: 'coub:$permalink',
        ownId: permalink,
        sourceId: 'coub',
        sourceName: 'Coub Shorts',
        videoUrl: baseUrl,
        videoUrlHd: share.isNotEmpty ? share : (hdUrl.isNotEmpty ? hdUrl : null),
        posterUrl: poster,
        title: '${raw['title'] ?? ''}'.trim(),
        author: author,
        authorDisplay: authorDisplay,
        durationSec: raw['duration'] is num ? (raw['duration'] as num).toDouble() : null,
        hasAudio: share.isNotEmpty || (html5['audio'] is Map),
        tags: tags.take(6).toList(),
        webUrl: 'https://coub.com/view/$permalink',
        viewsCount: raw['views_count'] is num ? (raw['views_count'] as num).toInt() : null,
        likesCount: raw['likes_count'] is num ? (raw['likes_count'] as num).toInt() : null,
      ));
    }

    return ReelFeedPage(
      items: items,
      hasNextPage: items.isNotEmpty && page < totalPages,
      nextCursor: '${page + 1}',
    );
  }
}

/// Sakugabooru (`sakugabooru.com`): high-FPS anime key animation clips with creator/tag search.
class SakugabooruReelSource extends ReelSource {
  @override
  String get id => 'sakugabooru';

  @override
  String get name => 'Anime Sakuga';

  @override
  String get badge => 'Anime';

  @override
  List<String> get categories => const ['Latest', 'Fighting', 'Effects', 'Smears', 'Fire', 'Mecha', 'Animals'];

  @override
  bool get supportsSearch => true;

  @override
  bool get supportsCreatorFeed => true;

  @override
  Future<ReelFeedPage> getFeed({required int page, String? cursor, String? category}) {
    final tag = switch ((category ?? 'Latest').toLowerCase()) {
      'fighting' => 'fighting',
      'effects' => 'effects',
      'smears' => 'smears',
      'fire' => 'fire',
      'mecha' => 'mecha',
      'animals' => 'animals',
      _ => '',
    };
    return _fetchPosts(tags: tag, page: page);
  }

  @override
  Future<ReelFeedPage> searchFeed({
    required String query,
    required int page,
    String? cursor,
    String? category,
  }) {
    final normalized = query.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '_');
    return _fetchPosts(tags: normalized, page: page);
  }

  @override
  Future<ReelFeedPage> creatorFeed({required String creator, required int page, String? cursor}) {
    final clean = creator.trim();
    if (clean.isEmpty) return Future.value(const ReelFeedPage(items: [], hasNextPage: false));
    return _fetchPosts(tags: 'user:$clean', page: page);
  }

  Future<ReelFeedPage> _fetchPosts({required String tags, required int page}) async {
    final uri = Uri.parse('https://www.sakugabooru.com/post.json').replace(queryParameters: {
      'limit': '24',
      'page': '$page',
      if (tags.isNotEmpty) 'tags': tags,
    });
    final r = await netClient
        .get(uri, headers: const {'User-Agent': _ua, 'Accept': 'application/json'})
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) throw StateError('Sakugabooru returned HTTP ${r.statusCode}');
    return parseSakugaJson(jsonDecode(utf8.decode(r.bodyBytes)), page);
  }

  @visibleForTesting
  static ReelFeedPage parseSakugaJson(Object? decoded, int page) {
    if (decoded is! List) return const ReelFeedPage(items: [], hasNextPage: false);
    final items = <ReelItem>[];
    for (final raw in decoded) {
      if (raw is! Map) continue;
      final ext = '${raw['file_ext'] ?? ''}'.toLowerCase();
      if (ext != 'mp4' && ext != 'webm') continue;
      final fileUrl = '${raw['file_url'] ?? ''}'.trim();
      if (!fileUrl.startsWith('http')) continue;
      final postId = '${raw['id'] ?? ''}'.trim();
      if (postId.isEmpty) continue;

      final tagStr = '${raw['tags'] ?? ''}'.trim();
      final tags = tagStr.isEmpty ? const <String>[] : tagStr.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).take(6).toList();
      final author = '${raw['author'] ?? ''}'.trim();
      final preview = '${raw['sample_url'] ?? raw['preview_url'] ?? ''}'.trim();

      items.add(ReelItem(
        id: 'sakugabooru:$postId',
        ownId: postId,
        sourceId: 'sakugabooru',
        sourceName: 'Anime Sakuga',
        videoUrl: fileUrl,
        posterUrl: preview,
        title: tags.isEmpty ? 'Sakuga #$postId' : tags.take(3).map((t) => t.replaceAll('_', ' ')).join(' · '),
        author: author,
        authorDisplay: author,
        hasAudio: false,
        tags: tags,
        webUrl: 'https://www.sakugabooru.com/post/show/$postId',
        likesCount: raw['score'] is num ? (raw['score'] as num).toInt() : null,
      ));
    }
    return ReelFeedPage(
      items: items,
      hasNextPage: decoded.length >= 20,
      nextCursor: '${page + 1}',
    );
  }
}

/// PeerTube Federated Shorts via SepiaSearch (`sepiasearch.org`): broad short videos (<=120s)
/// with lazy resolution to each origin PeerTube instance's direct MP4/HLS streams.
class PeerTubeReelSource extends ReelSource {
  @override
  String get id => 'peertube';

  @override
  String get name => 'PeerTube Shorts';

  @override
  String get badge => 'FED';

  @override
  List<String> get categories => const ['Trending', 'Recent', 'Animation', 'Music', 'Gaming', 'Science'];

  @override
  bool get supportsSearch => true;

  @override
  bool get supportsCreatorFeed => false;

  @override
  Future<ReelFeedPage> getFeed({required int page, String? cursor, String? category}) {
    final cat = (category ?? 'Trending').toLowerCase();
    final q = switch (cat) {
      'animation' => 'animation',
      'music' => 'music',
      'gaming' => 'gaming',
      'science' => 'science',
      _ => '',
    };
    final sort = cat == 'recent' ? '-publishedAt' : '-views';
    return _fetch(query: q, sort: sort, page: page);
  }

  @override
  Future<ReelFeedPage> searchFeed({
    required String query,
    required int page,
    String? cursor,
    String? category,
  }) => _fetch(query: query.trim(), sort: '-views', page: page);

  Future<ReelFeedPage> _fetch({required String query, required String sort, required int page}) async {
    const count = 16;
    final start = ((page - 1) * count).clamp(0, 5000);
    final uri = Uri.parse('https://sepiasearch.org/api/v1/search/videos').replace(queryParameters: {
      'durationMax': '120',
      'sort': sort,
      'nsfw': 'false',
      'count': '$count',
      'start': '$start',
      if (query.isNotEmpty) 'search': query,
    });
    final r = await netClient
        .get(uri, headers: const {'User-Agent': _ua, 'Accept': 'application/json'})
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) throw StateError('PeerTube search returned HTTP ${r.statusCode}');
    return parsePeerTubeJson(jsonDecode(utf8.decode(r.bodyBytes)), page, count);
  }

  @visibleForTesting
  static ReelFeedPage parsePeerTubeJson(Object? decoded, int page, int count) {
    if (decoded is! Map) return const ReelFeedPage(items: [], hasNextPage: false);
    final data = decoded['data'] is List ? decoded['data'] as List : const [];
    final items = <ReelItem>[];
    for (final raw in data) {
      if (raw is! Map) continue;
      final uuid = '${raw['uuid'] ?? ''}'.trim();
      final watchUrl = '${raw['url'] ?? ''}'.trim();
      final parsedWatch = Uri.tryParse(watchUrl);
      if (uuid.isEmpty || parsedWatch == null || !parsedWatch.hasAuthority) continue;
      final apiResolve = '${parsedWatch.scheme}://${parsedWatch.authority}/api/v1/videos/$uuid';
      final chan = raw['channel'] is Map ? raw['channel'] as Map : const {};
      final account = raw['account'] is Map ? raw['account'] as Map : const {};
      final author = '${chan['name'] ?? account['name'] ?? ''}'.trim();
      final authorDisplay = '${chan['displayName'] ?? account['displayName'] ?? author}'.trim();

      items.add(ReelItem(
        id: 'peertube:$uuid',
        ownId: uuid,
        sourceId: 'peertube',
        sourceName: 'PeerTube Shorts',
        videoUrl: '',
        posterUrl: '${raw['thumbnailUrl'] ?? ''}'.trim(),
        title: '${raw['name'] ?? 'Untitled'}'.trim(),
        author: author,
        authorDisplay: authorDisplay,
        durationSec: raw['duration'] is num ? (raw['duration'] as num).toDouble() : null,
        hasAudio: true,
        tags: [for (final t in raw['tags'] is List ? raw['tags'] as List : const []) '$t'],
        webUrl: watchUrl,
        viewsCount: raw['views'] is num ? (raw['views'] as num).toInt() : null,
        likesCount: raw['likes'] is num ? (raw['likes'] as num).toInt() : null,
        resolveRef: apiResolve,
      ));
    }
    return ReelFeedPage(
      items: items,
      hasNextPage: data.length >= count,
      nextCursor: '${page + 1}',
    );
  }

  @override
  Future<ReelItem> resolvePlayable(ReelItem item) async {
    if (item.videoUrl.isNotEmpty) return item;
    final ref = item.resolveRef;
    if (ref == null || ref.isEmpty) throw StateError('Missing PeerTube video API reference');
    final r = await netClient
        .get(Uri.parse(ref), headers: const {'User-Agent': _ua, 'Accept': 'application/json'})
        .timeout(const Duration(seconds: 7));
    if (r.statusCode != 200) throw StateError('PeerTube instance returned HTTP ${r.statusCode}');
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    if (j is! Map) throw StateError('Invalid PeerTube response');

    String baseUrl = '';
    String? hdUrl;

    if (j['files'] is List) {
      final files = (j['files'] as List).whereType<Map>().where((f) => '${f['fileUrl'] ?? ''}'.startsWith('http')).toList();
      files.sort((a, b) => ((a['size'] as num?) ?? 0).compareTo((b['size'] as num?) ?? 0));
      if (files.isNotEmpty) {
        baseUrl = '${files.first['fileUrl']}';
        if (files.length > 1) hdUrl = '${files.last['fileUrl']}';
      }
    }
    if (baseUrl.isEmpty && j['streamingPlaylists'] is List) {
      for (final sp in (j['streamingPlaylists'] as List).whereType<Map>()) {
        final pl = '${sp['playlistUrl'] ?? ''}'.trim();
        if (pl.startsWith('http')) {
          baseUrl = pl;
          break;
        }
      }
    }
    if (baseUrl.isEmpty) throw StateError('No playable PeerTube MP4/HLS stream found');
    return item.copyWith(videoUrl: baseUrl, videoUrlHd: hdUrl);
  }
}

/// Optional JS Reels plugin loaded via VyseTV's QuickJS sandbox (`// @reel-plugin` or `"types": ["reels"]`).
class JsReelSource extends ReelSource {
  JsReelSource({
    required this.repoUrl,
    required this.pluginId,
    required String name,
    this.badge = 'JS',
  }) : _name = name;

  final String repoUrl;
  final String pluginId;
  final String _name;

  @override
  String get id => 'js:${PluginRepos.repoKey(repoUrl)}:$pluginId';

  @override
  String get name => _name;

  @override
  final String badge;

  @override
  List<String> get categories => const ['For You', 'Trending'];

  @override
  bool get supportsSearch => true;

  @override
  bool get supportsCreatorFeed => true;

  @override
  Future<ReelFeedPage> getFeed({required int page, String? cursor, String? category}) async {
    final raw = await PluginRepos.ask(repoUrl, pluginId, 'getFeed', {
      'page': page,
      'cursor': cursor,
      'category': category,
    });
    return _parseJsPage(raw, page);
  }

  @override
  Future<ReelFeedPage> searchFeed({
    required String query,
    required int page,
    String? cursor,
    String? category,
  }) async {
    final raw = await PluginRepos.ask(repoUrl, pluginId, 'getSearchFeed', {
      'query': query,
      'page': page,
      'cursor': cursor,
      'category': category,
    });
    return _parseJsPage(raw, page);
  }

  @override
  Future<ReelFeedPage> creatorFeed({required String creator, required int page, String? cursor}) async {
    final raw = await PluginRepos.ask(repoUrl, pluginId, 'getCreatorFeed', {
      'creator': creator,
      'page': page,
      'cursor': cursor,
    });
    return _parseJsPage(raw, page);
  }

  ReelFeedPage _parseJsPage(Object? raw, int page) {
    if (raw is! Map) return const ReelFeedPage(items: [], hasNextPage: false);
    final list = raw['videos'] is List ? raw['videos'] as List : (raw['items'] is List ? raw['items'] as List : const []);
    final items = <ReelItem>[];
    for (final v in list) {
      if (v is! Map) continue;
      final ownId = '${v['id'] ?? ''}'.trim();
      final videoUrl = '${v['videoUrl'] ?? ''}'.trim();
      if (ownId.isEmpty || videoUrl.isEmpty) continue;
      items.add(ReelItem(
        id: '$id:$ownId',
        ownId: ownId,
        sourceId: id,
        sourceName: _name,
        videoUrl: videoUrl,
        videoUrlHd: v['videoUrlHd'] is String ? v['videoUrlHd'] as String : null,
        posterUrl: '${v['posterUrl'] ?? ''}'.trim(),
        title: '${v['title'] ?? ''}'.trim(),
        author: '${v['author'] ?? ''}'.trim(),
        authorDisplay: '${v['authorDisplay'] ?? ''}'.trim(),
        durationSec: v['durationSec'] is num ? (v['durationSec'] as num).toDouble() : null,
        hasAudio: v['hasAudio'] != false,
        tags: [for (final t in v['tags'] is List ? v['tags'] as List : const []) '$t'],
        webUrl: v['webUrl'] is String ? v['webUrl'] as String : null,
        viewsCount: v['viewsCount'] is num ? (v['viewsCount'] as num).toInt() : null,
        likesCount: v['likesCount'] is num ? (v['likesCount'] as num).toInt() : null,
      ));
    }
    return ReelFeedPage(
      items: items,
      hasNextPage: raw['hasNextPage'] == true,
      nextCursor: raw['nextCursor'] is String ? raw['nextCursor'] as String : '${page + 1}',
    );
  }
}

/// Registry combining built-in curated short-video feeds with any user-installed JS Reels plugins.
abstract final class ReelSources {
  static final List<ReelSource> builtIn = [
    YoutubeShortsReelSource(),
    SakugabooruReelSource(),
    PeerTubeReelSource(),
    CoubReelSource(),
  ];

  static Future<List<ReelSource>> all() async {
    final out = <ReelSource>[...builtIn];
    final addons = [
      for (final a in Addons.list.value)
        if (a.enabled && a.plugins) a,
    ];
    for (final a in addons) {
      try {
        final info = await PluginRepos.local(a.manifestUrl);
        if (info == null) continue;
        for (final p in info.plugins) {
          if (p.reel) {
            out.add(JsReelSource(repoUrl: a.manifestUrl, pluginId: p.id, name: p.name));
          }
        }
      } catch (_) {}
    }
    return out;
  }
}
