import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'story.dart';
import '../data/catalog/tmdb.dart' show Media;
import '../core/lang.dart';
import '../core/layout.dart';
import '../core/lean.dart';
import '../core/look.dart';
import '../core/theme.dart';
import '../dpad/dpad_traversal.dart';
import 'ambient.dart';
import 'common.dart';
import 'section_chrome.dart' show NetImage;
import 'liquid.dart';
import '../core/liquid.dart';

/// What a section page opens with: a hand of covers, the one in front large with its name beside
/// it, the next few fanned out behind. Press one behind and it comes to the front; the one in
/// front lights the page. Discover, Anime, Manga, Audiobooks, Novels and Radio share it, so each
/// opens on something to pick rather than on a wall of small covers or an empty page.
@immutable
class DeckItem {
  const DeckItem({
    required this.id,
    required this.title,
    required this.cover,
    required this.onOpen,
    this.art,
    this.kicker,
    this.meta,
    this.about,
    this.media,
    String? action,
    this.icon = Icons.play_arrow_rounded,
    this.fallback = Icons.movie_outlined,
  }) : _action = action;
  final String id, title;

  /// The cover's address; without one, its name is written on it.
  final String? cover;

  /// The picture that lights the page (the cover where left out).
  final String? art;

  /// Over the title: why it is here ("Continue reading").
  final String? kicker;
  final String? meta, about;

  /// The film or show [about] is the plot of.
  final Media? media;

  /// The button's word and icon.
  final String? _action;
  String get action => _action ?? tr('Open');
  final IconData icon, fallback;
  final VoidCallback onOpen;
}

class CoverDeck extends StatefulWidget {
  const CoverDeck({super.key, required this.items, this.aspect = 2 / 3});

  /// Empty while they are on their way: the deck's room is kept, with blank covers in it.
  final List<DeckItem> items;

  /// A cover's width over its height: 2/3 for a poster, 1 for an album or a book read aloud.
  final double aspect;

  /// The most covers a page gives it.
  static const most = 8;

  @override
  State<CoverDeck> createState() => _CoverDeckState();
}

class _CoverDeckState extends State<CoverDeck> {
  int _at = 0;

  @override
  void didUpdateWidget(CoverDeck old) {
    super.didUpdateWidget(old);
    final were = [for (final i in old.items) i.id], are = [for (final i in widget.items) i.id];
    if (listEquals(were, are)) return;
    // (the same one stays in front when a longer list arrives)
    final front = _at < were.length ? are.indexOf(were[_at]) : 0;
    _at = math.max(0, front);
  }

