// VyseTV addition (not in upstream).
//
// Where an AniList anime's episode is on TMDB: the show (or the film), its season and its
// episode. The subtitle sites (data/subtitles/subtitles.dart) are asked by TMDB's numbers, and
// the two count differently: AniList has a title per cour or part, each counted from 1 (Attack
// on Titan Season 3 Part 2, episodes 1 to 10), or one long run (One Piece, 1 to 1100 and on);
// TMDB has one show with seasons (Attack on Titan, season 3, episodes 13 to 22).
//
// How an episode is found, the surest first:
//  1. The show: ani.zip's TMDB id for the AniList title (data/anime/anilist.dart AnimeExtras),
//     else TheTVDB's or IMDb's id looked up on TMDB, else a search by its names.
//  2. The day it first aired (ani.zip's, from TheTVDB) against TMDB's own dates, season by
//     season: the same day, a day either side for time zones. Two episodes on one day (a double
//     bill) are told apart by their order.
//  3. TheTVDB's season and episode, which TMDB's seasons mostly follow, when TMDB has that
//     season with that many episodes (and its date, when known, isn't far off).
//  4. Its number counted from the show's start (TheTVDB's absolute number, or this title's
//     first episode's plus how far in it is), walked through TMDB's seasons.
//  5. Its own number, in TMDB's first season, for a title that is the whole show.
// What was used is kept with the answer ([TmdbSpot.how]), for the logs.

import 'dart:async';
import 'dart:convert';

import '../catalog/tmdb_key.dart';
import 'anilist.dart';

/// An anime episode's place on TMDB.
class TmdbSpot {
  const TmdbSpot({required this.tmdbId, required this.movie, this.season, this.episode, this.imdbId, required this.how});

  final int tmdbId;
  final bool movie;
  final int? season;
  final int? episode;
  final String? imdbId;

  /// How it was found: 'air date', 'tvdb numbers', 'absolute', 'own number', 'film'.
  final String how;

  @override
  String toString() => movie ? 'tmdb movie $tmdbId ($how)' : 'tmdb tv $tmdbId S${season}E$episode ($how)';
}

/// A season of a TMDB show, as its details list it.
class TmdbSeason {
  const TmdbSeason(this.number, this.episodeCount, this.airDate);
  final int number;
  final int episodeCount;
  final DateTime? airDate;
}

/// An episode of a TMDB season.
class TmdbEpisode {
  const TmdbEpisode(this.number, this.airDate);
  final int number;
  final DateTime? airDate;
}

abstract final class AnimeTmdb {
  static final _found = <String, Future<TmdbSpot?>>{};

  /// Where episode [n] of [a] is on TMDB, or null when it can't be told.
  static Future<TmdbSpot?> find(Anime a, int n) => _found['${a.id}/$n'] ??= _find(a, n).catchError((Object _) {
    _found.remove('${a.id}/$n'); // (asked again next time)
    return null;
  });

  static Future<TmdbSpot?> _find(Anime a, int n) async {
    final x = await AnimeExtras.of(a.id);
    if (a.format == 'MOVIE') {
      final id = await _movieId(a, x);
      return id == null ? null : TmdbSpot(tmdbId: id, movie: true, imdbId: x.imdbId, how: 'film');
    }
    final show = await _showId(a, x);
    final ep = x.episodes[n];
    if (show == null) {
      if (x.tmdbId != null && ep?.tvdbSeason != null && (ep!.tvdbSeason!) > 0) {
        return TmdbSpot(tmdbId: x.tmdbId!, movie: false, season: ep.tvdbSeason, episode: ep.tvdbEpisode ?? n, imdbId: x.imdbId, how: 'ani.zip');
      }
      return null;
    }
    final seasons = await _seasons(show);
    if (seasons.isEmpty) {
      if (ep?.tvdbSeason != null && (ep!.tvdbSeason!) > 0) {
        return TmdbSpot(tmdbId: show, movie: false, season: ep.tvdbSeason, episode: ep.tvdbEpisode ?? n, imdbId: x.imdbId, how: 'ani.zip');
      }
      return null;
    }
    final regular = seasons.where((s) => s.number > 0).toList();

    // 2. the day it aired
    final aired = ep?.aired;
    if (aired != null) {
      final sameDay = [
        for (final e in x.episodes.values)
          if (e.aired != null && _days(e.aired!, aired) == 0) e.number,
      ]..sort();
      final index = sameDay.indexOf(n).clamp(0, 1 << 20);
      for (final s in seasonsToSearch(seasons, aired)) {
        final hit = byAirDate(await _episodes(show, s.number), aired, index: index);
        if (hit != null) return TmdbSpot(tmdbId: show, movie: false, season: s.number, episode: hit, imdbId: x.imdbId, how: 'air date');
      }
    }

    // 3. TheTVDB's season and episode (the k-th of TMDB's season, which may number its
    // episodes from the show's start: One Piece's season 21 begins at 892)
    final ts = ep?.tvdbSeason, te = ep?.tvdbEpisode;
    if (ts != null && te != null && ts > 0) {
      final s = regular.where((s) => s.number == ts).firstOrNull;
      if (s != null && te <= s.episodeCount) {
        final there = nth(await _episodes(show, ts), te);
        if (aired == null || there?.airDate == null || _days(there!.airDate!, aired).abs() <= 7) {
          return TmdbSpot(tmdbId: show, movie: false, season: ts, episode: there?.number ?? te, imdbId: x.imdbId, how: 'tvdb numbers');
        }
      }
    }

    // 4. counted from the show's start
    final first = x.episodes[1]?.absolute;
    final absolute = ep?.absolute ?? (first != null ? first + n - 1 : null);
    if (absolute != null) {
      final spot = walk(regular, absolute);
      if (spot != null) return TmdbSpot(tmdbId: show, movie: false, season: spot.$1, episode: await _numbered(show, spot), imdbId: x.imdbId, how: 'absolute');
    }

    // 5. a title that is the whole show (its first episode is the show's first)
    if (first == null || first == 1) {
      final spot = walk(regular, n);
      if (spot != null) return TmdbSpot(tmdbId: show, movie: false, season: spot.$1, episode: await _numbered(show, spot), imdbId: x.imdbId, how: 'own number');
    }
    if (ts != null && ts > 0) {
      return TmdbSpot(tmdbId: show, movie: false, season: ts, episode: te ?? n, imdbId: x.imdbId, how: 'ani.zip fallback');
    }
    return null;
  }

