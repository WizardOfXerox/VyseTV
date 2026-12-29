import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/look.dart';
import '../../widgets/common.dart';
import 'player_menus.dart' show MenuInk, MenuSlide, PanelFit;
import 'tv_menus.dart' show TvMenuScope;
import '../../widgets/liquid.dart';
import '../../core/liquid.dart';

/// The menus of the player's own layout (player_stage.dart).
///
/// There is no box. The row of tools along the foot is the menu bar: press Episodes and the
/// episodes rise out of the foot over the picture, press Speed and the speeds take their place,
/// press it again and they are gone. The picture keeps its size and place and darkens towards the
/// foot ([DeckShade]), and the menu stands on that shade: its name large at the left, what is in
/// it beside that in columns. Where there is no room for columns (a phone, a small window) the
/// name goes on top and the menu is the list the classic card has.

/// Told to what stands on a deck, so a menu can lay itself out for it.
class DeckScope extends InheritedWidget {
  const DeckScope({super.key, required this.columns, required super.child});

  /// There is room for things side by side.
  final bool columns;

  static DeckScope? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<DeckScope>();

  @override
  bool updateShouldNotify(DeckScope old) => old.columns != columns;
}

/// The dark the menus stand on, over the whole picture: nearly black at the foot, the picture
/// still there at the top.
class DeckShade extends StatelessWidget {
  const DeckShade({super.key, required this.open});
  final bool open;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: AnimatedOpacity(
      opacity: open ? 1 : 0,
      duration: Duration(milliseconds: open ? 260 : 200),
      curve: Curves.easeOut,
      child: const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x1F000000), Color(0x80000000), Color(0xE0000000), Color(0xF7000000)],
            stops: [0, .26, .56, 1],
          ),
        ),
        child: SizedBox.expand(),
      ),
    ),
  );
}

/// One menu on the shade. It rises as it opens, and one menu slides into the next.
class DeckFrame extends StatefulWidget {
  const DeckFrame({
    super.key,
    required this.open,
    required this.title,
    required this.body,
    required this.side,
    required this.top,
    required this.bottom,
    required this.onClose,
    this.detail,
    this.index = 0,
    this.back,
    this.onBack,
    this.wide = false,
  });
  final bool open;
  final String title;

  /// What it has in use, under its name ("English").
  final String? detail;

  /// Which menu it is: another number slides.
  final int index;
  final Widget Function(PanelFit fit) body;

  /// How far it keeps from the sides, from the top, and from the foot (the rail and the tools).
  final double side, top, bottom;
  final VoidCallback onClose;

  /// The menu this one was opened from, and the way back to it.
  final String? back;
  final VoidCallback? onBack;

  /// It goes across the whole width under its name, rather than beside it (a strip of pictures).
  final bool wide;

  @override
  State<DeckFrame> createState() => _DeckFrameState();
}

