import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/anime/anilist.dart';
import '../../data/app_settings.dart';
import '../../data/catalog/meta_addons.dart';
import '../../data/catalog/tmdb.dart';
import '../../data/playback/watch_progress.dart';
import '../../widgets/common.dart';
import '../../widgets/section_chrome.dart' show NetImage;
import '../../widgets/watched_marks.dart';
import 'player_menus.dart';
import 'player_page.dart' show PlayerEpisode;
import 'tv_menus.dart';

class EpisodeInfo {
  const EpisodeInfo(this.season, this.number, this.name, this.overview, this.still, this.runtime, this.aired);
  final int season;
  final int number;
  final String name;
  final String overview;
  final String? still;
  final int? runtime;
  final DateTime? aired;

  factory EpisodeInfo.fromJson(int season, Map<String, dynamic> j) => EpisodeInfo(
    season,
    j['episode_number'] as int,
    (j['name'] as String?)?.trim().isNotEmpty == true ? j['name'] as String : 'Episode ${j['episode_number']}',
    (j['overview'] as String?) ?? '',
    j['still_path'] as String?,
    (j['runtime'] as num?)?.toInt(),
    DateTime.tryParse((j['air_date'] as String?) ?? ''),
  );

  bool get upcoming => aired != null && aired!.isAfter(DateTime.now());
  String? stillUrl([String size = 'w300']) => still == null ? null : (still!.startsWith('http') ? still : 'https://image.tmdb.org/t/p/$size$still');
  PlayerEpisode toPlayer() => PlayerEpisode(season: season, number: number, name: name, runtime: runtime);
  EpisodeMark toMark() => (season: season, number: number, name: name, runtime: runtime);
}

/// Seasons and episodes of one show, fetched once per player.
class EpisodeStore {
  EpisodeStore(this.show);
  final Media show;
  final _seasons = <int, Future<List<EpisodeInfo>>>{};

  /// Real seasons first, specials (season 0) last.
  late final Future<List<Season>> seasons = HomeFeed.instance.details(show).then((d) {
    final list = [for (final s in d.seasons) if (s.episodes > 0) s];
    list.sort((a, b) => a.number == 0 ? 1 : (b.number == 0 ? -1 : a.number.compareTo(b.number)));
    return list;
  });

  Future<List<EpisodeInfo>> season(int n) => _seasons.putIfAbsent(n, () async {
    try {
      // a title from a metadata addon: the episodes its details list
      if (show.isAddon) {
        return [for (final v in (await MetaAddons.meta(show)).season(n)) EpisodeInfo(n, v.episode, v.name, v.overview, v.thumbnail, v.runtime, v.released)];
      }
      final j = await Tmdb.get('/tv/${show.id}/season/$n');
      return [for (final e in (j['episodes'] as List? ?? const [])) EpisodeInfo.fromJson(n, e as Map<String, dynamic>)];
    } catch (_) {
      _seasons.remove(n); // try again next time
      rethrow;
    }
  });

  /// The episode after [e]: the next in its season, else the first of the next season.
  Future<EpisodeInfo?> after(PlayerEpisode e) async {
    final eps = await season(e.season);
    final i = eps.indexWhere((x) => x.number == e.number);
    if (i >= 0 && i + 1 < eps.length) return eps[i + 1];
    if (e.season == 0) return null;
    final later = (await seasons).where((s) => s.number > e.season).toList();
    if (later.isEmpty) return null;
    final next = await season(later.first.number);
    return next.isEmpty ? null : next.first;
  }

  /// The episode before [e]: the one before it in its season, else the last of the season
  /// before (specials have none before them).
  Future<EpisodeInfo?> before(PlayerEpisode e) async {
    final eps = await season(e.season);
    final i = eps.indexWhere((x) => x.number == e.number);
    if (i > 0) return eps[i - 1];
    if (e.season == 0) return null;
    final earlier = (await seasons).where((s) => s.number > 0 && s.number < e.season).toList();
    if (earlier.isEmpty) return null;
    final prev = await season(earlier.last.number);
    return prev.isEmpty ? null : prev.last;
  }

