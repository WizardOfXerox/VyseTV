import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/nav.dart' show ShellRoute;
import '../../core/nav_sections.dart' show NavLayout;
import '../../core/theme.dart';
import '../../data/downloads/downloads.dart' show DownloadKind, DownloadState, Downloads;
import '../../data/merge/cross_source_merge.dart';
import '../../data/novel/novel_downloads.dart';
import '../../data/novel/novel_library.dart';
import '../../data/novel/novel_plugins.dart';
import '../../data/translation/translation_service.dart';
import '../../dpad/dpad_traversal.dart' show DpadRail, DpadStart;
import '../../models/novel/novel.dart';
import '../../widgets/common.dart';
import '../../widgets/media_rows.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import 'novel_download_page.dart';
import 'novel_reader_page.dart';
import '../../widgets/ambient.dart';
import '../../core/look.dart';
import '../../widgets/liquid.dart';

/// A novel, built like a manga series' page: the cover blown up and blurred as a full-screen
/// backdrop, cover + facts + actions over it, then every chapter as a grid of flat tiles. When
/// its own source fails, the sources linked to it (mirrors) are tried in turn.
class NovelDetailsPage extends StatefulWidget {
  const NovelDetailsPage({
    super.key,
    required this.novel,
    this.heroTag,
    this.initialMirrors = const [],
  });

  final Novel novel;
  final String? heroTag;

  /// The same novel on other sources (a match found on several), linked to it as it opens.
  final List<Novel> initialMirrors;

  @override
  State<NovelDetailsPage> createState() => _NovelDetailsPageState();
}

class _NovelDetailsPageState extends State<NovelDetailsPage> {
  final _scroll = ScrollController();
  final _filter = TextEditingController();
  late Novel _canonical = widget.novel;
  late Novel _active = widget.novel;
  NovelSource? _source;
  List<NovelChapter> _chapters = const [];
  NovelProgress? _progress;
  int _loadedPage = 1;
  int? _totalPages;
  int? _uiPage = 0;
  int _gen = 0;
  bool _loading = true;
  bool _loadingMore = false;
  bool _loadingAllPages = false;
  bool _newestFirst = false;
  bool _synopsisOpen = false;
  String _chapterQuery = '';
  String? _error;
  String? _translatedSummary;
  bool _translating = false;

