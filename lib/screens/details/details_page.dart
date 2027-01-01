import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../widgets/story.dart';
import '../anime/anime_page.dart';
import '../party/watch_start.dart';
import '../player/player_episodes.dart' show AnimeEpisodeStore, EpisodeInfo, EpisodeStore;
import '../home/up_next.dart';
import '../player/player_page.dart';

import '../../core/format.dart';
import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/liquid.dart';
import '../../core/look.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../core/lean.dart';
import '../../core/tv_theme.dart';
import '../../data/anime/anilist.dart';
import '../../data/anime/anime_filler.dart';
import '../../data/downloads/episode_batch.dart' show queueMovieDownload;
import '../../data/playback/watch_progress.dart';
import '../downloads/downloads_page.dart' show playMaybeDownloaded;
import '../../data/sources/addons.dart' show Addons;
import '../../data/sources/hybrid_sources.dart';
import '../../data/app_settings.dart';
import '../../data/catalog/discover.dart';
import '../../data/catalog/franchise.dart';
import '../../data/catalog/meta_addons.dart';
import '../../data/catalog/random_episode.dart';
import '../../data/catalog/tmdb.dart';
import '../../dpad/dpad_traversal.dart';
import '../../dpad/focus_chrome.dart' show FocusRingTarget;
import '../../widgets/ambient.dart';
import '../../widgets/common.dart';
import 'company_logos_section.dart';
import 'parental_guide_section.dart';
import '../../widgets/dub_widgets.dart';
import 'episode_explorer.dart';
import 'episode_ratings_section.dart';
import '../../widgets/hero_carousel.dart' show backdropSize, screenDecodeWidth;
import '../../widgets/media_rows.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart' show NetImage;
import '../../widgets/watched_marks.dart';
import '../../widgets/m3.dart';
import '../../widgets/tv.dart';
import '../../data/trackers/tracker_hub.dart';
import '../../widgets/liquid.dart';
import '../../widgets/trailer_frame.dart';
import '../../data/playback/outside_play.dart' show DirectPlayback;
import '../../data/trailers/yt_trailer.dart';
import '../search/open_link.dart' show playDirect;
import '../servers/server_rows.dart' show OnYourServers;

part 'anime_details_page.dart';
part 'old_look.dart';

