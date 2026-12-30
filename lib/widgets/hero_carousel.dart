import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import 'story.dart';
import '../data/catalog/local_text.dart';
import '../core/baked_gradient.dart';
import '../core/lang.dart';
import '../core/layout.dart';
import '../core/look.dart';
import '../core/nav.dart';
import '../core/logs/perf.dart';
import '../core/theme.dart';
import '../core/lean.dart';
import '../core/platform/tizen_tv.dart' show LinuxTv;
import '../core/tv_theme.dart';
import '../data/app_settings.dart';
import '../data/catalog/tmdb.dart';
import '../screens/player/player_page.dart';

import '../data/trackers/tracker_hub.dart';
import '../core/platform/platform_detector.dart' show PlatformDetector;
import '../dpad/input_mode_tracker.dart' show InputMode, InputModeTracker;
import 'ambient.dart';
import 'common.dart';
import 'section_chrome.dart' show NetImage;
import 'm3.dart';
import 'tv.dart';
import 'liquid.dart';
import 'in_language.dart';

const _ease = Curves.easeInOutCubic;
const _morph = Duration(milliseconds: 720);

/// Home spotlight: the artwork in a big soft frame, like a screen on a wall, and its own light on
/// the page around it ([Ambient]). Spotlight mode ([immersive]): the frame opens until the artwork
/// fills the window, and the info glides to the centre.
class HeroCarousel extends StatefulWidget {
  const HeroCarousel({
    super.key,
    required this.items,
    required this.scroll,
    required this.immersive,
    required this.height,
  });

  final List<Media> items;
  final ScrollController scroll;
  final bool immersive;
  final double height;

  /// The frame's distance from the edges of the room the hero has.
  static EdgeInsets frame(BuildContext context) {
    final phone = Layout.isPhone(context);
    return startToEnd(EdgeInsets.fromLTRB(
      phone ? 12 : Layout.railCollapsed + 10,
      Layout.topChrome(context) + (phone ? 6 : (hasCustomWindowButtons ? 2 : 14)),
      phone ? 12 : 22,
      phone ? 16 : 20,
    ));
  }

  static double corner(BuildContext context) => Layout.isPhone(context) ? 30 : (tvLook ? 24 : Look.sheet);

  @override
  State<HeroCarousel> createState() => HeroCarouselState();
}

class HeroCarouselState extends State<HeroCarousel> {
  /// How long a slide shows: TV M3's 5 s on a TV, 8 s on the weakest (each slide is a
  /// full-screen picture to fetch and decode), 9 s elsewhere.
  static Duration get _slide => !tvLook ? const Duration(seconds: 9) : Duration(seconds: Lean.weak ? 8 : 5);
  int _index = 0;
  Timer? _auto;

  /// A TV: focus is on the hero's buttons, and the slides hold still (TV M3's carousel pauses
  /// while it has focus: what you are about to press doesn't change under you).
  bool _held = false;

  void _onFocus(bool on) {
    if (!tvLook || on == _held) return;
    _held = on;
    on ? _auto?.cancel() : _schedule();
  }

  @override
  void initState() {
    super.initState();
    for (final m in widget.items) {
      HomeFeed.instance.logo(m).ignore();
      LocalText.say(m.overview, about: m).ignore();
    }
    _schedule();
  }

  bool _phoneArtWarmed = false;

