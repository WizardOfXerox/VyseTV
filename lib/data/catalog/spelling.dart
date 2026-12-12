import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../net.dart' show netClient;
import 'tmdb.dart';

/// "Did you mean": a better spelling of what was searched for ("intersteller": interstellar,
/// "narto": naruto), for Search when a search found nothing or next to nothing. Never asked for
/// a search that found what it should, so a normal search is not a moment slower.
///
/// Where the spellings come from (tried live on 2026-12-10 with 26 misspelt films, shows and
/// anime, none of which TMDB's own search found: "intersteller", "breking bad", "narto", "the
/// godfathr", "spidermn", "bleech", "severence"…):
///  1. Google's search suggestions (what drops down under google.com's box) and Wikipedia's own
///     "did you mean", asked at once: public, keyless and quick (about half a second). Google's
///     held the right title every time (first for all but "narto", where "narto drama" came
///     first); Wikipedia's was right whenever it gave one ("the boys" for "the boyz", where
///     Google took the K-pop band), but it turns a burst of requests away (429).
///  2. DuckDuckGo's suggestions, when neither of those answered (blocked, say).
///  3. With no answer from any: TMDB itself, the last letters of the last word left off, keeping
///     a title spelt close to what was typed ("intersteller" finds Interstellar as "interstel").
/// Only the words typed are sent: no account, no cookie, no device. A suggestion only counts
/// when it is spelt close to what was typed ([distance], a few letters at most), so "narto"
/// takes "naruto" from Google's list, not "narto drama".
abstract final class Spelling {
  /// What the spelling services are asked with (a test's stand-in).
  @visibleForTesting
  static http.Client? client;
  static http.Client get _http => client ?? netClient;

  /// How long each service is given (they answer in about half a second).
  static const wait = Duration(milliseconds: 2500);

  static const _agent = {'User-Agent': 'VyseTV (search spelling)', 'Accept': 'application/json'};

  static final _known = <String, Future<List<String>>>{};

  /// Better spellings of [query], the closest first (at most three). Empty: none found, or it is
  /// spelt as well as it can be. Asked once per query a run.
  static Future<List<String>> suggest(String query) {
    final q = query.trim();
    if (norm(q).length < 3) return Future.value(const []);
    return _known[q.toLowerCase()] ??= _suggest(q).then((l) => l, onError: (Object _) => const <String>[]);
  }

  static Future<List<String>> _suggest(String q) async {
    final heard = await Future.wait([_google(q), _wikipedia(q)]);
    var found = rank(q, [...heard[0], ...heard[1]]);
    if (found.isEmpty && heard[0].isEmpty && heard[1].isEmpty) found = rank(q, await _duckDuckGo(q));
    return found;
  }

  /// [suggestions] spelt close to [query] but not the same, closest first (the earlier of two as
  /// close), each once, at most three. One that only adds to what was typed ("hunterxhunter
  /// 1999", "dune part to cast") is another search, not a better spelling: left out.
  static List<String> rank(String query, Iterable<String> suggestions) {
    final nq = norm(query);
    final most = allowed(nq);
    final seen = <String>{};
    final kept = <(String, int, int)>[];
    var i = 0;
    for (final s in suggestions) {
      final t = s.trim();
      final n = norm(t);
      i++;
      if (n.isEmpty || n.startsWith(nq) || !seen.add(n)) continue;
      final d = distance(nq, n);
      if (d <= most) kept.add((t, d, i));
    }
    kept.sort((a, b) => a.$2 != b.$2 ? a.$2.compareTo(b.$2) : a.$3.compareTo(b.$3));
    return [for (final k in kept.take(3)) k.$1];
  }

  /// How many letters a spelling may differ by from [normalized] (what [norm] makes of a
  /// query): one in every four, at least one, at most four.
  static int allowed(String normalized) => (normalized.length / 4).ceil().clamp(1, 4);

  /// [s] in lower case, with only its letters and digits (spaces, dashes and colons gone): how
  /// "Spider-Man", "spider man" and "spiderman" are told apart from a misspelling.
  static String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