/// Title details, in the light of its own artwork ([Ambient]): the info beside the artwork in a soft
/// frame (a big centred poster on phones), then tabs for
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

  @override
  void initState() {
    super.initState();
    // (16: TMDB's animation, an anime or not)
    unawaited(Addons.warmExtensions(tv: widget.media.isTv, anime: widget.media.anime || widget.media.genreIds.contains(16)));
  }

  /// Which section tab is open below the header (null = the first one).
  String? _section;

  /// The old page: how tall its words, tabs and open section are ([_OldRoom]).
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
  Widget build(BuildContext context) => ValueListenableBuilder<String>(valueListenable: AppSettings.detailsPage, builder: (context, _, _) => _page(context));

  Widget _page(BuildContext context) {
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
        child: FutureBuilder<MediaDetails>(
            future: _details,
            builder: (context, snap) {
              final d = snap.data;
              final current = d?.media ?? widget.media;
              return LitBy(
                art: _old ? null : current.backdrop('w780') ?? current.poster(),
                child: _OldPage(
                    backdrop: () => _Backdrop(media: current, scroll: _scroll),
                    child: PageScrollbar(
                    controller: _scroll,
                    child: LayoutBuilder(
                      builder: (context, _) {
                        final top = Layout.topChrome(context) + (phone ? 10 : 22);
                        final bottom = phone ? 100 + MediaQuery.paddingOf(context).bottom : 32.0;
                        final block = Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: EdgeInsetsDirectional.only(start: inset, end: right),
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
                        return ListView(
                          controller: _scroll,
                          padding: EdgeInsets.only(top: top, bottom: bottom),
                          children: [
                            Padding(
                              padding: EdgeInsetsDirectional.only(start: inset - 8),
                              child: Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: _BackButton(onTap: _back),
                              ),
                            ),
                            if (_old && !phone)
                              ..._oldRoom(context, block, top + bottom, _blockH, (h) {
                                if (mounted && h != _blockH) setState(() => _blockH = h);
                              })
                            else ...[
                              SizedBox(height: phone ? 8 : (tvLook ? 12 : 18)),
                              block,
                            ],
                          ],
                        );
                      },
                    ),
                  )),
              );
            },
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
    String films(int n) => trn(n, '{n} film', '{n} films');
    String videos(int n) => trn(n, '{n} video', '{n} videos');
    String inOrder(String name, int n) => trn(n, '{name} · {n} film, in release order', '{name} · {n} films, in release order', {'name': name.isEmpty ? tr('The whole series') : name});
    // (Settings > Appearance > Complete franchise; a collection's own page lists its films already)
    final franchise = AppSettings.franchise.value && d.parts.isEmpty && !d.media.isTv ? _franchise : null;

    final tabs = <(String, Widget)>[
      // a collection (TMDB Collections and the like): its films, each opening a page of its own
      if (d.parts.isNotEmpty)
        (
          tr('Films'),
          Shelf<Media>(
            title: films(d.parts.length),
            titleWidget: _heading(films(d.parts.length)),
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
          tr('Episodes'),
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(inset, 6, right, 34),
            child: EpisodeExplorer(show: d.media, seasons: [for (final s in d.seasons) if (s.episodes > 0) s]),
          ),
        ),
      if (d.media.isTv && d.media.tmdbKnown && !d.media.isAddon && d.seasons.any((s) => s.number > 0 && s.episodes > 0))
        (
          tr('Ratings'),
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(inset, 6, right, 34),
            child: EpisodeRatingsSection(show: d.media, seasons: d.seasons),
          ),
        ),
      // (an addon that gives names alone has them under Details)
      if (_castShown(d))
        (
          tr('Cast'),
          Shelf<CastMember>(
            title: tr('Starring'),
            titleWidget: _heading(tr('Starring')),
            load: () async => d.cast,
            maxItems: 16,
            itemWidth: tv ? 124 : 116,
            itemHeight: tv ? 124 * 1.5 + TvCard.textHeight(context, subtitle: true) : 212,
            spacing: gap,
            itemBuilder: (_, c, i) => _CastTile(member: c, heroTag: 'cast/${d.media.key}/${c.id > 0 ? c.id : 'n$i'}'),
          ),
        ),
      if (d.videos.isNotEmpty)
        (
          tr('Trailers'),
          Shelf<Video>(
            title: videos(d.videos.length),
            titleWidget: _heading(videos(d.videos.length)),
            load: () async => d.videos,
            itemWidth: videoW,
            itemHeight: videoW * 9 / 16 + (tv ? TvCard.textHeight(context, subtitle: true) : 0),
            spacing: gap,
            itemBuilder: (_, v, _) => _VideoCard(video: v, of: d.media.title, others: _trailersOf(d.videos)),
          ),
        ),
      // every film of its series, numbered in release order, this one marked (beside More like
      // this, which stays as it was)
      if (franchise != null)
        (
          tr('Franchise'),
          Shelf<Media>(
            title: inOrder(franchise.name, franchise.films.length),
            titleWidget: _heading(inOrder(franchise.name, franchise.films.length)),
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
          tr('More like this'),
          Shelf<Media>(
            title: tr('Picked from what fans of this also watch'),
            titleWidget: _heading(tr('Picked from what fans of this also watch')),
            load: () async => d.recommendations,
            itemWidth: posterW,
            itemHeight: posterW * 1.5 + (tv ? TvCard.textHeight(context) : (PosterNames.on ? CardName.height : 0)),
            spacing: gap,
            itemBuilder: (_, m, _) => PosterCard(media: m, heroTag: 'more/${d.media.key}/${m.key}', named: PosterNames.on),
          ),
        ),
      (
        tr('Details'),
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(inset, 4, right, 30),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _FactsPanel(media: d.media, details: d),
                if (d.networks.isNotEmpty || d.studios.isNotEmpty) ...[
                  const SizedBox(height: 22),
                  CompanyLogosSection(networks: d.networks, studios: d.studios),
                ],
                const SizedBox(height: 22),
                ParentalGuideSection(media: d.media),
              ],
            ),
          ),
        ),
      ),
    ];
    final sel = tabs.indexWhere((t) => t.$1 == _section).clamp(0, tabs.length - 1);

    return [
      Padding(
        padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 0),
        child: Container(
          decoration: _oldLine(bottom: true),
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
          layoutBuilder: (current, previous) => Stack(alignment: AlignmentDirectional.topStart, children: [...previous, ?current]),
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
      ? Padding(padding: const EdgeInsetsDirectional.only(end: 8), child: tvTab(context, label: label, selected: selected, onSelect: onTap))
      : M3Tab(label: label, selected: selected, onTap: onTap);

  /// In Liquid Glass the one showing lies on a piece of it.
  Widget _glass(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.only(end: 4),
    child: Pressable(
      onTap: onTap,
      railEntry: selected,
      focusRadius: 20,
      builder: (context, hovered, pressed) => Squish(
        scale: pressed ? .95 : 1,
        duration: Look.quick,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 240),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          decoration: Look.box(borderRadius: BorderRadius.circular(20), color: VyseColors.ink.withValues(alpha: selected ? .16 : (hovered ? .08 : 0))),
          child: ownText(label, style: TextStyle(fontSize: 15.5, height: 1.2, letterSpacing: -.3, fontWeight: FontWeight.w700, color: selected || hovered ? VyseColors.text : VyseColors.textDim)),
        ),
      ),
    ),
  );

  Widget _vyse(BuildContext context) => Liquid.on ? _glass(context) : _old ? _oldTab(this) : Pressable(
    onTap: onTap,
    railEntry: selected, // where a D-pad comes into the row of tabs
    // the ring round the word, evenly: not round the gap to the next tab or the line under it
    focusInset: const EdgeInsetsDirectional.fromSTEB(-10, -6, 18, 8),
    builder: (context, hovered, _) => Padding(
      padding: const EdgeInsetsDirectional.only(end: 28),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 9),
          child: ownText(
            label,
            style: TextStyle(
              fontSize: 17,
              letterSpacing: -.3,
              fontWeight: FontWeight.w700,
              color: selected || hovered ? VyseColors.text : VyseColors.textFaint,
            ),
          ),
        ),
        Visor(on: selected),
      ]),
    ),
  );
}

