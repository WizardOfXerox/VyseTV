import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/lang.dart';
import '../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../core/platform/tizen_tv.dart' show LinuxTv;
import '../anime/anilist.dart';
import '../anime/anime_tmdb.dart';
import '../app_settings.dart';
import 'badges.dart';
import 'debrid/utils/parse_torrent_title.dart';
import 'film_sources/common.dart' show getTmdbMetadata, fetchText, HttpError;
import 'knaben.dart';
import '../usenet/usenet_engine.dart' show UsenetEngine;
import '../usenet/usenet_play.dart' show UsenetFallback;
import '../usenet/usenet_release.dart' show UsenetReleases;
import '../usenet/usenet_search.dart' show UsenetSearch;
import '../usenet/usenet_sources.dart' show UsenetSourcesStore;
import 'cloudstream/cs_find.dart' show csAgent;
import 'cloudstream/cs_host.dart';
import 'cloudstream/cs_repo.dart';
import 'plugins/js_plugins.dart';
import 'plugins/plugin_catalogs.dart';
import '../net.dart';
import 'sources.dart' show StreamSource;
import '../playback/decode_check.dart';
import '../playback/stream_proxy.dart';
import '../subtitles/subtitles.dart' show SubtitleTrack, streamSubtitle, subtitleTrack;
import '../catalog/meta_addons.dart';
import '../catalog/tmdb.dart';
import 'torrents.dart';

const _ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/147.0.0.0 Safari/537.36';

/// One catalog a metadata addon offers: a list of titles to browse (a Home row, a Discover
/// page), some of them searchable. From the manifest's `catalogs`.
@immutable
class AddonCatalog {
  const AddonCatalog({
    required this.type,
    required this.id,
    required this.name,
    this.genres = const [],
    this.genreRequired = false,
    this.search = false,
    this.searchOnly = false,
    this.skip = false,
    this.otherRequired = false,
    this.adult = false,
  });

  /// What it lists (movie, series, anime, channel, tv…) and its id within the addon.
  final String type;
  final String id;
  final String name;

  /// The choices of its genre filter (some addons list years or services here).
  final List<String> genres;

  /// It only lists one genre at a time (Cinemeta's "New" lists one year).
  final bool genreRequired;

  /// It takes a search, or only answers one.
  final bool search;
  final bool searchOnly;

  /// It comes a page at a time (`skip`).
  final bool skip;

  /// It needs something VyseTV can't give it (the ids of what you follow): never asked.
  final bool otherRequired;

  /// Catalog explicitly flagged adult/NSFW by its manifest or plugin metadata.
  final bool adult;

  /// Whether this catalog exposes 18+/NSFW content (either explicit flag or metadata keywords).
  bool get isAdult => adult || Addons.isAdultRepo('$type $id $name ${genres.join(' ')}');

  /// It can be a row on Home: it lists something without being asked for a genre or a search.
  bool get board => !genreRequired && !searchOnly && !otherRequired;

  /// It can be browsed on Discover (with a genre picked, when it needs one).
  bool get browsable => !searchOnly && !otherRequired && (!genreRequired || genres.isNotEmpty);

