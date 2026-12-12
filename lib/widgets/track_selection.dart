import 'package:flutter/material.dart';

import '../core/accent.dart';
import '../core/layout.dart';
import '../core/lean.dart';
import '../core/theme.dart';
import '../data/music/music_library.dart';
import '../data/audiobooks/audiobook_player.dart';
import '../data/music/music_player.dart';
import '../data/radio/radio_player.dart';
import '../dpad/dpad_root.dart' show DpadBackScope;
import '../models/music/music_track.dart';
import '../screens/music/music_detail_pages.dart' show playTracks;
import '../core/platform/platform_detector.dart';
import '../screens/music/music_ui.dart' show RoundAction, showAddToPlaylist, songCount;
import 'common.dart';

/// Songs ticked in a list, to act on together: like them all, put them all in a playlist, queue
/// them. A listener, 2026-12-12: "I would like to be able to select multiple songs in a
/// playlist. If I click on one, it automatically plays. I am trying to mass like songs".
///
/// One per music page ([TrackSelectionHost] makes it and draws its bar). While it is [on], a
/// song row ticks instead of playing. It starts from a row held down (touch), a row clicked with
/// Ctrl or Shift, "Select" in a row's menu, or a page's own Select button.
class TrackSelection extends ChangeNotifier {
  final _picked = <String, MusicTrack>{};
  List<MusicTrack> _list = const [];
  int _anchor = -1;
  bool _on = false;

  bool get on => _on;
  int get count => _picked.length;
  bool has(MusicTrack t) => _picked.containsKey(t.id);

  /// Every song of the list last touched is ticked.
  bool get all => _list.isNotEmpty && _list.every((t) => _picked.containsKey(t.id));

  /// What is ticked, in the list's own order whatever order it was ticked in (a playlist made
  /// from it reads as the list does).
  List<MusicTrack> get tracks {
    final seen = <String>{};
    return [
      for (final t in _list)
        if (_picked.containsKey(t.id) && seen.add(t.id)) t,
      for (final t in _picked.values)
        if (seen.add(t.id)) t,
    ];
  }

  /// Selecting starts with nothing ticked yet (a page's Select button). [list] is what Select
  /// all then means.
  void begin(List<MusicTrack> list) {
    _on = true;
    _list = list;
    notifyListeners();
  }

  /// Ticks or unticks the song at [index] of [list]. Selecting starts if it had not.
  void toggle(List<MusicTrack> list, int index) {
    if (index < 0 || index >= list.length) return;
    _on = true;
    _list = list;
    final t = list[index];
    if (_picked.remove(t.id) == null) _picked[t.id] = t;
    _anchor = index;
    notifyListeners();
  }

  /// Ticks every song from the one touched last to the one at [index] (a Shift-click).
  void through(List<MusicTrack> list, int index) {
    if (index < 0 || index >= list.length) return;
    if (_anchor < 0 || _anchor >= list.length) return toggle(list, index);
    _on = true;
    _list = list;
    final from = _anchor < index ? _anchor : index, to = _anchor < index ? index : _anchor;
    for (var i = from; i <= to; i++) {
      _picked[list[i].id] = list[i];
    }
    _anchor = index;
    notifyListeners();
  }

  void tickAll() {
    for (final t in _list) {
      _picked[t.id] = t;
    }
    notifyListeners();
  }

  void untickAll() {
    _picked.clear();
    notifyListeners();
  }

  /// Selecting is over: nothing ticked, rows play again.
  void done() {
    if (!_on && _picked.isEmpty) return;
    _on = false;
    _picked.clear();
    _anchor = -1;
    notifyListeners();
  }

  /// The page's selection, for a row that draws itself by it (it is rebuilt when it changes).
  static TrackSelection? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_SelectionScope>()?.notifier;

  /// The same, for a handler (nothing is rebuilt).
  static TrackSelection? read(BuildContext context) => context.getInheritedWidgetOfExactType<_SelectionScope>()?.notifier;
}

class _SelectionScope extends InheritedNotifier<TrackSelection> {
  const _SelectionScope({required TrackSelection super.notifier, required super.child});
}

/// Gives the page under it a [TrackSelection], and draws the bar that acts on what is ticked
/// over the foot of the page. Back (a phone's, Escape) ends selecting before it leaves the page.
class TrackSelectionHost extends StatefulWidget {
  const TrackSelectionHost({super.key, required this.child});
  final Widget child;

