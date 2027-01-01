import 'dart:async';
import 'dart:io' show File;
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SliverConstraints, SliverGridLayout, SliverGridRegularTileLayout;
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:http/http.dart' as http;

import '../core/lang.dart';
import '../core/platform/apple_tv.dart';
import '../data/catalog/genre_mode.dart';
import '../data/net.dart' show defaultImageUserAgent, learnHotlinkReferer, netClient;
import '../core/layout.dart';
import '../core/look.dart';
import '../core/theme.dart';
import '../core/tv_theme.dart' show tvLook;
import 'm3.dart';
import 'tv.dart' show TvButton;
import '../dpad/dpad_root.dart' show backBindings;
import '../dpad/dpad_traversal.dart';
import '../dpad/input_mode_tracker.dart';
import 'common.dart';
import 'voice_search.dart';
import 'liquid.dart';

/// Shared furniture for the Manga / Music / Audiobooks / Live TV tabs: the warm glow behind the
/// header, the title block, a search field, filter chips and empty states.

/// Right edge padding that matches the TMDB pages.
double pageRight(BuildContext context) => Layout.isPhone(context) ? 16 : 40;

/// Room at the bottom so the phone bar and the now-playing bar never cover the last row.
double pageBottom(BuildContext context) =>
    Layout.isPhone(context) ? 180 + MediaQuery.paddingOf(context).bottom : 110;

/// Where a page's own haze used to be. The light behind a page is the artwork's now
/// (widgets/ambient.dart), so this draws nothing.
class PageGlow extends StatelessWidget {
  const PageGlow({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, required this.subtitle, this.trailing, this.showBack = true});
  final String title;
  final String subtitle;
  final Widget? trailing;
  final bool showBack;

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final stackTrailing = phone && !Layout.isLandscape(context) && trailing != null;
    final canPop = showBack && Navigator.of(context).canPop();
    final titleBlock = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      FadeSlideIn(
        offset: 10,
        child: ownText(title,
            style: Look.display(phone ? 34 : 44)),
      ),
      const SizedBox(height: 10),
      FadeSlideIn(
        delay: const Duration(milliseconds: 60),
        offset: 8,
        child: ownText(subtitle, style: TextStyle(color: VyseColors.textDim, fontSize: 14, height: 1.35)),
      ),
    ]);
    final header = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (canPop) ...[
        Transform.translate(offset: Offset(-8 * onward, 0), child: BackLink(onTap: () => Navigator.of(context).maybePop())),
        const SizedBox(height: 10),
      ],
      if (stackTrailing) ...[
        titleBlock,
        const SizedBox(height: 12),
        trailing!,
      ] else
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(child: titleBlock),
          ?trailing,
        ]),
    ]);
    // Back and the header's own buttons are a row for a remote: Right from Back reaches them
    // (they sit a line lower, by the title, so they were never "in line" with it: a site's Pin
    // and the Manga page's Sources, opened as pages, couldn't be reached), Left comes back.
    return canPop && trailing != null ? DpadRail(child: header) : header;
  }
}

class BackLink extends StatelessWidget {
  const BackLink({super.key, required this.onTap});
  final VoidCallback onTap;

  // VyseTV's own look (Settings > Appearance > Style); Material 3's, or the TV look's, in _m3
  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) => tvLook
      ? TvButton.outlined(icon: Icons.chevron_left_rounded, label: tr('Back'), onTap: onTap)
      : M3Button(icon: Icons.arrow_back_rounded, label: tr('Back'), onTap: onTap, kind: M3Kind.text);

  Widget _vyse(BuildContext context) => Pressable(
        onTap: onTap,
        builder: (context, hovered, _) => AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsetsDirectional.fromSTEB(6, 5, 12, 5),
          decoration: Look.box(
            borderRadius: BorderRadius.circular(Look.chip),
            color: hovered ? Look.fillHover : Colors.transparent,
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.chevron_left_rounded, size: 20, color: hovered ? VyseColors.text : VyseColors.textDim),
            Text(tr('Back'),
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: hovered ? VyseColors.text : VyseColors.textDim)),
          ]),
        ),
      );
}

