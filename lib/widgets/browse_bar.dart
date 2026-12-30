import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/lang.dart';
import '../core/layout.dart';
import '../core/look.dart';
import '../core/theme.dart';
import '../dpad/dpad_traversal.dart';
import 'common.dart';
import 'liquid.dart';
import '../core/liquid.dart';

/// One thing a [PickMenu] offers: its value, its name, and a quiet word after it.
typedef Pick<T> = ({T value, String label, String? note});

/// The room on either side of a word in the bar.
const _room = 11.0;

/// The one row over a page of titles (Discover, Movies, TV Shows, Anime): what kind as plain
/// words, the rest as small menus that say what is picked, search and filters at the far end.
/// Too narrow for all of it, the kinds become a menu too and the row slides.
class BrowseBar extends StatelessWidget {
  const BrowseBar({super.key, this.kinds, required this.menus, this.trailing = const []});

  /// The words at the start, or the menu in their place on a narrow page.
  final Widget Function(BuildContext context, bool wide)? kinds;
  final List<Widget> menus;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final wide = c.maxWidth >= 860;
      return DpadRail(wholeLine: true, child: Row(children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              if (kinds != null) ...[kinds!(context, wide), SizedBox(width: wide ? 18 : 2)],
              for (final (i, m) in menus.indexed) ...[if (i > 0) SizedBox(width: Liquid.on ? 8 : 2), m],
            ]),
          ),
        ),
        if (trailing.isNotEmpty)
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: c.maxWidth * (c.maxWidth < 420 ? 0.5 : 0.45)),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                for (final w in trailing) ...[const SizedBox(width: 8), w],
              ]),
            ),
          ),
      ]));
    },
  );
}

/// What kind of title, as words with the visor under the one on show.
class KindWords<T> extends StatelessWidget {
  const KindWords({super.key, required this.options, required this.selected, required this.onPick});
  final List<Pick<T>> options;
  final T selected;
  final ValueChanged<T> onPick;

  @override
  Widget build(BuildContext context) => LiquidTrack(selected: selected, inset: const EdgeInsets.symmetric(vertical: 2), child: Row(mainAxisSize: MainAxisSize.min, children: [
    for (final o in options)
      LiquidSpot(id: o.value, child: Pressable(
        onTap: () => onPick(o.value),
        focusRadius: Look.chip,
        builder: (context, hovered, _) {
          final on = o.value == selected;
          return Padding(
            padding: EdgeInsets.symmetric(horizontal: Liquid.on ? 15 : _room),
            child: SizedBox(
              height: 42,
              child: Liquid.on ? Center(child: ownText(o.label, style: TextStyle(fontSize: 15.5, height: 1.2, letterSpacing: -.3, fontWeight: FontWeight.w700, color: on || hovered ? VyseColors.text : VyseColors.textDim))) : Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                ownText(o.label, style: TextStyle(fontSize: 17, height: 1.2, letterSpacing: -.35, fontWeight: FontWeight.w700, color: on || hovered ? VyseColors.text : VyseColors.textFaint)),
                const SizedBox(height: 5),
                Visor(on: on),
                const SizedBox(height: 2),
              ]),
            ),
          );
        },
      )),
  ]));
}

/// A choice folded into one word: what is picked, and the rest of them a press away. Opens a
/// panel under itself (in columns when there are many), or a sheet on a phone.
class PickMenu<T> extends StatelessWidget {
  const PickMenu({super.key, required this.name, required this.options, required this.selected, required this.onPick, this.resting, this.label, this.start = false, this.entry = false});

  /// What is being chosen: "Genre", "Sort".
  final String name;
  final List<Pick<T>> options;
  final T selected;
  final ValueChanged<T> onPick;

  /// The value that narrows nothing: the menu then shows only its [name].
  final T? resting;

  /// What it says instead of the picked option's name ("3 genres").
  final String? label;

  /// Where a remote starts, and lands when it comes into the row.
  final bool start;

  /// Where it lands when it comes into the row, on a page that starts somewhere else.
  final bool entry;