  /// The slide lights the page.
  void _light() => Ambient.show(context, widget.items[_index].backdrop('w780') ?? widget.items[_index].poster());

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _light();
    // Phones show portrait art: look it up for every slide up front so nothing pops in late.
    if (!_phoneArtWarmed && Layout.isPhone(context)) {
      _phoneArtWarmed = true;
      for (final m in widget.items) {
        HomeFeed.instance.phoneArt(m).ignore();
      }
    }
  }

  @override
  void dispose() {
    _auto?.cancel();
    super.dispose();
  }

  void _schedule() {
    _auto?.cancel();
    if (_held) return;
    _auto = Timer(_slide, _autoNext);
  }

  /// The slide show's own step. Lean (a TV): not while the hero is scrolled off the screen,
  /// where a new slide is a full-screen picture fetched, decoded and uploaded for nobody.
  void _autoNext() {
    final s = widget.scroll;
    if (Lean.on && s.hasClients && s.offset >= widget.height) return _schedule();
    next();
  }

  void next() => go(_index + 1);
  void prev() => go(_index - 1);

  void go(int i) {
    if (!mounted) return;
    final n = widget.items.length;
    perfMark('slide ${(i % n + n) % n}');
    setState(() => _index = (i % n + n) % n);
    _light();
    _schedule();
    // Warm exactly the image the next slide will show (same URL and decode size), so the
    // crossfade never has to decode a big image mid-animation.
    final phone = Layout.isPhone(context);
    final nextMedia = widget.items[(_index + 1) % n];
    void warm(String? url) {
      if (url == null || !mounted) return;
      precacheImage(ResizeImage(CachedNetworkImageProvider(url, headers: NetImage.effectiveHeaders(url)), width: screenDecodeWidth(context)), context);
    }

    if (phone) {
      HomeFeed.instance.phoneArt(nextMedia).then((u) => warm(u ?? nextMedia.backdrop('w780')));
    } else {
      warm(nextMedia.backdrop(backdropSize));
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final ff = Layout.of(context);
    final phone = ff == FormFactor.phone;
    final centered = phone || widget.immersive;
    final m = widget.items[_index];

    final inset = Layout.inset(context);
    final tv = tvLook;
    final frame = widget.immersive ? EdgeInsets.zero : HeroCarousel.frame(context);
    final available = size.width - frame.horizontal - (phone ? 40 : 96);
    final blockW = math.min(available, centered ? 660.0 : 600.0);

    // (not a focus stop: it only hears focus arrive and leave inside it)
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: _onFocus,
      child: GestureDetector(
      onHorizontalDragEnd: (d) {
        final v = (d.primaryVelocity ?? 0) * onward;
        if (v.abs() > 200) v < 0 ? next() : prev();
      },
      child: AnimatedContainer(
        duration: _morph,
        curve: _ease,
        height: widget.height,
        padding: frame,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: widget.immersive ? 0 : HeroCarousel.corner(context)),
          duration: _morph,
          curve: _ease,
          builder: (context, r, child) => ClipRRect(borderRadius: BorderRadius.circular(r), child: child),
          child: Stack(
          fit: StackFit.expand,
          children: [
            // Parallax: the backdrop layer only moves; the fade-out is a dark overlay painted on
            // top. (Opacity on a full-screen image forces an off-screen copy every frame, which
            // measured at 20-80 ms per frame on a 1440p / 179 Hz display.)
            ClipRect(
              child: ListenableBuilder(
                listenable: widget.scroll,
                builder: (context, child) {
                  // (filling the window; in its frame it goes up whole, as a card does: sliding
                  // and darkening inside one, it left a dark box)
                  final off = widget.immersive && widget.scroll.hasClients
                      ? widget.scroll.offset.clamp(0.0, widget.height)
                      : 0.0;
                  final fade = (off / widget.height).clamp(0.0, 1.0) * .8;
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      Transform.translate(
                        offset: Offset(0, off * .5),
                        child: child,
                      ),
                      if (fade > 0)
                        ColoredBox(
                          color: Colors.black.withValues(alpha: fade),
                        ),
                    ],
                  );
                },
                // Always laid out at full-window height and clipped to the hero, so growing into
                // the spotlight only moves the clip edge instead of re-rendering the image.
                child: OverflowBox(
                  alignment: Alignment.topCenter,
                  minWidth: size.width,
                  maxWidth: size.width,
                  minHeight: size.height,
                  maxHeight: size.height,
                  child: RepaintBoundary(
                    child: _Backdrop(media: m, phone: phone),
                  ),
                ),
              ),
            ),
            RepaintBoundary(child: _Scrims(centered: centered)),
            PositionedDirectional(
              start: phone ? 20 : (widget.immersive ? inset : inset - startToEnd(frame).left + 10),
              end: phone ? 20 : 48,
              bottom: phone ? 22 : (widget.immersive ? math.max(40, widget.height * .07) : (tv ? 28 : 40)),
              child: AnimatedAlign(
                duration: _morph,
                curve: _ease,
                alignment: centered
                    ? Alignment.bottomCenter
                    : AlignmentDirectional.bottomStart,
                child: RepaintBoundary(
                  child: _InfoBlock(
                    media: m,
                    width: blockW,
                    centered: centered,
                    compact: phone,
                    index: _index,
                    // (beside the info on a wide screen: what comes next, in pictures)
                    count: tv || !centered ? 0 : widget.items.length,
                    onDot: go,
                  ),
                ),
              ),
            ),
            if (!tv && !centered && size.width >= 1000)
              PositionedDirectional(
                end: 32,
                bottom: 40,
                child: _ComingUp(items: widget.items, index: _index, onTap: go),
              ),
            // a TV: TV M3's indicator, at the foot of the picture on the right
            if (tv && !widget.immersive)
              PositionedDirectional(
                end: 32,
                bottom: 32,
                child: TvIndicatorRow(count: widget.items.length, index: _index, onTap: go),
              ),
            if (!phone && (PlatformDetector.isTV() || InputModeTracker.currentMode == InputMode.keyboard))
              PositionedDirectional(
                end: 28,
                bottom: 22,
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: widget.immersive ? 1 : 0,
                    duration: const Duration(milliseconds: 400),
                    child: const _KeyHints(),
                  ),
                ),
              ),
          ],
        ),
        ),
      ),
      ),
    );
  }
}

