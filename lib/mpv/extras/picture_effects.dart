// VyseTV: picture effects for the mpv player — upscaling shaders and
// ambient lighting. Shader chains and the ambient-lighting shader generator are
// from upstream (GPL-3.0: shader_asset_loader.dart,
// shader_service.dart, ambient_lighting_service.dart). The shader files in
// assets/shaders are MIT (Anime4K by bloc97; ArtCNN by Joao Chrisostomo and
// Kacper Michajłow; NVIDIA Image Scaling).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../../core/platform/platform_detector.dart';
import '../player/player.dart';

/// An upscaling preset: mpv GLSL shaders run in order on every frame.
class Upscaler {
  const Upscaler(this.id, this.label, this.detail, this.files);
  final String id;
  final String label;
  final String detail;
  final List<String> files; // under assets/shaders/

  bool get isOff => files.isEmpty;

  static const off = Upscaler('none', 'Off', "mpv's own scaling", []);
  static const nvscaler = Upscaler('nvscaler', 'NVIDIA Image Scaling', 'Sharper upscale · light on the GPU', ['nvscaler/NVScaler.glsl']);

  /// Anime4K for anime and nothing for the rest, as strong as the device keeps up with: see
  /// [running] and [tuned].
  static const auto = Upscaler('auto', 'Automatic', 'Anime4K for anime, as strong as this PC keeps smooth', []);

  // (the one that comes closest to the original on filmed footage, where Anime4K is the
  // furthest from it. Not its "DS" files: they smooth fine detail away)
  static const artcnn = Upscaler('artcnn', 'ArtCNN', 'Films, TV and anime · true to the original', ['artcnn/ArtCNN_C4F16.glsl']);
  static const artcnnHq = Upscaler('artcnn_hq', 'ArtCNN · high quality', 'Films, TV and anime · needs a strong GPU', ['artcnn/ArtCNN_C4F32.glsl']);

  // Anime4K's own "Mode A" (restore, then twice the size, down to what the screen needs, and
  // twice again where that is not enough) and "Mode A+A", which restores a second time.
  static const anime4k = Upscaler('anime4k', 'Anime4K', 'Anime · restores lines', [
    'anime4k/Anime4K_Clamp_Highlights.glsl',
    'anime4k/Anime4K_Restore_CNN_M.glsl',
    'anime4k/Anime4K_Upscale_CNN_x2_M.glsl',
    'anime4k/Anime4K_AutoDownscalePre_x2.glsl',
    'anime4k/Anime4K_AutoDownscalePre_x4.glsl',
    'anime4k/Anime4K_Upscale_CNN_x2_S.glsl',
  ]);
  static const anime4kHq = Upscaler('anime4k_hq', 'Anime4K · high quality', 'Anime · needs a strong GPU', [
    'anime4k/Anime4K_Clamp_Highlights.glsl',
    'anime4k/Anime4K_Restore_CNN_VL.glsl',
    'anime4k/Anime4K_Upscale_CNN_x2_VL.glsl',
    'anime4k/Anime4K_Restore_CNN_M.glsl',
    'anime4k/Anime4K_AutoDownscalePre_x2.glsl',
    'anime4k/Anime4K_AutoDownscalePre_x4.glsl',
    'anime4k/Anime4K_Upscale_CNN_x2_M.glsl',
  ]);

  static const all = [off, auto, nvscaler, artcnn, artcnnHq, anime4k, anime4kHq];

  bool get isAnime4K => this == anime4k || this == anime4kHq;

  static Upscaler byId(String id) => all.firstWhere((u) => u.id == id, orElse: () => off);

  /// What this device offers. A TV gets Off and NVIDIA Image Scaling only: on a TV's graphics
  /// chip the neural ones lagged, shook the picture or crashed the app (Anime4K's high quality
  /// did), while NVIDIA's ran smoothly (testers, 2026-11-17). Desktops keep them all.
  /// Automatic is for Windows, where it was measured. Windows has no ArtCNN · high quality:
  /// Direct3D took over a minute to prepare it, with the picture standing still.
  static List<Upscaler> get offered => TvDetectionService.isTVSync()
      ? const [off, nvscaler]
      : Platform.isWindows
          ? const [off, auto, nvscaler, artcnn, anime4k, anime4kHq]
          : const [off, nvscaler, artcnn, artcnnHq, anime4k, anime4kHq];

