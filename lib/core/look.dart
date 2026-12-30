import 'package:flutter/widgets.dart';

import 'lang.dart';
import 'liquid.dart';
import 'theme.dart';

/// VyseTV's design language, in one place.
///
/// - **The artwork is the colour.** The page is black, lit by the picture it is about
///   (widgets/ambient.dart). Nothing else tints a background.
/// - **Depth comes from light, not lines.** A surface is a step of light on the page ([fill]):
///   no outline, no shadow. What is picked is white; the accent is kept for progress and for
///   the visor, the short slit of light that marks where you are.
/// - **Big soft corners**, bigger the bigger the thing ([chip] to [sheet]). Something inside a
///   rounded panel has the panel's radius less the gap between them ([inside]).
/// - **Type does the work.** Large tight titles, quiet sentence-case labels, few icons.
abstract final class Look {
  // ── Corners ──
  static const tag = 8.0;
  static const chip = 12.0;
  static const control = 16.0;
  static const card = 18.0;
  static const panel = 26.0;
  static const sheet = 34.0;

  /// The radius of something [gap] inside a corner of [outer].
  static double inside(double outer, double gap) => (outer - gap).clamp(4.0, outer);

  // ── Surfaces: steps of light on whatever is behind ──
  static Color get fill => VyseColors.ink.withValues(alpha: .07);
  static Color get fillHover => VyseColors.ink.withValues(alpha: .13);
  static Color get fillStrong => VyseColors.ink.withValues(alpha: .18);

  /// What a control is filled with: at rest, or under the pointer or a remote.
  static Color fillFor(bool lit) => lit ? fillHover : fill;

  /// A control's box: its fill and its corners. In Liquid Glass (core/liquid.dart) the same box
  /// with the light of glass on it.
  static BoxDecoration box({Color? color, BorderRadiusGeometry? borderRadius, BoxShape shape = BoxShape.rectangle}) => Liquid.on
      ? LiquidDecoration(color: color, borderRadius: borderRadius, shape: shape)
      : BoxDecoration(color: color, borderRadius: borderRadius, shape: shape);

  /// An opaque panel over a page (a menu, a dialog, a toast).
  static Color get overlay => VyseColors.surfaceHi;

  // ── Type ──
  static TextStyle display(double size) => TextStyle(fontSize: size, height: leading(1), fontWeight: FontWeight.w800, letterSpacing: tracking(-size * .038));
  static TextStyle get heading => TextStyle(fontSize: 21, height: leading(1.15), fontWeight: FontWeight.w700, letterSpacing: tracking(-.55));
  static TextStyle get headingSmall => TextStyle(fontSize: 18, height: leading(1.15), fontWeight: FontWeight.w700, letterSpacing: tracking(-.4));
  static TextStyle get label => TextStyle(fontSize: 14, height: 1.2, fontWeight: FontWeight.w600, letterSpacing: tracking(-.1));

  // ── Motion ──
  static const quick = Duration(milliseconds: 140);
  static const move = Duration(milliseconds: 320);
  static const curve = Curves.easeOutCubic;
}

/// The visor: the slit of light in the logo's helmet, drawn wherever the app marks a place (the
/// section you are in, the open tab, the slide that is showing). It opens from its middle.
class Visor extends StatelessWidget {
  const Visor({super.key, this.on = true, this.length = 22, this.thickness = 3, this.axis = Axis.horizontal, this.color});
  final bool on;
  final double length, thickness;
  final Axis axis;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final across = axis == Axis.horizontal;
    final now = on ? length : 0.0;
    return SizedBox(
      width: across ? length : thickness,
      height: across ? thickness : length,
      child: Center(
        child: AnimatedContainer(
          duration: Look.move,
          curve: Look.curve,
          width: across ? now : thickness,
          height: across ? thickness : now,
          decoration: BoxDecoration(color: color ?? VyseColors.accent, borderRadius: BorderRadius.circular(thickness / 2)),
        ),
      ),
    );
  }
}
