// CloudStream repositories and their extensions, with an engine that is only pretended
// (fake_cloudstream.dart): reading a repository, checking a file, telling titles apart, links as
// they are found, what happens when an extension or the engine itself goes wrong, catalogs, rooms.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vyse_tv/data/catalog/meta_addons.dart';
import 'package:vyse_tv/data/sources/addons.dart';
import 'package:vyse_tv/data/sources/cloudstream/cs_engine.dart';
import 'package:vyse_tv/data/sources/cloudstream/cs_files.dart';
import 'package:vyse_tv/data/sources/cloudstream/cs_find.dart';
import 'package:vyse_tv/data/sources/cloudstream/cs_host.dart';
import 'package:vyse_tv/data/sources/cloudstream/cs_match.dart';
import 'package:vyse_tv/data/sources/cloudstream/cs_relay.dart';
import 'package:vyse_tv/data/sources/cloudstream/cs_repo.dart';
import 'package:vyse_tv/data/sources/cloudstream/cs_torrent.dart';
import 'package:vyse_tv/data/sources/plugins/js_plugins.dart';
import 'package:vyse_tv/data/sources/plugins/plugin_catalogs.dart';

import 'fake_cloudstream.dart';

const _repo = 'https://ext.test/repo.json';

Map<String, Object?> _ext(String name, {List<String> types = const ['Movie', 'TvSeries'], int status = 1, String? hash, int version = 3, String lang = 'en'}) => {
  'name': name,
  'internalName': name,
  'url': 'builds/$name.cs3',
  'version': version,
  'status': status,
  'tvTypes': types,
  'language': lang,
  'fileHash': ?hash,
};

String _hash(String body) => 'sha256-${sha256.convert(utf8.encode(body))}';

/// This device as the web: it serves [_pages] (by path) and says what was [_served].
late HttpServer _server;
Map<String, String> _pages = const {};
final _served = <String>[];

/// The repository on it.
String get _live => 'http://127.0.0.1:${_server.port}/repo.json';

Future<void> _web(Map<String, String> pages, Future<void> Function() body) {
  _pages = pages;
  _served.clear();
  return body();
}

Map<String, Object?> _film({String title = 'The Long Road', int year = 2019}) => {
  'title': title, 'originalTitle': title, 'titles': [title], 'year': year, 'isTv': false, 'type': 'movie', 'isAnime': false, 'imdbId': 'tt100', 'tmdbId': 5,
};

Map<String, Object?> _hit(String name, {String type = 'Movie', int? year, String? url}) => {'name': name, 'url': url ?? 'https://s.example/$name', 'type': type, 'year': year};

