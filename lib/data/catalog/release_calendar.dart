import '../anime/anilist.dart';
import '../anime/anime_dubs.dart';
import '../anime/anime_links.dart';
import '../app_settings.dart';
import '../playback/watch_progress.dart';
import '../trackers/anime_rules.dart' show ListStatus;
import '../trackers/list_statuses.dart';
import 'tmdb.dart';

/// One thing that comes out on a day of the calendar.
class Release {
  const Release(this.media, {required this.day, this.anime, this.at, this.season, this.episode, this.until, this.last = false});
  final Media media;

  /// Its AniList entry, for an anime.
  final Anime? anime;

  /// The time of day, where it is known (anime).
  final DateTime? at;
  final int? season;
  final int? episode;

  /// The last one, when several episodes of a show come out together.
  final int? until;

  /// Whether nothing comes after it: the last episode of the anime, or of the season.
  final bool last;

  /// The day it comes out, at midnight.
  final DateTime day;

  /// "EP 4", "S2:E1", "S2:E1–8"; null for a film.
  String? get number => anime != null
      ? (anime!.isMovie ? null : 'EP $episode')
      : episode == null
      ? null
      : '${episodeLabel(season, episode!)}${until == null ? '' : '–$until'}';
}

/// What the calendar can show.
enum CalendarKind { anime, tv, movies }

/// What comes out of what is yours, and only of that: anime from AniList's schedule (or, dubbed, from the dub lists of
/// [AnimeDubs]), shows and films from TMDB. Each month is kept for a while, so going back and
/// forth between them asks nothing.
abstract final class ReleaseCalendar {
  static const _life = Duration(minutes: 30);
  static final _days = <String, (DateTime, Future<List<Release>>)>{};
  static final _shows = <String, (DateTime, Future<Map<String, dynamic>>)>{};

  static void debugReset() {
    _days.clear();
    _shows.clear();
  }

  static String ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static List<Release> _forEyes(List<Release> l, bool adult) => adult ? l : [for (final r in l) if (r.anime?.isAdult != true) r];

  /// What comes out of yours ([mine]) from [from] up to [to] (days, the last one left out). With
  /// [dub], anime by the day their English dub comes out instead of the day they air in Japan.
  static Future<List<Release>> span(CalendarKind kind, DateTime from, DateTime to, {bool dub = false, bool refresh = false}) {
    final yours = switch (kind) {
      CalendarKind.anime => mine(),
      CalendarKind.tv => _tmdb(tv: true),
      CalendarKind.movies => _tmdb(tv: false),
    };
    final adult = AppSettings.animeAdult.value;
    final ids = kind == CalendarKind.anime ? animeOf(yours) : const <int>{};
    // (another list, another answer)
    final key = '${kind.name}/$dub/$adult/${Object.hashAllUnordered(ids.isEmpty ? [for (final m in yours) m.key] : ids)}/${ymd(from)}/${ymd(to)}';
    final hit = _days[key];
    if (!refresh && hit != null && DateTime.now().difference(hit.$1) < _life) return hit.$2;
    final f = switch (kind) {
      CalendarKind.anime => (dub ? _dubbed(from, to, ids) : _aired(from, to, ids)).then((l) => _forEyes(l, adult)),
      CalendarKind.tv => _tvSpan(from, to, yours),
      CalendarKind.movies => _filmSpan(from, to, yours),
    };
    _days[key] = (DateTime.now(), f);
    // (what failed is asked for again)
    f.then((_) {}, onError: (Object _) {
      _days.remove(key);
    });
    return f;
  }

  /// The AniList ids of the anime among [media], TMDB's copies of them included (but for a season
  /// that was dropped).
  static Set<int> animeOf(Iterable<Media> media) => {
    for (final m in media)
      for (final id in AnimeLinks.all(m))
        if (!_dropped('anime/$id')) id,
  };

  static bool _dropped(String key) => ListStatuses.of(key)?.status == ListStatus.dropped;

  static DateTime dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

  static Release _anime(Anime a, int episode, DateTime at) =>
      Release(a.media, day: dayOf(at), anime: a, at: at, episode: episode, last: !a.isMovie && a.episodes != null && episode == a.episodes);

  static Future<List<Release>> _aired(DateTime from, DateTime to, Set<int> ids) async => [
    for (final e in await AniList.airing(from, to, ids))
      if (ids.contains(e.anime.id)) _anime(e.anime, e.episode, e.at),
  ];

