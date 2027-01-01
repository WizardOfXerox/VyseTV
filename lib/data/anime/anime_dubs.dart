import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../app_settings.dart';
import '../catalog/tmdb.dart' show Media;
import '../net.dart';
import 'anime_links.dart';

/// An episode's English dub: which episode, and when it is (or was) out.
typedef DubEpisode = ({int episode, DateTime at});

/// An English dub that isn't out yet: the day it is due, or null when nobody has said.
@immutable
class DubWait {
  const DubWait(this.due);
  final DateTime? due;
}

/// Which anime are dubbed in English, and how far each dub has come.
@immutable
class DubData {
  const DubData({this.mal = const {}, this.malNew = const {}, this.anilist = const {}, this.out = const {}, this.coming = const {}, this.recent = const []});

  /// Dubbed titles by their MyAnimeList id, and the same titles by their AniList one.
  final Set<int> mal;
  final Set<int> anilist;

  /// The MyAnimeList ids of titles with a dubbed episode lately: a new dub has those some days
  /// before it is on the list of titles. Kept apart, so a title taken off the list is gone.
  final Set<int> malNew;

  /// Every dubbed title known, by MyAnimeList id.
  Set<int> get allMal => {...mal, ...malNew};

  /// By AniList id: the furthest episode dubbed so far.
  final Map<int, DubEpisode> out;

  /// By AniList id: the dubbed episodes with a date, in order.
  final Map<int, List<DubEpisode>> coming;

  /// The dubbed episodes of the last year (AniList id with each), for the calendar.
  final List<({int id, DubEpisode episode})> recent;

  bool get isEmpty => mal.isEmpty && out.isEmpty;

  /// Whether some of it can be heard in English already.
  bool has(int id, {int? idMal}) => out.containsKey(id) || anilist.contains(id) || (idMal != null && (mal.contains(idMal) || malNew.contains(idMal)));

  /// Whether episode [n] of it can.
  bool hasEpisode(int id, int n, DateTime now, {int? idMal}) => has(id, idMal: idMal) && waitFor(id, n, now) == null;

  /// The wait for episode [n]'s dub. Null when it is out, and also when nothing says it isn't: a
  /// title the dates don't cover (never dubbed, or dubbed all at once long ago) is never held back.
  DubWait? waitFor(int id, int n, DateTime now) {
    final last = out[id], dated = coming[id] ?? const <DubEpisode>[];
    for (final e in dated) {
      if (e.episode == n) return e.at.isAfter(now) ? DubWait(e.at == undated ? null : e.at) : null;
    }
    if (last != null && n <= last.episode) return null;
    // (a schedule whose every date is long past is a copy nobody has renewed: it holds nothing back)
    if (dated.isNotEmpty && now.difference(dated.last.at) < _stillGoing) return n < dated.first.episode ? null : const DubWait(null);
    // no dates ahead: a dub that moved lately is between dates, an old one may never go on
    return last != null && now.difference(last.at) < _stillGoing ? const DubWait(null) : null;
  }

  /// The date of an episode put off with no new one.
  static final undated = DateTime(9999);

  static const _stillGoing = Duration(days: 28);

  /// How far back [recent] goes.
  static const _recentDays = Duration(days: 400);

  // ── from the lists ──

  /// MyDubList's titles, and its table of which AniList id each one is (a line a title).
  static ({Set<int> mal, Set<int> anilist}) parseList(String list, String mappings) {
    final mal = {for (final id in ((json.decode(list) as Map)['dubbed'] as List).whereType<num>()) id.toInt()};
    if (mal.isEmpty) throw const FormatException('no dubbed titles');
    final anilist = <int>{};
    for (final line in const LineSplitter().convert(mappings)) {
      if (line.trim().isEmpty) continue;
      try {
        final j = json.decode(line) as Map;
        if (mal.contains(j['mal_id']) && j['anilist_id'] is int) anilist.add(j['anilist_id'] as int);
      } catch (_) {
        // (one bad line isn't the end of the table)
      }
    }
    return (mal: mal, anilist: anilist);
  }

