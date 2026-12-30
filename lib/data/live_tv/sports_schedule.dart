import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../core/lang.dart';
import '../../services/iptv/hardcoded_channels.dart';
import 'channel_catalog.dart';

/// Fixtures and scores, asked of the services themselves on this device (ported from the
/// SportsAPI's Go sources): 365Scores for every league with teams, Jolpica's calendar for
/// Formula 1. (ESPN's scoreboard answers 403 to apps since December 2026.) A match's TV
/// networks come from 365Scores when it is opened ([SportsSchedule.tvFor]); each league also
/// carries its main international rights holders, as Live TV channel ids.

enum SportKind {
  football('Football', Icons.sports_soccer_rounded),
  basketball('Basketball', Icons.sports_basketball_rounded),
  americanFootball('NFL', Icons.sports_football_rounded),
  hockey('Hockey', Icons.sports_hockey_rounded),
  mma('MMA', Icons.sports_mma_rounded),
  motorsport('Motorsport', Icons.sports_motorsports_rounded);

  const SportKind(this._label, this.icon);
  final String _label;
  String get label => tr(_label);
  final IconData icon;
}

class League {
  const League(this.path, this.name, this.sport, this.channels, {this.eventMode = false, this.s365});

  /// The league's key, ESPN's path, e.g. soccer/esp.1
  final String path;

  /// Its competition id on 365Scores (null: none there).
  final int? s365;
  final String name;
  final SportKind sport;

  /// International broadcasters, as Live TV channel ids.
  final List<String> channels;

  /// Races and fight cards: one event, not two teams.
  final bool eventMode;
}

const leagues = [
  League('soccer/uefa.champions', 'Champions League', SportKind.football, ['bein_sports', 'tnt_sports', 'cbs_sports', 'canal_plus_sport'], s365: 572),
  League('soccer/eng.1', 'Premier League', SportKind.football, ['sky_sports', 'tnt_sports', 'bein_sports', 'nbc_sports'], s365: 7),
  League('soccer/esp.1', 'LaLiga', SportKind.football, ['bein_sports', 'movistar_laliga', 'la_liga', 'espn_deportes'], s365: 11),
  League('soccer/ita.1', 'Serie A', SportKind.football, ['sky_sport_italia', 'dazn', 'serie_a'], s365: 17),
  League('soccer/ger.1', 'Bundesliga', SportKind.football, ['sky_sport_de', 'dazn', 'bundesliga'], s365: 25),
  League('soccer/fra.1', 'Ligue 1', SportKind.football, ['bein_sports', 'ligue_1', 'canal_plus_sport'], s365: 35),
  League('soccer/uefa.europa', 'Europa League', SportKind.football, ['bein_sports', 'tnt_sports'], s365: 573),
  League('soccer/ksa.1', 'Saudi Pro League', SportKind.football, ['ssc_sports', 'tnt_sports'], s365: 649),
  League('soccer/usa.1', 'MLS', SportKind.football, ['mls'], s365: 104),
  League('basketball/nba', 'NBA', SportKind.basketball, ['nba', 'nba_league_pass', 'espn'], s365: 103),
  League('football/nfl', 'NFL', SportKind.americanFootball, ['nfl', 'nfl_redzone', 'dazn'], s365: 352),
  League('football/college-football', 'College Football', SportKind.americanFootball, ['espn', 'sec_network', 'big_ten_network'], s365: 382),
  League('hockey/nhl', 'NHL', SportKind.hockey, ['nhl', 'espn', 'tnt_sports'], s365: 366),
  League('mma/ufc', 'UFC', SportKind.mma, ['ufc', 'tnt_sports'], eventMode: true),
  League('racing/f1', 'Formula 1', SportKind.motorsport, ['f1', 'sky_sports'], eventMode: true),
];

class Team {
  const Team({required this.name, required this.short, this.logo, this.score});
  final String name;
  final String short;
  final String? logo;
  final String? score;
}

enum MatchState { upcoming, live, finished }

class Match {
  const Match({
    required this.id,
    required this.league,
    required this.leagueLogo,
    required this.name,
    required this.start,
    required this.state,
    required this.status,
    required this.home,
    required this.away,
    required this.broadcasts,
    this.venue,
  });

