import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/theme.dart';
import '../../core/lean.dart';
import '../../core/platform/tizen_tv.dart' show LinuxTv;
import '../../data/anime/anime_sources.dart' show animeServers;
import '../../data/app_settings.dart';
import '../../data/playback/player_engine.dart';
import '../../data/sources/regions.dart' show regionsLabel;
import '../../data/subtitles/subtitle_style.dart';
import '../../data/subtitles/subtitles.dart' as sub;
import '../../dpad/dpad_traversal.dart';
import '../../dpad/dpad_reveal.dart';
import '../../dpad/input_mode_tracker.dart';
import '../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../widgets/common.dart';
import 'player_deck.dart';
import 'tv_menus.dart';
import '../../core/look.dart';
import '../../widgets/liquid.dart';
import '../../core/liquid.dart';

/// The player's settings panel: a pane of frosted glass above the dock, over the video, with its
/// tabs and what's in them. It's plain Flutter, with no player in it.

abstract final class MenuInk {
  static const title = Color(0xFFF8F8FB);
  static const body = Color(0xE0FFFFFF);
  static const dim = Color(0xA3FFFFFF);
  static const faint = Color(0x66FFFFFF);
  static const hair = Color(0x14FFFFFF);
  static const hover = Color(0x12FFFFFF);

  /// Quick to arrive, slow to settle.
  static const ease = Cubic(.22, 1, .36, 1);
}

enum MenuTab {
  sources('Sources'),
  quality('Quality'),
  audio('Audio'),
  subtitles('Subtitles'),
  speed('Speed'),
  more('More'),

  /// Stream info and the report card (player_info.dart). On a TV a screen of its own, like the
  /// others; in the card it has no tab: More opens it, and More stays lit while it shows.
  info('Stream info');

  const MenuTab(this._label);
  final String _label;
  String get label => tr(_label);
}

/// A phone on its side, or a short window: every pixel of height counts.
bool shortMenus(BuildContext context) => MediaQuery.sizeOf(context).height < 520;

/// On a TV a menu is the whole screen, over the picture: see tv_menus.dart. Each has a button
/// of its own on the controls (Subtitles, Audio, Sources; Settings holds quality, speed and the
/// rest side by side), so there are no tabs to go along and no list of menus to go through. The
/// desktop and phone apps keep the card above the dock.
bool get tvMenus => PlatformDetector.isTV();

/// Rows sit closer on a phone, or in a small window.
bool tightMenus(BuildContext context) {
  final s = MediaQuery.sizeOf(context);
  return s.width < 640 || s.height < 520;
}

// ───────────────────────── The panel ─────────────────────────

/// Where the panel goes in a box of a given size.
@immutable
class PanelFit {
  const PanelFit({required this.right, required this.bottom, required this.maxBody, required this.narrow, this.left, this.width, this.tv = false});

  /// A TV's menu: the whole screen, in columns ([tvMenus]).
  final bool tv;
  final double? left;
  final double right;
  final double? width;
  final double bottom;
  final double maxBody;
  final bool narrow; // no room for two columns

  static const _tabs = 60.0; // the tabs and the space round them
  static const _shortTabs = 48.0;

  factory PanelFit.of(Size box, {required double side, required double top, required double dockH, required EdgeInsets safe}) {
    final w = box.width, h = box.height;
    // a phone on its side, a small window: at the right, using the whole height
    if (h < 520) {
      final bottom = 8 + safe.bottom;
      final room = w - safe.horizontal - 20;
      return PanelFit(
        right: 10 + safe.right,
        width: math.min(room, (w * .52).clamp(340.0, 480.0)),
        bottom: bottom,
        maxBody: math.max(110, h - top - bottom - 8 - _shortTabs),
        narrow: true,
      );
    }
    // a phone held upright: edge to edge
    if (w < 640) {
      return PanelFit(
        left: 10 + safe.left,
        right: 10 + safe.right,
        bottom: dockH + 6,
        maxBody: (h - dockH - top - 96 - _tabs).clamp(180.0, 480.0),
        narrow: true,
      );
    }
    final width = math.min(w - side * 2, w >= 1400 ? 640.0 : 580.0);
    return PanelFit(
      right: side,
      width: width,
      bottom: dockH + 6,
      maxBody: (h - dockH - top - 84 - _tabs).clamp(170.0, 460.0),
      narrow: width < 520,
    );
  }
}

class PlayerPanel extends StatefulWidget {
  const PlayerPanel({
    super.key,
    required this.open,
    required this.tab,
    required this.onTab,
    required this.side,
    required this.top,
    required this.dockH,
    required this.body,
    this.bodyOf,
    this.value,
    this.deck,
    this.onClose,
  });

  /// The player's own layout: the menu stands on the picture over the tools (player_deck.dart),
  /// this far from the foot. Null: the card.
  final double? deck;
  final VoidCallback? onClose;
  final bool open;
  final MenuTab tab;
  final ValueChanged<MenuTab> onTab;
  final double side;
  final double top;
  final double dockH;
  final Widget Function(PanelFit fit) body;

  // ── on a TV only ([tvMenus]) ──

  /// Any menu's contents, not only [tab]'s: Settings shows three of them side by side.
  final Widget Function(MenuTab tab, PanelFit fit)? bodyOf;

  /// What each menu has in use, beside its name ("English", "2160p").
  final String Function(MenuTab tab)? value;

  @override
  State<PlayerPanel> createState() => _PlayerPanelState();
}

class _PlayerPanelState extends State<PlayerPanel> with SingleTickerProviderStateMixin {
  late final _t = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
    reverseDuration: const Duration(milliseconds: 170),
    value: widget.open ? 1 : 0,
  );
  late final _v = CurvedAnimation(parent: _t, curve: MenuInk.ease, reverseCurve: Curves.easeInCubic);

  @override
  void didUpdateWidget(PlayerPanel old) {
    super.didUpdateWidget(old);
    if (old.open != widget.open) widget.open ? _t.forward() : _t.reverse();
    // On a TV, another menu while one is open: once it is built, focus goes to where it starts
    // (the choice in use). In the card the same for Stream info, which More's row opens in place
    // of More itself and whose first row goes back: the row that was pressed is gone either way.
    // Back in More the ring goes to More's tab, where it is when More is opened (the list being
    // left is still sliding out, and its first row must not be taken for the menu's start).
    if (widget.open && old.open && old.tab != widget.tab && (tvMenus || widget.deck != null || widget.tab == MenuTab.info || old.tab == MenuTab.info)) {
      _focusStartSoon(onTab: !tvMenus && widget.deck == null && old.tab == MenuTab.info);
    }
  }

  void _focusStartSoon({bool onTab = false}) {
    final scope = FocusScope.of(context, createDependency: false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || InputModeTracker.currentMode != InputMode.keyboard) return;
      final start = Dpad.firstStop(scope, where: onTab ? (n) => DpadReveal.startsPageElse[n] ?? false : null);
      if (start != null) Dpad.giveFocus(start);
    });
  }

  @override
  void dispose() {
    _v.dispose();
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => tvMenus ? _tv() : widget.deck != null ? _deck(widget.deck!) : LayoutBuilder(
    builder: (context, box) {
      final fit = PanelFit.of(box.biggest, side: widget.side, top: widget.top, dockH: widget.dockH, safe: startToEnd(MediaQuery.paddingOf(context)));
      final tight = tightMenus(context);
      final short = shortMenus(context);
      // nothing is built, and nothing is blurred, while it's shut
      final content = !widget.open && _t.isDismissed
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(short ? 8 : 10, short ? 8 : 10, short ? 8 : 10, short ? 0 : 2),
                  child: MenuSegments<MenuTab>(
                    value: widget.tab == MenuTab.info ? MenuTab.more : widget.tab,
                    height: short ? 34 : (tight ? 36 : 40),
                    fontSize: tight ? 12 : 13,
                    options: [
                      for (final t in MenuTab.values)
                        if (t != MenuTab.info) (t, t.label),
                    ],
                    onChanged: widget.onTab,
                    start: true,
                  ),
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 340),
                  curve: MenuInk.ease,
                  alignment: Alignment.topCenter,
                  child: MenuSlide(
                    index: widget.tab.index,
                    child: ConstrainedBox(constraints: BoxConstraints(maxHeight: fit.maxBody), child: widget.body(fit)),
                  ),
                ),
              ],
            );
      return AnimatedBuilder(
        animation: _v,
        child: content,
        builder: (context, child) {
          if (child == null || _t.isDismissed) return const SizedBox.shrink();
          final v = _v.value.clamp(0.0, 1.0);
          final r = BorderRadius.circular(Look.sheet);
          // The player draws the video on a native surface behind Flutter, where a
          // BackdropFilter can't see it, so the pane always takes the solid look (the blur
          // used to sit here, behind !lightEffects).
          final previewSub = widget.tab == MenuTab.subtitles;
          final Widget pane = DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: r,
              color: const Color(0xFF161618).withValues(alpha: (previewSub ? .74 : (Liquid.on ? .9 : .98)) * v),
            ),
            child: Opacity(opacity: const Interval(.1, 1).transform(v), child: child),
          );
          return Stack(
            children: [
              PositionedDirectional(
                start: fit.left,
                end: fit.right,
                width: fit.width,
                bottom: previewSub ? fit.bottom + 24 : fit.bottom,
                child: IgnorePointer(
                  ignoring: !widget.open,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {}, // keep taps inside the panel from closing it
                    child: Transform.translate(
                      offset: Offset(0, 16 * (1 - v)),
                      child: Transform.scale(
                        scale: .965 + .035 * v,
                        alignment: AlignmentDirectional.bottomEnd,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: r,
                          ),
                          child: CustomPaint(foregroundPainter: Liquid.on ? LiquidEdge(radius: Look.sheet, strength: v) : null, child: ClipRRect(borderRadius: r, child: pane)),
                        ),
                      ),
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

  Widget _deck(double bottom) {
    final info = widget.tab == MenuTab.info;
    return DeckFrame(
      open: widget.open,
      title: widget.tab == MenuTab.more ? tr('Settings') : widget.tab.label,
      detail: widget.tab == MenuTab.speed ? null : _valueOf(widget.tab),
      index: widget.tab.index,
      side: widget.side,
      top: widget.top,
      bottom: bottom,
      onClose: widget.onClose ?? () {},
      back: info ? tr('Settings') : null,
      onBack: info ? () => widget.onTab(MenuTab.more) : null,
      body: widget.body,
    );
  }

  // ── On a TV: the whole screen ──

  String _valueOf(MenuTab t) => widget.value?.call(t).trim() ?? '';

  /// The menus Settings shows side by side.
  static const _settings = [MenuTab.quality, MenuTab.speed, MenuTab.more];

  Widget _pane(MenuTab t, PanelFit fit) => widget.bodyOf?.call(t, fit) ?? (t == widget.tab ? widget.body(fit) : const SizedBox.shrink());

  Widget _tv() => AnimatedBuilder(
    animation: _v,
    builder: (context, _) {
      if (!widget.open && _t.isDismissed) return const SizedBox.shrink();
      const fit = PanelFit(right: 0, bottom: 0, maxBody: double.infinity, narrow: false, tv: true);
      final tab = widget.tab;
      final settings = _settings.contains(tab);
      // (the same widgets from the first frame of the fade to the last: a row that was rebuilt
      // as it finished would be a new row, and the ring on it would be gone)
      return IgnorePointer(
        ignoring: !widget.open,
        child: Opacity(
          // (a fade is an off-screen buffer the size of the screen while it lasts: a TV on the
          // lighter interface gets the menu at once, see core/lean.dart)
          opacity: Lean.on ? 1 : _v.value.clamp(0.0, 1.0),
          // (the shade is painted over the picture, which is never moved or shrunk for a menu)
          child: TvMenuScreen(
            child: MediaQuery(
              // a size up from the card: read from the sofa
              data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.1)),
              child: settings
                  ? TvMenuFrame(
                      title: tr('Settings'),
                      onClose: widget.onClose,
                      // (it opens with the ring in the menu that was asked for)
                      child: TvRails([for (final t in _settings) TvMenuScope(start: t == tab, child: _pane(t, fit))]),
                    )
                  : TvMenuFrame(title: tab.label, detail: _valueOf(tab), onClose: widget.onClose, child: TvMenuScope(child: _pane(tab, fit))),
            ),
          ),
        ),
      );
    },
  );
}

