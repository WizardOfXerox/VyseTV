import 'package:flutter/material.dart';

import '../core/lang.dart';
import '../core/theme.dart';
import '../data/catalog/tmdb.dart';
import '../data/playback/watch_progress.dart';
import '../data/trackers/tracker_hub.dart';
import 'common.dart';
import '../core/liquid.dart';
import '../core/look.dart';
import '../core/tv_theme.dart' show tvLook;
import 'liquid.dart';

/// The green History uses for "finished": a watched tick is the same thing.
const watchedGreen = Color(0xFF3DDC97);

/// Marks a film watched or unwatched (and tells Trakt and Simkl), and says so.
void setFilmWatched(BuildContext context, Media media, {required bool watched, int? runtime}) {
  TrackerHub.markFilm(media, watched: watched, runtime: runtime);
  _said(context, watched ? tr('Marked as watched') : tr('Marked as unwatched'), watched);
}

/// Marks episodes watched or unwatched (and tells the services), and says so: [what] names
/// them when it's more than one ("Season 2").
void setEpisodesWatched(BuildContext context, Media media, List<EpisodeMark> episodes, {required bool watched, String? what}) {
  TrackerHub.markEpisodes(media, episodes, watched: watched);
  _said(
    context,
    what == null
        ? (watched ? tr('Marked as watched') : tr('Marked as unwatched'))
        : (watched ? tr('{what} marked as watched', {'what': what}) : tr('{what} marked as unwatched', {'what': what})),
    watched,
  );
}

void _said(BuildContext context, String text, bool watched) {
  if (!context.mounted) return;
  showToast(context, ownText(text, style: const TextStyle(fontSize: 13)), icon: watched ? Icons.check_circle_rounded : Icons.remove_done_rounded);
}

/// A button of the old title page: small, see-through, with a line round it; [on] in [tone].
BoxDecoration smallControl(bool hovered, {bool on = false, Color tone = watchedGreen}) => Liquid.on
    ? Look.box(borderRadius: BorderRadius.circular(19), color: hovered ? Look.fillStrong : Look.fillHover)
    : BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: on ? tone.withValues(alpha: hovered ? .24 : .15) : VyseColors.ink.withValues(alpha: hovered ? .14 : .06),
        border: Border.all(color: on ? tone.withValues(alpha: .48) : VyseColors.ink.withValues(alpha: hovered ? .22 : .08)),
      );

/// "Mark watched" / "Watched" beside a film's Play and Save: the same pill as Save, with a tick
/// that fills in green once it's watched (played to the end, marked here, or on Trakt or Simkl).
class WatchedButton extends StatelessWidget {
  const WatchedButton({super.key, required this.media, this.runtime, this.small = false});
  final Media media;

  /// As the old title page has it.
  final bool small;