  /// The letters to change, add, take away or swap (two side by side) to make [a] into [b]
  /// (optimal string alignment).
  static int distance(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;
    var before = List<int>.filled(b.length + 1, 0);
    var prev = List<int>.generate(b.length + 1, (j) => j);
    var cur = List<int>.filled(b.length + 1, 0);
    for (var i = 1; i <= a.length; i++) {
      cur[0] = i;
      for (var j = 1; j <= b.length; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        var v = math.min(math.min(prev[j] + 1, cur[j - 1] + 1), prev[j - 1] + cost);
        if (i > 1 && j > 1 && a.codeUnitAt(i - 1) == b.codeUnitAt(j - 2) && a.codeUnitAt(i - 2) == b.codeUnitAt(j - 1)) {
          v = math.min(v, before[j - 2] + 1);
        }
        cur[j] = v;
      }
      final spare = before;
      before = prev;
      prev = cur;
      cur = spare;
    }
    return prev[b.length];
  }

  static Future<List<String>> _list(Uri uri, List<String> Function(Object? json) read) async {
    try {
      final res = await _http.get(uri, headers: _agent).timeout(wait);
      if (res.statusCode != 200) return const [];
      return read(jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true)));
    } catch (_) {
      return const [];
    }
  }

  static List<String> _strings(Object? v) => v is List ? [for (final s in v) if (s is String) s] : const [];

  /// Google's suggestions: `["intersteller", ["interstellar", "interstellar cast", …]]`.
  static Future<List<String>> _google(String q) => _list(
    Uri.https('suggestqueries.google.com', '/complete/search', {'client': 'firefox', 'hl': 'en', 'ie': 'utf-8', 'oe': 'utf-8', 'q': q}),
    (j) => j is List && j.length > 1 ? _strings(j[1]) : const [],
  );

  /// Wikipedia's "did you mean" (its search's own suggestion), one or none.
  static Future<List<String>> _wikipedia(String q) => _list(
    Uri.https('en.wikipedia.org', '/w/api.php', {
      'action': 'query',
      'list': 'search',
      'srsearch': q,
      'srinfo': 'suggestion',
      'srprop': '',
      'srlimit': '1',
      'format': 'json',
    }),
    (j) {
      if (j is! Map) return const [];
      final info = (j['query'] as Map?)?['searchinfo'];
      final s = info is Map ? info['suggestion'] : null;
      return s is String && s.isNotEmpty ? [s] : const [];
    },
  );

  /// DuckDuckGo's suggestions, in Google's shape.
  static Future<List<String>> _duckDuckGo(String q) => _list(
    Uri.https('duckduckgo.com', '/ac/', {'type': 'list', 'q': q}),
    (j) => j is List && j.length > 1 ? _strings(j[1]) : const [],
  );

  /// The last resort, with nothing from the services: TMDB asked for [query] with the last two,
  /// three and four letters of its last word left off, for a title spelt close to [query] (the
  /// best known of those). Its name, or null.
  static Future<String?> fromTmdb(String query) async {
    final q = query.trim();
    final words = q.split(RegExp(r'\s+'));
    final nq = norm(q);
    final most = allowed(nq);
    for (final cut in const [2, 3, 4]) {
      final last = words.last;
      if (last.length - cut < 3) break;
      final shorter = [...words.take(words.length - 1), last.substring(0, last.length - cut)].join(' ');
      try {
        final found = await Tmdb.list('/search/multi', query: {'query': shorter, 'include_adult': 'false'}).timeout(wait);
        final close = [
          for (final m in found)
            if (distance(nq, norm(m.title)) <= most) m,
        ]..sort((a, b) => b.voteCount.compareTo(a.voteCount));
        if (close.isNotEmpty) return close.first.title;
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  /// Forgets what was found (tests).
  @visibleForTesting
  static void debugReset() {
    _known.clear();
    client = null;
  }
}