/// Changes what it shows by sliding the way you moved, and only the new one sets the height.
class MenuSlide extends StatefulWidget {
  const MenuSlide({super.key, required this.index, required this.child});
  final int index;
  final Widget child;

  @override
  State<MenuSlide> createState() => _MenuSlideState();
}

class _MenuSlideState extends State<MenuSlide> {
  double _way = 1;

  @override
  void didUpdateWidget(MenuSlide old) {
    super.didUpdateWidget(old);
    if (old.index != widget.index) _way = widget.index > old.index ? 1 : -1;
  }

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: const Duration(milliseconds: 280),
    switchInCurve: MenuInk.ease,
    switchOutCurve: Curves.easeOut,
    layoutBuilder: (current, previous) => Stack(
      fit: StackFit.passthrough,
      clipBehavior: Clip.hardEdge,
      children: [
        for (final p in previous) Positioned(top: 0, left: 0, right: 0, child: p),
        ?current,
      ],
    ),
    transitionBuilder: (child, a) {
      final arriving = child.key == ValueKey(widget.index);
      return FadeTransition(
        opacity: a,
        child: SlideTransition(position: Tween(begin: Offset(.06 * _way * (arriving ? 1 : -1), 0), end: Offset.zero).animate(a), child: child),
      );
    },
    child: KeyedSubtree(key: ValueKey(widget.index), child: widget.child),
  );
}

/// Each row arrives just after the one above it.
class Rise extends StatelessWidget {
  const Rise({super.key, required this.index, required this.child});
  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final delay = math.min(index, 8) * 22.0;
    final total = 320 + delay;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: total.round()),
      curve: Interval(delay / total, 1, curve: MenuInk.ease),
      builder: (context, v, child) => Opacity(
        opacity: v.clamp(0.0, 1.0),
        child: Transform.translate(offset: Offset(0, (1 - v) * 10), child: child),
      ),
      child: child,
    );
  }
}

/// A list that fades out at its ends rather than being cut off.
class MenuScroll extends StatelessWidget {
  const MenuScroll({super.key, required this.children, this.padding = const EdgeInsets.fromLTRB(8, 6, 8, 12)});
  final List<Widget> children;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => EdgeFade(
    shader: (r) => LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: const [Color(0x00FFFFFF), Colors.white, Colors.white, Color(0x00FFFFFF)],
      stops: [0, math.min(.2, 8 / r.height), math.max(.8, 1 - 20 / r.height), 1],
    ).createShader(r),
    child: SingleChildScrollView(
      padding: padding,
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    ),
  );
}

/// A row of choices with one lit thumb that glides between them.
class MenuSegments<T> extends StatelessWidget {
  const MenuSegments({super.key, required this.value, required this.options, required this.onChanged, this.height = 40, this.fontSize = 13, this.start = false});