  /// From a manifest's catalog, written either way the protocol allows (`extra`, or the older
  /// `extraSupported` / `extraRequired` / `genres`).
  static AddonCatalog? fromManifest(Object? j) {
    if (j is! Map || j['type'] == null || j['id'] == null) return null;
    List<String> strings(Object? v) => [for (final x in (v is List ? v : const [])) '$x'];
    final extra = [for (final e in (j['extra'] is List ? j['extra'] as List : const [])) if (e is Map && e['name'] != null) e];
    final supported = {...strings(j['extraSupported']), for (final e in extra) '${e['name']}'};
    final required = {...strings(j['extraRequired']), for (final e in extra) if (e['isRequired'] == true) '${e['name']}'};
    final genre = extra.where((e) => e['name'] == 'genre').firstOrNull;
    final genres = genre != null && genre['options'] is List ? strings(genre['options']) : strings(j['genres']);
    final name = '${j['name'] ?? ''}'.trim();
    final hints = j['behaviorHints'] is Map ? j['behaviorHints'] as Map : const {};
    return AddonCatalog(
      type: '${j['type']}',
      id: '${j['id']}',
      name: name.isEmpty ? '${j['id']}' : name,
      genres: genres,
      genreRequired: required.contains('genre'),
      search: supported.contains('search'),
      searchOnly: required.contains('search'),
      skip: supported.contains('skip'),
      otherRequired: required.any((n) => n != 'genre' && n != 'search' && n != 'skip'),
      adult: j['adult'] == true || j['nsfw'] == true || hints['adult'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
    't': type,
    'i': id,
    'n': name,
    if (genres.isNotEmpty) 'g': genres,
    if (genreRequired) 'gr': true,
    if (search) 's': true,
    if (searchOnly) 'so': true,
    if (skip) 'k': true,
    if (otherRequired) 'x': true,
    if (adult) 'ad': true,
  };

  static AddonCatalog? fromJson(Object? j) {
    if (j is! Map || j['t'] is! String || j['i'] is! String) return null;
    return AddonCatalog(
      type: j['t'] as String,
      id: j['i'] as String,
      name: '${j['n'] ?? j['i']}',
      genres: [for (final g in (j['g'] is List ? j['g'] as List : const [])) '$g'],
      genreRequired: j['gr'] == true,
      search: j['s'] == true,
      searchOnly: j['so'] == true,
      skip: j['k'] == true,
      otherRequired: j['x'] == true,
      adult: j['ad'] == true,
    );
  }
}

/// A Stremio addon you installed: a metadata addon (catalogs to browse, the details of titles),
/// a stream addon (finds videos), a subtitle addon, or any mix of them.
@immutable
class Addon {
  const Addon({
    required this.manifestUrl,
    required this.id,
    required this.name,
    this.version = '',
    this.description = '',
    this.logo,
    this.streams = false,
    this.subtitles = false,
    this.configurable = false,
    this.streamTypes = const [],
    this.streamPrefixes = const [],
    this.subtitleTypes = const [],
    this.subtitlePrefixes = const [],
    this.enabled = true,
    this.catalogs = const [],
    this.meta = false,
    this.metaTypes = const [],
    this.metaPrefixes = const [],
    this.catalogsRead = true,
    this.addonCatalogs = const [],
    this.needsSetup = false,
    this.plugins = false,
    this.browse,
    this.comicsOff = const [],
    this.novelsOff = const [],
    this.pluginsOff = const [],
    this.adultOn = const [],
    this.picked = const [],
    this.cloudstream = false,
    this.catalogsOff = const [],
    this.adult = false,
  });

  /// Where its manifest is: `https://…/manifest.json` (a plugin repository: its `repo.json`).
  final String manifestUrl;
  final String id;
  final String name;
  final String version;
  final String description;
  final String? logo;
  final bool streams;
  final bool subtitles;
  final bool configurable;
  final List<String> streamTypes; // empty: any
  final List<String> streamPrefixes; // the ids it understands ("tt", "kitsu"); empty: IMDb's
  final List<String> subtitleTypes;
  final List<String> subtitlePrefixes;
  final bool enabled;

  /// Its catalogs (Home rows, Discover, search), in the manifest's order.
  final List<AddonCatalog> catalogs;

  /// It gives the details of titles (Stremio's `meta`): of the [metaTypes] (empty: any) whose
  /// ids start with one of [metaPrefixes] (empty: any).
  final bool meta;
  final List<String> metaTypes;
  final List<String> metaPrefixes;

  /// Saved by a version that reads catalogs. One saved before then is read again once (an
  /// addon installed for its streams may have had catalogs all along).
  final bool catalogsRead;

  /// Lists of other addons it offers (Stremio's `addon_catalog`: Cinemeta's Official and
  /// Community lists), to install from.
  final List<AddonCatalog> addonCatalogs;

  /// It has to be set up on its own page before it can be installed
  /// (`behaviorHints.configurationRequired`): seen in an addon list, never in yours.
  final bool needsSetup;

  /// A repository of scraper plugins (plugins/js_plugins.dart), not a Stremio addon: its
  /// [manifestUrl] is the repository's file, and each plugin in it is asked for streams.
  final bool plugins;

  /// A plugin repository: the plugins whose catalogs you browse (Settings > Addons,
  /// plugins/plugin_catalogs.dart). Null: not picked yet.
  final List<String>? browse;

  /// A plugin repository's comic plugins you turned off: the others' catalogs are in the Manga
  /// section (data/manga/plugin_comics.dart), never on Home.
  final List<String> comicsOff;

  /// A plugin repository's Light Novel plugins you turned off in the Novels section.
  final List<String> novelsOff;

  /// Any plugins in this repository turned off individually (Settings > Addons > Enabled plugins).
  /// Applies to stream resolution, Home/Discover catalogs, comics, and light novels.
  final List<String> pluginsOff;

  /// A plugin repository's 18+ plugins you turned on. Each starts off, also in a repository added
  /// before this was kept, or one its maker adds later.
  final List<String> adultOn;

  /// A CloudStream repository (cloudstream/cs_repo.dart), and the extensions of it you picked: only
  /// those are downloaded and asked for anything.
  final bool cloudstream;
  final List<String> picked;

  /// Plugin [p] of this repository is on: its catalogs show, and an 18+ one is asked for videos.
  bool pluginOn(PluginEntry p) => p.cs != null
      ? (!pluginsOff.contains(p.id) && picked.contains(p.id))
      : (!pluginsOff.contains(p.id) &&
          (!p.isAdult || AppSettings.showAdultHomeCatalogs.value || adultOn.contains(p.id)) &&
          (p.comic ? !comicsOff.contains(p.id) : p.novel ? !novelsOff.contains(p.id) : (browse?.contains(p.id) ?? true) || (p.isAdult && AppSettings.showAdultHomeCatalogs.value)));

  /// Its catalogs you turned off (Settings > Addons, "Rows on Home"), by [catalogKey]: they leave
  /// Home and Discover, and the next ones take their place. A plugin repository's are picked by
  /// plugin instead ([browse]).
  final List<String> catalogsOff;

  /// Explicitly marked as adult/18+ by its manifest (`behaviorHints.adult`) or plugin list.
  final bool adult;

  /// Whether this addon or repository declares 18+/NSFW content (flag or metadata).
  bool get isAdult =>
      adult ||
      Addons.isAdultRepo('$name $description $manifestUrl ${streamTypes.join(' ')}');

  /// How [catalogsOff] names a catalog.
  static String catalogKey(AddonCatalog c) => '${c.type}/${c.id}';

  /// [c] is on: on Home and Discover.
  bool catalogOn(AddonCatalog c) => !catalogsOff.contains(catalogKey(c));

  /// It offers something to browse, or the details of titles.
  bool get metadata => catalogs.isNotEmpty || meta;

  /// Whether it gives the details of [id], a title of kind [type].
  bool metaFor(String type, String id) =>
      meta && (metaTypes.isEmpty || metaTypes.contains(type)) && (metaPrefixes.isEmpty || metaPrefixes.any(id.startsWith));

  String get base => manifestUrl.replaceFirst(RegExp(r'/manifest\.json$'), '');
  /// URL for opening the addon's web configure page when supported.
  String? get configureUrl => configurable && !plugins ? '$base/configure' : null;

  /// Human-readable category tags inferred from declared stream/catalog types and generic metadata
  /// (e.g., `18+`, `Shorts`, `Anime`, `Asian Drama`, `Manga`, `Novels`, `Movies`, `Series`).
  List<({String label, bool adult})> get categoryTags {
    final hay = '$name $description'.toLowerCase();
    bool hasWord(List<String> keys) => keys.any(hay.contains);
    final catTypes = {for (final c in catalogs) c.type.toLowerCase()};
    final out = <({String label, bool adult})>[];
    final is18Plus = isAdult || catalogs.any((c) => c.isAdult);
    if (is18Plus) out.add((label: '18+', adult: true));

    final isShorts =
        streamTypes.contains('shorts') || catTypes.contains('shorts') || catTypes.contains('short') || hasWord(const ['short drama', 'shorts']);
    if (isShorts) out.add((label: 'Shorts', adult: false));

    final isAnime =
        streamTypes.contains('anime') ||
        catTypes.contains('anime') ||
        (streams && (hasWord(const ['anime', 'donghua']) || RegExp(r'\bhentai\b').hasMatch(hay)));
    if (isAnime) out.add((label: 'Anime', adult: false));

    final isAsianDrama = hasWord(const ['asian drama', 'kdrama', 'k-drama', 'cdrama', 'c-drama']);
    if (isAsianDrama) out.add((label: 'Asian Drama', adult: false));

    final isManga = catTypes.contains('manga') || catTypes.contains('comic') || hasWord(const ['comic', 'manga', 'manhwa', 'manhua']);
    if (isManga) out.add((label: 'Manga', adult: false));

    final isNovels = hasWord(const ['novel', 'light novel', 'webnovel']);
    if (isNovels) out.add((label: 'Novels', adult: false));

    // Emit Movies / Series whenever the addon actually supports movie/series streams or broad metadata.
    final broadNeeded = streamTypes.contains('movie') || streamTypes.contains('series') || (!isShorts && !isAnime && !isAsianDrama);
    if (broadNeeded) {
      if (streamTypes.contains('movie') || catTypes.contains('movie') || metaTypes.contains('movie')) {
        out.add((label: 'Movies', adult: false));
      }
      if (streamTypes.contains('series') || catTypes.contains('series') || metaTypes.contains('series')) {
        out.add((label: 'Series', adult: false));
      }
    }
    return out;
  }

  /// Part of VyseTV itself, not installed from a link: it can be turned off and moved in the
  /// list, but not removed. Its "manifest" is just a name (`builtin:…`).
  bool get builtIn => manifestUrl.startsWith('builtin:');

  /// VyseTV's own torrent source: Knaben, a search engine over the public torrent sites
  /// (lib/data/sources/knaben.dart). Films and shows, by title; anime isn't covered.
  static const knaben = Addon(
    manifestUrl: 'builtin:knaben',
    id: 'vyse.knaben',
    name: 'Knaben',
    description: 'Built in. Finds torrents for films and shows on Knaben, a torrent search engine. They play with P2P streaming or your debrid service.',
    streams: true,
    streamTypes: ['movie', 'series'],
  );

  /// VyseTV's own catalog and details: Home, Discover, the details pages and search come from
  /// TMDB while it is on. Turned off, they come only from your metadata addons.
  static const tmdb = Addon(
    manifestUrl: 'builtin:tmdb',
    id: 'vyse.tmdb',
    name: 'TMDB',
    description: 'Built in. Home, Discover, details and search from The Movie Database. Turn it off to browse only your metadata addons.',
    meta: true,
    metaTypes: ['movie', 'series'],
  );

  /// VyseTV's own Usenet source: your Newznab indexers searched from this device, and what they
  /// find played straight from your Usenet providers through the Usenet engine
  /// (lib/data/usenet). Set up in Settings > Usenet; off until you turn it on there.
  static const usenet = Addon(
    manifestUrl: 'builtin:usenet',
    id: 'vyse.usenet',
    name: 'Usenet',
    description: 'Built in. Searches your own Newznab indexers and plays what they find from your own Usenet providers, straight from this device. Set it up in Settings > Sources > Usenet.',
    streams: true,
    streamTypes: ['movie', 'series'],
  );

  /// Every built-in addon, in the order a fresh install lists them (after your own).
  static const builtIns = [tmdb, knaben, usenet];

  Addon copyWith({
    bool? enabled,
    List<String>? catalogsOff,
    List<String>? browse,
    List<String>? comicsOff,
    List<String>? novelsOff,
    List<String>? pluginsOff,
    List<String>? adultOn,
  }) => Addon(
    manifestUrl: manifestUrl,
    id: id,
    name: name,
    version: version,
    description: description,
    logo: logo,
    streams: streams,
    subtitles: subtitles,
    configurable: configurable,
    streamTypes: streamTypes,
    streamPrefixes: streamPrefixes,
    subtitleTypes: subtitleTypes,
    subtitlePrefixes: subtitlePrefixes,
    enabled: enabled ?? this.enabled,
    catalogs: catalogs,
    meta: meta,
    metaTypes: metaTypes,
    metaPrefixes: metaPrefixes,
    catalogsRead: catalogsRead,
    addonCatalogs: addonCatalogs,
    needsSetup: needsSetup,
    plugins: plugins,
    browse: browse ?? this.browse,
    catalogsOff: catalogsOff ?? this.catalogsOff,
    comicsOff: comicsOff ?? this.comicsOff,
    novelsOff: novelsOff ?? this.novelsOff,
    pluginsOff: pluginsOff ?? this.pluginsOff,
    adultOn: adultOn ?? this.adultOn,
    picked: picked ?? this.picked,
    cloudstream: cloudstream,
    adult: adult,
  );

  /// A plugin repository as an addon: films and shows' streams, from its plugins; and the
  /// catalogs of those you browse ([browse]; not picked yet: a scraper list's that list titles,
  /// none of a Vega provider's), with their titles' details.
  factory Addon.ofPlugins(
    PluginRepoInfo r, {
    List<String>? browse,
    List<String> comicsOff = const [],
    List<String> novelsOff = const [],
    List<String> pluginsOff = const [],
    List<String> adultOn = const [],
    List<String> picked = const [],
  }) {
    final cs = r.plugins.any((p) => p.cs != null);
    // (of a CloudStream repository only what you picked counts, and its rows start off)
    if (cs) {
      r = PluginRepoInfo(url: r.url, name: r.name, plugins: [for (final p in r.plugins) if (picked.contains(p.id) && !p.cs!.down) p]);
      browse ??= const [];
      adultOn = [for (final p in r.plugins) if (p.isAdult) p.id];
    }
    final on = browse ?? [for (final p in r.plugins) if ((!p.isAdult || adultOn.contains(p.id)) && !p.vega && !p.comic && !p.novel && p.catalogs.isNotEmpty) p.id];
    final videoPlugins = [for (final p in r.plugins) if (!p.comic && !p.novel && !pluginsOff.contains(p.id) && !(p.types.length == 1 && p.types.first == 'live')) p];
    final hasVideo = videoPlugins.isNotEmpty;
    final derivedTypes = <String>{};
    final allAnimePlugins =
        hasVideo &&
        videoPlugins.every((p) {
          if (p.isShorts) return false;
          final low = '${p.id} ${p.name} ${r.name} ${r.url}'.toLowerCase();
          return p.types.contains('anime') ||
              p.catalogs.any((c) => c.type.toLowerCase() == 'anime') ||
              Addons.isAnimeIdentifier(low);
        });
    if (allAnimePlugins) {
      derivedTypes.add('anime');
    } else {
      for (final p in videoPlugins) {
        if (p.isShorts) derivedTypes.add('shorts');
        if (!p.isShortsOnly) {
          for (final t in p.types) {
            if (t == 'movie') derivedTypes.add('movie');
            if (t == 'tv' || t == 'series') derivedTypes.add('series');
            if (t == 'anime') derivedTypes.add('anime');
          }
          for (final c in p.catalogs) {
            if (c.type == 'movie') derivedTypes.add('movie');
            if (c.type == 'series') derivedTypes.add('series');
            if (c.type == 'anime') derivedTypes.add('anime');
          }
        }
      }
    }
    return Addon(
      manifestUrl: r.url,
      id: 'plugins.${PluginRepos.repoKey(r.url)}',
      name: r.name,
      description: cs && r.plugins.isEmpty ? tr('A CloudStream repository. Pick the extensions you want from it.') : pluginsAbout(r.plugins),
      streams: hasVideo,
      streamTypes: !hasVideo
          ? const []
          : (derivedTypes.isEmpty ? const ['movie', 'series'] : derivedTypes.toList()),
      plugins: true,
      // (comic and novel plugins belong in Manga / Novels instead)
      catalogs: [
        for (final p in r.plugins)
          if (!pluginsOff.contains(p.id) &&
              !p.comic &&
              !p.novel &&
              ((p.isAdult && (AppSettings.showAdultHomeCatalogs.value || adultOn.contains(p.id))) ||
                  (!p.isAdult && on.contains(p.id))))
            for (final c in p.catalogs) PluginCatalogs.addonCatalog(p, c),
      ],
      // (its titles' details stay, with their catalogs off: they are in your history)
      meta: r.plugins.any((p) => p.catalogs.isNotEmpty && !pluginsOff.contains(p.id) && !p.comic && !p.novel),
      metaPrefixes: hasVideo || cs ? [PluginCatalogs.prefix(r.url)] : const [],
      browse: on,
      comicsOff: comicsOff,
      novelsOff: novelsOff,
      pluginsOff: pluginsOff,
      adultOn: cs ? const [] : adultOn,
      picked: picked,
      cloudstream: cs,
      adult: Addons.isAdultRepo('${r.name} ${r.url}') ||
          (videoPlugins.isNotEmpty && videoPlugins.every((p) => p.isAdult)),
    );
  }

  /// "12 plugins: A, B, C and 9 more".
  static String pluginsAbout(List<PluginEntry> l) {
    final names = l.map((p) => p.name).toList();
    final shown = names.take(3).join(', ');
    return names.length > 3
        ? trn(l.length, '{n} plugin: {names} and {more} more', '{n} plugins: {names} and {more} more', {'names': shown, 'more': names.length - 3})
        : trn(l.length, '{n} plugin: {names}', '{n} plugins: {names}', {'names': shown});
  }

  /// From a manifest (https://github.com/Stremio/stremio-addon-sdk/blob/master/docs/api/responses/manifest.md).
  factory Addon.fromManifest(String url, Map<String, dynamic> j) {
    final resources = (j['resources'] as List?) ?? const [];
    List<String> strings(Object? v) => [for (final x in (v as List?) ?? const []) '$x'];
    final rootTypes = strings(j['types']);
    final rootPrefixes = strings(j['idPrefixes']);
    Map<dynamic, dynamic>? res(String n) => resources.whereType<Map>().where((r) => r['name'] == n).firstOrNull;
    bool has(String n) => resources.any((r) => r == n) || res(n) != null;
    List<String> types(String n) => res(n)?['types'] != null ? strings(res(n)!['types']) : rootTypes;
    List<String> prefixes(String n) => res(n)?['idPrefixes'] != null ? strings(res(n)!['idPrefixes']) : rootPrefixes;
    final hints = j['behaviorHints'] is Map ? j['behaviorHints'] as Map : const {};
    final logo = '${j['logo'] ?? ''}';
    return Addon(
      manifestUrl: url,
      id: '${j['id'] ?? url}',
      name: '${j['name'] ?? 'Addon'}'.trim(),
      version: '${j['version'] ?? ''}',
      description: '${j['description'] ?? ''}'.trim(),
      logo: logo.startsWith('http') ? logo : null,
      streams: has('stream'),
      subtitles: has('subtitles'),
      configurable: hints['configurable'] == true,
      streamTypes: types('stream'),
      streamPrefixes: prefixes('stream'),
      subtitleTypes: types('subtitles'),
      subtitlePrefixes: prefixes('subtitles'),
      catalogs: [for (final c in (j['catalogs'] is List ? j['catalogs'] as List : const [])) ?AddonCatalog.fromManifest(c)],
      meta: has('meta'),
      metaTypes: types('meta'),
      metaPrefixes: prefixes('meta'),
      addonCatalogs: [for (final c in (j['addonCatalogs'] is List ? j['addonCatalogs'] as List : const [])) ?AddonCatalog.fromManifest(c)],
      needsSetup: hints['configurationRequired'] == true,
      adult: hints['adult'] == true || j['adult'] == true || rootTypes.any(Addons.isAdultRepo),
    );
  }

  Map<String, dynamic> toJson() => {
    'url': manifestUrl,
    'id': id,
    'name': name,
    'version': version,
    'description': description,
    'logo': ?logo,
    'streams': streams,
    'subtitles': subtitles,
    'configurable': configurable,
    'st': streamTypes,
    'sp': streamPrefixes,
    'ut': subtitleTypes,
    'up': subtitlePrefixes,
    'on': enabled,
    'cat': [for (final c in catalogs) c.toJson()],
    if (meta) 'meta': true,
    if (metaTypes.isNotEmpty) 'mt': metaTypes,
    if (metaPrefixes.isNotEmpty) 'mp': metaPrefixes,
    if (addonCatalogs.isNotEmpty) 'ac': [for (final c in addonCatalogs) c.toJson()],
    if (plugins) 'pl': true,
    'pb': ?browse,
    if (comicsOff.isNotEmpty) 'co': comicsOff,
    if (novelsOff.isNotEmpty) 'no': novelsOff,
    if (pluginsOff.isNotEmpty) 'po': pluginsOff,
    if (adultOn.isNotEmpty) 'ao': adultOn,
    if (cloudstream) 'cs': true,
    if (picked.isNotEmpty) 'pk': picked,
    if (catalogsOff.isNotEmpty) 'cf': catalogsOff,
    if (adult) 'ad': true,
  };

  static Addon? fromJson(Map<String, dynamic> j) {
    try {
      List<String> l(String k) => [for (final x in (j[k] as List?) ?? const []) '$x'];
      return Addon(
        manifestUrl: j['url'] as String,
        id: j['id'] as String,
        name: j['name'] as String,
        version: j['version'] as String? ?? '',
        description: j['description'] as String? ?? '',
        logo: j['logo'] as String?,
        streams: j['streams'] == true,
        subtitles: j['subtitles'] == true,
        configurable: j['configurable'] == true,
        streamTypes: l('st'),
        streamPrefixes: l('sp'),
        subtitleTypes: l('ut'),
        subtitlePrefixes: l('up'),
        enabled: j['on'] != false,
        catalogs: [for (final c in (j['cat'] is List ? j['cat'] as List : const [])) ?AddonCatalog.fromJson(c)],
        meta: j['meta'] == true,
        metaTypes: l('mt'),
        metaPrefixes: l('mp'),
        catalogsRead: j.containsKey('cat'),
        addonCatalogs: [for (final c in (j['ac'] is List ? j['ac'] as List : const [])) ?AddonCatalog.fromJson(c)],
        plugins: j['pl'] == true,
        browse: j['pb'] is List ? [for (final x in j['pb'] as List) '$x'] : null,
        comicsOff: l('co'),
        novelsOff: l('no'),
        pluginsOff: l('po'),
        adultOn: l('ao'),
        cloudstream: j['cs'] == true,
        picked: l('pk'),
        catalogsOff: l('cf'),
        adult: j['ad'] == true,
      );
    } catch (_) {
      return null;
    }
  }
}

/// An episode of a title from a metadata addon, as the stream addons know it: the id its video
/// goes by, and where IMDb counts it (when the addon says so, or its numbers are IMDb's own).
@immutable
class AddonVideoRef {
  const AddonVideoRef({required this.season, required this.episode, required this.id, this.imdbSeason, this.imdbEpisode, this.inline = const []});
  final int season;
  final int episode;
  final String id;
  final int? imdbSeason;
  final int? imdbEpisode;

  /// The streams its addon put in the episode itself.
  final List<Map<String, dynamic>> inline;
}

/// What to ask addons for: one film, or one episode, under every id we know for it.
@immutable
class AddonTarget {
  const AddonTarget({
    required this.type,
    this.imdb,
    this.tmdb,
    this.kitsu,
    this.season,
    this.episode,
    this.anime = false,
    this.from,
    this.title,
    this.year,
    this.raw,
    this.video,
    this.imdbSeason,
    this.imdbEpisode,
    this.videos = const [],
    this.inline = const [],
    this.inlineFrom,
  });
  final String type; // movie, series (an addon title: whatever its addon calls it)
  final String? imdb;
  final int? tmdb;
  final int? kitsu;
  final int? season;
  final int? episode; // anime: counted straight through
  final bool anime;

  /// The AniList title it was opened from: plugins look titles up by name.
  final Anime? from;

  /// Its name and year, for the built-in source, which searches by title (Stremio addons go
  /// by the ids above). Not set for anime.
  final String? title;
  final int? year;

  /// A title from a metadata addon: its own id (`tt0944947`, `kitsu:7442`, `yt_id:…`), and for an
  /// episode the id its video goes by (`tt0944947:1:1`, `kitsu:7442:1`). An addon that takes
  /// these ids is asked for them as they are, the way Stremio asks.
  final String? raw;
  final String? video;

  /// Where IMDb counts the episode, for addons that only take IMDb's ids (null: unknown).
  final int? imdbSeason;
  final int? imdbEpisode;

  /// Every episode of that addon title, to find another episode's ids by.
  final List<AddonVideoRef> videos;

  /// Streams its details carry for this film or episode themselves (a video's `streams`), and
  /// the addon they came from: listed as that addon's own on the sources screen.
  final List<Map<String, dynamic>> inline;
  final Addon? inlineFrom;

  AddonTarget withEpisode(int? season, int? episode) {
    if (raw != null) {
      final v = videos.where((v) => v.season == season && v.episode == episode).firstOrNull;
      return AddonTarget(
        type: type,
        imdb: imdb,
        tmdb: tmdb,
        season: season,
        episode: episode,
        title: title,
        year: year,
        raw: raw,
        video: v?.id,
        imdbSeason: v?.imdbSeason,
        imdbEpisode: v?.imdbEpisode,
        videos: videos,
        inline: v?.inline ?? const [],
        inlineFrom: inlineFrom,
      );
    }
    return AddonTarget(type: type, imdb: imdb, tmdb: tmdb, kitsu: kitsu, season: season, episode: episode, anime: anime, from: from, title: title, year: year);
  }

  /// The id [prefixes] understands (an addon that names none takes IMDb ids), or null.
  String? idFor(List<String> prefixes) {
    bool takes(String id) => prefixes.isEmpty ? id.startsWith('tt') : prefixes.any(id.startsWith);
    if (raw != null) {
      final episodeOf = video != null || (season != null && episode != null);
      final own = video ?? (episodeOf ? '$raw:$season:$episode' : raw!);
      if (takes(own)) return own;
      // IMDb's and TMDB's ids, for an episode only where IMDb's numbers for it are known
      final s = imdbSeason, e = imdbEpisode;
      final known = !episodeOf || type == 'movie' || (s != null && e != null);
      for (final id in [
        if (imdb != null && known) episodeOf && type != 'movie' ? '$imdb:$s:$e' : imdb!,
        if (tmdb != null && known) episodeOf && type != 'movie' ? 'tmdb:$tmdb:$s:$e' : 'tmdb:$tmdb',
      ]) {
        if (takes(id)) return id;
      }
      return null;
    }
    final series = isSeriesType;
    final tt = imdb == null ? null : (anime ? (series ? null : imdb) : (series ? '$imdb:$season:$episode' : imdb));
    final kt = kitsu == null ? null : (series ? 'kitsu:$kitsu:$episode' : 'kitsu:$kitsu');
    final tm = tmdb == null || anime ? null : (series ? 'tmdb:$tmdb:$season:$episode' : 'tmdb:$tmdb');
    for (final id in anime ? [kt, tt] : [tt, tm]) {
      if (id == null) continue;
      if (prefixes.isEmpty ? id.startsWith('tt') : prefixes.any(id.startsWith)) return id;
    }
    return null;
  }

  /// Whether this target represents an episodic catalog/series type (including Short Dramas).
  bool get isSeriesType => type == 'series' || type == 'shorts' || type == 'short';

  /// Whether [streamTypes] applies to a given [mediaType] (`shorts` never matches plain `series`).
  static bool typeMatches(String mediaType, {required bool anime, required List<String> streamTypes}) {
    if (streamTypes.isEmpty) return true;
    final t = mediaType.toLowerCase();
    if (t == 'shorts' || t == 'short') {
      return streamTypes.contains('shorts') || streamTypes.contains('short');
    }
    return streamTypes.contains(t) || (anime && streamTypes.contains('anime'));
  }

  bool typeOk(List<String> types) => typeMatches(type, anime: anime, streamTypes: types);

  static final _ptt = ParseTorrentTitle();
  static String _plainTitle(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  static final _explicitSeRe = RegExp(r'\bS(\d{1,2})[\s._-]*E(\d{1,3})\b|\b(\d{1,2})x(\d{1,3})\b', caseSensitive: false);
  static final _packWordRe = RegExp(r'\b(complete|season[\s._-]?\d+|s\d{1,2}\b(?!e\d)|e\d{1,3}[\s._-]*[-–][\s._-]*e?\d{1,3})\b', caseSensitive: false);

  /// Conservative release verification for [s] against this target:
  /// rejects explicit wrong-episode (`SxxExx` / `NxNN`) releases, and for torrent/usenet
  /// or named files verifies normalized release title and movie release year (+/- 1).
  bool matchesStream(AddonStream s) {
    final firstDesc = s.description.split('\n').firstWhere((l) => l.trim().isNotEmpty, orElse: () => s.text);
    final probe = (s.filename?.trim().isNotEmpty == true ? s.filename! : firstDesc).trim();
    if (probe.isEmpty) return true;

    final wantSeason = imdbSeason ?? season;
    final wantEpisode = imdbEpisode ?? episode;
    if (isSeriesType && wantSeason != null && wantEpisode != null && !anime) {
      final matches = _explicitSeRe.allMatches(probe).toList();
      if (matches.isNotEmpty) {
        final ok = matches.any((m) {
          final ms = int.tryParse(m.group(1) ?? m.group(3) ?? '');
          final me = int.tryParse(m.group(2) ?? m.group(4) ?? '');
          return ms == wantSeason && me == wantEpisode;
        });
        if (!ok) return false;
      }
    }

    if (!s.torrent && !s.usenet && (s.filename == null || s.filename!.trim().isEmpty)) {
      return true;
    }

    try {
      final p = _ptt.parse(probe);
      final wantTitle = title == null ? '' : _plainTitle(title!);
      final gotTitle = _plainTitle('${p['title'] ?? ''}');
      if (wantTitle.isNotEmpty && gotTitle.isNotEmpty) {
        final minLen = wantTitle.length < gotTitle.length ? wantTitle.length : gotTitle.length;
        final close = minLen >= 4 ? (gotTitle.contains(wantTitle) || wantTitle.contains(gotTitle)) : gotTitle == wantTitle;
        if (!close) return false;
      }

      if (type == 'movie' && year != null) {
        final pYear = p['year'] as int?;
        if (pYear != null && (pYear - year!).abs() > 1) return false;
      }

      if (isSeriesType && !anime && (wantSeason != null || wantEpisode != null)) {
        final pSeason = p['season'] as int?;
        final pEpisode = p['episode'] as int?;
        final range = p['episodeRange'] as List<int>?;
        if (wantSeason != null && pSeason != null && pSeason != wantSeason) return false;
        final inRange = wantEpisode != null && range != null && wantEpisode >= range[0] && wantEpisode <= range[1];
        final isPack = pEpisode == null && _packWordRe.hasMatch(probe);
        if (wantEpisode != null && pEpisode != null && pEpisode != wantEpisode && !inRange && !isPack) {
          return false;
        }
      }
    } catch (_) {}
    return true;
  }
}

/// One stream an addon offered, with what its text says about it read out: quality, source,
/// codec, HDR, audio, languages, size, seeders and whether a debrid service has it cached.
class AddonStream {
  AddonStream({
    required this.addon,
    required this.url,
    required this.text,
    this.name = '',
    this.description = '',
    this.filename,
    this.bingeGroup,
    this.headers = const {},
    this.sizeBytes,
    this.infoHash,
    this.fileIdx,
    this.trackers = const [],
    this.external,
    this.subtitles = const [],
    this.qualities = const [],
    this.hls,
    this.plugin,
    this.nzbUrl,
    this.usenetServers = const [],
    this.fileMustInclude,
    this.usenetRelease,
    this.thumbsVtt,
  });
  final Addon addon;
  final String? thumbsVtt;

  /// A release on Usenet: its NZB, which the Usenet engine opens (lib/data/usenet). From an
  /// addon (Stremio's `nzbUrl`) or from your own indexers (the built-in Usenet source).
  final String? nzbUrl;
  bool get usenet => nzbUrl != null;

  /// The Usenet servers an addon names for its NZB (Stremio's `servers`, `nntps://user:pass@host`
  /// addresses); empty: your own providers (Settings > Usenet).
  final List<String> usenetServers;

  /// Which file of the release to play, by a pattern the addon gives (Stremio's
  /// `fileMustInclude`); [fileIdx] names it by its place instead.
  final String? fileMustInclude;

  /// What your indexers said of a release the built-in Usenet source found: the indexer, the
  /// release's name, size, age, and how it went before (lib/data/usenet/usenet_release.dart).
  final Object? usenetRelease;

  /// An HLS playlist, said by its source (a plugin's link need not end in .m3u8); null: by its link.
  final bool? hls;
  final String url; // empty for a torrent, and for a plugin's link still to be found on this device

  /// A plugin's link: which plugin found it and which of its links it is (a watch party's guests
  /// run that plugin themselves: [Addons.pluginAgain]).
  final PluginRef? plugin;

  /// A plugin's link the host of a watch party played, to be found again here.
  bool get findHere => plugin != null && url.isEmpty;

  /// Which stream this is in a watch party: a plugin's link by its plugin and place (each device
  /// finds its own link), a torrent by its file, anything else by its link.
  String get partyKey => plugin?.key ?? (torrent ? '$infoHash:$fileIdx' : (usenet ? '$nzbUrl#${fileIdx ?? ''}' : url));

  /// The same video as [o]: a torrent's file, a Usenet release's file, or the same link.
  bool sameAs(AddonStream o) => torrent
      ? o.torrent && infoHash == o.infoHash && fileIdx == o.fileIdx
      : usenet
      ? o.usenet && nzbUrl == o.nzbUrl && fileIdx == o.fileIdx && fileMustInclude == o.fileMustInclude
      : !o.torrent && !o.usenet && url == o.url;

  /// Not a video VyseTV plays but a link that opens elsewhere: a web page (`externalUrl`), a
  /// YouTube video (`ytId`, opened on YouTube), or a Stremio link (`stremio:///detail/…`, opened
  /// in VyseTV). Listed after what plays; never picked by autoplay.
  final String? external;

  /// The stream's own subtitle files (Stremio's `subtitles` on a stream), offered with it.
  final List<SubtitleTrack> subtitles;

  /// Multiple resolutions offered on the same link (from plugins whose server returns separate URLs).
  final List<({String label, String url})> qualities;
  final String? infoHash; // a torrent, played peer to peer by our engine
  final int? fileIdx; // which file in the torrent (from 0)
  final List<String> trackers;
  bool get torrent => infoHash != null;
  final String text; // the addon's name + description lines, as sent
  final String name; // its name line(s), e.g. Torrentio over 4k
  final String description; // the rest, as the addon formatted it
  final String? filename;
  final String? bingeGroup; // the same release for the next episode
  final Map<String, String> headers;
  final int? sizeBytes;

  static AddonStream? parse(Addon addon, Map<String, dynamic> j) {
    final url = '${j['url'] ?? ''}';
    final hash = '${j['infoHash'] ?? ''}';
    final isTorrent = !url.startsWith('http') && RegExp(r'^[0-9a-fA-F]{40}$').hasMatch(hash);
    // a release on Usenet: its NZB, played through the Usenet engine where it runs
    final nzb = '${j['nzbUrl'] ?? ''}'.trim();
    final isNzb = !url.startsWith('http') && !isTorrent && (nzb.startsWith('https://') || nzb.startsWith('http://')) && UsenetEngine.supported;
    final yt = '${j['ytId'] ?? ''}'.trim(), page = '${j['externalUrl'] ?? ''}'.trim();
    final external = url.startsWith('http') || isTorrent || isNzb
        ? null
        : (yt.isNotEmpty ? 'https://www.youtube.com/watch?v=${Uri.encodeComponent(yt)}' : (page.startsWith('http') || page.startsWith('stremio:') ? page : null));
    // links play directly; torrents and Usenet releases through our engines where they run; a
    // page or YouTube video opens where it lives; anything else (archives) needs Stremio's own
    // server
    if (!url.startsWith('http') && !(isTorrent && Torrents.supported) && !isNzb && external == null) return null;
    final hints = j['behaviorHints'] is Map ? j['behaviorHints'] as Map : const {};
    final proxy = hints['proxyHeaders'] is Map ? hints['proxyHeaders'] as Map : const {};
    final request = proxy['request'] is Map ? proxy['request'] as Map : const {};
    final streamHeaders = {for (final e in request.entries) '${e.key}': '${e.value}'};
    final text = [j['name'], j['description'] ?? j['title']].whereType<String>().join('\n').trim();
    return AddonStream(
      addon: addon,
      url: url,
      text: text,
      name: '${j['name'] ?? ''}'.trim(),
      description: '${j['description'] ?? j['title'] ?? ''}'.trim(),
      filename: hints['filename'] as String?,
      bingeGroup: hints['bingeGroup'] as String?,
      headers: streamHeaders,
      sizeBytes: (hints['videoSize'] as num?)?.toInt(),
      infoHash: isTorrent ? hash.toLowerCase() : null,
      fileIdx: isTorrent || isNzb ? (j['fileIdx'] as num?)?.toInt() : null,
      nzbUrl: isNzb ? nzb : null,
      usenetServers: [
        if (isNzb)
          for (final s in (j['servers'] is List ? j['servers'] as List : const []))
            if ('$s'.startsWith('nntp://') || '$s'.startsWith('nntps://')) '$s',
      ],
      fileMustInclude: isNzb && '${j['fileMustInclude'] ?? ''}'.trim().isNotEmpty ? '${j['fileMustInclude']}'.trim() : null,
      trackers: [
        if (isTorrent)
          for (final s in (j['sources'] as List?) ?? const [])
            if ('$s'.startsWith('tracker:')) '$s'.substring(8),
      ],
      external: external,
      subtitles: [
        for (final (i, s) in (j['subtitles'] is List ? j['subtitles'] as List : const []).whereType<Map>().indexed)
          if ('${s['url'] ?? ''}'.startsWith('http') &&
              !RegExp(r'(?:_sli\.vtt|/srt/empty\.srt)(?:$|\?)', caseSensitive: false).hasMatch('${s['url']}'))
            streamSubtitle(
              i,
              addon.name,
              '${s['lang'] ?? s['language'] ?? 'eng'}',
              '${s['url']}',
              format: RegExp(r'\.(vtt|ass|ssa)(\?|$)', caseSensitive: false).firstMatch('${s['url']}')?.group(1)?.toLowerCase() ?? 'srt',
              release: '${s['label'] ?? s['name'] ?? ''}'.trim(),
              headers: {
                ...streamHeaders,
                if (s['headers'] is Map)
                  for (final e in (s['headers'] as Map).entries) '${e.key}': '${e.value}',
              },
            ),
      ],
    );
  }

  /// It plays in VyseTV's player (a link or a torrent), rather than opening elsewhere.
  bool get playable => external == null;

  /// Not a stream but a message the addon lists as one, whose link goes nowhere
  /// (`stremio:///`): AIOStreams' "[❌] …" when a debrid service or an addon it asked failed.
  /// It was shown as "Opens in your browser", and on a Samsung TV the browser opened and closed
  /// again (a tester, 2026-11-27). It is shown as what it is, the addon's words.
  bool get notice {
    final e = external;
    if (e == null || !e.startsWith('stremio:')) return false;
    final u = Uri.tryParse(e);
    return u == null || (u.host.isEmpty && u.pathSegments.every((p) => p.isEmpty) && !u.hasQuery);
  }

  // the description and the file name (which often says more), with dots as spaces
  late final String _raw = '$text\n${filename ?? ''}';
  late final String _t = _raw.replaceAll(RegExp(r'[._]'), ' ');
  bool _has(String pattern) => RegExp(pattern, caseSensitive: false).hasMatch(_t);

  /// 4K, 1440p, 1080p, 720p, 480p or SD (unknown). A number says it first (the file name's
  /// before the description's: it is the release's own); the words (4K, UHD, FHD, HD) only
  /// when no number does: "1080p" with "4K" somewhere in the description was taken for 4K, and
  /// testers saw 1080p links badged 4K (2026-12-10).
  late final String quality = _resolution ?? (_has(r'\b4k\b|\buhd\b')
      ? '4K'
      : _has(r'1440p|\b2k\b')
          ? '1440p'
          : _has(r'1080p|\bfhd\b|full ?hd')
              ? '1080p'
              : _has(r'720p|\bhd\b')
                  ? '720p'
                  : _has(r'480p|576p')
                      ? '480p'
                      : 'SD');

  late final String? _resolution = () {
    for (final said in [filename ?? '', text]) {
      final m = RegExp(r'(?:^|[^0-9a-z])(2160|1440|1080|720|576|480)p(?![0-9a-z])', caseSensitive: false).firstMatch(said.replaceAll(RegExp(r'[._]'), ' '));
      if (m != null) {
        return switch (m[1]) { '2160' => '4K', '1440' => '1440p', '1080' => '1080p', '720' => '720p', _ => '480p' };
      }
    }
    return null;
  }();
  int get qualityRank => const {'4K': 5, '1440p': 4, '1080p': 3, '720p': 2, '480p': 1}[quality] ?? 0;

  /// The quality filter it falls under: 4K, 1080p (1440p too), 720p or SD.
  String get bucket => switch (quality) {
    '4K' => '4K',
    '1440p' || '1080p' => '1080p',
    '720p' => '720p',
    _ => 'SD',
  };

  late final String? source = _has(r'\bremux\b')
      ? 'Remux'
      : _has(r'blu-?ray|\bbd ?rip\b|\bbr ?rip\b|\bbdremux\b|\bbd\b|\bbd(?=\d{3,4}p)')
          ? 'BluRay'
          : _has(r'web-?dl|\bwebdl\b')
              ? 'WEB-DL'
              : _has(r'web-?rip')
                  ? 'WEBRip'
                  : _has(r'\bhdtv\b')
                      ? 'HDTV'
                      : _has(r'dvd-?rip|\bdvd\b')
                          ? 'DVD'
                          : _has(r'\bcam(?:rip)?\b|\bhd-?cam\b|\btelesync\b|\bhd-?ts\b|\bts\b|\btelecine\b|\bhd-?tc\b')
                              ? 'Cam'
                              : null;

  /// True when the release looks like a camera / telesync / screener copy — checked independently
  /// of [source] so spoofed tags like "WEB-DL HDCAM" or "DVDSCR" still get filtered (upstream #9).
  bool get isCam =>
      source == 'Cam' ||
      _has(
        r'\b(?:hd-?)?cam(?:rip|-?rip)?\b|\bhq-?cam\b|\btele-?sync(?:h)?\b|\b(?:hd-?)?ts(?:rip|-?rip)?\b|\btele-?cine\b|\b(?:hd-?)?tc\b|\bpre-?dvd\b|\bpdvd\b|\bdvd-?scr(?:eener)?\b|\bscreener\b|\bworkprint\b|\bcam-?ts\b',
      );

  late final String? codec = _has(r'\bav1\b')
      ? 'AV1'
      : _has(r'hevc|x ?265|h ?265')
          ? 'HEVC'
          : _has(r'\bavc\b|x ?264|h ?264')
              ? 'AVC'
              : null;
  late final bool tenBit = _has(r'10 ?bit');

  /// Dolby Vision, HDR10+, HDR10 or HDR.
  late final String? hdr = _has(r'dolby ?vision|\bdovi\b|\bdv\b')
      ? 'Dolby Vision'
      : _has(r'hdr ?10 ?\+|hdr10plus')
          ? 'HDR10+'
          : _has(r'hdr ?10')
              ? 'HDR10'
              : _has(r'\bhdr\b')
                  ? 'HDR'
                  : null;

  late final String? audio = [
    if (_has(r'atmos')) 'Atmos',
    if (_has(r'true ?hd'))
      'TrueHD'
    else if (_has(r'dts ?-?hd ?(ma)?|dts ?x\b'))
      'DTS-HD'
    // release names stick the channels on: DD5.1, AAC2.0
    else if (_has(r'\bdts(?=\d|\b)'))
      'DTS'
    else if (_has(r'\bddp|dd\+|e-?ac-?3|eac3'))
      'Dolby Digital+'
    else if (_has(r'\bdd(?=\d|\b)|\bac-?3\b|dolby digital'))
      'Dolby Digital'
    else if (_has(r'\bflac(?=\d|\b)'))
      'FLAC'
    else if (_has(r'\baac(?=\d|\b)'))
      'AAC'
    else if (_has(r'\bopus(?=\d|\b)'))
      'Opus',
  ].join(' ').trim().let((s) => s.isEmpty ? null : s);

  // "Atmos.7.1" and "DDP5.1", but not the tail of a version number like 2.5.1
  late final String? channels = RegExp(r'(?<!\d)(?<!\d\.)([2578])[ .]([01])(?![\d])').firstMatch(_raw)?.let((m) => '${m[1]}.${m[2]}');

  /// 7.1 → 71, 5.1 → 51, stereo → 20; 0 when it doesn't say.
  late final int channelRank = ((double.tryParse(channels ?? '') ?? 0) * 10).round();

  /// Atmos over everything, then the lossless tracks, Dolby Digital+, Dolby Digital, the rest.
  late final int audioRank = () {
    final a = audio ?? '';
    final base = a.contains('TrueHD')
        ? 6
        : a.contains('DTS-HD')
        ? 5
        : a.contains('Digital+')
        ? 4
        : a.contains('Dolby Digital')
        ? 3
        : a.contains('DTS') || a.contains('FLAC')
        ? 2
        : a.isEmpty || a == 'Atmos'
        ? 0
        : 1;
    return (a.contains('Atmos') ? 10 : 0) + base;
  }();

  int get sourceRank => const {'Remux': 6, 'BluRay': 5, 'WEB-DL': 4, 'WEBRip': 3, 'HDTV': 2, 'DVD': 1, 'Cam': -5}[source] ?? 0;

  /// How it ranks for "Play best": a cinema recording last whatever it claims, what plays right
  /// away (a link, or cached) first, then the picture (4K down), then the sound (7.1 over 5.1
  /// over stereo, and Atmos over Dolby Digital within each).
  late final int rank = !playable
      ? -1
      : (isCam ? 0 : 10000000) + (cached || !torrent ? 1000000 : 0) + qualityRank * 100000 + channelRank * 1000 + audioRank * 10;

  /// The languages it's in: its flags (🇯🇵 → Japanese), the badge template's language badges, and
  /// "Multi" when it says so.
  List<String> get languages => <String>{
    for (final m in _flags.allMatches(text)) ?_flagLanguage(m[0]!),
    for (final b in Badges.languages(badges)) b.name,
    if (_has(r'\bmulti\b|dual ?audio')) 'Multi',
  }.toList();

  static final _flags = RegExp(r'[\u{1F1E6}-\u{1F1FF}]{2}', unicode: true);

  /// What the badge patterns read: the text and file name, with flags spelled out as languages.
  late final String _badgeText = '$_raw ${[for (final m in _flags.allMatches(text)) ?_flagLanguage(m[0]!)].join(' ')}';

  /// The badges this stream earns from the badge template (4K, Remux, Dolby Vision, Atmos, EN…).
  /// Asked each time (Badges keeps the answers): a stream listed before the template had loaded
  /// gets its badges once it has.
  List<SourceBadge> get badges => Badges.of(_badgeText);

  late final int? seeders = RegExp(r'👤\s*(\d+)').firstMatch(text)?.let((m) => int.tryParse(m[1]!));

  /// Ready to play from a debrid service right away ([RD+], ⚡, "cached").
  late final bool cached = RegExp(r'\[(RD|AD|PM|TB|DL|ED|OC|PKP|EN)\+\]|⚡|\bcached\b|instant', caseSensitive: false).hasMatch(text);

  late final int? size = sizeBytes ??
      RegExp(r'(\d+(?:[.,]\d+)?)\s*(TB|GB|GiB|MB|MiB)\b', caseSensitive: false).firstMatch(text)?.let((m) {
        final n = double.tryParse(m[1]!.replaceAll(',', '.')) ?? 0;
        final u = m[2]!.toUpperCase();
        final mult = u.startsWith('T') ? 1e12 : (u.startsWith('G') ? 1e9 : 1e6);
        return (n * mult).round();
      });

  String? get sizeLabel {
    final s = size;
    if (s == null || s <= 0) return null;
    return s >= 1e9 ? '${(s / 1e9).toStringAsFixed(s >= 1e10 ? 0 : 1)} GB' : '${(s / 1e6).round()} MB';
  }

  /// The release's file name: the hint, or the first line of the description that looks like one.
  late final String? release = filename ??
      text.split('\n').skip(1).map((l) => l.trim()).where((l) => RegExp(r'\S+[.\s]\S+').hasMatch(l) && l.length > 12 && !l.contains('👤')).firstOrNull;

  /// Display label for this stream's source: the plugin name when it came from a bundled
  /// plugin repository, otherwise the addon's name.
  String get sourceName => (addon.plugins && name.trim().isNotEmpty) ? name.trim() : addon.name;

    /// Its site gets [headers] and nothing more: a CloudStream extension says all it wants.
  bool get exactHeaders => plugin?.cs == true && url.isNotEmpty;

  /// The playable source for the player: the addon's own name as the server.
  StreamSource toSource() => StreamSource(
    url: url,
    server: sourceName,
    quality: quality,
    referrer: headers['Referer'] ?? headers['referer'] ?? '',
    userAgent: headers['User-Agent'] ?? headers['user-agent'] ?? _ua,
    headers: headers,
    hls: hls ?? url.contains('.m3u8'),
    qualities: qualities,
    playsUrlFirst: qualities.isNotEmpty,
    subtitles: subtitles,
    thumbsVtt: thumbsVtt,
  );
}

/// 🇯🇵 → "Japanese": the country's main language, where there is one clearly.
String? _flagLanguage(String flag) {
  final country = String.fromCharCodes(flag.runes.map((r) => r - 0x1F1E6 + 65));
  const lang = {
    'GB': 'English', 'US': 'English', 'AU': 'English', 'CA': 'English', 'JP': 'Japanese', 'FR': 'French',
    'ES': 'Spanish', 'MX': 'Latino', 'AR': 'Latino', 'DE': 'German', 'IT': 'Italian', 'RU': 'Russian',
    'UA': 'Ukrainian', 'KR': 'Korean', 'CN': 'Chinese', 'TW': 'Chinese', 'HK': 'Chinese', 'IN': 'Hindi',
    'BR': 'Portuguese', 'PT': 'Portuguese', 'NL': 'Dutch', 'PL': 'Polish', 'TR': 'Turkish', 'SA': 'Arabic',
    'AE': 'Arabic', 'EG': 'Arabic', 'SE': 'Swedish', 'DK': 'Danish', 'NO': 'Norwegian', 'FI': 'Finnish',
    'GR': 'Greek', 'IL': 'Hebrew', 'TH': 'Thai', 'VN': 'Vietnamese', 'ID': 'Indonesian', 'CZ': 'Czech',
    'HU': 'Hungarian', 'RO': 'Romanian', 'BG': 'Bulgarian', 'IR': 'Persian',
  };
  return lang[country];
}

extension _Let<T> on T {
  R let<R>(R Function(T) f) => f(this);
}

/// One step of your autoplay order: what a source has to be for the step to take it. A part
/// left open (null) isn't asked about.
@immutable
class AutoplayStep {
  const AutoplayStep({this.quality, this.audio, this.channels});
  final String? quality; // one of [qualities]
  final String? audio; // one of [audios]
  final String? channels; // one of [layouts]

  static const qualities = ['4K', '1080p', '720p', 'SD'];
  static const audios = ['Atmos', 'TrueHD', 'DTS-HD', 'Dolby Digital+', 'Dolby Digital', 'DTS', 'AAC'];
  static const layouts = ['7.1', '5.1', '2.0'];

  /// A family takes its better members too: Dolby Digital also takes Dolby Digital+, and DTS
  /// takes DTS-HD.
  bool matches(AddonStream s) =>
      (quality == null || s.bucket == quality) && (audio == null || (s.audio ?? '').contains(audio!)) && (channels == null || s.channels == channels);

  String get label => quality == null && audio == null && channels == null ? tr('Anything') : [?quality, ?audio, ?channels].join(' · ');

  Map<String, String> toJson() => {'q': ?quality, 'a': ?audio, 'c': ?channels};

  static AutoplayStep? fromJson(Object? j) {
    if (j is! Map) return null;
    String? one(String key, List<String> of) => of.contains(j[key]) ? j[key] as String : null;
    return AutoplayStep(quality: one('q', qualities), audio: one('a', audios), channels: one('c', layouts));
  }
}

/// Your own order for "Autoplay the best source" (Settings → Playback): steps it tries from the
/// top down. With none, it goes by [AddonStream.rank]: 4K first, then the best sound.
class AutoplayOrder {
  static List<AutoplayStep> get steps {
    try {
      return [for (final j in json.decode(AppSettings.autoplayOrder.value) as List) ?AutoplayStep.fromJson(j)];
    } catch (_) {
      return const [];
    }
  }

  static void save(List<AutoplayStep> steps) => AppSettings.autoplayOrder.set(steps.isEmpty ? '' : json.encode([for (final s in steps) s.toJson()]));

  /// [streams] in the order autoplay tries them. Each goes to the first step that takes it
  /// (a cinema recording to none: it only ever plays as a last resort), and what no step takes
  /// comes last, or is left out when you've said only your steps count. Within a step the best
  /// first ([Addons.byBest]; ties stay as the addons sent them).
  ///
  /// A step's best two lead, then the next step's: when one doesn't play, the fallback moves
  /// down your order rather than through every copy of the same thing.
  static List<AddonStream> arrange(Iterable<AddonStream> streams) {
    final order = steps;
    final groups = [for (var i = 0; i <= order.length; i++) <(int, AddonStream)>[]];
    for (final (i, s) in streams.indexed) {
      if (!s.playable) continue; // (a page or a YouTube video: opened by hand, never played by itself)
      final step = s.isCam ? -1 : order.indexWhere((x) => x.matches(s));
      groups[step < 0 ? order.length : step].add((i, s));
    }
    if (order.isNotEmpty && !AppSettings.autoplayRest.value) groups.last.clear();
    final avoidSoftAv1 = AppSettings.avoidSoftwareAv1.value && DecodeCheck.cachedHardwareAv1 == false;
    int softAv1Rank(AddonStream s) => avoidSoftAv1 && s.codec == 'AV1' ? 1 : 0;
    for (final g in groups) {
      g.sort((a, b) {
        final av1 = softAv1Rank(a.$2) - softAv1Rank(b.$2);
        if (av1 != 0) return av1;
        final d = Addons.byBest(a.$2, b.$2);
        return d != 0 ? d : a.$1 - b.$1;
      });
    }
    return [
      for (final g in groups) ...g.take(2).map((e) => e.$2),
      for (final g in groups) ...g.skip(2).map((e) => e.$2),
    ];
  }
}

/// A source whose search failed outright, found nothing, and can say why: one line each (the
/// built-in Usenet source, an indexer per line). Never carries a key or a server's raw words.
class SourceSearchFailed implements Exception {
  const SourceSearchFailed(this.notes);
  final List<String> notes;

  @override
  String toString() => notes.join('\n');
}

/// A stream picked on the sources screen, and what it was picked for (to find the next
/// episode's on the same addon).
class AddonPick {
  const AddonPick(this.stream, this.target, {this.rest = const []});
  final AddonStream stream;
  final AddonTarget target;
  final List<AddonStream> rest;
}

/// Persisted list of streams reported as wrong title or broken file, so they sort last
/// and are skipped by autoplay and auto-swap.
class ReportedBadStreams {
  static String? _rawLoaded;
  static List<String> _keys = const [];

  static List<String> _load() {
    final raw = AppSettings.reportedBadStreams.value;
    if (_rawLoaded == raw) return _keys;
    _rawLoaded = raw;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return _keys = [for (final x in decoded) if (x is String && x.isNotEmpty) x];
      }
    } catch (_) {}
    return _keys = const [];
  }

  static void _save(List<String> next) {
    final capped = next.length > 100 ? next.sublist(next.length - 100) : next;
    _keys = capped;
    final raw = jsonEncode(capped);
    _rawLoaded = raw;
    AppSettings.reportedBadStreams.set(raw);
  }

  static String keyOf(AddonStream s) =>
      '${s.addon.manifestUrl}|${s.infoHash ?? ''}|${s.nzbUrl ?? ''}|${s.fileIdx ?? ''}|${s.url}|${s.name}|${s.description}';

  static bool isBad(AddonStream s) => _load().contains(keyOf(s));

  static void report(AddonStream s) {
    final k = keyOf(s);
    final cur = _load();
    if (cur.contains(k)) return;
    _save([...cur, k]);
  }

  static void clear(AddonStream s) {
    final k = keyOf(s);
    final cur = _load();
    if (!cur.contains(k)) return;
    _save([for (final x in cur) if (x != k) x]);
  }

  static bool toggle(AddonStream s) {
    if (isBad(s)) {
      clear(s);
      return false;
    }
    report(s);
    return true;
  }

  static void clearAll() => _save(const []);
}

/// Connection health for an installed addon, updated on refresh or stream fetches.
enum AddonHealth { unknown, ok, unreachable }

/// Your Stremio addons: installing, turning on and off, ordering, and asking them for streams and
/// subtitles. The list lives in the synced settings.
class Addons {
  static final list = ValueNotifier<List<Addon>>(const []);
  static final health = ValueNotifier<Map<String, AddonHealth>>(const {});
  static bool _started = false;

