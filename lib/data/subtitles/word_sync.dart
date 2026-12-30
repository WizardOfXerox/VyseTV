// Subtitle sync by the words spoken in the film (heard by Whisper: whisper_sync.dart). Two ways,
// tried in this order:
//
// - Same language: a pair of words heard one after the other, found one after the other in a
//   line of the file, says where that line belongs. Pairs are far rarer than single words, so
//   most say the same thing: the shift (and frame-rate speed) that the most pairs agree on wins.
//   Each stretch heard gets its own shift as well, so a scene one release has and the other
//   hasn't shows up as two parts. Precise to a tenth of a second or so, and music under the
//   dialogue does no harm.
// - Any language: the words make up phrases (speech with no pause of more than 0.6 s), and the
//   phrases are timed against the file's lines the way the video's own subtitles are
//   (auto_sync.dart's fitSubtitles): only when people start to speak is compared.

import 'dart:isolate';
import 'dart:math' as math;

import 'auto_sync.dart';

/// A word heard in the film: when it starts and ends (film seconds), as it was heard, and how
/// sure the listener was (0..1).
class SpokenWord {
  const SpokenWord(this.start, this.end, this.text, this.sure);
  final double start;
  final double end;
  final String text;
  final double sure;

  @override
  String toString() => '${start.toStringAsFixed(2)} $text';
}

/// A stretch of the film listened to: where it starts and ends (film seconds), and its words.
class HeardWords {
  const HeardWords(this.start, this.end, this.words, {this.language = ''});
  final double start;
  final double end;
  final List<SpokenWord> words;
  final String language;
}

/// Frame-rate mix-ups a release may have (see auto_sync.dart): 1 first.
const _speeds = [1.0, 25 / 23.976, 23.976 / 25, 24 / 23.976, 23.976 / 24, 25 / 24, 24 / 25];

/// How far off a file may be, either way, in seconds.
const _reach = 180.0;

/// Pairs that agree are within this much of each other (word times are good to a few tenths).
const _window = .8;

final _notWord = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

/// A word as compared: lower case, letters and digits only.
String plainWord(String w) => w.toLowerCase().replaceAll(_notWord, '');

List<String> _words(String text) => [
  for (final w in text.replaceAll(RegExp(r'<[^>]*>|\{[^}]*\}'), ' ').split(RegExp(r'\s+')))
    if (plainWord(w).isNotEmpty) plainWord(w),
];

/// Where [cues]' lines belong, by the words heard in [heard]: by the words themselves when
/// they are the file's language, otherwise by when the phrases start.
AutoSyncVerdict fitToWords(List<HeardWords> heard, List<(double, double, String)> cues) {
  final same = _fitByPairs(heard, cues);
  if (same.kind == AutoSyncKind.fits) return same;
  final phrases = fitByPhrases(heard, cues);
  if (phrases.kind == AutoSyncKind.fits) return phrases;
  return AutoSyncVerdict(AutoSyncKind.unclear, why: 'words: ${same.why}; phrases: ${phrases.why}');
}

/// A file in another language than the film's, timed through a [bridge] file in the film's
/// language: the bridge is fitted to the words heard (pairs of words: the only clear way), its
/// lines are put where they belong, all through the film, and [cues] are timed against those
/// lines as against the video's own subtitles (fitSubtitles, the whole film at once). Only the
/// timing of the two files is compared, so any language works.
AutoSyncVerdict fitThroughBridge(List<HeardWords> heard, List<(double, double, String)> bridge, List<(double, double, String)> cues) {
  final b = _fitByPairs(heard, bridge);
  if (b.kind != AutoSyncKind.fits) return AutoSyncVerdict(AutoSyncKind.unclear, why: 'bridge: ${b.why}');
  final v = fitByPlaced(b.map!, bridge, cues);
  return AutoSyncVerdict(v.kind, map: v.map, why: 'bridge ${b.map} (${b.why}); then ${v.why}');
}

/// [cues] timed against the lines of [bridge], which [map] puts where they belong in the film.
AutoSyncVerdict fitByPlaced(SyncMap map, List<(double, double, String)> bridge, List<(double, double, String)> cues) {
  final placed = [for (final (s, e) in _spans(bridge)) (map.filmAt(s), map.filmAt(e))]..sort((x, y) => x.$1.compareTo(y.$1));
  if (placed.isEmpty) return const AutoSyncVerdict(AutoSyncKind.unclear, why: 'bridge: no lines');
  return fitSubtitles(placed, _spans(cues), [(0, placed.last.$2 + 1)], whole: true);
}


