import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../core/lang.dart';
import 'genre_mode.dart';
import 'meta_addons.dart';
import 'tmdb.dart';
import 'unreleased.dart';

export 'genre_mode.dart' show GenreMode;

enum MediaType { all, movie, tv, shorts }

enum SortBy {
  popular('Popular'),
  topRated('Top rated'),

  /// What just got something new, the most watched first: shows with an episode out in the
  /// last week, films that reached streaming or disc in the last six weeks (when a cinema
  /// recording gives way to a proper copy). A viewer, 2026-12-12: "Newest tends to show new
  /// content overwhelmingly with content yet to be released but Updated would be for updates
  /// to the shows new episodes or movies quality. You could have it between Top Rated and
  /// Newest." TMDB can't order by those dates, only keep to a stretch of them ([updatedDays]).
  updated('Updated'),
  newest('Newest'),
  mostVoted('Most voted'),
  az('A–Z'),
  oldest('Oldest');

  const SortBy(this._label);
  final String _label;
  String get label => tr(_label);
}

/// One genre across both TMDB catalogues (movie and TV use different ids, and TV lumps some
/// together, e.g. "Sci-Fi & Fantasy").
class DiscoverGenre {
  const DiscoverGenre(this.name, {this.movie, this.tv, this.aliases = const []});
  final String name;
  final int? movie;
  final int? tv;
  final List<String> aliases;

  int? idFor({required bool tv}) => tv ? this.tv : movie;

  static DiscoverGenre? byName(String name) {
    final n = name.toLowerCase();
    for (final g in discoverGenres) {
      if (g.name.toLowerCase() == n || g.aliases.any((a) => a.toLowerCase() == n)) return g;
    }
    return null;
  }
}

const discoverGenres = [
  DiscoverGenre('Action', movie: 28, tv: 10759, aliases: ['Action & Adventure']),
  DiscoverGenre('Adventure', movie: 12, tv: 10759),
  DiscoverGenre('Animation', movie: 16, tv: 16),
  DiscoverGenre('Comedy', movie: 35, tv: 35),
  DiscoverGenre('Crime', movie: 80, tv: 80),
  DiscoverGenre('Documentary', movie: 99, tv: 99),
  DiscoverGenre('Drama', movie: 18, tv: 18),
  DiscoverGenre('Family', movie: 10751, tv: 10751),
  DiscoverGenre('Fantasy', movie: 14, tv: 10765),
  DiscoverGenre('History', movie: 36),
  DiscoverGenre('Horror', movie: 27),
  DiscoverGenre('Kids', tv: 10762),
  DiscoverGenre('Music', movie: 10402),
  DiscoverGenre('Mystery', movie: 9648, tv: 9648),
  DiscoverGenre('Reality', tv: 10764),
  DiscoverGenre('Romance', movie: 10749),
  DiscoverGenre('Sci-Fi', movie: 878, tv: 10765, aliases: ['Science Fiction', 'Sci-Fi & Fantasy']),
  DiscoverGenre('Thriller', movie: 53),
  DiscoverGenre('War', movie: 10752, tv: 10768, aliases: ['War & Politics']),
  DiscoverGenre('Western', movie: 37, tv: 37),
];

List<(String?, String)> get discoverLanguages => [for (final (code, name) in _discoverLanguages) (code, tr(name))];
const _discoverLanguages = <(String?, String)>[
  (null, 'Any language'),
  ('en', 'English'),
  ('ja', 'Japanese'),
  ('ko', 'Korean'),
  ('es', 'Spanish'),
  ('fr', 'French'),
  ('hi', 'Hindi'),
  ('zh', 'Chinese'),
  ('it', 'Italian'),
  ('de', 'German'),
  ('pt', 'Portuguese'),
  ('tr', 'Turkish'),
  ('th', 'Thai'),
  ('sv', 'Swedish'),
  ('da', 'Danish'),
];

String languageName(String? code) =>
    discoverLanguages.firstWhere((l) => l.$1 == code, orElse: () => (code, code?.toUpperCase() ?? '')).$2;

