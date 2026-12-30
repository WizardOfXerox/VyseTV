import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/accent.dart';
import '../core/format.dart';
import '../core/layout.dart';
import '../core/theme.dart';
import '../core/lean.dart';
import '../data/downloads/downloads.dart';
import '../data/music/music_downloads.dart';
import '../data/music/music_player.dart';
import '../models/music/music_track.dart';
import '../screens/music/music_detail_pages.dart';
import '../data/party/rooms.dart';
import '../data/party/watch_party.dart';
import '../screens/party/party_music_room.dart' show playInRoom;
import '../data/music/music_library.dart';
import '../screens/music/music_ui.dart' show LikeButton, showAddToPlaylist;
import 'common.dart';
import 'media_rows.dart';
import 'section_chrome.dart';
import 'track_selection.dart';
import '../core/platform/platform_detector.dart';
import '../dpad/input_mode_tracker.dart';
import '../core/interface_scale.dart' show InterfaceScale;
import '../core/lang.dart';
import '../core/look.dart';
import 'liquid.dart';

/// Square artwork with rounded corners.
class Artwork extends StatelessWidget {
  const Artwork({super.key, required this.url, this.size, this.radius = 8, this.circle = false});
  final String? url;
  final double? size;
  final double radius;
  final bool circle;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: circle ? BoxShape.circle : BoxShape.rectangle,
      borderRadius: circle ? null : BorderRadius.circular(radius),
      color: VyseColors.surface,
    ),
    clipBehavior: Clip.antiAlias,
    child: NetImage(url: url, fallback: circle ? Icons.person_rounded : Icons.music_note_rounded),
  );
}

/// Three bouncing bars beside the playing track.
class Equalizer extends StatefulWidget {
  const Equalizer({super.key, required this.active, this.size = 14, this.color});
  final bool active;
  final double size;

  /// The theme's accent when not given.
  final Color? color;

  @override
  State<Equalizer> createState() => _EqualizerState();
}

class _EqualizerState extends State<Equalizer> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void initState() {
    super.initState();
    if (widget.active) Lean.loop(_c); // (lean: three still bars say the same)
  }

  @override
  void didUpdateWidget(Equalizer old) {
    super.didUpdateWidget(old);
    if (widget.active && !_c.isAnimating) Lean.loop(_c);
    if (!widget.active) _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: widget.size,
    child: AnimatedBuilder(
      animation: _c,
      builder: (_, _) => Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < 3; i++) ...[
            if (i > 0) SizedBox(width: widget.size * .12),
            Expanded(
              child: Container(
                height: widget.size * (.3 + .7 * (.5 + .5 * math.sin((_c.value + i * .33) * 2 * math.pi)).abs()),
                decoration: BoxDecoration(color: widget.color ?? accentOf(context), borderRadius: BorderRadius.circular(1)),
              ),
            ),
          ],
        ],
      ),
    ),
  );
}

/// One track in a list: number or artwork, title / artist, duration, and a menu.
/// Tapping plays [queue] from this track.
class TrackRow extends StatelessWidget {
  const TrackRow({super.key, required this.track, required this.queue, required this.index, this.showArt = true, this.showNumber = false, this.onRemove, this.onTap});

  final MusicTrack track;
  final List<MusicTrack> queue;
  final int index;
  final bool showArt;
  final bool showNumber;

  /// In a playlist of yours: the menu offers to take it out.
  final VoidCallback? onRemove;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final player = MusicPlayer.instance;
    // The page's selection, when it keeps one (widgets/track_selection.dart): while songs are
    // being ticked, the row ticks instead of playing. Not on a TV: a remote has the row's menu.
    final selection = PlatformDetector.isTV() ? null : TrackSelection.of(context);
    final selecting = selection?.on ?? false;
    final ticked = selecting && selection!.has(track);
    void menu(Offset at) => showTrackMenu(
      context,
      track,
      at,
      onRemove: onRemove,
      onSelect: selection == null || selecting ? null : () => selection.toggle(queue, index),
    );
    Offset middle(BuildContext context) {
      final box = context.findRenderObject() as RenderBox;
      return box.localToGlobal(box.size.center(Offset.zero));
    }

