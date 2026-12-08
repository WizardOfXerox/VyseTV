import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../core/baked_gradient.dart';
import '../core/layout.dart';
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
import 'common.dart';
import 'section_chrome.dart' show NetImage;
import 'm3.dart';
import 'tv.dart';

const _ease = Curves.easeInOutCubic;
const _morph = Duration(milliseconds: 720);

/// Home spotlight. Normal mode: poster + left-aligned info. Spotlight mode ([immersive]): the hero
/// fills the window, the poster folds away, info glides to centre and the title becomes the logo art.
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
    }
    _schedule();
  }

  bool _phoneArtWarmed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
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
    _schedule();
    // Warm exactly the image the next slide will show (same URL and decode size), so the
    // crossfade never has to decode a big image mid-animation.
    final phone = Layout.isPhone(context);
    final nextMedia = widget.items[(_index + 1) % n];
    void warm(String? url) {
      if (url == null || !mounted) return;
      precacheImage(ResizeImage(CachedNetworkImageProvider(url), width: screenDecodeWidth(context)), context);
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
    final posterW = tv
        ? 0.0
        : switch (ff) {
            FormFactor.phone => 0.0,
            FormFactor.tablet => 150.0,
            FormFactor.desktop => (size.width * .148).clamp(170.0, 250.0),
          };
    const posterGap = 32.0;
    final showPoster = !centered && posterW > 0;
    final available = size.width - (phone ? 32 : inset + 48);
    final blockW = math.min(
      available - (showPoster ? posterW + posterGap : 0),
      centered ? 660.0 : 560.0,
    );

    // (not a focus stop: it only hears focus arrive and leave inside it)
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: _onFocus,
      child: GestureDetector(
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v.abs() > 200) v < 0 ? next() : prev();
      },
      child: AnimatedContainer(
        duration: _morph,
        curve: _ease,
        height: widget.height,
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
                  final off = widget.scroll.hasClients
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
                          color: VyseColors.bg.withValues(alpha: fade),
                        ),
                    ],
                  );
                },
                // Always laid out at full-window height and clipped to the hero, so growing into
                // the spotlight only moves the clip edge instead of re-rendering the image.
                child: OverflowBox(
                  alignment: Alignment.topCenter,
                  minHeight: size.height,
                  maxHeight: size.height,
                  child: RepaintBoundary(
                    child: _Backdrop(media: m, phone: phone),
                  ),
                ),
              ),
            ),
            RepaintBoundary(child: _Scrims(centered: centered)),
            Positioned(
              left: phone ? 16 : inset,
              right: phone ? 16 : 48,
              bottom: phone ? 24 : math.max(40, widget.height * .07),
              child: AnimatedAlign(
                duration: _morph,
                curve: _ease,
                alignment: centered
                    ? Alignment.bottomCenter
                    : Alignment.bottomLeft,
                child: RepaintBoundary(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (posterW > 0)
                        _FoldingPoster(
                          media: m,
                          width: posterW,
                          gap: posterGap,
                          visible: showPoster,
                        ),
                      _InfoBlock(
                        media: m,
                        width: blockW,
                        centered: centered,
                        compact: phone,
                        index: _index,
                        count: tv ? 0 : widget.items.length,
                        onDot: go,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // a TV: TV M3's indicator, at the foot of the picture on the right
            if (tv && !widget.immersive)
              Positioned(
                right: 48,
                bottom: math.max(28, widget.height * .07),
                child: TvIndicatorRow(count: widget.items.length, index: _index, onTap: go),
              ),
            if (!phone)
              Positioned(
                right: 28,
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
    switchInCurve: Curves.easeOut,
    switchOutCurve: Curves.easeIn,
    // New slide fades in while settling from a slight zoom. (A full-screen blur here looked
    // nice but cost a whole extra render pass per frame, which stutters on high-refresh screens.)
    transitionBuilder: (child, a) => FadeTransition(
      opacity: a,
      child: _still
          ? child
          : ScaleTransition(
              scale: Tween(begin: 1.04, end: 1.0).animate(a),
              child: child,
            ),
    ),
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

/// Barely-there slow push-in so the frame never feels frozen (not on a TV: see [_still]).
class _Drift extends StatelessWidget {
  const _Drift({super.key, required this.url, this.alignment = const Alignment(.5, -.4)});
  final String? url;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    if (url == null) return ColoredBox(color: VyseColors.surface);
    final image = RepaintBoundary(
      child: CachedNetworkImage(
        imageUrl: url!,
        fit: BoxFit.cover,
        alignment: alignment,
        memCacheWidth: screenDecodeWidth(context),
        filterQuality: FilterQuality.low,
        fadeInDuration: const Duration(milliseconds: 400),
        placeholder: (_, _) => ColoredBox(color: VyseColors.bg),
        errorWidget: (_, _, _) => ColoredBox(color: VyseColors.surface),
      ),
    );
    if (_still) return image;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 1.0, end: 1.05),
      duration: const Duration(seconds: 20),
      builder: (_, s, child) => Transform.scale(
        scale: s,
        alignment: const Alignment(.4, -.3),
        child: child,
      ),
      // The image is painted once into its own layer; the push-in just transforms that layer.
      child: image,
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
      final bg = VyseColors.bg;
      return Stack(
        fit: StackFit.expand,
        children: [
          // (each one is laid only as far as it reaches, not over the whole picture: Scrim)
          // left fade behind poster + text (normal mode only)
          if (t < 1) Scrim.left(alphas: [.88 * (1 - t), .55 * (1 - t), 0], stops: const [0, .38, .68]),
          // bottom melt into the page
          Scrim.bottom(alphas: [1, .78 - .18 * t, 0], stops: [0, .22 + .06 * t, .6]),
          // top shade so window controls and the rail logo stay readable
          const Scrim.top(alphas: [.45, 0], stops: [0, .22]),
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

class _FoldingPoster extends StatelessWidget {
  const _FoldingPoster({
    required this.media,
    required this.width,
    required this.gap,
    required this.visible,
  });
  final Media media;
  final double width;
  final double gap;
  final bool visible;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: _morph,
    curve: _ease,
    width: visible ? width + gap : 0,
    height: width * 1.5,
    child: ClipRect(
      child: OverflowBox(
        alignment: Alignment.centerLeft,
        minWidth: width + gap,
        maxWidth: width + gap,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: Duration(milliseconds: visible ? 600 : 300),
          child: Padding(
            padding: EdgeInsets.only(right: gap),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 600),
              child: Container(
                key: ValueKey(media.id),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: .55),
                      blurRadius: 30,
                      offset: const Offset(0, 14),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: media.poster('w500') == null
                    ? ColoredBox(color: VyseColors.surface)
                    : CachedNetworkImage(
                        imageUrl: media.poster('w500')!,
                        fit: BoxFit.cover,
                        // (decoded as wide as it is drawn, not as the file: an addon's poster
                        // can be 2000 pixels wide)
                        memCacheWidth: NetImage.decodeWidthFor(context, width),
                      ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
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
          alignment: centered ? Alignment.center : Alignment.centerLeft,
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
          builder: (context, hide, _) => Text(
            hide ? 'Synopsis hidden (Spoiler guard)' : media.overview,
            maxLines: centered || tvLook ? 2 : 3,
            overflow: TextOverflow.ellipsis,
            textAlign: textAlign,
            style: TextStyle(
              color: tvLook ? Theme.of(context).colorScheme.onSurfaceVariant : VyseColors.textDim,
              fontSize: compact ? 13 : 14,
              height: tvLook ? 1.45 : 1.6,
              shadows: const [Shadow(color: Colors.black54, blurRadius: 12)],
            ),
          ),
        ),
      ],
    );
  }
}

/// Text title in normal mode; the title's logo art when centred (falls back to text).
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
  Widget build(BuildContext context) {
    final text = Text(
      media.title,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      textAlign: centered ? TextAlign.center : TextAlign.start,
      style: TextStyle(
        fontSize: compact ? 32 : (tvLook ? 36 : (centered ? 46 : 48)),
        height: tvLook ? 1.12 : 1.04,
        fontWeight: tvLook ? FontWeight.w700 : FontWeight.w800,
        letterSpacing: compact ? -.9 : (tvLook ? -.5 : -1.4),
        shadows: const [Shadow(color: Colors.black45, blurRadius: 24)],
      ),
    );
    if (!centered) return text;

    return FutureBuilder<String?>(
      future: HomeFeed.instance.logo(media),
      builder: (context, snap) {
        final url = snap.data;
        if (url == null) return text;
        final maxWidth = compact ? 280.0 : 460.0;
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: compact ? 96 : 150,
            maxWidth: maxWidth,
          ),
          child: CachedNetworkImage(
            imageUrl: url,
            fit: BoxFit.contain,
            // (never drawn wider than its box: decoded at most that wide, by its width only so
            // it keeps its shape)
            memCacheWidth: NetImage.decodeWidthFor(context, maxWidth),
            fadeInDuration: const Duration(milliseconds: 300),
            placeholder: (_, _) => text,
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
          Text(
            media.rating.toStringAsFixed(1),
            style: const TextStyle(
              color: VyseColors.star,
              fontWeight: FontWeight.w600,
              fontSize: 13,
            ),
          ),
        ],
        if (media.year != null) ...[
          if (!hide) const SizedBox(width: 12),
          Text(
            media.year!,
            style: TextStyle(color: VyseColors.textDim, fontSize: 13),
        ),
      ],
      const SizedBox(width: 12),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: VyseColors.ink.withValues(alpha: .3)),
        ),
        child: Text(
          media.kind,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            color: VyseColors.textDim,
          ),
        ),
      ),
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
          _PlayButton(media: media, width: expandPlay ? 170 : 134),
          const SizedBox(width: 8),
          ValueListenableBuilder<Set<String>>(
            valueListenable: MyList.saved,
            builder: (context, saved, _) {
              final on = saved.contains(media.key);
              return M3IconButton(
                icon: on ? Icons.check_rounded : Icons.add_rounded,
                tooltip: on ? 'Remove from My List' : 'Add to My List',
                kind: M3IconKind.tonal,
                onTap: () => TrackerHub.myListToggle(media),
              );
            },
          ),
          const SizedBox(width: 8),
          M3IconButton(icon: Icons.info_outline_rounded, tooltip: 'Details', kind: M3IconKind.tonal, onTap: () => openDetails(context, media)),
        ]);

  Widget _vyse(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      _PlayButton(media: media, width: expandPlay ? 170 : 134),
      const SizedBox(width: 8),
      Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: VyseColors.ink.withValues(alpha: .08),
          borderRadius: BorderRadius.circular(21),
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
                  label: on ? 'Remove from My List' : 'Add to My List',
                  onTap: () => TrackerHub.myListToggle(media),
                );
              },
            ),
            const SizedBox(width: 2),
            SquareIconButton(
              icon: Icons.info_outline_rounded,
              label: 'Details',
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
          label: 'Play',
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
              label: on ? 'Remove from My List' : 'Add to My List',
              onTap: () => TrackerHub.myListToggle(media),
            );
          },
        ),
        const SizedBox(width: 12),
        TvIconButton(icon: Icons.info_outline_rounded, label: 'Details', onTap: () => openDetails(context, media)),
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
          label: 'Play',
          icon: Icons.play_arrow_rounded,
          expand: true,
          onTap: () => openPlayer(context, media, episode: media.isTv ? const PlayerEpisode(season: 1, number: 1) : null),
        ),
      );

  Widget _vyse(BuildContext context) => Pressable(
    onTap: () => openPlayer(context, media, episode: media.isTv ? const PlayerEpisode(season: 1, number: 1) : null),
    builder: (context, hovered, pressed) => AnimatedScale(
      scale: pressed ? .96 : 1,
      duration: const Duration(milliseconds: 120),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: width,
        height: 42,
        decoration: BoxDecoration(
          color: VyseColors.pill(hovered),
          borderRadius: BorderRadius.circular(21),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: .35),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.play_arrow_rounded, color: VyseColors.onPill, size: 20),
            SizedBox(width: 6),
            Text(
              'Play',
              style: TextStyle(
                color: VyseColors.onPill,
                fontWeight: FontWeight.w600,
                fontSize: 13.5,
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
    this.size = 34,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final double size;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: label,
    onTap: onTap ?? () => comingSoon(context, label),
    builder: (context, hovered, pressed) => AnimatedScale(
      scale: pressed ? .9 : 1,
      duration: const Duration(milliseconds: 120),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: hovered ? Colors.white : Colors.transparent,
          shape: BoxShape.circle,
        ),
        child: Icon(
          icon,
          size: size * .52,
          color: hovered ? Colors.black : VyseColors.text,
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
              width: i == index ? 20 : 4,
              height: 4,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(2),
                color: VyseColors.ink.withValues(
                  alpha: i == index ? 1 : (hovered ? .7 : .32),
                ),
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
        Text('  to browse', style: style),
        SizedBox(width: 16),
        _Key('↓'),
        Text('  to go back', style: style),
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
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(4),
      border: Border.all(color: VyseColors.strokeHi),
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
