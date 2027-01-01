// Pre-play identity guards and post-open runtime plausibility checks to stop wrong movies,
// wrong episodes, trailers, samples, and remake mismatches from auto-playing.

import 'package:flutter/foundation.dart';

@immutable
class StreamMatchVerdict {
  const StreamMatchVerdict({
    this.rejected = false,
    this.reason,
    this.scoreDelta = 0,
  });

  final bool rejected;
  final String? reason;
  final int scoreDelta;
}

@immutable
class EpisodeMarker {
  const EpisodeMarker({
    this.season,
    this.episode,
    this.isSeasonPack = false,
    this.isEpisodic = false,
  });

  final int? season;
  final int? episode;
  final bool isSeasonPack;
  final bool isEpisodic;
}

abstract final class StreamMatch {
  static final _junkRe = RegExp(
    r'(?:^|[\s._\-\[\]()/])(sample|trailer|teaser|promo|extras?|ncop\d*|nced\d*|preview)(?:$|[\s._\-\[\]()/])',
    caseSensitive: false,
  );

  // Release years 1900-2039, avoiding resolution tokens like 2160p / 1080p / x264 / x265.
  static final _yearRe = RegExp(r'(?:^|[\s._\-\[\]()/])(19\d{2}|20[0-3]\d)(?:$|[\s._\-\[\]()/])');

  static final _sxxEyyRe = RegExp(r'(?:^|[\s._\-\[\]()/])S(\d{1,2})[\s._-]*E(\d{1,4})(?:$|[\s._\-\[\]()/a-zA-Z])', caseSensitive: false);
  static final _xNotationRe = RegExp(r'(?:^|[\s._\-\[\]()/])(\d{1,2})x(\d{1,4})(?:$|[\s._\-\[\]()/])', caseSensitive: false);
  static final _epWordRe = RegExp(r'(?:^|[\s._\-\[\]()/])(?:episode|ep\.?)[\s._-]*(\d{1,4})(?:$|[\s._\-\[\]()/])', caseSensitive: false);
  static final _seasonPackRe = RegExp(r'(?:^|[\s._\-\[\]()/])(?:complete[\s._-]*season|season[\s._-]*\d{1,2}(?:[\s._-]*complete)?|S(\d{1,2})(?:[\s._-]*complete)?)(?:$|[\s._\-\[\]()/])', caseSensitive: false);

  static final _noiseTokenRe = RegExp(
    r'\b(2160p|1440p|1080p|720p|480p|360p|4k|uhd|hdr10?\+?|dv|dolby|vision|atmos|web[- ]?dl|webrip|bluray|bdrip|brrip|hdrip|dvdrip|remux|hevc|avc|av1|x264|x265|h264|h265|aac|ac3|eac3|dts|truehd|flac|mp3|multi|dual|audio|subbed|dubbed|sub|dub|eng|english|hin|hindi|jpn|japanese|spa|spanish|fre|french|ger|german|ita|italian|rus|russian|kor|korean|proper|repack|internal|extended|unrated|directors|cut|the|a|an|of|and|in|on|to|for)\b',
    caseSensitive: false,
  );

  static bool hasJunkKeyword(String text) => text.isNotEmpty && _junkRe.hasMatch(text);

  static int? extractYear(String text) {
    if (text.isEmpty) return null;
    final matches = _yearRe.allMatches(text);
    // Prefer the last plausible year token (often right after the title, before codec tags).
    for (final m in matches.toList().reversed) {
      final y = int.tryParse(m.group(1)!);
      if (y != null && y >= 1900 && y <= 2039) return y;
    }
    return null;
  }

  static EpisodeMarker parseEpisodeMarker(String text) {
    if (text.isEmpty) return const EpisodeMarker();
    if (_sxxEyyRe.firstMatch(text) case final m?) {
      return EpisodeMarker(
        season: int.tryParse(m.group(1)!),
        episode: int.tryParse(m.group(2)!),
        isEpisodic: true,
      );
    }
    if (_xNotationRe.firstMatch(text) case final m?) {
      return EpisodeMarker(
        season: int.tryParse(m.group(1)!),
        episode: int.tryParse(m.group(2)!),
        isEpisodic: true,
      );
    }
    if (_epWordRe.firstMatch(text) case final m?) {
      return EpisodeMarker(
        episode: int.tryParse(m.group(1)!),
        isEpisodic: true,
      );
    }
    if (_seasonPackRe.firstMatch(text) case final m?) {
      return EpisodeMarker(
        season: m.group(1) != null ? int.tryParse(m.group(1)!) : null,
        isSeasonPack: true,
        isEpisodic: true,
      );
    }
    return const EpisodeMarker();
  }

  static Set<String> _tokens(String raw) {
    final cleaned = raw
        .toLowerCase()
        .replaceAll(RegExp(r'[\[\](){}._:/\-+,!?&]'), ' ')
        .replaceAll(_yearRe, ' ')
        .replaceAll(_noiseTokenRe, ' ')
        .trim();
    if (cleaned.isEmpty) return const {};
    return {
      for (final p in cleaned.split(RegExp(r'\s+')))
        if (p.length >= 2) p,
    };
  }

