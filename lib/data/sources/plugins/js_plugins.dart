// Scraper plugins: JavaScript files from a repository you add as an addon (Settings > Addons),
// each run in a sandboxed JavaScript engine to find the streams for a film or an episode. The
// app ships none. A repository answers as one addon, next to your Stremio addons
// (addons.dart); VyseTV's own sources are not touched.
//
// A repository is a `repo.json` (README.md here), a Vega provider manifest (a JSON list), or a
// scraper list (a manifest.json with a "scrapers" list of CommonJS scrapers). Its
// scripts are kept in files on each device: the addon itself, synced with your account, holds
// only the link, so another device downloads them the first time it needs them.
//
// What a script can do is only what the bridge below gives it: `http()` to fetch web pages
// (never this device's own network), `crypto.subtle` (web_crypto.dart) and plain computation.
// No files, no other apps.

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data' show BytesBuilder;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

import '../../app_settings.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_js/flutter_js.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../../core/lang.dart';
import '../../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../../core/platform/webos.dart';
import '../../../core/platform/tizen_tv.dart';
import '../../net.dart';
import '../../subtitles/subtitles.dart' show SubtitleTrack, streamSubtitle;
import '../cloudstream/cs_catalogs.dart';
import '../cloudstream/cs_files.dart';
import '../cloudstream/cs_find.dart';
import '../cloudstream/cs_host.dart';
import '../cloudstream/cs_lend.dart';
import '../cloudstream/cs_repo.dart';
import '../film_sources/common.dart';
import '../site_cookies.dart';
import 'web_crypto.dart';

const _maxPlugins = 2000;
const _maxNovelPlugins = 2000;
const _maxScript = 512 * 1024;
const _maxBody = 8 * 1024 * 1024;

/// What one answer may be for a novel plugin (it says so: `large`): some download a site's whole
/// title index to search it (NovelBin) or a whole EPUB to read a chapter from it (Bunkobon).
const _maxNovelBody = 32 * 1024 * 1024;
const _runTimeout = Duration(seconds: 40);

/// What one script may hold in memory: one that runs away is stopped, not the app.
const _memoryLimit = 96 * 1024 * 1024;

/// The same on a TV, which has little memory and shares it with its player.
const _tvMemoryLimit = 48 * 1024 * 1024;

/// Engines running at once on a TV, whatever asks for them ([_Engines]).
const _tvEngines = 2;

/// An Android TV, an Apple TV, an LG or a Samsung TV.
bool get _onTv => PlatformDetector.isTV() || LinuxTv.isTv;

/// What a script may hold in memory here.
int get _memoryHere => _onTv ? _tvMemoryLimit : _memoryLimit;

/// Global cap on concurrent QuickJS engines across all repos, searches, and catalogs so having
/// many addons/plugins installed never floods memory or OS threads on phones, desktops, or TVs.
int get _maxEngines => _onTv ? _tvEngines : math.max(2, math.min(4, Platform.numberOfProcessors ~/ 2));

/// Plugins of a repository asked at once: bounded cleanly by [_maxEngines].
int get _atOnce => _maxEngines;

/// Limits concurrent QuickJS plugin engines across all callers (streams, Home rows, Discover,
/// search, and details). Each is a QuickJS engine of its own with the plugin runtime parsed afresh;
/// queueing past [_maxEngines] prevents device lag and OOM spikes when many addons are installed.
abstract final class _Engines {
  static var _running = 0;
  static final _waiting = Queue<Completer<void>>();

  /// [start]s an engine once a slot is available, and gives its answer [limit] from then on (the
  /// wait for a turn doesn't count). Its place goes to the next one waiting when it has finished,
  /// not when its answer was given up on: it is still running then.
  static Future<T> run<T>(Future<T> Function() start, Duration limit) async {
    await _take();
    final Future<T> engine;
    try {
      engine = start();
    } catch (_) {
      _give();
      rethrow;
    }
    var gave = false;
    void giveOnce() {
      if (gave) return;
      gave = true;
      _give();
    }

    unawaited(engine.timeout(limit + const Duration(seconds: 25)).then<void>((_) {}, onError: (Object _) {}).whenComplete(giveOnce));
    return engine.timeout(limit);
  }

  static Future<void> _take() async {
    if (_running < _maxEngines) {
      _running++;
      return;
    }
    final turn = Completer<void>();
    _waiting.add(turn);
    await turn.future; // (handed on by an engine that finished)
  }

  static void _give() {
    if (_waiting.isNotEmpty) {
      _waiting.removeFirst().complete();
    } else {
      _running--;
    }
  }
}

/// Scripts downloaded at once when a repository is added or updated.
const _downloadsAtOnce = 8;

// ── repositories ──

/// A list of titles a plugin offers to browse (a Home row, a catalog on Discover, a search), as its
/// repository says (a scraper list's `catalogs`) or its script does (a Vega provider's catalog module).
@immutable
class PluginCatalog {
  const PluginCatalog({
    required this.id,
    required this.name,
    this.type = 'movie',
    this.filter,
    this.genres = const [],
    this.search = false,
    this.searchOnly = false,
    this.genreRequired = false,
  });

  /// Its id in the plugin (a Vega provider's: its place in the provider's list).
  final String id;
  final String name;

  /// What it lists, in the plugin's own word (a scraper list's "tv" means shows), as the plugin is
  /// asked for it.
  final String type;

  /// A Vega provider's: what its posts are asked for.
  final String? filter;

  /// The choices of its genre filter; [genreRequired]: it lists one genre at a time.
  final List<String> genres;
  final bool genreRequired;

  /// It takes a search ([searchOnly]: it answers only one).
  final bool search, searchOnly;

  /// What it lists in VyseTV's words: movie, series, or the plugin's own word for anything else.
  String get kind => type == 'tv' || type == 'series' || type == 'show' ? 'series' : type;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'type': type,
    'filter': ?filter,
    if (genres.isNotEmpty) 'genres': genres,
    if (search) 'search': true,
    if (searchOnly) 'searchOnly': true,
    if (genreRequired) 'genreRequired': true,
  };

  static PluginCatalog? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String || (j['id'] as String).isEmpty) return null;
    return PluginCatalog(
      id: j['id'] as String,
      name: '${j['name'] ?? j['id']}',
      type: '${j['type'] ?? 'movie'}',
      filter: j['filter'] is String ? j['filter'] as String : null,
      genres: [for (final g in j['genres'] is List ? j['genres'] as List : const []) '$g'],
      search: j['search'] == true,
      searchOnly: j['searchOnly'] == true,
      genreRequired: j['genreRequired'] == true,
    );
  }
}

/// Returns true when [text] declares 18+/NSFW/adult content metadata.
bool isAdultMetadataText(String text) {
  final low = text.toLowerCase();
  for (final root in _adultSubstrings) {
    if (low.contains(root)) return true;
  }
  return _adultWordRe.hasMatch(low);
}

const _adultSubstrings = [
  '18+',
  '+18',
  'nsfw',
  'hentai',
  'hanime',
  'pornhub',
  'porntrex',
  'eporner',
  'xvideos',
  'xhamster',
  'spankbang',
  'missav',
  'javhd',
  'javgg',
  'nhentai',
  'redtube',
  'youporn',
  'stripchat',
  'bongacams',
  'onlyfans',
  'chaturbate',
  'rule34',
];

final _adultWordRe = RegExp(
  r'(?<![a-z])(adult|adults|xxx|porn|xnxx|jav|r18|r-18|erotic|erotica|eroge|ecchi|doujin|doujinshi|beeg|tnaflix|hclips|naughty|uncensored)(?![a-z])',
);

/// How a Vega provider's script is put together now (with its catalog module), and a scraper
/// list's entry kept (with its catalogs): one from before is downloaded again.
const _catalogFormat = 2;

/// What a CloudStream repository says of an extension (cloudstream/cs_repo.dart).
@immutable
class CsFacts {
  const CsFacts({this.down = false, this.status = 1, this.hash = '', this.size = 0, this.tvTypes = const []});

  /// Its maker marked it as not working: listed, never run.
  final bool down;

  /// 1 fine, 2 slow, 3 a test version.
  final int status;

  /// Its file's SHA-256 (hex; empty: the repository gives none) and size.
  final String hash;
  final int size;

  /// CloudStream's own words for what it has.
  final List<String> tvTypes;

  Map<String, Object?> toJson() => {
    if (down) 'down': true,
    'status': status,
    if (hash.isNotEmpty) 'hash': hash,
    if (size > 0) 'size': size,
    if (tvTypes.isNotEmpty) 'tv': tvTypes,
  };

  static CsFacts? fromJson(Object? j) => j is! Map
      ? null
      : CsFacts(
          down: j['down'] == true,
          status: j['status'] is int ? j['status'] as int : 1,
          hash: '${j['hash'] ?? ''}',
          size: j['size'] is int ? j['size'] as int : 0,
          tvTypes: [for (final t in j['tv'] is List ? j['tv'] as List : const []) '$t'],
        );
}

/// A plugin as its repository lists it.
@immutable
class PluginEntry {
  const PluginEntry({
    required this.id,
    required this.name,
    required this.url,
    this.version = '',
    this.note = '',
    this.types = const ['movie', 'tv'],
    this.vega = false,
    this.scraper = false,
    this.catalogs = const [],
    this.details = false,
    this.format = 1,
    this.comic = false,
    this.novel = false,
    this.adult = false,
    this.lang = '',
    this.site = '',
    this.iconUrl = '',
    this.cs,
  });

  /// A CloudStream extension, run by the CloudStream engine (cloudstream/): asked only once you
  /// picked it, and downloaded then. Null: a plugin of any other kind.
  final CsFacts? cs;

  /// Its own id in the repository (also its file's name).
  final String id;
  final String name;

  /// Where its script comes from (a Vega provider: its folder of built modules).
  final String url;
  final String version, note;

  /// 'movie' and/or 'tv'.
  final List<String> types;

  /// A Vega provider, run on the Vega runtime (assets/plugins/vega_runtime.js).
  final bool vega;

  /// A scraper from a scraper list, run on the scraper-list adapter (assets/plugins/scraper_runtime.js).
  final bool scraper;

  /// The lists of titles it offers to browse (plugin_catalogs.dart), and whether it gives a
  /// title's details itself (else they come from TMDB, or the catalog's own copy).
  final List<PluginCatalog> catalogs;
  final bool details;

  /// How its script was put together and its entry kept ([_catalogFormat] for a Vega provider's
  /// and a scraper list's).
  final int format;

  /// It lists comics (manga), not videos: a Vega provider of type "comic", a scraper that says
  /// "manga". Its catalogs go to the Manga section, read there a chapter at a time; it is never
  /// asked for a video's streams.
  final bool comic;

  /// A Light Novel JS plugin (LNReader / Tadami contract): browsed and read in Novels, never asked
  /// for video streams.
  final bool novel;
  final bool adult;
  final String lang, site, iconUrl;

  bool get isAdult => adult || isAdultMetadataText('$id $name $note $site $url ${types.join(' ')}');

  /// Whether this plugin serves vertical short dramas (`shorts`).
  bool get isShorts =>
      types.contains('shorts') || catalogs.any((c) => c.type == 'shorts' || c.type == 'short');

  /// Whether this plugin exclusively serves `shorts` catalogs rather than films/series.
  bool get isShortsOnly =>
      isShorts &&
      ((catalogs.isNotEmpty && catalogs.every((c) => c.type == 'shorts' || c.type == 'short')) ||
          (!types.contains('movie') && !types.contains('tv') && !types.contains('anime')));

  /// Kept before its catalogs were read (an update downloads it again).
  bool get stale => (vega || scraper) && format < _catalogFormat;

  PluginEntry withCatalogs(List<PluginCatalog> catalogs, {required bool details}) => PluginEntry(
    id: id,
    name: name,
    url: url,
    version: version,
    note: note,
    types: types,
    vega: vega,
    scraper: scraper,
    catalogs: catalogs,
    details: details,
    format: format,
    comic: comic,
    novel: novel,
    adult: adult,
    lang: lang,
    site: site,
    iconUrl: iconUrl,
    cs: cs,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'version': version,
    'note': note,
    'types': types,
    if (vega) 'vega': true,
    if (scraper) 'scraper': true,
    if (catalogs.isNotEmpty) 'catalogs': [for (final c in catalogs) c.toJson()],
    if (details) 'details': true,
    if (format != 1) 'format': format,
    if (comic) 'comic': true,
    if (novel) 'novel': true,
    if (adult) 'adult': true,
    if (lang.isNotEmpty) 'lang': lang,
    if (site.isNotEmpty) 'site': site,
    if (iconUrl.isNotEmpty) 'iconUrl': iconUrl,
    'cs': ?cs?.toJson(),
  };