const discoverCountries = <(String, String)>[
  ('US', 'United States'),
  ('GB', 'United Kingdom'),
  ('CA', 'Canada'),
  ('JP', 'Japan'),
  ('KR', 'South Korea'),
  ('CN', 'China'),
  ('IN', 'India'),
  ('FR', 'France'),
  ('DE', 'Germany'),
  ('ES', 'Spain'),
  ('IT', 'Italy'),
  ('TR', 'Turkey'),
  ('TH', 'Thailand'),
  ('BR', 'Brazil'),
  ('MX', 'Mexico'),
  ('AU', 'Australia'),
  ('SE', 'Sweden'),
  ('DK', 'Denmark'),
  ('PH', 'Philippines'),
  ('ID', 'Indonesia'),
];

String countryName(String code) =>
    discoverCountries.firstWhere((c) => c.$1 == code, orElse: () => (code, code.toUpperCase())).$2;

const _keep = Object();

@immutable
class DiscoverQuery {
  const DiscoverQuery({
    this.type = MediaType.all,
    this.sort = SortBy.popular,
    this.genres = const {},
    this.genresAnd = const {},
    this.genresNot = const {},
    this.yearFrom,
    this.yearTo,
    this.upcoming = false,
    this.minRating = 0,
    this.maxRating = 10,
    this.minVotes,
    this.language,
    this.countries = const {},
    this.providers = const {},
    this.companies = const {},
    this.networks = const {},
  });

  final MediaType type;
  final SortBy sort;

  /// Genres a title has any of (OR). One genre picked is the plain "this genre".
  final Set<String> genres;

  /// Genres a title must have every one of (AND), and none of (NOT).
  final Set<String> genresAnd;
  final Set<String> genresNot;
  final int? yearFrom;
  final int? yearTo;
  final bool upcoming;
  final double minRating;
  final double maxRating;

  /// null = pick a sensible floor for the sort (see [_autoVotes]).
  final int? minVotes;
  final String? language;
  final Set<String> countries;
  final Set<int> providers;

  /// Page identity for studio / network pages: not user filters, so [cleared] keeps them.
  final Set<int> companies;
  final Set<int> networks;

  DiscoverQuery copyWith({
    MediaType? type,
    SortBy? sort,
    Set<String>? genres,
    Set<String>? genresAnd,
    Set<String>? genresNot,
    Object? yearFrom = _keep,
    Object? yearTo = _keep,
    bool? upcoming,
    double? minRating,
    double? maxRating,
    Object? minVotes = _keep,
    Object? language = _keep,
    Set<String>? countries,
    Set<int>? providers,
    Set<int>? networks,
  }) =>
      DiscoverQuery(
        type: type ?? this.type,
        sort: sort ?? this.sort,
        genres: genres ?? this.genres,
        genresAnd: genresAnd ?? this.genresAnd,
        genresNot: genresNot ?? this.genresNot,
        yearFrom: identical(yearFrom, _keep) ? this.yearFrom : yearFrom as int?,
        yearTo: identical(yearTo, _keep) ? this.yearTo : yearTo as int?,
        upcoming: upcoming ?? this.upcoming,
        minRating: minRating ?? this.minRating,
        maxRating: maxRating ?? this.maxRating,
        minVotes: identical(minVotes, _keep) ? this.minVotes : minVotes as int?,
        language: identical(language, _keep) ? this.language : language as String?,
        countries: countries ?? this.countries,
        providers: providers ?? this.providers,
        companies: companies,
        networks: networks ?? this.networks,
      );

  /// Everything except type, sort and the page's studio / network.
  DiscoverQuery cleared() => DiscoverQuery(type: type, sort: sort, companies: companies, networks: networks);

  bool get hasRating => minRating > 0 || maxRating < 10;
  bool get hasYears => yearFrom != null || yearTo != null;
  bool get hasGenres => genres.isNotEmpty || genresAnd.isNotEmpty || genresNot.isNotEmpty;

  GenreSets get _genreSets => (or: genres, and: genresAnd, not: genresNot);