// ───────────────────────── Backdrop + scrims ─────────────────────────

class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.media, required this.phone});
  final Media media;
  final bool phone;

  @override
  Widget build(BuildContext context) => Lean.on
      ? _picture(context)
      : AnimatedSwitcher(
    // (a TV: a shorter fade, with no zoom: see _Drift)
    duration: Duration(milliseconds: _still ? 500 : 1000),
    switchInCurve: Curves.easeInOut,
    // (the last picture stays whole under the new one until that covers it)
    switchOutCurve: const Threshold(0),
    // Clean cross-fade without competing zoom/scale transforms that cause subpixel shimmer.
    transitionBuilder: (child, a) => FadeTransition(opacity: a, child: child),
    layoutBuilder: (current, previous) =>
        Stack(fit: StackFit.expand, children: [...previous, ?current]),
    child: _picture(context),
  );

  /// The slide's picture. Lean (a TV): shown as it is, so a new slide is a cut: a cross-fade is
  /// the whole screen drawn twice, through an opacity layer, for half a second.
  Widget _picture(BuildContext context) => phone
        ? FutureBuilder<String?>(
            key: ValueKey(media.id),
            future: HomeFeed.instance.phoneArt(media),
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) return ColoredBox(color: VyseColors.bg);
              final art = snap.data;
              return art == null
                  ? _Drift(url: media.backdrop('w780'))
                  : _Drift(url: art, alignment: const Alignment(0, -.2));
            },
          )
        : _Drift(
            key: ValueKey(media.id),
            url: media.backdrop(backdropSize),
          );
}

/// Decode width for full-screen images: the screen's physical width, not the file's
/// (TMDB originals can be 4K+, which is a lot of texture to push every frame).
int screenDecodeWidth(BuildContext context) {
  final mq = MediaQuery.of(context);
  final w = (mq.size.width * mq.devicePixelRatio).round().clamp(640, 3840);
  // the weakest TV boxes, and LG and Samsung TVs: no wider than the file they are given ([backdropSize])
  if (Lean.weak || LinuxTv.isTv) return math.min(w, 1280);
  // Any other TV: 1920 at most. Some hand the app a 4K surface, where a slide decoded as wide
  // as the screen is 33 MB, and 66 MB with the next one warmed, out of a 128 MB image cache,
  // beside the video's own buffers; at 1920 it is 8 MB. Under the scrims nobody sees the rest.
  return PlatformDetector.isTV() ? math.min(w, 1920) : w;
}

