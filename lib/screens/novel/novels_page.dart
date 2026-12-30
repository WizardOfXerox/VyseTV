import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../data/merge/cross_source_merge.dart';
import '../../data/novel/epub_picker.dart';
import '../../data/novel/local_epub.dart';
import '../../data/novel/novel_library.dart';
import '../../data/novel/novel_plugins.dart';
import '../../data/sources/addons.dart';
import '../../dpad/dpad_traversal.dart' show DpadRail;
import '../../models/novel/novel.dart';
import '../../widgets/common.dart';
import '../../widgets/cover_deck.dart';
import '../../widgets/media_rows.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import 'novel_details_page.dart';
import 'novel_sources_page.dart';
import '../../widgets/ambient.dart';
import '../../widgets/liquid.dart';

Future<void> openNovel(
  BuildContext context,
  Novel n, {
  String? heroTag,
  List<Novel> alternates = const [],
}) => Navigator.of(context).push(
  ShellRoute(child: NovelDetailsPage(novel: n, heroTag: heroTag, initialMirrors: alternates)),
);

/// Novels tab, built like the Manga tab: search, Continue reading and Favorites shelves, then a
/// slider for each featured novel source (the ones pinned in Sources, else a few in English),
/// each one's popular list; a search there is a slider of each source's finds. With a
/// [source]: its Popular and Latest lists (and its filters, when it has some), its search, and
/// the grid of the list picked.
class NovelsPage extends StatefulWidget {
  const NovelsPage({super.key, this.source, this.initialQuery});

  /// One novel plugin (its slider's See all), browsed on its own.
  final NovelSource? source;

  /// Opens searching for this (a search slider's See all).
  final String? initialQuery;

  @override
  State<NovelsPage> createState() => _NovelsPageState();
}

class _NovelsPageState extends State<NovelsPage> {
  final _scroll = ScrollController();
  final _text = TextEditingController();
  Timer? _debounce;

  late String _query = widget.initialQuery?.trim() ?? '';

  bool get _hub => widget.source == null;

