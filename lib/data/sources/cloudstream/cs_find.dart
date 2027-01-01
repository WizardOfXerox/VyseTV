// A film's or an episode's streams from one CloudStream extension: its sites are searched, the
// title told apart from the rest (cs_match.dart), opened, and its links passed on as they are
// found. And its catalogues: its main page's rows, its search, a title's details.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../subtitles/subtitles.dart' show SubtitleTrack, streamSubtitle;
import '../film_sources/common.dart';
import '../plugins/js_plugins.dart' show PluginEntry;
import 'cs_engine.dart';
import 'cs_host.dart';
import 'cs_match.dart';
import 'cs_relay.dart';
import 'cs_torrent.dart';

abstract final class CsFind {
  static const _searchLimit = Duration(seconds: 25);
  static const _loadLimit = Duration(seconds: 30);

  /// Sites of one extension asked at once, and at most.
  static const _sitesAtOnce = 3, _mostSites = 24;

  /// Where a title was found on a site, kept for a day (never its links: those run out).
  static final _places = <String, ({CsCandidate at, DateTime when})>{};

  /// How many episodes the show's earlier seasons have, for sites that count straight through
  /// (TMDB's count; a test's own).
  @visibleForTesting
  static Future<int?> Function(int tmdb, int season) episodesBefore = _episodesBefore;

  static Future<int?> _episodesBefore(int tmdb, int season) async {
    try {
      final j = await tmdbJson('/tv/$tmdb');
      final list = j is Map && j['seasons'] is List ? j['seasons'] as List : const [];
      var n = 0;
      for (var s = 1; s < season; s++) {
        final c = [for (final x in list) if (x is Map && x['season_number'] == s) x['episode_count']].firstOrNull;
        if (c is! num) return null;
        n += c.toInt();
      }
      return n;
    } catch (_) {
      return null;
    }
  }

  @visibleForTesting
  static void debugReset() {
    _places.clear();
    _opened.clear();
    episodesBefore = _episodesBefore;
  }

  /// What extension [e] (its file at [path]) finds for [query] (the plugin contract's:
  /// plugins/README.md). [onSome] hears the list each time it grows. [stop]: nobody waits.
  static Future<List<FoundStream>> streams(PluginEntry e, String path, Map<String, Object?> query, {void Function(List<FoundStream> soFar)? onSome, Future<void>? stop}) async {
    var stopped = false;
    unawaited(stop?.then((_) => stopped = true));
    final x = await CsHost.open(path, name: e.name, url: e.url);
    final own = query['ownId'];
    final tv = query['isTv'] == true;
    if (own is String) {
      final o = CsOwnId.read(own);
      final p = o == null ? null : _site(e, x, o.site);
      if (o == null || p == null) return const [];
      final d = await details(p, o.url);
      int? n(Object? v) => v is num ? v.toInt() : null;
      final season = o.season ?? n(query['season']) ?? 1, episode = o.episode ?? n(query['episode']);
      final eps = csNumbered(d);
      final by = <String, CsPlay>{};
      for (final x in eps ?? const <CsEpisode>[]) {
        if (episode != null ? x.season == season && x.episode == episode : eps!.length == 1) {
          by.putIfAbsent('${x.raw['dub']}', () => (data: x.raw['data'] as String, dub: switch (x.raw['dub']) { 'Dubbed' => true, 'Subbed' => false, _ => null }));
        }
      }
      final film = d['dataUrl'];
      final plays = eps != null ? by.values.toList() : [if (film is String && film.isNotEmpty) (data: film, dub: null as bool?)];
      final found = _Found(e.name, onSome);
      if (plays.isEmpty || stopped) return const [];
      await _links(p, plays, found, stop);
      return found.list;
    }
    int? absolute;
    if (tv && query['tmdbId'] is num && query['season'] is num && (query['season'] as num) > 1 && query['episode'] is num) {
      final before = await episodesBefore((query['tmdbId'] as num).toInt(), (query['season'] as num).toInt());
      if (before != null) absolute = before + (query['episode'] as num).toInt();
    }
    final want = CsWanted.of(query, absolute: absolute);
    if (want.titles.isEmpty) return const [];
    final ownSeason = CsWanted.ownSeason(query);
    final sites = [for (final p in x.providers) if ((!p.adult || e.isAdult) && _fits(p, tv, want.anime)) p].take(_mostSites).toList();
    final found = _Found(e.name, onSome);
    final turns = CsTurns(_sitesAtOnce);
    Object? trouble;
    await Future.wait([
      for (final p in sites)
        turns.run(() async {
          if (stopped) return;
          try {
            var plays = await _find(p, e, want, stop);
            if (plays.isEmpty && ownSeason != null && !stopped) plays = await _find(p, e, ownSeason, stop);
            if (plays.isEmpty || stopped) return;
            await _links(p, plays, found, stop);
          } catch (err) {
            if (err is CsError && err.cancelled) return;
            trouble ??= err;
            CsHost.log(p.name, _say(err));
          }
        }),
    ]);
    // (nothing at all because it failed: the caller asks it after the others next time)
    if (found.list.isEmpty && trouble != null) throw trouble!;
    return found.list;
  }

