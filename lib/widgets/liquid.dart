// Liquid Glass's widgets (core/liquid.dart says what the look is and when it is on).
//
// Each stands in for the widget the app would have used, and is that widget, untouched, while the
// look is off: a pane for a panel, a dialog, a sheet, a menu, a slider. Pages use these and never
// ask whether the look is on.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';

import '../core/lang.dart';
import '../core/liquid.dart';
import '../core/look.dart';
import '../core/theme.dart';
import '../data/app_settings.dart';
import 'common.dart' show Pressable;
import 'liquid_lens.dart';

/// What floats over a page: a drop of clear liquid that bends what is behind it
/// (widgets/liquid_lens.dart).
class LiquidPane extends StatefulWidget {
  const LiquidPane({super.key, required this.child, this.radius = Look.panel, this.padding = EdgeInsets.zero, this.painted = false, this.dark = false, this.tint = .15, this.loose = false, this.light = 1});
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;

  /// Over a video: painted glass, denser, as nothing can blur the picture behind Flutter.
  final bool painted;

  /// Smoked whatever the app's colours (over a picture, in a player).
  final bool dark;

  /// How cloudy it is, 0 to 1: more where there is more to read. Over a video, how much paint.
  final double tint;

  /// What is on it may swell past its edge (a bar's marker as it moves).
  final bool loose;

  /// How bright its edge is next to other glass.
  final double light;

  @override
  State<LiquidPane> createState() => _LiquidPaneState();
}

/// What a bar of tabs on this glass marks its open one with.
class _Marks extends InheritedWidget {
  const _Marks({required this.mark, required super.child});
  final LiquidMark mark;

  @override
  bool updateShouldNotify(_Marks old) => old.mark != mark;
}

class _LiquidPaneState extends State<LiquidPane> {
  final _mark = LiquidMark();

  @override
  Widget build(BuildContext context) {
    final inside = Padding(padding: widget.padding, child: widget.painted ? widget.child : _Marks(mark: _mark, child: widget.child));
    final coming = LiquidIn.maybeOf(context);
    if (coming == null) return _at(context, 1, inside);
    return AnimatedBuilder(
      animation: coming,
      child: inside,
      builder: (context, child) {
        final leaving = coming.status == AnimationStatus.reverse;
        final v = (leaving ? const Interval(.15, 1) : const Interval(0, .45, curve: Curves.easeOut)).transform(coming.value.clamp(0.0, 1.0));
        // (the glass itself never goes through a fade: a blur inside one sees nothing behind it)
        return _at(context, v, Opacity(opacity: v, child: child));
      },
    );
  }

  Widget _at(BuildContext context, double v, Widget child) {
    final LiquidPane(:radius, :painted, :dark, :tint, :light, :loose) = widget;
    final round = BorderRadius.circular(radius);
    return Stack(
      fit: StackFit.passthrough,
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: painted
                ? ListenableBuilder(
                    listenable: Liquid.tuned,
                    // (no lens can see a video: what light does in glass is painted, brighter where
                    // the dome faces it and at its foot, where it comes out again)
                    builder: (context, _) {
                      Color w(double a) => Colors.white.withValues(alpha: math.min(1, a * v * Liquid.of(AppSettings.glassLight)));
                      return DecoratedBox(
                        decoration: BoxDecoration(borderRadius: round, color: Liquid.overVideo(tint * v)),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: round,
                            gradient: LinearGradient(begin: const Alignment(-.35, -1), end: const Alignment(.35, 1), colors: [w(.13), w(.02), w(0), w(.06)], stops: const [0, .3, .7, 1]),
                          ),
                        ),
                      );
                    },
                  )
                : LiquidDrop(radius: radius, dark: dark, dense: tint, shown: v, light: light, mark: _mark),
          ),
        ),
        // (the lens draws its own light)
        Positioned.fill(
          child: IgnorePointer(
            child: ListenableBuilder(
              listenable: LiquidLens.changes,
              builder: (context, _) => CustomPaint(painter: _PaneLight(radius, !LiquidLens.painted && !painted ? 0 : v, VyseColors.light && !dark)),
            ),
          ),
        ),
        loose ? child : ClipRRect(borderRadius: round, child: child),
      ],
    );
  }
}

/// A round or pill-shaped key of the player: nearly clear glass over the video.
class VideoGlass extends StatelessWidget {
  const VideoGlass({super.key, required this.child, this.lit = false, this.padding = EdgeInsets.zero});
  final Widget child;

  /// Under the pointer.
  final bool lit;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => LiquidPane(radius: 999, painted: true, dark: true, tint: lit ? .62 : .4, loose: true, padding: padding, child: child);
}

/// Only the light of glass, to lay over a panel that draws itself.
class LiquidEdge extends CustomPainter {
  LiquidEdge({required this.radius, this.strength = 1}) : super(repaint: Liquid.tuned);
  final double radius, strength;

  @override
  void paint(Canvas canvas, Size size) => _PaneLight(radius, strength, false).paint(canvas, size);

  @override
  bool? hitTest(Offset position) => false;

  @override
  bool shouldRepaint(LiquidEdge oldDelegate) => oldDelegate.radius != radius || oldDelegate.strength != strength;
}

class _PaneLight extends CustomPainter {
  _PaneLight(this.radius, this.strength, this.day) : super(repaint: Liquid.tuned);
  final double radius, strength;
  final bool day;

  @override
  void paint(Canvas canvas, Size size) => Liquid.light(
    canvas,
    RRect.fromRectAndRadius((Offset.zero & size).deflate(.5), Radius.circular(math.min(radius, size.shortestSide / 2))),
    strength: strength,
    onLight: day,
  );

  @override
  bool shouldRepaint(_PaneLight old) => old.radius != radius || old.strength != strength || old.day != day;
}

// ───────────────────────── Coming and going ─────────────────────────

/// Tells the glass of a route that is opening how far it has come.
class LiquidIn extends InheritedWidget {
  const LiquidIn({super.key, required this.animation, required super.child});
  final Animation<double> animation;

  static Animation<double>? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<LiquidIn>()?.animation;

  @override
  bool updateShouldNotify(LiquidIn old) => old.animation != animation;
}

/// Grows out of the middle with a spring, and is drawn back into it.
Widget _swell(BuildContext context, Animation<double> a, Widget child) {
  const small = .82;
  if (Liquid.still(context)) return LiquidIn(animation: a, child: child);
  return LiquidIn(
    animation: a,
    child: AnimatedBuilder(
      animation: a,
      child: child,
      builder: (context, child) {
        final t = a.value.clamp(0.0, 1.0);
        final leaving = a.status == AnimationStatus.reverse;
        final s = small + (1 - small) * (leaving ? Curves.easeOut.transform(t) : Liquid.softSpring.transform(t));
        // (taller before it is wide, as a drop is)
        final w = math.sin(t * math.pi) * (leaving ? -.04 : .03);
        return Transform(alignment: Alignment.center, transform: Matrix4.diagonal3Values(s * (1 - w), s * (1 + w), 1), child: child);
      },
    ),
  );
}

