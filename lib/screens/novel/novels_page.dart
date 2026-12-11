import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../data/merge/cross_source_merge.dart';
import '../../data/novel/novel_library.dart';
import '../../data/novel/novel_plugins.dart';
import '../../data/sources/addons.dart';
import '../../models/novel/novel.dart';
import '../../widgets/common.dart';
import '../../widgets/media_rows.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import 'novel_details_page.dart';
import 'novel_sources_page.dart';

Future<void> openNovel(
  BuildContext context,
  Novel n, {
  String? heroTag,
  List<Novel> alternates = const [],
}) => Navigator.of(context).push(
  ShellRoute(child: NovelDetailsPage(novel: n, heroTag: heroTag, initialMirrors: alternates)),
);

/// Light Novels tab & single-source browser (mirrors MangaPage conventions & D-pad support).
class NovelsPage extends StatefulWidget {
  const NovelsPage({super.key, this.source, this.initialQuery});

  /// Non-null when browsing a single LN JS plugin with Popular / Latest / Search endless grid.
  final NovelSource? source;
  final String? initialQuery;

  @override
  State<NovelsPage> createState() => _NovelsPageState();
}

class _NovelsPageState extends State<NovelsPage> {
  final _scroll = ScrollController();
  final _text = TextEditingController();
  Timer? _debounce;

  late String _query = widget.initialQuery?.trim() ?? '';
  bool _latest = false;
  final _items = <Novel>[];
  final _ids = <String>{};
  int _page = 1;
  int _gen = 0;
  bool _loading = false;
  bool _done = false;
  Object? _error;

  // Cross-source search futures and merged groups in hub mode.
  final Map<NovelSource, Future<List<Novel>>> _hubSearch = {};
  final List<Novel> _hubSearchPool = [];
  int _hubSearchGen = 0;
  List<NovelSource> _sources = const [];
  bool _sourcesLoading = true;
  final Map<String, List<Novel>> _loadedRows = {};
  List<NovelSource> _shelfSources = const [];
  int _probeGen = 0;
  bool _probing = false;
  List<NovelFilterField> _filterFields = const [];
  Map<String, Object?> _filterValues = const {};

  bool get _hub => widget.source == null;

  @override
  void initState() {
    super.initState();
    if (_query.isNotEmpty) _text.text = _query;
    _text.addListener(_onTyped);
    _scroll.addListener(() {
      if (!_hub && _scroll.position.extentAfter < 900) _loadMore();
    });
    Addons.list.addListener(_refreshSources);
    NovelSourcesPrefs.pinned.addListener(_onPrefsChanged);
    _refreshSources();
    if (!_hub) {
      _loadFilters();
      _loadMore();
    }
  }

  Future<void> _loadFilters() async {
    final s = widget.source;
    if (s == null) return;
    final fields = await NovelPlugins.filters(s);
    if (!mounted || fields.isEmpty) return;
    setState(() {
      _filterFields = fields;
      _filterValues = _defaultFilterValues(fields);
    });
  }

  static Map<String, Object?> _defaultFilterValues(List<NovelFilterField> fields) => {
    for (final f in fields)
      f.key: {
        'type': f.type,
        'value': f.defaultValue is List ? List<String>.from(f.defaultValue as List) : f.defaultValue,
      },
  };

  int _activeFilterCount() {
    var count = 0;
    for (final f in _filterFields) {
      final cur = (_filterValues[f.key] as Map?)?['value'];
      final def = f.defaultValue;
      if (cur is List && def is List) {
        if (cur.length != def.length || !cur.toSet().containsAll(def)) count++;
      } else if (cur != def) {
        count++;
      }
    }
    return count;
  }

  Map<String, Object?> _payloadFilters() {
    if (_filterFields.isEmpty) return const {};
    return {
      for (final f in _filterFields)
        f.key: ?_filterValues[f.key],
    };
  }

