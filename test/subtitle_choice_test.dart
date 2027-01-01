// Which subtitle file is put on by itself (lib/data/subtitles/subtitle_choice.dart): the one that
// suits the video, not the first in the list.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/subtitles/auto_sync.dart' show Span;
import 'package:vyse_tv/data/subtitles/subtitle_choice.dart';
import 'package:vyse_tv/data/subtitles/subtitles.dart';
import 'package:vyse_tv/screens/player/subtitle_sync_panel.dart';

List<Span> talk(int seed, double until) {
  final rnd = math.Random(seed);
  final out = <Span>[];
  var t = 20.0;
  while (t < until) {
    final d = 1 + rnd.nextDouble() * 2.5;
    out.add((t, t + d));
    t += d + const [.1, .2, .4, .8, 1.5, 3, 9][rnd.nextInt(7)];
  }
  return out;
}

List<Span> moved(List<Span> l, double by, {double speed = 1, int seed = 1}) {
  final rnd = math.Random(seed);
  double j() => (rnd.nextDouble() - .5) * .2;
  return [for (final s in l) (s.$1 * speed + by + j(), s.$2 * speed + by + j())];
}

var _n = 0;
SubtitleCandidate file(String release, List<Span> lines) => SubtitleCandidate(subtitleTrack('${_n++}', 'Site', 'en', 'https://subs.test/$_n.srt', release: release), lines);

