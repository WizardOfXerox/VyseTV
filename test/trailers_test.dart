// A trailer's address from YouTube's own apps' question (lib/data/trailers/yt_trailer.dart), and
// the app's relay with what YouTube answers: addresses with commas in them, and pieces whose
// address goes on after ".m3u8/". Nothing here reaches YouTube.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart';
import 'package:vyse_tv/data/playback/stream_proxy.dart';
import 'package:vyse_tv/data/trailers/yt_trailer.dart';

const _page = '{"INNERTUBE_API_KEY":"KEY1","VISITOR_DATA":"VIS1"}';
String _ok(Map<String, Object> s) => jsonEncode({'playabilityStatus': {'status': 'OK'}, 'streamingData': s});
String _no(String why) => jsonEncode({'playabilityStatus': {'status': 'LOGIN_REQUIRED', 'reason': why}});

void main() {
  final asked = <String>[];
  void answers(Map<String, String> by) {
    asked.clear();
    YtTrailer.debugReset();
    YtTrailer.debugHttp = (method, url, headers, body) async {
      if (method == 'GET') return (200, _page);
      expect(url.queryParameters['key'], 'KEY1');
      expect(headers['X-Goog-Visitor-Id'], 'VIS1');
      final name = ((jsonDecode(body!) as Map)['context'] as Map)['client']['clientName'] as String;
      asked.add(name);
      return (200, by[name] ?? _no('Not here'));
    };
  }

  tearDown(() => YtTrailer.debugHttp = null);

  test('the first app that answers with a playlist, and the answer is kept', () async {
    answers({'VISIONOS': _ok({'hlsManifestUrl': 'https://m.test/a.m3u8'})});
    final s = await YtTrailer.of('d9MyW72ELq0');
    expect((s!.url, s.hls), ('https://m.test/a.m3u8', true));
    await YtTrailer.of('d9MyW72ELq0');
    expect(asked, ['VISIONOS']);
  });

  test('one file, the tallest, when no app has a playlist', () async {
    answers({
      'ANDROID': _ok({
        'formats': [
          {'url': 'https://v.test/360', 'height': 360},
          {'url': 'https://v.test/720', 'height': 720},
        ],
      }),
    });
    final s = await YtTrailer.of('d9MyW72ELq0');
    expect((s!.url, s.hls), ('https://v.test/720', false));
    expect(asked, ['VISIONOS', 'ANDROID', 'IOS']);
  });

  test('asked whether it is a bot: nobody else is asked, and there is no trailer', () async {
    answers({'VISIONOS': _no("Sign in to confirm you're not a bot"), 'ANDROID': _ok({'hlsManifestUrl': 'https://m.test/a.m3u8'})});
    expect(await YtTrailer.of('d9MyW72ELq0'), isNull);
    expect(asked, ['VISIONOS']);
  });

  test('one that does not play in this country or has no stream gives way to the next; a bot check does not', () async {
    final no = jsonEncode({'playabilityStatus': {'status': 'UNPLAYABLE', 'reason': 'not available in your country'}});
    YtTrailer.debugReset();
    YtTrailer.debugHttp = (method, url, headers, body) async => method == 'GET'
        ? (200, _page)
        : (200, switch ((jsonDecode(body!) as Map)['videoId']) { 'blocked1' => no, 'plays111' => _ok({'hlsManifestUrl': 'https://m.test/a.m3u8'}), 'nostream' => _ok({'adaptiveFormats': []}), _ => _no("Sign in to confirm you're not a bot") });
    expect((await YtTrailer.firstOf(['blocked1', 'plays111']))?.$1, 'plays111');
    expect((YtTrailer.refused('blocked1'), YtTrailer.refused('plays111')), (true, false));
    expect((await YtTrailer.firstOf(['nostream', 'plays111']))?.$1, 'plays111');
    expect((YtTrailer.empty('nostream'), YtTrailer.refused('nostream')), (true, false), reason: 'its own page may still play it');
    expect(await YtTrailer.firstOf(['botcheck', 'plays111']), isNull);
    expect(YtTrailer.empty('botcheck'), isFalse);
  });

  test('a show with no trailer of its own: its seasons\' and its own language\'s', () async {
    Map<String, Object> v(String key, String type) => {'site': 'YouTube', 'key': key, 'type': type, 'name': key, 'official': true};
    final paths = <String, String?>{};
    Future<Map<String, dynamic>> get(String path, [Map<String, String> q = const {}]) async {
      paths[path] = q['include_video_language'];
      if (path.endsWith('/1/videos')) throw Exception('down');
      return {'results': [if (path.contains('season/3')) v('s3', 'Trailer') else v('own', 'Teaser'), v('intro', 'Opening Credits')]};
    }

    Map<String, dynamic> show(List<Object> videos) => {
      'id': 9,
      'original_language': 'de',
      'seasons': [for (final n in [0, 1, 2, 3]) {'season_number': n}],
      'videos': {'results': videos},
    };
    final j = show([v('intro', 'Opening Credits')]);
    await Tmdb.findTrailer(j, tv: true, get: get);
    expect([for (final x in (j['videos'] as Map)['results'] as List) x['key']], ['intro', 'own', 's3']);
    expect(paths, {'/tv/9/videos': 'en,de,null', '/tv/9/season/3/videos': 'en,de,null', '/tv/9/season/1/videos': 'en,de,null'});
    paths.clear();
    await Tmdb.findTrailer(show([v('t', 'Trailer')]), tv: true, get: get);
    expect(paths, isEmpty, reason: 'a title that has one asks nothing more');
  });

  test('what is no YouTube id is not asked about', () async {
    answers({});
    expect(await YtTrailer.of('https://x.test/?v=1'), isNull);
    expect(asked, isEmpty);
  });

  test('played in one size with its sound: commas in an address, pieces named under the playlist', () async {
    final host = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final base = 'http://127.0.0.1:${host.port}';
    host.listen((req) async {
      final p = req.uri.path;
      req.response.write(switch (p) {
        '/master.m3u8' =>
          '#EXTM3U\n'
              '#EXT-X-MEDIA:URI="$base/sound/mm/31,29/index.m3u8",TYPE=AUDIO,GROUP-ID="234",NAME="Default",DEFAULT=YES\n'
              '#EXT-X-STREAM-INF:BANDWIDTH=9000000,RESOLUTION=3840x2160,AUDIO="234"\n$base/v2160.m3u8\n'
              '#EXT-X-STREAM-INF:BANDWIDTH=4000000,RESOLUTION=1920x1080,AUDIO="234"\n$base/v1080.m3u8\n',
        '/v1080.m3u8' => '#EXTM3U\n#EXTINF:5,\n$base/play/index.m3u8/sq/0/file/seg.ts\n#EXT-X-ENDLIST\n',
        _ => 'PIECE $p',
      });
      await req.response.close();
    });
    addTearDown(() async {
      await StreamProxy.instance.close();
      await host.close(force: true);
    });
    Future<String> get(String u) async => utf8.decodeStream(await (await HttpClient().getUrl(Uri.parse(u))).close());

    // (the player lists the sizes itself: each is to come with its sound, not the silent picture alone)
    final sizes = await StreamProxy.instance.variants('$base/master.m3u8');
    expect(sizes, hasLength(2));
    for (final v in sizes) {
      expect(await get(await StreamProxy.instance.wrap(v.url)), contains('TYPE=AUDIO'), reason: '${v.height}p in the player has its sound');
    }

    final media = await YtTrailer.one((url: '$base/master.m3u8', hls: true, headers: const {}));
    final master = await get(media.uri);
    expect('#EXT-X-STREAM-INF'.allMatches(master).length, 1);
    expect(master, contains('RESOLUTION=1920x1080'));
    expect(master, contains(RegExp(r'URI="[^",]+",TYPE=AUDIO')), reason: 'the whole address went through the relay');
    final video = await get(master.trim().split('\n').last);
    final piece = video.split('\n').firstWhere((l) => l.startsWith('http'));
    expect(piece, contains('/seg/'), reason: 'a piece, not a playlist');
    expect(await get(piece), 'PIECE /play/index.m3u8/sq/0/file/seg.ts');
  });
}
