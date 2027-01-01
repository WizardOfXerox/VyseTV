import 'package:flutter/foundation.dart';

import 'tmdb.dart' show Media, MyList, Tmdb;
import '../playback/watch_progress.dart' show WatchProgress;

const int calendarPastDays = 7;
const int calendarFutureDays = 90;
const int calendarGridCells = 42;

@immutable
class CalendarEpisodeItem {
  const CalendarEpisodeItem({
    required this.show,
    required this.season,
    required this.episode,
    required this.title,
    required this.airDate,
    this.stillPath,
  });

  final Media show;
  final int season;
  final int episode;
  final String title;
  final DateTime airDate;
  final String? stillPath;

  String get identity => '${show.key}|S$season|E$episode';
}

@immutable
class CalendarDayBucket {
  const CalendarDayBucket({required this.date, required this.items});
  final DateTime date;
  final List<CalendarEpisodeItem> items;
}

@immutable
class CalendarMonthCell {
  const CalendarMonthCell({
    required this.date,
    required this.inMonth,
    required this.isToday,
    this.bucket,
  });

  final DateTime date;
  final bool inMonth;
  final bool isToday;
  final CalendarDayBucket? bucket;
}

DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// Pure grouping logic ported from NuvioTV's `CalendarDays.kt`.
List<CalendarDayBucket> buildCalendarDays(
  List<CalendarEpisodeItem> allEpisodes, {
  required DateTime from,
  required DateTime to,
}) {
  final start = dateOnly(from);
  final end = dateOnly(to);
  final seen = <String>{};
  final byDay = <DateTime, List<CalendarEpisodeItem>>{};

  for (final e in allEpisodes) {
    final day = dateOnly(e.airDate);
    if (day.isBefore(start) || day.isAfter(end)) continue;
    if (!seen.add(e.identity)) continue;
    byDay.putIfAbsent(day, () => <CalendarEpisodeItem>[]).add(e);
  }

  final keys = byDay.keys.toList()..sort();
  return [
    for (final k in keys)
      CalendarDayBucket(
        date: k,
        items: byDay[k]!
          ..sort((a, b) {
            final t = a.show.title.toLowerCase().compareTo(b.show.title.toLowerCase());
            if (t != 0) return t;
            final s = a.season.compareTo(b.season);
            return s != 0 ? s : a.episode.compareTo(b.episode);
          }),
      ),
  ];
}

/// Pure 42-cell month grid builder ported from NuvioTV's `CalendarDays.kt`.
List<CalendarMonthCell> buildMonthGrid({
  required int year,
  required int month,
  required DateTime today,
  required Map<DateTime, CalendarDayBucket> daysByDate,
  int firstWeekday = DateTime.monday,
}) {
  final firstDay = DateTime(year, month, 1);
  final leading = (firstDay.weekday - firstWeekday + 7) % 7;
  final start = firstDay.subtract(Duration(days: leading));
  final todayOnly = dateOnly(today);

  return List<CalendarMonthCell>.generate(calendarGridCells, (i) {
    final d = DateTime(start.year, start.month, start.day + i);
    return CalendarMonthCell(
      date: d,
      inMonth: d.year == year && d.month == month,
      isToday: d == todayOnly,
      bucket: daysByDate[d],
    );
  });
}

/// Fetches recent & upcoming episodes for TV shows in My List and Continue Watching.
Future<List<CalendarDayBucket>> loadAiringCalendar({
  int pastDays = calendarPastDays,
  int futureDays = calendarFutureDays,
  int maxShows = 30,
}) async {
  final now = dateOnly(DateTime.now());
  final from = now.subtract(Duration(days: pastDays));
  final to = now.add(Duration(days: futureDays));

  final tracked = <String, Media>{};
  for (final s in MyList.items.value) {
    final m = s.media;
    if (m.isTv && m.tmdbKnown && !m.anime && !m.isAddon) tracked[m.key] = m;
  }
  for (final w in WatchProgress.entries.value) {
    final m = w.media;
    if (m.isTv && m.tmdbKnown && !m.anime && !m.isAddon) tracked.putIfAbsent(m.key, () => m);
  }
  final shows = tracked.values.take(maxShows).toList();
  if (shows.isEmpty) return const [];

  final collected = <CalendarEpisodeItem>[];
  // Fetch in small parallel waves to keep TMDB happy.
  const wave = 5;
  for (var i = 0; i < shows.length; i += wave) {
    final chunk = shows.skip(i).take(wave);
    final results = await Future.wait(chunk.map((show) async {
      final out = <CalendarEpisodeItem>[];
      try {
        final d = await Tmdb.get('/tv/${show.id}');
        final seasons = (d['seasons'] as List?)?.whereType<Map>().toList() ?? const [];
        final real = seasons.where((s) => ((s['season_number'] as num?)?.toInt() ?? 0) > 0).toList();
        if (real.isEmpty) return out;
        // Latest 2 seasons cover ongoing + upcoming episodes.
        final check = real.length > 2 ? real.sublist(real.length - 2) : real;
        for (final s in check) {
          final sn = (s['season_number'] as num?)?.toInt() ?? 0;
          if (sn <= 0) continue;
          final sj = await Tmdb.get('/tv/${show.id}/season/$sn');
          final eps = (sj['episodes'] as List?)?.whereType<Map>() ?? const [];
          for (final ep in eps) {
            final air = DateTime.tryParse('${ep['air_date'] ?? ''}');
            if (air == null) continue;
            final day = dateOnly(air);
            if (day.isBefore(from) || day.isAfter(to)) continue;
            final numEp = (ep['episode_number'] as num?)?.toInt();
            if (numEp == null) continue;
            out.add(CalendarEpisodeItem(
              show: show,
              season: sn,
              episode: numEp,
              title: '${ep['name'] ?? 'Episode $numEp'}'.trim(),
              airDate: air,
              stillPath: ep['still_path'] as String?,
            ));
          }
        }
      } catch (_) {}
      return out;
    }));
    for (final r in results) {
      collected.addAll(r);
    }
  }
  return buildCalendarDays(collected, from: from, to: to);
}
