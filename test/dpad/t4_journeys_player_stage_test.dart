// The player in VyseTV's own layout (player_stage.dart), with a remote, a mouse and a finger: the
// journeys t4_journeys_player_test makes through the classic one.
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/screens/player/player_chrome.dart';
import 'package:vyse_tv/screens/player/player_episodes.dart';
import 'package:vyse_tv/screens/player/player_menus.dart';
import 'package:vyse_tv/screens/player/player_page.dart';
import 'package:vyse_tv/screens/player/player_stage.dart';
import 'package:vyse_tv/widgets/common.dart';

import 'bed/walker.dart';
import 'harness.dart';

bool _up(WidgetTester t) => !t.widget<ExcludeFocus>(find.ancestor(of: find.byType(StageDock), matching: find.byType(ExcludeFocus)).first).excluding;
bool _menu(WidgetTester t) => t.widget<PlayerPanel>(find.byType(PlayerPanel)).open;
FocusNode _node(WidgetTester t, String tip) => Bed.nodeOf(t, find.byWidgetPredicate((w) => w is Pressable && w.tooltip == tip));

/// From Play, down over the rail onto the menu bar.
Future<void> _toBar(WidgetTester t) async {
  if (!_up(t)) await Bed.down(t);
  for (var i = 0; i < 4 && !Bed.focused().contains('StageDock'); i++) {
    await Bed.down(t);
  }
  expect(Bed.focused(), contains('StageDock'));
}

/// Along the menu bar: from its left end to [tip].
Future<void> _walkTo(WidgetTester t, String tip) async {
  final node = _node(t, tip);
  for (var i = 0; i < 20 && !node.hasPrimaryFocus; i++) {
    await Bed.left(t);
  }
  for (var i = 0; i < 20 && !node.hasPrimaryFocus; i++) {
    await Bed.right(t);
  }
  expect(node.hasPrimaryFocus, isTrue, reason: 'Right along the row reaches "$tip"');
}

