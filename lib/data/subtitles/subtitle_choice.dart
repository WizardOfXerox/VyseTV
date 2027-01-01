import 'dart:math' as math;

import 'auto_sync.dart' show Span;
import 'subtitles.dart';

/// Which of several subtitle files in your language suits the video best, for the one put on by
/// itself. It used to be the first in the list, whatever it was.
///
/// Judged by what is in the files: whether the lines end where the video does, whether any are
/// missing, whether the files agree with each other on when people speak (one for another film or
/// another cut agrees with none), whether they agree with captions that came with the stream, and
/// what the release name says. Nothing is downloaded here.

/// A file, and when its lines show (its own seconds).
class SubtitleCandidate {
  SubtitleCandidate(this.track, Iterable<Span> lines) : lines = [for (final l in lines) if (l.$2 > l.$1) l]..sort((a, b) => a.$1.compareTo(b.$1));
  final SubtitleTrack track;
  final List<Span> lines;

  /// Where its last line ends. A line or two far behind all the others is somebody's signature,
  /// not the film's.
  late final double end = () {
    if (lines.isEmpty) return 0.0;
    var last = lines.length - 1;
    for (var i = 0; i < 3 && last > 0 && lines[last].$1 - lines[last - 1].$2 > 900; i++) {
      last--;
    }
    return lines[last].$2;
  }();
}

typedef SubtitleScore = ({SubtitleCandidate file, double score, String why});

final _partial = RegExp(r'\b(forced|foreign[ ._-]?parts?|signs?|songs?|commentary)\b', caseSensitive: false);
final _edition = RegExp(r"\b(extended|unrated|uncut|(?:director'?s?|final)[ ._-]?cut|special[ ._-]?edition|theatrical|imax)\b", caseSensitive: false);
final _kinds = {
  'cam': RegExp(r'\b(cam|hdcam|camrip|telesync|hdts|telecine)\b', caseSensitive: false),
  'disc': RegExp(r'\b(blu-?ray|bdrip|brrip|bd|remux|uhd)\b', caseSensitive: false),
  'web': RegExp(r'\b(web|web-?dl|web-?rip|amzn|nf|dsnp|hmax|atvp|hulu)\b', caseSensitive: false),
  'tv': RegExp(r'\b(hdtv|pdtv|dsr)\b', caseSensitive: false),
  'dvd': RegExp(r'\b(dvd|dvdrip|dvdscr)\b', caseSensitive: false),
};

String _words(String name) => name.replaceAll(RegExp(r'[._]'), ' ');
String? _kind(String name) => _kinds.entries.where((k) => k.value.hasMatch(_words(name))).firstOrNull?.key;
String? _group(String name) => RegExp(r'-([A-Za-z0-9]{2,})(?:\[[^\]]*\])?(?:\.[A-Za-z0-9]{2,4})?$').firstMatch(name.trim())?[1]?.toLowerCase();
Set<String> _editions(String name) => {for (final m in _edition.allMatches(_words(name))) m[1]!.toLowerCase().replaceAll(RegExp(r"[^a-z]"), '')};

/// What a file's release [name] says for it, against [videoName] (the file playing, when it has a
/// name: a website's stream has none).
double nameScore(String name, [String? videoName]) {
  final words = _words(name), kind = _kind(name);
  var score = _partial.hasMatch(words) ? -50.0 : 0.0;
  final its = _editions(name);
  if (videoName == null || videoName.isEmpty) return score - (kind == 'cam' ? 10 : 0) - (its.isEmpty ? 0 : 5);
  final want = _kind(videoName), group = _group(videoName), edition = _editions(videoName);
  if (kind != null && want != null) score += kind == want ? 12 : -6;
  if (group != null && RegExp('\\b${RegExp.escape(group)}\\b', caseSensitive: false).hasMatch(words)) score += 20;
  if (edition.difference(its).isNotEmpty || its.difference(edition).isNotEmpty) score -= 15;
  return score;
}

/// [tracks] in the order worth looking into: the names that suit best first, else as they were.
List<SubtitleTrack> byName(List<SubtitleTrack> tracks, {String? videoName, Set<String> own = const {}}) {
  final score = {for (final t in tracks) t: (own.contains(t.url) ? 100 : 0) + nameScore(t.release, videoName)};
  final place = {for (final (i, t) in tracks.indexed) t: i}; // (sort() may swap equals)
  return [...tracks]..sort((a, b) {
    final c = score[b]!.compareTo(score[a]!);
    return c != 0 ? c : place[a]!.compareTo(place[b]!);
  });
}