  @override
  void initState() {
    super.initState();
    if (_query.isNotEmpty) _text.text = _query;
    _text.addListener(_onTyped);
    _scroll.addListener(() {
      if (!_hub && _scroll.position.extentAfter < 900) _loadMore();
    });
    if (_hub) {
      Addons.list.addListener(_refreshSources);
      NovelSourcesPrefs.changes.addListener(_onPrefsChanged);
      _refreshSources();
    } else {
      unawaited(_loadFilters().whenComplete(() {
        if (mounted && _items.isEmpty && !_loading) _loadMore();
      }));
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    if (_hub) {
      Addons.list.removeListener(_refreshSources);
      NovelSourcesPrefs.changes.removeListener(_onPrefsChanged);
    }
    _scroll.dispose();
    _text.dispose();
    super.dispose();
  }

  void _onTyped() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 420), () => _search(_text.text));
  }

  void _search(String q) {
    q = q.trim();
    if (!mounted || q == _query) return;
    _query = q;
    if (_scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
    if (_hub) {
      _query.isEmpty ? setState(() => _searchGen++) : _searchAll();
      return;
    }
    _restart();
  }

  // ---- the tab: the sources there are, and a search of the featured ones ----

  List<NovelSource> _sources = const [];
  bool _sourcesLoading = true;
  final Map<String, List<Novel>> _loadedRows = {};
  List<NovelSource> _shelfSources = const [];
  int _probeGen = 0;
  bool _probing = false;

  void _onPrefsChanged() {
    if (!mounted) return;
    setState(() {});
    _startHubProbe();
  }

  Future<void> _refreshSources() async {
    final list = await NovelPlugins.sources();
    if (!mounted) return;
    setState(() {
      _sources = list;
      _sourcesLoading = false;
    });
    _startHubProbe();
    if (_query.isNotEmpty) _searchAll();
  }

  /// Every enabled novel source in the selected language, pinned first, then English, then all others.
  List<NovelSource> _filteredPool() {
    final pinned = NovelSourcesPrefs.pinned.value;
    final lang = NovelSourcesPrefs.selectedLang.value;
    final inLang = [for (final s in _sources) if (lang == 'All' || s.lang.trim() == lang) s];
    final pool = inLang.isNotEmpty ? inLang : _sources;
    return [
      for (final s in pool) if (pinned.contains(s.key)) s,
      for (final s in pool) if (!pinned.contains(s.key) && s.lang.toLowerCase().contains('en')) s,
      for (final s in pool) if (!pinned.contains(s.key) && !s.lang.toLowerCase().contains('en')) s,
    ];
  }

  List<NovelSource> _probeCandidates() {
    final pinned = NovelSourcesPrefs.pinned.value;
    final pool = _filteredPool();
    final starred = [for (final s in pool) if (pinned.contains(s.key)) s];
    if (starred.isNotEmpty) return starred;
    return [
      for (final s in pool) if (_loadedRows.containsKey(s.key)) s,
      for (final s in pool) if (!_loadedRows.containsKey(s.key)) s,
    ].take(60).toList();
  }

  void _startHubProbe() {
    if (!_hub) return;
    final candidates = _probeCandidates();
    final pool = _filteredPool();
    final pinnedActive = NovelSourcesPrefs.pinned.value.any((k) => pool.any((s) => s.key == k));
    final targetCount = pinnedActive ? candidates.length : 12;
    final g = ++_probeGen;
    final ready = [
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
          final items = await NovelPlugins.popular(s, page: 1).timeout(const Duration(seconds: 20));
          if (!mounted || g != _probeGen) return;
          _loadedRows[s.key] = items;
          if (items.isNotEmpty) {
            final updated = [
              for (final c in candidates)
                if (_loadedRows[c.key]?.isNotEmpty == true) c,
            ];
            setState(() {
              _shelfSources = pinnedActive ? updated : updated.take(targetCount).toList();
            });
          }
        } catch (_) {
          _loadedRows[s.key] = const [];
        }
      }
    }

    final workers = todo.length < 4 ? todo.length : 4;
    Future.wait([for (var i = 0; i < workers; i++) worker()]).whenComplete(() {
      if (mounted && g == _probeGen && _probing) {
        setState(() => _probing = false);
      }
    });
  }

  final _found = <({NovelSource source, List<Novel> items})>[];
  int _waiting = 0, _asked = 0, _searchGen = 0;

  /// Searches active/candidate sources (eight at most), a slider for each one's finds as they come.
  Future<void> _searchAll() async {
    final gen = ++_searchGen;
    final q = _query;
    final asked = <NovelSource>{..._shelfSources, ..._probeCandidates()}.take(8).toList();
    setState(() {
      _found.clear();
      _waiting = _asked = asked.length;
    });
    await Future.wait([
      for (final s in asked)
        () async {
          var l = const <Novel>[];
          try {
            l = await NovelPlugins.search(s, q).timeout(const Duration(seconds: 30));
          } catch (_) {}
          if (!mounted || gen != _searchGen) return;
          setState(() {
            _waiting--;
            if (l.isNotEmpty) _found.add((source: s, items: l));
          });
        }(),
    ]);
  }

  // ---- one source: its list, endless ----

  bool _latest = false;
  final _items = <Novel>[];
  final _ids = <String>{};
  int _page = 1;
  int _gen = 0;
  bool _loading = false;
  bool _done = false;
  Object? _error;
  List<NovelFilterField> _filterFields = const [];
  Map<String, Object?> _filterValues = const {};

  Future<void> _loadFilters() async {
    final s = widget.source;
    if (s == null) return;
    final fields = await NovelPlugins.filters(s);
    if (!mounted || fields.isEmpty) return;
    setState(() {
      _filterFields = fields;
      _filterValues = _defaultFilters(fields);
    });
  }

  static Map<String, Object?> _defaultFilters(List<NovelFilterField> fields) => {
    for (final f in fields)
      f.key: {
        'type': f.type,
        'value': f.defaultValue is List ? List<String>.from(f.defaultValue as List) : f.defaultValue,
      },
  };

  /// How many filters are set to something other than the plugin's default.
  int _filtersSet() {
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

  void _pickLatest(bool latest) {
    if (latest == _latest && _query.isEmpty) return;
    _latest = latest;
    if (_query.isNotEmpty) {
      _query = '';
      _text.clear();
    }
    _restart();
  }

  void _restart() {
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
          : await NovelPlugins.popular(s, page: _page, latest: _latest, filters: _filterFields.isEmpty ? const {} : _filterValues);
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

  Future<void> _openFilters() async {
    if (_filterFields.isEmpty) return;
    final picked = await showVyseSheet<Map<String, Object?>>(
      context: context,
      // (over the phone's navbar, not under it)
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: VyseColors.surfaceHi,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _FiltersSheet(title: widget.source!.name, fields: _filterFields, values: _filterValues, defaults: _defaultFilters(_filterFields)),
    );
    if (picked == null || !mounted) return;
    setState(() => _filterValues = picked);
    _restart();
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
    final s = widget.source;

    return ColoredBox(
      color: Ambient.base(context),
      child: Stack(children: [
        const PositionedDirectional(top: -220, end: -160, child: PageGlow()),
        PageScrollbar(
          controller: _scroll,
          child: CustomScrollView(controller: _scroll, slivers: [
            SliverPadding(
              padding: EdgeInsetsDirectional.fromSTEB(inset, top, right, 18),
              sliver: SliverToBoxAdapter(child: _header(s)),
            ),
            SliverPadding(
              padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 14),
              sliver: SliverToBoxAdapter(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 620),
                    child: FadeSlideIn(
                      delay: const Duration(milliseconds: 90),
                      offset: 10,
                      child: VyseSearchField(
                        controller: _text,
                        hint: s == null ? tr('Search novels') : tr('Search {name}', {'name': s.name}),
                        busy: _hub ? _waiting > 0 && _found.isEmpty : _loading && _query.isNotEmpty && _items.isEmpty,
                        onSubmit: _search,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (s == null)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(inset, 0, right, 12),
                sliver: SliverToBoxAdapter(
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    PillButton(label: _adding ? 'Adding…' : 'Open EPUB', icon: Icons.book_outlined, onTap: _addEpub),
                  ]),
                ),
              ),
            if (s != null) SliverToBoxAdapter(child: _chips(inset, right)),
            const SliverToBoxAdapter(child: SizedBox(height: 26)),
            if (s == null) ..._hubSlivers(coverW) else ..._gridSlivers(coverW, inset, right),
          ]),
        ),
      ]),
    );
  }

  bool _adding = false;

  /// "Open EPUB": picks an EPUB with the system picker (or asks for a path), adds it to Your books
  /// and opens it (data/novel/local_epub.dart).
  Future<void> _addEpub() async {
    if (_adding) return;
    void say(String words) {
      if (mounted) showToast(context, ownText(words, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
    }

    String? path;
    if (canPickEpub) {
      try {
        path = await pickEpubFile();
      } catch (_) {}
    }
    if (!mounted) return;
    if ((path == null || path.isEmpty) && !canPickEpub) {
      final ctl = TextEditingController();
      path = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: VyseColors.surfaceHi,
          title: Text(tr('Open local EPUB')),
          content: TextField(controller: ctl, decoration: const InputDecoration(hintText: r'C:\Books\book.epub or /path/to/book.epub')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text.trim().replaceAll('"', '')), child: Text(tr('Open'))),
          ],
        ),
      );
      ctl.dispose();
    }
    if (path == null || path.isEmpty || !mounted) return;
    setState(() => _adding = true);
    try {
      final novel = await LocalEpubs.add(path);
      // (Android's picker hands over a copy in the app's cache: the book has its own now)
      if (!kIsWeb && Platform.isAndroid && canPickEpub) File(path).delete().then((_) {}, onError: (Object _) {});
      if (mounted) unawaited(openNovel(context, novel));
    } on EpubException catch (e) {
      say(e.message);
    } catch (_) {
      say(tr("That file couldn't be read as an EPUB."));
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Widget _header(NovelSource? s) {
    if (s == null) {
      return SectionHeader(
        title: tr('Novels'),
        subtitle: tr('Read web and light novels, one chapter at a time'),
        showBack: false,
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (canPickEpub) ...[
            if (Layout.isPhone(context))
              GlassIconButton(icon: Icons.file_open_rounded, label: tr('Open an EPUB book'), onTap: _addEpub, size: 46)
            else
              PillButton(label: _adding ? tr('Adding…') : tr('Open EPUB'), icon: Icons.file_open_rounded, onTap: _addEpub),
            const SizedBox(width: 8),
          ],
          PillButton(label: tr('Sources'), icon: Icons.travel_explore_rounded, onTap: () => openNovelSources(context)),
        ]),
      );
    }
    final host = Uri.tryParse(s.site)?.host ?? '';
    final about = [if (s.lang.trim().isNotEmpty) s.lang.trim(), if (host.isNotEmpty) host];
    return SectionHeader(
      title: s.name,
      subtitle: about.isEmpty ? tr('Novel source') : about.join(' · '),
      trailing: ValueListenableBuilder<Set<String>>(
        valueListenable: NovelSourcesPrefs.pinned,
        builder: (context, pinned, _) => PillButton(
          label: pinned.contains(s.key) ? tr('Pinned') : tr('Pin'),
          icon: pinned.contains(s.key) ? Icons.push_pin_rounded : Icons.push_pin_outlined,
          onTap: () => NovelSourcesPrefs.togglePin(s.key),
        ),
      ),
    );
  }

  /// One source's lists (Popular, Latest) and its filters, a row of chips.
  Widget _chips(double inset, double right) {
    final set = _filtersSet();
    final browsing = _query.isEmpty;
    return SizedBox(
      height: 34,
      child: DpadRail(
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsetsDirectional.only(start: inset, end: right),
          children: [
            FilterChipPill(label: tr('Popular'), selected: browsing && !_latest, onTap: () => _pickLatest(false)),
            const SizedBox(width: 8),
            FilterChipPill(label: tr('Latest'), selected: browsing && _latest, onTap: () => _pickLatest(true)),
            if (_filterFields.isNotEmpty) ...[
              const SizedBox(width: 16),
              FilterChipPill(label: set > 0 ? tr('Filters · {set}', {'set': set}) : tr('Filters'), icon: Icons.tune_rounded, selected: set > 0, onTap: _openFilters),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _hubSlivers(double coverW) {
    if (_query.isNotEmpty) {
      return [
        if (_found.isNotEmpty) SliverToBoxAdapter(child: _mergedShelf(coverW)),
        SliverList.builder(
          itemCount: _found.length,
          itemBuilder: (context, i) => _sourceShelf(context, _found[i].source, coverW, found: _found[i].items),
        ),
        SliverToBoxAdapter(child: _searchFooter()),
        SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
      ];
    }
    final pool = _filteredPool();
    final featured = _shelfSources.isNotEmpty ? _shelfSources : pool;
    final phone = Layout.isPhone(context);
    return [
      if (featured.isNotEmpty)
        SliverToBoxAdapter(
          child: FutureBuilder<List<DeckItem>>(
            future: _deckOf(featured.first),
            builder: (context, snap) => (snap.hasData && snap.data!.length < 2) || snap.hasError
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: EdgeInsetsDirectional.fromSTEB(Layout.inset(context), 0, pageRight(context), phone ? 30 : 42),
                    child: CoverDeck(items: snap.data ?? const []),
                  ),
          ),
        ),
      SliverToBoxAdapter(child: _ContinueShelf(coverW: coverW)),
      SliverToBoxAdapter(child: _FavoritesShelf(coverW: coverW)),
      SliverToBoxAdapter(child: _BooksShelf(coverW: coverW)),
      if (_sourcesLoading)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(36),
            child: Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: VyseColors.accent))),
          ),
        )
      else if (pool.isEmpty)
        SliverToBoxAdapter(
          child: Column(children: [
            EmptyState(
              icon: Icons.extension_rounded,
              title: tr('No novel sources yet'),
              body: tr('Add a novel plugin repository in Sources to browse and read. Each plugin is fetched when you first open it.'),
            ),
            PillButton(label: tr('Open Sources'), icon: Icons.travel_explore_rounded, primary: true, onTap: () => openNovelSources(context)),
          ]),
        )
      else ...[
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 20),
            child: _SourcesStrip(
              sources: pool,
              inset: Layout.inset(context),
              right: pageRight(context),
              onOpen: (src) => Navigator.of(context).push(ShellRoute(child: NovelsPage(source: src))),
            ),
          ),
        ),
        // every loaded working source shelf, built as you reach it
        SliverList.builder(itemCount: _shelfSources.length, itemBuilder: (context, i) => _sourceShelf(context, _shelfSources[i], coverW)),
        if (_probing)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: VyseColors.accent))),
            ),
          )
        else if (_shelfSources.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(Layout.inset(context), 8, pageRight(context), 24),
              child: Text(
                tr('No source shelves loaded automatically — pick any source above to browse.'),
                style: TextStyle(color: VyseColors.textDim, fontSize: 13),
              ),
            ),
          ),
      ],
      SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
    ];
  }

  /// A source's popular list, asked once for the deck and for its slider.
  static final _popular = <String, Future<List<Novel>>>{};
  static Future<List<Novel>> _popularOf(NovelSource s) => _popular[s.key] ??= NovelPlugins.popular(s).catchError((Object e) {
    _popular.remove(s.key);
    throw e;
  });

  String? _deckFor;
  Future<List<DeckItem>>? _deck;

  /// What the tab opens with: the first source's popular novels.
  Future<List<DeckItem>> _deckOf(NovelSource s) {
    if (_deckFor == s.key) return _deck!;
    _deckFor = s.key;
    return _deck = _popularOf(s).then(
      (all) => [
        for (final n in all.take(CoverDeck.most))
          DeckItem(
            id: n.id,
            title: n.title,
            cover: n.cover,
            kicker: tr('Popular on {name}', {'name': s.name}),
            action: tr('See it'),
            icon: Icons.auto_stories_rounded,
            fallback: Icons.auto_stories_rounded,
            onOpen: () => openNovel(context, n),
          ),
      ],
    );
  }

  /// [s]'s slider: its popular list, or what a search [found]; ending in a card that opens it.
  Widget _sourceShelf(BuildContext context, NovelSource s, double coverW, {List<Novel>? found}) => Shelf<Object>(
    key: ValueKey('novels/${s.key}/${found == null ? '' : '$_searchGen/$_query'}'),
    title: found == null ? tr('{name} · Popular', {'name': s.name}) : tr('Results from {name}', {'name': s.name}),
    hideOnError: true,
    load: () async {
      final l = found ?? _loadedRows[s.key] ?? await _popularOf(s);
      return l.isEmpty ? const <Object>[] : <Object>[...l.take(19), s];
    },
    itemWidth: coverW,
    itemHeight: coverW * 1.5 + 38,
    itemBuilder: (context, item, _) => switch (item) {
      final Novel n => _NovelCard(
        novel: n,
        heroTag: 'novel/${found == null ? 'list' : 'found'}/${s.key}/${n.id}',
        onTap: () => openNovel(context, n, heroTag: 'novel/${found == null ? 'list' : 'found'}/${s.key}/${n.id}'),
      ),
      _ => _SeeAll(open: () => NovelsPage(source: s, initialQuery: found == null ? null : _query), width: coverW, height: coverW * 1.5),
    },
  );

  Widget _mergedShelf(double coverW) {
    final merged = mergeByTitle<Novel>(
      items: [for (final r in _found) ...r.items],
      titleOf: (n) => n.title,
      idOf: (n) => n.id,
      coverOf: (n) => n.cover,
      sourceKeyOf: (n) => '${n.sourceRepo}|${n.sourcePluginId}',
    )..removeWhere((g) => g.sourceCount < 2);
    if (merged.isEmpty) return const SizedBox.shrink();
    merged.sort((a, b) => b.sourceCount.compareTo(a.sourceCount));
    return Shelf<MergedGroup<Novel>>(
      key: ValueKey('novels/merged/$_searchGen/${merged.length}/${_found.length}'),
      title: tr('Found on more than one source'),
      load: () async => merged,
      itemWidth: coverW,
      itemHeight: coverW * 1.5 + 38,
      itemBuilder: (context, grp, i) {
        final n = grp.primary;
        return _NovelCard(
          novel: n,
          heroTag: 'novel/merged/${n.id}/$i',
          caption: '${n.sourceName} +${grp.alternates.length}',
          sourceBadge: trn(grp.sourceCount, '{n} sources', '{n} sources'),
          onTap: () => openNovel(context, n, heroTag: 'novel/merged/${n.id}/$i', alternates: grp.alternates),
        );
      },
    );
  }

  Widget _searchFooter() {
    if (_waiting > 0) {
      return Padding(
        padding: const EdgeInsets.all(28),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: VyseColors.accent)),
          const SizedBox(width: 12),
          Flexible(
            child: Text(tr('Searching {value} of {asked} sources…', {'value': _asked - _waiting, 'asked': _asked}), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: VyseColors.textDim)),
          ),
        ]),
      );
    }
    if (_found.isEmpty) {
      return EmptyState(
        icon: Icons.search_off_rounded,
        title: tr('No results for "{query}"', {'query': _query}),
        body: _asked == 0 ? tr('Add a novel source in Sources first.') : tr('None of the {asked} sources has it. Try another title.', {'asked': _asked}),
      );
    }
    return const SizedBox(height: 12);
  }

  List<Widget> _gridSlivers(double coverW, double inset, double right) => [
    SliverToBoxAdapter(child: ShelfHeader(title: _query.isNotEmpty ? tr('Results for "{query}"', {'query': _query}) : (_latest ? tr('Latest') : tr('Popular')))),
    SliverPadding(padding: EdgeInsetsDirectional.fromSTEB(inset, 4, right, 0), sliver: _grid(coverW)),
    SliverToBoxAdapter(child: _footer()),
    SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
  ];

  Widget _grid(double coverW) {
    if (_items.isEmpty && _loading) {
      return captionedGrid(
        maxWidth: coverW,
        aspect: 1.5,
        caption: 40,
        itemCount: 18,
        itemBuilder: (_, _) => Shimmer(child: SkeletonBox(width: coverW, height: coverW * 1.5 + 40, radius: 7)),
      );
    }
    final key = widget.source!.key;
    return captionedGrid(
      maxWidth: coverW,
      aspect: 1.5,
      caption: 40,
      itemCount: _items.length,
      itemBuilder: (context, i) {
        final n = _items[i];
        final tag = 'novel/grid/$key/${n.id}';
        return FadeSlideIn(
          key: ValueKey(n.id),
          delay: Duration(milliseconds: 25 * (i % 12)),
          offset: 10,
          child: _NovelCard(novel: n, heroTag: tag, onTap: () => openNovel(context, n, heroTag: tag)),
        );
      },
    );
  }

  Widget _footer() {
    if (_error != null) {
      return Column(children: [
        EmptyState(icon: Icons.wifi_off_rounded, title: tr("Couldn't load novels"), body: tr('{name} did not answer. Check your connection and try again.', {'name': widget.source!.name})),
        PillButton(label: tr('Try again'), icon: Icons.refresh_rounded, onTap: _loadMore),
      ]);
    }
    if (_done && _items.isEmpty) {
      return EmptyState(
        icon: Icons.search_off_rounded,
        title: _query.isEmpty ? tr('Nothing here yet') : tr('No results for "{query}"', {'query': _query}),
        body: _query.isEmpty ? tr('{name} returned no novels for this list.', {'name': widget.source!.name}) : tr('Try another title.'),
      );
    }
    if (_loading && _items.isNotEmpty) {
      return Padding(
        padding: const EdgeInsets.all(28),
        child: Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: VyseColors.accent))),
      );
    }
    return const SizedBox(height: 12);
  }
}