/// [fitThroughBridge], away from the screen's thread.
Future<AutoSyncVerdict> fitThroughBridgeInBackground(List<HeardWords> heard, List<(double, double, String)> bridge, List<(double, double, String)> cues) =>
    Isolate.run(() => fitThroughBridge(heard, bridge, cues));

/// The spoken lines of [cues], as fitSubtitles takes them.
List<Span> _spans(List<(double, double, String)> cues) => [
  for (final (s, e, t) in cues)
    if (e > s && _words(t).isNotEmpty) (s, e),
];

/// By when phrases start: any language.
AutoSyncVerdict fitByPhrases(List<HeardWords> heard, List<(double, double, String)> cues) {
  final phrases = <Span>[];
  for (final h in heard) {
    Span? open;
    for (final w in h.words) {
      if (open != null && w.start - open.$2 <= .6) {
        open = (open.$1, math.max(open.$2, w.end));
      } else {
        if (open != null) phrases.add(open);
        open = (w.start, w.end);
      }
    }
    if (open != null) phrases.add(open);
  }
  phrases.sort((a, b) => a.$1.compareTo(b.$1));
  return fitSubtitles(phrases, _spans(cues), [for (final h in heard) (h.start, h.end)]);
}

/// The pairs of the file's words, each at the time of its first word (spread evenly over its
/// line); a pair the file says over and over ("i know", "come on") says nothing about where.
Map<String, List<double>> _pairsOf(List<(double, double, String)> cues) {
  final pairs = <String, List<double>>{};
  for (final (s, e, text) in cues) {
    final w = _words(text);
    for (var k = 0; k + 1 < w.length; k++) {
      (pairs['${w[k]} ${w[k + 1]}'] ??= []).add(s + (e - s) * k / w.length);
    }
  }
  return pairs..removeWhere((_, at) => at.length > 4);
}

/// The shifts that the pairs heard in [h] give, at [speed], within [reach] of [around].
List<double> _shifts(HeardWords h, Map<String, List<double>> pairs, double speed, {double around = 0, double reach = _reach}) {
  final out = <double>[];
  for (var k = 0; k + 1 < h.words.length; k++) {
    final a = plainWord(h.words[k].text), b = plainWord(h.words[k + 1].text);
    if (a.isEmpty || b.isEmpty || (a.length < 2 && b.length < 2)) continue;
    for (final at in pairs['$a $b'] ?? const <double>[]) {
      final d = h.words[k].start - at * speed;
      if ((d - around).abs() <= reach) out.add(d);
    }
  }
  return out..sort();
}

/// The window of [sorted] shifts holding the most, and the most in any window two seconds or
/// more from it.
({List<double> inliers, int elsewhere}) _peak(List<double> sorted) {
  var lo = 0, top = 0, topAt = 0;
  for (var hi = 0; hi < sorted.length; hi++) {
    while (sorted[hi] - sorted[lo] > _window) {
      lo++;
    }
    if (hi - lo + 1 > top) {
      top = hi - lo + 1;
      topAt = lo;
    }
  }
  if (top == 0) return (inliers: const [], elsewhere: 0);
  final inliers = sorted.sublist(topAt, topAt + top);
  final centre = _median(inliers);
  var other = 0;
  lo = 0;
  for (var hi = 0; hi < sorted.length; hi++) {
    while (sorted[hi] - sorted[lo] > _window) {
      lo++;
    }
    if ((sorted[lo] - centre).abs() > 2 && (sorted[hi] - centre).abs() > 2) other = math.max(other, hi - lo + 1);
  }
  return (inliers: inliers, elsewhere: other);
}

/// A stretch's own answer: where its pairs agree, and the pairs that do.
typedef _Local = ({int stretch, double shift, List<double> inliers});