  static void _setHealth(String manifestUrl, AddonHealth status) {
    if (health.value[manifestUrl] == status) return;
    health.value = {...health.value, manifestUrl: status};
  }

  static void start() {
    if (_started) return;
    _started = true;
    AppSettings.addons.addListener(_load);
    AppSettings.showAdultHomeCatalogs.addListener(_onAdultVisibilityChanged);
    _load();
    unawaited(_rehydrateLocalPlugins());
    if (AppSettings.addonsAutoUpdate.value) unawaited(refresh());
  }

  static void _onAdultVisibilityChanged() {
    unawaited(_rehydrateLocalPlugins());
  }

  /// Recomputes cached plugin-repository categories/streamTypes from local disk on startup so
  /// existing installs immediately pick up updated category inference without network requests.
  static Future<void> _rehydrateLocalPlugins() async {
    final cur = [...list.value];
    var changed = false;
    for (var i = 0; i < cur.length; i++) {
      final a = cur[i];
      if (!a.plugins) continue;
      final info = await PluginRepos.local(a.manifestUrl);
      if (info == null) continue;
      final rebuilt = Addon.ofPlugins(info, browse: a.browse, comicsOff: a.comicsOff, novelsOff: a.novelsOff, pluginsOff: a.pluginsOff, adultOn: a.adultOn, picked: a.picked)
          .copyWith(enabled: a.enabled, catalogsOff: a.catalogsOff);
      final sameTypes =
          rebuilt.streamTypes.length == a.streamTypes.length &&
          rebuilt.streamTypes.every((t) => a.streamTypes.contains(t));
      // (a repository added before its 18+ plugins started off: their catalogs leave)
      final sameCatalogs = listEquals([for (final c in rebuilt.catalogs) Addon.catalogKey(c)], [for (final c in a.catalogs) Addon.catalogKey(c)]);
      if (!sameTypes || !sameCatalogs || rebuilt.streams != a.streams || rebuilt.meta != a.meta || rebuilt.adult != a.adult) {
        cur[i] = rebuilt;
        changed = true;
      }
    }
    if (!changed) return;
    _save([for (final a in cur) if (!a.builtIn) a]);
  }

