// How far ahead the player loads, and the guard that keeps a fast video from running dry.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/playback/player_buffer.dart';

void main() {
  Map<String, String> of(String size, {int wait = 0, TargetPlatform on = TargetPlatform.windows, int? memory}) =>
      {for (final (k, v) in PlayerBuffer.mpv(size, wait, platform: on, memory: memory)) k: v};

  test('Automatic is what it was before there was a choice', () {
    expect(of('auto'), {
      'cache': 'yes', 'cache-secs': '180', 'demuxer-readahead-secs': '180', //
      'demuxer-max-bytes': '400MiB', 'demuxer-max-back-bytes': '128MiB', 'demuxer-seekable-cache': 'yes',
    });
    expect(of('auto', on: TargetPlatform.android)['cache-pause-wait'], '5');
  });

  test('Android never gets byte limits from here: its core sets them', () {
    for (final size in PlayerBuffer.sizes) {
      final sent = of(size, on: TargetPlatform.android);
      expect(sent.keys.where((k) => k.contains('bytes')), isEmpty);
      expect(sent['vyse-buffer'], size);
    }
  });

  test('a bigger buffer takes no more memory on an iPhone or a small computer', () {
    expect(of('max')['demuxer-max-bytes'], '1500MiB');
    expect(of('max', on: TargetPlatform.iOS)['demuxer-max-bytes'], '400MiB');
    expect(of('large', memory: 4 << 30)['demuxer-max-bytes'], '400MiB');
    expect(of('small', on: TargetPlatform.iOS)['demuxer-max-bytes'], '100MiB');
  });

  test('the wait after a stop is the one picked', () {
    expect(of('auto').containsKey('cache-pause-wait'), isFalse);
    expect(of('auto', wait: 10)['cache-pause-wait'], '10');
    expect(of('auto', wait: 2, on: TargetPlatform.android)['cache-pause-wait'], '2');
  });

  group('2x', () {
    const hour = Duration(hours: 1);
    Duration s(num v) => Duration(milliseconds: (v * 1000).round());

    test('plays fast while enough is loaded, normally just before it runs out, and fast again', () {
      final g = SpeedGuard();
      expect(g.rate(2, ahead: s(20), left: hour), 2);
      expect(g.rate(2, ahead: s(3), left: hour), 2);
      expect(g.rate(2, ahead: s(2), left: hour), 1);
      expect(g.easing, isTrue);
      expect(g.rate(2, ahead: s(4), left: hour), 1, reason: 'not back and forth');
      expect(g.rate(2, ahead: s(6.5), left: hour), 2);
      expect(g.easing, isFalse);
    });

    test("the video's own end is not running out", () => expect(SpeedGuard().rate(2, ahead: s(1), left: s(1.5)), 2));
    test('stopped to load: normal speed', () => expect(SpeedGuard().rate(2, ahead: s(9), left: hour, buffering: true), 1));
    test('normal and slow speeds are left alone', () {
      expect(SpeedGuard().rate(1, ahead: Duration.zero, left: hour), 1);
      expect(SpeedGuard().rate(.5, ahead: Duration.zero, left: hour), .5);
    });
    test('a live stream has no length: left alone', () => expect(SpeedGuard().rate(1.5, ahead: Duration.zero, left: Duration.zero), 1.5));
  });
}
