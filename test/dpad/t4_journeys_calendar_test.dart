// The calendar: anime (Sub or Dub), shows and films of a month, a day of it, and only what is yours.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/anime/anime_dubs.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/catalog/release_calendar.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart' show Media, MyList, SavedTitle;
import 'package:vyse_tv/screens/anime/anime_page.dart';
import 'package:vyse_tv/screens/calendar/calendar_page.dart';
import 'package:vyse_tv/screens/calendar/month_grid.dart';
import 'package:vyse_tv/screens/details/details_page.dart' show AnimeDetailsPage;
import 'package:vyse_tv/widgets/dub_widgets.dart';
import 'package:vyse_tv/widgets/media_rows.dart';

import 'harness.dart';

/// What of yours has something this month: two anime, a show and a film (saved with an old date).
const _listed = [
  Media(id: 9001, title: 'One', isTv: true, anime: true),
  Media(id: 9004, title: 'Four', isTv: true, anime: true),
  Media(id: weekly, title: 'Weekly', isTv: true, posterPath: '/p2900.jpg'),
  Media(id: outToday, title: 'Out today', isTv: false, posterPath: '/p1900.jpg', date: ''),
];

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.windows);
    await Bed.withContent();
  });

  Finder onPage(Finder f) => find.descendant(of: find.byType(CalendarPage), matching: f);

  Future<void> load(WidgetTester t) async {
    // (a month of all anime is asked for a week at a time)
    for (var i = 0; i < 7; i++) {
      await Bed.realIo(t);
      await Bed.settle(t, rounds: 1);
    }
    await Bed.settle(t, rounds: 3);
  }

  void known() {
    ReleaseCalendar.debugReset();
    final now = DateTime.now();
    AnimeDubs.debugReset(DubData(
      anilist: {9001, 9004},
      out: {9001: (episode: 2, at: now.subtract(const Duration(days: 7)))},
      coming: {
        9001: [(episode: 3, at: DateTime(now.year, now.month, now.day, 23, 59))],
      },
    ));
    addTearDown(AnimeDubs.debugReset);
    addTearDown(ReleaseCalendar.debugReset);
    // (AniList's schedule here has eleven anime today, and its catalogue sixty shows and films)
    MyList.addAll([for (final m in _listed) SavedTitle(m, now)]);
    addTearDown(() => MyList.removeAll({for (final m in _listed) m.key}));
  }

  testWidgets('a month of anime, of dubs, of shows and of films; the picked day under it; and only what is yours', (t) async {
    known();
    late Future<void> Function() down;
    Future<void> tap(Finder what, {String? as}) async {
      t.state<ScrollableState>(onPage(find.byType(Scrollable)).first).position.jumpTo(0);
      await t.pump();
      final it = onPage(what).first;
      // (to the middle: at the top it could be under the window's own buttons)
      await Scrollable.ensureVisible(t.element(it), alignment: .5);
      await t.pump();
      await t.tap(it);
      await load(t);
      if (as != null) await Bed.picture(t, 'calendar/$as');
      await down();
    }

    // (the picked day: beside the month in a wide window, under it elsewhere)
    Finder titles() => onPage(find.byWidgetPredicate((w) => w is AgendaRow || w is AnimeCard || w is PosterCard));
    // (what is under the month is only built when it is near the screen)
    down = () async {
      final page = t.state<ScrollableState>(onPage(find.byType(Scrollable)).first).position;
      page.jumpTo(page.maxScrollExtent);
      await load(t);
    };

    List<String> keys() => [for (final w in t.widgetList(titles())) w is AgendaRow ? w.release.media.key : w is AnimeCard ? w.anime.media.key : (w as PosterCard).media.key];
    MonthGrid grid() => t.widget<MonthGrid>(onPage(find.byType(MonthGrid)));

    final problems = await Bed.overflows(() async {
      await Bed.pumpShell(t);
      await Bed.openSection(t, 'calendar');
      await load(t);
      final now = DateTime.now(), today = DateTime(now.year, now.month, now.day);
      expect(onPage(find.text(monthName(now))), findsOneWidget);
      await tap(find.text('Anime'), as: 'anime');
      expect(keys(), unorderedEquals(['anime/9001', 'anime/9004']), reason: 'only what is on a list, or being watched');
      expect(onPage(find.textContaining(RegExp(r'^EP \d+$'))), findsWidgets);
      await tap(find.descendant(of: find.byType(SubDubSwitch), matching: find.text('Dub')), as: 'dub');
      expect(titles(), findsOneWidget);
      expect(onPage(find.textContaining('EP 3')), findsWidgets);
      expect(AppSettings.animeAudio.value, '', reason: 'what is played stays as it was');
      expect([for (final d in monthDays(today)) if (grid().of(d).isNotEmpty) d], contains(today));

      // another day has its own under the month, and none is said
      final other = DateTime(now.year, now.month, now.day == 15 ? 16 : 15);
      await tap(find.byKey(ValueKey(ReleaseCalendar.ymd(other))));
      expect(grid().picked, other);
      expect(titles(), findsNothing);
      expect(onPage(find.text('Nothing comes out on this day')), findsOneWidget);

      // a month on, and back with Today
      await tap(find.byTooltip(monthName(DateTime(now.year, now.month + 1))));
      expect(onPage(find.text(monthName(DateTime(now.year, now.month + 1)))), findsOneWidget);
      await tap(find.text('Today'));
      expect(grid().picked, today);

      await tap(find.text('TV Shows'), as: 'tv');
      expect(onPage(find.byType(SubDubSwitch)), findsNothing);
      expect(keys(), ['tv/$weekly']);
      final weeks = [for (final d in monthDays(today)) for (final r in grid().of(d)) r];
      expect(weeks.length, greaterThan(1));
      expect({for (final r in weeks) r.media.key}, {'tv/$weekly'});
      await tap(find.text('Movies'), as: 'films');
      expect(keys(), ['movie/$outToday']);

      // taken off the list, it is off the calendar
      MyList.removeAll({'movie/$outToday'});
      await load(t);
      expect(titles(), findsNothing);
    });
    expect(problems, isEmpty);
  }, variant: OnScreens([Screens.desktop, Screens.laptop, Screens.phone, Screens.tv]));

  testWidgets("it opens with today's week in view, late in a month too", (t) async {
    known();
    final problems = await Bed.overflows(() async {
      await Bed.pumpShell(t);
      await Bed.openSection(t, 'calendar');
      await load(t);
      final tile = t.getRect(onPage(find.byKey(ValueKey(ReleaseCalendar.ymd(DateTime.now())))));
      expect(tile.top, greaterThan(0));
      expect(tile.bottom, lessThanOrEqualTo(t.view.physicalSize.height / t.view.devicePixelRatio));
      await Bed.picture(t, 'calendar/opened');
    });
    expect(problems, isEmpty);
  }, variant: OnScreens([Screens.desktop, Screens.laptop, Screens.phone]));

  testWidgets('a title of the day beside the month opens its page', (t) async {
    known();
    await Bed.pumpShell(t);
    await Bed.openSection(t, 'calendar');
    await load(t);
    final line = onPage(find.byType(AgendaRow)).first;
    await Scrollable.ensureVisible(t.element(line), alignment: .5);
    await t.pump();
    await t.tap(line);
    await load(t);
    expect(find.byType(AnimeDetailsPage), findsOneWidget);
  }, variant: OnScreens([Screens.desktop]));

  testWidgets('with a remote: from the kinds down into the month, a day, and its posters', (t) async {
    known();
    await Bed.pumpShell(t);
    await Bed.openSection(t, 'calendar');
    await load(t);
    await Bed.dpadMode(t);
    Bed.nodeOf(t, find.byKey(ValueKey(ReleaseCalendar.ymd(DateTime.now())))).requestFocus();
    await t.pump();
    await Bed.ok(t);
    var card = false;
    for (var i = 0; i < 8 && !card; i++) {
      await Bed.down(t);
      expect(Bed.focusInView(), isTrue, reason: Bed.focused());
      card = Bed.focused().contains('AnimeCard');
    }
    expect(card, isTrue, reason: Bed.focused());
  }, variant: OnScreens([Screens.tv]));
}