  /// Reads every installed addon's manifest again, at most once a day unless [force]: an addon
  /// that changed what it offers (a configured one's catalogs, a new version) is kept current, in
  /// its place and on or off as you left it. One that doesn't answer stays as it was.
  static Future<void> refresh({bool force = false}) async {
    if (!force && !AppSettings.addonsAutoUpdate.value) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force && now - AppSettings.addonsRefreshed.value < const Duration(days: 1).inMilliseconds) return;
    AppSettings.addonsRefreshed.set(now);
    final fresh = <String, Addon>{};
    final todo = [for (final a in list.value) if (!a.builtIn) a];
    var next = 0;
    Future<void> worker() async {
      while (next < todo.length) {
        final a = todo[next++];
        try {
          // Read latest flags right before refreshing so user toggles during the fetch aren't lost.
          final cur = list.value.where((x) => x.manifestUrl == a.manifestUrl).firstOrNull ?? a;
          fresh[a.manifestUrl] = a.plugins
              ? Addon.ofPlugins(
                  await PluginRepos.install(a.manifestUrl),
                  browse: cur.browse,
                  comicsOff: cur.comicsOff,
                  novelsOff: cur.novelsOff,
                  pluginsOff: cur.pluginsOff,
                  adultOn: cur.adultOn,
                  picked: cur.picked,
                )
              : Addon.fromManifest(a.manifestUrl, await _manifest(a.manifestUrl));
          _setHealth(a.manifestUrl, AddonHealth.ok);
        } catch (_) {
          _setHealth(a.manifestUrl, AddonHealth.unreachable);
        }
      }
    }

