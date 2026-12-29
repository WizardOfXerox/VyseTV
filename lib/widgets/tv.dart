// TV Material 3 components (androidx.tv.material3), drawn in Flutter on top of the D-pad engine.
//
// Every one is a [Pressable]: the engine moves focus, reveals, scrolls and long-presses, and its
// FocusChrome draws the focus look (a paint-only scale and the border) from the values given
// here. What a component adds is TV M3's colour swap under focus, which rebuilds only the control
// whose focus changed. Nothing here makes a layer, an opacity or a blur.
import 'package:flutter/material.dart';

import '../core/lang.dart';
import '../core/layout.dart' show Layout;
import '../core/liquid.dart';
import '../core/look.dart';
import '../core/tv_theme.dart';
import '../dpad/dpad_traversal.dart' show DpadRail;
import '../dpad/focus_chrome.dart' show FocusRingTarget;
import 'common.dart' show Pressable;

const _clear = Color(0x00000000);

/// [style]'s size, weight and spacing without its colour, so text takes the colour of the
/// surface it is on (light at rest, dark under focus). (`copyWith(color: null)` keeps the colour.)
TextStyle _shape(TextStyle? style, {FontWeight? fontWeight}) => TextStyle(
      fontSize: style?.fontSize,
      fontWeight: fontWeight ?? style?.fontWeight,
      height: style?.height,
      letterSpacing: style?.letterSpacing,
    );

/// TV M3's `Surface` / `ClickableSurface`: a shape with a colour that swaps under focus
/// (container → [focusedContainer], content → [focusedContent]) and grows by [scale].
///
/// [ring]: whether the focus border is drawn too. TV M3 draws one on cards only; buttons, list
/// items and drawer items show focus by their colour.
class TvSurface extends StatelessWidget {
  const TvSurface({
    super.key,
    required this.child,
    required this.onTap,
    required this.radius,
    this.container = _clear,
    this.content,
    this.focusedContainer,
    this.focusedContent,
    this.restingBorder,
    this.scale,
    this.ring = false,
    this.padding = EdgeInsets.zero,
    this.height,
    this.width,
    this.onLongPress,
    this.onFocusChange,
    this.focusNode,
    this.autofocus = false,
    this.autofocusFallback = false,
    this.railEntry = false,
    this.focusable = true,
    this.tooltip,
  });

  final Widget child;
  final VoidCallback? onTap;
  final BorderRadius radius;
  final Color container;
  final Color? content, focusedContainer, focusedContent;

  /// An outline at rest (an outlined button), gone under focus.
  final BorderSide? restingBorder;
  final double? scale;
  final bool ring;
  final EdgeInsets padding;
  final double? height, width;
  final VoidCallback? onLongPress;
  final ValueChanged<bool>? onFocusChange;
  final FocusNode? focusNode;
  final bool autofocus, autofocusFallback, railEntry, focusable;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tv = TvTheme.maybeOf(context);
    return Pressable(
      onTap: onTap,
      onLongPress: onLongPress,
      onFocusChange: onFocusChange,
      focusNode: focusNode,
      autofocus: autofocus,
      autofocusFallback: autofocusFallback,
      railEntry: railEntry,
      focusable: focusable,
      tooltip: tooltip,
      focusScale: scale ?? tv?.surfaceScale ?? 1.1,
      focusGlow: false,
      focusColor: ring ? null : _clear,
      builder: (context, focused, pressed) {
        final fg = focused ? (focusedContent ?? scheme.onInverseSurface) : (content ?? scheme.onSurface);
        return AnimatedContainer(
          duration: TvTheme.colourChange,
          width: width,
          height: height,
          padding: padding,
          decoration: Liquid.on ? LiquidDecoration(color: focused ? (focusedContainer ?? scheme.inverseSurface) : (container.a == 0 && restingBorder != null ? Look.fill : container), borderRadius: radius) : BoxDecoration(
            color: focused ? (focusedContainer ?? scheme.inverseSurface) : container,
            borderRadius: radius,
            border: !focused && restingBorder != null ? Border.fromBorderSide(restingBorder!) : null,
          ),
          child: IconTheme.merge(
            data: IconThemeData(color: fg),
            child: DefaultTextStyle.merge(style: TextStyle(color: fg), child: child),
          ),
        );
      },
    );
  }
}

