import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/platform/platform_detector.dart';
import '../../core/theme.dart';
import '../../data/music/music_player.dart';
import '../../models/music/music_track.dart';
import '../../services/music/music_service.dart';
import '../../widgets/common.dart';
import '../../widgets/media_rows.dart';
import '../../widgets/music_widgets.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import 'music_pages.dart';
import 'music_player_page.dart';
import '../../widgets/ambient.dart';

// Music is YouTube Music now: albums, playlists and artists open its pages.
Future<void> openAlbum(BuildContext context, String id, {String? title, String? cover}) => openYtAlbum(context, id, title: title, art: cover);

Future<void> openPlaylist(BuildContext context, String id, {String? title, String? cover}) => openYtPlaylist(context, id, title: title, art: cover);

Future<void> openGenre(BuildContext context, MusicGenre g) => Navigator.of(context).push(ShellRoute(
      child: MusicCollectionPage(
        kind: 'Genre',
        title: g.name,
        cover: g.pictureUrl,
        load: () async => MusicCollection(
          title: g.name,
          subtitle: tr('Popular right now'),
          cover: g.pictureUrl,
          tracks: await MusicService.instance.fetchGenreTracks(g.id),
        ),
      ),
    ));

Future<void> openArtist(BuildContext context, String id, String name) => openYtArtist(context, id, name: name);

/// The full player goes over everything, rail included.
Future<void> openMusicPlayer(BuildContext context) => _pushPlayer(Navigator.of(context, rootNavigator: true));

/// The full player's page while it is open (or opening).
Route<void>? _playerRoute;

Future<void> _pushPlayer(NavigatorState nav) {
  final route = PageRouteBuilder<void>(
    transitionDuration: const Duration(milliseconds: 480),
    reverseTransitionDuration: const Duration(milliseconds: 360),
    pageBuilder: (_, _, _) => const MusicPlayerPage(),
    transitionsBuilder: (_, a, _, child) {
      final t = CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
      return FadeTransition(
        opacity: t,
        child: SlideTransition(position: Tween(begin: const Offset(0, .08), end: Offset.zero).animate(t), child: child),
      );
    },
  );
  _playerRoute = route;
  return nav.push(route);
}

/// The full player, from wherever you are, unless it is open already (a radio started from its
/// own menu).
void showMusicPlayer() {
  if ((_playerRoute?.isActive ?? false) || MusicPlayerPage.isOpen) return;
  final nav = rootNavigatorKey.currentState;
  if (nav == null || MusicPlayer.instance.current == null) return;
  unawaited(_pushPlayer(nav));
}

/// Songs you start (a row, a card, an album's Play, a radio): [start] starts them, and on a TV
/// the full player comes up as they begin. Nothing else on a TV shows them playing: no bar
/// floats over its pages, and Music's own sits at the top of its first page only (a tester's
/// TV: "it just stays on the list of tracks whilst playing"). Elsewhere the mini player and
/// Music's bar show them, and the page stays where it is.
Future<void> playSongs(Future<void> Function() start) async {
  final p = MusicPlayer.instance;
  final before = p.queue;
  var shown = !PlatformDetector.isTV();
  // (a new queue: the songs asked for are on, or on their way. Some are fetched first.)
  void started() {
    if (shown || identical(p.queue, before) || p.current == null) return;
    shown = true;
    showMusicPlayer();
  }

  if (!shown) p.addListener(started);
  try {
    final going = start();
    started();
    await going;
    started();
  } finally {
    p.removeListener(started);
  }
}

/// [MusicPlayer.playQueue] for songs you picked: on a TV the player comes up ([playSongs]).
Future<void> playTracks(List<MusicTrack> tracks, {int start = 0, bool shuffled = false}) =>
    playSongs(() => MusicPlayer.instance.playQueue(tracks, start: start, shuffled: shuffled));

/// OK (or a tap) on the song that is on now, in a list: on a TV its player comes up, and a
/// paused song plays on; elsewhere it pauses or plays where it is, as always.
void playOrShowCurrent() {
  final p = MusicPlayer.instance;
  if (!PlatformDetector.isTV()) {
    unawaited(p.toggle());
    return;
  }
  if (!p.playing && !p.resolving) unawaited(p.toggle());
  showMusicPlayer();
}

