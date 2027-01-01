// Finding a film or an episode in an extension's own catalogue. An extension searches its site by
// words and answers with names, so VyseTV has to tell which of them, if any, is the title you
// opened. A wrong film is worse than none: what can't be told apart is left out.

import 'package:flutter/foundation.dart';

/// What is looked for.
@immutable
class CsWanted {
  const CsWanted({
    required this.titles,
    required this.isTv,
    this.year,
    this.season,
    this.episode,
    this.absolute,
    this.imdb,
    this.tmdb,
    this.anime = false,
  });

  /// From the plugin contract's query (plugins/README.md).
  factory CsWanted.of(Map<String, Object?> q, {int? absolute}) {
    final names = <String>[];
    for (final t in [q['title'], q['originalTitle'], ...(q['titles'] is List ? q['titles'] as List : const [])]) {
      if (t is String && t.trim().isNotEmpty && !names.any((n) => csPlain(n) == csPlain(t))) names.add(t.trim());
    }
    int? n(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}');
    return CsWanted(
      titles: names,
      isTv: q['isTv'] == true,
      year: n(q['year']),
      season: n(q['season']),
      episode: n(q['episode']),
      absolute: absolute,
      imdb: q['imdbId'] is String && (q['imdbId'] as String).startsWith('tt') ? q['imdbId'] as String : null,
      tmdb: n(q['tmdbId']),
      anime: q['isAnime'] == true,
    );
  }

  /// The same as a title of its own for its season, from the query's `ownSeason`; null without one.
  static CsWanted? ownSeason(Map<String, Object?> q) {
    final o = q['ownSeason'];
    if (o is! Map || o['titles'] is! List || o['episode'] is! num) return null;
    final names = <String>{for (final t in o['titles'] as List) if (t is String && t.trim().isNotEmpty) t.trim()};
    if (names.isEmpty) return null;
    int? season;
    final plain = <String>{};
    for (final t in names) {
      final n = CsName.read(t);
      season ??= n.season;
      if (n.season != null) plain.addAll(n.names);
    }
    return CsWanted(
      titles: [...names.take(2), ...plain.take(2), ...names.skip(2), ...plain.skip(2)],
      isTv: true,
      year: o['year'] is num ? (o['year'] as num).toInt() : null,
      season: season ?? 1,
      episode: (o['episode'] as num).toInt(),
      anime: true,
    );
  }

  /// Its names, the best known first: the title, the original one, the others.
  final List<String> titles;
  final bool isTv, anime;
  final int? year, season, episode;

  /// The episode counted straight through every season, when known.
  final int? absolute;
  final String? imdb;
  final int? tmdb;

  /// The words to search with, one after another until something fits: the title, the title without
  /// its punctuation (many sites search for the letters as given), the original title, one more.
  List<String> get searches {
    final out = <String>[];
    void add(String s) {
      final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (t.length > 1 && !out.any((o) => o.toLowerCase() == t.toLowerCase())) out.add(t);
    }

    for (final (i, t) in titles.take(3).indexed) {
      add(t);
      if (i == 0) add(t.replaceAll(RegExp(r"[:;,.!?/\\|–—·…_()\[\]{}«»“”‘’]+|\s-\s"), ' ').replaceAll("'", ''));
    }
    return out.take(4).toList();
  }
}

const _accents = {
  'a': 'àáâãäåāăą', 'c': 'çćĉċč', 'd': 'ďđ', 'e': 'èéêëēĕėęě', 'g': 'ĝğġģ', 'h': 'ĥħ', 'i': 'ìíîïĩīĭįı', 'j': 'ĵ', 'k': 'ķ',
  'l': 'ĺļľŀł', 'n': 'ñńņňŋ', 'o': 'òóôõöøōŏő', 'r': 'ŕŗř', 's': 'śŝşšș', 't': 'ţťŧț', 'u': 'ùúûüũūŭůűų', 'w': 'ŵ', 'y': 'ýÿŷ', 'z': 'źżž',
};
final _fold = {
  for (final e in _accents.entries)
    for (final r in e.value.runes) r: e.key,
};

/// [s] as it is compared: small letters and digits of any script, no accents, "&" read as "and".
String csPlain(String s) {
  final b = StringBuffer();
  for (final r in s.toLowerCase().replaceAll('&', ' and ').replaceAll('ß', 'ss').replaceAll('æ', 'ae').replaceAll('œ', 'oe').runes) {
    b.write(_fold[r] ?? String.fromCharCode(r));
  }
  return b.toString().replaceAll(RegExp(r"['’`ʻ]"), '').replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ').trim();
}