/// [showDialog]; in Liquid Glass the dialog springs out of the middle.
Future<T?> showVyseDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color? barrierColor,
  bool useRootNavigator = true,
  bool useSafeArea = true,
  RouteSettings? routeSettings,
}) {
  if (!Liquid.on) {
    return showDialog<T>(
      context: context,
      builder: builder,
      barrierDismissible: barrierDismissible,
      barrierColor: barrierColor,
      useRootNavigator: useRootNavigator,
      useSafeArea: useSafeArea,
      routeSettings: routeSettings,
    );
  }
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  final themes = InheritedTheme.capture(from: context, to: navigator.context);
  return navigator.push(
    _GlassRoute<T>(
      barrierDismissible: barrierDismissible,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: barrierColor ?? Colors.black.withValues(alpha: VyseColors.light ? .22 : .42),
      transitionDuration: Liquid.time(520),
      leaves: Liquid.time(260),
      settings: routeSettings,
      pageBuilder: (context, _, _) {
        final page = themes.wrap(Builder(builder: builder));
        return useSafeArea ? SafeArea(child: page) : page;
      },
      transitionBuilder: (context, a, _, child) => _swell(context, a, child),
    ),
  );
}

/// [Dialog], as a pane of glass.
class VyseDialog extends StatelessWidget {
  const VyseDialog({super.key, this.child, this.backgroundColor, this.insetPadding, this.shape, this.clipBehavior, this.elevation, this.alignment, this.surfaceTintColor});
  final Widget? child;
  final Color? backgroundColor, surfaceTintColor;
  final EdgeInsets? insetPadding;
  final ShapeBorder? shape;
  final Clip? clipBehavior;
  final double? elevation;
  final AlignmentGeometry? alignment;

  @override
  Widget build(BuildContext context) {
    if (!Liquid.on) {
      return Dialog(
        backgroundColor: backgroundColor,
        surfaceTintColor: surfaceTintColor,
        insetPadding: insetPadding,
        shape: shape,
        clipBehavior: clipBehavior,
        elevation: elevation,
        alignment: alignment,
        child: child,
      );
    }
    final inside = child ?? const SizedBox();
    final corner = switch (shape) {
      RoundedRectangleBorder(:final borderRadius) => borderRadius.resolve(Directionality.of(context)).topLeft.x,
      _ => 34.0,
    };
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: insetPadding,
      elevation: 0,
      alignment: alignment,
      // (a clear dialog brings a panel of its own)
      child: backgroundColor?.a == 0 ? _Come(child: inside) : LiquidPane(radius: math.max(30, corner), tint: .6, child: inside),
    );
  }
}

/// Fades in with its route.
class _Come extends StatelessWidget {
  const _Come({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final a = LiquidIn.maybeOf(context);
    return a == null ? child : FadeTransition(opacity: a.drive(CurveTween(curve: const Interval(0, .5))), child: child);
  }
}

/// [AlertDialog], as a pane of glass.
class VyseAlertDialog extends StatelessWidget {
  const VyseAlertDialog({
    super.key,
    this.title,
    this.content,
    this.actions,
    this.icon,
    this.backgroundColor,
    this.surfaceTintColor,
    this.shape,
    this.titlePadding,
    this.contentPadding,
    this.actionsPadding,
    this.insetPadding,
    this.scrollable = false,
    this.titleTextStyle,
    this.contentTextStyle,
    this.actionsAlignment,
    this.elevation,
  });
  final Widget? title, content, icon;
  final List<Widget>? actions;
  final Color? backgroundColor, surfaceTintColor;
  final ShapeBorder? shape;
  final EdgeInsetsGeometry? titlePadding, contentPadding, actionsPadding;
  final EdgeInsets? insetPadding;
  final bool scrollable;
  final TextStyle? titleTextStyle, contentTextStyle;
  final MainAxisAlignment? actionsAlignment;
  final double? elevation;

  @override
  Widget build(BuildContext context) {
    if (!Liquid.on) {
      return AlertDialog(
        title: title,
        content: content,
        actions: actions,
        icon: icon,
        backgroundColor: backgroundColor,
        surfaceTintColor: surfaceTintColor,
        shape: shape,
        titlePadding: titlePadding,
        contentPadding: contentPadding,
        actionsPadding: actionsPadding,
        insetPadding: insetPadding,
        scrollable: scrollable,
        titleTextStyle: titleTextStyle,
        contentTextStyle: contentTextStyle,
        actionsAlignment: actionsAlignment,
        elevation: elevation,
      );
    }
    final text = Theme.of(context).textTheme;
    final head = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (icon != null) Padding(padding: const EdgeInsets.fromLTRB(26, 24, 26, 0), child: Center(child: icon)),
        if (title != null)
          Padding(
            padding: titlePadding ?? EdgeInsets.fromLTRB(26, 24, 26, content == null ? 20 : 0),
            child: DefaultTextStyle(
              style: titleTextStyle ?? text.headlineSmall!,
              child: Semantics(namesRoute: true, container: true, child: title),
            ),
          ),
      ],
    );
    final body = content == null
        ? null
        : Padding(
            padding: contentPadding ?? EdgeInsets.fromLTRB(26, title == null ? 22 : 14, 26, 22),
            child: DefaultTextStyle(
              style: contentTextStyle ?? text.bodyMedium!,
              child: Semantics(container: true, explicitChildNodes: true, child: content),
            ),
          );
    return VyseDialog(
      insetPadding: insetPadding,
      shape: shape,
      child: IntrinsicWidth(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (scrollable)
              Flexible(
                child: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [head, ?body]),
                ),
              )
            else ...[
              head,
              if (body != null) Flexible(child: body),
            ],
            if (actions != null)
              Padding(
                padding: actionsPadding ?? const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: OverflowBar(
                  alignment: actionsAlignment ?? MainAxisAlignment.end,
                  overflowAlignment: OverflowBarAlignment.end,
                  spacing: 8,
                  overflowSpacing: 4,
                  children: actions!,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// [showModalBottomSheet]; in Liquid Glass the sheet floats clear of the screen's edges.
Future<T?> showVyseSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color? backgroundColor,
  Color? barrierColor,
  ShapeBorder? shape,
  Clip? clipBehavior,
  BoxConstraints? constraints,
  bool isScrollControlled = false,
  // (tab navigators sit behind the shell's floating nav bar; sheets must overlay it)
  bool useRootNavigator = true,
  bool isDismissible = true,
  bool enableDrag = true,
  bool? showDragHandle,
  bool useSafeArea = false,
  RouteSettings? routeSettings,
}) {
  final glass = Liquid.on && backgroundColor?.a != 0;
  return showModalBottomSheet<T>(
    context: context,
    backgroundColor: glass ? Colors.transparent : backgroundColor,
    barrierColor: barrierColor ?? (glass ? Colors.black.withValues(alpha: VyseColors.light ? .18 : .36) : null),
    shape: shape,
    clipBehavior: glass ? Clip.none : clipBehavior,
    constraints: constraints,
    isScrollControlled: isScrollControlled,
    useRootNavigator: useRootNavigator,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    showDragHandle: glass ? false : showDragHandle,
    useSafeArea: useSafeArea,
    routeSettings: routeSettings,
    elevation: glass ? 0 : null,
    builder: !glass
        ? builder
        : (context) {
            final foot = MediaQuery.viewPaddingOf(context).bottom;
            final inset = math.max(8.0, foot * .5);
            return Padding(
              padding: EdgeInsets.fromLTRB(8, 0, 8, inset),
              child: LiquidPane(
                radius: 36,
                tint: .55,
                // (what is inside keeps clear of the system's bar by what the sheet has not done)
                child: MediaQuery(
                  data: MediaQuery.of(context).copyWith(padding: MediaQuery.paddingOf(context).copyWith(bottom: math.max(0, foot - inset))),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Container(
                          width: 38,
                          height: 4.5,
                          decoration: BoxDecoration(color: VyseColors.ink.withValues(alpha: .28), borderRadius: BorderRadius.circular(3)),
                        ),
                      ),
                      Flexible(child: Builder(builder: builder)),
                    ],
                  ),
                ),
              ),
            );
          },
  );
}

