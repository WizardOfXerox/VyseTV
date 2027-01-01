import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../catalog/tmdb.dart';
import '../net.dart';

/// A part of a TMDB show that is a title of its own on AniList: from [after] episodes into
/// [season] on.
typedef AnimeLink = ({int season, int after, int anilist});

/// Which AniList title a film or a show from TMDB is, from the anime-lists project
/// (https://github.com/Fribb/anime-lists, ODbL 1.0). An anime found through Search, Discover or
/// TV Shows is TMDB's copy of it, with TMDB's seasons; what is only known by AniList's ids (its
/// dub) is found through this.
///
/// Read once something animated is there to ask about, kept on the device, and read again after
/// [_life]. Without it every such title is a plain film or show, as before.
abstract final class AnimeLinks {
  static const _url = 'https://raw.githubusercontent.com/Fribb/anime-lists/master/anime-list-mini.json';
  static const _life = Duration(days: 7);
  static const _retry = Duration(minutes: 10);

  /// TMDB's genre for animation: only such a title is ever asked about.
  static const animation = 16;

  /// Goes up when the list changes.
  static final changes = ValueNotifier<int>(0);

  static Map<int, List<AnimeLink>> _shows = const {};
  static Map<int, int> _films = const {};
  static DateTime? _at, _failedAt;
  static Future<void>? _loading;
  static bool _read = false;

  @visibleForTesting
  static Directory? debugDir;

  @visibleForTesting
  static Future<String> Function(String url)? debugGet;

  @visibleForTesting
  static void debugReset({Map<int, List<AnimeLink>> shows = const {}, Map<int, int> films = const {}}) {
    _shows = shows;
    _films = films;
    _read = shows.isNotEmpty || films.isNotEmpty;
    _at = _read ? DateTime.now() : null;
    _failedAt = null;
    _loading = null;
    changes.value++;
  }

  /// Whether [m] could be an anime from TMDB.
  static bool could(Media m) => !m.anime && !m.isAddon && m.genreIds.contains(animation);

  /// Whether [m] is an anime: from AniList, or TMDB's copy of one.
  static bool isAnime(Media m) => m.anime || (could(m) && (m.isTv ? _shows.containsKey(m.id) : _films.containsKey(m.id)));

  /// The AniList title and episode that [episode] of [season] of [m] is (a film: just the title).
  /// Null for what isn't an anime, or isn't in the list. With no season, the show's first.
  static ({int id, int episode})? of(Media m, {int? season, int? episode}) {
    if (m.anime) return (id: m.id, episode: episode ?? 1);
    if (!could(m)) return null;
    if (!m.isTv) return _films[m.id] == null ? null : (id: _films[m.id]!, episode: 1);
    if (season == null || episode == null) {
      final all = _shows[m.id];
      return all == null || all.isEmpty ? null : (id: all.reduce((a, b) => b.season < a.season || (b.season == a.season && b.after < a.after) ? b : a).anilist, episode: 1);
    }
    // (two parts in one season: the later one that has begun by then)
    AnimeLink? best;
    for (final l in _shows[m.id] ?? const <AnimeLink>[]) {
      if (l.season == season && l.after < episode && (best == null || l.after > best.after)) best = l;
    }
    return best == null ? null : (id: best.anilist, episode: episode - best.after);
  }

  /// The AniList titles [m] is: itself, or for TMDB's copy of an anime all of its seasons.
  static Iterable<int> all(Media m) => m.anime
      ? [m.id]
      : !could(m)
      ? const []
      : m.isTv
      ? [for (final l in _shows[m.id] ?? const <AnimeLink>[]) l.anilist]
      : [?_films[m.id]];

  /// The list, as the shows and the films in it that are on both sides.
  static ({Map<int, List<AnimeLink>> shows, Map<int, int> films}) parse(String text) {
    final shows = <int, List<AnimeLink>>{}, films = <int, int>{};
    final series = <int>{}; // (the ones that are the series itself, not a short beside it)
    for (final x in (json.decode(text) as List).whereType<Map>()) {
      final anilist = x['anilist_id'], there = x['themoviedb_id'];
      if (anilist is! int || there is! Map) continue;
      if (there['tv'] case final int show) {
        final list = shows[show] ??= []; // (an anime, whatever is known of its seasons)
        final season = (x['season'] as Map?)?['tmdb'], after = (x['episode_offset'] as Map?)?['tmdb'];
        if (season is! int || season < 1) continue; // (specials are numbered every which way)
        final AnimeLink link = (season: season, after: after is int && after > 0 ? after : 0, anilist: anilist);
        final same = list.indexWhere((l) => l.season == link.season && l.after == link.after);
        // two titles in one place: the series
        if (x['type'] == 'TV') series.add(anilist);
        if (same < 0) {
          list.add(link);
        } else if (x['type'] == 'TV' && !series.contains(list[same].anilist)) {
          list[same] = link;
        }
      }
      final film = there['movie'];
      for (final id in film is List ? film : [film]) {
        if (id is int) films[id] ??= anilist;
      }
    }
    if (shows.isEmpty) throw const FormatException('no shows');
    return (shows: shows, films: films);
  }

  static bool _fresh(DateTime? at, Duration life) => at != null && DateTime.now().difference(at) < life;

  static Future<void> load() {
    if (_fresh(_at, _life) || _fresh(_failedAt, _retry)) return Future.value();
    return _loading ??= _load().whenComplete(() => _loading = null);
  }

  static Future<File> _file() async => File('${(debugDir ?? await getApplicationSupportDirectory()).path}${Platform.pathSeparator}anime_links.json');

  static Future<void> _load() async {
    if (!_read) {
      _read = true;
      try {
        final j = json.decode(await (await _file()).readAsString()) as Map;
        _shows = {
          for (final MapEntry(:key, :value) in (j['shows'] as Map).entries)
            int.parse('$key'): [for (final l in (value as List).cast<List>()) (season: l[0] as int, after: l[1] as int, anilist: l[2] as int)],
        };
        _films = {for (final MapEntry(:key, :value) in (j['films'] as Map).entries) int.parse('$key'): value as int};
        _at = DateTime.fromMillisecondsSinceEpoch(j['at'] as int);
        changes.value++;
      } catch (_) {
        // no copy yet, or one that can't be read
      }
      if (_fresh(_at, _life)) return;
    }
    try {
      final String text;
      if (debugGet case final get?) {
        text = await get(_url);
      } else {
        final r = await netClient.get(Uri.parse(_url)).timeout(const Duration(seconds: 60));
        if (r.statusCode != 200) throw HttpException('HTTP ${r.statusCode}');
        text = utf8.decode(r.bodyBytes);
      }
      final d = await compute(parse, text);
      _shows = d.shows;
      _films = d.films;
      _at = DateTime.now();
      changes.value++;
    } catch (_) {
      _failedAt = DateTime.now();
      return;
    }
    try {
      await (await _file()).writeAsString(
        json.encode({
          'at': _at!.millisecondsSinceEpoch,
          'shows': {
            for (final MapEntry(:key, :value) in _shows.entries) '$key': [for (final l in value) [l.season, l.after, l.anilist]],
          },
          'films': {for (final MapEntry(:key, :value) in _films.entries) '$key': value},
        }),
      );
    } catch (_) {}
  }
}