  /// These are a menu's tabs: with a D-pad the menu opens on the selected one, unless the
  /// tab it shows has a current choice to open on.
  final bool start;
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;
  final double height;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final at = options.indexWhere((o) => o.$1 == value);
    final radius = height * (Liquid.on ? .5 : .34);
    final base = DefaultTextStyle.of(context).style;
    return LayoutBuilder(
      builder: (context, c) {
        final each = c.maxWidth / options.length;
        return Container(
          height: height,
          decoration: Look.box(color: const Color(0x12FFFFFF), borderRadius: BorderRadius.circular(radius)),
          child: Stack(
            children: [
              if (at >= 0)
                AnimatedPositionedDirectional(
                  duration: const Duration(milliseconds: 360),
                  curve: Liquid.on ? Liquid.softSpring : MenuInk.ease,
                  start: at * each + 3,
                  width: each - 6,
                  top: 3,
                  bottom: 3,
                  child: DecoratedBox(
                    decoration: Look.box(
                      borderRadius: BorderRadius.circular(radius - 3),
                      color: const Color(0x30FFFFFF),
                    ),
                  ),
                ),
              // one row to a D-pad: coming up or down into it lands on the tab that is showing
              DpadRail(
                child: Row(
                  children: [
                    for (final (v, label) in options)
                      Expanded(
                        child: Pressable(
                          onTap: () => onChanged(v),
                          autofocusFallback: start && v == value,
                          builder: (context, hovered, _) => Center(
                            child: AnimatedDefaultTextStyle(
                              duration: const Duration(milliseconds: 200),
                              style: base.merge(
                                TextStyle(
                                  fontSize: fontSize,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: -.1,
                                  color: v == value ? Colors.white : (hovered ? MenuInk.body : MenuInk.dim),
                                ),
                              ),
                              child: ownText(label, maxLines: 1, overflow: TextOverflow.fade, softWrap: false),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// On a TV, once what [state] just changed is on screen: the ring goes one column to the right,
/// as the Right key would take it (OK on a language goes on into its subtitles).
void stepRightSoon(State state) => WidgetsBinding.instance.addPostFrameCallback((_) {
  if (!state.mounted || InputModeTracker.currentMode != InputMode.keyboard) return;
  FocusManager.instance.primaryFocus?.focusInDirection(mirrored(TraversalDirection.right));
});

class MenuCaption extends StatelessWidget {
  const MenuCaption(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
    child: ownText(text, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: MenuInk.dim)),
  );
}

class MenuTag extends StatelessWidget {
  const MenuTag(this.text, {super.key, this.strong = false});
  final String text;
  final bool strong;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2),
    decoration: BoxDecoration(
      color: strong ? VyseColors.accent.withValues(alpha: .17) : const Color(0x17FFFFFF),
      borderRadius: BorderRadius.circular(5),
    ),
    child: ownText(
      text,
      style: TextStyle(fontSize: 10.5, height: 1.35, fontWeight: FontWeight.w700, letterSpacing: tracking(.1), color: strong ? VyseColors.accent : MenuInk.dim),
    ),
  );
}

/// One choice. What's chosen is lit softly from the left.
class MenuRow extends StatelessWidget {
  const MenuRow({
    super.key,
    required this.title,
    this.detail,
    this.tags = const [],
    this.selected = false,
    this.live = false,
    this.quiet = false,
    this.chevron = false,
    this.value,
    this.leading,
    this.onTap,
    this.titleLines = 1,
    this.start,
    this.entry = false,
    this.trailing,
  });
  final String title;

  /// In a column of a TV menu: where a D-pad lands coming into the column from beside it.
  final bool entry;

  /// Something small at the row's end, before its tick: a count.
  final Widget? trailing;
  final String? detail;
  final List<Widget> tags;
  final bool selected;

  /// Whether a D-pad lands here when the menu opens on this row's tab. Left out: it does if
  /// this is the current choice ([selected]), so a list opens on what is in use.
  final bool? start;
  final bool live; // playing right now: moving bars, not a tick
  final bool quiet; // something's wrong with it
  final bool chevron; // goes somewhere
  final String? value;
  final Widget? leading;
  final VoidCallback? onTap;
  final int titleLines;

  @override
  Widget build(BuildContext context) {
    final tight = tightMenus(context);
    final short = shortMenus(context);
    final inline = short && detail != null && detail!.isNotEmpty; // title and detail share the line
    final base = DefaultTextStyle.of(context).style;
    return Pressable(
      onTap: onTap,
      // (a TV's screen of several menus starts in one of them: TvMenuScope.start)
      autofocus: (start ?? selected) && (TvMenuScope.maybeOf(context)?.start ?? true),
      railEntry: entry,
      builder: (context, hovered, pressed) => Squish(
        scale: pressed ? .985 : 1,
        duration: const Duration(milliseconds: 120),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: MenuInk.ease,
          margin: const EdgeInsets.symmetric(vertical: 1),
          padding: EdgeInsetsDirectional.fromSTEB(hovered && !selected ? 16 : 13, short ? 10 : (tight ? 9 : 11), 12, short ? 10 : (tight ? 9 : 11)),
          decoration: Look.box(
            borderRadius: BorderRadius.circular(17),
            color: selected ? Look.fillStrong : (hovered ? MenuInk.hover : const Color(0x00FFFFFF)),
          ),
          child: Row(
            children: [
              if (leading != null) ...[leading!, const SizedBox(width: 11)],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedDefaultTextStyle(
                      duration: const Duration(milliseconds: 180),
                      style: base.merge(
                        TextStyle(
                          fontSize: tight ? 14 : 14.5,
                          height: 1.28,
                          fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                          letterSpacing: -.15,
                          color: quiet ? MenuInk.dim : (selected || hovered ? Colors.white : MenuInk.body),
                        ),
                      ),
                      child: inline
                          ? Text.rich(
                              TextSpan(
                                text: title,
                                children: [
                                  TextSpan(
                                    text: '    $detail',
                                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w400, letterSpacing: 0, color: selected ? MenuInk.body : MenuInk.dim),
                                  ),
                                ],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            )
                          : ownText(title, maxLines: short ? 1 : titleLines, overflow: TextOverflow.ellipsis),
                    ),
                    if (!inline && detail != null && detail!.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: ownText(
                          detail!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: tight ? 11.5 : 12, height: 1.3, color: selected ? MenuInk.body : MenuInk.dim),
                        ),
                      ),
                    if (tags.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 5),
                        child: Wrap(spacing: 5, runSpacing: 4, children: tags),
                      ),
                  ],
                ),
              ),
              if (value != null) ...[
                const SizedBox(width: 12),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 170),
                  child: ownText(
                    value!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: tight ? 11.5 : 12.5,
                      fontWeight: FontWeight.w600,
                      color: selected ? MenuInk.title : MenuInk.dim,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
              if (trailing != null) ...[const SizedBox(width: 10), trailing!],
              if (selected || chevron)
                SizedBox(
                  width: 32,
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: chevron
                        ? Icon(Icons.chevron_right_rounded, size: 21, color: selected ? VyseColors.accent : MenuInk.faint)
                        : (live ? const LiveBars() : Icon(Icons.check_rounded, size: 19, color: VyseColors.accent)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Three bars that move: this one is playing.
class LiveBars extends StatefulWidget {
  const LiveBars({super.key, this.color, this.height = 14});

  /// The theme's accent unless given.
  final Color? color;
  final double height;

  @override
  State<LiveBars> createState() => _LiveBarsState();
}

class _LiveBarsState extends State<LiveBars> with SingleTickerProviderStateMixin {
  late final _t = Lean.loop(AnimationController(vsync: this, duration: const Duration(milliseconds: 1800)));

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(size: Size(widget.height * 1.1, widget.height), painter: _Bars(_t, widget.color ?? VyseColors.accent)),
  );
}

class _Bars extends CustomPainter {
  _Bars(this.t, this.color) : super(repaint: t);
  final Animation<double> t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width / 4.6;
    final paint = Paint()..color = color;
    for (var i = 0; i < 3; i++) {
      final a = t.value * math.pi * 2;
      final v = .5 + .28 * math.sin(a * 2 + i * 2.1) + .22 * math.sin(a * 3 + i * 1.3);
      final h = size.height * (.26 + .74 * v.clamp(0.0, 1.0));
      final x = i * w * 1.8;
      canvas.drawRRect(RRect.fromLTRBR(x, size.height - h, x + w, size.height, Radius.circular(w / 2)), paint);
    }
  }

  @override
  bool shouldRepaint(_Bars old) => old.color != color;
}

/// A step to somewhere else: sync subtitles, another source.
class _Onward extends StatelessWidget {
  const _Onward({required this.title, required this.detail, required this.onTap});
  final String title;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, pressed) => Squish(
      scale: pressed ? .985 : 1,
      duration: const Duration(milliseconds: 120),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        margin: EdgeInsets.symmetric(vertical: shortMenus(context) ? 2 : 3),
        padding: shortMenus(context) ? const EdgeInsetsDirectional.fromSTEB(13, 9, 12, 9) : const EdgeInsetsDirectional.fromSTEB(13, 11, 12, 11),
        decoration: Look.box(
          borderRadius: BorderRadius.circular(17),
          color: Colors.white.withValues(alpha: hovered ? .13 : .07),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  ownText(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, height: 1.28, fontWeight: FontWeight.w700, letterSpacing: -.15, color: MenuInk.title)),
                  if (!shortMenus(context)) ...[
                    const SizedBox(height: 2),
                    ownText(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, height: 1.3, color: MenuInk.dim)),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            AnimatedSlide(
              offset: Offset(hovered ? .16 * onward : 0, 0),
              duration: const Duration(milliseconds: 220),
              curve: MenuInk.ease,
              child: Icon(Icons.arrow_forward_rounded, size: 19, color: VyseColors.accent),
            ),
          ],
        ),
      ),
    ),
  );
}

// ───────────────────────── Sources ─────────────────────────

enum SourceState { loading, ready, dead }

class MenuSource {
  const MenuSource({required this.name, this.note, this.quality, this.pingMs, this.state = SourceState.ready, this.current = false, this.onTap});
  final String name;
  final String? note;
  final String? quality;
  final int? pingMs;
  final SourceState state;
  final bool current;
  final VoidCallback? onTap;
}

/// Compact color-coded signal icon + latency readout for a checked server or link.
class ServerPingBadge extends StatelessWidget {
  const ServerPingBadge({super.key, required this.pingMs});
  final int pingMs;

  static String formatPing(int ms) => ms < 1000 ? '${ms}ms' : '${(ms / 1000).toStringAsFixed(1)}s';

  static Color colorFor(int ms) => ms < 800
      ? const Color(0xFF34D399)
      : ms < 2500
      ? const Color(0xFFFBBF24)
      : const Color(0xFFF87171);

  static IconData iconFor(int ms) => ms < 800
      ? Icons.signal_cellular_alt_rounded
      : ms < 2500
      ? Icons.signal_cellular_alt_2_bar_rounded
      : Icons.signal_cellular_alt_1_bar_rounded;

  @override
  Widget build(BuildContext context) {
    final c = colorFor(pingMs);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: c.withValues(alpha: .14),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: c.withValues(alpha: .32), width: .8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(iconFor(pingMs), size: 12, color: c),
          const SizedBox(width: 3),
          Text(
            formatPing(pingMs),
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: c,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class SourcesPane extends StatelessWidget {
  const SourcesPane({super.key, required this.sources, this.now, this.onMore, this.onReportBad});
  final List<MenuSource> sources;
  final Widget? now; // what's playing, when it came from an addon
  final VoidCallback? onMore;
  final VoidCallback? onReportBad;

  @override
  Widget build(BuildContext context) {
    var i = 0;
    final tv = TvMenuScope.isIn(context);
    return _column(
      tv: tv,
      children: [
        if (now != null) Rise(index: i++, child: now!),
        for (final s in sources)
          Rise(
            index: i++,
            child: MenuRow(
              title: s.name,
              detail: switch (s.state) {
                SourceState.dead => tr('Not working for this one · retry'),
                SourceState.loading => tr('Checking…'),
                SourceState.ready => s.note,
              },
              value: s.quality,
              trailing: s.state == SourceState.ready && s.pingMs != null ? ServerPingBadge(pingMs: s.pingMs!) : null,
              quiet: s.state == SourceState.dead,
              selected: s.current,
              live: true,
              leading: switch (s.state) {
                SourceState.dead => const _Dot(color: Color(0xFFFF5A5F)),
                SourceState.loading => const SizedBox.square(dimension: 10, child: CircularProgressIndicator(strokeWidth: 1.5, color: MenuInk.body)),
                SourceState.ready => null,
              },
              onTap: s.onTap,
            ),
          ),
        if (onReportBad != null)
          Rise(
            index: i++,
            child: MenuRow(
              title: tr('Wrong title / bad file'),
              detail: tr('Flag this source and switch to the next one'),
              onTap: onReportBad!,
            ),
          ),
        if (onMore != null)
          Rise(
            index: i++,
            child: _Onward(title: tr('Choose another source'), detail: tr('Your addons’ list, over the video'), onTap: onMore!),
          ),
      ],
    );
  }

  /// One column on a TV; the card's list everywhere else.
  static Widget _column({required bool tv, required List<Widget> children}) =>
      tv ? TvRail(title: tr('Servers'), width: 470, children: children) : MenuScroll(children: children);
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 8,
    height: 8,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: color,
    ),
  );
}

/// One way to play from a film source: a Movy server, or one of a source's links.
class MenuLink {
  const MenuLink({required this.name, this.quality, this.format, this.audio, this.pingMs, this.state, this.current = false, this.unsupported = false, this.onTap});
  final String name;

  /// This player can't play this kind of link (DASH in the Linux build): trying again won't help.
  final bool unsupported;
  final String? quality; // '1080p', '4K'… when it's known
  final String? format; // 'HLS', 'MP4', 'MKV'…
  final String? audio; // dubbed into this language
  final int? pingMs; // server response latency in ms
  final SourceState? state; // null: not tried yet
  final bool current;
  final VoidCallback? onTap;
}

class MenuFilmSource {
  const MenuFilmSource({
    required this.id,
    required this.name,
    required this.note,
    this.servers = false,
    this.state,
    this.pingMs,
    this.links = const [],
    this.regions = const [],
    this.onOpen,
  });
  final String id;
  final String name;
  final String note;

  /// What its links are in, as country tags ('US', 'IN'): known once it has looked.
  final List<String> regions;
  final bool servers; // its links are servers, each asked when it's tried (Movy)
  final SourceState? state; // its own lookup; null: not looked up yet
  final int? pingMs; // response latency in ms
  final List<MenuLink> links;
  final VoidCallback? onOpen; // look it up (again)
}

/// Film and TV sources in the order they're asked. Each opens to its links, with their quality
/// and format, the way a subtitle language opens to its files. Nothing is looked up until it's
/// reached in the search, or opened here.
class FilmSourcesPane extends StatefulWidget {
  const FilmSourcesPane({
    super.key,
    required this.sources,
    this.extraSources = const [],
    this.extraLoading = false,
    this.extraPendingCount = 0,
    this.onRefreshExtra,
    this.onReportBad,
    this.hostOrder = false,
    this.allAtOnce = false,
    this.onMore,
  });
  final List<MenuFilmSource> sources;
  final List<MenuFilmSource> extraSources;
  final bool extraLoading;
  final int extraPendingCount;
  final VoidCallback? onRefreshExtra;
  final VoidCallback? onReportBad;
  final bool hostOrder; // a party guest: the host's list and order

  /// Every source was asked at once (Settings > Sources): one still looking is still extracting.
  final bool allAtOnce;
  final VoidCallback? onMore;
  @override
  State<FilmSourcesPane> createState() => _FilmSourcesPaneState();
}

int _rankFilmSource(MenuFilmSource s) {
  if (s.links.any((l) => l.current)) return 0;
  if (s.state == SourceState.ready && !s.servers && s.links.any((l) => l.state != SourceState.dead)) return 1;
  if (s.state == SourceState.loading || s.links.any((l) => l.state == SourceState.loading)) return 2;
  if (s.state == SourceState.ready) return 3;
  if (s.state == null) return 4;
  return 5;
}

/// Orders film sources so the currently playing source and any source with playable results
/// appear at the top, followed by loading, server-list/untried, and empty/dead sources, while
/// preserving relative order within each group.
List<MenuFilmSource> sortFilmSourcesByResults(List<MenuFilmSource> sources) {
  final indexed = [for (var i = 0; i < sources.length; i++) (i, _rankFilmSource(sources[i]), sources[i])];
  indexed.sort((a, b) {
    final c = a.$2.compareTo(b.$2);
    return c != 0 ? c : a.$1.compareTo(b.$1);
  });
  return [for (final e in indexed) e.$3];
}

class _FilmSourcesPaneState extends State<FilmSourcesPane> {
  String? _open; // the source being browsed

  List<MenuFilmSource> get _sortedSources => sortFilmSourcesByResults(widget.sources);
  List<MenuFilmSource> get _sortedExtra => sortFilmSourcesByResults(widget.extraSources);
  List<MenuFilmSource> get _allSources => [..._sortedSources, ..._sortedExtra];

  @override
  Widget build(BuildContext context) {
    if (TvMenuScope.isIn(context)) return _tvRails();
    final open = _allSources.where((s) => s.id == _open).firstOrNull;
    return MenuSlide(index: open == null ? 0 : 1, child: open == null ? _sources() : _links(open));
  }

  void _openSource(MenuFilmSource s) {
    setState(() => _open = s.id);
    if (s.state == null || s.state == SourceState.dead) s.onOpen?.call();
    // (on a TV its links are the column beside it: OK on a source goes on into them)
    if (TvMenuScope.isIn(context)) stepRightSoon(this);
  }

  /// On a TV: the sources in one column and, beside it, the links of the one opened (the one
  /// playing, until another is opened). Nothing is looked up until its source is opened.
  Widget _tvRails() {
    final sources = sortFilmSourcesByResults([...widget.sources, ...widget.extraSources]);
    final playing = sources.where((s) => s.links.any((l) => l.current)).firstOrNull;
    final open = sources.where((s) => s.id == _open).firstOrNull ?? playing;
    return TvRails([
      TvRail(
        title: widget.hostOrder ? tr("In the host's order") : tr('In your order'),
        width: 330,
        children: [
          for (var n = 0; n < sources.length; n++)
            // the menu opens on the source that is playing (its link does nothing when pressed, so
            // the ring does not stop on it); with nothing playing, on the first source
            _source(n + 1, sources[n], start: playing == null ? n == 0 : identical(sources[n], playing), entry: open == null ? n == 0 : identical(sources[n], open)),
          if (widget.onRefreshExtra != null)
            _Onward(title: tr('Refresh extensions'), detail: tr('Check addons & CloudStream again'), onTap: widget.onRefreshExtra!),
          if (widget.onReportBad != null)
            _Onward(title: tr('Wrong video / bad source'), detail: tr('Flag this source and switch to next'), onTap: widget.onReportBad!),
          if (widget.onMore != null)
            _Onward(title: tr('Extensions & addons'), detail: tr('Find streams across installed extensions'), onTap: widget.onMore!),
          TvNote(widget.hostOrder ? tr('The host’s Settings > Sources > Built-in sources sets this list') : tr('Change the order in Settings > Sources > Built-in sources')),
        ],
      ),
      if (open != null)
        TvRail(title: open.name, width: 420, count: open.links.isEmpty ? null : open.links.length, children: _tvLinks(open)),
    ]);
  }

  List<Widget> _tvLinks(MenuFilmSource s) {
    if (s.state == SourceState.loading && s.links.isEmpty) return [TvNote(_lookingFor(s), busy: true)];
    if (s.state == SourceState.dead) {
      return [
        TvNote(tr('{name} has nothing for this one', {'name': s.name})),
        if (s.onOpen != null) _Onward(title: tr('Look again'), detail: tr('Asks {name} once more', {'name': s.name}), onTap: s.onOpen!),
      ];
    }
    if (s.links.isEmpty) return [TvNote(s.note)];
    // (coming in from the sources: the first link there is something to do with)
    final into = s.links.where((l) => !l.current && l.state != SourceState.loading).firstOrNull;
    return [for (final l in s.links) _link(l, entry: identical(l, into))];
  }

  Widget _sources() {
    var i = 0;
    final sources = _sortedSources;
    final extra = _sortedExtra;
    final topSources = [for (final s in sources) if (_rankFilmSource(s) <= 1) s];
    final restSources = [for (final s in sources) if (_rankFilmSource(s) > 1) s];
    final hasExtraSection = extra.isNotEmpty || widget.extraLoading || widget.onRefreshExtra != null;
    return MenuScroll(
      children: [
        if (topSources.isNotEmpty) ...[
          MenuCaption(widget.hostOrder ? tr("In the host's order") : tr('Results first')),
          for (var n = 0; n < topSources.length; n++) Rise(index: i++, child: _source(n + 1, topSources[n])),
        ],
        if (hasExtraSection) ...[
          if (topSources.isNotEmpty) const SizedBox(height: 10),
          MenuCaption(tr('Extensions & addons')),
          if (widget.extraLoading)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
              child: Row(
                children: [
                  const SizedBox.square(dimension: 12, child: CircularProgressIndicator(strokeWidth: 1.6, color: MenuInk.body)),
                  const SizedBox(width: 9),
                  Expanded(
                    child: ownText(
                      widget.extraPendingCount > 0
                          ? tr('Checking {n} extensions…', {'n': widget.extraPendingCount})
                          : tr('Checking extensions…'),
                      style: const TextStyle(fontSize: 12, color: MenuInk.dim),
                    ),
                  ),
                ],
              ),
            ),
          for (var n = 0; n < extra.length; n++)
            Rise(index: i++, child: _source(topSources.length + n + 1, extra[n])),
          if (widget.onRefreshExtra != null)
            Rise(
              index: i++,
              child: MenuRow(
                title: tr('Refresh extensions'),
                detail: tr('Check Stremio, plugins & CloudStream again'),
                leading: const Icon(Icons.refresh_rounded, size: 17, color: MenuInk.dim),
                onTap: widget.onRefreshExtra!,
              ),
            ),
        ],
        if (restSources.isNotEmpty) ...[
          if (topSources.isNotEmpty || hasExtraSection) const SizedBox(height: 10),
          MenuCaption(widget.hostOrder ? tr("In the host's order") : (widget.allAtOnce ? tr('All asked at once') : tr('In your order'))),
          for (var n = 0; n < restSources.length; n++)
            Rise(index: i++, child: _source(topSources.length + extra.length + n + 1, restSources[n])),
        ],
        if (widget.onReportBad != null) ...[
          const SizedBox(height: 6),
          Rise(
            index: i++,
            child: MenuRow(
              title: tr('Wrong video / bad source'),
              detail: tr('Flag this source and switch to next'),
              leading: const Icon(Icons.flag_outlined, size: 17, color: Color(0xFFFF8A65)),
              onTap: widget.onReportBad!,
            ),
          ),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 2),
          child: ownText(
            widget.hostOrder
                ? tr('The host’s Settings > Sources > Built-in sources sets this list')
                : widget.allAtOnce
                ? tr('Turn sources off in Settings > Sources > Built-in sources')
                : tr('Change the order in Settings > Sources > Built-in sources'),
            style: const TextStyle(fontSize: 11.5, color: MenuInk.faint),
          ),
        ),
        if (widget.onMore != null)
          Rise(
            index: i++,
            child: _Onward(title: tr('All extensions & addons'), detail: tr('Open full source picker'), onTap: widget.onMore!),
          ),
      ],
    );
  }

  Widget _source(int rank, MenuFilmSource s, {bool? start, bool entry = false}) {
    final now = s.links.where((l) => l.current).firstOrNull;
    final trying = s.links.where((l) => l.state == SourceState.loading).firstOrNull;
    final looking = s.state == SourceState.loading || trying != null;
    final dead = s.state == SourceState.dead;
    final failed = s.links.where((l) => l.state == SourceState.dead && !l.current).length;
    final best = _best(s.links);
    final detail = now != null
        ? tr('Playing {name}', {'name': now.name})
        : s.state == SourceState.loading
        ? (widget.allAtOnce ? tr('Still extracting…') : tr('Looking for links…'))
        : trying != null
        ? tr('Trying {name}…', {'name': trying.name})
        : dead
        ? tr('Nothing for this one · look again')
        : s.servers && failed == 0 && s.regions.isNotEmpty
        ? '${trn(s.links.length, '{n} servers', '{n} servers')} · ${regionsLabel(s.regions, most: 5)}'
        : s.state == null || (s.servers && failed == 0)
        ? s.note
        : [
            s.servers ? trn(s.links.length, '{n} server', '{n} servers') : trn(s.links.length, '{n} link', '{n} links'),
            if (best != null && !s.servers) tr('up to {best}', {'best': best}),
            if (failed > 0) trn(failed, '{n} didn’t play', '{n} didn’t play'),
            if (s.regions.isNotEmpty) regionsLabel(s.regions, most: s.servers ? 5 : 3),
          ].join(' · ');
    return MenuRow(
      title: s.name,
      detail: detail,
      value: now?.quality,
      trailing: !dead && s.pingMs != null ? ServerPingBadge(pingMs: s.pingMs!) : null,
      selected: now != null,
      start: start,
      entry: entry,
      quiet: dead,
      chevron: true,
      leading: SizedBox(
        width: 26,
        child: Center(
          child: looking
              ? const SizedBox.square(dimension: 11, child: CircularProgressIndicator(strokeWidth: 1.5, color: MenuInk.body))
              : dead
              ? const _Dot(color: Color(0xFFFF5A5F))
              : ownText(
                  '$rank',
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: now != null ? VyseColors.accent : MenuInk.faint,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
        ),
      ),
      onTap: () => _openSource(s),
    );
  }

  static const _ranks = ['4K', '2160p', '1440p', '1080p', '720p', '480p', '360p'];

  /// The best quality a source's links say they have.
  static String? _best(List<MenuLink> links) {
    String? best;
    for (final l in links) {
      final r = _ranks.indexOf(l.quality ?? '');
      if (r >= 0 && (best == null || r < _ranks.indexOf(best))) best = l.quality;
    }
    return best;
  }

  Widget _links(MenuFilmSource s) {
    final looking = s.state == SourceState.loading || (s.state == null && !s.servers);
    return MenuScroll(
      children: [
        Pressable(
          onTap: () => setState(() => _open = null),
          builder: (context, hovered, _) => Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(6, 4, 12, 6),
            child: Row(
              children: [
                Icon(Icons.chevron_left_rounded, size: 23, color: hovered ? Colors.white : MenuInk.dim),
                const SizedBox(width: 3),
                Expanded(
                  child: ownText(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, letterSpacing: -.15, color: MenuInk.title)),
                ),
                const SizedBox(width: 8),
                if (s.links.isNotEmpty) ownText(s.servers ? trn(s.links.length, '{n} servers', '{n} servers') : trn(s.links.length, '{n} links', '{n} links'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: MenuInk.faint)),
              ],
            ),
          ),
        ),
        if (looking && s.links.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
            child: Row(
              children: [
                const SizedBox.square(dimension: 15, child: CircularProgressIndicator(strokeWidth: 1.8, color: Colors.white)),
                const SizedBox(width: 12),
                Expanded(child: ownText(_lookingFor(s), style: const TextStyle(fontSize: 13, color: MenuInk.body))),
              ],
            ),
          )
        else if (s.state == SourceState.dead) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
            child: Text(tr('{name} has nothing for this one', {'name': s.name}), style: const TextStyle(fontSize: 13, color: MenuInk.dim)),
          ),
          if (s.onOpen != null) _Onward(title: tr('Look again'), detail: tr('Asks {name} once more', {'name': s.name}), onTap: s.onOpen!),
        ] else
          for (var i = 0; i < s.links.length; i++) Rise(index: i, child: _link(s.links[i])),
      ],
    );
  }

  String _lookingFor(MenuFilmSource s) => widget.allAtOnce ? tr('Still extracting links on {name}…', {'name': s.name}) : tr('Looking for links on {name}…', {'name': s.name});

  Widget _link(MenuLink l, {bool entry = false}) {
    final dead = !l.current && l.state == SourceState.dead;
    final trying = l.state == SourceState.loading;
    return MenuRow(
      title: l.name,
      detail: l.current
          ? tr('Playing now')
          : trying
          ? tr('Checking it plays…')
          : dead
          ? (l.unsupported ? (l.format == null ? tr('This player can’t play these links') : tr('This player can’t play {format} links', {'format': l.format})) : tr('Didn’t play · try again'))
          : null,
      value: l.quality ?? (l.format == 'HLS' ? tr('Auto') : null),
      trailing: !dead && !trying && l.pingMs != null ? ServerPingBadge(pingMs: l.pingMs!) : null,
      tags: [
        if (l.audio != null) MenuTag(audioTag(l.audio!), strong: true),
        if (l.format != null) MenuTag(l.format!),
      ],
      selected: l.current,
      entry: entry,
      live: true,
      quiet: dead,
      leading: trying
          ? const SizedBox.square(dimension: 10, child: CircularProgressIndicator(strokeWidth: 1.5, color: MenuInk.body))
          : dead
          ? const _Dot(color: Color(0xFFFF5A5F))
          : null,
      onTap: l.current || trying ? null : l.onTap,
    );
  }
}

/// What's playing from an addon: its logo, its line, its badges.
class MenuNow extends StatelessWidget {
  const MenuNow({super.key, required this.title, required this.leading, this.badges});
  final String title;
  final Widget leading;
  final Widget? badges;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(13, 8, 13, 10),
    child: Row(
      children: [
        leading,
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              ownText(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, letterSpacing: -.1, color: MenuInk.title)),
              if (badges != null) Padding(padding: const EdgeInsets.only(top: 5), child: badges),
            ],
          ),
        ),
        const SizedBox(width: 10),
        const LiveBars(),
      ],
    ),
  );
}