  /// AniSchedule's dubbed episodes so far ([feed]) and the ones with a date ([schedule]).
  static ({Set<int> mal, Map<int, DubEpisode> out, Map<int, List<DubEpisode>> coming, List<({int id, DubEpisode episode})> recent}) parseDates(
    String feed,
    String schedule,
    DateTime now,
  ) {
    final out = <int, DubEpisode>{}, coming = <int, List<DubEpisode>>{};
    final mal = <int>{}; // (a new dub is here some days before it is on MyDubList)
    final recent = <({int id, DubEpisode episode})>[];
    for (final x in (json.decode(feed) as List).whereType<Map>()) {
      final id = x['id'], e = x['episode'];
      if (id is! int || e is! Map || e['aired'] is! int) continue;
      final at = DateTime.tryParse('${e['airedAt']}')?.toLocal();
      if (at == null || at.isAfter(now)) continue;
      final DubEpisode one = (episode: e['aired'] as int, at: at);
      if ((out[id]?.episode ?? 0) < one.episode) out[id] = one;
      if (x['idMal'] case final int m) mal.add(m);
      if (now.difference(at) < _recentDays) recent.add((id: id, episode: one));
    }
    for (final x in (json.decode(schedule) as List).whereType<Map>()) {
      final id = x['id'], nodes = (x['airingSchedule'] as Map?)?['nodes'];
      if (id is! int || nodes is! List) continue;
      final list = <DubEpisode>[
        for (final n in nodes.whereType<Map>())
          if (n['episode'] is int)
            if (n['airingAt'] case final int at)
              (episode: n['episode'] as int, at: DateTime.fromMillisecondsSinceEpoch(at * 1000))
            else if (n['delayedIndefinitely'] == true)
              (episode: n['episode'] as int, at: undated),
      ]..sort((a, b) => a.episode.compareTo(b.episode));
      if (list.isNotEmpty) coming[id] = list;
    }
    if (out.isEmpty) throw const FormatException('no dubbed episodes');
    return (mal: mal, out: out, coming: coming, recent: recent);
  }

  // ── the device's copy ──

  static List<int> _pack(DubEpisode e) => [e.episode, e.at.millisecondsSinceEpoch];
  static DubEpisode _unpack(Object? v) => (episode: (v as List)[0] as int, at: DateTime.fromMillisecondsSinceEpoch(v[1] as int));

  Map<String, dynamic> toJson() => {
    'mal': mal.toList(),
    'malNew': malNew.toList(),
    'anilist': anilist.toList(),
    'out': {for (final MapEntry(:key, :value) in out.entries) '$key': _pack(value)},
    'coming': {for (final MapEntry(:key, :value) in coming.entries) '$key': [for (final e in value) _pack(e)]},
    'year': [for (final r in recent) [r.id, ..._pack(r.episode)]],
  };

  static DubData fromJson(Map j) => DubData(
    mal: {...(j['mal'] as List).cast<int>()},
    malNew: {...(j['malNew'] as List).cast<int>()},
    anilist: {...(j['anilist'] as List).cast<int>()},
    out: {for (final MapEntry(:key, :value) in (j['out'] as Map).entries) int.parse('$key'): _unpack(value)},
    coming: {for (final MapEntry(:key, :value) in (j['coming'] as Map).entries) int.parse('$key'): [for (final e in value as List) _unpack(e)]},
    recent: [for (final r in (j['year'] as List).cast<List>()) (id: r[0] as int, episode: _unpack(r.sublist(1)))],
  );
}

/// The English dubs there are, from two public lists that need no key: MyDubList
/// (https://mydublist.com, CC BY 4.0) for which titles have one, and AniSchedule
/// (https://github.com/RockinChaos/AniSchedule, from AnimeSchedule.net) for the day each dubbed
/// episode comes out. AniList itself knows neither.
///
/// Read when something first asks, kept on the device, and read again after [_listLife] and
/// [_datesLife]. With no connection the device's copy goes on being used; with none at all nothing
/// is known, and everything behaves as it did without dubs.
abstract final class AnimeDubs {
  static const _dubList = 'https://raw.githubusercontent.com/Joelis57/MyDubList/main/dubs';
  static const _schedule = 'https://raw.githubusercontent.com/RockinChaos/AniSchedule/master/raw';

  static const _listLife = Duration(days: 2);
  static const _datesLife = Duration(hours: 3);
  static const _retry = Duration(minutes: 10);

  /// What is known now. Badges and rows follow it; empty until the first answer.
  static final data = ValueNotifier<DubData>(const DubData());

  static DateTime? _listAt, _datesAt, _failedAt;
  static Future<DubData>? _loading;
  static bool _read = false;

  /// Where a test keeps the device's copy (the app: its support folder).
  @visibleForTesting
  static Directory? debugDir;

  /// A test's own answer to an address.
  @visibleForTesting
  static Future<String> Function(String url)? debugGet;

