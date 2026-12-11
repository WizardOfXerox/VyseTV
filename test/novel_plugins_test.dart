import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/novel/novel_library.dart';
import 'package:vyse_tv/data/novel/novel_plugins.dart';
import 'package:vyse_tv/data/profiles/profiles.dart';
import 'package:vyse_tv/data/sources/addons.dart';
import 'package:vyse_tv/data/sources/plugins/js_plugins.dart';
import 'package:vyse_tv/models/novel/novel.dart';
import 'package:vyse_tv/screens/novel/novel_sources_page.dart';
import 'package:vyse_tv/screens/novel/novels_page.dart';
import 'package:vyse_tv/widgets/section_chrome.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('parseRepoFile recognizes LNReader v3 JSON index and skips Kotlin APK rows', () {
    final jsonText = jsonEncode([
      {
        'id': 'demo-novel',
        'name': 'Demo Novel',
        'site': 'https://example.com',
        'lang': 'English',
        'version': '1.0.5',
        'url': 'plugins/en/demo-novel.js',
        'iconUrl': 'icons/en/demo-novel.png',
      },
      {
        'id': 'legacy-apk-row',
        'name': 'Legacy APK Novel',
        'site': 'https://example.org',
        'lang': 'English',
        'version': '1.0.0',
        'url': 'https://example.org/legacy.apk',
        'isNovel': true,
        'pkg': 'eu.kanade.tachiyomi.novel.example',
      },
    ]);

    expect(isPluginRepo(jsonDecode(jsonText)), isTrue);
    final parsed = parseRepoFile(jsonText, 'https://example.com/plugins/v3.0.0/.dist/plugins.min.json');
    expect(parsed.plugins.length, 1);
    final p = parsed.plugins.first;
    expect(p.id, 'demo-novel');
    expect(p.novel, isTrue);
    expect(p.lang, 'English');
    expect(p.site, 'https://example.com');
    expect(p.url, 'https://example.com/plugins/v3.0.0/.dist/plugins/en/demo-novel.js');
    expect(p.iconUrl, 'https://example.com/plugins/v3.0.0/.dist/icons/en/demo-novel.png');
  });

  test('parseRepoFile parses repo.json with novel type entry', () {
    final repoJson = jsonEncode({
      'name': 'Custom Hub',
      'plugins': [
        {
          'id': 'my-novel',
          'name': 'My Novel Site',
          'url': 'scripts/my_novel.js',
          'version': '2.1.0',
          'types': ['novel'],
          'lang': 'Japanese',
          'site': 'https://syosetu.example',
        },
      ],
    });

    final parsed = parseRepoFile(repoJson, 'https://example.com/repo.json');
    expect(parsed.name, 'Custom Hub');
    expect(parsed.plugins, hasLength(1));
    expect(parsed.plugins.first.novel, isTrue);
    expect(parsed.plugins.first.lang, 'Japanese');
  });

  test('Addon.ofPlugins isolates novel-only repo from video streams and persists novelsOff', () {
    const entry = PluginEntry(
      id: 'syosetu',
      name: 'Syosetu',
      url: 'https://example.com/syosetu.js',
      novel: true,
      types: ['novel'],
      lang: 'Japanese',
      site: 'https://ncode.syosetu.com',
    );
    final addon = Addon.ofPlugins(
      const PluginRepoInfo(url: 'https://example.com/plugins.min.json', name: 'LN Repo', plugins: [entry]),
      novelsOff: const ['syosetu'],
    );
    expect(addon.streams, isFalse);
    expect(addon.catalogs, isEmpty);
    expect(addon.novelsOff, ['syosetu']);

    final roundTrip = Addon.fromJson(addon.toJson());
    expect(roundTrip, isNotNull);
    expect(roundTrip!.novelsOff, ['syosetu']);
  });

  test('NovelPlugins response parsing normalizes items, details, and chapters', () {
    const source = NovelSource(
      repoUrl: 'https://example.com/plugins.min.json',
      pluginId: 'novelfire',
      name: 'Novel Fire',
      lang: 'English',
      site: 'https://novelfire.net',
    );
    final list = NovelPlugins.parseNovelList({
      'items': [
        {'name': 'Shadow Slave', 'path': '/book/shadow-slave', 'cover': 'https://novelfire.net/cover.jpg'},
        {'name': '', 'path': '/book/untitled', 'cover': ''},
        {'name': 'Missing Path', 'path': ''},
      ],
    }, source);
    expect(list, hasLength(2));
    expect(list.first.id, source.novelId('/book/shadow-slave'));

    final details = NovelPlugins.parseNovelDetails({
      'name': 'Shadow Slave',
      'author': 'Guiltythree',
      'status': 'Ongoing',
      'summary': 'Nightmare Spell',
      'genres': ['Action', 'Fantasy'],
      'totalPages': 3,
      'chapters': [
        {'name': 'Chapter 1: Nightmare Begins', 'path': '/ch/1', 'releaseTime': '2022-01-01', 'chapterNumber': 1},
        {'name': 'Chapter 2: First Trial', 'path': '/ch/2'},
      ],
    }, source, list.first);

    expect(details.novel.author, 'Guiltythree');
    expect(details.novel.genres, ['Action', 'Fantasy']);
    expect(details.totalPages, 3);
    expect(details.chapters, hasLength(2));
    expect(details.chapters.first.chapterNumber, 1.0);
  });

  test('NovelFavorites, NovelHistory, NovelReaderSettings persist and sync with profile keys', () async {
    SharedPreferences.setMockInitialValues({});
    await NovelFavorites.reload();
    NovelHistory.reload();
    await NovelReaderSettings.reload();

    const novel = Novel(
      id: 'nl:abc:demo-novel:/book/demo',
      title: 'Demo Novel Book',
      path: '/book/demo',
      sourceRepo: 'https://example.com/plugins.min.json',
      sourcePluginId: 'demo-novel',
      sourceName: 'Demo Novel',
      cover: 'https://example.com/c.jpg',
    );
    const chapters = [
      NovelChapter(name: 'Ch 1', path: '/ch/1'),
      NovelChapter(name: 'Ch 2', path: '/ch/2'),
    ];

    await NovelFavorites.toggle(novel);
    expect(NovelFavorites.contains(novel), isTrue);
    await NovelHistory.save(novel, 1, 0.42, chapters);

    final prog = await NovelHistory.forNovel(novel);
    expect(prog, isNotNull);
    expect(prog!.chapterIndex, 1);
    expect(prog.scrollFraction, closeTo(0.42, 0.001));
    expect(prog.chapterName, 'Ch 2');

    final favSnap = await NovelFavorites.syncSnapshot();
    expect(favSnap.keys, contains(novel.id));
    await NovelFavorites.syncApply(novel.id, null);
    expect(NovelFavorites.contains(novel), isFalse);

    await NovelReaderSettings.save(const NovelReaderSettings(fontSize: 21, theme: NovelReaderTheme.sepia, justifyText: true));
    await NovelReaderSettings.reload();
    expect(NovelReaderSettings.current.value.fontSize, 21);
    expect(NovelReaderSettings.current.value.theme, NovelReaderTheme.sepia);
    expect(NovelReaderSettings.current.value.justifyText, isTrue);

    expect(Profiles.mine('novel.favorites'), isTrue);
    expect(Profiles.mine('novel.history'), isTrue);
    expect(Profiles.mine('novel.reader.settings'), isTrue);
  });

  test('novel_runtime.js executes an LNReader v3 plugin in QuickJS (cheerio, htmlparser2, storage, proseMirror)', () async {
    final vega = File('assets/plugins/vega_runtime.js').readAsStringSync();
    final novelRt = File('assets/plugins/novel_runtime.js').readAsStringSync();
    const samplePlugin = r'''
var cheerio = require('cheerio');
var htmlparser2 = require('htmlparser2');
var { storage } = require('@libs/storage');
var { proseMirrorToHtml } = require('@libs/proseMirrorToHtml');
var { NovelStatus } = require('@libs/novelStatus');
var dayjs = require('dayjs');

function DemoPlugin() {
  this.id = 'demo-ln';
  this.name = 'Demo Novel';
  this.site = 'https://example.com';
  this.version = '1.0.0';
}
DemoPlugin.prototype.popularNovels = async function (page) {
  var $ = cheerio.load('<div class="card"><a href="/n/1">Book One</a><img src="/c.jpg"></div>');
  return [{
    name: $('.card a').text() + ' (' + (storage.get('lang') || 'en') + ')',
    path: $('.card a').attr('href'),
    cover: $('.card img').attr('src'),
  }];
};
DemoPlugin.prototype.parseNovel = async function (path) {
  storage.set('lastPath', path);
  var parsedTags = [];
  var parser = new htmlparser2.Parser({
    onopentag: function (name) { if (name === 'li') parsedTags.push('li'); },
    ontext: function (t) { if (t.trim()) parsedTags.push(t.trim()); }
  });
  parser.write('<ul><li>Ch 1</li><li>Ch 2</li></ul>');
  parser.end();
  return {
    path: path,
    name: 'Book One',
    status: NovelStatus.Ongoing,
    genres: parsedTags.slice(0, 2),
    chapters: [
      { name: 'Chapter 1', path: '/c/1', releaseTime: dayjs('2025-02-01').format('YYYY-MM-DD') }
    ]
  };
};
DemoPlugin.prototype.parseChapter = async function (path) {
  return proseMirrorToHtml({
    type: 'doc',
    content: [
      { type: 'heading', attrs: { level: 2 }, content: [{ type: 'text', text: 'Prologue' }] },
      { type: 'paragraph', content: [{ type: 'text', text: 'Hello ', marks: [{ type: 'bold' }] }, { type: 'text', text: 'world' }] }
    ]
  });
};
exports.default = new DemoPlugin();
''';

    final script = '$vega\n$novelRt\n$samplePlugin';

    final pop = await executeScriptForTest(
      script,
      const {'page': 1},
      '',
      entry: '__novelPopular',
      storage: const {'lang': 'ru'},
    );
    expect(pop['error'], isNull);
    final items = (pop['value'] as Map)['items'] as List;
    expect(items, hasLength(1));
    expect((items.first as Map)['name'], 'Book One (ru)');
    expect((items.first as Map)['cover'], 'https://example.com/c.jpg');

    final det = await executeScriptForTest(
      script,
      const {'path': '/n/1'},
      '',
      entry: '__novelDetails',
    );
    expect(det['error'], isNull);
    final val = det['value'] as Map;
    expect(val['status'], 'Ongoing');
    expect((val['chapters'] as List).first['releaseTime'], '2025-02-01');
    expect((det['storage'] as Map)['lastPath'], '/n/1');

    final ch = await executeScriptForTest(
      script,
      const {'path': '/c/1'},
      '',
      entry: '__novelChapter',
    );
    expect(ch['error'], isNull);
    expect((ch['value'] as Map)['html'], '<h2>Prologue</h2><p><strong>Hello </strong>world</p>');
  });

  testWidgets('NovelsPage renders cleanly at phone (390x844) and TV (960x540) viewports', (t) async {
    SharedPreferences.setMockInitialValues({});
    await NovelFavorites.reload();
    await NovelSourcesPrefs.reload();
    final errors = <FlutterErrorDetails>[];
    final prevOnError = FlutterError.onError;
    FlutterError.onError = errors.add;
    try {
      for (final size in const [Size(390, 844), Size(960, 540)]) {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1.0;
        addTearDown(t.view.reset);
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: const Scaffold(body: NovelsPage())));
        await t.pump(const Duration(milliseconds: 50));
        expect(find.byType(NovelsPage), findsOneWidget);
      }
      expect(errors, isEmpty);
    } finally {
      FlutterError.onError = prevOnError;
    }
  });

  test('parseRepoFile handles >100 plugins, isNovel/string types, pluginUrl, and siteless novel lists', () {
    final hugePlugins = [
      for (var i = 0; i < 125; i++)
        {
          'id': 'vid-$i',
          'name': 'Video $i',
          'url': 'https://cdn.example/vid_$i.js',
          'types': ['movie'],
        },
      {
        'id': 'late-novel-1',
        'name': 'Late Novel One',
        'pluginUrl': 'scripts/late_novel.js',
        'type': 'novel',
        'lang': 'Korean',
      },
      {
        'id': 'late-novel-2',
        'name': 'Late Novel Two',
        'url': 'scripts/late_novel_2.js',
        'isNovel': true,
        'lang': 'Chinese',
      },
    ];
    final hugeParsed = parseRepoFile(jsonEncode({'name': 'Combined', 'plugins': hugePlugins}), 'https://example.com/repo.json');
    expect(hugeParsed.plugins, hasLength(127));
    expect(hugeParsed.plugins[125].id, 'late-novel-1');
    expect(hugeParsed.plugins[125].novel, isTrue);
    expect(hugeParsed.plugins[125].types, ['novel']);
    expect(hugeParsed.plugins[125].url, 'https://example.com/scripts/late_novel.js');
    expect(hugeParsed.plugins[126].id, 'late-novel-2');
    expect(hugeParsed.plugins[126].novel, isTrue);

    final sitelessList = jsonEncode([
      {
        'id': 'siteless-jp',
        'name': 'Siteless JP',
        'lang': 'Japanese',
        'pluginUrl': 'jp/siteless.js',
        'version': '1.0.0',
      },
    ]);
    expect(isPluginRepo(jsonDecode(sitelessList)), isTrue);
    final sitelessParsed = parseRepoFile(sitelessList, 'https://example.com/index.json');
    expect(sitelessParsed.plugins, hasLength(1));
    expect(sitelessParsed.plugins.single.novel, isTrue);
    expect(sitelessParsed.plugins.single.url, 'https://example.com/jp/siteless.js');
  });

  test('novel_runtime.js supports Storage alias, DomHandler, parseDocument, and dayjs.unix', () async {
    final vega = await File('assets/plugins/vega_runtime.js').readAsString();
    final novelRt = await File('assets/plugins/novel_runtime.js').readAsString();
    const pluginCode = '''
var cheerio = require('cheerio');
var htmlparser2 = require('htmlparser2');
var storageMod = require('@libs/storage');
var Storage = storageMod.Storage;
var dayjs = require('dayjs');

exports.default = {
  id: 'dom-storage-plugin',
  name: 'Dom Storage Plugin',
  site: 'https://example.com',
  popularNovels: async function () {
    var gotDom = null;
    var handler = new htmlparser2.DomHandler(function (err, dom) {
      if (!err) gotDom = dom;
    });
    var parser = new htmlparser2.Parser(handler);
    parser.write('<div class="item"><span>Alpha</span></div>');
    parser.end();
    var doc = htmlparser2.parseDocument('<p>Beta</p>');
    Storage.set('ts', dayjs.unix(1700000000).format('YYYY'));
    return [{
      name: (gotDom && gotDom[0] ? gotDom[0].children[0].children[0].data : '') + '-' + doc[0].children[0].data + '-' + Storage.get('ts'),
      path: '/a'
    }];
  },
  searchNovels: async function () { return []; },
  parseNovel: async function (p) { return { path: p, name: 'A', chapters: [] }; },
  parseChapter: async function () { return ''; }
};
''';
    final res = await executeScriptForTest(
      '$vega\n$novelRt\n$pluginCode',
      const {'page': 1},
      '',
      entry: '__novelPopular',
    );
    expect(res['error'], isNull);
    final items = (res['value'] as Map)['items'] as List;
    expect(items, hasLength(1));
    expect((items.first as Map)['name'], 'Alpha-Beta-2023');
    expect((res['storage'] as Map)['ts'], '2023');
  });

  testWidgets('NovelsPage displays non-English and >6 installed novel sources in strip', (t) async {
    SharedPreferences.setMockInitialValues({});
    final prevAddons = Addons.list.value;
    final prevPluginCall = debugPluginCall;
    PluginRepos.debugReset();
    debugPluginCall = (code, entry, args) async => const {'value': {'items': <Object?>[]}};
    final tmp = Directory.systemTemp.createTempSync('novels_visible_');
    addTearDown(() {
      debugPluginCall = prevPluginCall;
      PluginRepos.debugReset();
      PluginRepos.debugDir = null;
      Addons.list.value = prevAddons;
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });
    PluginRepos.debugDir = tmp;

    const repoUrl = 'https://example.com/novels-repo.json';
    final repoDir = Directory('${tmp.path}${Platform.pathSeparator}${PluginRepos.repoKey(repoUrl)}')..createSync(recursive: true);
    final entries = [
      const PluginEntry(
        id: 'jp-1',
        name: 'Syosetu Mirror',
        url: 'https://example.com/jp_1.js',
        novel: true,
        types: ['novel'],
        lang: 'Japanese',
        site: 'https://jp.example',
      ),
      for (var i = 1; i <= 7; i++)
        PluginEntry(
          id: 'en-$i',
          name: 'English Novel $i',
          url: 'https://example.com/en_$i.js',
          novel: true,
          types: const ['novel'],
          lang: 'English',
          site: 'https://en$i.example',
        ),
    ];
    final info = PluginRepoInfo(url: repoUrl, name: 'Test Novel Repo', plugins: entries);
    File('${repoDir.path}${Platform.pathSeparator}index.json').writeAsStringSync(
      jsonEncode({
        'url': repoUrl,
        'name': info.name,
        'plugins': [for (final p in entries) p.toJson()],
      }),
    );
    for (final e in entries) {
      File('${repoDir.path}${Platform.pathSeparator}${e.id}.js').writeAsStringSync(
        composeNovelPlugin(
          e.id,
          '1.0.0',
          'exports.default = { id: "${e.id}", name: "${e.name}", site: "${e.site}", popularNovels: async () => [], searchNovels: async () => [], parseNovel: async (p) => ({ path: p, name: "", chapters: [] }), parseChapter: async () => "" };',
        ),
      );
    }

    await t.runAsync(() async {
      await NovelFavorites.reload();
      await NovelSourcesPrefs.reload();
      Addons.list.value = [Addon.ofPlugins(info)];
      await PluginRepos.local(repoUrl);
    });

    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);

    await t.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: const Scaffold(body: NovelsPage())));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump(const Duration(milliseconds: 50));

    expect(find.text('Syosetu Mirror · Japanese'), findsOneWidget);
    final strip = find.descendant(
      of: find.byKey(const ValueKey('novel-sources-strip')),
      matching: find.byType(Scrollable),
    );
    await t.scrollUntilVisible(
      find.text('English Novel 7 · English'),
      200,
      scrollable: strip,
    );
    expect(find.text('English Novel 7 · English'), findsOneWidget);
  });

  test('applyBrowserPluginHeaders populates MangaSite-style browser defaults without overriding explicit headers', () {
    final defaults = <String, String>{};
    applyBrowserPluginHeaders(defaults, Uri.parse('https://novgo.net/most-popular?page=1'));
    expect(defaults['User-Agent'], contains('Chrome/131.0.0.0'));
    expect(defaults['Accept'], contains('text/html'));
    expect(defaults['Accept-Language'], 'en-US,en;q=0.9');
    expect(defaults['Referer'], 'https://novgo.net/');

    final custom = <String, String>{
      'user-agent': 'CustomAgent/1.0',
      'accept': 'application/json',
      'REFERER': 'https://custom.example/page',
    };
    applyBrowserPluginHeaders(custom, Uri.parse('https://novgo.net/api'));
    expect(custom['user-agent'], 'CustomAgent/1.0');
    expect(custom.containsKey('User-Agent'), isFalse);
    expect(custom['accept'], 'application/json');
    expect(custom['REFERER'], 'https://custom.example/page');
    expect(custom['Accept-Language'], 'en-US,en;q=0.9');
  });

  test('novel_runtime.js assertNoChallenge ignores body challenge-platform beacon and flags real Cloudflare title', () async {
    final vega = await File('assets/plugins/vega_runtime.js').readAsString();
    final novelRt = await File('assets/plugins/novel_runtime.js').readAsString();
    const pluginCode = '''
var pe = require('@libs/pluginError');
exports.default = {
  id: 'challenge-test',
  name: 'Challenge Test',
  site: 'https://example.com',
  popularNovels: async function () {
    pe.assertNoChallenge('<html><head><title>All Novels</title></head><body><script src="/cdn-cgi/challenge-platform/scripts/jsd/main.js"></script><p>OK</p></body></html>', 'https://example.com/', 'https://example.com/');
    var blocked = false;
    try {
      pe.assertNoChallenge('<html><head><title>Just a moment...</title></head><body></body></html>', 'https://example.com/', 'https://example.com/');
    } catch (e) {
      blocked = String(e && e.message).indexOf('Cloudflare') >= 0;
    }
    return [{ name: blocked ? 'OK-BOTH' : 'FAIL', path: '/ok' }];
  },
  searchNovels: async function () { return []; },
  parseNovel: async function (p) { return { path: p, name: '', chapters: [] }; },
  parseChapter: async function () { return ''; }
};
''';
    final res = await executeScriptForTest('$vega\n$novelRt\n$pluginCode', const {'page': 1}, '', entry: '__novelPopular');
    expect(res['error'], isNull);
    final items = (res['value'] as Map)['items'] as List;
    expect(items, hasLength(1));
    expect((items.first as Map)['name'], 'OK-BOTH');
  });

  testWidgets('NovelsPage hub shelves show only extensions that loaded novels cleanly', (t) async {
    SharedPreferences.setMockInitialValues({});
    final prevAddons = Addons.list.value;
    final prevPluginCall = debugPluginCall;
    PluginRepos.debugReset();
    debugPluginCall = (code, entry, args) async {
      if (code.contains('broken-1')) throw StateError('Cloudflare is blocking requests');
      if (code.contains('empty-1')) return const {'value': {'items': <Object?>[]}};
      return const {
        'value': {
          'items': [
            {'name': 'Shadow Slave', 'path': '/shadow-slave', 'cover': ''},
          ],
        },
      };
    };
    final tmp = Directory.systemTemp.createTempSync('novels_loaded_only_');
    addTearDown(() {
      debugPluginCall = prevPluginCall;
      PluginRepos.debugReset();
      PluginRepos.debugDir = null;
      Addons.list.value = prevAddons;
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });
    PluginRepos.debugDir = tmp;

    const repoUrl = 'https://example.com/loaded-only.json';
    final repoDir = Directory('${tmp.path}${Platform.pathSeparator}${PluginRepos.repoKey(repoUrl)}')..createSync(recursive: true);
    const entries = [
      PluginEntry(id: 'broken-1', name: 'Broken Site', url: 'https://example.com/broken.js', novel: true, types: ['novel'], lang: 'English', site: 'https://b.example'),
      PluginEntry(id: 'empty-1', name: 'Empty Site', url: 'https://example.com/empty.js', novel: true, types: ['novel'], lang: 'English', site: 'https://e.example'),
      PluginEntry(id: 'working-1', name: 'Working Site', url: 'https://example.com/work.js', novel: true, types: ['novel'], lang: 'English', site: 'https://w.example'),
    ];
    final info = const PluginRepoInfo(url: repoUrl, name: 'Filter Loaded Repo', plugins: entries);
    File('${repoDir.path}${Platform.pathSeparator}index.json').writeAsStringSync(
      jsonEncode({
        'url': repoUrl,
        'name': info.name,
        'plugins': [for (final p in entries) p.toJson()],
      }),
    );
    for (final e in entries) {
      File('${repoDir.path}${Platform.pathSeparator}${e.id}.js').writeAsStringSync(composeNovelPlugin(e.id, '1.0.0', '// ${e.id}'));
    }

    await t.runAsync(() async {
      await NovelFavorites.reload();
      await NovelSourcesPrefs.reload();
      Addons.list.value = [Addon.ofPlugins(info)];
      await PluginRepos.local(repoUrl);
    });

    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);

    await t.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: const Scaffold(body: NovelsPage())));
    await t.runAsync(() async {
      for (var i = 0; i < 20 && find.text('See all').evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    });
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 50));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    }
    await t.pump(const Duration(milliseconds: 50));

    expect(find.text('Broken Site · English'), findsOneWidget);
    expect(find.text('Empty Site · English'), findsOneWidget);
    expect(find.text('Working Site · English'), findsOneWidget);
    expect(find.text("Couldn't load this row."), findsNothing);
    expect(find.text('See all'), findsOneWidget);
    expect(find.text('Shadow Slave'), findsOneWidget);
  });

  testWidgets('Pushed NovelSourcesPage and NovelsPage(source) show only one BackLink', (t) async {
    SharedPreferences.setMockInitialValues({});
    final prevAddons = Addons.list.value;
    Addons.list.value = const [];
    addTearDown(() => Addons.list.value = prevAddons);

    await t.runAsync(() async {
      await NovelFavorites.reload();
      await NovelSourcesPrefs.reload();
    });

    await t.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Column(
              children: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).push(MaterialPageRoute(builder: (_) => const NovelSourcesPage())),
                  child: const Text('Open Sources'),
                ),
                TextButton(
                  onPressed: () => Navigator.of(ctx).push(
                    MaterialPageRoute(
                      builder: (_) => const Scaffold(
                        body: NovelsPage(
                          source: NovelSource(repoUrl: 'https://example.com/r.json', pluginId: 'demo', name: 'Demo'),
                        ),
                      ),
                    ),
                  ),
                  child: const Text('Open Source'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await t.tap(find.text('Open Sources'));
    await t.pump(const Duration(milliseconds: 50));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byType(NovelSourcesPage), findsOneWidget);
    expect(find.byType(BackLink), findsOneWidget);

    await t.tap(find.byType(BackLink));
    await t.pump(const Duration(milliseconds: 50));
    await t.pump(const Duration(milliseconds: 300));

    await t.tap(find.text('Open Source'));
    await t.pump(const Duration(milliseconds: 50));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byType(BackLink), findsOneWidget);
  });

  test('Addon.pluginsOff persists in JSON and filters NovelPlugins.sources & PluginRepos.find', () async {
    SharedPreferences.setMockInitialValues({});
    final prevAddons = Addons.list.value;
    final prevEngine = debugPluginEngine;
    final dir = Directory.systemTemp.createTempSync('vyse_plugins_off_');
    PluginRepos.debugDir = dir;
    PluginRepos.debugReset();
    addTearDown(() {
      Addons.list.value = prevAddons;
      debugPluginEngine = prevEngine;
      PluginRepos.debugDir = null;
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    const repoUrl = 'https://example.com/bundle.json';
    const info = PluginRepoInfo(
      url: repoUrl,
      name: 'Short Dramas + Novels',
      plugins: [
        PluginEntry(id: 'dramabox', name: 'DramaBox', url: 'https://example.com/dramabox.js', types: ['tv', 'shorts']),
        PluginEntry(id: 'reelshort', name: 'ReelShort', url: 'https://example.com/reelshort.js', types: ['tv', 'shorts']),
        PluginEntry(id: 'novel-a', name: 'Novel A', url: 'https://example.com/na.js', types: ['novel']),
        PluginEntry(id: 'novel-b', name: 'Novel B', url: 'https://example.com/nb.js', types: ['novel']),
      ],
    );
    final addon = Addon.ofPlugins(info, pluginsOff: const ['dramabox', 'novel-a']);
    expect(addon.pluginsOff, ['dramabox', 'novel-a']);
    expect(Addon.fromJson(addon.toJson())?.pluginsOff, ['dramabox', 'novel-a']);

    final key = PluginRepos.repoKey(repoUrl);
    final repoDir = Directory('${dir.path}${Platform.pathSeparator}$key')..createSync(recursive: true);
    File('${repoDir.path}${Platform.pathSeparator}index.json').writeAsStringSync(
      jsonEncode({
        'url': repoUrl,
        'name': info.name,
        'plugins': [for (final p in info.plugins) p.toJson()],
      }),
    );
    File('${repoDir.path}${Platform.pathSeparator}dramabox.js').writeAsStringSync('// DRAMABOX');
    File('${repoDir.path}${Platform.pathSeparator}reelshort.js').writeAsStringSync('// REELSHORT');
    File('${repoDir.path}${Platform.pathSeparator}novel-a.js').writeAsStringSync(composeNovelPlugin('novel-a', '1.0.0', '// NOVEL_A'));
    File('${repoDir.path}${Platform.pathSeparator}novel-b.js').writeAsStringSync(composeNovelPlugin('novel-b', '1.0.0', '// NOVEL_B'));

    final seen = <String>[];
    debugPluginEngine = (code, query) async {
      seen.add(code.trim());
      return {
        'streams': [
          {'url': 'https://cdn.example/video.m3u8', 'type': 'hls', 'quality': '1080p'},
        ],
      };
    };

    Addons.list.value = [addon];
    final hits = await PluginRepos.find(
      repoUrl,
      const {'title': 'CEO', 'type': 'shorts', 'isShorts': true, 'isTv': true},
      disabled: addon.pluginsOff.toSet(),
    );
    expect(seen, ['// REELSHORT']);
    expect([for (final h in hits) h.plugin.id], ['reelshort']);

    final novels = await NovelPlugins.sources();
    expect([for (final s in novels) s.pluginId], ['novel-b']);
  });

  test('parseRepoFile supports novel plugins mixed inside scrapers bundle manifests', () {
    final parsed = parseRepoFile(
      jsonEncode({
        'name': 'VyseTV Unified Bundle',
        'scrapers': [
          {
            'id': 'dramabox',
            'name': 'DramaBox',
            'version': '1.0.0',
            'filename': 'dramabox/dramabox.js',
            'supportedTypes': ['shorts', 'series'],
            'resources': ['catalog', 'meta', 'stream'],
          },
          {
            'id': 'xoxocomic',
            'name': 'XoxoComic',
            'version': '1.0.0',
            'filename': 'xoxocomic/xoxocomic.js',
            'supportedTypes': ['manga'],
            'resources': ['catalog', 'meta', 'stream'],
          },
          {
            'id': 'novelbuddy',
            'name': 'NovelBuddy',
            'version': '1.0.1',
            'filename': 'novelbuddy/novelbuddy.js',
            'supportedTypes': ['novel'],
            'novel': true,
            'lang': 'English',
            'site': 'https://novelbuddy.com',
          },
        ],
      }),
      'https://raw.githubusercontent.com/WizardOfXerox/VyseTV-Extensions/main/manifest.json',
    );
    expect(parsed.name, 'VyseTV Unified Bundle');
    expect(parsed.plugins, hasLength(3));
    expect((parsed.plugins[0].id, parsed.plugins[0].scraper, parsed.plugins[0].isShorts), ('dramabox', true, true));
    expect((parsed.plugins[1].id, parsed.plugins[1].scraper, parsed.plugins[1].comic), ('xoxocomic', true, true));
    expect((parsed.plugins[2].id, parsed.plugins[2].scraper, parsed.plugins[2].novel, parsed.plugins[2].lang, parsed.plugins[2].site), (
      'novelbuddy',
      false,
      true,
      'English',
      'https://novelbuddy.com',
    ));
  });
}