/// Which copy of a backdrop fills the screen: TMDB's original, or on the weakest TV boxes its
/// 1280-wide one. An original can be 4K: megabytes to fetch, a long decode on a slow chip and
/// 8 MB of texture to upload, for a picture that sits under a scrim. An LG or a Samsung TV too:
/// their interface is 1920 wide at most, the TV's player shares the app's memory, and on a
/// Samsung tester's set the hero's words stood there seconds before its picture (2026-11-27).
String get backdropSize => Lean.weak || LinuxTv.isTv ? 'w1280' : 'original';

/// Whether the hero's picture holds still: on a TV. Its slow push-in redrew the whole screen
/// every frame for as long as Home was open, and a TV's graphics chip pays for that twice (the
/// app is drawn into a texture over the video, then composited again): testers found the app
/// slow on TVs where their other apps ran smoothly.
bool get _still => PlatformDetector.isTV();

/// Holds the hero backdrop steady and crisp without slow zoom/scale drift.
class _Drift extends StatelessWidget {
  const _Drift({super.key, required this.url, this.alignment = const Alignment(.5, -.4)});
  final String? url;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    if (url == null) return ColoredBox(color: VyseColors.surface);
    return RepaintBoundary(
      child: CachedNetworkImage(
        imageUrl: url!,
        httpHeaders: NetImage.effectiveHeaders(url!),
        fit: BoxFit.cover,
        alignment: alignment,
        memCacheWidth: screenDecodeWidth(context),
        filterQuality: FilterQuality.medium,
        fadeInDuration: const Duration(milliseconds: 400),
        placeholder: (_, _) => ColoredBox(color: VyseColors.bg),
        errorWidget: (_, _, _) => ColoredBox(color: VyseColors.surface),
      ),
    );
  }
}

class _Scrims extends StatelessWidget {
  const _Scrims({required this.centered});
  final bool centered;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: centered ? 1 : 0),
    duration: _morph,
    curve: _ease,
    builder: (context, t, _) {
      const bg = Colors.black; // (in a light app too: the words on the artwork are white)
      return Stack(
        fit: StackFit.expand,
        children: [
          // (each one is laid only as far as it reaches, not over the whole picture: Scrim)
          // left fade behind poster + text (normal mode only)
          if (t < 1) Scrim.left(color: bg, alphas: [.5 * (1 - t), .26 * (1 - t), 0], stops: const [0, .32, .6]),
          // a dark foot for the words
          Scrim.bottom(color: bg, alphas: [.8 + .16 * t, .5 + .1 * t, 0], stops: [0, .24 + .04 * t, .58]),
          // top shade so window controls and the rail logo stay readable
          if (t > 0) Scrim.top(color: bg, alphas: [.45 * t, 0], stops: const [0, .22]),
          // a soft pool of shadow under centred text (on a TV from a picture of itself)
          if (t > 0)
            GradientBox(
              gradient: RadialGradient(
                center: const Alignment(0, .75),
                radius: .9,
                colors: [
                  bg.withValues(alpha: .55 * t),
                  bg.withValues(alpha: 0),
                ],
              ),
            ),
        ],
      );
    },
  );
}

// ───────────────────────── Poster + info ─────────────────────────

