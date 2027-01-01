// The calendar's days: which dubbed episodes fall on one, and which episode of a show is on it.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/anime/anilist.dart' show Anime;
import 'package:vyse_tv/data/anime/anime_dubs.dart';
import 'package:vyse_tv/data/anime/anime_links.dart';
import 'package:vyse_tv/data/catalog/release_calendar.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart' show Media, MyList, SavedTitle;
import 'package:vyse_tv/data/playback/watch_progress.dart';
import 'package:vyse_tv/data/trackers/list_statuses.dart';
import 'package:vyse_tv/data/trackers/media_ref.dart' show MediaKind;
import 'package:vyse_tv/data/trackers/remote_library.dart' show RemoteTitle;

const _show = Media(id: 7, title: 'a', isTv: true);

void main() {
  test('dubbed episodes of a day: out and still to come, soonest first, each once', () {
    final from = DateTime(2026, 12, 31), to = DateTime(2027);
    final late = (episode: 9, at: DateTime(2026, 12, 31, 20)), early = (episode: 3, at: DateTime(2026, 12, 31, 9));
    final d = DubData(
      recent: [(id: 1, episode: late), (id: 1, episode: (episode: 8, at: DateTime(2026, 12, 24, 20)))],
      coming: {
        1: [late, (episode: 10, at: to)],
        2: [early],
      },
    );
    expect([for (final e in ReleaseCalendar.dubsBetween(d, from, to)) (e.id, e.episode.episode)], [(2, 3), (1, 9)]);
  });

  test('the seasons a month can have episodes of: what was on when it began, and what begins in it', () {
    Map<String, dynamic> season(int n, String? from) => {'season_number': n, 'air_date': from};
    final show = {
      'seasons': [season(0, '2020-01-01'), season(1, '2025-01-10'), season(2, '2026-11-20'), season(3, '2026-12-20'), season(4, null)],
      'next_episode_to_air': {'air_date': '2027-01-03'},
      'last_episode_to_air': {'air_date': '2026-12-27'},
    };
    expect(ReleaseCalendar.seasonsBetween(show, '2026-12-01', '2026-12-31'), unorderedEquals([2, 3]));
    expect(ReleaseCalendar.seasonsBetween(show, '2025-06-01', '2025-06-30'), [1]);
    expect(ReleaseCalendar.seasonsBetween(show, '2024-06-01', '2024-06-30'), isEmpty);
    final ended = {...show, 'next_episode_to_air': null};
    expect(ReleaseCalendar.seasonsBetween(ended, '2027-02-01', '2027-02-28'), isEmpty);
  });

  test("a season's episodes of a month: one entry a day, and its finale", () {
    Map<String, dynamic> ep(int n, String? date, [String type = 'standard']) => {'episode_number': n, 'air_date': date, 'episode_type': type};
    final got = ReleaseCalendar.episodesBetween(_show, {
      'episodes': [ep(1, '2026-11-30'), ep(3, '2026-12-01'), ep(2, '2026-12-01'), ep(4, '2026-12-08', 'finale'), ep(5, null), ep(6, '2027-01-01')],
    }, 2, '2026-12-01', '2026-12-31');
    expect([for (final r in got) (r.day, r.episode, r.until, r.last)], [
      (DateTime(2026, 12, 1), 2, 3, false),
      (DateTime(2026, 12, 8), 4, null, true),
    ]);
    expect([for (final r in got) r.number], ['S2:E2–3', 'S2:E4']);
  });

  test("an anime from TMDB counts as all of its AniList seasons", () {
    AnimeLinks.debugReset(shows: {
      7: [(anilist: 100, season: 1, after: 0), (anilist: 101, season: 2, after: 0)],
    }, films: {8: 200});
    addTearDown(AnimeLinks.debugReset);
    const drawn = [AnimeLinks.animation];
    expect(
      ReleaseCalendar.animeOf(const [
        Media(id: 7, title: 'a', isTv: true, genreIds: drawn),
        Media(id: 8, title: 'b', isTv: false, genreIds: drawn),
        Media(id: 7, title: 'not drawn', isTv: true),
        Media(id: 300, title: 'c', isTv: true, anime: true),
      ]),
      {100, 101, 200, 300},
    );
  });

  test('what is yours: My List and what is being watched, not what was dropped or put away', () async {
    SharedPreferences.setMockInitialValues({});
    addTearDown(() {
      WatchProgress.entries.value = const [];
      MyList.items.value = const [];
    });
    Media anime(int id) => Media(id: id, title: '$id', isTv: true, anime: true);
    final now = DateTime.now();
    WatchEntry watched(int id, {int days = 1, bool hidden = false}) =>
        WatchEntry(media: anime(id), season: 0, episode: 1, position: const Duration(minutes: 5), duration: const Duration(minutes: 24), updated: now.subtract(Duration(days: days)), hidden: hidden);
    WatchProgress.entries.value = [watched(1), watched(2, hidden: true), watched(3, days: 200), watched(4), watched(5, hidden: true)];
    MyList.items.value = [SavedTitle(anime(5), now), SavedTitle(anime(6), now)];
    await ListStatuses.keep([RemoteTitle(kind: MediaKind.anime, at: now, anilist: 4, status: 'DROPPED'), RemoteTitle(kind: MediaKind.anime, at: now, anilist: 6, status: 'PLANNING')]);
    addTearDown(ListStatuses.forget);
    expect({for (final m in ReleaseCalendar.mine()) m.id}, {1, 5, 6});

    // (of a TMDB show that is several titles on AniList, the season dropped there is left out)
    AnimeLinks.debugReset(shows: {
      7: [(anilist: 4, season: 1, after: 0), (anilist: 8, season: 2, after: 0)],
    });
    addTearDown(AnimeLinks.debugReset);
    expect(ReleaseCalendar.animeOf(const [Media(id: 7, title: 'a', isTv: true, genreIds: [AnimeLinks.animation])]), {8});
  });

  group('watched', () {
    tearDown(() => WatchProgress.entries.value = const []);

    test('what comes out together is watched when all of it is', () {
      Release r(int from, int? until) => Release(_show, day: DateTime(2026, 12), season: 1, episode: from, until: until);
      WatchProgress.entries.value = [WatchEntry(media: _show, season: 1, episode: 2, position: Duration.zero, duration: Duration.zero, updated: DateTime(2026, 12), episodes: const {'S1E1': 1, 'S1E2': 1})];
      final seen = ReleaseCalendar.seen();
      expect(seen(r(1, 2)), isTrue);
      expect(seen(r(1, 3)), isFalse);
      expect(seen(r(3, null)), isFalse);
    });

    test("AniList's count doesn't tick again what was unticked here on TMDB's copy", () {
      const copy = Media(id: 7, title: 'a', isTv: true, genreIds: [AnimeLinks.animation]);
      AnimeLinks.debugReset(shows: {
        7: [(anilist: 100, season: 1, after: 0)],
      });
      addTearDown(AnimeLinks.debugReset);
      WatchProgress.entries.value = [
        WatchEntry(media: copy, season: 1, episode: 2, position: Duration.zero, duration: Duration.zero, updated: DateTime(2026, 12), marks: const {'S1E2': -1}),
      ];
      final a = Anime.fromJson(const {'id': 100, 'title': {'romaji': 'x'}, 'episodes': 12});
      final seen = ReleaseCalendar.seen({100: 3});
      expect([for (var n = 1; n <= 4; n++) seen(Release(a.media, day: DateTime(2026, 12), anime: a, episode: n))], [true, false, true, false]);
    });

    test("AniList's own count is taken for an anime never played here", () {
      final a = Anime.fromJson(const {'id': 5, 'title': {'romaji': 'x'}, 'episodes': 12});
      Release r(int n) => Release(a.media, day: DateTime(2026, 12), anime: a, episode: n);
      final seen = ReleaseCalendar.seen({5: 3});
      expect([for (var n = 2; n <= 4; n++) seen(r(n))], [true, true, false]);
    });
  });
}