// ───────────────────────── Quality ─────────────────────────

class MenuQuality {
  const MenuQuality({required this.label, this.detail, this.selected = false, this.onTap});
  final String label;
  final String? detail;
  final bool selected;
  final VoidCallback? onTap;
}

class QualityPane extends StatelessWidget {
  const QualityPane({super.key, required this.items, this.auto, this.only});
  final List<MenuQuality> items;
  final MenuQuality? auto;
  final MenuQuality? only; // the server has one quality

  @override
  Widget build(BuildContext context) {
    var i = 0;
    if (DeckScope.maybeOf(context) case final deck?) {
      final all = [
        if (only case final q?) MenuQuality(label: q.label, detail: q.detail, selected: true, onTap: () {}),
        ?auto,
        ...items,
      ];
      return LayoutBuilder(
        builder: (context, c) {
          final across = deck.columns ? math.max(2, (c.maxWidth / 250).floor()) : 2;
          final each = math.min(260.0, (c.maxWidth - 10 * (across - 1)) / across);
          return SingleChildScrollView(
            padding: const EdgeInsets.only(top: 4, bottom: 12),
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final q in all)
                  DeckCard(label: q.label, detail: q.detail, selected: q.selected, onTap: q.onTap, width: each, height: deck.columns ? 112 : 92, size: deck.columns ? 30 : 23),
              ],
            ),
          );
        },
      );
    }
    // On a TV it is one of Settings' columns: narrow, so a quality's size goes under its name.
    if (TvMenuScope.isIn(context)) {
      return TvRail(
        title: tr('Quality'),
        width: 240,
        children: [
          if (only != null) MenuRow(title: only!.label, detail: only!.detail, selected: true, entry: true, onTap: () {}),
          if (auto != null) MenuRow(title: auto!.label, detail: auto!.detail, selected: auto!.selected, entry: auto!.selected, onTap: auto!.onTap),
          for (final q in items) MenuRow(title: q.label, detail: q.detail, selected: q.selected, entry: q.selected, onTap: q.onTap),
        ],
      );
    }
    return MenuScroll(
      children: [
        if (only != null) Rise(index: i++, child: MenuRow(title: only!.label, detail: only!.detail, selected: true, onTap: () {})),
        if (auto != null) Rise(index: i++, child: MenuRow(title: auto!.label, detail: auto!.detail, selected: auto!.selected, onTap: auto!.onTap)),
        for (final q in items)
          Rise(
            index: i++,
            child: MenuRow(title: q.label, value: q.detail, selected: q.selected, onTap: q.onTap),
          ),
      ],
    );
  }
}