/// A name as a site lists it, taken apart.
@immutable
class CsName {
  const CsName(this.names, {this.year, this.season, this.dub});

  /// [raw] without what sites add to a name: the year, the season, the language, the release.
  factory CsName.read(String raw) {
    var s = raw.trim();
    int? year, season;
    bool? dub;
    // (a year in brackets, or the last word: "1917" and "Blade Runner 2049" are names)
    final y = RegExp(r'[\(\[]\s*((?:19|20)\d{2})(?:\s*[-–]\s*(?:(?:19|20)\d{2})?)?\s*[\)\]]').firstMatch(s);
    if (y != null && y.start > 0) {
      year = int.parse(y[1]!);
      s = '${s.substring(0, y.start)} ${s.substring(y.end)}';
    }
    final low = s.toLowerCase();
    if (RegExp(r'\b(dub|dubbed)\b').hasMatch(low)) {
      dub = true;
    } else if (RegExp(r'\b(sub|subbed)\b').hasMatch(low)) {
      dub = false;
    }
    for (final re in [
      RegExp(r'\bseason\s*0*(\d{1,2})\b', caseSensitive: false),
      RegExp(r'\b(\d{1,2})(?:st|nd|rd|th)\s+season\b', caseSensitive: false),
      RegExp(r'\bs0*(\d{1,2})\b(?!\s*[.&])', caseSensitive: false),
      RegExp(r'\b(?:temporada|saison|staffel|stagione|sezon)\s*0*(\d{1,2})\b', caseSensitive: false),
    ]) {
      final m = re.firstMatch(s);
      if (m == null || m.start == 0) continue;
      season = int.parse(m[1]!);
      s = '${s.substring(0, m.start)} ${s.substring(m.end)}';
      break;
    }
    // everything from the first word of a release on ("… 1080p WEB-DL Hindi")
    final release = RegExp(
      r'[\s\[(|-]+(?:2160p|1080p|720p|480p|4k|uhd|hdr|web-?dl|web-?rip|blu-?ray|hd-?rip|dvd-?rip|hd-?cam|cam-?rip|hdtc|hdts|dual[\s-]audio|multi[\s-]audio|full movie|watch online|free download)\b.*$',
      caseSensitive: false,
    );
    final cut = release.firstMatch(s);
    if (cut != null && cut.start > 0) s = s.substring(0, cut.start);
    // languages and dub marks in brackets, and at the end
    s = s.replaceAll(RegExp(r'[\(\[][^\)\]]*\b(?:dub|dubbed|sub|subbed|hindi|english|tamil|telugu|dual|audio|uncut|uncensored|tv|movie|ona|ova|bd|hd|org|esub|legendado|dublado|vostfr|vf|latino|castellano)\b[^\)\]]*[\)\]]', caseSensitive: false), ' ');
    s = s.replaceFirst(RegExp(r'[\s-]+(?:\(?(?:dub|dubbed|sub|subbed|legendado|dublado|vostfr|vf)\)?)\s*$', caseSensitive: false), '');
    final names = <String>{};
    void add(String n) {
      final p = csPlain(n);
      if (p.isNotEmpty) names.add(p);
    }

    add(s);
    add(s.replaceAll(RegExp(r'[\(\[][^\)\]]*[\)\]]'), ' '));
    // two names in one: "Kimi no Na wa / Your Name"
    for (final part in s.split(RegExp(r'\s+[/|]\s+'))) {
      add(part);
    }
    return CsName(names.toList(), year: year, season: season, dub: dub);
  }

  /// The names it may stand for, compared the way [csPlain] writes them.
  final List<String> names;
  final int? year, season;

  /// It says dubbed (true) or subtitled (false).
  final bool? dub;
}

const _filmTypes = {'Movie', 'AnimeMovie', 'Documentary', 'Torrent'};
const _showTypes = {'TvSeries', 'Cartoon', 'Anime', 'OVA', 'AsianDrama'};
const _otherTypes = {'Live', 'NSFW', 'Music', 'AudioBook', 'Audio', 'Podcast'};

/// A search result that may be the title looked for.
@immutable
class CsCandidate {
  const CsCandidate(this.item, this.name, this.score, {this.unsure = false});
  final Map<String, Object?> item;
  final CsName name;
  final int score;