  static PluginEntry? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String || j['name'] is! String || j['url'] is! String) return null;
    final cs = CsFacts.fromJson(j['cs']);
    // (one of live channels alone says so: it isn't asked for a film)
    final types = cs != null && j['types'] is List ? [for (final t in j['types'] as List) '$t'] : _types(j['types']);
    return PluginEntry(
      id: j['id'] as String,
      name: j['name'] as String,
      url: j['url'] as String,
      version: '${j['version'] ?? ''}',
      note: '${j['note'] ?? ''}',
      types: types,
      vega: j['vega'] == true,
      scraper: j['scraper'] == true,
      catalogs: [for (final c in j['catalogs'] is List ? j['catalogs'] as List : const []) ?PluginCatalog.fromJson(c)],
      details: j['details'] == true,
      format: j['format'] is int ? j['format'] as int : 1,
      comic: j['comic'] == true || (j['vega'] == true && (j['note'] == 'comic' || j['note'] == 'manga')),
      novel: j['novel'] == true || j['isNovel'] == true || _hasNovelType(j['types']) || _hasNovelType(j['type']) || _hasNovelType(j['category']),
      adult: j['adult'] == true || j['nsfw'] == true,
      lang: '${j['lang'] ?? ''}',
      site: '${j['site'] ?? ''}',
      iconUrl: '${j['iconUrl'] ?? ''}',
      cs: cs,
    );
  }
}

bool _isNovelTypeToken(Object? v) {
  final s = '$v'.trim().toLowerCase();
  return s == 'novel' || s == 'lightnovel' || s == 'light_novel' || s == 'webnovel';
}

bool _hasNovelType(Object? v) {
  if (v is String) return _isNovelTypeToken(v);
  if (v is! List) return false;
  for (final e in v) {
    if (_isNovelTypeToken(e)) return true;
  }
  return false;
}

List<String> _types(Object? v) {
  final items = v is List ? v : (v is String ? <Object?>[v] : const <Object?>[]);
  final t = <String>{
    for (final raw in items)
      switch ('$raw'.trim().toLowerCase()) {
        'movie' || 'movies' => 'movie',
        'shorts' || 'short' => 'shorts',
        'tv' || 'series' || 'tvseries' || 'kdrama' => 'tv',
        'anime' || 'animemovie' || 'animeova' || 'ova' => 'anime',
        'novel' || 'lightnovel' || 'light_novel' || 'webnovel' => 'novel',
        _ => '',
      },
  }..remove('');
  return t.isEmpty ? const ['movie', 'tv'] : t.toList();
}

/// A repository as this device has it.
@immutable
class PluginRepoInfo {
  const PluginRepoInfo({required this.url, required this.name, required this.plugins});

  /// The `repo.json` (or Vega `manifest.json`) link.
  final String url;
  final String name;
  final List<PluginEntry> plugins;
}

/// The repository file is not there any more (HTTP 404 or 410): it was deleted or moved.
class RepoGone extends FormatException {
  RepoGone(String url) : super(tr('That link is gone (404): the repository file was deleted or moved.'), url);
}

/// A GitHub page link to the file becomes the link to its raw text; a bare repository link
/// means its `repo.json` on the default branch. Anything else is used as given.
String normalizeRepoUrl(String input) {
  var u = input.trim();
  final parsed = Uri.tryParse(u);
  if (parsed != null && (parsed.scheme == 'vyse' || parsed.scheme == 'vysetv') && parsed.host == 'plugin') {
    final target = (parsed.queryParameters['repo'] ?? parsed.queryParameters['url'] ?? '').trim();
    if (target.isNotEmpty) u = target;
  }
  final blob = RegExp(r'^https?://github\.com/([^/]+)/([^/]+)/blob/(.+)$').firstMatch(u);
  if (blob != null) return 'https://raw.githubusercontent.com/${blob[1]}/${blob[2]}/${blob[3]}';
  final bare = RegExp(r'^https?://github\.com/([^/]+)/([^/#?]+?)(?:\.git)?/?$').firstMatch(u);
  if (bare != null) return 'https://raw.githubusercontent.com/${bare[1]}/${bare[2]}/HEAD/repo.json';
  return u;
}

/// Whether [j] (a JSON file just read) is a plugin repository: a `repo.json` with a "plugins"
/// list, a scraper list (a "scrapers" list), a Vega manifest, or an LNReader novel plugin index.
bool isPluginRepo(Object? j) =>
    (j is Map && (j['plugins'] is List || j['scrapers'] is List || j['sources'] is List || j['items'] is List || j['pluginLists'] is List)) ||
    isCsRepo(j) ||
    (j is List && j.isNotEmpty && (_isVegaManifest(j) || _isNovelRepoList(j) || _isCloudstreamPluginList(j)));

bool _isVegaManifest(List<Object?> l) => l.every((p) => p is Map && p['value'] is String);

bool _isCloudstreamPluginList(List<Object?> l) => l.any(
      (p) =>
          p is Map &&
          _pluginUrlRaw(p) != null &&
          (p['internalName'] is String || p['tvTypes'] is List || p['apiVersion'] != null),
    );

const _cs3UnsupportedMessage =
    'Cloudstream .cs3 plugins are compiled Android Kotlin/DEX binaries and cannot run in VyseTV\'s cross-platform JavaScript runtime. Use a JS repo.json, scraper manifest, Vega, LNReader, or Stremio addon link instead.';

bool _isBinaryPluginArchive(Uri url) {
  final p = url.path.toLowerCase();
  return p.endsWith('.cs3') || p.endsWith('.apk');
}

String? _pluginUrlRaw(Map<Object?, Object?> p) {
  for (final k in const ['url', 'pluginUrl', 'sourceUrl']) {
    final v = p[k];
    if (v is String && v.trim().isNotEmpty) return v.trim();
  }
  return null;
}

String _sanitizePluginId(String raw, Uri url) {
  var id = raw.trim();
  if (id.isEmpty && url.pathSegments.isNotEmpty) {
    id = url.pathSegments.last.replaceAll(RegExp(r'\.js$', caseSensitive: false), '').trim();
  }
  return RegExp(r'^[A-Za-z0-9_.~-]{1,120}$').hasMatch(id) ? id : '';
}

bool _isNovelRepoList(List<Object?> l) => l.any(
      (p) =>
          p is Map &&
          p['id'] is String &&
          _pluginUrlRaw(p) != null &&
          (p['site'] is String || p['lang'] is String || p['isNovel'] == true || p['novel'] == true),
    );

/// The text that starts a Light Novel JS plugin's script (LNReader v3 / Tadami).
const novelMarker = '// @novel-plugin ';

String composeNovelPlugin(String id, String version, String code) =>
    '$novelMarker$id\n// @novel-version $version\n$code';

({String name, List<PluginEntry> plugins}) _parseNovelRepoList(List<Object?> list, String repoUrl) {
  final base = Uri.parse(repoUrl);
  final out = <PluginEntry>[];
  final seen = <String>{};
  for (final p in list) {
    if (p is! Map) continue;
    final rawUrl = _pluginUrlRaw(p);
    if (rawUrl == null) continue;
    // Skip Kotlin APK rows if a combined index includes legacy Android APK descriptors.
    if (p['isNovel'] == true && (p['pkg'] != null || p['apk'] != null)) continue;
    Uri? url;
    try {
      url = base.resolve(rawUrl);
    } catch (_) {
      continue;
    }
    if (url.scheme != 'https' && url.scheme != 'http') continue;
    if (url.path.toLowerCase().endsWith('.apk')) continue;
    final id = _sanitizePluginId('${p['id'] ?? ''}', url);
    if (id.isEmpty || !seen.add(id)) continue;
    final lang = '${p['lang'] ?? ''}'.trim();
    final site = '${p['site'] ?? ''}'.trim();
    final iconRaw = '${p['iconUrl'] ?? p['icon'] ?? ''}'.trim();
    var iconUrl = '';
    if (iconRaw.isNotEmpty) {
      try {
        iconUrl = '${base.resolve(iconRaw)}';
      } catch (_) {}
    }
    out.add(PluginEntry(
      id: id,
      name: '${p['name'] ?? id}'.trim().isEmpty ? id : '${p['name']}'.trim(),
      url: '$url',
      version: '${p['version'] ?? ''}'.trim(),
      note: lang.isEmpty ? site : (site.isEmpty ? lang : '$lang · $site'),
      types: const ['novel'],
      novel: true,
      adult: p['adult'] == true || p['nsfw'] == true,
      lang: lang,
      site: site,
      iconUrl: iconUrl,
    ));
    if (out.length >= _maxNovelPlugins) break;
  }
  return (name: '', plugins: out);
}

// ── scraper lists ──
// A manifest.json with a "scrapers" list: each scraper a CommonJS script (its `filename`, next to
// the manifest) whose getStreams(tmdbId, mediaType, season, episode) answers [{name, title, url,
// quality, size, headers}]. VyseTV runs it inside the scraper-list adapter
// (assets/plugins/scraper_runtime.js, after the Vega runtime: fetch, axios, cheerio, crypto-js).

/// The text that starts a scraper-list plugin's script.
const scraperMarker = '// @scraper ';

({String name, List<PluginEntry> plugins}) _parseScraperList(Map<Object?, Object?> j, String manifestUrl) {
  final base = Uri.parse(manifestUrl);
  final out = <PluginEntry>[];
  final seen = <String>{};
  for (final p in j['scrapers'] as List) {
    // (one its maker turned off is left out, as in the apps it was made for)
    if (p is! Map || p['enabled'] == false) continue;
    final rawPath = p['filename'] is String && (p['filename'] as String).trim().isNotEmpty
        ? (p['filename'] as String).trim()
        : _pluginUrlRaw(p);
    if (rawPath == null) continue;
    Uri? url;
    try {
      url = base.resolve(rawPath);
    } catch (_) {
      continue;
    }
    if (url.scheme != 'https' && url.scheme != 'http') continue;
    final id = _sanitizePluginId('${p['id'] ?? ''}', url);
    if (id.isEmpty || !seen.add(id)) continue;
    final langs = [for (final l in p['contentLanguage'] is List ? p['contentLanguage'] as List : const []) '$l'.toUpperCase()];
    final resources = [for (final r in p['resources'] is List ? p['resources'] as List : const []) r is Map ? '${r['name']}' : '$r'];
    final typeTokens = [
      for (final k in const ['supportedTypes', 'types'])
        if (p[k] is List)
          for (final t in p[k] as List) '$t'.toLowerCase(),
    ];
    final isNovel =
        p['novel'] == true ||
        p['isNovel'] == true ||
        _hasNovelType(p['supportedTypes'] ?? p['types'] ?? p['type'] ?? p['category']);
    final lang = '${p['lang'] ?? ''}'.trim().isNotEmpty
        ? '${p['lang']}'.trim()
        : (langs.isNotEmpty ? langs.join(' · ') : '');
    final site = '${p['site'] ?? ''}'.trim();
    final iconRaw = '${p['iconUrl'] ?? p['icon'] ?? ''}'.trim();
    var iconUrl = '';
    if (iconRaw.isNotEmpty) {
      try {
        iconUrl = '${base.resolve(iconRaw)}';
      } catch (_) {}
    }
    out.add(PluginEntry(
      id: id,
      name: '${p['name'] ?? id}',
      url: '$url',
      version: '${p['version'] ?? ''}',
      note: isNovel ? (lang.isEmpty ? site : (site.isEmpty ? lang : '$lang · $site')) : langs.join(' · '),
      types: isNovel ? const ['novel'] : _types(p['supportedTypes'] ?? p['types']),
      scraper: !isNovel,
      catalogs: isNovel ? const [] : _scraperCatalogs(p['catalogs']),
      details: !isNovel && resources.contains('meta'),
      format: _catalogFormat,
      comic: !isNovel && typeTokens.any((t) => t == 'manga' || t == 'comic'),
      novel: isNovel,
      adult: p['adult'] == true || p['nsfw'] == true,
      lang: lang,
      site: site,
      iconUrl: iconUrl,
    ));
    if (out.length >= _maxPlugins) break;
  }
  return (name: '${j['name'] ?? ''}'.trim(), plugins: out);
}

/// A scraper list entry's `catalogs`, written Stremio's way (`extra`: search, genre with its
/// options) or the paged way (`supportsPagination`). 40 at most.
List<PluginCatalog> _scraperCatalogs(Object? v) {
  final out = <PluginCatalog>[];
  final seen = <String>{};
  for (final c in v is List ? v : const []) {
    if (c is! Map) continue;
    final id = '${c['id'] ?? ''}'.trim();
    if (id.isEmpty || id.length > 120 || !seen.add(id)) continue;
    final extra = [for (final e in c['extra'] is List ? c['extra'] as List : const []) if (e is Map && e['name'] != null) e];
    bool has(String n) => extra.any((e) => e['name'] == n);
    bool required(String n) => extra.any((e) => e['name'] == n && e['isRequired'] == true);
    final genre = extra.where((e) => e['name'] == 'genre').firstOrNull;
    final name = '${c['name'] ?? ''}'.trim();
    out.add(PluginCatalog(
      id: id,
      name: name.isEmpty ? id : name,
      type: '${c['type'] ?? 'movie'}'.trim(),
      genres: genre != null && genre['options'] is List ? [for (final o in genre['options'] as List) '$o'] : const [],
      search: has('search'),
      searchOnly: required('search'),
      genreRequired: required('genre'),
    ));
    if (out.length >= 40) break;
  }
  return out;
}