  static String _say(Object e) => e is TimeoutException ? 'no answer in time (${e.message ?? 'asked'})' : '$e';

  static CsProvider? _site(PluginEntry e, CsLoaded x, String name) =>
      x.providers.where((p) => p.name == name && (!p.adult || e.isAdult)).firstOrNull;

  static bool _fits(CsProvider p, bool tv, bool anime) {
    if (p.types.isEmpty) return true;
    const film = {'Movie', 'AnimeMovie', 'Documentary', 'Torrent', 'Others', 'CustomMedia', 'Video', 'NSFW'};
    const show = {'TvSeries', 'Cartoon', 'Anime', 'OVA', 'AsianDrama', 'Torrent', 'Others', 'CustomMedia', 'NSFW'};
    // (an anime's site isn't asked for anything else)
    if (!anime && p.types.every(const {'Anime', 'AnimeMovie', 'OVA'}.contains)) return false;
    return p.types.any(tv ? show.contains : film.contains) || (anime && p.types.any(const {'Anime', 'AnimeMovie', 'OVA'}.contains));
  }

  /// Where [w] is on [p]; empty when it isn't there (or can't be told apart).
  static Future<List<CsPlay>> _find(CsProvider p, PluginEntry e, CsWanted w, Future<void>? stop) async {
    final key = '${e.url}|${p.name}|${w.tmdb ?? w.imdb ?? csPlain(w.titles.first)}|${w.isTv ? w.season : 'film'}';
    final had = _places[key];
    if (had != null && DateTime.now().difference(had.when) < const Duration(days: 1)) {
      try {
        final plays = csPlays(w, had.at, await _load(p, had.at.url, stop));
        if (plays.isNotEmpty) return plays;
      } catch (err) {
        if (err is CsError && err.stopped) rethrow;
      }
      _places.remove(key);
    }
    final tried = <String>{};
    Object? trouble;
    var answered = false, listed = 0;
    for (final (turn, words) in w.searches.indexed) {
      final List<CsCandidate> l;
      var nameless = false;
      try {
        final r = await CsHost.ask(p, 'search', {'query': words}, limit: _searchLimit, stop: stop);
        answered = true;
        final items = r['items'] is List ? r['items'] as List : const [];
        listed += items.length;
        final named = csCandidates(w, items);
        nameless = named.isEmpty && turn == 0;
        l = nameless ? csNameless(w, items) : named;
      } catch (err) {
        if (err is CsError && (err.stopped || err.cancelled)) rethrow;
        trouble = err;
        continue;
      }
      // (each opened to be sure: at most three)
      for (final c in l.where((c) => !tried.contains(c.url)).take(3)) {
        tried.add(c.url);
        final Map<String, Object?> d;
        try {
          d = await _load(p, c.url, stop);
        } catch (err) {
          if (err is CsError && (err.stopped || err.cancelled)) rethrow;
          trouble = err;
          continue;
        }
        final same = nameless ? csSameId(w, d) ?? false : csSame(w, c, d);
        // (a film its list calls a show has to say it is the one: there is a show of many a film's name)
        if (same == false || (c.unsure && !w.isTv && same != true)) continue;
        final plays = csPlays(w, c, d);
        if (plays.isEmpty) continue;
        if (_places.length > 600) _places.remove(_places.keys.first);
        _places[key] = (at: c, when: DateTime.now());
        return plays;
      }
      if (tried.length >= 6) break;
    }
    if (!answered && trouble != null) throw trouble;
    CsHost.log(p.name, listed == 0 ? 'its search finds nothing for "${w.titles.first}"' : '"${w.titles.first}"${w.isTv ? ' S${w.season} E${w.episode}' : ''} is not among the $listed titles its search gave');
    return const [];
  }