  Future<void> _openFiltersSheet() async {
    if (_filterFields.isEmpty) return;
    final draft = <String, Object?>{
      for (final e in _filterValues.entries)
        e.key: e.value is Map
            ? {
                ...(e.value as Map),
                if ((e.value as Map)['value'] is List) 'value': List<String>.from((e.value as Map)['value'] as List),
              }
            : e.value,
    };
    final applied = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: VyseColors.surfaceHi,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          void reset() {
            setSheetState(() {
              draft
                ..clear()
                ..addAll(_defaultFilterValues(_filterFields));
            });
          }

          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.72,
            minChildSize: 0.4,
            maxChildSize: 0.92,
            builder: (ctx, scrollCtrl) => Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 16, 10),
                child: Row(children: [
                  Expanded(
                    child: Text(
                      '${widget.source?.name ?? 'Source'} Filters',
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                    ),
                  ),
                  TextButton(onPressed: reset, child: const Text('Reset')),
                  const SizedBox(width: 4),
                  PillButton(
                    label: 'Apply',
                    icon: Icons.check_rounded,
                    onTap: () => Navigator.of(ctx).pop(true),
                  ),
                ]),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView(
                  controller: scrollCtrl,
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
                  children: [
                    for (final f in _filterFields) ...[
                      Text(f.label, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 8),
                      if (f.type == 'Switch')
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          title: Text(f.label, style: TextStyle(fontSize: 13, color: VyseColors.textSoft)),
                          value: ((draft[f.key] as Map?)?['value']) == true,
                          onChanged: (v) => setSheetState(() {
                            draft[f.key] = {'type': f.type, 'value': v};
                          }),
                        )
                      else if (f.type == 'Checkbox' || f.type == 'XCheckbox')
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final o in f.options)
                              FilterChipPill(
                                label: o.label,
                                selected: (((draft[f.key] as Map?)?['value'] as List?) ?? const []).contains(o.value),
                                onTap: () => setSheetState(() {
                                  final cur = List<String>.from((((draft[f.key] as Map?)?['value'] as List?) ?? const []).cast<String>());
                                  if (!cur.remove(o.value)) cur.add(o.value);
                                  draft[f.key] = {'type': f.type, 'value': cur};
                                }),
                              ),
                          ],
                        )
                      else
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final o in f.options)
                              FilterChipPill(
                                label: o.label,
                                selected: '${(draft[f.key] as Map?)?['value'] ?? ''}' == o.value,
                                onTap: () => setSheetState(() {
                                  draft[f.key] = {'type': f.type, 'value': o.value};
                                }),
                              ),
                          ],
                        ),
                      const SizedBox(height: 16),
                    ],
                  ],
                ),
              ),
            ]),
          );
        },
      ),
    );
    if (applied == true && mounted) {
      setState(() => _filterValues = draft);
      _resetSourceGrid();
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    Addons.list.removeListener(_refreshSources);
    NovelSourcesPrefs.pinned.removeListener(_onPrefsChanged);
    _scroll.dispose();
    _text.dispose();
    super.dispose();
  }

  void _onPrefsChanged() {
    if (!mounted) return;
    setState(() {});
    if (_hub) _startHubProbe();
  }

  Future<void> _refreshSources() async {
    final list = await NovelPlugins.sources();
    if (!mounted) return;
    setState(() {
      _sources = list;
      _sourcesLoading = false;
    });
    if (_hub) {
      if (_query.isNotEmpty) _searchHub();
      _startHubProbe();
    }
  }

  void _onTyped() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 420), () {
      if (!mounted) return;
      final q = _text.text.trim();
      if (q == _query) return;
      setState(() => _query = q);
      if (_hub) {
        _searchHub();
      } else {
        _resetSourceGrid();
      }
    });
  }

  List<NovelSource> _filteredPool() {
    final lang = NovelSourcesPrefs.selectedLang.value;
    final langFiltered = [
      for (final s in _sources)
        if (lang == 'All' || s.lang.trim() == lang) s,
    ];
    return langFiltered.isNotEmpty ? langFiltered : _sources;
  }

  List<NovelSource> _probeCandidates() {
    final pinned = NovelSourcesPrefs.pinned.value;
    final pool = _filteredPool();
    final starred = [for (final s in pool) if (pinned.contains(s.key)) s];
    if (starred.isNotEmpty) return starred;

    final ordered = [
      for (final s in pool)
        if (_loadedRows.containsKey(s.key)) s,
      for (final s in pool)
        if (!_loadedRows.containsKey(s.key) && s.lang.toLowerCase().contains('en')) s,
      for (final s in pool)
        if (!_loadedRows.containsKey(s.key) && !s.lang.toLowerCase().contains('en')) s,
    ];
    return ordered.take(80).toList();
  }

  void _startHubProbe() {
    if (!_hub) return;
    final candidates = _probeCandidates();
    final pinnedActive = NovelSourcesPrefs.pinned.value.any((k) => _filteredPool().any((s) => s.key == k));
    final targetCount = pinnedActive ? candidates.length : 12;
    final g = ++_probeGen;
    final ready = <NovelSource>[
      for (final s in candidates)
        if (_loadedRows[s.key]?.isNotEmpty == true) s,
    ];
    final todo = [
      for (final s in candidates)
        if (!_loadedRows.containsKey(s.key)) s,
    ];
    if (todo.isEmpty || (!pinnedActive && ready.length >= targetCount)) {
      setState(() {
        _shelfSources = pinnedActive ? ready : ready.take(targetCount).toList();
        _probing = false;
      });
      return;
    }

    setState(() {
      _shelfSources = pinnedActive ? ready : ready.take(targetCount).toList();
      _probing = true;
    });

    var next = 0;
    Future<void> worker() async {
      while (mounted && g == _probeGen && next < todo.length) {
        if (!pinnedActive && _shelfSources.length >= targetCount) break;
        final s = todo[next++];
        try {
          final items = await NovelPlugins.popular(s, page: 1);
          if (!mounted || g != _probeGen) return;
          if (items.isNotEmpty) {
            _loadedRows[s.key] = items;
            if (!_shelfSources.contains(s) && (pinnedActive || _shelfSources.length < targetCount)) {
              setState(() => _shelfSources = [..._shelfSources, s]);
            }
          }
        } catch (_) {}
      }
    }

    const workers = 4;
    unawaited(
      Future.wait([for (var i = 0; i < workers; i++) worker()]).then((_) {
        if (!mounted || g != _probeGen) return;
        setState(() => _probing = false);
      }),
    );
  }

  void _searchHub() {
    final g = ++_hubSearchGen;
    _hubSearch.clear();
    _hubSearchPool.clear();
    if (_query.isEmpty) {
      setState(() {});
      return;
    }
    final searchTargets = <NovelSource>{
      ..._shelfSources,
      ..._probeCandidates().take(8),
    }.take(8);
    for (final s in searchTargets) {
      final f = NovelPlugins.search(s, _query, page: 1);
      _hubSearch[s] = f;
      f.then((list) {
        if (!mounted || g != _hubSearchGen || list.isEmpty) return;
        setState(() => _hubSearchPool.addAll(list));
      }, onError: (Object _) {});
    }
    setState(() {});
  }

  void _resetSourceGrid() {
    _gen++;
    setState(() {
      _items.clear();
      _ids.clear();
      _page = 1;
      _done = false;
      _error = null;
      _loading = false;
    });
    if (_scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
    _loadMore();
  }

  Future<void> _loadMore() async {
    final s = widget.source;
    if (s == null || _loading || _done) return;
    final g = _gen;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final batch = _query.isNotEmpty
          ? await NovelPlugins.search(s, _query, page: _page)
          : await NovelPlugins.popular(s, page: _page, latest: _latest, filters: _payloadFilters());
      if (!mounted || g != _gen) return;
      setState(() {
        final fresh = batch.where((n) => _ids.add(n.id)).toList();
        _items.addAll(fresh);
        _page++;
        _done = fresh.isEmpty;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || g != _gen) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ff = Layout.of(context);
    final phone = ff == FormFactor.phone;
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 34);
    final coverW = switch (ff) {
      FormFactor.phone => 112.0,
      FormFactor.tablet => 140.0,
      FormFactor.desktop => (MediaQuery.sizeOf(context).width * .1).clamp(150.0, 190.0),
    };
    final coverH = coverW * 1.48;
    final cardH = coverH + 46;

    return ColoredBox(
      color: VyseColors.bg,
      child: Stack(children: [
        const Positioned(top: -220, right: -160, child: PageGlow()),
        PageScrollbar(
          controller: _scroll,
          child: CustomScrollView(
            controller: _scroll,
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(inset, top, right, 16),
                sliver: SliverToBoxAdapter(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    SectionHeader(
                      title: widget.source?.name ?? 'Light Novels',
                      subtitle: widget.source != null
                          ? [
                              if (widget.source!.lang.isNotEmpty) widget.source!.lang,
                              if (widget.source!.site.isNotEmpty) Uri.tryParse(widget.source!.site)?.host ?? widget.source!.site,
                            ].join(' · ')
                          : 'LNReader / JS Light Novel sources & library',
                      trailing: _hub
                          ? PillButton(
                              label: 'Sources (${_sources.length})',
                              icon: Icons.extension_rounded,
                              onTap: () => Navigator.of(context).push(ShellRoute(child: const NovelSourcesPage())),
                            )
                          : null,
                    ),
                    const SizedBox(height: 16),
                    VyseSearchField(
                      controller: _text,
                      busy: _loading && _items.isEmpty,
                      hint: _hub ? 'Search light novels across sources…' : 'Search ${widget.source!.name}…',
                    ),
                    if (!_hub) ...[
                      const SizedBox(height: 12),
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        FilterChipPill(
                          label: 'Popular',
                          selected: !_latest,
                          onTap: () {
                            if (!_latest) return;
                            setState(() => _latest = false);
                            _resetSourceGrid();
                          },
                        ),
                        FilterChipPill(
                          label: 'Latest',
                          selected: _latest,
                          onTap: () {
                            if (_latest) return;
                            setState(() => _latest = true);
                            _resetSourceGrid();
                          },
                        ),
                        if (_filterFields.isNotEmpty)
                          FilterChipPill(
                            label: _activeFilterCount() > 0 ? 'Filters (${_activeFilterCount()})' : 'Filters',
                            selected: _activeFilterCount() > 0,
                            onTap: _openFiltersSheet,
                          ),
                      ]),
                    ],
                  ]),
                ),
              ),
              if (_hub)
                ..._buildHubSlivers(inset: inset, right: right, coverW: coverW, cardH: cardH)
              else
                ..._buildSourceGridSlivers(inset: inset, right: right, coverW: coverW),
            ],
          ),
        ),
      ]),
    );
  }

  List<Widget> _buildHubSlivers({
    required double inset,
    required double right,
    required double coverW,
    required double cardH,
  }) {
    if (_query.isNotEmpty) {
      if (_hubSearch.isEmpty) {
        return [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Text('No novel sources enabled for search yet.', style: TextStyle(color: VyseColors.textDim)),
            ),
          ),
        ];
      }
      final mergedGroups = mergeByTitle<Novel>(
        items: _hubSearchPool,
        titleOf: (n) => n.title,
        idOf: (n) => n.id,
        coverOf: (n) => n.cover,
        sourceKeyOf: (n) => '${n.sourceRepo}|${n.sourcePluginId}',
      )..sort((a, b) => b.sourceCount.compareTo(a.sourceCount));

      return [
        if (mergedGroups.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 22),
              child: Shelf<MergedGroup<Novel>>(
                key: ValueKey('novel-merged-$_query-${mergedGroups.length}'),
                title: 'Merged Matches',
                load: () async => mergedGroups,
                itemWidth: coverW,
                itemHeight: cardH,
                itemBuilder: (context, grp, i) {
                  final n = grp.primary;
                  final sub = grp.alternates.isEmpty ? n.sourceName : '${n.sourceName} +${grp.alternates.length}';
                  return _NovelCard(
                    novel: n,
                    heroTag: 'novel-merged-${n.id}-$i',
                    caption: sub,
                    sourceBadge: grp.sourceCount > 1 ? '${grp.sourceCount} sources' : null,
                    onTap: () => openNovel(
                      context,
                      n,
                      heroTag: 'novel-merged-${n.id}-$i',
                      alternates: grp.alternates,
                    ),
                  );
                },
              ),
            ),
          ),
        for (final e in _hubSearch.entries)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 22),
              child: Shelf<Novel>(
                title: e.key.name,
                titleWidget: _ShelfHeaderRow(
                  title: e.key.name,
                  subtitle: e.key.lang,
                  onSeeAll: () => Navigator.of(context).push(
                    ShellRoute(child: NovelsPage(source: e.key, initialQuery: _query)),
                  ),
                ),
                load: () => e.value,
                hideOnError: true,
                itemWidth: coverW,
                itemHeight: cardH,
                itemBuilder: (context, n, i) => _NovelCard(
                  novel: n,
                  heroTag: 'novel-search-${e.key.key}-${n.id}-$i',
                  onTap: () => openNovel(context, n, heroTag: 'novel-search-${e.key.key}-${n.id}-$i'),
                ),
              ),
            ),
          ),
      ];
    }

    final pool = _filteredPool();

    return [
      SliverToBoxAdapter(
        child: ValueListenableBuilder<int>(
          valueListenable: NovelHistory.revision,
          builder: (_, _, _) => FutureBuilder<List<NovelProgress>>(
            future: NovelHistory.load(),
            builder: (context, snap) {
              final list = snap.data ?? const [];
              if (list.isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(bottom: 24),
                child: Shelf<NovelProgress>(
                  title: 'Continue Reading',
                  load: () async => list,
                  itemWidth: coverW,
                  itemHeight: cardH,
                  itemBuilder: (context, p, i) => _NovelCard(
                    novel: p.novel,
                    heroTag: 'novel-hist-${p.novel.id}',
                    caption: p.chapterName ?? 'Chapter ${p.chapterIndex + 1}',
                    progressText: p.scrollFraction > 0.01 ? '${(p.scrollFraction * 100).round()}%' : null,
                    onRemove: () => NovelHistory.remove(p.novel),
                    onTap: () => openNovel(context, p.novel, heroTag: 'novel-hist-${p.novel.id}'),
                  ),
                ),
              );
            },
          ),
        ),
      ),
      SliverToBoxAdapter(
        child: ValueListenableBuilder<List<Novel>>(
          valueListenable: NovelFavorites.items,
          builder: (_, favs, _) {
            if (favs.isEmpty) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(bottom: 24),
              child: Shelf<Novel>(
                title: 'Library',
                load: () async => favs,
                itemWidth: coverW,
                itemHeight: cardH,
                itemBuilder: (context, n, i) => _NovelCard(
                  novel: n,
                  heroTag: 'novel-fav-${n.id}',
                  onTap: () => openNovel(context, n, heroTag: 'novel-fav-${n.id}'),
                ),
              ),
            );
          },
        ),
      ),
      if (_sourcesLoading)
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(36),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          ),
        )
      else if (pool.isEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(inset, 12, right, 36),
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: VyseColors.surface.withValues(alpha: .72),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: VyseColors.stroke),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('No Light Novel Sources Installed', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Text(
                  'Add a JS novel repository URL in Sources to browse and read Light Novels. Plugins download only when you open them.',
                  style: TextStyle(color: VyseColors.textDim, fontSize: 13.5, height: 1.4),
                ),
                const SizedBox(height: 16),
                Wrap(spacing: 10, runSpacing: 10, children: [
                  PillButton(
                    label: 'Manage Sources',
                    icon: Icons.extension_rounded,
                    primary: true,
                    onTap: () => Navigator.of(context).push(ShellRoute(child: const NovelSourcesPage())),
                  ),
                ]),
              ]),
            ),
          ),
        )
      else ...[
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 18),
            child: _SourcesStrip(
              sources: pool,
              inset: inset,
              right: right,
              onOpen: (s) => Navigator.of(context).push(ShellRoute(child: NovelsPage(source: s))),
            ),
          ),
        ),
        for (final s in _shelfSources)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 24),
              child: Shelf<Novel>(
                key: ValueKey('novel-shelf-${s.key}'),
                title: s.name,
                titleWidget: _ShelfHeaderRow(
                  title: s.name,
                  subtitle: s.lang,
                  onSeeAll: () => Navigator.of(context).push(ShellRoute(child: NovelsPage(source: s))),
                ),
                load: () async => _loadedRows[s.key] ?? const [],
                hideOnError: true,
                itemWidth: coverW,
                itemHeight: cardH,
                itemBuilder: (context, n, i) => _NovelCard(
                  novel: n,
                  heroTag: 'novel-shelf-${s.key}-${n.id}-$i',
                  onTap: () => openNovel(context, n, heroTag: 'novel-shelf-${s.key}-${n.id}-$i'),
                ),
              ),
            ),
          ),
        if (_probing)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            ),
          )
        else if (_shelfSources.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(inset, 8, right, 24),
              child: Text(
                'No extensions returned rows cleanly right now — pick any source above to browse or check error details.',
                style: TextStyle(color: VyseColors.textDim, fontSize: 13),
              ),
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 36)),
      ],
    ];
  }

  List<Widget> _buildSourceGridSlivers({
    required double inset,
    required double right,
    required double coverW,
  }) {
    if (_loading && _items.isEmpty) {
      return const [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
        ),
      ];
    }
    if (_error != null && _items.isEmpty) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text('Failed to load novels: $_error', textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFFF7A7A))),
                const SizedBox(height: 12),
                PillButton(label: 'Retry', icon: Icons.refresh_rounded, onTap: _loadMore),
              ]),
            ),
          ),
        ),
      ];
    }
    if (_items.isEmpty) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: Text(
              _query.isEmpty ? 'No novels returned by ${widget.source!.name}.' : 'No results for "$_query".',
              style: TextStyle(color: VyseColors.textDim),
            ),
          ),
        ),
      ];
    }
    return [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(inset, 4, right, 24),
        sliver: SliverGrid(
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: coverW + 24,
            mainAxisSpacing: 16,
            crossAxisSpacing: 12,
            childAspectRatio: coverW / (coverW * 1.48 + 46),
          ),
          delegate: SliverChildBuilderDelegate(
            (context, i) {
              final n = _items[i];
              final tag = 'novel-grid-${widget.source!.key}-${n.id}-$i';
              return _NovelCard(
                novel: n,
                heroTag: tag,
                onTap: () => openNovel(context, n, heroTag: tag),
              );
            },
            childCount: _items.length,
          ),
        ),
      ),
      if (_loading)
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          ),
        ),
      const SliverToBoxAdapter(child: SizedBox(height: 44)),
    ];
  }
}