/// Continue reading: the novels you have started, latest first. The slider is built again only
/// when what it shows changes (a novel, its chapter, its progress by tenths), not each time the
/// reader saves where you are.
class _ContinueShelf extends StatelessWidget {
  const _ContinueShelf({required this.coverW});
  final double coverW;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: NovelHistory.revision,
    builder: (context, rev, _) => FutureBuilder<List<NovelProgress>>(
      key: ValueKey(rev),
      future: NovelHistory.load(),
      builder: (context, snap) {
        final rows = snap.data ?? const <NovelProgress>[];
        if (rows.isEmpty) return const SizedBox.shrink();
        final shown = Object.hashAll([for (final p in rows) '${p.novel.id}/${p.chapterIndex}/${(p.scrollFraction * 10).floor()}']);
        return Shelf<NovelProgress>(
          key: ValueKey('novels/continue/$shown'),
          title: tr('Continue reading'),
          load: () async => rows,
          itemWidth: coverW,
          itemHeight: coverW * 1.5 + 38,
          itemBuilder: (context, p, _) {
            final tag = 'novel/continue/${p.novel.id}';
            return _NovelCard(
              novel: p.novel,
              heroTag: tag,
              caption: p.chapterName?.trim().isNotEmpty == true ? p.chapterName!.trim() : tr('Chapter {n}', {'n': p.chapterIndex + 1}),
              progress: p.scrollFraction,
              onTap: () => openNovel(context, p.novel, heroTag: tag),
              onRemove: () => NovelHistory.remove(p.novel),
            );
          },
        );
      },
    ),
  );
}