/// A dialog's route that leaves quicker than it comes.
class _GlassRoute<T> extends RawDialogRoute<T> {
  _GlassRoute({required super.pageBuilder, super.barrierDismissible, super.barrierColor, super.barrierLabel, super.transitionDuration, required this.leaves, super.transitionBuilder, super.settings});
  final Duration leaves;

  @override
  Duration get reverseTransitionDuration => leaves;
}

/// A panel beside what opened it ([from]), as the notices are: a drop buds out of the button on a
/// thread, lets go and pours open; closed, the panel draws itself together into a drop again and
/// the button takes it back in. [place] lays it out in the page.
Future<T?> showLiquidPanel<T>(BuildContext context, {required Rect from, required SingleChildLayoutDelegate place, required WidgetBuilder builder, String? label, bool root = true, bool overVideo = false}) =>
    Navigator.of(context, rootNavigator: root).push(
      _GlassRoute<T>(
        barrierDismissible: true,
        barrierLabel: label ?? tr('Menu'),
        barrierColor: Colors.black.withValues(alpha: .12),
        transitionDuration: Liquid.time(560),
        leaves: Liquid.time(360),
        transitionBuilder: (context, _, _, child) => child,
        pageBuilder: (context, animation, _) => _Pour(animation: animation, from: from, place: place, builder: builder, overVideo: overVideo),
      ),
    );

class _Pour extends StatefulWidget {
  const _Pour({required this.animation, required this.from, required this.place, required this.builder, required this.overVideo});

  /// Painted and smoked: nothing can blur the video behind Flutter.
  final bool overVideo;
  final Animation<double> animation;
  final Rect from;
  final SingleChildLayoutDelegate place;
  final WidgetBuilder builder;

  @override
  State<_Pour> createState() => _PourState();
}

class _PourState extends State<_Pour> {
  late final _place = _Placed(widget.place);

  /// How far open it was when it was closed: one shut while it still opens goes back from there.
  double _shutAt = 1;

  @override
  void initState() {
    super.initState();
    widget.animation.addStatusListener(_turned);
  }

