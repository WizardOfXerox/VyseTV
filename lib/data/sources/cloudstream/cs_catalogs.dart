// CloudStream extensions' titles to browse: the rows of their main pages, their search and their
// titles' details, answered the way the plugins' catalogs are (plugins/plugin_catalogs.dart).

import '../../../core/lang.dart';
import '../plugins/js_plugins.dart';
import 'cs_find.dart';
import 'cs_host.dart';
import 'cs_repo.dart';

abstract final class CsCatalogs {
  /// Rows one extension may offer.
  static const _most = 60;

  /// A row of site [site]: the row's name, or nothing for the site's search.
  /// (The row without a name is a +, which no encoded name has.)
  static String _id(String site, String? row) => '${Uri.encodeComponent(site)}|${row == null ? '' : row.isEmpty ? '+' : Uri.encodeComponent(row)}';

  static ({String site, String? row})? _read(String id) {
    final p = id.split('|');
    if (p.length != 2) return null;
    try {
      return (site: Uri.decodeComponent(p[0]), row: p[1].isEmpty ? null : p[1] == '+' ? '' : Uri.decodeComponent(p[1]));
    } catch (_) {
      return null;
    }
  }

  /// What [open], extension [e], offers to browse.
  static List<PluginCatalog> of(PluginEntry e, CsLoaded open) {
    final sites = [for (final p in open.providers) if (!p.adult || e.isAdult) p];
    String type(CsProvider p) => csKinds(p.types).contains('movie') ? 'movie' : 'series';
    return [
      for (final p in sites) ...[
        PluginCatalog(id: _id(p.name, null), name: p.name, type: type(p), search: true, searchOnly: true),
        for (final s in p.sections)
          PluginCatalog(id: _id(p.name, s), name: s.trim().isEmpty ? p.name : sites.length > 1 ? '${p.name} · $s' : s, type: type(p)),
      ],
    ].take(_most).toList();
  }

  /// Sites that want their rows asked for one after another.
  static final _oneByOne = <String, CsTurns>{};

  static Future<CsProvider?> _site(String repo, PluginEntry e, String name) async {
    final x = await PluginRepos.csOpen(repo, e.id);
    return x.open.providers.where((p) => p.name == name && (!p.adult || e.isAdult)).firstOrNull;
  }

  /// Page [page] (from 1; 0: there is none) of catalog [c] of extension [e] of the repository at
  /// [repo]: `{metas, next?}`.
  static Future<Map<String, Object?>> page(String repo, PluginEntry e, PluginCatalog c, {required int page, String? search}) async {
    final at = _read(c.id);
    if (page < 1 || at == null || (at.row == null && search == null)) return const {'metas': []};
    final p = await _site(repo, e, at.site);
    if (p == null) return const {'metas': []};
    Future<({List<Map<String, Object?>> items, bool more})> ask() => search != null ? CsFind.search(p, search, page) : CsFind.row(p, at.row!, page);
    final r = p.oneByOne && search == null ? await (_oneByOne['${p.path}|${p.name}'] ??= CsTurns(1)).run(ask) : await ask();
    return {
      'metas': [for (final i in r.items) ?_title(p, i, e)],
      if (r.more) 'next': '${page + 1}',
    };
  }

  static bool _isShow(Object? type) => const {'TvSeries', 'Cartoon', 'Anime', 'OVA', 'AsianDrama', 'Podcast'}.contains(type);

  static Map<String, Object?>? _title(CsProvider p, Map<String, Object?> i, PluginEntry e) {
    final url = i['url'], name = i['name'];
    if (url is! String || url.isEmpty || name is! String || name.isEmpty) return null;
    if (i['type'] == 'NSFW' && !e.isAdult) return null;
    final year = i['year'];
    return {
      'id': CsOwnId(p.name, url).text,
      'type': _isShow(i['type']) ? 'series' : 'movie',
      'name': name,
      if (i['posterUrl'] is String) 'poster': i['posterUrl'],
      if (year is num) 'releaseInfo': '${year.toInt()}',
    };
  }

