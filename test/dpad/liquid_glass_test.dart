// Liquid Glass (lib/core/liquid.dart, widgets/liquid.dart, widgets/liquid_notice.dart): the switch
// in Settings, what it changes and puts back, that it is a person's own, and its notices.
import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/core/liquid.dart';
import 'package:vyse_tv/core/look.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/profiles/profiles.dart';
import 'package:vyse_tv/screens/home/home_page.dart';
import 'package:vyse_tv/screens/player/player_menus.dart';
import 'package:vyse_tv/screens/player/player_stage.dart';
import 'package:vyse_tv/screens/shell/shell.dart';
import 'package:vyse_tv/widgets/common.dart';
import 'package:vyse_tv/widgets/dialogs/p2p_consent.dart';
import 'package:vyse_tv/widgets/liquid.dart';
import 'package:vyse_tv/widgets/liquid_lens.dart';

import 'bed/phase8_pages.dart';
import 'harness.dart';

void main() {
  setUpAll(() => Bed.boot(as: TargetPlatform.windows));
  tearDown(() => AppSettings.liquidGlass.set(false));
  final desktop = OnScreens([Screens.desktop]);

  final glass = find.byType(LiquidPane);
  BuildContext home(WidgetTester t) => t.element(find.byType(HomePage).first);

  test('off unless chosen, and a setting of the person, not of the device', () {
    expect(AppSettings.liquidGlass.fallback, isFalse);
    expect(AppSettings.keys, contains('look.liquid'));
    expect(Profiles.mine('look.liquid'), isTrue);
    expect(AppSettings.synced, contains(AppSettings.liquidGlass));
  });

  test('a control\'s box is the plain one while it is off', () {
    const r = BorderRadius.all(Radius.circular(9));
    expect(Look.box(color: Colors.red, borderRadius: r), const BoxDecoration(color: Colors.red, borderRadius: r));
    expect(Look.box(color: Colors.red).runtimeType, BoxDecoration);
    AppSettings.liquidGlass.set(true);
    final box = Look.box(color: Colors.red, borderRadius: r);
    expect(box, isA<LiquidDecoration>());
    expect(box.borderRadius, r, reason: 'the focus ring reads its corners');
    // (from a plain box to a glass one, as the look goes on under a control that is animating)
    expect(Decoration.lerp(const BoxDecoration(color: Colors.blue), box, .5), isA<LiquidDecoration>());
    expect(Decoration.lerp(box, null, 1), isA<BoxDecoration>());
  });

  testWidgets('the switch in Settings turns the app to glass and back at once, and is saved', (t) async {
    await openSettings(t, 'Appearance', part: 'Look');
    await Bed.settle(t, rounds: 3);
    expect(glass, findsNothing);
    await Bed.dpadMode(t);
    Future<void> press() async {
      final row = find.ancestor(of: find.text('Liquid Glass'), matching: find.byType(Row)).first;
      await Bed.focus(t, find.descendant(of: row, matching: find.byType(Pressable)).first);
      await Bed.ok(t);
      await Bed.settle(t, rounds: 3);
    }

    await press();
    expect(AppSettings.liquidGlass.value, isTrue, reason: 'OK on the row\'s switch');
    expect(find.descendant(of: find.byType(SideRail), matching: glass), findsOneWidget);
    expect(find.byType(LiquidSwitch), findsWidgets);
    expect((await SharedPreferences.getInstance()).getBool('look.liquid'), isTrue);
    // a remote still has its ring, on the same switch
    expect(FocusManager.instance.primaryFocus?.context, isNotNull);

    await press();
    expect(AppSettings.liquidGlass.value, isFalse);
    expect(glass, findsNothing, reason: 'nothing of it is left');
    expect(find.byType(LiquidSwitch), findsNothing);
  }, variant: desktop);

  test('a phone that keeps missing its frames gets painted glass; one bad moment does not count', () {
    addTearDown(LiquidPace.debugReset);
    LiquidPace.debugReset();
    final good = List.filled(120, 6000), bad = List.filled(120, 24000);
    LiquidPace.judge(good, 60);
    LiquidPace.judge(bad, 60); // (a page opening)
    LiquidPace.judge(good, 60);
    expect(LiquidPace.slow.value, isFalse);
    LiquidPace.judge([for (var i = 0; i < 120; i++) 12000], 120);
    LiquidPace.judge([for (var i = 0; i < 120; i++) 12000], 120);
    expect(LiquidPace.slow.value, isFalse, reason: 'a 120 Hz screen at 72 or more is smooth enough');
    LiquidPace.judge(bad, 60);
    LiquidPace.judge(bad, 60);
    expect(LiquidPace.slow.value, isTrue);
  });

  group('its settings', () {
    final every = [...AppSettings.glassLook, AppSettings.glassQuality, AppSettings.glassKeep];
    tearDown(() {
      for (final s in every) {
        s.value = s.fallback;
      }
      LiquidPace.debugReset();
    });

    test('turned on, it comes at its finest: Ultra, on a phone too', () {
      expect(AppSettings.glassQuality.value, 'ultra');
      expect(Liquid.paintedOnly, isFalse);
      expect(Liquid.fine, isTrue);
      expect(LiquidLens.looks, 16);
    });

    test('how it looks follows the person; how hard it works stays with the device', () {
      expect(AppSettings.synced.toSet().containsAll(AppSettings.glassLook), isTrue);
      expect(AppSettings.glassLook.every((s) => Profiles.mine(s.key)), isTrue);
      expect(AppSettings.synced, isNot(contains(AppSettings.glassQuality)));
      expect(AppSettings.synced, isNot(contains(AppSettings.glassKeep)));
      expect(AppSettings.keys, containsAll([for (final s in every) s.key]));
    });

    test('bounce and speed: as it comes by default, no overshoot at 0', () {
      double most(Curve c) => [for (var i = 0; i <= 100; i++) c.transform(i / 100)].reduce((a, b) => a > b ? a : b);
      final plain = most(Liquid.spring);
      expect(plain, most(const SpringCurve(damping: 6.2, waves: 1.55)));
      expect(Liquid.time(500), const Duration(milliseconds: 500));
      AppSettings.glassBounce.value = 0;
      expect(most(Liquid.spring), lessThanOrEqualTo(1.0001));
      AppSettings.glassBounce.value = 200;
      expect(most(Liquid.spring), greaterThan(plain));
      AppSettings.glassSpeed.value = 200;
      expect(Liquid.time(500), const Duration(milliseconds: 250));
    });

    test('a phone told to keep the glass keeps it; a new choice gives it another chance', () async {
      final bad = List.filled(120, 24000);
      await LiquidLens.load();
      AppSettings.glassKeep.value = true;
      for (var i = 0; i < 6; i++) {
        LiquidPace.judge(bad, 60);
      }
      expect(LiquidPace.slow.value, isFalse);
      AppSettings.glassKeep.value = false;
      LiquidPace.judge(bad, 60);
      LiquidPace.judge(bad, 60);
      expect(LiquidPace.slow.value, isTrue);
      expect(LiquidLens.painted, isTrue);
      AppSettings.glassQuality.value = 'high';
      expect(LiquidPace.slow.value, isFalse);
      AppSettings.glassQuality.value = 'painted';
      expect(LiquidLens.painted, isTrue);
    });

    testWidgets('a starting look, a slider with the arrows, putting one back, and the glass in view all the way down', (t) async {
      AppSettings.liquidGlass.set(true);
      await openSettings(t, 'Appearance', part: 'Liquid Glass');
      await Bed.settle(t, rounds: 3);
      Future<void> show(Finder f) async {
        await Scrollable.ensureVisible(t.element(f), alignment: .7);
        await Bed.settle(t, rounds: 2);
      }
      await show(find.text('Frosted', skipOffstage: false));
      await t.tap(find.text('Frosted'));
      await Bed.settle(t, rounds: 2);
      expect(AppSettings.glassBlur.value, 260);
      expect((await SharedPreferences.getInstance()).getInt('look.glass.blur'), 260);

      await show(find.text('Bending', skipOffstage: false));
      await Bed.settle(t, rounds: 2);
      final slider = find.descendant(of: find.ancestor(of: find.text('Bending'), matching: find.byType(Column)).at(1), matching: find.byType(Slider)).first;
      await Bed.dpadMode(t);
      Focus.of(t.element(find.ancestor(of: slider, matching: find.byType(ExcludeFocus)).first)).requestFocus();
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await Bed.settle(t, rounds: 2);
      expect(AppSettings.glassBend.value, 45);
      expect((await SharedPreferences.getInstance()).getInt('look.glass.bend'), AppSettings.glassBend.value);
      expect(find.text('Your own mix. Picking one of these replaces it', skipOffstage: false), findsOneWidget);

      final back = find.byWidgetPredicate((w) => w is Pressable && w.tooltip == 'Put Bending back');
      await t.tap(back);
      await Bed.settle(t, rounds: 2);
      expect(AppSettings.glassBend.value, 100);
      expect(back, findsNothing);

      await show(find.text('Quality', skipOffstage: false));
      await Bed.settle(t, rounds: 2);
      expect(t.getRect(find.text('Try a menu')).top, inInclusiveRange(0, 260), reason: 'the piece of glass stays in view');
      // (with a keyboard, what has the ring is never under it)
      await Bed.dpadMode(t);
      Focus.of(t.element(find.ancestor(of: find.byType(Slider).last, matching: find.byType(ExcludeFocus)).first)).requestFocus();
      await Bed.settle(t, rounds: 2);
      final passed = <String>{};
      for (var i = 0; i < 60 && !passed.contains('Blur in menus and pop-ups'); i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await Bed.settle(t, rounds: 2);
        final f = FocusManager.instance.primaryFocus!;
        final dial = f.context!.findAncestorWidgetOfExactType<Slider>() != null ? null : find.descendant(of: find.byWidget(f.context!.widget), matching: find.byType(Slider));
        if (dial == null || dial.evaluate().isEmpty) continue;
        expect(f.rect.center.dy, greaterThan(t.getRect(find.text('Try a menu')).bottom), reason: 'step $i: ${f.rect}');
        final label = t.widgetList<Semantics>(find.ancestor(of: dial.first, matching: find.byType(Semantics))).map((x) => x.properties.label).whereType<String>().first;
        passed.add(label);
      }
      expect(passed, containsAll(['Speed', 'Glass over a video', 'Brightness', 'Tint', 'Edge light', 'Edge thickness', 'Bending', 'Roundness', 'Second light', 'Blur in menus and pop-ups']), reason: 'Up stops at every slider');
      await show(find.text('Speed', skipOffstage: false));
      await t.tap(find.text('Try a menu'));
      await Bed.settle(t, rounds: 4);
      expect(find.text('Mark as watched'), findsOneWidget);
      expect(t.takeException(), isNull);
    }, variant: desktop);
  });

  testWidgets('each profile has its own', (t) async {
    await t.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('vyse_glass');
      Profiles.debugDir = dir;
      try {
        await Profiles.prepare();
        AppSettings.liquidGlass.set(true);
        final kid = await Profiles.add('Kid', color: 2, settingKeys: const {}, youName: 'Me');
        final me = Profiles.list.value.first.id;
        await Profiles.swapTo(kid!.id);
        AppSettings.reload();
        expect(AppSettings.liquidGlass.value, isFalse, reason: 'Kid never chose it');
        await Profiles.swapTo(me);
        AppSettings.reload();
        expect(AppSettings.liquidGlass.value, isTrue);
      } finally {
        Profiles.debugDir = null;
        await dir.delete(recursive: true);
      }
    });
  });

  testWidgets('arrows walk the glass rail, and the drop goes where you are', (t) async {
    AppSettings.liquidGlass.set(true);
    await Bed.pumpShell(t);
    await Bed.dpadMode(t);
    await Bed.openSection(t, 'discover');
    await Bed.settle(t, rounds: 3);
    final track = find.descendant(of: find.byType(SideRail), matching: find.byType(LiquidTrack));
    expect(t.widget<LiquidTrack>(track).selected, 'discover');
    expect(t.takeException(), isNull);
  }, variant: desktop);

  testWidgets('a dialog is glass, and Back closes it', (t) async {
    AppSettings.liquidGlass.set(true);
    await Bed.pumpShell(t);
    unawaited(allowP2p(home(t)));
    await Bed.settle(t, rounds: 4);
    expect(find.descendant(of: find.byType(VyseAlertDialog), matching: glass), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await Bed.settle(t, rounds: 4);
    expect(find.byType(VyseAlertDialog), findsNothing);
  }, variant: desktop);

  testWidgets('a menu starts to go the moment it is closed, and is gone in under half a second', (t) async {
    AppSettings.liquidGlass.set(true);
    await Bed.pumpShell(t);
    String? picked;
    final at = home(t);
    unawaited(showVyseMenu<String>(
      context: at,
      position: const RelativeRect.fromLTRB(300, 200, 1040, 660),
      items: const [PopupMenuItem(value: 'a', child: Text('First thing')), PopupMenuItem(value: 'b', child: Text('Second thing'))],
    ).then((v) => picked = v));
    await Bed.settle(t, rounds: 4);
    double clear() => t.widgetList<Opacity>(find.ancestor(of: find.text('First thing'), matching: find.byType(Opacity))).fold(1.0, (o, w) => o * w.opacity);
    expect(clear(), 1);
    await t.tap(find.text('Second thing'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 60));
    expect(clear(), lessThan(.6));
    await t.pump(const Duration(milliseconds: 320));
    await t.pump();
    expect(find.text('First thing'), findsNothing);
    expect(picked, 'b');
  }, variant: desktop);

  testWidgets('the drop goes on from where it is, and goes when nothing is picked', (t) async {
    AppSettings.liquidGlass.set(true);
    var picked = 0 as int?;
    late StateSetter set;
    await t.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: StatefulBuilder(builder: (context, s) {
          set = s;
          return LiquidTrack(
            selected: picked,
            child: Row(mainAxisSize: MainAxisSize.min, children: [for (var i = 0; i < 4; i++) LiquidSpot(id: i, child: const SizedBox(width: 80, height: 40))]),
          );
        }),
      ),
    ));
    for (final next in [3, 1, null, 2]) {
      set(() => picked = next);
      await t.pump();
      await t.pump(const Duration(milliseconds: 120));
      expect(t.takeException(), isNull);
    }
    await t.pumpAndSettle();
    final paint = find.descendant(of: find.byType(LiquidTrack), matching: find.byType(CustomPaint));
    expect(paint, paints..rrect());
    set(() => picked = null);
    await t.pumpAndSettle();
    expect(paint, paintsNothing);
  }, variant: desktop);

  testWidgets('the player shows a few keys; More has the rest, opens them, and keeps the controls up', (t) async {
    AppSettings.liquidGlass.set(true);
    await Bed.openPlayer(t, series: true);
    await Bed.down(t);
    Finder key(String tip) => find.byWidgetPredicate((w) => w is Pressable && w.tooltip == tip);
    for (final tip in const ['Episodes (E)', 'Subtitles (C)', 'More', 'Full screen (F)']) {
      expect(key(tip), findsOneWidget, reason: tip);
    }
    for (final tip in const ['Audio', 'Quality', 'Sources', 'Speed', 'Settings (S)', 'Aspect ratio (A)', 'Change source']) {
      expect(key(tip), findsNothing, reason: '$tip is behind More');
    }
    // with the arrows: onto More, OK, down the list to Speed, OK
    final more = Bed.nodeOf(t, key('More'));
    for (var i = 0; i < 6 && !Bed.focused().contains('StageDock'); i++) {
      await Bed.down(t);
    }
    for (var i = 0; i < 8 && !more.hasPrimaryFocus; i++) {
      await Bed.right(t);
    }
    for (var i = 0; i < 8 && !more.hasPrimaryFocus; i++) {
      await Bed.left(t);
    }
    expect(more.hasPrimaryFocus, isTrue);
    await Bed.ok(t);
    await Bed.settle(t, rounds: 3);
    for (final name in const ['Audio', 'Quality', 'Sources', 'Speed', 'Aspect ratio', 'Settings']) {
      expect(find.text(name), findsOneWidget, reason: '$name is in the list');
    }
    await t.pump(const Duration(seconds: 6));
    expect(t.widget<ExcludeFocus>(find.ancestor(of: find.byType(StageDock), matching: find.byType(ExcludeFocus)).first).excluding, isFalse, reason: 'the controls wait for the list');
    await Bed.back(t);
    await Bed.settle(t, rounds: 3);
    expect(find.text('Quality'), findsNothing, reason: 'Back only closes the list');
    expect(more.hasPrimaryFocus, isTrue, reason: 'and is back on More');
    await Bed.ok(t);
    await Bed.settle(t, rounds: 3);
    await t.tap(find.text('Speed'));
    await Bed.settle(t, rounds: 4);
    expect(t.widget<PlayerPanel>(find.byType(PlayerPanel)).open, isTrue);
    expect(t.widget<PlayerPanel>(find.byType(PlayerPanel)).tab, MenuTab.speed);
    await Bed.back(t);
    await Bed.closePlayer(t);
  }, variant: OnScreens(const [Screens.laptop, Screen('window', Size(700, 480))]));

  group('notices', () {
    Future<void> start(WidgetTester t) async {
      AppSettings.liquidGlass.set(true);
      await Bed.pumpShell(t);
    }

    double seen(WidgetTester t, String text) => t
        .widgetList<Opacity>(find.ancestor(of: find.text(text), matching: find.byType(Opacity)))
        .fold(1.0, (o, w) => o * w.opacity);

    Future<void> gone(WidgetTester t) async {
      for (var i = 0; i < 14; i++) {
        await t.pump(const Duration(milliseconds: 700));
      }
    }

    testWidgets('it falls, opens, says its words, and is taken back up', (t) async {
      await start(t);
      showToast(home(t), const Text('Saved'));
      await t.pump();
      await t.pump();
      await t.pump(const Duration(milliseconds: 250));
      expect(seen(t, 'Saved'), 0, reason: 'a drop first: no room for words yet');
      await t.pump(const Duration(milliseconds: 900));
      expect(seen(t, 'Saved'), 1);
      expect(find.byType(SnackBar), findsNothing);
      await t.pump(const Duration(milliseconds: 1900));
      await t.pump(const Duration(milliseconds: 200));
      expect(find.text('Saved'), findsOneWidget, reason: 'it is on its way up');
      expect(seen(t, 'Saved'), lessThan(1), reason: 'its words go first');
      await t.pump(const Duration(milliseconds: 600));
      await t.pump();
      expect(find.text('Saved'), findsNothing);
    }, variant: desktop);

    testWidgets('a second lands over the first; both go by themselves', (t) async {
      await start(t);
      showToast(home(t), const Text('First'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 600));
      showToast(home(t), const Text('Second'));
      await t.pump();
      await t.pump();
      await t.pump(const Duration(milliseconds: 1200));
      final first = t.getRect(find.text('First')), second = t.getRect(find.text('Second'));
      expect(first.height, lessThan(second.height), reason: 'the older one steps back');
      await gone(t);
      expect(find.text('First'), findsNothing);
      expect(find.text('Second'), findsNothing);
    }, variant: desktop);

    testWidgets('a press does what it is for; a flick up puts it away', (t) async {
      await start(t);
      var opened = 0;
      showToast(home(t), const Text('A message'), onTap: () => opened++);
      await t.pump();
      await t.pump();
      await t.pump(const Duration(milliseconds: 1200));
      await t.tap(find.text('A message'));
      expect(opened, 1);
      await t.pump();
      await t.pump(const Duration(milliseconds: 900));
      await t.pump();
      expect(find.text('A message'), findsNothing);

      showToast(home(t), const Text('Another'), stay: const Duration(seconds: 30));
      await t.pump();
      await t.pump();
      await t.pump(const Duration(milliseconds: 1200));
      await t.fling(find.text('Another'), const Offset(0, -60), 900);
      await t.pump();
      await t.pump(const Duration(milliseconds: 900));
      await t.pump();
      expect(find.text('Another'), findsNothing);
    }, variant: desktop);

    testWidgets('a mouse resting on it keeps it', (t) async {
      await start(t);
      showToast(home(t), const Text('Wait'));
      await t.pump();
      await t.pump();
      await t.pump(const Duration(milliseconds: 1200));
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(t.getCenter(find.text('Wait')));
      await t.pump(const Duration(seconds: 9));
      expect(find.text('Wait'), findsOneWidget);
      await mouse.moveTo(const Offset(20, 600));
      await t.pump();
      await gone(t);
      await mouse.removePointer();
      expect(find.text('Wait'), findsNothing);
    }, variant: desktop);

    testWidgets('with less motion asked for it is simply there', (t) async {
      t.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await start(t);
      showToast(home(t), const Text('Still'));
      await t.pump();
      await t.pump();
      expect(seen(t, 'Still'), 1);
      await gone(t);
      expect(find.text('Still'), findsNothing);
    }, variant: desktop);
  });
}