/// A scraper's [code] as a plugin script: run in a function of its own by the scraper-list adapter,
/// which answers VyseTV's getStreams(query) with it.
String composeScraperPlugin(String id, String version, String code) =>
    '$scraperMarker$id\n// @scraper-version $version\n'
    '__scrapers.load(${jsonEncode(id)}, function (module, exports, require) {\n$code\n});\n'
    'var getStreams = __scrapers.getStreams;\n';

// ── Vega providers ──
// A Vega repository's manifest.json is a list of providers, each built into
// dist/<value>/{posts,meta,stream,episodes}.js next to it. VyseTV puts those modules together
// into one script that assets/plugins/vega_runtime.js (axios, cheerio, an adapter) runs: it
// searches the provider's site for the title, opens the page and resolves the stream.

/// Providers that are not about films and shows, or hand out torrents or live channels: left out.
const _vegaSkip = {'torrentio', 'youtube', 'durbinLive', 'liveTgTv'};

/// The text that starts a Vega plugin's script.
const vegaMarker = '// @vega-provider ';

({String name, List<PluginEntry> plugins}) _parseVegaManifest(List<Object?> list, String manifestUrl) {
  // the repository's folder: the manifest's link without its query and its file name
  final clean = manifestUrl.split(RegExp(r'[?#]')).first;
  final base = clean.substring(0, clean.lastIndexOf('/'));
  final out = <PluginEntry>[];
  final seen = <String>{};
  for (final p in list) {
    if (p is! Map || p['value'] is! String) continue;
    final value = (p['value'] as String).trim();
    if (p['disabled'] == true || _vegaSkip.contains(value) || !RegExp(r'^[A-Za-z0-9_.-]{1,60}$').hasMatch(value)) continue;
    final id = 'vega-$value';
    if (!seen.add(id)) continue;
    final kind = '${p['type'] ?? ''}';
    out.add(
      PluginEntry(
        id: id,
        name: '${p['display_name'] ?? value}',
        url: '$base/dist/$value',
        version: '${p['version'] ?? ''}',
        note: kind,
        vega: true,
        format: _catalogFormat,
        comic: kind == 'comic' || kind == 'manga',
        adult: p['adult'] == true || p['nsfw'] == true,
      ),
    );
    if (out.length >= _maxPlugins) break;
  }
  return (name: 'Vega providers', plugins: out);
}

/// The script of the Vega provider whose built modules are at [distUrl] (`…/dist/<value>`):
/// posts, meta and stream are needed; episodes and catalog (its lists to browse) are optional.
/// [fetch] downloads one file.
Future<String> composeVegaPlugin(String distUrl, String version, Future<String> Function(String url) fetch) async {
  final value = distUrl.substring(distUrl.lastIndexOf('/') + 1);
  final base = distUrl.substring(0, distUrl.length - '/dist/$value'.length);
  final b = StringBuffer('$vegaMarker$value\n// @vega-version $version\n__vega.source(${jsonEncode(base)}, ${jsonEncode(value)});\n');
  const modules = ['posts', 'meta', 'stream', 'episodes', 'catalog'];
  // (all at once; episodes and catalog may be missing)
  final codes = await Future.wait([
    for (final m in modules)
      fetch('$distUrl/$m.js').then<String?>((c) => c, onError: (Object e) {
        if ((m == 'episodes' || m == 'catalog') && e is HttpError && e.status == 404) return null;
        throw e;
      }),
  ]);
  for (final (i, m) in modules.indexed) {
    if (codes[i] case final code?) b.write('__vega.module(${jsonEncode(m)}, function (exports, module, require, __awaiter, providerGlobal) {\n$code\n});\n');
  }
  return b.toString();
}

/// A repository file: `{"name": "…", "plugins": [{"id","name","url","version","note","types"}]}`
/// (each `url` may be relative to the file), or a Vega manifest.
({String name, List<PluginEntry> plugins}) parseRepoFile(String text, String repoUrl) {
  final Object? j;
  try {
    j = jsonDecode(text);
  } catch (_) {
    throw FormatException(tr('That link is not a JSON file.'));
  }
  if (j is List) {
    if (_isVegaManifest(j)) return _parseVegaManifest(j, repoUrl);
    if (_isNovelRepoList(j)) return _parseNovelRepoList(j, repoUrl);
    if (_isCloudstreamPluginList(j)) return _parsePluginEntries(j, repoUrl, '');
    throw FormatException(tr('Not a supported plugin list.'));
  }
  if (j is Map && j['plugins'] is! List && j['scrapers'] is List) return _parseScraperList(j, repoUrl);
  // a "plugins" list written as a scraper list (each entry a `filename`, no `url`), as
  // WizardOfXerox's VyseTV-Extensions writes its All Scrapers bundle: read as the scraper list it is
  if (j is Map && j['plugins'] is List) {
    final entries = (j['plugins'] as List).whereType<Map<Object?, Object?>>();
    if (entries.isNotEmpty && entries.every((p) => p['url'] is! String && p['filename'] is String)) {
      return _parseScraperList({...j, 'scrapers': j['plugins']}, repoUrl);
    }
  }
  final rawList = j is Map
      ? (j['plugins'] is List
            ? j['plugins'] as List
            : (j['sources'] is List
                  ? j['sources'] as List
                  : (j['items'] is List ? j['items'] as List : null)))
      : null;
  if (j is! Map || rawList == null) throw FormatException(tr('Not a plugin repository: it has no "plugins" list.'));
  return _parsePluginEntries(rawList, repoUrl, '${j['name'] ?? ''}'.trim());
}

({String name, List<PluginEntry> plugins}) _parsePluginEntries(List<Object?> rawList, String repoUrl, String repoName) {
  final base = Uri.parse(repoUrl);
  final out = <PluginEntry>[];
  final seen = <String>{};
  var skippedCs3 = 0;
  for (final p in rawList) {
    if (p is! Map) continue;
    final rawUrl = _pluginUrlRaw(p);
    if (rawUrl == null) continue;
    final isNovel =
        p['novel'] == true ||
        p['isNovel'] == true ||
        _hasNovelType(p['types']) ||
        _hasNovelType(p['type']) ||
        _hasNovelType(p['category']);
    if (isNovel && (p['pkg'] != null || p['apk'] != null)) continue;
    Uri? url;
    try {
      url = base.resolve(rawUrl);
    } catch (_) {
      continue;
    }
    if (url.scheme != 'https' && url.scheme != 'http') continue;
    if (_isBinaryPluginArchive(url)) {
      if (url.path.toLowerCase().endsWith('.cs3')) skippedCs3++;
      continue;
    }
    final rawId = '${p['id'] ?? p['internalName'] ?? ''}'.trim();
    final id = _sanitizePluginId(rawId, url);
    if (id.isEmpty || !seen.add(id)) continue;
    final lang = '${p['lang'] ?? p['language'] ?? ''}'.trim();
    final site = '${p['site'] ?? ''}'.trim();
    final iconRaw = '${p['iconUrl'] ?? p['icon'] ?? ''}'.trim();
    var iconUrl = '';
    if (iconRaw.isNotEmpty) {
      try {
        iconUrl = '${base.resolve(iconRaw)}';
      } catch (_) {}
    }
    out.add(PluginEntry(
      id: id,
      name: '${p['name'] ?? id}'.trim().isEmpty ? id : '${p['name']}'.trim(),
      url: '$url',
      version: '${p['version'] ?? ''}'.trim(),
      note: '${p['note'] ?? ''}',
      types: isNovel ? const ['novel'] : _types(p['types'] ?? p['tvTypes'] ?? p['type']),
      novel: isNovel,
      adult: p['adult'] == true || p['nsfw'] == true,
      lang: lang,
      site: site,
      iconUrl: iconUrl,
    ));
    if (out.length >= _maxPlugins) break;
  }
  if (out.isEmpty && skippedCs3 > 0) {
    throw const FormatException(_cs3UnsupportedMessage);
  }
  return (name: repoName, plugins: out);
}

/// [parseRepoFile], and a CloudStream repository's file too, whose plugin lists are read as well.
Future<({String name, List<PluginEntry> plugins})> readRepoFile(String text, String repoUrl) async {
  Object? j;
  try {
    j = jsonDecode(text);
  } catch (_) {}
  return j is Map && isCsRepo(j)
      ? readCsRepo(j, repoUrl, (url) => fetchText(url, timeout: const Duration(seconds: 30)))
      : parseRepoFile(text, repoUrl);
}

/// What the plugins said on their runs (their console.log lines, errors, timeouts), newest last:
/// a TV's Android log can't be read, so Settings > Addons shows it.
abstract final class PluginLog {
  static final lines = ValueNotifier<List<String>>(const []);
  static const _max = 300;

  static void add(String source, List<String> entries) {
    if (entries.isEmpty) return;
    final t = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final stamp = '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
    final tag = source.isEmpty ? '' : '[$source] ';
    final next = [...lines.value, for (final e in entries) '$stamp $tag$e'];
    lines.value = next.length > _max ? next.sublist(next.length - _max) : next;
    if (kDebugMode) {
      for (final e in entries) {
        debugPrint('[plugin${source.isEmpty ? '' : ' $source'}] $e');
      }
    }
  }

  static void clear() => lines.value = const [];
}

/// The plugins of one repository looking for one title: what they found so far, and all of it.
class _Run {
  final at = DateTime.now();
  final hits = ValueNotifier<List<PluginHit>>(const []);
  late final Future<List<PluginHit>> done;

  /// Who waits for it: once everyone has left (the sources screen closed), [left] completes and
  /// what still looks stops.
  var waiting = 0;
  var over = false;
  final left = Completer<void>();
}

/// A stream a plugin found.
@immutable
class PluginHit {
  const PluginHit(this.plugin, this.stream, [this.index = 0]);
  final PluginEntry plugin;
  final FoundStream stream;

  /// Its place among what its plugin found (from 0).
  final int index;
}

/// Which plugin found a stream, and which of its links it was: how a watch party's guest finds
/// the same one on their own device. The host's link is never shared: a plugin's links are often
/// only good for whoever asked, so each guest runs the host's plugin and plays their own.
@immutable
class PluginRef {
  const PluginRef({
    required this.repo,
    required this.id,
    required this.name,
    this.server = '',
    this.quality = '',
    this.label = '',
    this.audio = '',
    this.type = '',
    this.host = '',
    this.index = 0,
    this.cs = false,
  });

  factory PluginRef.of(String repo, PluginHit h) {
    final s = h.stream, label = s.label?.trim() ?? '';
    return PluginRef(
      repo: repo,
      id: h.plugin.id,
      name: h.plugin.name,
      server: s.server,
      quality: s.quality,
      // (as it travels: the host's and a guest's are the same)
      label: label.length > 200 ? label.substring(0, 200) : label,
      audio: s.audio ?? '',
      type: s.type,
      host: Uri.tryParse(s.url)?.host ?? '',
      index: h.index,
      cs: h.plugin.cs != null,
    );
  }

  /// The repository's link, the plugin's id in it, and its name.
  final String repo, id, name;

  /// What the plugin said of the link: its server, quality, label, language and kind (hls, dash,
  /// mp4), and the site it was on.
  final String server, quality, label, audio, type, host;

  /// Its place among what the plugin found.
  final int index;

  /// It is a CloudStream extension's: only a device with that engine finds it again.
  final bool cs;

  /// The same link of the same plugin, whichever device found it.
  String get key => '$repo#$id#$index|$server|$quality|$label|$audio';

  Map<String, Object?> toJson() => {
    'repo': repo,
    'id': id,
    'name': name,
    'server': server,
    'quality': quality,
    'label': label.length > 200 ? label.substring(0, 200) : label,
    'audio': audio,
    'type': type,
    'host': host,
    'index': index,
    if (cs) 'cs': true,
  };

  /// Null unless it names a repository (a web link) and a plugin.
  static PluginRef? fromJson(Object? j) {
    if (j is! Map || j['repo'] is! String || j['id'] is! String) return null;
    final repo = j['repo'] as String, u = Uri.tryParse(repo);
    if (u == null || !(u.scheme == 'https' || u.scheme == 'http') || u.host.isEmpty) return null;
    String s(String k) => j[k] is String ? j[k] as String : '';
    final name = s('name').trim().isEmpty ? j['id'] as String : s('name').trim();
    return PluginRef(
      repo: repo,
      id: j['id'] as String,
      name: name.length > 60 ? '${name.substring(0, 60)}…' : name,
      server: s('server'),
      quality: s('quality'),
      label: s('label'),
      audio: s('audio'),
      type: s('type'),
      host: s('host'),
      index: j['index'] is num ? (j['index'] as num).toInt() : 0,
      cs: j['cs'] == true,
    );
  }
}

