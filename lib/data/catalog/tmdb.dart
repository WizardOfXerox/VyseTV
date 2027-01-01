import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/lang.dart';
import '../net.dart' show decodeJsonBytes;
import '../sources/addons.dart' show Addons;
import 'local_text.dart';
import 'meta_addons.dart';
import 'tmdb_key.dart';
import 'unreleased.dart';

const _imageBase = 'https://image.tmdb.org/t/p';

class Media {
  const Media({
    required this.id,
    required this.title,
    required this.isTv,
    this.overview = '',
    this.posterPath,
    this.backdropPath,
    this.rating = 0,
    this.year,
    this.genreIds = const [],
    this.popularity = 0,
    this.voteCount = 0,
    this.date = '',
    this.anime = false,
    this.addonId,
    this.addonType,
  });

  /// [id] is TMDB's, or AniList's when [anime] is set.
  final int id;
  final String title;
  final bool isTv;
  final String overview;
  final String? posterPath;
  final String? backdropPath;
  final double rating;
  final String? year;
  final List<int> genreIds;
  final double popularity;
  final int voteCount;

  /// Release / first-air date as TMDB sends it (yyyy-mm-dd), for sorting merged lists.
  final String date;

  /// An anime from AniList, not a TMDB title: its pages, player and episodes are the anime ones,
  /// and [posterPath] / [backdropPath] are full image addresses.
  final bool anime;

  /// A title from a Stremio metadata addon: the id the addons know it by (`tt0944947`,
  /// `kitsu:7442`). Its details, episodes and sources come from the addons, [posterPath] and
  /// [backdropPath] are full image addresses, and [id] is TMDB's only once the title has been
  /// matched to TMDB ([tmdbKnown]); until then it is a negative number of its own.
  final String? addonId;

  /// What the addons call its kind (movie, series, channel, tv…): what they are asked for it as.
  final String? addonType;

  bool get isAddon => addonId != null;

  /// Whether [id] is TMDB's (always, for a TMDB title; an addon title once it has been matched).
  bool get tmdbKnown => !isAddon || id > 0;

  /// The same title under TMDB's id [tmdbId] (an addon title matched to TMDB): its key stays.
  Media withTmdb(int tmdbId) => Media(
    id: tmdbId,
    title: title,
    isTv: isTv,
    overview: overview,
    posterPath: posterPath,
    backdropPath: backdropPath,
    rating: rating,
    year: year,
    genreIds: genreIds,
    popularity: popularity,
    voteCount: voteCount,
    date: date,
    anime: anime,
    addonId: addonId,
    addonType: addonType,
  );

  /// The number an addon title goes by until it is matched to TMDB: its own, never a real id.
  static int addonNumber(String addonId) {
    var h = 0x811c9dc5;
    for (final c in addonId.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0x7fffffff;
    }
    return -(h == 0 ? 1 : h);
  }

  /// What the hand-written copies of a title (My List, progress, a party) add for an addon
  /// title, so it comes back as one ([Media.fromJson] reads them).
  Map<String, dynamic> get addonFields => {'sid': ?addonId, 'stype': ?addonType};

  factory Media.fromJson(Map<String, dynamic> j, {bool? tv}) {
    final isTv = tv ?? (j['media_type'] == 'tv' || j.containsKey('first_air_date'));
    final date = (j['release_date'] ?? j['first_air_date'] ?? '') as String;
    return Media(
      id: j['id'] as int,
      title: (j['title'] ?? j['name'] ?? 'Untitled') as String,
      isTv: isTv,
      overview: (j['overview'] ?? '') as String,
      posterPath: j['poster_path'] as String?,
      backdropPath: j['backdrop_path'] as String?,
      rating: (j['vote_average'] as num?)?.toDouble() ?? 0,
      year: date.length >= 4 ? date.substring(0, 4) : null,
      genreIds: ((j['genre_ids'] as List?) ?? const []).cast<int>(),
      popularity: (j['popularity'] as num?)?.toDouble() ?? 0,
      voteCount: (j['vote_count'] as num?)?.toInt() ?? 0,
      date: date,
      anime: j['anime'] == true,
      addonId: j['sid'] is String ? j['sid'] as String : null,
      addonType: j['stype'] is String ? j['stype'] as String : null,
    );
  }

  String get kind => anime ? tr('Anime') : (isAddon ? addonKind(addonType, isTv: isTv) : (isTv ? trAs('Series (one)', 'Series') : tr('Movie')));

  /// Stable identity across rows, lists and TMDB URLs, e.g. `tv/1399` (an addon title:
  /// `meta/tt0944947`, whichever addon it came from).
  String get key => anime ? 'anime/$id' : (isAddon ? 'meta/$addonId' : '${isTv ? 'tv' : 'movie'}/$id');
  String get tmdbUrl => anime
      ? 'https://anilist.co/anime/$id'
      : isAddon
      ? (id > 0 ? 'https://www.themoviedb.org/${isTv ? 'tv' : 'movie'}/$id' : (addonId!.startsWith('tt') ? 'https://www.imdb.com/title/$addonId' : ''))
      : 'https://www.themoviedb.org/$key';

  /// What to call it on screen: its name in the interface's language. [title], the English, is what
  /// everything else goes by (sources, downloads, trackers, parties).
  String get shown => LocalText.title(this);