  /// Its list calls it something else (a show "Movie"), or by a name VyseTV doesn't know.
  final bool unsure;
  String get url => '${item['url']}';
}

/// How surely [item], a search result, is [w]; null when it isn't.
CsCandidate? csJudge(CsWanted w, Map<String, Object?> item) {
  final raw = item['name'], url = item['url'];
  if (raw is! String || url is! String || url.isEmpty) return null;
  final type = item['type'];
  if (_otherTypes.contains(type)) return null;
  // (many extensions call everything they list a film, or a show: it only goes after the others,
  // and what it is shows once it is open)
  final other = w.isTv
      ? _filmTypes.contains(type) && type != 'Torrent'
      : _showTypes.contains(type) && !(w.anime && (type == 'Anime' || type == 'OVA'));
  final n = CsName.read(raw);
  final wanted = [for (final t in w.titles) csPlain(t)];
  var score = 0;
  for (final (i, t) in wanted.indexed) {
    if (t.isEmpty) continue;
    for (final x in n.names) {
      final s = x == t ? 100 - (i > 2 ? 4 : i) : (_bare(x) == _bare(t) && t.length > 6 ? 90 - (i > 2 ? 4 : i) : 0);
      if (s > score) score = s;
    }
  }
  var season = n.season;
  // "Title 2", "Title II": the second season, for a show whose name is otherwise the same
  if (score == 0 && w.isTv && season == null) {
    for (final x in n.names) {
      final m = RegExp(r'^(.+) (\d|ii|iii|iv|v|vi)$').firstMatch(x);
      if (m == null || !wanted.contains(m[1])) continue;
      season = int.tryParse(m[2]!) ?? const {'ii': 2, 'iii': 3, 'iv': 4, 'v': 5, 'vi': 6}[m[2]];
      score = 84;
      break;
    }
  }
  if (score == 0) return null;
  final year = item['year'] is num ? (item['year'] as num).toInt() : n.year;
  if (year != null && w.year != null) {
    final gap = year - w.year!;
    if (!w.isTv) {
      if (gap.abs() > 1) return null;
      score += gap == 0 ? 12 : 4;
    } else if (season == null || season == 1) {
      // (a show's year is its first season's; some sites give its newest one's)
      if (gap < -1) return null;
      score += gap.abs() <= 1 ? 12 : -25;
    }
  }
  if (w.isTv) {
    if (season != null) {
      if (season != w.season) return null; // (a season of its own, and not this one)
      score += 6;
    } else if ((w.season ?? 1) > 1) {
      score -= 3; // (a title for the very season goes first)
    }
  } else if (season != null) {
    return null;
  }
  return CsCandidate(item, CsName(n.names, year: year, season: season, dub: n.dub), other ? score - 40 : score, unsure: other);
}

/// Without the small words that sites drop or add.
String _bare(String s) => s.split(' ').where((x) => !const {'the', 'a', 'an', 'and'}.contains(x)).join(' ');

/// The results that may be [w], the surest first. Two of the same name whose years nobody says
/// can't be told apart by it: [csSame] decides once each is open.
List<CsCandidate> csCandidates(CsWanted w, Iterable<Object?> items) {
  final out = <CsCandidate>[];
  final seen = <String>{};
  for (final i in items) {
    if (i is! Map) continue;
    final c = csJudge(w, i.cast<String, Object?>());
    if (c != null && seen.add(c.url)) out.add(c);
  }
  // (as listed, among equals)
  final order = {for (final (i, c) in out.indexed) c: i};
  out.sort((a, b) => a.score != b.score ? b.score - a.score : order[a]! - order[b]!);
  return out;
}

/// The first results when none goes by a name [w] is known by: a site may list titles in its own
/// language alone. Only the ids say whether one is [w] ([csSameId]), so without any there are none.
List<CsCandidate> csNameless(CsWanted w, Iterable<Object?> items) {
  if (w.imdb == null && w.tmdb == null) return const [];
  final out = <CsCandidate>[];
  for (final i in items) {
    if (i is! Map) continue;
    final item = i.cast<String, Object?>();
    final raw = item['name'], url = item['url'], type = item['type'];
    if (raw is! String || url is! String || url.isEmpty || _otherTypes.contains(type)) continue;
    final n = CsName.read(raw);
    final year = item['year'] is num ? (item['year'] as num).toInt() : n.year;
    if (year != null && w.year != null && (w.isTv ? year < w.year! - 1 : (year - w.year!).abs() > 1)) continue;
    if (w.isTv && n.season != null && n.season != w.season) continue;
    out.add(CsCandidate(item, n, 1, unsure: true));
    if (out.length == 2) break;
  }
  return out;
}

