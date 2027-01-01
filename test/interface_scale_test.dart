// Settings > Appearance > Interface size (lib/core/interface_scale.dart): at every size, a tap
// anywhere on the screen reaches what is drawn there, the bottom and right edges included (at
// 85% the bottom and right 15% of the screen once answered nothing: the navbar and Settings
// were out of reach on phones and computers), and what a widget measures in the real screen
// matches where it is drawn.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/interface_scale.dart';
import 'package:vyse_tv/data/app_settings.dart';

void main() {
  tearDown(() => AppSettings.uiScale.value = 100);

  for (final screen in const [Size(390, 844), Size(1280, 720)]) {
    for (final percent in InterfaceScale.steps) {
      testWidgets('$percent% on a ${screen.width.toInt()}x${screen.height.toInt()} screen: every corner and the middle answer taps', (t) async {
        t.view.physicalSize = screen;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        AppSettings.uiScale.value = percent;
        final tapped = <String>[];
        Widget spot(String name) => GestureDetector(
          key: ValueKey(name),
          behavior: HitTestBehavior.opaque,
          onTap: () => tapped.add(name),
          child: const SizedBox(width: 40, height: 40),
        );
        await t.pumpWidget(MaterialApp(
          builder: (context, child) => InterfaceScale(child: child!),
          home: Scaffold(
            body: Stack(children: [
              Positioned(left: 0, top: 0, child: spot('top left')),
              Positioned(right: 0, top: 0, child: spot('top right')),
              Positioned(left: 0, bottom: 0, child: spot('bottom left')),
              Positioned(right: 0, bottom: 0, child: spot('bottom right')),
              Center(child: spot('middle')),
            ]),
          ),
        ));

        final s = percent / 100;
        // the app is laid out for the screen at this size
        final laidOut = t.getSize(find.byType(Scaffold));
        expect(laidOut.width, moreOrLessEquals(screen.width / s, epsilon: .01));
        expect(laidOut.height, moreOrLessEquals(screen.height / s, epsilon: .01));
        // each spot is drawn where the real screen has it, 40 points drawn 40 x s
        final br = t.getRect(find.byKey(const ValueKey('bottom right')));
        expect(br.bottomRight.dx, moreOrLessEquals(screen.width, epsilon: .01));
        expect(br.bottomRight.dy, moreOrLessEquals(screen.height, epsilon: .01));
        expect(br.width, moreOrLessEquals(40 * s, epsilon: .01));

        // a finger on the very edges of the screen, and in the middle of each spot
        await t.tapAt(Offset(screen.width - 1, screen.height - 1));
        await t.tapAt(Offset(1, screen.height - 1));
        await t.tapAt(Offset(screen.width - 1, 1));
        for (final name in ['top left', 'middle']) {
          await t.tap(find.byKey(ValueKey(name)));
        }
        expect(tapped, ['bottom right', 'bottom left', 'top right', 'top left', 'middle']);
      });
    }
  }

  testWidgets('largest size on a 1080p TV draws icons at least twice as big as the old 150% maximum', (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    Future<double> iconPx(int percent) async {
      AppSettings.uiScale.value = percent;
      await t.pumpWidget(MaterialApp(
        builder: (context, child) => InterfaceScale(child: child!),
        home: const Scaffold(body: Align(alignment: Alignment.topLeft, child: Icon(Icons.home, size: 24))),
      ));
      return t.getRect(find.byType(Icon)).width;
    }

    final before = await iconPx(150);
    final after = await iconPx(InterfaceScale.steps.last);
    expect(before, moreOrLessEquals(36, epsilon: .01));
    expect(after, moreOrLessEquals(72, epsilon: .01));
    expect(after, greaterThanOrEqualTo(before * 2));
  });
}
