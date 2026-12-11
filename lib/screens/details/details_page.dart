import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../anime/anime_page.dart';
import '../party/watch_start.dart';
import '../player/player_episodes.dart' show AnimeEpisodeStore, EpisodeInfo, EpisodeStore;
import '../home/up_next.dart';
import '../player/player_page.dart';

import '../../core/format.dart';
import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../core/lean.dart';
import '../../core/tv_theme.dart';
import '../../data/anime/anilist.dart';
import '../../data/playback/watch_progress.dart';
import '../../data/app_settings.dart';
import '../../data/catalog/discover.dart';
import '../../data/catalog/franchise.dart';
import '../../data/catalog/meta_addons.dart';
import '../../data/catalog/random_episode.dart';
import '../../data/catalog/tmdb.dart';
import '../../dpad/dpad_traversal.dart';
import '../../dpad/focus_chrome.dart' show FocusRingTarget;
import '../../widgets/common.dart';
import 'episode_explorer.dart';
import '../../widgets/hero_carousel.dart' show backdropSize, screenDecodeWidth;
import '../../widgets/media_rows.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart' show NetImage;
import '../../widgets/watched_marks.dart';
import '../../widgets/m3.dart';
import '../../widgets/tv.dart';
import '../../data/trackers/tracker_hub.dart';

part 'anime_details_page.dart';

/// Title details: dimmed backdrop, info up top (a big centred poster on phones), then tabs for
/// seasons, cast, trailers, more like this and details. Renders instantly from the [Media] we already have.
class DetailsPage extends StatefulWidget {
  const DetailsPage({super.key, required this.media, this.heroTag});
  final Media media;
  final String? heroTag;

  @override
  State<DetailsPage> createState() => _DetailsPageState();
}

class _DetailsPageState extends State<DetailsPage> {
  final _scroll = ScrollController();
  late Future<MediaDetails> _details = _load();

  /// A film's whole series (Settings > Appearance > Complete franchise), once it is worked out:
  /// its Franchise tab. Null: none, or not yet.
  Franchise? _franchise;

  Future<MediaDetails> _load() {
    final f = HomeFeed.instance.details(widget.media);
    f.then((d) {
      if (!AppSettings.franchise.value) return;
      Franchises.of(d).then((x) {
        if (mounted && x != null) setState(() => _franchise = x);
      }, onError: (Object _) {});
    }, onError: (Object _) {});
    return f;
  }

  /// Which section tab is open below the header (null = the first one).
  String? _section;

