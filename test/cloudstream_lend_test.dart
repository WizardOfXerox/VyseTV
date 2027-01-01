// The CloudStream engine borrowed from another device at home: two paired devices on this one's own
// network, the lending one with a pretended engine (fake_cloudstream.dart).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/lan_sync/lan_bubble_sync.dart';
import 'package:vyse_tv/data/lan_sync/lan_sync_models.dart';
import 'package:vyse_tv/data/sources/addons.dart';
import 'package:vyse_tv/data/sources/cloudstream/cs_engine.dart';
import 'package:vyse_tv/data/sources/cloudstream/cs_host.dart';
import 'package:vyse_tv/data/sources/cloudstream/cs_lend.dart';
import 'package:vyse_tv/data/sources/plugins/js_plugins.dart';

import 'fake_cloudstream.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  late HttpServer web;
  late Directory dir;
  late LanBubbleNode computer, tv;
  late FakeCloudStream engine;
  final had = Addons.list.value;

  String repo() => 'http://127.0.0.1:${web.port}/repo.json';
  const lender = (id: 'pc', name: 'Computer');

  Future<LanBubbleNode> node(String id, String name) async {
    SharedPreferences.setMockInitialValues({});
    final n = LanBubbleNode(
      prefs: await SharedPreferences.getInstance(),
      enableUdp: false,
      bindAddress: InternetAddress.loopbackIPv4,
      activeProfileProvider: () => 'default',
      initialIdentity: LanDeviceIdentity(deviceId: id, deviceName: name, platform: 'test'),
    );
    await n.initialize(const [], overridePort: 0);
    return n;
  }

  setUp(() async {
    web = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    web.listen((r) async {
      const entry = {'name': 'One', 'internalName': 'One', 'url': 'One.cs3', 'version': 1, 'status': 1, 'tvTypes': ['Movie'], 'language': 'en'};
      r.response.write(switch (r.uri.path) {
        '/repo.json' => jsonEncode({'name': 'Mine', 'manifestVersion': 1, 'pluginLists': ['http://127.0.0.1:${web.port}/list.json']}),
        '/list.json' => jsonEncode([entry, {...entry, 'name': 'Two', 'internalName': 'Two', 'url': 'Two.cs3'}]),
        _ => 'PK a file',
      });
      await r.response.close();
    });
    dir = Directory.systemTemp.createTempSync('vyse_lend_');
    PluginRepos.debugDir = dir;
    PluginRepos.debugReset();
    await CsHost.debugReset();
    computer = await node('pc', 'Computer');
    tv = await node('tv', 'TV');
    await tv.joinBubble(await computer.createBubble());
    await tv.syncAllPeers();
    CsLend.debugNode = computer;
    CsBorrow.debugNode = tv;
    final info = await PluginRepos.install(repo());
    final one = info.plugins.firstWhere((p) => p.name == 'One').id;
    Addons.list.value = [Addon(id: 'mine', name: 'Mine', manifestUrl: repo(), cloudstream: true, plugins: true, picked: [one])];
    engine = FakeCloudStream({
      'loadPlugin': (_) => {'providers': [fakeSite('one', rows: ['New'])]},
      'search': (p) => {'items': [{'name': p['query'], 'url': 'https://s.example/x', 'type': 'Movie'}]},
    });
    CsHost.start = () async => engine;
  });

  tearDown(() async {
    CsLend.debugReset();
    CsBorrow.debugReset();
    await CsHost.debugReset();
    Addons.list.value = had;
    await computer.dispose();
    await tv.dispose();
    await web.close(force: true);
    PluginRepos.debugDir = null;
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  String ext(String name) => Addons.list.value.first.picked.first.replaceAll('One', name);

  test('nobody is asked until its owner shares it', () async {
    expect(await CsBorrow.find(), isEmpty);
    final e = CsEngine(CsBorrowed(tv, lender));
    await expectLater(
      e.ask('loadPlugin', {'path': CsBorrow.path(repo(), ext('One'))}).result,
      throwsA(isA<CsError>().having((x) => x.type, 'type', 'NotLent')),
    );
    expect(engine.asked, isEmpty);
    await CsLend.set(true);
    expect(await CsBorrow.find(), [lender]);
    await CsLend.set(false);
    expect(await CsBorrow.find(), isEmpty);
    await e.close();
  });

  test('a search, a title and links arrive as from an engine of its own', () async {
    await CsLend.set(true);
    final wait = Completer<void>();
    engine.answers['loadLinks'] = (p) async {
      engine.event({'event': 'linkFound', 'tell': p['tell'], 'link': {'url': 'https://v.example/1.m3u8', 'name': 'A'}});
      await wait.future;
      return {'links': [{'url': 'https://v.example/1.m3u8', 'name': 'A'}, {'url': 'https://v.example/2.mp4', 'name': 'B', 'interceptor': 'h1'}]};
    };
    final e = CsEngine(CsBorrowed(tv, lender));
    final path = CsBorrow.path(repo(), ext('One'));
    await e.ask('hello').result;
    final open = await e.ask('loadPlugin', {'path': path}).result as Map;
    expect(CsProvider.of((open['providers'] as List).single, path)!.sections, ['New']);
    final found = await e.ask('search', {'provider': 'one', 'plugin': path, 'query': 'Some Film'}).result as Map;
    expect((found['items'] as List).single['name'], 'Some Film');

    final first = e.events.first;
    final all = e.ask('loadLinks', {'provider': 'one', 'plugin': path, 'data': 'd', 'tell': 't9'});
    final told = await first; // (while the search still goes on)
    expect(told['tell'], 't9');
    expect((told['link'] as Map)['url'], 'https://v.example/1.m3u8');
    wait.complete();
    expect(((await all.result as Map)['links'] as List).length, 2);
    // the film doesn't pass through the lending device: one that would need that is refused
    await expectLater(e.ask('video', {'handle': 'h1'}).result, throwsA(isA<CsError>()));
    await e.close();
  });

  test('only what is picked there, and only what may be asked', () async {
    await CsLend.set(true);
    final e = CsEngine(CsBorrowed(tv, lender));
    await expectLater(
      e.ask('loadPlugin', {'path': CsBorrow.path(repo(), ext('Two'))}).result,
      throwsA(isA<CsError>().having((x) => x.type, 'type', 'NotPicked')),
    );
    await expectLater(e.ask('loadPlugin', {'path': r'C:\anything.cs3'}).result, throwsA(isA<CsError>()));
    expect(engine.of('loadPlugin'), isEmpty);
    // asked by hand, past CsBorrowed: another method isn't passed on
    final body = utf8.encode(jsonEncode({'method': 'setRepositories', 'call': 'x', 'repo': repo(), 'extension': ext('One'), 'provider': 'one', 'params': const {}}));
    final client = HttpClient();
    Future<(int, String)> post(Map<String, String> headers) async {
      final r = await client.postUrl(Uri.parse('http://127.0.0.1:${computer.httpPort}/v1/cloudstream'));
      headers.forEach(r.headers.set);
      r.add(body);
      final res = await r.close();
      return (res.statusCode, await utf8.decoder.bind(res).join());
    }

    final before = engine.of('setRepositories').length;
    expect((await post(tv.buildSignedHeaders('POST', '/v1/cloudstream', bodyBytes: body))).$2, contains('BadRequest'));
    expect(engine.of('setRepositories').length - before, lessThanOrEqualTo(1)); // (its own, as it starts)
    // and without the paired devices' key there is no answer at all
    expect((await post(const {})).$1, HttpStatus.unauthorized);
    client.close(force: true);
    await e.close();
  });

  test('taken back here, it ends there', () async {
    await CsLend.set(true);
    engine.answers['search'] = (_) => Completer<Object?>().future;
    final e = CsEngine(CsBorrowed(tv, lender));
    final call = e.ask('search', {'provider': 'one', 'plugin': CsBorrow.path(repo(), ext('One')), 'query': 'x'});
    while (engine.of('search').isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    call.cancel();
    await expectLater(call.result, throwsA(isA<CsError>().having((x) => x.cancelled, 'cancelled', true)));
    for (var i = 0; i < 100 && engine.of('cancel').isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(engine.of('cancel'), hasLength(1));
    await e.close();
  });

  test('a lender that is away says so, and is no crash', () async {
    final e = CsEngine(CsBorrowed(tv, (id: 'gone', name: 'Old laptop')));
    await expectLater(
      e.ask('loadPlugin', {'path': CsBorrow.path(repo(), ext('One'))}).result,
      throwsA(isA<CsError>().having((x) => x.message, 'message', contains('Old laptop')).having((x) => x.stopped, 'stopped', false)),
    );
    await e.close();
  });

  test('the choice is kept, and an engine of its own ends it', () async {
    SharedPreferences.setMockInitialValues({});
    await CsBorrow.use(lender);
    expect(CsHost.borrowed && CsHost.ready, isTrue);
    expect(await PluginRepos.csFile(repo(), (await PluginRepos.local(repo()))!.plugins.first), startsWith('lent:'));
    CsBorrow.debugReset();
    CsHost.start = null;
    await CsBorrow.start();
    expect(CsBorrow.from.value, lender);
    await CsBorrow.use(null);
    expect(CsHost.ready || CsHost.borrowed, isFalse);
    expect((await SharedPreferences.getInstance()).getStringList('cloudstream.borrow'), isNull);
  });
}
