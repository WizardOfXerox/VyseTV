import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/interface_scale.dart';
import '../../core/layout.dart';
import '../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../data/anime/anime_dubs.dart';
import '../../data/anime/anime_links.dart';
import '../../data/app_settings.dart';
import '../../data/downloads/episode_batch.dart' show queueMovieListDownload;
import '../../data/catalog/tmdb.dart';
import '../../data/playback/watch_progress.dart';
import '../../dpad/dpad_traversal.dart' show DpadStart;
import '../../widgets/common.dart';
import '../../widgets/dub_widgets.dart';
import '../../widgets/voice_search.dart';
import '../../widgets/watched_marks.dart' show WatchedTick;
import '../../widgets/media_rows.dart' show CardName, PosterGridDelegate, PosterNames, coverWidth, decodeWidth;
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart' show NetImage;
import '../../data/trackers/list_statuses.dart';
import '../../data/trackers/tracker_hub.dart';
import '../calendar/calendar_page.dart';
import 'collections_page.dart';
import '../home/continue_watching.dart';
import '../home/up_next.dart';
import '../player/player_page.dart';
import '../../core/look.dart';
import '../../widgets/ambient.dart';
import '../../widgets/liquid.dart';
import '../../widgets/story.dart';
import '../../widgets/in_language.dart';
import 'my_list_sections.dart';

enum _Filter {
  all('All'),
  films('Films'),
  series('Series'),
  anime('Anime'),
  watching('In progress'),
  fresh('Not started'),
  paused('Paused'),
  finished('Finished');

  const _Filter(this._label);
  final String _label;
  String get label => tr(_label);

  /// Kinds are always there to pick, a stage only when something is at it.
  bool get kind => index <= anime.index;

  /// What Continue watching above the list shows with it: everything (null) or one kind.
  ContinueKind? get only => switch (this) {
    films => ContinueKind.films,
    series => ContinueKind.series,
    anime => ContinueKind.anime,
    _ => null,
  };
}

enum _Sort {
  added('Recently added', Icons.schedule_rounded),
  title('Title A–Z', Icons.sort_by_alpha_rounded),
  year('Release year', Icons.calendar_today_rounded),
  rating('Rating', Icons.star_rounded),
  lastWatched('Last watched', Icons.history_rounded);

  const _Sort(this._label, this.icon);
  final String _label;
  String get label => tr(_label);
  final IconData icon;
}

String _ago(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return tr('just now');
  if (d.inHours < 1) return trn(d.inMinutes, '{n} min ago', '{n} min ago');
  if (d.inDays < 1) return trn(d.inHours, '{n} h ago', '{n} h ago');
  if (d.inDays < 7) return trn(d.inDays, '{n} d ago', '{n} d ago');
  if (d.inDays < 60) return trn(d.inDays ~/ 7, '{n} wk ago', '{n} wk ago');
  return trn(d.inDays ~/ 30, '{n} mo ago', '{n} mo ago');
}

String _left(Duration d) {
  final m = (d.inSeconds / 60).ceil();
  if (m <= 1) return tr('Almost done');
  if (m < 60) return trn(m, '{n} min left', '{n} min left');
  final r = m % 60;
  return r == 0 ? trn(m ~/ 60, '{n} h left', '{n} h left') : tr('{n} h {r} min left', {'n': m ~/ 60, 'r': r});
}

void _play(BuildContext context, Media m, WatchEntry? progress) {
  // an episode watched to the end: on with the one after it, not the first one again
  if (progress == null && m.isTv) {
    final last = WatchProgress.find(m);
    if (last != null && last.finished && !UpNext.over(last)) {
      final next = UpNext.of(last);
      if (next == null) {
        // (nothing to go on to yet: its page says when)
        unawaited(openDetails(context, m));
      } else {
        openPlayer(context, m, episode: next);
      }
      return;
    }
  }
  openPlayer(
  context,
  m,
  episode: progress?.season != null && progress?.episode != null
      ? PlayerEpisode(season: progress!.season!, number: progress.episode!, name: progress.episodeName)
      : (m.isTv ? const PlayerEpisode(season: 1, number: 1) : null),
  );
}

/// Everything saved with + / Save: search, filter, sort, grid or rows, progress from Continue
/// watching, multi-select removal and a "pick for me" spinner.
class MyListPage extends StatefulWidget {
  const MyListPage({super.key});

  @override
  State<MyListPage> createState() => _MyListPageState();
}

class _MyListPageState extends State<MyListPage> {
  final _scroll = ScrollController();
  final _search = TextEditingController();
  _Filter _filter = _Filter.all;
  bool _selecting = false;
  final _selected = <String>{};

  _Sort get _sort => _Sort.values[AppSettings.myListSort.value.clamp(0, _Sort.values.length - 1)];
  bool get _grid => AppSettings.myListGrid.value;