  @override
  void initState() {
    super.initState();
    NovelHistory.revision.addListener(_onHistoryChanged);
    Downloads.instance.addListener(_onDownloads);
    Downloads.instance.initialize().then((_) => _onDownloads());
    _filter.addListener(() {
      final q = _filter.text.trim().toLowerCase();
      if (q != _chapterQuery && mounted) setState(() => _chapterQuery = q);
    });
    // more chapters as the end of the list comes near (a source that pages its chapters)
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 700) _loadNextChaptersPage();
    });
    if (widget.initialMirrors.isNotEmpty) {
      unawaited(MergedNovelLinks.mergeAutoMirrors(_canonical.id, widget.initialMirrors));
    }
    _load();
  }

  @override
  void dispose() {
    NovelHistory.revision.removeListener(_onHistoryChanged);
    Downloads.instance.removeListener(_onDownloads);
    _scroll.dispose();
    _filter.dispose();
    super.dispose();
  }

  int _savedCount = -1;
  void _onDownloads() {
    final n = Downloads.instance.items.where((d) => d.kind == DownloadKind.novel && d.state == DownloadState.done).length;
    if (n == _savedCount || !mounted) return;
    _savedCount = n;
    setState(() {});
  }

  void _onHistoryChanged() {
    unawaited(NovelHistory.forNovel(_canonical).then((p) {
      if (mounted) setState(() => _progress = p);
    }));
  }

  Future<void> _toggleTranslate() async {
    if (_translatedSummary != null) {
      setState(() => _translatedSummary = null);
      return;
    }
    if (_translating || _active.summary.isEmpty) return;
    setState(() => _translating = true);
    try {
      final res = await AiTranslationService.instance.translateQuick(_active.summary);
      if (mounted) setState(() => _translatedSummary = res);
    } catch (e) {
      if (mounted) showToast(context, Text(tr('Translation failed: {e}', {'e': e})), icon: Icons.error_outline_rounded);
    } finally {
      if (mounted) setState(() => _translating = false);
    }
  }

  Future<void> _load({bool allowAutoFallback = true}) async {
    final gen = ++_gen;
    setState(() {
      _loading = true;
      _loadingAllPages = false;
      _error = null;
    });
    try {
      final src = await NovelPlugins.sourceFor(_active);
      if (src == null) throw StateError(_active.sourceName.isEmpty ? tr('The plugin for this novel is not installed.') : tr('The plugin for {name} is not installed.', {'name': _active.sourceName}));
      final results = await Future.wait([NovelPlugins.details(src, _active), NovelHistory.forNovel(_canonical)]);
      if (!mounted || gen != _gen) return;
      _apply(src, results[0] as NovelDetails, results[1] as NovelProgress?);
    } catch (e) {
      if (!mounted || gen != _gen) return;
      // its own source failed: the linked mirrors, in turn
      if (allowAutoFallback && _active.id == _canonical.id) {
        for (final m in MergedNovelLinks.linksFor(_canonical.id)) {
          try {
            final src = await NovelPlugins.sourceFor(m);
            if (src == null) continue;
            final details = await NovelPlugins.details(src, m);
            final prog = await NovelHistory.forNovel(_canonical);
            if (!mounted || gen != _gen) return;
            _apply(src, details, prog);
            return;
          } catch (_) {}
        }
      }
      if (!mounted || gen != _gen) return;
      setState(() {
        _error = '$e'.replaceFirst('Bad state: ', '').replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  void _apply(NovelSource src, NovelDetails details, NovelProgress? prog) {
    if (details.novel.id == _canonical.id) {
      _canonical = details.novel;
      unawaited(NovelFavorites.updateMetadata(details.novel));
    }
    setState(() {
      _source = src;
      _active = details.novel;
      _chapters = details.chapters;
      _totalPages = details.totalPages;
      _progress = prog;
      _loadedPage = 1;
      _uiPage = 0;
      _loading = false;
      _error = null;
    });
  }

  void _switchSource(Novel target) {
    if (target.id == _active.id && !_loading && _error == null) return;
    setState(() {
      _active = target;
      _translatedSummary = null;
    });
    _load(allowAutoFallback: false);
  }

  Future<bool> _loadNextChaptersPage() async {
    final src = _source;
    final gen = _gen;
    if (src == null || _loadingMore || _loading) return false;
    if (_totalPages == null || _loadedPage >= _totalPages!) return false;
    setState(() => _loadingMore = true);
    try {
      final next = _loadedPage + 1;
      final more = await NovelPlugins.chaptersPage(src, _active, next);
      if (!mounted || gen != _gen) return false;
      final seen = {for (final c in _chapters) c.path};
      setState(() {
        _chapters = [..._chapters, ...more.where((c) => seen.add(c.path))];
        _loadedPage = next;
        _loadingMore = false;
      });
      return true;
    } catch (_) {
      if (mounted && gen == _gen) setState(() => _loadingMore = false);
      return false;
    }
  }

  Future<void> _loadAllChaptersPages() async {
    if (_loadingAllPages) {
      setState(() => _loadingAllPages = false);
      return;
    }
    final gen = _gen;
    setState(() => _loadingAllPages = true);
    try {
      while (mounted && gen == _gen && _loadingAllPages && _totalPages != null && _loadedPage < _totalPages!) {
        final ok = await _loadNextChaptersPage();
        if (!ok) break;
      }
    } finally {
      if (mounted && gen == _gen) setState(() => _loadingAllPages = false);
    }
  }

  Future<void> _openReader(int index, {double fraction = 0.0, double? offset}) async {
    final src = _source;
    if (src == null || _chapters.isEmpty) return;
    await Navigator.of(context, rootNavigator: true).push(
      ShellRoute(
        child: NovelReaderPage(
          novel: _canonical,
          source: src,
          chapters: _chapters,
          initialChapterIndex: index,
          initialScrollFraction: fraction,
          initialScrollOffset: offset,
        ),
      ),
    );
    final prog = await NovelHistory.forNovel(_canonical);
    if (mounted) setState(() => _progress = prog);
  }

  Future<void> _openMirrors() => showVyseSheet<void>(
    context: context,
    // (over the phone's navbar, not under it)
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: VyseColors.surfaceHi,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (_) => _MirrorSheet(canonical: _canonical),
  );

  /// The chapter to carry on from: where you were, else the first.
  int get _resumeAt => _progress == null || _chapters.isEmpty
      ? 0
      : bestMatchingNovelChapterIndex(_chapters, previousName: _progress!.chapterName, fallbackIndex: _progress!.chapterIndex);

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final cover = _active.cover.isNotEmpty ? _active.cover : _canonical.cover;

    return ColoredBox(
      color: Ambient.base(context),
      child: Stack(children: [
        Positioned.fill(child: LitBy(art: cover.isEmpty ? null : cover, child: const SizedBox.expand())),
        PageScrollbar(
          controller: _scroll,
          child: CustomScrollView(controller: _scroll, slivers: [
            SliverPadding(
              padding: EdgeInsetsDirectional.fromSTEB(inset - 8, Layout.topChrome(context) + (phone ? 10 : 22), right, phone ? 8 : 14),
              sliver: SliverToBoxAdapter(child: Align(alignment: AlignmentDirectional.centerStart, child: BackLink(onTap: () => Navigator.of(context).maybePop()))),
            ),
            SliverPadding(
              padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, phone ? 28 : 40),
              sliver: SliverToBoxAdapter(child: phone ? _phoneHero(cover) : _wideHero(cover)),
            ),
            ..._chapterSlivers(inset, right),
            SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
          ]),
        ),
      ]),
    );
  }

  Widget _cover(String url, double w) => Container(
    width: w,
    height: w * 1.5,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(14),
      color: VyseColors.surface,
    ),
    clipBehavior: Clip.antiAlias,
    child: Hero(
      tag: widget.heroTag ?? 'novel/details/${_canonical.id}',
      child: NetImage(url: url, fallback: Icons.auto_stories_rounded),
    ),
  );

  Widget _wideHero(String cover) {
    final s = MediaQuery.sizeOf(context);
    final byH = (s.height * .56 / 1.5).clamp(120.0, 250.0);
    final byW = (s.width * .14).clamp(136.0, 250.0);
    return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
      _cover(cover, byW < byH ? byW : byH),
      SizedBox(width: s.width < 820 ? 22 : 36),
      Expanded(child: _info()),
    ]);
  }

  Widget _phoneHero(String cover) {
    final s = MediaQuery.sizeOf(context);
    if (Layout.isLandscapePhone(context)) {
      final w = (s.height * .58 / 1.5).clamp(96.0, 152.0);
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _cover(cover, w),
        const SizedBox(width: 20),
        Expanded(child: _info()),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Center(child: _cover(cover, (s.width * .45).clamp(136.0, 176.0))),
      const SizedBox(height: 22),
      _info(),
    ]);
  }

  Widget _info() {
    final phone = Layout.isPhone(context);
    final n = _active;
    final authorParts = <String>[];
    final seenAuthors = <String>{};
    for (final raw in n.author.split(',')) {
      final t = raw.trim();
      if (t.isNotEmpty && seenAuthors.add(t.toLowerCase())) authorParts.add(t);
    }
    final author = authorParts.join(', ');
    final genres = <String>[];
    final seenGenres = <String>{};
    for (final raw in n.genres) {
      final t = raw.trim();
      if (t.isNotEmpty && seenGenres.add(t.toLowerCase())) genres.add(t);
    }
    final meta = [n.sourceName, n.status].where((s) => s.trim().isNotEmpty).toList();
    final synopsis = (_translatedSummary ?? n.summary).trim();
    return FadeSlideIn(
      offset: 14,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ownText(
          n.title,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: Look.display(phone ? 34 : 50),
        ),
        const SizedBox(height: 10),
        Text.rich(
          TextSpan(children: [
            if (author.isNotEmpty) TextSpan(text: author, style: TextStyle(color: VyseColors.text, fontWeight: FontWeight.w600)),
            for (final (i, x) in meta.indexed) TextSpan(text: i == 0 && author.isEmpty ? x : '  ·  $x'),
          ]),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: VyseColors.textSoft, fontSize: 14),
        ),
        if (synopsis.isNotEmpty) ...[
          const SizedBox(height: 16),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Pressable(
              onTap: () => setState(() => _synopsisOpen = !_synopsisOpen),
              builder: (context, _, _) => AnimatedSize(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                alignment: AlignmentDirectional.topStart,
                child: ownText(
                  synopsis,
                  maxLines: _synopsisOpen ? null : 4,
                  overflow: _synopsisOpen ? null : TextOverflow.ellipsis,
                  style: TextStyle(color: VyseColors.textSoft, fontSize: 14, height: 1.6),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          _TextLink(
            icon: Icons.translate_rounded,
            label: _translating ? tr('Translating…') : (_translatedSummary != null ? tr('Show the original') : tr('Translate the synopsis')),
            busy: _translating,
            onTap: _toggleTranslate,
          ),
        ],
        if (genres.isNotEmpty) ...[
          const SizedBox(height: 14),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final g in genres.take(12))
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: Look.box(borderRadius: BorderRadius.circular(18), color: VyseColors.ink.withValues(alpha: .06)),
                child: Text(tr(g), style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: VyseColors.textSoft)),
              ),
          ]),
        ],
        const SizedBox(height: 24),
        _actions(),
        _mirrors(),
      ]),
    );
  }

  Widget _actions() {
    final resume = _progress != null && _chapters.isNotEmpty;
    final at = _resumeAt;
    final p = _progress;
    return Wrap(spacing: 10, runSpacing: 10, children: [
      // with a D-pad the page starts here, as a title's page starts on Play
      DpadStart(
        child: PillButton(
        primary: true,
        icon: Icons.auto_stories_rounded,
        label: _chapters.isEmpty
            ? (_loading ? tr('Loading…') : tr('No chapters'))
            : resume
            ? tr('Continue chapter {n}', {'n': at + 1})
            : tr('Start reading'),
        // (nothing to open yet: a press does nothing)
        onTap: _chapters.isEmpty ? () {} : () => _openReader(at, fraction: resume ? p!.scrollFraction : 0, offset: resume ? p!.scrollOffset : null),
        ),
      ),
      ValueListenableBuilder<List<Novel>>(
        valueListenable: NovelFavorites.items,
        builder: (context, _, _) {
          final on = NovelFavorites.contains(_canonical);
          return PillButton(
            icon: on ? Icons.check_rounded : Icons.add_rounded,
            label: on ? tr('In Favorites') : tr('Favorite'),
            onTap: () => NovelFavorites.toggle(_canonical),
          );
        },
      ),
      PillButton(icon: Icons.merge_type_rounded, label: tr('Find mirrors'), onTap: _openMirrors),
      if (NavLayout.downloadsHere && _chapters.isNotEmpty && _source != null)
        PillButton(
          icon: Icons.download_rounded,
          label: tr('Download'),
          onTap: () => Navigator.of(context).push(
            ShellRoute(
              child: NovelDownloadPage(
                novel: _active,
                source: _source!,
                chapters: _chapters,
                startIndex: _progress == null ? 0 : _resumeAt,
              ),
            ),
          ),
        ),
    ]);
  }

  /// The sources this novel is linked to: one picked reads from it.
  Widget _mirrors() => ValueListenableBuilder<int>(
    valueListenable: MergedNovelLinks.revision,
    builder: (context, _, _) {
      final mirrors = MergedNovelLinks.linksFor(_canonical.id);
      if (mirrors.isEmpty) return const SizedBox.shrink();
      final all = [_canonical, ...mirrors];
      return Padding(
        padding: const EdgeInsets.only(top: 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('Read from'), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: VyseColors.textSoft)),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final s in all)
              FilterChipPill(
                label: s.sourceName.isEmpty ? tr('Source') : s.sourceName,
                icon: s.id == _active.id ? Icons.check_rounded : null,
                selected: s.id == _active.id,
                onTap: () => _switchSource(s),
              ),
          ]),
        ]),
      );
    },
  );

  List<Widget> _chapterSlivers(double inset, double right) {
    if (_loading) {
      return [
        SliverPadding(
          padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 0),
          sliver: SliverGrid.builder(
            gridDelegate: _grid,
            itemCount: 18,
            itemBuilder: (_, _) => const Shimmer(child: SkeletonBox(width: double.infinity, height: 60, radius: 10)),
          ),
        ),
      ];
    }
    if (_error != null) {
      return [
        SliverToBoxAdapter(
          child: Column(children: [
            EmptyState(icon: Icons.wifi_off_rounded, title: tr("Couldn't load the chapters"), body: tr('{error}\nTry again, or read it from another source.', {'error': _error})),
            Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
              PillButton(label: tr('Try again'), icon: Icons.refresh_rounded, onTap: () => _load(allowAutoFallback: false)),
              PillButton(label: tr('Find mirrors'), icon: Icons.merge_type_rounded, onTap: _openMirrors),
            ]),
          ]),
        ),
      ];
    }
    if (_chapters.isEmpty) {
      return [SliverToBoxAdapter(child: EmptyState(icon: Icons.menu_book_outlined, title: tr('No chapters yet'), body: tr('Check back later, or read it from another source.')))];
    }
    final current = _progress == null ? null : _resumeAt;
    final order = [for (var i = 0; i < _chapters.length; i++) _newestFirst ? _chapters.length - 1 - i : i];
    final filtered = _chapterQuery.isEmpty ? order : [for (final i in order) if (novelChapterMatches(_chapters[i], i, _chapterQuery)) i];
    final more = _totalPages != null && _loadedPage < _totalPages!;
    final paged = _chapterQuery.isEmpty && (filtered.length > novelChapterPageSize || more);
    final pageCount = math.max(1, (filtered.length + novelChapterPageSize - 1) ~/ novelChapterPageSize);
    final safePage = _uiPage != null ? _uiPage!.clamp(0, pageCount - 1) : 0;
    final shown = paged && _uiPage != null
        ? filtered.sublist(safePage * novelChapterPageSize, math.min(filtered.length, (safePage + 1) * novelChapterPageSize))
        : filtered;
    Widget pageBar() => ChapterPageBar(
          page: safePage,
          pageCount: pageCount,
          showAll: _uiPage == null,
          hasMoreRemote: more,
          loadingRemote: _loadingMore,
          onLoadNextRemote: () {
            unawaited(_loadNextChaptersPage().then((ok) {
              if (!mounted || !ok) return;
              final nextPages = math.max(1, (_chapters.length + novelChapterPageSize - 1) ~/ novelChapterPageSize);
              if (safePage + 1 < nextPages) setState(() => _uiPage = safePage + 1);
            }));
          },
          onPickPage: (p) => setState(() => _uiPage = p),
          onToggleAll: () => setState(() => _uiPage = _uiPage == null ? 0 : null),
        );

    return [
      SliverToBoxAdapter(
        child: ShelfHeader(
          title: more
              ? '${tr('{n}+ chapters', {'n': _chapters.length})} · ${tr('Page {a}/{b}', {'a': _loadedPage, 'b': _totalPages})}'
              : trn(_chapters.length, '{n} chapters', '{n} chapters'),
        ),
      ),
      SliverPadding(
        padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 14),
        sliver: SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
                DpadRail(
                  child: Wrap(spacing: 6, runSpacing: 6, children: [
                    FilterChipPill(
                      label: tr('Oldest first'),
                      selected: !_newestFirst,
                      onTap: () => setState(() {
                        _newestFirst = false;
                        if (_uiPage != null) _uiPage = 0;
                      }),
                    ),
                    FilterChipPill(
                      label: tr('Newest first'),
                      selected: _newestFirst,
                      onTap: () => setState(() {
                        _newestFirst = true;
                        if (_uiPage != null) _uiPage = 0;
                      }),
                    ),
                    if (more)
                      FilterChipPill(
                        label: _loadingAllPages ? 'Stop ($_loadedPage/$_totalPages)…' : 'Load all ($_loadedPage/$_totalPages)',
                        icon: _loadingAllPages ? Icons.stop_rounded : Icons.download_for_offline_outlined,
                        selected: _loadingAllPages,
                        onTap: _loadAllChaptersPages,
                      ),
                  ]),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 360),
                  child: VyseSearchField(controller: _filter, hint: tr('Find a chapter'), height: 40),
                ),
              ]),
              if (paged) ...[
                const SizedBox(height: 10),
                pageBar(),
              ],
            ],
          ),
        ),
      ),
      if (shown.isEmpty)
        SliverToBoxAdapter(child: EmptyState(icon: Icons.search_off_rounded, title: tr('No chapter called "{chapterQuery}"', {'chapterQuery': _chapterQuery}), body: tr('Try a number or another word.')))
      else
        SliverPadding(
          padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 0),
          sliver: SliverGrid.builder(
            gridDelegate: _grid,
            itemCount: shown.length,
            itemBuilder: (context, i) {
              final index = shown[i];
              final here = index == current;
              final p = _progress;
              return _ChapterTile(
                chapter: _chapters[index],
                current: here,
                read: current != null && index < current,
                saved: NovelDownloads.isDownloaded(_active, _chapters[index]),
                onTap: () => _openReader(index, fraction: here ? p!.scrollFraction : 0, offset: here ? p!.scrollOffset : null),
              );
            },
          ),
        ),
      if (paged && shown.length > 20)
        SliverPadding(
          padding: EdgeInsets.fromLTRB(inset, 14, right, 0),
          sliver: SliverToBoxAdapter(child: pageBar()),
        ),
      if (_loadingMore)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: VyseColors.accent))),
          ),
        ),
    ];
  }

  static const _grid = SliverGridDelegateWithMaxCrossAxisExtent(
    maxCrossAxisExtent: 320,
    mainAxisExtent: 60,
    mainAxisSpacing: 10,
    crossAxisSpacing: 10,
  );
}