  /// Height of header + tabs + open section, measured after layout. On wide screens the gap above
  /// is sized so that block sits on the bottom edge of the first screen.
  double? _blockH;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _back() => Navigator.of(context).maybePop();

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    if (e.logicalKey == LogicalKeyboardKey.escape || e.logicalKey == LogicalKeyboardKey.backspace) {
      _back();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final inset = Layout.inset(context);
    final right = phone ? 16.0 : 40.0;

    return Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: Listener(
        // Mouse "back" side button.
        onPointerDown: (e) {
          if (e.buttons & kBackMouseButton != 0) _back();
        },
        child: ColoredBox(
          color: VyseColors.bg,
          child: FutureBuilder<MediaDetails>(
            future: _details,
            builder: (context, snap) {
              final d = snap.data;
              final current = d?.media ?? widget.media;
              return Stack(
                children: [
                  Positioned.fill(
                    child: _Backdrop(media: current, scroll: _scroll),
                  ),
                  PageScrollbar(
                    controller: _scroll,
                    child: LayoutBuilder(
                      builder: (context, _) {
                        final top = Layout.topChrome(context) + (phone ? 10 : 22);
                        final bottom = phone ? 100 + MediaQuery.paddingOf(context).bottom : 32.0;
                        final block = Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: EdgeInsets.only(left: inset, right: right),
                              child: _Header(media: current, details: d, heroTag: widget.heroTag),
                            ),
                            SizedBox(height: phone ? 28 : 34),
                            if (snap.hasError)
                              _LoadError(onRetry: () => setState(() => _details = _load()))
                            else if (d == null)
                              const _CastSkeleton()
                            else
                              ..._sections(context, d),
                          ],
                        );
                        // Room left on the first screen once the back link and the block are placed.
                        final free = MediaQuery.sizeOf(context).height - top - bottom - 48 - (_blockH ?? 0);
                        return ListView(
                          controller: _scroll,
                          padding: EdgeInsets.only(top: top, bottom: bottom),
                          children: [
                            Padding(
                              padding: EdgeInsets.only(left: inset - 8),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: _BackButton(onTap: _back),
                              ),
                            ),
                            if (phone) ...[
                              const SizedBox(height: 8),
                              block,
                            ] else ...[
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 380),
                                curve: Curves.easeOutCubic,
                                height: _blockH == null ? MediaQuery.sizeOf(context).height * .2 : free.clamp(24.0, double.infinity),
                              ),
                              _MeasureSize(
                                onChange: (size) {
                                  if (mounted && size.height != _blockH) setState(() => _blockH = size.height);
                                },
                                child: block,
                              ),
                            ],
                          ],
                        );
                      },
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  List<Widget> _sections(BuildContext context, MediaDetails d) {
    final ff = Layout.of(context);
    // (the TV look: TV Material 3's cards, with their titles under them, 20 dp apart)
    final tv = tvLook;
    final gap = tv ? tvRowGap : 14.0;
    final posterW = tv ? 124.0 : switch (ff) {
      FormFactor.phone => 108.0,
      FormFactor.tablet => 128.0,
      FormFactor.desktop => (MediaQuery.sizeOf(context).width * .1).clamp(136.0, 180.0),
    };
    final videoW = tv ? 260.0 : (ff == FormFactor.phone ? 240.0 : 300.0);

    final inset = Layout.inset(context);
    final right = ff == FormFactor.phone ? 16.0 : 40.0;
    String count(int n, String one) => '$n ${n == 1 ? one : '${one}s'}';
    // (Settings > Appearance > Complete franchise; a collection's own page lists its films already)
    final franchise = AppSettings.franchise.value && d.parts.isEmpty && !d.media.isTv ? _franchise : null;

    final tabs = <(String, Widget)>[
      // a collection (TMDB Collections and the like): its films, each opening a page of its own
      if (d.parts.isNotEmpty)
        (
          'Films',
          Shelf<Media>(
            title: count(d.parts.length, 'film'),
            load: () async => d.parts,
            maxItems: 60,
            itemWidth: posterW,
            itemHeight: posterW * 1.5 + (tvLook ? TvCard.textHeight(context) : (PosterNames.on ? CardName.height : 0)),
            spacing: 14,
            itemBuilder: (_, m, _) => PosterCard(media: m, heroTag: 'part/${d.media.key}/${m.key}', named: PosterNames.on),
          ),
        ),
      if (d.seasons.any((s) => s.episodes > 0))
        (
          'Episodes',
          Padding(
            padding: EdgeInsets.fromLTRB(inset, 6, right, 34),
            child: EpisodeExplorer(show: d.media, seasons: [for (final s in d.seasons) if (s.episodes > 0) s]),
          ),
        ),
      if (d.cast.isNotEmpty && !d.media.isAddon)
        (
          'Cast',
          Shelf<CastMember>(
            title: 'Starring',
            load: () async => d.cast,
            maxItems: 16,
            itemWidth: tv ? 124 : 116,
            itemHeight: tv ? 124 * 1.5 + TvCard.textHeight(context, subtitle: true) : 212,
            spacing: gap,
            itemBuilder: (_, c, _) => _CastTile(member: c, heroTag: 'cast/${d.media.key}/${c.id}'),
          ),
        ),
      if (d.videos.isNotEmpty)
        (
          'Trailers',
          Shelf<Video>(
            title: count(d.videos.length, 'video'),
            load: () async => d.videos,
            itemWidth: videoW,
            itemHeight: videoW * 9 / 16 + (tv ? TvCard.textHeight(context, subtitle: true) : 0),
            spacing: gap,
            itemBuilder: (_, v, _) => _VideoCard(video: v),
          ),
        ),
      // every film of its series, numbered in release order, this one marked (beside More like
      // this, which stays as it was)
      if (franchise != null)
        (
          'Franchise',
          Shelf<Media>(
            title: '${franchise.name.isEmpty ? 'The whole series' : franchise.name} · ${count(franchise.films.length, 'film')}, in release order',
            load: () async => franchise.films,
            maxItems: 60,
            itemWidth: posterW,
            itemHeight: posterW * 1.5 + (tv ? TvCard.textHeight(context, subtitle: true) : CardName.height),
            spacing: gap,
            itemBuilder: (_, m, i) => _FranchiseCard(
              media: m,
              number: i + 1,
              viewing: m.key == d.media.key,
              crossover: franchise.crossovers.contains(m.key),
              heroTag: 'franchise/${d.media.key}/${m.key}',
            ),
          ),
        ),
      if (d.recommendations.isNotEmpty)
        (
          'More like this',
          Shelf<Media>(
            title: 'Picked from what fans of this also watch',
            load: () async => d.recommendations,
            itemWidth: posterW,
            itemHeight: posterW * 1.5 + (tv ? TvCard.textHeight(context) : (PosterNames.on ? CardName.height : 0)),
            spacing: gap,
            itemBuilder: (_, m, _) => PosterCard(media: m, heroTag: 'more/${d.media.key}/${m.key}', named: PosterNames.on),
          ),
        ),
      (
        'Details',
        Padding(
          padding: EdgeInsets.fromLTRB(inset, 4, right, 30),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: _FactsPanel(media: d.media, details: d),
          ),
        ),
      ),
    ];
    final sel = tabs.indexWhere((t) => t.$1 == _section).clamp(0, tabs.length - 1);

    return [
      Padding(
        padding: EdgeInsets.fromLTRB(inset, 0, right, 0),
        child: Container(
          decoration: tv ? null : BoxDecoration(border: Border(bottom: BorderSide(color: VyseColors.ink.withValues(alpha: .08)))),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            // the tabs: one row to a D-pad, entered on the tab that is showing
            // (each tab keyed by its name: one that comes in later, as Franchise does, takes no
            // other's place, nor its focus)
            child: DpadRail(child: Row(children: [
              for (final (i, t) in tabs.indexed)
                _SectionTab(key: ValueKey(t.$1), label: t.$1, selected: i == sel, onTap: () => setState(() => _section = t.$1)),
            ])),
          ),
        ),
      ),
      SizedBox(height: tv ? 12 : 22),
      // (lean: the section just changes, with no cross-fade of two of them)
      if (Lean.on)
        KeyedSubtree(key: ValueKey(tabs[sel].$1), child: tabs[sel].$2)
      else
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 260),
          switchInCurve: Curves.easeOutCubic,
          layoutBuilder: (current, previous) => Stack(alignment: Alignment.topLeft, children: [...previous, ?current]),
          child: KeyedSubtree(key: ValueKey(tabs[sel].$1), child: tabs[sel].$2),
        ),
    ];
  }
}

/// Underlined text tab for the sections under the header.
class _SectionTab extends StatelessWidget {
  const _SectionTab({super.key, required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  // the TV look: TV Material 3's pill tabs, picked as focus reaches them (the sections are
  // already loaded, so passing over one costs little); phone and PC: M3's primary tabs
  // VyseTV's own look (Settings > Appearance > Style); Material 3's, or the TV look's, in _m3
  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) => tvLook
      ? Padding(padding: const EdgeInsets.only(right: 8), child: tvTab(context, label: label, selected: selected, onSelect: onTap))
      : M3Tab(label: label, selected: selected, onTap: onTap);

  Widget _vyse(BuildContext context) => Pressable(
    onTap: onTap,
    railEntry: selected, // where a D-pad comes into the row of tabs
    // the ring round the word, evenly: not round the gap to the next tab or the line under it
    focusInset: const EdgeInsets.fromLTRB(-10, -6, 18, 8),
    builder: (context, hovered, _) => Padding(
      padding: const EdgeInsets.only(right: 28),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 15,
              fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
              color: selected || hovered ? VyseColors.text : VyseColors.textDim,
            ),
          ),
        ),
        AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          height: 2,
          width: selected ? 28 : 0,
          decoration: BoxDecoration(color: VyseColors.accent, borderRadius: BorderRadius.circular(1)),
        ),
      ]),
    ),
  );
}

/// Reports its child's size after each layout that changes it.
class _MeasureSize extends SingleChildRenderObjectWidget {
  const _MeasureSize({required this.onChange, required super.child});
  final ValueChanged<Size> onChange;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMeasureSize(onChange);

