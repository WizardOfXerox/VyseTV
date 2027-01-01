import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/format.dart';
import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/nav_sections.dart' show NavLayout;
import '../../core/theme.dart';
import '../../data/app_settings.dart';
import '../../data/catalog/meta_addons.dart';
import '../../data/catalog/tmdb.dart';
import '../../data/downloads/download_engine.dart' show DownloadNotifier;
import '../../data/downloads/downloads.dart' show Downloads;
import '../../data/downloads/episode_batch.dart';
import '../../data/playback/watch_progress.dart';
import '../../dpad/dpad_traversal.dart' show Dpad, DpadRail;
import '../downloads/downloads_page.dart' show playMaybeDownloaded;
import '../player/player_page.dart';
import '../../widgets/common.dart';
import '../../widgets/section_chrome.dart' show NetImage;
import '../../widgets/watched_marks.dart';
import '../../core/look.dart';
import '../../widgets/liquid.dart';
import '../../data/catalog/local_text.dart';
import '../../widgets/story.dart';

const _still = 'https://image.tmdb.org/t/p/w780';
const _thumb = 'https://image.tmdb.org/t/p/w300';

/// An episode as the explorer shows it (from TMDB, or for anime from AniList's sources).
class ExplorerEpisode {
  const ExplorerEpisode(this.number, this.name, this.overview, this.still, this.thumb, this.aired, this.runtime, this.rating, {this.notOut, this.filler = false, this.recap = false});
  final int number;
  final String name;
  final String overview;
  final String? still; // full-size image URL
  final String? thumb; // small image URL
  final DateTime? aired;
  final int? runtime;
  final double rating;
  final bool? notOut; // known to be (or not be) out yet; null: go by the air date
  final bool filler;
  final bool recap;

  factory ExplorerEpisode.fromTmdb(Map<String, dynamic> j) {
    final still = j['still_path'] as String?;
    return ExplorerEpisode(
      j['episode_number'] as int,
      (j['name'] as String?)?.trim().isNotEmpty == true ? j['name'] as String : 'Episode ${j['episode_number']}',
      (j['overview'] as String?) ?? '',
      still == null ? null : '$_still$still',
      still == null ? null : '$_thumb$still',
      DateTime.tryParse((j['air_date'] as String?) ?? ''),
      (j['runtime'] as num?)?.toInt(),
      (j['vote_average'] as num?)?.toDouble() ?? 0,
    );
  }

  bool get upcoming => notOut ?? (aired != null && aired!.isAfter(DateTime.now()));
}

/// Seasons as a typographic index; episodes as stops on a timeline you scrub like a seek bar,
/// with the episode under your pointer previewed live above it. Long seasons are seen through a
/// window (12 stops on phones, up to 30 on wide screens) that slides along, and "Go to #" glides
/// it to any episode.
class EpisodeExplorer extends StatefulWidget {
  const EpisodeExplorer({super.key, required Media this.show, required this.seasons}) : episodes = null, backdrop = null, onPlay = null, marks = null;

  /// One run of episodes with no seasons (anime, numbered straight through), played by [onPlay]
  /// and marked watched under [marks].
  const EpisodeExplorer.list({super.key, required Future<List<ExplorerEpisode>> this.episodes, this.backdrop, this.onPlay, this.marks})
    : show = null,
      seasons = const [];

  final Media? show;
  final List<Season> seasons;
  final Future<List<ExplorerEpisode>>? episodes;
  final void Function(ExplorerEpisode episode)? onPlay;

  /// Shown for episodes without their own still (list mode).
  final String? backdrop;

  /// List mode: the title the episodes are marked watched under (season 0), if they can be.
  final Media? marks;

  @override
  State<EpisodeExplorer> createState() => _EpisodeExplorerState();
}

class _EpisodeExplorerState extends State<EpisodeExplorer> with SingleTickerProviderStateMixin {
  static final _cache = <String, Future<List<ExplorerEpisode>>>{};

  late Season? _season = widget.seasons.isEmpty ? null : widget.seasons.firstWhere((s) => s.number == 1, orElse: () => widget.seasons.first);
  late Future<List<ExplorerEpisode>> _episodes = widget.episodes ?? _load(_season!);
  int _picked = 0; // episode index in the season
  int _start = 0; // first episode shown on the timeline (long seasons are viewed through a window)
  int _size = 1 << 30; // episodes per window, worked out from the width
  final _focus = FocusNode();
  final _goto = TextEditingController();

  // The Play and mark buttons of each preview shown ("3/play": the third shown), so the
  // explorer's own keys, which change the episode under the ring, can take the ring to the same
  // button of the next one. A new set for each preview: the one going still fades out (and a
  // held arrow can come back to an episode before it has).
  final _buttons = <String, FocusNode>{};
  int _shownNo = 0;
  String? _shownKey;
  FocusNode _button(String which) => _buttons.putIfAbsent('$_shownNo/$which', () => FocusNode(debugLabel: 'episode $which'));

  /// Counts a new preview when the episode shown changes; forgets the buttons of old ones.
  void _counted(String key) {
    if (key == _shownKey) return;
    _shownKey = key;
    _shownNo++;
    _buttons.removeWhere((k, n) {
      final old = int.parse(k.split('/').first) < _shownNo - 30; // long gone from the screen
      if (old) n.dispose();
      return old;
    });
  }

  // the window glides between starts instead of jumping
  late final _slide = AnimationController(vsync: this, duration: const Duration(milliseconds: 520))..addListener(() => setState(() {}));
  double _from = 0, _to = 0;

  /// Where the window is right now, between episodes while it glides.
  double get _shown => _slide.isAnimating ? _from + (_to - _from) * Curves.easeOutCubic.transform(_slide.value) : _start.toDouble();

