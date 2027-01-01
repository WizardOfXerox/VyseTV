import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/interface_scale.dart';
import '../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../core/platform/tizen_tv.dart';
import '../../core/theme.dart';
import '../../core/nav.dart';
import '../../data/app_settings.dart';
import '../../data/audiobooks/audiobook_downloads.dart';
import '../../data/audiobooks/audiobook_player.dart';
import '../../data/catalog/tmdb.dart' show Media, episodeLabel;
import '../../data/downloads/download_shelves.dart';
import '../../data/downloads/downloads.dart';
import '../../data/downloads/episode_batch.dart' show findDownloadedEpisode, findDownloadedMovie;
import '../../data/manga/manga_downloads.dart';
import '../../data/manga/manga_library.dart' show ChapterLabel;
import '../../data/music/music_downloads.dart';
import '../../data/music/music_player.dart';
import '../../data/novel/novel_downloads.dart';
import '../../data/playback/outside_play.dart';
import '../../data/playback/stream_proxy.dart';
import '../../data/subtitles/subtitles.dart' as sub;
import '../../dpad/dpad_traversal.dart' show DpadRail;
import '../../widgets/browse_bar.dart' show PickMenu;
import '../../widgets/common.dart';
import '../../widgets/cover_deck.dart' show WordTabs;
import '../../widgets/media_rows.dart' show CardName, PosterGridDelegate;
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import '../../widgets/dialogs/torrent_file_dialog.dart' show bytesLabel;
import '../audiobooks/audiobook_player_page.dart' show openAudiobookPlayer;
import '../manga/manga_reader_page.dart' show openReader;
import '../music/music_detail_pages.dart' show openMusicPlayer;
import '../novel/novel_reader_page.dart' show NovelReaderPage;
import '../player/player_page.dart' show PlayerEpisode, openPlayer;
import '../search/open_link.dart';
import 'auto_rules_page.dart';
import '../../widgets/ambient.dart';
import '../../widgets/liquid.dart';
import '../../core/look.dart';

part 'downloads_parts.dart';
part 'saved_set_page.dart';

String _shelfName(Shelf s) => switch (s) {
  Shelf.films => tr('Films'),
  Shelf.shows => tr('Shows'),
  Shelf.anime => tr('Anime'),
  Shelf.music => tr('Music'),
  Shelf.manga => tr('Manga'),
  Shelf.novels => tr('Novels'),
  Shelf.audiobooks => tr('Audiobooks'),
};

IconData _shelfIcon(Shelf s) => switch (s) {
  Shelf.films => Icons.movie_outlined,
  Shelf.shows => Icons.live_tv_rounded,
  Shelf.anime => Icons.auto_awesome_outlined,
  Shelf.music => Icons.music_note_rounded,
  Shelf.manga => Icons.menu_book_rounded,
  Shelf.novels => Icons.auto_stories_rounded,
  Shelf.audiobooks => Icons.headphones_rounded,
};

enum _Sort { newest, name, size }

const _red = Color(0xFFFF4D4F), _redInk = Color(0xFFFFB3B4);

