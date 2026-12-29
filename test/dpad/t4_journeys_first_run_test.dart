// A first start's two boxes (lib/widgets/dialogs/first_run_dialog.dart) with a remote, and on a
// phone: the languages picked with the way back to English, then sync of the subtitles with its
// download in the box, which can't be left while it runs.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/lang.dart';
import 'package:vyse_tv/core/platform/platform_detector.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/first_run.dart';
import 'package:vyse_tv/data/subtitles/whisper_sync.dart';
import 'package:vyse_tv/widgets/dialogs/first_run_dialog.dart';

import 'harness.dart';

/// Every word on the focused control, joined.
String _on() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context is! Element) return '';
  final out = <String>[];
  void down(Element e) {
    if (e.widget case final Text w) return out.add(w.data ?? '');
    e.visitChildren(down);
  }

  context.visitChildren(down);
  return out.join(' / ');
}

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.android);
    await TvDetectionService.getInstance(forceTv: true);
    await Lang.start();
    await Lang.findNames();
  });
  late Directory models;
  setUp(() {
    models = Directory.systemTemp.createTempSync('vyse_first_run');
    WhisperModels.instance.debugDirectory = models;
    debugSyncOffered = true;
  });
  tearDown(() async {
    Bed.http.delay = null;
    debugSyncOffered = null;
    WhisperModels.instance.debugDirectory = null;
    WhisperModels.instance.ready.value = null;
    FirstRun.debugSet('done');
    AppSettings.language.value = '';
    AppSettings.subtitleLanguage.value = 'English';
    AppSettings.autoSyncSubtitles.value = true;
    AppSettings.subtitleSyncAi.value = false;
    models.deleteSync(recursive: true);
  });

  Future<void> start(WidgetTester t, String state, {String ui = 'en', String subtitles = 'English'}) async {
    AppSettings.subtitleLanguage.value = subtitles;
    await t.runAsync(() async {
      AppSettings.language.value = ui;
      for (var i = 0; i < 100 && Lang.code.value != ui; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    expect(Lang.code.value, ui);
    FirstRun.debugSet(state);
    await t.pumpWidget(const SizedBox());
    await Bed.pumpShell(t);
    await Bed.settle(t, rounds: 4);
  }

  Future<void> english(WidgetTester t) => t.runAsync(() async {
    AppSettings.language.value = '';
    await Future<void>.delayed(const Duration(milliseconds: 100));
  });

  final both = OnScreens([Screens.tv, Screens.phone]);

  testWidgets('German: the box in German, English readable in English, and one press keeps, changes the interface, or everything', (t) async {
    await start(t, 'language', ui: 'de', subtitles: 'German');
    expect(find.text('Willkommen bei VyseTV'), findsOneWidget);
    expect(find.text('Deutsch'), findsNWidgets(2), reason: 'by its name, for both');
    expect(_on(), 'So lassen', reason: 'a remote starts on keeping them');
    await Bed.picture(t, 'first_run/language_de');
    await Bed.down(t);
    expect(_on(), contains('Switch to English, keep German subtitles'));
    await Bed.down(t);
    expect(_on(), contains('English for everything'));
    await Bed.down(t);
    expect(_on(), contains('English for everything'), reason: 'never out of the box');
    await Bed.up(t);
    await Bed.ok(t);
    await Bed.settle(t, rounds: 4);
    expect((AppSettings.language.value, AppSettings.subtitleLanguage.value), ('en', 'German'));
    expect(find.text('Keep subtitles in time automatically?'), findsOneWidget, reason: 'the next question, in English now');
    await Bed.back(t);
    await Bed.settle(t, rounds: 4);
    expect(find.byType(Dialog), findsNothing, reason: 'Back is Later');
    expect(FirstRun.debugState, 'sync', reason: 'to be asked again');
    expect(AppSettings.autoSyncSubtitles.value, isTrue);
    await english(t);
  }, variant: both);

  testWidgets('Arabic, right to left: Back keeps the languages', (t) async {
    await start(t, 'language', ui: 'ar', subtitles: 'Arabic');
    expect(_on(), 'الإبقاء عليهما');
    await Bed.picture(t, 'first_run/language_ar');
    await Bed.back(t);
    await Bed.settle(t, rounds: 4);
    expect((AppSettings.language.value, AppSettings.subtitleLanguage.value), ('ar', 'Arabic'));
    expect(find.text('هل تريد مزامنة الترجمة تلقائيًا؟'), findsOneWidget);
    await Bed.picture(t, 'first_run/sync_ar');
    await Bed.down(t);
    expect(_on(), 'لا');
    await Bed.ok(t);
    await Bed.settle(t, rounds: 3);
    expect(find.byType(Dialog), findsNothing);
    expect((AppSettings.autoSyncSubtitles.value, AppSettings.subtitleSyncAi.value, FirstRun.debugState), (false, false, 'done'));
    await english(t);
  }, variant: both);

  testWidgets('Yes downloads in the box: no way out while it runs; one that fails can be tried again; then it is on', (t) async {
    final route = Bed.http.route;
    Bed.http.route = (method, uri) => uri.host == 'huggingface.co' ? const FakeReply(500, [0]) : route(method, uri);
    addTearDown(() => Bed.http.route = route);
    Bed.http.delay = (uri) => uri.host == 'huggingface.co' ? const Duration(seconds: 6) : Duration.zero;
    await start(t, 'sync');
    expect(_on(), 'Yes');
    await Bed.ok(t);
    for (var i = 0; i < 20 && WhisperModels.instance.progress.value == null; i++) {
      await Bed.realIo(t, wait: const Duration(milliseconds: 50));
    }
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Download started'), findsOneWidget);
    await Bed.picture(t, 'first_run/getting');
    final tv = OnScreens.current == Screens.tv;
    if (!tv) await t.tapAt(const Offset(4, 4)); // (a tap puts the ring away until the next key)
    await Bed.back(t);
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Download started'), findsOneWidget, reason: 'neither Back nor a tap beside it closes it');
    for (var i = 0; i < 40 && find.text("The download didn't finish").evaluate().isEmpty; i++) {
      await Bed.realIo(t, wait: const Duration(milliseconds: 50));
      await t.pump(const Duration(milliseconds: 500));
    }
    expect(find.text("The download didn't finish"), findsOneWidget);
    await Bed.settle(t, rounds: 2);
    if (tv) expect(_on(), 'Try again');
    expect(AppSettings.subtitleSyncAi.value, isFalse);
    // the model arrives (its size is what is looked at once it is on the device)
    final model = WhisperModel.forDevice;
    final file = File('${models.path}/whisper_models/${model.file}')..createSync(recursive: true);
    file.openSync(mode: FileMode.write)
      ..truncateSync(model.bytes)
      ..closeSync();
    tv ? await Bed.ok(t) : await t.tap(find.text('Try again'));
    for (var i = 0; i < 20 && find.text('All set').evaluate().isEmpty; i++) {
      await Bed.realIo(t, wait: const Duration(milliseconds: 50));
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('All set'), findsOneWidget);
    await Bed.settle(t, rounds: 2);
    if (tv) expect(_on(), 'Done');
    await Bed.picture(t, 'first_run/ready');
    tv ? await Bed.ok(t) : await t.tap(find.text('Done'));
    await Bed.settle(t, rounds: 2);
    expect(find.byType(Dialog), findsNothing);
    expect((AppSettings.autoSyncSubtitles.value, AppSettings.subtitleSyncAi.value, FirstRun.debugState), (true, true, 'done'));
  }, variant: both);

  testWidgets('a device that had VyseTV before sees nothing', (t) async {
    await start(t, 'done');
    expect(find.byType(Dialog), findsNothing);
  }, variant: both);
}