/// [hits] (found on this device) ordered by how alike each is to [ref]'s link: the same plugin,
/// then the same language, label, server, quality, kind and site, as many as can be; then the
/// nearest place in the plugin's list.
List<PluginHit> closestHits(PluginRef ref, List<PluginHit> hits) {
  String n(String? s) => (s ?? '').trim().toLowerCase();
  int score(PluginHit h) {
    final s = h.stream;
    return (h.plugin.id == ref.id ? 64 : 0) +
        (n(s.audio) == n(ref.audio) ? 32 : 0) +
        (n(s.label) == n(ref.label) ? 16 : 0) +
        (n(s.server) == n(ref.server) ? 8 : 0) +
        (n(s.quality) == n(ref.quality) ? 4 : 0) +
        (s.type == ref.type ? 2 : 0) +
        (ref.host.isNotEmpty && Uri.tryParse(s.url)?.host == ref.host ? 1 : 0);
  }

  final scored = [for (final h in hits) (h: h, score: score(h), gap: (h.index - ref.index).abs())];
  scored.sort((a, b) => a.score != b.score ? b.score - a.score : a.gap - b.gap);
  return [for (final x in scored) x.h];
}

/// The repositories on this device: their lists and scripts, in files of their own.
abstract final class PluginRepos {
  /// Where a test keeps them (the app: its support folder).
  @visibleForTesting
  static Directory? debugDir;

  /// Forgets what was read (a test's next repository starts afresh).
  @visibleForTesting
  static void debugReset() {
    _info.clear();
    _scripts.clear();
    _found.clear();
    _failures.clear();
    _listed.clear();
    PluginLog.clear();
  }

  static final _info = <String, PluginRepoInfo?>{};
  static final _scripts = <String, String>{};
  static final _busy = <String, Future<PluginRepoInfo>>{};

  /// Repositories read for a watch party's host's plugin that aren't installed here: their lists,
  /// kept in memory only (never added to your addons, nothing saved).
  static final _listed = <String, Future<PluginRepoInfo>>{};

  static Future<Directory> _dir(String url) async {
    final root = debugDir ?? Directory('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}plugins');
    return Directory('${root.path}${Platform.pathSeparator}${repoKey(url)}');
  }

  /// A short, stable id for a repository's link (not `hashCode`, which differs from run to run).
  static String repoKey(String url) {
    var h = 0x811c9dc5;
    for (final c in utf8.encode(url)) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(36);
  }

  /// What this device has of the repository at [url]; null when nothing (not downloaded here yet).
  static Future<PluginRepoInfo?> local(String url) async {
    if (_info.containsKey(url)) return _info[url];
    PluginRepoInfo? info;
    try {
      final f = File('${(await _dir(url)).path}${Platform.pathSeparator}index.json');
      if (f.existsSync()) {
        final j = jsonDecode(await f.readAsString());
        if (j is Map && j['plugins'] is List) {
          info = PluginRepoInfo(url: url, name: '${j['name'] ?? ''}', plugins: [for (final p in j['plugins'] as List) ?PluginEntry.fromJson(p)]);
        }
      }
    } catch (_) {}
    return _info[url] = info;
  }

  /// What an update does with a repository's plugins: the ones still at the same version are kept
  /// as they are, the new and changed ones are downloaded, the ones it no longer lists are dropped.
  @visibleForTesting
  static ({List<String> keep, List<String> fetch, List<String> drop}) planUpdate(List<PluginEntry> installed, List<PluginEntry> listed) {
    final have = {for (final p in installed) p.id: p};
    final keep = <String>[], fetch = <String>[];
    for (final e in listed) {
      final h = have[e.id];
      // (a plugin with no version can't be told from its update: it is always downloaded again; nor
      // can one whose script was put together an older way)
      if (h != null && e.version.isNotEmpty && h.version == e.version && h.url == e.url && h.format == e.format) {
        keep.add(e.id);
      } else {
        fetch.add(e.id);
      }
    }
    final listedIds = {for (final e in listed) e.id};
    return (keep: keep, fetch: fetch, drop: [for (final p in installed) if (!listedIds.contains(p.id)) p.id]);
  }

  /// A repository's scripts being downloaded: how many of how many (Settings shows it).
  static final installing = ValueNotifier<({String url, int done, int total})?>(null);

  /// Reads the repository at [url] ([text]: its file, when already read) and keeps its plugins on
  /// this device: only the new ones and those whose version changed are downloaded. Throws a
  /// message fit to show.
  static Future<PluginRepoInfo> install(String url, {String? text}) => _busy[url] ??= () async {
    try {
      return await _install(url, text);
    } finally {
      unawaited(_busy.remove(url));
    }
  }();

