// Where a subtitle file belongs, from a few seconds of what is said in the film.
//
// Every word heard votes: wherever the file has the same word, it says "the file is off by this
// much". A word the file says once or twice is worth far more than "you" or "the", a word
// followed by the same next word more still, and a word heard over and over (Whisper does that
// over music) no more than once. The right place collects many votes, the wrong ones a stray
// each, so fifteen seconds of plain talk are usually enough, even with a third of the words
// misheard. How far the best place must stand out was set on real films against files of other
// films (test/word_vote_test.dart keeps the rule).
//
// [settle] then moves the answer the last tenths, to where the file's lines start and stop with
// the voices themselves. On three films, 210 pieces of 15 seconds: 180 were clear enough to act
// on alone, all of them right, nine in ten to about a tenth of a second.

import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'auto_sync.dart';
import 'sound_sync.dart' show Heard, spokenLines;
import 'word_sync.dart' show HeardWords, fitByPlaced, plainWord;

/// A subtitle file's words, ready to be looked up: made once for a file.
class FileWords {
  FileWords(List<(double, double, String)> cues) {
    final tag = RegExp(r'<[^>]*>|\{[^}]*\}|\[[^\]]*\]|\([^)]*\)');
    for (final (start, end, text) in cues) {
      final words = [for (final w in splitWords(text.replaceAll(tag, ' '))) w];
      final letters = words.fold(0, (n, w) => n + w.length + 1);
      if (letters == 0) continue;
      // (a long line stays up after its last word: people say about 15 letters a second)
      final said = math.min(end - start, letters / 13);
      var before = 0;
      for (final w in words) {
        (at[w] ??= []).add(count);
        times.add(start + said * before / letters);
        text_.add(w);
        before += w.length + 1;
        count++;
      }
    }
  }

  /// Which words of the file each word is.
  final at = <String, List<int>>{};
  final times = <double>[];
  final text_ = <String>[];
  int count = 0;

  /// What a vote by [w] is worth: 0 for a word said all the time, about 1 for one said once.
  double worth(String w) {
    final n = at[w]?.length ?? 0;
    if (n == 0) return 0;
    final rare = math.log(count / n) / math.log(math.max(count, 2000));
    return rare <= .45 ? 0 : rare * rare;
  }
}

/// [text] in words as compared. Chinese and Japanese have no spaces between them: there, each
/// pair of characters counts as a word.
List<String> splitWords(String text) {
  final out = <String>[];
  for (final piece in text.split(RegExp(r'[\s\-–—…]+'))) {
    final w = plainWord(piece);
    if (w.isEmpty) continue;
    if (!_noSpaces.hasMatch(w)) {
      out.add(w);
      continue;
    }
    if (w.length == 1) out.add(w);
    for (var i = 0; i + 2 <= w.length; i++) {
      out.add(w.substring(i, i + 2));
    }
  }
  return out;
}

final _noSpaces = RegExp(r'[\u3040-\u30ff\u3400-\u9fff\u0e00-\u0e7f]');

/// A stretch's answer: the shift (film time minus file time there), the votes behind it, the
/// most votes anywhere else, and how many different words agree.
class Vote {
  const Vote(this.at, this.shift, this.votes, this.elsewhere, this.words);
  final double at; // film seconds, the middle of the stretch
  final double shift;
  final double votes;
  final double elsewhere;
  final int words;

  /// Sure enough to act on alone.
  bool get sure => words >= 6 && votes >= 5.5 && votes >= elsewhere * 2.1;

  /// Worth something together with another stretch that says the same.
  bool get likely => words >= 3 && votes >= 2.2 && votes >= elsewhere * 1.25;

  @override
  String toString() => '${shift >= 0 ? '+' : ''}${shift.toStringAsFixed(2)}s at ${at.round()}s (${votes.toStringAsFixed(1)} votes from $words words, ${elsewhere.toStringAsFixed(1)} elsewhere)';
}

/// How far off a file may be either way, besides what a frame-rate mix-up adds by [at].
double _reachAt(double at) => 150 + at * .045;

const _step = .1, _spread = .9;