class _FavoritesShelf extends StatelessWidget {
  const _FavoritesShelf({required this.coverW});
  final double coverW;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<Novel>>(
    valueListenable: NovelFavorites.items,
    builder: (context, favs, _) {
      if (favs.isEmpty) return const SizedBox.shrink();
      return Shelf<Novel>(
        key: ValueKey('novels/favs/${favs.length}/${favs.first.id}'),
        title: tr('Favorites'),
        load: () async => favs,
        itemWidth: coverW,
        itemHeight: coverW * 1.5 + 38,
        maxItems: 60,
        itemBuilder: (context, n, _) {
          final tag = 'novel/favs/${n.id}';
          return _NovelCard(novel: n, heroTag: tag, onTap: () => openNovel(context, n, heroTag: tag));
        },
      );
    },
  );
}

/// Your books: the EPUB files added on this device, the newest first. The × takes a book off
/// the device (the app's copy of it: the file it was added from is wherever it was), and out of
/// Continue reading and Favorites with it.
class _BooksShelf extends StatelessWidget {
  const _BooksShelf({required this.coverW});
  final double coverW;

  static Future<void> _remove(BuildContext context, Novel n) async {
    await LocalEpubs.remove(n);
    await NovelHistory.remove(n);
    if (NovelFavorites.contains(n)) await NovelFavorites.toggle(n);
    if (context.mounted) {
      showToast(context, Text(tr('Removed from your books: {title}', {'title': n.title}), maxLines: 1, overflow: TextOverflow.ellipsis), icon: Icons.delete_outline_rounded);
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<Novel>>(
    valueListenable: LocalEpubs.items,
    builder: (context, books, _) {
      if (books.isEmpty) return const SizedBox.shrink();
      return Shelf<Novel>(
        key: ValueKey('novels/books/${books.length}/${books.first.id}'),
        title: tr('Your books'),
        load: () async => books,
        itemWidth: coverW,
        itemHeight: coverW * 1.5 + 38,
        maxItems: 80,
        itemBuilder: (context, n, _) {
          final tag = 'novel/books/${n.id}';
          return _NovelCard(novel: n, heroTag: tag, onTap: () => openNovel(context, n, heroTag: tag), onRemove: () => _remove(context, n));
        },
      );
    },
  );
}

/// Cover with its title and source underneath. [heroTag] flies the cover into the details page.
class _NovelCard extends StatelessWidget {
  const _NovelCard({
    required this.novel,
    required this.heroTag,
    required this.onTap,
    this.caption,
    this.sourceBadge,
    this.onRemove,
    this.progress,
  });

  final Novel novel;
  final String heroTag;
  final VoidCallback onTap;

  /// Replaces the source's name under the title (the chapter, on Continue reading).
  final String? caption;

  /// A tag on the cover's corner ("3 sources" on a match found on several).
  final String? sourceBadge;

  /// Shows an × under the mouse (always on phones) that calls this; holding OK does the same.
  final VoidCallback? onRemove;

  /// How far into its chapter you are (0 to 1): a line along the foot of the cover.
  final double? progress;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Expanded(
      child: OutlineCard(
        label: novel.title,
        onTap: onTap,
        onLongPress: onRemove,
        builder: (hovered) => Stack(fit: StackFit.expand, children: [
          Hero(tag: heroTag, child: NetImage(url: novel.cover, fallback: Icons.auto_stories_rounded)),
          IgnorePointer(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              color: Colors.black.withValues(alpha: hovered ? 0 : .08),
            ),
          ),
          if (NovelFavorites.contains(novel))
            PositionedDirectional(
              top: 6,
              end: 6,
              child: Icon(Icons.favorite_rounded, size: 16, color: VyseColors.accent, shadows: const [Shadow(blurRadius: 8)]),
            ),
          if (progress != null && progress! > .01)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                height: 3,
                color: Colors.black.withValues(alpha: .55),
                alignment: AlignmentDirectional.centerStart,
                child: FractionallySizedBox(widthFactor: progress!.clamp(0.0, 1.0), child: ColoredBox(color: VyseColors.accent)),
              ),
            ),
          if (sourceBadge != null)
            PositionedDirectional(
              bottom: 6,
              end: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  color: Colors.black.withValues(alpha: .78),
                ),
                child: ownText(sourceBadge!, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: VyseColors.accent)),
              ),
            ),
          if (onRemove != null)
            PositionedDirectional(
              top: 6,
              start: 6,
              child: AnimatedOpacity(
                opacity: hovered || Layout.isPhone(context) ? 1 : 0,
                duration: const Duration(milliseconds: 160),
                child: Pressable(
                  onTap: onRemove,
                  // a pointer's button; with a D-pad, holding OK on the card removes it
                  focusable: false,
                  builder: (context, h, _) => AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: h ? Colors.white : Colors.black.withValues(alpha: .72)),
                    child: Icon(Icons.close_rounded, size: 16, color: h ? Colors.black : Colors.white),
                  ),
                ),
              ),
            ),
        ]),
      ),
    ),
    const SizedBox(height: 7),
    ownText(novel.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
    const SizedBox(height: 1),
    ownText(
      caption ?? (novel.sourceName.isEmpty ? tr('Novel') : novel.sourceName),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 11, color: caption != null ? VyseColors.accent : VyseColors.textFaint),
    ),
  ]);
}

