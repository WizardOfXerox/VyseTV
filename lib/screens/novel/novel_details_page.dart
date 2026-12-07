import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';

import '../../core/layout.dart';
import '../../core/nav.dart' show ShellRoute;
import '../../core/theme.dart';
import '../../data/merge/cross_source_merge.dart';
import '../../data/novel/novel_library.dart';
import '../../data/novel/novel_plugins.dart';
import '../../data/translation/translation_service.dart';
import '../../models/novel/novel.dart';
import '../../widgets/common.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import 'novel_reader_page.dart';

/// Light Novel details page: backdrop, metadata, Favorite toggle, Start/Continue reading,
/// cross-source mirror switching/fallback, chapter sorting/filtering, and paginated chapter lists.
class NovelDetailsPage extends StatefulWidget {
  const NovelDetailsPage({
    super.key,
    required this.novel,
    this.heroTag,
    this.initialMirrors = const [],
  });

  final Novel novel;
  final String? heroTag;
  final List<Novel> initialMirrors;

  @override
  State<NovelDetailsPage> createState() => _NovelDetailsPageState();
}

class _NovelDetailsPageState extends State<NovelDetailsPage> {
  final _scroll = ScrollController();
  final _filterCtrl = TextEditingController();
  late Novel _canonical = widget.novel;
  late Novel _activeNovel = widget.novel;
  NovelSource? _source;
  List<NovelChapter> _chapters = const [];
  NovelProgress? _progress;
  int _loadedPage = 1;
  int? _totalPages;
  bool _loading = true;
  bool _loadingMoreChapters = false;
  bool _newestFirst = false;
  String _chapterQuery = '';
  String? _error;
  String? _translatedSummary;
  bool _translatingSummary = false;