/// Where the words of [h] put the file.
Vote? vote(HeardWords h, FileWords file) {
  final said = <(double, String)>[
    for (final w in h.words)
      for (final p in splitWords(w.text)) (w.start, p),
  ];
  if (said.length < 3 || file.count == 0) return null;
  final times = <String, int>{};
  for (final (_, w) in said) {
    times[w] = (times[w] ?? 0) + 1;
  }
  final middle = (h.start + h.end) / 2, reach = _reachAt(middle);
  final size = (2 * reach / _step).ceil() + 1;
  final all = Float64List(size), one = Float64List(size);
  final found = <(double, double, String)>[]; // shift, worth, word
  final wide = (_spread / _step).round();
  for (final MapEntry(key: w, value: often) in times.entries) {
    final worth = file.worth(w);
    if (worth == 0) continue;
    final touched = <int>[];
    for (var i = 0; i < said.length; i++) {
      if (said[i].$2 != w) continue;
      final next = i + 1 < said.length ? said[i + 1].$2 : null;
      final last = i > 0 ? said[i - 1].$2 : null;
      for (final k in file.at[w]!) {
        final d = said[i].$1 - file.times[k];
        if (d.abs() > reach) continue;
        final run = (next != null && k + 1 < file.count && file.text_[k + 1] == next ? .5 : 0) + (last != null && k > 0 && file.text_[k - 1] == last ? .5 : 0);
        final v = worth * (1 + run) / math.sqrt(often);
        found.add((d, v, w));
        final c = ((d + reach) / _step).round();
        // (a word counts once for a place, by its nearest and best)
        for (var b = math.max(0, c - wide); b <= math.min(size - 1, c + wide); b++) {
          final x = v * (1 - (b - c).abs() / (wide + 1));
          if (one[b] == 0) touched.add(b);
          if (x > one[b]) one[b] = x;
        }
      }
    }
    for (final b in touched) {
      all[b] += one[b];
      one[b] = 0;
    }
  }
  var top = 0;
  for (var b = 1; b < size; b++) {
    if (all[b] > all[top]) top = b;
  }
  if (all[top] <= 0) return null;
  var elsewhere = 0.0;
  for (var b = 0; b < size; b++) {
    if ((b - top).abs() * _step > 2.5 && all[b] > elsewhere) elsewhere = all[b];
  }
  final rough = top * _step - reach;
  final near = [for (final f in found) if ((f.$1 - rough).abs() <= _spread) f]..sort((a, b) => a.$1.compareTo(b.$1));
  // the middle vote, by weight
  final half = near.fold(0.0, (s, f) => s + f.$2) / 2;
  var sum = 0.0, shift = rough;
  for (final f in near) {
    sum += f.$2;
    if (sum >= half) {
      shift = f.$1;
      break;
    }
  }
  return Vote(middle, shift, all[top], elsewhere, {for (final f in near) f.$3}.length);
}

/// [around] moved, by half a second at most (the words are closer than that), to where the file's lines go best with the voices in
/// [h]: how a line starts and ends with the talk. As it was when no place is clearly better.
double settle(Heard h, List<Span> lines, double around, {double speed = 1}) {
  const most = 50; // hundredths
  final n = h.speech.length;
  final here = [
    for (final (a, b) in lines)
      if (b * speed + around > h.start - 3 && a * speed + around < h.end + 3) (a * speed + around - h.start, b * speed + around - h.start),
  ];
  if (here.length < 2 || n < 500) return around;
  // speech so far, so a line's share of it is one subtraction
  final pre = Int32List(n + 1);
  for (var i = 0; i < n; i++) {
    pre[i + 1] = pre[i] + h.speech[i];
  }
  int spoken(int a, int b) => pre[b.clamp(0, n)] - pre[a.clamp(0, n)];
  final score = Float64List(2 * most + 1);
  for (var d = -most; d <= most; d++) {
    var s = 0.0;
    for (final (a, b) in here) {
      final i = (a * 100).round() + d, j = (b * 100).round() + d;
      if (i < 40 || i > n - 40) continue;
      // talk begins with the line: quiet just before it, voices just after
      s += (spoken(i, i + 40) - spoken(i - 40, i)) / 40;
      if (j >= 40 && j <= n - 40) s += .25 * (spoken(j - 40, j) - spoken(j, j + 40)) / 40;
    }
    // (the words' own answer pulls a little)
    score[d + most] = s - .35 * (d / 100).abs() * math.sqrt(here.length);
  }
  var best = most;
  for (var i = 0; i < score.length; i++) {
    if (score[i] > score[best]) best = i;
  }
  return score[best] - score[most] < .3 ? around : around + (best - most) / 100;
}

/// Frame-rate mix-ups a release may have.
const _speeds = [1.0, 25 / 23.976, 23.976 / 25, 24 / 23.976, 23.976 / 24, 25 / 24, 24 / 25];