  @override
  void initState() {
    super.initState();
    unawaited(_askDubs());
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  /// Which of the list can be heard in English. Nothing is asked for a list without anime.
  Future<void> _askDubs() async {
    final all = MyList.items.value;
    if (all.any((s) => AnimeLinks.could(s.media))) await AnimeLinks.load();
    if (all.any((s) => AnimeLinks.isAnime(s.media))) await AnimeDubs.load();
  }

  List<SavedTitle> _visible(List<SavedTitle> all, Map<String, ListStage> stages) {
    final q = _search.text.trim().toLowerCase();
    final list = all.where((s) {
      final m = s.media;
      if (q.isNotEmpty && !m.title.toLowerCase().contains(q) && !m.shown.toLowerCase().contains(q)) return false;
      return switch (_filter) {
        _Filter.all => true,
        _Filter.films => ContinueKind.films.has(m),
        _Filter.series => ContinueKind.series.has(m),
        _Filter.anime => ContinueKind.anime.has(m),
        _Filter.watching => stages[m.key] == ListStage.watching,
        _Filter.fresh => stages[m.key] == ListStage.fresh,
        _Filter.paused => stages[m.key] == ListStage.paused,
        _Filter.finished => stages[m.key] == ListStage.finished,
      };
    }).toList();
    switch (_sort) {
      case _Sort.added:
        list.sort((a, b) => b.added.compareTo(a.added));
      case _Sort.title:
        list.sort((a, b) => a.media.shown.toLowerCase().compareTo(b.media.shown.toLowerCase()));
      case _Sort.year:
        list.sort((a, b) => (b.media.year ?? '').compareTo(a.media.year ?? ''));
      case _Sort.rating:
        list.sort((a, b) => b.media.rating.compareTo(a.media.rating));
      case _Sort.lastWatched:
        final watchedByKey = <String, WatchEntry>{};
        for (final e in WatchProgress.entries.value) {
          final prev = watchedByKey[e.media.key];
          if (prev == null || e.updated.isAfter(prev.updated)) watchedByKey[e.media.key] = e;
        }
        list.sort((a, b) {
          final wa = watchedByKey[a.media.key];
          final wb = watchedByKey[b.media.key];
          if (wa != null && wb != null) return wb.updated.compareTo(wa.updated);
          if (wa != null) return -1;
          if (wb != null) return 1;
          return b.added.compareTo(a.added);
        });
    }
    return list;
  }

  void _toggleSelect(String key) => setState(() {
    if (!_selected.remove(key)) _selected.add(key);
    if (_selected.isEmpty) _selecting = false;
  });

  void _startSelect([String? key]) => setState(() {
    _selecting = true;
    if (key != null) _selected.add(key);
  });

  void _endSelect() => setState(() {
    _selecting = false;
    _selected.clear();
  });

  Future<void> _downloadFilms(BuildContext context, List<SavedTitle> all) async {
    final films = [for (final s in all) if (!s.media.isTv && !s.media.anime) s.media];
    if (films.isEmpty) return;
    showToast(
      context,
      Text(
        trn(films.length, 'Finding streams for {n} film…', 'Finding streams for {n} films…'),
        style: const TextStyle(fontSize: 13),
      ),
      icon: Icons.download_rounded,
    );
    final r = await queueMovieListDownload(films);
    if (!context.mounted) return;
    final msg = '${tr('Added to Downloads')}: ${r.queued} · ${tr('Already in Downloads')}: ${r.skipped} · ${tr('No source')}: ${r.failed}';
    showToast(context, Text(msg, style: const TextStyle(fontSize: 13)), icon: r.queued > 0 ? Icons.download_rounded : Icons.error_outline_rounded);
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final ff = Layout.of(context);
    final side = phone ? 16.0 : Layout.inset(context);
    final right = phone ? 16.0 : 40.0;
    final top = Layout.windowChrome(context) + (phone ? 12 : 24);

    return ListenableBuilder(
      listenable: Listenable.merge([MyList.items, WatchProgress.entries, AppSettings.myListGrid, AppSettings.myListSort, UpNext.answered, ListStatuses.changes, AnimeLinks.changes]),
      builder: (context, _) {
        final all = MyList.items.value;
        // unfinished only: how far in you are, on its cover
        final progress = {for (final e in WatchProgress.entries.value) if (!e.finished && e.position > Duration.zero) e.media.key: e};
        final entries = {for (final e in WatchProgress.entries.value) e.media.key: e};
        final stages = {for (final s in all) s.media.key: ListStage.of(s.media, entries[s.media.key])};
        int at(ListStage stage) => stages.values.where((x) => x == stage).length;
        // (the last title at a stage has moved on: its chip is gone, so is the choice)
        final filter = switch (_filter) {
          _Filter.watching when at(ListStage.watching) == 0 => _Filter.all,
          _Filter.fresh when at(ListStage.fresh) == 0 => _Filter.all,
          _Filter.paused when at(ListStage.paused) == 0 => _Filter.all,
          _Filter.finished when at(ListStage.finished) == 0 => _Filter.all,
          _ => _filter,
        };
        _filter = filter;
        final shown = _visible(all, stages);
        final sections = listSections(shown, byKind: filter == _Filter.all || !filter.kind, stage: (m) => stages[m.key]!);
        // (one heading over everything says no more than the chip picked)
        final headed = sections.length > 1 || (filter.kind && sections.isNotEmpty);
        _selected.removeWhere((k) => !all.any((s) => s.media.key == k));
        if (_selecting && _selected.isEmpty) _selecting = false;

        final posterMax = switch (ff) {
          FormFactor.phone => 120.0,
          FormFactor.tablet => 156.0,
          FormFactor.desktop => (MediaQuery.sizeOf(context).width * .11).clamp(160.0, 205.0),
        };

        return PageScrollbar(
          controller: _scroll,
          child: CustomScrollView(controller: _scroll, slivers: [
            SliverToBoxAdapter(
              child: _Header(
                items: all,
                inProgress: at(ListStage.watching),
                top: top,
                side: side,
                right: right,
                onPick: all.isEmpty ? null : () => _pickForMe(context, shown.isNotEmpty ? shown : all, progress),
              ),
            ),
            if (all.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(side, 4, right, 14),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: _selecting
                        ? _SelectBar(
                            key: const ValueKey('select'),
                            count: _selected.length,
                            total: shown.length,
                            onAll: () => setState(() => _selected.addAll(shown.map((s) => s.media.key))),
                            onRemove: _selected.isEmpty
                                ? null
                                : () {
                                    TrackerHub.myListRemove({..._selected});
                                    _endSelect();
                                  },
                            onCancel: _endSelect,
                          )
                        : _Toolbar(
                            key: const ValueKey('tools'),
                            search: _search,
                            filter: _filter,
                            sort: _sort,
                            grid: _grid,
                            phone: phone,
                            counts: {
                              for (final f in _Filter.values)
                                f: switch (f) {
                                  _Filter.all => all.length,
                                  _Filter.films => all.where((s) => ContinueKind.films.has(s.media)).length,
                                  _Filter.series => all.where((s) => ContinueKind.series.has(s.media)).length,
                                  _Filter.anime => all.where((s) => ContinueKind.anime.has(s.media)).length,
                                  _Filter.watching => at(ListStage.watching),
                                  _Filter.fresh => at(ListStage.fresh),
                                  _Filter.paused => at(ListStage.paused),
                                  _Filter.finished => at(ListStage.finished),
                                },
                            },
                            onFilter: (f) => setState(() => _filter = f),
                            onSort: (s) => AppSettings.myListSort.set(s.index),
                            onGrid: (g) => AppSettings.myListGrid.set(g),
                            onSelect: () => _startSelect(),
                            onDownload: () => _downloadFilms(context, all),
                          ),
                  ),
                ),
              ),
            // what you're in the middle of, a click from going on
            if (all.isNotEmpty && filter.kind && !_selecting && _search.text.trim().isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: ContinueWatchingRow(key: ValueKey('mylist/continue/${filter.only?.name}'), only: filter.only, scale: .82),
                ),
              ),
            if (all.isEmpty)
              SliverToBoxAdapter(child: _Empty(side: side, right: right))
            else if (shown.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(side, 40, right, 40),
                  child: Column(children: [
                    Icon(Icons.filter_alt_off_outlined, size: 34, color: VyseColors.textFaint),
                    SizedBox(height: 12),
                    Text(tr('Nothing here matches'), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                    SizedBox(height: 4),
                    Text(tr('Try another filter or search'), style: TextStyle(fontSize: 13, color: VyseColors.textDim)),
                  ]),
                ),
              )
            else
              for (final (n, section) in sections.indexed) ...[
                if (headed)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsetsDirectional.fromSTEB(side, n == 0 ? 4 : (phone ? 26 : 34), right, phone ? 10 : 12),
                      child: Row(children: [
                        Flexible(child: ownText(section.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: phone ? Look.headingSmall : Look.heading)),
                        const SizedBox(width: 9),
                        ownText('${section.items.length}', style: TextStyle(fontSize: phone ? 13 : 14, fontWeight: FontWeight.w700, color: VyseColors.textFaint)),
                      ]),
                    ),
                  ),
              SliverPadding(
                padding: EdgeInsetsDirectional.fromSTEB(side, 0, right, 0),
                sliver: _grid
                    // (names under posters: Settings > Appearance > Home, followed at once)
                    ? ValueListenableBuilder<bool>(
                        valueListenable: PosterNames.changes,
                        builder: (context, _, _) {
                          final named = PosterNames.on;
                          return SliverGrid(
                            gridDelegate: PosterGridDelegate(
                              maxCrossAxisExtent: posterMax,
                              extra: named ? CardName.heightOf(context) : 0,
                              mainAxisSpacing: 14,
                              crossAxisSpacing: 12,
                            ),
                            delegate: SliverChildBuilderDelegate(
                              (context, i) {
                                final s = section.items[i];
                                return FadeSlideIn(
                                  key: ValueKey('g/${s.media.key}'),
                                  delay: Duration(milliseconds: 18 * (i % 14)),
                                  offset: 8,
                                  child: _PosterTile(
                                    item: s,
                                    progress: progress[s.media.key],
                                    selecting: _selecting,
                                    selected: _selected.contains(s.media.key),
                                    named: named,
                                    onTap: () => _selecting ? _toggleSelect(s.media.key) : openDetails(context, s.media, heroTag: 'mylist/${s.media.key}'),
                                    onLongPress: () => _selecting ? _toggleSelect(s.media.key) : _startSelect(s.media.key),
                                  ),
                                );
                              },
                              childCount: section.items.length,
                            ),
                          );
                        },
                      )
                    : SliverGrid(
                        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 760,
                          mainAxisExtent: phone ? 118 : 152,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 14,
                        ),
                        delegate: SliverChildBuilderDelegate(
                          (context, i) {
                            final s = section.items[i];
                            return FadeSlideIn(
                              key: ValueKey('r/${s.media.key}'),
                              delay: Duration(milliseconds: 22 * (i % 10)),
                              offset: 8,
                              child: _RowTile(
                                item: s,
                                progress: progress[s.media.key],
                                phone: phone,
                                selecting: _selecting,
                                selected: _selected.contains(s.media.key),
                                onTap: () => _selecting ? _toggleSelect(s.media.key) : openDetails(context, s.media),
                                onLongPress: () => _selecting ? _toggleSelect(s.media.key) : _startSelect(s.media.key),
                              ),
                            );
                          },
                          childCount: section.items.length,
                        ),
                      ),
              ),
              ],
            SliverToBoxAdapter(child: SizedBox(height: phone ? 110 + MediaQuery.paddingOf(context).bottom : 48)),
          ]),
        );
      },
    );
  }

  void _pickForMe(BuildContext context, List<SavedTitle> pool, Map<String, WatchEntry> progress) => showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: tr('Pick for me'),
    barrierColor: Colors.black.withValues(alpha: .7),
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (dialog, _, _) => _PickForMe(
      pool: pool,
      progress: progress,
      onPlay: (m, p) {
        Navigator.of(dialog).pop();
        _play(context, m, p);
      },
      onDetails: (m) {
        Navigator.of(dialog).pop();
        openDetails(context, m);
      },
    ),
    transitionBuilder: (_, a, _, child) => FadeTransition(
      opacity: a,
      child: ScaleTransition(scale: Tween(begin: .94, end: 1.0).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)), child: child),
    ),
  );
}

