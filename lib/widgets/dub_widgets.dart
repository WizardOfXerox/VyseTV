import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/lang.dart';
import '../core/look.dart';
import '../core/theme.dart';
import '../data/anime/anime_dubs.dart';
import '../data/anime/anime_links.dart';
import '../data/app_settings.dart';
import '../data/catalog/tmdb.dart' show Media;
import 'common.dart';

/// A small tag on an anime's cover: it can be heard in English. With [episode], that episode of
/// it can, and one whose dub isn't out says the day it is due (nothing when nobody has said).
/// Draws nothing for a title without a dub, or before the list of them is here.
class DubTag extends StatelessWidget {
  const DubTag({super.key, required this.id, this.idMal, this.episode, this.size = 8.5});

  /// AniList's id, and MyAnimeList's where it is known.
  final int id;
  final int? idMal;
  final int? episode;

  /// The size of its words.
  final double size;

  /// Whether there is anything to say, for a row that leaves room for it.
  static bool shows(int id, {int? idMal, int? episode}) {
    final d = AnimeDubs.data.value;
    if (episode == null) return d.has(id, idMal: idMal);
    final wait = d.waitFor(id, episode, DateTime.now());
    return wait == null ? d.has(id, idMal: idMal) : wait.due != null;
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<DubData>(
    valueListenable: AnimeDubs.data,
    builder: (context, d, _) {
      if (!shows(id, idMal: idMal, episode: episode)) return const SizedBox.shrink();
      final due = episode == null ? null : d.waitFor(id, episode!, DateTime.now())?.due;
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: .65), borderRadius: BorderRadius.circular(4)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.mic_rounded, size: size + 2, color: due == null ? VyseColors.accent : VyseColors.textDim),
          const SizedBox(width: 2),
          ownText(
            due == null ? tr('Dub') : dubDay(due),
            maxLines: 1,
            style: TextStyle(fontSize: size, fontWeight: FontWeight.w800, letterSpacing: tracking(.4), color: due == null ? Colors.white : VyseColors.textDim),
          ),
        ]),
      );
    },
  );
}

/// [DubTag] for any title: an anime from AniList, or TMDB's copy of one. With [season] and
/// [episode], that episode of it.
class MediaDubTag extends StatelessWidget {
  const MediaDubTag({super.key, required this.media, this.season, this.episode, this.size = 9});
  final Media media;
  final int? season;
  final int? episode;
  final double size;

  @override
  Widget build(BuildContext context) => media.anime
      ? DubTag(id: media.id, episode: episode, size: size)
      : ValueListenableBuilder<int>(
          valueListenable: AnimeLinks.changes,
          builder: (context, _, _) => switch (AnimeLinks.of(media, season: season, episode: episode)) {
            final at? => DubTag(id: at.id, episode: media.isTv && episode != null ? at.episode : null, size: size),
            null => const SizedBox.shrink(),
          },
        );
}

/// The day a dub is due: "Today", "Tomorrow", "6 Jan".
String dubDay(DateTime at) {
  final now = DateTime.now();
  final days = DateTime(at.year, at.month, at.day).difference(DateTime(now.year, now.month, now.day)).inHours / 24;
  return switch (days.round()) {
    0 => tr('Today'),
    1 => tr('Tomorrow'),
    _ => tr('{day} {month}', {'day': at.day, 'month': fmtMonth(at.month)}),
  };
}

/// What it says when an episode is held back for its dub.
String dubWaitText(int episode, DubWait wait) => switch (wait.due) {
  final due? => tr('The dub of episode {n} comes out: {day}', {'n': episode, 'day': dubDay(due)}),
  null => tr("The dub of episode {n} isn't out yet", {'n': episode}),
};

/// Sub or dub: which version Play and the episode list start on. Every server that has the dub
/// is tried first; with none, it plays the original. The player's Sources list (and its Audio
/// tab) can still switch either way, and that choice comes back here.
class SubDubSwitch extends StatelessWidget {
  const SubDubSwitch({super.key, this.small = false, this.dub, this.onPick});

  /// With [onPick], a choice of the page's own, on [dub] now: the setting stays as it is.
  final bool? dub;
  final ValueChanged<bool>? onPick;

  /// Beside a row's title.
  final bool small;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
    valueListenable: AppSettings.animeAudio,
    builder: (context, audio, _) {
      final dub = this.dub ?? audio.isNotEmpty;
      void pick(bool dub) => onPick == null ? AppSettings.animeAudio.set(dub ? 'English' : '') : onPick!(dub);
      Widget side(String label, bool on, VoidCallback pick) => Pressable(
        onTap: on ? () {} : pick,
        builder: (context, hovered, _) => AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          height: small ? 20 : 28,
          padding: EdgeInsets.symmetric(horizontal: small ? 9 : 13),
          alignment: Alignment.center,
          decoration: Look.box(
            borderRadius: BorderRadius.circular(5),
            color: on ? Colors.white : VyseColors.ink.withValues(alpha: hovered ? .08 : 0),
          ),
          child: ownText(
            label,
            style: TextStyle(color: on ? Colors.black : (hovered ? VyseColors.text : VyseColors.textDim), fontWeight: FontWeight.w700, fontSize: small ? 11.5 : 13, letterSpacing: 0),
          ),
        ),
      );
      return Tooltip(
        message: onPick != null ? '' : dub ? tr('{audio} dub where there is one', {'audio': audio}) : tr('Japanese audio with subtitles'),
        child: Container(
          height: small ? 26 : 38,
          padding: EdgeInsets.all(small ? 3 : 4),
          decoration: Look.box(
            borderRadius: BorderRadius.circular(8),
            color: VyseColors.ink.withValues(alpha: .06),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            side(tr('Sub'), !dub, () => pick(false)),
            side(tr('Dub'), dub, () => pick(true)),
          ]),
        ),
      );
    },
  );
}