  /// Its poster, the one in the interface's language if there is one.
  String? poster([String size = 'w342']) => _image(LocalText.poster(this), size);
  String? backdrop([String size = 'w1280']) => _image(backdropPath, size);
  static String? _image(String? path, String size) => path == null ? null : (path.startsWith('http') ? path : '$_imageBase/$size$path');
}

/// What a kind of addon title is called (Movie, Series, Anime, Channel, TV…).
String addonKind(String? type, {bool isTv = false}) => switch (type) {
  'movie' => tr('Movie'),
  'series' => trAs('Series (one)', 'Series'),
  'anime' => tr('Anime'),
  'channel' => tr('Channel'),
  'tv' => trAs('TV (a series)', 'TV'),
  null || '' => isTv ? trAs('Series (one)', 'Series') : tr('Movie'),
  final t => '${t[0].toUpperCase()}${t.substring(1)}',
};

/// "S2:E5", or "E5" for anime (numbered straight through, season 0).
String episodeLabel(int? season, int episode, {String gap = ':'}) =>
    season == null || season == 0 ? 'E$episode' : 'S$season${gap}E$episode';

class WatchProvider {
  const WatchProvider(this.id, this.name, this.logoPath);
  final int id;
  final String name;
  final String? logoPath;
  String? get logo => logoPath == null ? null : '$_imageBase/w154$logoPath';
}

class TmdbException implements Exception {
  TmdbException(this.message);
  final String message;
  @override
  String toString() => message;
}

class Tmdb {
  // (asked with your own TMDB key when you added one, VyseTV's otherwise: tmdb_key.dart)
  static Future<Map<String, dynamic>> _get(String path, [Map<String, String> query = const {}]) async {
    final res = await TmdbKey.get(path, query: {'language': 'en-US', ...query});
    if (res.statusCode != 200) {
      throw TmdbException(tr('TMDB returned {statusCode} for {path}', {'statusCode': res.statusCode, 'path': path}));
    }
    // (from the bytes, and a big answer on another isolate: a title's page with its credits,
    // videos and recommendations is a few hundred KB, read during the page's own transition)
    return await decodeJsonBytes(res.bodyBytes) as Map<String, dynamic>;
  }

  static Future<List<Media>> search(String q, {required bool tv}) =>
      list('/search/${tv ? 'tv' : 'movie'}', tv: tv, query: {'query': q, 'include_adult': 'false'});

  static Future<PersonDetails> person(int id) async {
    final json = await _get('/person/$id', {'append_to_response': 'combined_credits,images,external_ids'});
    return PersonDetails.fromJson(json);
  }

  static Future<List<Studio>> searchCompanies(String q) async {
    final json = await _get('/search/company', {'query': q});
    return (json['results'] as List)
        .cast<Map<String, dynamic>>()
        .map((c) => Studio.fromJson(c, isNetwork: false))
        .toList();
  }

  static Future<Studio> network(int id) async => Studio.fromJson(await _get('/network/$id'), isNetwork: true);

  /// The person called [name], letter for letter (case, spaces and marks aside): the best known of
  /// them. Null when TMDB has none.
  static Future<Person?> personNamed(String name) async {
    String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');
    final want = norm(name);
    if (want.isEmpty) return null;
    final same = [for (final p in await searchPeople(name)) if (norm(p.name) == want) p]..sort((a, b) => b.popularity.compareTo(a.popularity));
    return same.firstOrNull;
  }

  static Future<List<Person>> searchPeople(String q) async {
    final json = await _get('/search/person', {'query': q, 'include_adult': 'false'});
    return (json['results'] as List).cast<Map<String, dynamic>>().map(Person.fromJson).toList();
  }

  /// Raw JSON for endpoints that need paging metadata (e.g. /discover).
  static Future<Map<String, dynamic>> get(String path, [Map<String, String> query = const {}]) => _get(path, query);

  /// A page of titles at [path] (/discover, /search, a collection), with what they are called in
  /// the interface's language learned beside it (LocalText).
  static Future<Map<String, dynamic>> titles(String path, [Map<String, String> query = const {}]) => LocalText.list(path, query, _get(path, query));

  static Future<List<Media>> list(String path, {Map<String, String> query = const {}, bool? tv}) async {
    final json = await titles(path, query);
    return (json['results'] as List)
        .cast<Map<String, dynamic>>()
        .where((m) => m['media_type'] != 'person')
        .map((m) => Media.fromJson(m, tv: tv))
        .toList();
  }

  static Future<MediaDetails> details(Media m) async {
    if (m.anime) throw UnsupportedError('${m.title} is an AniList title');
    final json = await _get('/${m.isTv ? 'tv' : 'movie'}/${m.id}', {
      'append_to_response': m.isTv
          ? 'credits,videos,recommendations,similar,content_ratings'
          : 'credits,videos,recommendations,similar,release_dates',
    });
    await findTrailer(json, tv: m.isTv, get: _get);
    return MediaDetails.fromJson(m, json);
  }