// ───────────────────────── Header ─────────────────────────

class _Header extends StatelessWidget {
  const _Header({required this.items, required this.inProgress, required this.top, required this.side, required this.right, required this.onPick});
  final List<SavedTitle> items;
  final int inProgress;
  final double top;
  final double side;
  final double right;
  final VoidCallback? onPick;

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final films = items.where((s) => ContinueKind.films.has(s.media)).length;
    final anime = items.where((s) => ContinueKind.anime.has(s.media)).length;
    final backdrop = items.map((s) => s.media.backdrop('w780')).whereType<String>().firstOrNull;
    final stats = [
      trn(items.length, '{n} title', '{n} titles'),
      if (films > 0) trn(films, '{n} film', '{n} films'),
      if (items.length - films - anime > 0) trn(items.length - films - anime, '{n} series', '{n} series'),
      if (anime > 0) trn(anime, '{n} anime', '{n} anime'),
      if (inProgress > 0) trn(inProgress, '{n} in progress', '{n} in progress'),
    ];
    return Stack(children: [
      // the newest addition lights the page
      Positioned.fill(child: IgnorePointer(child: LitBy(art: backdrop, child: const SizedBox.expand()))),
      Padding(
        padding: EdgeInsetsDirectional.fromSTEB(side, top, right, phone ? 18 : 24),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Container(
                  width: phone ? 36 : 42,
                  height: phone ? 36 : 42,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    color: VyseColors.accent,
                  ),
                  child: Icon(Icons.bookmark_rounded, size: phone ? 20 : 24, color: Colors.black),
                ),
                const SizedBox(width: 12),
                Text(tr('My List'), style: TextStyle(fontSize: phone ? 26 : 34, fontWeight: FontWeight.w900, letterSpacing: tracking(-.8))),
              ]),
              const SizedBox(height: 8),
              ownText(
                items.isEmpty ? tr('Titles you save show up here') : [...stats, if (PlatformDetector.isTV()) tr('Hold OK on a title for more')].join('  ·  '),
                style: TextStyle(fontSize: phone ? 12.5 : 14, color: VyseColors.textDim, fontWeight: FontWeight.w500),
              ),
            ]),
          ),
          if (onPick != null) _PickButton(onTap: onPick!, compact: phone),
        ]),
      ),
    ]);
  }
}