/// The search bar, sized for a section header: a step of light, brighter while you type.
class VyseSearchField extends StatefulWidget {
  const VyseSearchField({
    super.key,
    required this.controller,
    required this.hint,
    this.busy = false,
    this.onSubmit,
    this.autofocus = false,
    this.height,
  });

  final TextEditingController controller;
  final String hint;
  final bool busy;
  final ValueChanged<String>? onSubmit;
  final bool autofocus;
  final double? height;

  @override
  State<VyseSearchField> createState() => _VyseSearchFieldState();
}

class _VyseSearchFieldState extends State<VyseSearchField> {
  final _focus = FocusNode();
  bool _focused = false;
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() => _focused = _focus.hasFocus));
    widget.controller.addListener(_changed);
    if (widget.autofocus) {
      Future.delayed(const Duration(milliseconds: 350), () {
        if (mounted) _focus.requestFocus();
      });
    }
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    _focus.dispose();
    super.dispose();
  }

  void _clear() {
    widget.controller.clear();
    widget.onSubmit?.call('');
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final hasText = widget.controller.text.isNotEmpty;
    return MouseRegion(
      cursor: SystemMouseCursors.text,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: _focus.requestFocus,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          height: widget.height ?? (phone ? 48 : 52),
          padding: EdgeInsets.symmetric(horizontal: (widget.height ?? 52) < 46 ? 12 : 16),
          decoration: Look.box(
            borderRadius: BorderRadius.circular((widget.height ?? 52) < 46 ? Look.control : 20),
            color: VyseColors.ink.withValues(alpha: _focused ? .16 : (_hovered ? .11 : .08)),
          ),
          child: Row(children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: widget.busy
                  ? SizedBox.square(
                      key: ValueKey('busy'),
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: VyseColors.accent),
                    )
                  : Icon(Icons.search_rounded,
                      key: const ValueKey('icon'), size: 20, color: _focused ? VyseColors.text : VyseColors.textDim),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: CallbackShortcuts(
                // Back (Escape, a remote's Back, a controller's B): clears the text, then leaves the box
                bindings: backBindings(() {
                  if (hasText) {
                    _clear();
                  } else if (InputModeTracker.currentMode != InputMode.keyboard || !Dpad.stepOut(_focus)) {
                    _focus.unfocus();
                  }
                }),
                child: TextField(
                  controller: widget.controller,
                  focusNode: _focus,
                  textInputAction: TextInputAction.search,
                  onSubmitted: widget.onSubmit,
                  cursorColor: VyseColors.accent,
                  cursorWidth: 2,
                  cursorRadius: const Radius.circular(2),
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: VyseColors.text),
                  decoration: InputDecoration.collapsed(
                    hintText: widget.hint,
                    hintStyle: TextStyle(fontSize: 15, color: VyseColors.textFaint),
                  ),
                ),
              ),
            ),
            AnimatedScale(
              scale: hasText ? 1 : 0,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutBack,
              child: Pressable(
                onTap: _clear,
                tooltip: tr('Clear (Esc)'),
                // scaled to nothing while the box is empty: not a stop then
                focusable: hasText,
                builder: (context, hovered, _) => AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  width: 26,
                  height: 26,
                  decoration: Look.box(shape: BoxShape.circle, color: VyseColors.ink.withValues(alpha: hovered ? .2 : .1)),
                  child: const Icon(Icons.close_rounded, size: 15),
                ),
              ),
            ),
            // on a TV: say what to look for
            if (VoiceSearch.offered) ...[
              const SizedBox(width: 8),
              VoiceSearchButton(controller: widget.controller, onHeard: widget.onSubmit, prompt: widget.hint),
            ],
          ]),
        ),
      ),
    );
  }
}

/// Discover's sort pill: solid white when selected, bare text that lifts on hover otherwise.
class FilterChipPill extends StatelessWidget {
  const FilterChipPill({super.key, required this.label, required this.selected, required this.onTap, this.icon, this.tab = false});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  /// This chip is one of a page's tabs: with a D-pad the page starts on the selected one
  /// (unless something on the page is marked as its start), and coming up into the row of
  /// tabs lands on it. Wrap the row in a `DpadRail`.
  final bool tab;