  GenreMode genreMode(String name) => genreModeIn(_genreSets, name);

  /// [name] set to [mode] (off: it no longer narrows anything).
  DiscoverQuery withGenre(String name, GenreMode mode) {
    final s = withGenreMode(_genreSets, name, mode);
    return copyWith(genres: s.or, genresAnd: s.and, genresNot: s.not);
  }

  /// A tap on [name]'s chip: off, any of, must have, not, off again.
  DiscoverQuery cycleGenre(String name) => withGenre(name, genreMode(name).next);

  /// Without the genres [type] can't filter by (TV Shows has no Horror).
  DiscoverQuery availableGenresOnly() {
    bool ok(String g) => switch (DiscoverGenre.byName(g)) {
          final d? => genreAvailable(d),
          null => false,
        };
    return copyWith(genres: genres.where(ok).toSet(), genresAnd: genresAnd.where(ok).toSet(), genresNot: genresNot.where(ok).toSet());
  }

  /// The genres in words: "Action or Comedy, with Drama, without Horror".
  String get genreSummary {
    // (each part is a list of names, joined with the language's own "or", "and" and comma)
    String or(Iterable<String> g) => g.map((x) => tr(x)).join(tr(' or '));
    String and(Iterable<String> g) => g.map((x) => tr(x)).join(tr(' and '));
    final s = [
      if (genres.isNotEmpty) or(genres),
      if (genresAnd.isNotEmpty) genres.isEmpty ? and(genresAnd) : tr('with {genres}', {'genres': and(genresAnd)}),
      if (genresNot.isNotEmpty) tr('without {genres}', {'genres': or(genresNot)}),
    ].join(tr(', '));
    return s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
  }

  int get activeFilters =>
      genres.length +
      genresAnd.length +
      genresNot.length +
      (hasYears ? 1 : 0) +
      (upcoming ? 1 : 0) +
      (hasRating ? 1 : 0) +
      (minVotes != null ? 1 : 0) +
      (language != null ? 1 : 0) +
      countries.length +
      providers.length;

  /// Genres the current type can actually filter by.
  bool genreAvailable(DiscoverGenre g) => switch (type) {
        MediaType.all => true,
        MediaType.movie => g.movie != null,
        MediaType.tv => g.tv != null,
        MediaType.shorts => g.tv != null,
      };

  /// Which catalogues to query. A side drops out if a must-have genre doesn't exist there, or
  /// none of the any-ofs does (Horror has no TV id, so "Horror" under All shows films only).
  List<bool> get sides => type == MediaType.shorts
      ? const []
      : [
          for (final tv in [false, true])
            if ((tv ? type != MediaType.movie : type != MediaType.tv) &&
                (tv || networks.isEmpty) && // networks only air series
                genresAnd.every((g) => _on(g, tv)) &&
                (genres.isEmpty || genres.any((g) => _on(g, tv))))
              tv,
        ];

  static bool _on(String genre, bool tv) => DiscoverGenre.byName(genre)?.idFor(tv: tv) != null;

  static Set<int> _ids(Set<String> genres, bool tv) => {for (final g in genres) ?DiscoverGenre.byName(g)?.idFor(tv: tv)};

  /// The nots on one side, less any genre wanted there too: TV's Action & Adventure is one
  /// genre, so asking for Action and not Adventure keeps it.
  Set<int> _notIds(bool tv) => _ids(genresNot, tv).difference({..._ids(genresAnd, tv), ..._ids(genres, tv)});

  /// The most any-of genres beside must-haves asked of TMDB a request each (see [genreAsks]).
  static const maxGenreAsks = 6;

