import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/accent.dart';
import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../data/music/music_downloads.dart';
import '../../data/music/music_library.dart';
import '../../data/music/yt_music.dart';
import '../../data/music/music_player.dart';
import '../../models/music/music_track.dart';
import '../../widgets/common.dart';
import '../../widgets/media_rows.dart';
import '../../widgets/music_widgets.dart';
import '../../widgets/section_chrome.dart';
import '../../widgets/track_selection.dart';
import 'music_detail_pages.dart' show playSongs, playTracks;
import 'music_ui.dart';
import '../../widgets/liquid.dart';
import '../../core/look.dart';

// ───────────────────────── opening pages ─────────────────────────

Future<void> _queueMusicDownload(BuildContext context, List<MusicTrack> tracks) async {
  if (tracks.isEmpty) return;
  final added = await MusicDownloads.downloadTracks(tracks);
  if (!context.mounted) return;
  showToast(
    context,
    ownText(added == 0 ? tr('All songs already in Downloads') : trn(added, 'Queued {n} song for offline', 'Queued {n} songs for offline')),
    icon: Icons.download_rounded,
  );
}

Future<void> openYtArtist(BuildContext context, String id, {String? name, String? art}) =>
    Navigator.of(context).push(ShellRoute(child: YtArtistPage(id: id, name: name, art: art)));

Future<void> openYtAlbum(BuildContext context, String id, {String? title, String? art}) =>
    Navigator.of(context).push(ShellRoute(child: YtAlbumPage(id: id, title: title, art: art)));

Future<void> openYtPlaylist(BuildContext context, String id, {String? title, String? art}) =>
    Navigator.of(context).push(ShellRoute(child: YtPlaylistPage(id: id, title: title, art: art)));

Future<void> openYtPodcast(BuildContext context, String id, {String? title, String? art}) =>
    Navigator.of(context).push(ShellRoute(child: YtPodcastPage(id: id, title: title, art: art)));

Future<void> openMusicPodcasts(BuildContext context) => Navigator.of(context).push(ShellRoute(child: const MusicPodcastsPage()));

Future<void> openMyPlaylist(BuildContext context, String id) => Navigator.of(context).push(ShellRoute(child: MyPlaylistPage(id: id)));

/// Someone else's playlist (from their Party profile): play it, or keep a copy.
Future<void> openOthersPlaylist(BuildContext context, MyPlaylist p) => Navigator.of(context).push(ShellRoute(child: MyPlaylistPage(id: p.id, other: p)));

Future<void> openLikedSongs(BuildContext context, {List<LikedSong>? of, String? owner}) =>
    Navigator.of(context).push(ShellRoute(child: LikedSongsPage(others: of, owner: owner)));

Future<void> openMusicLibrary(BuildContext context) => Navigator.of(context).push(ShellRoute(child: const MusicLibraryPage()));
Future<void> openMusicBrowse(BuildContext context, {int tab = 0}) => Navigator.of(context).push(ShellRoute(child: MusicBrowsePage(tab: tab)));
Future<void> openMusicHistory(BuildContext context) => Navigator.of(context).push(ShellRoute(child: const MusicHistoryPage()));
Future<void> openMood(BuildContext context, YtMood m) => Navigator.of(context).push(ShellRoute(child: MoodPage(mood: m)));

// ───────────────────────── artist ─────────────────────────

class YtArtistPage extends StatefulWidget {
  const YtArtistPage({super.key, required this.id, this.name, this.art});
  final String id;
  final String? name;
  final String? art;

  @override
  State<YtArtistPage> createState() => _YtArtistPageState();
}

class _YtArtistPageState extends State<YtArtistPage> {
  late Future<YtArtist> _future = YtMusic.instance.artist(widget.id);
  bool _allSongs = false;
  bool _about = false;
  String _releases = 'all';

  Future<void> _shuffle(YtArtist a) => playSongs(() async {
        final id = a.allSongsId;
        if (id != null) {
          final p = await YtMusic.instance.playlist(id, limit: 200);
          await MusicPlayer.instance.playQueue(ytTracks(p.tracks), shuffled: true);
        } else {
          await MusicPlayer.instance.playQueue(ytTracks(a.songs), shuffled: true);
        }
      });