  // phone and PC: M3's filter chip; a TV: the white pill when selected, bare text otherwise
  // VyseTV's own look (Settings > Appearance > Style); Material 3's, or the TV look's, in _m3
  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) {
    if (!tvLook) return M3Chip(label: label, selected: selected, icon: icon, onTap: onTap, autofocusFallback: tab && selected);
    return Pressable(
      onTap: onTap,
      autofocusFallback: tab && selected,
      builder: (context, hovered, pressed) {
        final fg = selected ? Colors.black : (hovered ? VyseColors.text : VyseColors.textDim);
        return AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          padding: EdgeInsetsDirectional.fromSTEB(icon == null ? 14 : 11, 8, 14, 8),
          decoration: Look.box(
            borderRadius: BorderRadius.circular(20),
            color: selected ? Colors.white : VyseColors.ink.withValues(alpha: hovered ? .1 : 0),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[Icon(icon, size: 15, color: fg), const SizedBox(width: 6)],
            // (a long label ends in "…" rather than running out of the chip)
            Flexible(child: ownText(label, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: fg))),
          ]),
        );
      },
    );
  }

  Widget _vyse(BuildContext context) => Pressable(
        onTap: onTap,
        autofocusFallback: tab && selected,
        builder: (context, hovered, pressed) {
          final fg = selected ? VyseColors.onPill : (hovered ? VyseColors.text : VyseColors.textDim);
          return Squish(
            scale: pressed ? .94 : 1,
            duration: const Duration(milliseconds: 120),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              padding: EdgeInsetsDirectional.fromSTEB(icon == null ? 14 : 11, 8, 14, 8),
              decoration: Look.box(
                borderRadius: BorderRadius.circular(20),
                color: selected ? VyseColors.pill(false) : VyseColors.ink.withValues(alpha: hovered ? .1 : 0),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (icon != null) ...[Icon(icon, size: 15, color: fg), const SizedBox(width: 6)],
                Flexible(
                  child: AnimatedDefaultTextStyle(
                    duration: const Duration(milliseconds: 220),
                    style: DefaultTextStyle.of(context).style.merge(TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: fg)),
                    child: ownText(label, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false),
                  ),
                ),
              ]),
            ),
          );
        },
      );
}

/// A genre that narrows a list three ways ([GenreMode]). Each tap (OK on a remote) moves it on:
/// off, any of (OR: amber, a tick), must have (AND: green, a plus), not (NOT: red, a minus, struck
/// through), off again. Drawn as the filter panels' chips are, in every look.
class GenreChip extends StatelessWidget {
  const GenreChip({super.key, required this.label, required this.mode, required this.onTap});
  final String label;
  final GenreMode mode;
  final VoidCallback onTap;

  /// Each state's colour (deeper in a light app, to read on it).
  static Color tone(GenreMode mode) => switch (mode) {
        GenreMode.or => VyseColors.light ? const Color(0xFFB7791F) : const Color(0xFFF5C451),
        GenreMode.and => VyseColors.light ? const Color(0xFF15803D) : const Color(0xFF4ADE80),
        GenreMode.not => VyseColors.light ? const Color(0xFFDC2626) : const Color(0xFFF87171),
        GenreMode.off => VyseColors.textDim,
      };

  static IconData? mark(GenreMode mode) => switch (mode) {
        GenreMode.or => Icons.check_rounded,
        GenreMode.and => Icons.add_rounded,
        GenreMode.not => Icons.remove_rounded,
        GenreMode.off => null,
      };

  /// The state in words, for a screen reader.
  static String words(GenreMode mode) => switch (mode) {
        GenreMode.or => tr('any of'),
        GenreMode.and => tr('must have'),
        GenreMode.not => tr('excluded'),
        GenreMode.off => tr('off'),
      };