/// What the next slides are, as small pictures at the foot of the frame. One takes the frame when
/// it is pressed.
class _ComingUp extends StatelessWidget {
  const _ComingUp({required this.items, required this.index, required this.onTap});
  final List<Media> items;
  final int index;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var step = 1; step <= math.min(3, items.length - 1); step++)
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 10),
          child: _thumb(context, (index + step) % items.length),
        ),
    ],
  );

  Widget _thumb(BuildContext context, int i) {
    final m = items[i];
    return Pressable(
      onTap: () => onTap(i),
      tooltip: m.shown,
      // (with a D-pad the slides are browsed in the spotlight: Up from the hero)
      focusable: false,
      builder: (context, hovered, pressed) => Squish(
        scale: pressed ? .96 : (hovered ? 1.05 : 1),
        duration: Look.quick,
        curve: Look.curve,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(Look.control),
          child: SizedBox(
            width: 116,
            height: 66,
            child: Stack(fit: StackFit.expand, children: [
              NetImage(url: m.backdrop('w780')),
              AnimatedContainer(duration: Look.quick, color: Colors.black.withValues(alpha: hovered ? 0 : .38)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _InfoBlock extends StatelessWidget {
  const _InfoBlock({
    required this.media,
    required this.width,
    required this.centered,
    required this.compact,
    required this.index,
    required this.count,
    required this.onDot,
  });

  final Media media;
  final double width;
  final bool centered;
  final bool compact;
  final int index;
  final int count;
  final ValueChanged<int> onDot;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: _morph,
    curve: _ease,
    width: width,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (Lean.on)
          _Details(key: ValueKey('${media.id}-$centered'), media: media, centered: centered, compact: compact)
        else
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 520),
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.bottomCenter,
            children: [...previous, ?current],
          ),
          child: _Details(
            key: ValueKey('${media.id}-$centered'),
            media: media,
            centered: centered,
            compact: compact,
          ),
        ),
        const SizedBox(height: 20),
        AnimatedAlign(
          duration: _morph,
          curve: _ease,
          alignment: centered ? Alignment.center : AlignmentDirectional.centerStart,
          child: _Actions(media: media, expandPlay: compact),
        ),
        if (count > 0) ...[
          SizedBox(height: compact ? 22 : 30),
          _Dots(count: count, index: index, onTap: onDot),
        ],
      ],
    ),
  );
}

class _Details extends StatelessWidget {
  const _Details({
    super.key,
    required this.media,
    required this.centered,
    required this.compact,
  });
  final Media media;
  final bool centered;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final align = centered
        ? CrossAxisAlignment.center
        : CrossAxisAlignment.start;
    final textAlign = centered ? TextAlign.center : TextAlign.start;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: align,
      children: [
        _Title(media: media, centered: centered, compact: compact),
        const SizedBox(height: 14),
        _Meta(media: media),
        const SizedBox(height: 12),
        ValueListenableBuilder<bool>(
          valueListenable: AppSettings.hideSpoilers,
          builder: (context, hide, _) => Story(
            text: hide ? '' : media.overview,
            about: hide ? null : media,
            builder: (context, plot) => ownText(
              hide ? tr('Synopsis hidden (Spoiler guard)') : plot,
              maxLines: centered || tvLook ? 2 : 3,
              overflow: TextOverflow.ellipsis,
              textAlign: textAlign,
              style: TextStyle(
                // (on the frame's dark foot, whatever the app's mode)
                color: const Color(0xFFD2D2D8),
                fontSize: compact ? 13.5 : 15,
                height: tvLook ? 1.45 : 1.6,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The title's logo art, or its name where it has none.
class _Title extends StatelessWidget {
  const _Title({
    required this.media,
    required this.centered,
    required this.compact,
  });
  final Media media;
  final bool centered;
  final bool compact;

  @override
  Widget build(BuildContext context) => InLanguage(media: media, builder: _drawn);

  Widget _drawn(BuildContext context) {
    final text = ownText(
      media.shown,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      textAlign: centered ? TextAlign.center : TextAlign.start,
      style: TextStyle(
        color: Colors.white,
        fontSize: compact ? 36 : (tvLook ? 38 : 60),
        height: tvLook ? 1.08 : 1,
        fontWeight: tvLook ? FontWeight.w700 : FontWeight.w800,
        letterSpacing: tracking(compact ? -1.3 : (tvLook ? -1 : -2.4)),
      ),
    );
    return FutureBuilder<String?>(
      future: HomeFeed.instance.logo(media),
      builder: (context, snap) {
        final url = snap.data;
        // (its room is kept while the logo is looked for)
        if (url == null) return snap.connectionState == ConnectionState.done ? text : Visibility.maintain(visible: false, child: text);
        final maxWidth = compact ? 280.0 : (tvLook ? 300.0 : 460.0);
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: compact ? 104 : (tvLook ? 92 : 150),
            maxWidth: maxWidth,
          ),
          child: CachedNetworkImage(
            imageUrl: url,
            fit: BoxFit.contain,
            alignment: (centered ? Alignment.bottomCenter : AlignmentDirectional.bottomStart).resolve(Lang.direction),
            // (never drawn wider than its box: decoded at most that wide, by its width only so
            // it keeps its shape)
            memCacheWidth: NetImage.decodeWidthFor(context, maxWidth),
            fadeInDuration: const Duration(milliseconds: 300),
            placeholder: (_, _) => const SizedBox.shrink(),
            errorWidget: (_, _, _) => text,
          ),
        );
      },
    );
  }
}

class _Meta extends StatelessWidget {
  const _Meta({required this.media});
  final Media media;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: AppSettings.hideSpoilers,
    builder: (context, hide, _) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!hide) ...[
          const Icon(Icons.star_rounded, color: VyseColors.star, size: 15),
          const SizedBox(width: 3),
          ownText(
            media.rating.toStringAsFixed(1),
            style: const TextStyle(
              color: VyseColors.star,
              fontWeight: FontWeight.w700,
              fontSize: 13.5,
            ),
          ),
        ],
        if (media.year != null) ...[
          if (!hide) const SizedBox(width: 12),
          ownText(
            media.year!,
            style: const TextStyle(color: Color(0xFFD2D2D8), fontSize: 13.5),
        ),
      ],
      const SizedBox(width: 12),
      ownText(media.kind, style: const TextStyle(color: Color(0xFFD2D2D8), fontSize: 13.5)),
      ],
    ),
  );
}

// ───────────────────────── Buttons, dots, hints ─────────────────────────

class _Actions extends StatelessWidget {
  const _Actions({required this.media, required this.expandPlay});
  final Media media;
  final bool expandPlay;

  // phone and PC: M3's filled button for Play, tonal icon buttons for My List and Details
  // VyseTV's own look (Settings > Appearance > Style); Material 3's, or the TV look's, in _m3
  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) => tvLook
      ? _tv(context)
      : Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(child: _PlayButton(media: media, width: expandPlay ? 170 : 134)),
          const SizedBox(width: 8),
          ValueListenableBuilder<Set<String>>(
            valueListenable: MyList.saved,
            builder: (context, saved, _) {
              final on = saved.contains(media.key);
              return M3IconButton(
                icon: on ? Icons.check_rounded : Icons.add_rounded,
                tooltip: on ? tr('Remove from My List') : tr('Add to My List'),
                kind: M3IconKind.tonal,
                onTap: () => TrackerHub.myListToggle(media),
              );
            },
          ),
          const SizedBox(width: 8),
          M3IconButton(icon: Icons.info_outline_rounded, tooltip: tr('Details'), kind: M3IconKind.tonal, onTap: () => openDetails(context, media)),
        ]);

  Widget _vyse(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Flexible(child: _PlayButton(media: media, width: expandPlay ? 170 : 134)),
      const SizedBox(width: 8),
      Container(
        padding: const EdgeInsets.all(6),
        decoration: Look.box(
          color: Colors.white.withValues(alpha: .16),
          borderRadius: BorderRadius.circular(Look.control),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ValueListenableBuilder<Set<String>>(
              valueListenable: MyList.saved,
              builder: (context, saved, _) {
                final on = saved.contains(media.key);
                return SquareIconButton(
                  icon: on ? Icons.check_rounded : Icons.add_rounded,
                  label: on ? tr('Remove from My List') : tr('Add to My List'),
                  onTap: () => TrackerHub.myListToggle(media),
                );
              },
            ),
            const SizedBox(width: 2),
            SquareIconButton(
              icon: Icons.info_outline_rounded,
              label: tr('Details'),
              onTap: () => openDetails(context, media),
            ),
          ],
        ),
      ),
    ],
  );
}