  @override
  Widget build(BuildContext context) => FutureBuilder<YtArtist>(
    future: _future,
    builder: (context, snap) {
      final a = snap.data;
      final art = sizedArt(a?.thumb ?? widget.art, 600);
      return MusicPageFrame(
        art: art,
        slivers: (context, _) => [
          SliverToBoxAdapter(
            child: MusicHero(
              round: true,
              art: Artwork(url: art, circle: true),
              kind: 'Artist',
              title: a?.name ?? widget.name ?? '',
              lines: [
                if (a != null) MetaLine(parts: [(a.subscribers ?? '', null), (a.listeners ?? '', null)]),
              ],
              actions: a == null
                  ? const []
                  : [
                      PillButton(primary: true, icon: Icons.play_arrow_rounded, label: tr('Play'), onTap: () => playTracks(ytTracks(a.songs))),
                      PillButton(icon: Icons.shuffle_rounded, label: tr('Shuffle'), onTap: () => _shuffle(a)),
                      if (a.songs.isNotEmpty) PillButton(icon: Icons.sensors_rounded, label: tr('Radio'), onTap: () => playSongs(() => MusicPlayer.instance.startRadio(ytTrack(a.songs.first)))),
                      ListenableBuilder(
                        listenable: MusicLibrary.changes,
                        builder: (context, _) {
                          final on = MusicLibrary.follows(a.id);
                          return PillButton(
                            icon: on ? Icons.how_to_reg_rounded : Icons.person_add_alt_1_rounded,
                            label: on ? tr('Following') : tr('Follow'),
                            onTap: () => MusicLibrary.toggleArtist(a.id, a.name, subtitle: a.subscribers ?? '', thumb: a.thumb),
                          );
                        },
                      ),
                    ],
            ),
          ),
          if (snap.hasError)
            SliverToBoxAdapter(
              child: EmptyState(
                icon: Icons.wifi_off_rounded,
                title: tr("Couldn't load this artist"),
                body: tr('Check your connection and try again.'),
                action: (tr('Retry'), () => setState(() => _future = YtMusic.instance.artist(widget.id))),
              ),
            )
          else if (a == null)
            const SliverToBoxAdapter(child: RowsSkeleton(rows: 6))
          else ...[
            if (a.songs.isNotEmpty) ...[
              SliverToBoxAdapter(child: ShelfHeader(title: tr('Popular'))),
              SliverPadding(
                padding: EdgeInsetsDirectional.fromSTEB(Layout.inset(context) - 10, 0, pageRight(context) - 10, 0),
                sliver: SliverList.builder(
                  itemCount: _allSongs ? a.songs.length : a.songs.length.clamp(0, 5),
                  itemBuilder: (context, i) => _NumberedSong(item: a.songs[i], queue: a.songs, index: i),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(Layout.inset(context), 6, pageRight(context), 24),
                  child: Wrap(spacing: 10, children: [
                    if (a.songs.length > 5)
                      _TextLink(label: _allSongs ? tr('Show less') : tr('Show more'), onTap: () => setState(() => _allSongs = !_allSongs)),
                    if (a.allSongsId != null) _TextLink(label: tr('All songs'), onTap: () => openYtPlaylist(context, a.allSongsId!, title: tr('{name}: all songs', {'name': a.name}), art: a.thumb)),
                  ]),
                ),
              ),
            ],
            ..._releasesSlivers(a),
            for (final s in a.shelves.where((s) => !_isRelease(s.title))) SliverToBoxAdapter(child: YtShelfView(shelf: s)),
            if (a.description.isNotEmpty) ...[
              SliverToBoxAdapter(child: ShelfHeader(title: tr('About'))),
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(Layout.inset(context), 0, pageRight(context), 20),
                  child: Pressable(
                    onTap: () => setState(() => _about = !_about),
                    builder: (context, hovered, _) => Container(
                      padding: const EdgeInsets.all(18),
                      decoration: Look.box(
                        borderRadius: BorderRadius.circular(18),
                        color: VyseColors.ink.withValues(alpha: hovered ? .07 : .045),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        if (a.listeners != null) ownText(a.listeners!, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                        if (a.listeners != null) const SizedBox(height: 8),
                        ownText(a.description, maxLines: _about ? null : 4, overflow: _about ? null : TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, height: 1.5, color: VyseColors.textSoft)),
                        const SizedBox(height: 6),
                        ownText(_about ? tr('Show less') : tr('Read more'), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: accentOf(context))),
                      ]),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ],
      );
    },
  );

  static bool _isRelease(String t) => t == 'Albums' || t.startsWith('Singles');

  List<Widget> _releasesSlivers(YtArtist a) {
    final albums = a.shelves.where((s) => s.title == 'Albums').expand((s) => s.items).toList();
    final singles = a.shelves.where((s) => s.title.startsWith('Singles')).expand((s) => s.items).toList();
    if (albums.isEmpty && singles.isEmpty) return const [];
    final shown = switch (_releases) {
      'albums' => albums,
      'singles' => singles,
      _ => [...albums, ...singles],
    };
    final w = musicTileW(context);
    return [
      SliverToBoxAdapter(
        child: ShelfHeader(
          title: tr('Releases'),
          titleWidget: Row(children: [
            Text(tr('Releases'), style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, letterSpacing: tracking(-.4))),
            const SizedBox(width: 18),
            MusicChips<String>(
              value: _releases,
              options: [('all', tr('All')), if (albums.isNotEmpty) ('albums', tr('Albums')), if (singles.isNotEmpty) ('singles', tr('Singles & EPs'))],
              onChanged: (v) => setState(() => _releases = v),
            ),
          ]),
        ),
      ),
      SliverToBoxAdapter(
        child: Shelf<YtItem>(
          key: ValueKey('rel/$_releases'),
          title: '',
          titleWidget: const SizedBox.shrink(),
          load: () async => shown,
          maxItems: 40,
          itemWidth: w,
          itemHeight: w + 46,
          itemBuilder: (context, i, _) => YtCard(item: i),
        ),
      ),
    ];
  }
}

class _TextLink extends StatelessWidget {
  const _TextLink({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, _) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: ownText(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: hovered ? accentOf(context) : VyseColors.textDim)),
    ),
  );
}

/// A top song: its rank, cover, title, plays and a heart.
class _NumberedSong extends StatelessWidget {
  const _NumberedSong({required this.item, required this.queue, required this.index});
  final YtItem item;
  final List<YtItem> queue;
  final int index;

  @override
  Widget build(BuildContext context) {
    final tracks = ytTracks(queue);
    final t = ytTrack(item);
    return Row(children: [
      SizedBox(width: 30, child: ownText('${index + 1}', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: VyseColors.textFaint, fontWeight: FontWeight.w700))),
      Expanded(child: TrackRow(track: t, queue: tracks, index: index)),
      if (item.plays != null && !Layout.isPhone(context))
        SizedBox(
          width: 110,
          child: ownText(item.plays!.replaceAll(' plays', ''), textAlign: TextAlign.end, style: TextStyle(fontSize: 12, color: VyseColors.textFaint)),
        ),
    ]);
  }
}

// ───────────────────────── album ─────────────────────────

class YtAlbumPage extends StatefulWidget {
  const YtAlbumPage({super.key, required this.id, this.title, this.art});
  final String id;
  final String? title;
  final String? art;

  @override
  State<YtAlbumPage> createState() => _YtAlbumPageState();
}

class _YtAlbumPageState extends State<YtAlbumPage> {
  late Future<YtAlbum> _future = YtMusic.instance.album(widget.id);

  @override
  Widget build(BuildContext context) => FutureBuilder<YtAlbum>(
    future: _future,
    builder: (context, snap) {
      final a = snap.data;
      final art = sizedArt(a?.thumb ?? widget.art, 600);
      final tracks = a == null ? const <MusicTrack>[] : ytTracks(a.tracks);
      return MusicPageFrame(
        art: art,
        slivers: (context, _) => [
          SliverToBoxAdapter(
            child: MusicHero(
              art: NetImage(url: art, fallback: Icons.album_rounded),
              kind: a?.type ?? 'Album',
              title: a?.title ?? widget.title ?? '',
              lines: [
                if (a != null)
                  MetaLine(parts: [
                    for (final r in a.artists) (r.name, r.id.isEmpty ? null : () => openYtArtist(context, r.id, name: r.name)),
                    (a.year ?? '', null),
                    (a.info.replaceAll(' • ', ' · '), null),
                  ]),
              ],
              actions: a == null
                  ? const []
                  : [
                      PillButton(primary: true, icon: Icons.play_arrow_rounded, label: tr('Play'), onTap: () => playTracks(tracks)),
                      PillButton(icon: Icons.shuffle_rounded, label: tr('Shuffle'), onTap: () => playTracks(tracks, shuffled: true)),
                      ListenableBuilder(
                        listenable: MusicLibrary.changes,
                        builder: (context, _) {
                          final on = MusicLibrary.hasAlbum(a.id);
                          return RoundAction(
                            icon: on ? Icons.library_add_check_rounded : Icons.library_add_rounded,
                            tooltip: on ? tr('Remove from your library') : tr('Save to your library'),
                            on: on,
                            onTap: () => MusicLibrary.toggleAlbum(a.id, a.title, subtitle: [a.type, a.artists.map((r) => r.name).join(', '), ?a.year].join(' · '), thumb: a.thumb),
                          );
                        },
                      ),
                      RoundAction(icon: Icons.playlist_add_rounded, tooltip: tr('Add all to a playlist'), onTap: () => showAddToPlaylist(context, tracks)),
                      RoundAction(icon: Icons.download_for_offline_outlined, tooltip: tr('Download album for offline'), onTap: () => _queueMusicDownload(context, tracks)),
                    ],
            ),
          ),
          if (snap.hasError)
            SliverToBoxAdapter(
              child: EmptyState(
                icon: Icons.wifi_off_rounded,
                title: tr("Couldn't load this album"),
                body: tr('Check your connection and try again.'),
                action: (tr('Retry'), () => setState(() => _future = YtMusic.instance.album(widget.id))),
              ),
            )
          else if (a == null)
            const SliverToBoxAdapter(child: RowsSkeleton())
          else ...[
            SliverPadding(
              padding: EdgeInsetsDirectional.fromSTEB(Layout.inset(context) - 10, 0, pageRight(context) - 10, 20),
              sliver: SliverList.builder(
                itemCount: tracks.length,
                itemBuilder: (context, i) => TrackRow(track: tracks[i], queue: tracks, index: i, showNumber: true, showArt: false),
              ),
            ),
            if (a.description.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(Layout.inset(context), 0, pageRight(context), 20),
                  child: ownText(a.description, maxLines: 6, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, height: 1.5, color: VyseColors.textDim)),
                ),
              ),
            for (final s in a.more) SliverToBoxAdapter(child: YtShelfView(shelf: s)),
          ],
        ],
      );
    },
  );
}

