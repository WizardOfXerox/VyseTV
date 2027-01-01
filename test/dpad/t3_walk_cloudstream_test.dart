// T3 for CloudStream extensions, on a TV and on a phone: Settings' part of it in each of its
// states, its boxes, the list of extensions and the sources they find, walked with arrows only.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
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
import 'bed/walker.dart';
import 'harness.dart';

const _repo = 'https://ext.test/repo.json';

Map<String, Object?> _ext(String name, {List<String> types = const ['Movie', 'TvSeries'], int status = 1, String lang = 'en'}) => {
  'name': name, 'internalName': name, 'url': 'https://ext.test/$name.cs3', 'version': 1, 'status': status, 'tvTypes': types, 'language': lang,
};

void main() {
  setUpAll(() => Bed.boot(as: TargetPlatform.android));
  late FakeRoute route;
  late Directory dir;
  // (another title each time: what is remembered of one asked in an earlier test belongs to that
  // test's clock, and would never answer)
  var film = Bed.catalogue[0];

  setUp(() async {
    film = Bed.freshTitle();
    dir = Directory.systemTemp.createTempSync('vyse_cs_walk_');
    PluginRepos.debugDir = dir;
    PluginRepos.debugReset();
    CsFind.debugReset();
    CsSetup.debugReset();
    await CsHost.debugReset();
    SharedPreferences.setMockInitialValues({'cloudstream.accepted': true});
    route = Bed.http.route;
    Bed.http.route = (method, uri) => uri.host != 'ext.test'
        ? route(method, uri)
        : switch (uri.path) {
            '/repo.json' => FakeReply(200, utf8.encode(jsonEncode({'name': 'Test extensions', 'pluginLists': ['https://ext.test/plugins.json']})), type: 'application/json'),
            '/plugins.json' => FakeReply(200, utf8.encode(jsonEncode([
              for (final n in ['Alpha', 'Bravo', 'Charlie', 'Delta', 'Echo', 'Foxtrot', 'Golf', 'Hotel', 'India']) _ext(n),
              _ext('Gone', status: 0), _ext('Francais', lang: 'fr'), _ext('Deutsch', lang: 'de'),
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

  void engineOn() => CsHost.start = () async => FakeCloudStream({
    'hello': (_) => {'protocol': 1},
    'loadPlugin': (_) => {'providers': [fakeSite('Alpha', rows: ['New'])], 'hasSettings': false},
    'search': (p) => {'items': [{'name': film.title, 'url': 'u', 'type': 'Movie', 'year': int.tryParse(film.year ?? '')}]},
    'load': (_) => {'name': film.title, 'dataUrl': 'd'},
    'loadLinks': (_) => {
      'links': [
        for (final (i, q) in const [2160, 1080, 720, 480].indexed) {'source': 'Alpha', 'name': 'Alpha $i', 'url': 'https://cdn.test/$i.m3u8', 'type': 'M3U8', 'quality': q},
      ],
    },
  });

  Future<void> section(WidgetTester t, CsStatus status) async {
    await openSettings(t, 'Addons');
    CsSetup.status.value = status;
    await Bed.settle(t, rounds: 2);
    await t.scrollUntilVisible(find.text('CloudStream extensions'), 200, scrollable: find.byType(Scrollable).first);
    await Bed.settle(t, rounds: 1);
  }

  Future<void> tap(WidgetTester t, String label) async {
    final b = find.widgetWithText(Pressable, label).first;
    await t.ensureVisible(b);
    await pressOn(t, b);
    await Bed.settle(t, rounds: 3);
  }

  const on = CsStatus(CsStage.on, version: 1, used: 150000000);

  // what is opened, and the controls that have to be among those the arrows reach
  final pages = <String, (Future<void> Function(WidgetTester), List<String>, {bool box})>{
    'turned off': ((t) => section(t, const CsStatus(CsStage.off)), ['Turn on', "Use another device's"], box: false),
    'downloading': ((t) => section(t, const CsStatus(CsStage.downloading, size: 90000000, progress: .4)), ['Cancel'], box: false),
    'a download that failed': ((t) => section(t, const CsStatus(CsStage.off, error: 'The download stopped.')), ['Turn on'], box: false),
    'turned on': ((t) => section(t, on), ['Check for a newer', 'Extension log', 'Turn off', 'Remove'], box: false),
    'another device\'s engine': (
      (t) async {
        await t.runAsync(() => CsBorrow.use((id: 'pc', name: 'Computer')));
        await section(t, const CsStatus(CsStage.off));
      },
      ['Extension log', 'Stop using it'],
      box: false,
    ),
    'the notice': (
      (t) async {
        SharedPreferences.setMockInitialValues({});
        await section(t, const CsStatus(CsStage.off));
        await tap(t, 'Turn on');
      },
      ['Cancel'],
      box: true,
    ),
    'removing it': (
      (t) async {
        await section(t, on);
        await tap(t, 'Remove');
      },
      ['Cancel', 'Remove'],
      box: true,
    ),
    'whose engine': (
      (t) async {
        await section(t, const CsStatus(CsStage.off));
        await tap(t, "Use another device's engine");
      },
      ['Cancel', 'Look again'],
      box: true,
    ),
    'its log': (
      (t) async {
        await section(t, on);
        await tap(t, 'Extension log');
      },
      [],
      box: true,
    ),
    'the extensions': (
      (t) async {
        engineOn();
        await t.runAsync(() => Addons.install(_repo));
        await openSettings(t, 'Addons');
        await Bed.settle(t, rounds: 2);
        final pick = find.byTooltip('Pick extensions');
        await t.scrollUntilVisible(pick, 200, scrollable: find.byType(Scrollable).first);
        await t.ensureVisible(pick);
        await pressOn(t, find.descendant(of: pick, matching: find.byType(Pressable)).first);
        await until(t, () => find.text('Alpha').evaluate().isNotEmpty, 'the list');
      },
      ["_ExtensionList 'A'", "_ExtensionList 'I'", "_ExtensionList 'F'", 'French', 'Done'],
      box: true,
    ),
    'the sources they find': (
      (t) async {
        engineOn();
        await t.runAsync(() => Addons.install(_repo));
        await t.runAsync(() => Addons.setBrowse(Addons.list.value.firstWhere((a) => a.cloudstream), const [], picked: ['Alpha']));
        await Bed.pumpShell(t);
        await Bed.push(t, SourcesPage(media: film));
        await until(t, () => find.textContaining('Alpha 0').evaluate().isNotEmpty, 'its sources');
      },
      [],
      box: false,
    ),
  };

  for (final MapEntry(key: name, value: (open, wanted, :box)) in pages.entries) {
    testWidgets('CloudStream, $name', (t) async {
      await open(t);
      await Bed.dpadMode(t);
      await Bed.settle(t, rounds: 2);
      final report = await Walker(t, settle: () => Bed.settle(t, rounds: 1), isNavbar: box ? (_) => true : null).run(maxPresses: 3000);
      debugPrint('$name: walked ${report.places.length} places in ${report.presses} presses, ${report.problems.length} problem(s)');
      for (final p in report.problems) {
        debugPrint('PROBLEM $p', wrapWidth: 2000);
      }
      for (final o in report.overflows) {
        debugPrint('OVERFLOW $o', wrapWidth: 600);
      }
      final labels = [for (final p in report.places.values) p.label];
      for (final w in wanted) {
        expect(labels.any((l) => l.contains(w)), isTrue, reason: '$w is reached with the arrows: $labels');
      }
      report.expectClean();
      await t.runAsync(CsHost.stop);
    }, variant: OnScreens(Screens.android));
  }
}