// ───────────────────────── Artwork ─────────────────────────

/// The title's artwork in a soft frame, as Home's hero has it: whole and undimmed, with nothing
/// over it. It settles in from a touch closer.
class _ArtFrame extends StatelessWidget {
  const _ArtFrame({required this.url, this.fallback});
  final String? url, fallback;

  @override
  Widget build(BuildContext context) {
    final u = url;
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(tvLook ? 22 : Look.sheet),
        child: ColoredBox(
          color: Look.fill,
          child: u == null
              ? const SizedBox.expand()
              : TweenAnimationBuilder<double>(
                  key: ValueKey(u),
                  tween: Tween(begin: Lean.on ? 1.0 : 1.08, end: 1.0),
                  duration: Lean.on ? Duration.zero : const Duration(milliseconds: 1400),
                  curve: Curves.easeOutCubic,
                  builder: (_, s, child) => Transform.scale(scale: s, child: child),
                  child: LayoutBuilder(
                    builder: (context, c) => CachedNetworkImage(
                      imageUrl: u,
                      httpHeaders: NetImage.effectiveHeaders(u),
                      fit: BoxFit.cover,
                      memCacheWidth: decodeWidth(context, c.maxWidth),
                      fadeInDuration: Lean.on ? Duration.zero : const Duration(milliseconds: 400),
                      // a copy a card or the hero left in memory, while this one loads
                      placeholder: (_, _) {
                        final copy = NetImage.decodedCopy(fallback ?? u);
                        return copy == null ? const SizedBox.expand() : Image(image: copy, fit: BoxFit.cover);
                      },
                      errorWidget: (_, _, _) => fallback == null || fallback == u
                          ? const SizedBox.expand()
                          : CachedNetworkImage(
                              imageUrl: fallback!,
                              httpHeaders: NetImage.effectiveHeaders(fallback!),
                              fit: BoxFit.cover,
                              memCacheWidth: decodeWidth(context, c.maxWidth),
                              errorWidget: (_, _, _) => const SizedBox.expand(),
                            ),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

/// The words of a title page with its artwork beside them, or above them in a window too narrow
/// for both.
class _HeaderFrame extends StatelessWidget {
  const _HeaderFrame({required this.art, required this.info, required this.actions});
  final Widget art, info, actions;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      if (c.maxWidth < 760) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: art), const SizedBox(height: 24), info, const SizedBox(height: 22), actions],
        );
      }
      final gap = tvLook ? 28.0 : (c.maxWidth < 900 ? 24.0 : 44.0);
      // (as tall as a screen has room for with the tabs still on it)
      final most = MediaQuery.sizeOf(context).height * (tvLook ? .46 : .52) * 16 / 9;
      final maxW = (c.maxWidth * .48).clamp(240.0, most < 240 ? 240.0 : most);
      final w = maxW;
      final under = c.maxWidth < 1000;
      final row = Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: under ? info : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [info, const SizedBox(height: 24), actions]),
              ),
            ),
          ),
          SizedBox(width: gap),
          SizedBox(width: w, child: art),
        ],
      );
      return under ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [row, SizedBox(height: tvLook ? 18 : 24), actions]) : row;
    },
  );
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
        final url = media.backdrop('w1280') ?? media.poster('w780');
        if (_old) {
          return Align(
            alignment: AlignmentDirectional.centerStart,
            child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 680), child: info),
          );
        }
        return _HeaderFrame(art: _withTrailer(context, _trailersOf(details?.videos ?? const []), media.title, _ArtFrame(url: url, fallback: media.backdrop('w780') ?? media.poster())), info: info, actions: _Actions(media: media, details: details));
      case FormFactor.phone:
        final size = MediaQuery.sizeOf(context);
        final w = size.width;
        if (Layout.isLandscapePhone(context)) {
          final posterW = (size.height * .6 / 1.5).clamp(96.0, 160.0);
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Poster(media: media, heroTag: heroTag, width: posterW),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _TitleBlock(media: media, details: details, compact: true, centered: false),
                    const SizedBox(height: 12),
                    _Body(media: media, details: details, compact: true, centered: false),
                  ],
                ),
              ),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: _Poster(media: media, heroTag: heroTag, width: (w * .56).clamp(150.0, 250.0)),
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
        borderRadius: BorderRadius.circular(_old ? 10 : Look.panel),
        boxShadow: _old ? _oldShadow : null,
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
      _Body(media: media, details: details, actions: _old),
    ],
  );
}

