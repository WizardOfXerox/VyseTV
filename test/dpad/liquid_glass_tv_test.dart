// Liquid Glass on a TV: there to be turned on, off until it is (the user, 2026-12-23: "allow liquid
// glass on tvs, just make sure its defaulted off"). A switch of the TV's own: the one that arrives
// from the account's phones and computers does nothing here. A file of its own: being a TV is
// settled once for a whole run.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/liquid.dart';
import 'package:vyse_tv/core/look.dart';
import 'package:vyse_tv/core/platform/platform_detector.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/widgets/liquid.dart';

import 'bed/phase8_pages.dart';
import 'harness.dart';

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.android);
    await TvDetectionService.getInstance(forceTv: true);
  });

  testWidgets('off on a TV until its own switch is on, whatever the other devices have', (t) async {
    AppSettings.liquidGlass.set(true);
    addTearDown(() => AppSettings.liquidGlass.set(false));
    expect(Liquid.on, isFalse);
    expect(Look.box(color: Colors.white).runtimeType, BoxDecoration);
    await openSettings(t, 'Appearance', part: 'Liquid Glass');
    await Bed.settle(t, rounds: 3);
    expect(find.text('Liquid Glass'), findsWidgets, reason: 'its settings are there');
    expect(find.byType(LiquidPane), findsNothing);
    expect(find.byType(LiquidSwitch), findsNothing);

    AppSettings.glassTv.set(true);
    addTearDown(() => AppSettings.glassTv.set(false));
    await Bed.settle(t, rounds: 3);
    expect(Liquid.on, isTrue);
    // (a TV's switches stay its own: LiquidSwitch is the other look's)
    expect(Look.box(color: Colors.white).runtimeType, isNot(BoxDecoration));
  }, variant: OnScreens([Screens.tv]));
}