    final workers = todo.length < 3 ? todo.length : 3;
    if (workers > 0) await Future.wait([for (var w = 0; w < workers; w++) worker()]);
    if (fresh.isEmpty) return;
    _save([
      for (final a in list.value)
        fresh[a.manifestUrl]?.copyWith(
              enabled: a.enabled,
              browse: a.browse,
              catalogsOff: a.catalogsOff,
              comicsOff: a.comicsOff,
              novelsOff: a.novelsOff,
              pluginsOff: a.pluginsOff,
              adultOn: a.adultOn,
            ) ??
            a,
    ]);
  }

  /// Canonical form of a plugin repo URL so `refs/heads/main` and `main`, casing, or trailing
  /// slashes resolve to the same repo entry instead of creating duplicates.
  static String canonicalRepoUrl(String url) => url
      .trim()
      .toLowerCase()
      .replaceAll('/refs/heads/', '/')
      .replaceFirst(RegExp(r'/+$'), '');

  static List<Addon> deduplicate(List<Addon> items) {
    final seenUrl = <String>{};
    final seenPluginId = <String>{};
    final out = <Addon>[];
    for (final a in items) {
      if (a.builtIn) {
        out.add(a);
        continue;
      }
      final key = canonicalRepoUrl(a.manifestUrl);
      if (!seenUrl.add(key)) continue;
      if (a.plugins && !seenPluginId.add(a.id.toLowerCase())) continue;
      out.add(a);
    }
    return out;
  }

