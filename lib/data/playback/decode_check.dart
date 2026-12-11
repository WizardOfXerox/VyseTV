import 'dart:io' show Platform;

import '../../core/platform/device_channel.dart';
import '../app_settings.dart';
import 'stream_proxy.dart';

/// Whether this device's video decoders can play a stream's qualities, asked of Android (its
/// MediaCodec decoders, as Media3 judges them) before one is played.
///
/// A 4K quality is where TVs differ: many decode 4K HEVC but not 4K H.264 at level 5.1, or AV1
/// not at all. Media3 handed such a quality used to try it anyway, and its failure went on to
/// mpv, which decodes with the same decoders (testers, 2026-11-29: Movy's 4K, H.264 at level 5.1,
/// "shows 4K but won't play it").
///
/// Only qualities bigger than 1080p whose master playlist names their codec and size are asked
/// about. One no decoder here takes at that size is left out; one whose size a decoder takes but
/// whose profile and level none lists is kept and marked (TVs under-report those, and Media3 tries
/// it anyway). Never all of them: when every one would go, the list stays as it was. Anywhere but
/// Android, or when the device can't be asked, nothing changes.
abstract final class DecodeCheck {
  static bool? _hardwareAv1;
  static Future<bool?>? _hardwareAv1Flight;
  static bool? debugHardwareAv1;

  /// Cached hardware AV1 decode capability on Android (`null` when not yet checked or non-Android).
  static bool? get cachedHardwareAv1 => debugHardwareAv1 ?? _hardwareAv1;

  /// Probes whether this Android device has a hardware-accelerated `video/av01` decoder.
  static Future<bool?> hardwareAv1() async {
    if (debugHardwareAv1 != null) return debugHardwareAv1;
    if (_hardwareAv1 != null) return _hardwareAv1;
    if (!Platform.isAndroid) return null;
    return _hardwareAv1Flight ??= () async {
      try {
        final v = await deviceChannel.invokeMethod<bool>('hasHardwareDecoder', {'mime': 'video/av01'});
        _hardwareAv1 = v;
        return v;
      } catch (_) {
        return null;
      }
    }();
  }

  static bool _isAv1(StreamVariant v) => (v.codecs ?? '').toLowerCase().contains('av01');

  /// [all] with the qualities this device can't decode left out, and the doubtful ones marked.
  static Future<List<StreamVariant>> playable(List<StreamVariant> all) async {
    if (!Platform.isAndroid && debugAnswers == null) return all;
    final hwAv1 = await hardwareAv1();
    final filterSoftAv1 = AppSettings.avoidSoftwareAv1.value && hwAv1 == false;
    var list = all;
    if (filterSoftAv1) {
      final nonSoftAv1 = [
        for (final v in all)
          if (!(_isAv1(v) && (v.width >= 1920 || v.height >= 1080 || v.frameRate > 30))) v,
      ];
      if (nonSoftAv1.isNotEmpty) list = nonSoftAv1;
    }
    final asked = [for (final v in list) if (_worthAsking(v)) v];
    if (asked.isEmpty) return list;
    List<String> answers;
    try {
      answers = debugAnswers != null
          ? debugAnswers!(asked)
          : [
              for (final a in await deviceChannel.invokeListMethod<Object?>('videoDecodable', {
                    'variants': [
                      for (final v in asked) {'codecs': v.codecs, 'width': v.width, 'height': v.height, 'frameRate': v.frameRate},
                    ],
                  }) ??
                  const <Object?>[])
                '$a',
            ];
    } catch (_) {
      return list;
    }
    if (answers.length != asked.length) return list;
    final verdict = {for (var i = 0; i < asked.length; i++) asked[i].url: answers[i]};
    final kept = [
      for (final v in list)
        if (verdict[v.url] != 'no') verdict[v.url] == 'level' ? v.doubted() : v,
    ];
    return kept.isEmpty ? list : kept;
  }

  /// Stands in for the device in tests: an answer ("yes", "level", "no", "unknown") per quality.
  static List<String> Function(List<StreamVariant> asked)? debugAnswers;

  static bool _worthAsking(StreamVariant v) =>
      (v.codecs ?? '').trim().isNotEmpty && v.width > 0 && v.height > 0 && (v.width > 2048 || v.height > 1088);
}