  /// The upscaler [id] stands for here: one this device does not offer (picked before a TV
  /// stopped offering it, or a setting carried over) is Off.
  static Upscaler chosen(String id) {
    final u = byId(id), here = offered;
    if (u == artcnnHq && !here.contains(u) && here.contains(artcnn)) return artcnn;
    return here.contains(u) ? u : off;
  }

  /// What runs for the setting [id]: itself, and for Automatic the Anime4K this device keeps up
  /// with ([level], see [tuned]) on anime and nothing on the rest.
  static Upscaler running(String id, {required bool anime, Upscaler level = anime4k}) {
    final u = chosen(id);
    return u == auto ? (anime ? level : off) : u;
  }

  /// Automatic's next level, from how the last seconds went at [level]: the graphics chip's time
  /// for one frame in milliseconds (null: mpv does not say) and the frames it was too late for.
  /// High quality takes up to six times as long, and is to leave half of the time free.
  static Upscaler tuned(Upscaler level, {required double? gpuMs, required int dropped, required double fps, required bool mayRise}) {
    if (level.isOff) return level;
    final frame = 1000 / (fps > 0 ? fps : 24);
    // (late frames with the chip mostly idle are not its doing: a 60 fps video on a 30 Hz screen)
    final tooLate = dropped >= 8 && (gpuMs == null || gpuMs > frame * .2);
    if (tooLate || (gpuMs != null && gpuMs > frame * .6)) return level == anime4kHq ? anime4k : off;
    if (level == anime4k && mayRise && dropped == 0 && gpuMs != null && gpuMs > 0 && gpuMs * 6 < frame * .5) return anime4kHq;
    return level;
  }
}

/// How the glow in the black bars looks (Settings > Appearance > Ambient light): how bright, rich
/// and soft (1: as it comes), how much it fades toward the edge of the screen (0 to 1), and a
/// colour in it with how much of it there is.
class BarGlow {
  const BarGlow({this.power = 1, this.rich = 1, this.soft = 1, this.fade = 0, this.colour, this.amount = 0});
  final double power, rich, soft, fade, amount;

  /// Red, green and blue, 0 to 1.
  final (double, double, double)? colour;

  String get key => [power, rich, soft, fade, if (colour case (final r, final g, final b)) ...[r, g, b, amount]].map((v) => (v * 1000).round()).join('_');
}

/// Applies an [Upscaler] and ambient lighting to one player. Calls are queued, so a quick
/// series of changes always lands in order.
class PictureEffects {
  PictureEffects(this._player);
  final Player _player;

  Future<void> _queue = Future.value();
  bool _ambientOn = false;

  /// What mpv was last given: the upscaler, and the picture's shape when ambient lighting is
  /// on. A call that would give it the same again does nothing. (Android's player moves the
  /// picture between the video plane and the GPU renderer whenever the shader list goes empty
  /// or stops being empty, and the picture jumps each time. The player page calls this every
  /// time mpv reports the picture's size, which it does again whenever a source opens, as
  /// switching to another language's server does: with an upscaler on, the picture shook.)
  String? _applied;
  Upscaler? _appliedUpscaler;

  /// What runs now (off on HDR, whatever was asked for, where the upscaler is made for SDR).
  Upscaler get running => _appliedUpscaler ?? Upscaler.off;

  /// mpv's own "sigmoid-upscaling", while Anime4K has it off.
  String? _sigmoid;

  /// The graphics chip's time for a frame in milliseconds, all steps together, and the frames
  /// dropped since the video opened. Null where mpv does not say.
  Future<({double? gpuMs, int? dropped})> load() async {
    return (gpuMs: frameCost(await _safeGet('vo-passes')), dropped: int.tryParse(await _safeGet('frame-drop-count') ?? ''));
  }

  @visibleForTesting
  static double? frameCost(String? passes) {
    try {
      final fresh = (jsonDecode(passes ?? '') as Map)['fresh'] as List;
      if (fresh.isEmpty) return null;
      return fresh.fold<double>(0, (sum, p) => sum + ((p as Map)['avg'] as num)) / 1e6;
    } catch (_) {
      return null;
    }
  }