/// Downloads: everything saved to this device, on shelves by what it is (films, shows, anime,
/// music, manga, audiobooks). What is still coming is at the top, a show or a book as one line.
/// A film or a song plays where it is; a show, a series or a book opens on its own page
/// (saved_set_page.dart). Each card is one stop for a remote: OK plays or opens it, and holding
/// OK has the rest, as a right click and the three dots do.
class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  final _scroll = ScrollController();
  final _search = TextEditingController();
  Shelf? _shelf; // null: all of them
  Shelf? _filterShelf;
  int _filterStatus = -1; // -1 all, 0 ready, 1 downloading/queued, 2 paused/failed
  String? _filterTitle;
  _Sort _sort = _Sort.newest;
  bool _searching = false;
  bool _allComing = false; // the whole list of what is coming, not its first few

  int get _activeFilterCount => (_filterShelf != null ? 1 : 0) + (_filterStatus != -1 ? 1 : 0) + (_filterTitle != null ? 1 : 0);

  bool _matchesStatus(DownloadItem d) => switch (_filterStatus) {
    0 => d.state == DownloadState.done,
    1 => d.state == DownloadState.running || d.state == DownloadState.queued,
    2 => d.state == DownloadState.paused || d.state == DownloadState.failed,
    _ => true,
  };

  List<DownloadItem> _filteredItems(List<DownloadItem> every) => [
    for (final d in every)
      if ((_filterShelf == null || shelfOf(d) == _filterShelf) &&
          _matchesStatus(d) &&
          (_filterTitle == null || d.title == _filterTitle))
        d,
  ];

  void _clearFilters() => setState(() {
    _filterShelf = null;
    _filterStatus = -1;
    _filterTitle = null;
  });

  void _resumeShown(List<DownloadItem> targets) {
    for (final d in targets) {
      if (d.state == DownloadState.paused || d.state == DownloadState.failed) {
        Downloads.instance.resume(d);
      }
    }
  }

  Future<void> _openFilters(List<DownloadItem> every) async {
    final titles = every.map((d) => d.title).toSet().toList()..sort();
    final shelvesPresent = [for (final s in Shelf.values) if (every.any((d) => shelfOf(d) == s)) s];
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: tr('Filters'),
      barrierColor: Colors.black.withValues(alpha: .48),
      transitionDuration: const Duration(milliseconds: 280),
      transitionBuilder: (_, a, _, child) => SlideTransition(
        position: Tween(begin: const Offset(1, 0), end: Offset.zero).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
        child: child,
      ),
      pageBuilder: (panel, _, _) => Align(
        alignment: AlignmentDirectional.centerEnd,
        child: Material(
          color: VyseColors.surface,
          child: Container(
            width: math.min(400.0, MediaQuery.sizeOf(panel).width * .92),
            decoration: BoxDecoration(border: Border(left: BorderSide(color: VyseColors.stroke))),
            child: StatefulBuilder(
              builder: (context, setPanel) {
                final count = _activeFilterCount;
                final shownItems = _filteredItems(every);
                final bottom = MediaQuery.paddingOf(panel).bottom;
                void update(VoidCallback fn) {
                  setState(fn);
                  setPanel(() {});
                }
                return Column(
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(22, Layout.topChrome(panel) + 10, 10, 4),
                      child: Row(
                        children: [
                          Icon(Icons.tune_rounded, size: 20, color: VyseColors.accent),
                          const SizedBox(width: 10),
                          Expanded(child: ownText(tr('Filters'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800))),
                          if (count > 0)
                            TextButton(
                              onPressed: () => update(() {
                                _filterShelf = null;
                                _filterStatus = -1;
                                _filterTitle = null;
                              }),
                              child: Text(tr('Clear all')),
                            ),
                          IconButton(icon: Icon(Icons.close_rounded, color: VyseColors.textDim), onPressed: () => Navigator.pop(panel)),
                        ],
                      ),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(22, 8, 22, 24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _DlFilterLabel(tr('Type')),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                _DlFilterChip(
                                  label: tr('All'),
                                  count: every.length,
                                  selected: _filterShelf == null,
                                  onTap: () => update(() => _filterShelf = null),
                                ),
                                for (final s in shelvesPresent)
                                  _DlFilterChip(
                                    label: _shelfName(s),
                                    count: every.where((d) => shelfOf(d) == s).length,
                                    selected: _filterShelf == s,
                                    onTap: () => update(() => _filterShelf = _filterShelf == s ? null : s),
                                  ),
                              ],
                            ),
                            _DlFilterLabel(tr('Status')),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final (idx, label, n) in [
                                  (-1, tr('All'), every.length),
                                  (0, tr('Ready'), every.where((d) => d.state == DownloadState.done).length),
                                  (1, tr('Downloading'), every.where((d) => d.state == DownloadState.running || d.state == DownloadState.queued).length),
                                  (2, tr('Stopped'), every.where((d) => d.state == DownloadState.paused || d.state == DownloadState.failed).length),
                                ])
                                  _DlFilterChip(
                                    label: label,
                                    count: n,
                                    selected: _filterStatus == idx,
                                    onTap: () => update(() => _filterStatus = _filterStatus == idx ? -1 : idx),
                                  ),
                              ],
                            ),
                            _DlFilterLabel(tr('Title')),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                _DlFilterChip(
                                  label: tr('All'),
                                  count: every.length,
                                  selected: _filterTitle == null,
                                  onTap: () => update(() => _filterTitle = null),
                                ),
                                for (final t in titles)
                                  _DlFilterChip(
                                    label: t,
                                    count: every.where((d) => d.title == t).length,
                                    selected: _filterTitle == t,
                                    onTap: () => update(() => _filterTitle = _filterTitle == t ? null : t),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.fromLTRB(22, 8, 22, 18 + bottom),
                      child: SizedBox(
                        width: double.infinity,
                        height: 46,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: VyseColors.accent,
                            foregroundColor: VyseColors.onAccent,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(23)),
                          ),
                          onPressed: () => Navigator.pop(panel),
                          child: ownText(
                            trn(shownItems.length, 'Show {n} item', 'Show {n} items'),
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  /// Picking several to delete: the keys of those picked, null when not.
  Set<String>? _picked;

  @override
  void initState() {
    super.initState();
    Downloads.instance.initialize();
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  void _go(Shelf? s) {
    setState(() => _shelf = s);
    if (_scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
  }

  void _open(SavedSet s) => Navigator.of(context).push(ShellRoute(child: SavedSetPage(setKey: s.key)));

  void _tap(SavedSet s, List<SavedSet> among) {
    final picked = _picked;
    if (picked != null) return setState(() => picked.remove(s.key) || picked.add(s.key));
    if (s.shelf == Shelf.music) {
      final songs = [for (final x in among) if (x.shelf == Shelf.music) x.first];
      unawaited(_playSongs(context, songs, start: songs.indexOf(s.first)));
    } else if (s.single) {
      unawaited(_play(context, s.first));
    } else {
      _open(s);
    }
  }

  Future<void> _more(BuildContext card, SavedSet s, List<SavedSet> among, [Offset? at]) async {
    if (_picked != null) return _tap(s, among);
    final what = await _menuFor(card, s, at, select: true);
    if (!mounted) return;
    switch (what) {
      case 'open':
        _tap(s, among);
      case 'select':
        setState(() => _picked = {s.key});
      case 'where':
        await _reveal(context, s.shelf == Shelf.audiobooks ? File(s.first.path).parent.path : s.first.path, folder: s.shelf == Shelf.audiobooks || s.first.isFolder);
      case 'delete':
        await _delete(context, s.items, title: s.title);
    }
  }

  List<SavedSet> _sorted(List<SavedSet> sets) => switch (_sort) {
    _Sort.newest => sets,
    _Sort.name => [...sets]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase())),
    _Sort.size => [...sets]..sort((a, b) => b.size.compareTo(a.size)),
  };

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final side = phone ? 16.0 : Layout.inset(context);
    final right = pageRight(context);
    final top = Layout.windowChrome(context) + (phone ? 12 : 24);
    EdgeInsetsGeometry edge([double above = 0, double below = 0]) => EdgeInsetsDirectional.fromSTEB(side, above, right, below);

    return ColoredBox(
      color: Ambient.base(context),
      child: ListenableBuilder(
        listenable: Downloads.instance,
        builder: (context, _) {
          final every = Downloads.instance.items;
          final filtered = _filteredItems(every);
          final sets = savedSets(filtered);
          // (what has nothing to play yet is only among what is coming)
          final here = [for (final s in sets) if (s.ready.isNotEmpty) s];
          final shelves = [for (final x in Shelf.values) if (here.any((s) => s.shelf == x)) x];
          if (_shelf != null && !shelves.contains(_shelf)) _shelf = null;
          // (on one shelf, only what is coming to it)
          final coming = comingOf(_shelf == null ? sets : [for (final s in sets) if (s.shelf == _shelf) s]);
          final q = _search.text.trim().toLowerCase();
          bool said(SavedSet s) => q.isEmpty || s.title.toLowerCase().contains(q) || s.items.any((d) => d.detail.toLowerCase().contains(q));
          final found = _sorted([for (final s in here) if ((_shelf == null || s.shelf == _shelf) && said(s)) s]);
          final picked = _picked;
          if (picked != null) {
            picked.removeWhere((k) => !here.any((s) => s.key == k));
          }
          final hasStopped = filtered.any((d) => d.state == DownloadState.paused || d.state == DownloadState.failed);

          return LitBy(
            art: here.firstOrNull?.cover ?? sets.firstOrNull?.cover,
            child: PageScrollbar(
              controller: _scroll,
              child: CustomScrollView(
                controller: _scroll,
                slivers: [
                  SliverPadding(padding: edge(top), sliver: SliverToBoxAdapter(child: _header(context, every, sets, here, phone))),
                  if (_activeFilterCount > 0)
                    SliverPadding(
                      padding: edge(12),
                      sliver: SliverToBoxAdapter(
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            ownText(
                              trn(filtered.length, '{n} item shown', '{n} items shown'),
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: VyseColors.textDim),
                            ),
                            if (hasStopped)
                              _Word(tr('Resume shown'), () => _resumeShown(filtered)),
                            if (filtered.isNotEmpty)
                              _Word(tr('Delete shown'), () async {
                                final ok = await _delete(context, filtered, title: _filterTitle);
                                if (ok && mounted && _filterTitle != null && !Downloads.instance.items.any((d) => d.title == _filterTitle)) {
                                  setState(() => _filterTitle = null);
                                }
                              }),
                            _Word(tr('Clear filters'), _clearFilters),
                          ],
                        ),
                      ),
                    ),
                  if (every.isEmpty)
                    SliverToBoxAdapter(
                      child: EmptyState(
                        icon: Icons.download_outlined,
                        title: tr('Nothing downloaded yet'),
                        body: tr("While something plays, open the player's More menu and choose Download. For manga, novels, songs, and audiobooks, Download is on their own page or player."),
                      ),
                    )
                  else if (sets.isEmpty)
                    SliverToBoxAdapter(
                      child: EmptyState(
                        icon: Icons.filter_alt_off_rounded,
                        title: tr('No downloads match these filters'),
                        body: tr('Adjust or clear your filters to see saved items.'),
                      ),
                    ),
                  if (coming.isNotEmpty) SliverPadding(padding: edge(phone ? 20 : 28), sliver: SliverToBoxAdapter(child: _coming(context, coming, phone))),
                  if (here.isNotEmpty) SliverPadding(padding: edge(phone ? 18 : 26, phone ? 12 : 16), sliver: SliverToBoxAdapter(child: picked != null ? _pickBar(found, picked) : _bar(context, here, shelves, phone))),
                  if (here.isNotEmpty && found.isEmpty)
                    SliverToBoxAdapter(child: EmptyState(icon: Icons.search_off_rounded, title: tr('Nothing here matches'), body: tr('Try another word'))),
                  if (_shelf case final Shelf only)
                    ..._whole(context, only, found, edge, phone)
                  else
                    for (final x in shelves)
                      if ([for (final s in found) if (s.shelf == x) s] case final List<SavedSet> some when some.isNotEmpty) ..._some(context, x, some, edge, phone, alone: shelves.length == 1 || q.isNotEmpty),
                  SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _header(BuildContext context, List<DownloadItem> every, List<SavedSet> sets, List<SavedSet> here, bool phone) {
    final desktop = (Platform.isWindows || Platform.isMacOS || Platform.isLinux) && !LinuxTv.isTv; // (an LG or a Samsung TV says it is Linux)
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          title: tr('Downloads'),
          subtitle: every.isEmpty
              ? tr('What you download from the player shows up here')
              : PlatformDetector.isTV()
              ? tr('Hold OK on a title for more')
              : tr('On this device, with or without the internet'),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (every.isNotEmpty) ...[
                _DlFiltersButton(
                  count: _activeFilterCount,
                  compact: phone,
                  onTap: () => _openFilters(every),
                ),
                const SizedBox(width: 8),
              ],
              _Round(
                icon: Icons.rule_rounded,
                tooltip: tr('Auto rules'),
                onTap: () => Navigator.of(context).push(ShellRoute(child: const AutoRulesPage())),
              ),
              if (desktop) ...[
                const SizedBox(width: 8),
                _Round(icon: Icons.folder_open_rounded, tooltip: tr('Open the downloads folder'), onTap: () async {
                  final folder = await Downloads.instance.root();
                  if (context.mounted) await _reveal(context, folder.path, folder: true);
                }),
              ],
            ],
          ),
        ),
        if (here.isNotEmpty) ...[SizedBox(height: phone ? 18 : 24), _Storage(sets: here)],
      ],
    );
  }

  Widget _coming(BuildContext context, List<({String key, SavedSet? set, List<DownloadItem> items})> coming, bool phone) {
    final all = [for (final c in coming) ...c.items];
    final moving = all.where(SavedSet.isMoving).toList();
    final stopped = all.where((d) => !SavedSet.isMoving(d)).toList();
    // (on a small screen, what is here already comes first)
    final few = phone || PlatformDetector.isTV() ? 2 : 4;
    final shown = _allComing || coming.length <= few + 1 ? coming : coming.take(few).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: ownText(moving.isEmpty ? tr('Stopped') : tr('On their way'), style: Look.heading)),
            if (moving.isNotEmpty && Downloads.instance.speedTracker.samples.length >= 2) ...[
              _SpeedSparkline(samples: Downloads.instance.speedTracker.samples),
              const SizedBox(width: 12),
            ],
            if (stopped.any((d) => d.state == DownloadState.failed))
              _Word(tr('Retry failed'), () => Downloads.instance.retryFailed(), count: stopped.where((d) => d.state == DownloadState.failed).length),
            if (all.length > 1)
              moving.isNotEmpty
                  ? _Word(tr('Pause all'), () {
                      // (the ones waiting first, or each takes the place of the one paused before it)
                      for (final d in moving.where((d) => d.state == DownloadState.queued).toList()) {
                        Downloads.instance.pause(d);
                      }
                      for (final d in moving) {
                        if (SavedSet.isMoving(d)) Downloads.instance.pause(d);
                      }
                    })
                  : _Word(tr('Resume all'), () {
                      for (final d in stopped) {
                        Downloads.instance.resume(d);
                      }
                    }),
          ],
        ),
        if (Downloads.instance.waitingForNetwork) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Look.control),
              color: VyseColors.accent.withValues(alpha: .14),
            ),
            child: Row(
              children: [
                Icon(
                  Downloads.instance.networkStatus == DownloadNetworkStatus.offline ? Icons.wifi_off_rounded : Icons.signal_cellular_alt_rounded,
                  size: 18,
                  color: VyseColors.accent,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ownText(
                    Downloads.instance.networkStatus == DownloadNetworkStatus.offline
                        ? tr('Waiting for network connection')
                        : tr('Waiting for Wi-Fi (Wi-Fi only mode is on)'),
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: VyseColors.text),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, c) {
            const gap = 10.0;
            // (two abreast where there is room for both to be read)
            final across = c.maxWidth >= 860 && shown.length > 1 ? 2 : 1;
            final wide = (c.maxWidth - gap * (across - 1)) / across;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [for (final (i, one) in shown.indexed) SizedBox(key: ValueKey('coming/${one.key}'), width: wide, child: _comingRow(context, one, phone, i == 0))],
            );
          },
        ),
        if (shown.length < coming.length || _allComing && coming.length > few + 1) ...[
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: _Word(_allComing ? tr('Show fewer') : trn(coming.length - shown.length, '{n} more', '{n} more'), () => setState(() => _allComing = !_allComing)),
          ),
        ],
      ],
    );
  }

  Widget _comingRow(BuildContext context, ({String key, SavedSet? set, List<DownloadItem> items}) c, bool phone, bool start) => _ComingRow(
    set: c.set,
    items: c.items,
    phone: phone,
    start: start,
    onMenu: (row, at) async {
      final set = c.set;
      final what = await _menu(row, at, [
        if (set != null && !set.single) ('open', Icons.format_list_bulleted_rounded, tr('Open')),
        if (AppSettings.externalDownloaderUrl.value.trim().isNotEmpty && c.items.length == 1 && c.items.first.url.startsWith('http'))
          ('external', Icons.open_in_new_rounded, tr('Open in external downloader')),
        ('delete', Icons.delete_outline_rounded, tr('Remove')),
      ]);
      if (!context.mounted) return;
      if (what == 'open') _open(set!);
      if (what == 'external') {
        await openInExternalDownloader(AppSettings.externalDownloaderUrl.value, c.items.first.url);
      }
      if (!context.mounted) return;
      if (what == 'delete') await _delete(context, c.items, title: set?.title ?? tr('Music'));
    },
  );

  /// The one row over the shelves: which of them, their order, and a search in its place.
  Widget _bar(BuildContext context, List<SavedSet> here, List<Shelf> shelves, bool phone) {
    int count(Shelf s) => here.where((x) => x.shelf == s).length;
    if (_searching) {
      return SizedBox(
        height: 46,
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _search,
                autofocus: true,
                style: const TextStyle(fontSize: 14.5),
                cursorColor: VyseColors.accent,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: tr('Search your downloads'),
                  hintStyle: TextStyle(fontSize: 14.5, color: VyseColors.textFaint),
                  prefixIcon: Icon(Icons.search_rounded, size: 20, color: VyseColors.textFaint),
                  contentPadding: const EdgeInsets.symmetric(vertical: 13),
                  filled: true,
                  fillColor: Look.fill,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(23), borderSide: BorderSide.none),
                ),
              ),
            ),
            const SizedBox(width: 8),
            _Round(icon: Icons.close_rounded, tooltip: tr('Close'), onTap: () {
              _search.clear();
              setState(() => _searching = false);
            }),
          ],
        ),
      );
    }
    return DpadRail(
      wholeLine: true,
      child: Row(
        children: [
          Expanded(
            child: shelves.length < 2
                ? ownText(_shelfName(shelves.first), style: Look.heading)
                : Transform.translate(
                    // (the first word, not the room round it, lines up with the page's edge)
                    offset: Offset(-9 * onward, 0),
                    child: WordTabs<Shelf?>(
                      options: [(null, tr('All'), 0), for (final s in shelves) (s, _shelfName(s), count(s))],
                      selected: _shelf,
                      onPick: _go,
                    ),
                  ),
          ),
          const SizedBox(width: 8),
          PickMenu<_Sort>(
            name: tr('Sort'),
            options: [
              (value: _Sort.newest, label: tr('Newest'), note: null),
              (value: _Sort.name, label: tr('Name'), note: null),
              (value: _Sort.size, label: tr('Size'), note: null),
            ],
            selected: _sort,
            onPick: (s) => setState(() => _sort = s),
          ),
          if (here.length > 6) ...[
            const SizedBox(width: 4),
            _Round(icon: Icons.search_rounded, tooltip: tr('Search your downloads'), onTap: () => setState(() => _searching = true)),
          ],
        ],
      ),
    );
  }

  Widget _pickBar(List<SavedSet> found, Set<String> picked) {
    final chosen = [for (final s in found) if (picked.contains(s.key)) ...s.items];
    final size = bytesLabel(chosen.fold(0, (n, d) => n + SavedSet.sizeOf(d)));
    return SizedBox(
      height: 46,
      child: DpadRail(
        wholeLine: true,
        child: Row(
          children: [
            _Round(icon: Icons.close_rounded, tooltip: tr('Done'), start: true, onTap: () => setState(() => _picked = null)),
            const SizedBox(width: 12),
            Expanded(
              child: ownText(
                [trn(picked.length, '{n} selected', '{n} selected'), if (size.isNotEmpty) size].join('  ·  '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Look.label,
              ),
            ),
            if (picked.length < found.length) _Word(tr('Select all'), () => setState(() => picked.addAll([for (final s in found) s.key]))),
            const SizedBox(width: 6),
            _Button(
              icon: Icons.delete_outline_rounded,
              label: tr('Delete'),
              danger: true,
              onTap: chosen.isEmpty
                  ? null
                  : () async {
                      if (await _delete(context, chosen) && mounted) setState(() => _picked = null);
                    },
            ),
          ],
        ),
      ),
    );
  }

  double _coverMax(BuildContext context, bool phone) => phone ? 124 : (MediaQuery.sizeOf(context).width * .115).clamp(150, 196);

  Widget _cover(SavedSet s, List<SavedSet> among) => _CoverCard(
    key: ValueKey(s.key),
    set: s,
    picking: _picked != null,
    picked: _picked?.contains(s.key) ?? false,
    onTap: () => _tap(s, among),
    onMenu: (card, at) => _more(card, s, among, at),
  );

  Widget _song(SavedSet s, List<SavedSet> among) => _SongRow(
    key: ValueKey(s.key),
    song: s.first,
    picking: _picked != null,
    picked: _picked?.contains(s.key) ?? false,
    onTap: () => _tap(s, among),
    onMenu: (row, at) => _more(row, s, among, at),
  );

  /// All of one shelf.
  List<Widget> _whole(BuildContext context, Shelf shelf, List<SavedSet> sets, EdgeInsetsGeometry Function([double, double]) edge, bool phone) {
    if (sets.isEmpty) return const [];
    return [
      if (shelf == Shelf.music && _picked == null) SliverPadding(padding: edge(0, 14), sliver: SliverToBoxAdapter(child: _playAll(sets))),
      SliverPadding(
        padding: edge(),
        sliver: shelf == Shelf.music
            ? SliverGrid.builder(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 620, mainAxisExtent: _SongRow.height, mainAxisSpacing: 4, crossAxisSpacing: 20),
                itemCount: sets.length,
                itemBuilder: (context, i) => _song(sets[i], sets),
              )
            : SliverGrid.builder(
                gridDelegate: PosterGridDelegate(maxCrossAxisExtent: _coverMax(context, phone), extra: CardName.heightOf(context), mainAxisSpacing: 16, crossAxisSpacing: phone ? 10 : 14),
                itemCount: sets.length,
                itemBuilder: (context, i) => _cover(sets[i], sets),
              ),
      ),
    ];
  }

  Widget _playAll(List<SavedSet> songs) => DpadRail(
    child: Row(
      children: [
        Flexible(child: _Button(icon: Icons.play_arrow_rounded, label: tr('Play all'), primary: true, onTap: () => _playSongs(context, [for (final s in songs) s.first]))),
        const SizedBox(width: 8),
        Flexible(child: _Button(icon: Icons.shuffle_rounded, label: tr('Shuffle'), onTap: () => _playSongs(context, [for (final s in songs) s.first], shuffled: true))),
      ],
    ),
  );

  /// The start of one shelf, under All: a row or two, and the way to the rest.
  List<Widget> _some(BuildContext context, Shelf shelf, List<SavedSet> sets, EdgeInsetsGeometry Function([double, double]) edge, bool phone, {required bool alone}) {
    // (the only shelf there is, or what a search found: all of it)
    if (alone && Shelf.values.where((x) => sets.any((s) => s.shelf == x)).length == 1 && _search.text.isEmpty) return _whole(context, shelf, sets, edge, phone);
    return [
      SliverPadding(
        padding: edge(phone ? 14 : 20, 12),
        sliver: SliverToBoxAdapter(
          child: Row(
            children: [
              Expanded(child: ownText(_shelfName(shelf), maxLines: 1, overflow: TextOverflow.ellipsis, style: Look.headingSmall)),
              if (_search.text.isEmpty && sets.length > 3) _Word(tr('See all'), () => _go(shelf), count: sets.length),
            ],
          ),
        ),
      ),
      SliverPadding(
        padding: edge(0, phone ? 6 : 10),
        sliver: SliverToBoxAdapter(
          child: LayoutBuilder(
            builder: (context, c) {
              if (shelf == Shelf.music) {
                const gap = 20.0;
                final across = math.max(1, (c.maxWidth / (620 + gap)).ceil());
                final wide = (c.maxWidth - gap * (across - 1)) / across;
                return Wrap(
                  spacing: gap,
                  runSpacing: 4,
                  children: [for (final s in sets.take(across == 1 ? 5 : across * 3)) SizedBox(width: wide, height: _SongRow.height, child: _song(s, sets))],
                );
              }
              final gap = phone ? 10.0 : 14.0;
              final across = math.max(1, (c.maxWidth / (_coverMax(context, phone) + gap)).ceil());
              final wide = (c.maxWidth - gap * (across - 1)) / across;
              return Wrap(
                spacing: gap,
                runSpacing: 16,
                children: [
                  for (final s in sets.take(phone ? across * 2 : across)) SizedBox(width: wide, height: wide * 1.5 + CardName.heightOf(context), child: _cover(s, sets)),
                ],
              );
            },
          ),
        ),
      ),
    ];
  }
}