  static void _load() {
    List<Addon> saved;
    try {
      saved = [
        for (final j in (json.decode(AppSettings.addons.value) as List).cast<Map<String, dynamic>>()) ?Addon.fromJson(j),
      ];
    } catch (_) {
      saved = const [];
    }
    final deduped = deduplicate(saved);
    list.value = withBuiltIns(deduped);
    for (final a in list.value) {
      if (!a.builtIn && !a.plugins && !a.catalogsRead && _reread.add(a.manifestUrl)) unawaited(_readAgain(a));
    }
  }

  static final _reread = <String>{};

  /// An addon saved before VyseTV read catalogs: its manifest once more, for what it offers to
  /// browse. Kept as it was if that fails.
  static Future<void> _readAgain(Addon old) async {
    try {
      final fresh = Addon.fromManifest(old.manifestUrl, await _manifest(old.manifestUrl));
      final l = [...list.value];
      final i = l.indexWhere((x) => x.manifestUrl == old.manifestUrl);
      if (i < 0) return;
      l[i] = fresh.copyWith(enabled: l[i].enabled, catalogsOff: l[i].catalogsOff);
      _save(l);
    } catch (_) {}
  }

  static Future<Map<String, dynamic>> _manifest(String url) async {
    final r = await netClient.get(Uri.parse(url), headers: {'User-Agent': _ua, 'Accept': 'application/json'}).timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw StateError('HTTP ${r.statusCode}');
    return json.decode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
  }

  /// [saved] with the built-in addons in it: each stays where you put it and on or off as you
  /// left it (only that is taken from the saved copy; its name and description are the app's),
  /// and one the list doesn't have yet goes at the end, turned on: Usenet turned off, as it has
  /// nothing to search until your indexers and providers are in (Settings > Usenet turns it on).
  static List<Addon> withBuiltIns(List<Addon> saved) {
    Addon? builtIn(Addon a) => Addon.builtIns.where((b) => b.manifestUrl == a.manifestUrl).firstOrNull;
    return [
      for (final a in saved)
        if (!a.builtIn) a else if (builtIn(a) != null) builtIn(a)!.copyWith(enabled: a.enabled),
      for (final b in Addon.builtIns)
        if (!saved.any((a) => a.manifestUrl == b.manifestUrl)) b.manifestUrl == Addon.usenet.manifestUrl ? b.copyWith(enabled: false) : b,
    ];
  }

  static void _save(List<Addon> l) {
    list.value = l;
    AppSettings.addons.set(json.encode([for (final a in l) a.toJson()]));
  }

  /// The addons asked for sources: every one turned on, the built-in Usenet source only once it
  /// can search (a provider and an indexer turned on in Settings > Usenet, on a device the
  /// Usenet engine runs on).
  static List<Addon> get streamAddons => [
    for (final a in list.value)
      if (a.enabled &&
          a.streams &&
          (a.manifestUrl != Addon.usenet.manifestUrl || usenetReady))
        a,
  ];

  /// The built-in Usenet source can search and play here.
  static bool get usenetReady => UsenetEngine.supported && UsenetSourcesStore.current.value.usable;

  /// Whether the built-in Usenet source is turned on (Settings > Usenet, or its row in Addons).
  static bool get usenetOn => list.value.where((a) => a.manifestUrl == Addon.usenet.manifestUrl).firstOrNull?.enabled ?? false;
  static List<Addon> get subtitleAddons => [for (final a in list.value) if (a.enabled && a.subtitles) a];

  /// Whether TMDB, the built-in metadata addon, is on (it is, until you turn it off).
  static bool get tmdbOn => list.value.where((a) => a.manifestUrl == Addon.tmdb.manifestUrl).firstOrNull?.enabled ?? true;

  /// Your metadata addons that are on, in your order (TMDB not among them).
  static List<Addon> get metaAddons => [for (final a in list.value) if (a.enabled && !a.builtIn && a.metadata) a];

  /// Those of them with catalogs to browse.
  static List<Addon> get catalogAddons => [for (final a in metaAddons) if (a.catalogs.isNotEmpty) a];

  /// Home, Discover and search come only from your metadata addons: TMDB is off.
  static bool get addonsOnly => !tmdbOn;

  /// `stremio://host/manifest.json`, a configure page's link, or the manifest's own address.
  static String normalize(String input) {
    var u = input.trim();
    if (u.startsWith('stremio://')) u = 'https://${u.substring(10)}';
    if (!u.startsWith('http')) u = 'https://$u';
    u = u.replaceFirst(RegExp(r'/configure/?$'), '');
    if (!u.endsWith('/manifest.json')) u = '${u.replaceFirst(RegExp(r'/+$'), '')}/manifest.json';
    return u;
  }

  /// Reads the addon's manifest and adds it (or updates it, for a link you already have).
  /// Throws a readable message when it offers nothing VyseTV uses. A new addon with catalogs goes
  /// just above TMDB, so its rows lead on Home; any other goes at the end. A plugin repository's
  /// link (a `repo.json`, or a Vega `manifest.json`: a list) adds it as an addon of its own.
  /// Returns true when [text] marks adult/18+ metadata (e.g., '18+', 'nsfw', 'hentai', 'xxx', 'jav').
  static bool isAdultRepo(String text) => isAdultMetadataText(text);

  /// Returns true when [text] (name, type, or description) declares anime/donghua content.
  static bool isAnimeIdentifier(String text) {
    final low = text.toLowerCase();
    return low.contains('anime') ||
        low.contains('donghua') ||
        low.contains('hentai') ||
        low.contains('hanime') ||
        low.contains('hstream');
  }

  /// Whether [catalog] (from [addon]) belongs in the Anime section rather than Movies or TV Shows.
  static bool isAnimeCatalog(Addon addon, AddonCatalog catalog) {
    final cType = catalog.type.toLowerCase();
    final low = '$cType ${catalog.id} ${catalog.name}'.toLowerCase();
    if (cType == 'anime' ||
        isAnimeIdentifier(low) ||
        (!addon.plugins && isAnimeIdentifier('${addon.name} ${addon.manifestUrl}'))) {
      return true;
    }
    // Live-action movie sites (e.g. Pornhub, XVideos) often include a "Hentai" filter tag;
    // don't pull them into the Anime tab purely on category filter labels.
    if (cType == 'movie') return false;
    const animeGenres = {
      'anime', 'donghua', 'hentai', 'ecchi', 'isekai', 'shounen', 'shonen',
      'shoujo', 'shojo', 'seinen', 'josei', 'mecha', 'ahegao', 'futanari',
      'nekomimi', 'yuri', 'yaoi', 'oppai', 'ova',
    };
    return catalog.genres.any((g) => animeGenres.contains(g.trim().toLowerCase()));
  }

  static Future<Addon> install(String input) async {
    // (a CloudStream repository's own kinds of link, and its short codes)
    final given = normalizeRepoUrl(await csResolve(input) ?? input);
    final said = given.startsWith('http') && csRepoLink(input) != null || csShortCode(input) != null;
    Object? prefetchedJson;
    // a .json link is read as it is: a plugin repository, or a Stremio manifest
    if (given.startsWith('http') && (said || RegExp(r'\.json(\?|#|$)').hasMatch(given))) {
      Object? j;
      String? text;
      try {
        text = await fetchText(given, timeout: const Duration(seconds: 20));
        j = json.decode(text);
        prefetchedJson = j;
      } catch (e) {
        if (!given.endsWith('/manifest.json')) {
          throw e is HttpError && (e.status == 404 || e.status == 410)
              ? tr('That link is gone (404): the file was deleted or moved.')
              : tr("Couldn't read that link. Check it (a repo.json, or an addon's manifest.json).");
        }
      }
      if (isPluginRepo(j)) return _installPlugins(given, text!);
    }
    final url = normalize(input);
    final Map<String, dynamic> j;
    try {
      j = (url == given && prefetchedJson is Map)
          ? Map<String, dynamic>.from(prefetchedJson)
          : await _manifest(url);
    } catch (_) {
      throw tr("Couldn't read that addon. Check the link (it ends in manifest.json).");
    }
    final a = Addon.fromManifest(url, j);
    if ((j['behaviorHints'] is Map) && (j['behaviorHints'] as Map)['configurationRequired'] == true) {
      throw tr('{name} needs setting up first: open its configure page, then paste the link it gives you.', {'name': a.name});
    }
    if (!a.streams && !a.subtitles && !a.metadata && a.addonCatalogs.isEmpty) {
      throw tr("{name} doesn't offer catalogs, details, streams or subtitles, so it has nothing to add here.", {'name': a.name});
    }
    final l = [...list.value];
    final i = l.indexWhere((x) => x.manifestUrl == url || x.id == a.id);
    if (i >= 0) {
      l[i] = a.copyWith(enabled: l[i].enabled);
    } else if (a.catalogs.isNotEmpty) {
      final t = l.indexWhere((x) => x.manifestUrl == Addon.tmdb.manifestUrl);
      l.insert(t < 0 ? l.length : t, a);
    } else {
      l.add(a);
    }
    _save(l);
    return a;
  }

  /// A plugin repository's plugins downloaded to this device, and added (or updated) as an addon
  /// at the end of the list.
  static Future<Addon> _installPlugins(String url, String text) async {
    final PluginRepoInfo info;
    try {
      info = await PluginRepos.install(url, text: text);
    } on FormatException catch (e) {
      throw e.message;
    }
    final l = [...list.value];
    final canon = canonicalRepoUrl(url);
    final i = l.indexWhere((x) => canonicalRepoUrl(x.manifestUrl) == canon);
    final a = Addon.ofPlugins(
      info,
      browse: i >= 0 ? l[i].browse : null,
      comicsOff: i >= 0 ? l[i].comicsOff : const [],
      novelsOff: i >= 0 ? l[i].novelsOff : const [],
      pluginsOff: i >= 0 ? l[i].pluginsOff : const [],
      adultOn: i >= 0 ? l[i].adultOn : const [],
      picked: i >= 0 ? l[i].picked : const [],
    );
    final matchIdx = i >= 0 ? i : l.indexWhere((x) => x.plugins && x.id.toLowerCase() == a.id.toLowerCase());
    if (matchIdx >= 0) {
      l[matchIdx] = a.copyWith(enabled: l[matchIdx].enabled);
    } else if (a.catalogs.isNotEmpty) {
      // (with catalogs, like a metadata addon: just above TMDB, so its rows lead on Home)
      final t = l.indexWhere((x) => x.manifestUrl == Addon.tmdb.manifestUrl);
      l.insert(t < 0 ? l.length : t, a);
    } else {
      l.add(a);
    }
    _save(l);
    return a;
  }

  /// Stremio addon [a]'s catalogs in [off] are turned off (Settings > Addons, "Rows on Home").
  static void setCatalogsOff(Addon a, List<String> off) {
    final l = [...list.value];
    final i = l.indexWhere((x) => x.manifestUrl == a.manifestUrl);
    if (i < 0) return;
    l[i] = l[i].copyWith(catalogsOff: off);
    _save(l);
  }

  /// Plugin repository [a]'s catalogs: those of the plugins in [on] (Settings > Addons), of its
  /// comic plugins all but [comicsOff], and of its novel plugins all but [novelsOff]; of its 18+
  /// ones only those in [adultOn].
  static Future<void> setBrowse(Addon a, List<String> on, {List<String>? comicsOff, List<String>? novelsOff, List<String>? pluginsOff, List<String>? adultOn, List<String>? picked}) async {
    final info = await PluginRepos.local(a.manifestUrl) ?? await PluginRepos.install(a.manifestUrl);
    final l = [...list.value];
    final i = l.indexWhere((x) => x.manifestUrl == a.manifestUrl);
    if (i < 0) return;
    l[i] = Addon.ofPlugins(
      info,
      browse: on,
      comicsOff: comicsOff ?? l[i].comicsOff,
      novelsOff: novelsOff ?? l[i].novelsOff,
      pluginsOff: pluginsOff ?? l[i].pluginsOff,
      adultOn: adultOn ?? l[i].adultOn,
      picked: picked ?? l[i].picked,
    ).copyWith(enabled: l[i].enabled);
    _save(l);
  }

  /// Sets the individually disabled plugin IDs ([off]) for plugin repository [a].
  static Future<void> setPluginsOff(Addon a, List<String> off) async {
    final info = await PluginRepos.local(a.manifestUrl) ?? await PluginRepos.install(a.manifestUrl);
    final l = [...list.value];
    final i = l.indexWhere((x) => x.manifestUrl == a.manifestUrl);
    if (i < 0) return;
    l[i] = Addon.ofPlugins(
      info,
      browse: l[i].browse,
      comicsOff: l[i].comicsOff,
      novelsOff: l[i].novelsOff,
      pluginsOff: off,
    ).copyWith(enabled: l[i].enabled, catalogsOff: l[i].catalogsOff);
    _save(l);
  }