class YtPodcastPage extends StatefulWidget {
  const YtPodcastPage({super.key, required this.id, this.title, this.art});
  final String id;
  final String? title;
  final String? art;

  @override
  State<YtPodcastPage> createState() => _YtPodcastPageState();
}

class _YtPodcastPageState extends State<YtPodcastPage> {
  late Future<YtPodcast> _future = YtMusic.instance.podcast(widget.id);
  final _filter = TextEditingController();

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<YtPodcast>(
    future: _future,
    builder: (context, snap) {
      final p = snap.data;
      final art = sizedArt(p?.thumb ?? widget.art, 600);
      final tracks = p == null ? const <MusicTrack>[] : ytTracks(p.episodes);
      return MusicPageFrame(
        art: art,
        slivers: (context, _) => [
          SliverToBoxAdapter(
            child: MusicHero(
              art: NetImage(url: art, fallback: Icons.podcasts_rounded),
              kind: 'Podcast',
              title: p?.title ?? widget.title ?? '',
              lines: [
                if (p != null)
                  MetaLine(parts: [
                    for (final h in p.hosts) (h.name, h.id.isEmpty ? null : () => openYtArtist(context, h.id, name: h.name)),
                    if (p.subtitle.isNotEmpty) (p.subtitle.replaceAll(' • ', ' · '), null),
                    if (p.episodes.isNotEmpty) ('${p.episodes.length} episodes', null),
                  ]),
                if (p != null && p.description.isNotEmpty)
                  Text(p.description, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: VyseColors.textDim)),
              ],
              actions: p == null
                  ? const []
                  : [
                      PillButton(primary: true, icon: Icons.play_arrow_rounded, label: tr('Play'), onTap: tracks.isEmpty ? () {} : () => playTracks(tracks)),
                      PillButton(icon: Icons.shuffle_rounded, label: tr('Shuffle'), onTap: tracks.isEmpty ? () {} : () => playTracks(tracks, shuffled: true)),
                      RoundAction(icon: Icons.playlist_add_rounded, tooltip: tr('Add episodes to a playlist'), onTap: () => showAddToPlaylist(context, tracks)),
                      RoundAction(icon: Icons.download_for_offline_outlined, tooltip: tr('Download episodes for offline'), onTap: () => _queueMusicDownload(context, tracks)),
                      SelectSongsAction(tracks: tracks),
                    ],
            ),
          ),
          if (snap.hasError)
            SliverToBoxAdapter(
              child: EmptyState(
                icon: Icons.wifi_off_rounded,
                title: tr("Couldn't load this podcast"),
                body: tr('Check your connection and try again.'),
                action: (tr('Retry'), () => setState(() => _future = YtMusic.instance.podcast(widget.id))),
              ),
            )
          else if (p == null)
            const SliverToBoxAdapter(child: RowsSkeleton())
          else if (tracks.isEmpty)
            SliverToBoxAdapter(child: EmptyState(icon: Icons.podcasts_rounded, title: tr('No episodes available'), body: tr('This show has no playable episodes right now.')))
          else
            ..._trackSlivers(context, tracks, _filter, () => setState(() {})),
        ],
      );
    },
  );
}

class MusicPodcastsPage extends StatefulWidget {
  const MusicPodcastsPage({super.key});

  @override
  State<MusicPodcastsPage> createState() => _MusicPodcastsPageState();
}

class _MusicPodcastsPageState extends State<MusicPodcastsPage> {
  final _search = TextEditingController();
  Timer? _debounce;
  String _query = '';
  late Future<List<YtShelf>> _hub = _loadHub();

  static Future<List<YtShelf>> _loadHub() {
    final f = YtMusic.instance.podcastsHub();
    f.then((_) {}, onError: (Object _) {}).ignore();
    return f;
  }
  Future<({List<YtItem> shows, List<YtItem> episodes})>? _searchFuture;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onChanged(String raw) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 420), () {
      final q = raw.trim();
      if (q == _query) return;
      setState(() {
        _query = q;
        _searchFuture = q.isEmpty
            ? null
            : Future.wait([
                YtMusic.instance.searchOnly(q, YtKind.podcast),
                YtMusic.instance.searchOnly(q, YtKind.episode),
              ]).then((res) => (shows: res[0], episodes: res[1]));
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final inset = Layout.inset(context);
    final right = pageRight(context);
    return MusicPageFrame(
      art: null,
      slivers: (context, _) => [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(inset, 0, right, 16),
          sliver: SliverToBoxAdapter(child: MusicTitle(title: tr('Podcasts'), subtitle: tr('Shows and episodes from YouTube Music'))),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(inset, 0, right, 20),
          sliver: SliverToBoxAdapter(
            child: Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: _FilterBox(controller: _search, onChanged: () => _onChanged(_search.text), hint: tr('Search podcasts or episodes…')),
              ),
            ),
          ),
        ),
        if (_query.isNotEmpty)
          SliverToBoxAdapter(
            child: FutureBuilder<({List<YtItem> shows, List<YtItem> episodes})>(
              future: _searchFuture,
              builder: (context, snap) {
                if (snap.hasError) return EmptyState(icon: Icons.wifi_off_rounded, title: tr("Couldn't search podcasts"), body: tr('Check your connection and try again.'));
                final data = snap.data;
                if (data == null) return const RowsSkeleton(rows: 5);
                if (data.shows.isEmpty && data.episodes.isEmpty) {
                  return EmptyState(icon: Icons.search_off_rounded, title: tr('No podcasts for "{q}"', {'q': _query}), body: tr('Try another host, show title, or topic.'));
                }
                final eps = ytTracks(data.episodes);
                return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (data.shows.isNotEmpty) YtShelfView(shelf: YtShelf(title: tr('Shows'), items: data.shows)),
                  if (eps.isNotEmpty) ...[
                    ShelfHeader(title: tr('Episodes')),
                    Padding(
                      padding: EdgeInsets.fromLTRB(inset - 10, 0, right - 10, 20),
                      child: Column(children: [for (var i = 0; i < eps.length; i++) TrackRow(track: eps[i], queue: eps, index: i)]),
                    ),
                  ],
                ]);
              },
            ),
          )
        else
          SliverToBoxAdapter(
            child: FutureBuilder<List<YtShelf>>(
              future: _hub,
              builder: (context, snap) {
                if (snap.hasError) {
                  return EmptyState(
                    icon: Icons.wifi_off_rounded,
                    title: tr("Couldn't load podcasts"),
                    body: tr('Check your connection and try again.'),
                    action: (tr('Retry'), () => setState(() => _hub = _loadHub())),
                  );
                }
                final shelves = snap.data;
                if (shelves == null) return const RowsSkeleton(rows: 5);
                return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final s in shelves) YtShelfView(shelf: s)]);
              },
            ),
          ),
      ],
    );
  }
}