  static Future<Map<String, Object?>> _load(CsProvider p, String url, Future<void>? stop) => CsHost.ask(p, 'load', {'url': url}, limit: _loadLimit, stop: stop);

  static Future<void> _links(CsProvider p, List<CsPlay> plays, _Found found, Future<void>? stop) async {
    var stopped = false;
    unawaited(stop?.then((_) => stopped = true));
    await Future.wait([
      for (final play in plays)
        () async {
          final audio = play.dub == null ? null : (play.dub! ? 'Dub' : 'Sub');
          final all = await CsHost.links(p, play.data, stop: stop, onFound: (f) {
            // (one that may need its extension to fetch it waits for the answer, which says how)
            if (f['link'] case final Map l when f['held'] != true) found.link(p, l, audio);
            if (f['subtitle'] case final Map s) found.subtitle(s);
          });
          for (final s in all['subtitles'] is List ? all['subtitles'] as List : const []) {
            if (s is Map) found.subtitle(s);
          }
          for (final l in all['links'] is List ? all['links'] as List : const []) {
            if (l is! Map) continue;
            if (l['interceptor'] case final String handle) {
              final to = await _endpoint(handle);
              if (to != null) await found.held(p, l, audio, handle, to);
            } else {
              found.link(p, l, audio);
            }
          }
          await found.torrents(p, audio);
          if (found.list.isEmpty && !stopped) CsHost.log(p.name, all['error'] is String ? all['error'] as String : 'it has the title, but its site gave no links');
          found.tell();
        }(),
    ]);
  }

  static Future<CsEndpoint?> _endpoint(String handle) async {
    try {
      final r = await (await CsHost.engine()).ask('video', {'handle': handle, 'endpoint': true}, const Duration(seconds: 15)).result;
      if (r is Map && r['port'] is num && r['token'] is String) return (port: (r['port'] as num).toInt(), token: r['token'] as String);
      CsHost.log('CloudStream', 'a link was left out: the engine did not say where it fetches it');
    } catch (e) {
      CsHost.log('CloudStream', 'a link was left out: $e');
    }
    return null;
  }

  // ── catalogues ──

  /// One page of row [section] of [p]'s main page.
  static Future<({List<Map<String, Object?>> items, bool more})> row(CsProvider p, String section, int page) async {
    final r = await CsHost.ask(p, 'mainPage', {'section': section, 'page': page}, limit: const Duration(seconds: 60));
    final out = <Map<String, Object?>>[];
    var more = false;
    String? why;
    for (final s in r['sections'] is List ? r['sections'] as List : const []) {
      if (s is! Map) continue;
      why ??= s['error'] is String ? s['error'] as String : null;
      more = more || s['hasNext'] == true;
      out.addAll([for (final i in s['items'] is List ? s['items'] as List : const []) if (i is Map) i.cast<String, Object?>()]);
    }
    if (out.isEmpty && why != null) CsHost.log(p.name, why);
    return (items: out, more: more && out.isNotEmpty);
  }

  static Future<({List<Map<String, Object?>> items, bool more})> search(CsProvider p, String words, int page) async {
    final r = await CsHost.ask(p, 'search', {'query': words, 'page': page}, limit: _searchLimit);
    final l = [for (final i in r['items'] is List ? r['items'] as List : const []) if (i is Map) i.cast<String, Object?>()];
    return (items: l, more: r['hasNext'] == true && l.isNotEmpty);
  }