  static Future<List<Release>> _dubbed(DateTime from, DateTime to, Set<int> ids) async {
    if (ids.isEmpty) return const [];
    final out = [
      for (final e in dubsBetween(await AnimeDubs.load(), from, to))
        if (ids.contains(e.id)) e,
    ];
    // (nothing known at all is no answer: the lists could not be read)
    if (AnimeDubs.data.value.out.isEmpty) throw StateError('no dub dates');
    if (out.isEmpty) return const [];
    final anime = {for (final a in await AniList.byIds({for (final e in out) e.id}.toList())) a.id: a};
    return [
      for (final e in out)
        if (anime[e.id] case final a?) _anime(a, e.episode.episode, e.episode.at),
    ];
  }

  /// The dubbed episodes of [d] that come out between [from] and [to], soonest first, each once
  /// (one that came out today can be both among the new ones and still among the dated).
  static List<({int id, DubEpisode episode})> dubsBetween(DubData d, DateTime from, DateTime to) {
    final seen = <(int, int)>{};
    return [
      for (final e in [
        ...d.recent,
        for (final MapEntry(key: id, value: list) in d.coming.entries)
          for (final x in list) (id: id, episode: x),
      ])
        if (!e.episode.at.isBefore(from) && e.episode.at.isBefore(to) && seen.add((e.id, e.episode.episode))) e,
    ]..sort((a, b) => a.episode.at.compareTo(b.episode.at));
  }

  static Future<List<Release>> _filmSpan(DateTime from, DateTime to, List<Media> yours) async {
    final out = <Release>[];
    // when each was saved, or watched: with a date before that it was out by then, any other can
    // have moved since
    final then = {
      for (final e in WatchProgress.entries.value) e.media.key: e.updated,
      for (final s in MyList.items.value) s.media.key: s.added,
    };
    await _each(yours, (m) async {
      var date = m.date;
      final at = then[m.key];
      if (date.length != 10 || at == null || date.compareTo(ymd(at)) >= 0) {
        try {
          if ((await _details('/movie/${m.id}'))['release_date'] case final String d when d.length == 10) date = d;
        } catch (_) {
          _again(CalendarKind.movies, from, to);
        }
      }
      if (date.length != 10) return;
      if (DateTime.tryParse(date) case final d? when !d.isBefore(from) && d.isBefore(to)) out.add(Release(m, day: dayOf(d)));
    });
    return _inOrder(out, yours);
  }

  static Future<List<Release>> _tvSpan(DateTime from, DateTime to, List<Media> yours) async {
    final first = ymd(from), last = ymd(DateTime(to.year, to.month, to.day - 1));
    final out = <Release>[];
    Object? failed;
    await _each(yours, (m) async {
      try {
        for (final s in seasonsBetween(await _show(m.id), first, last)) {
          out.addAll(episodesBetween(m, await _season(m.id, s), s, first, last));
        }
      } catch (e) {
        failed = e; // (one show less, unless it is all of them)
      }
    });
    if (failed != null) {
      if (out.isEmpty) throw failed!;
      _again(CalendarKind.tv, from, to);
    }
    return _inOrder(out, yours);
  }

  /// Not all of it could be read: what is there is shown, and the rest asked for the next time.
  static void _again(CalendarKind kind, DateTime from, DateTime to) =>
      _days.removeWhere((k, _) => k.startsWith('${kind.name}/') && k.endsWith('/${ymd(from)}/${ymd(to)}'));

  /// By day, and on a day as in your own list.
  static List<Release> _inOrder(List<Release> l, List<Media> yours) {
    final order = {for (final (i, m) in yours.indexed) m.id: i};
    return l..sort((a, b) => a.day != b.day ? a.day.compareTo(b.day) : order[a.media.id]!.compareTo(order[b.media.id]!));
  }

  /// The seasons of the show [details] that can have an episode from [first] to [last]: the ones
  /// that begin in that time, and the one that was on when it began.
  static List<int> seasonsBetween(Map<String, dynamic> details, String first, String last) {
    final seasons = [
      for (final s in ((details['seasons'] as List?) ?? const []).whereType<Map>())
        if (s case {'season_number': final int n, 'air_date': final String d} when n > 0 && d.length == 10 && d.compareTo(last) <= 0) (number: n, from: d),
    ]..sort((a, b) => b.from.compareTo(a.from));
    // (a show that ended before has none)
    if (details['last_episode_to_air'] case {'air_date': final String d} when d.compareTo(first) < 0 && details['next_episode_to_air'] == null) return const [];
    return [
      for (final (i, s) in seasons.indexed)
        if (i == 0 || seasons[i - 1].from.compareTo(first) > 0) s.number,
    ];
  }