// ───────────────────────── YouTube Music playlist ─────────────────────────

class YtPlaylistPage extends StatefulWidget {
  const YtPlaylistPage({super.key, required this.id, this.title, this.art});
  final String id;
  final String? title;
  final String? art;

  @override
  State<YtPlaylistPage> createState() => _YtPlaylistPageState();
}

class _YtPlaylistPageState extends State<YtPlaylistPage> {
  late Future<YtPlaylist> _future = _load();
  final _filter = TextEditingController();

  Future<YtPlaylist> _load() async {
    // radio mixes (RD…) only open as a queue
    if (widget.id.startsWith('RD')) {
      final items = await YtMusic.instance.watchPlaylist(widget.id);
      return YtPlaylist(id: widget.id, title: widget.title ?? tr('Mix'), thumb: widget.art, info: songCount(items.length), tracks: items);
    }
    return YtMusic.instance.playlist(widget.id);
  }

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<YtPlaylist>(
    future: _future,
    builder: (context, snap) {
      final p = snap.data;
      final art = sizedArt(p?.thumb ?? widget.art, 600);
      final tracks = p == null ? const <MusicTrack>[] : ytTracks(p.tracks);
      return MusicPageFrame(
        art: art,
        slivers: (context, _) => [
          SliverToBoxAdapter(
            child: MusicHero(
              art: NetImage(url: art, fallback: Icons.queue_music_rounded),
              kind: 'Playlist',
              title: p?.title ?? widget.title ?? '',
              lines: [
                if (p != null) MetaLine(parts: [(p.author, null), (p.info.replaceAll(' • ', ' · '), null)]),
                if (p != null && p.description.isNotEmpty)
                  ownText(p.description, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: VyseColors.textDim)),
              ],
              actions: p == null
                  ? const []
                  : [
                      PillButton(primary: true, icon: Icons.play_arrow_rounded, label: tr('Play'), onTap: () => playTracks(tracks)),
                      PillButton(icon: Icons.shuffle_rounded, label: tr('Shuffle'), onTap: () => playTracks(tracks, shuffled: true)),
                      if (!widget.id.startsWith('RD'))
                        ListenableBuilder(
                          listenable: MusicLibrary.changes,
                          builder: (context, _) {
                            final on = MusicLibrary.hasSavedPlaylist(p.id);
                            return RoundAction(
                              icon: on ? Icons.library_add_check_rounded : Icons.library_add_rounded,
                              tooltip: on ? tr('Remove from your library') : tr('Save to your library'),
                              on: on,
                              onTap: () => MusicLibrary.toggleSavedPlaylist(p.id, p.title, subtitle: p.author.isNotEmpty ? p.author : songCount(tracks.length), thumb: p.thumb),
                            );
                          },
                        ),
                      RoundAction(
                        icon: Icons.copy_all_rounded,
                        tooltip: tr('Copy into a playlist of yours'),
                        onTap: () async {
                          final id = MusicLibrary.createPlaylist(p.title, description: p.description, tracks: tracks);
                          showToast(context, Text(tr('Copied to your playlists: {title}', {'title': p.title}), maxLines: 1, overflow: TextOverflow.ellipsis), icon: Icons.playlist_add_check_rounded);
                          await openMyPlaylist(context, id);
                        },
                      ),
                      RoundAction(icon: Icons.download_for_offline_outlined, tooltip: tr('Download playlist for offline'), onTap: () => _queueMusicDownload(context, tracks)),
                      SelectSongsAction(tracks: tracks),
                    ],
            ),
          ),
          if (snap.hasError)
            SliverToBoxAdapter(
              child: EmptyState(
                icon: Icons.wifi_off_rounded,
                title: tr("Couldn't load this playlist"),
                body: tr('Check your connection and try again.'),
                action: (tr('Retry'), () => setState(() => _future = _load())),
              ),
            )
          else if (p == null)
            const SliverToBoxAdapter(child: RowsSkeleton())
          else
            ..._trackSlivers(context, tracks, _filter, () => setState(() {})),
        ],
      );
    },
  );
}

/// A filter box (for long lists), then the songs.
List<Widget> _trackSlivers(BuildContext context, List<MusicTrack> tracks, TextEditingController filter, VoidCallback changed) {
  final q = filter.text.trim().toLowerCase();
  final shown = q.isEmpty ? tracks : [for (final t in tracks) if ('${t.title} ${t.artist} ${t.album}'.toLowerCase().contains(q)) t];
  return [
    if (tracks.length > 12)
      SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsetsDirectional.fromSTEB(Layout.inset(context), 0, pageRight(context), 12),
          child: Align(alignment: AlignmentDirectional.centerStart, child: _FilterBox(controller: filter, onChanged: changed)),
        ),
      ),
    SliverPadding(
      padding: EdgeInsetsDirectional.fromSTEB(Layout.inset(context) - 10, 0, pageRight(context) - 10, 0),
      sliver: SliverList.builder(itemCount: shown.length, itemBuilder: (context, i) => TrackRow(track: shown[i], queue: shown, index: i)),
    ),
  ];
}

class _FilterBox extends StatelessWidget {
  const _FilterBox({required this.controller, required this.onChanged, String? hint}) : _hint = hint;
  final TextEditingController controller;
  final VoidCallback onChanged;
  final String? _hint;
  String get hint => _hint ?? tr('Filter');

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 260,
    height: 38,
    child: TextField(
      controller: controller,
      onChanged: (_) => onChanged(),
      style: const TextStyle(fontSize: 13),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: VyseColors.textFaint),
        prefixIcon: Icon(Icons.search_rounded, size: 18, color: VyseColors.textFaint),
        filled: true,
        fillColor: VyseColors.ink.withValues(alpha: .06),
        contentPadding: EdgeInsets.zero,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(99), borderSide: BorderSide.none),
      ),
    ),
  );
}

// ───────────────────────── your playlists ─────────────────────────

class MyPlaylistPage extends StatefulWidget {
  const MyPlaylistPage({super.key, required this.id, this.other});
  final String id;

  /// Someone else's, read only.
  final MyPlaylist? other;

  @override
  State<MyPlaylistPage> createState() => _MyPlaylistPageState();
}