class _ShelfHeaderRow extends StatelessWidget {
  const _ShelfHeaderRow({required this.title, required this.subtitle, required this.onSeeAll});

  final String title;
  final String subtitle;
  final VoidCallback onSeeAll;

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      Flexible(
        child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      ),
      if (subtitle.isNotEmpty) ...[
        const SizedBox(width: 8),
        Text(subtitle, style: TextStyle(fontSize: 12, color: VyseColors.textFaint)),
      ],
      const SizedBox(width: 10),
      TextButton(
        onPressed: onSeeAll,
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: Text('See all', style: TextStyle(fontSize: 12.5, color: VyseColors.accent, fontWeight: FontWeight.w600)),
      ),
    ]);
  }
}

class _NovelCard extends StatelessWidget {
  const _NovelCard({
    required this.novel,
    required this.heroTag,
    required this.onTap,
    this.caption,
    this.progressText,
    this.sourceBadge,
    this.onRemove,
  });

  final Novel novel;
  final String heroTag;
  final VoidCallback onTap;
  final String? caption;
  final String? progressText;
  final String? sourceBadge;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final subtitle = Text(
      caption ?? (novel.sourceName.isEmpty ? 'Light Novel' : novel.sourceName),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 11, color: caption != null ? VyseColors.accent : VyseColors.textFaint),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(
        child: OutlineCard(
          label: novel.title,
          onTap: onTap,
          onLongPress: onRemove,
          builder: (hovered) => Stack(fit: StackFit.expand, children: [
            Hero(tag: heroTag, child: NetImage(url: novel.cover, fallback: Icons.auto_stories_rounded)),
            IgnorePointer(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                color: Colors.black.withValues(alpha: hovered ? 0 : .08),
              ),
            ),
            if (NovelFavorites.contains(novel))
              Positioned(
                top: 6,
                right: 6,
                child: Icon(Icons.favorite_rounded, size: 16, color: VyseColors.accent, shadows: const [Shadow(blurRadius: 8)]),
              ),
            if (sourceBadge != null)
              Positioned(
                bottom: 6,
                right: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    color: Colors.black.withValues(alpha: .78),
                    border: Border.all(color: VyseColors.accent.withValues(alpha: .65)),
                  ),
                  child: Text(
                    sourceBadge!,
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: VyseColors.accent),
                  ),
                ),
              ),
            if (onRemove != null)
              Positioned(
                top: 6,
                left: 6,
                child: AnimatedOpacity(
                  opacity: hovered || Layout.isPhone(context) ? 1 : 0,
                  duration: const Duration(milliseconds: 160),
                  child: Pressable(
                    onTap: onRemove,
                    focusable: false,
                    builder: (_, h, _) => AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: h ? Colors.white : Colors.black.withValues(alpha: .72),
                      ),
                      child: Icon(Icons.close_rounded, size: 16, color: h ? Colors.black : Colors.white),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ),
      const SizedBox(height: 7),
      Text(novel.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
      const SizedBox(height: 1),
      if (progressText != null)
        Row(children: [
          Expanded(child: subtitle),
          const SizedBox(width: 4),
          Text(
            '· $progressText',
            maxLines: 1,
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: VyseColors.accent),
          ),
        ])
      else
        subtitle,
    ]);
  }
}

class _SourcesStrip extends StatelessWidget {
  const _SourcesStrip({
    required this.sources,
    required this.inset,
    required this.right,
    required this.onOpen,
  });

  final List<NovelSource> sources;
  final double inset;
  final double right;
  final ValueChanged<NovelSource> onOpen;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 36,
      child: ListView.separated(
        key: const ValueKey('novel-sources-strip'),
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.fromLTRB(inset, 0, right, 0),
        itemCount: sources.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final s = sources[i];
          final label = s.lang.trim().isEmpty ? s.name : '${s.name} · ${s.lang.trim()}';
          return FilterChipPill(
            label: label,
            selected: false,
            onTap: () => onOpen(s),
          );
        },
      ),
    );
  }
}