class _PickButton extends StatelessWidget {
  const _PickButton({required this.onTap, required this.compact});
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: tr('Pick something from your list'),
    onTap: onTap,
    builder: (context, hovered, pressed) => Squish(
      scale: pressed ? .95 : (hovered ? 1.03 : 1),
      duration: const Duration(milliseconds: 140),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 16, vertical: compact ? 9 : 11),
        decoration: Look.box(
          borderRadius: BorderRadius.circular(30),
          color: hovered ? Colors.white : VyseColors.ink.withValues(alpha: .92),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.casino_rounded, size: 18, color: Colors.black),
          if (!compact) ...[
            const SizedBox(width: 8),
            Text(tr("Can't decide?"), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: Colors.black)),
          ],
        ]),
      ),
    ),
  );
}

// ───────────────────────── Toolbar ─────────────────────────

class _Toolbar extends StatelessWidget {
  const _Toolbar({
    super.key,
    required this.search,
    required this.filter,
    required this.sort,
    required this.grid,
    required this.phone,
    required this.counts,
    required this.onFilter,
    required this.onSort,
    required this.onGrid,
    required this.onSelect,
    required this.onDownload,
  });
  final TextEditingController search;
  final _Filter filter;
  final _Sort sort;
  final bool grid;
  final bool phone;
  final Map<_Filter, int> counts;
  final ValueChanged<_Filter> onFilter;
  final ValueChanged<_Sort> onSort;
  final ValueChanged<bool> onGrid;
  final VoidCallback onSelect;
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context) {
    final searchBox = SizedBox(
      height: 40,
      child: TextField(
        controller: search,
        style: const TextStyle(fontSize: 13.5),
        cursorColor: VyseColors.accent,
        decoration: InputDecoration(
          isDense: true,
          hintText: tr('Search your list'),
          hintStyle: TextStyle(fontSize: 13.5, color: VyseColors.textFaint),
          prefixIcon: Icon(Icons.search_rounded, size: 19, color: VyseColors.textFaint),
          // (and on a TV a microphone: say what to look for)
          suffixIcon: withVoiceSearch(
            search.text.isEmpty
                ? null
                : IconButton(
                    icon: Icon(Icons.close_rounded, size: 17, color: VyseColors.textDim),
                    onPressed: search.clear,
                  ),
            controller: search,
            prompt: tr('Search your list'),
          ),
          contentPadding: const EdgeInsets.symmetric(vertical: 11),
          filled: true,
          fillColor: VyseColors.ink.withValues(alpha: .06),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(26), borderSide: BorderSide.none),
        ),
      ),
    );
    final tools = Row(mainAxisSize: MainAxisSize.min, children: [
      _SortMenu(sort: sort, onSort: onSort, compact: phone),
      const SizedBox(width: 6),
      _ViewToggle(grid: grid, onGrid: onGrid),
      const SizedBox(width: 6),
      _RoundTool(icon: Icons.checklist_rounded, tooltip: tr('Select'), onTap: onSelect),
      const SizedBox(width: 6),
      _RoundTool(icon: Icons.calendar_month_rounded, tooltip: tr('Upcoming Episodes'), onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AiringCalendarPage()))),
      if ((counts[_Filter.films] ?? 0) > 0) ...[
        const SizedBox(width: 6),
        _RoundTool(icon: Icons.collections_bookmark_outlined, tooltip: tr('Collections'), onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CollectionsPage()))),
      ],
      if (!AppSettings.hideCopyAndDownload.value && (counts[_Filter.films] ?? 0) > 0) ...[
        const SizedBox(width: 6),
        _RoundTool(icon: Icons.download_rounded, tooltip: tr('Download all films'), onTap: onDownload),
      ],
    ]);
    final chips = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [
        for (final f in _Filter.values)
          if (f.kind || (counts[f] ?? 0) > 0)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: _Chip(label: f.label, count: counts[f] ?? 0, selected: f == filter, onTap: () => onFilter(f)),
            ),
      ]),
    );
    if (phone) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [Expanded(child: searchBox), const SizedBox(width: 8), tools]),
        const SizedBox(height: 10),
        chips,
      ]);
    }
    // (eight chips are wider than what a smaller window leaves between the search and the tools)
    if (MediaQuery.sizeOf(context).width < 1600) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [SizedBox(width: 260, child: searchBox), const Spacer(), tools]),
        const SizedBox(height: 12),
        chips,
      ]);
    }
    return Row(children: [
      SizedBox(width: 260, child: searchBox),
      const SizedBox(width: 14),
      Expanded(child: chips),
      const SizedBox(width: 10),
      tools,
    ]);
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.count, required this.selected, required this.onTap});
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
      decoration: Look.box(
        borderRadius: BorderRadius.circular(26),
        color: selected ? Look.fillStrong : Look.fillFor(hovered),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        ownText(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: selected ? Colors.white : VyseColors.textDim)),
        const SizedBox(width: 6),
        ownText('$count', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: selected ? VyseColors.accent : VyseColors.textFaint)),
      ]),
    ),
  );
}