/// TV M3's `Button` (filled), `OutlinedButton` and `WideButton`: a pill 40 dp tall, label large.
/// At rest a filled one is the light pill a little see-through; under focus it is solid, with
/// dark content.
class TvButton extends StatelessWidget {
  const TvButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.outlined = false,
    this.subtitle,
    this.focusNode,
    this.autofocus = false,
    this.railEntry = false,
    this.minWidth = 0,
  });

  /// TV M3's `OutlinedButton`.
  const TvButton.outlined({super.key, required this.label, required this.onTap, this.icon, this.focusNode, this.autofocus = false, this.railEntry = false, this.minWidth = 0})
      : outlined = true,
        subtitle = null;

  /// TV M3's `WideButton`: a title and a line under it, left-aligned.
  const TvButton.wide({super.key, required this.label, required this.onTap, this.icon, required String this.subtitle, this.focusNode, this.autofocus = false, this.railEntry = false, this.minWidth = 0})
      : outlined = false;

  final String label;
  final String? subtitle;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool outlined;
  final FocusNode? focusNode;
  final bool autofocus;

  /// Where a D-pad comes into the [DpadRail] the button is in.
  final bool railEntry;
  final double minWidth;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final wide = subtitle != null;
    final h = wide ? 56.0 : 40.0;
    return TvSurface(
      onTap: onTap,
      focusNode: focusNode,
      autofocus: autofocus,
      railEntry: railEntry,
      radius: BorderRadius.circular(wide ? 16 : 14),
      height: h,
      scale: TvTheme.maybeOf(context)?.buttonScale,
      padding: EdgeInsets.symmetric(horizontal: wide ? 16 : (icon == null ? 20 : 16)),
      container: scheme.onSurface.withValues(alpha: outlined ? .13 : (wide ? .1 : .86)),
      content: outlined || wide ? scheme.onSurface : scheme.surface,
      focusedContainer: scheme.onSurface,
      focusedContent: scheme.onInverseSurface,
      child: ConstrainedBox(
        constraints: BoxConstraints(minWidth: minWidth),
        child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
          if (icon != null) ...[Icon(icon, size: 20), const SizedBox(width: 8)],
          if (wide)
            Flexible(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                ownText(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: _shape(text.titleSmall)),
                ownText(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: _shape(text.bodySmall)),
              ]),
            )
          else
            ownText(label, maxLines: 1, style: _shape(text.labelLarge, fontWeight: FontWeight.w600)),
        ]),
      ),
    );
  }
}

/// TV M3's `IconButton` / `OutlinedIconButton`: a 40 dp circle.
class TvIconButton extends StatelessWidget {
  const TvIconButton({super.key, required this.icon, required this.label, required this.onTap, this.outlined = true, this.size = 40, this.focusNode});
  final IconData icon;

  /// Read by a screen reader and shown to a mouse (never on a TV: see `tooltipWait`).
  final String label;
  final VoidCallback? onTap;
  final bool outlined;
  final double size;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return TvSurface(
      onTap: onTap,
      focusNode: focusNode,
      tooltip: label,
      radius: BorderRadius.circular(size * .35),
      width: size,
      height: size,
      scale: TvTheme.maybeOf(context)?.buttonScale,
      container: scheme.onSurface.withValues(alpha: outlined ? .13 : .2),
      content: scheme.onSurface,
      focusedContainer: scheme.onSurface,
      focusedContent: scheme.onInverseSurface,
      child: Center(child: Icon(icon, size: size * .5)),
    );
  }
}

/// TV M3's cards (`StandardCardContainer`, `ClassicCard`, `CompactCard`, `WideClassicCard`):
/// [image] in a rounded frame that the focus border goes round, with [title] and [subtitle]
/// under it ([below] true) or beside it. The whole card grows by 1.1 under focus.
///
/// Leave room around a card: it grows by 5 % of its size on each side without anything moving,
/// so a row needs gaps of about 10 % of a card's width (TV M3's grid: 20 dp) and as much above
/// and below.
class TvCard extends StatelessWidget {
  const TvCard({
    super.key,
    required this.image,
    required this.onTap,
    this.title,
    this.subtitle,
    this.aspectRatio,
    this.below = true,
    this.onLongPress,
    this.label,
    this.focusNode,
    this.autofocus = false,
  });

  /// What fills the frame (a picture, or a picture with things over it: a CompactCard's title
  /// on its scrim, a progress bar).
  final Widget image;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final String? title, subtitle;

  /// The frame's shape. Null: it fills the height the card is given, less the text under it.
  final double? aspectRatio;

  /// Text under the frame (StandardCardContainer, ClassicCard) or beside it (WideClassicCard).
  final bool below;

  /// For a screen reader, when there is no [title].
  final String? label;
  final FocusNode? focusNode;
  final bool autofocus;

