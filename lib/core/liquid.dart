import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/widgets.dart';

import '../data/app_settings.dart';
import 'lean.dart';
import 'platform/device_performance.dart';
import 'platform/platform_detector.dart' show PlatformDetector;
import 'theme.dart';

/// Liquid Glass (Settings > Appearance > Look): controls and panels of clear, bright-edged glass
/// that stretches and settles as it moves. A look beside VyseTV's own, off unless chosen. A TV has
/// a choice of its own ([choice]), off too: a phone's travels with the account.
///
/// What draws it: small controls are painted ([LiquidDecoration], through `Look.box`); what floats
/// over a page is live glass (widgets/liquid.dart); over a video nothing can see the picture
/// behind Flutter, so the glass there is painted as well.
abstract final class Liquid {
  static bool get on => choice.value;

  /// This device's switch, and how finely it draws.
  static Setting<bool> get choice => PlatformDetector.isTV() ? AppSettings.glassTv : AppSettings.liquidGlass;
  static Setting<String> get quality => PlatformDetector.isTV() ? AppSettings.glassTvQuality : AppSettings.glassQuality;

  /// Painted glass instead of live. On Automatic: only the weakest devices (2 GB of memory or less). Every other
  /// phone gets the lens, one small shader (widgets/liquid_lens.dart), and paint only if it turns
  /// out not to keep up.
  /// Chosen in Settings, whatever is chosen holds.
  static bool get paintedOnly => switch (quality.value) {
    'auto' => DevicePerformance.isReduced,
    'painted' => true,
    _ => false,
  };

  /// Asked for better than it comes: the small controls of a phone get their whole light too.
  static bool get fine => const ['high', 'ultra'].contains(quality.value);

  // ── What is set in Settings > Appearance > Liquid Glass ──

  /// Any of it changed: what draws glass draws itself again.
  static final ChangeNotifier tuned = _Tuned();

  /// [s] as a factor: 1 is as it comes.
  static double of(Setting<int> s) => s.value / 100;

  /// How long something takes at the chosen speed.
  static Duration time(int ms) => Duration(milliseconds: (ms / math.max(.25, of(AppSettings.glassSpeed))).round());

  /// A spring as lively as chosen: at 0 it stops where it should, without passing it.
  static SpringCurve springy(double damping, double waves) {
    final b = of(AppSettings.glassBounce);
    if (b == 1) return SpringCurve(damping: damping, waves: waves);
    return b < 1
        ? SpringCurve(damping: damping, waves: lerpDouble(math.min(.25, waves), waves, b)!)
        : SpringCurve(damping: damping * lerpDouble(1, .62, b - 1)!, waves: waves * lerpDouble(1, 1.15, b - 1)!);
  }

  /// The same for one that is let go: how much of its [damping] is left ([stiffness], of mass 1).
  static double settle(double stiffness, double damping) {
    final b = of(AppSettings.glassBounce);
    return b < 1 ? lerpDouble(math.max(damping, 2 * math.sqrt(stiffness)), damping, b)! : damping * lerpDouble(1, .55, b - 1)!;
  }

  /// The colour put in the glass, as strong as chosen; null: none.
  static Color? get stain {
    final v = AppSettings.glassColour.value, much = of(AppSettings.glassColourAmount).clamp(0.0, 1.0);
    if (v.isEmpty || much == 0) return null;
    final rgb = v == 'accent' ? VyseColors.accent : Color(0xFF000000 | (int.tryParse(v, radix: 16) ?? 0xFFFFFF));
    return rgb.withValues(alpha: much * .7);
  }

  static Color _stained(Color c) {
    final s = stain, k = of(AppSettings.glassBright);
    if (k != 1) c = Color.from(alpha: c.a, red: (c.r * k).clamp(0, 1), green: (c.g * k).clamp(0, 1), blue: (c.b * k).clamp(0, 1));
    return s == null ? c : Color.lerp(c, s.withValues(alpha: c.a), s.a)!;
  }