  void _moveTo(int start, {bool glide = true}) {
    if (!glide) {
      _slide.stop();
      setState(() => _start = start);
      return;
    }
    _from = _shown;
    _to = start.toDouble();
    _start = start;
    _slide.forward(from: 0);
  }

  /// Pick an episode and slide the window so it's in view.
  void _select(int i, int count) {
    final picked = i.clamp(0, count - 1);
    var start = _start;
    if (picked < start) start = picked;
    if (picked >= start + _size) start = picked - _size + 1;
    setState(() => _picked = picked);
    if (start != _start) _moveTo(start);
  }

  /// One request per season, shared; a failed one is forgotten so reopening retries.
  Future<List<ExplorerEpisode>> _load(Season s) =>
      LocalText.episodes(widget.show!, s.number, _english(s), (e) => (number: e.number, name: e.name, overview: e.overview));

  Future<List<ExplorerEpisode>> _english(Season s) {
    final show = widget.show!;
    // a title from a metadata addon: the episodes its details list (kept with them)
    if (show.isAddon) {
      return MetaAddons.meta(show)
          .then((m) => [
                for (final v in m.season(s.number))
                  ExplorerEpisode(v.episode, v.name, v.overview, v.thumbnail, v.thumbnail, v.released, v.runtime, 0),
              ])
          .catchError((Object _) => const <ExplorerEpisode>[]);
    }
    final key = '${show.id}/${s.number}';
    return _cache[key] ??= Tmdb.get('/tv/${show.id}/season/${s.number}')
        .then((json) => (json['episodes'] as List).cast<Map<String, dynamic>>().map(ExplorerEpisode.fromTmdb).toList())
        .catchError((Object _) {
          _cache.remove(key);
          return const <ExplorerEpisode>[];
        });
  }

  void _pickSeason(Season s) {
    if (s == _season) return;
    _slide.stop();
    setState(() {
      _season = s;
      _episodes = _load(s);
      _picked = 0;
      _start = 0;
    });
  }