  void _to(int i) {
    if (widget.items.isEmpty) return;
    setState(() => _at = i % widget.items.length);
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    final size = MediaQuery.sizeOf(context);
    final phone = Layout.isPhone(context);
    final front = items.isEmpty ? null : items[_at];
    return LitBy(
      art: front?.art ?? front?.cover,
      child: LayoutBuilder(
        builder: (context, c) {
          if ((phone && !Layout.isLandscapePhone(context)) || c.maxWidth < 620) {
            final h = math.min(size.height * .38, widget.aspect >= .95 ? 230.0 : 300.0);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // (the fan runs off the edge of the screen)
                SizedBox(height: h, width: c.maxWidth, child: _fan(c.maxWidth + 16, h)),
                const SizedBox(height: 18),
                _words(front, phone: true, height: null),
              ],
            );
          }
          final short = Layout.isShort(context);
          final h = short ? (size.height * .46).clamp(150.0, 210.0) : (size.height * .42).clamp(210.0, 400.0);
          final coverH = widget.aspect >= .95 ? h * .84 : h;
          final words = math.min(560.0, c.maxWidth * (short ? .46 : .42));
          return SizedBox(
            height: h,
            child: DpadRail(
              child: Row(
                children: [
                  SizedBox(width: words, child: _words(front, phone: false, height: h)),
                  const SizedBox(width: 40),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, f) => SizedBox(height: coverH, child: _fan(f.maxWidth, coverH)),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// The covers: the one in front at the left, each one behind it smaller, darker and further
  /// along. One sent back leaves by the left as the next comes forward.
  Widget _fan(double room, double h) {
    final w = h * widget.aspect;
    final n = widget.items.length;
    final step = math.min(w * .64, math.max(w * .3, (room - w) / 3.4));
    final seen = math.max(1, math.min(6, ((room - w) / step).floor()));
    Rect at(int k) {
      final s = math.max(.5, 1 - .1 * k);
      return Rect.fromLTWH(w * (1 - s) * .5 + step * k * (1 - .03 * k), h * (1 - s) / 2, w * s, h * s);
    }

    if (n == 0) {
      return Stack(
        clipBehavior: Clip.none,
        children: [
          for (var k = math.min(seen, 4); k >= 0; k--)
            PositionedDirectional(
              start: at(k).left,
              top: at(k).top,
              width: at(k).width,
              height: at(k).height,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(Look.panel),
                child: ColoredBox(color: Color.lerp(VyseColors.surfaceHi, VyseColors.bg, math.min(1, k * .22))!),
              ),
            ),
        ],
      );
    }
    final order = [for (var i = 0; i < n; i++) ((i - _at) % n, i)]..sort((a, b) => b.$1.compareTo(a.$1));
    final time = Lean.on ? const Duration(milliseconds: 160) : const Duration(milliseconds: 520);
    return GestureDetector(
      onHorizontalDragEnd: (d) {
        final v = (d.primaryVelocity ?? 0) * onward;
        if (v.abs() > 120) _to(v < 0 ? _at + 1 : _at - 1 + n);
      },
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (final (k, i) in order)
            _placed(
              items: widget.items,
              i: i,
              k: k,
              gone: k > seen || (n > 2 && k == n - 1),
              // (the last of them has just left the front: it waits at the left, unseen)
              rect: n > 2 && k == n - 1 ? at(0).translate(-w * .35, 0) : at(math.min(k, seen)),
              time: time,
            ),
        ],
      ),
    );
  }

  Widget _placed({required List<DeckItem> items, required int i, required int k, required bool gone, required Rect rect, required Duration time}) {
    final item = items[i];
    return AnimatedPositionedDirectional(
      key: ValueKey(item.id),
      duration: time,
      curve: Look.curve,
      start: rect.left,
      top: rect.top,
      width: rect.width,
      height: rect.height,
      child: IgnorePointer(
        ignoring: gone,
        child: ExcludeFocus(
          excluding: gone,
          child: AnimatedOpacity(
            opacity: gone ? 0 : 1,
            duration: time ~/ 2,
            child: Pressable(
              onTap: k == 0 ? item.onOpen : () => _to(i),
              focusRadius: Look.panel,
              builder: (context, hovered, pressed) => Squish(
                scale: pressed ? .98 : (hovered ? 1.02 : 1),
                duration: Look.quick,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(Look.panel),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (item.cover == null)
                        _Blank(title: item.title, icon: item.fallback)
                      else
                        // (decoded once, at the size it has in front)
                        NetImage(url: item.cover, fallback: item.fallback, decodeWidth: NetImage.decodeWidthFor(context, 280)),
                      IgnorePointer(
                        child: AnimatedContainer(
                          duration: time,
                          color: VyseColors.bg.withValues(alpha: hovered && k > 0 ? .1 : math.min(.72, k * .17)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _words(DeckItem? item, {required bool phone, required double? height}) {
    if (item == null) return SizedBox(height: height ?? 150);
    final low = height != null && height < 270;
    final n = widget.items.length;
    final text = Column(
      key: ValueKey(item.id),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (item.kicker != null) ...[
          ownText(item.kicker!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: VyseColors.accent)),
          const SizedBox(height: 8),
        ],
        ownText(item.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: Look.display(phone ? 30 : (low ? 30 : 44)).copyWith(height: 1.04)),
        if (item.meta != null && item.meta!.isNotEmpty) ...[
          const SizedBox(height: 10),
          ownText(item.meta!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: VyseColors.textDim)),
        ],
        if (item.about != null && item.about!.isNotEmpty) ...[
          const SizedBox(height: 10),
          Story(
            text: item.about!,
            about: item.media,
            builder: (context, plot) => ownText(plot, maxLines: height != null && height < 240 ? 1 : (phone || low ? 2 : 3), overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, height: 1.5, color: VyseColors.textSoft)),
          ),
        ],
      ],
    );
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: height == null ? MainAxisSize.min : MainAxisSize.max,
      children: [
        Flexible(
          // (a large text size is cut at the foot rather than running over the button)
          child: SingleChildScrollView(
            physics: const NeverScrollableScrollPhysics(),
            child: AnimatedSwitcher(
              duration: Duration(milliseconds: Lean.on ? 120 : 320),
              switchInCurve: Look.curve,
              layoutBuilder: (now, before) => Stack(alignment: AlignmentDirectional.bottomStart, children: [...before, ?now]),
              child: text,
            ),
          ),
        ),
        SizedBox(height: low ? 14 : 22),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PillButton(label: item.action, icon: item.icon, primary: true, onTap: item.onOpen),
            if (n > 1) ...[
              const SizedBox(width: 10),
              _Step(back: true, onTap: () => _to(_at - 1 + n)),
              const SizedBox(width: 6),
              _Step(back: false, onTap: () => _to(_at + 1)),
              const SizedBox(width: 16),
              // where in the hand: the slit of light on the one in front
              for (var i = 0; i < n; i++)
                AnimatedContainer(
                  duration: Look.move,
                  width: i == _at ? 18 : 5,
                  height: 4,
                  margin: const EdgeInsetsDirectional.only(end: 4),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(2), color: i == _at ? VyseColors.accent : VyseColors.ink.withValues(alpha: .2)),
                ),
            ],
          ],
        ),
      ],
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.back, required this.onTap});
  final bool back;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: back ? tr('Previous') : tr('Next'),
    onTap: onTap,
    focusable: false,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: Look.quick,
      width: 42,
      height: 42,
      decoration: Look.box(borderRadius: BorderRadius.circular(Look.control), color: Look.fillFor(hovered)),
      child: Icon(back ? Icons.chevron_left_rounded : Icons.chevron_right_rounded, size: 24, color: hovered ? VyseColors.text : VyseColors.textDim),
    ),
  );
}

class _Blank extends StatelessWidget {
  const _Blank({required this.title, required this.icon});
  final String title;
  final IconData icon;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: VyseColors.surfaceHi,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 30, color: VyseColors.textFaint),
          const SizedBox(height: 10),
          Flexible(child: ownText(title, maxLines: 3, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: VyseColors.textDim))),
        ],
      ),
    ),
  );
}