  @override
  Widget build(BuildContext context) {
    final on = mode != GenreMode.off;
    final tone = GenreChip.tone(mode);
    final icon = mark(mode);
    return Semantics(
      value: words(mode),
      child: Pressable(
        onTap: onTap,
        builder: (context, hovered, pressed) => Squish(
          scale: pressed ? .93 : 1,
          duration: const Duration(milliseconds: 120),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            padding: EdgeInsetsDirectional.fromSTEB(on ? 7 : 10, 6, 10, 6),
            decoration: Look.box(
              borderRadius: BorderRadius.circular(Look.chip),
              color: on ? tone.withValues(alpha: hovered ? .3 : .2) : Look.fillFor(hovered),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) ...[Icon(icon, size: 14, color: tone), const SizedBox(width: 3)],
              Text(
                tr(label),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: on ? tone : (hovered ? VyseColors.text : VyseColors.textDim),
                  decoration: mode == GenreMode.not ? TextDecoration.lineThrough : null,
                  decorationColor: tone,
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// What a [GenreChip]'s taps do, for under a "Genres" heading.
class GenreLegend extends StatelessWidget {
  const GenreLegend({super.key});

  @override
  Widget build(BuildContext context) {
    Widget item(GenreMode m, String text) => Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(GenreChip.mark(m), size: 13, color: GenreChip.tone(m)),
          const SizedBox(width: 2),
          ownText(text, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: GenreChip.tone(m))),
        ]);
    return Wrap(spacing: 10, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
      ownText(tvLook ? tr('OK on a genre:') : tr('Tap a genre:'), style: TextStyle(fontSize: 11, color: VyseColors.textFaint)),
      item(GenreMode.or, tr('Any (OR)')),
      item(GenreMode.and, tr('Must have (AND)')),
      item(GenreMode.not, tr('Exclude (NOT)')),
    ]);
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, required this.body, this.action, this.actionIcon = Icons.refresh_rounded});
  final IconData actionIcon;
  final IconData icon;
  final String title;
  final String body;
  final (String, VoidCallback)? action;

  @override
  Widget build(BuildContext context) => FadeSlideIn(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 60, horizontal: 24),
          child: Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 34, color: VyseColors.textFaint),
              const SizedBox(height: 16),
              ownText(title, textAlign: TextAlign.center, style: Look.heading),
              const SizedBox(height: 6),
              ownText(body, textAlign: TextAlign.center, style: TextStyle(color: VyseColors.textDim, fontSize: 14, height: 1.45)),
              if (action != null) ...[
                const SizedBox(height: 16),
                // (the app's own button, which a remote reaches and rings like the rest)
                PillButton(label: action!.$1, icon: actionIcon, onTap: action!.$2),
              ],
            ]),
          ),
        ),
      );
}

/// Network image with the app's placeholder and fallback, decoded at about the size it is drawn.
class NetImage extends StatelessWidget {
  const NetImage({super.key, required this.url, this.fit = BoxFit.cover, this.fallback = Icons.image_not_supported_outlined, this.decodeWidth, this.aspect});
  final String? url;
  final BoxFit fit;
  final IconData fallback;

  /// How wide to decode the picture, in real pixels: about as wide as it is shown. Left out it
  /// is worked out from the box the picture fills ([decodeWidthFor] of its width), so that a
  /// wall of posters from a source that sends them two or three thousand pixels tall is not a
  /// great deal of memory and a long wait on a TV box. (In a box with no width to go by, the
  /// picture is decoded as big as its file.)
  final int? decodeWidth;

  /// For a picture that may be wider than its box (width over height), filling (covering) it:
  /// it is then drawn as wide as that over the box's height, and decoded so. Left out, 16/9
  /// for YouTube's video stills (a song's art can be one, in a square) and the box's own
  /// shape for anything else.
  final double? aspect;

  /// A decode width for a picture shown [shown] logical pixels wide here: its real pixels,
  /// rounded up to a step so that a card a few pixels wider or narrower uses the same copy, and
  /// [most] at the most. (Nothing for a width that is not known yet: the picture is then
  /// decoded as it is.) The file is never decoded bigger than it is.
  static int? decodeWidthFor(BuildContext context, double shown, {int most = 1440}) =>
      shown.isFinite && shown > 0 ? (((shown * MediaQuery.devicePixelRatioOf(context)) / 96).ceil() * 96).clamp(96, most) : null;

  // The widths each picture was lately decoded at, newest last (a few hundred pictures).
  static final _widths = <String, List<int>>{};

  /// Notes that [url] is decoded [width] wide ([decodedCopy] looks there) and gives [width] back.
  static int? note(String url, int? width) {
    if (width == null) return null;
    final list = _widths.remove(url) ?? <int>[];
    if (!list.contains(width)) list.add(width);
    if (list.length > 3) list.removeAt(0);
    _widths[url] = list;
    if (_widths.length > 400) _widths.remove(_widths.keys.first);
    return width;
  }