  static Future<({String name, List<PluginEntry> plugins})> _parseRepoOrPluginLists(String text, String repoUrl) async {
    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      throw const FormatException('That link is not a JSON file.');
    }
    if (decoded is Map &&
        decoded['pluginLists'] is List &&
        decoded['plugins'] is! List &&
        decoded['scrapers'] is! List &&
        decoded['sources'] is! List &&
        decoded['items'] is! List) {
      final base = Uri.parse(repoUrl);
      final combined = <PluginEntry>[];
      final seen = <String>{};
      var sawCs3Only = false;
      Object? lastErr;
      for (final raw in (decoded['pluginLists'] as List).take(12)) {
        if (raw is! String || raw.trim().isEmpty) continue;
        Uri subUri;
        try {
          subUri = base.resolve(raw.trim());
        } catch (_) {
          continue;
        }
        if (subUri.scheme != 'https' && subUri.scheme != 'http') continue;
        try {
          final subText = await _readSourceText('$subUri');
          final subParsed = parseRepoFile(subText, '$subUri');
          for (final entry in subParsed.plugins) {
            if (seen.add(entry.id)) combined.add(entry);
          }
        } on FormatException catch (e) {
          if (e.message == _cs3UnsupportedMessage) {
            sawCs3Only = true;
          } else {
            lastErr = e;
          }
        } catch (e) {
          lastErr = e;
        }
      }
      if (combined.isEmpty && sawCs3Only) {
        throw const FormatException(_cs3UnsupportedMessage);
      }
      if (combined.isEmpty && lastErr != null) {
        throw FormatException('Could not read plugin sub-lists ($lastErr).');
      }
      return (name: '${decoded['name'] ?? ''}'.trim(), plugins: combined);
    }
    return parseRepoFile(text, repoUrl);
  }

  static Future<PluginRepoInfo> _install(String url, String? text) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.scheme == 'https' || uri.scheme == 'http') || uri.host.isEmpty) {
      throw FormatException(tr('Paste a link starting with https://'));
    }
    if (text == null) {
      try {
        text = await _readSourceText(url);
      } catch (e) {
        if (e is HttpError && (e.status == 404 || e.status == 410)) throw RepoGone(url);
        throw FormatException(tr('Could not open that link ({e}).', {'e': e}));
      }
    }
    final parsed = await readRepoFile(text, url);
    if (parsed.plugins.isEmpty) throw FormatException(tr('That repository lists no plugins.'));
    final old = await local(url);
    final plan = planUpdate(old?.plugins ?? const [], parsed.plugins);
    final dir = await _dir(url);
    dir.createSync(recursive: true);
    File file(PluginEntry e) => File('${dir.path}${Platform.pathSeparator}${e.id}.js');
    final entries = parsed.plugins;
    final had = {for (final p in old?.plugins ?? const <PluginEntry>[]) p.id: p};
    // the ones still at the same version are kept (a Vega provider with the catalogs read when it
    // came down); novel plugins download lazily on first use unless already cached locally and bumped.
    final got = <PluginEntry?>[
      for (final e in entries)
        // (a CloudStream extension comes down when it is first used; what is known of its rows stays)
        if (e.cs != null)
          e.withCatalogs(had[e.id]?.catalogs ?? const [], details: true)
        else if (plan.keep.contains(e.id) && file(e).existsSync())
          e.vega && had[e.id] != null ? e.withCatalogs(had[e.id]!.catalogs, details: had[e.id]!.details) : e
        else if (e.novel && !file(e).existsSync())
          e
        else
          null,
    ];
    final todo = [for (var i = 0; i < entries.length; i++) if (got[i] == null) i];
    var next = 0, done = 0;
    installing.value = (url: url, done: 0, total: todo.length);
    Future<void> worker() async {
      while (next < todo.length) {
        final i = todo[next++];
        final e = entries[i];
        try {
          final code = await _download(e);
          if (code.length <= _maxScript) {
            await file(e).writeAsString(code);
            _scripts.remove('$url#${e.id}');
            got[i] = e.vega ? await _describeVega(e, code) : e;
          }
        } catch (_) {
          // a script that can't be downloaded now keeps the copy this device has
          if (file(e).existsSync()) got[i] = old?.plugins.where((p) => p.id == e.id).firstOrNull ?? e;
        }
        installing.value = (url: url, done: ++done, total: todo.length);
      }
    }

    try {
      await Future.wait([for (var w = 0; w < _downloadsAtOnce; w++) worker()]);
    } finally {
      installing.value = null;
    }
    final kept = [for (final e in got) ?e];
    if (kept.isEmpty && !entries.every((e) => e.novel)) {
      throw FormatException(tr("None of the repository's scripts could be downloaded."));
    }
    final finalList = [for (var i = 0; i < entries.length; i++) got[i] ?? (entries[i].novel ? entries[i] : null)].whereType<PluginEntry>().toList();
    if (finalList.isEmpty) throw FormatException(tr("None of the repository's scripts could be downloaded."));
    if (entries.any((e) => e.cs != null)) await CsFiles.tidy(dir, finalList);
    for (final id in plan.drop) {
      try {
        File('${dir.path}${Platform.pathSeparator}$id.js').deleteSync();
      } catch (_) {}
      try {
        File('${dir.path}${Platform.pathSeparator}${id}_storage.json').deleteSync();
      } catch (_) {}
      _scripts.remove('$url#$id');
    }
    final info = PluginRepoInfo(url: url, name: parsed.name.isEmpty ? uri.host : parsed.name, plugins: finalList);
    await _keep(info);
    _listed.remove(url);
    _found.removeWhere((k, _) => k.startsWith('$url|'));
    return info;
  }

  /// Takes the repository's scripts off this device.
  static Future<void> remove(String url) async {
    _info.remove(url);
    _scripts.removeWhere((k, _) => k.startsWith('$url#'));
    _found.removeWhere((k, _) => k.startsWith('$url|'));
    try {
      final d = await _dir(url);
      await CsFiles.release(d);
      if (d.existsSync()) d.deleteSync(recursive: true);
    } catch (_) {}
  }

  /// CloudStream extension [p]'s file on this device, downloaded and checked first when need be;
  /// with another device's engine, what stands for the one there.
  static Future<String> csFile(String url, PluginEntry p) async => CsHost.borrowed ? CsBorrow.path(url, p.id) : CsFiles.get(await _dir(url), p);

  /// CloudStream extension [id] of the repository at [url], opened: its entry and its sites. With
  /// [describe], the rows its main pages have are kept as its catalogs.
  static Future<({PluginEntry entry, CsLoaded open})> csOpen(String url, String id, {bool describe = false}) async {
    var info = await local(url) ?? await install(url);
    var p = info.plugins.where((x) => x.id == id).firstOrNull;
    if (p == null || p.cs == null) throw StateError(tr('the repository no longer has that plugin'));
    final open = await CsHost.open(await csFile(url, p), name: p.name, url: p.url);
    if (describe) {
      p = p.withCatalogs(CsCatalogs.of(p, open), details: true);
      final entry = p;
      info = await local(url) ?? info;
      await _keep(PluginRepoInfo(url: url, name: info.name, plugins: [for (final x in info.plugins) x.id == id ? entry : x]));
    }
    return (entry: p, open: open);
  }

  /// Has the engine open what is [picked] of the CloudStream repository at [url] and may have a film
  /// ([tv]: a show; [anime]: an anime), so that a search about to come finds them open.
  static Future<void> csWarm(String url, List<String> picked, {required bool tv, required bool anime}) async {
    if (!CsHost.ready || CsHost.borrowed || picked.isEmpty) return;
    final info = await local(url);
    await Future.wait([
      for (final p in info?.plugins ?? const <PluginEntry>[])
        if (p.cs != null && !p.cs!.down && picked.contains(p.id) && p.types.contains(tv ? 'tv' : 'movie') && (anime || !p.types.contains('anime')))
          () async {
            try {
              await CsHost.open(await csFile(url, p), name: p.name, url: p.url);
            } catch (_) {} // (the search says what is wrong with it)
          }(),
    ]);
  }

  static Future<void> _keep(PluginRepoInfo info) async {
    final dir = await _dir(info.url);
    dir.createSync(recursive: true);
    await File('${dir.path}${Platform.pathSeparator}index.json').writeAsString(jsonEncode({
      'url': info.url,
      'name': info.name,
      'plugins': [for (final p in info.plugins) p.toJson()],
    }));
    _info[info.url] = info;
  }

  /// A plugin's script: from memory, else its file. [fetch]: one this device doesn't have is
  /// downloaded and kept in memory only (a watch party's host's plugin, see [findFor]).
  static Future<String?> _script(String url, PluginEntry p, {bool fetch = false}) async {
    final key = '$url#${p.id}';
    if (_scripts[key] case final s?) return s;
    try {
      final d = await _dir(url);
      final f = File('${d.path}${Platform.pathSeparator}${p.id}.js');
      if (f.existsSync()) {
        var code = await f.readAsString();
        if (p.novel && !code.startsWith(novelMarker)) {
          code = composeNovelPlugin(p.id, p.version, code);
        }
        return _scripts[key] = code;
      }
      if ((!fetch && !p.novel) || _plainlyLocal(Uri.parse(p.url))) return null;
      final code = await _download(p);
      if (code.length > _maxScript) return null;
      if (p.novel) {
        try {
          d.createSync(recursive: true);
          await f.writeAsString(code);
        } catch (_) {}
      }
      return _scripts[key] = code;
    } catch (_) {
      return null;
    }
  }

  static Future<File> _storageFile(String url, String id) async {
    final d = await _dir(url);
    return File('${d.path}${Platform.pathSeparator}${id}_storage.json');
  }

  static final _storageQueues = <String, Future<void>>{};

  static Future<Map<String, String>> _readStorage(String url, String id) async {
    final pending = _storageQueues['$url#$id'];
    if (pending != null) await pending.catchError((Object _) {});
    try {
      final f = await _storageFile(url, id);
      if (!f.existsSync()) return {};
      final raw = jsonDecode(await f.readAsString());
      if (raw is! Map) return {};
      return {for (final e in raw.entries) '${e.key}': '${e.value}'};
    } catch (_) {
      return {};
    }
  }

  static Future<void> _writeStorage(String url, String id, Map<String, String> data) {
    final k = '$url#$id';
    final next = (_storageQueues[k] ?? Future<void>.value()).then((_) async {
      try {
        final f = await _storageFile(url, id);
        f.parent.createSync(recursive: true);
        await f.writeAsString(jsonEncode(data));
      } catch (_) {}
    });
    _storageQueues[k] = next;
    return next.whenComplete(() {
      if (identical(_storageQueues[k], next)) _storageQueues.remove(k);
    });
  }

  /// Plugin [id] of the repository at [url] asked [entry] ([args]: a page of one of its catalogs, a
  /// title's details): its answer. The repository is downloaded first when this device doesn't
  /// have it (an addon synced from another device). Throws when it fails.
  static Future<Object?> ask(String url, String id, String entry, Map<String, Object?> args) async {
    var info = await local(url) ?? await install(url);
    var p = info.plugins.where((x) => x.id == id).firstOrNull;
    if (p == null) {
      // (the repository may have it since the copy here was read)
      info = await install(url);
      p = info.plugins.where((x) => x.id == id).firstOrNull;
    }
    if (p == null) throw StateError(tr('the repository no longer has that plugin'));
    final plugin = p;
    final code = await _script(url, plugin, fetch: true);
    if (code == null) throw StateError(tr("the plugin's script isn't on this device"));
    final initialStorage = plugin.novel ? await _readStorage(url, plugin.id) : null;
    return callPlugin(
      code,
      entry,
      args,
      name: plugin.name,
      storage: initialStorage,
      onStorageChanged: plugin.novel ? (updated) => unawaited(_writeStorage(url, plugin.id, updated)) : null,
    );
  }

  /// A Vega provider's lists to browse, read from its catalog module ([code]: its script) in an
  /// engine of its own, without the runtime (its catalog module is plain data).
  static Future<PluginEntry> _describeVega(PluginEntry e, String code) async {
    try {
      final r = await callPlugin('$_describeStub\n$code', '__vyseDescribe', const {}, name: e.name, bare: true);
      if (r is! Map) return e;
      List<({String title, String filter})> list(Object? v) => [
        for (final x in v is List ? v : const [])
          if (x is Map && x['title'] is String && (x['title'] as String).trim().isNotEmpty) (title: (x['title'] as String).trim(), filter: '${x['filter'] ?? ''}'),
      ];
      final cats = list(r['catalogs']), genres = list(r['genres']);
      String kind(String title) {
        final t = title.toLowerCase();
        if (RegExp(r'\b(movies?|films?)\b').hasMatch(t)) return 'movie';
        if (RegExp(r'\b(series|shows?|tv|seasons?|dramas?|anime|web)\b').hasMatch(t)) return 'series';
        return 'movie';
      }

      // (a comic provider's lists are comics, whatever they are called)
      return e.withCatalogs([
        for (final (i, c) in cats.take(30).indexed) PluginCatalog(id: 'c$i', name: c.title, type: e.comic ? 'comic' : kind(c.title), filter: c.filter),
        if (genres.isNotEmpty) PluginCatalog(id: 'genre', name: 'Genres', type: e.comic ? 'comic' : 'movie', genres: [for (final g in genres.take(60)) g.title], genreRequired: true),
        if (r['search'] == true) PluginCatalog(id: 'search', name: 'Search', type: e.comic ? 'comic' : 'movie', search: true, searchOnly: true),
      ], details: r['meta'] == true);
    } catch (_) {
      return e; // (it still finds streams)
    }
  }

  /// A plugin's script, from where its repository says.
  static Future<String> _readSourceText(String url) =>
      fetchText(url, timeout: const Duration(seconds: 20));

  static Future<String> _download(PluginEntry e) async => e.vega
      ? await composeVegaPlugin(e.url, e.version, _readSourceText)
      : e.scraper
      ? composeScraperPlugin(e.id, e.version, await _readSourceText(e.url))
      : e.novel
      ? composeNovelPlugin(e.id, e.version, await _readSourceText(e.url))
      : await _readSourceText(e.url);

  /// The repository at [url] as its file lists it today, read once and kept in memory: one that
  /// isn't installed here, or whose copy here lacks a plugin.
  static Future<PluginRepoInfo> _listing(String url) {
    final f = _listed[url] ??= () async {
      final uri = Uri.tryParse(url);
      // (a link someone else sent, the host of a watch party: never this device's own network)
      if (uri == null || !(uri.scheme == 'https' || uri.scheme == 'http') || _plainlyLocal(uri)) throw FormatException(tr('Not a web link.'));
      final parsed = await readRepoFile(await fetchText(url, timeout: const Duration(seconds: 20)), url);
      return PluginRepoInfo(url: url, name: parsed.name.isEmpty ? uri.host : parsed.name, plugins: parsed.plugins);
    }();
    // (one that couldn't be read is read again next time)
    unawaited(f.then<void>((_) {}, onError: (Object _) {
      if (_listed[url] == f) _listed.remove(url);
    }));
    return f;
  }

  /// What each plugin found for a title, kept a few minutes (the sources screen opened again,
  /// the next episode's source looked for).
  static final _found = <String, _Run>{};

  /// How many times in a row each plugin failed (an error, no answer in time): one that keeps
  /// failing (its site is gone) is asked after the rest.
  static final _failures = <String, int>{};

  /// Every plugin of the repository at [url] asked for [query] (the plugin contract's query:
  /// README.md), [_atOnce] at a time; what they found, in the repository's order. [onSome] hears
  /// what has been found so far each time a plugin finds something, so a slow one holds nothing
  /// up. Downloads the repository first when this device doesn't have it (an addon synced from
  /// another device).
  /// An 18+ plugin is asked only when it is one of [adultOn], those you turned on; a CloudStream
  /// extension only when it is one of [picked]. [stop]: whoever asked has left.
  static Future<List<PluginHit>> find(
    String url,
    Map<String, Object?> query, {
    List<String> adultOn = const [],
    List<String> picked = const [],
    Set<String> disabled = const {},
    void Function(List<PluginHit> soFar)? onSome,
    Future<void>? stop,
  }) {
    final skipKey = disabled.isEmpty ? '' : '|off:${([...disabled]..sort()).join(',')}';
    return _cached(
      '$url|${adultOn.join(',')}|${picked.join(',')}$skipKey|${jsonEncode(query)}',
      (run) => _find(url, query, run.hits, adultOn: adultOn, picked: picked, disabled: disabled, stop: run.left.future),
      onSome,
      stop: stop,
    );
  }

  /// A watch party's guest: the host's plugin [only] of the repository at [url] asked for [query]
  /// on this device; or, with [except], the repository's other plugins, a few at a time until one
  /// finds something. The repository needn't be one of your addons: its list and the scripts
  /// asked for are fetched and kept in memory, never installed. (A CloudStream extension is asked
  /// only when it is one of [picked].)
  static Future<List<PluginHit>> findFor(String url, Map<String, Object?> query, {String? only, String? except, List<String> picked = const []}) => _cached(
    '$url|${only ?? ''}|${except ?? ''}|${picked.join(',')}|${jsonEncode(query)}',
    (run) => _find(url, query, run.hits, only: only, except: except, picked: picked, borrow: true, untilFound: except != null, stop: run.left.future),
    null,
  );

  static Future<List<PluginHit>> _cached(
    String key,
    Future<List<PluginHit>> Function(_Run run) start,
    void Function(List<PluginHit> soFar)? onSome, {
    Future<void>? stop,
  }) async {
    final now = DateTime.now();
    _found.removeWhere((_, v) => now.difference(v.at) >= const Duration(minutes: 10));
    final had = _found[key];
    final _Run run;
    if (had != null && now.difference(had.at) < const Duration(minutes: 10)) {
      run = had;
    } else {
      run = _found[key] = _Run();
      run.done = start(run);
      // (nothing found, or it failed: asked again next time)
      unawaited(run.done.then((l) {
        if (l.isEmpty && _found[key] == run) _found.remove(key);
      }, onError: (Object _) {
        if (_found[key] == run) _found.remove(key);
      }));
    }
    run.waiting++;
    unawaited(stop?.then((_) {
      if (--run.waiting > 0 || run.left.isCompleted) return;
      // (stopped before it had looked everywhere: the next one to ask starts over)
      if (!run.over && _found[key] == run) _found.remove(key);
      run.left.complete();
    }));
    unawaited(run.done.then<void>((_) => run.over = true, onError: (Object _) => run.over = true));
    if (onSome == null) return run.done;
    void tell() => onSome(run.hits.value);
    if (run.hits.value.isNotEmpty) tell();
    run.hits.addListener(tell);
    try {
      return await run.done;
    } finally {
      run.hits.removeListener(tell);
    }
  }

  /// [borrow]: a repository (or a plugin) this device doesn't have is read and run from memory
  /// rather than installed. [untilFound]: no more plugins are started once one has found something.
  static Future<List<PluginHit>> _find(
    String url,
    Map<String, Object?> query,
    ValueNotifier<List<PluginHit>> soFar, {
    String? only,
    String? except,
    Set<String> disabled = const {},
    List<String> adultOn = const [],
    List<String> picked = const [],
    bool borrow = false,
    bool untilFound = false,
    Future<void>? stop,
  }) async {
    var stopped = false;
    unawaited(stop?.then((_) => stopped = true));
    var info = await local(url);
    if (borrow && (info == null || (only != null && !info.plugins.any((p) => p.id == only)))) {
      info = await _listing(url);
    }
    info ??= await install(url);
    final tv = query['isTv'] == true;
    final shorts = query['isShorts'] == true || '${query['type'] ?? ''}'.toLowerCase() == 'shorts';
    // (a comic's plugin is never asked for a video: its "streams" are a chapter's pages; it is
    // asked only by name, for its own chapter)
    // (an extension of anime alone isn't opened for anything else)
    final notAnime = query['isAnime'] == false;
    final plugins = [
      for (final p in info.plugins)
        if ((only != null || p.cs == null || !notAnime || !p.types.contains('anime')) &&
            ((!p.comic && !p.novel) || only != null) &&
            (p.cs == null
                ? (!p.isAdult || only != null || AppSettings.showAdultHomeCatalogs.value || adultOn.contains(p.id))
                // (a program with this app's rights: whoever asks, a room's host too, it runs only
                // when you picked it)
                : (CsHost.ready && !p.cs!.down && picked.contains(p.id))) &&
            (only != null ||
                (shorts ? p.isShorts : (!p.isShortsOnly && p.types.contains(tv ? 'tv' : 'movie')))) &&
            (only == null || p.id == only) &&
            !disabled.contains(p.id) &&
            p.id != except)
          p,
    ];
    if (plugins.isEmpty) {
      PluginLog.add(info.name, ['skipped: 0 matching plugins (total=${info.plugins.length}, tv=$tv)']);
    }
    int fails(int i) => _failures['$url#${plugins[i].id}'] ?? 0;
    final order = [for (var i = 0; i < plugins.length; i++) i]..sort((a, b) => fails(a) != fails(b) ? fails(a) - fails(b) : a - b);
    final found = List<List<PluginHit>>.filled(plugins.length, const []);
    var next = 0;
    // CloudStream extensions still looking: a site may take two minutes to give its last link, so
    // each has a worker to itself for its first [_csHold] only.
    final slow = <Future<void>>[];
    Future<void> cloudstream(int i) async {
      final p = plugins[i];
      List<PluginHit> hits(List<FoundStream> l) => [for (final (n, s) in l.indexed) PluginHit(p, s, n)];
      try {
        final file = await csFile(url, p);
        if (stopped) return;
        found[i] = hits(await CsFind.streams(p, file, query, stop: stop, onSome: (l) {
          found[i] = hits(l);
          soFar.value = [for (final l in found) ...l];
        }));
        _failures.remove('$url#${p.id}');
      } catch (e) {
        _failures['$url#${p.id}'] = fails(i) + 1;
        CsHost.log(p.name, '$e');
      }
      if (found[i].isNotEmpty) soFar.value = [for (final l in found) ...l];
    }

    Future<void> worker() async {
      while (next < order.length && !stopped && !(untilFound && soFar.value.isNotEmpty)) {
        final i = order[next++];
        final p = plugins[i];
        if (p.cs != null) {
          final all = cloudstream(i);
          slow.add(all);
          await all.timeout(_csHold, onTimeout: () {});
          continue;
        }
        final code = await _script(url, p, fetch: borrow);
        if (code == null) continue;
        try {
          found[i] = [for (final (n, s) in (await runPlugin(code, query, name: p.name)).indexed) PluginHit(p, s, n)];
          _failures.remove('$url#${p.id}');
        } catch (_) {
          _failures['$url#${p.id}'] = fails(i) + 1; // (what went wrong is in the plugin log)
        }
        if (found[i].isNotEmpty) soFar.value = [for (final l in found) ...l];
      }
    }

    await Future.wait([for (var w = 0; w < _atOnce; w++) worker()]);
    await Future.wait(slow);
    return [for (final l in found) ...l];
  }

  static const _csHold = Duration(seconds: 25);
}