  void _turned(AnimationStatus s) {
    if (s == AnimationStatus.reverse) _shutAt = math.max(.01, widget.animation.value);
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_turned);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = Liquid.still(context);
    return AnimatedBuilder(
      animation: widget.animation,
      child: Material(type: MaterialType.transparency, child: Builder(builder: widget.builder)),
      builder: (context, child) {
        final leaving = widget.animation.status == AnimationStatus.reverse || widget.animation.status == AnimationStatus.dismissed;
        final t = leaving ? (widget.animation.value / _shutAt).clamp(0.0, 1.0) : widget.animation.value;
        final pour = still ? _PourAt.still(t) : (leaving ? _PourAt.leaving(1 - t) : _PourAt.coming(t));
        final shape = _PourClip(_place, widget.from, pour);
        final haze = Liquid.handheld ? 0.0 : (1 - pour.words) * 9;
        return Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              child: ClipPath(
                clipper: shape,
                child: widget.overVideo
                    ? ColoredBox(color: Liquid.overVideo(.86 * pour.strength))
                    : LiquidDrop(radius: shape.body.tlRadiusX, body: shape.body.outerRect, other: shape.root, merge: shape.merge, dense: .5, shown: pour.strength),
              ),
            ),
            IgnorePointer(child: CustomPaint(painter: _PourLight(shape, day: VyseColors.light && !widget.overVideo))),
            IgnorePointer(
              ignoring: leaving,
              child: ClipPath(
                clipper: shape,
                child: CustomSingleChildLayout(
                  delegate: _place,
                  child: Opacity(
                    opacity: pour.words,
                    child: ImageFiltered(
                      enabled: haze > .2,
                      imageFilter: ui.ImageFilter.blur(sigmaX: haze, sigmaY: haze, tileMode: TileMode.decal),
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// [of], remembering where it put the panel.
class _Placed extends SingleChildLayoutDelegate {
  _Placed(this.of);
  final SingleChildLayoutDelegate of;
  Rect panel = Rect.zero;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => of.getConstraintsForChild(constraints);

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final at = of.getPositionForChild(size, childSize);
    panel = at & childSize;
    return at;
  }

  @override
  bool shouldRelayout(_Placed oldDelegate) => oldDelegate.of != of;
}

/// A moment of the pour.
class _PourAt {
  const _PourAt({required this.out, required this.wide, required this.tall, required this.thread, required this.words, required this.strength, required this.ripple, this.stretch = 0});

  /// How far the drop has come out of the button (0 in it, 1 hanging clear of it); how far it has
  /// opened across and down; how thick the thread it hangs on is.
  final double out, wide, tall, thread;

  /// How clear what is in the panel is; how much glass there is at all; the ring that runs round
  /// the button as the drop leaves it or goes back in; how drawn out the drop is by its speed.
  final double words, strength, ripple, stretch;

  static double _part(double t, double a, double b, [Curve c = Curves.linear]) => Interval(a, b, curve: c).transform(t);

  static _PourAt coming(double t) => _PourAt(
    out: _part(t, 0, .4, Liquid.springy(6.5, .9)),
    wide: _part(t, .15, .9, Liquid.softSpring),
    tall: _part(t, .22, 1, Liquid.softSpring),
    thread: t >= 1 ? 0 : 1 - _part(t, .16, .38),
    words: _part(t, .36, .68, Curves.easeOut),
    strength: _part(t, 0, .08),
    ripple: math.sin(_part(t, 0, .3) * math.pi),
    stretch: math.sin(_part(t, 0, .24) * math.pi) * .35,
  );

  /// [e]: how much of its leaving is done.
  static _PourAt leaving(double e) => _PourAt(
    out: 1 - _part(e, .56, .92, Curves.easeInCubic),
    // (it starts to go at once, and the far edges come in first)
    wide: 1 - _part(e, 0, .56, Curves.easeInOutCubic),
    tall: 1 - _part(e, 0, .5, Curves.easeInOutCubic),
    thread: _part(e, .34, .6, Curves.easeOut),
    words: 1 - _part(e, 0, .26, Curves.easeOut),
    strength: 1 - _part(e, .86, 1),
    ripple: math.sin(_part(e, .7, 1) * math.pi),
    stretch: math.sin(_part(e, .5, .95) * math.pi) * .45,
  );

  static _PourAt still(double t) => _PourAt(out: 1, wide: 1, tall: 1, thread: 0, words: t, strength: t, ripple: 0);
}

class _PourClip extends CustomClipper<Path> {
  _PourClip(this.place, this.from, this.at);

  (Rect, Path)? _made;
  RRect _body = RRect.zero;

  /// The drop itself, without its thread.
  RRect get body {
    getClip(Size.zero);
    return _body;
  }
  final _Placed place;
  final Rect from;
  final _PourAt at;

  /// The button, while the drop still hangs on it, and how far the two reach for each other.
  RRect? get root => merge > 0 && !from.isEmpty ? button : null;
  double get merge => 84 * at.thread * math.min(1, at.out * 3);

  RRect get button => RRect.fromRectAndRadius(from, Radius.circular(from.shortestSide / 2));

  /// (asked for three times a frame: by the glass, its light and what is in it)
  @override
  Path getClip(Size size) {
    final made = _made;
    if (made != null && made.$1 == place.panel) return made.$2;
    final path = _make();
    _made = (place.panel, path);
    return path;
  }

  Path _make() {
    final panel = place.panel;
    if (panel.isEmpty) return Path();
    if (at.out == 1 && at.wide == 1 && at.tall == 1 && at.thread == 0) return Path()..addRRect(_body = RRect.fromRectAndRadius(panel, const Radius.circular(Look.panel)));
    final down = panel.center.dy >= from.center.dy, way = down ? 1.0 : -1.0;
    final edge = down ? from.bottom : from.top;
    final bw = math.min((from.width * .7).clamp(34.0, 62.0), panel.width), bh = math.min(34.0, panel.height);
    final cx = from.center.dx.clamp(panel.left + bw / 2, panel.right - bw / 2);
    // the drop: from inside the button to where it hangs under it (or over it)
    final cy = ui.lerpDouble(from.center.dy, edge + way * (bh / 2 + 16), at.out)!;
    final drop = Rect.fromCenter(center: Offset(cx, cy), width: bw * (1 - at.stretch * .4), height: bh * (1 + at.stretch));
    double mix(double a, double b, double k) => a + (b - a) * k;
    final l = mix(drop.left, panel.left, at.wide), r = mix(drop.right, panel.right, at.wide);
    final t = mix(drop.top, panel.top, at.tall), b = mix(drop.bottom, panel.bottom, at.tall);
    final body = Rect.fromLTRB(math.min(l, r - 6), math.min(t, b - 6), r, b);
    _body = RRect.fromRectAndRadius(body, Radius.circular(math.min(Look.panel, body.shortestSide / 2)));
    // (the two are one body of liquid until the thread between them breaks)
    final path = liquidOutline(_body, root, merge);
    // (what is still in the button is behind it)
    return from.isEmpty ? path : Path.combine(PathOperation.difference, path, Path()..addRRect(button));
  }

  @override
  bool shouldReclip(_PourClip oldClipper) => oldClipper.at != at || oldClipper.from != from;
}

class _PourLight extends CustomPainter {
  const _PourLight(this.shape, {required this.day});
  final _PourClip shape;
  final bool day;

  @override
  void paint(Canvas canvas, Size size) {
    final path = shape.getClip(size), at = shape.at;
    Liquid.lightPath(canvas, path, path.getBounds(), strength: at.strength, onLight: day);
    if (at.ripple > 0 && !shape.from.isEmpty) Liquid.light(canvas, shape.button.inflate(4 * at.ripple), strength: at.ripple, onLight: day);
  }

  @override
  bool shouldRepaint(_PourLight oldDelegate) => true;
}

/// [PopupMenuButton], its menu a drop of glass out of the button.
class VyseMenuButton<T> extends StatelessWidget {
  const VyseMenuButton({
    super.key,
    required this.itemBuilder,
    this.onSelected,
    this.onOpened,
    this.onCanceled,
    this.initialValue,
    this.tooltip,
    this.child,
    this.icon,
    this.iconSize,
    this.color,
    this.shape,
    this.padding = const EdgeInsets.all(8),
    this.offset = Offset.zero,
    this.constraints,
    this.position,
    this.enabled = true,
    this.elevation,
    this.iconColor,
    this.borderRadius,
    this.useRootNavigator = false,
  });
  final bool useRootNavigator;
  final PopupMenuItemBuilder<T> itemBuilder;
  final ValueChanged<T>? onSelected;
  final VoidCallback? onOpened, onCanceled;
  final T? initialValue;
  final String? tooltip;
  final Widget? child, icon;
  final double? iconSize, elevation;
  final Color? color, iconColor;
  final ShapeBorder? shape;
  final EdgeInsetsGeometry padding;
  final Offset offset;
  final BoxConstraints? constraints;
  final PopupMenuPosition? position;
  final bool enabled;
  final BorderRadius? borderRadius;

  Future<void> _open(BuildContext context) async {
    final box = context.findRenderObject()! as RenderBox;
    final overlay = Navigator.of(context, rootNavigator: useRootNavigator).overlay!.context.findRenderObject()! as RenderBox;
    final items = itemBuilder(context);
    if (items.isEmpty) return;
    onOpened?.call();
    final picked = await _drop<T>(
      context: context,
      root: useRootNavigator,
      at: MatrixUtils.transformRect(box.getTransformTo(overlay), Offset.zero & box.size),
      items: items,
      constraints: constraints,
    );
    if (!context.mounted) return;
    picked == null ? onCanceled?.call() : onSelected?.call(picked);
  }

  @override
  Widget build(BuildContext context) {
    if (!Liquid.on) {
      return PopupMenuButton<T>(
        itemBuilder: itemBuilder,
        onSelected: onSelected,
        onOpened: onOpened,
        onCanceled: onCanceled,
        initialValue: initialValue,
        tooltip: tooltip,
        icon: icon,
        iconSize: iconSize,
        iconColor: iconColor,
        color: color,
        shape: shape,
        padding: padding,
        offset: offset,
        constraints: constraints,
        position: position,
        enabled: enabled,
        elevation: elevation,
        borderRadius: borderRadius,
        useRootNavigator: useRootNavigator,
        child: child,
      );
    }
    final tip = tooltip ?? MaterialLocalizations.of(context).showMenuTooltip;
    final inner = child;
    return Builder(
      builder: (context) {
        final open = enabled ? () => _open(context) : null;
        return inner != null
            ? Pressable(
                onTap: open,
                tooltip: tip,
                focusRadius: borderRadius?.topLeft.x ?? Look.control,
                builder: (context, _, pressed) => Squish(scale: pressed ? .95 : 1, duration: Look.quick, child: inner),
              )
            : IconButton(onPressed: open, icon: icon ?? Icon(Icons.adaptive.more), iconSize: iconSize, color: iconColor, padding: padding, tooltip: tip);
      },
    );
  }
}

/// [showMenu]; in Liquid Glass a drop that grows out of [position].
Future<T?> showVyseMenu<T>({
  required BuildContext context,
  required RelativeRect position,
  required List<PopupMenuEntry<T>> items,
  Color? color,
  ShapeBorder? shape,
  BoxConstraints? constraints,
  T? initialValue,
  double? elevation,
  bool useRootNavigator = false,
}) {
  if (!Liquid.on) {
    return showMenu<T>(
      elevation: elevation,
      context: context,
      position: position,
      items: items,
      color: color,
      shape: shape,
      constraints: constraints,
      initialValue: initialValue,
      useRootNavigator: useRootNavigator,
    );
  }
  final page = (Navigator.of(context, rootNavigator: useRootNavigator).overlay!.context.findRenderObject()! as RenderBox).size;
  // (a point is given as a rectangle turned inside out: what matters is where it starts)
  final right = page.width - position.right, bottom = page.height - position.bottom;
  final at = Rect.fromLTRB(position.left, position.top, math.max(position.left, right), math.max(position.top, bottom));
  final point = position.left == position.right || at.width > page.width * .6 || at.height > page.height * .5;
  return _drop<T>(context: context, at: point ? position.toRect(Offset.zero & page).topLeft & Size.zero : at, items: items, constraints: constraints, root: useRootNavigator);
}

/// [items] in a drop of glass that grows out of [at], a place in the navigator's overlay.
Future<T?> _drop<T>({required BuildContext context, required Rect at, required List<PopupMenuEntry<T>> items, BoxConstraints? constraints, required bool root}) => showLiquidPanel<T>(
  context,
  from: at,
  root: root,
  place: LiquidBeside(at),
  builder: (context) => ConstrainedBox(
    constraints: constraints ?? const BoxConstraints(minWidth: 168, maxWidth: 300),
    child: IntrinsicWidth(
      stepWidth: 8,
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        // (as Material's own menu says it to a screen reader)
        child: Semantics(
          role: ui.SemanticsRole.menu,
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: items),
        ),
      ),
    ),
  ),
);

/// Under what it came from, or over it where there is more room; never off the page.
class LiquidBeside extends SingleChildLayoutDelegate {
  const LiquidBeside(this.at);
  final Rect at;
  static const _edge = 12.0, _gap = 6.0;

  bool _down(Size page) => page.height - at.bottom >= 260 || page.height - at.bottom >= at.top;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => BoxConstraints(
    maxWidth: math.max(0, constraints.maxWidth - _edge * 2),
    maxHeight: math.max(0, math.min(460, (_down(constraints.biggest) ? constraints.maxHeight - at.bottom : at.top) - _gap - _edge)),
  );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    // (from the right half of the page it lines up with the button's right edge)
    final x = at.center.dx > size.width / 2 ? at.right - childSize.width : at.left;
    return Offset(x.clamp(_edge, math.max(_edge, size.width - childSize.width - _edge)), _down(size) ? at.bottom + _gap : at.top - _gap - childSize.height);
  }

  @override
  bool shouldRelayout(LiquidBeside oldDelegate) => oldDelegate.at != at;
}

// ───────────────────────── Controls ─────────────────────────

/// [AnimatedScale] for a control that gives under a press. Glass swells under the finger instead,
/// and wobbles as it is let go.
class Squish extends StatefulWidget {
  const Squish({super.key, required this.scale, required this.duration, required this.child, this.curve = Curves.linear});
  final double scale;
  final Duration duration;
  final Curve curve;
  final Widget child;

  @override
  State<Squish> createState() => _SquishState();
}

class _SquishState extends State<Squish> with SingleTickerProviderStateMixin {
  AnimationController? _c;

  static double _of(double scale) => scale < 1 ? 1 + (1 - scale).clamp(0.0, .12) * .8 : scale;

  @override
  void didUpdateWidget(Squish old) {
    super.didUpdateWidget(old);
    if (old.scale == widget.scale) return;
    if (!Liquid.on) {
      _c?.value = _of(widget.scale);
      return;
    }
    final c = _c ??= AnimationController.unbounded(vsync: this, value: _of(old.scale));
    final to = _of(widget.scale);
    if (Liquid.still(context)) {
      c.value = to;
      return;
    }
    final firm = SpringDescription(mass: 1, stiffness: 520, damping: Liquid.settle(520, 26)), loose = SpringDescription(mass: 1, stiffness: 420, damping: Liquid.settle(420, 14));
    c.animateWith(SpringSimulation(widget.scale < 1 ? firm : loose, c.value, to, c.velocity));
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!Liquid.on) return AnimatedScale(scale: widget.scale, duration: widget.duration, curve: widget.curve, child: widget.child);
    final c = _c;
    if (c == null) return Transform.scale(scale: _of(widget.scale), child: widget.child);
    return AnimatedBuilder(
      animation: c,
      child: widget.child,
      builder: (context, child) {
        final s = c.value;
        // (wide while it is thin: there is as much of it as before)
        final jelly = (c.velocity * .03).clamp(-.035, .035);
        return Transform(alignment: Alignment.center, transform: Matrix4.diagonal3Values(s + jelly, s - jelly, 1), child: child);
      },
    );
  }
}

/// A switch whose knob is a white bead at rest and a clear drop, larger than the switch, while it is
/// held or on its way over: it bends the track under it. It can be dragged. The control round it
/// owns the focus.
class LiquidSwitch extends StatefulWidget {
  const LiquidSwitch({super.key, required this.value, required this.onChanged, this.color});
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color? color;

  static const size = Size(58, 28);

  @override
  State<LiquidSwitch> createState() => _LiquidSwitchState();
}

class _LiquidSwitchState extends State<LiquidSwitch> with TickerProviderStateMixin {
  late final _at = AnimationController.unbounded(vsync: this, value: widget.value ? 1 : 0);
  late final _held = AnimationController(vsync: this, duration: const Duration(milliseconds: 160), reverseDuration: const Duration(milliseconds: 380));
  static const _knob = Size(35, 22), _run = 58.0 - 35 - 6;
  bool _down = false, _dragged = false;

  @override
  void didUpdateWidget(LiquidSwitch old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) _go(widget.value);
  }

  void _go(bool on) {
    final to = on ? 1.0 : 0.0;
    if (Liquid.still(context)) {
      _at.value = to;
      return;
    }
    if (!_down) _held.forward().whenComplete(_rest);
    _at.animateWith(SpringSimulation(SpringDescription(mass: 1, stiffness: 260, damping: Liquid.settle(260, 24)), _at.value, to, 0));
  }

  void _rest() {
    if (mounted && !_down) _held.reverse();
  }

  void _press(bool down) {
    _down = down;
    if (Liquid.still(context)) return;
    down ? _held.forward() : _held.forward().whenComplete(_rest);
  }

  void _let() {
    final on = _at.value > .5;
    _press(false);
    _dragged = false;
    if (on != widget.value) widget.onChanged?.call(on);
    // (whoever owns the value may have kept it)
    _go(on == widget.value ? on : !widget.value);
  }

  @override
  void dispose() {
    _at.dispose();
    _held.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final live = widget.onChanged != null, on = widget.color ?? VyseColors.accent;
    return Semantics(
      toggled: widget.value,
      enabled: live,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: live ? (_) => _press(true) : null,
        onTapCancel: live
            ? () {
                if (!_dragged) _press(false);
              }
            : null,
        onTap: live
            ? () {
                _press(false);
                widget.onChanged!(!widget.value);
              }
            : null,
        onHorizontalDragStart: live
            ? (_) {
                _dragged = true;
                _press(true);
              }
            : null,
        onHorizontalDragUpdate: live ? (d) => _at.value = (_at.value + d.delta.dx * onward / _run).clamp(0.0, 1.0) : null,
        onHorizontalDragEnd: live ? (_) => _let() : null,
        onHorizontalDragCancel: live ? _let : null,
        child: Opacity(
          opacity: live ? 1 : .45,
          child: SizedBox.fromSize(
            size: LiquidSwitch.size,
            child: AnimatedBuilder(
              animation: Listenable.merge([_at, _held, LiquidLens.changes]),
              builder: (context, _) {
                final held = Curves.easeOut.transform(_held.value), at = _at.value;
                final fast = (_at.velocity.abs() * .012).clamp(0.0, .12) * held;
                final knob = Rect.fromCenter(
                  center: Offset(3 + _knob.width / 2 + _run * (Lang.rtl ? 1 - at : at), LiquidSwitch.size.height / 2),
                  width: (_knob.width + 15 * held) * (1 + fast),
                  height: (_knob.height + 14 * held) * (1 - fast),
                );
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(child: CustomPaint(painter: _SwitchPainter(knob, held, at.clamp(0.0, 1.0), on, !LiquidLens.painted))),
                    if (held > 0) Positioned.fill(child: IgnorePointer(child: LiquidDrop(radius: 999, body: knob, clear: true, dark: true, shown: held, seen: 1.3))),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _SwitchPainter extends CustomPainter {
  _SwitchPainter(this.knob, this.held, this.at, this.on, this.lens);
  final Rect knob;
  final double held, at;
  final Color on;
  final bool lens;

  @override
  void paint(Canvas canvas, Size size) {
    final track = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(size.height / 2));
    canvas.drawRRect(track, Paint()..color = Color.lerp(VyseColors.ink.withValues(alpha: .16), on, at)!);
    _bead(canvas, knob, held, lens);
  }

  @override
  bool shouldRepaint(_SwitchPainter old) => old.knob != knob || old.held != held || old.at != at || old.on != on || old.lens != lens;
}

/// A white bead that clears as it is [held]: into the lens laid over it, or into painted glass.
void _bead(Canvas canvas, Rect r, double held, bool lens) {
  final bead = RRect.fromRectAndRadius(r, Radius.circular(r.height / 2));
  if (!lens || held < 1) {
    canvas.drawRRect(
      bead.shift(const Offset(0, 1)),
      Paint()
        ..color = const Color(0xFF000000).withValues(alpha: .25 * (1 - held))
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
    );
  }
  final left = lens ? 1 - held : 1 - .7 * held;
  if (left > 0) canvas.drawRRect(bead, Paint()..color = Colors.white.withValues(alpha: left));
  if (!lens) Liquid.light(canvas, bead, strength: .4 + .6 * held, onLight: false);
}

/// [Switch].
class VyseSwitch extends StatelessWidget {
  const VyseSwitch({super.key, required this.value, required this.onChanged, this.activeThumbColor});
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color? activeThumbColor;

  @override
  Widget build(BuildContext context) => Liquid.on
      ? Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          // (it owns the focus, as the plain one does its own)
          child: Pressable(
            onTap: onChanged == null ? null : () => onChanged!(!value),
            focusRadius: 14,
            builder: (context, _, _) => LiquidSwitch(value: value, onChanged: onChanged, color: activeThumbColor),
          ),
        )
      : Switch(value: value, activeThumbColor: activeThumbColor, onChanged: onChanged);
}

/// [Slider], with a thumb of glass. It takes its colours from the [SliderTheme] round it, and
/// keeps everything the plain one does (keys, steps, its track's own shape).
class VyseSlider extends StatelessWidget {
  const VyseSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 1,
    this.divisions,
    this.label,
    this.onChangeStart,
    this.onChangeEnd,
    this.semanticFormatterCallback,
    this.activeColor,
    this.inactiveColor,
    this.focusNode,
  });
  final double value, min, max;
  final int? divisions;
  final String? label;
  final ValueChanged<double>? onChanged, onChangeStart, onChangeEnd;
  final SemanticFormatterCallback? semanticFormatterCallback;
  final Color? activeColor, inactiveColor;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final slider = Slider(
      value: value,
      onChanged: onChanged,
      min: min,
      max: max,
      divisions: divisions,
      label: label,
      onChangeStart: onChangeStart,
      onChangeEnd: onChangeEnd,
      semanticFormatterCallback: semanticFormatterCallback,
      activeColor: activeColor,
      inactiveColor: inactiveColor,
      focusNode: focusNode,
    );
    if (!Liquid.on) return slider;
    final theme = SliderTheme.of(context);
    final ride = LiquidRide();
    return Stack(
      clipBehavior: Clip.none,
      fit: StackFit.passthrough,
      children: [
        SliderTheme(
          data: theme.copyWith(trackHeight: math.max(theme.trackHeight ?? 4, 5), thumbShape: LiquidThumb(ride: ride), overlayShape: SliderComponentShape.noOverlay),
          child: slider,
        ),
        Positioned.fill(child: IgnorePointer(child: LiquidDrop(radius: 999, clear: true, dark: true, follow: () => ride.at))),
      ],
    );
  }
}

/// Where a slider's thumb was last painted, while it is held.
class LiquidRide {
  Rect? at;
}

/// A slider's thumb: a white bead at rest, a clear drop, larger, while it is held. With a [ride]
/// the lens laid over the slider draws the drop; else (over a video) it is painted.
class LiquidThumb extends SliderComponentShape {
  const LiquidThumb({this.ride});
  final LiquidRide? ride;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => const Size(24, 16);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final held = activationAnimation.value;
    final r = Rect.fromCenter(center: center, width: 22 + 18 * held, height: 15 + 13 * held);
    final lens = ride != null && !LiquidLens.painted;
    ride?.at = held > 0 ? r : null;
    _bead(context.canvas, r, held, lens);
  }
}

// ───────────────────────── The drop that marks where you are ─────────────────────────

/// Round a row (or a column) of choices: a drop of glass lies under the one called [selected] and
/// flows to the next when that changes, its front ahead of its back. Each choice is a
/// [LiquidSpot]. Nothing at all while the look is off.
class LiquidTrack extends StatefulWidget {
  const LiquidTrack({super.key, required this.selected, required this.child, this.inset = EdgeInsets.zero, this.radius = 999, this.color, this.onDark = false, this.overVideo = false, this.lit, this.onPick, this.onHeld, this.anywhere = true});
  final Object? selected;
  final Widget child;

  /// How far inside the choice's own box the drop sits.
  final EdgeInsets inset;
  final double radius;
  final Color? color;

  /// Over a picture, whatever the app's colours.
  final bool onDark;

  /// Over a video, which no lens can see: paint only.
  final bool overVideo;

  /// A bar of tabs: the same choices once more, all of them lit, to look at only. They are seen
  /// through the drop as it goes over them ([LiquidTrack.moving] tells the ones under it to be
  /// plain meanwhile), and at rest the drop is a darker place in the glass.
  final Widget? lit;

  /// The drop can be taken by the finger and let go over another choice, which this is told of.
  final ValueChanged<Object?>? onPick;

  /// The finger has the drop, or has let go of it.
  final ValueChanged<bool>? onHeld;

  /// The drag may start anywhere, not only on the drop (nothing here scrolls sideways).
  final bool anywhere;

  /// Whether the drop is on its way over the choices round [context]; null: no bar of tabs.
  static ValueNotifier<bool>? moving(BuildContext context) {
    final s = context.dependOnInheritedWidgetOfExactType<_Spots>()?.state;
    return s?.widget.lit == null ? null : s!._moving;
  }

  @override
  State<LiquidTrack> createState() => _LiquidTrackState();
}

class _LiquidTrackState extends State<LiquidTrack> with TickerProviderStateMixin {
  /// The glass this lies on, when it can mark the open tab itself.
  LiquidMark? _glass;
  (RRect, double)? _marked;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final now = context.dependOnInheritedWidgetOfExactType<_Marks>()?.mark;
    if (now == _glass) return;
    if (_glass?.where == _where) _glass!.where = null;
    _glass = now;
    if (widget.lit != null) now?.where = _where;
  }

  (RRect, double)? _where(RenderObject glass) {
    final m = _marked, me = _key.currentContext?.findRenderObject();
    if (m == null || me == null || !me.attached || !glass.attached) return null;
    return (m.$1.shift(MatrixUtils.transformPoint(me.getTransformTo(glass), Offset.zero)), m.$2);
  }

  /// The drop on [r], a choice's own box.
  Rect _within(Rect r) => widget.inset.deflateRect(r).inflate(widget.lit == null ? 0 : (AppSettings.glassTabSize.value - 100) * .08);

  /// The corners of a drop as large as [r].
  Radius _corners(Rect r) => Radius.circular(math.min(widget.radius, r.shortestSide / 2) * (widget.lit == null ? 1 : Liquid.of(AppSettings.glassTabRound).clamp(0.0, 1.0)));

  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 620), value: 1);
  final _spots = <Object?, BuildContext>{};
  final _key = GlobalKey();

  /// Where the drop was last drawn, and where it was when the choice changed: it flows on from
  /// there, even out of the middle of another move. Null: there was none.
  Rect? _last, _start;

  // ── a bar of tabs: the finger has the drop ──
  final _moving = ValueNotifier(false);
  late final _pull = createTicker(_drawn);
  final _tick = ChangeNotifier();
  Duration _then = Duration.zero;

  /// Where the finger is, where the drop's tail is (null: nobody holds it), and how far it has
  /// come up.
  double? _finger, _tail;
  double _up = 0;
  bool _let = false;

  void _drawn(Duration now) {
    final dt = math.min(.05, (now - _then).inMicroseconds / 1e6);
    _then = now;
    _tail = _tail! + (_finger! - _tail!) * (1 - math.exp(-dt * 16));
    _up = math.min(1, _up + dt * 8);
    _again();
  }

  void _again() {
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    _tick.notifyListeners();
  }

  bool _onDrop(Offset global) {
    if (widget.anywhere) return true;
    final me = _key.currentContext?.findRenderObject(), at = _rect(widget.selected);
    return me is RenderBox && at != null && at.contains(me.globalToLocal(global));
  }

  void _take(DragStartDetails d) {
    final at = _last ?? _rect(widget.selected);
    _finger = d.localPosition.dx;
    _tail = at?.center.dx ?? _finger;
    _up = 0;
    _then = Duration.zero;
    _c.stop();
    _moving.value = true;
    widget.onHeld?.call(true);
    _pull
      ..stop()
      ..start();
    setState(() {});
  }

  void _drop({bool pick = true}) {
    final x = _finger;
    if (x == null) return;
    _pull.stop();
    _finger = _tail = null;
    _start = _last;
    _let = _up > .5;
    widget.onHeld?.call(false);
    if (_start == null || Liquid.still(context)) {
      _c.value = 1;
      _moving.value = false;
    } else {
      _go();
    }
    setState(() {});
    if (!pick) return;
    Object? near;
    var least = double.infinity;
    for (final id in _spots.keys) {
      final r = _rect(id);
      if (r == null || (r.center.dx - x).abs() >= least) continue;
      (near, least) = (id, (r.center.dx - x).abs());
    }
    if (near != null && near != widget.selected) widget.onPick?.call(near);
  }

  /// Off from where it is to the choice.
  void _go() {
    _c.duration = Liquid.time(620);
    _c.forward(from: 0);
    _moving.value = widget.lit != null && _start != null;
  }

  /// Under the finger: as large as the choices it is between, its tail a little behind.
  Rect? get _heldAt {
    final x = _finger, tail = _tail;
    final box = _key.currentContext?.findRenderObject();
    if (x == null || tail == null || box is! RenderBox || !box.hasSize) return null;
    final one = _rect(widget.selected) ?? _spots.keys.map(_rect).nonNulls.firstOrNull;
    if (one == null) return null;
    final half = one.width / 2, most = box.size.width - half;
    final head = most < half ? x : x.clamp(half, most), end = most < half ? tail : tail.clamp(half, most);
    final long = (head - end).abs().clamp(0.0, one.width * .9);
    final lead = Rect.fromLTRB(math.min(head, end + (head - end) * .6) - half, one.top, math.max(head, end + (head - end) * .6) + half, one.bottom);
    return Rect.fromCenter(center: lead.center, width: lead.width, height: lead.height * (1 - .1 * long / one.width));
  }

  @override
  void didUpdateWidget(LiquidTrack old) {
    super.didUpdateWidget(old);
    if (old.selected == widget.selected || _finger != null) return;
    // (let go by the finger over this one: it is already on its way)
    if (!_c.isAnimating || _c.value > 0) {
      _start = _last;
      _let = false;
    }
    if (Liquid.on && !Liquid.still(context)) {
      _go();
    } else {
      _moving.value = false;
      _c.value = 1;
    }
  }

  @override
  void initState() {
    super.initState();
    _c.addStatusListener((s) {
      if (s == AnimationStatus.completed && _finger == null) _moving.value = false;
    });
  }

  @override
  void dispose() {
    if (_glass?.where == _where) _glass!.where = null;
    _pull.dispose();
    _c.dispose();
    _tick.dispose();
    _moving.dispose();
    super.dispose();
  }

  Rect? _rect(Object? id) {
    final spot = _spots[id];
    if (spot == null || !spot.mounted) return null;
    final box = spot.findRenderObject(), me = _key.currentContext?.findRenderObject();
    if (box is! RenderBox || me is! RenderBox || !box.attached || !box.hasSize) return null;
    return MatrixUtils.transformRect(box.getTransformTo(me), Offset.zero & box.size);
  }

  @override
  Widget build(BuildContext context) {
    if (!Liquid.on) return widget.child;
    final lit = widget.lit, tabs = lit != null;
    Rect? drop() {
      final r = _last;
      return r == null ? null : _within(r).inflate(_swells * lifted);
    }

    final track = _Spots(
      state: this,
      child: Stack(
        clipBehavior: Clip.none,
        fit: StackFit.passthrough,
        children: [
          CustomPaint(key: _key, painter: _DropPainter(this), child: tabs ? _Within(state: this, drop: drop, inside: false, child: widget.child) : widget.child),
          if (tabs)
            Positioned.fill(
              child: IgnorePointer(
                child: ExcludeSemantics(
                  child: ExcludeFocus(
                    child: ValueListenableBuilder(
                      valueListenable: _moving,
                      child: lit,
                      builder: (context, on, child) => on ? _Within(state: this, drop: drop, inside: true, child: child) : const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            ),
          // on its way it is a lens over the choices, larger than its place, and settles under them
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: Listenable.merge([_c, _tick, LiquidLens.changes]),
                builder: (context, _) {
                  final up = lifted;
                  if (up <= 0) return const SizedBox.shrink();
                  return LiquidDrop(
                    radius: tabs ? _corners(drop() ?? Rect.zero).x : widget.radius,
                    clear: true,
                    dark: true,
                    shown: up,
                    bend: tabs ? .4 : .16,
                    seen: .9,
                    split: tabs ? 11 : 1,
                    light: tabs ? .3 : 1,
                    follow: drop,
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
    if (widget.onPick == null) return track;
    // (for the finger alone: with keys each choice is reached by itself)
    return RawGestureDetector(
      excludeFromSemantics: true,
      gestures: {
        _DropDrag: GestureRecognizerFactoryWithHandlers<_DropDrag>(
          _DropDrag.new,
          (d) => d
            ..starts = _onDrop
            ..onStart = _take
            ..onUpdate = ((d) => _finger = d.localPosition.dx)
            ..onEnd = ((_) => _drop())
            ..onCancel = () => _drop(pick: false),
        ),
      },
      child: track,
    );
  }

  /// (a tab's drop comes out over both edges of the bar)
  double get _swells => widget.lit != null ? 9 : 6;

  /// How much of a lens it is now: only between two choices.
  double get lifted {
    final t = _c.value;
    if (widget.overVideo || LiquidLens.painted || Liquid.still(context)) return 0;
    if (_finger != null) return Curves.easeOut.transform(_up);
    if (t >= 1 || _start == null) return 0;
    return (_let ? 1 : Curves.easeOut.transform((t / .14).clamp(0.0, 1.0))) * (1 - Curves.easeInOut.transform(((t - .5) / .45).clamp(0.0, 1.0)));
  }
}

/// Takes the drop along, sideways, if the finger came down where it may.
class _DropDrag extends HorizontalDragGestureRecognizer {
  bool Function(Offset global) starts = (_) => true;

  @override
  bool isPointerAllowed(PointerEvent event) => super.isPointerAllowed(event) && (event is! PointerDownEvent || starts(event.position));
}

/// Its child inside the drop only, or everywhere but there. What answers to a touch stays as it is.
class _Within extends SingleChildRenderObjectWidget {
  const _Within({required this.state, required this.drop, required this.inside, super.child});
  final _LiquidTrackState state;
  final Rect? Function() drop;
  final bool inside;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderWithin(this);

  @override
  void updateRenderObject(BuildContext context, _RenderWithin renderObject) => renderObject
    ..look = this
    ..markNeedsPaint();
}

class _RenderWithin extends RenderProxyBox {
  _RenderWithin(this.look);
  _Within look;
  final _cut = LayerHandle<ClipPathLayer>();
  late final _moves = Listenable.merge([look.state._c, look.state._tick, look.state._moving]);

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _moves.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _moves.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final r = look.state._moving.value ? look.drop() : null;
    if (r == null) {
      _cut.layer = null;
      if (!look.inside) super.paint(context, offset);
      return;
    }
    final body = Path()..addRRect(RRect.fromRectAndRadius(r, look.state._corners(r)));
    final all = (Offset.zero & size).inflate(40);
    final path = look.inside ? body : Path.combine(PathOperation.difference, Path()..addRect(all), body);
    _cut.layer = context.pushClipPath(needsCompositing, offset, all, path, super.paint, oldLayer: _cut.layer);
  }

  @override
  void dispose() {
    _cut.layer = null;
    super.dispose();
  }
}

class _Spots extends InheritedWidget {
  const _Spots({required this.state, required super.child});
  final _LiquidTrackState state;

  @override
  bool updateShouldNotify(_Spots old) => old.state != state;
}

/// One of a [LiquidTrack]'s choices.
class LiquidSpot extends StatefulWidget {
  const LiquidSpot({super.key, required this.id, required this.child});
  final Object? id;
  final Widget child;

  @override
  State<LiquidSpot> createState() => _LiquidSpotState();
}

class _LiquidSpotState extends State<LiquidSpot> {
  _LiquidTrackState? _track;

  void _enter() => _track?._spots[widget.id] = context;

  void _leave(Object? id) {
    final spots = _track?._spots;
    if (spots != null && spots[id] == context) spots.remove(id);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final now = context.dependOnInheritedWidgetOfExactType<_Spots>()?.state;
    if (now != _track) _leave(widget.id);
    _track = now;
    _enter();
  }

  @override
  void didUpdateWidget(LiquidSpot old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) _leave(old.id);
    _enter();
  }

  @override
  void dispose() {
    _leave(widget.id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _DropPainter extends CustomPainter {
  _DropPainter(this.s) : super(repaint: Listenable.merge([s._c, s._tick, Liquid.tuned]));
  final _LiquidTrackState s;

  @override
  void paint(Canvas canvas, Size size) {
    final w = s.widget;
    s._marked = null;
    final t = s._c.value;
    final from = t < 1 ? s._start : null;
    var strength = 1.0;
    if (s._heldAt case final held?) {
      s._last = held;
      return _draw(canvas, held, 1 - s.lifted);
    }
    final to = s._rect(w.selected);
    if (to == null) {
      // nothing picked any more: it draws itself together and is gone
      final gone = Curves.easeInOut.transform((t * 2.4).clamp(0.0, 1.0));
      s._last = null;
      if (from == null || gone == 1) return;
      _draw(canvas, Rect.fromCenter(center: from.center, width: from.width * (1 - gone * .6), height: from.height * (1 - gone * .35)), 1 - gone);
      return;
    }
    var r = to;
    if (from != null) {
      // the edge that leads gets there first and runs a little past; the other catches up
      final lead = Liquid.spring.transform(t), trail = Liquid.softSpring.transform(const Interval(.12, 1).transform(t));
      double edge(double a, double b, bool leads) => a + (b - a) * (leads ? lead : trail);
      final dx = to.center.dx - from.center.dx, dy = to.center.dy - from.center.dy;
      final l = edge(from.left, to.left, dx < 0), right = edge(from.right, to.right, dx >= 0);
      final top = edge(from.top, to.top, dy < 0), bottom = edge(from.bottom, to.bottom, dy >= 0);
      r = Rect.fromLTRB(math.min(l, right - 8), math.min(top, bottom - 8), right, bottom);
      // longer is thinner
      final stretch = ((lead - trail).abs() * .22).clamp(0.0, .16);
      r = dx.abs() >= dy.abs()
          ? Rect.fromCenter(center: r.center, width: r.width, height: r.height * (1 - stretch))
          : Rect.fromCenter(center: r.center, width: r.width * (1 - stretch), height: r.height);
    } else if (t < 1) {
      // the first: it swells up in its place
      final come = Liquid.spring.transform(t);
      strength = Curves.easeOut.transform((t * 3).clamp(0.0, 1.0));
      r = Rect.fromCenter(center: to.center, width: to.width * (.45 + .55 * come), height: to.height * (.6 + .4 * come));
    }
    s._last = r;
    _draw(canvas, r, strength * (1 - s.lifted));
  }

  void _draw(Canvas canvas, Rect r, double strength) {
    final w = s.widget;
    r = s._within(r);
    if (r.width <= 0 || r.height <= 0) return;
    final drop = RRect.fromRectAndRadius(r, s._corners(r));
    // (live glass marks it itself, and blurs what is behind it more)
    if (w.lit != null && s._glass != null && !LiquidLens.painted) {
      s._marked = (drop, strength);
      return;
    }
    final day = VyseColors.light && !w.onDark;
    final fill = w.color ?? (w.lit != null ? Colors.black.withValues(alpha: math.min(1, (day ? .08 : .4) * Liquid.of(AppSettings.glassTabDark))) : null) ?? Colors.white.withValues(alpha: day ? .75 : .17);
    canvas.drawRRect(drop, Paint()..color = fill.withValues(alpha: fill.a * strength));
    if (w.lit == null) Liquid.light(canvas, drop.deflate(.5), strength: strength, onLight: day);
  }

  @override
  bool shouldRepaint(_DropPainter oldDelegate) => true;
}