  @override
  void dispose() {
    _slide.dispose();
    _focus.dispose();
    _goto.dispose();
    for (final n in _buttons.values) {
      n.dispose();
    }
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e, List<ExplorerEpisode> eps) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final count = eps.length;
    final from = _picked.clamp(0, count - 1);
    if (e.logicalKey == onwardKey && _picked < count - 1) {
      _select(_picked + 1, count);
    } else if (e.logicalKey == backwardKey && _picked > 0) {
      _select(_picked - 1, count);
    } else {
      return KeyEventResult.ignored;
    }
    if (_picked != from) _carry();
    return KeyEventResult.handled;
  }

  /// The ring was on the shown episode's Play (or its mark): once the next one is built, it goes
  /// to the same button there. Left to the kit, it went to whichever was nearest where the old
  /// one was, and a shorter title moves the buttons up: from Play it landed on the mark.
  void _carry() {
    final was = _shownNo;
    final which = [for (final w in const ['play', 'mark']) if (_buttons['$was/$w']?.hasPrimaryFocus ?? false) w].firstOrNull;
    if (which == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _shownNo == was) return;
      // (an episode not out yet has no mark, and its Play takes no focus: the kit decides then)
      for (final w in [which, 'play']) {
        final n = _buttons['$_shownNo/$w'];
        if (n != null && n.context != null && n.canRequestFocus && n.context!.mounted) {
          Dpad.giveFocus(n);
          return;
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final seasons = widget.seasons;

    // The seasons are one list to a D-pad, and so is the episode beside them (below them on a
    // phone): sideways from any season reaches the episode, on its Play button, and back from
    // there lands on the season showing, not on whichever season happens to be level with it.
    final index = phone
        ? DpadRail(
            child: SizedBox(
              height: 74,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final s in seasons)
                    _SeasonNumber(season: s, selected: s == _season, horizontal: true, onTap: () => _pickSeason(s)),
                ],
              ),
            ),
          )
        : DpadRail(
            axis: Axis.vertical,
            child: SizedBox(
              width: 180,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 460),
                child: EdgeFade(
                  shader: (r) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.white, Colors.white, Colors.transparent],
                    stops: [0, .88, 1],
                  ).createShader(r),
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(bottom: 30),
                    children: [
                      for (final s in seasons) _SeasonNumber(season: s, selected: s == _season, onTap: () => _pickSeason(s)),
                    ],
                  ),
                ),
              ),
            ),
          );

    final stage = FutureBuilder<List<ExplorerEpisode>>(
      future: _episodes,
      builder: (context, snap) {
        final eps = snap.data;
        if (eps == null) {
          return SizedBox(
            height: 320,
            child: Center(child: CircularProgressIndicator(strokeWidth: 2, color: VyseColors.textDim)),
          );
        }
        if (eps.isEmpty) {
          return SizedBox(
            height: 200,
            child: Center(
              child: ownText(
                _season == null ? tr('No episodes listed yet.') : tr('No episodes listed for this season yet.'),
                style: TextStyle(color: VyseColors.textDim),
              ),
            ),
          );
        }
        final i = _picked.clamp(0, eps.length - 1);
        _counted('${_season?.number}/${eps[i].number}');
        final title = widget.show ?? widget.marks;
        final sn = _season?.number ?? 0;
        return ValueListenableBuilder<List<WatchEntry>>(
          valueListenable: WatchProgress.entries,
          builder: (context, _, _) {
            final entry = title == null ? null : WatchProgress.find(title);
            bool seen(ExplorerEpisode e) => title != null && WatchProgress.seenIn(entry, title.key, WatchProgress.itemKey(season: sn, episode: e.number));
            EpisodeMark mark(ExplorerEpisode e) => (season: sn, number: e.number, name: e.name, runtime: e.runtime);
            final out = [for (final e in eps) if (!e.upcoming) e];
            final seenOut = out.where(seen).length;
            final whole = seenOut == out.length;
            final focusBlock = Focus(
          focusNode: _focus,
          onKeyEvent: (n, e) => _onKey(n, e, eps),
          child: DpadRail(
           axis: Axis.vertical,
           child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                switchInCurve: Curves.easeOutCubic,
                transitionBuilder: (child, a) => FadeTransition(
                  opacity: a,
                  child: SlideTransition(
                    position: Tween(begin: Offset(.015 * onward, 0), end: Offset.zero).animate(a),
                    child: child,
                  ),
                ),
                layoutBuilder: (current, previous) =>
                    Stack(alignment: AlignmentDirectional.topStart, children: [...previous, ?current]),
                child: _Preview(
                  key: ValueKey('${_season?.number}/${eps[i].number}'),
                  show: widget.show,
                  season: _season,
                  episode: eps[i],
                  backdrop: widget.backdrop,
                  onPlay: widget.onPlay,
                  compact: phone,
                  seen: seen(eps[i]),
                  onMark: title == null || eps[i].upcoming ? null : () => setEpisodesWatched(context, title, [mark(eps[i])], watched: !seen(eps[i])),
                  playNode: _button('play'),
                  markNode: _button('mark'),
                ),
              ),
              const SizedBox(height: 26),
              LayoutBuilder(
                builder: (context, box) {
                  // About one stop per 34px, 12-30 stops; anything longer gets the zoom window.
                  _size = phone ? 12 : (box.maxWidth / 34).floor().clamp(12, 30);
                  final long = eps.length > _size;
                  final last = math.max(0, eps.length - _size);
                  final target = long ? _start.clamp(0, last) : 0;
                  // mid-glide the window sits between two episodes: one extra stop slides in
                  final pos = long ? _shown.clamp(0.0, last.toDouble()) : 0.0;
                  final start = pos.floor();
                  final shift = pos - start;
                  final end = long ? math.min(eps.length, start + _size + (shift > 0 ? 1 : 0)) : eps.length;
                  void pick(int k) {
                    if (k != _picked) setState(() => _picked = k);
                    _focus.requestFocus();
                  }

                  final timeline = _Timeline(
                    episodes: eps.sublist(start, end),
                    offset: start,
                    slots: long ? _size : eps.length,
                    shift: shift,
                    picked: i,
                    onPick: pick,
                    seen: {for (final e in eps) if (seen(e)) e.number},
                  );
                  if (!long) return timeline;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _RangeBar(
                        total: eps.length,
                        start: target,
                        size: _size,
                        picked: i,
                        goto: _goto,
                        onMove: (v) => _moveTo(v, glide: false),
                        onStep: _moveTo,
                        onJump: (k) => _select(k, eps.length),
                      ),
                      const SizedBox(height: 10),
                      timeline,
                    ],
                  );
                },
              ),
            ],
          ),
          ),
        );
            if (title == null || out.isEmpty) return focusBlock;
            // (outside the explorer's own keys: Left and Right here don't change the episode)
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                focusBlock,
                const SizedBox(height: 16),
                _SeasonMarks(
                  seen: seenOut,
                  out: out.length,
                  whole: _season != null,
                  done: whole,
                  onTap: () => setEpisodesWatched(
                    context,
                    title,
                    [for (final e in out) mark(e)],
                    watched: !whole,
                    what: _season == null ? tr('All episodes') : (sn == 0 ? tr('Specials') : tr('Season {sn}', {'sn': sn})),
                  ),
                  onDownloadBatch: NavLayout.downloadsHere && widget.show != null && _season != null
                      ? () => _downloadSeasonBatch(context, widget.show!, sn, out, seen)
                      : null,
                ),
              ],
            );
          },
        );
      },
    );

    if (seasons.isEmpty) return stage;
    if (phone) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [index, const SizedBox(height: 18), stage]);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        index,
        const SizedBox(width: 48, height: 400),
        Expanded(child: stage),
      ],
    );
  }
}

/// "03" in big type. Outlined until chosen, then solid with an accent tick and its details.
class _SeasonNumber extends StatelessWidget {
  const _SeasonNumber({required this.season, required this.selected, required this.onTap, this.horizontal = false});
  final Season season;
  final bool selected;
  final bool horizontal;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final label = season.number == 0 ? 'SP' : season.number.toString().padLeft(2, '0');
    return Pressable(
      tooltip: LocalText.name(season.name),
      onTap: onTap,
      railEntry: selected,
      builder: (context, hovered, _) {
        final numeral = ownText(
          label,
          style: selected
              ? TextStyle(fontSize: 46, height: 1, fontWeight: FontWeight.w900, letterSpacing: -2, color: VyseColors.text)
              : TextStyle(
                  fontSize: 46,
                  height: 1,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -2,
                  foreground: Paint()
                    ..style = PaintingStyle.stroke
                    ..strokeWidth = 1.4
                    ..color = VyseColors.ink.withValues(alpha: hovered ? .7 : .28),
                ),
        );
        final meta = AnimatedOpacity(
          opacity: selected || hovered ? 1 : 0,
          duration: const Duration(milliseconds: 180),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              ownText(
                season.number == 0 ? tr('Specials') : trn(season.episodes, '{n} episodes', '{n} episodes'),
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
              ),
              if (season.year != null)
                ownText(season.year!, style: TextStyle(fontSize: 11, color: VyseColors.textFaint)),
            ],
          ),
        );
        return Padding(
          padding: EdgeInsetsDirectional.only(bottom: horizontal ? 0 : 10, end: horizontal ? 20 : 0),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                width: 3,
                height: selected ? 30 : 0,
                margin: const EdgeInsetsDirectional.only(end: 10),
                decoration: BoxDecoration(color: VyseColors.accent, borderRadius: BorderRadius.circular(2)),
              ),
              numeral,
              const SizedBox(width: 10),
              meta,
            ],
          ),
        );
      },
    );
  }
}