  @visibleForTesting
  static void debugReset([DubData known = const DubData()]) {
    data.value = known;
    _listAt = _datesAt = known.isEmpty ? null : DateTime.now();
    _failedAt = null;
    _loading = null;
    _read = !known.isEmpty;
  }

  /// Whether anime are to be heard in English (the Sub / Dub switch): only then is an episode
  /// worth holding back for its dub. The dates are for English ones only.
  static bool get wanted => AppSettings.animeAudio.value == 'English';

  /// The wait for the dub of episode [n] of the anime with AniList id [id], when dubs are [wanted].
  static DubWait? waitFor(int id, int n) => wanted ? data.value.waitFor(id, n, DateTime.now()) : null;

  /// The same for an episode of any title: an anime from AniList, or TMDB's copy of one.
  static DubWait? waitForMedia(Media m, {int? season, int? episode}) {
    final at = wanted ? AnimeLinks.of(m, season: season, episode: episode) : null;
    return at == null || episode == null ? null : waitFor(at.id, at.episode);
  }

  static bool _fresh(DateTime? at, Duration life) => at != null && DateTime.now().difference(at) < life;

  /// What is known, asked for again where it has gone old. Never throws.
  static Future<DubData> load() {
    if (_fresh(_listAt, _listLife) && _fresh(_datesAt, _datesLife)) return Future.value(data.value);
    if (_fresh(_failedAt, _retry)) return Future.value(data.value);
    return _loading ??= _load().whenComplete(() => _loading = null);
  }

  static Future<File> _file() async {
    final dir = debugDir ?? await getApplicationSupportDirectory();
    return File('${dir.path}${Platform.pathSeparator}anime_dubs.json');
  }

  static Future<String> _get(String url) async {
    if (debugGet case final get?) return get(url);
    final r = await netClient.get(Uri.parse(url)).timeout(const Duration(seconds: 25));
    if (r.statusCode != 200) throw HttpException('HTTP ${r.statusCode}', uri: Uri.parse(url));
    return utf8.decode(r.bodyBytes);
  }

  static Future<DubData> _load() async {
    if (!_read) {
      _read = true;
      try {
        final f = await _file();
        if (f.existsSync()) {
          final j = json.decode(await f.readAsString()) as Map;
          data.value = DubData.fromJson(j);
          _listAt = DateTime.fromMillisecondsSinceEpoch(j['listAt'] as int);
          _datesAt = DateTime.fromMillisecondsSinceEpoch(j['datesAt'] as int);
        }
      } catch (_) {
        // no copy, or one that can't be read: asked for anew
      }
    }
    var changed = false;
    // (each by itself: one of the two being down doesn't cost the other)
    if (!_fresh(_datesAt, _datesLife)) {
      try {
        final (feed, schedule) = await (_get('$_schedule/dub-episode-feed.json'), _get('$_schedule/v2/dub-schedule.json')).wait;
        final d = await compute(_dates, (feed, schedule, DateTime.now()));
        data.value = DubData(mal: data.value.mal, malNew: d.mal, anilist: data.value.anilist, out: d.out, coming: d.coming, recent: d.recent);
        _datesAt = DateTime.now();
        changed = true;
      } catch (_) {
        _failedAt = DateTime.now();
      }
    }
    if (!_fresh(_listAt, _listLife)) {
      try {
        final (list, ids) = await (_get('$_dubList/confidence/normal/dubbed_english.json'), _get('$_dubList/mappings/mappings_anilist.jsonl')).wait;
        final l = await compute(_titles, (list, ids));
        final d = data.value;
        data.value = DubData(mal: l.mal, malNew: d.malNew, anilist: l.anilist, out: d.out, coming: d.coming, recent: d.recent);
        _listAt = DateTime.now();
        changed = true;
      } catch (_) {
        _failedAt = DateTime.now();
      }
    }
    if (changed) {
      try {
        await (await _file()).writeAsString(
          json.encode({...data.value.toJson(), 'listAt': _listAt?.millisecondsSinceEpoch ?? 0, 'datesAt': _datesAt?.millisecondsSinceEpoch ?? 0}),
        );
      } catch (_) {}
    }
    return data.value;
  }

  static ({Set<int> mal, Map<int, DubEpisode> out, Map<int, List<DubEpisode>> coming, List<({int id, DubEpisode episode})> recent}) _dates((String, String, DateTime) a) =>
      DubData.parseDates(a.$1, a.$2, a.$3);
  static ({Set<int> mal, Set<int> anilist}) _titles((String, String) a) => DubData.parseList(a.$1, a.$2);
}