  /// The episodes the panel lists out of a season's [all].
  List<EpisodeInfo> shown(List<EpisodeInfo> all, PlayerEpisode current) => all;
}

/// An anime's episodes (AniList's count, ani.zip's titles and stills) as one run, season 0. The
/// panel lists all of them, from episode 1, and opens on the one playing (only the rows on
/// screen are built, so a run of hundreds is fine).
class AnimeEpisodeStore extends EpisodeStore {
  AnimeEpisodeStore(this.anime) : super(anime.media);
  final Anime anime;

  late final Future<List<EpisodeInfo>> _all = AnimeExtras.episodesOf(anime).then((list) => [
    for (final e in list)
      EpisodeInfo(0, e.number, e.title, e.overview, e.image, e.runtime,
          // not out yet, even when the date isn't known
          e.upcoming ? (e.aired ?? DateTime.now().add(const Duration(days: 7))) : e.aired),
  ]);

  @override
  Future<List<Season>> get seasons => Future.value([Season(0, 'Episodes', anime.episodes ?? 0, anime.year?.toString(), null)]);

  @override
  Future<List<EpisodeInfo>> season(int n) => _all;
}

// ───────────────────────── Episodes panel ─────────────────────────

/// Right-hand season and episode picker, in the same rail style as subtitle sync.
class EpisodesPanel extends StatefulWidget {
  const EpisodesPanel({super.key, required this.store, required this.current, required this.onPick, required this.onClose, this.onPrevious});
  final EpisodeStore store;
  final PlayerEpisode current;
  final ValueChanged<EpisodeInfo> onPick;
  final VoidCallback onClose;
  final VoidCallback? onPrevious;

  @override
  State<EpisodesPanel> createState() => _EpisodesPanelState();
}

class _EpisodesPanelState extends State<EpisodesPanel> {
  late int _season = widget.current.season;
  final _currentKey = GlobalKey();

  @override
  void didUpdateWidget(EpisodesPanel old) {
    super.didUpdateWidget(old);
    if (old.current.season != widget.current.season || old.current.number != widget.current.number) {
      _season = widget.current.season;
    }
  }


  bool _seen(EpisodeInfo e) => WatchProgress.isSeen(widget.store.show, season: e.season, episode: e.number);

  /// Marks [e] watched, or unwatched when it is.
  void _mark(EpisodeInfo e) => setEpisodesWatched(context, widget.store.show, [e.toMark()], watched: !_seen(e));