/// A small link under the synopsis (Translate). A focus stop like any button.
class _TextLink extends StatelessWidget {
  const _TextLink({required this.icon, required this.label, required this.onTap, this.busy = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      padding: const EdgeInsetsDirectional.fromSTEB(8, 6, 12, 6),
      decoration: Look.box(borderRadius: BorderRadius.circular(12), color: VyseColors.ink.withValues(alpha: hovered ? .1 : 0)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (busy)
          SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2, color: VyseColors.accent))
        else
          Icon(icon, size: 15, color: hovered ? VyseColors.text : VyseColors.textDim),
        const SizedBox(width: 7),
        ownText(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: hovered ? VyseColors.text : VyseColors.textDim)),
      ]),
    ),
  );
}

/// One chapter: a flat tile with the white hover outline. Chapters before the one you are on
/// dim; the one you are on carries an amber edge.
class _ChapterTile extends StatelessWidget {
  const _ChapterTile({required this.chapter, required this.current, required this.read, required this.saved, required this.onTap});
  final NovelChapter chapter;
  final bool current;
  final bool read;
  final bool saved;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => OutlineCard(
    label: chapter.name,
    radius: 10,
    onTap: onTap,
    builder: (hovered) => AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      color: hovered || current ? VyseColors.surfaceHi : VyseColors.bg,
      child: Row(children: [
        AnimatedContainer(duration: const Duration(milliseconds: 200), width: 3, color: current ? VyseColors.accent : Colors.transparent),
        const SizedBox(width: 13),
        Expanded(
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            ownText(
              chapter.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: read && !hovered ? VyseColors.textFaint : VyseColors.text),
            ),
            if (current || chapter.releaseTime.isNotEmpty) ...[
              const SizedBox(height: 2),
              ownText(
                current ? trAs('Reading (this chapter)', 'Reading') : chapter.releaseTime,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: current ? VyseColors.accent : VyseColors.textFaint),
              ),
            ],
          ]),
        ),
        if (saved) Padding(padding: EdgeInsetsDirectional.only(end: read ? 4 : 12), child: Icon(Icons.download_done_rounded, size: 16, color: VyseColors.accent)),
        if (read) Padding(padding: const EdgeInsetsDirectional.only(end: 12), child: Icon(Icons.check_rounded, size: 16, color: VyseColors.textFaint)),
      ]),
    ),
  );
}