  /// A title whose answer [json] has no trailer: looked for where TMDB may have filed it instead,
  /// in the title's own language and, for a show, with its newest season and its first. What is
  /// found joins its videos. Never keeps the page long, nor fails it.
  @visibleForTesting
  static Future<void> findTrailer(
    Map<String, dynamic> json, {
    required bool tv,
    required Future<Map<String, dynamic>> Function(String path, [Map<String, String> query]) get,
  }) async {
    List<Map<String, dynamic>> of(Object? j) => [
      if (j is Map && j['results'] is List)
        for (final v in j['results'] as List)
          if (v is Map<String, dynamic>) v,
    ];
    bool trailer(Map<String, dynamic> v) => v['site'] == 'YouTube' && (v['type'] == 'Trailer' || v['type'] == 'Teaser');
    final has = of(json['videos']);
    if (has.any(trailer)) return;
    final own = json['original_language'], path = '/${tv ? 'tv' : 'movie'}/${json['id']}';
    final seasons = [
      if (tv && json['seasons'] is List)
        for (final s in json['seasons'] as List)
          if (s is Map && s['season_number'] is int && (s['season_number'] as int) > 0) s['season_number'] as int,
    ]..sort();
    final query = {'include_video_language': {'en', if (own is String && own.isNotEmpty) own, 'null'}.join(',')};
    final found = await Future.wait([
      for (final p in {path, if (seasons.isNotEmpty) ...{'$path/season/${seasons.last}', '$path/season/${seasons.first}'}})
        get('$p/videos', query).timeout(const Duration(seconds: 3)).then(of, onError: (Object _) => const <Map<String, dynamic>>[]),
    ]);
    final keys = {for (final v in has) v['key']};
    json['videos'] = {
      'results': [...has, for (final v in found.expand((l) => l)) if (keys.add(v['key'])) v],
    };
  }

  /// The title's logo artwork (English or language-neutral), if TMDB has one. With a [language]:
  /// the one drawn in it (its [country]'s own first), null when there is none.
  static Future<String?> logo(Media m, {String? language, String? country}) async {
    if (m.anime) return null;
    final json = await _get('/${m.isTv ? 'tv' : 'movie'}/${m.id}/images', {'include_image_language': language ?? 'en,null'});
    var logos = (json['logos'] as List).cast<Map<String, dynamic>>();
    if (language != null) logos = [for (final l in logos) if (l['iso_639_1'] == language) l];
    if (logos.isEmpty) return null;
    final pick = language != null
        ? logos.firstWhere((l) => l['iso_3166_1'] == country, orElse: () => logos.first)
        : logos.firstWhere((l) => l['iso_639_1'] == 'en', orElse: () => logos.first);
    return '$_imageBase/w500${pick['file_path']}';
  }

  /// Best-voted poster with no text on it (TMDB's language-less posters), for portrait screens.
  static Future<String?> textlessPoster(Media m) async {
    if (m.anime) return null;
    final json = await _get('/${m.isTv ? 'tv' : 'movie'}/${m.id}/images', {'include_image_language': 'null'});
    final posters = (json['posters'] as List).cast<Map<String, dynamic>>();
    if (posters.isEmpty) return null;
    posters.sort((a, b) => ((b['vote_average'] as num?) ?? 0).compareTo((a['vote_average'] as num?) ?? 0));
    return '$_imageBase/w780${posters.first['file_path']}';
  }

  /// Big streamers, in the order we want to show them.
  static const _featuredProviders = [
    8, 337, 9, 1899, 15, 350, 2303, 283, 386, 43, 34, 526, 520, 1768, 73, 300, 207, 538, 257, 2383, 299, 457, 430, 99,
    151, 87, 258, 11, 191, 212, 192, 188, 2, 10, 3, 7,
  ];

  static Future<List<WatchProvider>> providers() async {
    // Movie and TV lists differ (fubo, BritBox…), so merge both.
    final lists = await Future.wait([
      _get('/watch/providers/movie', {'watch_region': 'US'}),
      _get('/watch/providers/tv', {'watch_region': 'US'}),
    ]);
    final all = {
      for (final json in lists)
        for (final p in (json['results'] as List).cast<Map<String, dynamic>>())
        p['provider_id'] as int: WatchProvider(
          p['provider_id'] as int,
          p['provider_name'] as String,
          p['logo_path'] as String?,
        ),
    };
    return [for (final id in _featuredProviders) ?all[id]];
  }
}

class Genre {
  const Genre(this.id, this.name, this.colors);
  final int id;
  final String name;
  final List<int> colors;
}

const homeGenres = [
  Genre(28, 'Action', [0xFFFF5F3A, 0xFF7A1A2E]),
  Genre(35, 'Comedy', [0xFFFFC23A, 0xFF8A4B12]),
  Genre(18, 'Drama', [0xFF5B8CFF, 0xFF1C2A6B]),
  Genre(878, 'Sci-Fi', [0xFF3AE0FF, 0xFF143F6B]),
  Genre(27, 'Horror', [0xFFB01E3A, 0xFF2A0710]),
  Genre(16, 'Animation', [0xFFB46BFF, 0xFF3A1A7A]),
  Genre(10749, 'Romance', [0xFFFF6BA8, 0xFF6B1A44]),
  Genre(53, 'Thriller', [0xFF8C93B8, 0xFF22263D]),
  Genre(99, 'Documentary', [0xFF5BE0A0, 0xFF0F4A3A]),
  Genre(14, 'Fantasy', [0xFF9C7BFF, 0xFF2B1A6B]),
];

/// Every row on the home page, fetched in parallel. Created once so the intro can warm it up.
class HomeFeed {
  HomeFeed._();
  static final instance = HomeFeed._();

  final _cache = <String, Future<Object>>{};

