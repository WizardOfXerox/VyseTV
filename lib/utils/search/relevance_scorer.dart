import '../../data/catalog/search_aliases.dart';
import '../../data/catalog/spelling.dart';

/// Advanced relevance scoring utility for search results.
/// Supports fandom abbreviation aliases (`aot`, `jjk`, `lotm`, `orv`, etc.) and
/// Damerau-Levenshtein typo tolerance via [Spelling.distance].
class RelevanceScorer {
  /// Calculate a numeric relevance score for a [title] given a search [query].
  /// Higher score means higher relevance.
  static double score({required String title, required String query}) {
    final cleanTitle = _normalize(title);
    final cleanQuery = _normalize(query);

    if (cleanTitle.isEmpty || cleanQuery.isEmpty) return 0.0;

    var best = _scoreSingle(cleanTitle, cleanQuery);
    for (final alias in SearchAliases.expand(query).skip(1)) {
      final candidate = _scoreSingle(cleanTitle, _normalize(alias));
      if (candidate * 0.96 > best) best = candidate * 0.96;
    }

    // Typo-tolerant boost for close full-title matches when exact/token scoring was weak.
    if (best < 500.0 && cleanQuery.length >= 4) {
      final nq = Spelling.norm(cleanQuery);
      final nt = Spelling.norm(cleanTitle);
      final allowed = Spelling.allowed(nq);
      final d = Spelling.distance(nq, nt);
      if (d > 0 && d <= allowed) {
        best = best < (1800.0 - d * 250.0) ? (1800.0 - d * 250.0) : best;
      }
    }
    return best;
  }

  static double _scoreSingle(String cleanTitle, String cleanQuery) {
    final strippedTitle = _stripArticles(cleanTitle);
    final strippedQuery = _stripArticles(cleanQuery);

    // 1. Exact Match (with or without leading "the/a/an")
    if (cleanTitle == cleanQuery || strippedTitle == strippedQuery) {
      return 10000.0;
    }

    double totalScore = 0.0;

    // 2. Direct Substring Match of FULL QUERY (e.g. "vampire diaries" inside title)
    if (cleanTitle.contains(cleanQuery) || strippedTitle.contains(strippedQuery)) {
      totalScore += 5000.0;
    }

    // 3. Prefix Match of FULL QUERY
    if (cleanTitle.startsWith(cleanQuery) || strippedTitle.startsWith(strippedQuery)) {
      totalScore += 3000.0;
    }

    // 4. Word Token Matching
    final queryTokens = cleanQuery.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    final titleTokens = cleanTitle.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toSet();

    if (queryTokens.isNotEmpty) {
      int matchedCount = 0;

      for (int i = 0; i < queryTokens.length; i++) {
        final qToken = queryTokens[i];
        if (titleTokens.contains(qToken)) {
          matchedCount++;
        } else {
          // Substring token match or 1-edit typo on longer tokens.
          final isPartialMatch = titleTokens.any((t) =>
              t.contains(qToken) ||
              qToken.contains(t) ||
              (qToken.length >= 4 && t.length >= 4 && Spelling.distance(qToken, t) <= 1));
          if (isPartialMatch) {
            matchedCount++;
          }
        }
      }

      final tokenMatchRatio = matchedCount / queryTokens.length;

      // CRITICAL: If multi-word query and NOT all query tokens matched, severely cap score
      if (queryTokens.length > 1 && tokenMatchRatio < 1.0) {
        totalScore = (totalScore + (tokenMatchRatio * 200.0)) * 0.1;
      } else {
        totalScore += tokenMatchRatio * 1000.0;
        if (tokenMatchRatio == 1.0) {
          totalScore += 2000.0; // Huge bonus when ALL search terms exist in title
        }
      }
    }

    return totalScore;
  }

  static String _stripArticles(String s) {
    return s.replaceAll(RegExp(r'^(?:the|a|an)\s+', caseSensitive: false), '').trim();
  }

  static String _normalize(String input) {
    return input
        .toLowerCase()
        .replaceAll(RegExp(r'[^\w\s]'), '') // Remove punctuation
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }
}