class _RoundTool extends StatelessWidget {
  const _RoundTool({required this.icon, required this.tooltip, required this.onTap});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: tooltip,
    onTap: onTap,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: 40,
      height: 40,
      decoration: Look.box(
        shape: BoxShape.circle,
        color: VyseColors.ink.withValues(alpha: hovered ? .12 : .06),
      ),
      child: Icon(icon, size: 19, color: VyseColors.text),
    ),
  );
}

class _ViewToggle extends StatelessWidget {
  const _ViewToggle({required this.grid, required this.onGrid});
  final bool grid;
  final ValueChanged<bool> onGrid;

  @override
  Widget build(BuildContext context) => Container(
    height: 40,
    padding: const EdgeInsets.all(3),
    decoration: Look.box(color: VyseColors.ink.withValues(alpha: .06), borderRadius: BorderRadius.circular(26)),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      for (final (g, icon, tip) in [(true, Icons.grid_view_rounded, tr('Posters')), (false, Icons.view_agenda_outlined, tr('Rows'))])
        Pressable(
          tooltip: tip,
          onTap: () => onGrid(g),
          builder: (context, hovered, _) => AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            width: 36,
            decoration: Look.box(
              borderRadius: BorderRadius.circular(22),
              color: grid == g ? VyseColors.ink.withValues(alpha: .16) : Colors.transparent,
            ),
            child: Icon(icon, size: 17, color: grid == g ? Colors.white : VyseColors.textDim),
          ),
        ),
    ]),
  );
}

class _SortMenu extends StatelessWidget {
  const _SortMenu({required this.sort, required this.onSort, required this.compact});
  final _Sort sort;
  final ValueChanged<_Sort> onSort;
  final bool compact;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    alignmentOffset: const Offset(0, 6),
    style: MenuStyle(
      backgroundColor: WidgetStatePropertyAll(VyseColors.bg.withValues(alpha: 0.97)),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 6)),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
    ),
    menuChildren: [
      for (final s in _Sort.values)
        // (a remote opens the menu on the order in use)
        DpadStart(
          start: s == sort,
          child: MenuItemButton(
            onPressed: () => onSort(s),
            leadingIcon: Icon(s.icon, size: 17, color: s == sort ? VyseColors.accent : VyseColors.textDim),
            trailingIcon: s == sort ? Icon(Icons.check_rounded, size: 17, color: VyseColors.accent) : null,
            style: const ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(210, 42))),
            child: ownText(s.label, style: TextStyle(fontSize: 13.5, fontWeight: s == sort ? FontWeight.w800 : FontWeight.w500)),
          ),
        ),
    ],
    builder: (context, controller, _) => Pressable(
      tooltip: tr('Sort'),
      onTap: () => controller.isOpen ? controller.close() : controller.open(),
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        height: 40,
        padding: EdgeInsets.symmetric(horizontal: compact ? 11 : 14),
        decoration: Look.box(borderRadius: BorderRadius.circular(26), color: VyseColors.ink.withValues(alpha: hovered ? .12 : .06)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(sort.icon, size: 17),
          if (!compact) ...[
            const SizedBox(width: 7),
            ownText(sort.label, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
            const SizedBox(width: 2),
            Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: VyseColors.textDim),
          ],
        ]),
      ),
    ),
  );
}

class _SelectBar extends StatelessWidget {
  const _SelectBar({super.key, required this.count, required this.total, required this.onAll, required this.onRemove, required this.onCancel});
  final int count;
  final int total;
  final VoidCallback onAll;
  final VoidCallback? onRemove;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) => Container(
    height: 52,
    padding: const EdgeInsets.symmetric(horizontal: 8),
    decoration: Look.box(
      borderRadius: BorderRadius.circular(26),
      color: Look.fill,
    ),
    child: Row(children: [
      _RoundTool(icon: Icons.close_rounded, tooltip: tr('Done'), onTap: onCancel),
      const SizedBox(width: 10),
      Expanded(
        child: ownText(
          count == 0 ? tr('Tap titles to select') : trn(count, '{n} selected', '{n} selected'),
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
          overflow: TextOverflow.ellipsis,
        ),
      ),
      if (count < total)
        TextButton(
          onPressed: onAll,
          child: Text(tr('Select all'), style: TextStyle(color: VyseColors.text, fontWeight: FontWeight.w700)),
        ),
      const SizedBox(width: 4),
      Pressable(
        onTap: onRemove,
        builder: (context, hovered, _) => AnimatedOpacity(
          opacity: onRemove == null ? .4 : 1,
          duration: const Duration(milliseconds: 150),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(26),
              color: const Color(0xFFFF4D4F).withValues(alpha: hovered ? .3 : .18),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.delete_outline_rounded, size: 17, color: Color(0xFFFF8A8C)),
              const SizedBox(width: 6),
              Text(tr('Remove'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Color(0xFFFFB3B4))),
            ]),
          ),
        ),
      ),
    ]),
  );
}

