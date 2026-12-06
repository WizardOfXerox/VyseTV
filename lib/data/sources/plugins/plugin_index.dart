// The plugin index: every public repository of scraper plugins that works today, for Settings >
// Addons > Find plugins. Built once a day on VyseTV's own server (it searches the public code
// hosts and reads each repository's manifest), so a device downloads one small file instead of
// asking hundreds of places. Kept on the device, so the page opens at once and offline too.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../account/account.dart' show accountServer;
import '../../net.dart';

/// A repository in the index.
@immutable
class PluginListing {
  const PluginListing({
    required this.url,
    required this.name,
    this.kind = 'scrapers',
    this.author = '',
    this.description = '',
    this.plugins = 0,
    this.names = const [],
    this.languages = const [],
    this.types = const ['movie', 'tv'],
    this.updated,
    this.stars = 0,
    this.icon,
    this.featured = false,
    this.adult = false,
  });

  /// Its link: what Install adds (as pasting it in Settings > Addons does).
  final String url;
  final String name;

  /// 'scrapers' (a scraper list), 'vega' (Vega providers) or 'plugins' (a repo.json).
  final String kind;
  final String author;
  final String description;

  /// How many plugins it has turned on, and their names (the first forty).
  final int plugins;
  final List<String> names;

  /// The languages its plugins say they're in ('en', 'tr'…), and 'movie' and/or 'tv'.
  final List<String> languages;
  final List<String> types;

  /// When its repository last changed.
  final DateTime? updated;
  final int stars;
  final String? icon;

  /// Hand-picked by people who list these (shown first, with their description).
  final bool featured;

  /// For adults: shown only with adult content allowed (Settings > Anime).
  final bool adult;

  static PluginListing? fromJson(Object? j) {
    if (j is! Map || j['url'] is! String || '${j['url']}'.isEmpty) return null;
    List<String> strings(Object? v) => [for (final x in v is List ? v : const []) '$x'];
    final icon = '${j['icon'] ?? ''}';
    return PluginListing(
      url: j['url'] as String,
      name: '${j['name'] ?? ''}'.trim().isEmpty ? Uri.parse(j['url'] as String).pathSegments.elementAtOrNull(1) ?? 'Plugins' : '${j['name']}'.trim(),
      kind: '${j['kind'] ?? 'scrapers'}',
      author: '${j['author'] ?? ''}',
      description: '${j['description'] ?? ''}',
      plugins: (j['plugins'] as num?)?.toInt() ?? 0,
      names: strings(j['names']),
      languages: strings(j['languages']),
      types: strings(j['types']).isEmpty ? const ['movie', 'tv'] : strings(j['types']),
      updated: DateTime.tryParse('${j['updated'] ?? ''}'),
      stars: (j['stars'] as num?)?.toInt() ?? 0,
      icon: icon.startsWith('https://') ? icon : null,
      featured: j['featured'] == true,
      adult: j['adult'] == true,
    );
  }

  /// Whether it matches [query]: its name, author, description or a plugin's name, any case.
  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return name.toLowerCase().contains(q) ||
        author.toLowerCase().contains(q) ||
        description.toLowerCase().contains(q) ||
        names.any((n) => n.toLowerCase().contains(q));
  }
}

/// The index as last downloaded: when it was built, and its repositories.
@immutable
class PluginIndexData {
  const PluginIndexData(this.built, this.repos);
  final DateTime? built;
  final List<PluginListing> repos;

  static PluginIndexData parse(String text) {
    final j = json.decode(text);
    if (j is! Map || j['repos'] is! List) throw const FormatException('not a plugin index');
    return PluginIndexData(DateTime.tryParse('${j['updated'] ?? ''}'), [for (final r in j['repos'] as List) ?PluginListing.fromJson(r)]);
  }
}

abstract final class PluginIndex {
  /// Where the index is (a test's own); the app: on its server.
  @visibleForTesting
  static String? debugUrl;

  /// Where a test keeps the device's copy (the app: its support folder).
  @visibleForTesting
  static Directory? debugDir;

  static String get _url => debugUrl ?? '$accountServer/plugins/index.json';

  static PluginIndexData? _memory;
  static DateTime? _fetched;
  static Future<PluginIndexData>? _loading;

  @visibleForTesting
  static void debugReset() {
    _memory = null;
    _fetched = null;
    _loading = null;
  }

  static Future<File> _file() async {
    final dir = debugDir ?? await getApplicationSupportDirectory();
    return File('${dir.path}${Platform.pathSeparator}plugin_index.json');
  }