extension on _Actions {
  /// TV M3: Play as a Button, then My List and Details as outlined icon buttons.
  Widget _tv(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        TvButton(
          label: tr('Play'),
          icon: Icons.play_arrow_rounded,
          minWidth: 96,
          onTap: () => openPlayer(context, media, episode: media.isTv ? const PlayerEpisode(season: 1, number: 1) : null),
        ),
        const SizedBox(width: 12),
        ValueListenableBuilder<Set<String>>(
          valueListenable: MyList.saved,
          builder: (context, saved, _) {
            final on = saved.contains(media.key);
            return TvIconButton(
              icon: on ? Icons.check_rounded : Icons.add_rounded,
              label: on ? tr('Remove from My List') : tr('Add to My List'),
              onTap: () => TrackerHub.myListToggle(media),
            );
          },
        ),
        const SizedBox(width: 12),
        TvIconButton(icon: Icons.info_outline_rounded, label: tr('Details'), onTap: () => openDetails(context, media)),
      ]);
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.media, required this.width});
  final Media media;
  final double width;

  // VyseTV's own look (Settings > Appearance > Style); Material 3's, or the TV look's, in _m3
  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) => SizedBox(
        width: width,
        child: M3Button(
          label: tr('Play'),
          icon: Icons.play_arrow_rounded,
          expand: true,
          onTap: () => openPlayer(context, media, episode: media.isTv ? const PlayerEpisode(season: 1, number: 1) : null),
        ),
      );

  Widget _vyse(BuildContext context) => Pressable(
    onTap: () => openPlayer(context, media, episode: media.isTv ? const PlayerEpisode(season: 1, number: 1) : null),
    builder: (context, hovered, pressed) => Squish(
      scale: pressed ? .96 : 1,
      duration: const Duration(milliseconds: 120),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: width,
        height: 48,
        decoration: BoxDecoration(
          color: hovered ? const Color(0xFFE2E2E6) : Colors.white,
          borderRadius: BorderRadius.circular(Look.control),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.play_arrow_rounded, color: Colors.black, size: 24),
            const SizedBox(width: 5),
            Text(
              tr('Play'),
              style: const TextStyle(
                color: Colors.black,
                fontWeight: FontWeight.w700,
                fontSize: 15,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Small square icon button that flips to white on hover.
class SquareIconButton extends StatelessWidget {
  const SquareIconButton({
    super.key,
    required this.icon,
    required this.label,
    this.onTap,
    this.size = 36,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final double size;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: label,
    onTap: onTap ?? () => comingSoon(context, label),
    builder: (context, hovered, pressed) => Squish(
      scale: pressed ? .9 : 1,
      duration: const Duration(milliseconds: 120),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: hovered ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(Look.inside(Look.control, 6)),
        ),
        child: Icon(
          icon,
          size: size * .52,
          color: hovered ? Colors.black : Colors.white,
        ),
      ),
    ),
  );
}

class _Dots extends StatelessWidget {
  const _Dots({required this.count, required this.index, required this.onTap});
  final int count;
  final int index;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      for (var i = 0; i < count; i++)
        Pressable(
          onTap: () => onTap(i),
          // Eight 4-pixel stops would be in the way of every trip down the page. With a D-pad
          // the slides are browsed in the spotlight (Up from the hero), as its hints say.
          focusable: false,
          builder: (context, hovered, _) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2.5, vertical: 6),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 420),
              curve: Curves.easeOutCubic,
              width: i == index ? 22 : 4,
              height: 4,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(2),
                color: i == index ? VyseColors.accent : Colors.white.withValues(alpha: hovered ? .8 : .4),
              ),
            ),
          ),
        ),
    ],
  );
}

class _KeyHints extends StatelessWidget {
  const _KeyHints();

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: 11,
      color: VyseColors.textFaint,
      fontWeight: FontWeight.w500,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _Key('←'),
        SizedBox(width: 3),
        _Key('→'),
        ownText('  ${tr('to browse')}', style: style),
        SizedBox(width: 16),
        _Key('↓'),
        ownText('  ${tr('to go back')}', style: style),
      ],
    );
  }
}

class _Key extends StatelessWidget {
  const _Key(this.glyph);
  final String glyph;

  @override
  Widget build(BuildContext context) => Container(
    width: 17,
    height: 17,
    alignment: Alignment.center,
    decoration: Look.box(
      borderRadius: BorderRadius.circular(5),
      color: Colors.white.withValues(alpha: .16),
    ),
    child: Text(
      glyph,
      style: TextStyle(
        fontSize: 9.5,
        color: VyseColors.textDim,
        height: 1,
      ),
    ),
  );
}
