// The player's Episodes on a computer with a keyboard, from an episode in the middle of a season:
// Up goes back to the first (the TV's is in t4_journeys_episodes_back_test.dart).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/screens/player/player_episodes.dart';
import 'package:vyse_tv/screens/player/player_page.dart' show PlayerEpisode;
import 'package:vyse_tv/widgets/common.dart';

import 'harness.dart';

/// The words of the control the ring is on.
String _focused() {
  final c = FocusManager.instance.primaryFocus?.context;
  if (c == null) return '';
  final texts = <String>[];
  void visit(Element e) {
    final w = e.widget;
    if (w is Text) texts.add(w.data ?? '');
    if (w is RichText) texts.add(w.text.toPlainText());
    e.visitChildElements(visit);
  }

  (c as Element).visitChildElements(visit);
  return texts.join(' ');
}

String _key() => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<Pressable>()?.tooltip ?? '';

Future<void> _openEpisodes(WidgetTester t) async {
  await Bed.down(t); // the controls come up
  for (var i = 0; i < 12 && _key() != 'Episodes (E)'; i++) {
    await Bed.right(t);
  }
  expect(_key(), 'Episodes (E)');
  await Bed.ok(t);
  await Bed.settle(t, rounds: 4);
  expect(find.byType(EpisodesPanel), findsOneWidget);
}

void main() {
  group('on a computer, with a keyboard', () {
    setUpAll(() async {
      await Bed.boot(as: TargetPlatform.windows);
      AppSettings.playerLook.set('classic'); // (VyseTV's own layout: t4_journeys_player_stage_test)
    });

    testWidgets('from episode 7, Up goes back to episode 1', (t) async {
      await Bed.openPlayer(t, series: true, episode: const PlayerEpisode(season: 1, number: 7));
      await Bed.dpadMode(t);
      await _openEpisodes(t);
      final seen = <String>[_focused()];
      for (var i = 0; i < 10; i++) {
        await Bed.up(t);
        seen.add(_focused());
      }
      expect(seen.any((s) => RegExp(r'\b1\b').hasMatch(s) && s.contains('Episode')), isTrue, reason: 'Up reached the first episode: $seen');
      await Bed.back(t);
      await Bed.closePlayer(t);
    }, variant: OnScreens([Screens.desktop]));
  });
}
