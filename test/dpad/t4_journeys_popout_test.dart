// The popped-out player on Windows and Linux, where the app's own window is the small one: a mouse
// drags it from anywhere on the picture, a double click goes back, and its buttons still work.
import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/mpv/mpv.dart' as pz;

import 'harness.dart';

void main() {
  setUpAll(() => Bed.boot(as: TargetPlatform.windows));
  final screen = OnScreens([Screens.laptop]);
  final onWindow = <String>[];

  /// The player popped out, with the mouse over the middle of it (its buttons are up then).
  Future<TestGesture> popOut(WidgetTester t) async {
    onWindow.clear();
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('window_manager'), (call) async {
      onWindow.add(call.method);
      return call.method.startsWith('is') ? false : null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('window_manager'), null));
    await Bed.openPlayer(t);
    pz.Pip.active.value = true;
    addTearDown(() => pz.Pip.active.value = false);
    await Bed.settle(t, rounds: 2);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(find.byType(MaterialApp)));
    await Bed.settle(t, rounds: 2);
    expect(find.byTooltip('Back to the full window').hitTestable(), findsOneWidget, reason: 'its buttons show under the mouse');
    onWindow.clear();
    return mouse;
  }

  Future<void> putBack(WidgetTester t) async {
    pz.Pip.active.value = false;
    await Bed.settle(t, rounds: 2);
    await Bed.closePlayer(t);
  }

  testWidgets('a mouse drags the window by the picture', (t) async {
    final mouse = await popOut(t);
    await mouse.down(t.getCenter(find.byType(MaterialApp)));
    await mouse.moveBy(const Offset(30, 20));
    await mouse.moveBy(const Offset(30, 20));
    await t.pump();
    expect(onWindow, contains('startDragging'));
    await mouse.up();
    await mouse.removePointer();
    await putBack(t);
  }, variant: screen, skip: !(Platform.isWindows || Platform.isLinux));

  testWidgets('its buttons take a click for themselves', (t) async {
    final mouse = await popOut(t);
    final button = t.getCenter(find.byTooltip('Pause').hitTestable().evaluate().isEmpty ? find.byTooltip('Play').hitTestable() : find.byTooltip('Pause').hitTestable());
    await mouse.moveTo(button);
    await mouse.down(button);
    await mouse.up();
    await t.pump(const Duration(milliseconds: 400));
    expect(onWindow, isNot(contains('startDragging')));
    expect(onWindow, isNot(contains('maximize')));
    await mouse.removePointer();
    await putBack(t);
  }, variant: screen, skip: !(Platform.isWindows || Platform.isLinux));

  testWidgets('a double click goes back, and does not maximize the small window', (t) async {
    final mouse = await popOut(t);
    final middle = t.getCenter(find.byType(MaterialApp));
    // (each press its own pointer, as a real mouse's are)
    for (var i = 0; i < 2; i++) {
      await t.tapAt(middle, pointer: 100 + i, kind: PointerDeviceKind.mouse);
      await t.pump(const Duration(milliseconds: 80));
    }
    await t.pump(const Duration(milliseconds: 400));
    expect(onWindow, isNot(contains('maximize')));
    expect(pz.Pip.active.value, isFalse, reason: 'back to the full window');
    await mouse.removePointer();
    await putBack(t);
  }, variant: screen, skip: !(Platform.isWindows || Platform.isLinux));

  group('where it opens', () {
    const screen = Rect.fromLTWH(0, 0, 1920, 1040);

    test('bottom right the first time', () {
      expect(pz.Pip.place(screen, 16 / 9), rectMoreOrLessEquals(const Rect.fromLTWH(1473.6, 778.4, 422.4, 237.6), epsilon: .1));
    });

    test('then where it was left, as wide as it was', () {
      const left = Rect.fromLTWH(700, 300, 480, 270);
      expect(pz.Pip.place(screen, 16 / 9, left), rectMoreOrLessEquals(left, epsilon: .1));
    });

    test('a picture of another shape stays in the corner it was in', () {
      const left = Rect.fromLTWH(1440, 770, 480, 270);
      final wide = pz.Pip.place(screen, 2.4, left);
      expect(wide.bottomRight, offsetMoreOrLessEquals(screen.bottomRight, epsilon: .1));
      expect(wide.size, const Size(480, 200));
    });

    test('on the same pixels each time, at any scale', () {
      for (final scale in const [1.0, 1.25, 1.5, 1.75, 2.0, 2.25, 3.0]) {
        for (var px = -2000; px < 2000; px++) {
          final v = px / scale;
          final r = pz.Pip.whole(Rect.fromLTWH(v - 1e-9, v + 1e-9, px.abs() / scale, 1), scale);
          expect([(r.left * scale).truncate(), (r.top * scale).truncate(), (r.width * scale).truncate()], [px, px, px.abs()]);
        }
      }
    });

    test('and all of it on the screen, on one left of the first too', () {
      const other = Rect.fromLTWH(-1920, 0, 1920, 1040);
      final r = pz.Pip.place(other, 16 / 9, const Rect.fromLTWH(-2000, 950, 480, 270));
      expect(r, rectMoreOrLessEquals(const Rect.fromLTWH(-1920, 770, 480, 270), epsilon: .1));
      final tall = pz.Pip.place(screen, .5, const Rect.fromLTWH(0, 0, 1900, 1040));
      expect(tall.height, lessThanOrEqualTo(1040));
      final tiny = pz.Pip.place(screen, 16 / 9, const Rect.fromLTWH(1720, 920, 200, 120));
      expect(tiny.height, greaterThanOrEqualTo(119.9));
      expect(tiny.bottomRight, offsetMoreOrLessEquals(screen.bottomRight, epsilon: .1));
      expect(pz.Pip.place(const Rect.fromLTWH(0, 0, 1280, 600), .5).top, greaterThanOrEqualTo(24));
    });
  });

  /// The app's window at [at] on [screens] (in pixels, with a scale each), moved by what the app
  /// asks of it.
  Rect Function([Rect? to]) window(WidgetTester t, Rect at, List<(Rect, double)> screens) {
    void moved(Rect to) {
      at = to;
      for (final (area, scale) in screens) {
        if (area.contains(at.center)) t.view.devicePixelRatio = scale;
      }
    }

    final m = t.binding.defaultBinaryMessenger;
    const windows = MethodChannel('window_manager'), displays = MethodChannel('dev.leanflutter.plugins/screen_retriever');
    m.setMockMethodCallHandler(windows, (call) async {
      if (call.method == 'getBounds') {
        final s = t.view.devicePixelRatio;
        return {'x': at.left / s, 'y': at.top / s, 'width': at.width / s, 'height': at.height / s};
      }
      if (call.method == 'setBounds') {
        final a = call.arguments as Map;
        final s = t.view.devicePixelRatio;
        // (Windows drops what is behind the point)
        double px(String k) => ((a[k] as double) * s).truncateToDouble();
        moved(Rect.fromLTWH(px('x'), px('y'), px('width'), px('height')));
      }
      return call.method.startsWith('is') ? false : null;
    });
    m.setMockMethodCallHandler(displays, (call) async {
      Map<String, dynamic> one(int i) {
        final (r, s) = screens[i];
        final size = {'width': r.width / s, 'height': r.height / s};
        return {'id': '$i', 'name': '$i', 'scaleFactor': s, 'size': size, 'visibleSize': size, 'visiblePosition': {'dx': r.left / s, 'dy': r.top / s}};
      }

      return call.method == 'getAllDisplays' ? {'displays': [for (var i = 0; i < screens.length; i++) one(i)]} : one(0);
    });
    addTearDown(() {
      m.setMockMethodCallHandler(windows, null);
      m.setMockMethodCallHandler(displays, null);
      AppSettings.popoutPlace.set('');
    });
    return ([to]) {
      if (to != null) moved(to);
      return at;
    };
  }

  testWidgets('it opens again where it was dragged to, on another screen too, and the app goes back to its own place', (t) async {
    const app = Rect.fromLTWH(100, 100, 1200, 800), first = Rect.fromLTWH(0, 0, 1920, 1040), second = Rect.fromLTWH(1920, 0, 1920, 1040);
    final screens = [(first, 1.0), (second, 1.0)];
    final win = window(t, app, screens);
    expect(await pz.Pip.enter(), isNull);
    expect(win().bottomRight, offsetMoreOrLessEquals(const Offset(1896, 1016), epsilon: .1));
    const mine = Rect.fromLTWH(2600, 300, 480, 270);
    win(mine);
    await pz.Pip.exit();
    expect(win(), app);
    await pz.Pip.enter();
    expect(win(), rectMoreOrLessEquals(mine, epsilon: 1));
    await pz.Pip.exit();
    // that screen is unplugged
    screens.removeLast();
    await pz.Pip.enter();
    expect(win().bottomRight, offsetMoreOrLessEquals(const Offset(1896, 1016), epsilon: .1));
    await pz.Pip.exit();
    expect(win(), app);
  }, variant: screen, skip: !(Platform.isWindows || Platform.isLinux));

  testWidgets('screens of different scales', (t) async {
    // (measured in its own scale, the second starts at 1920: in the middle of the first)
    const app = Rect.fromLTWH(200, 200, 1800, 1200), big = Rect.fromLTWH(0, 0, 3840, 2080), sharp = Rect.fromLTWH(3840, 0, 3840, 2080);
    final win = window(t, app, [(big, 1.0), (sharp, 2.0)]);
    Future<void> both(Future<void> Function() ask) async {
      final done = ask();
      await t.pump(const Duration(milliseconds: 200));
      await done;
    }

    await both(pz.Pip.enter);
    const mine = Rect.fromLTWH(5000, 300, 960, 540);
    win(mine);
    await both(pz.Pip.exit);
    expect(win(), app);
    await both(pz.Pip.enter);
    expect(win(), rectMoreOrLessEquals(mine, epsilon: 2));
    await both(pz.Pip.exit);
    expect(win(), app);
  }, variant: screen, skip: !(Platform.isWindows || Platform.isLinux));
}