  /// Where mpv keeps the shaders it has prepared (Windows): without it each start of the app
  /// prepares them anew, ArtCNN's for 13 seconds. To be set before the first video opens.
  Future<void> keepShaders() async {
    if (!Platform.isWindows) return;
    try {
      final dir = Directory(path.join((await getApplicationSupportDirectory()).path, 'shader_cache'));
      await dir.create(recursive: true);
      await _safeSet('gpu-shader-cache-dir', dir.path);
    } catch (_) {}
  }

  /// Rebuilds mpv's shader chain: the upscaler's shaders, then ambient lighting last.
  /// [videoAspect] (width / height) is needed for ambient lighting; without it, it stays off.
  /// [sdrOnly]: nothing on an HDR picture, as Automatic has it.
  Future<void> apply({required Upscaler upscaler, required bool ambient, double? videoAspect, BarGlow glow = const BarGlow(), bool sdrOnly = false}) {
    return _queue = _queue.then((_) => _apply(upscaler, ambient, videoAspect, glow, sdrOnly)).catchError((Object _) {});
  }

  Future<void> _apply(Upscaler upscaler, bool ambient, double? videoAspect, BarGlow glow, bool sdrOnly) async {
    // NVIDIA Image Scaling is an SDR filter: on HDR it only crushes the picture, so skip it there.
    // (While mpv can't say, between files or as its output is rebuilt, the last answer stands.)
    var chosen = upscaler;
    // NVScaler uses desktop GLSL compute imageStore + rgba32f, which fails on Android GLES GPUs.
    if (upscaler.id == 'nvscaler' && Platform.isAndroid) {
      chosen = Upscaler.off;
    } else if (upscaler.id == 'nvscaler' || (sdrOnly && !upscaler.isOff)) {
      final peak = double.tryParse(await _safeGet('video-params/sig-peak') ?? '');
      if (peak == null) {
        if (_appliedUpscaler != null && (_appliedUpscaler!.isOff || _appliedUpscaler!.id == upscaler.id)) chosen = _appliedUpscaler!;
      } else if (peak > 1) {
        chosen = Upscaler.off;
      } else {
        final peak = double.tryParse(await _safeGet('video-params/sig-peak') ?? '');
        if (peak == null) {
          if (_appliedUpscaler != null && (_appliedUpscaler!.isOff || _appliedUpscaler!.id == upscaler.id)) chosen = _appliedUpscaler!;
        } else if (peak > 1) {
          chosen = Upscaler.off;
        }
      }
    }
    final wantAmbient = ambient && videoAspect != null && videoAspect > 0;
    final state = '${chosen.id}|${wantAmbient ? '${videoAspect.toStringAsFixed(3)}|${glow.key}' : '-'}';
    if (state == _applied) return;
    _applied = state;
    _appliedUpscaler = chosen;
    final files = <String>[for (final f in chosen.files) await _extract(f)];

    // Leaving ambient: letterbox first, so dropping the shader is invisible.
    if (_ambientOn && !wantAmbient) {
      await _safeSet('keepaspect', 'yes');
      await _safeSet('sub-video-rect-aspect', 'no');
      _ambientOn = false;
    }
    if (wantAmbient) {
      // Subtitles stay on the picture, not in the glowing bars (an upstream mpv patch).
      await _safeSet('sub-video-rect-aspect', videoAspect.toString());
      files.add(await _writeAmbientShader(glow));
    }
    // Anime4K's highlight clamp compares the picture with what it was before the scaling curve:
    // with that curve on, every part mpv still scales itself came out darker.
    if (chosen.isAnime4K) {
      _sigmoid ??= await _safeGet('sigmoid-upscaling');
      await _safeSet('sigmoid-upscaling', 'no');
    } else if (_sigmoid case final was?) {
      await _safeSet('sigmoid-upscaling', was);
      _sigmoid = null;
    }
    // The whole list in one go. Emptied first and filled after, it sent Android's player off
    // the GPU renderer and back.
    if (files.isEmpty) {
      await _safeCommand(['change-list', 'glsl-shaders', 'clr', '']);
    } else {
      // (a list of paths: ':' between them, ';' on Windows)
      await _safeCommand(['change-list', 'glsl-shaders', 'set', files.join(Platform.isWindows ? ';' : ':')]);
    }
    if (wantAmbient && !_ambientOn) {
      await _safeSet('keepaspect', 'no');
      _ambientOn = true;
    }
  }