    return ListenableBuilder(
      listenable: Listenable.merge([player, MusicLibrary.likesListenable]),
      builder: (context, _) {
        final isCurrent = player.current?.id == track.id;
        return Pressable(
          onTap: onTap ?? () {
            if (selection != null) {
              // Shift: everything from the last one touched to this one; Ctrl (Cmd on a Mac)
              // starts ticking from a click
              final keys = HardwareKeyboard.instance;
              if (selecting && keys.isShiftPressed) return selection.through(queue, index);
              if (selecting || keys.isControlPressed || keys.isMetaPressed || keys.isShiftPressed) return selection.toggle(queue, index);
            }
            isCurrent ? playOrShowCurrent() : playTracks(queue, start: index);
          },
          // A finger (or the mouse) held on the row starts ticking with it. Holding OK (or the
          // Menu key) opens the menu a right click opens, over the row; so does a hold where
          // the page keeps no selection.
          onLongPress: () {
            if (selection != null && InputModeTracker.currentMode != InputMode.keyboard) {
              HapticFeedback.selectionClick();
              if (!ticked) selection.toggle(queue, index);
              return;
            }
            menu(middle(context));
          },
          builder: (context, hovered, pressed) => GestureDetector(
            onSecondaryTapUp: (d) => menu(d.globalPosition),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              height: 58,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: Look.box(
                borderRadius: BorderRadius.circular(14),
                color: ticked
                    ? accentOf(context).withValues(alpha: hovered ? .2 : .14)
                    : VyseColors.ink.withValues(alpha: isCurrent ? .07 : (hovered ? .06 : 0)),
              ),
              child: Row(
                children: [
                  if (showNumber)
                    SizedBox(
                      width: 28,
                      child: Center(
                        child: selecting && !showArt
                            ? SelectionTick(on: ticked, size: 20)
                            : isCurrent
                            ? Equalizer(active: player.playing)
                            : hovered && !selecting
                            ? const Icon(Icons.play_arrow_rounded, size: 18)
                            : ownText('${track.trackNumber ?? index + 1}', style: TextStyle(color: VyseColors.textFaint, fontSize: 13)),
                      ),
                    ),
                  if (showArt) ...[
                    if (showNumber) const SizedBox(width: 8),
                    Stack(
                      children: [
                        Artwork(url: track.coverUrl, size: 42, radius: 6),
                        if (selecting)
                          Positioned.fill(
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 140),
                              decoration: BoxDecoration(color: Colors.black.withValues(alpha: ticked ? .5 : .3), borderRadius: BorderRadius.circular(10)),
                              child: Center(child: SelectionTick(on: ticked)),
                            ),
                          )
                        else if (!showNumber && (hovered || isCurrent))
                          Positioned.fill(
                            child: Container(
                              decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(10)),
                              child: Center(
                                child: isCurrent && !hovered
                                    ? Equalizer(active: player.playing)
                                    : Icon(isCurrent && player.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 20),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ownText(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: isCurrent ? accentOf(context) : VyseColors.text,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            if (track.explicit) ...[
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                decoration: BoxDecoration(color: VyseColors.textFaint, borderRadius: BorderRadius.circular(3)),
                                child: const Text(
                                  'E',
                                  style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: Colors.black),
                                ),
                              ),
                              const SizedBox(width: 6),
                            ],
                            Flexible(
                              child: ownText(
                                track.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, color: VyseColors.textDim),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (!Layout.isPhone(context) && track.album.isNotEmpty)
                    Expanded(
                      child: ownText(
                        track.album,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: VyseColors.textFaint),
                      ),
                    ),
                  ListenableBuilder(
                    listenable: Downloads.instance,
                    builder: (_, _) => MusicDownloads.isDownloaded(track.id)
                        ? Padding(
                            padding: const EdgeInsetsDirectional.only(end: 6),
                            child: Tooltip(
                              message: tr('Downloaded for offline'),
                              child: Icon(Icons.download_done_rounded, size: 15, color: accentOf(context)),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  // liked: always a heart; otherwise one appears on hover
                  if (!Layout.isPhone(context) || MusicLibrary.isLiked(track.id))
                    AnimatedOpacity(
                      opacity: MusicLibrary.isLiked(track.id) || hovered ? 1 : 0,
                      duration: const Duration(milliseconds: 140),
                      child: LikeButton(track: track, size: 17, dim: true),
                    ),
                  const SizedBox(width: 6),
                  if (track.durationSeconds > 0)
                    ownText(
                      fmtClock(Duration(seconds: track.durationSeconds)),
                      style: TextStyle(fontSize: 12, color: VyseColors.textFaint, fontFeatures: [FontFeature.tabularFigures()]),
                    ),
                  const SizedBox(width: 4),
                  Builder(
                    builder: (context) => IconButton(
                      tooltip: tr('More'),
                      iconSize: 18,
                      color: hovered ? VyseColors.text : VyseColors.textFaint,
                      icon: const Icon(Icons.more_horiz_rounded),
                      onPressed: () => menu(middle(context)),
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
}

Future<void> showTrackMenu(BuildContext context, MusicTrack t, Offset at, {VoidCallback? onRemove, VoidCallback? onSelect}) async {
  final player = MusicPlayer.instance;
  final liked = MusicLibrary.isLiked(t.id);
  final dl = MusicDownloads.itemFor(t.id);
  final dlDone = dl?.state == DownloadState.done;
  final dlActive = dl != null && (dl.state == DownloadState.running || dl.state == DownloadState.queued);
  final choice = await showVyseMenu<String>(
    context: context,
    color: VyseColors.surfaceHi,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
    ),
    position: RelativeRect.fromLTRB(InterfaceScale.inApp(at).dx, InterfaceScale.inApp(at).dy, InterfaceScale.inApp(at).dx, InterfaceScale.inApp(at).dy),
    items: [
      if (Rooms.mine.value != null && WatchParty.canControl) _item('room', Icons.groups_rounded, tr('Play in my room')),
      _item('next', Icons.playlist_play_rounded, tr('Play next')),
      _item('queue', Icons.queue_music_rounded, tr('Add to queue')),
      _item('radio', Icons.sensors_rounded, tr('Start radio')),
      const PopupMenuDivider(height: 8),
      _item('like', liked ? Icons.favorite_rounded : Icons.favorite_border_rounded, liked ? tr('Remove from Liked songs') : tr('Like')),
      _item('playlist', Icons.playlist_add_rounded, tr('Add to playlist…')),
      _item(
        dlDone ? 'remove_dl' : (dlActive ? 'dl_busy' : 'download'),
        dlDone ? Icons.download_done_rounded : Icons.download_outlined,
        dlDone ? tr('Remove offline download') : (dlActive ? tr('Downloading for offline…') : tr('Download song')),
      ),
      if (onRemove != null) _item('remove', Icons.playlist_remove_rounded, tr('Remove from this playlist')),
      // (to tick this song and then others, and like or add them all together; where it was
      // always the first rows that were reached for, those stay where they were)
      if (onSelect != null) _item('select', Icons.check_circle_outline_rounded, tr('Select songs…')),
      if (t.artistId.isNotEmpty || t.albumId.isNotEmpty) const PopupMenuDivider(height: 8),
      if (t.artistId.isNotEmpty) _item('artist', Icons.person_rounded, tr('Go to artist')),
      if (t.albumId.isNotEmpty) _item('album', Icons.album_rounded, tr('Go to album')),
    ],
  );
  if (!context.mounted) return;
  switch (choice) {
    case 'select':
      onSelect?.call();
    case 'room':
      await playInRoom(context, t);
    case 'next':
      player.addNext(t);
      showToast(context, Text(tr('Playing next: {title}', {'title': t.title}), maxLines: 1, overflow: TextOverflow.ellipsis), icon: Icons.playlist_play_rounded);
    case 'queue':
      player.addToQueue(t);
      showToast(context, Text(tr('Added to queue: {title}', {'title': t.title}), maxLines: 1, overflow: TextOverflow.ellipsis), icon: Icons.queue_music_rounded);
    case 'radio':
      await playSongs(() => player.startRadio(t));
    case 'like':
      MusicLibrary.setLiked(t, !liked);
      showToast(context, ownText(liked ? tr('Removed from Liked songs') : tr('Added to Liked songs'), maxLines: 1), icon: liked ? Icons.heart_broken_rounded : Icons.favorite_rounded);
    case 'playlist':
      await showAddToPlaylist(context, [t]);
    case 'download':
      try {
        await MusicDownloads.downloadTrack(t);
        if (context.mounted) {
          showToast(context, Text(tr('Downloading: {title}', {'title': t.title}), maxLines: 1, overflow: TextOverflow.ellipsis), icon: Icons.download_rounded);
        }
      } catch (e) {
        if (context.mounted) showToast(context, ownText('$e', maxLines: 1, overflow: TextOverflow.ellipsis), icon: Icons.error_outline_rounded);
      }
    case 'remove_dl':
      await MusicDownloads.removeTrack(t.id);
      if (context.mounted) showToast(context, Text(tr('Removed download: {title}', {'title': t.title}), maxLines: 1, overflow: TextOverflow.ellipsis), icon: Icons.delete_outline_rounded);
    case 'remove':
      onRemove?.call();
    case 'artist':
      openArtist(context, t.artistId, t.artist);
    case 'album':
      openAlbum(context, t.albumId);
  }
}

PopupMenuItem<String> _item(String value, IconData icon, String label) => PopupMenuItem(
  value: value,
  height: 40,
  child: Row(
    children: [
      Icon(icon, size: 18, color: VyseColors.textDim),
      const SizedBox(width: 10),
      ownText(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
    ],
  ),
);

/// A song as a square cover (Home's poster shelves, but square). Hover dims the art and shows a
/// play button; the playing song gets the equalizer. Tapping plays [queue] from here.
class TrackCard extends StatelessWidget {
  const TrackCard({super.key, required this.track, required this.queue, required this.index});
  final MusicTrack track;
  final List<MusicTrack> queue;
  final int index;

  @override
  Widget build(BuildContext context) {
    final player = MusicPlayer.instance;
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final current = player.current?.id == track.id;
        void play() => current ? playOrShowCurrent() : playTracks(queue, start: index);
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Flexible(
            child: AspectRatio(
              aspectRatio: 1,
              child: GestureDetector(
                onSecondaryTapUp: (d) => showTrackMenu(context, track, d.globalPosition),
                onLongPress: () {
                  final box = context.findRenderObject() as RenderBox;
                  showTrackMenu(context, track, box.localToGlobal(box.size.center(Offset.zero)));
                },
                child: OutlineCard(
                  label: track.title,
                  onTap: play,
                  onLongPress: () {
                    final box = context.findRenderObject() as RenderBox;
                    showTrackMenu(context, track, box.localToGlobal(box.size.center(Offset.zero)));
                  },
                  builder: (hovered) => Stack(fit: StackFit.expand, children: [
                    NetImage(url: track.coverUrl, fallback: Icons.music_note_rounded),
                    IgnorePointer(
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        color: Colors.black.withValues(alpha: hovered ? .3 : (current ? .35 : .08)),
                      ),
                    ),
                    if (current && !hovered) PositionedDirectional(start: 10, bottom: 10, child: Equalizer(active: player.playing, size: 16)),
                    PositionedDirectional(
                      end: 8,
                      bottom: 8,
                      child: AnimatedSlide(
                        offset: Offset(0, hovered ? 0 : .3),
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOutCubic,
                        child: AnimatedOpacity(
                          opacity: hovered ? 1 : 0,
                          duration: const Duration(milliseconds: 160),
                          child: PlayBubble(onTap: play, size: 40, playing: current && player.playing),
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          ownText(track.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: current ? accentOf(context) : VyseColors.text)),
          const SizedBox(height: 2),
          ownText(track.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: VyseColors.textFaint)),
        ]);
      },
    );
  }
}

/// Square cover with a title and subtitle underneath (albums, playlists, genres).
class CoverTile extends StatelessWidget {
  const CoverTile({super.key, required this.title, required this.subtitle, required this.cover, required this.onTap, this.onPlay});
  final String title;
  final String subtitle;
  final String? cover;
  final VoidCallback onTap;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      // Flexible so the square gives up a pixel or two rather than pushing the captions out.
      Flexible(
        child: AspectRatio(
          aspectRatio: 1,
          child: OutlineCard(
            label: title,
            radius: 10,
            onTap: onTap,
            builder: (hovered) => Stack(
              fit: StackFit.expand,
              children: [
                NetImage(url: cover, fallback: Icons.album_rounded),
                if (onPlay != null)
                  PositionedDirectional(
                    end: 8,
                    bottom: 8,
                    child: AnimatedSlide(
                      offset: Offset(0, hovered ? 0 : .3),
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOutCubic,
                      child: AnimatedOpacity(
                        opacity: hovered ? 1 : 0,
                        duration: const Duration(milliseconds: 160),
                        child: PlayBubble(onTap: onPlay!),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(height: 8),
      ownText(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      const SizedBox(height: 2),
      ownText(
        subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 11.5, color: VyseColors.textFaint),
      ),
    ],
  );
}

/// Round amber play button.
class PlayBubble extends StatelessWidget {
  const PlayBubble({super.key, required this.onTap, this.size = 42, this.playing = false, this.loading = false});
  final VoidCallback onTap;
  final double size;
  final bool playing;

  /// The song is being looked up or is filling up: a spinner in the button. The button itself
  /// stays, so focus on it stays too.
  final bool loading;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, pressed) => Squish(
      scale: pressed ? .9 : (hovered ? 1.06 : 1),
      duration: const Duration(milliseconds: 140),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: accentOf(context),
        ),
        child: loading
            ? Padding(padding: EdgeInsets.all(size * .3), child: CircularProgressIndicator(strokeWidth: 2.4, color: onAccentOf(context)))
            : Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: onAccentOf(context), size: size * .55),
      ),
    ),
  );
}

class ArtistTile extends StatelessWidget {
  const ArtistTile({super.key, required this.artist});
  final MusicArtist artist;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: () => openArtist(context, artist.id, artist.name),
    builder: (context, hovered, pressed) => Column(
      children: [
        Flexible(
          child: Squish(
            scale: pressed ? .95 : (hovered ? 1.05 : 1),
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: AspectRatio(
              aspectRatio: 1,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                decoration: Look.box(
                  shape: BoxShape.circle,
                  color: Look.fill,
                ),
                child: Artwork(url: artist.pictureUrl, circle: true),
              ),
            ),
          ),
        ),
        const SizedBox(height: 9),
        ownText(
          artist.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: hovered ? VyseColors.text : VyseColors.textSoft),
        ),
        if (artist.fanCount > 0)
          Text(
            trn(artist.fanCount, '{n} fans', '{n} fans', {'n': fmtCompact(artist.fanCount)}),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 10.5, color: VyseColors.textFaint),
          ),
      ],
    ),
  );
}

/// Floating now-playing bar that follows you across tabs. Tap to open the full player.
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    final p = MusicPlayer.instance;
    return ListenableBuilder(
      listenable: p,
      builder: (context, _) {
        final t = p.current;
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 320),
          transitionBuilder: (child, a) => FadeTransition(
            opacity: a,
            child: SlideTransition(
              position: Tween(begin: const Offset(0, .4), end: Offset.zero).animate(a),
              child: child,
            ),
          ),
          child: t == null
              ? const SizedBox.shrink()
              : Pressable(
                  key: const ValueKey('mini'),
                  onTap: () => openMusicPlayer(context),
                  builder: (context, hovered, _) => Glass(
                    radius: 16,
                    opacity: .8,
                    child: SizedBox(
                      height: 64,
                      child: Stack(
                        children: [
                          Padding(
                            padding: const EdgeInsetsDirectional.fromSTEB(10, 10, 6, 10),
                            child: Row(
                              children: [
                                Hero(
                                  tag: 'music/art',
                                  child: Artwork(url: t.coverUrl, size: 44, radius: 7),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      ownText(
                                        t.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                                      ),
                                      ownText(
                                        p.error ?? t.artist,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: p.error != null ? accentHotOf(context) : VyseColors.textDim,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                LikeButton(track: t, size: 19),
                                LeftToRight(child: Row(mainAxisSize: MainAxisSize.min, children: [IconButton(
                                  tooltip: tr('Previous'),
                                  onPressed: p.previous,
                                  icon: const Icon(Icons.skip_previous_rounded),
                                  iconSize: 22,
                                ),
                                p.busy
                                    ? SizedBox.square(
                                        dimension: 40,
                                        child: Padding(
                                          padding: EdgeInsets.all(10),
                                          child: CircularProgressIndicator(strokeWidth: 2, color: accentOf(context)),
                                        ),
                                      )
                                    : IconButton(
                                        tooltip: p.playing ? tr('Pause') : tr('Play'),
                                        onPressed: p.toggle,
                                        icon: Icon(p.playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                                        iconSize: 28,
                                      ),
                                IconButton(tooltip: tr('Next'), onPressed: p.next, icon: const Icon(Icons.skip_next_rounded), iconSize: 22)])),
                                IconButton(
                                  tooltip: tr('Close'),
                                  onPressed: p.stop,
                                  icon: const Icon(Icons.close_rounded),
                                  iconSize: 18,
                                  color: VyseColors.textFaint,
                                ),
                              ],
                            ),
                          ),
                          Positioned(left: 0, right: 0, bottom: 0, child: _ThinProgress(player: p)),
                        ],
                      ),
                    ),
                  ),
                ),
        );
      },
    );
  }
}

class _ThinProgress extends StatelessWidget {
  const _ThinProgress({required this.player});
  final MusicPlayer player;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Duration>(
    valueListenable: player.position,
    builder: (context, pos, _) {
      final total = player.duration.value.inMilliseconds;
      final f = total <= 0 ? 0.0 : (pos.inMilliseconds / total).clamp(0.0, 1.0);
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: FractionallySizedBox(
          widthFactor: f,
          child: Container(height: 2, color: accentOf(context)),
        ),
      );
    },
  );
}