class MusicCollection {
  const MusicCollection({required this.title, required this.subtitle, required this.cover, required this.tracks, this.artist});
  final String title;
  final String subtitle;
  final String? cover;
  final List<MusicTrack> tracks;
  final (String, String)? artist;
}

/// Album / playlist / genre: big cover, title, Play + Shuffle, track list.
class MusicCollectionPage extends StatefulWidget {
  const MusicCollectionPage({super.key, required this.kind, required this.load, this.title, this.cover});
  final String kind;
  final Future<MusicCollection> Function() load;
  final String? title;
  final String? cover;

  @override
  State<MusicCollectionPage> createState() => _MusicCollectionPageState();
}

class _MusicCollectionPageState extends State<MusicCollectionPage> {
  final _scroll = ScrollController();
  late Future<MusicCollection> _future = widget.load();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 30);

    return FutureBuilder<MusicCollection>(
      future: _future,
      builder: (context, snap) {
        final c = snap.data;
        final cover = c?.cover ?? widget.cover;
        final total = c?.tracks.fold<int>(0, (s, t) => s + t.durationSeconds) ?? 0;
        return Material(
          color: Ambient.base(context),
          child: Stack(children: [
            Positioned.fill(child: LitBy(art: cover, child: const SizedBox.expand())),
            PageScrollbar(
              controller: _scroll,
              child: CustomScrollView(controller: _scroll, slivers: [
                SliverPadding(
                  padding: EdgeInsetsDirectional.fromSTEB(inset - 8, top, right, 12),
                  sliver: SliverToBoxAdapter(
                    child: Align(alignment: AlignmentDirectional.centerStart, child: BackLink(onTap: () => Navigator.of(context).maybePop())),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 28),
                  sliver: SliverToBoxAdapter(
                    child: Flex(
                      direction: phone ? Axis.vertical : Axis.horizontal,
                      crossAxisAlignment: phone ? CrossAxisAlignment.center : CrossAxisAlignment.end,
                      children: [
                        FadeSlideIn(
                          child: Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Artwork(url: cover, size: phone ? 200 : 232, radius: 12),
                          ),
                        ),
                        SizedBox(width: 28, height: phone ? 20 : 0),
                        Flexible(
                          fit: phone ? FlexFit.loose : FlexFit.tight,
                          child: FadeSlideIn(
                            delay: const Duration(milliseconds: 60),
                            offset: 12,
                            child: Column(
                              crossAxisAlignment: phone ? CrossAxisAlignment.center : CrossAxisAlignment.start,
                              children: [
                                Text(tr(widget.kind),
                                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: tracking(1.2), color: VyseColors.accent)),
                                const SizedBox(height: 8),
                                ownText(c?.title ?? widget.title ?? '',
                                    textAlign: phone ? TextAlign.center : TextAlign.start,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: phone ? 26 : 40, fontWeight: FontWeight.w800, letterSpacing: tracking(-1.2), height: leading(1.05))),
                                if (c != null) ...[
                                  const SizedBox(height: 10),
                                  Pressable(
                                    onTap: c.artist == null ? null : () => openArtist(context, c.artist!.$1, c.artist!.$2),
                                    builder: (context, hovered, _) => ownText(
                                      [
                                        if (c.subtitle.isNotEmpty) c.subtitle,
                                        trn(c.tracks.length, '{n} tracks', '{n} tracks'),
                                        if (total > 0) fmtRuntime((total / 60).round()),
                                      ].join('  ·  '),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: phone ? TextAlign.center : TextAlign.start,
                                      style: TextStyle(fontSize: 13, color: hovered ? VyseColors.text : VyseColors.textSoft),
                                    ),
                                  ),
                                  const SizedBox(height: 18),
                                  Wrap(spacing: 10, runSpacing: 10, children: [
                                    PillButton(
                                      primary: true,
                                      icon: Icons.play_arrow_rounded,
                                      label: tr('Play'),
                                      onTap: () => playTracks(c.tracks),
                                    ),
                                    PillButton(
                                      icon: Icons.shuffle_rounded,
                                      label: tr('Shuffle'),
                                      onTap: () => playTracks(c.tracks, shuffled: true),
                                    ),
                                  ]),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (snap.hasError)
                  SliverToBoxAdapter(
                    child: EmptyState(
                      icon: Icons.wifi_off_rounded,
                      title: tr("Couldn't load this ${widget.kind.toLowerCase()}"),
                      body: tr('Check your connection and try again.'),
                      action: (tr('Retry'), () => setState(() { _future = widget.load(); })),
                    ),
                  )
                else if (c == null)
                  SliverPadding(padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 0), sliver: const SliverToBoxAdapter(child: _TrackSkeleton()))
                else
                  SliverPadding(
                    padding: EdgeInsetsDirectional.fromSTEB(inset - 10, 0, right - 10, 0),
                    sliver: SliverList.builder(
                      itemCount: c.tracks.length,
                      itemBuilder: (_, i) => TrackRow(
                        track: c.tracks[i],
                        queue: c.tracks,
                        index: i,
                        showNumber: widget.kind == 'Album',
                        showArt: widget.kind != 'Album',
                      ),
                    ),
                  ),
                SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
              ]),
            ),
          ]),
        );
      },
    );
  }
}

/// Artist: round portrait, top tracks, albums, related artists.
class MusicArtistPage extends StatefulWidget {
  const MusicArtistPage({super.key, required this.id, required this.name});
  final String id;
  final String name;

  @override
  State<MusicArtistPage> createState() => _MusicArtistPageState();
}

class _MusicArtistPageState extends State<MusicArtistPage> {
  final _scroll = ScrollController();
  late Future<MusicArtistDetails?> _future = MusicService.instance.fetchArtistDetails(widget.id);
  bool _allTracks = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 30);
    final tileW = phone ? 140.0 : 170.0;

    return FutureBuilder<MusicArtistDetails?>(
      future: _future,
      builder: (context, snap) {
        final d = snap.data;
        final a = d?.artist;
        final tracks = d?.topTracks ?? const <MusicTrack>[];
        return Material(
          color: Ambient.base(context),
          child: Stack(children: [
            Positioned.fill(child: LitBy(art: a?.pictureUrl, child: const SizedBox.expand())),
            PageScrollbar(
              controller: _scroll,
              child: CustomScrollView(controller: _scroll, slivers: [
                SliverPadding(
                  padding: EdgeInsetsDirectional.fromSTEB(inset - 8, top, right, 12),
                  sliver: SliverToBoxAdapter(
                    child: Align(alignment: AlignmentDirectional.centerStart, child: BackLink(onTap: () => Navigator.of(context).maybePop())),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 26),
                  sliver: SliverToBoxAdapter(
                    child: Row(children: [
                      FadeSlideIn(
                        child: Container(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                          ),
                          child: Artwork(url: a?.pictureUrl, size: phone ? 110 : 190, circle: true),
                        ),
                      ),
                      const SizedBox(width: 24),
                      Expanded(
                        child: FadeSlideIn(
                          delay: const Duration(milliseconds: 60),
                          offset: 12,
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(tr('ARTIST'),
                                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: tracking(1.2), color: VyseColors.accent)),
                            const SizedBox(height: 6),
                            ownText(a?.name ?? widget.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: phone ? 28 : 46, fontWeight: FontWeight.w800, letterSpacing: tracking(-1.4), height: leading(1.02))),
                            if (a != null && a.fanCount > 0) ...[
                              const SizedBox(height: 8),
                              Text(trn(a.fanCount, '{n} fans', '{n} fans', {'n': fmtThousands(a.fanCount)}), style: TextStyle(fontSize: 13, color: VyseColors.textSoft)),
                            ],
                            if (tracks.isNotEmpty) ...[
                              const SizedBox(height: 16),
                              Wrap(spacing: 10, runSpacing: 10, children: [
                                PillButton(
                                  primary: true,
                                  icon: Icons.play_arrow_rounded,
                                  label: tr('Play'),
                                  onTap: () => playTracks(tracks),
                                ),
                                PillButton(
                                  icon: Icons.shuffle_rounded,
                                  label: tr('Shuffle'),
                                  onTap: () => playTracks(tracks, shuffled: true),
                                ),
                              ]),
                            ],
                          ]),
                        ),
                      ),
                    ]),
                  ),
                ),
                if (snap.hasError || (snap.connectionState == ConnectionState.done && d == null))
                  SliverToBoxAdapter(
                    child: EmptyState(
                      icon: Icons.wifi_off_rounded,
                      title: tr("Couldn't load this artist"),
                      body: tr('Check your connection and try again.'),
                      action: (tr('Retry'), () => setState(() { _future = MusicService.instance.fetchArtistDetails(widget.id); })),
                    ),
                  )
                else if (d == null)
                  SliverPadding(padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 0), sliver: const SliverToBoxAdapter(child: _TrackSkeleton()))
                else ...[
                  if (tracks.isNotEmpty) ...[
                    SliverToBoxAdapter(child: ShelfHeader(title: tr('Popular'))),
                    SliverPadding(
                      padding: EdgeInsetsDirectional.fromSTEB(inset - 10, 0, right - 10, 0),
                      sliver: SliverList.builder(
                        itemCount: _allTracks ? tracks.length : tracks.length.clamp(0, 5),
                        itemBuilder: (_, i) => TrackRow(track: tracks[i], queue: tracks, index: i, showNumber: true),
                      ),
                    ),
                    if (tracks.length > 5)
                      SliverPadding(
                        padding: EdgeInsetsDirectional.fromSTEB(inset, 6, right, 0),
                        sliver: SliverToBoxAdapter(
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: TextButton(
                              onPressed: () => setState(() => _allTracks = !_allTracks),
                              child: ownText(_allTracks ? tr('Show less') : tr('Show all {n}', {'n': tracks.length})),
                            ),
                          ),
                        ),
                      ),
                    const SliverToBoxAdapter(child: SizedBox(height: 22)),
                  ],
                  if (d.albums.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Shelf<MusicAlbum>(
                        title: tr('Discography'),
                        load: () async => d.albums,
                        itemWidth: tileW,
                        itemHeight: tileW + 44,
                        maxItems: 50,
                        itemBuilder: (context, al, _) => albumTile(context, al, artist: a?.name ?? widget.name),
                      ),
                    ),
                  if (d.relatedArtists.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Shelf<MusicArtist>(
                        title: tr('Fans also like'),
                        load: () async => d.relatedArtists,
                        itemWidth: phone ? 110 : 140,
                        itemHeight: (phone ? 110 : 140) + 44,
                        itemBuilder: (_, ar, _) => ArtistTile(artist: ar),
                      ),
                    ),
                ],
                SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
              ]),
            ),
          ]),
        );
      },
    );
  }
}

