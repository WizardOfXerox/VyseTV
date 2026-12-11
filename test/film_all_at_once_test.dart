// Ask every source at once (Settings > Sources > Built-in sources): FilmSession.firstHitAll.
// Made-up sources whose links point at a server on this machine; no site is asked.
//   flutter test test/film_all_at_once_test.dart
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/sources/film_sources/common.dart';
import 'package:vyse_tv/data/sources/film_sources/film_sources.dart';

const multi = '''#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",LANGUAGE="hi",NAME="Hindi",DEFAULT=YES,URI="hi.m3u8"
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",LANGUAGE="en",NAME="English",URI="en.m3u8"
#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",LANGUAGE="fr",NAME="French",URI="fr.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=4000000,RESOLUTION=1920x1080,AUDIO="aud"
1080.m3u8
''';

void main() {
  late HttpServer server;
  late String base;

  setUpAll(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
    server.listen((rq) async {
      // /dead.mp4 answers 404, /multi.m3u8 a master playlist with two languages, everything
      // else some bytes
      if (rq.uri.path == '/dead.mp4') {
        rq.response.statusCode = 404;
      } else if (rq.uri.path == '/multi.m3u8') {
        rq.response.write(multi);
      } else {
        rq.response.statusCode = 206;
        rq.response.add(List.filled(1024, 7));
      }
      await rq.response.close();
    });
  });
  tearDownAll(() => server.close(force: true));

  FilmSource source(String id, Duration takes, List<String> paths, {bool fails = false}) => FilmSource(
    id: id,
    name: id,
    note: '',
    scraper: (q) async {
      await Future<void>.delayed(takes);
      if (fails) throw StateError('no');
      return [for (final p in paths) FoundStream(url: '$base$p', server: id, quality: '1080p', type: p.endsWith('.m3u8') ? 'hls' : 'mp4', headers: const {})];
    },
  );

  FilmSession session(List<FilmSource> order) => FilmSession(tmdbId: 1, isTv: false, order: order);

  test('the first link that plays wins, whatever its place in the order', () async {
    final s = session([
      source('slow', const Duration(milliseconds: 400), ['/slow.mp4']),
      source('quick', const Duration(milliseconds: 30), ['/quick.mp4']),
      source('later', const Duration(seconds: 2), ['/later.mp4']),
      source('broken', const Duration(milliseconds: 10), const [], fails: true),
    ]);
    final t = Stopwatch()..start();
    final hit = await s.firstHitAll(stop: () => false);
    expect(hit?.source.id, 'quick');
    expect(t.elapsed, lessThan(const Duration(milliseconds: 1500)), reason: 'not held for the slow sources');
    // the others were all asked at the same time, and the slowest is still looking
    final later = s.sources.firstWhere((x) => x.source.id == 'later');
    expect(later.state, FilmState.trying);
    expect(s.sources.firstWhere((x) => x.source.id == 'broken').state, FilmState.dead);
    // ...and carries on in the background: its links come in without anyone asking again
    await Future<void>.delayed(const Duration(milliseconds: 2400));
    expect(later.state, FilmState.ready);
    expect(later.links.single.name, 'Link 1');
    // no more links are tried once one plays
    expect(later.links.single.state, FilmState.untried);
  });

  test("a link that doesn't play is passed over, and so is a given-up one", () async {
    final s = session([
      source('a', const Duration(milliseconds: 20), ['/dead.mp4', '/a2.mp4']),
      source('b', const Duration(milliseconds: 300), ['/b.mp4']),
    ]);
    final first = await s.firstHitAll(stop: () => false);
    expect(first?.source.id, 'a');
    expect(first?.name, 'Link 2');
    // it stalls: given up, the next one to play from any source
    s.giveUp(first!);
    final next = await s.firstHitAll(stop: () => false);
    expect(next?.source.id, 'b');
  });

  test('nothing plays: null once every source has answered', () async {
    final s = session([
      source('a', const Duration(milliseconds: 20), ['/dead.mp4']),
      source('b', const Duration(milliseconds: 40), const [], fails: true),
    ]);
    expect(await s.firstHitAll(stop: () => false), isNull);
  });

  test('stops promptly when a link is picked by hand', () async {
    var stopped = false;
    final s = session([
      source('a', const Duration(milliseconds: 50), ['/dead.mp4']),
      source('b', const Duration(seconds: 3), ['/b.mp4']),
    ]);
    Timer(const Duration(milliseconds: 20), () => stopped = true);
    final t = Stopwatch()..start();
    expect(await s.firstHitAll(stop: () => stopped), isNull);
    expect(t.elapsed, lessThan(const Duration(seconds: 2)));
  });

  test('a master playlist says what each link offers to hear (not 111477: it limits asking)', () async {
    expect(hlsAudioTracks(multi), [(lang: 'hi', name: 'Hindi'), (lang: 'en', name: 'English')], reason: 'subtitles are not sound');
    final s = session([
      source('dub', Duration.zero, ['/multi.m3u8']),
      source('111477', Duration.zero, ['/multi.m3u8']),
      source('file', Duration.zero, ['/a.mp4']),
    ]);
    for (final x in s.sources) {
      await s.scrape(x);
    }
    await s.readAudios();
    final byId = {for (final x in s.sources) x.source.id: x.links.single.tracks};
    expect(byId['dub'], [(lang: 'hi', name: 'Hindi'), (lang: 'en', name: 'English')]);
    expect(byId['111477'], isNull, reason: 'never asked');
    expect(byId['file'], isEmpty, reason: 'an MP4 is not read');
  });
}