// ───────────────────────── Tiles ─────────────────────────

/// [url] filling its box, decoded at the size it is drawn: [width] real pixels, or worked out
/// from the box (an addon's poster can be 2000 pixels wide).
Widget _img(String? url, {int? width}) {
  if (url == null) return ColoredBox(color: VyseColors.surface, child: Center(child: Icon(Icons.movie_outlined, color: VyseColors.textFaint)));
  Widget image(int? w) => CachedNetworkImage(
        imageUrl: url,
        httpHeaders: NetImage.effectiveHeaders(url),
        fit: BoxFit.cover,
        memCacheWidth: NetImage.note(url, w),
        fadeInDuration: const Duration(milliseconds: 250),
        placeholder: (_, _) => ColoredBox(color: VyseColors.surface),
        errorWidget: (_, _, _) => ColoredBox(color: VyseColors.surface),
      );
  return width != null ? image(width) : LayoutBuilder(builder: (context, c) => image(decodeWidth(context, coverWidth(c))));
}

class _Check extends StatelessWidget {
  const _Check({required this.on});
  final bool on;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: const Duration(milliseconds: 150),
    width: 24,
    height: 24,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: on ? VyseColors.accent : Colors.black.withValues(alpha: .5),
    ),
    child: on ? Icon(Icons.check_rounded, size: 16, color: VyseColors.onAccent) : null,
  );
}

class _ProgressLine extends StatelessWidget {
  const _ProgressLine({required this.fraction});
  final double fraction;

  @override
  Widget build(BuildContext context) => Stack(children: [
    Container(height: 3, color: VyseColors.ink.withValues(alpha: .18)),
    FractionallySizedBox(
      widthFactor: fraction,
      child: Container(
        height: 3,
        decoration: BoxDecoration(
          color: VyseColors.accent,
        ),
      ),
    ),
  ]);
}

/// Holding OK (or the Menu key) on a title: what a pointer has as buttons on its card.
Future<void> _held(BuildContext context, Media m, WatchEntry? p, {required bool selecting, required VoidCallback onSelect}) async {
  if (selecting) return onSelect();
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.hasSize) return;
  final at = InterfaceScale.inApp(box.localToGlobal(box.size.center(Offset.zero)));
  PopupMenuItem<String> item(String value, IconData icon, String label) => PopupMenuItem(
    value: value,
    height: 42,
    child: Row(children: [
      Icon(icon, size: 18, color: VyseColors.textDim),
      const SizedBox(width: 10),
      ownText(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
    ]),
  );
  final choice = await showVyseMenu<String>(
    context: context,
    useRootNavigator: true,
    color: VyseColors.surfaceHi,
    position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
    items: [
      item('play', Icons.play_arrow_rounded, p == null ? tr('Play') : tr('Resume')),
      item('details', Icons.info_outline_rounded, m.isTv ? tr('Go to show') : tr('Go to film')),
      item('remove', Icons.bookmark_remove_outlined, tr('Remove from My List')),
      item('select', Icons.check_circle_outline_rounded, tr('Select several')),
    ],
  );
  if (!context.mounted) return;
  switch (choice) {
    case 'play':
      _play(context, m, p);
    case 'details':
      unawaited(openDetails(context, m));
    case 'remove':
      TrackerHub.myListRemove({m.key});
    case 'select':
      onSelect();
  }
}

class _PosterTile extends StatelessWidget {
  const _PosterTile({
    required this.item,
    required this.progress,
    required this.selecting,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
    this.named = false,
  });
  final SavedTitle item;
  final WatchEntry? progress;
  final bool selecting;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  /// Its name and year under the poster ([PosterNames]); the ring stays round the poster.
  final bool named;

  @override
  Widget build(BuildContext context) => InLanguage(media: item.media, builder: _drawn);