  /// (A built-in addon stays: it is turned off instead. A plugin repository's scripts leave this
  /// device with it.)
  static void remove(Addon a) {
    if (a.builtIn) return setEnabled(a, false);
    if (a.plugins) unawaited(PluginRepos.remove(a.manifestUrl));
    _save([for (final x in list.value) if (x.manifestUrl != a.manifestUrl) x]);
  }
  static void setEnabled(Addon a, bool on) => _save([for (final x in list.value) x.manifestUrl == a.manifestUrl ? x.copyWith(enabled: on) : x]);

  static void move(Addon a, int by) {
    final l = [...list.value];
    final i = l.indexWhere((x) => x.manifestUrl == a.manifestUrl);
    final j = i + by;
    if (i < 0 || j < 0 || j >= l.length) return;
    l.insert(j, l.removeAt(i));
    _save(l);
  }

  // ── what to ask for ──

  static final _imdb = <String, Future<String?>>{};

  /// A film or an episode of a show from TMDB, an anime from AniList, or a title from a metadata
  /// addon (under its own ids: see [MetaAddons.target]).
  static Future<AddonTarget> target(Media m, {int? season, int? episode, Anime? anime}) async {
    if (m.isAddon && anime == null) return MetaAddons.target(m, season: season, episode: episode);
    if (anime != null) {
      final x = await AnimeExtras.of(anime.id);
      final spot = await AnimeTmdb.find(anime, episode ?? 1).timeout(const Duration(seconds: 10), onTimeout: () => null);
      return AddonTarget(
        type: anime.isMovie ? 'movie' : 'series',
        imdb: x.imdbId,
        tmdb: spot?.tmdbId,
        kitsu: x.kitsuId,
        season: spot?.season ?? (anime.isMovie ? null : 1),
        episode: episode,
        imdbSeason: spot?.season,
        imdbEpisode: spot?.episode,
        title: anime.title,
        year: anime.year,
        anime: true,
        from: anime,
      );
    }
    final imdb = await (_imdb[m.key] ??= Tmdb.get('/${m.isTv ? 'tv' : 'movie'}/${m.id}/external_ids').then(
      (j) => (j['imdb_id'] as String?)?.let((s) => s.startsWith('tt') ? s : null),
      onError: (Object _) {
        _imdb.remove(m.key);
        return null;
      },
    ));
    return AddonTarget(
      type: m.isTv ? 'series' : 'movie',
      imdb: imdb,
      tmdb: m.id,
      season: season,
      episode: episode,
      title: m.title,
      year: int.tryParse(m.year ?? ''),
    );
  }