  Widget _prev(double size) => Pressable(
    tooltip: 'Previous episode',
    onTap: widget.onPrevious!,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: size,
      height: size,
      decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white.withValues(alpha: hovered ? .16 : .07)),
      child: Icon(Icons.skip_previous_rounded, size: size * .54),
    ),
  );

  Widget _close(double size) => Pressable(
    tooltip: 'Close',
    onTap: widget.onClose,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: size,
      height: size,
      decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white.withValues(alpha: hovered ? .16 : .07)),
      child: Icon(Icons.close_rounded, size: size * .52),
    ),
  );

  Widget _seasons(double height, {bool title = false}) => FutureBuilder<List<Season>>(
    future: widget.store.seasons,
    builder: (context, snap) {
      final seasons = snap.data ?? const <Season>[];
      if (seasons.length < 2) {
        if (!title) return const SizedBox.shrink();
        return Align(
          alignment: Alignment.centerLeft,
          child: Text(widget.store.show.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: MenuInk.dim)),
        );
      }
      return SizedBox(
        height: height,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            for (final s in seasons)
              _SeasonPill(
                label: s.number == 0 ? 'Specials' : 'Season ${s.number}',
                selected: s.number == _season,
                playing: s.number == widget.current.season,
                onTap: () => setState(() => _season = s.number),
              ),
          ],
        ),
      );
    },
  );

  // ── On a TV: the whole screen ──

  /// Tells when the ring comes onto [child].
  static Widget _onRing(VoidCallback arrived, Widget child) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: (has) {
      if (has) arrived();
    },
    child: child,
  );

  static String _seasonName(int number) => number == 0 ? 'Specials' : 'Season $number';

  /// How tall an episode's row is on a TV: its picture (148 wide, 16:9), 8 round it and 2
  /// between rows.
  static const _tvRow = 104.0;

  /// On a TV the episodes are a screen like the player's menus (tv_menus.dart): the seasons in
  /// one column and, beside it, the episodes of the season the ring is on. OK on a season goes
  /// on into its episodes.
  Widget _tv(BuildContext context) => TvMenuScreen(
        child: TvMenuScope(
          child: TvMenuFrame(
            title: 'Episodes',
            detail: '${widget.store.show.title}  ·  Hold OK to mark watched',
            child: FutureBuilder<List<Season>>(
              future: widget.store.seasons,
              builder: (context, snap) {
                final seasons = snap.data ?? const <Season>[];
                final many = seasons.length > 1;
                return TvRails([
                  if (many)
                    TvRail(
                      title: 'Seasons',
                      width: 190,
                      children: [
                        for (final s in seasons)
                          _onRing(
                            () {
                              if (_season != s.number) setState(() => _season = s.number);
                            },
                            MenuRow(
                              title: _seasonName(s.number),
                              detail: s.number == widget.current.season ? 'Playing' : null,
                              selected: s.number == _season,
                              start: false, // (the screen opens on an episode, in the next column)
                              entry: s.number == _season,
                              onTap: () {
                                setState(() => _season = s.number);
                                stepRightSoon(this);
                              },
                            ),
                          ),
                      ],
                    ),
                  _tvEpisodes(many ? 650 : 760),
                ]);
              },
            ),
          ),
        ),
  );

  Widget _tvEpisodes(double width) => FutureBuilder<List<EpisodeInfo>>(
    key: ValueKey(_season),
    future: widget.store.season(_season),
    builder: (context, snap) {
      final title = _seasonName(_season);
      if (snap.hasError) {
        return TvRail(
          title: title,
          width: width,
          children: [MenuRow(title: "Couldn't load episodes", detail: 'OK tries again', start: true, onTap: () => setState(() {}))],
        );
      }
      final all = snap.data;
      if (all == null) return TvRail(title: title, width: width, children: const [TvNote('Loading…', busy: true)]);
      final eps = widget.store.shown(all, widget.current);
      // (as in the panel: it opens on the episode after the one playing)
      final at = eps.indexWhere((e) => e.season == widget.current.season && e.number == widget.current.number);
      final start = at < 0 ? null : (at + 1 < eps.length && !eps[at + 1].upcoming ? eps[at + 1] : (at > 0 ? eps[at - 1] : null));
      final into = start ?? eps.where((e) => !e.upcoming).firstOrNull;
      // (only the rows on screen are built: a season can run to hundreds of episodes. It opens
      // with the one playing at the top and the next, where the ring starts, under it.)
      return ValueListenableBuilder<List<WatchEntry>>(
        valueListenable: WatchProgress.entries,
        builder: (context, _, _) => TvRail.lazy(
          title: title,
          width: width,
          count: eps.length,
          itemCount: eps.length,
          itemExtent: _tvRow,
          // (the one before it above it: Up goes back through the season from there)
          startAt: at - 1,
          itemBuilder: (context, i) {
            final e = eps[i];
            final playing = e.season == widget.current.season && e.number == widget.current.number;
            return _EpisodeRow(
              key: playing ? _currentKey : null,
              episode: e,
              compact: false,
              playing: playing,
              start: identical(e, start),
              entry: identical(e, into),
              // (listed for a later date: still yours to try)
              onTap: () => widget.onPick(e),
              seen: _seen(e),
              onMark: e.upcoming ? null : () => _mark(e),
            );
          },
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) => tvMenus ? _tv(context) : LayoutBuilder(
    builder: (context, box) {
      final top = Layout.windowChrome(context);
      final safe = MediaQuery.paddingOf(context);
      final full = box.maxWidth >= MediaQuery.sizeOf(context).width - 1; // the whole screen: no fade at its edge
      final short = MediaQuery.sizeOf(context).height < 520; // a phone on its side
      final compact = short || box.maxWidth < 470;
      return DecoratedBox(
        decoration: BoxDecoration(
          color: full ? const Color(0xF705070D) : null,
          gradient: full
              ? null
              : LinearGradient(
                  begin: Alignment.centerRight,
                  end: Alignment.centerLeft,
                  colors: const [Color(0xF705070D), Color(0xEB05070D), Color(0x0005070D)],
                  stops: short ? const [0, .92, 1] : const [0, .78, 1],
                ),
        ),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {},
          child: Padding(
            padding: EdgeInsets.fromLTRB(full ? 14 + safe.left : (short ? 30 : (compact ? 40 : 56)), math.max(top, safe.top) + (short ? 8 : (compact ? 12 : 20)), (compact ? 12 : 22) + safe.right, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (short)
                  SizedBox(
                    height: 38,
                    child: Row(
                      children: [
                        const Text('Episodes', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, letterSpacing: -.3, color: MenuInk.title)),
                        const SizedBox(width: 14),
                        Expanded(child: _seasons(34, title: true)),
                        const SizedBox(width: 8),
                        if (widget.onPrevious != null) ...[_prev(36), const SizedBox(width: 6)],
                        _close(36),
                      ],
                    ),
                  )
                else ...[
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Episodes', style: TextStyle(fontSize: compact ? 21 : 25, height: 1.15, fontWeight: FontWeight.w800, letterSpacing: -.5, color: MenuInk.title)),
                            const SizedBox(height: 1),
                            Text(
                              widget.store.show.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5, height: 1.3, color: MenuInk.dim),
                            ),
                          ],
                        ),
                      ),
                      if (widget.onPrevious != null) ...[_prev(38), const SizedBox(width: 8)],
                      _close(38),
                    ],
                  ),
                  SizedBox(height: compact ? 10 : 16),
                  _seasons(36),
                ],
                SizedBox(height: short ? 2 : 8),
                Expanded(
                  child: FutureBuilder<List<EpisodeInfo>>(
                    key: ValueKey(_season),
                    future: widget.store.season(_season),
                    builder: (context, snap) {
                      if (snap.hasError) {
                        return Center(
                          child: TextButton(onPressed: () => setState(() {}), child: const Text("Couldn't load episodes · Retry")),
                        );
                      }
                      final all = snap.data;
                      if (all == null) {
                        return const Center(
                          child: SizedBox.square(dimension: 26, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white)),
                        );
                      }
                      final eps = widget.store.shown(all, widget.current);
                      // With a D-pad the list opens on the episode after the one playing (the
                      // one before it at a season's end): the playing row does nothing, so it
                      // is not a stop, and the next episode is what the list is mostly opened for.
                      final at = eps.indexWhere((e) => e.season == widget.current.season && e.number == widget.current.number);
                      final start = at < 0 ? null : (at + 1 < eps.length && !eps[at + 1].upcoming ? eps[at + 1] : (at > 0 ? eps[at - 1] : null));
                      final k = '$_season/${widget.current.season}/${widget.current.number}';
                      // (a row is its picture, 16:9, and the room round it: see _EpisodeRow)
                      final thumb = short ? 100.0 : (compact ? 116.0 : 148.0);
                      final extent = thumb * 9 / 16 + (short ? 12 : 16) + (short ? 2 : 4);
                      return EdgeFade(
                        shader: (r) => LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: const [Color(0x00FFFFFF), Colors.white, Colors.white, Color(0x00FFFFFF)],
                          stops: [0, 10 / r.height, 1 - 26 / r.height, 1],
                        ).createShader(r),
                        child: ValueListenableBuilder<List<WatchEntry>>(
                          valueListenable: WatchProgress.entries,
                          builder: (context, _, _) => _EpisodeList(
                            // (a new list, at its place, for another season or episode)
                            key: ValueKey(k),
                            padding: EdgeInsets.only(top: short ? 4 : 6, bottom: (short ? 14 : 30) + safe.bottom),
                            extent: extent,
                            count: eps.length,
                            // the one before the playing episode at the top: the playing one
                            // shows, and Up goes on back through the earlier ones from there
                            startAt: at - 1,
                            itemBuilder: (context, i) {
                              final e = eps[i];
                              final playing = e.season == widget.current.season && e.number == widget.current.number;
                              return _EpisodeRow(
                                key: playing ? _currentKey : null,
                                episode: e,
                                compact: compact,
                                short: short,
                                playing: playing,
                                start: identical(e, start),
                                onTap: () => widget.onPick(e),
                                seen: _seen(e),
                                onMark: e.upcoming ? null : () => _mark(e),
                              );
                            },
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// The panel's list of episodes: rows of one height, built as they scroll into view (an anime
/// can run to hundreds), opening with row [startAt] at its top.
class _EpisodeList extends StatefulWidget {
  const _EpisodeList({super.key, required this.padding, required this.extent, required this.count, required this.startAt, required this.itemBuilder});
  final EdgeInsets padding;
  final double extent;
  final int count;
  final int startAt;
  final IndexedWidgetBuilder itemBuilder;

  @override
  State<_EpisodeList> createState() => _EpisodeListState();
}

class _EpisodeListState extends State<_EpisodeList> {
  late final _scroll = ScrollController(initialScrollOffset: math.max(0, widget.startAt) * widget.extent);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListView.builder(
    controller: _scroll,
    padding: widget.padding,
    itemExtent: widget.extent,
    itemCount: widget.count,
    itemBuilder: widget.itemBuilder,
  );
}

class _SeasonPill extends StatelessWidget {
  const _SeasonPill({required this.label, required this.selected, required this.playing, required this.onTap});
  final String label;
  final bool selected;
  final bool playing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: Pressable(
      onTap: onTap,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 240),
        curve: MenuInk.ease,
        padding: const EdgeInsets.symmetric(horizontal: 15),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: Colors.white.withValues(alpha: selected ? .19 : (hovered ? .1 : .06)),
          border: Border.all(color: Colors.white.withValues(alpha: selected ? .08 : 0)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (playing) ...[
              Container(width: 5, height: 5, decoration: BoxDecoration(color: VyseColors.accent, shape: BoxShape.circle)),
              const SizedBox(width: 7),
            ],
            Text(
              label,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, letterSpacing: -.1, color: selected || hovered ? Colors.white : MenuInk.dim),
            ),
          ],
        ),
      ),
    ),
  );
}

