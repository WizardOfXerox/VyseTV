// VyseTV: picture effects for the mpv player — upscaling shaders and
// ambient lighting. Shader chains and the ambient-lighting shader generator are
// from upstream (GPL-3.0: shader_asset_loader.dart,
// shader_service.dart, ambient_lighting_service.dart). The shader files in
// assets/shaders are MIT (Anime4K by bloc97; ArtCNN by Joao Chrisostomo and
// Kacper Michajłow; NVIDIA Image Scaling).

import 'dart:async';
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

  static const all = [
    off,
    nvscaler,
    Upscaler('artcnn', 'ArtCNN', 'Anime & art · neural upscale', ['artcnn/ArtCNN_C4F16.glsl']),
    Upscaler('artcnn_dn', 'ArtCNN · denoise', 'Anime & art · neural upscale + denoise', ['artcnn/ArtCNN_C4F16_DN.glsl']),
    Upscaler('artcnn_ds', 'ArtCNN · sharpen', 'Anime & art · neural upscale + sharpen', ['artcnn/ArtCNN_C4F16_DS.glsl']),
    Upscaler('artcnn_hq', 'ArtCNN · high quality', 'Anime & art · needs a strong GPU', ['artcnn/ArtCNN_C4F32.glsl']),
    Upscaler('artcnn_hq_dn', 'ArtCNN HQ · denoise', 'Anime & art · high quality + denoise', ['artcnn/ArtCNN_C4F32_DN.glsl']),
    Upscaler('artcnn_hq_ds', 'ArtCNN HQ · sharpen', 'Anime & art · high quality + sharpen', ['artcnn/ArtCNN_C4F32_DS.glsl']),
    Upscaler('anime4k', 'Anime4K', 'Anime · restores lines', ['anime4k/Anime4K_Clamp_Highlights.glsl', 'anime4k/Anime4K_Restore_CNN_M.glsl']),
    Upscaler('anime4k_hq', 'Anime4K · high quality', 'Anime · needs a strong GPU', [
      'anime4k/Anime4K_Clamp_Highlights.glsl',
      'anime4k/Anime4K_Restore_CNN_VL.glsl',
    ]),
    Upscaler('anime4k_upscale', 'Anime4K · 2× upscale', 'Anime · 2× neural upscale', [
      'anime4k/Anime4K_Clamp_Highlights.glsl',
      'anime4k/Anime4K_Upscale_CNN_x2_M.glsl',
      'anime4k/Anime4K_AutoDownscalePre_x2.glsl',
    ]),
    Upscaler('anime4k_upscale_hq', 'Anime4K · 2× upscale (HQ)', 'Anime · HQ 2× neural upscale', [
      'anime4k/Anime4K_Clamp_Highlights.glsl',
      'anime4k/Anime4K_Upscale_CNN_x2_VL.glsl',
      'anime4k/Anime4K_AutoDownscalePre_x2.glsl',
    ]),
    Upscaler('anime4k_mode_a', 'Anime4K · Mode A', 'Anime · restore lines + 2× upscale', [
      'anime4k/Anime4K_Clamp_Highlights.glsl',
      'anime4k/Anime4K_Restore_CNN_M.glsl',
      'anime4k/Anime4K_Upscale_CNN_x2_M.glsl',
      'anime4k/Anime4K_AutoDownscalePre_x2.glsl',
    ]),
    Upscaler('anime4k_mode_a_hq', 'Anime4K · Mode A (HQ)', 'Anime · HQ restore + 2× upscale', [
      'anime4k/Anime4K_Clamp_Highlights.glsl',
      'anime4k/Anime4K_Restore_CNN_VL.glsl',
      'anime4k/Anime4K_Upscale_CNN_x2_VL.glsl',
      'anime4k/Anime4K_AutoDownscalePre_x2.glsl',
    ]),
  ];

  static Upscaler byId(String id) => all.firstWhere((u) => u.id == id, orElse: () => off);

  /// What this device offers. A TV gets Off and NVIDIA Image Scaling only: on a TV's graphics
  /// chip the neural ones lagged, shook the picture or crashed the app (Anime4K's high quality
  /// did), while NVIDIA's ran smoothly (testers, 2026-11-17). Desktops keep them all.
  static List<Upscaler> get offered => TvDetectionService.isTVSync() ? const [off, nvscaler] : all;

  /// The upscaler [id] stands for here: one this device does not offer (picked before a TV
  /// stopped offering it, or a setting carried over) is Off.
  static Upscaler chosen(String id) {
    final u = byId(id);
    return offered.contains(u) ? u : off;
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

  /// Rebuilds mpv's shader chain: the upscaler's shaders, then ambient lighting last.
  /// [videoAspect] (width / height) is needed for ambient lighting; without it, it stays off.
  Future<void> apply({required Upscaler upscaler, required bool ambient, double? videoAspect, BarGlow glow = const BarGlow()}) {
    return _queue = _queue.then((_) => _apply(upscaler, ambient, videoAspect, glow)).catchError((Object _) {});
  }

  Future<void> _apply(Upscaler upscaler, bool ambient, double? videoAspect, BarGlow glow) async {
    // NVScaler uses desktop GLSL compute imageStore + //!FORMAT rgba32f, which fails on
    // Android GLES GPUs (e.g. Mali-G52 logs `Unrecognized/unavailable FORMAT name: 'rgba32f'!`
    // and blanks vo=gpu). Skip it on Android and on HDR video.
    var chosen = upscaler;
    if (upscaler.id == 'nvscaler') {
      if (Platform.isAndroid) {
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