  /// The k-th episode of a season, as TMDB numbers it (its own numbers may count from the show's
  /// start); k when the season's list can't be had.
  static Future<int> _numbered(int show, (int, int) spot) async => nth(await _episodes(show, spot.$1), spot.$2)?.number ?? spot.$2;

  // ── the rules, on their own (tested without the network) ──

  /// Whole days from [a] to [b] (calendar days, as the databases write them).
  static int _days(DateTime a, DateTime b) => DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

  /// The seasons an episode that aired on [aired] can be in, the likeliest first: the last
  /// season to start by then (a day's grace), the one before it, then the one after; specials
  /// (season 0) last.
  static List<TmdbSeason> seasonsToSearch(List<TmdbSeason> seasons, DateTime aired) {
    final regular = seasons.where((s) => s.number > 0).toList()..sort((a, b) => a.number.compareTo(b.number));
    var at = -1;
    for (var i = 0; i < regular.length; i++) {
      final d = regular[i].airDate;
      if (d != null && _days(d, aired) >= -1) at = i;
    }
    final out = <TmdbSeason>[];
    void add(int i) {
      if (i >= 0 && i < regular.length && !out.contains(regular[i])) out.add(regular[i]);
    }

    if (at >= 0) {
      add(at);
      add(at - 1);
      add(at + 1);
    }
    // (a season with no date, or none dated yet: every one, in order)
    for (var i = 0; i < regular.length; i++) {
      add(i);
    }
    out.addAll(seasons.where((s) => s.number == 0));
    return out;
  }

  /// The episode of [episodes] that aired on [aired] (a day either side for time zones); the
  /// [index]th of those that share that day (a double bill). Null when none did.
  static int? byAirDate(List<TmdbEpisode> episodes, DateTime aired, {int index = 0}) {
    final exact = [
      for (final e in episodes)
        if (e.airDate != null && _days(e.airDate!, aired) == 0) e.number,
    ]..sort();
    if (exact.isNotEmpty) return exact[index.clamp(0, exact.length - 1)];
    final near = [
      for (final e in episodes)
        if (e.airDate != null && _days(e.airDate!, aired).abs() == 1) e.number,
    ]..sort();
    if (near.isNotEmpty) return near[index.clamp(0, near.length - 1)];
    return null;
  }

  /// The [k]th of a season's [episodes] (from 1), in their order; null past the last.
  static TmdbEpisode? nth(List<TmdbEpisode> episodes, int k) {
    if (k < 1 || k > episodes.length) return null;
    return ([...episodes]..sort((a, b) => a.number.compareTo(b.number)))[k - 1];
  }

  /// Episode [absolute] of the show, counted from its first, as (season, episode) through
  /// [seasons]' episode counts. Null past the last.
  static (int, int)? walk(List<TmdbSeason> seasons, int absolute) {
    if (absolute < 1) return null;
    var left = absolute;
    for (final s in [...seasons.where((s) => s.number > 0)]..sort((a, b) => a.number.compareTo(b.number))) {
      if (s.episodeCount <= 0) continue;
      if (left <= s.episodeCount) return (s.number, left);
      left -= s.episodeCount;
    }
    return null;
  }

  // ── TMDB ──

  static final _seasonsOf = <int, Future<List<TmdbSeason>>>{};
  static final _episodesOf = <String, Future<List<TmdbEpisode>>>{};