  @override
  void updateRenderObject(BuildContext context, _RenderMeasureSize renderObject) => renderObject.onChange = onChange;
}

class _RenderMeasureSize extends RenderProxyBox {
  _RenderMeasureSize(this.onChange);
  ValueChanged<Size> onChange;
  Size? _last;

  @override
  void performLayout() {
    super.performLayout();
    if (size == _last) return;
    _last = size;
    final s = size;
    WidgetsBinding.instance.addPostFrameCallback((_) => onChange(s));
  }
}

// ───────────────────────── Backdrop ─────────────────────────

class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.media, required this.scroll});
  final Media media;
  final ScrollController scroll;

  @override
  Widget build(BuildContext context) {
    final bg = VyseColors.bg;
    final size = Layout.isPhone(context) ? 'w780' : backdropSize;
    final url = media.backdrop(size) ?? (media.isAddon ? media.poster(size) : null);
    final posterFallback = media.isAddon && url != media.poster(size) ? media.poster(size) : null;
    final placeholderUrl = media.backdrop() ?? (media.isAddon ? media.poster() : null);
    return Stack(
      fit: StackFit.expand,
      children: [
        // The even dim over the picture is painted with it (its colour filter), not as one more
        // see-through layer over the whole screen: the same pixels, one layer less to blend.
        // (ScrollVeil: lean, the same goes for the darkening as the page scrolls.)
        if (url != null)
          ScrollVeil(
            scroll: scroll,
            base: .58,
            builder: (context, dim) => TweenAnimationBuilder<double>(
            // (lean: no zoom of the whole screen; at 1 the picture is drawn with no layer of its own)
            tween: Tween(begin: Lean.on ? 1.0 : 1.06, end: 1.0),
            duration: Lean.on ? Duration.zero : const Duration(milliseconds: 1600),
            curve: Curves.easeOutCubic,
            builder: (_, s, child) => Transform.scale(scale: s, child: child),
            child: CachedNetworkImage(
              imageUrl: url,
              httpHeaders: NetImage.effectiveHeaders(url),
              fit: BoxFit.cover,
              alignment: const Alignment(.4, -.3),
              memCacheWidth: screenDecodeWidth(context),
              filterQuality: FilterQuality.low,
              fadeInDuration: Lean.on ? Duration.zero : const Duration(milliseconds: 500),
              color: dim,
              colorBlendMode: BlendMode.srcOver,
              // The home hero already cached the w1280 copy: show it while the big one loads
              // (decoded as wide as the screen, as the hero has it).
              placeholder: (_, _) => placeholderUrl == null
                  ? ColoredBox(color: bg)
                  : Image(
                      image: NetImage.decodedCopy(placeholderUrl) ??
                          ResizeImage(CachedNetworkImageProvider(placeholderUrl, headers: NetImage.effectiveHeaders(placeholderUrl)), width: screenDecodeWidth(context)),
                      fit: BoxFit.cover,
                      color: dim,
                      colorBlendMode: BlendMode.srcOver,
                    ),
              errorWidget: (_, _, _) => posterFallback == null
                  ? ColoredBox(color: bg)
                  : CachedNetworkImage(
                      imageUrl: posterFallback,
                      httpHeaders: NetImage.effectiveHeaders(posterFallback),
                      fit: BoxFit.cover,
                      alignment: const Alignment(.4, -.3),
                      memCacheWidth: screenDecodeWidth(context),
                      filterQuality: FilterQuality.low,
                      color: dim,
                      colorBlendMode: BlendMode.srcOver,
                      errorWidget: (_, _, _) => ColoredBox(color: bg),
                    ),
            ),
          ),
          ),
        // Over the dimmed picture: a heavier left side behind the text and a melt into the page at
        // the bottom, each laid only as far as it reaches (Scrim).
        Scrim.left(alphas: [.75, .2, 0], stops: [0, .45, .8]),
        Scrim.bottom(alphas: [1, .6, 0], stops: [0, .3, .65]),
        // Darken further as the page scrolls so rows stay legible. (Lean: the picture's own
        // veil deepens instead, see ScrollVeil.)
        if (!Lean.on)
          IgnorePointer(
          child: ListenableBuilder(
            listenable: scroll,
            builder: (context, _) {
              final t = scroll.hasClients ? (scroll.offset / 500).clamp(0.0, 1.0) : 0.0;
              return ColoredBox(color: bg.withValues(alpha: .55 * t));
            },
          ),
        ),
      ],
    );
  }
}

// ───────────────────────── Header ─────────────────────────

class _Header extends StatelessWidget {
  const _Header({required this.media, required this.details, required this.heroTag});
  final Media media;
  final MediaDetails? details;
  final String? heroTag;

  @override
  Widget build(BuildContext context) {
    final ff = Layout.of(context);
    final info = _InfoColumn(media: media, details: details);

    switch (ff) {
      case FormFactor.desktop:
      case FormFactor.tablet:
        // The backdrop is the art here: leave it room and keep the text in one calm column.
        return Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 680), child: info),
        );
      case FormFactor.phone:
        final w = MediaQuery.sizeOf(context).width;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: _Poster(media: media, heroTag: heroTag, width: (w * .56).clamp(170.0, 250.0)),
            ),
            const SizedBox(height: 22),
            _TitleBlock(media: media, details: details, compact: true, centered: true),
            const SizedBox(height: 16),
            _Body(media: media, details: details, compact: true, centered: true),
          ],
        );
    }
  }
}

class _Poster extends StatelessWidget {
  const _Poster({required this.media, required this.heroTag, required this.width});
  final Media media;
  final String? heroTag;
  final double width;

  @override
  Widget build(BuildContext context) {
    final small = media.poster();
    final poster = Container(
      width: width,
      height: width * 1.5,
      decoration: BoxDecoration(
        color: VyseColors.surface,
        borderRadius: BorderRadius.circular(10),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .55), blurRadius: 34, offset: const Offset(0, 16))],
      ),
      clipBehavior: Clip.antiAlias,
      child: media.poster('w500') == null
          ? Icon(Icons.movie_outlined, color: VyseColors.textFaint)
          : CachedNetworkImage(
              imageUrl: media.poster('w500')!,
              httpHeaders: NetImage.effectiveHeaders(media.poster('w500')!),
              fit: BoxFit.cover,
              memCacheWidth: decodeWidth(context, width),
              fadeInDuration: Duration.zero,
              // The card's w342 copy is already cached: no blank frame during the flight.
              placeholder: (_, _) => small == null ? const SizedBox() : Image(image: NetImage.copyFor(context, small, width), fit: BoxFit.cover),
              errorWidget: (_, _, _) => Icon(Icons.movie_outlined, color: VyseColors.textFaint),
            ),
    );
    if (heroTag == null) return FadeSlideIn(offset: 14, child: poster);
    return Hero(tag: heroTag!, child: poster);
  }
}