// ── running a plugin ──

/// What the script's global functions are. `getStreams(query)` is the plugin's own entry point.
const _prelude = r'''
var __cb = {}, __n = 0;
function http(url, opts) {
  return new Promise(function (resolve) {
    var id = ++__n;
    __cb[id] = resolve;
    sendMessage('http', JSON.stringify({ id: id, url: String(url), opts: opts || {} }));
  });
}
function __reply(id, r) { var f = __cb[id]; delete __cb[id]; if (f) f(r); }
// WebCrypto, as a browser has it: crypto.subtle's usual parts (AES-GCM, AES-CBC, AES-CTR, SHA
// digests, HMAC, PBKDF2), done by the app and answered like http() (web_crypto.dart); and
// crypto.getRandomValues. Some scrapers decrypt their links with it.
(function () {
  var c = globalThis.crypto || (globalThis.crypto = {});
  function bytes(d) {
    if (d == null) return new Uint8Array(0);
    if (d instanceof ArrayBuffer) return new Uint8Array(d);
    if (ArrayBuffer.isView(d)) return new Uint8Array(d.buffer, d.byteOffset, d.byteLength);
    if (Array.isArray(d)) return new Uint8Array(d);
    throw new TypeError('crypto.subtle: expected an ArrayBuffer or a typed array');
  }
  function b64(d) { var u = bytes(d), s = ''; for (var i = 0; i < u.length; i += 8192) s += String.fromCharCode.apply(null, u.subarray(i, i + 8192)); return btoa(s); }
  function unb64(s) { var b = atob(s), u = new Uint8Array(b.length); for (var i = 0; i < b.length; i++) u[i] = b.charCodeAt(i); return u.buffer; }
  function b64url(s) { s = String(s).replace(/-/g, '+').replace(/_/g, '/'); while (s.length % 4) s += '='; return s; }
  function name(a) { return String(typeof a === 'string' ? a : (a && a.name) || '').toUpperCase(); }
  function hashOf(a) { var h = a && a.hash; return h ? name(h) : 'SHA-256'; }
  function key(raw, alg, extractable, usages) { return { type: 'secret', extractable: !!extractable, usages: usages || [], algorithm: typeof alg === 'string' ? { name: alg } : alg, __raw: raw }; }
  function ask(m) {
    return new Promise(function (resolve, reject) {
      var id = ++__n;
      __cb[id] = function (r) { if (!r || r.error) reject(new Error((r && r.error) || 'crypto.subtle failed')); else resolve(unb64(r.data)); };
      m.id = id;
      sendMessage('subtle', JSON.stringify(m));
    });
  }
  function cipher(op, alg, k, data) {
    var n = name(alg), m = { op: op, alg: n, key: k.__raw, data: b64(data) };
    if (n === 'AES-GCM') { m.iv = b64(alg.iv); m.tagLength = alg.tagLength || 128; if (alg.additionalData) m.aad = b64(alg.additionalData); }
    else if (n === 'AES-CBC') m.iv = b64(alg.iv);
    else if (n === 'AES-CTR') m.iv = b64(alg.counter);
    return ask(m);
  }
  if (typeof c.getRandomValues !== 'function') {
    c.getRandomValues = function (a) {
      var u = new Uint8Array(a.buffer, a.byteOffset, a.byteLength);
      for (var i = 0; i < u.length; i++) u[i] = Math.floor(Math.random() * 256);
      return a;
    };
  }
  if (c.subtle) return;
  var s = c.subtle = {
    importKey: function (format, data, alg, extractable, usages) {
      try {
        if (format === 'raw') return Promise.resolve(key(b64(data), alg, extractable, usages));
        if (format === 'jwk' && data && data.k) return Promise.resolve(key(b64url(data.k), alg, extractable, usages));
      } catch (e) { return Promise.reject(e); }
      return Promise.reject(new Error('crypto.subtle: only raw and jwk keys'));
    },
    exportKey: function (format, k) {
      if (format === 'raw') return Promise.resolve(unb64(k.__raw));
      if (format === 'jwk') return Promise.resolve({ kty: 'oct', k: k.__raw.replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, ''), ext: true });
      return Promise.reject(new Error('crypto.subtle: only raw and jwk keys'));
    },
    encrypt: function (alg, k, data) { return cipher('encrypt', alg, k, data); },
    decrypt: function (alg, k, data) { return cipher('decrypt', alg, k, data); },
    digest: function (alg, data) { return ask({ op: 'digest', hash: name(alg), data: b64(data) }); },
    sign: function (alg, k, data) { return ask({ op: 'sign', hash: hashOf(k.algorithm), key: k.__raw, data: b64(data) }); },
    verify: function (alg, k, sig, data) {
      return s.sign(alg, k, data).then(function (mac) {
        var a = new Uint8Array(mac), b = bytes(sig), d = a.length ^ b.length;
        for (var i = 0; i < a.length && i < b.length; i++) d |= a[i] ^ b[i];
        return d === 0;
      });
    },
    deriveBits: function (alg, k, length) {
      if (name(alg) !== 'PBKDF2') return Promise.reject(new Error('crypto.subtle: deriveBits does PBKDF2 only'));
      return ask({ op: 'pbkdf2', hash: hashOf(alg), salt: b64(alg.salt), iterations: alg.iterations, key: k.__raw, length: length || 256 });
    },
    deriveKey: function (alg, k, derived, extractable, usages) {
      return s.deriveBits(alg, k, (derived && derived.length) || 256).then(function (bits) { return key(b64(bits), derived, extractable, usages); });
    }
  };
})();
// timers: the engine's setTimeout gives no id back and has no clearTimeout; these do, over it
(function () {
  var later = typeof setTimeout === 'function' ? setTimeout : null, on = {}, n = 0;
  if (!later) return;
  globalThis.setTimeout = function (fn, ms) {
    var args = Array.prototype.slice.call(arguments, 2), id = ++n;
    on[id] = true;
    later(function () { if (on[id]) { delete on[id]; if (typeof fn === 'function') fn.apply(null, args); } }, ms || 0);
    return id;
  };
  globalThis.clearTimeout = function (id) { delete on[id]; };
  globalThis.setInterval = function (fn, ms) {
    var args = Array.prototype.slice.call(arguments, 2), id = ++n;
    on[id] = true;
    (function tick() { later(function () { if (!on[id]) return; if (typeof fn === 'function') fn.apply(null, args); if (on[id]) tick(); }, ms || 0); })();
    return id;
  };
  globalThis.clearInterval = globalThis.clearTimeout;
})();
var __b64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
function btoa(s) {
  s = String(s); var o = '';
  for (var i = 0; i < s.length; i += 3) {
    var a = s.charCodeAt(i), b = s.charCodeAt(i + 1), c = s.charCodeAt(i + 2);
    o += __b64[a >> 2] + __b64[((a & 3) << 4) | (b >> 4 || 0)] +
      (isNaN(b) ? '=' : __b64[((b & 15) << 2) | (c >> 6 || 0)]) + (isNaN(c) ? '=' : __b64[c & 63]);
  }
  return o;
}
function atob(s) {
  s = String(s).replace(/[^A-Za-z0-9+\/]/g, ''); var o = '';
  for (var i = 0; i < s.length; i += 4) {
    var a = __b64.indexOf(s[i]), b = __b64.indexOf(s[i + 1]), c = __b64.indexOf(s[i + 2]), d = __b64.indexOf(s[i + 3]);
    o += String.fromCharCode((a << 2) | (b >> 4));
    if (c >= 0) o += String.fromCharCode(((b & 15) << 4) | (c >> 2));
    if (d >= 0) o += String.fromCharCode(((c & 3) << 6) | d);
  }
  return o;
}
function __run(q) {
  try {
    Promise.resolve(getStreams(q)).then(
      function (r) { sendMessage('done', JSON.stringify({ ok: true, streams: r || [] })); },
      function (e) { sendMessage('done', JSON.stringify({ ok: false, error: String((e && e.message) || e) })); });
  } catch (e) { sendMessage('done', JSON.stringify({ ok: false, error: String((e && e.message) || e) })); }
}
// another of the plugin's functions (a catalog page, a title's details), by its global name
function __call(name, q) {
  try {
    var f = globalThis[name];
    if (typeof f !== 'function') { sendMessage('done', JSON.stringify({ ok: false, error: 'no ' + name + ' function' })); return; }
    Promise.resolve(f(q)).then(
      function (r) { sendMessage('done', JSON.stringify({ ok: true, value: r === undefined ? null : r })); },
      function (e) { sendMessage('done', JSON.stringify({ ok: false, error: String((e && e.message) || e) })); });
  } catch (e) { sendMessage('done', JSON.stringify({ ok: false, error: String((e && e.message) || e) })); }
}
// console.log / info / warn / error: kept in the plugin log (a TV has no readable logcat)
console.log = console.info = console.warn = console.error = function () {
  var a = [];
  for (var i = 0; i < arguments.length; i++) a.push(String(arguments[i]));
  sendMessage('plog', JSON.stringify(a.join(' ')));
};
''';

/// The engine a test runs plugins in instead ([code], its query: {streams, log, error?}), where
/// the real one's library isn't there.
@visibleForTesting
Future<Map<String, Object?>> Function(String code, Map<String, Object?> query)? debugPluginEngine;

/// The same for a plugin's other functions ([callPlugin]: [entry], its [args]): {value, log, error?}.
@visibleForTesting
Future<Map<String, Object?>> Function(String code, String entry, Map<String, Object?> args)? debugPluginCall;

/// [_describeStub], for the engine's tests.
@visibleForTesting
String get vegaDescribeStub => _describeStub;

/// What reads a Vega provider's lists to browse at install: its modules kept, not run, and the
/// catalog module (plain data: `exports.catalog`, `exports.genres`) run alone.
const _describeStub = r'''
var __vegaMods = {};
var __vega = { source: function () {}, module: function (n, f) { __vegaMods[n] = f; } };
function __vyseDescribe() {
  var ex = {};
  if (__vegaMods.catalog) {
    var m = { exports: ex };
    try { __vegaMods.catalog(m.exports, m, function () { return {}; }, function () { return Promise.resolve(); }, {}); ex = m.exports || {}; }
    catch (e) { console.log('catalog: ' + ((e && e.message) || e)); }
  }
  function list(v) {
    return Array.isArray(v) ? v.filter(function (x) { return x && typeof x.title === 'string'; })
      .map(function (x) { return { title: x.title, filter: x.filter == null ? '' : String(x.filter) }; }) : [];
  }
  return { catalogs: list(ex.catalog), genres: list(ex.genres), search: !!__vegaMods.posts, meta: !!__vegaMods.meta };
}
''';

