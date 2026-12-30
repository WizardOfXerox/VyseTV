// Watched ticks beyond History's 500 titles (lib/data/playback/watch_progress.dart): a library
// of thousands from Trakt, Simkl or WeTrakr is ticked whole, titles that fall off History stay
// ticked, and unwatched marks made here still win.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart';
import 'package:vyse_tv/data/playback/watch_progress.dart';

Media film(int id) => Media.fromJson({'id': id, 'title': 'Film $id', 'release_date': '2020-01-01'}, tv: false);
Media show(int id) => Media.fromJson({'id': id, 'name': 'Show $id', 'first_air_date': '2021-01-01'}, tv: true);
DateTime at(int minute) => DateTime(2026, 12, 1, 12).add(Duration(minutes: minute));
EpisodeMark ep(int s, int n) => (season: s, number: n, name: null, runtime: 40);

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await WatchProgress.reload();
  });

  test('600 films watched elsewhere: History keeps 500, every one stays ticked', () {
    final n = WatchProgress.applyWatched([
      for (var i = 1; i <= 600; i++) (media: film(i), items: {WatchProgress.film: at(i)}, runtime: 100),
    ]);
    expect(n, 600);
    expect(WatchProgress.entries.value.length, 500);
    expect([for (var i = 1; i <= 600; i++) WatchProgress.isSeen(film(i))].every((s) => s), isTrue);
    expect(WatchProgress.seenTitles, 100); // the oldest, kept beyond History
  });

  test('watches with no History entry are ticked by key alone, films and episodes', () {
    final n = WatchProgress.keepWatched({
      'movie/7': {WatchProgress.film: at(1)},
      'tv/8': {'S1E1': at(2), 'S1E2': at(3)},
    });
    expect(n, 2);
    expect(WatchProgress.entries.value, isEmpty);
    expect(WatchProgress.isSeen(film(7)), isTrue);
    expect(WatchProgress.isSeen(show(8), season: 1, episode: 2), isTrue);
    expect(WatchProgress.isSeen(show(8), season: 1, episode: 3), isFalse);
    expect(WatchProgress.keepWatched({'movie/7': {WatchProgress.film: at(9)}}), 0, reason: 'already ticked');
  });

  test('marked unwatched here after the watch there: stays unwatched', () {
    WatchProgress.markEpisodes(show(9), [ep(1, 1)], watched: true, at: at(1));
    WatchProgress.markEpisodes(show(9), [ep(1, 1)], watched: false, at: at(10));
    WatchProgress.keepWatched({'tv/9': {'S1E1': at(5)}});
    expect(WatchProgress.isSeen(show(9), season: 1, episode: 1), isFalse);
    WatchProgress.keepWatched({'tv/9': {'S1E1': at(20)}});
    expect(WatchProgress.isSeen(show(9), season: 1, episode: 1), isFalse, reason: "History's unwatched mark decides while it has an entry");
  });

  test('a film ticked only beyond History can be marked unwatched, with no History entry made', () {
    WatchProgress.keepWatched({'movie/11': {WatchProgress.film: at(1)}});
    expect(WatchProgress.markFilm(film(11), watched: false, at: at(5)), isTrue);
    expect(WatchProgress.isSeen(film(11)), isFalse);
    expect(WatchProgress.entries.value, isEmpty);
    expect(WatchProgress.markFilm(film(11), watched: true, at: at(6)), isTrue);
    expect(WatchProgress.isSeen(film(11)), isTrue);
  });

  test('episodes ticked only beyond History can be marked unwatched one by one', () {
    WatchProgress.keepWatched({'tv/12': {'S1E1': at(1), 'S1E2': at(2)}});
    final changed = WatchProgress.markEpisodes(show(12), [ep(1, 1)], watched: false, at: at(5));
    expect(changed.length, 1);
    expect(WatchProgress.isSeen(show(12), season: 1, episode: 1), isFalse);
    expect(WatchProgress.isSeen(show(12), season: 1, episode: 2), isTrue);
    expect(WatchProgress.entries.value, isEmpty);
  });

  test('kept across a restart; removing the title or clearing History clears it', () async {
    WatchProgress.keepWatched({'movie/13': {WatchProgress.film: at(1)}, 'movie/14': {WatchProgress.film: at(2)}});
    await WatchProgress.reload();
    expect(WatchProgress.isSeen(film(13)), isTrue);
    WatchProgress.remove(film(13));
    expect(WatchProgress.isSeen(film(13)), isFalse);
    expect(WatchProgress.isSeen(film(14)), isTrue);
    WatchProgress.clear();
    expect(WatchProgress.isSeen(film(14)), isFalse);
  });
}