  /// Shares one request per row; a failed request is forgotten so the next call retries.
  Future<T> _memo<T extends Object>(String name, Future<T> Function() fetch) {
    // (asked again in another language, for what its titles are called there)
    final key = LocalText.on ? '${LocalText.tag}|$name' : name;
    final cached = _cache[key];
    if (cached != null) return cached as Future<T>;
    final f = fetch();
    _cache[key] = f;
    f.then((_) {}, onError: (_) {
      _cache.remove(key);
    });
    return f;
  }

  // (the rows' titles not out yet are left out as they are asked for, as Settings > Appearance >
  // Unreleased titles says at the time: unreleased.dart. Coming soon is what lists them.)
  Future<List<Media>> hero() => _memo('hero', () => Tmdb.list('/trending/all/week')).then(Unreleased.browsing);
  Future<List<Media>> topMoviesToday() => _memo('topMovies', () => Tmdb.list('/trending/movie/day', tv: false)).then(Unreleased.browsing);
  Future<List<WatchProvider>> providers() => _memo('providers', Tmdb.providers);
  Future<List<Media>> popularTv() => _memo('popularTv', () => Tmdb.list('/tv/popular', tv: true)).then(Unreleased.browsing);
  Future<List<Media>> nowPlaying() => _memo('nowPlaying', () => Tmdb.list('/movie/now_playing', tv: false)).then(Unreleased.browsing);
  Future<List<Media>> topTvToday() => _memo('topTv', () => Tmdb.list('/trending/tv/day', tv: true)).then(Unreleased.browsing);
  Future<List<Media>> anime() => _memo('anime', () => Tmdb.list('/discover/tv', tv: true, query: {
        'with_genres': '16',
        'with_original_language': 'ja',
        'sort_by': 'popularity.desc',
      })).then(Unreleased.browsing);
  Future<List<Media>> topRated() => _memo('topRated', () => Tmdb.list('/movie/top_rated', tv: false)).then(Unreleased.browsing);
  Future<List<Media>> upcoming() => _memo('upcoming', () => Tmdb.list('/movie/upcoming', tv: false));
  Future<List<Media>> trendingToday() => _memo('trendingToday', () => Tmdb.list('/trending/all/day')).then(Unreleased.browsing);
  Future<List<Media>> searchMedia(String q, {required bool tv}) =>
      _memo('search/${tv ? 'tv' : 'movie'}/${q.toLowerCase()}', () => Tmdb.search(q, tv: tv)).then(Unreleased.searching);
  Future<List<Person>> searchPeople(String q) =>
      _memo('search/person/${q.toLowerCase()}', () => Tmdb.searchPeople(q));

  Future<PersonDetails> person(int id) => LocalText.person(id, _memo('person/$id', () => Tmdb.person(id)));
  Future<Studio> network(int id) => _memo('network/$id', () => Tmdb.network(id));

  /// Studios from TMDB's company search, plus TV networks matched against [knownNetworks]
  /// (TMDB has no network search). Networks are confirmed against TMDB's own name before showing.
  Future<List<Studio>> searchStudios(String q) => _memo('search/studio/${q.toLowerCase()}', () async {
        final needle = _norm(q);
        final candidates = knownNetworks.where((n) => _norm(n.$2).contains(needle) || needle.contains(_norm(n.$2)));
        final networks = await Future.wait(candidates.take(6).map((n) async {
          try {
            final s = await network(n.$1);
            final real = _norm(s.name), expected = _norm(n.$2);
            return real.contains(expected) || expected.contains(real) ? s : null;
          } catch (_) {
            return null;
          }
        }));
        final companies = await Tmdb.searchCompanies(q);
        // Studios with logos are the recognisable ones; keep them first.
        companies.sort((a, b) => (b.logoPath != null ? 1 : 0) - (a.logoPath != null ? 1 : 0));
        return [...networks.nonNulls, ...companies.take(20)];
      });

  // (an addon title's details are kept by MetaAddons, with the rest of what its addons said)
  Future<MediaDetails> details(Media m) => LocalText.details(m, m.isAddon ? MetaAddons.details(m) : _memo('details/${m.key}', () => Tmdb.details(m)));

  Future<List<Media>> because(Media m) => m.anime || m.isAddon ? Future.value(const []) : _memo(
      'rec${m.isTv}${m.id}', () => Tmdb.list('/${m.isTv ? 'tv' : 'movie'}/${m.id}/recommendations', tv: m.isTv)).then(Unreleased.browsing);

  final _phoneArt = <String, Future<String?>>{};

  /// Portrait art for the phone hero: a textless poster, or null to fall back to the backdrop.
  Future<String?> phoneArt(Media m) {
    final key = m.key;
    if (m.isAddon) return Future.value();
    return _phoneArt[key] ??= Tmdb.textlessPoster(m).catchError((Object _) {
      _phoneArt.remove(key);
      return null;
    });
  }

  final _logos = <String, Future<String?>>{};

  /// The title's logo: the one in the interface's language, else the English one.
  Future<String?> logo(Media m) => LocalText.on ? LocalText.logo(m).then((l) => l ?? _logo(m)) : _logo(m);

  Future<String?> _logo(Media m) {
    final key = m.key;
    // (an addon title's: what its catalog or details said, asked each time, never kept as none)
    if (m.isAddon) return MetaAddons.logo(m);
    return _logos[key] ??= Tmdb.logo(m).catchError((Object _) {
      _logos.remove(key);
      return null;
    });
  }

  Future<List<Media>> genre(int id) => _memo('genre$id', () => Tmdb.list('/discover/movie', tv: false, query: {
        'with_genres': '$id',
        'sort_by': 'popularity.desc',
      })).then(Unreleased.browsing);

