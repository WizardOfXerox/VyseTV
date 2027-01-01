import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/catalog/airing_calendar.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart' show Media;
import 'package:vyse_tv/data/playback/chapter_skip_intervals.dart';
import 'package:vyse_tv/data/playback/intro_db.dart';
import 'package:vyse_tv/screens/player/player_chrome.dart' show PlayerChapter;

void main() {
  test('ChapterSkipIntervals detects OP/ED/Recap and excludes post-credits & generic titles', () {
    final chapters = [
      const PlayerChapter(Duration(seconds: 0), 'Recap'),
      const PlayerChapter(Duration(seconds: 30), 'OP - Theme Song'),
      const PlayerChapter(Duration(seconds: 120), 'The Opening Scene'),
      const PlayerChapter(Duration(seconds: 1200), 'Ending'),
      const PlayerChapter(Duration(seconds: 1290), 'Post-Credits Scene'),
    ];
    final segs = ChapterSkipIntervals.fromChapters(chapters, const Duration(seconds: 1380));
    expect(segs.map((s) => s.kind).toList(), [
      SegmentKind.recap,
      SegmentKind.intro,
      SegmentKind.credits,
    ]);
    expect(segs[0].start, const Duration(seconds: 0));
    expect(segs[0].end, const Duration(seconds: 30));
    expect(segs[1].start, const Duration(seconds: 30));
    expect(segs[1].end, const Duration(seconds: 120));
    expect(segs[2].start, const Duration(seconds: 1200));
    expect(segs[2].end, const Duration(seconds: 1290));
  });

  test('ChapterSkipIntervals promotes bare Intro only when no explicit OP exists', () {
    final bare = [
      const PlayerChapter(Duration(seconds: 0), 'Intro'),
      const PlayerChapter(Duration(seconds: 60), 'Main'),
    ];
    expect(ChapterSkipIntervals.fromChapters(bare, const Duration(seconds: 600)).single.kind, SegmentKind.intro);

    final both = [
      const PlayerChapter(Duration(seconds: 0), 'Intro'),
      const PlayerChapter(Duration(seconds: 20), 'OP'),
      const PlayerChapter(Duration(seconds: 110), 'Part A'),
    ];
    final res = ChapterSkipIntervals.fromChapters(both, const Duration(seconds: 600));
    expect(res.length, 1);
    expect(res.single.start, const Duration(seconds: 20));
  });

  test('mergeSkipSegments prefers API for movies and fills gaps for shows', () {
    const apiIntro = Segment(SegmentKind.intro, Duration(seconds: 10), Duration(seconds: 90));
    const apiCredits = Segment(SegmentKind.credits, Duration(seconds: 1200), Duration(seconds: 1300));
    const chapIntro = Segment(SegmentKind.intro, Duration(seconds: 12), Duration(seconds: 92));
    const chapRecap = Segment(SegmentKind.recap, Duration(seconds: 0), Duration(seconds: 12));

    final movieMerged = mergeSkipSegments([apiCredits], [chapIntro], isMovie: true);
    expect(movieMerged, [apiCredits]);

    final showMerged = mergeSkipSegments([apiIntro, apiCredits], [chapRecap, chapIntro], isMovie: false);
    expect(showMerged.map((s) => s.kind).toList(), [SegmentKind.recap, SegmentKind.intro, SegmentKind.credits]);
    expect(showMerged[1].start, const Duration(seconds: 12));
  });

  test('buildCalendarDays filters range, deduplicates, and buildMonthGrid yields 42 cells', () {
    const show = Media(id: 1396, title: 'Breaking Bad', isTv: true);
    final items = [
      CalendarEpisodeItem(show: show, season: 1, episode: 1, title: 'Pilot', airDate: DateTime(2027, 1, 5)),
      CalendarEpisodeItem(show: show, season: 1, episode: 1, title: 'Pilot dup', airDate: DateTime(2027, 1, 5)),
      CalendarEpisodeItem(show: show, season: 1, episode: 2, title: 'Out of range', airDate: DateTime(2027, 6, 1)),
    ];
    final days = buildCalendarDays(items, from: DateTime(2027, 1, 1), to: DateTime(2027, 2, 1));
    expect(days.length, 1);
    expect(days.single.items.length, 1);

    final grid = buildMonthGrid(
      year: 2027,
      month: 1,
      today: DateTime(2027, 1, 5),
      daysByDate: {DateTime(2027, 1, 5): days.single},
    );
    expect(grid.length, 42);
    expect(grid.where((c) => c.isToday).single.bucket?.items.single.title, 'Pilot');
  });
}