class _MyPlaylistPageState extends State<MyPlaylistPage> {
  final _filter = TextEditingController();
  bool _selecting = false;
  final Set<int> _selected = <int>{};

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  void _toggleSelectMode() {
    setState(() {
      _selecting = !_selecting;
      _selected.clear();
    });
  }

  void _toggleIndex(int index) {
    setState(() {
      if (!_selected.add(index)) _selected.remove(index);
    });
  }

  Future<void> _delete(MyPlaylist p) async {
    final ok = await showVyseDialog<bool>(
      context: context,
      builder: (ctx) => VyseAlertDialog(
        backgroundColor: VyseColors.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        title: Text(tr('Delete {name}?', {'name': p.name}), style: const TextStyle(fontWeight: FontWeight.w800)),
        content: Text(tr("It's removed from every device you're signed in on."), style: TextStyle(color: VyseColors.textDim, height: 1.4)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel'), style: TextStyle(color: VyseColors.text))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFFF4D4F), foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Delete'), style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    MusicLibrary.deletePlaylist(p.id);
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: MusicLibrary.playlistsListenable,
    builder: (context, _, _) {
      final other = widget.other;
      final p = other ?? MusicLibrary.playlist(widget.id);
      if (p == null) {
        return const MusicPageFrame(art: null, slivers: _gone);
      }
      final mine = other == null;
      final art = p.cover ?? p.covers.firstOrNull;
      final q = _filter.text.trim().toLowerCase();
      final shown = q.isEmpty ? p.tracks : [for (final t in p.tracks) if ('${t.title} ${t.artist} ${t.album}'.toLowerCase().contains(q)) t];
      return MusicPageFrame(
        art: art,
        slivers: (context, _) => [
          SliverToBoxAdapter(
            child: MusicHero(
              art: PlaylistArt(covers: p.covers, cover: p.cover, radius: 0),
              kind: mine ? (p.public ? 'Public playlist' : 'Private playlist') : 'Playlist',
              title: p.name,
              lines: [
                MetaLine(parts: [
                  if (!mine && p.owner != null) (p.owner!, null),
                  (songCount(p.tracks.length), null),
                  if (p.seconds > 0) (totalTime(p.seconds), null),
                ]),
                if (p.description.isNotEmpty)
                  ownText(p.description, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: VyseColors.textDim)),
              ],
              actions: [
                PillButton(primary: true, icon: Icons.play_arrow_rounded, label: tr('Play'), onTap: p.tracks.isEmpty ? null : () => playTracks(p.tracks)),
                PillButton(icon: Icons.shuffle_rounded, label: tr('Shuffle'), onTap: p.tracks.isEmpty ? null : () => playTracks(p.tracks, shuffled: true)),
                if (p.tracks.isNotEmpty) ...[
                  RoundAction(icon: _selecting ? Icons.close_rounded : Icons.checklist_rounded, tooltip: _selecting ? tr('Done selecting') : tr('Select multiple songs'), onTap: _toggleSelectMode),
                  RoundAction(icon: Icons.download_for_offline_outlined, tooltip: tr('Download playlist for offline'), onTap: () => _queueMusicDownload(context, p.tracks)),
                ],
                if (mine) ...[
                  RoundAction(icon: Icons.edit_rounded, tooltip: tr('Edit'), onTap: () => showPlaylistEditor(context, existing: p)),
                  RoundAction(icon: Icons.delete_outline_rounded, tooltip: tr('Delete'), onTap: () => _delete(p)),
                ] else
                  RoundAction(
                    icon: Icons.copy_all_rounded,
                    tooltip: tr('Keep a copy'),
                    onTap: () {
                      final id = MusicLibrary.createPlaylist(p.name, description: p.description, tracks: p.tracks);
                      showToast(context, Text(tr('Copied to your playlists: {name}', {'name': p.name}), maxLines: 1, overflow: TextOverflow.ellipsis), icon: Icons.playlist_add_check_rounded);
                      openMyPlaylist(context, id);
                    },
                  ),
              ],
            ),
          ),
          if (p.tracks.isEmpty)
            SliverToBoxAdapter(
              child: EmptyState(
                icon: Icons.playlist_add_rounded,
                title: tr('Nothing here yet'),
                body: tr('Add songs from any song’s menu, or from an album or playlist.'),
              ),
            )
          else ...[
            if (_selecting)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(Layout.inset(context), 0, pageRight(context), 12),
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(tr('{count} selected', {'count': _selected.length}), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                      PillButton(
                        icon: _selected.length == shown.length ? Icons.deselect_rounded : Icons.select_all_rounded,
                        label: _selected.length == shown.length ? tr('Clear') : tr('Select all'),
                        onTap: () => setState(() {
                          if (_selected.length == shown.length) {
                            _selected.clear();
                          } else {
                            _selected
                              ..clear()
                              ..addAll([for (var idx = 0; idx < p.tracks.length; idx++) if (shown.contains(p.tracks[idx])) idx]);
                          }
                        }),
                      ),
                      PillButton(
                        icon: Icons.playlist_add_rounded,
                        label: 'Add to playlist',
                        onTap: _selected.isEmpty
                            ? null
                            : () async {
                                final pickedTracks = [for (var idx = 0; idx < p.tracks.length; idx++) if (_selected.contains(idx)) p.tracks[idx]];
                                await showAddToPlaylist(context, pickedTracks);
                              },
                      ),
                      PillButton(
                        icon: Icons.download_rounded,
                        label: 'Download',
                        onTap: _selected.isEmpty
                            ? null
                            : () {
                                final pickedTracks = [for (var idx = 0; idx < p.tracks.length; idx++) if (_selected.contains(idx)) p.tracks[idx]];
                                _queueMusicDownload(context, pickedTracks);
                              },
                      ),
                      if (mine)
                        PillButton(
                          icon: Icons.delete_outline_rounded,
                          label: 'Remove',
                          onTap: _selected.isEmpty
                              ? null
                              : () {
                                  MusicLibrary.removeIndicesFromPlaylist(p.id, Set<int>.of(_selected));
                                  setState(() {
                                    _selected.clear();
                                    _selecting = false;
                                  });
                                },
                        ),
                    ],
                  ),
                ),
              ),
            if (p.tracks.length > 12)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(Layout.inset(context), 0, pageRight(context), 12),
                  child: Align(alignment: AlignmentDirectional.centerStart, child: _FilterBox(controller: _filter, onChanged: () => setState(() {}))),
                ),
              ),
            SliverPadding(
              padding: EdgeInsetsDirectional.fromSTEB(Layout.inset(context) - 10, 0, pageRight(context) - 10, 0),
              sliver: SliverList.builder(
                itemCount: shown.length,
                itemBuilder: (context, i) {
                  final origIdx = p.tracks.indexOf(shown[i]);
                  final isPicked = origIdx >= 0 && _selected.contains(origIdx);
                  return Row(children: [
                    if (_selecting && origIdx >= 0)
                      Pressable(
                        onTap: () => _toggleIndex(origIdx),
                        builder: (context, hovered, _) => Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: Icon(
                            isPicked ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                            size: 20,
                            color: isPicked ? accentOf(context) : (hovered ? VyseColors.text : VyseColors.textDim),
                          ),
                        ),
                      ),
                    Expanded(
                      child: TrackRow(
                        track: shown[i],
                        queue: shown,
                        index: i,
                        onTap: _selecting && origIdx >= 0 ? () => _toggleIndex(origIdx) : null,
                        onRemove: !_selecting && mine && q.isEmpty ? () => MusicLibrary.removeFromPlaylist(p.id, i) : null,
                      ),
                    ),
                    if (!_selecting && mine && q.isEmpty && !Layout.isPhone(context)) ...[
                      _MoveButton(icon: Icons.keyboard_arrow_up_rounded, onTap: i == 0 ? null : () => MusicLibrary.reorderPlaylist(p.id, i, i - 1)),
                      _MoveButton(icon: Icons.keyboard_arrow_down_rounded, onTap: i == shown.length - 1 ? null : () => MusicLibrary.reorderPlaylist(p.id, i, i + 1)),
                    ],
                  ]);
                },
              ),
            ),
          ],
        ],
      );
    },
  );

  static List<Widget> _gone(BuildContext context, ScrollController _) => [
    SliverToBoxAdapter(child: EmptyState(icon: Icons.playlist_remove_rounded, title: tr('This playlist is gone'), body: tr('It was deleted, maybe on another device.'))),
  ];
}