  void warmUp() {
    // (TMDB turned off in Settings > Addons: Home is made from your addons)
    if (!Addons.tmdbOn) return;
    // Errors surface later in the rows themselves.
    for (final f in [hero(), topMoviesToday(), providers(), popularTv()]) {
      f.ignore();
    }
  }
}

// ───────────────────────── Details ─────────────────────────

class CastMember {
  const CastMember(this.id, this.name, this.character, this.profilePath, {this.person});

  /// TMDB's number; 0 for an addon's, whose page is looked up by name when it is opened.
  final int id;
  final String name;
  final String character;

  /// TMDB's picture path, or an addon's full address.
  final String? profilePath;

  /// Whose page it opens, when that isn't [name] (an anime's character: who speaks it).
  final String? person;

  factory CastMember.fromJson(Map<String, dynamic> j) => CastMember(
        j['id'] as int,
        (j['name'] ?? '') as String,
        (j['character'] ?? '') as String,
        j['profile_path'] as String?,
      );

  String? get photo => profilePath == null || profilePath!.startsWith('http') ? profilePath : '$_imageBase/w185$profilePath';
}

class Season {
  const Season(this.number, this.name, this.episodes, this.year, this.posterPath);
  final int number;
  final String name;
  final int episodes;
  final String? year;
  final String? posterPath;

  factory Season.fromJson(Map<String, dynamic> j) {
    final date = (j['air_date'] ?? '') as String;
    return Season(
      j['season_number'] as int,
      (j['name'] ?? 'Season ${j['season_number']}') as String,
      (j['episode_count'] as num?)?.toInt() ?? 0,
      date.length >= 4 ? date.substring(0, 4) : null,
      j['poster_path'] as String?,
    );
  }

  String? get poster => posterPath == null ? null : '$_imageBase/w342$posterPath';
}

class Video {
  const Video(this.key, this.name, this.type, this.official);
  final String key;
  final String name;
  final String type;
  final bool official;

  factory Video.fromJson(Map<String, dynamic> j) => Video(
        j['key'] as String,
        (j['name'] ?? '') as String,
        (j['type'] ?? '') as String,
        (j['official'] ?? false) as bool,
      );

  String get url => 'https://www.youtube.com/watch?v=$key';
  String get thumbnail => 'https://i.ytimg.com/vi/$key/hqdefault.jpg';

  /// Official trailers first, then teasers, clips, featurettes.
  int get rank {
    final i = const ['Trailer', 'Teaser', 'Clip', 'Featurette'].indexOf(type);
    return (i == -1 ? 8 : i * 2) + (official ? 0 : 1);
  }
}

class MediaDetails {
  const MediaDetails({
    required this.media,
    this.runtime,
    this.genres = const [],
    this.status,
    this.released,
    this.tagline,
    this.certification,
    this.directors = const [],
    this.writers = const [],
    this.studios = const [],
    this.networks = const [],
    this.countries = const [],
    this.language,
    this.budget = 0,
    this.revenue = 0,
    this.seasonCount,
    this.episodeCount,
    this.voteCount = 0,
    this.cast = const [],
    this.seasons = const [],
    this.videos = const [],
    this.recommendations = const [],
    this.parts = const [],
    this.collection,
    this.nextEpisode,
  });

  final Media media;
  final int? runtime;
  final List<String> genres;
  final String? status;
  final DateTime? released;
  final String? tagline;
  final String? certification;

  /// Directors for films, creators for series.
  final List<String> directors;
  final List<String> writers;
  final List<Studio> studios;
  final List<Studio> networks;
  final List<String> countries;
  final String? language;
  final int budget;
  final int revenue;
  final int? seasonCount;
  final int? episodeCount;
  final int voteCount;
  final List<CastMember> cast;
  final List<Season> seasons;
  final List<Video> videos;
  final List<Media> recommendations;

  /// A collection's films (from a metadata addon such as TMDB Collections), each a title of its
  /// own. Empty for a film or a show.
  final List<Media> parts;

  /// The film series a TMDB film is part of (its `belongs_to_collection`), for its Franchise row.
  final ({int id, String name})? collection;

  /// A running show's next episode and when it airs, as its addon says.
  final ({int episode, DateTime at})? nextEpisode;

  Video? get trailer => videos.firstOrNull;