  static Future<Map<String, dynamic>?> _get(String path, [Map<String, String> query = const {}]) async {
    final r = await TmdbKey.get(path, query: query, timeout: const Duration(seconds: 10));
    if (r.statusCode != 200) return null;
    final j = json.decode(utf8.decode(r.bodyBytes, allowMalformed: true));
    return j is Map<String, dynamic> ? j : null;
  }

  static DateTime? _date(Object? v) => v is String && v.isNotEmpty ? DateTime.tryParse(v) : null;

  static Future<List<TmdbSeason>> _seasons(int show) => _seasonsOf[show] ??= () async {
    final d = await _get('/tv/$show');
    if (d == null) {
      _seasonsOf.remove(show);
      return const <TmdbSeason>[];
    }
    return [
      for (final s in (d['seasons'] as List? ?? const []).whereType<Map>())
        TmdbSeason((s['season_number'] as num?)?.toInt() ?? -1, (s['episode_count'] as num?)?.toInt() ?? 0, _date(s['air_date'])),
    ]..removeWhere((s) => s.number < 0);
  }();

  static Future<List<TmdbEpisode>> _episodes(int show, int season) => _episodesOf['$show/$season'] ??= () async {
    final d = await _get('/tv/$show/season/$season');
    if (d == null) {
      _episodesOf.remove('$show/$season');
      return const <TmdbEpisode>[];
    }
    return [
      for (final e in (d['episodes'] as List? ?? const []).whereType<Map>())
        if (e['episode_number'] is num) TmdbEpisode((e['episode_number'] as num).toInt(), _date(e['air_date'])),
    ];
  }();

  /// The TMDB show for [a]: ani.zip's id (when TMDB has it as a show), TheTVDB's or IMDb's id
  /// looked up, or a search by its names.
  static Future<int?> _showId(Anime a, AnimeExtras x) async {
    final id = x.tmdbId;
    if (id != null && (await _seasons(id)).isNotEmpty) return id;
    for (final (ext, source) in [
      if (x.tvdbId != null) ('${x.tvdbId}', 'tvdb_id'),
      if (x.imdbId != null) (x.imdbId!, 'imdb_id'),
    ]) {
      final d = await _get('/find/$ext', {'external_source': source});
      final hit = (d?['tv_results'] as List?)?.whereType<Map>().firstOrNull?['id'];
      if (hit is num) return hit.toInt();
    }
    return _search(a, tv: true);
  }

  static Future<int?> _movieId(Anime a, AnimeExtras x) async {
    final id = x.tmdbId;
    if (id != null && await _get('/movie/$id') != null) return id;
    if (x.imdbId != null) {
      final d = await _get('/find/${x.imdbId}', {'external_source': 'imdb_id'});
      final hit = (d?['movie_results'] as List?)?.whereType<Map>().firstOrNull?['id'];
      if (hit is num) return hit.toInt();
    }
    return _search(a, tv: false);
  }

  /// A search by [a]'s names: the animated one from Japan (or wherever AniList says) whose name
  /// is the closest, from its year or before.
  static Future<int?> _search(Anime a, {required bool tv}) async {
    final names = {a.english, a.romaji, ...a.synonyms}.where((s) => s.trim().isNotEmpty).toList();
    for (final name in names.take(3)) {
      final d = await _get(tv ? '/search/tv' : '/search/movie', {'query': name, if (!tv && a.year != null) 'year': '${a.year}'});
      final results = (d?['results'] as List? ?? const []).whereType<Map>().where((r) {
        final genres = (r['genre_ids'] as List? ?? const []).whereType<num>().map((g) => g.toInt());
        return genres.contains(16); // Animation
      }).toList();
      final best = pickByName(results, name, tv: tv, year: a.year, country: a.country);
      if (best != null) return best;
    }
    return null;
  }

  /// Of [results] (TMDB's search answers), the one named most like [name], from a country it
  /// may be from and not newer than [year].
  static int? pickByName(List<Map> results, String name, {required bool tv, int? year, String? country}) {
    String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
    final want = norm(name);
    int? best;
    var bestScore = 0.0;
    for (final r in results) {
      final title = '${(tv ? r['name'] : r['title']) ?? ''}';
      final original = '${(tv ? r['original_name'] : r['original_title']) ?? ''}';
      final got = norm(title), got2 = norm(original);
      var score = got == want || got2 == want ? 1.0 : (got.contains(want) || want.contains(got) ? 0.7 : 0.0);
      if (score == 0) continue;
      final date = DateTime.tryParse('${(tv ? r['first_air_date'] : r['release_date']) ?? ''}');
      if (year != null && date != null && date.year > year + 1) score -= 0.5;
      final countries = (r['origin_country'] as List? ?? const []).map((c) => '$c');
      if (country != null && countries.isNotEmpty && !countries.contains(country)) score -= 0.2;
      if (score > bestScore && r['id'] is num) {
        bestScore = score;
        best = (r['id'] as num).toInt();
      }
    }
    return bestScore >= 0.5 ? best : null;
  }
}