/// Plays [songs] in this order, from [start].
Future<void> _playSongs(BuildContext context, List<DownloadItem> songs, {int start = 0, bool shuffled = false}) async {
  final ready = [for (final d in songs) if (d.state == DownloadState.done) d];
  if (ready.isEmpty) return;
  final at = ready[start.clamp(0, ready.length - 1)];
  if (!shuffled && !await File(at.path).exists()) {
    if (context.mounted) _missing(context);
    return;
  }
  await MusicPlayer.instance.playQueue([for (final d in ready) MusicDownloads.trackOf(d)], start: ready.indexOf(at), shuffled: shuffled);
  if (context.mounted) await openMusicPlayer(context);
}

void _missing(BuildContext context) => showToast(
  context,
  Text(tr('Downloaded file is missing from this device'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
  icon: Icons.error_outline_rounded,
);

Future<void> _listen(BuildContext context, List<DownloadItem> saved, {int? chapter}) async {
  final book = bookOf(saved.first), p = AudiobookPlayer.instance;
  final at = chapter ?? p.progressFor(book)?.chapter ?? saved.where((d) => d.state == DownloadState.done).first.bookChapter;
  await p.play(book, chaptersOf(saved), chapterIndex: at);
  if (context.mounted) await openAudiobookPlayer(context);
}

/// Deletes [items] from this device, after asking. [title]: what they are of, when it is one thing.
/// True once they are gone.
Future<bool> _delete(BuildContext context, List<DownloadItem> items, {String? title}) async {
  final one = items.length == 1 ? items.first : null;
  final coming = one != null && one.state != DownloadState.done;
  final ok = await showVyseDialog<bool>(
    context: context,
    useRootNavigator: true,
    builder: (ctx) => VyseAlertDialog(
      backgroundColor: VyseColors.surfaceHi,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
      title: ownText(
        coming ? tr('Stop and remove this download?') : trn(items.length, 'Delete this download?', 'Delete {n} downloads?'),
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: ownText(
          coming
              ? tr("What's been downloaded of {title} so far is deleted.", {'title': one.title})
              : one != null
              ? tr('{title} is deleted from this device.', {'title': one.title})
              : title != null
              ? trn(items.length, '{n} download of {title} is deleted from this device.', '{n} downloads of {title} are deleted from this device.', {'title': title})
              : tr('They are deleted from this device.'),
          style: TextStyle(color: VyseColors.textDim, height: 1.45),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(items.length == 1 ? tr('Keep it') : tr('Keep them'))),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: _red, foregroundColor: Colors.white),
          onPressed: () => Navigator.pop(ctx, true),
          child: ownText(coming ? tr('Remove') : tr('Delete'), style: const TextStyle(fontWeight: FontWeight.w800)),
        ),
      ],
    ),
  );
  if (ok != true) return false;
  // (what waits first, or it starts as the ones before it go)
  final order = [...items]..sort((a, b) => (a.state == DownloadState.queued ? 0 : 1).compareTo(b.state == DownloadState.queued ? 0 : 1));
  await Future.wait([for (final d in order) Downloads.instance.remove(d)]);
  return true;
}