class _EpisodeRow extends StatelessWidget {
  const _EpisodeRow({
    super.key,
    required this.episode,
    required this.playing,
    required this.compact,
    required this.onTap,
    this.short = false,
    this.start = false,
    this.entry = false,
    this.seen = false,
    this.onMark,
  });
  final EpisodeInfo episode;
  final bool playing;

  /// Watched: a green tick at its end. [onMark] marks it watched or unwatched: the tick under a
  /// pointer, holding OK with a D-pad.
  final bool seen;
  final VoidCallback? onMark;

  /// A TV's column of episodes: where a D-pad lands coming into it from the seasons.
  final bool entry;

  /// Where a D-pad lands when the list opens.
  final bool start;
  final bool compact;
  final bool short;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final e = episode;
    final w = short ? 100.0 : (compact ? 116.0 : 148.0);
    final meta = [
      'Episode ${e.number}',
      if (e.upcoming && e.aired != null) 'Out ${e.aired!.day}/${e.aired!.month}/${e.aired!.year}' else if (e.runtime != null) '${e.runtime} min',
    ].join('  ·  ');
    return Opacity(
      opacity: onTap == null && !playing ? .45 : 1,
      child: Pressable(
        onTap: playing ? null : onTap,
        // (only on a row that is a stop already: the playing row and ones not out yet stay passed over)
        onLongPress: playing || onTap == null ? null : onMark,
        autofocus: start,
        railEntry: entry,
        builder: (context, hovered, pressed) => AnimatedScale(
          scale: pressed ? .985 : 1,
          duration: const Duration(milliseconds: 120),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: MenuInk.ease,
            margin: EdgeInsets.symmetric(vertical: short ? 1 : 2),
            padding: EdgeInsets.all(short ? 6 : 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(15),
              color: playing ? null : (hovered ? MenuInk.hover : const Color(0x00FFFFFF)),
              gradient: playing
                  ? LinearGradient(
                      colors: [VyseColors.accent.withValues(alpha: .24), VyseColors.accent.withValues(alpha: .09), VyseColors.accent.withValues(alpha: .02)],
                      stops: const [0, .6, 1],
                    )
                  : null,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    width: w,
                    height: w * 9 / 16,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        AnimatedScale(
                          scale: hovered ? 1.06 : 1,
                          duration: const Duration(milliseconds: 420),
                          curve: MenuInk.ease,
                          child: e.stillUrl() != null
                              ? CachedNetworkImage(imageUrl: e.stillUrl()!, fit: BoxFit.cover, memCacheWidth: 340, fadeInDuration: const Duration(milliseconds: 200))
                              : const ColoredBox(color: VyseDark.surfaceHi, child: Icon(Icons.movie_outlined, color: VyseDark.textFaint)),
                        ),
                        AnimatedOpacity(
                          opacity: playing || hovered ? 1 : 0,
                          duration: const Duration(milliseconds: 160),
                          child: ColoredBox(
                            color: const Color(0x73000000),
                            child: Center(child: playing ? const LiveBars(color: Colors.white, height: 19) : const Icon(Icons.play_arrow_rounded, size: 30, color: Colors.white)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SizedBox(width: compact ? 11 : 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(height: compact ? 0 : 1),
                      Text(
                        e.name,
                        maxLines: compact ? 2 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: compact ? 13.5 : 14.5,
                          height: 1.25,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -.15,
                          color: playing || hovered ? Colors.white : MenuInk.body,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        playing ? 'Now playing' : (seen ? '$meta  ·  Watched' : meta),
                        style: TextStyle(fontSize: compact ? 11 : 11.5, fontWeight: FontWeight.w600, color: playing ? VyseColors.accent : MenuInk.dim),
                      ),
                      if (!compact) ...[
                        const SizedBox(height: 4),
                        Text(
                          e.overview.isEmpty ? 'No synopsis yet.' : e.overview,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, height: 1.4, color: MenuInk.dim),
                        ),
                      ],
                    ],
                  ),
                ),
                if (onMark != null)
                  Pressable(
                    tooltip: seen ? 'Mark as unwatched' : 'Mark as watched',
                    onTap: onMark,
                    // a pointer's button; with a D-pad, holding OK on the row does it
                    focusable: false,
                    builder: (context, h, _) => Padding(
                      padding: EdgeInsets.fromLTRB(8, compact ? 2 : 4, 4, 4),
                      child: WatchedTick(seen: seen, size: compact ? 20 : 22, hovered: h || hovered),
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

// ───────────────────────── Up next ─────────────────────────

/// How long Up next waits at the end of an episode, with Auto next on, before the next one plays
/// by itself (the card, and the small window's pill): Settings > Playback > Episodes, 5 to 60
/// seconds, 10 to start with. Three seconds was too quick to react to.
Duration get upNextWait => Duration(seconds: AppSettings.autoNextSeconds.value.clamp(5, 60));

/// "Up next" card. With autoplay on, a light runs round its edge for [countdown] and then the
/// next episode starts; clicking plays it now, × dismisses it. With autoplay off it just waits.
class UpNextCard extends StatefulWidget {
  const UpNextCard({
    super.key,
    required this.episode,
    required this.auto,
    required this.onPlay,
    required this.onDismiss,
    this.compact = false,
    Duration? countdown,
  }) : countdown = countdown ?? const Duration(seconds: 10);
  final EpisodeInfo episode;
  final bool auto;
  final bool compact;
  final Duration countdown;
  final VoidCallback onPlay;
  final VoidCallback onDismiss;

  @override
  State<UpNextCard> createState() => _UpNextCardState();
}

class _UpNextCardState extends State<UpNextCard> with SingleTickerProviderStateMixin {
  // a clock, not a flourish: it keeps its length where animations are cut short (core/lean.dart)
  late final _timer = AnimationController(vsync: this, duration: widget.countdown, animationBehavior: AnimationBehavior.preserve);

  @override
  void initState() {
    super.initState();
    _timer.addStatusListener((s) {
      if (s == AnimationStatus.completed) widget.onPlay();
    });
    if (widget.auto) _timer.forward();
  }

  @override
  void didUpdateWidget(UpNextCard old) {
    super.didUpdateWidget(old);
    // (the episode ended while it was showing: the countdown starts now)
    if (widget.auto && !old.auto) _timer.forward(from: 0);
    if (!widget.auto && old.auto) _timer.reset();
  }

  @override
  void dispose() {
    _timer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.episode;
    final stillW = widget.compact ? 120.0 : 150.0;
    const radius = 20.0;
    return Pressable(
      onTap: widget.onPlay,
      builder: (context, hovered, pressed) => AnimatedScale(
        scale: pressed ? .98 : (hovered ? 1.015 : 1),
        duration: const Duration(milliseconds: 160),
        child: AnimatedBuilder(
          animation: _timer,
          builder: (context, child) => CustomPaint(
            foregroundPainter: widget.auto ? _EdgeTrace(progress: _timer.value, radius: radius) : null,
            child: child,
          ),
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xF2101118),
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: Colors.white.withValues(alpha: hovered ? .16 : .08)),
              boxShadow: const [BoxShadow(color: Color(0x99000000), blurRadius: 30, offset: Offset(0, 12))],
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: stillW,
                  height: stillW * 9 / 16,
                  child: Stack(fit: StackFit.expand, children: [
                    if (e.stillUrl() != null)
                      CachedNetworkImage(imageUrl: e.stillUrl()!, fit: BoxFit.cover, memCacheWidth: NetImage.decodeWidthFor(context, stillW))
                    else
                      const ColoredBox(color: VyseDark.surfaceHi),
                    ColoredBox(color: Colors.black.withValues(alpha: hovered ? .2 : .35)),
                    const Center(child: Icon(Icons.play_arrow_rounded, size: 34, color: Colors.white)),
                  ]),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(
                      child: Text(
                        'UP NEXT  ·  ${episodeLabel(e.season, e.number)}',
                        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 1.2, color: VyseColors.accent),
                      ),
                    ),
                    Pressable(
                      tooltip: 'Dismiss',
                      onTap: widget.onDismiss,
                      builder: (context, h, _) => Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white.withValues(alpha: h ? .16 : .06)),
                        child: const Icon(Icons.close_rounded, size: 15),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 4),
                  Text(
                    e.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, height: 1.25),
                  ),
                  const SizedBox(height: 10),
                  AnimatedBuilder(
                    animation: _timer,
                    builder: (context, _) {
                      final left = (widget.countdown.inMilliseconds * (1 - _timer.value) / 1000).ceil();
                      return Container(
                        height: 32,
                        padding: const EdgeInsets.fromLTRB(8, 0, 14, 0),
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          const Icon(Icons.play_arrow_rounded, size: 20, color: Colors.black),
                          const SizedBox(width: 4),
                          Text(
                            widget.auto ? 'Playing in $left' : 'Play next',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: Colors.black,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ]),
                      );
                    },
                  ),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// A glowing line that runs once round the card's rounded edge as the countdown goes.
class _EdgeTrace extends CustomPainter {
  _EdgeTrace({required this.progress, required this.radius});
  final double progress;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;
    final rrect = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)).deflate(.75);
    final path = Path()..addRRect(rrect);
    final PathMetric metric = path.computeMetrics().first;
    final trace = metric.extractPath(0, metric.length * progress);
    final glow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..color = VyseColors.accent.withValues(alpha: .35)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..color = VyseColors.accent;
    canvas
      ..drawPath(trace, glow)
      ..drawPath(trace, line);
  }

  @override
  bool shouldRepaint(_EdgeTrace old) => old.progress != progress;
}