  /// What one side asks of TMDB's `with_genres`, a request for each (their pages merged), and
  /// whether the any-ofs are checked here on what comes back ([genresMatchOn]). TMDB reads ","
  /// as AND and "|" as OR but can't group the two, so any-ofs beside must-haves are a request
  /// each, with the must-haves; past [maxGenreAsks] of them only the must-haves are asked.
  ({List<String?> asks, bool check}) genreAsks({required bool tv}) {
    final and = _ids(genresAnd, tv);
    var or = _ids(genres, tv);
    // (TV shares some ids: a must-have that is also an any-of answers the any-of)
    if (or.any(and.contains)) or = const {};
    String? all(Set<int> ids) => ids.isEmpty ? null : ids.join(',');
    if (or.length <= 1) return (asks: [all({...and, ...or})], check: false);
    if (and.isEmpty) return (asks: [or.join('|')], check: false);
    if (or.length > maxGenreAsks) return (asks: [all(and)], check: true);
    return (asks: [for (final o in or) all({...and, o})], check: false);
  }

  /// Whether a title on one side, with TMDB's [genreIds], passes the genres.
  bool genresMatchOn(Iterable<int> genreIds, {required bool tv}) =>
      genresMatch(genreIds.toSet(), or: _ids(genres, tv), and: _ids(genresAnd, tv), not: _notIds(tv));

  int get _autoVotes => switch (sort) {
        SortBy.topRated => 300,
        SortBy.az || SortBy.oldest => 50,
        SortBy.newest => 5,
        SortBy.popular || SortBy.mostVoted || SortBy.updated => 0,
      };

  /// TMDB's TV genres for what is on all year round: Kids, News, Reality, Soap, Talk.
  static const alwaysOnTv = {10762, 10763, 10764, 10766, 10767};

  /// How far back "Updated" looks: a show's newest episode, a film's arrival at home.
  static const updatedDays = (tv: 7, movie: 45);

  /// One request to TMDB's discover for a side: its [ask] of [genreAsks].
  Map<String, String> params({required bool tv, required int page, int ask = 0}) {
    final dateKey = tv ? 'first_air_date' : 'primary_release_date';
    final now = DateTime.now();
    final today = '${now.year}-${_two(now.month)}-${_two(now.day)}';

    String? lte = yearTo == null ? null : '$yearTo-12-31';
    if (!upcoming && (lte == null || lte.compareTo(today) > 0)) lte = today;

    final withGenres = genreAsks(tv: tv).asks[ask];
    final updated = sort == SortBy.updated;
    final without = {
      ..._notIds(tv),
      // Updated, shows: what is on all year round (talk shows, the news, soaps, reality and
      // game shows, children's programmes) has a new episode every week and would be all there
      // is to see (asked of TMDB on 2026-12-12: the first page was The Daily Show, Coronation
      // Street, Running Man, Doraemon...). Left out unless that genre is asked for.
      if (updated && tv) ...alwaysOnTv.difference({..._ids(genres, tv), ..._ids(genresAnd, tv)}),
    };
    String daysAgo(int days) {
      final d = now.subtract(Duration(days: days));
      return '${d.year}-${_two(d.month)}-${_two(d.day)}';
    }

    return {
      'page': '$page',
      'include_adult': 'false',
      'sort_by': switch (sort) {
        SortBy.popular || SortBy.updated => 'popularity.desc',
        SortBy.topRated => 'vote_average.desc',
        SortBy.newest => '$dateKey.desc',
        SortBy.mostVoted => 'vote_count.desc',
        SortBy.az => tv ? 'name.asc' : 'title.asc',
        SortBy.oldest => '$dateKey.asc',
      },
      if (yearFrom != null) '$dateKey.gte': '$yearFrom-01-01',
      '$dateKey.lte': ?lte,
      // Updated: a show with an episode in the last week; a film out at home (digital or disc,
      // TMDB's release types 4 and 5) in the last six weeks, and first shown within two years
      // (an old film's new disc is not what "updated" is asked for)
      if (updated && tv) ...{'air_date.gte': daysAgo(updatedDays.tv), 'air_date.lte': today},
      if (updated && !tv) ...{
        'with_release_type': '4|5',
        'release_date.gte': daysAgo(updatedDays.movie),
        'release_date.lte': today,
        if (yearFrom == null) '$dateKey.gte': daysAgo(730),
      },
      if (minRating > 0) 'vote_average.gte': minRating.toStringAsFixed(1),
      if (maxRating < 10) 'vote_average.lte': maxRating.toStringAsFixed(1),
      'vote_count.gte': '${minVotes ?? _autoVotes}',
      'with_genres': ?withGenres,
      if (without.isNotEmpty) 'without_genres': without.join(','),
      'with_original_language': ?language,
      if (countries.isNotEmpty) 'with_origin_country': countries.join('|'),
      if (providers.isNotEmpty) ...{'with_watch_providers': providers.join('|'), 'watch_region': 'US'},
      if (companies.isNotEmpty) 'with_companies': companies.join('|'),
      if (networks.isNotEmpty) 'with_networks': networks.join('|'),
    };
  }