  Widget _drawn(BuildContext context) {
    final m = item.media;
    final p = progress;
    return GestureDetector(
      onLongPress: onLongPress,
      child: Pressable(
        onTap: onTap,
        onLongPress: () => _held(context, m, p, selecting: selecting, onSelect: onLongPress),
        focusInset: named ? EdgeInsets.only(bottom: CardName.heightOf(context)) : EdgeInsets.zero,
        builder: (context, hovered, pressed) => named
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: _poster(m, p, hovered, pressed)),
                CardName(title: m.shown, detail: m.year ?? m.kind),
              ])
            : _poster(m, p, hovered, pressed),
      ),
    );
  }

  Widget _poster(Media m, WatchEntry? p, bool hovered, bool pressed) => Builder(
        builder: (context) => Squish(
          scale: pressed ? .97 : (selecting && !selected ? .96 : 1),
          duration: const Duration(milliseconds: 150),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 170),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(13), color: VyseColors.surface),
            foregroundDecoration: BoxDecoration(
              borderRadius: BorderRadius.circular(13),
              border: Border.all(
                // (picked, while choosing several)
                color: selected ? VyseColors.accent : Colors.transparent,
                width: 3,
              ),
            ),
            child: Stack(fit: StackFit.expand, children: [
              // (the decode width is worked out outside the Hero, so its flight back keeps this copy)
              LayoutBuilder(builder: (context, c) => Hero(tag: 'mylist/${m.key}', child: _img(m.poster(), width: decodeWidth(context, coverWidth(c))))),
              // shade + actions on hover
              AnimatedOpacity(
                opacity: hovered && !selecting ? 1 : 0,
                duration: const Duration(milliseconds: 160),
                child: const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.center, colors: [Color(0xE0000000), Color(0x00000000)]),
                  ),
                ),
              ),
              // (a remote opens the title, and holding OK has the rest: nothing to step over)
              if (!selecting && !PlatformDetector.isTV())
                Positioned(
                  left: 8,
                  right: 8,
                  bottom: p == null ? 8 : 12,
                  child: AnimatedOpacity(
                    opacity: hovered ? 1 : 0,
                    duration: const Duration(milliseconds: 160),
                    child: IgnorePointer(
                      ignoring: !hovered,
                      child: Row(children: [
                        _TileAction(icon: Icons.play_arrow_rounded, tooltip: p == null ? tr('Play') : tr('Resume'), primary: true, onTap: () => _play(context, m, p)),
                        const Spacer(),
                        _TileAction(icon: Icons.bookmark_remove_outlined, tooltip: tr('Remove from My List'), onTap: () => TrackerHub.myListRemove({m.key})),
                      ]),
                    ),
                  ),
                ),
              if (!selecting) PositionedDirectional(top: 7, end: 7, child: MediaDubTag(media: m)),
              // where you are
              if (p != null) ...[
                if (p.season != null && p.episode != null)
                  PositionedDirectional(
                    top: 7,
                    start: 7,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                      decoration: BoxDecoration(color: Colors.black.withValues(alpha: .7), borderRadius: BorderRadius.circular(10)),
                      child: ownText(episodeLabel(p.season, p.episode ?? 0), style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800)),
                    ),
                  ),
                Positioned(left: 0, right: 0, bottom: 0, child: _ProgressLine(fraction: p.fraction)),
              ],
              if (selecting)
                PositionedDirectional(top: 7, end: 7, child: _Check(on: selected))
              // a film watched (here, or on Trakt, Simkl or WeTrakr)
              else if (!m.isTv && WatchProgress.isSeen(m))
                PositionedDirectional(
                  top: 7,
                  end: 7,
                  child: DecoratedBox(
                    decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.black.withValues(alpha: .55)),
                    child: const WatchedTick(seen: true, size: 22),
                  ),
                ),
            ]),
          ),
        ),
      );
}

class _TileAction extends StatelessWidget {
  const _TileAction({required this.icon, required this.tooltip, required this.onTap, this.primary = false});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: tooltip,
    onTap: onTap,
    builder: (context, hovered, pressed) => Squish(
      scale: pressed ? .9 : (hovered ? 1.08 : 1),
      duration: const Duration(milliseconds: 120),
      child: Container(
        width: primary ? 36 : 32,
        height: primary ? 36 : 32,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: primary ? Colors.white : Colors.black.withValues(alpha: .6),
        ),
        child: Icon(icon, size: primary ? 22 : 17, color: primary ? Colors.black : Colors.white),
      ),
    ),
  );
}

class _RowTile extends StatelessWidget {
  const _RowTile({
    required this.item,
    required this.progress,
    required this.phone,
    required this.selecting,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
  });
  final SavedTitle item;
  final WatchEntry? progress;
  final bool phone;
  final bool selecting;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) => InLanguage(media: item.media, builder: _drawn);

  Widget _drawn(BuildContext context) {
    final m = item.media;
    final p = progress;
    final meta = [
      m.kind,
      if (m.year != null) m.year!,
      if (m.rating > 0) '★ ${m.rating.toStringAsFixed(1)}',
      tr('added {ago}', {'ago': _ago(item.added)}),
    ].join('  ·  ');
    return GestureDetector(
      onLongPress: onLongPress,
      child: Pressable(
        onTap: onTap,
        onLongPress: () => _held(context, m, p, selecting: selecting, onSelect: onLongPress),
        builder: (context, hovered, pressed) => Squish(
          scale: pressed ? .985 : 1,
          duration: const Duration(milliseconds: 120),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 170),
            padding: const EdgeInsets.all(8),
            decoration: Look.box(
              borderRadius: BorderRadius.circular(18),
              color: selected ? VyseColors.accent.withValues(alpha: .1) : VyseColors.ink.withValues(alpha: hovered ? .07 : .035),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              // backdrop thumb with progress
              AspectRatio(
                aspectRatio: 16 / 9,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(13),
                  child: Stack(fit: StackFit.expand, children: [
                    _img(m.backdrop('w300') ?? m.poster()),
                    if (p != null) Positioned(left: 0, right: 0, bottom: 0, child: _ProgressLine(fraction: p.fraction)),
                    if (selecting) PositionedDirectional(top: 6, start: 6, child: _Check(on: selected)),
                    PositionedDirectional(top: 6, end: 6, child: MediaDubTag(media: m)),
                  ]),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                  ownText(
                    m.shown,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: phone ? 14.5 : 16, fontWeight: FontWeight.w800, letterSpacing: -.2),
                  ),
                  const SizedBox(height: 3),
                  ownText(meta, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: VyseColors.textFaint)),
                  if (p != null) ...[
                    const SizedBox(height: 6),
                    ownText(
                      [if (p.season != null && p.episode != null) episodeLabel(p.season, p.episode ?? 0), _left(p.left)].join('  ·  '),
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: VyseColors.accent),
                    ),
                  ] else if (!phone && m.overview.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Story(text: m.overview, about: m, builder: (context, plot) => ownText(plot, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, height: 1.35, color: VyseColors.textDim))),
                  ],
                ]),
              ),
              if (!selecting && !PlatformDetector.isTV()) ...[
                const SizedBox(width: 10),
                Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  _TileAction(icon: Icons.play_arrow_rounded, tooltip: p == null ? tr('Play') : tr('Resume'), primary: true, onTap: () => _play(context, m, p)),
                  if (!phone) ...[
                    const SizedBox(height: 8),
                    _TileAction(icon: Icons.bookmark_remove_outlined, tooltip: tr('Remove from My List'), onTap: () => TrackerHub.myListRemove({m.key})),
                  ],
                ]),
                const SizedBox(width: 4),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