  final String id;
  final League league;
  final String? leagueLogo;
  final String name;
  final DateTime start;
  final MatchState state;

  /// "67'", "Half Time", "FT", "Q3 4:12"…
  final String status;
  final Team? home;
  final Team? away;

  /// Broadcaster names as ESPN lists them.
  final List<String> broadcasts;
  final String? venue;

  bool get hasTeams => home != null && away != null;

  /// Every place to watch: ESPN's listings first, then the league's international channels.
  List<HardcodedChannel> get channels {
    final seen = <String>{};
    return [
      for (final b in broadcasts) resolveBroadcast(b),
      for (final id in league.channels) ?channelById(id),
    ].where((c) => seen.add(c.id)).toList();
  }
}

class SportsSchedule {
  static final _cache = <String, (DateTime, Future<List<Match>>)>{};

  /// A test's own fixtures.
  @visibleForTesting
  static Future<List<Match>> Function(DateTime day)? debugDay;

  /// Every league's fixtures on [day] (local), soonest first. Cached for two minutes.
  static Future<List<Match>> day(DateTime day, {bool refresh = false}) {
    if (debugDay case final made?) return made(day);
    final key = _ymd(day);
    final hit = _cache[key];
    if (!refresh && hit != null && DateTime.now().difference(hit.$1) < const Duration(minutes: 2)) return hit.$2;
    final f = _load(day);
    _cache[key] = (DateTime.now(), f);
    f.catchError((Object _) {
      _cache.remove(key);
      return <Match>[];
    });
    return f;
  }

  static String _ymd(DateTime d) => '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';

  static Future<List<Match>> _load(DateTime day) async {
    // the services' days are UTC: ask for the day either side and keep what falls on the local day
    final from = day.subtract(const Duration(days: 1)), to = day.add(const Duration(days: 1));
    final results = await Future.wait([_s365(from, to), _f1(from, to)]);
    final start = DateTime(day.year, day.month, day.day), end = start.add(const Duration(days: 1));
    final seen = <String>{};
    final all = [
      for (final r in results)
        for (final m in r)
          if (seen.add(m.id) && (m.league.path == 'mma/ufc' ? _overlaps(m, start, end) : !m.start.isBefore(start) && m.start.isBefore(end))) m,
    ]..sort((a, b) => a.start.compareTo(b.start));
    return all;
  }

  /// A race weekend or fight card counts on any day it's within a few days of.
  static bool _overlaps(Match m, DateTime start, DateTime end) =>
      m.start.isBefore(end) && m.start.add(const Duration(days: 3)).isAfter(start);

  // ── 365Scores (s365.go) ──

  static const _s365Web = 'https://webws.365scores.com/web';
  static const _agent = {'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'};