  /// Ordering for merging a movie page with a TV page.
  int compare(Media a, Media b) => switch (sort) {
        SortBy.popular || SortBy.updated => b.popularity.compareTo(a.popularity),
        SortBy.topRated => b.rating.compareTo(a.rating),
        SortBy.newest => b.date.compareTo(a.date),
        SortBy.mostVoted => b.voteCount.compareTo(a.voteCount),
        SortBy.az => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        SortBy.oldest => a.date.compareTo(b.date),
      };

  @override
  bool operator ==(Object other) =>
      other is DiscoverQuery &&
      other.type == type &&
      other.sort == sort &&
      setEquals(other.genres, genres) &&
      setEquals(other.genresAnd, genresAnd) &&
      setEquals(other.genresNot, genresNot) &&
      other.yearFrom == yearFrom &&
      other.yearTo == yearTo &&
      other.upcoming == upcoming &&
      other.minRating == minRating &&
      other.maxRating == maxRating &&
      other.minVotes == minVotes &&
      other.language == language &&
      setEquals(other.countries, countries) &&
      setEquals(other.providers, providers) &&
      setEquals(other.companies, companies) &&
      setEquals(other.networks, networks);

  @override
  int get hashCode => Object.hash(type, sort, Object.hashAllUnordered(genres), Object.hashAllUnordered(genresAnd),
      Object.hashAllUnordered(genresNot), yearFrom, yearTo, upcoming, minRating, maxRating, minVotes, language,
      Object.hashAllUnordered(countries), Object.hashAllUnordered(providers), Object.hashAllUnordered(companies), Object.hashAllUnordered(networks));
}

String _two(int n) => n.toString().padLeft(2, '0');

typedef DiscoverResult = ({List<Media> items, int total, int pages});

Future<DiscoverResult> fetchDiscover(DiscoverQuery q, int page, {String search = ''}) async {
  final sides = q.sides;
  if (sides.isEmpty) return (items: <Media>[], total: 0, pages: 0);

  final needle = search.trim();
  if (needle.isNotEmpty) {
    return _fetchDiscoverSearch(q, needle, page);
  }

  // a request for each side, and on a side for each way its genres are asked (genreAsks)
  final check = {for (final tv in sides) tv: q.genreAsks(tv: tv).check};
  final asks = [
    for (final tv in sides)
      for (var i = 0; i < q.genreAsks(tv: tv).asks.length; i++) (tv: tv, ask: i),
  ];
  final responses = await Future.wait(asks.map((a) async {
    try {
      return (tv: a.tv, json: await Tmdb.titles('/discover/${a.tv ? 'tv' : 'movie'}', q.params(tv: a.tv, page: page, ask: a.ask)));
    } catch (_) {
      // One catalogue running out of pages before the other is normal; a real failure on page 1 isn't.
      if (page == 1) rethrow;
      return (tv: a.tv, json: const <String, dynamic>{});
    }
  }));

  final items = <Media>[];
  final seen = <String>{};
  final totals = <bool, int>{};
  var pages = 0;
  for (final r in responses) {
    final results = ((r.json['results'] as List?) ?? const []).cast<Map<String, dynamic>>();
    var kept = 0;
    for (final m in results) {
      if (check[r.tv]! && !q.genresMatchOn(((m['genre_ids'] as List?) ?? const []).whereType<num>().map((n) => n.toInt()), tv: r.tv)) continue;
      kept++;
      final media = Media.fromJson(m, tv: r.tv);
      if (seen.add(media.key)) items.add(media);
    }
    var count = (r.json['total_results'] as num?)?.toInt() ?? 0;
    // (checked here: about as many of the rest pass as of this page)
    if (check[r.tv]! && results.isNotEmpty) count = count * kept ~/ results.length;
    // (a side asked several ways counts its biggest answer: the titles in two are not known)
    totals[r.tv] = math.max(totals[r.tv] ?? 0, count);
    pages = math.max(pages, (r.json['total_pages'] as num?)?.toInt() ?? 0);
  }
  final total = totals.values.fold(0, (a, b) => a + b);
  if (responses.length > 1) items.sort(q.compare);
  // (titles not out yet: left out as Settings > Appearance > Unreleased titles says, unless
  // Upcoming is what was asked for)
  return (items: q.upcoming ? items : Unreleased.browsing(items), total: total, pages: pages);
}