  /// Titles opened of late: the details page opens one, and playing it asks for it again.
  static final _opened = <String, ({Map<String, Object?> d, DateTime when})>{};

  static Future<Map<String, Object?>> details(CsProvider p, String url) async {
    final key = '${p.path}|${p.name}|$url';
    final had = _opened[key];
    if (had != null && DateTime.now().difference(had.when) < const Duration(minutes: 10)) return had.d;
    final d = await _load(p, url, null);
    if (_opened.length >= 20) _opened.remove(_opened.keys.first);
    _opened[key] = (d: d, when: DateTime.now());
    return d;
  }
}

/// What one search has found so far.
class _Found {
  _Found(this.name, this._onSome);
  final String name;
  final void Function(List<FoundStream> soFar)? _onSome;
  final _links = <String, FoundStream>{};
  final _subtitles = <String, SubtitleTrack>{};
  final _left = <String>{};

  List<FoundStream> get list => [
    for (final s in _links.values)
      FoundStream(url: s.url, server: s.server, quality: s.quality, type: s.type, headers: s.headers, label: s.label, audio: s.audio, subtitles: _subtitles.values.toList()),
  ];

  void tell() {
    if (_links.isNotEmpty) _onSome?.call(list);
  }

  void subtitle(Map s) {
    final url = s['url'];
    if (url is! String || !url.startsWith('http') || _subtitles.containsKey(url)) return;
    final format = RegExp(r'\.(vtt|srt|ass|ssa)(?:[?#]|$)', caseSensitive: false).firstMatch(url)?.group(1)?.toLowerCase() ?? 'srt';
    _subtitles[url] = streamSubtitle(_subtitles.length, name, '${s['lang'] ?? ''}', url, format: format, headers: csHeaders(s['headers']));
  }

  /// The .torrent files found, by address.
  final _files = <String, Map>{};

  void link(CsProvider p, Map l, String? audio) {
    if (l['type'] == 'TORRENT' && '${l['url']}'.startsWith('http')) {
      _files['${l['url']}'] = l;
      return;
    }
    final s = csStream(p.name, l, audio: audio, leftOut: (why) {
      if (_left.add(why)) CsHost.log(p.name, why);
    });
    if (s == null || _links.containsKey(s.url)) return;
    _links[s.url] = s;
    tell();
  }

  /// The .torrent files as magnet links. A site that gives magnet links too gives the same torrents
  /// both ways: its files are left alone.
  Future<void> torrents(CsProvider p, String? audio) async {
    final files = _files.values.take(12).toList();
    _files.clear();
    if (_links.keys.any((u) => u.startsWith('magnet:'))) return;
    final turns = CsTurns(4);
    await Future.wait([
      for (final l in files)
        turns.run(() async {
          final s = csStream(p.name, {...l, 'type': 'VIDEO'});
          final magnet = s == null ? null : await CsTorrent.magnetAt(s.url, s.headers);
          if (magnet == null) return CsHost.log(p.name, 'a .torrent file was left out: it could not be read');
          link(p, {...l, 'url': magnet, 'type': 'MAGNET'}, audio);
        }),
    ]);
  }

  /// A link its extension fetches itself: played through this device's relay (cs_relay.dart).
  Future<void> held(CsProvider p, Map l, String? audio, String handle, CsEndpoint to) async {
    final s = csStream(p.name, l, audio: audio);
    if (s == null || _links.containsKey(s.url)) return;
    if (s.url.startsWith('magnet:')) return link(p, l, audio);
    final url = await CsRelay.instance.wrap(s.url, endpoint: to, handle: handle, headers: s.headers);
    _links[s.url] = FoundStream(url: url, server: s.server, quality: s.quality, type: s.type, label: s.label, audio: s.audio);
    tell();
  }
}

/// The browser CloudStream's player says it is, for a link whose extension doesn't say.
const csAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/149.0.0.0 Safari/537.36';

