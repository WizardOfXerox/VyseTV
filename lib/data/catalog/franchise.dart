import 'tmdb.dart';

/// A film's whole series, for its page's Franchise row: every film of its TMDB collection, of
/// the collections that are the same series under another cut ("Halloween (Rob Zombie)"), and
/// the crossovers that bring its characters together with another's ("Freddy vs. Jason"), in
/// the order they came out.
class Franchise {
  const Franchise({required this.name, required this.films, this.crossovers = const {}});

  /// The series' name ("Friday the 13th", the collection's without "Collection").
  final String name;

  /// Every film, in release order; the ones with no date last.
  final List<Media> films;

  /// Keys of the films that came in as crossovers (from outside the collections).
  final Set<String> crossovers;

  /// Where [m] is in [films] (-1: not there).
  int indexOf(Media m) => films.indexWhere((f) => f.key == m.key);
}

/// What the franchise is worked out from: TMDB's, or made-up answers in the tests.
class FranchiseSource {
  const FranchiseSource({required this.collection, required this.searchCollections, required this.searchMovies});

  /// `/collection/{id}`, as TMDB answers it.
  final Future<Map<String, dynamic>> Function(int id) collection;

  /// `/search/collection`: each collection's id and name.
  final Future<List<Map<String, dynamic>>> Function(String query) searchCollections;

  /// `/search/movie`.
  final Future<List<Media>> Function(String query) searchMovies;

  static final tmdb = FranchiseSource(
    collection: (id) => Tmdb.titles('/collection/$id'),
    searchCollections: (q) async => [
      for (final r in ((await Tmdb.get('/search/collection', {'query': q}))['results'] as List?) ?? const [])
        if (r is Map<String, dynamic>) r,
    ],
    searchMovies: (q) => Tmdb.search(q, tv: false),
  );
}

abstract final class Franchises {
  static final _known = <int, Future<Franchise?>>{};

  /// The franchise of the film [d] is the page of: null for a show, an anime, an addon's title,
  /// a film in no collection, or one that is the only film of its series. Worked out once per
  /// collection (its other films' pages share it); a lookup that fails is tried again next time.
  static Future<Franchise?> of(MediaDetails d, {FranchiseSource? source}) {
    final c = d.collection;
    final m = d.media;
    if (c == null || m.isTv || m.anime || m.isAddon) return Future.value();
    final known = _known[c.id];
    if (known != null) return known;
    final f = resolve(c.id, source: source ?? FranchiseSource.tmdb).then((f) => f == null || f.films.length < 2 ? null : f);
    _known[c.id] = f;
    f.then((_) {}, onError: (Object _) {
      _known.remove(c.id);
    });
    return f;
  }

  /// At most this many other collections and crossovers are taken in.
  static const _moreCollections = 3, _maxCrossovers = 6;

  /// A crossover needs this many votes on TMDB: a fan film or a short doesn't make it.
  static const _crossoverVotes = 100;

  static const _animation = 16, _documentary = 99, _tvMovie = 10770;

  /// The franchise of collection [id]: its films, those of the collections with the same name
  /// but for a part in brackets, and crossovers found by name (see [isCrossover]).
  static Future<Franchise?> resolve(int id, {required FranchiseSource source}) async {
    final main = await source.collection(id);
    final parts = _parts(main);
    if (parts.isEmpty) return null;
    final name = baseName('${main['name'] ?? ''}');
    final key = normalize(name);
    final films = <int, Media>{for (final p in parts) p.id: p};

    // the same series under another cut: "Halloween (Rob Zombie) Collection" beside "Halloween
    // Collection", "Planet of the Apes (Reboot)"
    if (key.isNotEmpty) {
      try {
        final found = await source.searchCollections(name);
        final others = [
          for (final c in found)
            if (c['id'] is int && c['id'] != id && normalize(baseName('${c['name'] ?? ''}')) == key) c['id'] as int,
        ].take(_moreCollections);
        final lists = await Future.wait([for (final o in others) source.collection(o).then(_parts, onError: (Object _) => const <Media>[])]);
        for (final l in lists) {
          for (final p in l) {
            films.putIfAbsent(p.id, () => p);
          }
        }
      } catch (_) {
        // (the collection itself is still the franchise)
      }
    }

    // crossovers, looked for by the series' name and by the names its titles keep coming back
    // to ("Jason" in Friday the 13th's, "Freddy" in A Nightmare on Elm Street's)
    final all = films.values.toList();
    final words = recurringWords(all, skip: key.split(' ').toSet());
    final names = [if (key.isNotEmpty) key, ...words.take(2)];
    final genres = {for (final f in all) ...f.genreIds};
    final crossovers = <String>{};
    if (names.isNotEmpty) {
      final queries = [if (name.isNotEmpty) name, ...words.take(2)];
      final lists = await Future.wait([for (final q in queries) source.searchMovies(q).catchError((Object _) => const <Media>[])]);
      for (final l in lists) {
        for (final m in l) {
          if (crossovers.length >= _maxCrossovers) break;
          if (films.containsKey(m.id) || !isCrossover(m, names: names, genres: genres)) continue;
          films[m.id] = m;
          crossovers.add(m.key);
        }
      }
    }
    return Franchise(name: name, films: releaseOrder(films.values), crossovers: crossovers);
  }