/// The title's logo art in a box of [width] by [height], or [name] where it has none. A light app
/// keeps the name: logos are drawn for dark pages, most of them white.
class _TitleArt extends StatefulWidget {
  const _TitleArt({required this.media, required this.name, required this.width, required this.height, required this.centered});
  final Media media;
  final Widget name;
  final double width, height;
  final bool centered;

  @override
  State<_TitleArt> createState() => _TitleArtState();
}

class _TitleArtState extends State<_TitleArt> {
  String? _url;

  /// The name shows: there is no logo, or it is taking its time (a title is never left nameless).
  bool _named = false;
  Timer? _patience;

  @override
  void initState() {
    super.initState();
    _find();
  }

  @override
  void didUpdateWidget(_TitleArt old) {
    super.didUpdateWidget(old);
    if (old.media.key != widget.media.key) _find();
  }

  @override
  void dispose() {
    _patience?.cancel();
    super.dispose();
  }

  Future<void> _find() async {
    final media = widget.media;
    _url = null;
    _named = false;
    _patience?.cancel();
    _patience = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _named = true);
    });
    String? url;
    try {
      url = await HomeFeed.instance.logo(media);
    } catch (_) {}
    if (!mounted || media.key != widget.media.key) return;
    setState(() {
      _url = url;
      if (url == null) _named = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (VyseColors.light) return widget.name;
    // (the name's room is kept while the logo is looked for)
    final name = _named ? widget.name : Visibility.maintain(visible: false, child: widget.name);
    final url = _url;
    if (url == null) return name;
    return Semantics(
      label: widget.media.shown,
      header: true,
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: widget.width, maxHeight: widget.height),
        child: CachedNetworkImage(
          imageUrl: url,
          fit: BoxFit.contain,
          alignment: (widget.centered ? Alignment.bottomCenter : AlignmentDirectional.bottomStart).resolve(Lang.direction),
          memCacheWidth: decodeWidth(context, widget.width),
          fadeInDuration: Lean.on ? Duration.zero : const Duration(milliseconds: 250),
          placeholder: (_, _) => name,
          errorWidget: (_, _, _) => widget.name,
        ),
      ),
    );
  }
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
        child: _old ? _oldName(media.shown, compact: compact, centered: centered) : _TitleArt(
          media: media,
          centered: centered,
          width: compact ? 270 : (tvLook ? 300 : 420),
          height: compact ? 96 : (tvLook ? 84 : 132),
          name: ownText(
            media.shown,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            textAlign: centered ? TextAlign.center : TextAlign.start,
            style: tvLook
                ? TextStyle(fontSize: 34, height: leading(1.05), fontWeight: FontWeight.w700, letterSpacing: tracking(-.9))
                : Look.display(compact ? 34 : (media.shown.length > 26 ? 42 : 54)),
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
        alignment: centered ? Alignment.topCenter : AlignmentDirectional.topStart,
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
      if (media.year != null) ownText(media.year!, style: dim),
      ownText(films > 0 ? tr('Collection') : media.kind, style: dim),
      if (films > 0) Text(trn(films, '{n} film', '{n} films'), style: dim),
      if (d?.runtime != null) ownText(fmtRuntime(d!.runtime!, perEpisode: media.isTv), style: dim),
      if (d?.seasonCount != null) Text(trn(d!.seasonCount!, '{n} season', '{n} seasons'), style: dim),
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
                    ownText(
                      media.rating.toStringAsFixed(1),
                      style: const TextStyle(color: VyseColors.star, fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                    if (d != null && d.voteCount > 0) ...[
                      const SizedBox(width: 4),
                      ownText('(${fmtCompact(d.voteCount)})', style: TextStyle(color: VyseColors.textFaint, fontSize: 12)),
                    ],
                  ],
                ),
        ),
        if (d?.certification != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: _old ? _oldTag : Look.box(
              borderRadius: BorderRadius.circular(6),
              color: Look.fillHover,
            ),
            child: ownText(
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
      subtitle: isTv ? tr('Series') : tr('Movies'),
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
          padding: _chipPad,
          decoration: Look.box(borderRadius: BorderRadius.circular(_chipCorner), color: Look.fill),
          child: Text(tr(label), style: TextStyle(fontSize: _chipSize, fontWeight: FontWeight.w600, color: VyseColors.textDim)),
        );
      }
      final genre = r.catalog.genres.firstWhere((g) => g.toLowerCase() == label.toLowerCase());
      void open() => openCatalog(context, r, genre: genre);
      return tvLook ? TvChip(label: tr(label), onTap: open) : M3Chip(label: tr(label), onTap: open);
    }
    return tvLook ? TvChip(label: tr(label), onTap: () => _open(context)) : M3Chip(label: tr(label), onTap: () => _open(context));
  }

  Widget _vyse(BuildContext context) {
    if (media.isAddon) {
      final r = _catalog;
      final chip = AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: _chipPad,
        decoration: Look.box(borderRadius: BorderRadius.circular(_chipCorner), color: Look.fill),
        child: Text(tr(label), style: TextStyle(fontSize: _chipSize, fontWeight: FontWeight.w600, color: VyseColors.textDim)),
      );
      if (r == null) return chip;
      final genre = r.catalog.genres.firstWhere((g) => g.toLowerCase() == label.toLowerCase());
      return Pressable(
        onTap: () => openCatalog(context, r, genre: genre),
        builder: (context, hovered, _) => AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: _chipPad,
          decoration: Look.box(borderRadius: BorderRadius.circular(_chipCorner), color: Look.fillFor(hovered)),
          child: Text(tr(label), style: TextStyle(fontSize: _chipSize, fontWeight: FontWeight.w600, color: hovered ? VyseColors.text : VyseColors.textDim)),
        ),
      );
    }
    return _tmdbChip(context);
  }

  Widget _tmdbChip(BuildContext context) => Pressable(
    onTap: () => _open(context),
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      padding: _chipPad,
      decoration: Look.box(
        borderRadius: BorderRadius.circular(_chipCorner),
        color: Look.fillFor(hovered),
      ),
      child: Text(
        tr(label),
        style: TextStyle(fontSize: _chipSize, fontWeight: FontWeight.w600, color: hovered ? VyseColors.text : VyseColors.textDim),
      ),
    ),
  );
}