  /// The index: this device's copy while it is fresh (a few hours), else downloaded again; the
  /// copy when the server can't be reached. Throws a message fit to show when there's neither.
  static Future<PluginIndexData> load({bool fresh = false}) {
    final m = _memory, at = _fetched;
    if (!fresh && m != null && at != null && DateTime.now().difference(at) < const Duration(hours: 6)) return Future.value(m);
    return _loading ??= _load().whenComplete(() => _loading = null);
  }

  /// This device's copy, at once, with no download (null when there's none yet).
  static Future<PluginIndexData?> kept() async {
    if (_memory case final m?) return m;
    try {
      final f = await _file();
      if (f.existsSync()) return _memory = PluginIndexData.parse(await f.readAsString());
    } catch (_) {}
    if (debugUrl == null && _url.startsWith('/')) {
      return _memory = PluginIndexData(DateTime.now(), _curatedListings);
    }
    return null;
  }

  static const _nuvioLibraryUrl = 'https://nuvio-plugin-library.vercel.app/api/notion/326981dcb87e80f6b9f6f23469a00fd3';

  static final List<PluginListing> _curatedListings = [
    PluginListing(
      url: 'https://raw.githubusercontent.com/WizardOfXerox/VyseTV-Extensions/main/animexin/manifest.json',
      name: 'AnimeXin Extension',
      kind: 'scrapers',
      author: 'WizardOfXerox',
      description: 'Donghua & Anime from AnimeXin (Ongoing, Latest & Movies) via Odysee, Dailymotion & Ok.ru.',
      plugins: 1,
      names: const ['AnimeXin'],
      languages: const ['en', 'id', 'zh', 'ja'],
      types: const ['tv', 'movie'],
      featured: true,
    ),
    PluginListing(
      url: 'https://raw.githubusercontent.com/WizardOfXerox/VyseTV-Extensions/main/shorts.json',
      name: 'VyseTV Short Dramas',
      kind: 'scrapers',
      author: 'WizardOfXerox',
      description: 'Official Vertical Short Drama bundle: DramaBox & ReelShort (Shorts category).',
      plugins: 2,
      names: const ['DramaBox', 'ReelShort'],
      languages: const ['en'],
      types: const ['shorts', 'tv'],
      featured: true,
    ),
    PluginListing(
      url: 'https://raw.githubusercontent.com/WizardOfXerox/VyseTV-Extensions/main/dramabox/manifest.json',
      name: 'DramaBox Short Dramas',
      kind: 'scrapers',
      author: 'WizardOfXerox',
      description: 'Vertical Short Dramas from DramaBox (New, All, Genres & Search) in 720p MP4/HLS.',
      plugins: 1,
      names: const ['DramaBox'],
      languages: const ['en'],
      types: const ['shorts', 'tv'],
      featured: true,
    ),
    PluginListing(
      url: 'https://raw.githubusercontent.com/WizardOfXerox/VyseTV-Extensions/main/reelshort/manifest.json',
      name: 'ReelShort Short Dramas',
      kind: 'scrapers',
      author: 'WizardOfXerox',
      description: 'Vertical Short Dramas from ReelShort (Trending, All, Genres & Search) in HD HLS.',
      plugins: 1,
      names: const ['ReelShort'],
      languages: const ['en'],
      types: const ['shorts', 'tv'],
      featured: true,
    ),
    PluginListing(
      url: 'https://raw.githubusercontent.com/WizardOfXerox/VyseTV-Extensions/main/sfw.json',
      name: 'VyseTV Extensions (SFW)',
      kind: 'scrapers',
      author: 'WizardOfXerox',
      description: 'Official SFW VyseTV scraper bundle: AnimeXin, KissAsian, DramaBox, ReelShort & XoxoComic.',
      plugins: 5,
      names: const ['AnimeXin', 'KissAsian', 'DramaBox', 'ReelShort', 'XoxoComic'],
      languages: const ['en', 'id', 'zh', 'ja', 'ko', 'th'],
      types: const ['tv', 'movie', 'shorts', 'manga'],
      featured: true,
    ),
    PluginListing(
      url: 'https://raw.githubusercontent.com/WizardOfXerox/VyseTV-Extensions/main/manifest.json',
      name: 'VyseTV Extensions (All)',
      kind: 'scrapers',
      author: 'WizardOfXerox',
      description: 'Complete VyseTV scraper bundle including SFW (AnimeXin, KissAsian, DramaBox, ReelShort, XoxoComic) & 18+ sources.',
      plugins: 8,
      names: const ['AnimeXin', 'KissAsian', 'DramaBox', 'ReelShort', 'XoxoComic', 'HStream', 'HentaiMama', 'nHentai'],
      languages: const ['en', 'id', 'zh', 'ja', 'ko', 'th'],
      types: const ['tv', 'movie', 'shorts', 'manga'],
      featured: true,
      adult: true,
    ),
    PluginListing(
      url: 'https://raw.githubusercontent.com/WizardOfXerox/VyseTV-Extensions/main/novels.json',
      name: 'VyseTV Novels (NovelBuddy)',
      kind: 'plugins',
      author: 'WizardOfXerox',
      description: 'Official VyseTV Light Novel extension (NovelBuddy catalog & chapters).',
      plugins: 1,
      names: const ['NovelBuddy'],
      languages: const ['en'],
      types: const ['novel'],
      featured: true,
    ),
    PluginListing(
      url: 'https://raw.githubusercontent.com/michat88/nuvio-providers/refs/heads/main/manifest.json',
      name: 'Michat88 Repo',
      kind: 'scrapers',
      author: 'michat88',
      description: 'Global movies, series, anime & Asian drama providers including Kisskh, 4khdhub, Animekai & Castle.',
      plugins: 30,
      names: const ['Kisskh', '4khdhub', 'Animekai', 'Castle'],
      languages: const ['en'],
      types: const ['movie', 'tv'],
      featured: true,
    ),
    PluginListing(
      url: 'https://raw.githubusercontent.com/PirateZoro9/asura-providers/refs/heads/main/manifest.json',
      name: 'Asura Synthesis',
      kind: 'scrapers',
      author: 'PirateZoro9',
      description: 'Movies & shows including VegaMovies, MoviesHunt, BiaVox & CineMM.',
      plugins: 17,
      names: const ['VegaMovies', 'MoviesHunt', 'BiaVox', 'CineMM'],
      languages: const ['en', 'hi'],
      types: const ['movie', 'tv'],
      featured: true,
    ),
    PluginListing(
      url: 'https://codeberg.org/CENSORED/Nuvio-Plugin/raw/branch/main/manifest.json',
      name: "CENSORED's Repo",
      kind: 'scrapers',
      author: 'CENSORED',
      description: 'High-bitrate movies & series including MoviesDrive, HDhub4u, UHDmovies & Desicinemas.',
      plugins: 15,
      names: const ['MoviesDrive', 'HDhub4u', 'UHDmovies', 'Desicinemas'],
      languages: const ['en', 'hi'],
      types: const ['movie', 'tv'],
      featured: true,
    ),
    PluginListing(
      url: 'https://codeberg.org/api/v1/repos/eclipsia/nuvio-plugin/raw/manifest.json',
      name: 'Eclipsia',
      kind: 'scrapers',
      author: 'eclipsia',
      description: 'Large multi-host scraper pack including Brellor, Circle FTP, DhakaFlix FTP & Durnel.',
      plugins: 52,
      names: const ['Brellor', 'Circle FTP', 'DhakaFlix FTP', 'Durnel'],
      languages: const ['en', 'bn'],
      types: const ['movie', 'tv'],
      featured: true,
    ),
    PluginListing(
      url: 'https://raw.githubusercontent.com/Abinanthankv/NuvioRepo/refs/heads/master/manifest.json',
      name: "Spidey's Providers",
      kind: 'scrapers',
      author: 'Abinanthankv',
      description: 'Indian & regional film providers including TamilMV, Tamilblasters, Tamilian & Moviesda.',
      plugins: 10,
      names: const ['TamilMV', 'Tamilblasters', 'Tamilian', 'Moviesda'],
      languages: const ['ta', 'ml', 'te', 'hi', 'en'],
      types: const ['movie', 'tv'],
      featured: true,
    ),
    PluginListing(
      url: 'https://raw.githubusercontent.com/LNReader/lnreader-plugins/plugins/v3.0.0/.dist/plugins.min.json',
      name: 'LNReader Novel Plugins',
      kind: 'plugins',
      author: 'LNReader',
      description: 'Community Light Novel sources (NovelUpdates, RoyalRoad, WuxiaWorld & 370+ more).',
      plugins: 375,
      names: const ['NovelUpdates', 'RoyalRoad', 'WuxiaWorld', 'LightNovelPub'],
      languages: const ['en', 'es', 'fr', 'ar', 'id', 'ru'],
      types: const ['novel'],
      featured: true,
    ),
  ];