Future<DiscoverResult> _fetchDiscoverSearch(DiscoverQuery q, String needle, int page) async {
  final sides = q.sides;
  final now = DateTime.now();
  final today = '${now.year}-${_two(now.month)}-${_two(now.day)}';
  final responses = await Future.wait(sides.map((tv) async {
    try {
      return (tv: tv, json: await Tmdb.titles('/search/${tv ? 'tv' : 'movie'}', {'query': needle, 'page': '$page', 'include_adult': 'false'}));
    } catch (_) {
      if (page == 1) rethrow;
      return (tv: tv, json: const <String, dynamic>{});
    }
  }));

  final items = <Media>[];
  final seen = <String>{};
  final totals = <bool, int>{};
  var pages = 0;
  for (final r in responses) {
    final results = ((r.json['results'] as List?) ?? const []).cast<Map<String, dynamic>>();
    var kept = 0;
    for (final raw in results) {
      final genreIds = ((raw['genre_ids'] as List?) ?? const []).whereType<num>().map((n) => n.toInt());
      if (!q.genresMatchOn(genreIds, tv: r.tv)) continue;
      if (q.language != null && raw['original_language'] != q.language) continue;
      if (q.countries.isNotEmpty && raw['origin_country'] is List) {
        final origin = (raw['origin_country'] as List).map((c) => '$c'.toUpperCase());
        if (!origin.any(q.countries.contains)) continue;
      }
      final media = Media.fromJson(raw, tv: r.tv);
      if (media.rating < q.minRating || media.rating > q.maxRating) continue;
      if (q.minVotes != null && media.voteCount < q.minVotes!) continue;
      if (!q.upcoming && media.date.isNotEmpty && media.date.compareTo(today) > 0) continue;
      final year = int.tryParse(media.year ?? '');
      if (q.yearFrom != null && (year == null || year < q.yearFrom!)) continue;
      if (q.yearTo != null && (year == null || year > q.yearTo!)) continue;
      kept++;
      if (seen.add(media.key)) items.add(media);
    }
    var count = (r.json['total_results'] as num?)?.toInt() ?? 0;
    if (results.isNotEmpty && kept < results.length) count = count * kept ~/ results.length;
    totals[r.tv] = math.max(totals[r.tv] ?? 0, count);
    pages = math.max(pages, (r.json['total_pages'] as num?)?.toInt() ?? 0);
  }
  final total = totals.values.fold(0, (a, b) => a + b);
  if (responses.length > 1 || q.sort != SortBy.popular) items.sort(q.compare);
  return (items: q.upcoming ? items : Unreleased.browsing(items), total: total, pages: pages);
}

/// Holds the live query and the accumulated, de-duplicated results with infinite paging: from
/// TMDB, or from one of your metadata addons' catalogs ([catalog]).
class DiscoverController extends ChangeNotifier {
  DiscoverController(this._query, [this._catalog, this._genre]) {
    _load(reset: true);
  }

  DiscoverQuery _query;
  DiscoverQuery get query => _query;