class _MoveButton extends StatelessWidget {
  const _MoveButton({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => IconButton(
    iconSize: 18,
    visualDensity: VisualDensity.compact,
    color: VyseColors.textFaint,
    disabledColor: VyseColors.ink.withValues(alpha: .12),
    onPressed: onTap,
    icon: Icon(icon),
  );
}

// ───────────────────────── liked songs ─────────────────────────

class LikedSongsPage extends StatefulWidget {
  const LikedSongsPage({super.key, this.others, this.owner});

  /// Someone else's liked songs (their profile), read only.
  final List<LikedSong>? others;
  final String? owner;

  @override
  State<LikedSongsPage> createState() => _LikedSongsPageState();
}

class _LikedSongsPageState extends State<LikedSongsPage> {
  final _filter = TextEditingController();

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: MusicLibrary.likesListenable,
    builder: (context, _, _) {
      final likes = widget.others ?? MusicLibrary.likes;
      final tracks = [for (final l in likes) l.track];
      final secs = tracks.fold(0, (s, t) => s + t.durationSeconds);
      return MusicPageFrame(
        art: tracks.firstOrNull?.coverUrl,
        slivers: (context, _) => [
          SliverToBoxAdapter(
            child: MusicHero(
              art: const LikedArt(radius: 0),
              kind: 'Playlist',
              title: widget.owner == null ? tr('Liked songs') : tr('{owner}’s liked songs', {'owner': widget.owner}),
              lines: [
                MetaLine(parts: [(songCount(tracks.length), null), if (secs > 0) (totalTime(secs), null)]),
              ],
              actions: [
                PillButton(primary: true, icon: Icons.play_arrow_rounded, label: tr('Play'), onTap: tracks.isEmpty ? null : () => playTracks(tracks)),
                PillButton(icon: Icons.shuffle_rounded, label: tr('Shuffle'), onTap: tracks.isEmpty ? null : () => playTracks(tracks, shuffled: true)),
                if (tracks.isNotEmpty)
                  RoundAction(icon: Icons.download_for_offline_outlined, tooltip: tr('Download liked songs for offline'), onTap: () => _queueMusicDownload(context, tracks)),
                SelectSongsAction(tracks: tracks),
                if (widget.others != null)
                  RoundAction(
                    icon: Icons.copy_all_rounded,
                    tooltip: tr('Keep them as a playlist'),
                    onTap: () {
                      final id = MusicLibrary.createPlaylist(widget.owner == null ? tr('Their’s likes') : tr('{owner}’s likes', {'owner': widget.owner}), tracks: tracks);
                      openMyPlaylist(context, id);
                    },
                  ),
              ],
            ),
          ),
          if (tracks.isEmpty)
            SliverToBoxAdapter(
              child: EmptyState(icon: Icons.favorite_border_rounded, title: tr('No liked songs yet'), body: tr('Tap the heart on any song and it lands here, on every device.')),
            )
          else
            ..._trackSlivers(context, tracks, _filter, () => setState(() {})),
        ],
      );
    },
  );
}

// ───────────────────────── library ─────────────────────────

enum _Lib { songs, albums, artists, playlists }

class MusicLibraryPage extends StatefulWidget {
  const MusicLibraryPage({super.key});