  /// Which way the light comes from.
  static Offset get lightFrom {
    final a = AppSettings.glassAngle.value * math.pi / 180;
    return Offset(math.sin(a), -math.cos(a));
  }

  /// A phone or a tablet: its small controls have one line of light, not a gradient each.
  static bool get handheld => defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

  /// What may not keep up with it, and is watched: a phone, a tablet, a TV.
  static bool get modest => handheld || PlatformDetector.isTV();

  /// Nothing stretches or springs: the system asks for less motion.
  static bool still(BuildContext context) => Lean.on || (MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  // ── Springs ──
  static Curve get spring => springy(6.2, 1.55);
  static Curve get softSpring => springy(7.5, 1.1);

  /// Painted glass: light grey over a dark page, white over a light one, the page showing a little.
  static Color paint({required bool day, double dense = .5}) =>
      _stained(day ? const Color(0xFFF9FAFC) : const Color(0xFF3B3F47)).withValues(alpha: lerpDouble(.86, .95, dense)!);

  /// Glass over a video, which nothing can see through to: clear, with a little light in it.
  static Color overVideo(double alpha) => _stained(const Color(0xFF35383F)).withValues(alpha: math.min(1, alpha * of(AppSettings.glassVideo)));

  /// The light on a piece of glass: a hair of it along the edge, bright where it strikes (top
  /// left) and where it leaves (bottom right), next to none between. Never an outline.
  static void light(Canvas canvas, RRect shape, {double strength = 1, bool? onLight}) {
    if (strength <= 0 || shape.width < 2 || shape.height < 2) return;
    lightPath(canvas, Path()..addRRect(shape), shape.outerRect, strength: strength, onLight: onLight);
  }

  /// What a piece of glass keeps from the page round it: a soft shade a little below, and nothing
  /// under the glass itself, which would show through.
  static void shadow(Canvas canvas, Path shape, {double strength = 1}) {
    if (strength <= 0) return;
    final box = shape.getBounds();
    canvas
      ..save()
      ..clipPath(Path.combine(PathOperation.difference, Path()..addRect(box.inflate(48)), shape))
      ..drawPath(
        shape.shift(const Offset(0, 5)),
        Paint()
          ..color = const Color(0xFF000000).withValues(alpha: (VyseColors.light ? .16 : .3) * strength)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 11),
      )
      ..restore();
  }

  static void lightPath(Canvas canvas, Path path, Rect box, {double strength = 1, bool? onLight}) {
    final day = onLight ?? VyseColors.light;
    final k = strength.clamp(0.0, 1.0), lit = of(AppSettings.glassLight), round = of(AppSettings.glassRound);
    if (k == 0 || box.isEmpty) return;
    Color w(double a, [double much = 1]) => const Color(0xFFFFFFFF).withValues(alpha: math.min(1, a * lit * much) * k);
    final from = lightFrom, far = math.max(from.dx.abs(), from.dy.abs());
    final begin = AppSettings.glassAngle.value == AppSettings.glassAngle.fallback ? Alignment.topLeft : Alignment(from.dx / far, from.dy / far);
    if (day) {
      // (white light on a white page needs something to stand against)
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = const Color(0xFF1B2233).withValues(alpha: .1 * k),
      );
    }
    // (over the whole of it: the long sides of a rail or a bar are between the two lights)
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..shader = LinearGradient(
          begin: begin,
          end: -begin,
          colors: day ? [w(1), w(.5, round), w(.2, round), w(.5, round), w(.9)] : [w(.55), w(.13, round), w(.04, round), w(.1, round), w(.36)],
          stops: const [0, .3, .5, .7, 1],
        ).createShader(box),
    );
  }
}

/// Tells of any change to the glass, with one listener on the settings for all there is of it.
class _Tuned extends ChangeNotifier {
  _Tuned() {
    Listenable.merge([...AppSettings.glassLook, AppSettings.glassQuality, AppSettings.glassTvQuality, AppSettings.glassKeep, AppSettings.themeId]).addListener(notifyListeners);
  }
}