JavascriptRuntime _newRuntime(int memoryLimit) {
  // a script that never ends is stopped by the engine after 20 s; one that eats memory, at the
  // limit, where the engine's library can set one
  if (Platform.isAndroid || Platform.isLinux || Platform.isWindows) {
    return QuickJsRuntime2(timeout: 20000, memoryLimit: _canLimitMemory ? memoryLimit : null);
  }
  return getJavascriptRuntime(xhr: false);
}

/// Whether this build's QuickJS library can cap a script's memory. flutter_js asks for the
/// function only when a limit is set, and its Windows library (0.8.7) has none: asking would fail
/// every plugin. (Read after the Linux library is loaded its own way: see _loadQuickJsDeepBound.)
final bool _canLimitMemory = () {
  try {
    final lib = Platform.isWindows
        ? DynamicLibrary.open('quickjs_c_bridge.dll')
        : Platform.isLinux
        ? DynamicLibrary.open(Platform.environment['LIBQUICKJSC_PATH'] ?? Platform.environment['LIBQUICKJSC_TEST_PATH'] ?? _quickJsLibrary)
        : Platform.isAndroid
        ? DynamicLibrary.open('libfastdev_quickjs_runtime.so')
        : null;
    return lib?.providesSymbol('jsSetMemoryLimit') ?? false;
  } catch (_) {
    return false;
  }
}();

/// Whether plugins run with a memory limit here (for tests).
@visibleForTesting
bool get pluginMemoryLimited => _canLimitMemory;

bool _deepBound = false;

/// The QuickJS library as Linux is asked for it. On a desktop its name is enough. On an LG TV
/// (which says it is Linux) it is the one built for the TV (packages/vyse_webos/webos), in lib/
/// beside the app's program, and it is named by its whole path: nothing promises that a TV
/// looks in that folder for a library asked for by name alone. On a Samsung TV likewise, in its
/// package's lib/ (built by tool/tizen/native.sh; [TizenTv.library] finds it).
String get _quickJsLibrary => WebOS.isTv
    ? '${File(Platform.resolvedExecutable).parent.path}/lib/libquickjs_c_bridge_plugin.so'
    : (TizenTv.isTv ? (TizenTv.library('libquickjs_c_bridge_plugin.so') ?? 'libquickjs_c_bridge_plugin.so') : 'libquickjs_c_bridge_plugin.so');

/// Linux: loads the QuickJS library so that it uses its own functions before anyone else's.
///
/// mpv's bundled libmujs exports `js_malloc` too, with another meaning. Once mpv has loaded it,
/// QuickJS's calls to its own `js_malloc` land in mujs and the app crashes the first time a plugin
/// runs. With RTLD_DEEPBIND the library looks in itself first. It is loaded under the same name
/// flutter_js asks for later, so it gets this already-loaded copy.
///
/// An LG TV has no mpv to clash with, but the same call is what finds the library there: opened
/// here by its whole path, it is the copy flutter_js gets when it asks by name.
void _loadQuickJsDeepBound() {
  if (_deepBound || !Platform.isLinux) return;
  _deepBound = true;
  try {
    final dlopen = DynamicLibrary.process().lookupFunction<Pointer<Void> Function(Pointer<Utf8>, Int32), Pointer<Void> Function(Pointer<Utf8>, int)>('dlopen');
    final name = _quickJsLibrary.toNativeUtf8();
    dlopen(name, 0x2 | 0x8); // RTLD_NOW | RTLD_DEEPBIND
    malloc.free(name);
  } catch (_) {}
}

String? _vegaRuntimeJs, _scraperRuntimeJs, _novelRuntimeJs;

/// assets/plugins/vega_runtime.js: what a Vega provider runs on (see tool/vega_runtime).
Future<String> _vegaRuntime() async => _vegaRuntimeJs ??= await rootBundle.loadString('assets/plugins/vega_runtime.js');

/// assets/plugins/scraper_runtime.js: what a scraper from a scraper list runs on, after the Vega
/// runtime (see tool/vega_runtime).
Future<String> _scraperRuntime() async => _scraperRuntimeJs ??= await rootBundle.loadString('assets/plugins/scraper_runtime.js');

/// assets/plugins/novel_runtime.js: Light Novel runtime (LNReader v3 / Tadami) run after Vega runtime.
Future<String> _novelRuntime() async => _novelRuntimeJs ??= await rootBundle.loadString('assets/plugins/novel_runtime.js');

String? _helpersJs;

/// assets/plugins/helpers.js: the title-matching functions every plugin can call.
Future<String> _helpers() async {
  if (_helpersJs != null) return _helpersJs!;
  try {
    return _helpersJs = await rootBundle.loadString('assets/plugins/helpers.js');
  } catch (_) {
    return '';
  }
}

/// Runs a plugin's `getStreams(query)` and returns what it found. Throws when it failed (said in
/// the plugin log, with its own lines).
Future<List<FoundStream>> runPlugin(String code, Map<String, Object?> query, {String name = ''}) async {
  final Map<String, Object?> res;
  final engine = debugPluginEngine;
  if (engine != null) {
    res = await engine(code, query);
  } else {
    try {
      _loadQuickJsDeepBound();
      final helpers = await _helpers();
      final script = await _withRuntime(code);
      // (decided here: the engine's isolate doesn't know it is on a TV)
      final memory = _memoryHere;
      // (and Encrypted DNS, which the engine's isolate can't read from the settings)
      final dns = EncryptedDns.carry();
      res = await _Engines.run(() => Isolate.run(() {
        EncryptedDns.adopt(dns);
        return _execute(script, query, helpers, memoryLimit: memory);
      }), _runTimeout + const Duration(seconds: 5));
    } on TimeoutException {
      PluginLog.add(name, ['stopped: no answer in ${(_runTimeout + const Duration(seconds: 5)).inSeconds} s']);
      rethrow;
    } catch (e, st) {
      PluginLog.add(name, ['ERROR: $e']);
      stderr.writeln('[plugin $name] ERROR: $e\n$st');
      rethrow;
    }
  }
  final error = res['error'] as String?;
  final streams = parseStreams(res['streams']);
  PluginLog.add(name, [
    ...((res['log'] as List?) ?? const []).map((l) => '$l'),
    if (error != null) 'ERROR: $error' else 'done: ${streams.length} stream${streams.length == 1 ? '' : 's'}',
  ]);
  if (error != null) throw StateError(error);
  return streams;
}

/// [code] after the runtime its kind runs on (a Vega provider's, a scraper list's, or a novel plugin's).
Future<String> _withRuntime(String code) async {
  if (code.startsWith(vegaMarker)) return '${await _vegaRuntime()}\n$code';
  if (code.startsWith(scraperMarker)) return '${await _vegaRuntime()}\n${await _scraperRuntime()}\n$code';
  if (code.startsWith(novelMarker)) return '${await _vegaRuntime()}\n${await _novelRuntime()}\n$code';
  return code;
}

/// Runs another of a plugin's functions than getStreams ([entry], by its global name: a catalog
/// page, a title's details) with [args], and returns its answer (plain JSON). Throws when it
/// failed (said in the plugin log, with its own lines). [bare]: without the runtime and the
/// helpers (a Vega provider's catalog module read at install).
Future<Object?> callPlugin(
  String code,
  String entry,
  Map<String, Object?> args, {
  String name = '',
  bool bare = false,
  Map<String, String>? storage,
  void Function(Map<String, String> updated)? onStorageChanged,
}) async {
  final Map<String, Object?> res;
  final hook = debugPluginCall;
  if (hook != null) {
    res = await hook(code, entry, args);
  } else {
    _loadQuickJsDeepBound();
    final helpers = bare ? '' : await _helpers();
    final script = bare ? code : await _withRuntime(code);
    final memory = _memoryHere;
    final dns = EncryptedDns.carry();
    try {
      res = await _Engines.run(() => Isolate.run(() {
        EncryptedDns.adopt(dns);
        return _execute(script, args, helpers, entry: entry, memoryLimit: memory, storage: storage);
      }), _runTimeout + const Duration(seconds: 5));
    } on TimeoutException {
      PluginLog.add(name, ['$entry stopped: no answer in ${(_runTimeout + const Duration(seconds: 5)).inSeconds} s']);
      rethrow;
    }
  }
  if (onStorageChanged != null && res['storage'] is Map) {
    onStorageChanged({for (final e in (res['storage'] as Map).entries) '${e.key}': '${e.value}'});
  }
  final error = res['error'] as String?;
  PluginLog.add(name, [
    ...((res['log'] as List?) ?? const []).map((l) => '$l'),
    if (error != null) '$entry ERROR: $error',
  ]);
  if (error != null) throw StateError(error);
  return res['value'];
}

/// [_execute] for tests that have the real engine: runs [code] (after [helpers]) and returns
/// {streams, log, error?}; with [entry], that function's answer: {value, log, error?}.
@visibleForTesting
Future<Map<String, Object?>> executeScriptForTest(
  String code,
  Map<String, Object?> query,
  String helpers, {
  String? entry,
  Map<String, String>? storage,
}) {
  _loadQuickJsDeepBound();
  return _execute(code, query, helpers, entry: entry, storage: storage);
}

/// Runs the script in a fresh engine. Returns {streams, log, error?}: what it answered, the lines
/// it logged (kept even when it fails or runs out of time), and the reason when it failed. With
/// [entry], that function is asked instead of getStreams: {value, log, error?, storage?}.
/// [memoryLimit]: what the script may hold.
Future<Map<String, Object?>> _execute(
  String code,
  Map<String, Object?> query,
  String helpers, {
  String? entry,
  int memoryLimit = _memoryLimit,
  Map<String, String>? storage,
}) async {
  final logs = <String>[];
  final storageState = <String, String>{...?storage};
  var storageDirty = false;
  JavascriptRuntime? rt;
  Timer? pump;
  final done = Completer<Map<String, dynamic>>();
  var closed = false;
  try {
    final runtime = rt = _newRuntime(memoryLimit);
    // the engine runs a promise's next step only when asked: after every call into it, and often
    pump = Timer.periodic(const Duration(milliseconds: 15), (_) {
      if (!closed) runtime.executePendingJob();
    });
    runtime.onMessage('plog', (a) {
      if (a is String && logs.length < 300) logs.add(a.length > 400 ? '${a.substring(0, 400)}…' : a);
      return null;
    });
    runtime.onMessage('storage', (a) {
      if (a is! Map) return null;
      final op = '${a['op'] ?? ''}';
      final key = '${a['key'] ?? ''}';
      if (op == 'set' && key.isNotEmpty && storageState.length < 256) {
        final v = '${a['value'] ?? ''}';
        if (v.length <= 65536) {
          storageState[key] = v;
          storageDirty = true;
        }
      } else if (op == 'delete') {
        if (storageState.remove(key) != null) storageDirty = true;
      } else if (op == 'clear') {
        if (storageState.isNotEmpty) {
          storageState.clear();
          storageDirty = true;
        }
      }
      return null;
    });
    runtime.onMessage('done', (a) {
      if (!done.isCompleted) done.complete(a is Map ? Map<String, dynamic>.from(a) : {'ok': false, 'error': 'bad answer'});
      return null;
    });
    runtime.onMessage('http', (a) {
      final id = a is Map ? a['id'] : null;
      if (id is! int) return null;
      // (answered later, never inside the call from the script: the engine can't be re-entered)
      unawaited(() async {
        Map<String, Object?> res;
        try {
          res = await _request('${a['url']}', a['opts'] is Map ? Map<String, dynamic>.from(a['opts'] as Map) : const {});
        } catch (e) {
          res = {'status': 0, 'error': '$e', 'text': '', 'headers': <String, String>{}, 'url': '${a['url']}'};
        }
        if (closed) return;
        // (the reply is an object literal: JSON is valid JavaScript)
        runtime.evaluate('__reply($id, ${jsonEncode(res)})');
        runtime.executePendingJob();
      }());
      return null;
    });
    // crypto.subtle (the prelude's WebCrypto): done here, answered like http
    runtime.onMessage('subtle', (a) {
      final id = a is Map ? a['id'] : null;
      if (id is! int) return null;
      Map<String, Object?> res;
      try {
        res = {'data': base64Encode(webCrypto(Map<String, dynamic>.from(a as Map)))};
      } catch (e) {
        res = {'error': '$e'.split('\n').first};
      }
      unawaited(
        Future(() {
          if (closed) return;
          runtime.evaluate('__reply($id, ${jsonEncode(res)})');
          runtime.executePendingJob();
        }),
      );
      return null;
    });
    final pre = runtime.evaluate(_prelude);
    if (pre.isError) throw StateError('engine: ${pre.stringResult}');
    if (storageState.isNotEmpty) {
      final st = runtime.evaluate('globalThis.__novelStorage = ${jsonEncode(storageState)};');
      if (st.isError) throw StateError('storage: ${st.stringResult}');
    }
    if (helpers.isNotEmpty) {
      final h = runtime.evaluate(helpers, sourceUrl: 'helpers.js');
      if (h.isError) throw StateError('helpers: ${h.stringResult}');
    }
    final loaded = runtime.evaluate(code, sourceUrl: 'plugin.js');
    if (loaded.isError) throw StateError('script: ${loaded.stringResult}');
    final started = runtime.evaluate(
      entry != null
          ? '__call(${jsonEncode(entry)}, ${jsonEncode(query)})'
          : 'typeof getStreams === "function" ? __run(${jsonEncode(query)}) : sendMessage("done", JSON.stringify({ok:false,error:"no getStreams function"}))',
    );
    if (started.isError) throw StateError('script: ${started.stringResult}');
    runtime.executePendingJob();
    final r = await done.future.timeout(_runTimeout);
    if (r['ok'] != true) throw StateError('${r['error']}');
    if (entry != null) {
      return {'value': r['value'], 'log': logs, if (storageDirty) 'storage': storageState};
    }
    return {'streams': r['streams'] is List ? r['streams'] as List : const [], 'log': logs};
  } catch (e) {
    return {if (entry == null) 'streams': const [], 'log': logs, 'error': e.toString().split('\n').first};
  } finally {
    closed = true;
    pump?.cancel();
    try {
      rt?.dispose();
    } catch (_) {}
  }
}