/// The chosen episode: still on one side, its details on the other (stacked on phones).
class _Preview extends StatelessWidget {
  const _Preview({
    super.key,
    required this.show,
    required this.season,
    required this.episode,
    required this.compact,
    this.backdrop,
    this.onPlay,
    this.seen = false,
    this.onMark,
    this.playNode,
    this.markNode,
  });
  final Media? show; // null: played by [onPlay] (anime)
  final bool seen;

  /// Its Play's and its mark's focus, kept by the explorer (see _carry).
  final FocusNode? playNode;
  final FocusNode? markNode;

  /// Marks it watched or unwatched (null: it can't be: not out yet, or nothing to mark it under).
  final VoidCallback? onMark;
  final Season? season; // null: numbered straight through
  final ExplorerEpisode episode;
  final String? backdrop;
  final void Function(ExplorerEpisode episode)? onPlay;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final e = episode;
    final s = season, show = this.show;
    final code = s == null
        ? tr('Episode {number}', {'number': e.number})
        : tr('Season {number}, episode {number2}', {'number': s.number, 'number2': e.number});
    final art = e.still ?? show?.backdrop() ?? backdrop;
    final still = AspectRatio(
      aspectRatio: 16 / 9,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: VyseColors.surfaceHi,
          borderRadius: BorderRadius.circular(22),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (art != null)
              LayoutBuilder(
                builder: (context, c) => CachedNetworkImage(
                  imageUrl: art,
                  httpHeaders: NetImage.effectiveHeaders(art),
                  fit: BoxFit.cover,
                  memCacheWidth: NetImage.decodeWidthFor(context, c.maxWidth, most: 3840),
                  fadeInDuration: const Duration(milliseconds: 250),
                  placeholder: (_, _) => ColoredBox(color: VyseColors.surfaceHi),
                ),
              ),
            // big faint episode number in the corner of the frame
            PositionedDirectional(
              end: 14,
              bottom: -6,
              child: ownText(
                e.number.toString().padLeft(2, '0'),
                style: TextStyle(
                  fontSize: compact ? 64 : 96,
                  height: leading(1),
                  fontWeight: FontWeight.w900,
                  letterSpacing: -4,
                  color: VyseColors.ink.withValues(alpha: .18),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        ownText(code, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: VyseColors.textDim)),
        const SizedBox(height: 8),
        ownText(
          LocalText.name(e.name),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: compact ? 22 : 28, fontWeight: FontWeight.w800, letterSpacing: tracking(-.8), height: leading(1.1)),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 14,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (e.aired != null)
              ownText(
                e.upcoming
                    ? tr('Airs {day} {month} {year}', {'day': e.aired!.day, 'month': fmtMonth(e.aired!.month), 'year': e.aired!.year})
                    : tr('{day} {month} {year}', {'day': e.aired!.day, 'month': fmtMonth(e.aired!.month), 'year': e.aired!.year}),
                style: TextStyle(fontSize: 13, color: VyseColors.textSoft),
              ),
            if (e.runtime != null && e.runtime! > 0)
              ownText(fmtRuntime(e.runtime!), style: TextStyle(fontSize: 13, color: VyseColors.textSoft)),
            if (e.rating > 0 && !AppSettings.hideSpoilers.value)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.star_rounded, size: 15, color: VyseColors.star),
                  const SizedBox(width: 3),
                  ownText(
                    e.rating.toStringAsFixed(1),
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: VyseColors.star),
                  ),
                ],
              ),
            if (e.filler)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  color: VyseColors.accent.withValues(alpha: .2),
                ),
                child: Text(tr('Filler'), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: VyseColors.accent)),
              ),
            if (e.recap)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  color: VyseColors.ink.withValues(alpha: .12),
                ),
                child: Text(tr('Recap'), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: VyseColors.textSoft)),
              ),
          ],
        ),
        const SizedBox(height: 12),
        ValueListenableBuilder<bool>(
          valueListenable: AppSettings.hideSpoilers,
          builder: (context, hide, _) => Story(
            text: hide ? '' : e.overview,
            builder: (context, plot) => ownText(
              hide ? tr('Episode synopsis hidden by Spoiler Guard.') : (plot.isEmpty ? tr('No synopsis yet.') : plot),
              maxLines: compact ? 4 : 5,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13.5, height: 1.6, color: VyseColors.textSoft),
            ),
          ),
        ),
        if (show != null && s != null) ...[
          const SizedBox(height: 18),
          // (an episode listed for a later date can still be tried: the dates are sometimes
          // wrong, two episodes come out together, and the sources may have it already)
          _PlayEpisode(
            focusNode: playNode,
            label: e.upcoming ? tr('Try E{number}', {'number': e.number}) : tr('Play E{number}', {'number': e.number}),
            enabled: true,
            onTap: () => playMaybeDownloaded(
              context,
              show,
              episode: PlayerEpisode(season: s.number, number: e.number, name: e.name, runtime: e.runtime),
            ),
          ),
        ] else if (onPlay != null) ...[
          const SizedBox(height: 18),
          _PlayEpisode(focusNode: playNode, label: e.upcoming ? tr('Try E{number}', {'number': e.number}) : tr('Play E{number}', {'number': e.number}), enabled: true, onTap: () => onPlay!(e)),
        ],
        // under Play, not beside it: Left and Right from Play change the episode
        if (onMark != null) ...[
          const SizedBox(height: 10),
          _MarkEpisode(seen: seen, onTap: onMark!, focusNode: markNode),
        ],
      ],
    );

    if (compact) return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [still, const SizedBox(height: 18), info]);
    return LayoutBuilder(
      builder: (context, c) => Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(width: math.min(560, c.maxWidth * .52), child: still),
          const SizedBox(width: 30),
          Expanded(child: info),
        ],
      ),
    );
  }
}

