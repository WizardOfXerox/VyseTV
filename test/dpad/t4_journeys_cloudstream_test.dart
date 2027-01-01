// CloudStream extensions in the app: turning them on in Settings › Sources › Addons, adding a repository,
// picking extensions with a mouse and with a remote, their sources on the sources screen. The
// engine is a pretended one (../fake_cloudstream.dart).

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/sources/addons.dart';
import 'package:vyse_tv/data/sources/cloudstream/cs_find.dart';
import 'package:vyse_tv/data/sources/cloudstream/cs_host.dart';
import 'package:vyse_tv/data/sources/cloudstream/cs_lend.dart';
import 'package:vyse_tv/data/sources/cloudstream/cs_setup.dart';
import 'package:vyse_tv/data/sources/plugins/js_plugins.dart';
import 'package:vyse_tv/screens/player/sources_page.dart';
import 'package:vyse_tv/widgets/common.dart';

import '../fake_cloudstream.dart';
import 'bed/phase6_pages.dart' show pressOn;
import 'bed/phase8_pages.dart' show openSettings;
import 'harness.dart';

const _repo = 'https://ext.test/repo.json';

Map<String, Object?> _ext(String name, {List<String> types = const ['Movie', 'TvSeries'], int status = 1, String lang = 'en'}) => {
  'name': name, 'internalName': name, 'url': 'https://ext.test/$name.cs3', 'version': 1, 'status': status, 'tvTypes': types, 'language': lang,
};

