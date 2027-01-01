import '../../screens/player/player_chrome.dart' show PlayerChapter;
import 'intro_db.dart' show Segment, SegmentKind;

/// Derives skip intervals (intro, recap, credits) directly from embedded container
/// chapters (MKV/MP4/Matroska). Ported from NuvioTV's `ChapterSkipIntervals.kt`.
///
/// Chapter titles are matched strictly to avoid false positives on scene names such as
/// "The Opening" or "Alternate Ending". Post-credits / mid-credits / after-credits
/// chapters are explicitly excluded so post-credits scenes are never skipped.
abstract final class ChapterSkipIntervals {
  static const _minSeconds = 5.0;
  static const _maxSegmentSeconds = 240.0; // 4 min cap for OP / ED / recap
  static const _maxCreditsSeconds = 900.0; // 15 min cap for credits

  static const _songSuffix = r'(\s*[-:|("\u2013\u2014]\s*.*)?';
  static final _openingRe = RegExp('^\\s*(op(ening)?)(\\s*(credits|theme))?\\s*\\d*$_songSuffix\\s*\$', caseSensitive: false);
  static final _endingRe = RegExp('^\\s*(ed|ending)(\\s*(credits|theme))?\\s*\\d*$_songSuffix\\s*\$', caseSensitive: false);
  static final _creditsRe = RegExp(r'^\s*(end|closing)?\s*credits\s*$', caseSensitive: false);
  static final _recapRe = RegExp(r'^\s*(recap|previously(\s+on.*)?)\s*$', caseSensitive: false);
  static final _introRe = RegExp(r'^\s*intro\s*$', caseSensitive: false);
  static final _postCreditsRe = RegExp(r'(post|mid|after)[\s-]credits', caseSensitive: false);

  static List<Segment> fromChapters(List<PlayerChapter> chapters, Duration totalDuration) {
    if (chapters.length < 2 || totalDuration <= Duration.zero) return const [];

    final classified = <_Classified>[];
    for (var i = 0; i < chapters.length; i++) {
      final ch = chapters[i];
      final end = i + 1 < chapters.length ? chapters[i + 1].start : totalDuration;
      classified.add(_Classified(ch.start, end, _classify(ch.title)));
    }

    final hasExplicitOpening = classified.any((c) => c.type == _ChapterType.opening);
    final out = <Segment>[];
    for (final c in classified) {
      var type = c.type;
      if (type == null || type == _ChapterType.postCredits) continue;
      if (type == _ChapterType.intro) {
        if (hasExplicitOpening) continue;
        type = _ChapterType.opening;
      }
      final durSec = (c.end - c.start).inMilliseconds / 1000.0;
      if (durSec < _minSeconds) continue;
      final maxSec = type == _ChapterType.credits ? _maxCreditsSeconds : _maxSegmentSeconds;
      if (durSec > maxSec) continue;
      out.add(Segment(type.kind, c.start, c.end));
    }
    out.sort((a, b) => a.start.compareTo(b.start));
    return out;
  }

  static _ChapterType? _classify(String title) {
    final t = title.trim();
    if (t.isEmpty) return null;
    if (_postCreditsRe.hasMatch(t)) return _ChapterType.postCredits;
    if (_openingRe.hasMatch(t)) return _ChapterType.opening;
    if (_endingRe.hasMatch(t)) return _ChapterType.ending;
    if (_creditsRe.hasMatch(t)) return _ChapterType.credits;
    if (_recapRe.hasMatch(t)) return _ChapterType.recap;
    if (_introRe.hasMatch(t)) return _ChapterType.intro;
    return null;
  }
}

/// Merges API skip segments (TheIntroDB) with embedded container chapter segments.
///
/// For movies, prefers API segments whenever present (to preserve post-credits trimming).
/// For shows/anime, prefers exact container chapter timestamps per [SegmentKind] and
/// fills any missing kinds from the API.
List<Segment> mergeSkipSegments(
  List<Segment> apiSegments,
  List<Segment> chapterSegments, {
  bool isMovie = false,
}) {
  if (chapterSegments.isEmpty) return apiSegments;
  if (apiSegments.isEmpty) return chapterSegments;
  if (isMovie) return apiSegments;

  final byKind = <SegmentKind, Segment>{};
  for (final s in chapterSegments) {
    byKind.putIfAbsent(s.kind, () => s);
  }
  for (final s in apiSegments) {
    byKind.putIfAbsent(s.kind, () => s);
  }
  final out = byKind.values.toList()..sort((a, b) => a.start.compareTo(b.start));
  return out;
}

enum _ChapterType {
  opening(SegmentKind.intro),
  ending(SegmentKind.credits),
  credits(SegmentKind.credits),
  recap(SegmentKind.recap),
  intro(SegmentKind.intro),
  postCredits(SegmentKind.credits);

  const _ChapterType(this.kind);
  final SegmentKind kind;
}

class _Classified {
  const _Classified(this.start, this.end, this.type);
  final Duration start;
  final Duration end;
  final _ChapterType? type;
}