/// The end of a source's slider: its own page, with all of its lists.
class _SeeAll extends StatelessWidget {
  const _SeeAll({required this.open, required this.width, required this.height});
  final Widget Function() open;
  final double width, height;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    SizedBox(
      width: width,
      height: height,
      child: OutlineCard(
        label: tr('See all'),
        onTap: () => Navigator.of(context).push(ShellRoute(child: open())),
        builder: (hovered) => ColoredBox(
          color: hovered ? VyseColors.surfaceHi : const Color(0xFF0D0D0F),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Icons.arrow_forward_rounded, size: 26, color: hovered ? VyseColors.text : VyseColors.textDim),
            const SizedBox(height: 8),
            Text(tr('See all'), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: hovered ? VyseColors.text : VyseColors.textDim)),
          ]),
        ),
      ),
    ),
  ]);
}

/// A source's filters (genres, status, sort...), as chips. Apply hands back what was picked.
class _FiltersSheet extends StatefulWidget {
  const _FiltersSheet({required this.title, required this.fields, required this.values, required this.defaults});
  final String title;
  final List<NovelFilterField> fields;
  final Map<String, Object?> values;
  final Map<String, Object?> defaults;

  @override
  State<_FiltersSheet> createState() => _FiltersSheetState();
}

class _FiltersSheetState extends State<_FiltersSheet> {
  late Map<String, Object?> _draft = _copy(widget.values);

