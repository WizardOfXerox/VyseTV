// Downloads by category, with a remote on a TV and with a finger on a phone: what is what, the
// menu that holding OK opens, a show's own page, picking several to delete; and My List on a TV,
// where holding OK has what each card's own buttons used to.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/platform/platform_detector.dart';
import 'package:vyse_tv/data/downloads/download_shelves.dart';
import 'package:vyse_tv/data/downloads/downloads.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart';
import 'package:vyse_tv/screens/downloads/downloads_page.dart';
import 'package:vyse_tv/screens/library/my_list_page.dart';

import 'bed/many_downloads.dart';
import 'harness.dart';

Finder _in(Finder what) => find.descendant(of: find.byType(DownloadsPage), matching: what);
ScrollPosition get _page => (find.descendant(of: find.byType(DownloadsPage), matching: find.byType(CustomScrollView)).evaluate().first.widget as CustomScrollView).controller!.position;

Future<void> _show(WidgetTester t, Finder what) async {
  await t.dragUntilVisible(what, find.byType(DownloadsPage), const Offset(0, -140));
  await t.ensureVisible(what.first);
  await Bed.settle(t, rounds: 2);
}

Future<void> _pick(WidgetTester t, String label) async {
  for (var i = 0; i < 8 && !Bed.focused().contains(label); i++) {
    await Bed.down(t);
  }
  expect(Bed.focused(), contains(label));
  await Bed.ok(t);
}

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.android);
    await TvDetectionService.getInstance(forceTv: true);
  });
  tearDown(() => Downloads.instance.debugSet(const []));
  final tv = OnScreens([Screens.tv]);

  testWidgets('each kind has its own tab, and a tab has only its kind', (t) async {
    manyDownloads();
    await Bed.pumpShell(t);
    await Bed.openSection(t, 'downloads');
    await _show(t, _in(find.text('Manga')));
    for (final tab in ['All', 'Films', 'Shows', 'Anime', 'Music', 'Manga']) {
      expect(_in(find.text(tab)), findsWidgets, reason: tab);
    }
    expect(_in(find.text('Audiobooks')), findsNothing, reason: 'none of it here');
    await t.tap(_in(find.text('Music')).first);
    await Bed.settle(t, rounds: 3);
    expect(_in(find.text('Shuffle')), findsOneWidget);
    expect(_in(find.text('Paper Lanterns')), findsNothing);
    expect(_in(find.text('Ember Road')), findsNothing, reason: 'a film on its way is not among the songs');
    // 297 songs, and only those near the screen are drawn
    expect(_in(find.text('Mara Voss')).evaluate().length, lessThan(40));
  }, variant: tv);

  testWidgets('a remote: every stop is in view down the whole page, one stop to a card', (t) async {
    manyDownloads(songs: 20);
    await Bed.pumpShell(t);
    await Bed.openSection(t, 'downloads');
    await Bed.dpadMode(t);
    final seen = <String>[];
    for (var i = 0; i < 24; i++) {
      await Bed.down(t);
      expect(Bed.focusInView(), isTrue, reason: Bed.focused());
      seen.add(Bed.focused());
    }
    expect(seen.any((s) => s.contains('Iron Sparrow')), isTrue, reason: 'the last shelf is reached: $seen');
    expect(seen.any((s) => s.contains('More')), isFalse, reason: 'the three dots are not stops');
    expect(_page.pixels, greaterThan(400));
  }, variant: tv);

  testWidgets('a show opens on its own page; holding OK on an episode deletes that one only', (t) async {
    final all = manyDownloads(songs: 0);
    final key = savedSets(all).firstWhere((s) => s.shelf == Shelf.shows).key;
    await Bed.pumpShell(t);
    await Bed.openSection(t, 'downloads');
    await Bed.push(t, SavedSetPage(setKey: key));
    await Bed.settle(t, rounds: 3);
    expect(find.text('Resume S1:E4'), findsOneWidget);
    expect(find.text('Season 1'), findsOneWidget);
    await Bed.dpadMode(t);
    expect(Bed.focused(), contains('Resume S1:E4'), reason: 'never on what deletes');
    for (var i = 0; i < 6 && !Bed.focused().contains('2. Low Water'); i++) {
      await Bed.down(t);
    }
    expect(Bed.focused(), contains('2. Low Water'));
    await t.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await Bed.settle(t, rounds: 2);
    await _pick(t, 'Delete');
    await Bed.realIo(t);
    await Bed.settle(t, rounds: 3);
    expect(find.text('2. Low Water'), findsNothing);
    expect(Downloads.instance.items.where((d) => setKeyOf(d) == key), hasLength(11));
  }, variant: tv);

  testWidgets('holding OK on a film: select several, and delete asks first', (t) async {
    manyDownloads(songs: 0);
    await Bed.pumpShell(t);
    await Bed.openSection(t, 'downloads');
    await Bed.dpadMode(t);
    for (var i = 0; i < 12 && !Bed.focused().contains('_CoverCard'); i++) {
      await Bed.down(t);
    }
    for (var i = 0; i < 8 && !Bed.focused().contains('Paper Lanterns'); i++) {
      await Bed.left(t);
    }
    expect(Bed.focused(), contains('Paper Lanterns'));
    await t.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await Bed.settle(t, rounds: 2);
    await _pick(t, 'Select several');
    expect(_in(find.textContaining('1 selected')), findsOneWidget);
    await t.tap(_in(find.text('Delete')));
    await Bed.settle(t, rounds: 2);
    expect(find.text('Delete this download?'), findsOneWidget);
    await t.tap(find.text('Keep it'));
    await Bed.settle(t, rounds: 2);
    expect(Downloads.instance.items.any((d) => d.title == 'Paper Lanterns'), isTrue);
  }, variant: tv);

  testWidgets('My List on a TV: a card has no buttons on it, and holding OK removes it', (t) async {
    await Bed.pumpShell(t);
    await Bed.openSection(t, 'list');
    final page = find.byType(MyListPage);
    expect(find.descendant(of: page, matching: find.byIcon(Icons.bookmark_remove_outlined)), findsNothing);
    expect(find.textContaining('Hold OK on a title for more'), findsOneWidget);
    final before = MyList.items.value;
    addTearDown(() {
      MyList.removeAll({for (final s in MyList.items.value) s.media.key});
      MyList.addAll(before);
    });
    await Bed.dpadMode(t);
    bool onCard() => before.any((s) => Bed.focused().contains(s.media.title));
    for (var i = 0; i < 8 && !onCard(); i++) {
      await Bed.down(t);
    }
    expect(onCard(), isTrue, reason: Bed.focused());
    await t.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await Bed.settle(t, rounds: 2);
    await _pick(t, 'Remove from My List');
    await Bed.settle(t, rounds: 3);
    expect(MyList.items.value, hasLength(before.length - 1));
  }, variant: tv);
}