/// A spring from 0 to 1 that passes its end and comes back: [waves] swings, dying by [damping].
class SpringCurve extends Curve {
  const SpringCurve({required this.damping, required this.waves});
  final double damping, waves;

  @override
  double transformInternal(double t) {
    final swing = 1 - math.exp(-damping * t) * math.cos(waves * 2 * math.pi * t);
    // (the last tenth closes what little is left, so it ends exactly at rest)
    return t > .9 ? lerpDouble(swing, 1, (t - .9) * 10)! : swing;
  }
}

/// A box with the light of glass on it. What it is filled with says how much: a see-through
/// fill is clear glass, a solid one (a white button, the accent) only catches a highlight, and
/// an empty one nothing at all, so a control that shows its box under the pointer gains its edge
/// with its fill.
class LiquidDecoration extends BoxDecoration {
  const LiquidDecoration({super.color, super.borderRadius, super.shape});

  static LiquidDecoration _from(BoxDecoration d) => d is LiquidDecoration ? d : LiquidDecoration(color: d.color, borderRadius: d.borderRadius, shape: d.shape);

  @override
  LiquidDecoration scale(double factor) => LiquidDecoration(
    color: Color.lerp(null, color, factor),
    borderRadius: BorderRadiusGeometry.lerp(null, borderRadius, factor),
    shape: shape,
  );

  static LiquidDecoration _mix(BoxDecoration a, BoxDecoration b, double t) => LiquidDecoration(
    color: Color.lerp(a.color, b.color, t),
    borderRadius: BorderRadiusGeometry.lerp(a.borderRadius, b.borderRadius, t),
    shape: t < .5 ? a.shape : b.shape,
  );

  @override
  BoxDecoration? lerpFrom(Decoration? a, double t) => switch (a) {
    null => scale(t),
    final BoxDecoration a => _mix(_from(a), this, t),
    _ => super.lerpFrom(a, t),
  };

  @override
  BoxDecoration? lerpTo(Decoration? b, double t) => switch (b) {
    null => scale(1 - t),
    final BoxDecoration b => _mix(this, _from(b), t),
    _ => super.lerpTo(b, t),
  };

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) => _LiquidPainter(this, onChanged);
}

class _LiquidPainter extends BoxPainter {
  _LiquidPainter(this.box, super.onChanged) {
    if (onChanged case final again?) Liquid.tuned.addListener(again);
  }
  final LiquidDecoration box;

  @override
  void dispose() {
    if (onChanged case final again?) Liquid.tuned.removeListener(again);
    super.dispose();
  }

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final fill = box.color;
    final size = configuration.size;
    if (fill == null || fill.a == 0 || size == null) return;
    final rect = offset & size;
    final shape = box.shape == BoxShape.circle
        ? RRect.fromRectAndRadius(Rect.fromCircle(center: rect.center, radius: rect.shortestSide / 2), Radius.circular(rect.shortestSide / 2))
        : (box.borderRadius ?? BorderRadius.zero).resolve(configuration.textDirection).toRRect(rect);
    canvas.drawRRect(shape, Paint()..color = fill);
    // (square corners are a strip across the page, a column of it: not a piece of glass)
    if (shape.tlRadiusX < 1 && shape.brRadiusX < 1 && shape.trRadiusX < 1 && shape.blRadiusX < 1) return;
    // (a white fill means dark surroundings: it is the page's ink)
    final onLight = VyseColors.light && fill.computeLuminance() < .5;
    if (Liquid.handheld && !Liquid.fine) {
      if (fill.a >= .9) return;
      canvas.drawRRect(
        shape.deflate(.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = (onLight ? const Color(0x141B2233) : const Color(0x24FFFFFF)).withValues(alpha: math.min(1, (onLight ? .08 : .14) * math.min(1, fill.a / .07) * Liquid.of(AppSettings.glassLight))),
      );
      return;
    }
    Liquid.light(canvas, shape.deflate(.5), strength: fill.a >= .9 ? .5 : (fill.a / .07), onLight: onLight);
  }
}