  @override
  State<TrackSelectionHost> createState() => _TrackSelectionHostState();
}

class _TrackSelectionHostState extends State<TrackSelectionHost> {
  final _selection = TrackSelection();

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  bool _back() {
    if (!_selection.on) return false;
    _selection.done();
    return true;
  }

  // Where the bar sits: just above whatever is along the foot of the window. Inside Music's
  // own frame (a computer) the player bar is below the page, so nothing is. Elsewhere the page
  // runs under the phone's bottom bar, and under the now-playing bar while something plays
  // (shell.dart: 68 above the foot on a phone, 20 on a computer, about 64 tall).
  double _bottom(BuildContext context) {
    if (LayoutFrame.of(context) != null) return 14;
    final playing = MusicPlayer.instance.current != null || AudiobookPlayer.instance.book != null || RadioPlayer.instance.current != null;
    if (Layout.isPhone(context)) return MediaQuery.paddingOf(context).bottom + (playing ? 142 : 90);
    return playing ? 96 : 20;
  }

  @override
  Widget build(BuildContext context) => _SelectionScope(
    notifier: _selection,
    child: ListenableBuilder(
      listenable: Listenable.merge([_selection, MusicPlayer.instance, AudiobookPlayer.instance, RadioPlayer.instance]),
      child: widget.child,
      builder: (context, page) => PopScope(
        canPop: !_selection.on,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _selection.done();
        },
        child: DpadBackScope(
          onBack: _back,
          child: Stack(
            fit: StackFit.expand,
            children: [
              page!,
              AnimatedPositioned(
                duration: Lean.on ? Duration.zero : const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                left: 0,
                right: 0,
                bottom: _bottom(context),
                child: _SelectionBar(selection: _selection),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// "12 selected", and what to do with them. It slides up when selecting starts.
class _SelectionBar extends StatelessWidget {
  const _SelectionBar({required this.selection});
  final TrackSelection selection;

  void _like(BuildContext context, bool allLiked) {
    final n = MusicLibrary.setLikedAll(selection.tracks, !allLiked);
    selection.done();
    showToast(
      context,
      Text(
        allLiked ? 'Removed ${songCount(n)} from Liked songs' : (n == 0 ? 'Already in Liked songs' : 'Added ${songCount(n)} to Liked songs'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      icon: allLiked ? Icons.heart_broken_rounded : Icons.favorite_rounded,
    );
  }

  Future<void> _toPlaylist(BuildContext context) async {
    // (put away only once they are in a playlist: a picker closed by mistake loses nothing)
    if (await showAddToPlaylist(context, selection.tracks)) selection.done();
  }

  void _queue(BuildContext context, {required bool next}) {
    final ts = selection.tracks;
    final player = MusicPlayer.instance;
    selection.done();
    if (player.queue.isEmpty) {
      playTracks(ts);
      return;
    }
    if (next) {
      // (each goes in right after the song that is playing: the last first keeps their order)
      for (final t in ts.reversed) {
        player.addNext(t);
      }
    } else {
      for (final t in ts) {
        player.addToQueue(t);
      }
    }
    showToast(
      context,
      Text(next ? 'Playing next: ${songCount(ts.length)}' : 'Added ${songCount(ts.length)} to the queue', maxLines: 1, overflow: TextOverflow.ellipsis),
      icon: next ? Icons.playlist_play_rounded : Icons.queue_music_rounded,
    );
  }

  @override
  Widget build(BuildContext context) {
    final on = selection.on;
    final n = selection.count;
    final phone = Layout.isPhone(context);
    final some = n > 0;
    final quick = Lean.on ? Duration.zero : const Duration(milliseconds: 240);
    return IgnorePointer(
      ignoring: !on,
      child: ExcludeFocus(
        excluding: !on,
        child: AnimatedSlide(
          offset: on ? Offset.zero : const Offset(0, .5),
          duration: quick,
          curve: Curves.easeOutCubic,
          child: AnimatedOpacity(
            opacity: on ? 1 : 0,
            duration: quick,
            curve: Curves.easeOut,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 12),
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: VyseColors.surfaceHi,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: VyseColors.stroke),
                    boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .42), blurRadius: 28, offset: const Offset(0, 10))],
                  ),
                  // (the likes are listened to here: Like turns into Unlike once all of them are)
                  child: ValueListenableBuilder(
                    valueListenable: MusicLibrary.likesListenable,
                    builder: (context, _, _) {
                      final allLiked = some && selection.tracks.every((t) => MusicLibrary.isLiked(t.id));
                      return Row(
                        children: [
                          _BarButton(icon: Icons.close_rounded, tooltip: 'Done', onTap: selection.done),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              some ? '$n selected' : (phone ? 'Tap songs' : 'Click the songs you want'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: some ? VyseColors.text : VyseColors.textDim),
                            ),
                          ),
                          _BarButton(
                            icon: selection.all ? Icons.deselect_rounded : Icons.select_all_rounded,
                            tooltip: selection.all ? 'Select none' : 'Select all',
                            onTap: selection.all ? selection.untickAll : selection.tickAll,
                          ),
                          if (!phone) _BarButton(icon: Icons.playlist_play_rounded, tooltip: 'Play next', onTap: some ? () => _queue(context, next: true) : null),
                          _BarButton(icon: Icons.queue_music_rounded, tooltip: 'Add to queue', onTap: some ? () => _queue(context, next: false) : null),
                          _BarButton(
                            icon: Icons.playlist_add_rounded,
                            tooltip: 'Add to playlist',
                            label: phone ? null : 'Playlist',
                            onTap: some ? () => _toPlaylist(context) : null,
                          ),
                          const SizedBox(width: 4),
                          _BarButton(
                            primary: true,
                            icon: allLiked ? Icons.heart_broken_rounded : Icons.favorite_rounded,
                            tooltip: allLiked ? 'Remove from Liked songs' : 'Like them all',
                            label: phone ? null : (allLiked ? 'Unlike' : 'Like'),
                            onTap: some ? () => _like(context, allLiked) : null,
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BarButton extends StatelessWidget {
  const _BarButton({required this.icon, required this.tooltip, required this.onTap, this.label, this.primary = false});
  final IconData icon;
  final String tooltip;
  final String? label;
  final bool primary;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final off = onTap == null;
    final accent = accentOf(context);
    final fg = primary ? onAccentOf(context) : VyseColors.text;
    return Pressable(
      onTap: onTap,
      tooltip: tooltip,
      focusRadius: 12,
      builder: (context, hovered, pressed) => AnimatedOpacity(
        opacity: off ? .38 : 1,
        duration: const Duration(milliseconds: 160),
        child: AnimatedScale(
          scale: pressed && !off ? .94 : 1,
          duration: const Duration(milliseconds: 110),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            height: 40,
            constraints: const BoxConstraints(minWidth: 40),
            padding: EdgeInsets.symmetric(horizontal: label == null ? 0 : 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: primary ? accent.withValues(alpha: hovered && !off ? .88 : 1) : VyseColors.ink.withValues(alpha: hovered && !off ? .1 : 0),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 20, color: fg),
                if (label != null) ...[
                  const SizedBox(width: 8),
                  Text(label!, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: fg)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A page's "Select songs" button, for its row of actions: ticking starts with nothing ticked
/// yet, and the same button ends it. Nothing on a TV, or where the page keeps no selection.
class SelectSongsAction extends StatelessWidget {
  const SelectSongsAction({super.key, required this.tracks});
  final List<MusicTrack> tracks;

  @override
  Widget build(BuildContext context) {
    final selection = PlatformDetector.isTV() ? null : TrackSelection.of(context);
    if (selection == null || tracks.isEmpty) return const SizedBox.shrink();
    final on = selection.on;
    return RoundAction(
      icon: Icons.checklist_rounded,
      tooltip: on ? 'Done selecting' : 'Select songs',
      on: on,
      onTap: () => on ? selection.done() : selection.begin(tracks),
    );
  }
}

/// The tick a song row shows while its page is selecting: a ring, filled once ticked.
class SelectionTick extends StatelessWidget {
  const SelectionTick({super.key, required this.on, this.size = 22});
  final bool on;
  final double size;

  @override
  Widget build(BuildContext context) {
    final accent = accentOf(context);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOut,
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: on ? accent : Colors.black.withValues(alpha: .25),
        border: Border.all(color: on ? accent : Colors.white.withValues(alpha: .7), width: 1.6),
      ),
      child: AnimatedOpacity(
        opacity: on ? 1 : 0,
        duration: const Duration(milliseconds: 120),
        child: Icon(Icons.check_rounded, size: size * .68, color: onAccentOf(context)),
      ),
    );
  }
}