class _InfoColumn extends StatelessWidget {
  const _InfoColumn({required this.media, required this.details});
  final Media media;
  final MediaDetails? details;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _TitleBlock(media: media, details: details),
      const SizedBox(height: 18),
      _Body(media: media, details: details),
    ],
  );
}

class _TitleBlock extends StatelessWidget {
  const _TitleBlock({required this.media, required this.details, this.compact = false, this.centered = false});
  final Media media;
  final MediaDetails? details;
  final bool compact;
  final bool centered;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      FadeSlideIn(
        delay: const Duration(milliseconds: 60),
        offset: 12,
        child: Text(
          media.title,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          textAlign: centered ? TextAlign.center : TextAlign.start,
          // (the TV look: TV M3's display type, and no blurred shadow to draw)
          style: tvLook
              ? const TextStyle(fontSize: 36, height: 1.1, fontWeight: FontWeight.w700, letterSpacing: -.5)
              : TextStyle(
                  fontSize: compact ? 26 : 34,
                  height: 1.08,
                  fontWeight: FontWeight.w800,
                  letterSpacing: compact ? -.6 : -1,
                  shadows: const [Shadow(color: Colors.black45, blurRadius: 20)],
                ),
        ),
      ),
      const SizedBox(height: 10),
      FadeSlideIn(
        delay: const Duration(milliseconds: 110),
        offset: 10,
        child: _MetaLine(media: media, details: details, centered: centered),
      ),
      const SizedBox(height: 12),
      // Genres arrive with the details call; let them ease in rather than pop.
      AnimatedSize(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
        alignment: centered ? Alignment.topCenter : Alignment.topLeft,
        child: details == null || details!.genres.isEmpty
            ? const SizedBox(width: double.infinity)
            : FadeSlideIn(
                offset: 6,
                child: Wrap(
                  alignment: centered ? WrapAlignment.center : WrapAlignment.start,
                  spacing: tvLook ? 8 : 6,
                  runSpacing: tvLook ? 8 : 6,
                  children: [for (final g in details!.genres) _GenreChip(label: g, media: media)],
                ),
              ),
      ),
    ],
  );
}

class _MetaLine extends StatelessWidget {
  const _MetaLine({required this.media, required this.details, this.centered = false});
  final Media media;
  final MediaDetails? details;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final dim = TextStyle(color: VyseColors.textDim, fontSize: tvLook ? 14 : 13);
    final d = details;
    final films = d?.parts.length ?? 0;
    final parts = <Widget>[
      if (media.year != null) Text(media.year!, style: dim),
      Text(films > 0 ? 'Collection' : media.kind, style: dim),
      if (films > 0) Text('$films film${films == 1 ? '' : 's'}', style: dim),
      if (d?.runtime != null) Text(fmtRuntime(d!.runtime!, perEpisode: media.isTv), style: dim),
      if (d?.seasonCount != null) Text('${d!.seasonCount} season${d.seasonCount == 1 ? '' : 's'}', style: dim),
    ];
    return Wrap(
      alignment: centered ? WrapAlignment.center : WrapAlignment.start,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 6,
      children: [
        for (var i = 0; i < parts.length; i++) ...[
          if (i > 0) Text('·', style: TextStyle(color: VyseColors.textFaint, fontSize: 13)),
          parts[i],
        ],
        const SizedBox(width: 2),
        // (an addon title with no rating, a collection say: no "0.0")
        if (!media.isAddon || media.rating > 0)
        ValueListenableBuilder<bool>(
          valueListenable: AppSettings.hideSpoilers,
          builder: (context, hide, _) => hide
              ? const SizedBox.shrink()
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.star_rounded, color: VyseColors.star, size: 15),
                    const SizedBox(width: 3),
                    Text(
                      media.rating.toStringAsFixed(1),
                      style: const TextStyle(color: VyseColors.star, fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                    if (d != null && d.voteCount > 0) ...[
                      const SizedBox(width: 4),
                      Text('(${fmtCompact(d.voteCount)})', style: TextStyle(color: VyseColors.textFaint, fontSize: 12)),
                    ],
                  ],
                ),
        ),
        if (d?.certification != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: VyseColors.ink.withValues(alpha: .3)),
            ),
            child: Text(
              d!.certification!,
              style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: VyseColors.textDim),
            ),
          ),
      ],
    );
  }
}

class _GenreChip extends StatelessWidget {
  const _GenreChip({required this.label, required this.media});
  final String label;
  final Media media;

  bool get isTv => media.isTv;

  /// A title from a metadata addon: the first of your catalogs of its kind that lists this genre
  /// (null: none does, and the chip is only a label).
  CatalogRef? get _catalog {
    final kind = media.addonType;
    final all = [
      for (final r in MetaAddons.catalogs)
        if (r.catalog.browsable && r.catalog.genres.any((g) => g.toLowerCase() == label.toLowerCase())) r,
    ];
    return all.where((r) => r.catalog.type == kind).firstOrNull ?? all.firstOrNull;
  }

  void _open(BuildContext context) {
    final g = DiscoverGenre.byName(label);
    if (g == null) return comingSoon(context, label);
    openDiscover(
      context,
      title: g.name,
      subtitle: isTv ? 'Series' : 'Movies',
      query: DiscoverQuery(genres: {g.name}, type: isTv ? MediaType.tv : MediaType.movie),
    );
  }