/// A page's views as large words, the slit of light under the one on show. One row to a D-pad,
/// which starts the page on the one that is showing.
class WordTabs<T> extends StatelessWidget {
  const WordTabs({super.key, required this.options, required this.selected, required this.onPick, this.padding = EdgeInsets.zero});

  /// Each view: its value, its name, and how many things are in it (0: not said).
  final List<(T, String, int)> options;
  final T selected;
  final ValueChanged<T> onPick;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final size = Layout.isPhone(context) ? 17.0 : 20.0;
    return SizedBox(
      height: 46,
      child: DpadRail(
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: padding,
          itemCount: options.length,
          separatorBuilder: (_, _) => const SizedBox(width: 6),
          itemBuilder: (context, i) {
            final (value, label, count) = options[i];
            final on = value == selected;
            final words = Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ownText(label, style: TextStyle(fontSize: size - 2, height: 1.2, letterSpacing: tracking(-.4), fontWeight: FontWeight.w700, color: on ? VyseColors.text : VyseColors.textDim)),
                if (count > 0) ...[const SizedBox(width: 4), ownText('$count', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: on ? VyseColors.accent : VyseColors.textFaint))],
              ],
            );
            if (Liquid.on) {
              return Pressable(
                onTap: () => onPick(value),
                autofocusFallback: on,
                focusRadius: 21,
                builder: (context, hovered, pressed) => Squish(
                  scale: pressed ? .95 : 1,
                  duration: Look.quick,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 240),
                    margin: const EdgeInsets.symmetric(vertical: 2),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    alignment: Alignment.center,
                    decoration: Look.box(borderRadius: BorderRadius.circular(21), color: VyseColors.ink.withValues(alpha: on ? .16 : (hovered ? .08 : 0))),
                    child: words,
                  ),
                ),
              );
            }
            return Pressable(
              onTap: () => onPick(value),
              autofocusFallback: on,
              focusRadius: 14,
              builder: (context, hovered, _) => Padding(
                padding: const EdgeInsets.symmetric(horizontal: 9),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ownText(label, style: TextStyle(fontSize: size, height: 1.2, letterSpacing: tracking(-.4), fontWeight: FontWeight.w700, color: on || hovered ? VyseColors.text : VyseColors.textFaint)),
                        if (count > 0) ...[
                          const SizedBox(width: 4),
                          ownText('$count', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: on ? VyseColors.accent : VyseColors.textFaint)),
                        ],
                      ],
                    ),
                    const SizedBox(height: 5),
                    Visor(on: on),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Things to narrow a page by in one press, in sight rather than behind Filters: its genres, its
/// kinds. One row that slides.
class QuickPicks extends StatelessWidget {
  const QuickPicks({super.key, required this.options, required this.isOn, required this.onPick, this.padding = EdgeInsets.zero});
  final List<String> options;
  final bool Function(String) isOn;
  final ValueChanged<String> onPick;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 42,
    child: DpadRail(
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: padding,
        itemCount: options.length,
        itemBuilder: (context, i) {
          final o = options[i];
          final on = isOn(o);
          return Padding(
            padding: const EdgeInsetsDirectional.only(end: 8),
            child: Pressable(
              onTap: () => onPick(o),
              railEntry: on,
              focusRadius: Look.control,
              builder: (context, hovered, pressed) => Squish(
                scale: pressed ? .96 : 1,
                duration: Look.quick,
                child: AnimatedContainer(
                  duration: Look.quick,
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 17),
                  decoration: Look.box(borderRadius: BorderRadius.circular(Look.control), color: on ? VyseColors.pill(false) : Look.fillFor(hovered)),
                  child: Text(tr(o), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: on ? VyseColors.onPill : (hovered ? VyseColors.text : VyseColors.textSoft))),
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}
