// The subtitle put on by itself is the one that suits the video (lib/data/subtitles/
// subtitle_choice.dart), and what came with the video times the rest: in the player itself.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/sources/film_sources/common.dart';
import 'package:vyse_tv/data/sources/film_sources/film_sources.dart';
import 'package:vyse_tv/data/sources/film_sources/source_settings.dart';
import 'package:vyse_tv/data/subtitles/auto_sync.dart' show Span;
import 'package:vyse_tv/data/subtitles/subtitles.dart' show streamSubtitle;

import 'harness.dart';
import 't4_journeys_autosync_test.dart' show delays, filmLines, mkv, retimed, srt;

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.windows);
  });
  final desktop = OnScreens([Screens.desktop]);

  /// When people speak in the film: 5,700 s of a 6,000 s film.
  final film = filmLines(61, until: 5700);
  late FakeRoute route;
  late Map<String, List<Span>> files; // the sites' English files, in their order
  late List<FoundStream> streams;
  final asked = <String>[];

  setUp(() {
    asked.clear();
    debugFilmSources = [FilmSource(id: 'first', name: 'First', note: '', scraper: (_) async => streams)];
    route = Bed.http.route;
    Bed.http.route = (method, uri) {
      if (uri.host == 'files.test') {
        return uri.path.endsWith('.mkv') ? FakeReply(200, mkv(film), type: 'video/x-matroska', ranged: true) : const FakeReply(206, [0, 0, 0, 0], type: 'video/mp4');
      }
      if (uri.host == 'own.test') return FakeReply(200, utf8.encode(srt(film)), type: 'text/plain; charset=utf-8');
      if (uri.host == 'subs.test') {
        final name = uri.pathSegments.last.replaceAll('.srt', '');
        asked.add(name);
        return FakeReply(200, utf8.encode(srt(files[name]!)), type: 'text/plain; charset=utf-8');
      }
      if (uri.host == 'opensubtitles-v3.strem.io') {
        return FakeReply(
          200,
          utf8.encode(json.encode({
            'subtitles': [for (final (i, n) in files.keys.indexed) {'id': '$i', 'lang': 'eng', 'url': 'http://subs.test/${uri.pathSegments.last}/$n.srt', 'movieReleaseName': n}],
          })),
          type: 'application/json',
        );
      }
      return route(method, uri);
    };
    AppSettings.subtitleLanguage.set('English');
  });
  tearDown(() {
    debugFilmSources = null;
    Bed.http.route = route;
    Bed.videoProperties.clear();
  });

  /// The files put on, in order, by the address they came from: the one handed to mpv is named
  /// after it.
  /// (Once each: this mpv lists no tracks, so the player hands it a file again to be sure.)
  List<String> puton(String title) => {
    for (final c in Bed.videoCalls)
      if (c.startsWith('command') && c.contains('sub-add'))
        for (final n in files.keys)
          if (c.contains('${'http://subs.test/$title/$n.srt'.hashCode.toUnsigned(32)}')) n,
  }.toList();

  Future<String> open(WidgetTester t, {bool Function(String title)? until}) async {
    final media = Bed.freshTitle();
    final title = 'tt${7000000 + media.id}.json';
    Bed.videoCalls.clear();
    Bed.audioCalls.clear();
    await Bed.openPlayer(t, media: media);
    await Bed.videoProperty(t, 'duration', 6000.0);
    await Bed.videoProperty(t, 'pause', false);
    await Bed.videoProperty(t, 'paused-for-cache', false);
    for (final at in [1.0, 2.0, 3.0]) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 260)));
      await Bed.videoProperty(t, 'time-pos', at);
    }
    // (files are written to disk and lines fitted away from the screen's thread: real time)
    for (var i = 0; i < 80 && !(until ?? (x) => puton(x).isNotEmpty)(title); i++) {
      await Bed.settle(t, rounds: 2);
      await t.pump(const Duration(milliseconds: 100));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    }
    return title;
  }

  Future<void> close(WidgetTester t) async {
    await Bed.closePlayer(t);
    t.takeException(); // (Continue watching hears of it while the player is taken down: autosync test)
    await t.pump(const Duration(seconds: 31));
  }

  const mp4 = FoundStream(url: 'http://files.test/film.mp4', type: 'mp4');

  testWidgets('the first file in the list runs past the end of the film, the second has no lines: the third, which fits, is the one put on', (t) async {
    streams = const [mp4];
    files = {'too-long': filmLines(62, until: 7400), 'nothing': const [], 'fits': retimed(film, 0, 63)};
    final title = await open(t);
    expect(puton(title), ['fits'], reason: '${Bed.videoCalls.where((c) => c.contains('sub'))}');
    await close(t);
  }, variant: desktop);

  testWidgets('the first five are all for a longer cut: it looks on, and finds the one for this', (t) async {
    streams = const [mp4];
    files = {for (var i = 0; i < 6; i++) 'longer-$i': filmLines(70 + i, until: 7400), 'fits': retimed(film, 0, 63)};
    final title = await open(t);
    expect(puton(title), ['fits']);
    await close(t);
  }, variant: desktop);

  testWidgets('one that fits among the first five: no more than those are asked for', (t) async {
    streams = const [mp4];
    files = {for (var i = 0; i < 12; i++) 'file-$i': retimed(film, 0, 80 + i)};
    final title = await open(t);
    expect(puton(title), ['file-0']);
    expect(asked.toSet(), hasLength(5));
    await close(t);
  }, variant: desktop);

  testWidgets("the stream came with French captions: an English file 2.4 s early is moved by them, with nothing listened to", (t) async {
    streams = [
      FoundStream(url: 'http://files.test/film.mp4', type: 'mp4', subtitles: [streamSubtitle(1, 'First', 'French', 'http://own.test/fr.srt', format: 'srt')]),
    ];
    files = {'early': retimed(film, 2.4, 64)};
    final title = await open(t, until: (_) => delays(Bed.videoCalls, 'setProperty').any((d) => d != 0));
    expect(puton(title), ['early']);
    expect(delays(Bed.videoCalls, 'setProperty').last, closeTo(2.4, .1));
    expect(Bed.audioCalls.where((c) => c.startsWith('mpv_audio_listener')), isEmpty, reason: 'nothing heard by ear');
    await close(t);
  }, variant: desktop);

  testWidgets("the video has subtitles of its own in another language: a file they don't fit is changed for one they do", (t) async {
    streams = const [FoundStream(url: 'http://files.test/film.mkv', type: 'mkv')];
    // (as long as the film, both: nothing but the video's own lines tells them apart)
    files = {'another-film': filmLines(66, until: 5700), 'late': retimed(film, -3, 65)};
    final title = await open(t, until: (x) => puton(x).length > 1 && delays(Bed.videoCalls, 'setProperty').any((d) => d != 0));
    expect(puton(title), ['another-film', 'late']);
    expect(delays(Bed.videoCalls, 'setProperty').last, closeTo(-3, .1));
    await close(t);
  }, variant: desktop);
}