  /// The widest copy of [url] already decoded and in memory, other than the one [except] wide
  /// (null: the file's own size; left out, any), or nothing. A picture decoded at the size it
  /// is drawn is a different copy on a card than on the page the card opens: shown while the
  /// page's own copy loads, the poster in a Hero flight, or a card after a resize, is never
  /// blank for the frames that takes (as it was not when every copy was the file's full size).
  static ImageProvider? decodedCopy(String url, {int? except = -1}) {
    final cache = PaintingBinding.instance.imageCache;
    ImageProvider? best;
    var widest = -1;
    for (final w in <int?>[null, ...?_widths[url]]) {
      if (w == except) continue;
      final size = w ?? 1 << 30;
      if (size <= widest) continue;
      final provider = ResizeImage.resizeIfNeeded(w, null, CachedNetworkImageProvider(url, headers: effectiveHeaders(url)));
      var held = false;
      // (the key comes back at once: a network picture's key is the picture itself)
      provider.obtainKey(ImageConfiguration.empty).then((key) {
        final s = cache.statusForKey(key);
        held = s.keepAlive || (s.live && !s.pending);
      });
      if (held) {
        best = provider;
        widest = size;
      }
    }
    return best;
  }

  /// [url] for a placeholder [shown] wide: a copy already in memory ([decodedCopy]: the card's
  /// that opened the page), or one decoded at that size.
  static ImageProvider copyFor(BuildContext context, String url, double shown) =>
      decodedCopy(url) ??
      ResizeImage.resizeIfNeeded(decodeWidthFor(context, shown), null, CachedNetworkImageProvider(url, headers: effectiveHeaders(url)));

  /// Installs [VyseImageCacheManager] as [CachedNetworkImageProvider.defaultCacheManager] so
  /// every remote image request inherits [netImageHeaders] and [netClient]'s DNS resilience.
  static void installCache() {
    CachedNetworkImageProvider.defaultCacheManager = VyseImageCacheManager.instance;
  }

  static bool _wide(String url) => url.contains('ytimg.com/');

  /// The file behind an address of a picture kept on this device (`vyse-book://`), set by
  /// whoever keeps such pictures (main.dart: the EPUB books).
  static File? Function(String url)? localFile;

  /// What a picture is asked for with, when its site wants something (a manga site's Referer).
  static Map<String, String>? Function(String url)? get headersFor => netImageHeadersFor;
  static set headersFor(Map<String, String>? Function(String url)? f) => netImageHeadersFor = f;

  static Map<String, String>? effectiveHeaders(String u) => netImageHeaders(u);

  static Map<String, String>? _effectiveHeaders(String u) => netImageHeaders(u);

  @override
  Widget build(BuildContext context) {
    final empty = ColoredBox(
      color: VyseColors.surface,
      child: Center(child: Icon(fallback, color: VyseColors.textFaint, size: 22)),
    );
    if (url == null || url!.isEmpty) return empty;
    final u = url!;
    // a picture kept on this device (the cover and the illustrations of an EPUB of your own,
    // data/novel/local_epub.dart): its file, decoded no bigger than it is shown
    if (localFile != null && u.startsWith('vyse-book://')) {
      final file = localFile!(u);
      if (file == null) return empty;
      return LayoutBuilder(
        builder: (context, c) => Image.file(
          file,
          fit: fit,
          cacheWidth: decodeWidth ?? decodeWidthFor(context, c.maxWidth.isFinite ? c.maxWidth : 800),
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => empty,
        ),
      );
    }
    Widget image(int? width) {
      note(u, width);
      return CachedNetworkImage(
        imageUrl: u,
        httpHeaders: _effectiveHeaders(u),
        fit: fit,
        memCacheWidth: width,
        fadeInDuration: const Duration(milliseconds: 300),
        placeholder: (_, _) {
          final copy = decodedCopy(u, except: width);
          return copy == null ? ColoredBox(color: VyseColors.surface) : Image(image: copy, fit: fit);
        },
        errorWidget: (_, _, _) => empty,
      );
    }

    if (decodeWidth != null) return image(decodeWidth);
    final a = aspect ?? (_wide(u) ? 16 / 9 : 0);
    return LayoutBuilder(
      builder: (context, c) => image(decodeWidthFor(context, math.max(c.maxWidth, fit == BoxFit.cover && c.maxHeight.isFinite ? c.maxHeight * a : 0))),
    );
  }
}