  factory MediaDetails.fromJson(Media base, Map<String, dynamic> j) {
    List<Map<String, dynamic>> maps(Object? v) => ((v as List?) ?? const []).cast<Map<String, dynamic>>();
    List<String> names(Object? v) =>
        maps(v).map((e) => (e['name'] ?? '') as String).where((s) => s.isNotEmpty).toList();
    Map<String, dynamic> obj(Object? v) => (v as Map?)?.cast<String, dynamic>() ?? const {};

    final tv = base.isTv;
    final credits = obj(j['credits']);
    final crew = maps(credits['crew']);

    List<Media> titles(Object? block) =>
        maps(obj(block)['results']).map((r) => Media.fromJson(r, tv: tv)).where((m) => m.posterPath != null).toList();
    var recs = titles(j['recommendations']);
    if (recs.isEmpty) recs = titles(j['similar']);

    String? certification;
    if (tv) {
      certification = maps(obj(j['content_ratings'])['results'])
          .where((r) => r['iso_3166_1'] == 'US')
          .map((r) => r['rating'] as String?)
          .firstOrNull;
    } else {
      final us = maps(obj(j['release_dates'])['results']).where((r) => r['iso_3166_1'] == 'US').firstOrNull;
      certification = maps(us?['release_dates'])
          .map((d) => (d['certification'] ?? '') as String)
          .where((c) => c.isNotEmpty)
          .firstOrNull;
    }

    final runtime = tv
        ? (((j['episode_run_time'] as List?) ?? const []).cast<num>().firstOrNull?.toInt() ??
            (obj(j['last_episode_to_air'])['runtime'] as num?)?.toInt())
        : (j['runtime'] as num?)?.toInt();

    final languages = maps(j['spoken_languages'])
        .map((l) => (l['english_name'] ?? l['name'] ?? '') as String)
        .where((s) => s.isNotEmpty);

    final videos = maps(obj(j['videos'])['results'])
        .where((v) => v['site'] == 'YouTube' && v['key'] != null)
        .map(Video.fromJson)
        .toList()
      ..sort((a, b) => a.rank.compareTo(b.rank));

    return MediaDetails(
      media: Media(
        id: base.id,
        title: (j['title'] ?? j['name'] ?? base.title) as String,
        isTv: tv,
        overview: (j['overview'] as String?)?.isNotEmpty == true ? j['overview'] as String : base.overview,
        posterPath: (j['poster_path'] as String?) ?? base.posterPath,
        backdropPath: (j['backdrop_path'] as String?) ?? base.backdropPath,
        rating: (j['vote_average'] as num?)?.toDouble() ?? base.rating,
        year: base.year,
        genreIds: base.genreIds,
      ),
      runtime: runtime == 0 ? null : runtime,
      genres: names(j['genres']),
      status: j['status'] as String?,
      released: DateTime.tryParse(((tv ? j['first_air_date'] : j['release_date']) ?? '') as String),
      tagline: (j['tagline'] as String?)?.trim().isEmpty == true ? null : j['tagline'] as String?,
      certification: certification,
      directors: tv
          ? names(j['created_by'])
          : crew.where((c) => c['job'] == 'Director').map((c) => c['name'] as String).toList(),
      writers: crew
          .where((c) => c['department'] == 'Writing')
          .map((c) => c['name'] as String)
          .toSet()
          .take(3)
          .toList(),
      studios: maps(j['production_companies']).map((c) => Studio.fromJson(c, isNetwork: false)).take(3).toList(),
      networks: maps(j['networks']).map((c) => Studio.fromJson(c, isNetwork: true)).take(3).toList(),
      countries: names(j['production_countries']).take(2).toList(),
      language: languages.firstOrNull ?? (j['original_language'] as String?)?.toUpperCase(),
      budget: (j['budget'] as num?)?.toInt() ?? 0,
      revenue: (j['revenue'] as num?)?.toInt() ?? 0,
      seasonCount: (j['number_of_seasons'] as num?)?.toInt(),
      episodeCount: (j['number_of_episodes'] as num?)?.toInt(),
      voteCount: (j['vote_count'] as num?)?.toInt() ?? 0,
      cast: maps(credits['cast']).take(24).map(CastMember.fromJson).toList(),
      seasons: maps(j['seasons']).where((s) => (s['season_number'] as int? ?? 0) > 0).map(Season.fromJson).toList(),
      videos: videos.take(12).toList(),
      recommendations: recs,
      collection: switch (obj(j['belongs_to_collection'])) {
        {'id': final int id} && final c when !tv => (id: id, name: '${c['name'] ?? ''}'),
        _ => null,
      },
    );
  }
}

class SavedTitle {
  const SavedTitle(this.media, this.added);
  final Media media;
  final DateTime added;
}

/// "My List", kept on this device. [saved] holds the keys for the + / Save buttons; [items] the
/// full titles (newest first) for the My List page.
class MyList {
  static final saved = ValueNotifier<Set<String>>(const {});
  static final items = ValueNotifier<List<SavedTitle>>(const []);
  static const _key = 'mylist.items';
  static SharedPreferences? _prefs;
  static bool get isReady => _prefs != null;

  static Future<void> initialize() async {
    final p = _prefs = await SharedPreferences.getInstance();
    try {
      final raw = p.getString(_key);
      if (raw == null) return;
      _set([for (final j in (json.decode(raw) as List).cast<Map<String, dynamic>>()) ?_fromJson(j)], persist: false);
    } catch (_) {}
  }

  /// Reads it again (another profile's is in place).
  static Future<void> reload() async {
    _set(const [], persist: false);
    await initialize();
  }

  static Map<String, dynamic> _toJson(SavedTitle s) => {
    'm': {
      'id': s.media.id,
      'title': s.media.title,
      'tv': s.media.isTv,
      'overview': s.media.overview,
      'poster_path': s.media.posterPath,
      'backdrop_path': s.media.backdropPath,
      'vote_average': s.media.rating,
      'genre_ids': s.media.genreIds,
      'popularity': s.media.popularity,
      'vote_count': s.media.voteCount,
      'date': s.media.date.isNotEmpty ? s.media.date : (s.media.year ?? ''),
      if (s.media.anime) 'anime': true,
      ...s.media.addonFields,
    },
    'a': s.added.millisecondsSinceEpoch,
  };

