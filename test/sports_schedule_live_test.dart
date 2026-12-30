// Live TV's fixtures, ported from the SportsAPI's Go sources (lib/data/live_tv/sports_schedule.dart).
// Parsing is tested with saved answers; with VYSE_LIVE_SPORTS=1 the real services are asked:
//   $env:VYSE_LIVE_SPORTS=1; flutter test test/sports_schedule_live_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/live_tv/sports_schedule.dart';

League league(String path) => leagues.firstWhere((l) => l.path == path);

void main() {
  final live = Platform.environment['VYSE_LIVE_SPORTS'] == '1';

  test('a 365Scores game: teams, crests, score and state', () {
    final m = SportsSchedule.parseGame(league('soccer/eng.1'), {
      'id': 4741941, 'competitionId': 7, 'sportId': 1, 'startTime': '2026-12-26T12:30:00+00:00',
      'statusGroup': 3, 'statusText': '2nd Half', 'gameTimeDisplay': '', 'gameTime': 67.0,
      'homeCompetitor': {'id': 106, 'name': 'Aston Villa', 'symbolicName': 'AVL', 'score': 2.0, 'imageVersion': 3},
      'awayCompetitor': {'id': 120, 'name': 'Leeds United', 'symbolicName': 'LEE', 'score': 1.0},
    }, null)!;
    expect(m.state, MatchState.live);
    expect(m.status, "67'");
    expect((m.home!.name, m.home!.short, m.home!.score, m.away!.score), ('Aston Villa', 'AVL', '2', '1'));
    expect(m.home!.logo, contains('/Competitors/106'));
    expect(m.start.toUtc(), DateTime.utc(2026, 12, 26, 12, 30));
  });

  test('scheduled games have no score; postponed ones say so', () {
    final g = {
      'id': 1, 'competitionId': 103, 'startTime': '2026-12-25T17:00:00+00:00', 'statusGroup': 2, 'statusText': 'Scheduled',
      'homeCompetitor': {'id': 1, 'name': 'Knicks', 'score': -1.0}, 'awayCompetitor': {'id': 2, 'name': 'Cavaliers', 'score': -1.0},
    };
    final m = SportsSchedule.parseGame(league('basketball/nba'), g, null)!;
    expect((m.state, m.status, m.home!.score), (MatchState.upcoming, '', null));
    final p = SportsSchedule.parseGame(league('basketball/nba'), {...g, 'statusText': 'Postponed'}, null)!;
    expect(p.status, 'Postponed');
  });

  test('an F1 weekend: each session, finished, live or to come', () {
    final race = {
      'season': '2026', 'round': '24', 'raceName': 'Abu Dhabi Grand Prix', 'date': '2026-12-06', 'time': '13:00:00Z',
      'Circuit': {'circuitName': 'Yas Marina Circuit'},
      'FirstPractice': {'date': '2026-12-04', 'time': '09:30:00Z'},
      'Qualifying': {'date': '2026-12-05', 'time': '14:00:00Z'},
    };
    final s = SportsSchedule.f1Sessions(league('racing/f1'), race, DateTime.utc(2026, 12, 6, 13, 30));
    expect([for (final m in s) m.name], ['Abu Dhabi Grand Prix - Practice 1', 'Abu Dhabi Grand Prix - Qualifying', 'Abu Dhabi Grand Prix - Race']);
    expect([for (final m in s) m.state], [MatchState.finished, MatchState.finished, MatchState.live]);
    expect(s.last.venue, 'Yas Marina Circuit');
  });

  test('live: Boxing Day 2026 has Premier League, NBA and NFL games, with crests (the NHL breaks 24 to 26 Dec)', () async {
    final day = await SportsSchedule.day(DateTime(2026, 12, 26), refresh: true);
    final by = <String, int>{};
    for (final m in day) {
      by[m.league.name] = (by[m.league.name] ?? 0) + 1;
    }
    // ignore: avoid_print
    print('${day.length} games: $by');
    for (final name in ['Premier League', 'NBA', 'NFL']) {
      expect(by[name] ?? 0, greaterThan(0), reason: name);
    }
    expect(day.where((m) => m.home?.logo == null), isEmpty);
    final tv = await SportsSchedule.tvFor(day.firstWhere((m) => m.league.name == 'Premier League'));
    // ignore: avoid_print
    print('Premier League TV: $tv');
  }, skip: !live, timeout: const Timeout(Duration(minutes: 2)));

  test('live: the 2026 F1 calendar reads (Abu Dhabi, 6 Dec)', () async {
    final day = await SportsSchedule.day(DateTime(2026, 12, 6), refresh: true);
    final f1 = day.where((m) => m.league.path == 'racing/f1').toList();
    // ignore: avoid_print
    print([for (final m in f1) '${m.name} ${m.state.name}']);
    expect(f1, isNotEmpty);
  }, skip: !live, timeout: const Timeout(Duration(minutes: 2)));
}