  /// Token containment score in `[0.0, 1.0]` comparing [candidate] against [wantedTitles].
  static double titleSimilarity(String candidate, List<String> wantedTitles) {
    final candTokens = _tokens(candidate);
    if (candTokens.isEmpty) return 0.0;
    var best = 0.0;
    for (final w in wantedTitles) {
      final wantTokens = _tokens(w);
      if (wantTokens.isEmpty) continue;
      final hit = wantTokens.where(candTokens.contains).length;
      final score = hit / wantTokens.length;
      if (score > best) best = score;
    }
    return best;
  }

  /// Pre-play identity check for a candidate stream before auto-playing.
  ///
  /// When [trustedIdMatch] is true (e.g., TMDB/IMDb-ID queried built-in or Stremio addon),
  /// year/title mismatches only apply mild score deltas instead of hard-rejecting, while
  /// junk keywords and explicit wrong episodes still reject cleanly.
  static StreamMatchVerdict evaluateCandidate({
    required String candidateText,
    required List<String> wantedTitles,
    required bool isMovie,
    int? wantedYear,
    int? wantedSeason,
    int? wantedEpisode,
    bool trustedIdMatch = false,
    bool allowTrailer = false,
  }) {
    if (!allowTrailer && hasJunkKeyword(candidateText)) {
      return const StreamMatchVerdict(rejected: true, reason: 'sample/trailer/extra', scoreDelta: -100);
    }

    var delta = trustedIdMatch ? 40 : 0;
    final marker = parseEpisodeMarker(candidateText);

    if (isMovie) {
      if (marker.isEpisodic || marker.isSeasonPack) {
        return const StreamMatchVerdict(rejected: true, reason: 'episode/season pack for movie', scoreDelta: -80);
      }
    } else if (wantedEpisode != null) {
      if (marker.episode != null && marker.episode != wantedEpisode) {
        return StreamMatchVerdict(
          rejected: true,
          reason: 'episode mismatch (got E${marker.episode}, want E$wantedEpisode)',
          scoreDelta: -80,
        );
      }
      if (marker.season != null && wantedSeason != null && wantedSeason > 0 && marker.season != wantedSeason) {
        return StreamMatchVerdict(
          rejected: true,
          reason: 'season mismatch (got S${marker.season}, want S$wantedSeason)',
          scoreDelta: -80,
        );
      }
      if (marker.episode == wantedEpisode && (wantedSeason == null || marker.season == null || marker.season == wantedSeason)) {
        delta += 20;
      }
    }

    final candYear = extractYear(candidateText);
    if (wantedYear != null && candYear != null) {
      final diff = (candYear - wantedYear).abs();
      if (diff == 0) {
        delta += 10;
      } else if (diff > 1) {
        if (!trustedIdMatch) {
          return StreamMatchVerdict(
            rejected: true,
            reason: 'year mismatch (got $candYear, want $wantedYear)',
            scoreDelta: -60,
          );
        }
        delta -= 15;
      }
    }

    if (!trustedIdMatch && wantedTitles.isNotEmpty && candidateText.trim().isNotEmpty) {
      final sim = titleSimilarity(candidateText, wantedTitles);
      if (sim >= 0.8) {
        delta += 15;
      } else if (sim < 0.35 && _tokens(candidateText).length >= 3) {
        return const StreamMatchVerdict(rejected: true, reason: 'title mismatch', scoreDelta: -50);
      }
    }

    return StreamMatchVerdict(scoreDelta: delta);
  }

  /// Post-open duration plausibility check once mpv reports [actual].
  /// Returns `true` when plausible (or when no reliable expectation exists).
  static bool isDurationPlausible(
    Duration actual, {
    required int? expectedMinutes,
    required bool isMovie,
    bool isShortOrLive = false,
  }) {
    if (isShortOrLive || expectedMinutes == null || expectedMinutes <= 0 || actual <= Duration.zero) {
      return true;
    }
    final expectedSec = expectedMinutes * 60.0;
    final ratio = actual.inSeconds / expectedSec;
    if (isMovie) return ratio >= 0.55 && ratio <= 1.60;
    return ratio >= 0.40 && ratio <= 2.20;
  }

  /// Given known durations (seconds) across candidate sources, returns indices whose duration
  /// deviates by more than 35% from the median (when at least 3 samples exist and 2+ agree).
  static Set<int> consensusOutliers(List<int> durationsSeconds) {
    final valid = [
      for (var i = 0; i < durationsSeconds.length; i++)
        if (durationsSeconds[i] > 60) (i, durationsSeconds[i]),
    ];
    if (valid.length < 3) return const {};
    final sorted = valid.map((e) => e.$2).toList()..sort();
    final median = sorted[sorted.length ~/ 2].toDouble();
    final agreeing = valid.where((e) => (e.$2 - median).abs() / median <= 0.25).length;
    if (agreeing < 2) return const {};
    return {
      for (final (i, d) in valid)
        if ((d - median).abs() / median > 0.35) i,
    };
  }
}