/// A plugin's answer as streams: `[{url, type?, quality?, server?, label?, audio?, headers?, subtitles?}]`.
/// Anything that isn't an http(s) link is left out.
@visibleForTesting
List<FoundStream> parseStreams(Object? v) {
  if (v is! List) return const [];
  final out = <FoundStream>[];
  for (final s in v) {
    if (s is! Map) continue;
    final url = s['url'];
    if (url is! String || !(url.startsWith('http://') || url.startsWith('https://'))) continue;
    final h = s['headers'];
    final headers = h is Map ? {for (final e in h.entries) '${e.key}': '${e.value}'} : const <String, String>{};
    final server = s['server'] == null ? 'Server' : '${s['server']}';
    final subs = <SubtitleTrack>[];
    if (s['subtitles'] is List) {
      for (final (i, subItem) in (s['subtitles'] as List).indexed) {
        if (subItem is! Map) continue;
        final subUrl = subItem['url'];
        if (subUrl is! String || !(subUrl.startsWith('http://') || subUrl.startsWith('https://'))) continue;
        final subHeaders = subItem['headers'] is Map
            ? {...headers, for (final e in (subItem['headers'] as Map).entries) '${e.key}': '${e.value}'}
            : headers;
        final rawFmt = '${subItem['format'] ?? ''}'.trim().toLowerCase();
        final extMatch = RegExp(r'\.(vtt|ass|ssa|srt)(?:$|\?)', caseSensitive: false).firstMatch(subUrl)?.group(1)?.toLowerCase();
        final fmt = rawFmt.isNotEmpty ? (rawFmt == 'ssa' ? 'ass' : rawFmt) : (extMatch == 'ssa' ? 'ass' : (extMatch ?? 'srt'));
        final rawLang = '${subItem['lang'] ?? subItem['language'] ?? 'en'}'.trim();
        final subLabel = '${subItem['label'] ?? subItem['name'] ?? ''}'.trim();
        subs.add(
          streamSubtitle(
            i,
            server,
            rawLang.isEmpty ? 'en' : rawLang,
            subUrl,
            format: fmt,
            release: subLabel,
            headers: subHeaders,
          ),
        );
      }
    }
    final quals = <({String label, String url})>[];
    if (s['qualities'] is List) {
      for (final q in s['qualities'] as List) {
        if (q is! Map) continue;
        final qUrl = q['url'];
        if (qUrl is! String || !(qUrl.startsWith('http://') || qUrl.startsWith('https://'))) continue;
        final label = '${q['label'] ?? q['quality'] ?? ''}'.trim();
        if (label.isEmpty) continue;
        quals.add((label: label, url: qUrl));
      }
    }
    out.add(
      FoundStream(
        url: url,
        type: s['type'] is String ? s['type'] as String : null,
        quality: s['quality'] == null ? 'Auto' : '${s['quality']}',
        server: server,
        label: s['label'] is String ? s['label'] as String : null,
        audio: audioOf(s['audio']),
        headers: headers,
        qualities: quals.length > 1 ? quals : const [],
        subtitles: subs,
        thumbsVtt: s['thumbsVtt'] is String ? s['thumbsVtt'] as String : null,
      ),
    );
  }
  return out;
}

// ── the script's network: web only, never this device's own network ──

/// Whether [a] is an address on this device or its local network, which a script may not reach
/// (the torrent engine, routers, other apps).
@visibleForTesting
bool isPrivateAddress(InternetAddress a) {
  if (a.isLoopback || a.isLinkLocal || a.isMulticast) return true;
  final b = a.rawAddress;
  if (a.type == InternetAddressType.IPv4) {
    return b[0] == 10 || b[0] == 0 || (b[0] == 172 && b[1] >= 16 && b[1] <= 31) || (b[0] == 192 && b[1] == 168) || (b[0] == 100 && b[1] >= 64 && b[1] <= 127);
  }
  if (b.length == 16) {
    if ((b[0] & 0xfe) == 0xfc) return true; // fc00::/7
    // ::ffff:a.b.c.d
    if (b.sublist(0, 10).every((x) => x == 0) && b[10] == 0xff && b[11] == 0xff) {
      return isPrivateAddress(InternetAddress.fromRawAddress(Uint8List.fromList(b.sublist(12))));
    }
  }
  return false;
}

Future<void> _checkHost(Uri u) async {
  if (u.scheme != 'http' && u.scheme != 'https') throw StateError('only http and https links');
  if (_plainlyLocal(u)) throw StateError(tr("this device's network is off limits"));
  final host = u.host.toLowerCase();
  final literal = InternetAddress.tryParse(host);
  // (with Encrypted DNS on, the addresses the request will be sent to: the chosen server's)
  final addrs = literal != null ? [literal] : await EncryptedDns.lookup(host);
  if (addrs.isEmpty || addrs.any(isPrivateAddress)) throw StateError(tr("this device's network is off limits"));
}

/// Whether [u] plainly points at this device or its network: by its name, or an address
/// written in it (no lookup).
bool _plainlyLocal(Uri u) {
  final host = u.host.toLowerCase();
  if (host.isEmpty || host == 'localhost' || host.endsWith('.local') || host.endsWith('.localhost') || host.endsWith('.internal')) return true;
  final literal = InternetAddress.tryParse(host);
  return literal != null && isPrivateAddress(literal);
}

/// What LNReader itself sends with a novel plugin's request (src/plugins/helpers/fetch.ts in
/// LNReader), under the plugin's own headers; its Connection and Accept-Encoding are left to the
/// network client, which keeps connections and unpacks gzip itself.
const _novelHeaders = {
  'Accept': '*/*',
  'Accept-Language': '*',
  'Sec-Fetch-Mode': 'cors',
  'Cache-Control': 'max-age=0',
};

/// Fills in [defaults] that [headers] lacks, matching names whatever their case (a plugin's own
/// "user-agent" is kept, not doubled by a "User-Agent").
@visibleForTesting
void addPluginHeaderDefaults(Map<String, String> headers, Map<String, String> defaults) {
  final have = {for (final k in headers.keys) k.toLowerCase()};
  for (final e in defaults.entries) {
    if (!have.contains(e.key.toLowerCase())) headers[e.key] = e.value;
  }
}

@visibleForTesting
void applyBrowserPluginHeaders(Map<String, String> headers, Uri u) {
  bool hasHeader(String name) => headers.keys.any((k) => k.toLowerCase() == name);
  if (!hasHeader('user-agent')) headers['User-Agent'] = defaultImageUserAgent;
  if (!hasHeader('accept')) {
    headers['Accept'] = 'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8';
  }
  if (!hasHeader('accept-language')) headers['Accept-Language'] = 'en-US,en;q=0.9';
  if (!hasHeader('referer') && (u.scheme == 'http' || u.scheme == 'https') && u.host.isNotEmpty) {
    headers['Referer'] = '${u.scheme}://${u.host}/';
  }
}

Future<Map<String, Object?>> _request(String url, Map<String, dynamic> opts) async {
  var u = Uri.parse(url);
  final method = '${opts['method'] ?? 'GET'}'.toUpperCase();
  final headers = <String, String>{
    if (opts['headers'] is Map)
      for (final e in (opts['headers'] as Map).entries) '${e.key}': '${e.value}',
  };
  addPluginHeaderDefaults(headers, {'User-Agent': sdkUA, if (opts['novel'] == true) ..._novelHeaders});
  String? reqReferer;
  for (final e in headers.entries) {
    if (e.key.toLowerCase() == 'referer' && e.value.isNotEmpty) {
      reqReferer = e.value;
      learnHotlinkReferer(u.host, reqReferer);
      break;
    }
  }
  if (opts['novel'] != true) applyBrowserPluginHeaders(headers, u);
  await SiteCookies.load();
  SiteCookies.applyTo(u, headers);
  String? body;
  if (opts['formEntries'] is List) {
    final pairs = <String>[];
    for (final entry in opts['formEntries'] as List) {
      if (entry is Map && entry['key'] != null) {
        pairs.add('${Uri.encodeQueryComponent('${entry['key']}')}=${Uri.encodeQueryComponent('${entry['value'] ?? ''}')}');
      }
    }
    body = pairs.join('&');
    if (!headers.keys.any((k) => k.toLowerCase() == 'content-type')) {
      headers['Content-Type'] = 'application/x-www-form-urlencoded;charset=UTF-8';
    }
  } else if (opts['body'] != null) {
    body = opts['body'] is String ? opts['body'] as String : jsonEncode(opts['body']);
  }
  final textEncoding = '${opts['textEncoding'] ?? ''}'.trim().toLowerCase();
  final binary = opts['binary'] == true;
  final maxBody = opts['large'] == true ? _maxNovelBody : _maxBody;
  final timeout = Duration(milliseconds: ((opts['timeout'] as num?)?.toInt() ?? 15000).clamp(1000, 30000));
  http.Response? res;
  // redirects are followed here, so each one is checked
  for (var hop = 0; hop < 6; hop++) {
    await _checkHost(u);
    final rq = http.Request(hop == 0 ? method : 'GET', u)
      ..followRedirects = false
      ..headers.addAll(headers);
    if (hop == 0 && body != null) rq.body = body;
    final streamed = await netClient.send(rq).timeout(timeout);
    // (bytes as bytes: a list of ints would take eight times the answer's size)
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in streamed.stream.timeout(timeout)) {
      bytes.add(chunk);
      if (bytes.length > maxBody) throw StateError('answer too large');
    }
    res = http.Response.bytes(bytes.takeBytes(), streamed.statusCode, headers: streamed.headers, request: rq);
    final loc = res.headers['location'];
    if (res.statusCode >= 300 && res.statusCode < 400 && loc != null) {
      final next = u.resolve(loc);
      if (next.host.toLowerCase() != u.host.toLowerCase() || next.scheme != u.scheme || next.port != u.port) {
        headers.removeWhere((k, _) {
          final l = k.toLowerCase();
          return l == 'authorization' || l == 'cookie' || l == 'cookie2';
        });
      }
      u = next;
      continue;
    }
    break;
  }
  final r = res!;
  final text = switch (textEncoding) {
    'latin1' || 'iso-8859-1' => latin1.decode(r.bodyBytes, allowInvalid: true),
    'ascii' => ascii.decode(r.bodyBytes, allowInvalid: true),
    _ => utf8.decode(r.bodyBytes, allowMalformed: true),
  };
  final outHeaders = {for (final e in r.headers.entries) e.key.toLowerCase(): e.value};
  if (isCloudflareChallenge(r.statusCode, outHeaders, text)) {
    SiteCookies.markBlocked(u.host);
  }
  return {
    'status': r.statusCode,
    'url': '$u',
    'headers': outHeaders,
    'text': text,
    // a novel plugin reads a file it downloads (an EPUB, a picture) from its bytes, as fetch gives
    // them, without asking for bytes: the text above would have changed them
    if (binary || (opts['large'] == true && _binaryType(r.headers['content-type'] ?? ''))) 'base64': base64Encode(r.bodyBytes),
  };
}

/// Whether an answer of this Content-Type is a file rather than text.
bool _binaryType(String type) {
  final t = type.toLowerCase();
  return t.startsWith('image/') ||
      t.startsWith('audio/') ||
      t.startsWith('video/') ||
      t.startsWith('font/') ||
      t.contains('zip') ||
      t.contains('epub') ||
      t.contains('octet-stream') ||
      t.contains('pdf') ||
      t.contains('protobuf');
}