  /// [a]'s playable streams for [t], and how many torrents it offered that only a debrid
  /// service set up in the addon could turn into links. Null when it doesn't cover this kind of
  /// title; throws on failure.
  /// [onSome]: a plugin repository's streams so far, each time one of its plugins finds some (it
  /// asks many sites, some slow); other addons answer all at once. [stop]: whoever asked has left
  /// (a CloudStream extension then stops looking).
  /// When [crossPlugins] is true and [t] belongs to one plugin in a repository, other enabled
  /// plugins in the same repository are also queried by title.
  static Future<({List<AddonStream> streams, int torrents})?> streams(
    Addon a,
    AddonTarget t, {
    void Function(List<AddonStream> soFar)? onSome,
    bool crossPlugins = false,
    Future<void>? stop,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (a.plugins) return _pluginStreams(a, t, onSome, crossPlugins: crossPlugins, stop: stop);
    if (a.manifestUrl == Addon.usenet.manifestUrl) return _usenetStreams(a, t, onSome);
    if (a.builtIn) return _builtInStreams(a, t);
    final id = t.idFor(a.streamPrefixes);
    if (id == null || !t.typeOk(a.streamTypes)) return null;
    try {
      final r = await netClient
          .get(Uri.parse('${a.base}/stream/${t.type}/$id.json'), headers: {'User-Agent': _ua, 'Accept': 'application/json'})
          .timeout(timeout);
      if (r.statusCode != 200) throw StateError('HTTP ${r.statusCode}');
      _setHealth(a.manifestUrl, AddonHealth.ok);
      final j = await decodeJsonBytes(r.bodyBytes);
      final list = (j is Map ? (j['streams'] as List?) ?? const [] : const []).whereType<Map<String, dynamic>>().toList();
      return (
        streams: [for (final s in list) ?AddonStream.parse(a, s)],
        torrents: Torrents.supported ? 0 : list.where((s) => s['infoHash'] != null && s['url'] == null).length,
      );
    } catch (_) {
      _setHealth(a.manifestUrl, AddonHealth.unreachable);
      rethrow;
    }
  }

  /// The built-in source's torrents for [t]. It searches by title, so it needs one (anime has
  /// none here and isn't covered), and for a show a season and an episode. A torrent comes
  /// without a file picked: the episode's file is found by name when it plays.
  static Future<({List<AddonStream> streams, int torrents})?> _builtInStreams(Addon a, AddonTarget t) async {
    final title = t.title;
    final series = t.isSeriesType;
    if (t.anime || title == null || title.trim().isEmpty || !t.typeOk(a.streamTypes)) return null;
    if (series && (t.season == null || t.episode == null)) return null;
    // (an addon title's episode: where IMDb counts it, which release names go by, when known)
    final season = t.imdbSeason ?? t.season, episode = t.imdbEpisode ?? t.episode;
    final hits = await Knaben.search(title: title, series: series, year: t.year, season: season, episode: episode);
    if (!Torrents.supported) return (streams: const <AddonStream>[], torrents: hits.length);
    return (streams: [for (final h in hits) knabenStream(a, h)], torrents: 0);
  }

  /// The built-in Usenet source's results for [t]: your indexers searched from this device,
  /// ranked and filtered by Settings > Usenet, each played from your providers. [onSome] gets
  /// the list as it fills (once every indexer answered, or what came after 5 s; each indexer
  /// as it answers with "Show results as each indexer answers"). Null when the title can't be
  /// searched; when nothing was found because indexers failed, [SourceSearchFailed] says which.
  static Future<({List<AddonStream> streams, int torrents})?> _usenetStreams(Addon a, AddonTarget t, void Function(List<AddonStream>)? onSome) async {
    if (!usenetReady) return null;
    final got = await UsenetSearch.instance.search(a, t, onSome: onSome);
    if (got == null) return null;
    if (got.streams.isEmpty && got.failures.isNotEmpty) throw SourceSearchFailed(got.failures);
    return (streams: got.streams, torrents: 0);
  }

  /// What a plugin repository's plugins found for [t]. They look titles up by name (and TMDB and
  /// IMDb ids), so a title needs one; a show, a season and an episode. Null when not covered.
  static Future<({List<AddonStream> streams, int torrents})?> _pluginStreams(
    Addon a,
    AddonTarget t,
    void Function(List<AddonStream>)? onSome, {
    bool crossPlugins = false,
    Future<void>? stop,
  }) async {
    if (!t.typeOk(a.streamTypes)) {
      PluginLog.add(a.name, ['skipped: type ${t.type} not in ${a.streamTypes}']);
      return null;
    }
    final ask = await _pluginAsk(a.manifestUrl, t);
    if (ask == null) {
      PluginLog.add(a.name, ['skipped: no query (type=${t.type}, title=${t.title}, tmdb=${t.tmdb}, s=${t.season}, e=${t.episode})']);
      return null;
    }
    List<AddonStream> streams(List<PluginHit> hits) => [
      for (final h in hits)
        if (!h.stream.url.startsWith('magnet:') || (Torrents.supported && csMagnet(h.stream.url) != null)) pluginStream(a, h),
    ];
    // One of its plugins' own titles: ask that plugin by its own id; when [crossPlugins] is on,
    // also ask other enabled plugins in the repo by title.
    if (ask.plugin != null) {
      final ownEnabled = !a.pluginsOff.contains(ask.plugin);
      if (!crossPlugins) {
        if (!ownEnabled) return (streams: const <AddonStream>[], torrents: 0);
        final hits = await PluginRepos.findFor(a.manifestUrl, ask.query, only: ask.plugin, picked: a.picked);
        return (streams: streams(hits), torrents: 0);
      }
      final otherQuery = await _pluginQuery(t);
      if (otherQuery == null) {
        if (!ownEnabled) return (streams: const <AddonStream>[], torrents: 0);
        final hits = await PluginRepos.findFor(a.manifestUrl, ask.query, only: ask.plugin, picked: a.picked);
        return (streams: streams(hits), torrents: 0);
      }
      var ownHits = const <PluginHit>[];
      var otherHits = const <PluginHit>[];
      void publish() {
        if (onSome == null) return;
        final merged = streams([...ownHits, ...otherHits]);
        if (merged.isNotEmpty) onSome(merged);
      }

      final disabledOthers = {...a.pluginsOff, ask.plugin!};
      await Future.wait([
        if (ownEnabled)
          PluginRepos.findFor(a.manifestUrl, ask.query, only: ask.plugin, picked: a.picked).then((l) {
            ownHits = l;
            publish();
          }),
        PluginRepos.find(
          a.manifestUrl,
          otherQuery,
          adultOn: a.adultOn,
          picked: a.picked,
          disabled: disabledOthers,
          stop: stop,
          onSome: (l) {
            otherHits = l;
            publish();
          },
        ).then((l) {
          otherHits = l;
          publish();
        }),
      ]);
      return (streams: streams([...ownHits, ...otherHits]), torrents: 0);
    }
    final hits = await PluginRepos.find(
      a.manifestUrl,
      ask.query,
      adultOn: a.adultOn,
      picked: a.picked,
      disabled: a.pluginsOff.toSet(),
      stop: stop,
      onSome: onSome == null ? null : (l) => onSome(streams(l)),
    );
    return (streams: streams(hits), torrents: 0);
  }

  /// A title's page is open: its CloudStream extensions are started now, which takes seconds, so
  /// that they are ready when its sources are asked for. Not on a TV, which has no memory to spare.
  static Future<void> warmExtensions({required bool tv, required bool anime}) async {
    if (!CsHost.ready || PlatformDetector.isTV() || LinuxTv.isTv) return;
    for (final a in [...list.value]) {
      if (a.enabled && a.picked.isNotEmpty) await PluginRepos.csWarm(a.manifestUrl, a.picked, tv: tv, anime: anime);
    }
  }

  /// What the plugins of the repository at [repo] are asked for [t]: one of its plugins' own
  /// titles (from its catalogs) by its own id, that plugin alone ([plugin]); anything else as
  /// [_pluginQuery] says, every plugin. Null when it can't be asked.
  static Future<({Map<String, Object?> query, String? plugin})?> _pluginAsk(String repo, AddonTarget t) async {
    // (an episode of its own goes by its own id; a show of its own whose episodes came from TMDB,
    // by the show's and TMDB's numbers)
    final own = PluginCatalogs.unwrap(repo, t.video) ?? PluginCatalogs.unwrap(repo, t.raw);
    final shorts = t.type == 'shorts' || t.type == 'short';
    if (own != null) {
      final series = t.isSeriesType;
      return (
        query: <String, Object?>{
          'ownId': own.own,
          'type': series ? 'tv' : 'movie',
          'isTv': series,
          'isShorts': shorts,
          'season': series ? t.season : null,
          'episode': series ? t.episode : null,
          'title': t.title,
          'year': t.year,
          'tmdbId': t.tmdb,
          'imdbId': t.imdb,
        },
        plugin: own.plugin,
      );
    }
    final q = await _pluginQuery(t);
    return q == null ? null : (query: q, plugin: null);
  }

  /// What plugins are asked for [t] (the plugin contract's query: plugins/README.md). Null when
  /// it can't be asked: no title known, or a show's episode without its numbers.
  static Future<Map<String, Object?>?> _pluginQuery(AddonTarget t) async {
    if (t.from case final a?) return _animeQuery(a, t.episode);
    final series = t.isSeriesType;
    final shorts = t.type == 'shorts' || t.type == 'short';
    // (an addon title's episode: where IMDb counts it, which sites go by, when known)
    final season = t.imdbSeason ?? t.season, episode = t.imdbEpisode ?? t.episode;
    if (series && (season == null || episode == null)) return null;
    final meta = t.tmdb == null ? null : await getTmdbMetadata('${t.tmdb}', series);
    final title = meta != null && meta.title.isNotEmpty ? meta.title : t.title;
    if (title == null || title.trim().isEmpty) return null;
    return {
      'tmdbId': t.tmdb,
      'imdbId': meta?.imdbId ?? t.imdb,
      'type': series ? 'tv' : 'movie',
      'isTv': series,
      'isShorts': shorts,
      'title': title,
      'originalTitle': meta != null && meta.originalTitle.isNotEmpty ? meta.originalTitle : title,
      'titles': meta != null && meta.titles.isNotEmpty ? meta.titles : [title],
      'isAnime': meta?.isAnime ?? t.anime,
      'year': meta?.year ?? t.year,
      'season': series ? season : null,
      'episode': series ? episode : null,
    };
  }

  /// The same for episode [n] of an AniList title: TMDB's numbers and names where they are known,
  /// else AniList's own.
  static Future<Map<String, Object?>?> _animeQuery(Anime a, int? n) async {
    if (!a.isMovie && n == null) return null;
    final spot = await AnimeTmdb.find(a, n ?? 1).timeout(const Duration(seconds: 10), onTimeout: () => null);
    final meta = spot == null ? null : await getTmdbMetadata('${spot.tmdbId}', !spot.movie);
    final own = [for (final s in [a.english, a.romaji, a.native, ...a.synonyms]) if (s.trim().isNotEmpty) s];
    final known = meta != null && meta.title.isNotEmpty;
    if (!known && own.isEmpty) return null;
    final tv = spot == null ? !a.isMovie : !spot.movie;
    // (its own names go with TMDB's where both count the same; a later season's name is that season's)
    final same = !tv || (spot?.season == 1 && spot?.episode == n);
    return {
      'tmdbId': spot?.tmdbId,
      'imdbId': meta?.imdbId,
      'anilistId': a.id,
      'malId': a.idMal,
      'type': tv ? 'tv' : 'movie',
      'isTv': tv,
      'isShorts': false,
      'title': known ? meta.title : own.first,
      'originalTitle': known && meta.originalTitle.isNotEmpty ? meta.originalTitle : (a.native.isEmpty ? own.first : a.native),
      'titles': {if (known) meta.title, if (!known || same) ...own, if (known) ...meta.titles}.toList(),
      'isAnime': true,
      // as AniList counts it: a title of its own per season, which anime sites follow
      if (!same) 'ownSeason': {'titles': own, 'episode': n, 'year': a.year},
      'year': known ? meta.year ?? a.year : a.year,
      'season': tv ? spot?.season ?? 1 : null,
      'episode': tv ? spot?.episode ?? n : null,
    };
  }

  /// A plugin's link as a stream: the plugin's name, then its quality, server and language.
  /// [ref]: which plugin and link it stands for in a watch party (the one found, unless said).
  @visibleForTesting
  static AddonStream pluginStream(Addon a, PluginHit h, {PluginRef? ref}) {
    final s = h.stream;
    final what = [if (s.quality != 'Auto') s.quality, if (s.server != 'Server') s.server, ?s.audio].join(' · ');
    final description = [if (what.isNotEmpty) what, if (s.label case final l? when l.trim().isNotEmpty) l.trim()].join('\n');
    // (a CloudStream extension may find a torrent)
    final magnet = h.plugin.cs != null && s.url.startsWith('magnet:') ? csMagnet(s.url) : null;
    return AddonStream(
      addon: a,
      infoHash: magnet?.hash,
      trackers: magnet?.trackers ?? const [],
      filename: magnet?.name,
      url: magnet != null ? '' : s.url,
      text: '${h.plugin.name}\n$description',
      name: h.plugin.name,
      description: description,
      headers: {
        // A browser's name where the extension gives none: some video hosts answer a player's own
        // with 403. (This device's relay asks the site itself; an LG's or a Samsung's player goes
        // by a browser's name already, and a link with no headers needs no relay there.)
        if (h.plugin.cs != null &&
            magnet == null &&
            !s.url.startsWith('http://127.0.0.1:') &&
            !(LinuxTv.isTv && s.headers.isEmpty) &&
            !s.headers.keys.any((k) => k.toLowerCase() == 'user-agent'))
          'User-Agent': csAgent,
        ...s.headers,
      },
      subtitles: s.subtitles,
      qualities: s.qualities,
      thumbsVtt: s.thumbsVtt,
      hls: s.type == 'hls',
      plugin: ref ?? PluginRef.of(a.manifestUrl, h),
    );
  }

  /// The CloudStream extensions you picked in the repository at [repo], while it is on.
  static List<String> pickedIn(String repo) => list.value.where((a) => a.enabled && a.manifestUrl == repo).firstOrNull?.picked ?? const [];

  /// Whether this device can find [ref], the host's stream, by itself: a CloudStream extension's
  /// only with that extension picked here and the engine on.
  static bool canFind(PluginRef ref) => !ref.cs || (CsHost.ready && pickedIn(ref.repo).isNotEmpty);

  /// A watch party's guest: the host's plugin stream [p] found again on this device. Only which
  /// plugin and which of its links travel, never the host's link (a plugin's links are often only
  /// good for whoever asked): that plugin runs here, even when its repository isn't one of your
  /// addons, and its links come back most like the host's first (the same server, quality,
  /// label, language). When it finds nothing here, the repository's other plugins are asked
  /// until one finds something. Empty when nothing is found.
  static Future<List<AddonPick>> pluginAgain(AddonPick p, {int most = 6}) async {
    final ref = p.stream.plugin;
    if (ref == null) return const [];
    final ({Map<String, Object?> query, String? plugin})? asked;
    try {
      asked = await _pluginAsk(ref.repo, p.target);
    } catch (_) {
      return const [];
    }
    if (asked == null) return const [];
    final picked = pickedIn(ref.repo);
    Future<List<PluginHit>> ask({String? only, String? except}) async {
      try {
        return await PluginRepos.findFor(ref.repo, asked!.query, only: only, except: except, picked: picked);
      } catch (_) {
        return const []; // (the repository couldn't be read)
      }
    }

    var hits = await ask(only: ref.id);
    // (a plugin's own title is only its own to find)
    if (hits.isEmpty && asked.plugin == null) hits = await ask(except: ref.id);
    // (each keeps the host's ref: what the room says is playing stays the same thing here)
    return [for (final h in closestHits(ref, hits).take(most)) AddonPick(pluginStream(p.stream.addon, h, ref: ref), p.target)];
  }

  /// A Knaben result as a stream, written the way Torrentio writes its own (the release's name,
  /// then seeders and size), so quality, sound, size and seeders read out of it the same way.
  static AddonStream knabenStream(Addon a, KnabenHit h) {
    final bytes = h.bytes ?? 0;
    final size = bytes <= 0 ? null : (bytes >= 1e9 ? '${(bytes / 1e9).toStringAsFixed(bytes >= 1e10 ? 0 : 1)} GB' : '${(bytes / 1e6).round()} MB');
    final description = [
      h.name,
      ['👤 ${h.seeders}', if (size != null) '💾 $size', if (h.pack) tr('Season pack')].join(' · '),
    ].join('\n');
    return AddonStream(
      addon: a,
      url: '',
      text: '${a.name}\n$description',
      name: a.name,
      description: description,
      infoHash: h.infoHash,
      trackers: h.trackers,
      sizeBytes: bytes > 0 ? bytes : null,
      // a pack has the next episode too: "next episode" stays on it
      bingeGroup: h.pack ? 'knaben|${h.infoHash}' : null,
    );
  }

  /// Best first, for "Play best" and the quality sort: [AddonStream.rank], then HDR, the
  /// release's source (Remux down) and seeders. Reported bad streams sort last.
  static int byBest(AddonStream a, AddonStream b) {
    final badDiff = (ReportedBadStreams.isBad(a) ? 1 : 0) - (ReportedBadStreams.isBad(b) ? 1 : 0);
    if (badDiff != 0) return badDiff;
    for (final d in [
      b.rank - a.rank,
      (b.hdr != null ? 1 : 0) - (a.hdr != null ? 1 : 0),
      b.sourceRank - a.sourceRank,
      (b.seeders ?? 0) - (a.seeders ?? 0),
    ]) {
      if (d != 0) return d;
    }
    return 0;
  }

  /// Returns the plugin repository addon that owns [t] when [t] originated from a specific
  /// JS extension tab/catalog (so playback stays scoped to that extension).
  static Addon? owningPluginAddon(AddonTarget t) {
    for (final a in streamAddons) {
      if (!a.plugins) continue;
      if (PluginCatalogs.unwrap(a.manifestUrl, t.video) != null ||
          PluginCatalogs.unwrap(a.manifestUrl, t.raw) != null) {
        return a;
      }
    }
    return null;
  }

  /// Every stream addon's streams for [t] together (only those [where] allows), in the order
  /// autoplay tries them: your autoplay order, or best first without one
  /// ([AutoplayOrder.arrange]). A slow addon gets [patience], then it goes with what the others
  /// sent. When [t] came from a specific plugin extension tab, only that extension is queried
  /// so unrelated sources aren't scraped.
  static Future<List<AddonStream>> best(AddonTarget t, {Duration patience = const Duration(seconds: 8), bool Function(AddonStream)? where}) async {
    final owner = owningPluginAddon(t);
    final addons = owner != null ? <Addon>[owner] : streamAddons;
    if (addons.isEmpty) return const [];
    unawaited(DecodeCheck.hardwareAv1());
    final got = List<List<AddonStream>>.filled(addons.length, const []);
    final done = Completer<void>();
    var left = addons.length, timeUp = false;
    void check() {
      if (!done.isCompleted && (left == 0 || (timeUp && got.any((l) => l.isNotEmpty)))) done.complete();
    }

    for (final (i, a) in addons.indexed) {
      unawaited(() async {
        try {
          // (a plugin repository's streams count as they come: a slow plugin can't hold up autoplay)
          got[i] = (await streams(
                a,
                t,
                crossPlugins: owner == null,
                onSome: (l) {
                  got[i] = l;
                  check();
                },
              ))?.streams ??
              const [];
        } catch (_) {}
        left--;
        check();
      }());
    }
    final timer = Timer(patience, () {
      timeUp = true;
      check();
    });
    await done.future;
    timer.cancel();
    // (never a Usenet release known to be gone from your providers, nor reported/CAM/disabled torrent/wrong-episode copies)
    final hideCam = AppSettings.hideCamStreams.value;
    final noTorrents = AppSettings.disableTorrentDebrid.value;
    final all = [
      for (final l in got)
        ...l.where((s) =>
            (!noTorrents || !s.torrent) &&
            (!s.usenet || !UsenetReleases.isUnplayable(s)) &&
            (!hideCam || !s.isCam) &&
            !ReportedBadStreams.isBad(s) &&
            t.matchesStream(s)),
    ];
    return AutoplayOrder.arrange(where == null ? all : all.where(where));
  }

  /// Every subtitle addon's files for [t], together. [filename] and [size]: the video's, when
  /// the stream playing says (Stremio sends them so an addon can match the exact release).
  static Future<List<SubtitleTrack>> subtitles(AddonTarget t, {String? filename, int? size}) async {
    final extra = [
      if (size != null && size > 0) 'videoSize=$size',
      if (filename != null && filename.isNotEmpty) 'filename=${Uri.encodeComponent(filename)}',
    ].join('&');
    final all = await Future.wait([
      for (final a in subtitleAddons)
        () async {
          final id = t.idFor(a.subtitlePrefixes);
          if (id == null || !t.typeOk(a.subtitleTypes)) return const <SubtitleTrack>[];
          try {
            final r = await netClient
                .get(Uri.parse('${a.base}/subtitles/${t.type}/$id${extra.isEmpty ? '' : '/$extra'}.json'), headers: {'User-Agent': _ua, 'Accept': 'application/json'})
                .timeout(const Duration(seconds: 15));
            if (r.statusCode != 200) return const <SubtitleTrack>[];
            final j = json.decode(utf8.decode(r.bodyBytes));
            final subs = j is Map ? (j['subtitles'] as List?) ?? const [] : const [];
            return [
              for (final (i, s) in subs.whereType<Map>().indexed)
                if ('${s['url'] ?? ''}'.startsWith('http') &&
                    !RegExp(r'(?:_sli\.vtt|/srt/empty\.srt)(?:$|\?)', caseSensitive: false).hasMatch('${s['url']}'))
                  subtitleTrack(
                    'addon-${a.id}-$i',
                    a.name,
                    '${s['lang'] ?? s['language'] ?? 'eng'}',
                    '${s['url']}',
                    release: '${s['label'] ?? s['name'] ?? ''}'.trim(),
                    format: RegExp(r'\.(vtt|ass|ssa)(\?|$)', caseSensitive: false).firstMatch('${s['url']}')?.group(1)?.toLowerCase() ?? 'srt',
                    headers: s['headers'] is Map
                        ? {for (final e in (s['headers'] as Map).entries) '${e.key}': '${e.value}'}
                        : const {},
                  ),
            ];
          } catch (_) {
            return const <SubtitleTrack>[];
          }
        }(),
    ]);
    return [for (final l in all) ...l];
  }

  /// The same addon's stream for another episode: the same release (bingeGroup) when it has it,
  /// else the same quality, else its first.
  static Future<AddonPick?> follow(AddonPick p, int? season, int? episode) async {
    final t = p.target.withEpisode(season, episode);
    try {
      final all = (await streams(p.stream.addon, t))?.streams.where((s) => s.playable).toList();
      if (all == null || all.isEmpty) return null;
      final was = p.stream;
      // (a Usenet release known to be gone from your providers isn't followed into)
      final ok = was.usenet ? all.where((s) => !UsenetReleases.isUnplayable(s)).toList() : all;
      final l = ok.isEmpty ? all : ok;
      final same = was.bingeGroup == null ? null : l.where((s) => s.bingeGroup == was.bingeGroup).firstOrNull;
      final next = same ?? l.where((s) => s.quality == was.quality && s.cached == was.cached).firstOrNull ?? l.first;
      // a Usenet release: the next episode's own results are where the player carries on, should
      // it not play
      if (next.usenet) UsenetFallback.hand(all, next);
      return AddonPick(next, t);
    } catch (_) {
      return null;
    }
  }

  /// The player's source for [p], with the headers its host wants on every request.
  static StreamSource sourceOf(AddonPick p) {
    final s = p.stream.toSource();
    final exact = p.stream.exactHeaders;
    if (exact || s.headers.isNotEmpty) {
      StreamProxy.instance.useHeaders(s.url, s.headers, exact: exact);
      for (final q in s.qualities) {
        StreamProxy.instance.useHeaders(q.url, s.headers, exact: exact);
      }
    }
    return s;
  }
}
