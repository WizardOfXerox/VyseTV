// Ask every source at once (Settings > Sources > Built-in sources): FilmSession.firstHitAll.
// Made-up sources whose links point at a server on this machine; no site is asked.
//   flutter test test/film_all_at_once_test.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/catalog/meta_addons.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart';
import 'package:vyse_tv/data/sources/addons.dart';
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
      } else if (rq.uri.path == '/wide.m3u8') {
        // a master playlist with a wide 4K picture and a smaller one, the smaller first
        rq.response.write('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=900000,RESOLUTION=1280x534\n1080.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=9000000,RESOLUTION=3840x1600\n1080.m3u8\n');
      } else if (rq.uri.path == '/1080.m3u8') {
        rq.response.write('#EXTM3U\n#EXTINF:6,\nseg.ts\n#EXT-X-ENDLIST\n');
      } else {
        rq.response.statusCode = 206;
        rq.response.add(List.filled(1024, 7));
      }
      await rq.response.close();
    });
  });
  tearDownAll(() => server.close(force: true));

  FilmSource source(String id, Duration takes, List<String> paths, {bool fails = false, String quality = '1080p', List<String>? qualities}) => FilmSource(
    id: id,
    name: id,
    note: '',
    scraper: (q) async {
      await Future<void>.delayed(takes);
      if (fails) throw StateError('no');
      return [
        for (final (i, p) in paths.indexed)
          FoundStream(url: '$base$p', server: id, quality: qualities?[i] ?? quality, type: p.endsWith('.m3u8') ? 'hls' : 'mp4', headers: const {}),
      ];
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
    // (the one that failed waits to be asked again once the rush is over: still looking)
    final broken = s.sources.firstWhere((x) => x.source.id == 'broken');
    expect(broken.state, FilmState.trying);
    // ...and carries on in the background: its links come in without anyone asking again
    await Future<void>.delayed(const Duration(milliseconds: 2400));
    expect(later.state, FilmState.ready);
    expect(later.links.single.name, 'Link 1');
    // no more links are tried once one plays
    expect(later.links.single.state, FilmState.untried);
    // asked again after the rush, failed again: nothing for this one
    expect(broken.state, FilmState.dead);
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

  // ── a source that found nothing in the rush is asked again after it ──
  // (the user, 2026-12-13: "a lot of sources show up as dead, but if i manually click them it
  // works fine": a second ask by itself is what opening one in the Sources menu does)

  group('asked again after the rush', () {
    /// A source that finds nothing the first [shy] times it is asked, then [paths]; [asked]
    /// keeps when each ask started.
    FilmSource shySource(String id, List<String> paths, List<DateTime> asked, {int shy = 1, bool throws = false}) => FilmSource(
      id: id,
      name: id,
      note: '',
      scraper: (q) async {
        asked.add(DateTime.now());
        await Future<void>.delayed(const Duration(milliseconds: 20));
        if (asked.length <= shy) {
          if (throws) throw const SocketException('turned away');
          return const [];
        }
        return [for (final p in paths) FoundStream(url: '$base$p', server: id, quality: '1080p', type: 'mp4', headers: const {})];
      },
    );

    test('it is asked once more when the rush is over, still looking meanwhile, and its links come in', () async {
      final asked = <DateTime>[];
      final s = session([
        source('quick', const Duration(milliseconds: 30), ['/quick.mp4']),
        shySource('shy', ['/shy.mp4'], asked),
        source('slow', const Duration(milliseconds: 600), ['/slow.mp4']),
      ]);
      final started = DateTime.now();
      final hit = await s.firstHitAll(stop: () => false);
      expect(hit?.source.id, 'quick');
      final shy = s.sources.firstWhere((x) => x.source.id == 'shy');
      expect(shy.state, FilmState.trying, reason: 'not shown as dead while it waits for its second ask');
      await Future<void>.delayed(const Duration(milliseconds: 1000));
      expect(asked.length, 2);
      expect(asked[1].difference(started), greaterThanOrEqualTo(const Duration(milliseconds: 550)), reason: 'asked again after the slowest lookup, not in the crowd');
      expect(shy.state, FilmState.ready);
      expect(shy.links.single.name, 'Link 1');
    });

    test('a source turned away (an error, not an empty answer) is asked again too', () async {
      final asked = <DateTime>[];
      final s = session([shySource('shy', ['/shy.mp4'], asked, throws: true), source('other', const Duration(milliseconds: 100), ['/dead.mp4'])]);
      final hit = await s.firstHitAll(stop: () => false);
      expect(hit?.source.id, 'shy', reason: 'nothing else plays: its second ask is what plays');
      expect(asked.length, 2);
    });

    test('once only: still nothing on the second ask, nothing for this one', () async {
      final asked = <DateTime>[];
      final s = session([shySource('never', const [], asked, shy: 99), source('a', const Duration(milliseconds: 50), ['/a.mp4'])]);
      expect((await s.firstHitAll(stop: () => false))?.source.id, 'a');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(asked.length, 2);
      expect(s.sources.firstWhere((x) => x.source.id == 'never').state, FilmState.dead);
    });

    test('the best of the first seconds asks again the same way', () async {
      final asked = <DateTime>[];
      final s = session([shySource('shy', ['/shy.mp4'], asked), source('slow', const Duration(milliseconds: 300), ['/slow.mp4'])]);
      final hit = await s.bestHitAll(stop: () => false, wait: const Duration(milliseconds: 200));
      expect(hit?.source.id, 'slow');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(asked.length, 2);
      expect(s.sources.firstWhere((x) => x.source.id == 'shy').state, FilmState.ready);
    });

    test('no second ask once told to stop (a link picked by hand, the player gone)', () async {
      final asked = <DateTime>[];
      var stopped = false;
      final s = session([shySource('shy', ['/shy.mp4'], asked), source('slow', const Duration(milliseconds: 200), ['/dead.mp4'])]);
      Timer(const Duration(milliseconds: 60), () => stopped = true);
      expect(await s.firstHitAll(stop: () => stopped), isNull);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(asked.length, 1);
      expect(s.sources.firstWhere((x) => x.source.id == 'shy').state, FilmState.dead, reason: 'opening it in the menu asks it again, as before');
    });

    test('one source at a time (the switch off): asked once, as before', () async {
      final asked = <DateTime>[];
      final s = session([shySource('shy', ['/shy.mp4'], asked), source('b', const Duration(milliseconds: 20), ['/b.mp4'])]);
      expect((await s.firstHit(stop: () => false))?.source.id, 'b');
      expect(asked.length, 1);
      expect(s.sources.first.state, FilmState.dead);
    });

    test('no more than four second asks out at once', () async {
      var out = 0, most = 0;
      final calls = <String, int>{};
      FilmSource busy(String id) => FilmSource(
        id: id,
        name: id,
        note: '',
        scraper: (q) async {
          final n = calls[id] = (calls[id] ?? 0) + 1;
          if (n == 1) return const [];
          most = math.max(most, ++out);
          await Future<void>.delayed(const Duration(milliseconds: 60));
          out--;
          return const [];
        },
      );
      final s = session([for (var i = 0; i < 10; i++) busy('s$i')]);
      expect(await s.firstHitAll(stop: () => false), isNull);
      expect(calls.values.every((n) => n == 2), isTrue, reason: '$calls');
      expect(most, 4);
    });
  });

  // ── the best of what answers (Preferred quality on Best there is, or a size) ──

  group('the best link of the first seconds', () {
    test('the tallest picture among the links that answered in time plays, not the first to answer', () async {
      final s = session([
        source('quick720', const Duration(milliseconds: 30), ['/a.mp4'], quality: '720p'),
        source('mid4k', const Duration(milliseconds: 300), ['/b.mp4'], quality: '4K'),
        source('late1080', const Duration(seconds: 3), ['/c.mp4'], quality: '1080p'),
      ]);
      final t = Stopwatch()..start();
      final hit = await s.bestHitAll(stop: () => false, wait: const Duration(milliseconds: 900));
      expect(hit?.source.id, 'mid4k');
      expect(t.elapsedMilliseconds, inInclusiveRange(850, 2000), reason: 'it waited its time out, and not for the slow source');
      expect(s.sources.firstWhere((x) => x.source.id == 'late1080').state, FilmState.trying, reason: 'the slow one keeps looking, for the Sources menu');
    });

    test('enough links end the wait early', () async {
      final s = session([
        for (var i = 0; i < 5; i++) source('s$i', Duration(milliseconds: 20 + i * 10), ['/s$i.mp4'], quality: i == 3 ? '4K' : '720p'),
        source('late', const Duration(seconds: 3), ['/late.mp4'], quality: '4K'),
      ]);
      final t = Stopwatch()..start();
      final hit = await s.bestHitAll(stop: () => false, enough: 5, wait: const Duration(seconds: 5));
      expect(hit?.source.id, 's3', reason: 'the 4K one of the five');
      expect(t.elapsed, lessThan(const Duration(seconds: 2)), reason: 'five answered: no need to wait the five seconds out');
    });

    test('every source done before the wait is up: no waiting for nothing', () async {
      final s = session([
        source('a', const Duration(milliseconds: 20), ['/a.mp4'], quality: '720p'),
        source('b', const Duration(milliseconds: 60), ['/b.mp4'], quality: '1080p'),
      ]);
      final t = Stopwatch()..start();
      final hit = await s.bestHitAll(stop: () => false);
      expect(hit?.source.id, 'b');
      expect(t.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('nothing answered when the wait is up: the first that does plays', () async {
      final s = session([
        source('dead', const Duration(milliseconds: 20), ['/dead.mp4']),
        source('slow', const Duration(milliseconds: 900), ['/slow.mp4'], quality: '480p'),
        source('slower', const Duration(seconds: 3), ['/slower.mp4'], quality: '4K'),
      ]);
      final t = Stopwatch()..start();
      final hit = await s.bestHitAll(stop: () => false, wait: const Duration(milliseconds: 200));
      expect(hit?.source.id, 'slow');
      expect(t.elapsed, lessThan(const Duration(milliseconds: 2500)), reason: 'not held for a better one that might come');
    });

    test('a size wanted: the tallest at or below it; none below, the smallest above', () async {
      List<FilmSource> three() => [
        source('k4', const Duration(milliseconds: 20), ['/a.mp4'], quality: '4K'),
        source('p1080', const Duration(milliseconds: 40), ['/b.mp4'], quality: '1080p'),
        source('p720', const Duration(milliseconds: 60), ['/c.mp4'], quality: '720p'),
      ];
      expect((await session(three()).bestHitAll(stop: () => false, lines: 1080))?.source.id, 'p1080');
      expect((await session(three()).bestHitAll(stop: () => false, lines: 720))?.source.id, 'p720');
      expect((await session(three()).bestHitAll(stop: () => false, lines: 480))?.source.id, 'p720', reason: 'nothing at 480p or below: the smallest there is');
      expect((await session(three()).bestHitAll(stop: () => false, lines: 2160))?.source.id, 'k4');
      expect((await session(three()).bestHitAll(stop: () => false))?.source.id, 'k4', reason: 'Best there is');
    });

    test('of two the same size, the one that answered first', () async {
      final s = session([
        source('second', const Duration(milliseconds: 250), ['/a.mp4']),
        source('first', const Duration(milliseconds: 20), ['/b.mp4']),
      ]);
      expect((await s.bestHitAll(stop: () => false))?.source.id, 'first');
    });

    test('a source tries its best-named link first, and a link that says no size sits between 480p and 720p', () async {
      final s = session([
        source('mixed', const Duration(milliseconds: 20), ['/low.mp4', '/high.mp4'], qualities: ['480p', '1080p']),
        source('unnamed', const Duration(milliseconds: 20), ['/x.mp4'], quality: 'Auto'),
      ]);
      final hit = await s.bestHitAll(stop: () => false);
      expect(hit?.source.id, 'mixed');
      expect(hit?.quality, '1080p', reason: "its 1080p link, though the source listed its 480p one first");
      final t = session([
        source('small', const Duration(milliseconds: 20), ['/low.mp4'], quality: '480p'),
        source('unnamed', const Duration(milliseconds: 40), ['/x.mp4'], quality: 'Auto'),
      ]);
      expect((await t.bestHitAll(stop: () => false))?.source.id, 'unnamed');
    });

    test("a playlist's own sizes count: a wide 4K picture is 4K, read as the link is checked", () async {
      expect(hlsTopLines(multi), 1080);
      expect(hlsTopLines('#EXT-X-STREAM-INF:BANDWIDTH=1,RESOLUTION=3840x1600\nx.m3u8'), 2160, reason: 'by its width');
      expect(hlsTopLines('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nx.m3u8'), 0);
      final s = session([
        source('named1080', const Duration(milliseconds: 20), ['/a.mp4']),
        source('playlist', const Duration(milliseconds: 40), ['/wide.m3u8'], quality: 'Auto'),
      ]);
      final hit = await s.bestHitAll(stop: () => false);
      expect(hit?.source.id, 'playlist');
      expect(hit?.lines, 2160);
    });

    test('carrying on after a link that did not play: the best of those that had answered, at once', () async {
      final s = session([
        source('k4', const Duration(milliseconds: 20), ['/a.mp4'], quality: '4K'),
        source('p1080', const Duration(milliseconds: 40), ['/b.mp4']),
        source('p720', const Duration(milliseconds: 60), ['/c.mp4'], quality: '720p'),
        source('late', const Duration(seconds: 3), ['/d.mp4'], quality: '4K'),
      ]);
      final first = await s.bestHitAll(stop: () => false, wait: const Duration(milliseconds: 600));
      expect(first?.source.id, 'k4');
      s.giveUp(first!); // (the player could not play it)
      final t = Stopwatch()..start();
      final next = await s.bestHitAll(stop: () => false, wait: Duration.zero);
      expect(next?.source.id, 'p1080', reason: 'the next best that had answered; never the one given up');
      expect(t.elapsed, lessThan(const Duration(milliseconds: 500)), reason: 'at once: nothing is waited for');
    });

    test('stops promptly when a link is picked by hand, and nothing plays gives null', () async {
      var stopped = false;
      final s = session([
        source('a', const Duration(milliseconds: 50), ['/dead.mp4']),
        source('b', const Duration(seconds: 3), ['/b.mp4']),
      ]);
      Timer(const Duration(milliseconds: 20), () => stopped = true);
      final t = Stopwatch()..start();
      expect(await s.bestHitAll(stop: () => stopped), isNull);
      expect(t.elapsed, lessThan(const Duration(seconds: 2)));

      final none = session([source('a', const Duration(milliseconds: 20), ['/dead.mp4']), source('b', const Duration(milliseconds: 40), const [], fails: true)]);
      expect(await none.bestHitAll(stop: () => false), isNull);
    });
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

  test('firstHit(after:) wraps around to earlier sources in the order', () async {
    final s = session([
      source('top', const Duration(milliseconds: 10), ['/top.mp4']),
      source('middle', const Duration(milliseconds: 10), ['/mid.mp4']),
      source('tailDead', const Duration(milliseconds: 10), ['/dead.mp4']),
    ]);
    await s.scrape(s.sources[1]);
    final after = s.sources[1].links.single;
    final hit = await s.firstHit(after: after, stop: () => false);
    expect(hit?.source.id, 'top', reason: 'wrapped around after tailDead failed');
  });

  test('bestHitAll bounds concurrent scrapers instead of launching all sources at once', () async {
    var active = 0;
    var peak = 0;
    final many = [
      for (var i = 0; i < 30; i++)
        FilmSource(
          id: 'src$i',
          name: 'src$i',
          note: '',
          scraper: (_) async {
            active++;
            if (active > peak) peak = active;
            await Future<void>.delayed(Duration(milliseconds: i == 0 ? 20 : 120));
            active--;
            return [FoundStream(url: '$base/s$i.mp4', server: 'src$i', quality: i == 0 ? '1080p' : '720p', type: 'mp4', headers: const {})];
          },
        ),
    ];
    final s = session(many);
    final hit = await s.bestHitAll(stop: () => false, enough: 2, wait: const Duration(milliseconds: 300));
    expect(hit, isNotNull);
    expect(peak, lessThanOrEqualTo(12));
  });

  test('MetaAddons.search bounds concurrent catalog queries when many addons exist', () async {
    var active = 0;
    var peak = 0;
    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    srv.listen((req) async {
      active++;
      if (active > peak) peak = active;
      await Future<void>.delayed(const Duration(milliseconds: 60));
      active--;
      req.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'metas': []}));
      await req.response.close();
    });
    final prev = Addons.list.value;
    MetaAddons.debugReset();
    try {
      Addons.list.value = [
        for (var i = 0; i < 14; i++)
          Addon(
            manifestUrl: 'http://127.0.0.1:${srv.port}/a$i/manifest.json',
            id: 'a.$i',
            name: 'Addon $i',
            catalogs: [const AddonCatalog(type: 'movie', id: 'cat', name: 'Movies', search: true)],
          ),
      ];
      final res = await MetaAddons.search('matrix');
      expect(res, isEmpty);
      expect(peak, inInclusiveRange(1, 6));
    } finally {
      Addons.list.value = prev;
      MetaAddons.debugReset();
      await srv.close(force: true);
    }
  });

  group('asked again after the rush', () {
    FilmSource shySource(String id, List<String> paths, List<DateTime> asked, {int shy = 1, bool throws = false}) => FilmSource(
      id: id,
      name: id,
      note: '',
      scraper: (q) async {
        asked.add(DateTime.now());
        await Future<void>.delayed(const Duration(milliseconds: 20));
        if (asked.length <= shy) {
          if (throws) throw const SocketException('turned away');
          return const [];
        }
        return [for (final p in paths) FoundStream(url: '$base$p', server: id, quality: '1080p', type: 'mp4', headers: const {})];
      },
    );

    test('it is asked once more when the rush is over, still looking meanwhile, and its links come in', () async {
      final asked = <DateTime>[];
      final s = session([
        source('quick', const Duration(milliseconds: 30), ['/quick.mp4']),
        shySource('shy', ['/shy.mp4'], asked),
        source('slow', const Duration(milliseconds: 600), ['/slow.mp4']),
      ]);
      final started = DateTime.now();
      final hit = await s.firstHitAll(stop: () => false);
      expect(hit?.source.id, 'quick');
      final shy = s.sources.firstWhere((x) => x.source.id == 'shy');
      expect(shy.state, FilmState.trying);
      await Future<void>.delayed(const Duration(milliseconds: 1000));
      expect(asked.length, 2);
      expect(asked[1].difference(started), greaterThanOrEqualTo(const Duration(milliseconds: 550)));
      expect(shy.state, FilmState.ready);
      expect(shy.links.single.name, 'Link 1');
    });

    test('a source turned away (an error, not an empty answer) is asked again too', () async {
      final asked = <DateTime>[];
      final s = session([shySource('shy', ['/shy.mp4'], asked, throws: true), source('other', const Duration(milliseconds: 100), ['/dead.mp4'])]);
      final hit = await s.firstHitAll(stop: () => false);
      expect(hit?.source.id, 'shy');
      expect(asked.length, 2);
    });

    test('once only: still nothing on the second ask, nothing for this one', () async {
      final asked = <DateTime>[];
      final s = session([shySource('never', const [], asked, shy: 99), source('a', const Duration(milliseconds: 50), ['/a.mp4'])]);
      expect((await s.firstHitAll(stop: () => false))?.source.id, 'a');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(asked.length, 2);
      expect(s.sources.firstWhere((x) => x.source.id == 'never').state, FilmState.dead);
    });

    test('the best of the first seconds asks again the same way', () async {
      final asked = <DateTime>[];
      final s = session([shySource('shy', ['/shy.mp4'], asked), source('slow', const Duration(milliseconds: 300), ['/slow.mp4'])]);
      final hit = await s.bestHitAll(stop: () => false, wait: const Duration(milliseconds: 200));
      expect(hit?.source.id, 'slow');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(asked.length, 2);
      expect(s.sources.firstWhere((x) => x.source.id == 'shy').state, FilmState.ready);
    });

    test('no second ask once told to stop', () async {
      final asked = <DateTime>[];
      var stopped = false;
      final s = session([shySource('shy', ['/shy.mp4'], asked), source('slow', const Duration(milliseconds: 200), ['/dead.mp4'])]);
      Timer(const Duration(milliseconds: 60), () => stopped = true);
      expect(await s.firstHitAll(stop: () => stopped), isNull);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(asked.length, 1);
      expect(s.sources.firstWhere((x) => x.source.id == 'shy').state, FilmState.dead);
    });

    test('one source at a time: asked once, as before', () async {
      final asked = <DateTime>[];
      final s = session([shySource('shy', ['/shy.mp4'], asked), source('b', const Duration(milliseconds: 20), ['/b.mp4'])]);
      expect((await s.firstHit(stop: () => false))?.source.id, 'b');
      expect(asked.length, 1);
      expect(s.sources.first.state, FilmState.dead);
    });

    test('no more than four second asks out at once', () async {
      var out = 0, most = 0;
      final calls = <String, int>{};
      FilmSource busy(String id) => FilmSource(
        id: id,
        name: id,
        note: '',
        scraper: (q) async {
          final n = calls[id] = (calls[id] ?? 0) + 1;
          if (n == 1) return const [];
          most = math.max(most, ++out);
          await Future<void>.delayed(const Duration(milliseconds: 60));
          out--;
          return const [];
        },
      );
      final s = session([for (var i = 0; i < 10; i++) busy('s$i')]);
      expect(await s.firstHitAll(stop: () => false), isNull);
      expect(calls.values.every((n) => n == 2), isTrue, reason: '$calls');
      expect(most, 4);
    });
  });

  test('MyList.bump moves a saved show to the top of My List', () async {
    SharedPreferences.setMockInitialValues({});
    await MyList.reload();
    const showA = Media(id: 101, title: 'Show A', isTv: true);
    const showB = Media(id: 202, title: 'Show B', isTv: true);
    MyList.toggle(showA);
    MyList.toggle(showB);
    expect(MyList.items.value.first.media.id, 202);
    expect(MyList.bump(showA), isTrue);
    expect(MyList.items.value.first.media.id, 101);
  });

  test('FilmLink.linesOf parses 720p60 cleanly without outranking 4K', () {
    expect(FilmLink.linesOf('4K'), 2160);
    expect(FilmLink.linesOf('2160p'), 2160);
    expect(FilmLink.linesOf('1080p'), 1080);
    expect(FilmLink.linesOf('720p60'), 720);
    expect(FilmLink.linesOf('480p'), 480);
    expect(FilmLink.linesOf('Auto'), 0);
  });
}