// ───────────────────────── Empty ─────────────────────────

class _Empty extends StatelessWidget {
  const _Empty({required this.side, required this.right});
  final double side;
  final double right;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsetsDirectional.fromSTEB(side, 40, right, 40),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(children: [
          // a small fan of posters: solid cards, the front one lit
          SizedBox(
            height: 150,
            width: 230,
            child: Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
              // glow behind the front card
              Container(
                width: 120,
                height: 120,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                ),
              ),
              for (final side in const [-1.0, 1.0])
                Transform.translate(
                  offset: Offset(side * 44, 8),
                  child: Transform.rotate(
                    angle: side * .16,
                    child: Container(
                      width: 72,
                      height: 108,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        color: VyseColors.surface,
                      ),
                    ),
                  ),
                ),
              Container(
                width: 84,
                height: 126,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  color: VyseColors.surfaceHi,
                ),
                child: Icon(Icons.bookmark_add_rounded, color: VyseColors.accent, size: 32),
              ),
            ]),
          ),
          const SizedBox(height: 22),
          Text(tr('Your list is empty'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(
            tr('Tap + or Save on any film or series and it lands here, ready for later.'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13.5, height: 1.4, color: VyseColors.textDim),
          ),
        ]),
      ),
    ),
  );
}

// ───────────────────────── Pick for me ─────────────────────────

/// Spins through the list's posters and lands on one.
class _PickForMe extends StatefulWidget {
  const _PickForMe({required this.pool, required this.progress, required this.onPlay, required this.onDetails});
  final List<SavedTitle> pool;
  final Map<String, WatchEntry> progress;
  final void Function(Media media, WatchEntry? progress) onPlay;
  final ValueChanged<Media> onDetails;

  @override
  State<_PickForMe> createState() => _PickForMeState();
}

class _PickForMeState extends State<_PickForMe> {
  final _rand = math.Random();
  late int _i = _rand.nextInt(widget.pool.length);
  bool _spinning = true;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _spin();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// Fast at first, slowing to a stop.
  void _spin() {
    setState(() => _spinning = true);
    var step = 0;
    const steps = 16;
    void tick() {
      if (!mounted) return;
      setState(() => _i = widget.pool.length == 1 ? 0 : (_i + 1 + _rand.nextInt(widget.pool.length - 1)) % widget.pool.length);
      step++;
      if (step >= steps) {
        setState(() => _spinning = false);
        return;
      }
      _timer = Timer(Duration(milliseconds: 55 + (step * step * 2.4).round()), tick);
    }

    tick();
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final s = widget.pool[_i];
    final m = s.media;
    final p = widget.progress[m.key];
    final posterW = phone ? 170.0 : 210.0;
    return Center(
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: phone ? MediaQuery.sizeOf(context).width - 40 : 420,
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 22),
          decoration: BoxDecoration(
            color: VyseColors.bg.withValues(alpha: 0.97),
            borderRadius: BorderRadius.circular(30),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ownText(
              _spinning ? tr('Picking…') : tr('Tonight, watch'),
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: tracking(1.4), color: VyseColors.accent),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: posterW,
              height: posterW * 1.5,
              child: AnimatedSwitcher(
                duration: Duration(milliseconds: _spinning ? 90 : 300),
                transitionBuilder: (child, a) => FadeTransition(
                  opacity: a,
                  child: SlideTransition(position: Tween(begin: const Offset(0, .06), end: Offset.zero).animate(a), child: child),
                ),
                child: ClipRRect(
                  key: ValueKey(_i),
                  borderRadius: BorderRadius.circular(18),
                  child: SizedBox.expand(child: _img(m.poster())),
                ),
              ),
            ),
            const SizedBox(height: 16),
            AnimatedOpacity(
              opacity: _spinning ? .35 : 1,
              duration: const Duration(milliseconds: 200),
              child: Column(children: [
                ownText(m.shown, textAlign: TextAlign.center, maxLines: 2, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900, letterSpacing: -.3)),
                const SizedBox(height: 4),
                ownText(
                  [m.kind, if (m.year != null) m.year!, if (m.rating > 0) '★ ${m.rating.toStringAsFixed(1)}', if (p != null) _left(p.left)].join('  ·  '),
                  style: TextStyle(fontSize: 12.5, color: VyseColors.textDim),
                ),
              ]),
            ),
            const SizedBox(height: 18),
            IgnorePointer(
              ignoring: _spinning,
              child: AnimatedOpacity(
                opacity: _spinning ? .3 : 1,
                duration: const Duration(milliseconds: 200),
                child: Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
                  _DialogButton(
                    icon: Icons.play_arrow_rounded,
                    label: p == null ? tr('Play') : tr('Resume'),
                    primary: true,
                    onTap: () => widget.onPlay(m, p),
                  ),
                  _DialogButton(
                    icon: Icons.info_outline_rounded,
                    label: tr('Details'),
                    onTap: () => widget.onDetails(m),
                  ),
                  if (widget.pool.length > 1) _DialogButton(icon: Icons.casino_rounded, label: tr('Spin again'), onTap: _spin),
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _DialogButton extends StatelessWidget {
  const _DialogButton({required this.icon, required this.label, required this.onTap, this.primary = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, pressed) => Squish(
      scale: pressed ? .95 : 1,
      duration: const Duration(milliseconds: 120),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: Look.box(
          borderRadius: BorderRadius.circular(28),
          color: primary ? (hovered ? Colors.white : VyseColors.ink.withValues(alpha: .92)) : VyseColors.ink.withValues(alpha: hovered ? .14 : .08),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 18, color: primary ? Colors.black : Colors.white),
          const SizedBox(width: 6),
          ownText(label, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: primary ? Colors.black : Colors.white)),
        ]),
      ),
    ),
  );
}
