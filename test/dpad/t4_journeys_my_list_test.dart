// My List under headings: films, series and anime apart on All, and by how far you are with one
// kind picked, with Continue watching above. What AniList has as paused or finished is shown as
// that, unless it was played here since.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/anime/anime_dubs.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart';
import 'package:vyse_tv/data/playback/watch_progress.dart';
import 'package:vyse_tv/data/trackers/list_statuses.dart';
import 'package:vyse_tv/data/trackers/media_ref.dart';
import 'package:vyse_tv/data/trackers/remote_library.dart';
import 'package:vyse_tv/screens/home/continue_watching.dart';
import 'package:vyse_tv/screens/library/my_list_page.dart';
import 'package:vyse_tv/screens/library/my_list_sections.dart';

import 'harness.dart';

Media _anime(int id, String title) =>
    Media(id: id, title: title, isTv: true, anime: true, posterPath: 'https://img.anilist.example/cover${id % 8}.jpg');

RemoteTitle _marked(int id, String status) => RemoteTitle(kind: MediaKind.anime, at: DateTime(2026), anilist: id, status: status);

final _saved = [
  for (final (i, name) in ['Paper Lanterns', 'Tin Garden', 'Salt Road', 'Quiet Engine', 'Ninth Bell'].indexed) SavedTitle(_anime(9100 + i, name), DateTime(2026, 1, 20 - i)),
];

void main() {
  setUpAll(() => Bed.boot(as: TargetPlatform.windows));
  final screens = OnScreens(Screens.windows);

  Future<void> start() async {
    final list = MyList.saved.value, history = WatchProgress.entries.value;
    addTearDown(() async {
      MyList.removeAll({for (final s in _saved) s.media.key});
      WatchProgress.entries.value = history;
      AppSettings.animeAudio.set('');
      await ListStatuses.forget();
    });
    expect(list, isNotEmpty);
    MyList.addAll(_saved);
    await ListStatuses.keep([_marked(9101, 'PAUSED'), _marked(9102, 'COMPLETED'), _marked(9103, 'CURRENT'), _marked(9104, 'PLANNING')]);
    AnimeDubs.debugReset(const DubData(anilist: {9100, 9103}));
    addTearDown(AnimeDubs.debugReset);
    WatchProgress.record(_saved[0].media, position: const Duration(minutes: 9), duration: const Duration(minutes: 24), season: 0, episode: 4);
  }

  testWidgets('a title is where it was played to, or where AniList has it', (t) async {
    await start();
    ListStage of(int i) => ListStage.of(_saved[i].media, WatchProgress.find(_saved[i].media));
    expect([for (var i = 0; i < 5; i++) of(i)], [ListStage.watching, ListStage.paused, ListStage.finished, ListStage.watching, ListStage.fresh]);
    // paused there, gone on with here since
    WatchProgress.record(_saved[1].media, position: const Duration(minutes: 9), duration: const Duration(minutes: 24), season: 0, episode: 2);
    expect(of(1), ListStage.watching);
    // the statuses are kept on the device
    await ListStatuses.reload();
    expect(of(2), ListStage.finished);
  }, variant: OnScreens([Screens.laptop]));

  testWidgets('All has the kinds apart, a kind its stages; Continue watching follows the chip', (t) async {
    await start();
    await Bed.pumpShell(t);
    final problems = await Bed.overflows(() async {
      await Bed.openSection(t, 'list');
      List<String> headings() => [
        for (final s in listSections(MyList.items.value, byKind: true, stage: (m) => ListStage.of(m, WatchProgress.find(m)))) s.label,
      ];
      expect(headings(), ['Films', 'Series', 'Anime']);
      Finder onPage(Finder f) => find.descendant(of: find.byType(MyListPage), matching: f);
      expect(onPage(find.byType(ContinueWatchingRow)), findsOneWidget);
      await Bed.picture(t, 'my_list/all');
      await t.tap(onPage(find.text('Anime')).first);
      await Bed.settle(t);
      expect(t.widget<ContinueWatchingRow>(onPage(find.byType(ContinueWatchingRow))).only, ContinueKind.anime);
      await Bed.picture(t, 'my_list/anime');
      await t.enterText(onPage(find.byType(TextField)), 'tin');
      await Bed.settle(t);
      expect(onPage(find.byType(ContinueWatchingRow)), findsNothing, reason: 'a search shows only the list');
      expect(onPage(find.text('Paused')), findsWidgets);
      await t.enterText(onPage(find.byType(TextField)), '');
      await Bed.settle(t);
    });
    expect(problems, isEmpty);
  }, variant: screens);
}