  Future<String?> _safeGet(String name) async {
    try {
      return await _player.getProperty(name);
    } catch (_) {
      return null;
    }
  }

  Future<void> _safeSet(String name, String value) async {
    try {
      await _player.setProperty(name, value);
    } catch (_) {}
  }

  Future<void> _safeCommand(List<String> args) async {
    try {
      await _player.command(args);
    } catch (_) {}
  }

  /// mpv reads shaders from disk: copies one bundled shader out once and returns its path.
  static Future<String> _extract(String asset) async {
    final dir = await getApplicationSupportDirectory();
    final file = File(path.join(dir.path, 'shaders', asset));
    final data = await rootBundle.load('assets/shaders/$asset');
    if (!file.existsSync() || file.lengthSync() != data.lengthInBytes) {
      file.parent.createSync(recursive: true);
      await file.writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), flush: true);
    }
    return file.path;
  }

  // ── ambient lighting (upstream's generator) ──
  //
  // `keepaspect=no` makes mpv scale the frame to the whole window; the shader then draws the
  // sharp picture centred at its own aspect over a blurred, dimmed copy of its edges. It reads
  // mpv's input_size / target_size every frame, so resizes need no rewrite.

  static const _brightness = 0.3;

  /// (a file for each look: mpv keeps what it read from a path)
  static Future<String> _writeAmbientShader(BarGlow glow) async {
    final dir = await getTemporaryDirectory();
    final file = File(path.join(dir.path, 'shaders', 'ambient_lighting_${glow.key}.glsl'));
    file.parent.createSync(recursive: true);
    await file.writeAsString(ambientShader(glow));
    return file.path;
  }

  @visibleForTesting
  static String ambientShader(BarGlow glow) {
    final br = (_brightness * glow.power).toStringAsFixed(3);
    String wide(String offset) => (double.parse(offset) * glow.soft).toStringAsFixed(2);
    final b = StringBuffer()
      ..writeln('//!HOOK MAIN')
      ..writeln('//!BIND HOOKED')
      ..writeln('//!SAVE ORIGINAL')
      ..writeln('//!DESC Ambient Lighting Save')
      ..writeln('vec4 hook() {')
      ..writeln('    return HOOKED_tex(HOOKED_pos);')
      ..writeln('}')
      ..writeln()
      ..writeln('//!HOOK MAIN')
      ..writeln('//!BIND ORIGINAL')
      ..writeln('//!SAVE SMALL')
      ..writeln('//!WIDTH ORIGINAL.w 8 /')
      ..writeln('//!HEIGHT ORIGINAL.h 8 /')
      ..writeln('//!DESC Ambient Lighting Downscale')
      ..writeln('vec4 hook() {')
      ..writeln('    vec2 uv = ORIGINAL_pos * 0.6 + 0.2;')
      ..writeln('    return ORIGINAL_tex(uv);')
      ..writeln('}')
      ..writeln();
    for (final (input, output, offset, desc) in const [
      ('SMALL', 'BLUR8A', '2.0', 'Blur1'),
      ('BLUR8A', 'BLUR8B', '6.0', 'Blur2'),
      ('BLUR8B', 'BLUR8C', '12.0', 'Blur3'),
    ]) {
      _kawase(b, input, output, wide(offset), desc);
    }
    b
      ..writeln('//!HOOK MAIN')
      ..writeln('//!BIND BLUR8C')
      ..writeln('//!SAVE TINY')
      ..writeln('//!WIDTH BLUR8C.w 8 /')
      ..writeln('//!HEIGHT BLUR8C.h 8 /')
      ..writeln('//!DESC Ambient Lighting Downscale2')
      ..writeln('vec4 hook() {')
      ..writeln('    return BLUR8C_tex(BLUR8C_pos);')
      ..writeln('}')
      ..writeln();
    for (final (input, output, offset, desc) in const [('TINY', 'GLOW1', '3.0', 'Blur4'), ('GLOW1', 'GLOW', '6.0', 'Blur5')]) {
      _kawase(b, input, output, wide(offset), desc);
    }
    b
      ..writeln('//!HOOK MAIN')
      ..writeln('//!BIND ORIGINAL')
      ..writeln('//!BIND GLOW')
      ..writeln('//!DESC Ambient Lighting Composite')
      ..writeln('vec4 hook() {')
      ..writeln('    float vid_aspect = input_size.x / max(input_size.y, 1.0);')
      ..writeln('    float out_aspect = target_size.x / max(target_size.y, 1.0);')
      ..writeln('    vec2 scale, off;')
      ..writeln('    if (vid_aspect > out_aspect) {')
      ..writeln('        float s = out_aspect / max(vid_aspect, 0.001);')
      ..writeln('        scale = vec2(1.0, max(s, 0.001));')
      ..writeln('        off = vec2(0.0, (1.0 - s) * 0.5);')
      ..writeln('    } else {')
      ..writeln('        float s = vid_aspect / max(out_aspect, 0.001);')
      ..writeln('        scale = vec2(max(s, 0.001), 1.0);')
      ..writeln('        off = vec2((1.0 - s) * 0.5, 0.0);')
      ..writeln('    }')
      ..writeln('    vec2 vid_pos = (ORIGINAL_pos - off) / scale;')
      ..writeln('    if (all(greaterThanEqual(vid_pos, vec2(0.0))) &&')
      ..writeln('        all(lessThanEqual(vid_pos, vec2(1.0)))) {')
      ..writeln('        return ORIGINAL_tex(vid_pos);')
      ..writeln('    }')
      ..writeln('    vec4 glow = GLOW_tex(ORIGINAL_pos);');
    if (glow.rich != 1 || glow.colour != null) b.writeln('    float seen = dot(glow.rgb, vec3(0.2126, 0.7152, 0.0722));');
    if (glow.rich != 1) b.writeln('    glow.rgb = max(mix(vec3(seen), glow.rgb, ${glow.rich.toStringAsFixed(3)}), vec3(0.0));');
    if (glow.colour case (final r, final g, final bl)) {
      // (as bright as the picture's own light there, so it still moves with the film)
      b.writeln('    glow.rgb = mix(glow.rgb, vec3(${r.toStringAsFixed(4)}, ${g.toStringAsFixed(4)}, ${bl.toStringAsFixed(4)}) * (seen * 0.85 + 0.12), ${glow.amount.toStringAsFixed(3)});');
    }
    if (glow.fade > 0) {
      b
        ..writeln('    vec2 out_by = max(-vid_pos, vid_pos - vec2(1.0)) * scale / max(off, vec2(0.0001));')
        ..writeln('    glow.rgb *= 1.0 - ${glow.fade.toStringAsFixed(3)} * clamp(max(out_by.x, out_by.y), 0.0, 1.0);');
    }
    b
      ..writeln('    return vec4(min(glow.rgb * $br, vec3(1.0)), 1.0);')
      ..writeln('}');
    return b.toString();
  }

  static void _kawase(StringBuffer b, String input, String output, String offset, String desc) {
    b
      ..writeln('//!HOOK MAIN')
      ..writeln('//!BIND $input')
      ..writeln('//!SAVE $output')
      ..writeln('//!WIDTH $input.w')
      ..writeln('//!HEIGHT $input.h')
      ..writeln('//!DESC Ambient Lighting $desc')
      ..writeln('vec4 hook() {')
      ..writeln('    vec2 ps = ${input}_pt;')
      ..writeln('    vec4 s = ${input}_tex(${input}_pos + vec2( $offset,  $offset) * ps)')
      ..writeln('           + ${input}_tex(${input}_pos + vec2( $offset, -$offset) * ps)')
      ..writeln('           + ${input}_tex(${input}_pos + vec2(-$offset,  $offset) * ps)')
      ..writeln('           + ${input}_tex(${input}_pos + vec2(-$offset, -$offset) * ps);')
      ..writeln('    return s * 0.25;')
      ..writeln('}')
      ..writeln();
  }
}