// ───────────────────────── Audio ─────────────────────────

class MenuAudio {
  const MenuAudio({required this.title, this.detail, this.current = false, this.onTap});
  final String title;
  final String? detail;
  final bool current;
  final VoidCallback? onTap;
}

/// A link's or server's language as its source words it, for a menu: 'Hindi', and 'English
/// subtitles' for the sources' 'English sub' (the sound stays as it is, the subtitles are in).
String audioLabel(String audio) {
  final a = audio.trim();
  final m = RegExp(r'^(.*\S)\s+subs?$', caseSensitive: false).firstMatch(a);
  return m == null ? a : tr('{m} subtitles', {'m': tr(m[1]!)});
}

/// The same as a tag on a link: 'Hindi audio', 'English subtitles'.
String audioTag(String audio) {
  final label = audioLabel(audio);
  return label != audio.trim() ? label : tr('{label} audio', {'label': tr(label)});
}

class AudioPane extends StatelessWidget {
  const AudioPane({
    super.key,
    required this.tracks,
    this.links = const [],
    String? linksCaption,
    this.others = const [],
    this.hostPicks = const [],
    this.follow,
    this.elsewhere = const [],
    this.sound = const [],
  }) : _linksCaption = linksCaption;
  final List<MenuAudio> tracks;
  final List<MenuAudio> links; // languages on the playing source's other links
  final String? _linksCaption;
  String get linksCaption => _linksCaption ?? tr('On another link');
  final List<MenuAudio> others; // languages the other sources' links offer

  /// A party's guest: languages on other links, which only the host can switch the room to.
  final List<String> hostPicks;

  /// A party's guest who picked their own sound: back to the host's.
  final MenuAudio? follow;
  final List<MenuAudio> elsewhere; // languages on other servers
  final List<Widget> sound; // sync, passthrough, channels, levelling

  @override
  Widget build(BuildContext context) {
    var i = 0;
    // On a TV: what there is to hear in one column, how it sounds in the one beside it.
    if (TvMenuScope.isIn(context)) {
      return TvRails([
        TvRail(
          title: tr('Tracks'),
          width: 400,
          count: tracks.length > 1 ? tracks.length : null,
          children: [
            if (tracks.isEmpty) TvNote(tr('Loading…'), busy: true),
            if (follow case final f?) MenuRow(title: f.title, detail: f.detail, onTap: f.onTap),
            for (final t in tracks) MenuRow(title: t.title, detail: t.detail, selected: t.current, entry: t.current, live: true, onTap: t.onTap),
            if (hostPicks.isNotEmpty) TvNote(tr('Also on other sources: {hostPicks}. The host can switch the room to one', {'hostPicks': hostPicks.join(', ')})),
            if (links.isNotEmpty) ...[
              MenuCaption(linksCaption),
              for (final t in links) MenuRow(title: t.title, detail: t.detail, chevron: true, onTap: t.onTap),
            ],
            if (others.isNotEmpty) ...[
              MenuCaption(tr('On other sources')),
              for (final t in others) MenuRow(title: t.title, detail: t.detail, chevron: true, onTap: t.onTap),
            ],
            if (elsewhere.isNotEmpty) ...[
              MenuCaption(tr('On another server')),
              for (final t in elsewhere) MenuRow(title: t.title, detail: t.detail, chevron: true, onTap: t.onTap),
            ],
          ],
        ),
        if (sound.isNotEmpty) TvRail(title: tr('Sound'), width: 430, children: sound),
      ]);
    }
    return MenuScroll(
      children: [
        if (tracks.isEmpty) Rise(index: i++, child: MenuRow(title: tr('Loading…'))),
        if (follow case final f?) Rise(index: i++, child: MenuRow(title: f.title, detail: f.detail, onTap: f.onTap)),
        for (final t in tracks)
          Rise(
            index: i++,
            child: MenuRow(title: t.title, detail: t.detail, selected: t.current, live: true, onTap: t.onTap),
          ),
        if (hostPicks.isNotEmpty) ...[
          MenuCaption(tr('On other sources')),
          Rise(index: i++, child: MenuRow(title: hostPicks.join(', '), detail: tr('The host can switch the room to one'))),
        ],
        if (links.isNotEmpty) ...[
          MenuCaption(linksCaption),
          for (final t in links)
            Rise(
              index: i++,
              child: MenuRow(title: t.title, detail: t.detail, chevron: true, onTap: t.onTap),
            ),
        ],
        if (others.isNotEmpty) ...[
          MenuCaption(tr('On other sources')),
          for (final t in others)
            Rise(
              index: i++,
              child: MenuRow(title: t.title, detail: t.detail, chevron: true, onTap: t.onTap),
            ),
        ],
        if (elsewhere.isNotEmpty) ...[
          MenuCaption(tr('On another server')),
          for (final t in elsewhere)
            Rise(
              index: i++,
              child: MenuRow(title: t.title, detail: t.detail, chevron: true, onTap: t.onTap),
            ),
        ],
        if (sound.isNotEmpty) ...[
          MenuCaption(tr('Sound')),
          for (final w in sound) Rise(index: i++, child: w),
        ],
      ],
    );
  }
}

// ───────────────────────── Speed ─────────────────────────

class SpeedPane extends StatelessWidget {
  const SpeedPane({super.key, required this.speeds, this.more = const [], required this.value, required this.onChanged, required this.position, required this.duration});
  final List<(double, String)> speeds;
  final List<(double, String)> more; // a second row: slow motion and fast forward
  final double value;
  final ValueChanged<double> onChanged;
  final ValueListenable<Duration> position;
  final ValueListenable<Duration> duration;

  @override
  Widget build(BuildContext context) {
    final tight = tightMenus(context);
    final rounded = (value * 100).roundToDouble() / 100;
    final shown = rounded == rounded.roundToDouble() ? rounded.toStringAsFixed(0) : rounded.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '');
    if (DeckScope.maybeOf(context) case final deck?) return _deck(deck.columns, rounded, shown);
    // On a TV it is one of Settings' columns: every speed a row, slowest first.
    if (TvMenuScope.isIn(context)) {
      final seen = <double>{};
      final all = <(double, String)>[];
      for (final item in [...speeds, ...more, (1.05, '1.05×'), (1.1, '1.1×'), (1.15, '1.15×'), (1.2, '1.2×')]) {
        if (seen.add(item.$1)) all.add(item);
      }
      all.sort((a, b) => a.$1.compareTo(b.$1));
      return TvRail(
        title: tr('Speed'),
        width: 190,
        children: [
          for (final (speed, label) in all) MenuRow(title: label, selected: (speed - rounded).abs() < 0.005, entry: (speed - rounded).abs() < 0.005, onTap: () => onChanged(speed)),
        ],
      );
    }
    return MenuScroll(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
      children: [
        Rise(
          index: 0,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: shown),
                    TextSpan(text: '×', style: TextStyle(fontSize: tight ? 22 : 28, fontWeight: FontWeight.w500, letterSpacing: 0, color: MenuInk.dim)),
                  ],
                ),
                style: TextStyle(fontSize: tight ? 38 : 50, height: leading(1), fontWeight: FontWeight.w800, letterSpacing: tracking(tight ? -1.4 : -2), color: MenuInk.title, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: AnimatedBuilder(
                  animation: Listenable.merge([position, duration]),
                  builder: (context, _) {
                    final left = duration.value - position.value;
                    final real = left * (1 / value);
                    final ends = duration.value > Duration.zero ? TimeOfDay.fromDateTime(DateTime.now().add(real)).format(context) : null;
                    final saved = (left - real).inMinutes;
                    return ownText(
                      [
                        if (ends != null) tr('Ends {ends}', {'ends': ends}),
                        if (saved > 0) trn(saved, '{n} min sooner', '{n} min sooner'),
                        if (saved < 0) trn(-saved, '{n} min later', '{n} min later'),
                      ].join('\n'),
                      textAlign: TextAlign.end,
                      style: TextStyle(fontSize: tight ? 12 : 13, height: 1.35, color: MenuInk.dim),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: tight ? 12 : 16),
        Rise(
          index: 1,
          child: MenuSegments<double>(value: rounded, height: tight ? 38 : 42, fontSize: tight ? 12 : 13, options: speeds, onChanged: onChanged),
        ),
        if (more.isNotEmpty) ...[
          const SizedBox(height: 8),
          Rise(
            index: 2,
            child: MenuSegments<double>(value: rounded, height: tight ? 34 : 38, fontSize: tight ? 12 : 12.5, options: more, onChanged: onChanged),
          ),
        ],
        const SizedBox(height: 8),
        Rise(
          index: 3,
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _SpeedStepButton(label: '−0.05×', onTap: () => onChanged((rounded - 0.05).clamp(0.25, 8.0))),
              for (final p in const [1.05, 1.1, 1.15, 1.2])
                _SpeedStepButton(
                  label: '${p.toStringAsFixed(p == 1.1 || p == 1.2 ? 1 : 2)}×',
                  selected: (rounded - p).abs() < 0.005,
                  onTap: () => onChanged(p),
                ),
              _SpeedStepButton(label: '+0.05×', onTap: () => onChanged((rounded + 0.05).clamp(0.25, 8.0))),
            ],
          ),
        ),
      ],
    );
  }

  /// On the deck: the speed very large with a step either side of it, when the film ends at it,
  /// and every speed to pick from, slowest first.
  Widget _deck(bool columns, double rounded, String shown) {
    final seen = <double>{};
    final all = [
      for (final item in [...speeds, ...more, (1.05, '1.05×'), (1.1, '1.1×'), (1.15, '1.15×'), (1.2, '1.2×')])
        if (seen.add(item.$1)) item,
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    Widget step(IconData icon, String tip, double by) => Pressable(
      tooltip: tip,
      onTap: () => onChanged((rounded + by).clamp(0.25, 8.0)),
      focusRadius: 20,
      builder: (context, hovered, pressed) => AnimatedContainer(
        duration: Look.quick,
        width: 54,
        height: 54,
        decoration: Look.box(borderRadius: BorderRadius.circular(20), color: Colors.white.withValues(alpha: pressed ? .28 : (hovered ? .2 : .1))),
        child: Icon(icon, size: 26, color: Colors.white),
      ),
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              step(Icons.remove_rounded, 'Slower', -0.05),
              SizedBox(
                width: columns ? 270 : 170,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: ownText('$shown×', style: Look.display(columns ? 92 : 56).copyWith(color: Colors.white, fontFeatures: const [FontFeature.tabularFigures()])),
                ),
              ),
              step(Icons.add_rounded, 'Faster', 0.05),
            ],
          ),
          const SizedBox(height: 8),
          AnimatedBuilder(
            animation: Listenable.merge([position, duration]),
            builder: (context, _) {
              final left = duration.value - position.value;
              final real = left * (1 / value);
              final saved = (left - real).inMinutes;
              return ownText(
                [
                  if (duration.value > Duration.zero) tr('Ends {TimeOfDay}', {'TimeOfDay': TimeOfDay.fromDateTime(DateTime.now().add(real)).format(context)}),
                  if (saved > 0) trn(saved, '{n} min sooner', '{n} min sooner'),
                  if (saved < 0) trn(-saved, '{n} min later', '{n} min later'),
                ].join('  ·  '),
                style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500, color: MenuInk.dim),
              );
            },
          ),
          SizedBox(height: columns ? 26 : 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (speed, label) in all)
                DeckCard(label: label, selected: (speed - rounded).abs() < 0.005, onTap: () => onChanged(speed), height: columns ? 58 : 48, size: columns ? 18 : 16),
            ],
          ),
        ],
      ),
    );
  }
}

