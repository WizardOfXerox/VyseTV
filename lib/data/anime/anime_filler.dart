// Seanime-inspired anime filler/recap metadata lookup backed by the public Jikan v4 API
// (https://api.jikan.moe/v4/anime/{malId}/episodes). Cached in memory; fails silently offline.

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../net.dart' show netClient;

@immutable
class AnimeEpisodeFlag {
  const AnimeEpisodeFlag({this.filler = false, this.recap = false});
  final bool filler;
  final bool recap;

  bool get any => filler || recap;
}

abstract final class AnimeFiller {
  static final _cache = <int, Map<int, AnimeEpisodeFlag>>{};

  /// Parses one Jikan `/v4/anime/{id}/episodes` page JSON body into episode flags and whether
  /// another page follows.
  static ({Map<int, AnimeEpisodeFlag> flags, bool hasNextPage}) parseJikanPage(String body) {
    final decoded = json.decode(body);
    if (decoded is! Map) return (flags: const {}, hasNextPage: false);
    final out = <int, AnimeEpisodeFlag>{};
    final data = decoded['data'];
    if (data is List) {
      for (final raw in data) {
        if (raw is! Map) continue;
        final epNum = (raw['mal_id'] as num?)?.toInt();
        if (epNum == null || epNum <= 0) continue;
        final filler = raw['filler'] == true;
        final recap = raw['recap'] == true;
        if (filler || recap) {
          out[epNum] = AnimeEpisodeFlag(filler: filler, recap: recap);
        }
      }
    }
    final pagination = decoded['pagination'];
    final hasNext = pagination is Map && pagination['has_next_page'] == true;
    return (flags: out, hasNextPage: hasNext);
  }

  /// Fetches filler/recap flags for MyAnimeList id [malId] (max [maxPages] pages to stay polite).
  /// Returns an empty map when [malId] is null/invalid or the network call fails.
  static Future<Map<int, AnimeEpisodeFlag>> forMalId(int? malId, {int maxPages = 12}) async {
    if (malId == null || malId <= 0) return const {};
    final cached = _cache[malId];
    if (cached != null) return cached;

    final flags = <int, AnimeEpisodeFlag>{};
    try {
      for (var page = 1; page <= maxPages; page++) {
        final uri = Uri.parse('https://api.jikan.moe/v4/anime/$malId/episodes?page=$page');
        final res = await netClient.get(uri).timeout(const Duration(seconds: 6));
        if (res.statusCode != 200) break;
        final parsed = parseJikanPage(utf8.decode(res.bodyBytes, allowMalformed: true));
        flags.addAll(parsed.flags);
        if (!parsed.hasNextPage) break;
      }
      _cache[malId] = flags;
    } catch (_) {
      return const {};
    }
    return flags;
  }

  @visibleForTesting
  static void clearCache() => _cache.clear();
}