/// [h] as headers a player can send: text only, without those that belong to one request.
Map<String, String> csHeaders(Object? h) => {
  if (h is Map)
    for (final e in h.entries)
      if (e.value is String && (e.value as String).isNotEmpty && !const {'host', 'range', 'content-length', 'accept-encoding', 'connection'}.contains('${e.key}'.toLowerCase()))
        '${e.key}': e.value as String,
};

/// CloudStream's figure for a quality (its lines; 400 stands for unknown) as VyseTV writes it.
String csQuality(Object? q) {
  final n = q is num ? q.toInt() : 0;
  if (n <= 0 || n == 400) return 'Auto';
  return '${n}p';
}

/// An extension's link as a stream; null when the player can't play it ([leftOut] hears why).
FoundStream? csStream(String site, Map l, {String? audio, void Function(String why)? leftOut}) {
  final url = l['url'];
  if (url is! String || url.isEmpty) return null;
  final drm = l['drm'];
  if (drm is Map) {
    leftOut?.call('a protected (DRM) link was left out: the player can not play it');
    return null;
  }
  final kind = '${l['type'] ?? ''}';
  // (a .torrent file becomes a magnet link first: _Found.torrents)
  if (kind == 'TORRENT' && !url.startsWith('magnet:')) return null;
  if (!url.startsWith('http://') && !url.startsWith('https://') && !url.startsWith('magnet:')) return null;
  final headers = csHeaders(l['headers']);
  final referer = l['referer'];
  if (referer is String && referer.isNotEmpty && !headers.keys.any((k) => k.toLowerCase() == 'referer')) headers['Referer'] = referer;
  final source = '${l['source'] ?? ''}'.trim(), name = '${l['name'] ?? ''}'.trim();
  final server = name.isEmpty ? (source.isEmpty ? site : source) : name;
  return FoundStream(
    url: url,
    server: server,
    quality: csQuality(l['quality']),
    type: switch (kind) { 'M3U8' => 'hls', 'DASH' => 'dash', _ => 'mp4' },
    headers: headers,
    label: source.isEmpty || server.contains(source) || source == site ? (site == server ? null : site) : '$site · $source',
    audio: audio,
  );
}

/// An episode of an open title, by the numbers VyseTV knows it by.
typedef CsEpisode = ({int season, int episode, Map<String, Object?> raw});

/// The episodes of the open title [d], each with a season and a number (its place in the list where
/// the site gives none); null for a film.
List<CsEpisode>? csNumbered(Map<String, Object?> d) {
  final list = d['episodes'];
  if (list is! List) return null;
  final next = <String, int>{};
  return [
    for (final e in list)
      if (e is Map && e['data'] is String && (e['data'] as String).isNotEmpty)
        () {
          final season = e['season'] is num ? (e['season'] as num).toInt() : 1;
          final key = '$season|${e['dub']}';
          final n = e['episode'] is num ? (e['episode'] as num).toInt() : (next[key] ?? 0) + 1;
          next[key] = n;
          return (season: season, episode: n, raw: e.cast<String, Object?>());
        }(),
  ];
}

/// The id of an extension's own title (or episode) from its catalogues: which of its sites it is
/// on and the title's address there. What its links are asked with is read anew each time: many
/// sites change it.
@immutable
class CsOwnId {
  const CsOwnId(this.site, this.url, [this.season, this.episode]);
  final String site, url;
  final int? season, episode;

  /// `<site>|<address>` or `<site>|<address>|<season>.<episode>`, written so that no part holds a
  /// "|" or ":".
  String get text => '${Uri.encodeComponent(site)}|${Uri.encodeComponent(url)}${episode == null ? '' : '|${season ?? 1}.$episode'}';

  static CsOwnId? read(String s) {
    final p = s.split('|');
    if (p.length < 2) return null;
    try {
      final n = p.length > 2 ? RegExp(r'^(\d+)\.(\d+)$').firstMatch(p[2]) : null;
      return CsOwnId(Uri.decodeComponent(p[0]), Uri.decodeComponent(p[1]), n == null ? null : int.parse(n[1]!), n == null ? null : int.parse(n[2]!));
    } catch (_) {
      return null;
    }
  }
}