  static String _dmy(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  /// [u]'s JSON; [browser]: sent as a browser would (365Scores). Jolpica refuses that (403).
  static Future<Map<String, dynamic>?> _json(Uri u, {bool browser = true}) async {
    final res = await http.get(u, headers: browser ? _agent : const {'Accept': 'application/json'}).timeout(const Duration(seconds: 20));
    return res.statusCode == 200 ? jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic> : null;
  }

  /// Every league's games from [from] to [to] (UTC days), in one request.
  static Future<List<Match>> _s365(DateTime from, DateTime to) async {
    final byId = {for (final l in leagues) if (l.s365 != null) l.s365!: l};
    try {
      final body = await _json(Uri.parse('$_s365Web/games/allscores/').replace(queryParameters: {
        'appTypeId': '5',
        'langId': '1',
        'timezoneName': 'UTC',
        'userCountryId': '1',
        'startDate': _dmy(from),
        'endDate': _dmy(to),
        'showOdds': 'false',
        'competitions': byId.keys.join(','),
      }));
      if (body == null) return const [];
      final logos = {
        for (final c in (body['competitions'] as List? ?? const []))
          if (c is Map && c['id'] is int) c['id'] as int: _logo('Competitions', c['id'] as int, c['imageVersion']),
      };
      return [
        for (final g in (body['games'] as List? ?? const []))
          if (g is Map<String, dynamic>)
            if (byId[g['competitionId']] case final l?) ?parseGame(l, g, logos[g['competitionId']]),
      ];
    } catch (_) {
      return const [];
    }
  }

  static String _logo(String kind, int id, Object? version) =>
      'https://imagecache.365scores.com/image/upload/f_png,w_160,h_160,c_limit,q_auto:eco,d_$kind:default1.png/v${version is int && version > 0 ? version : 1}/$kind/$id';

  static const _stateWords = [('postponed', 'Postponed'), ('cancel', 'Cancelled'), ('abandon', 'Abandoned'), ('suspend', 'Suspended'), ('interrupt', 'Suspended')];

  /// One of 365Scores' games as a [Match] of [l] (status groups: 3 live, 4 over).
  @visibleForTesting
  static Match? parseGame(League l, Map<String, dynamic> g, String? leagueLogo) {
    try {
      final group = g['statusGroup'] as int? ?? 0;
      final text = '${g['statusText'] ?? ''}';
      final lower = text.toLowerCase();
      final word = _stateWords.where((w) => lower.contains(w.$1)).firstOrNull;
      final state = word != null ? (group == 4 ? MatchState.finished : MatchState.upcoming) : switch (group) { 3 => MatchState.live, 4 => MatchState.finished, _ => MatchState.upcoming };
      var clock = '${g['gameTimeDisplay'] ?? ''}';
      final minutes = (g['gameTime'] as num?) ?? -1;
      if (clock.isEmpty && minutes > 0) clock = "${minutes.toInt()}'";
      final status = word?.$2 ??
          switch (state) {
            MatchState.live => clock.isNotEmpty ? clock : (text.isEmpty ? 'Live' : text),
            MatchState.finished => text.isEmpty || text == 'Ended' || text == 'Final' ? 'FT' : text,
            MatchState.upcoming => '',
          };
      Team? team(Object? c) {
        if (c is! Map) return null;
        final score = c['score'];
        return Team(
          name: '${c['shortName'] ?? c['name'] ?? ''}',
          short: '${c['symbolicName'] ?? c['shortName'] ?? c['name'] ?? ''}',
          logo: c['id'] is int ? _logo('Competitors', c['id'] as int, c['imageVersion']) : null,
          score: (group == 3 || group == 4) && score is num && score >= 0 ? (score == score.roundToDouble() ? '${score.toInt()}' : '$score') : null,
        );
      }

      final home = team(g['homeCompetitor']), away = team(g['awayCompetitor']);
      if (home == null || away == null) return null;
      return Match(
        id: 's365:${g['id']}',
        league: l,
        leagueLogo: leagueLogo,
        name: '${home.name} vs ${away.name}',
        start: DateTime.parse('${g['startTime']}').toLocal(),
        state: state,
        status: status,
        home: home,
        away: away,
        broadcasts: const [],
      );
    } catch (_) {
      return null;
    }
  }

  /// The TV networks 365Scores lists for [m] in the USA, the UK and this device's country (its
  /// answer differs by market). Empty for a match that isn't 365Scores'. Cached per match.
  static Future<List<String>> tvFor(Match m) {
    if (!m.id.startsWith('s365:')) return Future.value(const []);
    return _tv[m.id] ??= _tvNow(m.id.substring(5)).catchError((Object _) {
      _tv.remove(m.id);
      return <String>[];
    });
  }

  static final _tv = <String, Future<List<String>>>{};
  static Future<Map<String, int>>? _countries;

  static Future<List<String>> _tvNow(String game) async {
    final ids = await (_countries ??= _countryIds());
    final here = Platform.localeName.split(RegExp('[_.-]')).skip(1).firstOrNull?.toUpperCase();
    final markets = {'US', 'GB', ?here};
    final answers = await Future.wait([
      for (final cc in markets)
        if (ids[cc] case final id?)
          _json(Uri.parse('$_s365Web/game/?appTypeId=5&langId=1&timezoneName=UTC&userCountryId=$id&gameId=$game')).catchError((Object _) => null),
    ]);
    return {
      for (final a in answers)
        for (final n in ((a?['game'] as Map?)?['tvNetworks'] as List? ?? const []))
          if (n is Map && '${n['name'] ?? ''}'.trim().isNotEmpty) '${n['name']}'.trim(),
    }.toList();
  }

  /// 365Scores' country ids by ISO code, for the few markets asked.
  static Future<Map<String, int>> _countryIds() async {
    const names = {'US': 'USA', 'GB': 'England'};
    final body = await _json(Uri.parse('$_s365Web/countries/?appTypeId=5&langId=1'));
    final out = <String, int>{};
    final here = Platform.localeName.split(RegExp('[_.-]')).skip(1).firstOrNull?.toUpperCase();
    final hereName = here == null ? null : _isoNames[here];
    for (final c in (body?['countries'] as List? ?? const [])) {
      if (c is! Map || c['id'] is! int) continue;
      final name = '${c['name']}';
      for (final MapEntry(:key, :value) in names.entries) {
        if (name == value) out[key] = c['id'] as int;
      }
      if (here != null && name == hereName) out[here] = c['id'] as int;
    }
    return out;
  }

  // ── Formula 1: Jolpica's calendar (f1.go) ──

  static const _f1Sessions = [
    ('FirstPractice', 'Practice 1', Duration(hours: 1)),
    ('SecondPractice', 'Practice 2', Duration(hours: 1)),
    ('ThirdPractice', 'Practice 3', Duration(hours: 1)),
    ('SprintQualifying', 'Sprint Qualifying', Duration(minutes: 45)),
    ('SprintShootout', 'Sprint Shootout', Duration(minutes: 45)),
    ('Sprint', 'Sprint', Duration(hours: 1)),
    ('Qualifying', 'Qualifying', Duration(hours: 1)),
    ('', 'Race', Duration(hours: 2)),
  ];
  static final _f1Years = <int, (DateTime, Future<List<Map<String, dynamic>>>)>{};

  static Future<List<Match>> _f1(DateTime from, DateTime to) async {
    final l = leagues.where((l) => l.path == 'racing/f1').firstOrNull;
    if (l == null) return const [];
    final out = <Match>[];
    for (final year in {from.toUtc().year, to.toUtc().year}) {
      final hit = _f1Years[year];
      final races = hit != null && DateTime.now().difference(hit.$1) < const Duration(hours: 6)
          ? hit.$2
          : (_f1Years[year] = (DateTime.now(), _f1Races(year))).$2;
      try {
        for (final r in await races) {
          out.addAll(f1Sessions(l, r, DateTime.now()));
        }
      } catch (_) {
        _f1Years.remove(year);
      }
    }
    return out;
  }

  static Future<List<Map<String, dynamic>>> _f1Races(int year) async {
    final body = await _json(Uri.parse('https://api.jolpi.ca/ergast/f1/$year/races.json?limit=100'), browser: false);
    final races = ((body?['MRData'] as Map?)?['RaceTable'] as Map?)?['Races'] as List?;
    if (races == null) throw StateError('no calendar');
    return [for (final r in races) if (r is Map<String, dynamic>) r];
  }

  /// A race weekend's sessions, each a [Match] of [l], as of [now].
  @visibleForTesting
  static List<Match> f1Sessions(League l, Map<String, dynamic> race, DateTime now) {
    final out = <Match>[];
    for (final (key, label, length) in _f1Sessions) {
      final s = key.isEmpty ? race : race[key];
      if (s is! Map || '${s['date'] ?? ''}'.isEmpty) continue;
      final tbd = '${s['time'] ?? ''}'.isEmpty;
      final start = DateTime.tryParse('${s['date']}T${tbd ? '00:00:00Z' : s['time']}');
      if (start == null) continue;
      final over = tbd ? start.add(const Duration(days: 1)).isBefore(now) : !now.isBefore(start.add(length));
      final live = !tbd && !over && !now.isBefore(start);
      final circuit = race['Circuit'] as Map?;
      out.add(Match(
        id: 'f1:${race['season']}:${race['round']}:${key.isEmpty ? 'Race' : key}',
        league: l,
        leagueLogo: null,
        name: '${race['raceName']} - $label',
        start: start.toLocal(),
        state: over ? MatchState.finished : (live ? MatchState.live : MatchState.upcoming),
        status: over ? 'Finished' : (live ? 'In progress' : ''),
        home: null,
        away: null,
        broadcasts: const [],
        venue: circuit?['circuitName'] as String?,
      ));
    }
    return out;
  }
}

/// A device's region code as 365Scores names the country (the markets people ask about most).
const _isoNames = {
  'GB': 'England', 'US': 'USA', 'CA': 'Canada', 'AU': 'Australia', 'IE': 'Ireland', 'FR': 'France', 'DE': 'Germany', 'ES': 'Spain',
  'IT': 'Italy', 'PT': 'Portugal', 'NL': 'Netherlands', 'BE': 'Belgium', 'TR': 'Turkey', 'QA': 'Qatar', 'SA': 'Saudi Arabia',
  'AE': 'United Arab Emirates', 'EG': 'Egypt', 'MA': 'Morocco', 'IQ': 'Iraq', 'JO': 'Jordan', 'KW': 'Kuwait', 'SE': 'Sweden',
  'NO': 'Norway', 'DK': 'Denmark', 'FI': 'Finland', 'PL': 'Poland', 'GR': 'Greece', 'RO': 'Romania', 'RS': 'Serbia', 'HR': 'Croatia',
  'BR': 'Brazil', 'AR': 'Argentina', 'MX': 'Mexico', 'IN': 'India', 'ZA': 'South Africa', 'NG': 'Nigeria', 'MY': 'Malaysia',
  'ID': 'Indonesia', 'IR': 'Iran', 'PK': 'Pakistan', 'BD': 'Bangladesh', 'PH': 'Philippines', 'NZ': 'New Zealand', 'AT': 'Austria',
  'CH': 'Switzerland',
};

// ───────── broadcaster name → Live TV channel ─────────

/// ESPN's short names that don't read like the channel they are.
const _aliases = {
  'nbcsn': 'nbc_sports', 'peacock': 'nbc_sports', 'nbc': 'nbc_sports', 'usa net': 'nbc_sports',
  'nhl net': 'nhl', 'nhl network': 'nhl', 'nfl net': 'nfl', 'nfl network': 'nfl', 'nba tv': 'nba',
  'espn+': 'espn_plus', 'espn plus': 'espn_plus', 'espn deportes': 'espn_deportes', 'espn2': 'espn2', 'espnu': 'espnu',
  'abc': 'espn', 'espn': 'espn', 'cbs': 'cbs_sports', 'cbssn': 'cbs_sports', 'paramount+': 'cbs_sports',
  'fox': 'fox_sports', 'fs1': 'fox_sports', 'fs2': 'fox_sports', 'fox deportes': 'fox_deportes',
  'tnt': 'tnt_sports', 'trutv': 'tnt_sports', 'tele': 'telemundo', 'telemundo': 'telemundo', 'univision': 'univision',
  'tudn': 'tudn', 'apple tv': 'mls', 'mls season pass': 'mls', 'nba league pass': 'nba_league_pass', 'dazn': 'dazn',
  'f1 tv': 'f1', 'ufc fight pass': 'ufc', 'sec network': 'sec_network', 'acc network': 'acc_network', 'btn': 'big_ten_network',
};

String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9+ ]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

HardcodedChannel? channelById(String id) {
  for (final c in liveChannels) {
    if (c.id == id) return c;
  }
  return null;
}

/// The Live TV channel for a broadcaster name. Unknown broadcasters become a one-off channel
/// that searches portals for that exact name, so tapping still finds a stream.
HardcodedChannel resolveBroadcast(String name) {
  final n = _norm(name);
  final alias = _aliases[n];
  if (alias != null) {
    final c = channelById(alias);
    if (c != null) return c;
  }
  HardcodedChannel? best;
  var bestLen = 0;
  for (final c in liveChannels) {
    if (_norm(c.name) == n || c.keywords.any((k) => _norm(k) == n)) return c;
    for (final k in c.keywords) {
      final nk = _norm(k);
      if (nk.length >= 4 && nk.length > bestLen && (n.contains(nk) || nk.contains(n))) {
        best = c;
        bestLen = nk.length;
      }
    }
  }
  return best ??
      HardcodedChannel(
        id: 'bc_$n',
        name: name,
        short: name.length <= 4 ? name : name.substring(0, 3).toUpperCase(),
        category: 'Broadcast',
        keywords: [n],
        gradient: const [Color(0xFF171A2E), Color(0xFF151515)],
      );
}