/// Finds the same novel on your other sources, to link them to it: a linked one is offered
/// under "Read from", and tried when this one's source fails.
class _MirrorSheet extends StatefulWidget {
  const _MirrorSheet({required this.canonical});
  final Novel canonical;

  @override
  State<_MirrorSheet> createState() => _MirrorSheetState();
}

class _MirrorSheetState extends State<_MirrorSheet> {
  late final _query = TextEditingController(text: widget.canonical.title);
  late Future<List<Novel>> _search = MergedNovelLinks.searchCandidates(widget.canonical, query: _query.text);

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _run([String? _]) => setState(() => _search = MergedNovelLinks.searchCandidates(widget.canonical, query: _query.text));

  Future<void> _toggle(Novel n) async {
    final id = widget.canonical.id;
    if (MergedNovelLinks.linksFor(id).any((e) => e.id == n.id)) {
      await MergedNovelLinks.removeLink(id, n.id);
    } else {
      await MergedNovelLinks.addLink(id, n);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pad = Layout.isPhone(context) ? 18.0 : 26.0;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .82),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: EdgeInsets.fromLTRB(pad, 18, pad, 4),
            child: Text(tr('Find mirrors'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(pad, 0, pad, 12),
            child: Text(
              tr('The same novel on your other sources. A linked one is offered under "Read from", and tried when this one fails.'),
              style: TextStyle(fontSize: 12.5, color: VyseColors.textDim),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(pad, 0, pad, 12),
            child: VyseSearchField(controller: _query, hint: tr('Another title to look for'), onSubmit: _run, height: 44),
          ),
          Divider(height: 1, color: VyseColors.stroke),
          Flexible(
            child: ValueListenableBuilder<int>(
              valueListenable: MergedNovelLinks.revision,
              builder: (context, _, _) {
                final linked = {for (final l in MergedNovelLinks.linksFor(widget.canonical.id)) l.id};
                return FutureBuilder<List<Novel>>(
                  future: _search,
                  builder: (context, snap) {
                    if (snap.connectionState != ConnectionState.done) {
                      return Padding(
                        padding: const EdgeInsets.all(36),
                        child: Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: VyseColors.accent))),
                      );
                    }
                    final items = [for (final n in snap.data ?? const <Novel>[]) if (n.id != widget.canonical.id) n];
                    if (items.isEmpty) {
                      return EmptyState(icon: Icons.search_off_rounded, title: tr('No match on your other sources'), body: tr('Try the title as another site writes it.'));
                    }
                    return ListView.separated(
                      shrinkWrap: true,
                      padding: EdgeInsets.fromLTRB(pad, 12, pad, 18),
                      itemCount: items.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (context, i) => _MirrorRow(
                        novel: items[i],
                        linked: linked.contains(items[i].id),
                        exact: titlesMatch(items[i].title, widget.canonical.title),
                        onTap: () => _toggle(items[i]),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ]),
      ),
    );
  }
}

class _MirrorRow extends StatelessWidget {
  const _MirrorRow({required this.novel, required this.linked, required this.exact, required this.onTap});
  final Novel novel;
  final bool linked, exact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    focusRadius: 12,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      padding: const EdgeInsets.all(8),
      decoration: Look.box(
        color: hovered ? VyseColors.surfaceHi : VyseColors.ink.withValues(alpha: .03),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: SizedBox(width: 38, height: 54, child: NetImage(url: novel.cover, fallback: Icons.auto_stories_rounded, decodeWidth: 114)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ownText(novel.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            ownText(
              exact ? tr('{sourceName} · same title', {'sourceName': novel.sourceName}) : novel.sourceName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: VyseColors.textDim),
            ),
          ]),
        ),
        const SizedBox(width: 10),
        Icon(linked ? Icons.link_rounded : Icons.add_link_rounded, size: 18, color: linked ? VyseColors.accent : VyseColors.textDim),
        const SizedBox(width: 6),
        ownText(
          linked ? tr('Linked') : tr('Link'),
          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: linked ? VyseColors.accent : VyseColors.textDim),
        ),
        const SizedBox(width: 6),
      ]),
    ),
  );
}