  static const radius = BorderRadius.all(Radius.circular(16));

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    Widget frame = FocusRingTarget(
      child: ClipRRect(
        borderRadius: radius,
        child: ColoredBox(color: scheme.surfaceContainerHigh, child: image),
      ),
    );
    if (aspectRatio != null) frame = AspectRatio(aspectRatio: aspectRatio!, child: frame);
    final words = [
      if (title != null) ownText(title!, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
      if (subtitle != null) ownText(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
    ];
    return Semantics(
      label: title == null ? label : null,
      child: Pressable(
        onTap: onTap,
        onLongPress: onLongPress,
        focusNode: focusNode,
        autofocus: autofocus,
        focusScale: TvTheme.maybeOf(context)?.cardScale ?? 1.1,
        focusGlow: false,
        focusRadius: 16,
        builder: (context, focused, pressed) => words.isEmpty
            ? frame
            : below
                ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    if (aspectRatio != null) frame else Expanded(child: frame),
                    const SizedBox(height: 8),
                    ...words,
                  ])
                : Row(children: [
                    frame,
                    const SizedBox(width: 16),
                    Expanded(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: words)),
                  ]),
      ),
    );
  }

  /// How tall the text under a card is ([title], and [subtitle] when there is one), for rows
  /// that size their cards.
  static double textHeight(BuildContext context, {bool subtitle = false}) {
    final text = Theme.of(context).textTheme;
    final scaler = MediaQuery.textScalerOf(context);
    double line(TextStyle? s) => scaler.scale(s?.fontSize ?? 14) * (s?.height ?? 1.4);
    // (rounded up: a row a hair shorter than its text overflows)
    return (8 + line(text.titleSmall) + (subtitle ? line(text.bodySmall) : 0)).ceilToDouble();
  }
}

/// TV M3's `ListItem` / `DenseListItem`: leading, headline, supporting text and trailing, on a
/// row that turns light under focus and grows by 1.05.
class TvListItem extends StatelessWidget {
  const TvListItem({
    super.key,
    required this.headline,
    required this.onTap,
    this.supporting,
    this.leading,
    this.trailing,
    this.selected = false,
    this.dense = false,
    this.focusNode,
    this.autofocus = false,
    this.autofocusFallback = false,
    this.content,
  });

  final String headline;
  final String? supporting;
  final Widget? leading, trailing;
  final VoidCallback? onTap;
  final bool selected, dense;
  final FocusNode? focusNode;
  final bool autofocus;

  /// Where a D-pad lands when nothing on the page asks for focus (the list's selected row).
  final bool autofocusFallback;

  /// The text and icons at rest, when not the theme's (a warning row).
  final Color? content;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final h = supporting == null ? (dense ? 40.0 : 48.0) : (dense ? 56.0 : 64.0);
    return TvSurface(
      onTap: onTap,
      focusNode: focusNode,
      autofocus: autofocus,
      autofocusFallback: autofocusFallback,
      radius: BorderRadius.circular(16),
      height: h,
      scale: TvTheme.maybeOf(context)?.listScale,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      container: selected ? scheme.secondaryContainer : _clear,
      content: content ?? (selected ? scheme.onSecondaryContainer : null),
      child: Row(children: [
        if (leading != null) ...[IconTheme.merge(data: const IconThemeData(size: 24), child: leading!), const SizedBox(width: 16)],
        Expanded(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            ownText(headline, maxLines: 1, overflow: TextOverflow.ellipsis, style: _shape((dense ? text.titleSmall : text.titleMedium))),
            // (the content colour, not an Opacity: that would be a layer per row at rest)
            if (supporting != null) ownText(supporting!, maxLines: 1, overflow: TextOverflow.ellipsis, style: _shape(text.bodySmall)),
          ]),
        ),
        if (trailing != null) ...[const SizedBox(width: 16), trailing!],
      ]),
    );
  }
}

/// TV M3's chips (`FilterChip`, `AssistChip`, `SuggestionChip`): 32 dp, 8 dp corners.
class TvChip extends StatelessWidget {
  const TvChip({super.key, required this.label, required this.onTap, this.selected = false, this.icon, this.focusNode});
  final String label;
  final VoidCallback? onTap;
  final bool selected;
  final IconData? icon;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return TvSurface(
      onTap: onTap,
      focusNode: focusNode,
      // (TV M3's chips keep their size under focus: the light fill says it, and a long chip
      // grown by a tenth would cover its neighbours)
      scale: 1,
      radius: BorderRadius.circular(12),
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      container: scheme.onSurface.withValues(alpha: selected ? .22 : .09),
      content: selected ? scheme.onSurface : scheme.onSurfaceVariant,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (selected || icon != null) ...[Icon(selected ? Icons.check_rounded : icon, size: 18), const SizedBox(width: 8)],
        ownText(label, style: _shape(Theme.of(context).textTheme.labelLarge)),
      ]),
    );
  }
}