class _Body extends StatelessWidget {
  const _Body({required this.media, required this.details, this.compact = false, this.centered = false, this.actions = true});
  final Media media;
  final MediaDetails? details;
  final bool compact;
  final bool centered;

  /// With its buttons under it (else [_HeaderFrame] places them).
  final bool actions;

  @override
  Widget build(BuildContext context) {
    final tagline = details?.tagline;
    final align = centered ? TextAlign.center : TextAlign.start;
    return Column(
      crossAxisAlignment: centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        if (actions && compact) ...[
          FadeSlideIn(
            delay: const Duration(milliseconds: 140),
            offset: 10,
            child: _Actions(media: media, details: details, centered: centered),
          ),
          const SizedBox(height: 16),
        ],
        if (tagline != null) ...[
          FadeSlideIn(
            offset: 8,
            child: Story(text: tagline, builder: (context, tagline) => ownText(
              _old ? '"$tagline"' : tagline,
              textAlign: align,
              style: _old ? TextStyle(color: VyseColors.textDim, fontSize: 13.5, fontStyle: FontStyle.italic) : TextStyle(color: VyseColors.text, fontSize: 15, fontWeight: FontWeight.w600, height: 1.35),
            )),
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
              builder: (context, hide, _) => Story(text: hide ? '' : media.overview, about: hide ? null : media, builder: (context, plot) => ownText(
                hide ? tr('Overview hidden by Spoiler Guard.') : (plot.isEmpty ? tr('No overview yet.') : plot),
                textAlign: align,
                // (a TV: four lines, so the buttons and the tabs stay on the first screen)
                maxLines: tvLook ? 3 : null,
                overflow: tvLook ? TextOverflow.ellipsis : null,
                style: tvLook
                    ? TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 15, height: 1.5)
                    : _old ? TextStyle(color: VyseColors.textDim, fontSize: compact ? 13.5 : 14, height: 1.65) : TextStyle(color: VyseColors.textDim, fontSize: compact ? 14 : 15, height: 1.55),
              )),
            ),
          ),
        ),
        if (actions && !compact) ...[
          const SizedBox(height: 22),
          FadeSlideIn(
            delay: const Duration(milliseconds: 230),
            offset: 10,
            child: _Actions(media: media, details: details, centered: centered),
          ),
        ],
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
              label: '${resume ? tr('Resume') : tr('Play')}$which',
              primary: true,
              onTap: () async {
                // a collection: its first film not watched to the end
                if (films.isNotEmpty) {
                  openPlayer(context, films.where((p) => !(WatchProgress.find(p)?.finished ?? false)).firstOrNull ?? films.first);
                  return;
                }
                // Shows otherwise start at episode 1 of the first real season (season 0 is usually
                // specials; an addon's run with no seasons is season 0).
                final first = details?.seasons.where((s) => s.number > 0 && s.episodes > 0).firstOrNull ??
                    (media.isAddon ? details?.seasons.where((s) => s.episodes > 0).firstOrNull : null);
                if (!media.isTv) {
                  await playMaybeDownloaded(context, media, runtime: details?.runtime);
                  return;
                }
                openPlayer(
                  context,
                  media,
                  episode: at ?? PlayerEpisode(season: first?.number ?? 1, number: 1),
                  runtime: details?.runtime,
                );
              },
            );
          },
        ),
        // one of your own servers has it
        OnYourServers(media: media, small: _old),
        _SaveButton(media: media),
        if (!media.isTv && (details?.parts.isEmpty ?? true) && !AppSettings.hideCopyAndDownload.value)
          _Pill(
            icon: Icons.download_rounded,
            label: tr('Download'),
            onTap: () async {
              showToast(context, Text(tr('Finding streams…'), style: const TextStyle(fontSize: 13)), icon: Icons.download_rounded);
              final r = await queueMovieDownload(media);
              if (!context.mounted) return;
              final msg = r.queued > 0
                  ? tr('Added to Downloads: {title}', {'title': media.title})
                  : r.skipped > 0
                  ? tr('Already in Downloads')
                  : tr('Had no direct source');
              showToast(context, Text(msg, style: const TextStyle(fontSize: 13)), icon: r.queued > 0 ? Icons.download_rounded : Icons.error_outline_rounded);
            },
          ),
        // a show's episodes are marked in its episode list (or all at once here), a collection's
        // films on their own pages
        if (!media.isTv && (details?.parts.isEmpty ?? true)) WatchedButton(small: _old, media: media, runtime: details?.runtime),
        if (media.isTv && !media.anime && marked.isNotEmpty)
          SeriesWatchedButton(
            small: _old,
            media: media,
            seasons: marked,
            episodes: (n) async => [for (final e in await store.season(n)) if (!e.upcoming) e.toMark()],
          ),
        // a random episode out so far, from the same seasons (no specials)
        if (media.isTv && !media.anime && marked.isNotEmpty) _RandomEpisode(media: media, seasons: marked, store: store),
        _RoundAction(
          icon: Icons.groups_outlined,
          tooltip: tr('Watch party'),
          onTap: () => startWatchParty(context, media, firstSeason: details?.seasons.where((s) => s.number > 0 && s.episodes > 0).firstOrNull?.number),
        ),
        if (!media.anime && Addons.streamAddons.isNotEmpty)
          ListenableBuilder(
            listenable: Listenable.merge([AppSettings.sourceMode, AppSettings.streamingMode]),
            builder: (_, _) {
              final mode = effectiveSourceMode;
              final next = switch (mode) {
                SourceMode.builtIn => SourceMode.hybrid,
                SourceMode.hybrid => SourceMode.picker,
                SourceMode.picker => SourceMode.builtIn,
              };
              final icon = switch (mode) {
                SourceMode.builtIn => Icons.dns_outlined,
                SourceMode.hybrid => Icons.bolt_rounded,
                SourceMode.picker => Icons.extension_outlined,
              };
              final label = switch (mode) {
                SourceMode.builtIn => tr('Built-in only'),
                SourceMode.hybrid => tr('Hybrid'),
                SourceMode.picker => tr('Addons picker'),
              };
              final nextLabel = switch (next) {
                SourceMode.builtIn => tr('Built-in only'),
                SourceMode.hybrid => tr('Hybrid'),
                SourceMode.picker => tr('Addons picker'),
              };
              return _RoundAction(
                icon: icon,
                tooltip: tr('Mode: {now} (tap for {next})', {'now': label, 'next': nextLabel}),
                onTap: () {
                  setSourceMode(next);
                  showToast(
                    context,
                    Text(tr('Switched to {mode}', {'mode': nextLabel}), style: const TextStyle(fontSize: 13)),
                    icon: icon,
                  );
                },
              );
            },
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
      showToast(context, Text(tr("Couldn't pick an episode"), style: const TextStyle(fontSize: 13)), icon: Icons.error_outline);
      return;
    }
    final (season, e) = pick;
    openPlayer(context, media, episode: PlayerEpisode(season: season.number, number: e.number, name: e.name, runtime: e.runtime));
  }

  // (round, as Watch party is: a pill more would put the buttons on two lines on a TV, and Down
  // from Play would no longer reach the tabs)
  @override
  Widget build(BuildContext context) => _RoundAction(icon: Icons.shuffle_rounded, tooltip: tr('Random episode'), onTap: _pick);
}