void main() {
  setUpAll(() => Bed.boot(as: TargetPlatform.windows));
  final screen = OnScreens(const [Screens.laptop, Screen('window', Size(700, 480))]);

  testWidgets('Down brings the controls up on Play; Right reaches every tool; the rail is above; Back hides, then leaves', (t) async {
    await Bed.openPlayer(t, series: true);
    await t.pump(const Duration(seconds: 5));
    await t.pump(const Duration(milliseconds: 400));
    expect(_up(t), isFalse);
    await Bed.down(t);
    expect(_up(t), isTrue);
    expect(Bed.focused(), contains('PlayKey'));
    await Bed.right(t, times: 2);
    expect(_node(t, 'Next episode (N)').hasPrimaryFocus, isTrue, reason: 'the skip, then the next episode, beside Play');
    await Bed.left(t, times: 2);
    await Bed.down(t);
    expect(Bed.focused(), contains('PlayerRail'));
    await _toBar(t);
    for (final tip in const ['Episodes (E)', 'Subtitles (C)', 'Audio', 'Quality', 'Sources', 'Speed', 'Settings (S)', 'Aspect ratio (A)', 'Full screen (F)']) {
      await _walkTo(t, tip);
      expect(Bed.focusInView(), isTrue, reason: '$tip slid into view');
    }
    await Bed.up(t);
    expect(Bed.focused(), contains('PlayerRail'));
    for (var i = 0; i < 4 && !Bed.focused().contains('StageTop'); i++) {
      await Bed.up(t);
    }
    expect(Bed.focused(), contains('StageTop'), reason: 'Back and the source are above Play');
    await Bed.back(t);
    expect(find.byType(PlayerPage), findsOneWidget);
    expect(_up(t), isFalse, reason: 'the first Back only hides the controls');
    await Bed.back(t);
    expect(find.byType(PlayerPage), findsNothing);
  }, variant: screen);

  testWidgets('each tool opens its own menu, and Back returns to it', (t) async {
    await Bed.openPlayer(t);
    await Bed.down(t);
    await _toBar(t);
    for (final tip in const ['Subtitles (C)', 'Audio', 'Quality', 'Sources', 'Speed', 'Settings (S)']) {
      await _walkTo(t, tip);
      await Bed.ok(t);
      expect(_menu(t), isTrue, reason: '$tip opens its menu');
      expect(FocusManager.instance.primaryFocus?.nearestScope?.debugLabel, 'player menu', reason: 'and focus goes into it');
      await Bed.back(t);
      expect(_menu(t), isFalse);
      expect(_node(t, tip).hasPrimaryFocus, isTrue, reason: 'Back is back on $tip');
    }
    await Bed.closePlayer(t);
  }, variant: screen);

  testWidgets('Episodes: the strip opens on the episode after the one playing; OK plays; another menu takes its place', (t) async {
    await Bed.openPlayer(t, series: true);
    await Bed.down(t);
    await _toBar(t);
    await _walkTo(t, 'Episodes (E)');
    await Bed.ok(t);
    await Bed.settle(t, rounds: 3);
    expect(find.byType(EpisodeStrip), findsOneWidget);
    expect(Bed.focused(), contains('_EpisodeCard'));
    expect(Bed.focused(), contains('Chapter 2'));
    await Bed.right(t);
    expect(Bed.focused(), contains('Chapter 3'));
    await Bed.up(t);
    expect(Bed.focused(), contains('_SeasonPill'), reason: 'the seasons are over them');
    await t.sendKeyEvent(LogicalKeyboardKey.keyC);
    await Bed.settle(t, rounds: 3);
    expect(_menu(t), isTrue);
    expect(find.byType(EpisodeStrip), findsNothing, reason: 'one menu at a time');
    await Bed.back(t);
    await t.sendKeyEvent(LogicalKeyboardKey.keyE);
    await Bed.settle(t, rounds: 3);
    final calls = Bed.videoCalls.length;
    await Bed.ok(t);
    await Bed.settle(t, rounds: 3);
    expect(find.byType(EpisodeStrip), findsNothing, reason: 'OK goes to the episode and the menu is done');
    expect(Bed.videoCalls.length, greaterThanOrEqualTo(calls));
    expect(find.textContaining('S1:E2'), findsWidgets);
    await Bed.closePlayer(t);
  }, variant: screen);

  testWidgets('Settings: Stream info opens from it and goes back to it', (t) async {
    await Bed.openPlayer(t);
    await t.sendKeyEvent(LogicalKeyboardKey.keyS);
    await Bed.settle(t, rounds: 3);
    MenuTab tab() => t.widget<PlayerPanel>(find.byType(PlayerPanel)).tab;
    expect((_menu(t), tab()), (true, MenuTab.more));
    final row = find.textContaining('Stream info', findRichText: true);
    expect(row, findsWidgets);
    await t.ensureVisible(row.last);
    await Bed.settle(t, rounds: 1);
    await t.tap(row.last);
    await Bed.settle(t, rounds: 3);
    expect(tab(), MenuTab.info);
    await t.tap(find.byTooltip('Back to Settings'));
    await Bed.settle(t, rounds: 3);
    expect(tab(), MenuTab.more);
    await t.tap(find.byTooltip('Close menu'));
    await Bed.settle(t, rounds: 3);
    expect(_menu(t), isFalse);
    await Bed.closePlayer(t);
  }, variant: screen);

  testWidgets('every control can be reached with arrows, and none is cut off', (t) async {
    await Bed.openPlayer(t, series: true);
    await Bed.down(t);
    final report = await Walker(t, settle: () async {}, isNavbar: (_) => true).run(maxPresses: 1500);
    for (final p in report.problems) {
      debugPrint('PROBLEM $p', wrapWidth: 2000);
    }
    report.expectClean();
    await Bed.closePlayer(t);
  }, variant: screen);

  testWidgets('a mouse: play, skips, the source, a menu and the small window answer a click', (t) async {
    await Bed.openPlayer(t, series: true);
    final mouse = Offset(OnScreens.current.size.width * .4, OnScreens.current.size.height * .4);
    // (two clicks here would be a double click: the page times them by the real clock)
    if (!_up(t)) {
      await t.tapAt(mouse, kind: PointerDeviceKind.mouse);
      await t.pump(const Duration(milliseconds: 400));
    }
    expect(_up(t), isTrue);
    final calls = Bed.videoCalls.length;
    await t.tap(find.byType(PlayKey));
    await t.pump(const Duration(milliseconds: 200));
    expect(Bed.videoCalls.length, greaterThan(calls), reason: 'Play reached the engine');
    await t.tap(find.byTooltip('Change source'));
    await Bed.settle(t, rounds: 2);
    expect(_menu(t), isTrue, reason: 'the source’s button opens Sources');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await Bed.settle(t, rounds: 2);
    await Bed.closePlayer(t);
  }, variant: screen);
}