class _SpeedStepButton extends StatelessWidget {
  const _SpeedStepButton({required this.label, required this.onTap, this.selected = false});
  final String label;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: selected ? Colors.white : (hovered ? const Color(0x28FFFFFF) : const Color(0x14FFFFFF)),
      ),
      child: ownText(
        label,
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: selected ? Colors.black : Colors.white),
      ),
    ),
  );
}

// ───────────────────────── Subtitles ─────────────────────────

/// Tracks and how they look: side by side when there's room, otherwise a tab each.
class SubtitlesPane extends StatefulWidget {
  const SubtitlesPane({
    super.key,
    required this.fit,
    required this.offset,
    required this.tracks,
    required this.loading,
    required this.active,
    required this.onTrack,
    required this.onSync,
    this.art,
    this.autoSync = false,
    this.autoSyncNote,
    this.onAutoSync,
    this.onSyncNow,
    this.onUndoSync,
    this.onFollowHost,
    this.onLoadLocal,
    this.readAloud = false,
    this.onReadAloud,
    this.secondaryActive,
    this.onSecondaryTrack,
  });
  final PanelFit fit;
  final double offset;
  final List<sub.SubtitleTrack> tracks;
  final bool loading;
  final sub.SubtitleTrack? active;
  final ValueChanged<sub.SubtitleTrack?> onTrack;
  final VoidCallback onSync;
  final String? art;

  /// "Sync automatically" (the setting of that name), under Sync subtitles when [onAutoSync] is
  /// given; [autoSyncNote] says what it is doing for this video.
  final bool autoSync;
  final String? autoSyncNote;
  final ValueChanged<bool>? onAutoSync;
  final VoidCallback? onLoadLocal;
  final bool readAloud;
  final VoidCallback? onReadAloud;
  final sub.SubtitleTrack? secondaryActive;
  final ValueChanged<sub.SubtitleTrack?>? onSecondaryTrack;

  /// Under it: Sync now (the file timed again from the start) when it isn't working on one,
  /// and Undo when it set a timing.
  final VoidCallback? onSyncNow;
  final VoidCallback? onUndoSync;

  /// A party's guest who picked their own subtitles: back to the host's file and timing.
  final VoidCallback? onFollowHost;

  @override
  State<SubtitlesPane> createState() => _SubtitlesPaneState();
}

class _SubtitlesPaneState extends State<SubtitlesPane> {
  static const _dualKey = '__dual__';
  bool _style = false;
  String? _open; // the language being browsed (or [_dualKey] for dual subtitles)
  bool _onOff = false; // a TV: the ring is on Off, so no language's subtitles show beside it

  @override
  Widget build(BuildContext context) {
    if (widget.fit.tv) return _tvRails();
    final list = MenuSlide(
      index: _open == null ? 0 : (_open == _dualKey ? 2 : 1),
      child: _open == null ? _languages() : (_open == _dualKey ? _dualFiles() : _files(_open!)),
    );
    if (!widget.fit.narrow) {
      return SizedBox(
        height: widget.fit.maxBody,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: list),
            Container(width: 1, margin: const EdgeInsets.symmetric(vertical: 12), color: MenuInk.hair),
            SizedBox(width: 244, child: _SubtitleStyle(art: widget.art)),
          ],
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(10, shortMenus(context) ? 6 : 8, 10, 0),
          child: MenuSegments<bool>(
            value: _style,
            height: shortMenus(context) ? 30 : 32,
            fontSize: 12,
            options: [(false, tr('Tracks')), (true, tr('Appearance'))],
            onChanged: (v) => setState(() => _style = v),
          ),
        ),
        Flexible(
          child: MenuSlide(index: _style ? 1 : 0, child: _style ? _SubtitleStyle(art: widget.art) : list),
        ),
      ],
    );
  }

  Map<String, List<sub.SubtitleTrack>> get _groups {
    final groups = <String, List<sub.SubtitleTrack>>{};
    for (final t in widget.tracks) {
      (groups[t.language] ??= []).add(t);
    }
    return groups;
  }

  Widget _languages() {
    final groups = _groups;
    final real = groups.entries.where((e) => e.value.any((t) => !t.translated)).toList();
    final made = groups.entries.where((e) => e.value.every((t) => t.translated)).toList();
    var i = 0;
    return MenuScroll(
      children: [
        if (widget.onFollowHost case final follow?)
          Rise(
            index: i++,
            child: MenuRow(title: tr("Follow the host's subtitles"), detail: tr('Back to their file and timing'), onTap: follow),
          ),
        Rise(
          index: i++,
          child: _Onward(
            title: tr('Sync subtitles'),
            detail: widget.offset == 0 ? tr('Line them up with the dialogue') : tr('Offset {offset}s', {'offset': '${widget.offset > 0 ? '+' : ''}${widget.offset}'}),
            onTap: widget.onSync,
          ),
        ),
        // (a setting, not a choice of subtitle: its state in words, no tick)
        if (widget.onAutoSync case final onAutoSync?)
          Rise(
            index: i++,
            child: MenuRow(title: tr('Sync automatically'), detail: widget.autoSyncNote, value: widget.autoSync ? tr('On') : tr('Off'), onTap: () => onAutoSync(!widget.autoSync)),
          ),
        if (widget.onSyncNow case final now?)
          Rise(
            index: i++,
            child: MenuRow(title: tr('Sync now'), detail: tr('Times this file again, from the start'), onTap: now),
          ),
        if (widget.onUndoSync case final undo?)
          Rise(
            index: i++,
            child: MenuRow(title: tr('Undo automatic timing'), detail: tr('Back to the timing it had before'), onTap: undo),
          ),
        Rise(
          index: i++,
          child: MenuRow(title: tr('Off'), selected: widget.active == null, onTap: () => widget.onTrack(null)),
        ),
        if (widget.onLoadLocal case final onLoadLocal?)
          Rise(
            index: i++,
            child: _Onward(title: tr('Load local file…'), detail: tr('Load .srt, .vtt or .ass from this device'), onTap: onLoadLocal),
          ),
        if (widget.onReadAloud case final onReadAloud?)
          Rise(
            index: i++,
            child: MenuRow(
              title: tr('Read subtitles aloud (AI Voice)'),
              detail: tr('Speaks active subtitle lines as you watch'),
              value: widget.readAloud ? tr('On') : tr('Off'),
              onTap: onReadAloud,
            ),
          ),
        if (widget.onSecondaryTrack != null && widget.tracks.isNotEmpty)
          Rise(
            index: i++,
            child: _Onward(
              title: tr('Dual subtitles'),
              detail: widget.secondaryActive == null ? tr('Off · show a second language alongside') : '${tr(widget.secondaryActive!.language)} · ${_name(widget.secondaryActive!, widget.tracks)}',
              onTap: () => setState(() => _open = _dualKey),
            ),
          ),
        if (widget.loading)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))),
          )
        else if (groups.isEmpty)
          Padding(
            padding: const EdgeInsets.all(14),
            child: Text(tr('No subtitles found for this one'), style: const TextStyle(fontSize: 12.5, color: MenuInk.dim)),
          )
        else ...[
          for (final e in real) Rise(index: i++, child: _language(e.key, e.value)),
          if (made.isNotEmpty) ...[
            MenuCaption(tr('Auto-translated')),
            for (final e in made) Rise(index: i++, child: _language(e.key, e.value)),
          ],
        ],
      ],
    );
  }

  Widget _language(String lang, List<sub.SubtitleTrack> list) {
    final real = list.where((t) => !t.translated).length;
    final on = widget.active?.language == lang;
    return MenuRow(
      title: tr(lang),
      detail: [
        if (real > 0) trn(real, '{n} file', '{n} files') else tr('Translated on demand'),
        if (on) _name(widget.active!, list),
      ].join(' · '),
      chevron: true,
      selected: on,
      onTap: () => setState(() => _open = lang),
    );
  }

  /// Timed to a camera copy in a cinema: off against a Blu-ray or web release.
  static bool _cam(sub.SubtitleTrack t) => RegExp(r'(^|[^a-z0-9])(hd-?cam|cam(rip)?|hd-?ts|telesync|ts|tc|telecine|hdtc)([^a-z0-9]|$)', caseSensitive: false).hasMatch(t.release);

  /// For extras rather than the film: a making-of, trailer, featurette.
  static bool _extra(sub.SubtitleTrack t) =>
      RegExp(r'making[ ._-]?of|behind[ ._-]?the[ ._-]?scenes|featurette|trailer|teaser|bonus|extras|the[ ._-]?asylums?[ ._-]', caseSensitive: false).hasMatch(t.release);

  /// A language's subtitles: ones likely to be off (camera copies, extras) go last; the rest
  /// keep their order.
  List<sub.SubtitleTrack> _ordered(String lang) {
    final all = _groups[lang] ?? const <sub.SubtitleTrack>[];
    return [...all.where((t) => !_cam(t) && !_extra(t)), ...all.where((t) => _cam(t) && !_extra(t)), ...all.where(_extra)];
  }

  Widget _fileRow(sub.SubtitleTrack t, List<sub.SubtitleTrack> list, {bool entry = false}) => MenuRow(
    title: _name(t, list),
    titleLines: 2,
    selected: t.id == widget.active?.id,
    entry: entry,
    tags: [
      // inside the video, or a file in the torrent
      if (t.provider == 'Built in') MenuTag(tr('Built in'), strong: true),
      // anime: which of our servers it came from (they're all in the menu at once)
      if (animeServers.any((s) => s.name == t.provider)) MenuTag(tr('From {provider}', {'provider': t.provider})),
      if (t.translated) MenuTag(tr('Auto-translated')),
      if (t.hearingImpaired) const MenuTag('SDH'),
      if (_extra(t)) MenuTag(tr('Maybe not this film')) else if (_cam(t)) MenuTag(tr('Cam copy timing')),
      MenuTag(t.format.toUpperCase()),
    ],
    onTap: () => widget.onTrack(t),
  );

  // ── On a TV: three columns ──

  /// Tells when the ring comes onto [child], or onto something inside it.
  static Widget _onRing(VoidCallback arrived, Widget child) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: (has) {
      if (has) arrived();
    },
    child: child,
  );

  void _browse(String? lang) {
    final off = lang == null;
    if (_onOff == off && (off || _open == lang)) return;
    setState(() {
      _onOff = off;
      if (!off) _open = lang;
    });
  }

  /// Languages; the subtitles of the language the ring is on (the one in use, when the menu
  /// opens); and how subtitles look. Moving down the languages shows each one's subtitles
  /// beside it at once, and OK or Right goes into them.
  Widget _tvRails() {
    final groups = _groups;
    final real = groups.entries.where((e) => e.value.any((t) => !t.translated)).toList();
    final made = groups.entries.where((e) => e.value.every((t) => t.translated)).toList();
    final active = widget.active;
    final using = active != null && groups.containsKey(active.language) ? active.language : null;
    final open = _onOff ? null : (_open == _dualKey ? _dualKey : (_open != null && groups.containsKey(_open) ? _open : using));
    final files = open == null || open == _dualKey ? const <sub.SubtitleTrack>[] : _ordered(open);
    final first = files.any((t) => t.id == active?.id) ? null : files.firstOrNull;

    Widget language(String lang, List<sub.SubtitleTrack> list) {
      final count = list.where((t) => !t.translated).length;
      return _onRing(
        () => _browse(lang),
        MenuRow(
          title: tr(lang),
          detail: count == 0 ? tr('Translated on demand') : null,
          selected: using == lang,
          start: false, // (the menu opens on the subtitle in use, in the next column)
          entry: open == lang,
          trailing: count == 0 ? null : TvCount(count, lit: using == lang),
          onTap: () {
            _browse(lang);
            stepRightSoon(this);
          },
        ),
      );
    }

    return TvRails([
      TvRail(
        title: tr('Languages'),
        width: 200,
        children: [
          _onRing(
            () => _browse(null),
            MenuRow(title: tr('Off'), selected: active == null, entry: open == null, onTap: () => widget.onTrack(null)),
          ),
          if (widget.onLoadLocal case final onLoadLocal?)
            MenuRow(title: tr('Load local file…'), detail: tr('.srt / .vtt / .ass'), onTap: onLoadLocal),
          if (widget.onSecondaryTrack != null && widget.tracks.isNotEmpty)
            _onRing(
              () => _browse(_dualKey),
              MenuRow(
                title: tr('Dual subtitles'),
                detail: tr(widget.secondaryActive?.language ?? 'Off'),
                selected: widget.secondaryActive != null,
                entry: open == _dualKey,
                onTap: () {
                  _browse(_dualKey);
                  stepRightSoon(this);
                },
              ),
            ),
          if (widget.loading) TvNote(tr('Looking…'), busy: true),
          for (final e in real) language(e.key, e.value),
          if (made.isNotEmpty) ...[
            MenuCaption(tr('Auto-translated')),
            for (final e in made) language(e.key, e.value),
          ],
        ],
      ),
      TvRail(
        title: open == _dualKey ? tr('Dual subtitles') : (open == null ? tr('Subtitles') : tr(open)),
        width: 330,
        count: open == _dualKey ? widget.tracks.length : (files.isEmpty ? null : files.length),
        children: [
          if (open == _dualKey && widget.onSecondaryTrack != null) ...[
            MenuRow(title: tr('Off'), selected: widget.secondaryActive == null, entry: widget.secondaryActive == null, onTap: () => widget.onSecondaryTrack!(null)),
            for (final t in widget.tracks)
              MenuRow(
                title: '${tr(t.language)} · ${_name(t, widget.tracks)}',
                titleLines: 2,
                selected: t.id == widget.secondaryActive?.id,
                entry: t.id == widget.secondaryActive?.id,
                tags: [MenuTag(t.format.toUpperCase())],
                onTap: () => widget.onSecondaryTrack!(t),
              ),
          ] else if (open != null && open != _dualKey)
            for (final t in files) _fileRow(t, files, entry: t.id == active?.id || identical(t, first))
          else if (widget.loading && groups.isEmpty)
            TvNote(tr('Looking for subtitles…'), busy: true)
          else if (groups.isEmpty)
            TvNote(tr('No subtitles found for this one'))
          else
            TvNote(active == null ? tr('Subtitles are off. Pick a language to see what it has.') : tr('Off turns subtitles off.')),
        ],
      ),
      _SubtitleStyle(
        art: widget.art,
        tv: true,
        offset: widget.offset,
        onSync: widget.onSync,
        autoSync: widget.autoSync,
        autoSyncNote: widget.autoSyncNote,
        onAutoSync: widget.onAutoSync,
        onSyncNow: widget.onSyncNow,
        onUndoSync: widget.onUndoSync,
        onFollowHost: widget.onFollowHost,
      ),
    ]);
  }

  Widget _files(String lang) {
    final list = _ordered(lang);
    return MenuScroll(
      children: [
        Pressable(
          onTap: () => setState(() => _open = null),
          builder: (context, hovered, _) => Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(6, 4, 12, 6),
            child: Row(
              children: [
                Icon(Icons.chevron_left_rounded, size: 23, color: hovered ? Colors.white : MenuInk.dim),
                const SizedBox(width: 3),
                Expanded(
                  child: Text(tr(lang), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, letterSpacing: -.15, color: MenuInk.title)),
                ),
                const SizedBox(width: 8),
                ownText('${list.length}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: MenuInk.faint)),
              ],
            ),
          ),
        ),
        for (var i = 0; i < list.length; i++) Rise(index: i, child: _fileRow(list[i], list)),
      ],
    );
  }

  Widget _dualFiles() {
    final list = widget.tracks;
    return MenuScroll(
      children: [
        Pressable(
          onTap: () => setState(() => _open = null),
          builder: (context, hovered, _) => Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(6, 4, 12, 6),
            child: Row(
              children: [
                Icon(Icons.chevron_left_rounded, size: 23, color: hovered ? Colors.white : MenuInk.dim),
                const SizedBox(width: 3),
                Expanded(
                  child: Text(tr('Dual subtitles'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, letterSpacing: -.15, color: MenuInk.title)),
                ),
                const SizedBox(width: 8),
                ownText('${list.length}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: MenuInk.faint)),
              ],
            ),
          ),
        ),
        MenuRow(title: tr('Off'), selected: widget.secondaryActive == null, onTap: () => widget.onSecondaryTrack?.call(null)),
        for (var i = 0; i < list.length; i++)
          Rise(
            index: i,
            child: MenuRow(
              title: '${tr(list[i].language)} · ${_name(list[i], list)}',
              titleLines: 2,
              selected: list[i].id == widget.secondaryActive?.id,
              tags: [MenuTag(list[i].format.toUpperCase())],
              onTap: () => widget.onSecondaryTrack?.call(list[i]),
            ),
          ),
      ],
    );
  }

  /// The release name when there is one, otherwise "English 3".
  static String _name(sub.SubtitleTrack t, List<sub.SubtitleTrack> list) {
    final r = t.release.replaceAll(RegExp(r'\.(srt|vtt|ass|ssa|sub)$', caseSensitive: false), '').trim();
    if (r.isNotEmpty && r.toLowerCase() != t.language.toLowerCase()) return r;
    return '${tr(t.language)} ${list.indexOf(t) + 1}';
  }
}