/// How many of the shorter file's lines start when one of the other's does, 0 to 1. Two files for
/// the same cut share most, also in two languages; unrelated ones about a fifth, by chance.
double startingTogether(List<Span> a, List<Span> b, {double within = .35}) {
  if (a.isEmpty || b.isEmpty) return 0;
  if (a.length > b.length) return startingTogether(b, a, within: within);
  var j = 0, n = 0;
  for (final l in a) {
    while (j < b.length && b[j].$1 < l.$1 - within) {
      j++;
    }
    if (j < b.length && b[j].$1 <= l.$1 + within) n++;
  }
  return n / a.length;
}

/// From this share on two files are taken to be timed for the same cut.
const agreeing = .5;

/// What lines ending at [end] say against a file for a video [length] seconds long. [rough]: the
/// length is the title's running time in minutes, not the video's own.
double lengthPenalty(double end, double length, {bool rough = false}) {
  final over = end - length - (rough ? 240 : 8);
  if (over > 0) return 30 + math.min(50, over / 6);
  // (the credits: seldom over a fifth of it)
  final least = rough ? .72 : .8, share = end / length;
  return share >= least ? 0 : 15 + (least - share) * 200;
}

/// Whether [f] could be for a video [length] seconds long at all: when none of the files looked
/// into is, they are all for another cut, and it is worth looking into more.
bool suits(SubtitleCandidate f, double? length, {bool rough = false}) =>
    f.lines.length >= 20 && (length == null || length <= 300 || lengthPenalty(f.end, length, rough: rough) == 0);

/// [files] with the best first; what the list had first wins between equals.
///
/// [length]: the video's, in seconds, when known ([rough]: only the title's running time).
/// [videoName]: the name of the file playing, when it has one. [own]: links of the files that
/// came with the stream playing. [reference]: the lines of a file that came with it, in any
/// language.
List<SubtitleScore> rankSubtitles(
  List<SubtitleCandidate> files, {
  double? length,
  bool rough = false,
  String? videoName,
  Set<String> own = const {},
  List<Span>? reference,
}) {
  final most = files.fold(0, (m, f) => math.max(m, f.lines.length));
  final out = <SubtitleScore>[];
  for (final (i, f) in files.indexed) {
    final why = <String>[];
    var score = -2.0 * i;
    void add(double by, String what) {
      if (by == 0) return;
      score += by;
      why.add('$what ${by > 0 ? '+' : ''}${by.toStringAsFixed(0)}');
    }

    if (f.lines.isEmpty) add(-200, 'no lines');
    add(nameScore(f.track.release, videoName), 'its name');
    if (f.track.hearingImpaired) add(-3, 'sounds described');
    if (length != null && length > 300 && f.lines.isNotEmpty) {
      add(-lengthPenalty(f.end, length, rough: rough), 'ends at ${f.end.round()}s of ${length.round()}s');
    }
    if (f.lines.length < most * .5) add(-35, '${f.lines.length} lines of $most');
    if (own.contains(f.track.url)) add(30, 'came with the stream');
    if (reference != null && reference.length >= 30 && startingTogether(f.lines, reference) >= agreeing) add(40, "in time with the stream's own");

    // the others that agree with it; the very same file from another site says nothing new
    var agree = 0;
    final counted = <SubtitleCandidate>[];
    for (final o in files) {
      if (identical(o, f) || o.lines.length < 20 || f.lines.length < 20) continue;
      bool same(SubtitleCandidate x) => x.lines.length == o.lines.length && startingTogether(x.lines, o.lines, within: .02) > .98;
      if (same(f) || counted.any(same)) continue;
      if (startingTogether(f.lines, o.lines) >= agreeing) {
        agree++;
        counted.add(o);
      }
    }
    add(math.min(3, agree) * 8, '$agree others agree');
    out.add((file: f, score: score, why: why.join(', ')));
  }
  final place = {for (final (i, s) in out.indexed) s.file: i}; // (sort() may swap equals)
  return out..sort((a, b) {
    final c = b.score.compareTo(a.score);
    return c != 0 ? c : place[a.file]!.compareTo(place[b.file]!);
  });
}