  Future<void> _open(BuildContext context) async {
    if (Layout.isPhone(context)) return _sheet(context);
    final overlay = Overlay.of(context, rootOverlay: true).context.findRenderObject()! as RenderBox;
    final box = context.findRenderObject()! as RenderBox;
    final at = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
    if (Liquid.on) {
      final picked = await showLiquidPanel<(T,)>(
        context,
        from: at,
        place: _Under(at),
        label: name,
        builder: (panel) => SingleChildScrollView(
          padding: const EdgeInsets.all(8),
          child: _choices(panel, options.length > 24 ? 4 : options.length > 10 ? 3 : 1),
        ),
      );
      if (picked != null) onPick(picked.$1);
      return;
    }
    final picked = await showGeneralDialog<(T,)>(
      context: context,
      barrierDismissible: true,
      barrierLabel: name,
      barrierColor: Colors.black.withValues(alpha: .28),
      transitionDuration: Look.quick,
      transitionBuilder: (_, a, _, child) {
        final t = CurvedAnimation(parent: a, curve: Look.curve);
        return FadeTransition(opacity: t, child: SlideTransition(position: Tween(begin: const Offset(0, -.012), end: Offset.zero).animate(t), child: child));
      },
      pageBuilder: (panel, _, _) => CustomSingleChildLayout(
        delegate: _Under(at),
        child: Material(
          color: Look.overlay,
          borderRadius: BorderRadius.circular(Look.panel),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(8),
            child: _choices(panel, options.length > 24 ? 4 : options.length > 10 ? 3 : 1),
          ),
        ),
      ),
    );
    if (picked != null) onPick(picked.$1);
  }

  Future<void> _sheet(BuildContext context) async {
    final picked = await showVyseSheet<(T,)>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Look.overlay,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(Look.sheet))),
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .75),
      builder: (sheet) => SafeArea(
        top: false,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.fromLTRB(26, 24, 26, 8), child: ownText(name, style: Look.heading)),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
              child: LayoutBuilder(builder: (context, c) => _choices(sheet, options.length > 8 ? 2 : 1, width: c.maxWidth)),
            ),
          ),
        ]),
      ),
    );
    if (picked != null) onPick(picked.$1);
  }

  Widget _choices(BuildContext route, int columns, {double? width}) {
    final each = width == null ? (columns == 1 ? 236.0 : 172.0) : width / columns;
    return SizedBox(
      width: each * columns,
      child: Wrap(children: [
        for (final o in options)
          SizedBox(
            width: each,
            child: Pressable(
              onTap: () => Navigator.of(route).pop((o.value,)),
              autofocus: o.value == selected,
              focusRadius: Look.inside(Look.panel, 8),
              builder: (context, hovered, _) {
                final on = o.value == selected;
                return Container(
                  height: width == null ? 42 : 48,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: Look.box(
                    borderRadius: BorderRadius.circular(Look.inside(Look.panel, 8)),
                    color: on ? Look.fillStrong : (hovered ? Look.fill : Colors.transparent),
                  ),
                  child: Row(children: [
                    Flexible(
                      child: ownText(o.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: Look.label.copyWith(color: on || hovered ? VyseColors.text : VyseColors.textSoft)),
                    ),
                    if (o.note != null) ...[
                      const SizedBox(width: 7),
                      Flexible(child: ownText(o.note!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: VyseColors.textFaint))),
                    ],
                  ]),
                );
              },
            ),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final resting = label == null && this.resting != null && selected == this.resting;
    final value = label ?? options.where((o) => o.value == selected).firstOrNull?.label ?? name;
    return Builder(
      builder: (context) => Pressable(
        onTap: () => _open(context),
        autofocusFallback: start,
        railEntry: entry,
        focusRadius: Look.chip,
        builder: (context, hovered, _) => AnimatedContainer(
          duration: Look.quick,
          height: 42,
          padding: EdgeInsetsDirectional.only(start: Liquid.on ? 15 : _room, end: Liquid.on ? 9 : 6),
          decoration: Look.box(borderRadius: BorderRadius.circular(Liquid.on ? 21 : Look.chip), color: hovered ? Look.fillHover : (Liquid.on ? Look.fill : Colors.transparent)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (resting)
              ownText(name, style: Look.label.copyWith(color: hovered ? VyseColors.text : VyseColors.textSoft))
            else ...[
              if (!phone) ...[ownText(name, style: Look.label.copyWith(fontWeight: FontWeight.w500, color: VyseColors.textFaint)), const SizedBox(width: 6)],
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 190),
                child: ownText(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: Look.label.copyWith(color: VyseColors.text)),
              ),
            ],
            const SizedBox(width: 2),
            Icon(Icons.expand_more_rounded, size: 18, color: hovered ? VyseColors.text : VyseColors.textFaint),
          ]),
        ),
      ),
    );
  }
}

/// Everything else there is to narrow by, and how much of it is on. Only its icon on a phone.
class FiltersButton extends StatelessWidget {
  const FiltersButton({super.key, required this.count, required this.onTap});
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    return Pressable(
      onTap: onTap,
      tooltip: phone ? tr('Filters') : null,
      focusRadius: Look.control,
      builder: (context, hovered, pressed) => Squish(
        scale: pressed ? .95 : 1,
        duration: Look.quick,
        child: AnimatedContainer(
          duration: Look.quick,
          height: 40,
          padding: EdgeInsets.symmetric(horizontal: phone ? 11 : 14),
          decoration: Look.box(borderRadius: BorderRadius.circular(Look.control), color: Look.fillFor(hovered)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.tune_rounded, size: 18, color: VyseColors.text),
            if (!phone) ...[const SizedBox(width: 8), Text(tr('Filters'), style: Look.label)],
            if (count > 0) ...[
              const SizedBox(width: 7),
              ownText('$count', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: VyseColors.accent)),
            ],
          ]),
        ),
      ),
    );
  }
}

/// Under the button it came from, or over it when there is more room there; never off the page.
class _Under extends SingleChildLayoutDelegate {
  const _Under(this.at);
  final Rect at;

  static const _gap = 6.0, _edge = 16.0;

  double _below(Size page) => page.height - at.bottom - _gap - _edge;
  double _above() => at.top - _gap - _edge;
  bool _down(Size page) => _below(page) >= 300 || _below(page) >= _above();

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints page) => BoxConstraints(
    maxWidth: math.max(0, page.maxWidth - _edge * 2),
    maxHeight: math.max(0, math.min(440, _down(page.biggest) ? _below(page.biggest) : _above())),
  );

  @override
  Offset getPositionForChild(Size page, Size child) => Offset(
    at.left.clamp(_edge, math.max(_edge, page.width - child.width - _edge)),
    _down(page) ? at.bottom + _gap : at.top - _gap - child.height,
  );

  @override
  bool shouldRelayout(_Under old) => old.at != at;
}