/// [artist] stands in when the album doesn't carry one (Deezer often says "Unknown Artist").
Widget albumTile(BuildContext context, MusicAlbum a, {String? artist}) => CoverTile(
      title: a.title,
      subtitle: [
        if (artist != null && (a.artistName.isEmpty || a.artistName == 'Unknown Artist')) artist else a.artistName,
        if (a.releaseDate.length >= 4) a.releaseDate.substring(0, 4),
      ].join(' · '),
      cover: a.coverUrl,
      onTap: () => openAlbum(context, a.id, title: a.title, cover: a.coverUrl),
      onPlay: () => playSongs(() async {
        final d = await MusicService.instance.fetchAlbumDetails(a.id);
        if (d != null) unawaited(MusicPlayer.instance.playQueue(d.tracks));
      }),
    );

Widget playlistTile(BuildContext context, MusicPlaylist p) => CoverTile(
      title: p.title,
      subtitle: [if (p.creatorName.isNotEmpty) p.creatorName, trn(p.trackCount, '{n} tracks', '{n} tracks')].join(' · '),
      cover: p.coverUrl,
      onTap: () => openPlaylist(context, p.id, title: p.title, cover: p.coverUrl),
      onPlay: () => playSongs(() async {
        final d = await MusicService.instance.fetchPlaylistDetails(p.id);
        if (d != null) unawaited(MusicPlayer.instance.playQueue(d.tracks));
      }),
    );


class _TrackSkeleton extends StatelessWidget {
  const _TrackSkeleton();

  @override
  Widget build(BuildContext context) => Shimmer(
        child: Column(children: [
          for (var i = 0; i < 8; i++)
            const Padding(padding: EdgeInsets.only(bottom: 8), child: SkeletonBox(width: double.infinity, height: 50, radius: 10)),
        ]),
      );
}