  // VyseTV's own look (Settings > Appearance > Style); Material 3's, or the TV look's, in _m3
  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) {
    if (media.isAddon) {
      final r = _catalog;
      if (r == null) {
        // (a genre with no catalog of its own to open: a label, not a control)
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: VyseColors.ink.withValues(alpha: .16))),
          child: Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: VyseColors.textDim)),
        );
      }
      final genre = r.catalog.genres.firstWhere((g) => g.toLowerCase() == label.toLowerCase());
      void open() => openCatalog(context, r, genre: genre);
      return tvLook ? TvChip(label: label, onTap: open) : M3Chip(label: label, onTap: open);
    }
    return tvLook ? TvChip(label: label, onTap: () => _open(context)) : M3Chip(label: label, onTap: () => _open(context));
  }

  Widget _vyse(BuildContext context) {
    if (media.isAddon) {
      final r = _catalog;
      final chip = AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), color: VyseColors.ink.withValues(alpha: .08)),
        child: Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: VyseColors.textDim)),
      );
      if (r == null) return chip;
      final genre = r.catalog.genres.firstWhere((g) => g.toLowerCase() == label.toLowerCase());
      return Pressable(
        onTap: () => openCatalog(context, r, genre: genre),
        builder: (context, hovered, _) => AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), color: VyseColors.ink.withValues(alpha: hovered ? .16 : .08)),
          child: Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: hovered ? VyseColors.text : VyseColors.textDim)),
        ),
      );
    }
    return _tmdbChip(context);
  }

  Widget _tmdbChip(BuildContext context) => Pressable(
    onTap: () => _open(context),
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        color: VyseColors.ink.withValues(alpha: hovered ? .16 : .08),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: hovered ? VyseColors.text : VyseColors.textDim),
      ),
    ),
  );
}

class _Body extends StatelessWidget {
  const _Body({required this.media, required this.details, this.compact = false, this.centered = false});
  final Media media;
  final MediaDetails? details;
  final bool compact;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final tagline = details?.tagline;
    final align = centered ? TextAlign.center : TextAlign.start;
    return Column(
      crossAxisAlignment: centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        if (tagline != null) ...[
          FadeSlideIn(
            offset: 8,
            child: Text(
              '"$tagline"',
              textAlign: align,
              style: TextStyle(color: VyseColors.textDim, fontSize: 13.5, fontStyle: FontStyle.italic),
            ),
          ),
          const SizedBox(height: 10),
        ],
        FadeSlideIn(
          delay: const Duration(milliseconds: 170),
          offset: 10,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ValueListenableBuilder<bool>(
              valueListenable: AppSettings.hideSpoilers,
              builder: (context, hide, _) => Text(
                hide ? 'Overview hidden by Spoiler Guard.' : (media.overview.isEmpty ? 'No overview yet.' : media.overview),
                textAlign: align,
                // (a TV: four lines, so the buttons and the tabs stay on the first screen)
                maxLines: tvLook ? 4 : null,
                overflow: tvLook ? TextOverflow.ellipsis : null,
                style: tvLook
                    ? TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 15, height: 1.5)
                    : TextStyle(color: VyseColors.textDim, fontSize: compact ? 13.5 : 14, height: 1.65),
              ),
            ),
          ),
        ),
        SizedBox(height: tvLook ? 24 : 22),
        FadeSlideIn(
          delay: const Duration(milliseconds: 230),
          offset: 10,
          child: _Actions(media: media, details: details, centered: centered),
        ),
      ],
    );
  }
}

// ───────────────────────── Actions ─────────────────────────

class _Actions extends StatelessWidget {
  const _Actions({required this.media, required this.details, this.centered = false});
  final Media media;
  final MediaDetails? details;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    // "Mark all watched" marks the real seasons (not specials), or an addon's run with no seasons
    final real = [for (final s in details?.seasons ?? const <Season>[]) if (s.number > 0 && s.episodes > 0) s];
    final marked = real.isNotEmpty || !media.isAddon ? real : [for (final s in details?.seasons ?? const <Season>[]) if (s.episodes > 0) s];
    final store = EpisodeStore(media);
    return Wrap(
      alignment: centered ? WrapAlignment.center : WrapAlignment.start,
      spacing: tvLook ? 12 : 8,
      runSpacing: 8,
      children: [
        ListenableBuilder(
          listenable: Listenable.merge([WatchProgress.entries, UpNext.answered]),
          builder: (context, _) {
            final films = details?.parts ?? const <Media>[];
            // carrying on (from any of your devices): the film or the episode you left; an episode
            // watched to the end gives way to the one after it, once that one is out
            final saved = films.isEmpty ? WatchProgress.find(media) : null;
            PlayerEpisode? at;
            var resume = false;
            if (saved != null && !saved.blank) {
              if (!media.isTv) {
                resume = !saved.finished && saved.position > Duration.zero;
              } else if (saved.season != null && saved.episode != null) {
                resume = !saved.finished;
                at = resume ? PlayerEpisode(season: saved.season!, number: saved.episode!, name: saved.episodeName) : UpNext.of(saved);
              }
            }
            final which = at == null ? '' : ' S${at.season}:E${at.number}';
            return _Pill(
              icon: Icons.play_arrow_rounded,
              label: '${resume ? 'Resume' : 'Play'}$which',
              primary: true,
              onTap: () {
                // a collection: its first film not watched to the end
                if (films.isNotEmpty) {
                  openPlayer(context, films.where((p) => !(WatchProgress.find(p)?.finished ?? false)).firstOrNull ?? films.first);
                  return;
                }
                // Shows otherwise start at episode 1 of the first real season (season 0 is usually
                // specials; an addon's run with no seasons is season 0).
                final first = details?.seasons.where((s) => s.number > 0 && s.episodes > 0).firstOrNull ??
                    (media.isAddon ? details?.seasons.where((s) => s.episodes > 0).firstOrNull : null);
                openPlayer(
                  context,
                  media,
                  episode: media.isTv ? at ?? PlayerEpisode(season: first?.number ?? 1, number: 1) : null,
                  runtime: details?.runtime,
                );
              },
            );
          },
        ),
        _SaveButton(media: media),
        // a show's episodes are marked in its episode list (or all at once here), a collection's
        // films on their own pages
        if (!media.isTv && (details?.parts.isEmpty ?? true)) WatchedButton(media: media, runtime: details?.runtime),
        if (media.isTv && !media.anime && marked.isNotEmpty)
          SeriesWatchedButton(
            media: media,
            seasons: marked,
            episodes: (n) async => [for (final e in await store.season(n)) if (!e.upcoming) e.toMark()],
          ),
        // a random episode out so far, from the same seasons (no specials)
        if (media.isTv && !media.anime && marked.isNotEmpty) _RandomEpisode(media: media, seasons: marked, store: store),
        _RoundAction(
          icon: Icons.groups_outlined,
          tooltip: 'Watch party',
          onTap: () => startWatchParty(context, media, firstSeason: details?.seasons.where((s) => s.number > 0 && s.episodes > 0).firstOrNull?.number),
        ),
      ],
    );
  }
}

