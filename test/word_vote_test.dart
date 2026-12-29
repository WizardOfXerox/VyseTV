import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/subtitles/sound_listener.dart';
import 'package:vyse_tv/data/subtitles/sound_sync.dart';
import 'package:vyse_tv/data/subtitles/word_sync.dart';
import 'package:vyse_tv/data/subtitles/word_vote.dart';

import 'word_sync_test.dart' show hear;

/// A made-up film's lines, its words as unevenly used as in real talk (Zipf's law: a few said
/// all the time, most said once or twice).
List<(double, double, String)> film(int seed) {
  final r = math.Random(seed);
  const letters = 'abcdefghijklmnopqrstuvwxyz';
  String word(int k) => String.fromCharCodes([for (var n = k + 27, i = 0; i < 4; i++, n ~/= 26) letters.codeUnitAt((n * 7 + i * 5) % 26)]) + letters[k % 26];
  final out = <(double, double, String)>[];
  var t = 30.0;
  for (var i = 0; i < 1100; i++) {
    final n = 3 + r.nextInt(7);
    final length = .3 * n + r.nextDouble() * .4;
    out.add((t, t + length, [for (var k = 0; k < n; k++) word((math.exp(r.nextDouble() * math.log(4000)) - 1).floor())].join(' ')));
    t += length + const [.1, .3, .8, 2, 5, 12][r.nextInt(6)];
  }
  return out;
}

/// The lines of [cues] as speech, 100 times a second, in [from]..[to] of the film.
Uint8List voices(List<(double, double, String)> cues, double from, double to, double Function(double) filmAt) {
  final out = Uint8List(((to - from) * 100).round());
  for (final (s, e, _) in cues) {
    for (var i = ((filmAt(s) - from) * 100).round(); i < ((filmAt(e) - from) * 100).round(); i++) {
      if (i >= 0 && i < out.length) out[i] = 1;
    }
  }
  return out;
}

void main() {
  final cues = film(7);

  /// A quarter of a minute from [at], where the made-up film talks.
  Heard piece(List<(double, double, String)> said, double at, double Function(double) filmAt, {int seed = 1}) =>
      Heard(at, voices(said, at, at + 15, filmAt), words: hear(said, at, at + 15, filmAt, seed: seed));

  /// Pieces with plenty of talk, by the file's own clock.
  final busy = [
    for (var t = 100.0; t < 5000; t += 15)
      if (hear(cues, t, t + 15, (c) => c, missed: 0).words.length >= 10) t,
  ];

  test('a quarter of a minute of talk is usually enough, to a quarter of a second, and never points elsewhere', () {
    var right = 0;
    for (final (i, t) in busy.indexed) {
      final p = place([piece(cues, t + 6.4, (c) => c + 6.4, seed: i)], cues);
      if (p.map == null) continue;
      expect(p.map!.filmAt(t), closeTo(t + 6.4, .3), reason: p.why);
      right++;
    }
    expect(right, greaterThan(busy.length ~/ 3), reason: 'of ${busy.length}');
  });

  test("another film's words never move the file", () {
    final other = film(99);
    var sure = 0, asked = 0;
    for (var t = 100.0; t < 5000; t += 15) {
      asked++;
      if (place([piece(other, t, (c) => c, seed: t.round())], cues).map != null) sure++;
    }
    expect(sure, 0, reason: 'of $asked');
  });

  test('two pieces far apart tell another frame rate', () {
    double truth(double c) => c * 25 / 23.976 - 2;
    final a = busy.first, b = busy.last;
    // (as heard on a real film: a second or third piece, when one says too little)
    final p = place([for (final (i, t) in [a, busy[1], busy[busy.length - 2], b].indexed) piece(cues, truth(t), truth, seed: i)], cues);
    expect(p.map, isNotNull, reason: p.why);
    expect(p.map!.parts.single.$2, closeTo(25 / 23.976, 1e-6), reason: '${p.map} ${p.why}');
    expect(p.map!.filmAt(2500), closeTo(truth(2500), .5));
  });

  test('words made up over music count once', () {
    final loop = HeardWords(600, 615, [
      for (var i = 0; i < 30; i++) SpokenWord(600 + i * .5, 600.4 + i * .5, ['going', 'to', 'be', 'the', 'first'][i % 5], .9),
    ], language: 'en');
    expect(vote(loop, FileWords(cues))?.sure ?? false, isFalse);
  });

  test('Japanese and Chinese are compared by pairs of characters, Arabic by words', () {
    expect(splitWords('今日は天気'), ['今日', '日は', 'は天', '天気']);
    expect(splitWords('مرحبا يا صديقي'), hasLength(3));
  });

  test('a stretch is cut into its pieces with talk, the busiest first', () {
    final speech = Uint8List(3000);
    for (var i = 1500; i < 2800; i++) {
      speech[i] = 1;
    }
    for (var i = 0; i < 500; i++) {
      speech[i] = 1;
    }
    final s = Sound(600, Int16List(3000 * 160), speech);
    expect([for (final p in s.pieces()) p.at], [615, 600]);
    expect(Sound(600, Int16List(3000 * 160), Uint8List(3000)).pieces(), isEmpty, reason: 'nobody talks: nothing for Whisper');
    expect(s.pieces().first.samples, hasLength(15 * 16000));
  });

  test('settled on the voices: words half a second off land on the lines', () {
    double truth(double c) => c + 3;
    final t = busy[busy.length ~/ 2] + 3;
    final h = Heard(t, voices(cues, t, t + 15, truth));
    final lines = [for (final c in cues) (c.$1, c.$2)];
    expect(settle(h, lines, 3 + .5), closeTo(3, .1));
    expect(math.max(settle(h, lines, 3 - .4), 0), closeTo(3, .1));
  });
}