/// A menu over [card] ([at]: where it was pressed, else its middle). Gives the value picked.
Future<String?> _menu(BuildContext card, Offset? at, List<(String, IconData, String)> items) {
  final box = card.findRenderObject();
  final p = InterfaceScale.inApp(at ?? (box is RenderBox && box.hasSize ? box.localToGlobal(box.size.center(Offset.zero)) : Offset.zero));
  return showVyseMenu<String>(
    context: card,
    // (on a phone, above the navbar)
    useRootNavigator: true,
    color: VyseColors.surfaceHi,
    position: RelativeRect.fromLTRB(p.dx, p.dy, p.dx, p.dy),
    items: [
      for (final (value, icon, label) in items)
        PopupMenuItem(
          value: value,
          height: 42,
          child: Row(
            children: [
              Icon(icon, size: 18, color: value == 'delete' ? _redInk : VyseColors.textDim),
              const SizedBox(width: 11),
              Flexible(child: ownText(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: value == 'delete' ? _redInk : null))),
            ],
          ),
        ),
    ],
  );
}

Future<String?> _menuFor(BuildContext card, SavedSet s, Offset? at, {bool select = false}) {
  final phone = Platform.isAndroid || Platform.isIOS;
  return _menu(card, at, [
    ('open', s.single ? Icons.play_arrow_rounded : Icons.format_list_bulleted_rounded, s.single ? tr('Play') : tr('Open')),
    if (s.single || s.shelf == Shelf.audiobooks) ('where', phone ? Icons.info_outline_rounded : Icons.folder_open_rounded, phone ? tr('Where it is') : tr('Open folder')),
    if (select) ('select', Icons.check_circle_outline_rounded, tr('Select several')),
    ('delete', Icons.delete_outline_rounded, tr('Delete')),
  ]);
}