  @override
  State<MusicLibraryPage> createState() => _MusicLibraryPageState();
}

class _MusicLibraryPageState extends State<MusicLibraryPage> {
  _Lib _tab = _Lib.playlists;
  bool _az = false;
  final _filter = TextEditingController();

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  bool _match(String s) {
    final q = _filter.text.trim().toLowerCase();
    return q.isEmpty || s.toLowerCase().contains(q);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: MusicLibrary.changes,
    builder: (context, _) {
      final likes = MusicLibrary.likes;
      final albums = MusicLibrary.albums;
      final artists = MusicLibrary.artists;
      final mine = MusicLibrary.playlists;
      final saved = MusicLibrary.savedPlaylists;
      final inset = Layout.inset(context);
      final right = pageRight(context);
      final w = musicTileW(context);
      return MusicPageFrame(
        art: null,
        slivers: (context, _) => [
          SliverPadding(
            padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 16),
            sliver: SliverToBoxAdapter(
              child: MusicTitle(
                title: tr('Library'),
                subtitle: tr('What you liked, saved, made and follow. Synced with your account.'),
                trailing: PillButton(icon: Icons.add_rounded, label: tr('New playlist'), onTap: () async {
                  final id = await showPlaylistEditor(context);
                  if (id != null && context.mounted) openMyPlaylist(context, id);
                }),
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 18),
            sliver: SliverToBoxAdapter(
              child: Wrap(spacing: 14, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
                MusicChips<_Lib>(
                  value: _tab,
                  options: [
                    (_Lib.playlists, tr('Playlists {n}', {'n': mine.length + saved.length + 1})),
                    (_Lib.songs, tr('Songs {n}', {'n': likes.length})),
                    (_Lib.albums, tr('Albums {n}', {'n': albums.length})),
                    (_Lib.artists, tr('Artists {n}', {'n': artists.length})),
                  ],
                  onChanged: (v) => setState(() => _tab = v),
                ),
                _FilterBox(controller: _filter, onChanged: () => setState(() {}), hint: tr('Filter library')),
                MusicChips<bool>(value: _az, options: [(false, tr('Recently added')), (true, 'A–Z')], onChanged: (v) => setState(() => _az = v)),
              ]),
            ),
          ),
          ...switch (_tab) {
            _Lib.songs => () {
              var list = [for (final l in likes) if (_match('${l.track.title} ${l.track.artist} ${l.track.album}')) l.track];
              if (_az) list = [...list]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
              if (list.isEmpty) {
                return [SliverToBoxAdapter(child: EmptyState(icon: Icons.favorite_border_rounded, title: tr('No liked songs'), body: tr('Tap the heart on a song to keep it here.')))];
              }
              return [
                SliverPadding(
                  padding: EdgeInsetsDirectional.fromSTEB(inset - 10, 0, right - 10, 0),
                  sliver: SliverList.builder(itemCount: list.length, itemBuilder: (context, i) => TrackRow(track: list[i], queue: list, index: i, showNumber: true)),
                ),
              ];
            }(),
            _Lib.albums => _grid(
              [for (final a in _sorted(albums)) if (_match('${a.title} ${a.subtitle}')) a],
              w,
              (a) => CoverTile(
                title: a.title,
                subtitle: a.subtitle,
                cover: sizedArt(a.thumb, 400),
                onTap: () => openYtAlbum(context, a.id, title: a.title, art: a.thumb),
                onPlay: () => playYtItem(context, YtItem(kind: YtKind.album, id: a.id, title: a.title)),
              ),
              tr('No saved albums'),
              tr('Open an album and tap the save button.'),
            ),
            _Lib.artists => _grid(
              [for (final a in _sorted(artists)) if (_match(a.title)) a],
              Layout.isPhone(context) ? 120 : 150,
              (a) => YtArtistCard(item: YtItem(kind: YtKind.artist, id: a.id, title: a.title, thumb: a.thumb, subtitle: a.subtitle)),
              tr('Not following anyone yet'),
              tr('Follow artists from their page and they show up here.'),
            ),
            _Lib.playlists => _grid(
              [
                null,
                for (final p in _az ? ([...mine]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()))) : mine)
                  if (_match('${p.name} ${p.description}')) p,
                for (final s in _sorted(saved)) if (_match('${s.title} ${s.subtitle}')) s,
              ],
              w,
              (x) => switch (x) {
                MyPlaylist p => _MyPlaylistTile(p: p),
                SavedRef s => CoverTile(
                  title: s.title,
                  subtitle: s.subtitle,
                  cover: sizedArt(s.thumb, 400),
                  onTap: () => openYtPlaylist(context, s.id, title: s.title, art: s.thumb),
                  onPlay: () => playYtItem(context, YtItem(kind: YtKind.playlist, id: s.id, title: s.title)),
                ),
                _ => _LikedTile(count: likes.length),
              },
              '',
              '',
            ),
          },
        ],
      );
    },
  );

  List<SavedRef> _sorted(List<SavedRef> l) => _az ? ([...l]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()))) : l;

  List<Widget> _grid<T>(List<T> items, double w, Widget Function(T) tile, String empty, String body) {
    if (items.isEmpty) return [SliverToBoxAdapter(child: EmptyState(icon: Icons.library_music_outlined, title: empty, body: body))];
    return [
      SliverPadding(
        padding: EdgeInsetsDirectional.fromSTEB(Layout.inset(context), 0, pageRight(context), 0),
        sliver: SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: w + 20, mainAxisSpacing: 18, crossAxisSpacing: 14, childAspectRatio: (w + 20) / (w + 66)),
          itemCount: items.length,
          itemBuilder: (context, i) => FadeSlideIn(delay: Duration(milliseconds: 15 * (i % 20)), offset: 8, child: tile(items[i])),
        ),
      ),
    ];
  }
}

class _MyPlaylistTile extends StatelessWidget {
  const _MyPlaylistTile({required this.p});
  final MyPlaylist p;

  @override
  Widget build(BuildContext context) => _ArtTile(
    art: PlaylistArt(covers: p.covers, cover: p.cover, radius: 0),
    title: p.name,
    subtitle: '${songCount(p.tracks.length)}${p.public ? '' : '  ·  ${tr('Private')}'}',
    onTap: () => openMyPlaylist(context, p.id),
    onPlay: p.tracks.isEmpty ? null : () => playTracks(p.tracks),
  );
}

class _LikedTile extends StatelessWidget {
  const _LikedTile({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) => _ArtTile(
    art: const LikedArt(radius: 0),
    title: tr('Liked songs'),
    subtitle: songCount(count),
    onTap: () => openLikedSongs(context),
    onPlay: count == 0 ? null : () => playTracks([for (final l in MusicLibrary.likes) l.track]),
  );
}

/// A cover tile whose art is a widget (mosaics, the Liked songs heart).
class _ArtTile extends StatelessWidget {
  const _ArtTile({required this.art, required this.title, required this.subtitle, required this.onTap, this.onPlay});
  final Widget art;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Flexible(
      child: AspectRatio(
        aspectRatio: 1,
        child: OutlineCard(
          label: title,
          radius: 10,
          onTap: onTap,
          builder: (hovered) => Stack(fit: StackFit.expand, children: [
            art,
            if (onPlay != null)
              PositionedDirectional(
                end: 8,
                bottom: 8,
                child: AnimatedOpacity(opacity: hovered ? 1 : 0, duration: const Duration(milliseconds: 160), child: PlayBubble(onTap: onPlay!)),
              ),
          ]),
        ),
      ),
    ),
    const SizedBox(height: 8),
    ownText(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
    const SizedBox(height: 2),
    ownText(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: VyseColors.textFaint)),
  ]);
}

/// Your playlists as cards (Home, a profile).
class MyPlaylistCard extends StatelessWidget {
  const MyPlaylistCard({super.key, required this.p, this.other = false});
  final MyPlaylist p;
  final bool other;

  @override
  Widget build(BuildContext context) => _ArtTile(
    art: PlaylistArt(covers: p.covers, cover: p.cover, radius: 0),
    title: p.name,
    subtitle: songCount(p.tracks.length),
    onTap: () => other ? openOthersPlaylist(context, p) : openMyPlaylist(context, p.id),
    onPlay: p.tracks.isEmpty ? null : () => playTracks(p.tracks),
  );
}

class LikedSongsCard extends StatelessWidget {
  const LikedSongsCard({super.key, required this.likes, this.owner});
  final List<LikedSong> likes;
  final String? owner;

  @override
  Widget build(BuildContext context) => _ArtTile(
    art: const LikedArt(radius: 0),
    title: owner == null ? tr('Liked songs') : tr('Their liked songs'),
    subtitle: songCount(likes.length),
    onTap: () => openLikedSongs(context, of: owner == null ? null : likes, owner: owner),
    onPlay: likes.isEmpty ? null : () => playTracks([for (final l in likes) l.track]),
  );
}

// ───────────────────────── browse ─────────────────────────

class MusicBrowsePage extends StatefulWidget {
  const MusicBrowsePage({super.key, this.tab = 0});
  final int tab;

  @override
  State<MusicBrowsePage> createState() => _MusicBrowsePageState();
}

class _MusicBrowsePageState extends State<MusicBrowsePage> {
  late int _tab = widget.tab;
  Future<List<YtShelf>>? _charts;
  Future<List<(String, List<YtMood>)>>? _moods;
  Future<List<YtShelf>>? _new;
  Future<List<YtShelf>>? _podcasts;

