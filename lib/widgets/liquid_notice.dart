import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';

import '../core/layout.dart';
import '../core/liquid.dart';
import '../core/theme.dart';
import 'liquid_lens.dart';

/// Liquid Glass's notices (what `showToast` shows while the look is on).
///
/// A drop of glass gathers at the top edge of the window, falls on a thinning thread, lets go,
/// lands with a wobble and pours out sideways into a pill, its icon first and the words coming
/// into focus as there is room for them. When it is done it draws itself together again and is
/// taken back up. One that comes while another is up lands over it: the older one steps back and
/// shows its lower edge under the new one, and comes forward again if it has time left. A finger
/// can pull it about, or flick it away upwards; a mouse resting on it keeps it.
abstract final class LiquidNotices {
  static OverlayEntry? _entry;
  static final _all = ValueNotifier<List<_Notice>>(const []);

  /// How many are drawn at once; older ones wait behind.
  static const most = 3;

  static void show(OverlayState overlay, Widget message, {required IconData icon, VoidCallback? onTap, required Duration stay, bool overVideo = false}) {
    final entry = _entry;
    if (entry == null || !entry.mounted || _overlay != overlay) {
      if (entry != null && entry.mounted) entry.remove();
      _all.value = const [];
      _overlay = overlay;
      _entry = OverlayEntry(builder: (_) => const _Notices());
      overlay.insert(_entry!);
    }
    _all.value = [..._all.value, _Notice(message, icon, onTap, stay, overVideo)];
  }

  static OverlayState? _overlay;

  static void _gone(_Notice n) {
    if (!_all.value.contains(n)) return;
    _all.value = [
      for (final x in _all.value)
        if (x != n) x,
    ];
    if (_all.value.isNotEmpty) return;
    _entry?.remove();
    _entry = null;
    _overlay = null;
  }
}

class _Notice {
  _Notice(this.message, this.icon, this.onTap, this.stay, this.overVideo);
  final Widget message;
  final IconData icon;
  final VoidCallback? onTap;
  final Duration stay;
  final bool overVideo;
}

class _Notices extends StatelessWidget {
  const _Notices();

  @override
  Widget build(BuildContext context) => Positioned(
    top: 0,
    left: 10,
    right: 10,
    child: ValueListenableBuilder<List<_Notice>>(
      valueListenable: LiquidNotices._all,
      builder: (context, all, _) => Stack(
        alignment: Alignment.topCenter,
        children: [for (final (i, n) in all.indexed) _LiquidNotice(key: ObjectKey(n), notice: n, behind: all.length - 1 - i)],
      ),
    ),
  );
}

class _LiquidNotice extends StatefulWidget {
  const _LiquidNotice({super.key, required this.notice, required this.behind});
  final _Notice notice;

  /// How many newer ones are in front of it.
  final int behind;

  @override
  State<_LiquidNotice> createState() => _LiquidNoticeState();
}

class _LiquidNoticeState extends State<_LiquidNotice> with TickerProviderStateMixin {
  late final _in = AnimationController(vsync: this, duration: Liquid.time(1050), reverseDuration: Liquid.time(520));
  late final _pull = AnimationController.unbounded(vsync: this, value: 0);
  Timer? _timer;
  bool _leaving = false, _over = false;
  late Duration _left = widget.notice.stay;
  DateTime _since = DateTime.now();