/// By pairs of words: the file's own language. Each stretch finds its own shift (clear when
/// three pairs or more agree on it, at least twice as many as on any other); the speed at which
/// the most stretches agree with each other wins (1 unless another is clearly better), and it
/// fits when two stretches or more agree (one alone when it is all there is, with six pairs).
AutoSyncVerdict _fitByPairs(List<HeardWords> heard, List<(double, double, String)> cues) {
  final pairs = _pairsOf(cues);
  ({double speed, List<_Local> local, int agree, int pairs})? best;
  for (final speed in _speeds) {
    final local = <_Local>[];
    for (var i = 0; i < heard.length; i++) {
      final (:inliers, :elsewhere) = _peak(_shifts(heard[i], pairs, speed));
      if (inliers.length >= 3 && inliers.length >= 2 * elsewhere) local.add((stretch: i, shift: _median(inliers), inliers: inliers));
    }
    if (local.isEmpty) continue;
    // the most stretches that agree with one another, and their pairs
    var agree = 0, agreeing = 0;
    for (final a in local) {
      final with_ = [for (final b in local) if ((b.shift - a.shift).abs() <= .35) b];
      final n = with_.fold(0, (s, b) => s + b.inliers.length);
      if (with_.length > agree || (with_.length == agree && n > agreeing)) {
        agree = with_.length;
        agreeing = n;
      }
    }
    final better = best == null || agree > best.agree || (agree == best.agree && agreeing > best.pairs * (speed == 1 ? 1 : 1.25));
    if (better) best = (speed: speed, local: local, agree: agree, pairs: agreeing);
  }
  if (best == null) return const AutoSyncVerdict(AutoSyncKind.unclear, why: 'no stretch has pairs of words that agree');
  final why = '${best.agree} of ${heard.length} stretches agree (${best.pairs} pairs), speed ${best.speed.toStringAsFixed(4)}';
  final enough = heard.length == 1 ? best.pairs >= 6 : best.agree >= 2 && best.pairs >= 6;
  if (!enough) return AutoSyncVerdict(AutoSyncKind.unclear, why: why);
  return AutoSyncVerdict(AutoSyncKind.fits, map: _parts(best.local, heard, best.speed), why: why);
}

double _median(Iterable<double> xs) {
  final s = xs.toList()..sort();
  return s.length.isOdd ? s[s.length ~/ 2] : (s[s.length ~/ 2 - 1] + s[s.length ~/ 2]) / 2;
}

/// The map: stretches in film order, those that agree (within 0.35 s) one after another
/// joined into a part, a part starting halfway between the last stretch of the part before and
/// its first. A stretch on its own that disagrees with neighbours that agree with each other
/// is let go as a stray, unless six pairs or more say so.
SyncMap _parts(List<_Local> local, List<HeardWords> heard, double speed) {
  final order = [...local]..sort((a, b) => heard[a.stretch].start.compareTo(heard[b.stretch].start));
  final keep = <_Local>[];
  for (var k = 0; k < order.length; k++) {
    final me = order[k];
    final before = k > 0 ? order[k - 1].shift : null, after = k + 1 < order.length ? order[k + 1].shift : null;
    final stray = me.inliers.length < 6 && before != null && after != null && (before - after).abs() <= .35 && (me.shift - before).abs() > .35;
    if (!stray) keep.add(me);
  }
  final parts = <(double, double, double)>[];
  var group = <_Local>[keep.first];
  var from = -1e9;
  void close() => parts.add((from, speed, _median([for (final l in group) ...l.inliers])));
  for (var k = 1; k < keep.length; k++) {
    if ((keep[k].shift - group.last.shift).abs() <= .35) {
      group.add(keep[k]);
      continue;
    }
    close();
    from = (heard[group.last.stretch].end + heard[keep[k].stretch].start) / 2;
    group = [keep[k]];
  }
  close();
  return SyncMap(parts);
}

/// [fitToWords], away from the screen's thread.
Future<AutoSyncVerdict> fitToWordsInBackground(List<HeardWords> heard, List<(double, double, String)> cues) =>
    Isolate.run(() => fitToWords(heard, cues));

/// One stretch heard as the film plays, checked against the map followed: the shift (at the
/// map's speed there) that most pairs of words agree on, within 8 s of the map's own, or null
/// when fewer than four pairs say the same.
double? checkWords(HeardWords h, List<(double, double, String)> cues, SyncMap m) {
  final (speed, expected) = m.partAt(h.start);
  final (:inliers, elsewhere: _) = _peak(_shifts(h, _pairsOf(cues), speed, around: expected, reach: 8));
  return inliers.length < 4 ? null : _median(inliers);
}