/// What the stretches heard so far say together: a map once one is sure, or two that say the
/// same are likely; null until then. Stretches that agree make a part; when they slide apart
/// evenly it is the speed that differs.
({SyncMap map, int agree})? together(List<Vote> votes) {
  final good = [for (final v in votes) if (v.likely) v]..sort((a, b) => a.at.compareTo(b.at));
  if (good.isEmpty) return null;
  ({double speed, double shift, List<Vote> votes, double score})? best;
  for (final s in _speeds) {
    for (final a in good) {
      // the file's time for a's moment is at - shift; at speed s the whole file goes there
      final shift = a.at - (a.at - a.shift) * s;
      if (shift.abs() > 150) continue;
      final with_ = [for (final v in good) if ((v.at - (v.at - v.shift) * s - shift).abs() <= .9) v];
      var score = with_.fold(0.0, (n, v) => n + v.votes);
      // another speed only when stretches well apart say so
      if (s != 1) {
        if (with_.length < 2 || (with_.last.at - with_.first.at) * (s - 1).abs() < 1.8) continue;
        score *= .85;
      }
      if (best == null || score > best.score) best = (speed: s, shift: shift, votes: with_, score: score);
    }
  }
  if (best == null) return null;
  final mine = best.votes;
  if (mine.length < 2 && !mine.first.sure) return null;
  final shifts = [for (final v in mine) v.at - (v.at - v.shift) * best.speed]..sort();
  final whole = shifts.length.isOdd ? shifts[shifts.length ~/ 2] : (shifts[shifts.length ~/ 2 - 1] + shifts[shifts.length ~/ 2]) / 2;
  // a sure stretch elsewhere that says otherwise: that part of the film has its own shift
  final parts = <(double, double, double)>[(-1e9, best.speed, whole)];
  for (final v in good) {
    if (!v.sure || mine.contains(v)) continue;
    final own = v.at - (v.at - v.shift) * best.speed;
    final before = [for (final m in mine) if (m.at < v.at) m], after = [for (final m in mine) if (m.at > v.at) m];
    if (before.isNotEmpty && after.isNotEmpty) continue;
    if (after.isEmpty) {
      if ((parts.last.$3 - own).abs() > .4) parts.add(((before.last.at + v.at) / 2, best.speed, own));
    } else if ((parts.first.$3 - own).abs() > .4) {
      parts[0] = ((v.at + after.first.at) / 2, parts.first.$2, parts.first.$3);
      parts.insert(0, (-1e9, best.speed, own));
    }
  }
  return (map: SyncMap(parts), agree: mine.length);
}

/// A stretch heard later on, against the map followed: the shift there at the map's speed, when
/// its words are clear about it and it is within 8 s of the map's own; null otherwise.
Future<double?> checkInBackground(Heard h, List<(double, double, String)> cues, SyncMap m) => Isolate.run(() {
  final (speed, shift) = m.partAt(h.start);
  // (the file as the map has it, so a file at another speed is judged fairly)
  final placed = [for (final (a, b, t) in cues) (a * speed + shift, b * speed + shift, t)];
  final v = voteOn(h, FileWords(placed), spokenLines(placed));
  return v == null || !v.likely || v.shift.abs() > 8 ? null : shift + v.shift;
});

/// Where everything [heard] so far puts the file, away from the screen's thread; with [then],
/// the file those are the lines of only leads to that one (another language's, through one in
/// the film's own). [why] is for the log.
Future<({SyncMap? map, int agree, String why})> placeInBackground(List<Heard> heard, List<(double, double, String)> cues, {List<(double, double, String)>? then}) => Isolate.run(() => place(heard, cues, then: then));

({SyncMap? map, int agree, String why}) place(List<Heard> heard, List<(double, double, String)> cues, {List<(double, double, String)>? then}) {
  final file = FileWords(cues), lines = spokenLines(cues);
  final votes = [for (final h in heard) ?voteOn(h, file, lines)];
  final got = together(votes);
  final why = votes.isEmpty ? 'no words in common' : votes.join('; ');
  if (got == null || then == null) return (map: got?.map, agree: got?.agree ?? 0, why: why);
  final v = fitByPlaced(got.map, cues, then);
  return (map: v.kind == AutoSyncKind.fits ? v.map : null, agree: got.agree, why: 'through a file at ${got.map} ($why); then ${v.why}');
}

Vote? voteOn(Heard h, FileWords file, List<Span> lines) {
  final w = h.words;
  final v = w == null ? null : vote(w, file);
  if (v == null || !v.likely) return v;
  return Vote(v.at, settle(h, lines, v.shift), v.votes, v.elsewhere, v.words);
}