/// TV M3's `TabRow`: pill tabs in a row that a D-pad moves along. With [selectOnFocus] a tab is
/// chosen as focus reaches it (TV M3's way); without, on OK (tabs that load a whole page, so
/// passing over them builds nothing).
class TvTabRow extends StatelessWidget {
  const TvTabRow({super.key, required this.tabs, required this.selected, required this.onSelect, this.selectOnFocus = true, this.underline = false});
  final List<String> tabs;
  final int selected;
  final ValueChanged<int> onSelect;
  final bool selectOnFocus;

  /// The underlined indicator (filters) instead of the pill (page tabs).
  final bool underline;

  @override
  Widget build(BuildContext context) => DpadRail(
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < tabs.length; i++)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: tvTab(context, label: tabs[i], selected: i == selected, onSelect: () => onSelect(i), selectOnFocus: selectOnFocus, underline: underline),
            ),
        ]),
      );
}

/// One tab of a [TvTabRow], for a page that keeps a tab widget of its own (in a [DpadRail]).
Widget tvTab(
  BuildContext context, {
  required String label,
  required bool selected,
  required VoidCallback onSelect,
  bool selectOnFocus = true,
  bool underline = false,
}) {
  final scheme = Theme.of(context).colorScheme;
  final text = Theme.of(context).textTheme;
  return TvSurface(
    onTap: onSelect,
    onFocusChange: selectOnFocus ? (on) => on && !selected ? onSelect() : null : null,
    autofocusFallback: selected,
    railEntry: selected,
    radius: BorderRadius.circular(20),
    height: 36,
    padding: const EdgeInsets.symmetric(horizontal: 16),
    container: !underline && selected ? scheme.onSurface.withValues(alpha: .12) : _clear,
    content: selected ? scheme.onSurface : scheme.onSurfaceVariant,
    child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
      ownText(label, style: _shape(text.titleSmall, fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
      if (underline) ...[
        const SizedBox(height: 3),
        Container(height: 2, width: 20, color: selected ? scheme.primary : _clear),
      ],
    ]),
  );
}

/// TV M3's carousel indicator: 8 dp dots, 8 dp apart; the current one white, the rest white at
/// 30 %.
class TvIndicatorRow extends StatelessWidget {
  const TvIndicatorRow({super.key, required this.count, required this.index, this.onTap});
  final int count, index;

  /// A mouse or a finger can pick a slide; a D-pad passes the dots over.
  final ValueChanged<int>? onTap;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < count; i++)
          Pressable(
            onTap: onTap == null ? null : () => onTap!(i),
            focusable: false,
            builder: (context, hovered, _) => Padding(
              padding: EdgeInsetsDirectional.only(start: i == 0 ? 0 : 8),
              child: DecoratedBox(
                decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white.withValues(alpha: i == index ? 1 : (hovered ? .6 : .3))),
                child: const SizedBox.square(dimension: 8),
              ),
            ),
          ),
      ]);
}

/// TV M3's `NavigationDrawerItem`: an icon in the slim rail, with its label beside it once the
/// drawer opens ([open]). A pill that turns light under focus (and grows by 1.05); the selected
/// section keeps a quiet pill of its own. [icon] is drawn in the colour it is given.
///
/// A function, not a widget: the rail's entries keep their own names where focus is described
/// ("_RailItem in SideRail"), as the D-pad tests read them.
Widget tvRailEntry(
  BuildContext context, {
  required VoidCallback onTap,
  required double height,
  required bool open,
  required String label,
  required Widget Function(Color color) icon,
  bool selected = false,
  FocusNode? focusNode,
}) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    const pill = 40.0;
    return Pressable(
      onTap: onTap,
      focusNode: focusNode,
      focusScale: TvTheme.maybeOf(context)?.listScale ?? 1.05,
      focusGlow: false,
      focusColor: _clear,
      builder: (context, focused, pressed) {
        final fg = focused ? scheme.onInverseSurface : (selected ? scheme.onSurface : scheme.onSurfaceVariant);
        return SizedBox(
          height: height,
          child: Stack(children: [
           if (selected && !focused) const PositionedDirectional(start: 0, top: 0, bottom: 0, child: Center(child: Visor(axis: Axis.vertical, thickness: 4))),
           Center(
            child: AnimatedContainer(
              duration: TvTheme.colourChange,
              height: pill,
              margin: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: focused ? scheme.inverseSurface : _clear,
                borderRadius: BorderRadius.circular(pill / 2),
              ),
              child: Row(children: [
                SizedBox(width: Layout.railCollapsed - 24, child: Center(child: icon(fg))),
                Expanded(
                  child: AnimatedOpacity(
                    opacity: open ? 1 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: ownText(
                      label,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleMedium?.copyWith(color: fg, fontWeight: selected ? FontWeight.w700 : FontWeight.w500),
                    ),
                  ),
                ),
              ]),
            ),
          ),
          ]),
        );
      },
    );
}