  /// The addon catalog on show (null: TMDB, by [query]) and its genre picked (null: all of it).
  CatalogRef? _catalog;
  String? _genre;
  String _search = '';
  CatalogRef? get catalog => _catalog;
  String? get genre => _genre;
  String get search => _search;
  int _skip = 0; // titles the catalog has given so far: where its next page starts
  bool _more = false;

  /// Shows [c] (null: TMDB again), at [genre].
  void browse(CatalogRef? c, {String? genre}) {
    if (c == _catalog && genre == _genre) return;
    _catalog = c;
    _genre = genre;
    _debounce?.cancel();
    _load(reset: true);
  }

  /// Sets the tab-local search query, resetting paging and refetching.
  void setSearch(String value, {bool debounce = false}) {
    final trimmed = value.trim();
    if (trimmed == _search) return;
    _search = trimmed;
    _debounce?.cancel();
    if (debounce) {
      notifyListeners();
      _debounce = Timer(const Duration(milliseconds: 320), () => _load(reset: true));
    } else {
      _load(reset: true);
    }
  }

  final List<Media> items = [];
  final _seen = <String>{};
  int total = 0;
  int _page = 0;
  int _pages = 1;
  int _token = 0;

  /// Bumped whenever a fresh result set lands, so cards re-run their entrance.
  int generation = 0;
  bool loading = false;
  bool reloading = false;
  Object? error;
  Timer? _debounce;

  bool get hasMore => _catalog != null ? _more : _page < _pages && _page < 500;
  bool get initialLoading => loading && items.isEmpty;

  void update(DiscoverQuery q, {bool debounce = false}) {
    if (q == _query) return;
    _query = q;
    _debounce?.cancel();
    if (debounce) {
      notifyListeners();
      _debounce = Timer(const Duration(milliseconds: 320), () => _load(reset: true));
    } else {
      _load(reset: true);
    }
  }

  void loadMore() {
    if (loading || !hasMore || error != null) return;
    _load(reset: false);
  }

  void retry() => _load(reset: items.isEmpty);

  Future<void> _load({required bool reset}) async {
    final token = ++_token;
    loading = true;
    reloading = reset && items.isNotEmpty;
    error = null;
    notifyListeners();

    final page = reset ? 1 : _page + 1;
    final c = _catalog;
    if (c != null) {
      // an addon's catalog: a page at a time, for as long as each brings something new
      try {
        final skip = reset ? 0 : _skip;
        final needle = _search.toLowerCase();
        final remoteSearch = needle.isNotEmpty && c.catalog.search ? _search : null;
        final got = await MetaAddons.page(c.addon, c.catalog, genre: _genre, search: remoteSearch, skip: skip);
        if (token != _token) return;
        if (reset) {
          items.clear();
          _seen.clear();
          generation++;
        }
        var added = 0;
        final shown = Unreleased.browsing(got).toSet();
        for (final m in got) {
          if (_seen.add(m.key)) {
            if (shown.contains(m) && (needle.isEmpty || c.catalog.search || m.title.toLowerCase().contains(needle))) {
              items.add(m);
            }
            added++;
          }
        }
        _skip = skip + got.length;
        _more = c.catalog.skip && added > 0;
        total = 0; // a catalog doesn't say how many it has
        _page = page;
      } catch (e) {
        if (token != _token) return;
        error = e;
      }
      loading = false;
      reloading = false;
      notifyListeners();
      return;
    }
    try {
      final r = await fetchDiscover(_query, page, search: _search);
      if (token != _token) return;
      if (reset) {
        items.clear();
        _seen.clear();
        generation++;
      }
      for (final m in r.items) {
        if (_seen.add(m.key)) items.add(m);
      }
      if (!reset && _search.trim().isNotEmpty && _query.sort != SortBy.popular) {
        items.sort(_query.compare);
      }
      total = r.total;
      _pages = r.pages;
      _page = page;
    } catch (e) {
      if (token != _token) return;
      error = e;
    }
    loading = false;
    reloading = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _token++;
    super.dispose();
  }
}