  /// Minutes, for a film never started here.
  final int? runtime;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<WatchEntry>>(
    valueListenable: WatchProgress.entries,
    builder: (context, _, _) {
      final on = WatchProgress.isSeen(media);
      return Pressable(
        onTap: () => setFilmWatched(context, media, watched: !on, runtime: runtime),
        builder: (context, hovered, pressed) => Squish(
          scale: pressed ? .95 : 1,
          duration: const Duration(milliseconds: 120),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            height: tvLook ? 40 : (small ? 38 : 46),
            padding: EdgeInsets.symmetric(horizontal: small ? 14 : 18),
            decoration: small && !tvLook ? smallControl(hovered, on: on) : Look.box(
              borderRadius: BorderRadius.circular(tvLook ? 14 : Look.control),
              color: hovered ? Look.fillStrong : Look.fillHover,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(on ? Icons.check_circle_rounded : Icons.check_circle_outline_rounded, size: small ? 17 : 19, color: on ? watchedGreen : VyseColors.text),
                const SizedBox(width: 7),
                ownText(on ? tr('Watched') : tr('Mark watched'), style: TextStyle(color: VyseColors.text, fontWeight: small ? FontWeight.w600 : FontWeight.w700, fontSize: small ? 13 : 14.5)),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// "Mark all watched" beside a show's Play and Save: every episode out so far, in every season,
/// marked watched at once (and sent on to Trakt and Simkl, as a season's marks are). Green, as
/// "All watched", once they all are; pressed then, it asks before taking them all back, as that
/// takes them out of Trakt's and Simkl's history too.
class SeriesWatchedButton extends StatefulWidget {
  const SeriesWatchedButton({super.key, required this.media, required this.seasons, required this.episodes, this.small = false});
  final Media media;

  /// As the old title page has it.
  final bool small;

  /// The seasons it marks, in order (a TMDB show's specials left out).
  final List<Season> seasons;

  /// A season's episodes that are out.
  final Future<List<EpisodeMark>> Function(int season) episodes;

  @override
  State<SeriesWatchedButton> createState() => _SeriesWatchedButtonState();
}

class _SeriesWatchedButtonState extends State<SeriesWatchedButton> {
  List<EpisodeMark>? _out; // every episode out so far, once fetched
  Future<List<EpisodeMark>>? _fetching;
  bool _fetchedQuietly = false;
  bool _busy = false;

  Future<List<EpisodeMark>> _fetch() => _fetching ??= () async {
    try {
      final lists = await Future.wait([for (final s in widget.seasons) widget.episodes(s.number)]);
      final all = [for (final l in lists) ...l];
      if (mounted) setState(() => _out = all);
      return all;
    } catch (_) {
      _fetching = null; // try again on a press
      rethrow;
    }
  }();

  bool _seen(EpisodeMark e) => WatchProgress.isSeen(widget.media, season: e.season, episode: e.number);

  /// Every episode out is watched. Until the list is fetched, the watched counts settle it when
  /// they can: a season (the last aside, which may still be airing) with fewer watched than it
  /// has episodes means no. Only a show that could be all watched has its list fetched.
  bool get _on {
    final out = _out;
    if (out != null) return out.isNotEmpty && out.every(_seen);
    final entry = WatchProgress.find(widget.media);
    if (entry == null || entry.episodesFinished == 0) return false;
    for (final s in widget.seasons.take(widget.seasons.length - 1)) {
      final watched = entry.episodes.entries.where((e) => e.key.startsWith('S${s.number}E') && e.value >= WatchProgress.finishedAt).length;
      if (watched < s.episodes) return false;
    }
    if (!_fetchedQuietly) {
      _fetchedQuietly = true;
      _fetch().ignore();
    }
    return false;
  }

  Future<void> _press() async {
    if (_busy) return;
    // the press does what the button says: a list fetched since it was drawn can't turn it round
    final on = _on;
    if (on && !await _askToUnmark()) return;
    if (!mounted) return;
    setState(() => _busy = true);
    List<EpisodeMark>? out;
    try {
      out = _out ?? await _fetch();
    } catch (_) {}
    if (!mounted) return;
    setState(() => _busy = false);
    if (out == null || out.isEmpty) {
      showToast(context, Text(tr("Couldn't get the episode list"), style: const TextStyle(fontSize: 13)), icon: Icons.error_outline);
      return;
    }
    setEpisodesWatched(context, widget.media, out, watched: !on, what: tr('Every episode'));
  }

  Future<bool> _askToUnmark() async =>
      await showVyseDialog<bool>(
        context: context,
        builder: (ctx) => VyseAlertDialog(
          backgroundColor: VyseColors.surfaceHi,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
          title: Text(tr('Mark all unwatched?'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
            child: Text(
              tr('Every episode of {title} goes back to unwatched, here and on Trakt or Simkl if you use them.', {'title': widget.media.shown}),
              style: TextStyle(color: VyseColors.textDim, height: 1.5),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel'))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: VyseColors.accent, foregroundColor: Colors.black),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('Mark unwatched'), style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
          ],
        ),
      ) ==
      true;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<WatchEntry>>(
    valueListenable: WatchProgress.entries,
    builder: (context, _, _) {
      final on = _on;
      return Pressable(
        onTap: _press,
        builder: (context, hovered, pressed) => Squish(
          scale: pressed ? .95 : 1,
          duration: const Duration(milliseconds: 120),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            height: tvLook ? 40 : (widget.small ? 38 : 46),
            padding: EdgeInsets.symmetric(horizontal: widget.small ? 14 : 18),
            decoration: widget.small && !tvLook ? smallControl(hovered, on: on) : Look.box(
              borderRadius: BorderRadius.circular(tvLook ? 14 : Look.control),
              color: hovered ? Look.fillStrong : Look.fillHover,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_busy)
                  SizedBox.square(dimension: 15, child: CircularProgressIndicator(strokeWidth: 2, color: VyseColors.text))
                else
                  Icon(on ? Icons.check_circle_rounded : Icons.done_all_rounded, size: widget.small ? 17 : 19, color: on ? watchedGreen : VyseColors.text),
                const SizedBox(width: 7),
                ownText(on ? tr('All watched') : tr('Mark all watched'), style: TextStyle(color: VyseColors.text, fontWeight: widget.small ? FontWeight.w600 : FontWeight.w700, fontSize: widget.small ? 13 : 14.5)),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// A small round tick: green and filled when watched, faint when not.
class WatchedTick extends StatelessWidget {
  const WatchedTick({super.key, required this.seen, this.size = 18, this.hovered = false});
  final bool seen;
  final double size;
  final bool hovered;

  @override
  Widget build(BuildContext context) => Icon(
    seen ? Icons.check_circle_rounded : Icons.check_circle_outline_rounded,
    size: size,
    color: seen ? watchedGreen : Colors.white.withValues(alpha: hovered ? .85 : .4),
  );
}

/// Top-right corner watched indicator for poster cards (films finished, or shows with watched episodes).
class WatchedCardBadge extends StatelessWidget {
  const WatchedCardBadge({super.key, required this.media});
  final Media media;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<WatchEntry>>(
    valueListenable: WatchProgress.entries,
    builder: (context, _, _) {
      final entry = WatchProgress.find(media);
      final watched = entry != null && (entry.finished || entry.episodesFinished > 0);
      if (!watched) return const SizedBox.shrink();
      return DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xCC0D1117),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: Icon(Icons.check_rounded, size: 13, color: watchedGreen),
        ),
      );
    },
  );
}