  static SavedTitle? _fromJson(Map<String, dynamic> j) {
    try {
      final m = Map<String, dynamic>.from(j['m'] as Map);
      final tv = m['tv'] as bool;
      final date = (m['date'] ?? '') as String;
      return SavedTitle(
        Media.fromJson({...m, tv ? 'first_air_date' : 'release_date': date}, tv: tv),
        DateTime.fromMillisecondsSinceEpoch((j['a'] as num).toInt()),
      );
    } catch (_) {
      return null;
    }
  }

  // ── account sync ──

  static Future<Map<String, Map<String, dynamic>>> syncSnapshot() async => {for (final s in items.value) s.media.key: _toJson(s)};

  static Future<void> syncApply(String key, Map<String, dynamic>? data) async {
    final list = items.value.where((s) => s.media.key != key).toList();
    final s = data == null ? null : _fromJson(data);
    if (s != null) {
      list.add(s);
      list.sort((a, b) => b.added.compareTo(a.added));
    }
    _set(list);
  }

  static bool has(Media m) => saved.value.contains(m.key);

  static void toggle(Media m) {
    if (has(m)) {
      removeAll({m.key});
    } else {
      _set([SavedTitle(m, DateTime.now()), ...items.value]);
    }
  }

  static void removeAll(Set<String> keys) => _set(items.value.where((s) => !keys.contains(s.media.key)).toList());

  /// Moves [m] to the first position in My List when already saved (e.g. when a new episode airs).
  static bool bump(Media m) {
    final list = items.value;
    final idx = list.indexWhere((s) => s.media.key == m.key);
    if (idx <= 0) return false;
    final hit = list[idx];
    _set([SavedTitle(hit.media, DateTime.now()), ...list.where((s) => s.media.key != m.key)]);
    return true;
  }

  /// Titles brought in from another service, each dated when it was listed there. Ones already
  /// saved stay as they are.
  static void addAll(Iterable<SavedTitle> titles) {
    final keys = {...saved.value};
    final add = [for (final s in titles) if (keys.add(s.media.key)) s];
    if (add.isEmpty) return;
    _set([...items.value, ...add]..sort((a, b) => b.added.compareTo(a.added)));
  }

  static void _set(List<SavedTitle> list, {bool persist = true}) {
    items.value = list;
    saved.value = {for (final s in list) s.media.key};
    if (!persist) return;
    _prefs?.setString(_key, json.encode([for (final s in list) _toJson(s)]));
  }
}

class Person {
  const Person(this.id, this.name, this.profilePath, this.department, this.knownFor, this.popularity);
  final int id;
  final String name;
  final String? profilePath;
  final String department;
  final List<String> knownFor;
  final double popularity;

  factory Person.fromJson(Map<String, dynamic> j) => Person(
        j['id'] as int,
        (j['name'] ?? '') as String,
        j['profile_path'] as String?,
        (j['known_for_department'] ?? '') as String,
        ((j['known_for'] as List?) ?? const [])
            .cast<Map<String, dynamic>>()
            .map((k) => (k['title'] ?? k['name'] ?? '') as String)
            .where((s) => s.isNotEmpty)
            .toList(),
        (j['popularity'] as num?)?.toDouble() ?? 0,
      );

  String? get photo => profilePath == null ? null : '$_imageBase/w185$profilePath';
  String? get photoLarge => profilePath == null ? null : '$_imageBase/h632$profilePath';
  String get tmdbUrl => 'https://www.themoviedb.org/person/$id';
}

/// Recent searches for this session, newest first.
class RecentSearches {
  static final items = ValueNotifier<List<String>>(const []);

  static void add(String q) {
    final t = q.trim();
    if (t.length < 2) return;
    items.value = [t, ...items.value.where((s) => s.toLowerCase() != t.toLowerCase())].take(8).toList();
  }

  static void remove(String q) => items.value = items.value.where((s) => s != q).toList();
}

String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9+]'), '');

/// A production company or a TV network.
class Studio {
  const Studio(this.id, this.name, this.logoPath, {required this.isNetwork, this.country});
  final int id;
  final String name;
  final String? logoPath;
  final bool isNetwork;
  final String? country;

  factory Studio.fromJson(Map<String, dynamic> j, {required bool isNetwork}) => Studio(
        j['id'] as int,
        (j['name'] ?? '') as String,
        j['logo_path'] as String?,
        isNetwork: isNetwork,
        country: (j['origin_country'] as String?)?.isEmpty == true ? null : j['origin_country'] as String?,
      );

  String? get logo => logoPath == null ? null : '$_imageBase/w300$logoPath';
  String get kind => isNetwork ? tr('TV network') : tr('Studio');
}

/// Major networks by TMDB id. Used only to find candidates; names and logos come from TMDB.
const knownNetworks = <(int, String)>[
  (213, 'Netflix'), (49, 'HBO'), (3186, 'Max'), (2739, 'Disney+'), (2552, 'Apple TV+'),
  (1024, 'Prime Video'), (453, 'Hulu'), (4330, 'Paramount+'), (3353, 'Peacock'), (1112, 'Crunchyroll'),
  (174, 'AMC'), (2, 'ABC'), (6, 'NBC'), (16, 'CBS'), (19, 'FOX'), (71, 'The CW'), (88, 'FX'),
  (67, 'Showtime'), (318, 'Starz'), (4, 'BBC One'), (332, 'BBC Two'), (26, 'Channel 4'), (9, 'ITV1'),
  (80, 'Adult Swim'), (56, 'Cartoon Network'), (13, 'Nickelodeon'), (54, 'Disney Channel'),
  (47, 'Comedy Central'), (77, 'Syfy'), (30, 'USA Network'), (41, 'TNT'), (614, 'Tokyo MX'),
  (1, 'Fuji TV'), (98, 'TV Tokyo'), (94, 'MBS'), (866, 'tvN'), (885, 'JTBC'), (342, 'KBS2'), (156, 'SBS'),
];