/// "Random episode" beside a show's Play: any episode out so far, every one with the same
/// chance, played as its own Play in the episode list plays it. For a show where any episode
/// will do.
class _RandomEpisode extends StatefulWidget {
  const _RandomEpisode({required this.media, required this.seasons, required this.store});
  final Media media;

  /// The seasons to pick from (a TMDB show's specials left out).
  final List<Season> seasons;
  final EpisodeStore store;

  @override
  State<_RandomEpisode> createState() => _RandomEpisodeState();
}

class _RandomEpisodeState extends State<_RandomEpisode> {
  bool _busy = false;

  Future<void> _pick() async {
    if (_busy) return;
    _busy = true;
    final media = widget.media;
    (Season, EpisodeInfo)? pick;
    try {
      // out: aired by today (a TMDB episode with no date has not aired; an addon's often has none)
      pick = await randomEpisode<EpisodeInfo>(widget.seasons, widget.store.season, (e) => !e.upcoming && (e.aired != null || media.isAddon));
    } catch (_) {}
    _busy = false;
    if (!mounted) return;
    if (pick == null) {
      showToast(context, const Text("Couldn't pick an episode", style: TextStyle(fontSize: 13)), icon: Icons.error_outline);
      return;
    }
    final (season, e) = pick;
    openPlayer(context, media, episode: PlayerEpisode(season: season.number, number: e.number, name: e.name, runtime: e.runtime));
  }

  // (round, as Watch party is: a pill more would put the buttons on two lines on a TV, and Down
  // from Play would no longer reach the tabs)
  @override
  Widget build(BuildContext context) => _RoundAction(icon: Icons.shuffle_rounded, tooltip: 'Random episode', onTap: _pick);
}

Future<void> _open(BuildContext context, String url) async {
  final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) {
    showToast(context, const Text("Couldn't open the link", style: TextStyle(fontSize: 13)), icon: Icons.error_outline);
  }
}