  /// An actor as the details pages show one: who it is, whom they play, and ([person]) whose page
  /// it opens. In an anime it is the character, with its voice under it.
  static Map<String, Object?>? _actor(Object? a) {
    if (a is! Map) return null;
    String? text(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;
    final name = text(a['name']);
    if (name == null) return null;
    final voice = a['voiceActor'] is Map ? text((a['voiceActor'] as Map)['name']) : null;
    final role = switch (a['role']) {
      'Main' => tr('Main'),
      'Supporting' => tr('Supporting'),
      'Background' => trAs('Background (a small role)', 'Background'),
      _ => null,
    };
    return {'name': name, 'character': text(a['roleString']) ?? voice ?? role ?? '', 'photo': ?text(a['image']), 'person': ?voice};
  }

  /// The YouTube video [url] is, null when it is another site's.
  static String? youtube(Object? url) => url is! String
      ? null
      : RegExp(r'(?:youtube(?:-nocookie)?\.com/(?:watch\?(?:[^#]*&)?v=|embed/|shorts/|v/)|youtu\.be/)([\w-]{11})(?![\w-])').firstMatch(url)?.group(1);

  /// Extension [e]'s title [own] ([CsOwnId]): `{meta}`, null when it gives none.
  static Future<Map<String, Object?>> meta(String repo, PluginEntry e, String own) async {
    final id = CsOwnId.read(own);
    if (id == null) return const {'meta': null};
    final p = await _site(repo, e, id.site);
    if (p == null) return const {'meta': null};
    final d = await CsFind.details(p, id.url);
    final name = d['name'];
    if (name is! String || name.isEmpty) return const {'meta': null};
    List<String> words(Object? v) => [for (final x in v is List ? v : const []) if (x is String && x.isNotEmpty) x];
    final eps = csNumbered(d);
    final seen = <String>{};
    final minutes = d['duration'], year = d['year'], score = d['score'];
    List<Map> maps(Object? v) => [for (final x in v is List ? v : const []) if (x is Map) x];
    final ids = d['syncIds'] is Map ? d['syncIds'] as Map : const {};
    final imdb = '${ids['imdb'] ?? ''}'.trim(), tmdb = int.tryParse('${ids['tmdb'] ?? ''}'.trim()) ?? 0;
    final cast = [for (final a in maps(d['actors'])) ?_actor(a)];
    final trailers = {for (final t in maps(d['trailers'])) ?youtube(t['url'])};
    final next = d['nextAiring'] is Map ? d['nextAiring'] as Map : const {};
    // (an extension's similar titles are its own site's; another site's can't be opened from here)
    final alike = [
      for (final r in maps(d['recommendations']).take(40))
        if (r['url'] != id.url && (r['apiName'] == null || r['apiName'] == p.name)) ?_title(p, r.cast<String, Object?>(), e),
    ];
    return {
      'meta': <String, Object?>{
        'id': own,
        'type': eps != null ? 'series' : 'movie',
        'name': name,
        if (d['plot'] is String) 'description': d['plot'],
        if (d['posterUrl'] is String) 'poster': d['posterUrl'],
        if (d['backgroundPosterUrl'] is String) 'background': d['backgroundPosterUrl'],
        if (d['logoUrl'] is String) 'logo': d['logoUrl'],
        if (year is num) 'releaseInfo': '${year.toInt()}',
        if (words(d['tags']) case final l when l.isNotEmpty) 'genres': l,
        if (minutes is num && minutes > 0) 'runtime': '${minutes.toInt()} min',
        if (score is num && score > 0) 'imdbRating': score.toStringAsFixed(1),
        if (RegExp(r'^tt\d{5,}$').hasMatch(imdb)) 'imdb_id': imdb,
        if (tmdb > 0) 'tmdb_id': tmdb,
        if (d['contentRating'] is String) 'certification': (d['contentRating'] as String).trim(),
        // (in the words TMDB uses, which the page knows in every language)
        if (eps != null) 'status': ?switch (d['showStatus']) { 'Ongoing' => 'Returning Series', 'Completed' => 'Ended', _ => null },
        if (cast.isNotEmpty) 'cast': [for (final c in cast) c['name']],
        if (cast.isNotEmpty) 'app_extras': {'cast': cast},
        if (trailers.isNotEmpty) 'trailers': [for (final t in trailers) {'source': t, 'type': 'Trailer'}],
        if (alike.isNotEmpty) 'recommendations': alike,
        if ((next['episode'], next['unixTime']) case (final num n, final num at) when n > 0 && at > 0)
          'nextAiring': {'episode': n.toInt(), 'at': DateTime.fromMillisecondsSinceEpoch(at.toInt() * 1000, isUtc: true).toIso8601String()},
        if (eps != null)
          'videos': [
            for (final x in eps)
              if (seen.add('${x.season}.${x.episode}')) // (dubbed and subtitled: one episode)
                {
                  'id': CsOwnId(id.site, id.url, x.season, x.episode).text,
                  'season': x.season,
                  'episode': x.episode,
                  if (x.raw['name'] is String) 'title': x.raw['name'],
                  if (x.raw['description'] is String) 'overview': x.raw['description'],
                  if (x.raw['posterUrl'] is String) 'thumbnail': x.raw['posterUrl'],
                  if (x.raw['runTime'] case final num m when m > 0) 'runtime': '${m.toInt()} min',
                  if (x.raw['date'] case final num at when at > 0) 'released': DateTime.fromMillisecondsSinceEpoch(at.toInt(), isUtc: true).toIso8601String(),
                },
          ],
      },
    };
  }
}