class _DeckFrameState extends State<DeckFrame> with SingleTickerProviderStateMixin {
  late final _t = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
    reverseDuration: const Duration(milliseconds: 180),
    value: widget.open ? 1 : 0,
  );
  late final _v = CurvedAnimation(parent: _t, curve: MenuInk.ease, reverseCurve: Curves.easeInCubic);

  @override
  void didUpdateWidget(DeckFrame old) {
    super.didUpdateWidget(old);
    if (old.open != widget.open) widget.open ? _t.forward() : _t.reverse();
  }

  @override
  void dispose() {
    _v.dispose();
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final safe = MediaQuery.paddingOf(context);
      final short = box.maxHeight < 520;
      final left = widget.side + safe.left, right = widget.side + safe.right;
      final width = box.maxWidth - left - right;
      final columns = !short && width >= 900;
      // the name beside the menu, where that leaves the columns their room
      final beside = columns && !widget.wide && width >= 1160;
      final room = math.max(120.0, box.maxHeight - widget.top - widget.bottom);
      final head = (beside ? 0.0 : (short ? 42.0 : (columns ? 62.0 : 52.0))) + (Liquid.on ? (short ? 20.0 : 36.0) : 0);
      final body = math.max(90.0, math.min(room - head, columns ? 480.0 : 520.0));
      final fit = PanelFit(right: right, bottom: widget.bottom, maxBody: body, narrow: true, tv: columns);

      Widget content() {
        Widget menu = MenuSlide(
          index: widget.index,
          child: ConstrainedBox(constraints: BoxConstraints(maxHeight: body), child: widget.body(fit)),
        );
        if (columns) menu = TvMenuScope(child: menu);
        menu = DeckScope(columns: columns, child: menu);
        final name = _Name(
          title: widget.title,
          detail: widget.detail,
          back: widget.back,
          onBack: widget.onBack,
          size: beside ? 42 : (short ? 20 : (columns ? 34 : 25)),
          under: beside,
        );
        final close = _Close(onTap: widget.onClose, size: short ? 36 : 42);
        // (on glass the menu is a panel of it, standing on the bar)
        Widget on(Widget child) => Liquid.on ? LiquidPane(radius: short ? 24 : Look.sheet, painted: true, dark: true, tint: .72, padding: EdgeInsets.all(short ? 10 : 18), child: child) : child;
        if (beside) {
          return on(Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 236, child: name),
              const SizedBox(width: 12),
              Expanded(child: menu),
              const SizedBox(width: 12),
              close,
            ],
          ));
        }
        return on(Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: short ? 42.0 : (columns ? 62.0 : 52.0),
              child: Align(alignment: Alignment.topCenter, child: Row(children: [Expanded(child: name), close])),
            ),
            menu,
          ],
        ));
      }

      // (nothing is built while it is shut)
      final child = !widget.open && _t.isDismissed ? null : content();
      return AnimatedBuilder(
        animation: _t,
        child: child,
        builder: (context, child) {
          if (child == null || _t.isDismissed) return const SizedBox.shrink();
          final v = _v.value.clamp(0.0, 1.0);
          return Stack(
            children: [
              PositionedDirectional(
                start: left,
                end: right,
                bottom: widget.bottom,
                child: IgnorePointer(
                  ignoring: !widget.open,
                  // (a click between two choices is not a click on the picture)
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {},
                    child: Opacity(
                      opacity: v,
                      // (glass swells up out of the bar)
                      child: Liquid.on
                          ? Transform(
                              alignment: Alignment.bottomCenter,
                              transform: Matrix4.diagonal3Values(.9 + .1 * (widget.open ? Liquid.softSpring.transform(_t.value) : v), .8 + .2 * (widget.open ? Liquid.softSpring.transform(_t.value) : v), 1),
                              child: child,
                            )
                          : Transform.translate(offset: Offset(0, 44 * (1 - v)), child: child),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      );
    },
  );
}

class _Name extends StatelessWidget {
  const _Name({required this.title, required this.detail, required this.back, required this.onBack, required this.size, required this.under});
  final String title;
  final String? detail, back;
  final VoidCallback? onBack;
  final double size;

  /// The detail goes under the name, not beside it.
  final bool under;

  @override
  Widget build(BuildContext context) {
    final detail = this.detail?.trim() ?? '';
    final name = ownText(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Look.display(size).copyWith(color: Colors.white));
    final words = ownText(
      detail,
      maxLines: under ? 3 : 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: under ? 15 : 13.5, height: 1.35, fontWeight: FontWeight.w500, color: MenuInk.dim),
    );
    final way = onBack == null
        ? null
        : Pressable(
            tooltip: back == null ? tr('Back to the menu') : tr('Back to {name}', {'name': back}),
            onTap: onBack,
            builder: (context, hovered, _) => Padding(
              padding: const EdgeInsetsDirectional.only(end: 10, top: 6, bottom: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.arrow_back_rounded, size: under ? 18 : 22, color: hovered ? Colors.white : MenuInk.body),
                  if (under && back != null) ...[
                    const SizedBox(width: 8),
                    ownText(back!, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: hovered ? Colors.white : MenuInk.body)),
                  ],
                ],
              ),
            ),
          );
    if (under) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          ?way,
          FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart, child: name),
          if (detail.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: words),
        ],
      );
    }
    return Row(
      children: [
        ?way,
        Flexible(child: name),
        if (detail.isNotEmpty) ...[
          const SizedBox(width: 14),
          Flexible(child: Padding(padding: const EdgeInsets.only(top: 3), child: words)),
        ],
        const SizedBox(width: 12),
      ],
    );
  }
}

class _Close extends StatelessWidget {
  const _Close({required this.onTap, required this.size});
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: tr('Close menu'),
    onTap: onTap,
    focusable: false,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: Look.quick,
      width: size,
      height: size,
      decoration: Look.box(borderRadius: BorderRadius.circular(size * .36), color: Colors.white.withValues(alpha: hovered ? .22 : .1)),
      child: Icon(Icons.close_rounded, size: size * .52, color: Colors.white),
    ),
  );
}

/// A choice as a card: a quality, a speed. The one in use is white, like Play.
class DeckCard extends StatelessWidget {
  const DeckCard({super.key, required this.label, this.detail, this.selected = false, this.onTap, this.width, this.height = 64, this.size = 19});
  final String label;
  final String? detail;
  final bool selected;
  final VoidCallback? onTap;
  final double? width;
  final double height, size;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    autofocus: selected,
    focusRadius: 18,
    builder: (context, hovered, pressed) => Squish(
      scale: pressed ? .97 : 1,
      duration: Look.quick,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: width,
        constraints: BoxConstraints(minHeight: height, minWidth: 72),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: Look.box(
          borderRadius: BorderRadius.circular(18),
          color: selected ? Colors.white : Colors.white.withValues(alpha: hovered ? .2 : .1),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: width == null ? CrossAxisAlignment.center : CrossAxisAlignment.start,
          children: [
            ownText(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: size,
                height: 1.15,
                fontWeight: FontWeight.w700,
                letterSpacing: tracking(-.5),
                color: selected ? Colors.black : Colors.white,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (detail != null && detail!.isNotEmpty) ...[
              const SizedBox(height: 5),
              ownText(
                detail!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, height: 1.3, fontWeight: FontWeight.w500, color: selected ? const Color(0xB3000000) : MenuInk.dim),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}