void main() {
  final film = talk(7, 6300); // the last line at 1:45, a 1:53 film
  const length = 6800.0;
  String first(List<SubtitleCandidate> l, {double? length, bool rough = false, String? name, Set<String> own = const {}, List<Span>? reference}) =>
      rankSubtitles(l, length: length, rough: rough, videoName: name, own: own, reference: reference).first.file.track.release;

  test('a file that runs on past the end of the video is for another cut: the next one', () {
    expect(first([file('longer', talk(3, 7900)), file('fits', film)], length: length), 'fits');
  });

  test('a file that stops half way (the first of two discs), or an episode of something else', () {
    expect(first([file('cd1', film.where((l) => l.$1 < 3200).toList()), file('fits', film)], length: length), 'fits');
  });

  test('only the running time known: a few minutes off is no reason, half the film is', () {
    expect(first([file('first', film), file('second', film)], length: 6600, rough: true), 'first');
    expect(first([file('half', talk(9, 3000)), file('fits', film)], length: 6600, rough: true), 'fits');
  });

  test('of files as long as each other, the one the others agree with', () {
    final l = [file('another film', talk(99, 6300)), file('a', film), file('b', moved(film, 0, seed: 2)), file('c', moved(film, .05, seed: 3))];
    expect(first(l, length: length), 'a');
    expect(first(l), 'a', reason: 'also with no length to go by');
  });

  test('the same file from three sites is one opinion, not three', () {
    final wrong = talk(99, 6300);
    final l = [file('x1', wrong), file('x2', wrong), file('x3', wrong), file('a', film), file('b', moved(film, 0, seed: 2))];
    expect(first(l, length: length), 'a');
  });

  test('the lines for signs and foreign parts only are not a subtitle for the film', () {
    expect(first([file('few', [for (var i = 0; i < film.length; i += 20) film[i]]), file('whole', film)]), 'whole');
    expect(first([file('Film.2020.FORCED', film), file('whole', film)]), 'whole');
  });

  test("captions that came with the stream come first, and files in time with them before the rest", () {
    final own = file('own', film);
    expect(first([file('site', film), own], length: length, own: {own.track.url}), 'own');
    expect(first([file('late', moved(film, 4)), file('in time', moved(film, 0, seed: 5))], length: length, reference: film), 'in time');
  });

  test('captions of the stream that are not for this video do not win by coming with it', () {
    final own = file('own', talk(4, 2000));
    expect(first([own, file('site', film)], length: length, own: {own.track.url}), 'site');
  });

  test("the playing file's name: its own release, then its kind, not another edition", () {
    const name = 'Film.2020.1080p.BluRay.x264-SPARKS.mkv';
    expect(first([file('Film.2020.WEB-DL.NF', film), file('Film.2020.BluRay.x264-SPARKS', film)], name: name), 'Film.2020.BluRay.x264-SPARKS');
    expect(first([file('Film.2020.Extended.BluRay', film), file('Film.2020.BDRip', film)], name: name), 'Film.2020.BDRip');
  });

  test("a signature hours after the last line isn't the end of the film", () {
    expect(first([file('signed', [...film, (11000, 11004)]), file('longer', talk(3, 7900))], length: length), 'signed');
  });

  test('which are looked into first: by name, and files for another cut are known as such', () {
    SubtitleTrack n(String r) => file(r, film).track;
    final l = [n('Film.1986.Special.Edition.BluRay'), n('Film.CAM'), n('Film.1986.BluRay'), n('Film.1986.WEB')];
    expect([for (final t in byName(l)) t.release], ['Film.1986.BluRay', 'Film.1986.WEB', 'Film.1986.Special.Edition.BluRay', 'Film.CAM']);
    expect(byName(l, videoName: 'Film.1986.WEB-DL.mkv').first.release, 'Film.1986.WEB');
    expect(suits(file('longer', talk(3, 7900)), length), isFalse);
    expect(suits(file('fits', film), length), isTrue);
    expect(suits(file('nothing', const []), null), isFalse);
  });

  test('nothing to tell them apart: the first in the list, as before', () {
    expect(first([file('first', film), file('second', film)], length: length), 'first');
    expect(rankSubtitles(const []), isEmpty);
  });

  // VYSE_LIVE_SUBS=1: what the sites really have, the old pick against the new one
  final live = Platform.environment['VYSE_LIVE_SUBS'] == '1';
  for (final (name, id, minutes, season, episode) in [
    ('Inception', 27205, 148, null, null),
    ('The Matrix', 603, 136, null, null),
    ('Interstellar', 157336, 169, null, null),
    ('Blade Runner', 78, 117, null, null),
    ('Aliens', 679, 137, null, null),
    ('Breaking Bad S1E1', 1396, 59, 1, 1),
    ('The Office S3E5', 2316, 22, 3, 5),
    ('Severance S1E2', 95396, 53, 1, 2),
  ]) {
    test('live: $name', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        SharedPreferences.setMockInitialValues({});
        await AppSettings.initialize();
        final all = await fetchSubtitlesFor(id, tv: season != null, season: season, episode: episode);
        final mine = inLanguage(all, 'en').where((t) => !t.translated).toList();
        // (as the player does it: five at a time, three together, more while none is long enough)
        final got = <String, SubtitleCandidate>{};
        final order = byName(mine);
        var files = <SubtitleCandidate>[];
        for (var round = 0; round < 3; round++) {
          final waiting = order.skip(round * 5).take(5).toList();
          await Future.wait([
            for (var n = 0; n < 3; n++)
              () async {
                while (waiting.isNotEmpty) {
                  final t = waiting.removeAt(0);
                  try {
                    got[t.url] = SubtitleCandidate(t, [for (final c in parseCues(await fetchSubtitleContent(t))) (c.start, c.end)]);
                  } catch (e) {
                    // ignore: avoid_print
                    print('   ${t.provider}: $e');
                  }
                }
              }(),
          ]);
          files = [for (final t in order) ?got[t.url]];
          final r = rankSubtitles(files, length: minutes * 60, rough: true);
          if (r.isNotEmpty && suits(r.first.file, minutes * 60, rough: true)) break;
        }
        // ignore: avoid_print
        print('$name ($minutes min): ${mine.length} English files');
        for (final s in rankSubtitles(files, length: minutes * 60, rough: true)) {
          // ignore: avoid_print
          print('  ${s.score.toStringAsFixed(0).padLeft(4)}  was #${mine.indexOf(s.file.track) + 1}  ${s.file.lines.length} lines to ${(s.file.end / 60).toStringAsFixed(1)} min  ${s.file.track.provider} ${s.file.track.release}  (${s.why})');
        }
        expect(files, isNotEmpty);
      }, _Real());
    }, skip: !live, timeout: const Timeout(Duration(seconds: 60)));
  }
}

class _Real extends HttpOverrides {}
