// The upscaling presets: what each hands to mpv, what Automatic runs, and how it finds its level.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/mpv/extras/picture_effects.dart';

void main() {
  test('every shader a preset names is in the app', () {
    for (final u in Upscaler.all) {
      for (final f in u.files) {
        expect(File('assets/shaders/$f').existsSync(), isTrue, reason: '${u.id}: $f');
      }
    }
  });

  test('Anime4K upscales, not only restores; high quality restores twice', () {
    int count(Upscaler u, String part) => u.files.where((f) => f.contains(part)).length;
    for (final u in [Upscaler.anime4k, Upscaler.anime4kHq]) {
      expect(count(u, 'Upscale_CNN_x2'), 2, reason: u.id);
      expect(count(u, 'AutoDownscalePre'), 2, reason: u.id);
      expect(u.files.first, contains('Clamp_Highlights'));
    }
    expect(count(Upscaler.anime4k, 'Restore'), 1);
    expect(count(Upscaler.anime4kHq, 'Restore'), 2);
  });

  test('Automatic is for anime only; a picked one is for everything', () {
    expect(Upscaler.running('auto', anime: false), Upscaler.off);
    expect(Upscaler.running('auto', anime: true), Platform.isWindows ? Upscaler.anime4k : Upscaler.off);
    expect(Upscaler.running('anime4k_hq', anime: false), Upscaler.anime4kHq);
    expect(Upscaler.running('none', anime: true), Upscaler.off);
    if (Platform.isWindows) {
      expect(Upscaler.running('auto', anime: true, level: Upscaler.anime4kHq), Upscaler.anime4kHq);
      expect(Upscaler.chosen('artcnn_hq'), Upscaler.artcnn, reason: 'not offered on Windows: the one beside it');
    }
  });

  test('Automatic goes up where there is room, down where frames come late', () {
    Upscaler next(Upscaler level, double? ms, {int dropped = 0, double fps = 24, bool mayRise = true}) =>
        Upscaler.tuned(level, gpuMs: ms, dropped: dropped, fps: fps, mayRise: mayRise);
    expect(next(Upscaler.anime4k, .6), Upscaler.anime4kHq);
    expect(next(Upscaler.anime4k, .6, mayRise: false), Upscaler.anime4k);
    expect(next(Upscaler.anime4k, 3, fps: 60), Upscaler.anime4k, reason: 'no room at 60 frames a second');
    expect(next(Upscaler.anime4k, 8), Upscaler.anime4k);
    expect(next(Upscaler.anime4k, null), Upscaler.anime4k, reason: 'not known: as it is');
    expect(next(Upscaler.anime4k, 30), Upscaler.off);
    expect(next(Upscaler.anime4k, 12, dropped: 20), Upscaler.off);
    expect(next(Upscaler.anime4k, null, dropped: 20), Upscaler.off);
    expect(next(Upscaler.anime4k, .6, dropped: 20), Upscaler.anime4k, reason: 'the chip is idle: the screen is what cannot show them');
    expect(next(Upscaler.anime4kHq, 30), Upscaler.anime4k);
    expect(next(Upscaler.anime4kHq, 12, dropped: 9), Upscaler.anime4k);
    expect(next(Upscaler.anime4kHq, 5, dropped: 1), Upscaler.anime4kHq);
    expect(next(Upscaler.off, .1), Upscaler.off);
  });

  test("the chip's time for a frame is all of mpv's steps together", () {
    expect(PictureEffects.frameCost('{"fresh":[{"desc":"a","avg":1500000},{"desc":"b","avg":500000}],"redraw":[]}'), 2);
    expect(PictureEffects.frameCost('{"fresh":[],"redraw":[]}'), isNull);
    expect(PictureEffects.frameCost(null), isNull);
    expect(PictureEffects.frameCost('no'), isNull);
  });
}
