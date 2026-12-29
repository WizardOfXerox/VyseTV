import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../core/lang.dart';
import '../../core/platform/platform_detector.dart' show PlatformDetector;
import '../app_settings.dart';

/// Which engine plays video on this device (Settings → Playback → Player engine).
///
/// Android TV has two: Media3 (Android's own player, ExoPlayer) and mpv. Media3 is the one used
/// unless you pick mpv. Both draw on a SurfaceView under the interface, and a video Media3 can't
/// play is handed to mpv by itself, at the same spot (the native plugin does that).
///
/// Everywhere else there is only mpv, and nothing here changes anything. (An LG TV has one
/// engine too, the TV's own player: the player factory picks it by itself, and the menus ask
/// the player what it is. There is no choice to offer there, so [offered] stays false.)
///
/// A few things only mpv can do (upscaling, ambient lighting, the 5.1 channel limit, some of the
/// subtitle look). Menus and Settings ask [isMedia3] and leave those out while it is the engine;
/// they are back when you switch to mpv.
abstract final class PlayerEngine {
  static const media3 = 'media3';
  static const mpv = 'mpv';

  /// Whether this device has the choice: an Android TV.
  static bool get offered => debugOffered ?? (!kIsWeb && Platform.isAndroid && PlatformDetector.isTV());

  /// Tests run on a PC: this stands in for "an Android TV" (with Player.debugExoOnAnyPlatform).
  @visibleForTesting
  static bool? debugOffered;

  /// The engine in use. Nothing chosen yet: Media3 where it is offered.
  static String get current {
    if (!offered) return mpv;
    return AppSettings.playerEngine.value == mpv ? mpv : media3;
  }

  static bool get isMedia3 => current == media3;

  static void choose(String engine) => AppSettings.playerEngine.set(engine == mpv ? mpv : media3);

  /// Whether Media3 hands a video it can't play to mpv, which carries on from the same spot. Off,
  /// the video is said not to play, and you pick another source. (On unless turned off: a TV that
  /// can't decode a stream's Dolby Vision plays it this way.)
  static bool get handOver => AppSettings.mpvHandOver.value;

  static void chooseHandOver(bool on) => AppSettings.mpvHandOver.set(on);

  /// How Media3 decodes video (Settings > Playback > Video decoding): [decodeAuto], the TV's own
  /// decoders and FFmpeg in the app for a video they can't decode (10-bit H.264, VC-1, AV1 on a
  /// TV without it), up to 1080p; [decodeHardware], the TV's decoders only (then mpv); or
  /// [decodeSoftware], FFmpeg for every video it can decode (for a TV whose decoders show a
  /// black or broken picture; slow at 4K). Applies from the next video.
  static const decodeAuto = 'auto';
  static const decodeHardware = 'hardware';
  static const decodeSoftware = 'software';
  static const decodings = [decodeAuto, decodeHardware, decodeSoftware];

  static String get videoDecoding {
    final v = AppSettings.videoDecoding.value;
    return decodings.contains(v) ? v : decodeAuto;
  }

  static void chooseVideoDecoding(String mode) => AppSettings.videoDecoding.set(decodings.contains(mode) ? mode : decodeAuto);

  static String decodingLabel(String mode) => switch (mode) {
    decodeHardware => tr('Hardware'),
    decodeSoftware => tr('Software'),
    _ => tr('Automatic'),
  };

  static String decodingNote(String mode) => switch (mode) {
    decodeHardware => tr("The TV's own decoders only. A video they can't play goes to mpv"),
    decodeSoftware => tr("Every video decoded in the app (FFmpeg). For a TV whose decoders show a black or broken picture. Slow at 4K"),
    _ => tr("The TV's own decoders, and FFmpeg in the app for a video they can't play, up to 1080p"),
  };

  /// Tells when the choice changes.
  static Listenable get changes => AppSettings.playerEngine;

  /// Whether a player that fills the screen should be a Media3 one. Video in a tile (a
  /// watch-party room, the Live TV browser's preview) stays on mpv: only its side can place the
  /// picture in a rectangle.
  static bool get forFullScreen => isMedia3;

  /// What the player says when Media3 gives a video to mpv: which part of it Media3 could not
  /// play, so that "it said it can't play this one" from a TV tells what happened there. [why]
  /// is the player's own account of it (Player.handOver).
  static String handOverNote(({String kind, String reason})? why) {
    final codecs = _codecs(why?.reason ?? '');
    final named = codecs.isEmpty ? '' : ' (${codecs.join(', ')})';
    return switch (why?.kind) {
      'audio' => tr("Media3 can't play this sound{named} · using mpv", {'named': named}),
      'video' => tr("Media3 can't play this picture{named} · using mpv", {'named': named}),
      // (a picture bigger than 1080p the decoder refused, with no smaller quality to go to)
      'video-too-big' => tr("This TV's decoder refused a picture this big{named} · trying mpv", {'named': named}),
      // not about Media3 at all: the address stopped sending. mpv asks for it again.
      'stream' => tr('The stream stalled on Media3 · trying mpv'),
      'format' => tr("Media3 can't read this file · using mpv"),
      'stuck' => tr('Media3 got stuck · using mpv'),
      _ => tr("Media3 can't play this one · using mpv"),
    };
  }

  static const _codecNames = {
    'audio/true-hd': 'TrueHD',
    'audio/vnd.dts': 'DTS',
    'audio/vnd.dts.hd': 'DTS-HD',
    'audio/vnd.dts.hd;profile=lbr': 'DTS Express',
    'audio/vnd.dts.uhd;profile=p2': 'DTS:X',
    'audio/ac3': 'Dolby Digital',
    'audio/eac3': 'Dolby Digital Plus',
    'audio/eac3-joc': 'Dolby Atmos',
    'audio/ac4': 'AC-4',
    'audio/mp4a-latm': 'AAC',
    'audio/mpeg': 'MP3',
    'audio/mpeg-l2': 'MP2',
    'audio/flac': 'FLAC',
    'audio/opus': 'Opus',
    'audio/vorbis': 'Vorbis',
    'audio/alac': 'ALAC',
    'audio/raw': 'PCM',
    'video/hevc': 'HEVC',
    'video/avc': 'H.264',
    'video/dolby-vision': 'Dolby Vision',
    'video/av01': 'AV1',
    'video/x-vnd.on2.vp9': 'VP9',
    'video/x-vnd.on2.vp8': 'VP8',
    'video/mpeg2': 'MPEG-2',
    'video/mp4v-es': 'MPEG-4',
    'video/wvc1': 'VC-1',
  };

  /// The codecs the plugin named ("... (audio/true-hd, audio/ac3)"), in plain names; ones with
  /// no plain name are left out, and at most two are said.
  static List<String> codecsIn(String reason) => _codecs(reason);

  static List<String> _codecs(String reason) {
    final out = <String>[];
    for (final m in RegExp(r'(?:audio|video)/[A-Za-z0-9.+\-]+(?:;profile=[a-z0-9]+)?').allMatches(reason)) {
      final name = _codecNames[m[0]!.toLowerCase()];
      if (name != null && !out.contains(name)) out.add(name);
    }
    return out.take(2).toList();
  }
}