/// "Mark watched" / "Watched" for the episode on show.
class _MarkEpisode extends StatelessWidget {
  const _MarkEpisode({required this.seen, required this.onTap, this.focusNode});
  final bool seen;
  final VoidCallback onTap;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    focusNode: focusNode,
    builder: (context, hovered, pressed) => Squish(
      scale: pressed ? .95 : 1,
      duration: const Duration(milliseconds: 120),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        height: 34,
        padding: const EdgeInsetsDirectional.fromSTEB(9, 0, 15, 0),
        decoration: Look.box(
          color: seen ? watchedGreen.withValues(alpha: hovered ? .2 : .12) : Colors.white.withValues(alpha: hovered ? .14 : .06),
          borderRadius: BorderRadius.circular(22),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            WatchedTick(seen: seen, hovered: hovered),
            const SizedBox(width: 8),
            ownText(seen ? tr('Watched') : tr('Mark watched'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    ),
  );
}

/// Under the timeline: how much of the season is watched, and the whole of it marked at once.
class _SeasonMarks extends StatelessWidget {
  const _SeasonMarks({required this.seen, required this.out, required this.whole, required this.done, required this.onTap, this.onDownloadBatch});
  final int seen;
  final int out; // episodes out so far
  final bool whole; // a season (false: an anime's run, numbered straight through)
  final bool done; // every one out is watched
  final VoidCallback onTap;
  final VoidCallback? onDownloadBatch;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 12,
    runSpacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text(
        trn(seen, '{n} of {out} watched', '{n} of {out} watched', {'out': out}),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: seen > 0 ? watchedGreen : VyseColors.textFaint),
      ),
      Pressable(
        onTap: onTap,
        builder: (context, hovered, pressed) => AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: Look.box(
            color: Colors.white.withValues(alpha: hovered ? .13 : .05),
            borderRadius: BorderRadius.circular(19),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(done ? Icons.remove_done_rounded : Icons.done_all_rounded, size: 15, color: VyseColors.textDim),
              const SizedBox(width: 6),
              ownText(
                whole
                    ? (done ? tr('Mark season unwatched') : tr('Mark season watched'))
                    : (done ? tr('Mark all unwatched') : tr('Mark all watched')),
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
      if (onDownloadBatch != null)
        Pressable(
          onTap: onDownloadBatch!,
          builder: (context, hovered, pressed) => AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: Look.box(
              color: Colors.white.withValues(alpha: hovered ? .13 : .05),
              borderRadius: BorderRadius.circular(19),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.download_rounded, size: 15, color: VyseColors.textDim),
                const SizedBox(width: 6),
                Text(tr('Download episodes…'), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
        ),
    ],
  );
}

Future<void> _downloadSeasonBatch(
  BuildContext context,
  Media show,
  int season,
  List<ExplorerEpisode> episodes,
  bool Function(ExplorerEpisode) seen,
) async {
  final unwatched = {for (final e in episodes) if (!seen(e)) e.number};
  final selected = unwatched.isNotEmpty ? {...unwatched} : {for (final e in episodes) e.number};
  var audioPref = defaultAudioPrefFor(show);
  int? maxHeight;
  final result = await showVyseDialog<({List<ExplorerEpisode> episodes, AudioTrackPref audio, int? maxHeight, bool pickStream})>(
    context: context,
    useRootNavigator: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => VyseAlertDialog(
        backgroundColor: VyseColors.surfaceHi,
        title: ownText((season == 0 ? tr('Download Specials') : tr('Download Season {season}', {'season': season})), style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
        content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460, maxHeight: 440),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    ChoiceChip(label: Text(tr('Sub')), selected: audioPref == AudioTrackPref.sub, onSelected: (_) => setState(() => audioPref = AudioTrackPref.sub)),
                    const SizedBox(width: 6),
                    ChoiceChip(label: Text(tr('Dub')), selected: audioPref == AudioTrackPref.dub, onSelected: (_) => setState(() => audioPref = AudioTrackPref.dub)),
                    const SizedBox(width: 6),
                    ChoiceChip(label: Text(tr('Any audio')), selected: audioPref == AudioTrackPref.any, onSelected: (_) => setState(() => audioPref = AudioTrackPref.any)),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final q in <(int?, String)>[
                      (null, tr('Best')),
                      (2160, '4K'),
                      (1080, '1080p'),
                      (720, '720p'),
                      (480, '480p'),
                    ]) ...[
                      ChoiceChip(
                        label: Text(q.$2),
                        selected: maxHeight == q.$1,
                        onSelected: (_) => setState(() => maxHeight = q.$1),
                      ),
                      const SizedBox(width: 6),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 6),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    ActionChip(label: Text(tr('All')), onPressed: () => setState(() => selected.addAll(episodes.map((e) => e.number)))),
                    const SizedBox(width: 6),
                    if (unwatched.isNotEmpty) ...[
                      ActionChip(label: Text(tr('Unwatched')), onPressed: () => setState(() => selected..clear()..addAll(unwatched))),
                      const SizedBox(width: 6),
                    ],
                    ActionChip(label: Text(tr('Clear')), onPressed: () => setState(selected.clear)),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: episodes.length,
                  itemBuilder: (_, idx) {
                    final e = episodes[idx];
                    final on = selected.contains(e.number);
                    return CheckboxListTile(
                      dense: true,
                      value: on,
                      onChanged: (v) => setState(() => v == true ? selected.add(e.number) : selected.remove(e.number)),
                      title: ownText('E${e.number.toString().padLeft(2, '0')} · ${LocalText.name(e.name)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5)),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel'))),
          if (selected.length == 1)
            TextButton(
              onPressed: () => Navigator.pop(ctx, (
                episodes: [for (final e in episodes) if (selected.contains(e.number)) e],
                audio: audioPref,
                maxHeight: maxHeight,
                pickStream: true,
              )),
              child: Text(tr('Pick stream…')),
            ),
          FilledButton(
            onPressed: selected.isEmpty ? null : () => Navigator.pop(ctx, (
              episodes: [for (final e in episodes) if (selected.contains(e.number)) e],
              audio: audioPref,
              maxHeight: maxHeight,
              pickStream: false,
            )),
            child: Text(trn(selected.length, 'Download {n}', 'Download {n}')),
          ),
        ],
      ),
    ),
  );
  if (result == null || result.episodes.isEmpty || !context.mounted) return;
  final confirmed = result.episodes;
  if (result.pickStream && confirmed.length == 1) {
    final ep = confirmed.first;
    showToast(context, Text(tr('Searching available streams…'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.travel_explore_rounded);
    final candidates = await resolveEpisodeCandidates(show, season, ep.number, ep.name, audioPref: result.audio, maxHeight: result.maxHeight);
    if (!context.mounted) return;
    if (candidates.isEmpty) {
      showToast(context, Text(tr('No matching streams found'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
      return;
    }
    final picked = await showVyseDialog<EpisodeCandidate>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => VyseAlertDialog(
        backgroundColor: VyseColors.surfaceHi,
        title: ownText('${tr('Pick stream')} · S${season.toString().padLeft(2, '0')}E${ep.number.toString().padLeft(2, '0')}', style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480, maxHeight: 380),
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: candidates.length,
            itemBuilder: (_, i) {
              final c = candidates[i];
              final metaLine = [
                if (c.displayAudio.isNotEmpty) c.displayAudio,
                if (c.quality.isNotEmpty) c.quality,
                if (c.subtitleCount > 0) trn(c.subtitleCount, '{n} sub', '{n} subs'),
              ].join(' · ');
              return ListTile(
                dense: true,
                title: ownText(c.sourceName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: ownText(
                  [metaLine, c.label].where((s) => s.isNotEmpty).join(' — '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: VyseColors.textDim),
                ),
                onTap: () => Navigator.pop(ctx, c),
              );
            },
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel')))],
      ),
    );
    if (picked == null || !context.mounted) return;
    await Downloads.instance.add(picked.request);
    if (context.mounted) {
      final info = [if (picked.displayAudio.isNotEmpty) picked.displayAudio, picked.sourceName].join(' · ');
      showToast(context, ownText(tr('Queued {info} · downloading', {'info': info}), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.download_done_rounded);
    }
    return;
  }

  showToast(context, Text(trn(confirmed.length, 'Finding streams for {n} episode(s)…', 'Finding streams for {n} episode(s)…'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.download_rounded);
  final res = await queueEpisodeDownloads(
    show,
    season,
    [for (final e in confirmed) (number: e.number, name: e.name, runtime: e.runtime)],
    audioPref: result.audio,
    maxHeight: result.maxHeight,
    onProgress: (current, total, code, state, sourceInfo) {
      if (state == 'finding') {
        unawaited(DownloadNotifier.instance.showResolving(
          enabled: AppSettings.downloadNotifications.value,
          title: show.title,
          body: tr('Finding stream for {code} ({i}/{n})', {'code': code, 'i': current, 'n': total}),
        ));
        if (context.mounted) {
          showToast(
            context,
            ownText(tr('Finding stream for {code} ({i}/{n})', {'code': code, 'i': current, 'n': total}), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            icon: Icons.travel_explore_rounded,
          );
        }
      } else if (state == 'queued' && context.mounted) {
        final label = sourceInfo == null ? code : '$code ($sourceInfo)';
        showToast(
          context,
          ownText(tr('Queued {code} · downloading', {'code': label}), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          icon: Icons.download_done_rounded,
        );
      }
    },
  );
  if (res.queued == 0) {
    unawaited(DownloadNotifier.instance.clearProgress());
  }
  if (!context.mounted) return;
  final parts = [
    if (res.queued > 0) trn(res.queued, '{n} queued', '{n} queued'),
    if (res.skipped > 0) trn(res.skipped, '{n} already in Downloads', '{n} already in Downloads'),
    if (res.failed > 0) trn(res.failed, '{n} had no direct source', '{n} had no direct source'),
  ];
  showToast(
    context,
    ownText(parts.isEmpty ? tr('Nothing queued') : parts.join(' · '), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
    icon: res.queued > 0 ? Icons.download_done_rounded : Icons.info_outline_rounded,
  );
}

class _PlayEpisode extends StatelessWidget {
  const _PlayEpisode({required this.label, required this.enabled, required this.onTap, this.focusNode});
  final String label;
  final bool enabled;
  final VoidCallback onTap;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: enabled ? onTap : null,
    focusNode: focusNode,
    // (where a D-pad comes into the episode from the seasons beside it)
    railEntry: true,
    builder: (context, hovered, pressed) => Squish(
      scale: pressed ? .95 : 1,
      duration: const Duration(milliseconds: 120),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        height: 46,
        padding: const EdgeInsetsDirectional.fromSTEB(14, 0, 20, 0),
        decoration: Look.box(
          color: !enabled ? VyseColors.ink.withValues(alpha: .08) : (hovered ? Colors.white : const Color(0xFFF1F1F5)),
          borderRadius: BorderRadius.circular(Look.control),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(enabled ? Icons.play_arrow_rounded : Icons.schedule_rounded, size: 23, color: enabled ? Colors.black : VyseColors.textDim),
            const SizedBox(width: 6),
            ownText(
              label,
              style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: enabled ? Colors.black : VyseColors.textDim),
            ),
          ],
        ),
      ),
    ),
  );
}

/// The season as a seek bar: one stop per episode. Drag (or hover-and-click) along it and the
/// preview follows the stop under the pointer; a small floating card names the hovered episode.
class _Timeline extends StatefulWidget {
  const _Timeline({required this.episodes, required this.picked, required this.onPick, this.offset = 0, int? slots, this.shift = 0, this.seen = const {}})
    : slots = slots ?? episodes.length;

  /// The numbers of the episodes watched: their stops are green.
  final Set<int> seen;

  /// The episodes in view; [offset] is the season index of the first one. [picked] and [onPick]
  /// use season indexes, so the chosen episode may sit outside the window.
  final List<ExplorerEpisode> episodes;
  final int offset;
  final int picked;
  final ValueChanged<int> onPick;

  /// Stops the track has room for, and how far (in stops) they're slid left while the window
  /// glides; during a glide one extra episode is in [episodes], sliding in from the edge.
  final int slots;
  final double shift;

  @override
  State<_Timeline> createState() => _TimelineState();
}

class _TimelineState extends State<_Timeline> {
  int? _hover;

  int _at(double x, double w) {
    final n = widget.episodes.length, slots = widget.slots;
    if (n == 1 || slots <= 1) return widget.offset;
    return widget.offset + ((x - _pad) / (w - _pad * 2) * (slots - 1) + widget.shift).round().clamp(0, n - 1);
  }

  static const _pad = 14.0;

  /// 1 on the track, fading to 0 one stop's width past either end.
  static double _edgeFade(double x, double w, int slots) {
    final step = slots <= 1 ? w : (w - _pad * 2) / (slots - 1);
    final out = x < _pad ? _pad - x : (x > w - _pad ? x - (w - _pad) : 0.0);
    return (1 - out / step).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final eps = widget.episodes;
    final n = eps.length;
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth;
        final slots = widget.slots, shift = widget.shift;
        double along(double x) => Lang.rtl ? w - x : x; // (from the side the season starts at)
        double xOf(int i) => n == 1 || slots <= 1 ? w / 2 : _pad + (w - _pad * 2) * (i - shift) / (slots - 1);
        final rel = widget.picked - widget.offset; // may be outside 0..n-1
        final fillTo = (rel < 0 ? _pad : (rel >= n ? w - _pad : xOf(rel))).clamp(_pad, w - _pad);
        final hover = _hover == null ? null : _hover! - widget.offset;
        final dense = (w - _pad * 2) / math.max(1, slots - 1) < 26;

        return MouseRegion(
          cursor: SystemMouseCursors.click,
          onHover: (e) => setState(() => _hover = _at(along(e.localPosition.dx), w)),
          onExit: (_) => setState(() => _hover = null),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => widget.onPick(_at(along(d.localPosition.dx), w)),
            onHorizontalDragStart: (d) => widget.onPick(_at(along(d.localPosition.dx), w)),
            onHorizontalDragUpdate: (d) {
              final i = _at(along(d.localPosition.dx), w);
              setState(() => _hover = i);
              widget.onPick(i);
            },
            onHorizontalDragEnd: (_) => setState(() => _hover = null),
            child: SizedBox(
              height: 92,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // track
                  Positioned(
                    left: _pad,
                    right: _pad,
                    top: 55,
                    child: Container(height: 2, color: VyseColors.ink.withValues(alpha: .1)),
                  ),
                  // watched-so-far fill up to the chosen stop
                  AnimatedPositionedDirectional(
                    duration: const Duration(milliseconds: 260),
                    curve: Curves.easeOutCubic,
                    start: _pad,
                    width: math.max(0, fillTo - _pad),
                    top: 55,
                    child: Container(
                      height: 2,
                      decoration: BoxDecoration(
                        color: VyseColors.accent,
                      ),
                    ),
                  ),
                  for (var i = 0; i < n; i++)
                    if (_edgeFade(xOf(i), w, slots) > 0)
                      PositionedDirectional(
                        start: xOf(i) - 14,
                        top: 42,
                        width: 28,
                        height: 50,
                        // stops gliding past the ends of the track fade out (and in)
                        child: Opacity(
                          opacity: _edgeFade(xOf(i), w, slots),
                          child: _Stop(
                            number: eps[i].number,
                            picked: i == rel,
                            passed: i < rel,
                            hovered: i == hover,
                            upcoming: eps[i].upcoming,
                            seen: widget.seen.contains(eps[i].number),
                            showNumber: !dense || i == rel || i == hover || i == 0 || i == n - 1,
                          ),
                        ),
                      ),
                  // floating name card over the hovered stop
                  if (hover != null && hover >= 0 && hover < n && hover != rel)
                    PositionedDirectional(
                      start: (xOf(hover) - 110).clamp(0.0, math.max(0.0, w - 220)),
                      top: -6,
                      width: 220,
                      child: IgnorePointer(child: _HoverCard(episode: eps[hover])),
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

/// The whole season in one thin bar, with a glowing window marking the stretch shown on the
/// timeline below. Drag or tap the bar to move the window; arrows step a window at a time; the
/// box jumps straight to an episode number.
class _RangeBar extends StatelessWidget {
  const _RangeBar({
    required this.total,
    required this.start,
    required this.size,
    required this.picked,
    required this.goto,
    required this.onMove,
    required this.onStep,
    required this.onJump,
  });
  final int total;
  final int start;
  final int size;
  final int picked;
  final TextEditingController goto;
  final ValueChanged<int> onMove; // dragging the bar: follows the pointer
  final ValueChanged<int> onStep; // the arrows: glides a window along
  final ValueChanged<int> onJump;

  int _clamp(int v) => v.clamp(0, total - size);

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Text(
            tr('EPISODES {from}–{to}', {'from': start + 1, 'to': start + size}),
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: VyseColors.textDim),
          ),
          const SizedBox(width: 8),
          Text(tr('of {total}', {'total': total}), style: TextStyle(fontSize: 11, color: VyseColors.textFaint)),
          const Spacer(),
          _JumpBox(controller: goto, total: total, onJump: onJump),
          const SizedBox(width: 6),
          _StepButton(icon: Icons.chevron_left_rounded, onTap: start == 0 ? null : () => onStep(_clamp(start - size))),
          const SizedBox(width: 4),
          _StepButton(
            icon: Icons.chevron_right_rounded,
            onTap: start + size >= total ? null : () => onStep(_clamp(start + size)),
          ),
        ],
      ),
      const SizedBox(height: 10),
      LayoutBuilder(
        builder: (context, c) {
          final w = c.maxWidth;
          final unit = w / total;
          final winW = math.max(28.0, size * unit);
          final winX = (start * unit).clamp(0.0, w - winW);
          void moveTo(double x) => onMove(_clamp(((Lang.rtl ? w - x : x) / w * total - size / 2).round()));
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => moveTo(d.localPosition.dx),
            onHorizontalDragUpdate: (d) => moveTo(d.localPosition.dx),
            child: MouseRegion(
              cursor: SystemMouseCursors.resizeLeftRight,
              child: SizedBox(
                height: 22,
                child: Stack(
                  children: [
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 8,
                      child: Container(
                        height: 6,
                        decoration: BoxDecoration(color: VyseColors.ink.withValues(alpha: .07), borderRadius: BorderRadius.circular(3)),
                      ),
                    ),
                    // where the chosen episode sits in the whole season
                    PositionedDirectional(
                      start: (picked * unit).clamp(0.0, w - 2),
                      top: 6,
                      child: Container(width: 2, height: 10, color: VyseColors.text),
                    ),
                    AnimatedPositionedDirectional(
                      duration: const Duration(milliseconds: 140),
                      curve: Curves.easeOutCubic,
                      start: winX,
                      width: winW,
                      top: 2,
                      height: 18,
                      child: Container(
                        decoration: BoxDecoration(
                          color: VyseColors.accent.withValues(alpha: .22),
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ],
  );
}

class _StepButton extends StatelessWidget {
  const _StepButton({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      width: 28,
      height: 28,
      decoration: Look.box(
        shape: BoxShape.circle,
        color: onTap == null ? Colors.transparent : VyseColors.ink.withValues(alpha: hovered ? .16 : .07),
      ),
      child: Icon(icon, size: 18, color: onTap == null ? VyseColors.textFaint : VyseColors.text),
    ),
  );
}

/// "Go to #" box: type an episode number, press Enter.
class _JumpBox extends StatelessWidget {
  const _JumpBox({required this.controller, required this.total, required this.onJump});
  final TextEditingController controller;
  final int total;
  final ValueChanged<int> onJump;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 84,
    height: 28,
    child: TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      textInputAction: TextInputAction.go,
      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
      cursorColor: VyseColors.accent,
      onSubmitted: (v) {
        final k = int.tryParse(v);
        if (k != null && k >= 1 && k <= total) onJump(k - 1);
        controller.clear();
      },
      decoration: InputDecoration(
        isDense: true,
        hintText: tr('Go to #'),
        hintStyle: TextStyle(fontSize: 12, color: VyseColors.textFaint),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        filled: true,
        fillColor: VyseColors.ink.withValues(alpha: .06),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: VyseColors.accent),
        ),
      ),
    ),
  );
}

class _Stop extends StatelessWidget {
  const _Stop({
    required this.number,
    required this.picked,
    required this.passed,
    required this.hovered,
    required this.upcoming,
    required this.showNumber,
    this.seen = false,
  });
  final int number;
  final bool picked;
  final bool passed;
  final bool hovered;
  final bool upcoming;
  final bool showNumber;
  final bool seen;

  @override
  Widget build(BuildContext context) {
    final size = picked ? 16.0 : (hovered ? 12.0 : 8.0);
    return Column(
      children: [
        SizedBox(
          height: 26,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutBack,
              width: size,
              height: size,
              decoration: Look.box(
                shape: BoxShape.circle,
                color: picked
                    ? VyseColors.accent
                    : upcoming
                        ? Colors.transparent
                        : seen
                            ? watchedGreen.withValues(alpha: hovered ? 1 : .8)
                            : (passed ? VyseColors.accent.withValues(alpha: .55) : VyseColors.ink.withValues(alpha: hovered ? .9 : .35)),
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        AnimatedOpacity(
          opacity: showNumber ? 1 : 0,
          duration: const Duration(milliseconds: 150),
          child: ownText(
            '$number',
            style: TextStyle(
              fontSize: 11,
              fontWeight: picked ? FontWeight.w800 : FontWeight.w600,
              color: picked ? VyseColors.text : VyseColors.textFaint,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

class _HoverCard extends StatelessWidget {
  const _HoverCard({required this.episode});
  final ExplorerEpisode episode;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(6),
    decoration: BoxDecoration(
      color: const Color(0xF21D1D20),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(11),
          child: SizedBox(
            width: 56,
            height: 32,
            child: episode.thumb == null
                ? ColoredBox(color: VyseColors.surfaceHi)
                : CachedNetworkImage(
                    imageUrl: episode.thumb!,
                    httpHeaders: NetImage.effectiveHeaders(episode.thumb!),
                    fit: BoxFit.cover,
                    memCacheWidth: NetImage.decodeWidthFor(context, 56),
                    fadeInDuration: Duration.zero,
                  ),
          ),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(tr('Episode {number}', {'number': episode.number}), style: TextStyle(fontSize: 10, color: VyseColors.textFaint)),
              ownText(
                episode.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