/// One role in someone's filmography (merged if they did several jobs on the same title).
class Credit {
  const Credit(this.media, this.role, this.department, {this.episodes = 0});
  final Media media;
  final String role;
  final String department;
  final int episodes;
}

class PersonDetails {
  const PersonDetails({
    required this.person,
    this.biography = '',
    this.birthday,
    this.deathday,
    this.birthplace,
    this.alsoKnownAs = const [],
    this.photos = const [],
    this.imdbId,
    this.instagram,
    this.twitter,
    this.tiktok,
    this.credits = const {},
    this.knownFor = const [],
  });

  final Person person;
  final String biography;
  final DateTime? birthday;
  final DateTime? deathday;
  final String? birthplace;
  final List<String> alsoKnownAs;
  final List<String> photos;
  final String? imdbId;
  final String? instagram;
  final String? twitter;
  final String? tiktok;

  /// Department ("Acting", "Directing", ...) → credits, newest first, undated (upcoming) on top.
  final Map<String, List<Credit>> credits;
  final List<Media> knownFor;

  int get creditCount => {for (final l in credits.values) for (final c in l) c.media.key}.length;

  int? get age {
    final b = birthday;
    if (b == null) return null;
    final end = deathday ?? DateTime.now();
    var years = end.year - b.year;
    if (end.month < b.month || (end.month == b.month && end.day < b.day)) years--;
    return years;
  }

  factory PersonDetails.fromJson(Map<String, dynamic> j) {
    List<Map<String, dynamic>> maps(Object? v) => ((v as List?) ?? const []).cast<Map<String, dynamic>>();
    Map<String, dynamic> obj(Object? v) => (v as Map?)?.cast<String, dynamic>() ?? const {};
    String? nonEmpty(Object? v) => (v as String?)?.trim().isEmpty ?? true ? null : (v as String).trim();

    final combined = obj(j['combined_credits']);
    final byDept = <String, Map<String, Credit>>{};
    void add(Map<String, dynamic> raw, String dept, String role) {
      if (raw['media_type'] != 'movie' && raw['media_type'] != 'tv') return;
      final m = Media.fromJson(raw);
      final bucket = byDept.putIfAbsent(dept, () => {});
      final prev = bucket[m.key];
      final roles = {...?prev?.role.split(', ').where((r) => r.isNotEmpty), if (role.isNotEmpty) role};
      bucket[m.key] = Credit(m, roles.join(', '), dept,
          episodes: (raw['episode_count'] as num?)?.toInt() ?? prev?.episodes ?? 0);
    }

    for (final c in maps(combined['cast'])) {
      add(c, 'Acting', (c['character'] ?? '') as String);
    }
    for (final c in maps(combined['crew'])) {
      add(c, (c['department'] ?? 'Crew') as String, (c['job'] ?? '') as String);
    }

    int newestFirst(Credit a, Credit b) {
      if (a.media.date.isEmpty != b.media.date.isEmpty) return a.media.date.isEmpty ? -1 : 1;
      return b.media.date.compareTo(a.media.date);
    }

    final credits = {
      for (final e in byDept.entries) e.key: e.value.values.toList()..sort(newestFirst),
    };
    // Their main department first, then by size.
    final dept = (j['known_for_department'] ?? 'Acting') as String;
    final ordered = Map.fromEntries(credits.entries.toList()
      ..sort((a, b) => a.key == dept ? -1 : (b.key == dept ? 1 : b.value.length.compareTo(a.value.length))));

    // Skip talk shows and award broadcasts, where everyone "appears".
    final seen = <String>{};
    final knownFor = [
      for (final c in [...?ordered[dept], ...ordered.values.expand((l) => l)])
        if (c.media.posterPath != null && !c.media.genreIds.contains(10767) && !c.media.genreIds.contains(10763) && seen.add(c.media.key))
          c.media,
    ]..sort((a, b) => b.voteCount.compareTo(a.voteCount));

    final ext = obj(j['external_ids']);
    return PersonDetails(
      person: Person(
        j['id'] as int,
        (j['name'] ?? '') as String,
        j['profile_path'] as String?,
        dept,
        const [],
        (j['popularity'] as num?)?.toDouble() ?? 0,
      ),
      biography: ((j['biography'] ?? '') as String).trim(),
      birthday: DateTime.tryParse((j['birthday'] ?? '') as String),
      deathday: DateTime.tryParse((j['deathday'] ?? '') as String),
      birthplace: nonEmpty(j['place_of_birth']),
      alsoKnownAs: ((j['also_known_as'] as List?) ?? const []).cast<String>().take(3).toList(),
      photos: maps(obj(j['images'])['profiles']).map((p) => '$_imageBase/h632${p['file_path']}').take(20).toList(),
      imdbId: nonEmpty(ext['imdb_id']),
      instagram: nonEmpty(ext['instagram_id']),
      twitter: nonEmpty(ext['twitter_id']),
      tiktok: nonEmpty(ext['tiktok_id']),
      credits: ordered,
      knownFor: knownFor.take(20).toList(),
    );
  }
}