/// Grid of art (width × [aspect]) with a fixed [caption] strip underneath. Columns are worked out
/// from [maxWidth], and the caption never shrinks with the cell, so titles can't overflow.
Widget captionedGrid({
  required double maxWidth,
  required double aspect,
  required double caption,
  required int itemCount,
  required IndexedWidgetBuilder itemBuilder,
  double spacing = 12,
  double runSpacing = 16,
}) =>
    SliverGrid.builder(
      gridDelegate: _CaptionedGridDelegate(maxWidth: maxWidth, aspect: aspect, caption: caption, spacing: spacing, runSpacing: runSpacing),
      itemCount: itemCount,
      itemBuilder: itemBuilder,
    );

/// The layout of [captionedGrid], worked out from the width as the grid is laid out.
///
/// It used to be worked out in a SliverLayoutBuilder, which builds again whenever the sliver's
/// constraints change, and those hold the scroll offset: every cell on screen was built again
/// for every frame of a scroll. A playlist of eleven thousand channels "lagged" on a TV for it.
class _CaptionedGridDelegate extends SliverGridDelegate {
  const _CaptionedGridDelegate({required this.maxWidth, required this.aspect, required this.caption, required this.spacing, required this.runSpacing});
  final double maxWidth, aspect, caption, spacing, runSpacing;

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    final cross = constraints.crossAxisExtent;
    final cols = math.max(1, ((cross + spacing) / (maxWidth + spacing)).ceil());
    final w = math.max(0.0, cross - spacing * (cols - 1)) / cols;
    final h = w * aspect + caption;
    return SliverGridRegularTileLayout(
      crossAxisCount: cols,
      mainAxisStride: h + runSpacing,
      crossAxisStride: w + spacing,
      childMainAxisExtent: h,
      childCrossAxisExtent: w,
      reverseCrossAxis: axisDirectionIsReversed(constraints.crossAxisDirection),
    );
  }

  @override
  bool shouldRelayout(_CaptionedGridDelegate old) =>
      old.maxWidth != maxWidth || old.aspect != aspect || old.caption != caption || old.spacing != spacing || old.runSpacing != runSpacing;
}

/// Image downloader that injects [netImageHeaders] (hotlink `Referer`, etc.) for hosts that
/// require them, and routes image requests through [netClient] (Encrypted DNS + DoH fallback).
class VyseImageFileService extends HttpFileService {
  VyseImageFileService({http.Client? httpClient}) : super(httpClient: httpClient ?? netClient);

  @override
  Future<FileServiceResponse> get(String url, {Map<String, String>? headers}) async {
    final extra = netImageHeaders(url);
    final merged = extra == null ? headers : <String, String>{...extra, ...?headers};
    final res = await super.get(url, headers: merged);
    if (res.statusCode == 403 || res.statusCode == 401) {
      final uri = Uri.tryParse(url);
      final hasReferer = merged?.keys.any((k) => k.toLowerCase() == 'referer') ?? false;
      if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https') && !hasReferer) {
        unawaited(res.content.drain<void>().catchError((Object _) {}));
        final ref = '${uri.origin}/';
        final hasUa = merged?.keys.any((k) => k.toLowerCase() == 'user-agent') ?? false;
        final retryHeaders = <String, String>{
          ...?merged,
          'Referer': ref,
          if (!hasUa) 'User-Agent': defaultImageUserAgent,
        };
        final retry = await super.get(url, headers: retryHeaders);
        if (retry.statusCode >= 200 && retry.statusCode < 300) {
          learnHotlinkReferer(uri.host, ref);
        }
        return retry;
      }
    }
    return res;
  }
}

/// App-wide cache manager backing [CachedNetworkImageProvider.defaultCacheManager] so every
/// remote poster, backdrop, and thumbnail inherits hotlink headers and resilient DNS.
class VyseImageCacheManager extends CacheManager with ImageCacheManager {
  VyseImageCacheManager._()
      : super(AppleTv.cacheConfig(DefaultCacheManager.key, fileService: VyseImageFileService()));

  static final VyseImageCacheManager instance = VyseImageCacheManager._();
}