  static List<Media> _parts(Map<String, dynamic> collection) => [
    for (final p in (collection['parts'] as List?) ?? const [])
      if (p is Map<String, dynamic> && p['id'] is int && (p['media_type'] == null || p['media_type'] == 'movie')) Media.fromJson(p, tv: false),
  ];

  /// [films] by release date, the earliest first; those with no date last, as they were.
  static List<Media> releaseOrder(Iterable<Media> films) {
    final l = films.indexed.toList();
    l.sort((a, b) {
      final da = a.$2.date, db = b.$2.date;
      if (da.isEmpty != db.isEmpty) return da.isEmpty ? 1 : -1;
      final c = da.compareTo(db);
      return c != 0 ? c : a.$1.compareTo(b.$1);
    });
    return [for (final (_, m) in l) m];
  }

  /// A collection's name without "Collection" and the part in brackets: "Halloween (Rob Zombie)
  /// Collection" is "Halloween".
  static String baseName(String collection) => collection
      .replaceAll(RegExp(r'\s*\([^)]*\)'), '')
      .replaceAll(RegExp(r'\s+(collection|film series|series|trilogy|saga|franchise)\s*$', caseSensitive: false), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// Lower case, letters and digits only, no leading "the", "a" or "an", and no "'s" on a word:
  /// "A Nightmare on Elm Street" is "nightmare on elm street", "Freddy's Dead" "freddy dead".
  static String normalize(String s) {
    final words = s
        .toLowerCase()
        .replaceAll(RegExp(r"['’]s\b"), '')
        .replaceAll(RegExp(r"['’]"), '')
        .split(RegExp(r'[^a-z0-9]+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.length > 1 && const {'the', 'a', 'an'}.contains(words.first)) words.removeAt(0);
    return words.join(' ');
  }

  /// Words a sequel's title carries that say nothing about who is in it.
  static const _plain = {
    'part', 'chapter', 'final', 'last', 'first', 'new', 'return', 'returns', 'revenge', 'rise', 'rises', 'begins',
    'beginning', 'origins', 'legacy', 'resurrection', 'reloaded', 'revolutions', 'again', 'forever', 'story', 'movie',
    'film', 'with', 'from', 'into', 'that', 'this', 'what', 'when', 'where', 'there', 'their', 'more', 'take', 'takes',
    'goes', 'lives', 'day', 'night', 'years', 'later', 'ever', 'after', 'blood', 'dead',
  };

  /// Words that come back in the titles of two or more of [films] (most often first), [skip]
  /// (the series' own name) and words of under four letters, numbers and [_plain] ones aside.
  static List<String> recurringWords(List<Media> films, {Set<String> skip = const {}}) {
    final count = <String, int>{};
    for (final f in films) {
      for (final w in normalize(f.title).split(' ').toSet()) {
        if (w.length < 4 || skip.contains(w) || _plain.contains(w) || RegExp(r'^[0-9]+(st|nd|rd|th)?$').hasMatch(w) || RegExp(r'^[ivxlc]+$').hasMatch(w)) continue;
        count[w] = (count[w] ?? 0) + 1;
      }
    }
    final l = [for (final e in count.entries) if (e.value >= 2) e]..sort((a, b) => b.value.compareTo(a.value));
    return [for (final e in l) e.key];
  }

  static final _versus = RegExp(r'\s(?:vs\.?|versus)\s', caseSensitive: false);

  /// Whether [m] is a crossover of the series [names] are of (its name, and the names its titles
  /// come back to): one side of a "vs" in its title is one of them ("Freddy vs. Jason",
  /// "Alien vs. Predator"), it has a date and enough votes, it shares a genre with the series,
  /// and it is not an animated film, a documentary or a TV film unless the series has those.
  static bool isCrossover(Media m, {required List<String> names, required Set<int> genres}) {
    if (m.date.isEmpty || m.voteCount < _crossoverVotes) return false;
    if (!m.genreIds.any(genres.contains)) return false;
    for (final g in const [_animation, _documentary, _tvMovie]) {
      if (m.genreIds.contains(g) && !genres.contains(g)) return false;
    }
    final sides = m.title.split(_versus);
    if (sides.length < 2) return false;
    for (final side in sides) {
      final s = ' ${normalize(side)} ';
      for (final n in names) {
        if (s.contains(' $n ') || s.contains(' ${n}s ')) return true;
      }
    }
    return false;
  }
}
