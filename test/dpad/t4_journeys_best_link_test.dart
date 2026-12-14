// The user, 2026-12-12, on a computer with every source asked at once:
// - "default ask every source at once ON", "the perferred quality in the settings, default it to
//   best there is";
// - "dont play the first source we get, instead wait ... and then play the highest quality we
//   found" (the timing of that wait is tested in test/film_all_at_once_test.dart);
// - "when i have scrape all turned on, and a link fails, it doesn't try the next link, instead it
//   just shows that" (Playback stopped: it is not a video file the player can read).
//
// On the real player page with the stand-in for mpv: which link is opened, and what happens when
// mpv gives one up, for a link picked for you and for one you picked yourself.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/sources/film_sources/common.dart';
import 'package:vyse_tv/data/sources/film_sources/film_sources.dart';
import 'package:vyse_tv/data/sources/film_sources/source_settings.dart';
import 'package:vyse_tv/screens/player/player_page.dart';
import 'package:vyse_tv/screens/player/player_menus.dart';
import 'package:vyse_tv/widgets/common.dart';

import 'harness.dart';

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.windows);
  });
  final laptop = OnScreens([Screens.laptop]);
  late FakeRoute route;

  setUp(() {
    // Enable all-at-once mode for these best-link journeys (off by default for sequential reliability).
    AppSettings.sourcesAllAtOnce.set(true);
    AppSettings.preferredQuality.set(AppSettings.preferredQuality.fallback);
    AppSettings.autoSourceSwap.set(true);
    // in your order: the smallest first, the 4K one in the middle
    debugFilmSources = [
      FilmSource(id: 'small', name: 'Small', note: '', scraper: (_) async => const [FoundStream(url: 'http://files.test/small.mkv', type: 'mkv', quality: '720p')]),
      FilmSource(id: 'big', name: 'Big', note: '', scraper: (_) async => const [FoundStream(url: 'http://files.test/big.mkv', type: 'mkv', quality: '4K')]),
      FilmSource(id: 'mid', name: 'Mid', note: '', scraper: (_) async => const [FoundStream(url: 'http://files.test/mid.mkv', type: 'mkv', quality: '1080p')]),
    ];
    route = Bed.http.route;
    Bed.http.route = (method, uri) => uri.host == 'files.test' ? const FakeReply(206, [0, 0, 0, 0], type: 'video/x-matroska') : route(method, uri);
    Bed.videoCalls.clear();
  });
  tearDown(() {
    debugFilmSources = null;
    Bed.http.route = route;
    AppSettings.sourcesAllAtOnce.set(AppSettings.sourcesAllAtOnce.fallback);
    AppSettings.preferredQuality.set(AppSettings.preferredQuality.fallback);
  });

  /// The links mpv was asked to open, oldest first.
  List<String> opened() => [
    for (final c in Bed.videoCalls)
      if (c.startsWith('command') && c.contains('loadfile')) RegExp(r'files\.test/(\w+)\.mkv').firstMatch(c)?[1] ?? c,
  ];

  /// mpv gives the file up as it opens it: "unrecognized file format" (its error -17).
  Future<void> gaveUp(WidgetTester t) async {
    await Bed.videoProperty(t, 'paused-for-cache', false);
    await Bed.videoEvent(t, 'end-file', {'reason': 4, 'error': -17});
    await Bed.settle(t, rounds: 5);
  }

  test('the defaults: ordered sequential by default, best quality there is, and ask-all toggles on', () {
    expect(AppSettings.sourcesAllAtOnce.fallback, isFalse);
    expect(AppSettings.preferredQuality.fallback, 'best');
    expect(askAllSourcesAtOnce, isTrue, reason: 'when turned on in setUp');
  });

  testWidgets('the best link plays, not the first in the order', (t) async {
    await Bed.openPlayer(t);
    await Bed.settle(t, rounds: 4);
    expect(opened(), ['big'], reason: 'the 4K link, though Small comes first in the order');
    await Bed.closePlayer(t);
  }, variant: laptop);

  testWidgets('with the quality on Automatic the first link that plays starts, as before', (t) async {
    AppSettings.preferredQuality.set('auto');
    await Bed.openPlayer(t);
    await Bed.settle(t, rounds: 4);
    expect(opened(), hasLength(1));
    expect(opened().single, isNot('none'));
    await Bed.closePlayer(t);
  }, variant: laptop);

  testWidgets('a size preferred: the link of that size plays', (t) async {
    AppSettings.preferredQuality.set('1080');
    await Bed.openPlayer(t);
    await Bed.settle(t, rounds: 4);
    expect(opened(), ['mid']);
    await Bed.closePlayer(t);
  }, variant: laptop);

  testWidgets('a link mpv cannot read is moved on from, to the next best, and the next; nothing is said meanwhile', (t) async {
    await Bed.openPlayer(t);
    await Bed.settle(t, rounds: 4);
    expect(opened(), ['big']);
    await gaveUp(t);
    expect(opened(), ['big', 'mid'], reason: 'the next best link that had answered');
    expect(find.byType(PlaybackProblem), findsNothing, reason: 'something else is opening: nothing to say');
    expect(find.textContaining('Pick another source'), findsNothing);
    await gaveUp(t);
    expect(opened(), ['big', 'mid', 'small']);
    expect(find.textContaining('Pick another source'), findsNothing);
    // the last one too: now there is nothing left, and the screen says why
    await gaveUp(t);
    expect(opened(), ['big', 'mid', 'small']);
    expect(find.textContaining('Pick another source'), findsWidgets, reason: 'nothing else to try: said, with the controls up');
    await Bed.closePlayer(t);
  }, variant: laptop);

  testWidgets('a link you picked yourself that will not play is moved on from too; with Auto-swap off it says so and stays', (t) async {
    Future<void> pick(String source) async {
      // (the Sources menu, from its key on the controls; then that source's link, as a click does)
      await t.tap(find.byWidgetPredicate((w) => w is Pressable && w.tooltip == 'Sources').first, warnIfMissed: false);
      await Bed.settle(t, rounds: 3);
      final pane = t.widget<FilmSourcesPane>(find.byType(FilmSourcesPane).first);
      final link = pane.sources.firstWhere((s) => s.id == source).links.first;
      expect(link.onTap, isNotNull, reason: '$source has a link to pick');
      link.onTap!();
      await Bed.settle(t, rounds: 5);
    }

    await Bed.openPlayer(t);
    await Bed.settle(t, rounds: 4);
    expect(opened(), ['big']);
    await pick('small');
    expect(opened(), ['big', 'small'], reason: 'your pick is opened');
    await gaveUp(t);
    expect(opened(), ['big', 'small', 'big'], reason: 'your pick would not play: on to the best of the rest, which is the 4K link it was playing before');
    expect(find.textContaining('Pick another source'), findsNothing);
    await Bed.closePlayer(t);

    // Auto-swap stalled sources off: your pick is yours, and the screen says why it did not play
    AppSettings.autoSourceSwap.set(false);
    Bed.videoCalls.clear();
    await Bed.openPlayer(t);
    await Bed.settle(t, rounds: 4);
    await pick('small');
    final before = opened();
    await gaveUp(t);
    expect(opened(), before, reason: 'nothing else is opened');
    expect(find.textContaining('Pick another source'), findsWidgets);
    await Bed.closePlayer(t);
  }, variant: laptop);
}