/// How captions look, on the title's artwork: the same settings, with the same steps and
/// colours, as Settings > Subtitles (they're one set of settings, so a change here shows there).
/// The player used to offer S / M / L / XL and three colours of its own, which fought with a
/// size or colour picked in Settings.
class _SubtitleStyle extends StatelessWidget {
  const _SubtitleStyle({
    this.art,
    this.tv = false,
    this.offset = 0,
    this.onSync,
    this.autoSync = false,
    this.autoSyncNote,
    this.onAutoSync,
    this.onSyncNow,
    this.onUndoSync,
    this.onFollowHost,
  });
  final String? art;

  /// A TV's Style column: no preview (the subtitles themselves show through the menu, and
  /// change as the settings do), and Sync first, then Sync automatically.
  final bool tv;
  final double offset;
  final VoidCallback? onSync;
  final bool autoSync;
  final String? autoSyncNote;
  final ValueChanged<bool>? onAutoSync;
  final VoidCallback? onSyncNow;
  final VoidCallback? onUndoSync;
  final VoidCallback? onFollowHost;

  static const _label = TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: MenuInk.dim);

  static String _tenths(int v) => (v / 10).toStringAsFixed(v % 10 == 0 ? 0 : 1);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([...SubtitleStyle.settings, PlayerEngine.changes]),
    builder: (context, _) {
      final m3 = PlayerEngine.isMedia3;
      final tvPlayer = LinuxTv.isTv;
      final size = AppSettings.subtitleSize.value;
      final color = AppSettings.subtitleColor.value;
      final back = AppSettings.subtitleBackground.value;
      final backColor = AppSettings.subtitleBackColor.value;
      final bold = AppSettings.subtitleBold.value;
      final italic = AppSettings.subtitleItalic.value;
      final outline = AppSettings.subtitleOutline.value;
      final outlineColor = AppSettings.subtitleOutlineColor.value;
      final shadow = AppSettings.subtitleShadow.value;
      final shadowColor = AppSettings.subtitleShadowColor.value;
      final blur = AppSettings.subtitleBlur.value;
      final spacing = AppSettings.subtitleSpacing.value;
      final top = AppSettings.subtitleTop.value;
      final lift = AppSettings.subtitleLift.value;
      final font = AppSettings.subtitleFont.value;
      // a box strength from the old Soft preset (40) lights the nearest of today's steps
      final box = captionBoxLevels.reduce((a, b) => (a - back).abs() <= (b - back).abs() ? a : b);
      final previewHasBox = back > 0;
      final previewOutline = previewHasBox ? 0.0 : (m3 ? (outline > 0 ? 1.4 : 0.0) : outline / 10 * 1.1);
      final previewShadow = previewHasBox || m3 ? 0.0 : shadow / 10 * 1.1;
      final previewBlur = m3 ? 0.0 : blur / 10 * 1.3;
      final previewEdge = 6 + lift.clamp(0, 45) / 100 * 64;
      final previewStyle = TextStyle(
        fontFamily: m3 ? null : SubtitleStyle.choiceFor(font).preview,
        fontFamilyFallback: const [SubtitleStyle.defaultFamily],
        fontSize: size * .52,
        height: 1.25,
        fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
        fontStyle: italic ? FontStyle.italic : FontStyle.normal,
        letterSpacing: m3 ? 0 : spacing / 10 * 1.0,
      );
      Widget previewText = Stack(
        alignment: Alignment.center,
        children: [
          if (previewOutline > 0)
            Text(
              tr('Subtitle preview'),
              maxLines: 1,
              style: previewStyle.copyWith(
                foreground: Paint()
                  ..style = PaintingStyle.stroke
                  ..strokeWidth = previewOutline * 2
                  ..strokeJoin = StrokeJoin.round
                  ..color = Color(outlineColor)
                  ..maskFilter = previewBlur > 0 ? MaskFilter.blur(BlurStyle.normal, previewBlur) : null,
              ),
            ),
          Text(
            tr('Subtitle preview'),
            maxLines: 1,
            style: previewStyle.copyWith(
              color: Color(color),
              shadows: previewShadow > 0 ? [Shadow(offset: Offset(previewShadow, previewShadow), blurRadius: previewBlur, color: Color(shadowColor))] : null,
            ),
          ),
        ],
      );
      final preview = Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: SizedBox(
            height: 92,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (art != null)
                  CachedNetworkImage(imageUrl: art!, fit: BoxFit.cover, memCacheWidth: 520, fadeInDuration: const Duration(milliseconds: 220))
                else
                  const ColoredBox(color: Color(0xFF14151D)),
                const ColoredBox(color: Color(0x40000000)),
                AnimatedAlign(
                  duration: const Duration(milliseconds: 200),
                  curve: MenuInk.ease,
                  alignment: top ? Alignment.topCenter : Alignment.bottomCenter,
                  child: AnimatedPadding(
                    duration: const Duration(milliseconds: 200),
                    curve: MenuInk.ease,
                    padding: EdgeInsets.only(top: top ? previewEdge : 0, bottom: top ? 0 : previewEdge, left: 10, right: 10),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      curve: MenuInk.ease,
                      padding: EdgeInsets.symmetric(horizontal: size * .26, vertical: size * .05),
                      decoration: BoxDecoration(
                        color: previewHasBox ? Color(backColor).withValues(alpha: back / 100) : Colors.transparent,
                        borderRadius: BorderRadius.circular(size * .14),
                      ),
                      child: previewText,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      final controls = <Widget>[
          MenuStepper(
            title: tr('Text size'),
            label: tr('{size}px', {'size': size}),
            changed: size != AppSettings.subtitleSize.fallback,
            onMinus: () => size > captionSizeMin ? AppSettings.subtitleSize.set(size - captionSizeStep) : null,
            onPlus: () => size < captionSizeMax ? AppSettings.subtitleSize.set(size + captionSizeStep) : null,
            onReset: () => AppSettings.subtitleSize.set(AppSettings.subtitleSize.fallback),
          ),
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(13, 6, 8, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(tr('Colour'), style: _label),
                const SizedBox(height: 8),
                DpadRail(
                  wholeLine: true,
                  child: Wrap(
                    runSpacing: 8,
                    children: [
                      for (final c in captionColors) _Swatch(color: Color(c), selected: color == c, onTap: () => AppSettings.subtitleColor.set(c)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          MenuToggle(title: tr('Bold'), value: bold, onChanged: AppSettings.subtitleBold.set),
          MenuToggle(title: tr('Italic'), value: italic, onChanged: AppSettings.subtitleItalic.set),
          if (!m3)
            MenuStepper(
              title: tr('Letter spacing'),
              label: spacing == 0 ? tr('Normal') : _tenths(spacing),
              changed: spacing != AppSettings.subtitleSpacing.fallback,
              onMinus: () => spacing > -20 ? AppSettings.subtitleSpacing.set(spacing - 5) : null,
              onPlus: () => spacing < 50 ? AppSettings.subtitleSpacing.set(spacing + 5) : null,
              onReset: () => AppSettings.subtitleSpacing.set(AppSettings.subtitleSpacing.fallback),
            ),
          MenuChoice<int>(
            title: tr('Box'),
            detail: tr('Behind the text'),
            value: box,
            options: [for (final v in captionBoxLevels) (v, v == 0 ? tr('None') : '$v%')],
            onChanged: AppSettings.subtitleBackground.set,
          ),
          if (back > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(13, 4, 8, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Box colour', style: _label),
                  const SizedBox(height: 8),
                  Wrap(
                    runSpacing: 8,
                    children: [
                      for (final c in captionBoxColors) _Swatch(color: Color(c), selected: backColor == c, onTap: () => AppSettings.subtitleBackColor.set(c)),
                    ],
                  ),
                ],
              ),
            ),
          // the outline only shows without a box, as in Settings
          if (back == 0 && PlayerEngine.isMedia3)
            // (Media3 draws it at one thickness: there, or not)
            MenuToggle(title: tr('Outline'), value: outline > 0, onChanged: SubtitleStyle.setOutline)
          else if (back == 0) ...[
            MenuStepper(
              title: tr('Outline'),
              detail: m3 ? tr('On or off on Media3') : null,
              label: outline == 0 ? tr('None') : (m3 ? tr('On') : _tenths(outline)),
              changed: outline != AppSettings.subtitleOutline.fallback,
              onMinus: () => outline > 0 ? AppSettings.subtitleOutline.set(outline - 5) : null,
              onPlus: () => outline < 80 ? AppSettings.subtitleOutline.set(outline + 5) : null,
              onReset: () => AppSettings.subtitleOutline.set(AppSettings.subtitleOutline.fallback),
            ),
            if (outline > 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(13, 4, 8, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Outline colour', style: _label),
                    const SizedBox(height: 8),
                    Wrap(
                      runSpacing: 8,
                      children: [
                        for (final c in captionOutlineColors) _Swatch(color: Color(c), selected: outlineColor == c, onTap: () => AppSettings.subtitleOutlineColor.set(c)),
                      ],
                    ),
                  ],
                ),
              ),
            if (!m3) ...[
              MenuStepper(
                title: 'Shadow',
                label: shadow == 0 ? 'None' : _tenths(shadow),
                changed: shadow != AppSettings.subtitleShadow.fallback,
                onMinus: () => shadow > 0 ? AppSettings.subtitleShadow.set(shadow - 5) : null,
                onPlus: () => shadow < 60 ? AppSettings.subtitleShadow.set(shadow + 5) : null,
                onReset: () => AppSettings.subtitleShadow.set(AppSettings.subtitleShadow.fallback),
              ),
              if (shadow > 0)
                MenuChoice<int>(
                  title: 'Shadow strength',
                  value: shadowColor,
                  options: const [(0x60000000, 'Soft'), (0xA0000000, 'Medium'), (0xFF000000, 'Strong')],
                  onChanged: AppSettings.subtitleShadowColor.set,
                ),
              MenuStepper(
                title: 'Soft edges',
                label: blur == 0 ? 'Off' : _tenths(blur),
                changed: blur != AppSettings.subtitleBlur.fallback,
                onMinus: () => blur > 0 ? AppSettings.subtitleBlur.set(blur - 5) : null,
                onPlus: () => blur < 30 ? AppSettings.subtitleBlur.set(blur + 5) : null,
                onReset: () => AppSettings.subtitleBlur.set(AppSettings.subtitleBlur.fallback),
              ),
            ],
          ],
          MenuChoice<bool>(
            title: tr('Place at'),
            value: top,
            options: [(false, tr('Bottom')), (true, tr('Top'))],
            onChanged: AppSettings.subtitleTop.set,
          ),
          MenuStepper(
            title: tr('From the edge'),
            label: lift == 0 ? tr('Edge') : '$lift%',
            changed: lift != AppSettings.subtitleLift.fallback,
            onMinus: () => lift > 0 ? AppSettings.subtitleLift.set(lift - 1) : null,
            onPlus: () => lift < 45 ? AppSettings.subtitleLift.set(lift + 1) : null,
            onReset: () => AppSettings.subtitleLift.set(AppSettings.subtitleLift.fallback),
          ),
          MenuToggle(
            title: 'Keep on the picture',
            detail: 'Never in black bars',
            value: AppSettings.subtitleOnPicture.value,
            onChanged: AppSettings.subtitleOnPicture.set,
          ),
          if (!m3 && !tvPlayer)
            MenuChoice<String>(
              title: 'Styled subtitles',
              detail: switch (AppSettings.subtitleAss.value) {
                'force' => 'Use my style on ASS/SSA',
                'strip' => 'Plain text in my style',
                _ => 'Keep ASS/SSA styling (scale only)',
              },
              value: AppSettings.subtitleAss.value,
              options: const [('scale', 'As made'), ('force', 'My style'), ('strip', 'Plain')],
              onChanged: AppSettings.subtitleAss.set,
            ),
      ];
      if (tv) {
        return TvRail(
          title: tr('Style'),
          width: 300,
          children: [
            if (onFollowHost case final follow?) _Onward(title: tr("Follow the host's subtitles"), detail: tr('Back to their file and timing'), onTap: follow),
            if (onSync != null)
              _Onward(
                title: tr('Sync subtitles'),
                detail: offset == 0 ? tr('Line them up with the dialogue') : tr('Offset {offset}s', {'offset': '${offset > 0 ? '+' : ''}$offset'}),
                onTap: onSync!,
              ),
            if (onAutoSync case final onAutoSync?) MenuToggle(title: tr('Sync automatically'), detail: autoSyncNote, value: autoSync, onChanged: onAutoSync),
            if (onSyncNow case final now?) _Onward(title: tr('Sync now'), detail: tr('Times this file again, from the start'), onTap: now),
            if (onUndoSync case final undo?) _Onward(title: tr('Undo automatic timing'), detail: tr('Back to the timing it had before'), onTap: undo),
            ...controls,
          ],
        );
      }
      return MenuScroll(children: [preview, ...controls]);
    },
  );
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.color, required this.selected, required this.onTap});
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.only(end: 8),
    child: Pressable(
      onTap: onTap,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: MenuInk.ease,
        width: 30,
        height: 30,
        padding: EdgeInsets.all(selected ? 3.5 : 6),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: selected ? VyseColors.accent : Colors.white.withValues(alpha: hovered ? .35 : 0), width: 2),
        ),
        child: DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, color: color)),
      ),
    ),
  );
}