class _RoundAction extends StatelessWidget {
  const _RoundAction({required this.icon, required this.tooltip, required this.onTap});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  // VyseTV's own look (Settings > Appearance > Style); Material 3's, or the TV look's, in _m3
  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) => tvLook
      ? TvIconButton(icon: icon, label: tooltip, onTap: onTap)
      : M3IconButton(icon: icon, tooltip: tooltip, onTap: onTap, kind: M3IconKind.outlined);

  Widget _vyse(BuildContext context) => Pressable(
    tooltip: tooltip,
    onTap: onTap,
    builder: (context, hovered, pressed) => AnimatedScale(
      scale: pressed ? .92 : 1,
      duration: const Duration(milliseconds: 120),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: hovered ? VyseColors.pill(false) : VyseColors.ink.withValues(alpha: .06),
          border: Border.all(color: VyseColors.ink.withValues(alpha: hovered ? 0 : .08)),
        ),
        child: Icon(icon, size: 17, color: hovered ? VyseColors.onPill : VyseColors.text),
      ),
    ),
  );
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.label, required this.onTap, this.primary = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// The page's main button (Play): with a D-pad the page starts on it, not on Back.
  final bool primary;

  // filled for Play, outlined (TV) or tonal (phone and PC) beside it
  // VyseTV's own look (Settings > Appearance > Style); Material 3's, or the TV look's, in _m3
  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) => tvLook
      ? primary
          ? TvButton(icon: icon, label: label, onTap: onTap, autofocus: true, minWidth: 96)
          : TvButton.outlined(icon: icon, label: label, onTap: onTap)
      : M3Button(icon: icon, label: label, onTap: onTap, autofocus: primary, kind: primary ? M3Kind.filled : M3Kind.tonal);

  Widget _vyse(BuildContext context) => Pressable(
    onTap: onTap,
    // with a D-pad the page starts on its main button (Play), not on Back
    autofocus: primary,
    builder: (context, hovered, pressed) {
      final fg = primary ? VyseColors.onPill : VyseColors.text;
      return AnimatedScale(
        scale: pressed ? .95 : 1,
        duration: const Duration(milliseconds: 120),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 38,
          padding: EdgeInsets.symmetric(horizontal: primary ? 22 : 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            color: primary ? VyseColors.pill(hovered) : VyseColors.ink.withValues(alpha: hovered ? .14 : .06),
            border: primary ? null : Border.all(color: VyseColors.ink.withValues(alpha: hovered ? .22 : .08)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: primary ? 20 : 17, color: fg),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 13),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Heart that fills with a little pop when saved.
class _SaveButton extends StatelessWidget {
  const _SaveButton({required this.media});
  final Media media;

  // VyseTV's own look (Settings > Appearance > Style); Material 3's, or the TV look's, in _m3
  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) => ValueListenableBuilder<Set<String>>(
    valueListenable: MyList.saved,
    builder: (context, saved, _) {
      final on = saved.contains(media.key);
      final icon = on ? Icons.favorite_rounded : Icons.favorite_outline_rounded;
      final label = on ? 'Saved' : 'Save';
      void toggle() => TrackerHub.myListToggle(media);
      return tvLook
          ? TvButton.outlined(icon: icon, label: label, onTap: toggle)
          : M3Button(icon: icon, label: label, onTap: toggle, kind: M3Kind.tonal);
    },
  );

  Widget _vyse(BuildContext context) => ValueListenableBuilder<Set<String>>(
    valueListenable: MyList.saved,
    builder: (context, saved, _) {
      final on = saved.contains(media.key);
      return Pressable(
        onTap: () => TrackerHub.myListToggle(media),
        builder: (context, hovered, pressed) => AnimatedScale(
          scale: pressed ? .95 : 1,
          duration: const Duration(milliseconds: 120),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              color: on ? VyseColors.accent.withValues(alpha: hovered ? .26 : .18) : VyseColors.ink.withValues(alpha: hovered ? .14 : .06),
              border: Border.all(color: on ? VyseColors.accent.withValues(alpha: .5) : VyseColors.ink.withValues(alpha: hovered ? .22 : .08)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 260),
                  transitionBuilder: (c, a) => ScaleTransition(
                    scale: CurvedAnimation(parent: a, curve: Curves.easeOutBack),
                    child: c,
                  ),
                  child: Icon(
                    on ? Icons.favorite_rounded : Icons.favorite_outline_rounded,
                    key: ValueKey(on),
                    size: 17,
                    color: on ? VyseColors.accent : VyseColors.text,
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  on ? 'Saved' : 'Save',
                  style: TextStyle(color: VyseColors.text, fontWeight: FontWeight.w600, fontSize: 13),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _BackButton extends StatelessWidget {
  const _BackButton({required this.onTap});
  final VoidCallback onTap;

  // VyseTV's own look (Settings > Appearance > Style); Material 3's, or the TV look's, in _m3
  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) => tvLook
      ? TvButton.outlined(icon: Icons.chevron_left_rounded, label: 'Back', onTap: onTap)
      : M3Button(icon: Icons.arrow_back_rounded, label: 'Back', onTap: onTap, kind: M3Kind.text, tooltip: 'Back (Esc)');

  Widget _vyse(BuildContext context) => Pressable(
    onTap: onTap,
    tooltip: 'Back (Esc)',
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      padding: const EdgeInsets.fromLTRB(6, 6, 12, 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: hovered ? VyseColors.ink.withValues(alpha: .1) : Colors.transparent,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSlide(
            offset: Offset(hovered ? -.15 : 0, 0),
            duration: const Duration(milliseconds: 180),
            child: Icon(Icons.chevron_left_rounded, size: 20, color: hovered ? VyseColors.text : VyseColors.textDim),
          ),
          Text(
            'Back',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: hovered ? VyseColors.text : VyseColors.textDim),
          ),
        ],
      ),
    ),
  );
}

// ───────────────────────── Facts panel ─────────────────────────

class _FactsPanel extends StatelessWidget {
  const _FactsPanel({required this.media, required this.details});
  final Media media;
  final MediaDetails? details;

  static const _value = TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, height: 1.35);

  List<(String, Widget)> _rows(MediaDetails d) {
    String? join(List<String> l) => l.isEmpty ? null : l.join(', ');
    final text = <(String, String?)>[
      ('Status', d.status),
      (media.isTv ? 'First aired' : 'Released', d.released == null ? null : fmtDate(d.released!)),
      ('Runtime', d.runtime == null ? null : fmtRuntime(d.runtime!, perEpisode: media.isTv)),
      if (media.isTv) ('Episodes', d.episodeCount?.toString()),
      (media.isTv ? 'Created by' : 'Director', join(d.directors)),
      if (!media.isTv) ('Writers', join(d.writers)),
      // an addon title's cast: names only (there are no pages of theirs to open)
      if (media.isAddon) ('Starring', join([for (final c in d.cast.take(6)) c.name])),
    ];
    final studios = media.isTv ? d.networks : d.studios;
    final tail = <(String, String?)>[
      ('Country', join(d.countries)),
      ('Language', d.language),
      if (d.budget > 0) ('Budget', fmtMoney(d.budget)),
      if (d.revenue > 0) ('Box office', fmtMoney(d.revenue)),
    ];
    Widget plain(String v) => Text(v, maxLines: 2, overflow: TextOverflow.ellipsis, style: _value);
    return [
      for (final (k, v) in text)
        if (v != null && v.isNotEmpty) (k, plain(v)),
      // Studios / networks are links into their own pages.
      if (studios.isNotEmpty)
        (
          media.isTv ? 'Network' : 'Studio',
          Wrap(
            spacing: 4,
            runSpacing: 2,
            children: [for (final (i, s) in studios.indexed) _StudioLink(studio: s, last: i == studios.length - 1)],
          ),
        ),
      for (final (k, v) in tail)
        if (v != null && v.isNotEmpty) (k, plain(v)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final d = details;
    return LayoutBuilder(
      builder: (context, c) {
        final cols = c.maxWidth > 900 ? 4 : (c.maxWidth > 520 ? 3 : 2);
        final cellW = (c.maxWidth / cols).floorToDouble();
        Widget cell(String label, Widget value) => Container(
          width: cellW,
          padding: const EdgeInsets.fromLTRB(0, 13, 18, 13),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: VyseColors.ink.withValues(alpha: .08))),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label, style: TextStyle(fontSize: 12, color: VyseColors.textFaint)),
              const SizedBox(height: 4),
              value,
            ],
          ),
        );
        return AnimatedSize(
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topLeft,
          child: d == null
              ? Shimmer(
                  child: Wrap(
                    children: [for (var i = 0; i < cols * 2; i++) cell('', SkeletonBox(width: cellW * .6, height: 12, radius: 4))],
                  ),
                )
              : Wrap(
                  children: [
                    for (final (i, row) in _rows(d).indexed)
                      FadeSlideIn(
                        delay: Duration(milliseconds: 30 * i),
                        offset: 6,
                        child: cell(row.$1, row.$2),
                      ),
                  ],
                ),
        );
      },
    );
  }
}

class _StudioLink extends StatelessWidget {
  const _StudioLink({required this.studio, required this.last});
  final Studio studio;
  final bool last;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: () => openStudio(context, studio),
    tooltip: 'Open ${studio.kind.toLowerCase()}',
    builder: (context, hovered, _) => Text(
      last ? studio.name : '${studio.name},',
      style: _FactsPanel._value.copyWith(
        color: hovered ? VyseColors.accent : VyseColors.text,
        decoration: hovered ? TextDecoration.underline : TextDecoration.none,
        decorationColor: VyseColors.accent,
      ),
    ),
  );
}

// ───────────────────────── Rows ─────────────────────────

/// A film in the Franchise row: its number in release order in the corner, its year (or that it
/// isn't out yet, or is a crossover) under it, and "Viewing" on the film whose page this is, or a
/// tick on one you have watched.
class _FranchiseCard extends StatelessWidget {
  const _FranchiseCard({required this.media, required this.number, required this.viewing, required this.crossover, required this.heroTag});
  final Media media;
  final int number;
  final bool viewing;
  final bool crossover;
  final String heroTag;

  @override
  Widget build(BuildContext context) {
    final year = media.year ?? 'Not out yet';
    return PosterCard(
      media: media,
      heroTag: heroTag,
      named: true,
      rank: number,
      detail: crossover ? '$year · Crossover' : year,
      badge: viewing
          ? Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(color: Colors.black.withValues(alpha: .72), borderRadius: BorderRadius.circular(4)),
              child: const Text('Viewing', style: TextStyle(fontSize: 11, height: 1.2, fontWeight: FontWeight.w800, color: Colors.white)),
            )
          : ValueListenableBuilder<List<WatchEntry>>(
              valueListenable: WatchProgress.entries,
              builder: (context, _, _) => WatchProgress.isSeen(media)
                  ? DecoratedBox(
                      decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.black.withValues(alpha: .55)),
                      child: const WatchedTick(seen: true),
                    )
                  : const SizedBox.shrink(),
            ),
    );
  }
}