void main() {
  setUpAll(() => Bed.boot(as: TargetPlatform.windows));
  final desktop = OnScreens([Screens.desktop]);
  final both = OnScreens([Screens.desktop, Screens.tv]);
  late FakeRoute route;
  late Directory dir;
  late FakeCloudStream engine;
  final film = Bed.catalogue[0];

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('vyse_cs_ui_');
    PluginRepos.debugDir = dir;
    PluginRepos.debugReset();
    CsFind.debugReset();
    CsSetup.debugReset();
    await CsHost.debugReset();
    engine = FakeCloudStream({
      'hello': (_) => {'protocol': 1},
      'loadPlugin': (p) => '${p['path']}'.contains('Broken')
          ? throw const FakeError('java.lang.ClassNotFoundException', 'gone')
          : {'providers': [fakeSite('Alpha', rows: ['New'])], 'hasSettings': false},
      'search': (p) => {'items': [{'name': film.title, 'url': 'u', 'type': 'Movie', 'year': int.tryParse(film.year ?? '')}]},
      'load': (_) => {'name': film.title, 'dataUrl': 'd'},
      'loadLinks': (_) => {'links': [{'source': 'Alpha', 'name': 'Alpha Fast', 'url': 'https://cdn.test/a.m3u8', 'type': 'M3U8', 'quality': 1080}]},
    });
    route = Bed.http.route;
    Bed.http.route = (method, uri) => uri.host != 'ext.test'
        ? route(method, uri)
        : switch (uri.path) {
            '/repo.json' => FakeReply(200, utf8.encode(jsonEncode({'name': 'Test extensions', 'pluginLists': ['https://ext.test/plugins.json']})), type: 'application/json'),
            '/plugins.json' => FakeReply(200, utf8.encode(jsonEncode([
              _ext('Alpha'), _ext('Broken'), _ext('Gone', status: 0), _ext('Francais', lang: 'fr'), _ext('Adult', types: ['NSFW']),
            ])), type: 'application/json'),
            final p when p.endsWith('.cs3') => FakeReply(200, utf8.encode('file'), type: 'application/octet-stream'),
            _ => const FakeReply(404, []),
          };
  });
  tearDown(() async {
    Bed.http.route = route;
    PluginRepos.debugDir = null;
    CsSetup.debugReset();
    CsBorrow.debugReset();
    await CsHost.debugReset();
    Addons.list.value = const [];
    AppSettings.addons.set('[]');
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> until(WidgetTester t, bool Function() met, String what) async {
    for (var i = 0; i < 40 && !met(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await Bed.settle(t, rounds: 1);
    }
    expect(met(), isTrue, reason: what);
  }

  bool shows(String text) => find.textContaining(text).evaluate().isNotEmpty;
  Addon repo() => Addons.list.value.firstWhere((a) => a.cloudstream);

  testWidgets('Settings › Sources › Addons says it is off, and turning it on tells what an extension is first', (t) async {
    await openSettings(t, 'Addons');
    await Bed.settle(t, rounds: 2);
    await t.scrollUntilVisible(find.text('CloudStream extensions'), 200, scrollable: find.byType(Scrollable).first);
    expect(shows('Until then nothing of it is on this device'), isTrue);
    expect(engine.asked, isEmpty);
    final on = find.widgetWithText(Pressable, 'Turn on').first;
    await t.ensureVisible(on);
    await pressOn(t, on);
    await until(t, () => shows('Before you use extensions'), 'the notice');
    expect(shows('Only add repositories you trust'), isTrue);
    await t.tap(find.text('Cancel').last);
    await Bed.settle(t, rounds: 2);
    expect(CsSetup.status.value.stage, CsStage.off);
    expect(CsHost.ready, isFalse);
  }, variant: desktop);

  testWidgets('a repository added, an extension picked, its source on the sources screen', (t) async {
    CsHost.start = () async => engine;
    await openSettings(t, 'Addons');
    await Bed.settle(t, rounds: 2);
    await t.enterText(find.byType(TextField).first, 'cloudstreamrepo://ext.test/repo.json');
    await pressOn(t, find.widgetWithText(Pressable, 'Install'));
    await until(t, () => shows('Extensions of Test extensions'), 'the list to pick from comes up by itself');
    expect(repo().picked, isEmpty);
    expect(repo().streams, isFalse, reason: 'nothing is on until it is picked');
    expect(engine.asked, isEmpty);
    await until(t, () => shows('Francais'), 'the list');
    expect(shows('Not working, says its maker'), isTrue);
    expect(shows('18+'), isTrue);
    // a language alone
    await t.tap(find.widgetWithText(Pressable, 'French'));
    await Bed.settle(t, rounds: 2);
    expect(find.widgetWithText(Pressable, 'Alpha'), findsNothing);
    await t.tap(find.widgetWithText(Pressable, 'All'));
    await Bed.settle(t, rounds: 2);
    await t.tap(find.widgetWithText(Pressable, 'Alpha'));
    await until(t, () => shows('Before you use extensions'), 'the notice, the first time');
    await t.tap(find.text('I understand'));
    await until(t, () => repo().catalogs.isEmpty && engine.of('loadPlugin').isNotEmpty && repo().picked.contains('Alpha'), 'picked and opened');
    // one that doesn't open says so in its row
    await t.tap(find.widgetWithText(Pressable, 'Broken'));
    await until(t, () => shows('It does not open here'), 'why it does not work');
    // the one that is down can't be picked
    await t.tap(find.widgetWithText(Pressable, 'Gone'));
    await Bed.settle(t, rounds: 2);
    expect(repo().picked, ['Alpha', 'Broken']);
    await t.tap(find.text('Done').last);
    await Bed.settle(t, rounds: 3);

    await Bed.pumpShell(t);
    await Bed.push(t, SourcesPage(media: film));
    await until(t, () => shows('Alpha Fast'), 'its source (log: ${PluginLog.lines.value})');
    await Bed.back(t);
    await t.runAsync(CsHost.stop); // (its timer is this test's)
  }, variant: desktop);

  testWidgets('with a remote: the ring starts on the first extension, Down goes on, OK picks', (t) async {
    CsHost.start = () async => engine;
    SharedPreferences.setMockInitialValues({'cloudstream.accepted': true});
    await t.runAsync(() => Addons.install(_repo));
    await openSettings(t, 'Addons');
    await Bed.settle(t, rounds: 2);
    final pick = find.byTooltip('Pick extensions');
    await t.scrollUntilVisible(pick, 200, scrollable: find.byType(Scrollable).first);
    await t.ensureVisible(pick);
    await Bed.dpadMode(t);
    await Bed.focus(t, find.descendant(of: pick, matching: find.byType(Pressable)).first);
    await Bed.ok(t);
    await until(t, () => shows('Francais'), 'the list');
    bool ringOn(String name) {
      final at = FocusManager.instance.primaryFocus?.context;
      if (at == null) return false;
      return find.descendant(of: find.byElementPredicate((e) => e == at), matching: find.text(name)).evaluate().isNotEmpty;
    }

    await until(t, () => ringOn('Alpha'), 'the ring on the first row');
    await Bed.ok(t);
    await until(t, () => repo().picked.contains('Alpha'), 'OK picks it');
    expect(ringOn('Alpha'), isTrue, reason: 'the row stays where it was');
    await Bed.press(t, LogicalKeyboardKey.arrowDown);
    await Bed.settle(t, rounds: 2);
    expect(ringOn('Broken'), isTrue);
    await Bed.press(t, LogicalKeyboardKey.arrowUp, times: 2);
    await Bed.settle(t, rounds: 2);
    expect(ringOn('All'), isTrue, reason: 'the languages, above the list');
    await Bed.press(t, LogicalKeyboardKey.escape);
    await Bed.settle(t, rounds: 3);
    expect(find.textContaining('Extensions of'), findsNothing);
    expect(t.takeException(), isNull);
    await t.runAsync(CsHost.stop);
  }, variant: both);

  testWidgets("another device's engine: where to find it, and which one is used", (t) async {
    SharedPreferences.setMockInitialValues({'cloudstream.accepted': true});
    await openSettings(t, 'Addons');
    await Bed.settle(t, rounds: 2);
    final another = find.widgetWithText(Pressable, "Use another device's engine");
    await t.scrollUntilVisible(another, 200, scrollable: find.byType(Scrollable).first);
    await t.ensureVisible(another);
    await Bed.dpadMode(t);
    await Bed.focus(t, another);
    await Bed.ok(t);
    await until(t, () => shows('Pair this device with the other one first'), 'what to do first');
    await Bed.press(t, LogicalKeyboardKey.escape);
    await Bed.settle(t, rounds: 2);
    await t.runAsync(() => CsBorrow.use((id: 'pc', name: 'Computer')));
    await until(t, () => shows('Using the engine of Computer'), 'whose it uses');
    final stop = find.widgetWithText(Pressable, 'Stop using it');
    await t.ensureVisible(stop);
    await Bed.focus(t, stop);
    await Bed.ok(t);
    await until(t, () => another.evaluate().isNotEmpty, 'and nobody\'s again');
    expect(CsHost.ready, isFalse);
    expect(t.takeException(), isNull);
  }, variant: both);
}