  @override
  void initState() {
    super.initState();
    _in.addStatusListener((s) {
      if (s == AnimationStatus.dismissed && _leaving) LiquidNotices._gone(widget.notice);
    });
    _count();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Liquid.still(context) ? _in.value = 1 : _in.forward();
    });
  }

  void _count() {
    _timer?.cancel();
    _since = DateTime.now();
    _timer = Timer(_left, _leave);
  }

  /// Under the mouse or a finger its time stands still.
  void _hold(bool on) {
    if (_over == on || _leaving) return;
    _over = on;
    if (!on) return _count();
    _timer?.cancel();
    final rest = _left - DateTime.now().difference(_since);
    _left = rest < const Duration(milliseconds: 900) ? const Duration(milliseconds: 900) : rest;
  }

  void _leave() {
    if (_leaving || !mounted) return;
    _timer?.cancel();
    // (one behind others simply goes: nobody sees it leave)
    if (Liquid.still(context) || widget.behind > 0) return LiquidNotices._gone(widget.notice);
    setState(() => _leaving = true);
    _in.reverse();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _in.dispose();
    _pull.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.notice;
    final phone = Layout.isPhone(context);
    final top = math.max(Layout.windowChrome(context), MediaQuery.viewPaddingOf(context).top) + (phone ? 6 : 14);
    final day = VyseColors.light && !n.overVideo;
    final ink = day ? VyseColors.text : VyseDark.text;
    final body = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: phone ? 420 : 440, minHeight: _Drop.bead),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(8, 8, 20, 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _Icon(icon: n.icon, animation: _in, leaving: _leaving),
            const SizedBox(width: 11),
            Flexible(
              child: _Words(
                animation: _in,
                leaving: _leaving,
                child: DefaultTextStyle.merge(
                  style: TextStyle(color: ink, fontSize: 13.5, height: 1.3, fontWeight: FontWeight.w600, letterSpacing: -.1),
                  child: n.message,
                ),
              ),
            ),
            if (n.onTap != null) ...[
              const SizedBox(width: 6),
              _Words(animation: _in, leaving: _leaving, child: Icon(Icons.chevron_right_rounded, size: 19, color: ink.withValues(alpha: .6))),
            ],
          ],
        ),
      ),
    );
    final glass = AnimatedBuilder(
      animation: _in,
      child: Padding(padding: EdgeInsets.only(top: top, bottom: _Outline.foot), child: body),
      builder: (context, child) {
        final outline = _Outline(_in.value, top, _leaving);
        return Stack(
          children: [
            Positioned.fill(
              child: ClipPath(
                clipper: outline,
                child: LayoutBuilder(
                  builder: (context, c) {
                    if (n.overVideo) return ColoredBox(color: Liquid.overVideo(.88));
                    final body = outline.bodyIn(c.biggest);
                    return LiquidDrop(radius: body.tlRadiusX, body: body.outerRect, dense: .35);
                  },
                ),
              ),
            ),
            Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _DropLight(outline, day)))),
            // (an older one is only its glass: what it says would show through the one in front)
            AnimatedOpacity(opacity: widget.behind > 0 ? 0 : 1, duration: const Duration(milliseconds: 220), child: child),
          ],
        );
      },
    );
    final k = math.min(widget.behind, LiquidNotices.most);
    return Semantics(
      liveRegion: true,
      container: true,
      child: IgnorePointer(
        ignoring: _leaving || k > 0,
        // the older ones: smaller, their lower edge showing under the new one
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: k.toDouble()),
          duration: Liquid.still(context) ? Duration.zero : Liquid.time(620),
          curve: Liquid.softSpring,
          builder: (context, k, child) {
            final s = 1 - k * .075;
            return Visibility.maintain(
              visible: widget.behind < LiquidNotices.most,
              child: Transform(
                alignment: Alignment.topCenter,
                transform: Matrix4.translationValues(0, k * 9 + (1 - s) * (top + _Drop.bead), 0)..scaleByDouble(s, s, 1, 1),
                child: child,
              ),
            );
          },
          child: AnimatedBuilder(
            animation: _pull,
            builder: (context, child) {
              // (pulled down it stretches, like a drop that is held at the top)
              final down = math.max(0.0, _pull.value);
              return Transform(
                alignment: Alignment.topCenter,
                transform: Matrix4.translationValues(0, math.min(0, _pull.value) + down * .3, 0)..scaleByDouble(1 - down * .0012, 1 + down * .004, 1, 1),
                child: child,
              );
            },
            child: MouseRegion(
              cursor: n.onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
              onEnter: (_) => _hold(true),
              onExit: (_) => _hold(false),
              child: GestureDetector(
                onTap: n.onTap == null
                    ? null
                    : () {
                        _leave();
                        n.onTap!();
                      },
                onVerticalDragStart: (_) => _hold(true),
                onVerticalDragUpdate: (d) => _pull.value = (_pull.value + d.delta.dy).clamp(-90.0, 70.0),
                onVerticalDragCancel: () => _hold(false),
                onVerticalDragEnd: (d) {
                  final speed = d.primaryVelocity ?? 0;
                  if (_pull.value < -18 || speed < -250) return _leave();
                  _hold(false);
                  _pull.animateWith(SpringSimulation(SpringDescription(mass: 1, stiffness: 380, damping: Liquid.settle(380, 16)), _pull.value, 0, speed));
                },
                child: Material(type: MaterialType.transparency, child: glass),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The icon, on a small bead of the accent: there as soon as the drop is. It rides in the middle
/// of the drop, and goes to its end of the pill as that opens.
class _Icon extends StatelessWidget {
  const _Icon({required this.icon, required this.animation, required this.leaving});
  final IconData icon;
  final Animation<double> animation;
  final bool leaving;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: animation,
    builder: (context, child) {
      final t = animation.value;
      final drop = _Drop.at(t, leaving);
      final pop = leaving ? const Interval(.1, .4).transform(t) : Liquid.spring.transform(const Interval(.14, .6).transform(t));
      return _Ride(
        open: drop.open,
        lift: drop.lift,
        child: Opacity(
          opacity: pop.clamp(0.0, 1.0),
          child: Transform.scale(scale: .4 + .6 * pop, child: child),
        ),
      );
    },
    child: Container(
      width: 32,
      height: 32,
      decoration: LiquidDecoration(shape: BoxShape.circle, color: VyseColors.accent),
      child: Icon(icon, size: 18, color: VyseColors.onAccent),
    ),
  );
}

class _Ride extends SingleChildRenderObjectWidget {
  const _Ride({required this.open, required this.lift, super.child});
  final double open, lift;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderRide(open, lift);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) => (renderObject as _RenderRide)
    ..open = open
    ..lift = lift
    ..markNeedsPaint();
}

class _RenderRide extends RenderProxyBox {
  _RenderRide(this.open, this.lift);
  double open, lift;

  /// The notice's width: the limited box round its row.
  double get _wide {
    RenderObject? p = parent;
    while (p != null && p is! RenderConstrainedBox) {
      p = p.parent;
    }
    return p is RenderBox && p.hasSize ? p.size.width : size.width;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final middle = _wide / 2 - (8 + size.width / 2);
    super.paint(context, offset + Offset(middle * (1 - open.clamp(0.0, 1.0)), lift));
  }
}

/// The words: out of focus until the pill has room for them.
class _Words extends StatelessWidget {
  const _Words({required this.animation, required this.leaving, required this.child});
  final Animation<double> animation;
  final bool leaving;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: animation,
    child: child,
    builder: (context, child) {
      final t = animation.value;
      final v = leaving ? const Interval(.68, 1).transform(t) : Curves.easeOut.transform(const Interval(.44, .78).transform(t));
      final haze = Liquid.handheld ? 0.0 : (1 - v) * 7;
      return Opacity(
        opacity: v,
        child: Transform.translate(
          offset: Offset(-14 * (1 - v), 0),
          child: ImageFiltered(
            enabled: haze > .2,
            imageFilter: ui.ImageFilter.blur(sigmaX: haze, sigmaY: haze, tileMode: TileMode.decal),
            child: child,
          ),
        ),
      );
    },
  );
}

/// Where the drop is at a moment of its coming (0 to 1) or its going (1 to 0).
class _Drop {
  const _Drop(this.lift, this.open, this.tall, this.thread);

  /// The size of the bead before it opens.
  static const bead = 48.0;

  /// How far above its place it is (negative), how far it has opened sideways (0 a bead, 1 the
  /// pill, a little more as it overshoots), how much taller than it is at rest, and how thick
  /// the thread it hangs on is (0: it has let go).
  final double lift, open, tall, thread;

  static const _high = 110.0;

  static double _fall(double t) => -_high * (1 - Liquid.springy(7, 1.2).transform(const Interval(0, .62).transform(t)));

  static _Drop at(double t, bool leaving) {
    if (t >= 1) return const _Drop(0, 1, 0, 0);
    if (leaving) {
      final open = Curves.easeInOutCubic.transform(const Interval(.4, .96).transform(t));
      final rise = Curves.easeInCubic.transform(1 - const Interval(0, .52).transform(t));
      return _Drop(-_high * rise, open, rise * .5, math.sin(rise * math.pi));
    }
    final fall = _fall(t);
    final speed = (fall - _fall(math.max(0, t - .02))).abs();
    final open = Liquid.springy(6.4, 1.2).transform(const Interval(.24, 1).transform(t));
    // (it is drawn out by its speed, and flattened as it lands and pours)
    final pour = math.sin(const Interval(.26, .58).transform(t) * math.pi);
    return _Drop(fall, open, (speed * .02).clamp(0.0, .45) - pour * .14, 1 - const Interval(.1, .3).transform(t));
  }
}

/// The notice's outline at a moment, with the thread it hangs on.
class _Outline extends CustomClipper<Path> {
  _Outline(this.t, this.top, this.leaving);

  (Size, Path)? _made;
  RRect _own = RRect.zero;

  /// The drop itself in a box of [size], without its thread.
  RRect bodyIn(Size size) {
    getClip(size);
    return _own;
  }
  final double t, top;
  final bool leaving;

  /// Room kept under the pill, for the drop as it overshoots.
  static const foot = 26.0;

  @override
  Path getClip(Size size) {
    final made = _made;
    if (made != null && made.$1 == size) return made.$2;
    final path = _make(size);
    _made = (size, path);
    return path;
  }

  Path _make(Size size) {
    final d = _Drop.at(t, leaving);
    final full = Size(size.width, size.height - top - foot);
    final cx = size.width / 2, rest = top + full.height / 2;
    if (t >= 1) return Path()..addRRect(_own = _body(cx, rest, full.width, full.height));
    final bead = math.min(_Drop.bead, full.height);
    final w = math.max(bead * .7, ui.lerpDouble(bead * (1 - d.tall * .35), full.width, d.open)!);
    final h = ui.lerpDouble(bead, full.height, d.open.clamp(0.0, 1.0))! * (1 + d.tall);
    final cy = rest + d.lift;
    final body = Path()..addRRect(_own = _body(cx, cy, w, h));
    if (d.thread <= 0 || cy < 4) return body;
    // wide where it leaves the edge, thin in the middle, wide again at the drop
    final thin = 1 + 15 * d.thread, base = 16 + 26 * d.thread, hold = math.min(w * .42, bead * .46), mid = cy * .45;
    final thread = Path()
      ..moveTo(cx - base, -2)
      ..cubicTo(cx - base * .4, 0, cx - thin, mid * .5, cx - thin, mid)
      ..cubicTo(cx - thin, mid * 1.5, cx - hold, cy - h * .3, cx - hold, cy)
      ..lineTo(cx + hold, cy)
      ..cubicTo(cx + hold, cy - h * .3, cx + thin, mid * 1.5, cx + thin, mid)
      ..cubicTo(cx + thin, mid * .5, cx + base * .4, 0, cx + base, -2)
      ..close();
    return Path.combine(PathOperation.union, body, thread);
  }

  static RRect _body(double cx, double cy, double w, double h) =>
      RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(cx, cy), width: w, height: h), Radius.circular(math.min(26, math.min(w, h) / 2)));

  @override
  bool shouldReclip(_Outline old) => old.t != t || old.top != top || old.leaving != leaving;
}

class _DropLight extends CustomPainter {
  _DropLight(this.shape, this.day) : super(repaint: Liquid.tuned);
  final _Outline shape;
  final bool day;

  @override
  void paint(Canvas canvas, Size size) {
    final path = shape.getClip(size);
    Liquid.lightPath(canvas, path, path.getBounds(), onLight: day);
  }

  @override
  bool shouldRepaint(_DropLight old) => old.shape.t != shape.t || old.shape.top != shape.top || old.shape.leaving != shape.leaving || old.day != day;
}