class _CastTile extends StatelessWidget {
  const _CastTile({required this.member, required this.heroTag});
  final CastMember member;
  final String heroTag;

  void _openPerson(BuildContext context) => openPerson(context, id: member.id, name: member.name, profilePath: member.profilePath, heroTag: heroTag);

  @override
  Widget build(BuildContext context) => tvLook
      // (the TV look: TV M3's card, the portrait in a frame with the name and the role under it)
      ? TvCard(
          onTap: () => _openPerson(context),
          aspectRatio: 2 / 3,
          title: member.name,
          subtitle: member.character,
          image: member.photo == null
              ? Center(child: Icon(Icons.person_rounded, color: VyseColors.textFaint, size: 32))
              : Hero(
                  tag: heroTag,
                  child: CachedNetworkImage(
                    imageUrl: member.photo!,
                    fit: BoxFit.cover,
                    alignment: Alignment.topCenter,
                    memCacheWidth: (124 * MediaQuery.devicePixelRatioOf(context)).round(),
                    fadeInDuration: Duration.zero,
                    placeholder: (_, _) => const SizedBox(),
                  ),
                ),
        )
      : Pressable(
    onTap: () => _openPerson(context),
    builder: (context, hovered, pressed) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AnimatedScale(
          scale: pressed ? .95 : (hovered ? 1.03 : 1),
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          // a remote's ring goes round the portrait, not the whole slot with the name under it
          child: FocusRingTarget(
           child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 104,
            height: 140,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              color: VyseColors.surfaceHi,
              border: Border.all(color: VyseColors.ink.withValues(alpha: hovered ? .4 : .06)),
            ),
            clipBehavior: Clip.antiAlias,
            child: member.photo == null
                ? Icon(Icons.person_rounded, color: VyseColors.textFaint, size: 32)
                : Hero(
                    tag: heroTag,
                    child: CachedNetworkImage(
                      imageUrl: member.photo!,
                      fit: BoxFit.cover,
                      alignment: Alignment.topCenter,
                      // (as wide as the tile is tall: a square photo, covering it, is drawn so)
                      memCacheWidth: NetImage.note(member.photo!, decodeWidth(context, 140)),
                      fadeInDuration: const Duration(milliseconds: 250),
                      placeholder: (_, _) => const SizedBox(),
                    ),
                  ),
           ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          member.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.left,
          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: hovered ? VyseColors.text : VyseColors.textSoft),
        ),
        const SizedBox(height: 2),
        Text(
          member.character,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.left,
          style: TextStyle(fontSize: 10.5, color: VyseColors.textFaint),
        ),
      ],
    ),
  );
}

class _VideoCard extends StatelessWidget {
  const _VideoCard({required this.video});
  final Video video;

  @override
  Widget build(BuildContext context) => tvLook
      ? TvCard(
          onTap: () => _open(context, video.url),
          aspectRatio: 16 / 9,
          title: video.name,
          subtitle: video.type,
          image: Stack(fit: StackFit.expand, children: [
            CachedNetworkImage(
              imageUrl: video.thumbnail,
              fit: BoxFit.cover,
              memCacheWidth: (260 * MediaQuery.devicePixelRatioOf(context)).round(),
              fadeInDuration: Duration.zero,
              placeholder: (_, _) => const SizedBox(),
            ),
            const Center(child: Icon(Icons.play_circle_outline_rounded, color: Colors.white, size: 40)),
          ]),
        )
      : Pressable(
    onTap: () => _open(context, video.url),
    builder: (context, hovered, pressed) => AnimatedScale(
      scale: pressed ? .98 : 1,
      duration: const Duration(milliseconds: 120),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: hovered ? Colors.white : VyseColors.ink.withValues(alpha: .05), width: hovered ? 2 : 1),
        ),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(7), color: VyseColors.surface),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            LayoutBuilder(
              builder: (context, c) => CachedNetworkImage(
                imageUrl: video.thumbnail,
                fit: BoxFit.cover,
                memCacheWidth: decodeWidth(context, coverWidth(c, 16 / 9)),
                placeholder: (_, _) => const SizedBox(),
              ),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.center,
                  colors: [Color(0xE6000000), Color(0x00000000)],
                ),
              ),
            ),
            Center(
              child: AnimatedScale(
                scale: hovered ? 1.12 : 1,
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutBack,
                child: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: hovered ? Colors.white : Colors.black.withValues(alpha: .5),
                    border: Border.all(color: VyseColors.ink.withValues(alpha: .6)),
                  ),
                  child: Icon(Icons.play_arrow_rounded, color: hovered ? Colors.black : Colors.white, size: 26),
                ),
              ),
            ),
            Positioned(
              left: 12,
              right: 12,
              bottom: 10,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    video.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                  Text(video.type, style: TextStyle(fontSize: 10.5, color: VyseColors.textDim)),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _CastSkeleton extends StatelessWidget {
  const _CastSkeleton();

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(left: Layout.inset(context)),
    child: Shimmer(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SkeletonBox(width: 60, height: 14, radius: 4),
          const SizedBox(height: 16),
          // eight faces, cut off where the screen ends (a phone fits three)
          ClipRect(
            child: OverflowBox(
              alignment: Alignment.centerLeft,
              maxWidth: double.infinity,
              fit: OverflowBoxFit.deferToChild,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < 8; i++) ...[
                    Container(
                      width: 76,
                      height: 76,
                      decoration: BoxDecoration(shape: BoxShape.circle, color: VyseColors.surface),
                    ),
                    const SizedBox(width: 24),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _LoadError extends StatelessWidget {
  const _LoadError({required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(left: Layout.inset(context)),
    child: Row(
      children: [
        Icon(Icons.wifi_off_rounded, size: 18, color: VyseColors.textFaint),
        const SizedBox(width: 10),
        Text("Couldn't load the full details.", style: TextStyle(color: VyseColors.textDim, fontSize: 13)),
        const SizedBox(width: 8),
        TextButton(onPressed: onRetry, child: const Text('Retry')),
      ],
    ),
  );
}
