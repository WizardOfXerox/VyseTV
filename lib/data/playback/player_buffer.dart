import 'package:flutter/foundation.dart';

import '../../core/lang.dart';
import '../../core/platform/device_performance.dart';
import '../app_settings.dart';

/// How much of a video the player loads ahead (Settings → Playback → Buffering). Read as a video
/// opens, so a change applies from the next one.
///
/// An LG or Samsung TV's own player decides this itself: there is nothing to set there.
abstract final class PlayerBuffer {
  static const auto = 'auto', small = 'small', large = 'large', max = 'max';
  static const sizes = [auto, small, large, max];

  /// Seconds of video to have before going on after a stop to load. 0: as it was made to be.
  static const waits = [0, 2, 5, 10, 20];

  static String get size => sizes.contains(AppSettings.bufferSize.value) ? AppSettings.bufferSize.value : auto;
  static int get wait => waits.contains(AppSettings.bufferWait.value) ? AppSettings.bufferWait.value : 0;

  static String label(String size) => switch (size) {
    small => tr('Small'),
    large => tr('Large'),
    max => tr('Largest'),
    _ => tr('Automatic'),
  };

  static String note(String size) => switch (size) {
    small => tr('About half a minute ahead. Uses the least memory and data'),
    large => tr('Up to 6 minutes ahead, for a connection that comes and goes'),
    max => tr('Up to 15 minutes ahead. Uses the most memory and data'),
    _ => tr('Up to 3 minutes ahead, as much as this device has memory for'),
  };

  static String waitLabel(int seconds) => seconds == 0 ? tr('Automatic') : tr('{n}s', {'n': seconds});

  /// What mpv is given for [size] and [wait].
  ///
  /// The bytes are left to Android's own core (`vyse-buffer`, DemuxerBudget.kt): it knows the
  /// device's memory, and gives some back when Android runs short. An iPhone, iPad or Apple TV
  /// never gets more bytes than Automatic has: there the system closes an app that takes too much.
  static List<(String, String)> mpv(String size, int wait, {required TargetPlatform platform, int? memory}) {
    final seconds = switch (size) { small => 30, large => 360, max => 900, _ => 180 };
    final android = platform == TargetPlatform.android;
    var mib = switch (size) { small => 100, large => 800, max => 1500, _ => 400 };
    final apple = platform == TargetPlatform.iOS;
    final tight = memory != null && memory < 6 << 30;
    if ((apple || tight) && mib > 400) mib = 400;
    return [
      ('cache', 'yes'),
      ('cache-secs', '$seconds'),
      ('demuxer-readahead-secs', '$seconds'),
      if (android) ('vyse-buffer', size),
      if (!android) ('demuxer-max-bytes', '${mib}MiB'),
      if (!android) ('demuxer-max-back-bytes', size == small ? '48MiB' : '128MiB'), // ~30 s+ behind even at 4K
      ('demuxer-seekable-cache', 'yes'),
      // (Android: a rebuffer waits for 5 s of the video before it goes on, as Media3 does,
      // LoadControlPolicy. mpv's own 1 s made a link that barely keeps up with a 4K stream
      // stop every few seconds. A live stream sets its own, file-local.)
      if (wait > 0) ('cache-pause-wait', '$wait') else if (android) ('cache-pause-wait', '5'),
    ];
  }

  static List<(String, String)> get now => mpv(size, wait, platform: defaultTargetPlatform, memory: DevicePerformance.totalMemBytes);

  /// Media3's word for [size] (LoadControlPolicy.BufferTier).
  static String get media3 => switch (size) { small => 'small', large => 'large', max => 'extra_large', _ => 'auto' };
}

/// Keeps a video that plays faster than normal from running out of what is loaded. At 2x it uses
/// up two seconds of video a second; a connection that loads less than that ran it dry, and the
/// player then stood still for about five seconds (held down for 2x on a phone, 2027-01-01).
/// Shortly before that it goes on at normal speed, and fast again once enough is loaded.
class SpeedGuard {
  bool _easing = false;

  /// Playing at normal speed for now, to let it load.
  bool get easing => _easing;

  /// What to play at: [wanted], or normal speed while too little is [ahead] of the picture.
  /// [left] is what the video still has to play: near its end there is no more to load.
  double rate(double wanted, {required Duration ahead, required Duration left, bool buffering = false}) {
    if (wanted <= 1 || left <= Duration.zero) return _ease(false, wanted);
    final a = ahead.inMilliseconds / 1000 / wanted; // seconds of watching, at that speed
    final atEnd = ahead + const Duration(seconds: 2) >= left;
    if (atEnd && !buffering) return _ease(false, wanted);
    return _ease(buffering || a < (_easing ? 3 : 1.25), wanted);
  }

  double _ease(bool on, double wanted) {
    _easing = on;
    return on ? 1 : wanted;
  }

  void reset() => _easing = false;
}