// ───────────────────────── More ─────────────────────────

/// The More tab: captioned groups of rows (picture, sleep, display, other players).
class MorePane extends StatelessWidget {
  const MorePane({super.key, required this.sections});
  final List<(String, List<Widget>)> sections;

  @override
  Widget build(BuildContext context) {
    var i = 0;
    if (DeckScope.maybeOf(context)?.columns ?? false) {
      return LayoutBuilder(
        builder: (context, c) {
          final each = math.min(380.0, (c.maxWidth - 2 * TvRails.gap) / 3);
          // (in order, each group whole, the three columns about as long as each other)
          final columns = List.generate(3, (_) => <(String, List<Widget>)>[]);
          final all = [
            for (final s in sections)
              if (s.$2.isNotEmpty) s,
          ];
          int weight((String, List<Widget>) s) => 1 + s.$2.fold(0, (n, w) => n + (w is MenuChoice ? 3 : 2));
          final total = all.fold(0, (n, s) => n + weight(s));
          var so = 0;
          for (final s in all) {
            columns[math.min(2, (so * 2 + weight(s)) * 3 ~/ math.max(1, total * 2))].add(s);
            so += weight(s);
          }
          return TvRails([
            for (final column in columns)
              if (column.isNotEmpty)
                TvRail(
                  title: column.first.$1,
                  width: each,
                  children: [
                    for (final (n, (caption, rows)) in column.indexed) ...[if (n > 0) MenuCaption(caption), ...rows],
                  ],
                ),
          ]);
        },
      );
    }
    final children = [
      for (final (caption, rows) in sections)
        if (rows.isNotEmpty) ...[
          MenuCaption(caption),
          for (final r in rows) Rise(index: i++, child: r),
        ],
    ];
    // (on a TV it is the last of Settings' columns)
    return TvMenuScope.isIn(context) ? TvRail(title: tr('More'), width: 400, children: children) : MenuScroll(children: children);
  }
}

/// A setting that is on or off.
class MenuToggle extends StatelessWidget {
  const MenuToggle({super.key, required this.title, this.detail, required this.value, required this.onChanged});
  final String title;
  final String? detail;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) =>
      MenuRow(title: title, detail: detail, value: value ? tr('On') : tr('Off'), selected: value, start: false, onTap: () => onChanged(!value));
}

/// Title on the left, − value + on the right. Tapping the value resets it.
class MenuStepper extends StatelessWidget {
  const MenuStepper({super.key, required this.title, this.detail, required this.label, required this.onMinus, required this.onPlus, this.onReset, this.changed = false});
  final String title;
  final String? detail;
  final String label;
  final VoidCallback onMinus;
  final VoidCallback onPlus;
  final VoidCallback? onReset;
  final bool changed; // away from its default: lit

  @override
  Widget build(BuildContext context) {
    final tight = tightMenus(context);
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(13, tight ? 6 : 8, 6, tight ? 6 : 8),
      // (a line of its own to a D-pad, though its buttons are only at the right)
      child: DpadRail(
        wholeLine: true,
        child: Row(
          children: [
            Expanded(child: _MenuLabel(title: title, detail: detail)),
            _StepButton(icon: Icons.remove_rounded, onTap: onMinus),
            Pressable(
              onTap: onReset,
              builder: (context, hovered, _) => SizedBox(
                width: tight ? 62 : 68,
                child: ownText(
                  label,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: tight ? 12.5 : 13.5,
                    fontWeight: FontWeight.w700,
                    color: changed ? VyseColors.accent : (hovered ? MenuInk.title : MenuInk.body),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
            _StepButton(icon: Icons.add_rounded, onTap: onPlus),
          ],
        ),
      ),
    );
  }
}

/// A titled row of choices.
class MenuChoice<T> extends StatelessWidget {
  const MenuChoice({super.key, required this.title, this.detail, required this.value, required this.options, required this.onChanged});
  final String title;
  final String? detail;
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final tight = tightMenus(context);
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(13, tight ? 6 : 8, 8, tight ? 8 : 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _MenuLabel(title: title, detail: detail),
          const SizedBox(height: 8),
          MenuSegments<T>(value: value, height: tight ? 32 : 34, fontSize: 12, options: options, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _MenuLabel extends StatelessWidget {
  const _MenuLabel({required this.title, this.detail});
  final String title;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final tight = tightMenus(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        ownText(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: tight ? 14 : 14.5, height: 1.28, fontWeight: FontWeight.w600, letterSpacing: -.15, color: MenuInk.body),
        ),
        if (detail != null && detail!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: ownText(detail!, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: tight ? 11.5 : 12, height: 1.3, color: MenuInk.dim)),
          ),
      ],
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, pressed) => AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: 34,
      height: 34,
      decoration: BoxDecoration(shape: BoxShape.circle, color: pressed ? const Color(0x30FFFFFF) : (hovered ? const Color(0x22FFFFFF) : const Color(0x12FFFFFF))),
      child: Icon(icon, size: 18, color: hovered ? Colors.white : MenuInk.body),
    ),
  );
}