  static Map<String, Object?> _copy(Map<String, Object?> from) => {
    for (final e in from.entries)
      e.key: e.value is Map
          ? {
              ...(e.value as Map),
              if ((e.value as Map)['value'] is List) 'value': List<String>.from((e.value as Map)['value'] as List),
            }
          : e.value,
  };

  Object? _value(NovelFilterField f) => (_draft[f.key] as Map?)?['value'];
  void _set(NovelFilterField f, Object? v) => setState(() => _draft[f.key] = {'type': f.type, 'value': v});

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .8),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: EdgeInsets.fromLTRB(phone ? 18 : 26, 18, phone ? 18 : 26, 12),
            child: Row(children: [
              Expanded(
                child: ownText(phone ? tr('Filters') : tr('Filters · {title}', {'title': widget.title}), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(width: 10),
              PillButton(label: tr('Reset'), icon: Icons.restart_alt_rounded, onTap: () => setState(() => _draft = _copy(widget.defaults))),
              const SizedBox(width: 8),
              PillButton(label: tr('Apply'), icon: Icons.check_rounded, primary: true, onTap: () => Navigator.of(context).pop(_draft)),
            ]),
          ),
          Divider(height: 1, color: VyseColors.stroke),
          Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(phone ? 18 : 26, 16, phone ? 18 : 26, 24),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final f in widget.fields) ...[
                  ownText(f.label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: VyseColors.textSoft)),
                  const SizedBox(height: 8),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    if (f.type == 'Switch')
                      FilterChipPill(
                        label: _value(f) == true ? tr('On') : tr('Off'),
                        icon: _value(f) == true ? Icons.check_rounded : null,
                        selected: _value(f) == true,
                        onTap: () => _set(f, _value(f) != true),
                      )
                    else if (f.type == 'Checkbox' || f.type == 'XCheckbox')
                      for (final o in f.options)
                        FilterChipPill(
                          label: o.label,
                          selected: ((_value(f) as List?) ?? const []).contains(o.value),
                          onTap: () {
                            final cur = List<String>.from(((_value(f) as List?) ?? const []).cast<String>());
                            if (!cur.remove(o.value)) cur.add(o.value);
                            _set(f, cur);
                          },
                        )
                    else
                      for (final o in f.options) FilterChipPill(label: o.label, selected: '${_value(f) ?? ''}' == o.value, onTap: () => _set(f, o.value)),
                  ]),
                  const SizedBox(height: 18),
                ],
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Horizontal strip listing every enabled novel source in the selected language for direct picking.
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
      child: DpadRail(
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
      ),
    );
  }
}