/// Whether the open title [d] is [w] by its ids. Null: it has none of [w]'s.
bool? csSameId(CsWanted w, Map<String, Object?> d) {
  final ids = d['syncIds'] is Map ? d['syncIds'] as Map : const {};
  final imdb = RegExp(r'tt\d+').firstMatch('${ids['imdb'] ?? ''}')?.group(0);
  if (imdb != null && w.imdb != null) return imdb == w.imdb;
  final tmdb = int.tryParse(RegExp(r'\d+').firstMatch('${ids['tmdb'] ?? ''}')?.group(0) ?? '');
  return tmdb != null && w.tmdb != null ? tmdb == w.tmdb : null;
}

/// Whether the open title [d] is [w] after all: by its ids when it has any, else by its year.
/// Null: it doesn't say.
bool? csSame(CsWanted w, CsCandidate c, Map<String, Object?> d) {
  if (csSameId(w, d) case final same?) return same;
  final year = d['year'] is num ? (d['year'] as num).toInt() : null;
  if (year == null || w.year == null) return null;
  final gap = year - w.year!;
  if (!w.isTv) return gap.abs() <= 1;
  if (c.name.season != null && c.name.season! > 1) return gap >= 0 ? null : false;
  return gap.abs() <= 1 ? true : (gap < 0 ? false : null);
}

/// What to play of an open title: the data its links are asked with, and whether it is the dubbed
/// one (null: it doesn't say).
typedef CsPlay = ({String data, bool? dub});

/// What of the open title [d] is [w]: the film, or the episode in each language it comes in.
/// Empty when it has no such episode.
List<CsPlay> csPlays(CsWanted w, CsCandidate c, Map<String, Object?> d) {
  final list = d['episodes'];
  if (list is! List) {
    final data = d['dataUrl'];
    return !w.isTv && data is String && data.isNotEmpty ? [(data: data, dub: c.name.dub)] : const [];
  }
  final eps = [
    for (final e in list)
      if (e is Map && e['data'] is String && (e['data'] as String).isNotEmpty) e.cast<String, Object?>(),
  ];
  if (eps.isEmpty) return const [];
  bool? dubOf(Map<String, Object?> e) => switch (e['dub']) {
    'Dubbed' => true,
    'Subbed' => false,
    _ => c.name.dub,
  };
  List<CsPlay> each(bool Function(Map<String, Object?> e) fits) {
    final by = <bool?, CsPlay>{};
    for (final e in eps) {
      if (fits(e)) by.putIfAbsent(dubOf(e), () => (data: e['data'] as String, dub: dubOf(e)));
    }
    return by.values.toList();
  }

  int? n(Object? v) => v is num ? v.toInt() : null;
  // a film listed as a show of one episode
  if (!w.isTv) return eps.map((e) => n(e['episode']) ?? 1).toSet().length == 1 ? each((_) => true) : const [];
  final s = w.season, ep = w.episode;
  if (s == null || ep == null) return const [];
  final seasons = {for (final e in eps) n(e['season'])};
  final marked = seasons.whereType<int>().where((x) => x > 0).toSet();
  if (c.name.season != null) {
    // a title of its own for this season: its episodes, whatever season it calls them
    if (marked.contains(s)) return each((e) => n(e['season']) == s && n(e['episode']) == ep);
    return marked.length <= 1 ? each((e) => n(e['episode']) == ep) : const [];
  }
  if (marked.contains(s) && (marked.length > 1 || s == 1 || !marked.contains(1))) {
    final found = each((e) => n(e['season']) == s && n(e['episode']) == ep);
    if (found.isNotEmpty) return found;
  }
  if (marked.length > 1) return const [];
  // one list for the whole show
  if (s == 1) return each((e) => (n(e['season']) ?? 1) <= 1 && n(e['episode']) == ep);
  // (a later season in it is there only when it is counted straight through)
  final all = w.absolute;
  return all == null || all == ep ? const [] : each((e) => n(e['episode']) == all);
}