  /// The episodes of [season] (number [number]) of [m] from [first] to [last], one entry a day.
  static List<Release> episodesBetween(Media m, Map<String, dynamic> season, int number, String first, String last) {
    final days = <String, List<int>>{};
    final finales = <int>{};
    for (final e in ((season['episodes'] as List?) ?? const []).whereType<Map>()) {
      if (e case {'episode_number': final int n}) {
        if (e['episode_type'] == 'finale') finales.add(n);
        if (e['air_date'] case final String d when d.compareTo(first) >= 0 && d.compareTo(last) <= 0) (days[d] ??= []).add(n);
      }
    }
    return [
      for (final MapEntry(:key, :value) in days.entries)
        if (DateTime.tryParse(key) case final d?)
          Release(
            m,
            day: dayOf(d),
            season: number,
            episode: (value..sort()).first,
            until: value.length > 1 ? value.last : null,
            last: finales.contains(value.last),
          ),
    ];
  }

  static Future<Map<String, dynamic>> _season(int id, int number) => _details('/tv/$id/season/$number');
  static Future<Map<String, dynamic>> _show(int id) => _details('/tv/$id');

  static Future<Map<String, dynamic>> _details(String id) {
    final hit = _shows[id];
    if (hit != null && DateTime.now().difference(hit.$1) < _life) return hit.$2;
    final f = Tmdb.get(id);
    _shows[id] = (DateTime.now(), f);
    f.then((_) {}, onError: (Object _) {
      _shows.remove(id);
    });
    return f;
  }

  /// Which episodes were watched: here, on either side of an anime (AniList's, or TMDB's copy of
  /// it), or on AniList ([progress]: how far you are in each title there).
  static bool Function(Release) seen([Map<int, int> progress = const {}]) {
    final here = <int, Set<int>>{}, undone = <(int, int)>{}, known = <int>{}, shows = <String, WatchEntry>{};
    for (final e in WatchProgress.entries.value) {
      shows[e.media.key] = e;
      if (!AnimeLinks.isAnime(e.media)) continue;
      if (e.media.anime) known.add(e.media.id);
      if (e.finished) {
        if (AnimeLinks.of(e.media, season: e.season, episode: e.episode) case final at?) (here[at.id] ??= {}).add(at.episode);
      }
      for (final item in {...e.episodes.keys, ...e.marks.keys}) {
        final done = e.seen(item);
        if (!done && (e.marks[item] ?? 0) >= 0) continue;
        final n = _item.firstMatch(item);
        if (n == null) continue;
        if (AnimeLinks.of(e.media, season: int.parse(n[1]!), episode: int.parse(n[2]!)) case final at?) {
          done ? (here[at.id] ??= {}).add(at.episode) : undone.add((at.id, at.episode));
        }
      }
    }
    return (r) {
      if (r.anime case final a?) {
        final n = r.episode ?? 1;
        // (what was gone back on here isn't ticked again by AniList)
        return (here[a.id]?.contains(n) ?? false) || (!known.contains(a.id) && !undone.contains((a.id, n)) && n <= (progress[a.id] ?? 0));
      }
      final e = shows[r.media.key];
      if (e == null) return false;
      if (r.episode == null) return e.finished;
      for (var n = r.episode!; n <= (r.until ?? r.episode!); n++) {
        if (!e.seen('S${r.season}E$n')) return false;
      }
      return true;
    };
  }

  static final _item = RegExp(r'^S(\d+)E(\d+)$');

  /// All there is a calendar of: My List (with what follows into it from Trakt, Simkl, WeTrakr and
  /// AniList), and what was watched here in the last months. What was dropped on AniList isn't,
  /// nor what was only watched and then taken off Continue watching.
  static List<Media> mine() {
    final now = DateTime.now();
    return {
      for (final e in WatchProgress.entries.value)
        if (!e.blank && !e.hidden && now.difference(e.updated).inDays < 120) e.media.key: e.media,
      for (final s in MyList.items.value) s.media.key: s.media,
    }.values.where((m) => !_dropped(m.key)).toList();
  }

  /// The shows, or the films, of yours that TMDB knows and that aren't anime.
  static List<Media> _tmdb({required bool tv}) => {
    for (final m in mine())
      if (m.isTv == tv && m.tmdbKnown && !AnimeLinks.isAnime(m)) m.id: m,
  }.values.toList();

  static Future<void> _each<T>(List<T> items, Future<void> Function(T) run, {int lanes = 6}) async {
    var next = 0;
    await Future.wait([
      for (var l = 0; l < lanes; l++)
        () async {
          while (next < items.length) {
            await run(items[next++]);
          }
        }(),
    ]);
  }
}