  Future<void> _toggleTranslateSummary() async {
    if (_translatedSummary != null) {
      setState(() => _translatedSummary = null);
      return;
    }
    if (_translatingSummary || _activeNovel.summary.isEmpty) return;
    setState(() => _translatingSummary = true);
    try {
      final res = await AiTranslationService.instance.translateQuick(_activeNovel.summary);
      if (mounted) setState(() => _translatedSummary = res);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Translation failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _translatingSummary = false);
    }
  }

  @override
  void initState() {
    super.initState();
    NovelHistory.revision.addListener(_onHistoryChanged);
    _filterCtrl.addListener(() {
      if (mounted) setState(() => _chapterQuery = _filterCtrl.text.trim().toLowerCase());
    });
    if (widget.initialMirrors.isNotEmpty) {
      unawaited(MergedNovelLinks.mergeAutoMirrors(_canonical.id, widget.initialMirrors));
    }
    _load();
  }

  void _onHistoryChanged() {
    unawaited(NovelHistory.forNovel(_canonical).then((prog) {
      if (mounted) setState(() => _progress = prog);
    }));
  }

  @override
  void dispose() {
    NovelHistory.revision.removeListener(_onHistoryChanged);
    _scroll.dispose();
    _filterCtrl.dispose();
    super.dispose();
  }

  Future<void> _load({bool allowAutoFallback = true}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final src = await NovelPlugins.sourceFor(_activeNovel);
      if (src == null) throw StateError('Source plugin "${_activeNovel.sourceName}" is not installed.');
      _source = src;
      final results = await Future.wait([
        NovelPlugins.details(src, _activeNovel),
        NovelHistory.forNovel(_canonical),
      ]);
      final details = results[0] as NovelDetails;
      final prog = results[1] as NovelProgress?;
      if (!mounted) return;
      if (_activeNovel.id == _canonical.id) {
        _canonical = details.novel;
        unawaited(NovelFavorites.updateMetadata(details.novel));
      }
      setState(() {
        _activeNovel = details.novel;
        _chapters = details.chapters;
        _totalPages = details.totalPages;
        _progress = prog;
        _loadedPage = 1;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      if (allowAutoFallback && _activeNovel.id == _canonical.id) {
        final mirrors = MergedNovelLinks.linksFor(_canonical.id);
        for (final m in mirrors) {
          try {
            final mSrc = await NovelPlugins.sourceFor(m);
            if (mSrc == null) continue;
            final details = await NovelPlugins.details(mSrc, m);
            final prog = await NovelHistory.forNovel(_canonical);
            if (!mounted) return;
            _source = mSrc;
            setState(() {
              _activeNovel = details.novel;
              _chapters = details.chapters;
              _totalPages = details.totalPages;
              _progress = prog;
              _loadedPage = 1;
              _loading = false;
              _error = null;
            });
            return;
          } catch (_) {}
        }
      }
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  void _switchSource(Novel target) {
    if (target.id == _activeNovel.id && !_loading && _error == null) return;
    setState(() => _activeNovel = target);
    _load(allowAutoFallback: false);
  }

  Future<void> _loadNextChaptersPage() async {
    final src = _source;
    if (src == null || _loadingMoreChapters) return;
    if (_totalPages != null && _loadedPage >= _totalPages!) return;
    setState(() => _loadingMoreChapters = true);
    try {
      final nextPage = _loadedPage + 1;
      final more = await NovelPlugins.chaptersPage(src, _activeNovel, nextPage);
      if (!mounted) return;
      final seen = {for (final c in _chapters) c.path};
      setState(() {
        _chapters = [..._chapters, ...more.where((c) => seen.add(c.path))];
        _loadedPage = nextPage;
        _loadingMoreChapters = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMoreChapters = false);
    }
  }

  Future<void> _openReader(int chapterIndex, {double fraction = 0.0, double? offset}) async {
    final src = _source;
    if (src == null || _chapters.isEmpty) return;
    await Navigator.of(context, rootNavigator: true).push(
      ShellRoute(
        child: NovelReaderPage(
          novel: _canonical,
          source: src,
          chapters: _chapters,
          initialChapterIndex: chapterIndex,
          initialScrollFraction: fraction,
          initialScrollOffset: offset,
        ),
      ),
    );
    final prog = await NovelHistory.forNovel(_canonical);
    if (mounted) setState(() => _progress = prog);
  }

  Future<void> _openMirrorPicker() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: VyseColors.surface,
      isScrollControlled: true,
      builder: (_) => _NovelMirrorSearchSheet(
        canonical: _canonical,
        onToggleMirror: (candidate) async {
          final existing = MergedNovelLinks.linksFor(_canonical.id);
          if (existing.any((e) => e.id == candidate.id)) {
            await MergedNovelLinks.removeLink(_canonical.id, candidate.id);
          } else {
            await MergedNovelLinks.addLink(_canonical.id, candidate);
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final top = Layout.topChrome(context) + 18;
    final phone = Layout.isPhone(context);
    final hasProgress = _progress != null && _chapters.isNotEmpty;
    final startIdx = hasProgress
        ? bestMatchingNovelChapterIndex(
            _chapters,
            previousName: _progress!.chapterName,
            fallbackIndex: _progress!.chapterIndex,
          )
        : 0;
    final displayCover = _activeNovel.cover.isNotEmpty ? _activeNovel.cover : _canonical.cover;

    final indexed = [
      for (var i = 0; i < _chapters.length; i++) (index: i, ch: _chapters[i]),
    ];
    final ordered = _newestFirst ? indexed.reversed.toList() : indexed;
    final filtered = _chapterQuery.isEmpty
        ? ordered
        : ordered.where((e) => e.ch.name.toLowerCase().contains(_chapterQuery)).toList();

    return Scaffold(
      backgroundColor: VyseColors.bg,
      body: Stack(children: [
        if (displayCover.isNotEmpty)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 360,
            child: Opacity(
              opacity: 0.22,
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                child: NetImage(url: displayCover, fallback: Icons.auto_stories_rounded),
              ),
            ),
          ),
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [VyseColors.bg.withValues(alpha: .35), VyseColors.bg],
                stops: const [0.0, 0.42],
              ),
            ),
          ),
        ),
        PageScrollbar(
          controller: _scroll,
          child: CustomScrollView(
            controller: _scroll,
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(inset, top, right, 16),
                sliver: SliverToBoxAdapter(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    BackLink(onTap: () => Navigator.of(context).pop()),
                    const SizedBox(height: 16),
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: SizedBox(
                          width: phone ? 108 : 148,
                          height: phone ? 162 : 222,
                          child: widget.heroTag != null
                              ? Hero(tag: widget.heroTag!, child: NetImage(url: displayCover, fallback: Icons.auto_stories_rounded))
                              : NetImage(url: displayCover, fallback: Icons.auto_stories_rounded),
                        ),
                      ),
                      const SizedBox(width: 18),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(
                            _activeNovel.title,
                            style: TextStyle(fontSize: phone ? 20 : 26, fontWeight: FontWeight.w800, height: 1.15),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            [
                              _activeNovel.sourceName,
                              if (_activeNovel.author.isNotEmpty) _activeNovel.author,
                              if (_activeNovel.status.isNotEmpty) _activeNovel.status,
                            ].join(' · '),
                            style: TextStyle(color: VyseColors.textDim, fontSize: 13),
                          ),
                          const SizedBox(height: 16),
                          Wrap(spacing: 10, runSpacing: 10, children: [
                            PillButton(
                              label: _chapters.isEmpty
                                  ? (_loading ? 'Loading…' : 'No Chapters')
                                  : hasProgress
                                  ? 'Continue Ch. ${startIdx + 1}'
                                  : 'Read Chapter 1',
                              icon: Icons.menu_book_rounded,
                              primary: true,
                              onTap: _chapters.isEmpty
                                  ? null
                                  : () => _openReader(
                                        startIdx,
                                        fraction: hasProgress ? _progress!.scrollFraction : 0.0,
                                        offset: hasProgress ? _progress!.scrollOffset : null,
                                      ),
                            ),
                            ValueListenableBuilder<List<Novel>>(
                              valueListenable: NovelFavorites.items,
                              builder: (_, _, _) {
                                final fav = NovelFavorites.contains(_canonical);
                                return PillButton(
                                  label: fav ? 'In Library' : 'Favorite',
                                  icon: fav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                  onTap: () => NovelFavorites.toggle(_canonical),
                                );
                              },
                            ),
                            PillButton(
                              label: 'Find Mirrors',
                              icon: Icons.merge_type_rounded,
                              onTap: _openMirrorPicker,
                            ),
                          ]),
                        ]),
                      ),
                    ]),
                    ValueListenableBuilder<int>(
                      valueListenable: MergedNovelLinks.revision,
                      builder: (_, _, _) {
                        final mirrors = MergedNovelLinks.linksFor(_canonical.id);
                        if (mirrors.isEmpty) return const SizedBox.shrink();
                        final allSources = [_canonical, ...mirrors];
                        return Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('Merged Sources (${allSources.length})', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: VyseColors.textDim)),
                            const SizedBox(height: 8),
                            Wrap(spacing: 8, runSpacing: 8, children: [
                              for (final s in allSources)
                                InputChip(
                                  label: Text(s.sourceName),
                                  selected: s.id == _activeNovel.id,
                                  selectedColor: VyseColors.accent.withValues(alpha: .24),
                                  onPressed: () => _switchSource(s),
                                  onDeleted: s.id == _canonical.id ? null : () => MergedNovelLinks.removeLink(_canonical.id, s.id),
                                ),
                            ]),
                          ]),
                        );
                      },
                    ),
                    if (_activeNovel.genres.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final g in _activeNovel.genres.take(12))
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(20),
                                color: VyseColors.surface.withValues(alpha: .72),
                                border: Border.all(color: VyseColors.stroke),
                              ),
                              child: Text(g, style: TextStyle(fontSize: 11.5, color: VyseColors.textDim)),
                            ),
                        ],
                      ),
                    ],
                    if (_activeNovel.summary.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      Text(
                        _translatedSummary ?? _activeNovel.summary,
                        style: TextStyle(color: VyseColors.textDim, fontSize: 13.5, height: 1.55),
                      ),
                      const SizedBox(height: 6),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2)),
                          onPressed: _translatingSummary ? null : _toggleTranslateSummary,
                          icon: _translatingSummary
                              ? const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.translate_rounded, size: 15),
                          label: Text(
                            _translatingSummary
                                ? 'Translating…'
                                : (_translatedSummary != null ? 'Show original summary' : 'Translate summary'),
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 22),
                    Row(children: [
                      Expanded(
                        child: Text(
                          'Chapters (${_chapters.length})',
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                        ),
                      ),
                      if (_totalPages != null && _loadedPage < _totalPages!)
                        TextButton.icon(
                          onPressed: _loadingMoreChapters ? null : _loadNextChaptersPage,
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: Text(_loadingMoreChapters ? 'Loading…' : 'Load page ${_loadedPage + 1}/$_totalPages'),
                        ),
                      IconButton(
                        tooltip: _newestFirst ? 'Sort oldest first' : 'Sort newest first',
                        onPressed: () => setState(() => _newestFirst = !_newestFirst),
                        icon: const Icon(Icons.swap_vert_rounded),
                      ),
                    ]),
                    if (_chapters.length > 8) ...[
                      const SizedBox(height: 8),
                      VyseSearchField(controller: _filterCtrl, hint: 'Filter chapters…'),
                    ],
                  ]),
                ),
              ),
              if (_loading)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                  ),
                )
              else if (_error != null)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFFF7A7A))),
                        const SizedBox(height: 12),
                        Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
                          PillButton(label: 'Retry', icon: Icons.refresh_rounded, onTap: () => _load(allowAutoFallback: false)),
                          PillButton(label: 'Find Mirrors', icon: Icons.merge_type_rounded, onTap: _openMirrorPicker),
                        ]),
                      ]),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(inset, 0, right, 56),
                  sliver: SliverList.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (context, i) {
                      final entry = filtered[i];
                      final current = hasProgress && entry.index == startIdx;
                      return Pressable(
                        onTap: () => _openReader(
                          entry.index,
                          fraction: current ? _progress!.scrollFraction : 0.0,
                          offset: current ? _progress!.scrollOffset : null,
                        ),
                        builder: (context, hovered, _) => AnimatedContainer(
                          duration: const Duration(milliseconds: 120),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            color: current
                                ? VyseColors.accent.withValues(alpha: .16)
                                : VyseColors.surface.withValues(alpha: hovered ? .88 : .56),
                            border: Border.all(
                              color: current || hovered ? VyseColors.accent.withValues(alpha: .45) : VyseColors.stroke,
                            ),
                          ),
                          child: Row(children: [
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(
                                  entry.ch.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontWeight: current ? FontWeight.w700 : FontWeight.w600,
                                    fontSize: 13.5,
                                    color: current ? VyseColors.accent : Colors.white,
                                  ),
                                ),
                                if (entry.ch.releaseTime.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Text(
                                      entry.ch.releaseTime,
                                      style: TextStyle(fontSize: 11.5, color: VyseColors.textFaint),
                                    ),
                                  ),
                              ]),
                            ),
                            Icon(Icons.chevron_right_rounded, size: 18, color: VyseColors.textFaint),
                          ]),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ]),
    );
  }
}

