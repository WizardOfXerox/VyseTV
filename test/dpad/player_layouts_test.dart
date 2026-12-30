// The player's two layouts (Settings > Appearance > Player > Player layout) do the same things:
// every control of the classic one is in VyseTV's own too, at every width, and works.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/screens/player/player_page.dart';

import 'bed/showcase.dart' show showControls;
import 'harness.dart';

/// What can be pressed in the player, by what it says it does.
Set<String> _controls(WidgetTester t) => {
  for (final e in find.descendant(of: find.byType(PlayerPage), matching: find.byType(Tooltip)).evaluate())
    if ((e.widget as Tooltip).message case final m? when m.isNotEmpty && !RegExp(r'^[\d:]+$').hasMatch(m)) m.split(' (').first,
};

void main() {
  setUpAll(() => Bed.boot(as: TargetPlatform.windows));
  final screens = OnScreens(const [Screens.desktop, Screens.laptop, Screen('window', Size(700, 480)), Screen('narrow', Size(480, 640))]);

  testWidgets('every control of Classic is in the new layout, at this width', (t) async {
    addTearDown(() => AppSettings.playerLook.set('stage'));
    final of = <String, Set<String>>{};
    for (final look in const ['classic', 'stage']) {
      AppSettings.playerLook.set(look);
      await Bed.openPlayer(t, series: true);
      await showControls(t);
      of[look] = _controls(t);
      await Bed.closePlayer(t);
    }
    debugPrint('CLASSIC ${OnScreens.current.tag}: ${(of['classic']!.toList()..sort()).join(', ')}');
    debugPrint('NEW ${OnScreens.current.tag}: ${(of['stage']!.toList()..sort()).join(', ')}');
    // (the episodes' ticks and arrows are in the strip, which is built when it is opened)
    expect(of['classic']!.difference({...of['stage']!, 'Mark as watched'}), isEmpty, reason: 'in Classic, not in the new one');
    for (final always in const ['Subtitles', 'Audio', 'Quality', 'Episodes', 'Sources', 'Speed', 'Aspect ratio', 'Settings', 'Full screen', 'Previous episode', 'Next episode', 'Mute', 'Change source', 'Minimize: keep watching in a small window']) {
      expect(of['stage'], contains(always), reason: 'there at every width');
    }
  }, variant: screens);

  testWidgets('the layout can be changed while it plays, from Settings, and back', (t) async {
    addTearDown(() => AppSettings.playerLook.set('stage'));
    await Bed.openPlayer(t);
    await showControls(t);
    expect(find.text('Subtitles'), findsWidgets, reason: 'tools in words');
    await t.tap(find.byTooltip('Settings (S)'));
    await Bed.settle(t, rounds: 2);
    await t.scrollUntilVisible(find.text('Player layout'), 120, scrollable: find.ancestor(of: find.text('Aspect ratio'), matching: find.byType(Scrollable)).first);
    await t.tap(find.text('Classic'));
    await Bed.settle(t, rounds: 2);
    expect(AppSettings.playerStage, isFalse);
    expect(find.byType(PlayerPage), findsOneWidget, reason: 'the same player, still open');
    await t.tap(find.text('VyseTV').last);
    await Bed.settle(t, rounds: 2);
    expect(AppSettings.playerStage, isTrue);
    await Bed.closePlayer(t);
    await t.pump(const Duration(seconds: 6));
  }, variant: OnScreens(const [Screens.desktop]));
}