Map<String, Object?> _ep(int? season, int? episode, {String dub = 'None', String? data}) => {'name': 'E', 'season': season, 'episode': episode, 'data': data ?? '$season-$episode-$dub', 'dub': dub};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  late Directory dir;

  setUpAll(() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((r) async {
      _served.add(r.uri.path);
      final p = _pages[r.uri.path];
      r.response.statusCode = p == null ? 404 : 200;
      if (p != null) r.response.add(utf8.encode(p));
      await r.response.close();
    });
  });
  tearDownAll(() => _server.close(force: true));

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('vyse_cs_');
    PluginRepos.debugDir = dir;
    PluginRepos.debugReset();
    CsFind.debugReset();
    PluginCatalogs.debugReset();
    await CsHost.debugReset();
    CsFind.episodesBefore = (_, _) async => null;
  });
  tearDown(() async {
    await CsHost.debugReset();
    CsHost.quietAfter = const Duration(minutes: 4);
    PluginRepos.debugDir = null;
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('links people paste', () {
    test('the app\'s own kinds of link', () {
      expect(csRepoLink('cloudstreamrepo://ext.test/repo.json'), 'https://ext.test/repo.json');
      expect(csRepoLink(' https://cs.repo/?ext.test/repo.json'), 'https://ext.test/repo.json');
      expect(csRepoLink('https://cs.repo/?https%3A%2F%2Fext.test%2Frepo.json'), 'https://ext.test/repo.json');
      expect(csRepoLink('cloudstreamrepo://https://ext.test/repo.json'), 'https://ext.test/repo.json');
      expect(csRepoLink('https://ext.test/repo.json'), isNull);
      expect(csRepoLink('cloudstreamrepo://'), isNull);
    });

    test('short codes', () {
      expect('${csShortCode('mycode')}', 'https://cutt.ly/mycode');
      expect('${csShortCode('!mycode')}', 'https://py.md/mycode');
      for (final no in ['two words', 'https://ext.test/repo.json', 'ext.test', 'a', '']) {
        expect(csShortCode(no), isNull, reason: no);
      }
    });

    test('a code is only looked up: where it leads is read, its page is not opened', () async {
      final asked = <String>[];
      http.Client web(String? to, [int status = 301]) => MockClient((r) async {
        asked.add('${r.url}');
        expect(r.followRedirects, isFalse);
        return http.Response('', status, headers: {'location': ?to});
      });
      expect(await csResolve('mycode', client: web('https://ext.test/repo.json')), 'https://ext.test/repo.json');
      expect(await csResolve('!mycode', client: web('cloudstreamrepo://ext.test/r.json')), 'https://ext.test/r.json');
      expect(await csResolve('nobody', client: web('https://cutt.ly/404')), isNull);
      expect(await csResolve('nobody', client: web(null, 200)), isNull);
      expect(asked, ['https://cutt.ly/mycode', 'https://py.md/mycode', 'https://cutt.ly/nobody', 'https://cutt.ly/nobody']);
    });
  });

  group('a repository', () {
    test('its lists read, each extension once; one list missing is no matter', () async {
      final r = await readCsRepo(
        {'name': 'Mine', 'pluginLists': ['https://ext.test/a.json', 'b/b.json', 'https://ext.test/gone.json', 'file:///etc/x']},
        _repo,
        (u) async => switch (u) {
          'https://ext.test/a.json' => jsonEncode([_ext('One'), _ext('One'), _ext('Down', status: 0), {'name': 'No link'}, 'junk']),
          'https://ext.test/b/b.json' => jsonEncode([_ext('Two', types: ['Anime', 'OVA'])]),
          _ => throw StateError('gone'),
        },
      );
      expect(r.name, 'Mine');
      expect([for (final p in r.plugins) p.id], ['One', 'Down', 'Two']);
      expect(r.plugins[0].url, 'https://ext.test/builds/One.cs3');
      expect(r.plugins[1].cs!.down, isTrue);
      expect(r.plugins[2].url, 'https://ext.test/b/builds/Two.cs3');
      expect(r.plugins[2].types, ['tv', 'anime']);
    });

    test('no list that can be read says so', () {
      expect(readCsRepo({'pluginLists': ['https://ext.test/a.json']}, _repo, (_) async => throw StateError('gone')), throwsFormatException);
      expect(readCsRepo({'pluginLists': const []}, _repo, (_) async => ''), throwsFormatException);
    });

    test('kinds: live alone is asked for no film, 18+ is told', () {
      expect(csKinds(['Live']), ['live']);
      expect(csKinds(['NSFW']), ['movie', 'tv']);
      expect(csKinds(['Movie', 'Live']), ['movie']);
      expect(csEntry(_ext('X', types: ['NSFW']), Uri.parse(_repo))!.isAdult, isTrue);
      final back = PluginEntry.fromJson(jsonDecode(jsonEncode(csEntry(_ext('L', types: ['Live'], hash: _hash('x')), Uri.parse(_repo))!.toJson())))!;
      expect(back.types, ['live']);
      expect(back.cs!.hash, _hash('x').substring(7));
      expect(back.cs!.tvTypes, ['Live']);
    });

    test('a file name can not leave its folder', () {
      final e = csEntry({'name': 'x', 'internalName': '../../evil', 'url': 'a.cs3', 'version': '../1'}, Uri.parse(_repo))!;
      expect(CsFiles.nameOf(e), '_evil_..1.cs3');
      expect(CsFiles.nameOf(e).contains(RegExp(r'[/\\]')), isFalse);
    });
  });

  group('names', () {
    CsWanted film([String t = 'The Long Road', int? y = 2019]) => CsWanted(titles: [t], isTv: false, year: y);
    CsWanted show(int s, int e, {String t = 'North Shore', int? y = 2018, bool anime = false, int? absolute}) =>
        CsWanted(titles: [t], isTv: true, year: y, season: s, episode: e, anime: anime, absolute: absolute);

    test('what sites write around a film\'s name', () {
      for (final n in ['The Long Road', 'the long road (2019)', 'The Long Road [2019] 1080p WEB-DL Hindi', 'The Lóng Road', 'Long Road', 'The Long Road (Dub)', 'O Caminho / The Long Road']) {
        expect(csJudge(film(), _hit(n)), isNotNull, reason: n);
      }
    });

    test('another film is not it', () {
      for (final n in ['The Long Road 2', 'The Long Road Home', 'Road', 'The Long Road (1987)', 'The Long Road Season 1']) {
        expect(csJudge(film(), _hit(n)), isNull, reason: n);
      }
      expect(csJudge(film(), _hit('The Long Road', year: 2005)), isNull);
      expect(csJudge(film(), _hit('The Long Road', type: 'Live')), isNull);
    });

    test('a kind its list has wrong only puts it last', () {
      final s = csCandidates(show(1, 1), [_hit('North Shore'), _hit('North Shore', type: 'TvSeries', url: 'https://s.example/right')]);
      expect([for (final c in s) (c.url.endsWith('right'), c.unsure)], [(true, false), (false, true)]);
      expect(csJudge(film(), _hit('The Long Road', type: 'TvSeries'))!.unsure, isTrue);
    });

    test('titles in the site\'s own language: only the ids tell', () {
      const w = CsWanted(titles: ['The Long Road'], isTv: false, year: 2019, imdb: 'tt100', tmdb: 5);
      final items = [_hit('Con đường dài', year: 2019), _hit('Khác', year: 1990), _hit('Đường', type: 'Live'), _hit('Dài')];
      expect(csCandidates(w, items), isEmpty);
      expect([for (final c in csNameless(w, items)) c.item['name']], ['Con đường dài', 'Dài']);
      expect(csNameless(film(), items), isEmpty);
      expect(csSameId(w, {'syncIds': {'tmdb': '5'}}), isTrue);
      expect(csSameId(w, {'syncIds': {'tmdb': '6'}}), isFalse);
      expect(csSameId(w, {'year': 2019}), isNull);
    });

    test('a later season under a name of its own', () {
      final w = CsWanted.ownSeason({'ownSeason': {'titles': ['North Shore Season 2', 'Kita no Kishi 2nd Season'], 'episode': 3, 'year': 2026}})!;
      expect((w.season, w.episode), (2, 3));
      final c = csCandidates(w, [_hit('North Shore', type: 'Anime'), _hit('Kita no Kishi 2nd Season', type: 'Anime')]);
      expect(c.first.item['name'], 'Kita no Kishi 2nd Season');
      expect(csPlays(w, c.first, {'episodes': [for (var e = 1; e < 5; e++) {'episode': e, 'data': 'd$e'}]}).single.data, 'd3');
      expect(CsWanted.ownSeason(const {}), isNull);
    });

    test('names that are numbers', () {
      expect(csJudge(film('1917', 2019), _hit('1917 (2019)')), isNotNull);
      expect(csJudge(film('Blade Runner 2049', 2017), _hit('Blade Runner 2049')), isNotNull);
      expect(csJudge(film('Se7en', 1995), _hit('Seven')), isNull);
    });

    test('a season with a title of its own', () {
      expect(csJudge(show(2, 1), _hit('North Shore Season 2', type: 'TvSeries')), isNotNull);
      expect(csJudge(show(1, 1), _hit('North Shore Season 2', type: 'TvSeries')), isNull);
      expect(csJudge(show(2, 1), _hit('North Shore 2nd Season', type: 'Anime')), isNotNull);
      expect(csJudge(show(2, 1), _hit('North Shore II', type: 'Anime')), isNotNull);
      final l = csCandidates(show(2, 1), [_hit('North Shore', type: 'TvSeries'), _hit('North Shore S2', type: 'TvSeries')]);
      expect(l.first.item['name'], 'North Shore S2');
    });

    test('ids settle it, then the year', () {
      final c = csJudge(film(), _hit('The Long Road'))!;
      const w = CsWanted(titles: ['The Long Road'], isTv: false, year: 2019, imdb: 'tt100', tmdb: 5);
      expect(csSame(w, c, {'syncIds': {'imdb': 'tt100'}, 'year': 1950}), isTrue);
      expect(csSame(w, c, {'syncIds': {'imdb': 'tt999'}, 'year': 2019}), isFalse);
      expect(csSame(w, c, {'syncIds': {'tmdb': '6'}}), isFalse);
      expect(csSame(w, c, {'year': 2012}), isFalse);
      expect(csSame(w, c, const {}), isNull);
    });

    test('an episode: by season, straight through, dubbed and subtitled', () {
      CsCandidate at(CsWanted w, String n) => csJudge(w, _hit(n, type: 'TvSeries'))!;
      var w = show(2, 3);
      expect(csPlays(w, at(w, 'North Shore'), {'episodes': [_ep(1, 3), _ep(2, 3), _ep(2, 4)]}).single.data, '2-3-None');
      expect(csPlays(w, at(w, 'North Shore'), {'episodes': [_ep(1, 3), _ep(3, 3)]}), isEmpty);
      // one long list
      expect(csPlays(w, at(w, 'North Shore'), {'episodes': [for (var i = 1; i < 30; i++) _ep(null, i)]}), isEmpty);
      w = show(2, 3, absolute: 15);
      expect(csPlays(w, at(w, 'North Shore'), {'episodes': [for (var i = 1; i < 30; i++) _ep(null, i)]}).single.data, 'null-15-None');
      // a title for the season
      w = show(2, 3);
      expect(csPlays(w, at(w, 'North Shore Season 2'), {'episodes': [_ep(1, 2), _ep(1, 3)]}).single.data, '1-3-None');
      final both = csPlays(w, at(w, 'North Shore Season 2'), {'episodes': [_ep(null, 3, dub: 'Subbed'), _ep(null, 3, dub: 'Dubbed')]});
      expect({for (final p in both) p.dub}, {true, false});
    });
  });

  group('links', () {
    test('as the player takes them', () {
      final s = csStream('Site', {'source': 'Site', 'name': 'Fast', 'url': 'https://v.example/a.m3u8', 'type': 'M3U8', 'quality': 1080, 'referer': 'https://s.example/', 'headers': {'User-Agent': 'X', 'Range': 'bytes=0-', 'Host': 'h'}})!;
      expect((s.type, s.quality, s.server), ('hls', '1080p', 'Fast'));
      expect(s.headers, {'User-Agent': 'X', 'Referer': 'https://s.example/'});
      expect(csQuality(400), 'Auto');
      final why = <String>[];
      expect(csStream('S', {'url': 'https://v.example/a', 'type': 'DASH', 'drm': {'kid': 'x'}}, leftOut: why.add), isNull);
      expect(csStream('S', {'url': 'https://v.example/a.torrent', 'type': 'TORRENT'}, leftOut: why.add), isNull);
      expect(csStream('S', {'url': 'file:///c/x', 'type': 'VIDEO'}, leftOut: why.add), isNull);
      expect(why, hasLength(1));
    });

    test('magnets', () {
      final m = csMagnet('magnet:?xt=urn:btih:${'A' * 40}&dn=A+film&tr=udp%3A%2F%2Ft.example%3A80')!;
      expect((m.hash, m.name, m.trackers.single), ('a' * 40, 'A film', 'udp://t.example:80'));
      expect(csMagnet('magnet:?xt=urn:btih:abc'), isNull);
    });
  });

  group('a .torrent file', () {
    String s(String v) => '${v.length}:$v';
    final info = 'd${s('length')}i7e${s('name')}${s('A film.mkv')}${s('piece length')}i16384e${s('pieces')}${s('x' * 20)}e';
    final file = 'd${s('announce')}${s('udp://t.example:80')}${s('announce-list')}ll${s('udp://t.example:80')}el${s('udp://u.example:80')}ee${s('info')}${info}e';

    test('is the magnet link of its torrent', () {
      final m = csMagnet(CsTorrent.magnet(utf8.encode(file))!)!;
      expect(m.hash, '${sha1.convert(utf8.encode(info))}');
      expect(m.name, 'A film.mkv');
      expect(m.trackers, ['udp://t.example:80', 'udp://u.example:80']);
      for (final bad in ['', 'd', '<html>', 'd4:infoe', file.substring(0, 90), 'd4:infod4:name1:aee', 'd4:info99999999999:', 'l' * 500]) {
        expect(CsTorrent.magnet(utf8.encode(bad)), isNull, reason: bad);
      }
    });
  });

  // ── with a repository and the pretended engine ──

  Map<String, String> repoPages(List<Map<String, Object?>> exts, {Map<String, String> files = const {}}) => {
    '/repo.json': jsonEncode({'name': 'Mine', 'pluginLists': ['plugins.json']}),
    '/plugins.json': jsonEncode(exts),
    for (final e in exts) '/${e['url']}': files[e['name']] ?? 'file of ${e['name']}',
  };

  /// An engine whose extensions each have one site of their own name.
  FakeCloudStream engine(Map<String, FakeAnswer> more, {Map<String, List<Object?>> sites = const {}}) {
    final f = FakeCloudStream({
      'hello': (_) => {'protocol': 1},
      'loadPlugin': (p) {
        final name = '${p['path']}'.split(Platform.pathSeparator).last.split('_').first;
        return {'providers': sites[name] ?? [fakeSite(name)]};
      },
      ...more,
    });
    CsHost.start = () async => f;
    return f;
  }

  test('nothing is downloaded with the repository but its lists; an extension comes when first used', () async {
    await _web(repoPages([_ext('One', hash: _hash('file of One')), _ext('Two')]), () async {
      final info = await PluginRepos.install(_live);
      expect(_served, ['/repo.json', '/plugins.json']);
      final f = engine({'search': (_) => {'items': const []}});
      expect(await PluginRepos.find(_live, _film()), isEmpty, reason: 'none picked');
      expect(f.asked, isEmpty);
      await PluginRepos.find(_live, _film(), picked: ['One']);
      expect(_served.where((s) => s.endsWith('.cs3')), ['/builds/One.cs3']);
      expect(f.of('loadPlugin').single['path'], endsWith(CsFiles.nameOf(info.plugins.first)));
    });
  });

  test('a file that is not what the repository says never reaches the engine', () async {
    await _web(repoPages([_ext('One', hash: _hash('something else'))]), () async {
      await PluginRepos.install(_live);
      final f = engine({});
      expect(await PluginRepos.find(_live, _film(), picked: ['One']), isEmpty);
      expect(f.of('loadPlugin'), isEmpty);
      expect(dir.listSync(recursive: true).where((x) => x.path.contains('.cs3')), isEmpty);
      expect(PluginLog.lines.value.toString(), contains('was not installed'));
    });
  });

  test('a new version takes the old file\'s place; one that went down is not asked', () async {
    await _web(repoPages([_ext('One')]), () async {
      final info = await PluginRepos.install(_live);
      await PluginRepos.csFile(_live, info.plugins.single);
    });
    List<String> files() => [for (final x in dir.listSync(recursive: true)) if (x.path.endsWith('.cs3')) x.uri.pathSegments.last];
    expect(files(), ['One_3.cs3']);
    await _web(repoPages([_ext('One', version: 4, status: 0)]), () async {
      final info = await PluginRepos.install(_live);
      expect(files(), isEmpty);
      expect(info.plugins.single.cs!.down, isTrue);
      final f = engine({});
      expect(await PluginRepos.find(_live, _film(), picked: ['One']), isEmpty);
      expect(f.asked, isEmpty);
    });
  });

  test('the film found, its links told as they come', () async {
    await _web(repoPages([_ext('One')]), () async {
      await PluginRepos.install(_live);
      final go = Completer<void>();
      late FakeCloudStream f;
      f = engine({
        'search': (_) => {'items': [_hit('The Long Road Home'), _hit('The Long Road', year: 2019, url: 'u1')]},
        'load': (p) => {'name': 'The Long Road', 'url': p['url'], 'dataUrl': 'data1'},
        'loadLinks': (p) async {
          expect(p['data'], 'data1');
          final one = {'source': 'One', 'name': 'A', 'url': 'https://v.example/1.m3u8', 'type': 'M3U8', 'quality': 720};
          f.event({'event': 'linkFound', 'tell': p['tell'], 'link': one});
          await go.future;
          return {'links': [one, {'source': 'One', 'name': 'B', 'url': 'https://v.example/2.mp4', 'type': 'VIDEO', 'quality': 1080}], 'subtitles': [{'lang': 'English', 'url': 'https://v.example/s.vtt', 'headers': {'Referer': 'r'}}], 'completed': true};
        },
      });
      final some = <int>[];
      final all = PluginRepos.find(_live, _film(), picked: ['One'], onSome: (l) {
        some.add(l.length);
        if (!go.isCompleted) go.complete();
      });
      final hits = await all;
      expect(some.first, 1);
      expect([for (final h in hits) h.stream.url], ['https://v.example/1.m3u8', 'https://v.example/2.mp4']);
      expect(hits.first.stream.subtitles.single.url, 'https://v.example/s.vtt');
      // (its site is told what the extension says, and a browser's name as CloudStream's player gives)
      final played = Addons.pluginStream(Addon.ofPlugins((await PluginRepos.local(_live))!, picked: ['One']), hits.first);
      expect(played.exactHeaders, isTrue);
      expect(played.headers, {'User-Agent': csAgent, ...hits.first.stream.headers});
      expect(f.of('load').single['url'], 'u1');
    });
  });

  test('leaving stops the search, and an extension that hangs holds up nobody', () async {
    await _web(repoPages([_ext('Hang'), _ext('Quick')]), () async {
      await PluginRepos.install(_live);
      final stopped = Completer<void>(), hangs = Completer<void>();
      final f = engine({
        'search': (_) => {'items': [_hit('The Long Road', url: 'u')]},
        'load': (p) => {'name': 'The Long Road', 'dataUrl': '${p['provider']}'},
        'loadLinks': (p) async {
          if (p['data'] == 'Hang') {
            hangs.complete();
            await stopped.future;
          }
          // (quick, but not before the other one hangs: there would be nothing to stop yet)
          await hangs.future;
          return {'links': [{'source': 'S', 'name': '${p['data']}', 'url': 'https://v.example/${p['data']}', 'type': 'VIDEO', 'quality': 400}]};
        },
        'stopLinks': (p) {
          stopped.complete();
          return {'stopped': true};
        },
      });
      final left = Completer<void>();
      final got = Completer<List<String>>();
      final all = PluginRepos.find(_live, _film(), picked: ['Hang', 'Quick'], stop: left.future, onSome: (l) {
        if (!got.isCompleted) got.complete([for (final h in l) h.plugin.id]);
      });
      expect(await got.future, ['Quick']);
      expect(f.of('stopLinks'), isEmpty);
      left.complete();
      await all.timeout(const Duration(seconds: 5));
      expect(f.of('stopLinks'), hasLength(1));
    });
  });

  test('the engine crashes: it starts again, and what crashed it twice sits out', () async {
    await _web(repoPages([_ext('Bad')]), () async {
      await PluginRepos.install(_live);
      var starts = 0;
      late FakeCloudStream f;
      CsHost.start = () async {
        starts++;
        return f = FakeCloudStream({
          'loadPlugin': (_) => {'providers': [fakeSite('Bad')]},
          'search': (_) {
            f.crash('native crash');
            return Completer<Object?>().future;
          },
        });
      };
      for (var i = 0; i < 4; i++) {
        PluginRepos.debugReset();
        expect(await PluginRepos.find(_live, _film(), picked: ['Bad']), isEmpty);
      }
      expect(starts, 2);
      expect(PluginLog.lines.value.toString(), contains('stopped twice'));
    });
  });

  test('quiet for a while, the engine ends; the next question starts another', () async {
    CsHost.quietAfter = const Duration(milliseconds: 60);
    var starts = 0;
    final all = <FakeCloudStream>[];
    CsHost.start = () async {
      starts++;
      all.add(FakeCloudStream(const {}));
      return all.last;
    };
    await CsHost.engine();
    expect(CsHost.running.value, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(CsHost.running.value, isFalse);
    expect(all.single.closed, isTrue);
    await CsHost.engine();
    expect(starts, 2);
  });

  test('18+: not asked unless picked, nor an 18+ site inside another extension', () async {
    await _web(repoPages([_ext('Plain'), _ext('Adult', types: ['NSFW'])]), () async {
      await PluginRepos.install(_live);
      final f = engine({'search': (_) => {'items': const []}}, sites: {'Plain': [fakeSite('Plain'), fakeSite('Hidden', types: ['NSFW'])]});
      await PluginRepos.find(_live, _film(), picked: ['Plain']);
      expect({for (final s in f.of('search')) s['provider']}, {'Plain'});
    });
  });

  test('a room\'s host can not make this device run an extension that was not picked here', () async {
    await _web(repoPages([_ext('One')]), () async {
      await PluginRepos.install(_live);
      final f = engine({});
      expect(await PluginRepos.findFor(_live, _film(), only: 'One'), isEmpty);
      expect(f.asked, isEmpty);
      final ref = PluginRef(repo: _live, id: 'One', name: 'One', cs: true);
      expect(PluginRef.fromJson(jsonDecode(jsonEncode(ref.toJson())))!.cs, isTrue);
      expect(Addons.canFind(ref), isFalse);
    });
  });

  test('a show whose site calls everything a film is found, and one in the site\'s own words by its ids', () async {
    for (final own in [false, true]) {
      await _web(repoPages([_ext('One')]), () async {
        await PluginRepos.install(_live);
        engine({
          'search': (p) => {'items': [_hit(own ? 'Bờ Bắc' : 'North Shore')]},
          'load': (p) => {
            'name': 'x', 'type': 'TvSeries', 'year': 2018, 'url': p['url'], if (own) 'syncIds': {'tmdb': '77'},
            'episodes': [for (var e = 1; e < 4; e++) {'name': 'E$e', 'season': 1, 'episode': e, 'data': 'd$e'}],
          },
          'loadLinks': (p) => {'links': [{'source': 'One', 'name': 'One', 'url': 'https://v.example/${p['data']}.mp4', 'type': 'VIDEO', 'quality': 720}]},
        });
        final hits = await PluginRepos.findFor(_live, {'title': 'North Shore', 'titles': ['North Shore'], 'year': 2018, 'isTv': true, 'tmdbId': 77, 'season': 1, 'episode': 2, 'isAnime': false}, only: 'One', picked: ['One']);
        expect([for (final h in hits) h.stream.url], ['https://v.example/d2.mp4'], reason: '$own');
      });
      CsFind.debugReset();
    }
  });

  test('a link its extension fetches itself plays through this device', () async {
    final asked = <Uri>[];
    final fetcher = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    fetcher.listen((r) async {
      asked.add(r.uri);
      r.response.statusCode = r.headers.value('X-Sky-Token') == 'word' ? 200 : 403;
      r.response.write('film');
      await r.response.close();
    });
    await _web(repoPages([_ext('One')]), () async {
      await PluginRepos.install(_live);
      engine({
        'search': (p) => {'items': [_hit('The Long Road', year: 2019)]},
        'load': (p) => {'name': 'The Long Road', 'type': 'Movie', 'year': 2019, 'url': p['url'], 'dataUrl': 'x'},
        'loadLinks': (p) => {'links': [{'source': 'One', 'name': 'One', 'url': 'https://v.example/a.mp4', 'type': 'VIDEO', 'quality': 720, 'interceptor': 'h1'}]},
        // (as the engine writes it: Engine.kt, video)
        'video': (p) => {'plugin': 'x.cs3', 'port': fetcher.port, 'token': 'word'},
      });
      final hits = await PluginRepos.findFor(_live, _film(), only: 'One', picked: ['One']);
      expect(hits, hasLength(1));
      final c = HttpClient();
      final a = await (await c.getUrl(Uri.parse(hits.single.stream.url))).close();
      expect((a.statusCode, await a.transform(utf8.decoder).join()), (200, 'film'));
      expect(asked.single.queryParameters['url'], 'https://v.example/a.mp4');
      expect(asked.single.queryParameters['handle'], 'h1');
      c.close(force: true);
    });
    await CsRelay.instance.close();
    await fetcher.close(force: true);
  });

  for (final both in [false, true]) {
    test(both ? 'a .torrent file is not asked for where the site gives magnet links' : 'a .torrent file found by an extension plays', () async {
      final info = 'd4:name1:A6:pieces20:${'x' * 20}e', hash = '${sha1.convert(utf8.encode(info))}';
      final magnet = 'magnet:?xt=urn:btih:${'b' * 40}';
      await _web({...repoPages([_ext('One')]), '/a.torrent': 'd4:info${info}e', '/b.torrent': 'gone'}, () async {
        await PluginRepos.install(_live);
        engine({
          'search': (p) => {'items': [_hit('The Long Road', year: 2019)]},
          'load': (p) => {'name': 'The Long Road', 'type': 'Movie', 'year': 2019, 'url': p['url'], 'dataUrl': 'x'},
          'loadLinks': (p) => {
            'links': [
              for (final n in ['a', 'b']) {'source': 'One', 'name': 'T$n', 'url': 'http://127.0.0.1:${_server.port}/$n.torrent', 'type': 'TORRENT', 'quality': 1080},
              if (both) {'source': 'One', 'name': 'M', 'url': magnet, 'type': 'MAGNET', 'quality': 720},
            ],
          },
        });
        final hits = await PluginRepos.findFor(_live, _film(), only: 'One', picked: ['One']);
        expect(hits, hasLength(1));
        final link = hits.single.stream;
        expect(csMagnet(link.url)!.hash, both ? 'b' * 40 : hash);
        expect(link.quality, both ? '720p' : '1080p');
        expect(_served.contains('/a.torrent'), !both);
      });
    });
  }

  test('its rows, search and titles, and playing one of them', () async {
    await _web(repoPages([_ext('One')]), () async {
      await PluginRepos.install(_live);
      final f = engine(
        {
          'mainPage': (p) => {'sections': [{'name': p['section'], 'items': p['page'] == 1 ? [_hit('Own Show', type: 'TvSeries', url: 'https://s.example/a|b:c')] : const [], 'hasNext': p['page'] == 1}]},
          'load': (p) => {'name': 'Own Show', 'url': p['url'], 'plot': 'About.', 'episodes': [_ep(1, 1, dub: 'Subbed'), _ep(1, 1, dub: 'Dubbed'), _ep(1, 2)]},
          'loadLinks': (p) => {'links': [{'source': 'One', 'name': '${p['data']}', 'url': 'https://v.example/${p['data']}', 'type': 'VIDEO', 'quality': 480}]},
        },
        sites: {'One': [fakeSite('One', rows: ['New: films'], oneByOne: true)]},
      );
      final x = await PluginRepos.csOpen(_live, 'One', describe: true);
      expect([for (final c in x.entry.catalogs) c.name], ['One', 'New: films']);
      final info = (await PluginRepos.local(_live))!;
      final a = Addon.ofPlugins(info, picked: ['One'], browse: ['One']);
      expect(a.cloudstream, isTrue);
      expect(a.catalogs, hasLength(2));
      expect(Addon.ofPlugins(info, picked: ['One']).catalogs, isEmpty, reason: 'its rows start off');
      expect(Addon.ofPlugins(info).streams, isFalse);
      final row = a.catalogs.firstWhere((c) => !c.searchOnly);
      final page = await PluginCatalogs.page(a, row);
      final m = (page['metas'] as List).single as Map;
      expect(m['type'], 'series');
      final next = await PluginCatalogs.page(a, row, skip: 1);
      expect(next['metas'], isEmpty);
      expect([for (final p in f.of('mainPage')) p['page']], [1, 2]);
      final meta = (await PluginCatalogs.meta(a, 'series', '${m['id']}'))['meta'] as Map;
      final videos = meta['videos'] as List;
      expect(videos, hasLength(2));
      final own = PluginCatalogs.unwrap(_live, '${(videos.first as Map)['id']}')!;
      final hits = await PluginRepos.findFor(_live, {'ownId': own.own, 'isTv': true, 'season': 1, 'episode': 1, 'title': 'Own Show'}, only: own.plugin, picked: ['One']);
      expect({for (final h in hits) h.stream.audio}, {'Sub', 'Dub'});
      expect(f.of('load').map((p) => p['url']).toSet(), {'https://s.example/a|b:c'});
    });
  });

  test('everything an extension says of a title reaches its page', () async {
    await _web(repoPages([_ext('One')]), () async {
      await PluginRepos.install(_live);
      final airs = DateTime.now().add(const Duration(days: 2)).millisecondsSinceEpoch ~/ 1000;
      engine({
        'mainPage': (p) => {'sections': [{'name': p['section'], 'items': [_hit('Rich', type: 'Anime', url: 'https://s.example/rich')], 'hasNext': false}]},
        'load': (p) => {
          'name': 'Rich', 'url': p['url'], 'type': 'Anime', 'contentRating': 'PG-13', 'showStatus': 'Ongoing',
          'syncIds': {'imdb': 'tt1234567', 'tmdb': '77', 'mal': '5'},
          'nextAiring': {'episode': 3, 'unixTime': airs, 'season': 1},
          'actors': [
            {'name': 'Fern', 'image': 'https://i.example/fern.png', 'role': 'Main', 'voiceActor': {'name': 'Ana Voice', 'image': null}},
            {'name': 'Himmel', 'image': 'https://image.tmdb.org/t/p/original/h1.jpg', 'role': 'Supporting', 'roleString': 'Hero'},
            {'name': 'Stark', 'image': null, 'role': 'Supporting'},
            {'name': ' '},
          ],
          'trailers': [
            {'url': 'https://www.youtube.com/watch?app=x&v=tR8YH0G67Rk', 'raw': false},
            {'url': 'https://youtu.be/tR8YH0G67Rk?si=1', 'raw': false},
            {'url': 'https://v.example/trailer.mp4', 'raw': true},
          ],
          'recommendations': [
            {..._hit('Sequel', type: 'Anime', url: 'https://s.example/rich2'), 'apiName': 'One'},
            {..._hit('Elsewhere', url: 'https://t.example/x'), 'apiName': 'Two'},
            _hit('Grown-up', type: 'NSFW', url: 'https://s.example/n'),
            _hit('Itself', type: 'Anime', url: 'https://s.example/rich'),
          ],
          'episodes': [{..._ep(1, 1), 'runTime': 24}, _ep(1, 2)],
        },
      }, sites: {'One': [fakeSite('One', rows: ['New'])]});
      await PluginRepos.csOpen(_live, 'One', describe: true);
      final a = Addon.ofPlugins((await PluginRepos.local(_live))!, picked: ['One'], browse: ['One']);
      Addons.list.value = [a];
      addTearDown(() => Addons.list.value = const []);
      MetaAddons.debugReset();
      addTearDown(MetaAddons.debugReset);
      final item = ((await PluginCatalogs.page(a, a.catalogs.firstWhere((c) => !c.searchOnly)))['metas'] as List).single;
      final m = MetaAddons.media(item, from: a)!;
      final x = await MetaAddons.meta(m);
      final d = x.details;
      expect((x.imdb, x.media.id, x.media.key), ('tt1234567', 77, m.key));
      expect((d.certification, d.status), ('PG-13', 'Returning Series'));
      expect((d.nextEpisode!.episode, d.nextEpisode!.at.isAfter(DateTime.now())), (3, true));
      expect([for (final c in d.cast) (c.name, c.character, c.photo, c.person)], [
        ('Fern', 'Ana Voice', 'https://i.example/fern.png', 'Ana Voice'),
        ('Himmel', 'Hero', 'https://image.tmdb.org/t/p/w185/h1.jpg', null),
        ('Stark', 'Supporting', null, null),
      ]);
      expect([for (final v in d.videos) v.key], ['tR8YH0G67Rk']);
      expect([for (final r in d.recommendations) r.title], ['Sequel']);
      // (one of them opens as a title of the same extension)
      final own = PluginCatalogs.unwrap(_live, d.recommendations.single.addonId)!;
      expect(CsOwnId.read(own.own)!.url, 'https://s.example/rich2');
      expect([for (final v in x.videos) v.runtime], [24, null]);
      final t = await MetaAddons.target(m, season: 1, episode: 1);
      expect((t.imdb, t.tmdb), ('tt1234567', 77));
    });
  });

  test('a main page of one row without a name is a row all the same, by the name of its site', () async {
    await _web(repoPages([_ext('One')]), () async {
      await PluginRepos.install(_live);
      final f = engine(
        {'mainPage': (p) => {'sections': [{'name': 'Today', 'items': [_hit('Match', type: 'Live', url: 'https://s.example/m')], 'hasNext': false}]}},
        sites: {'One': [fakeSite('One', home: true)]},
      );
      await PluginRepos.csOpen(_live, 'One', describe: true);
      final a = Addon.ofPlugins((await PluginRepos.local(_live))!, picked: ['One'], browse: ['One']);
      final row = a.catalogs.singleWhere((c) => !c.searchOnly);
      expect(row.name, 'One');
      expect((await PluginCatalogs.page(a, row))['metas'], hasLength(1));
      expect(f.of('mainPage').single['section'], '');
    });
  });

  test('what you picked is kept and synced; nothing else of the repository is', () {
    final e = csEntry(_ext('One'), Uri.parse(_repo))!, two = csEntry(_ext('Two'), Uri.parse(_repo))!;
    final a = Addon.ofPlugins(PluginRepoInfo(url: _repo, name: 'Mine', plugins: [e, two]), picked: ['One']);
    final back = Addon.fromJson((jsonDecode(jsonEncode(a.toJson())) as Map).cast<String, dynamic>())!;
    expect(back.picked, ['One']);
    expect(back.cloudstream, isTrue);
    expect(back.pluginOn(e), isTrue);
    expect(back.pluginOn(two), isFalse);
    expect(jsonEncode(a.toJson()), isNot(contains('.cs3')));
  });

  test('a video its extension fetches itself plays through this device\'s relay', () async {
    final asked = <Uri>[];
    final up = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    up.listen((r) async {
      asked.add(r.uri);
      if (r.headers.value('X-Sky-Token') != 'word') {
        r.response.statusCode = 403;
      } else if (r.uri.queryParameters['url']!.contains('.m3u8')) {
        r.response.headers.set('X-Sky-Final-Url', 'https://v.example/hls/master.m3u8?t=1');
        r.response.write('#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="/key"\nseg 1.ts\nhttps://other.example/2.ts?x=%2F\n');
      } else {
        r.response.headers.set('content-range', 'bytes 0-3/9');
        r.response.statusCode = 206;
        r.response.write('data');
      }
      await r.response.close();
    });
    final url = await CsRelay.instance.wrap('https://v.example/hls/master.m3u8?t=1', endpoint: (port: up.port, token: 'word'), handle: 'h1', headers: {'Referer': 'r'});
    Future<(int, String)> get(String u, {String? range}) async {
      final c = HttpClient();
      final q = await c.getUrl(Uri.parse(u));
      if (range != null) q.headers.set('range', range);
      final r = await q.close();
      final t = await utf8.decodeStream(r);
      c.close();
      return (r.statusCode, t);
    }

    final list = (await get(url)).$2.split('\n');
    final base = url.substring(0, url.indexOf('/https/'));
    expect(list[1], '#EXT-X-KEY:METHOD=AES-128,URI="$base/https/v.example/key"');
    expect(list[2], '$base/https/v.example/hls/seg%201.ts');
    expect(list[3], '$base/https/other.example/2.ts?x=%2F');
    expect(await get(list[3], range: 'bytes=0-3'), (206, 'data'));
    expect(asked.last.queryParameters['url'], 'https://other.example/2.ts?x=%2F');
    expect(asked.last.queryParameters['handle'], 'h1');
    final sent = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(asked.last.queryParameters['h']!))));
    expect(sent, [['Referer', 'r'], ['Range', 'bytes=0-3']]);
    expect((await get(url.replaceFirstMapped(RegExp(r'/[^/]+/(\d+)/'), (m) => '/wrong/${m[1]}/'))).$1, 404);
    await CsRelay.instance.close();
    await up.close(force: true);
  });

  test('the engine\'s answers: errors, a question taken back, its end', () async {
    final f = FakeCloudStream({
      'bad': (_) => throw const FakeError('java.io.IOException', 'no'),
      'slow': (_) => Completer<Object?>().future,
    });
    final e = CsEngine(f);
    await expectLater(e.ask('bad').result, throwsA(isA<CsError>().having((x) => '$x', 'text', 'IOException: no')));
    final slow = e.ask('slow');
    slow.cancel();
    await expectLater(slow.result, throwsA(isA<CsError>().having((x) => x.cancelled, 'cancelled', true)));
    await expectLater(e.ask('slow', const {}, const Duration(milliseconds: 30)).result, throwsA(isA<TimeoutException>()));
    final last = e.ask('slow');
    f.crash('gone');
    await expectLater(last.result, throwsA(isA<CsError>().having((x) => x.stopped, 'stopped', true)));
    await expectLater(e.ask('slow').result, throwsA(isA<CsError>()));
  });
}