  static String _normRepoKey(String u) => u.trim().toLowerCase().replaceAll('refs/heads/', '');

  static String _extractPlainText(Object? raw) {
    if (raw is! List) return '';
    final buf = StringBuffer();
    for (final part in raw) {
      if (part is List && part.isNotEmpty && part.first is String) {
        buf.write(part.first);
      } else if (part is String) {
        buf.write(part);
      }
    }
    return buf.toString().trim();
  }

  static Future<PluginIndexData> _loadCommunityFallback() async {
    final map = <String, PluginListing>{
      for (final r in _curatedListings) _normRepoKey(r.url): r,
    };
    try {
      final res = await netClient
          .get(Uri.parse(_nuvioLibraryUrl), headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        final decoded = json.decode(utf8.decode(res.bodyBytes));
        if (decoded is Map) {
          for (final entry in decoded.values) {
            final block = (entry is Map && entry['value'] is Map) ? entry['value'] as Map : null;
            final val = (block != null && block['value'] is Map) ? block['value'] as Map : block;
            if (val is! Map || val['type'] != 'table_row' || val['properties'] is! Map) continue;
            final props = val['properties'] as Map;
            String repoUrl = '';
            String langText = '';
            for (final cell in props.values) {
              final text = _extractPlainText(cell);
              if (text.startsWith('https://') && text.contains('manifest.json')) {
                repoUrl = text;
              } else if (text.isNotEmpty && !text.startsWith('http') && text.length < 40) {
                langText = text;
              }
            }
            if (repoUrl.isEmpty) continue;
            final key = _normRepoKey(repoUrl);
            if (map.containsKey(key)) continue;
            final segs = Uri.tryParse(repoUrl)?.pathSegments ?? const [];
            final repoName = segs.length >= 2 ? '${segs[0]} / ${segs[1]}' : repoUrl;
            final langs = <String>[
              for (final part in langText.toLowerCase().split(RegExp(r'[,/& ]+')))
                if (part == 'english' || part == 'en' || part == 'all' || part == 'multi') 'en'
                else if (part == 'latino' || part == 'spanish' || part == 'es') 'es'
                else if (part == 'french' || part == 'fr') 'fr'
                else if (part == 'turkish' || part == 'tr') 'tr'
                else if (part == 'portuguese' || part == 'pt') 'pt'
                else if (part == 'arabic' || part == 'ar') 'ar'
                else if (part == 'indian' || part == 'hindi' || part == 'hi') 'hi',
            ];
            map[key] = PluginListing(
              url: repoUrl,
              name: repoName,
              kind: 'scrapers',
              author: segs.isNotEmpty ? segs.first : '',
              description: langText.isEmpty ? 'Community Nuvio scraper repository.' : 'Community Nuvio repository ($langText).',
              plugins: 1,
              languages: langs.isEmpty ? const ['en'] : langs.toSet().toList(),
              types: const ['movie', 'tv'],
            );
          }
        }
      }
    } catch (_) {}
    final list = map.values.toList();
    final data = PluginIndexData(DateTime.now(), list);
    _memory = data;
    _fetched = DateTime.now();
    try {
      await (await _file()).writeAsString(
        json.encode({
          'updated': DateTime.now().toUtc().toIso8601String(),
          'repos': [
            for (final p in list)
              {
                'url': p.url,
                'name': p.name,
                'kind': p.kind,
                'author': p.author,
                'description': p.description,
                'plugins': p.plugins,
                'names': p.names,
                'languages': p.languages,
                'types': p.types,
                'featured': p.featured,
                'adult': p.adult,
              },
          ],
        }),
      );
    } catch (_) {}
    return data;
  }

  static Future<PluginIndexData> _load() async {
    if (debugUrl == null && _url.startsWith('/')) {
      return _loadCommunityFallback();
    }
    try {
      if (_url.startsWith('/')) throw StateError('no server');
      final r = await netClient.get(Uri.parse(_url), headers: {'Accept': 'application/json'}).timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) throw StateError('HTTP ${r.statusCode}');
      final text = utf8.decode(r.bodyBytes);
      final data = PluginIndexData.parse(text);
      _memory = data;
      _fetched = DateTime.now();
      try {
        await (await _file()).writeAsString(text);
      } catch (_) {}
      return data;
    } catch (_) {
      final copy = await kept();
      if (copy != null) return copy;
      if (debugUrl == null) return _loadCommunityFallback();
      throw "Couldn't load the plugin list. Check your connection and try again.";
    }
  }
}