/// Plays a finished downloaded film or episode where it was left (used by Downloads and Watch Next).
Future<void> playDownloadItem(BuildContext context, DownloadItem d) => _play(context, d);

/// Plays [media] (and optional [episode]), checking whether a finished local download exists.
/// Honours [AppSettings.askWhenDownloaded] with a choice dialog when saved on disk, and falls
/// back gracefully to streaming if the local file disappeared.
Future<void> playMaybeDownloaded(
  BuildContext context,
  Media media, {
  PlayerEpisode? episode,
  int? runtime,
}) async {
  await Downloads.instance.initialize();
  final d = episode != null
      ? findDownloadedEpisode(media, episode.season, episode.number)
      : findDownloadedMovie(media);
  if (d == null) {
    if (context.mounted) await openPlayer(context, media, episode: episode, runtime: runtime);
    return;
  }
  final exists = d.isFolder ? await File('${d.path}${Platform.pathSeparator}index.m3u8').exists() : await File(d.path).exists();
  if (!exists) {
    if (!context.mounted) return;
    _missing(context);
    await openPlayer(context, media, episode: episode, runtime: runtime);
    return;
  }
  if (!context.mounted) return;
  if (AppSettings.askWhenDownloaded.value) {
    final isEp = episode != null;
    final size = bytesLabel(SavedSet.sizeOf(d));
    final aud = '${d.meta['audioTag'] ?? ''}'.trim();
    final audioBadge = aud == 'sub' ? 'Sub' : aud == 'dub' ? 'Dub' : aud == 'dual' ? 'Dual' : '';
    final detailsLine = [
      if (d.detail.isNotEmpty) d.detail.split(' · ').first,
      if (audioBadge.isNotEmpty) audioBadge,
      if (size.isNotEmpty) size,
    ].join(' · ');
    final choice = await showVyseDialog<String>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => VyseAlertDialog(
        backgroundColor: VyseColors.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: ownText(
          isEp ? tr('Episode downloaded') : tr('Movie downloaded'),
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ownText(
                isEp
                    ? tr('This episode is saved on this device. Play the local file, or look for a stream again?')
                    : tr('This movie is saved on this device. Play the local file, or look for a stream again?'),
                style: TextStyle(color: VyseColors.textDim, height: 1.45),
              ),
              if (detailsLine.isNotEmpty) ...[
                const SizedBox(height: 10),
                ownText(detailsLine, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: VyseColors.accent)),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel'))),
          TextButton(onPressed: () => Navigator.pop(ctx, 'stream'), child: Text(tr('Play from stream'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: VyseColors.accent, foregroundColor: VyseColors.onAccent),
            onPressed: () => Navigator.pop(ctx, 'local'),
            child: ownText(tr('Play local file'), style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (!context.mounted) return;
    if (choice == 'stream') {
      await openPlayer(context, media, episode: episode, runtime: runtime);
      return;
    }
    if (choice != 'local') return;
  }
  await playDownloadItem(context, d);
}

/// Plays a finished film or episode where it was left. (A song goes through [_playSongs].)
Future<void> _play(BuildContext context, DownloadItem d) async {
  final exists = d.isFolder ? await File('${d.path}${Platform.pathSeparator}index.m3u8').exists() : await File(d.path).exists();
  if (!exists) {
    if (context.mounted) _missing(context);
    return;
  }
  final String url;
  if (d.isFolder) {
    // a saved stream opens as a stream does, from this device
    url = '${await StreamProxy.instance.serveFolder(d.path)}/index.m3u8';
  } else {
    url = d.path;
  }
  if (!context.mounted) return;
  final at = Duration(milliseconds: d.positionMs);
  final resume = d.positionMs > 5000 && (d.durationMs == 0 || d.positionMs < d.durationMs * .95) ? at : null;
  await playDirect(
    context,
    DirectPlayback(
      title: [d.title, if (d.detail.isNotEmpty) d.detail.split(' · ').first].join(' · '),
      url: url,
      hls: d.isFolder,
      label: 'Downloaded',
      note: tr('On this device'),
      resumeAt: resume,
      downloadable: false,
      // its own subtitles, and more from the subtitle sites by the title it is
      subtitles: [
        for (final (i, s) in d.subtitles.indexed)
          if (s['path'] != null && File(s['path']!).existsSync())
            sub.subtitleTrack('download-$i', 'Downloaded', s['lang'] ?? 'en', Uri.file(s['path']!).toString(), format: s['path']!.split('.').last),
      ],
      lookup: d.subtitleLookup,
      poster: d.poster,
      onProgress: (p, dur) => Downloads.instance.remember(d, p, dur),
    ),
  );
}


/// Starts Explorer. The tests, which press every button, put their own in its place.
@visibleForTesting
Future<void> Function(List<String> arguments) startExplorer = (arguments) => Process.start('explorer.exe', arguments);

/// Shows the file in the system's file manager, or says where it is where there's none to open.
Future<void> _reveal(BuildContext context, String path, {required bool folder}) async {
  final dir = folder ? path : File(path).parent.path;
  var ok = false;
  try {
    if (Platform.isWindows) {
      // (asked for a folder that is gone, Explorer opens Documents instead)
      if (Directory(dir).existsSync()) {
        await startExplorer(folder ? [path] : ['/select,', path]);
        ok = true;
      }
    } else if (Platform.isMacOS || Platform.isLinux) {
      ok = await launchUrl(Uri.directory(dir));
    }
  } catch (_) {}
  if (ok || !context.mounted) return;
  await showVyseDialog<void>(
    context: context,
    useRootNavigator: true,
    builder: (ctx) => VyseAlertDialog(
      backgroundColor: VyseColors.surfaceHi,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
      title: Text(tr('Where it is'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380), child: SelectableText(path, style: TextStyle(color: VyseColors.textDim, height: 1.45, fontSize: 13))),
      actions: [
        TextButton(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: path));
            Navigator.pop(ctx);
          },
          child: Text(tr('Copy')),
        ),
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close'))),
      ],
    ),
  );
}


String _clock(int seconds) {
  final h = seconds ~/ 3600, m = (seconds % 3600) ~/ 60, s = seconds % 60;
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}' : '$m:${s.toString().padLeft(2, '0')}';
}

String _left(int seconds) {
  if (seconds < 60) return tr('under a minute left');
  if (seconds < 3600) return trn((seconds / 60).round(), '{n} min left', '{n} min left');
  final h = seconds ~/ 3600, m = ((seconds % 3600) / 60).round();
  return m == 0 ? trn(h, '{n} h left', '{n} h left') : tr('{h} h {m} min left', {'h': h, 'm': m});
}

class _DlFilterLabel extends StatelessWidget {
  const _DlFilterLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 10),
    child: ownText(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: VyseColors.textDim)),
  );
}

