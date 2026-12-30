// A tester's Android TV (Hisense U8G, 2026-12-14): "On a row in the Home Screen if you scroll to
// the right on a section the last card in the row isn't fully shown. You have to go back left then
// right again." At an Interface size below 100% a row moved only part of the way: the reveal
// measured in the screen's points and scrolled in the app's (lib/dpad/dpad_reveal.dart).
//   flutter test test/dpad/t4_journeys_row_end_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/platform/platform_detector.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/dpad/dpad_reveal.dart';

import 'harness.dart';

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.android);
    await Bed.withContent();
    await TvDetectionService.getInstance(forceTv: true);
  });
  final tv = OnScreens([Screens.tv]);

  for (final size in [100, 85, 75]) {
    testWidgets('Interface size $size%: Right along "Hot right now" to its end, the last card in full view', (t) async {
      AppSettings.uiScale.value = size;
      addTearDown(() => AppSettings.uiScale.value = 100);
      await Bed.pumpShell(t);
      await Bed.dpadMode(t);
      for (var i = 0; i < 8 && !Bed.focused().contains('"Hot right now"'); i++) {
        await Bed.down(t);
      }
      final bad = <String>[];
      for (var i = 0; i < 22; i++) {
        await Bed.right(t);
        if (!Bed.focusInView()) {
          final node = FocusManager.instance.primaryFocus!;
          bad.add('#$i ${node.rect} seen ${DpadReveal.visibleArea(node.context!)}');
        }
      }
      await t.pump(const Duration(seconds: 2));
      expect(bad, isEmpty, reason: 'every card along the row in full view as focus reaches it');
      expect(Bed.focusInView(), isTrue, reason: 'the last card, at rest');
    }, variant: tv);
  }
}