  static Future<T> _safe<T>(Future<T> f) {
    f.then((_) {}, onError: (Object _) {}).ignore();
    return f;
  }

  Future<List<(String, List<YtMood>)>> _moodsFuture() => _moods ??= _safe(YtMusic.instance.moods());
  Future<List<YtShelf>> _chartsFuture() => _charts ??= _safe(YtMusic.instance.charts());
  Future<List<YtShelf>> _newFuture() => _new ??= _safe(YtMusic.instance.newReleases());
  Future<List<YtShelf>> _podcastsFuture() => _podcasts ??= _safe(YtMusic.instance.podcastsHub());

  @override
  Widget build(BuildContext context) {
    final inset = Layout.inset(context);
    final right = pageRight(context);
    return MusicPageFrame(
      art: null,
      slivers: (context, _) => [
        SliverPadding(
          padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 16),
          sliver: SliverToBoxAdapter(child: MusicTitle(title: tr('Browse'), subtitle: tr('Charts, moods, podcasts, and new releases'))),
        ),
        SliverPadding(
          padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 20),
          sliver: SliverToBoxAdapter(
            child: MusicChips<int>(
              value: _tab,
              options: [(0, tr('Moods & genres')), (1, tr('Charts')), (2, tr('New releases')), (3, tr('Podcasts'))],
              onChanged: (v) => setState(() => _tab = v),
            ),
          ),
        ),
        if (_tab == 0)
          SliverToBoxAdapter(
            child: FutureBuilder<List<(String, List<YtMood>)>>(
              future: _moodsFuture(),
              builder: (context, snap) {
                if (snap.hasError) return EmptyState(icon: Icons.wifi_off_rounded, title: tr("Couldn't load moods"), body: tr('Check your connection and try again.'));
                final groups = snap.data;
                if (groups == null) return const RowsSkeleton(rows: 5);
                return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (final (title, moods) in groups) ...[
                    ShelfHeader(title: title),
                    Padding(
                      padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 22),
                      child: Wrap(spacing: 10, runSpacing: 10, children: [for (final m in moods) MoodChip(mood: m)]),
                    ),
                  ],
                ]);
              },
            ),
          )
        else
          SliverToBoxAdapter(
            child: FutureBuilder<List<YtShelf>>(
              future: switch (_tab) {
                1 => _chartsFuture(),
                3 => _podcastsFuture(),
                _ => _newFuture(),
              },
              builder: (context, snap) {
                if (snap.hasError) return EmptyState(icon: Icons.wifi_off_rounded, title: tr("Couldn't load this"), body: tr('Check your connection and try again.'));
                final shelves = snap.data;
                if (shelves == null) return const RowsSkeleton(rows: 5);
                return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final s in shelves) YtShelfView(shelf: s)]);
              },
            ),
          ),
      ],
    );
  }
}

/// A mood or genre button, with its own colour stripe.
class MoodChip extends StatelessWidget {
  const MoodChip({super.key, required this.mood});
  final YtMood mood;

  @override
  Widget build(BuildContext context) {
    final c = mood.color == null ? accentOf(context) : Color(mood.color!).withValues(alpha: 1);
    return Pressable(
      onTap: () => openMood(context, mood),
      builder: (context, hovered, pressed) => Squish(
        scale: pressed ? .96 : 1,
        duration: const Duration(milliseconds: 120),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: Layout.isPhone(context) ? 150 : 180,
          height: 48,
          decoration: Look.box(
            borderRadius: BorderRadius.circular(14),
            color: VyseColors.ink.withValues(alpha: hovered ? .11 : .06),
          ),
          clipBehavior: Clip.antiAlias,
          child: Row(children: [
            Container(width: 5, color: c),
            const SizedBox(width: 12),
            Expanded(child: ownText(mood.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700))),
          ]),
        ),
      ),
    );
  }
}

class MoodPage extends StatelessWidget {
  const MoodPage({super.key, required this.mood});
  final YtMood mood;

  @override
  Widget build(BuildContext context) => MusicPageFrame(
    art: null,
    slivers: (context, _) => [
      SliverPadding(
        padding: EdgeInsetsDirectional.fromSTEB(Layout.inset(context), 0, pageRight(context), 12),
        sliver: SliverToBoxAdapter(child: MusicTitle(title: mood.title, subtitle: tr('Playlists and songs for it'))),
      ),
      SliverToBoxAdapter(
        child: FutureBuilder<List<YtShelf>>(
          future: YtMusic.instance.shelvesPage(mood.browseId, params: mood.params),
          builder: (context, snap) {
            if (snap.hasError) return EmptyState(icon: Icons.wifi_off_rounded, title: tr("Couldn't load this"), body: tr('Check your connection and try again.'));
            final shelves = snap.data;
            if (shelves == null) return const RowsSkeleton(rows: 5);
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final s in shelves) YtShelfView(shelf: s)]);
          },
        ),
      ),
    ],
  );
}

// ───────────────────────── history ─────────────────────────

class MusicHistoryPage extends StatelessWidget {
  const MusicHistoryPage({super.key});

  static String _day(DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final that = DateTime(d.year, d.month, d.day);
    final days = today.difference(that).inDays;
    if (days == 0) return tr('Today');
    if (days == 1) return tr('Yesterday');
    if (days < 7) return tr('This week');
    return tr('Earlier');
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: MusicLibrary.history,
    builder: (context, list, _) {
      final tracks = [for (final h in list) h.track];
      final groups = <String, List<int>>{};
      for (var i = 0; i < list.length; i++) {
        (groups[_day(list[i].added)] ??= []).add(i);
      }
      return MusicPageFrame(
        art: null,
        slivers: (context, _) => [
          SliverPadding(
            padding: EdgeInsetsDirectional.fromSTEB(Layout.inset(context), 0, pageRight(context), 8),
            sliver: SliverToBoxAdapter(
              child: MusicTitle(
                title: tr('History'),
                subtitle: tr('What you played on this device'),
                trailing: list.isEmpty ? null : PillButton(icon: Icons.delete_sweep_rounded, label: tr('Clear'), onTap: MusicLibrary.clearHistory),
              ),
            ),
          ),
          if (list.isEmpty)
            SliverToBoxAdapter(child: EmptyState(icon: Icons.history_rounded, title: tr('Nothing played yet'), body: tr('Songs you play show up here.')))
          else
            for (final e in groups.entries) ...[
              SliverToBoxAdapter(child: ShelfHeader(title: e.key)),
              SliverPadding(
                padding: EdgeInsetsDirectional.fromSTEB(Layout.inset(context) - 10, 0, pageRight(context) - 10, 12),
                sliver: SliverList.builder(
                  itemCount: e.value.length,
                  itemBuilder: (context, i) => TrackRow(track: tracks[e.value[i]], queue: tracks, index: e.value[i]),
                ),
              ),
            ],
        ],
      );
    },
  );
}