class _NovelMirrorSearchSheet extends StatefulWidget {
  const _NovelMirrorSearchSheet({
    required this.canonical,
    required this.onToggleMirror,
  });

  final Novel canonical;
  final Future<void> Function(Novel candidate) onToggleMirror;

  @override
  State<_NovelMirrorSearchSheet> createState() => _NovelMirrorSearchSheetState();
}

class _NovelMirrorSearchSheetState extends State<_NovelMirrorSearchSheet> {
  late final TextEditingController _queryCtrl = TextEditingController(text: widget.canonical.title);
  Future<List<Novel>>? _searchFuture;

  @override
  void initState() {
    super.initState();
    _runSearch();
  }

  @override
  void dispose() {
    _queryCtrl.dispose();
    super.dispose();
  }

  void _runSearch() {
    setState(() {
      _searchFuture = MergedNovelLinks.searchCandidates(widget.canonical, query: _queryCtrl.text);
    });
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      minChildSize: 0.4,
      maxChildSize: 0.92,
      builder: (ctx, sc) => Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Row(children: [
            const Expanded(child: Text('Find & Link Mirror Sources', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
            IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close_rounded)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: Row(children: [
            Expanded(
              child: TextField(
                controller: _queryCtrl,
                decoration: const InputDecoration(hintText: 'Search alternate title across LN sources…', isDense: true),
                onSubmitted: (_) => _runSearch(),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(onPressed: _runSearch, child: const Text('Search')),
          ]),
        ),
        const Divider(height: 1),
        Expanded(
          child: ValueListenableBuilder<int>(
            valueListenable: MergedNovelLinks.revision,
            builder: (_, _, _) {
              final linkedIds = {for (final l in MergedNovelLinks.linksFor(widget.canonical.id)) l.id};
              return FutureBuilder<List<Novel>>(
                future: _searchFuture,
                builder: (_, snap) {
                  if (snap.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator(strokeWidth: 2));
                  }
                  final items = snap.data ?? const [];
                  if (items.isEmpty) {
                    return Center(child: Text('No mirror matches found across enabled sources.', style: TextStyle(color: VyseColors.textDim)));
                  }
                  return ListView.builder(
                    controller: sc,
                    itemCount: items.length,
                    itemBuilder: (_, i) {
                      final n = items[i];
                      final linked = linkedIds.contains(n.id);
                      final exact = titlesMatch(n.title, widget.canonical.title);
                      return ListTile(
                        leading: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: SizedBox(width: 40, height: 56, child: NetImage(url: n.cover, fallback: Icons.auto_stories_rounded)),
                        ),
                        title: Text(n.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text('${n.sourceName}${exact ? ' · Exact match' : ''}'),
                        trailing: FilledButton.tonalIcon(
                          icon: Icon(linked ? Icons.link_off_rounded : Icons.add_link_rounded, size: 18),
                          label: Text(linked ? 'Unlink' : 'Link'),
                          onPressed: () => widget.onToggleMirror(n),
                        ),
                      );
                    },
                  );
                },
              );
            },
          ),
        ),
      ]),
    );
  }
}