Future<void> _open(BuildContext context, String url) async {
  final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) {
    showToast(context, Text(tr("Couldn't open the link"), style: const TextStyle(fontSize: 13)), icon: Icons.error_outline);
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
    builder: (context, hovered, pressed) => Squish(
      scale: pressed ? .92 : 1,
      duration: const Duration(milliseconds: 120),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: _old ? 38 : 46,
        height: _old ? 38 : 46,
        decoration: _old && !hovered ? smallControl(false).copyWith(borderRadius: BorderRadius.circular(19)) : Look.box(
          borderRadius: BorderRadius.circular(_old ? 19 : Look.control),
          color: hovered ? VyseColors.pill(false) : Look.fillHover,
        ),
        child: Icon(icon, size: _old ? 17 : 20, color: hovered ? VyseColors.onPill : VyseColors.text),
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
      return Squish(
        scale: pressed ? .95 : 1,
        duration: const Duration(milliseconds: 120),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: _old ? 38 : 46,
          padding: EdgeInsets.symmetric(horizontal: _old ? (primary ? 22 : 14) : (primary ? 24 : 18)),
          decoration: _old && !primary ? smallControl(hovered) : Look.box(
            borderRadius: BorderRadius.circular(_old ? (Liquid.on ? 19 : 8) : Look.control),
            color: primary ? VyseColors.pill(hovered) : (hovered ? Look.fillStrong : Look.fillHover),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: _old ? (primary ? 20 : 17) : (primary ? 24 : 19), color: fg),
              const SizedBox(width: 7),
              ownText(
                label,
                style: TextStyle(color: fg, fontWeight: _old ? FontWeight.w600 : FontWeight.w700, fontSize: _old ? 13 : 14.5),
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
      final label = on ? tr('Saved') : tr('Save');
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
        builder: (context, hovered, pressed) => Squish(
          scale: pressed ? .95 : 1,
          duration: const Duration(milliseconds: 120),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            height: _old ? 38 : 46,
            padding: EdgeInsets.symmetric(horizontal: _old ? 14 : 18),
            decoration: _old ? smallControl(hovered, on: on, tone: VyseColors.accent) : Look.box(
              borderRadius: BorderRadius.circular(Look.control),
              color: hovered ? Look.fillStrong : Look.fillHover,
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
                    size: _old ? 17 : 19,
                    color: on ? VyseColors.accent : VyseColors.text,
                  ),
                ),
                const SizedBox(width: 7),
                ownText(
                  on ? tr('Saved') : tr('Save'),
                  style: TextStyle(color: VyseColors.text, fontWeight: _old ? FontWeight.w600 : FontWeight.w700, fontSize: _old ? 13 : 14.5),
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
      ? TvButton.outlined(icon: Icons.chevron_left_rounded, label: tr('Back'), onTap: onTap)
      : M3Button(icon: Icons.arrow_back_rounded, label: tr('Back'), onTap: onTap, kind: M3Kind.text, tooltip: tr('Back (Esc)'));

  Widget _vyse(BuildContext context) => Pressable(
    onTap: onTap,
    tooltip: tr('Back (Esc)'),
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      padding: const EdgeInsetsDirectional.fromSTEB(6, 6, 12, 6),
      decoration: Look.box(
        borderRadius: BorderRadius.circular(Look.chip),
        color: hovered ? Look.fillHover : Colors.transparent,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSlide(
            offset: Offset(hovered ? -.15 * onward : 0, 0),
            duration: const Duration(milliseconds: 180),
            child: Icon(Icons.chevron_left_rounded, size: 20, color: hovered ? VyseColors.text : VyseColors.textDim),
          ),
          Text(
            tr('Back'),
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
      (tr('Status'), d.status == null ? null : tr(d.status!)),
      if (d.nextEpisode case final n? when n.at.isAfter(DateTime.now()))
        (tr('Next episode'), tr('EP {nextEpisode} in {airsIn}', {'nextEpisode': n.episode, 'airsIn': airsIn(n.at)})),
      (media.isTv ? tr('First aired') : tr('Released'), d.released == null ? null : fmtDate(d.released!)),
      (tr('Runtime'), d.runtime == null ? null : fmtRuntime(d.runtime!, perEpisode: media.isTv)),
      if (media.isTv) (tr('Episodes'), d.episodeCount?.toString()),
      (media.isTv ? tr('Created by') : tr('Director'), join(d.directors)),
      if (!media.isTv) (tr('Writers'), join(d.writers)),
      // an addon title's cast, where the addon gives their names alone
      if (!_castShown(d)) (tr('Starring'), join([for (final c in d.cast.take(6)) c.name])),
    ];
    final studios = media.isTv ? d.networks : d.studios;
    final tail = <(String, String?)>[
      (tr('Country'), join([for (final c in d.countries) tr(c)])),
      (tr('Language'), d.language == null ? null : tr(d.language!)),
      if (d.budget > 0) (tr('Budget'), fmtMoney(d.budget)),
      if (d.revenue > 0) (tr('Box office'), fmtMoney(d.revenue)),
    ];
    Widget plain(String v) => ownText(v, maxLines: 2, overflow: TextOverflow.ellipsis, style: _value);
    return [
      for (final (k, v) in text)
        if (v != null && v.isNotEmpty) (k, plain(v)),
      // Studios / networks are links into their own pages.
      if (studios.isNotEmpty)
        (
          media.isTv ? tr('Network') : tr('Studio'),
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
          decoration: _oldLine(),
          padding: const EdgeInsetsDirectional.fromSTEB(0, 13, 18, 13),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              ownText(label, style: TextStyle(fontSize: 12, color: VyseColors.textFaint)),
              const SizedBox(height: 4),
              value,
            ],
          ),
        );
        return AnimatedSize(
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
          alignment: AlignmentDirectional.topStart,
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
    tooltip: studio.isNetwork ? tr('Open network') : tr('Open studio'),
    builder: (context, hovered, _) => ownText(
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
    final year = media.year ?? tr('Not out yet');
    return PosterCard(
      media: media,
      heroTag: heroTag,
      named: true,
      rank: number,
      detail: crossover ? tr('{year} · Crossover', {'year': year}) : year,
      badge: viewing
          ? Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(color: Colors.black.withValues(alpha: .72), borderRadius: BorderRadius.circular(4)),
              child: Text(tr('Viewing'), style: const TextStyle(fontSize: 11, height: 1.2, fontWeight: FontWeight.w800, color: Colors.white)),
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

/// Whether [d]'s cast has a row of its own: TMDB's always, an addon's when it comes with faces.
bool _castShown(MediaDetails d) => d.cast.isNotEmpty && (!d.media.isAddon || d.cast.any((c) => c.photo != null));

class _CastTile extends StatelessWidget {
  const _CastTile({required this.member, required this.heroTag});
  final CastMember member;
  final String heroTag;

  Future<void> _openPerson(BuildContext context) async {
    if (member.id > 0) return openPerson(context, id: member.id, name: member.name, profilePath: member.profilePath, heroTag: heroTag);
    // an addon's: TMDB's page of whoever has that name
    final name = member.person ?? member.name;
    String? trouble;
    try {
      final p = await Tmdb.personNamed(name);
      if (!context.mounted) return;
      if (p != null) return await openPerson(context, id: p.id, name: p.name, profilePath: p.profilePath);
      trouble = tr("{title} isn't on TMDB", {'title': name});
    } catch (_) {
      trouble = tr("Couldn't reach TMDB");
    }
    if (context.mounted) showToast(context, Text(trouble, style: const TextStyle(fontSize: 13)), icon: Icons.person_off_rounded);
  }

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
        Squish(
          scale: pressed ? .95 : (hovered ? 1.03 : 1),
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          // a remote's ring goes round the portrait, not the whole slot with the name under it
          child: FocusRingTarget(
           child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 104,
            height: 140,
            decoration: Look.box(
              borderRadius: BorderRadius.circular(_old ? 14 : 24),
              color: Look.fill,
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
        ownText(
          member.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.start,
          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: hovered ? VyseColors.text : VyseColors.textSoft),
        ),
        const SizedBox(height: 2),
        ownText(
          member.character,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.start,
          style: TextStyle(fontSize: 10.5, color: VyseColors.textFaint),
        ),
      ],
    ),
  );
}

class _VideoCard extends StatelessWidget {
  const _VideoCard({required this.video, required this.of, this.others = const []});
  final Video video;

  /// The title it is a trailer of.
  final String of;

  /// The title's trailers, for when this one doesn't play here.
  final List<Video> others;

  @override
  Widget build(BuildContext context) => tvLook
      ? TvCard(
          onTap: () => _playTrailer(context, video, of, others),
          aspectRatio: 16 / 9,
          title: video.name,
          subtitle: tr(video.type),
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
    onTap: () => _playTrailer(context, video, of, others),
    builder: (context, hovered, pressed) => Squish(
      scale: pressed ? .98 : 1,
      duration: const Duration(milliseconds: 120),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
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
                  ownText(
                    video.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                  Text(tr(video.type), style: TextStyle(fontSize: 10.5, color: VyseColors.textDim)),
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
    padding: EdgeInsetsDirectional.only(start: Layout.inset(context)),
    child: Shimmer(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SkeletonBox(width: 60, height: 14, radius: 4),
          const SizedBox(height: 16),
          // eight faces, cut off where the screen ends (a phone fits three)
          ClipRect(
            child: OverflowBox(
              alignment: AlignmentDirectional.centerStart,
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
    padding: EdgeInsetsDirectional.only(start: Layout.inset(context)),
    child: Row(
      children: [
        Icon(Icons.wifi_off_rounded, size: 18, color: VyseColors.textFaint),
        const SizedBox(width: 10),
        Text(tr("Couldn't load the full details."), style: TextStyle(color: VyseColors.textDim, fontSize: 13)),
        const SizedBox(width: 8),
        TextButton(onPressed: onRetry, child: Text(tr('Retry'))),
      ],
    ),
  );
}
