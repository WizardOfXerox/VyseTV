import 'dart:ui' show Locale;

import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/core/lang.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/first_run.dart';
import 'package:vyse_tv/data/subtitles/subtitle_style.dart' show subtitleLanguages;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  WidgetsFlutterBinding.ensureInitialized();
  setUpAll(Lang.start);

  Future<FirstRunStep> firstStart(Map<String, Object> saved, {String? country, List<Locale> device = const [Locale('en', 'US')]}) async {
    SharedPreferences.setMockInitialValues(saved);
    await AppSettings.initialize();
    AppSettings.reload();
    TestWidgetsFlutterBinding.instance.platformDispatcher.localesTestValue = device;
    TestWidgetsFlutterBinding.instance.platformDispatcher.localeTestValue = device.first;
    FirstRun.debugClient = MockClient((r) async => country == null ? http.Response('', 503) : http.Response('fl=1\nip=1.2.3.4\nloc=$country\ntls=TLSv1.3\n', 200));
    await FirstRun.look();
    FirstRun.start();
    return FirstRun.next();
  }

  tearDown(() => TestWidgetsFlutterBinding.instance.platformDispatcher
    ..clearLocalesTestValue()
    ..clearLocaleTestValue());
  (String, String) picked() => (AppSettings.language.value, AppSettings.subtitleLanguage.value);

  test('a new device in English in Germany: German, and the box that offers English', () async {
    expect(await firstStart({}, country: 'DE'), FirstRunStep.language);
    expect(picked(), ('de', 'German'));
    await FirstRun.languageAnswered();
    expect(await FirstRun.next(), FirstRunStep.sync);
    await FirstRun.syncAnswered();
    expect(await FirstRun.next(), FirstRunStep.nothing);
    await FirstRun.look(); // the next start
    expect(await FirstRun.next(), FirstRunStep.nothing);
  });

  test('a device that had VyseTV before is asked nothing, and keeps its languages', () async {
    expect(await firstStart({'look.theme': 'crimson'}, country: 'DE'), FirstRunStep.nothing);
    expect(picked(), ('', 'English'));
  });

  test('no translation but subtitles (Hungary): the interface stays English', () async {
    expect(await firstStart({}, country: 'HU'), FirstRunStep.language);
    expect(picked(), ('en', 'Hungarian'));
  });

  test('an English country, or one with nothing for it, goes straight on to sync', () async {
    for (final c in ['US', 'GB', 'FJ', 'T1', 'XX']) {
      expect(await firstStart({}, country: c), FirstRunStep.sync, reason: c);
      expect(picked(), ('en', 'English'), reason: c);
    }
  });

  test("the device's own language comes before the country; offline, its region says it", () async {
    await firstStart({}, country: 'DE', device: const [Locale('fr', 'FR')]);
    expect(picked(), ('fr', 'French'));
    await firstStart({}, country: 'US', device: const [Locale('pt', 'BR')]);
    expect(picked(), ('pt_BR', 'Portuguese (Brazil)'));
    await firstStart({}, country: 'US', device: const [Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant', countryCode: 'TW')]);
    expect(picked(), ('zh', 'Chinese (Traditional)'));
    await firstStart({}, device: const [Locale('en', 'EG')]);
    expect(picked(), ('ar', 'Arabic'));
  });

  test('closed before answering: asked again at the next start; Later: a few days on', () async {
    await firstStart({}, country: 'IT');
    await FirstRun.look();
    expect(await FirstRun.next(), FirstRunStep.language);
    await FirstRun.languageAnswered();
    await FirstRun.syncLater();
    await FirstRun.look();
    expect(await FirstRun.next(), FirstRunStep.nothing);
    await (await SharedPreferences.getInstance()).setInt('device.firstRun.later', 1);
    await FirstRun.look();
    expect(await FirstRun.next(), FirstRunStep.sync);
  });

  test('every language named is one Settings offers, and no country is in twice', () {
    expect([for (final n in FirstRun.subtitleNames.values) if (!subtitleLanguages.contains(n)) n], isEmpty);
    expect([for (final c in FirstRun.countries.keys) if (!FirstRun.subtitleNames.containsKey(c)) c], isEmpty);
    final all = [for (final v in FirstRun.countries.values) ...v.split(' ')];
    expect(all.toSet().length, all.length, reason: '${[for (final c in all.toSet()) if (all.where((x) => x == c).length > 1) c]}');
  });
}