class _DlFilterChip extends StatelessWidget {
  const _DlFilterChip({required this.label, this.count, required this.selected, required this.onTap});
  final String label;
  final int? count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, pressed) => AnimatedScale(
      scale: pressed ? .94 : 1,
      duration: const Duration(milliseconds: 120),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: selected ? Colors.white : VyseColors.ink.withValues(alpha: hovered ? .12 : .06),
          border: Border.all(color: selected ? Colors.white : VyseColors.stroke),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: ownText(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: selected ? Colors.black : hovered ? VyseColors.text : VyseColors.textDim,
                ),
              ),
            ),
            if (count != null) ...[
              const SizedBox(width: 6),
              ownText(
                '$count',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: selected ? VyseColors.accent : VyseColors.textFaint,
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

class _DlFiltersButton extends StatelessWidget {
  const _DlFiltersButton({required this.count, required this.compact, required this.onTap});
  final int count;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, pressed) => AnimatedScale(
      scale: pressed ? .94 : 1,
      duration: const Duration(milliseconds: 120),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        height: 40,
        padding: EdgeInsets.symmetric(horizontal: compact && count == 0 ? 10 : 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          color: VyseColors.ink.withValues(alpha: hovered ? .14 : .07),
          border: Border.all(color: count > 0 ? VyseColors.accent : VyseColors.stroke),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.tune_rounded, size: 17),
            if (!compact) ...[
              const SizedBox(width: 6),
              ownText(tr('Filters'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            ],
            if (count > 0) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(color: VyseColors.accent, borderRadius: BorderRadius.circular(10)),
                child: ownText('$count', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: VyseColors.onAccent)),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

