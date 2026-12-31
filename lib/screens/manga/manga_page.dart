import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../data/app_settings.dart';
import '../../data/books/local_ebook.dart';
import '../../data/manga/manga_library.dart';
import '../../data/manga/plugin_comics.dart';
import '../../data/manga/sites/manga_site.dart';
import '../../data/manga/sites/site_comics.dart';
import '../../data/manga/sites/site_list.dart';
import '../../data/merge/cross_source_merge.dart';
import '../../data/sources/addons.dart';
import '../../data/sources/plugins/js_plugins.dart' show PluginCatalog;
import '../../models/manga/manga.dart';
import '../../services/manga/manga_service.dart';
import '../../widgets/common.dart';
import '../../widgets/cover_deck.dart';
import 'manga_widgets.dart';
import '../../widgets/media_rows.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import 'manga_details_page.dart';
import 'manga_reader_page.dart';
import 'manga_sources_page.dart';
import '../../widgets/ambient.dart';

Future<void> openManga(
  BuildContext context,
  Manga m, {
  String? heroTag,
  List<Manga> alternates = const [],
}) => Navigator.of(context).push(
  ShellRoute(child: MangaDetailsPage(manga: m, heroTag: heroTag, initialMirrors: alternates)),
);

enum MangaMedium { all, manga, comics }

/// Manga tab: search, tag filters, Continue reading + Favorites shelves, then a slider for every
/// source (the built-in one, your comic plugins, every site of Sources), each one's latest; a
/// search there is a slider of each source's finds. With a [source] (a comic plugin), a [site]
/// (one of Sources) or [builtIn]: its lists (as the chips), its search, and the grid of the list
/// picked.
class MangaPage extends StatefulWidget {
  const MangaPage({super.key, this.initialTag, this.source, this.site, this.builtIn = false, this.initialQuery, this.medium = MangaMedium.all});

  /// Filter preset: all sources, manga only, or Western comics only.
  final MangaMedium medium;

  /// The built-in source on its own (its slider's See all): its tags and its endless grid.
  final bool builtIn;

  /// A test's own latest series.
  @visibleForTesting
  static Future<List<Manga>> Function()? debugLatest;

  /// Opens searching for this (a search slider's See all).
  final String? initialQuery;

  /// Opens pre-filtered (tapping a tag on a details page).
  final String? initialTag;

  /// One of your comic plugins (its shelf's See all), browsed on its own.
  final ComicSource? source;

  /// One of the manga sites (Sources), browsed on its own.
  final MangaSite? site;

  @override
  State<MangaPage> createState() => _MangaPageState();
}

class _MangaPageState extends State<MangaPage> {
  final _scroll = ScrollController();
  final _text = TextEditingController();
  Timer? _debounce;

  late MangaMedium _medium = widget.medium;
  late String? _tag = widget.initialTag;
  String? _genre;
  late String _query = widget.initialQuery?.trim() ?? '';
  final _items = <Manga>[];
  final _ids = <String>{};
  int _page = 1;
  int _generation = 0;
  bool _loading = false;
  bool _done = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    MangaFavorites.load();
    MangaSites.load();
    if (_query.isNotEmpty) _text.text = _query;
    _text.addListener(_onTyped);
    _scroll.addListener(() {
      if (!_home && _scroll.position.extentAfter < 900) _loadMore();
    });
    if (_home) {
      if (_query.isNotEmpty) _searchAll();
    } else {
      _loadMore();
    }
  }

  /// The Manga tab itself: every source's slider (none picked, no tag).
  bool get _home => widget.source == null && widget.site == null && !widget.builtIn && _tag == null;

  // ---- a search of every source: a slider of each one's finds, as they come ----

  final _found = <({_Provider p, List<Manga> items})>[];
  int _waiting = 0, _asked = 0, _searchGen = 0;

  Future<void> _searchAll() async {
    final gen = ++_searchGen;
    final q = _query;
    setState(() {
      _found.clear();
      _waiting = 0;
      _asked = 0;
    });
    final providers = [..._providers(context, searching: true)];
    // your comic plugins' searches too
    try {
      final plugins = await PluginComics.sources();
      for (final c in plugins) {
        if (c.search != null) providers.insert(providers.isEmpty ? 0 : 1, _Provider.plugin(c));
      }
    } catch (_) {}
    if (!mounted || gen != _searchGen) return;
    setState(() => _waiting = _asked = providers.length);
    var next = 0;
    Future<void> worker() async {
      while (next < providers.length) {
        final p = providers[next++];
        var l = const <Manga>[];
        try {
          l = await p.search!(q).timeout(const Duration(seconds: 30));
        } catch (_) {}
        if (!mounted || gen != _searchGen) return;
        setState(() {
          _waiting--;
          if (l.isNotEmpty) _found.add((p: p, items: l));
        });
      }
    }

    await Future.wait([for (var w = 0; w < 10; w++) worker()]);
  }

  @override
  void dispose() {
    _debounce?.cancel();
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
    if (q == _query) return;
    _query = q;
    if (_home) {
      if (_scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
      _query.isEmpty ? setState(() => _searchGen++) : _searchAll();
      return;
    }
    _restart();
  }

  void _pickTag(String? tag) {
    if (_query.isEmpty && tag == _tag) return;
    _tag = tag;
    _genre = null;
    if (_query.isNotEmpty) _text.clear();
    _query = '';
    _searchGen++;
    if (_home) {
      setState(() {});
      if (_scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
      return;
    }
    _restart();
  }

  void _pickGenre(String? genre) {
    if (_query.isEmpty && genre == _genre) return;
    _genre = genre;
    if (_query.isNotEmpty) _text.clear();
    _query = '';
    _restart();
  }

  void _restart() {
    _generation++;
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
    if (_loading || _done) return;
    final gen = _generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final s = widget.source;
      final site = widget.site;
      final batch = site != null
          ? (_query.isNotEmpty
                ? (site.searchable ? await SiteComics.search(site, _query, page: _page) : const <Manga>[])
                : await SiteComics.page(site, _siteList(site), page: _page))
          : s != null
          ? (_query.isNotEmpty
                ? (s.search == null ? const <Manga>[] : await PluginComics.page(s, s.search!, page: _page, search: _query))
                : await PluginComics.page(s, _list(s), page: _page, genre: _genre))
          : _query.isNotEmpty
          ? await mangaService.searchManga(_query, page: _page)
          : await mangaService.getManga(page: _page, tag: _tag);
      if (!mounted || gen != _generation) return;
      setState(() {
        final fresh = batch.where((m) => _ids.add(m.id)).toList();
        _items.addAll(fresh);
        _page++;
        _done = batch.isEmpty;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _openLocalCbz() async {
    String? path;
    try {
      if (!kIsWeb && Platform.isWindows) {
        path = await const MethodChannel('vyse/folders').invokeMethod<String>('pickFile', {'title': 'Open CBZ comic', 'kind': 'book'});
      } else if (!kIsWeb && Platform.isAndroid) {
        path = await const MethodChannel('vyse/files').invokeMethod<String>('pickBook');
      } else if (!kIsWeb && Platform.isLinux) {
        final r = await Process.run('zenity', ['--file-selection', '--title=Open CBZ comic', '--file-filter=Comic CBZ | *.cbz']);
        path = r.stdout.toString().trim();
      } else if (!kIsWeb && Platform.isMacOS) {
        final r = await Process.run('osascript', ['-e', 'POSIX path of (choose file of type {"cbz"})']);
        path = r.stdout.toString().trim();
      }
    } catch (_) {}
    if (!mounted) return;
    if (path == null || path.isEmpty) {
      final ctl = TextEditingController();
      path = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: VyseColors.surfaceHi,
          title: Text(tr('Open local CBZ')),
          content: TextField(controller: ctl, decoration: const InputDecoration(hintText: r'C:\Comics\volume1.cbz or /path/to/comic.cbz')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text.trim().replaceAll('"', '')), child: Text(tr('Open'))),
          ],
        ),
      );
      ctl.dispose();
    }
    if (!mounted || path == null || path.isEmpty) return;
    try {
      final opened = await LocalEbooks.openCbzFile(path);
      if (!mounted) return;
      await openReader(context, manga: opened.manga, chapters: opened.chapters, index: 0);
    } catch (e) {
      if (mounted) showToast(context, Text(tr("Couldn't open CBZ: {err}", {'err': '$e'})), icon: Icons.error_outline_rounded);
    }
  }

  /// A comic plugin's list on show: the chip picked ([_tag] holds its name), else its first.
  PluginCatalog _list(ComicSource s) => s.shelves.where((c) => c.name == _tag).firstOrNull ?? s.shelves.first;

  /// A site's list on show: the chip picked, else its first.
  String _siteList(MangaSite s) => s.lists.contains(_tag) ? _tag! : s.lists.first;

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
    final browsing = _query.isEmpty;
    final source = widget.source;
    final site = widget.site;
    // (a comic plugin's or a site's lists are its chips, the first picked to start with; no "All")
    final tags = site != null ? (site.lists.length > 1 ? site.lists : const <String>[]) : source != null ? [for (final c in source.shelves) c.name] : MangaService.availableTags;
    final all = source == null && site == null;
    final picked = site != null ? _siteList(site) : source != null ? _list(source).name : _tag;
    final activeShelf = source == null || source.shelves.isEmpty ? null : _list(source);
    final genres = activeShelf?.genres ?? const <String>[];

    return ColoredBox(
      color: Ambient.base(context),
      child: Stack(children: [
        const PositionedDirectional(top: -220, end: -160, child: PageGlow()),
        PageScrollbar(
          controller: _scroll,
          child: CustomScrollView(controller: _scroll, slivers: [
            SliverPadding(
              padding: EdgeInsetsDirectional.fromSTEB(inset, top, right, 18),
              sliver: SliverToBoxAdapter(
                child: SectionHeader(
                  title: site?.name ?? source?.name ?? _tag ?? (widget.builtIn ? _builtInName : tr(_medium == MangaMedium.comics ? 'Comics' : 'Manga')),
                  subtitle: site != null
                      ? '${languageName(site.lang)} · ${site.id}'
                      : widget.builtIn && _tag == null
                      ? tr('Built in · weebcentral.com')
                      : source != null
                      ? tr('From {name}', {'name': source.addon.name})
                      : _tag == null
                      ? tr(_medium == MangaMedium.comics ? 'Western comics, graphic novels & CBZ archives' : 'Read series, one chapter at a time')
                      : tr('Manga tagged {tag}', {'tag': _tag}),
                  trailing: _home
                      ? PillButton(
                          label: tr('Sources'),
                          icon: Icons.travel_explore_rounded,
                          onTap: () => openMangaSources(context, comicsOnly: _medium == MangaMedium.comics),
                        )
                      : site != null
                      ? ValueListenableBuilder<List<String>>(
                          valueListenable: MangaSites.pinned,
                          builder: (context, pinned, _) => PillButton(
                            label: pinned.contains(site.id) ? tr('Pinned') : tr('Pin'),
                            icon: pinned.contains(site.id) ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                            onTap: () => MangaSites.togglePin(site),
                          ),
                        )
                      : null,
                ),
              ),
            ),
            if (site != null ? site.searchable : (source == null || source.search != null))
            SliverPadding(
              padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, Layout.isShort(context) ? 8 : 14),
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
                        hint: tr(_medium == MangaMedium.comics ? 'Search comics' : 'Search manga'),
                        busy: _home ? _waiting > 0 && _found.isEmpty : _loading && !browsing && _items.isEmpty,
                        onSubmit: _search,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (_home)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(inset, 0, right, Layout.isShort(context) ? 8 : 12),
                sliver: SliverToBoxAdapter(
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    PillButton(label: tr('Open CBZ'), icon: Icons.folder_zip_outlined, onTap: _openLocalCbz),
                    if (widget.medium == MangaMedium.all) ...[
                      FilterChipPill(
                        label: tr('All'),
                        selected: _medium == MangaMedium.all,
                        onTap: () => setState(() {
                          _medium = MangaMedium.all;
                          if (!browsing) _searchAll();
                        }),
                      ),
                      FilterChipPill(
                        label: tr('Manga'),
                        selected: _medium == MangaMedium.manga,
                        onTap: () => setState(() {
                          _medium = MangaMedium.manga;
                          if (!browsing) _searchAll();
                        }),
                      ),
                      FilterChipPill(
                        label: tr('Comics'),
                        selected: _medium == MangaMedium.comics,
                        onTap: () => setState(() {
                          _medium = MangaMedium.comics;
                          if (!browsing) _searchAll();
                        }),
                      ),
                    ],
                  ]),
                ),
              ),
            if (tags.isNotEmpty)
              SliverToBoxAdapter(
                child: QuickPicks(
                  padding: EdgeInsetsDirectional.only(start: inset, end: right),
                  options: [if (all) widget.builtIn ? 'All' : 'Everything', ...tags],
                  isOn: (t) => browsing && (tags.contains(t) ? picked == t : _tag == null),
                  onPick: (t) => _pickTag(tags.contains(t) ? t : null),
                ),
              ),
            if (genres.isNotEmpty) ...[
              const SliverToBoxAdapter(child: SizedBox(height: 10)),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 34,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: EdgeInsetsDirectional.only(start: inset, end: right),
                    itemCount: genres.length + (activeShelf?.genreRequired == true ? 0 : 1),
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (_, i) {
                      final req = activeShelf?.genreRequired == true;
                      if (!req && i == 0) {
                        return FilterChipPill(label: tr('All genres'), selected: _genre == null && browsing, onTap: () => _pickGenre(null));
                      }
                      final g = genres[i - (req ? 0 : 1)];
                      final sel = browsing && (_genre == g || (req && _genre == null && i == 0));
                      return FilterChipPill(label: tr(g), selected: sel, onTap: () => _pickGenre(g));
                    },
                  ),
                ),
              ),
            ],
            SliverToBoxAdapter(child: SizedBox(height: Layout.isShort(context) ? 12 : 26)),
            if (_home && browsing) ...[
              SliverToBoxAdapter(
                child: FutureBuilder<List<DeckItem>>(
                  future: _deck,
                  builder: (context, snap) => snap.hasData && snap.data!.length < 2 || snap.hasError
                      ? const SizedBox(width: double.infinity)
                      : Padding(
                          padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, Layout.isShort(context) ? 16 : (phone ? 30 : 42)),
                          child: CoverDeck(items: snap.data ?? const []),
                        ),
                ),
              ),
              SliverToBoxAdapter(child: _ContinueShelf(coverW: coverW)),
              SliverToBoxAdapter(child: _FavoritesShelf(coverW: coverW)),
              // every source's latest, one slider each, built as you reach it
              ..._providerSliders(context, coverW),
              SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
            ] else if (_home) ...[
              if (_found.isNotEmpty)
                SliverToBoxAdapter(child: _mergedSearchShelf(coverW)),
              SliverList.builder(
                itemCount: _found.length,
                itemBuilder: (context, i) => _providerShelf(context, _found[i].p, coverW, found: _found[i].items),
              ),
              SliverToBoxAdapter(child: _searchFooter()),
              SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
            ] else if (source != null || site != null || widget.builtIn && _tag == null)
              SliverToBoxAdapter(child: ShelfHeader(title: browsing ? picked ?? tr('Browse') : tr('Results for "{query}"', {'query': _query})))
            else
              SliverToBoxAdapter(child: ShelfHeader(title: browsing ? tr('Browse') : tr('Results for "{query}"', {'query': _query}))),
            if (!_home) ...[
              SliverPadding(
                padding: EdgeInsetsDirectional.fromSTEB(inset, 4, right, 0),
                sliver: _grid(coverW),
              ),
              SliverToBoxAdapter(child: _footer()),
              SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
            ],
          ]),
        ),
      ]),
    );
  }

  static const _builtInName = 'WeebCentral';

  /// The built-in source's latest, asked once for the deck and for its slider.
  static Future<List<Manga>>? _newest;
  static Future<List<Manga>> _latest() => _newest ??= (MangaPage.debugLatest?.call() ?? mangaService.getManga(page: 1)).catchError((Object e) {
    _newest = null;
    throw e;
  });

  /// What the tab opens with: what you are reading, then the latest.
  late final Future<List<DeckItem>> _deck = () async {
    final reading = await MangaHistory.load();
    var latest = const <Manga>[];
    if (!AppSettings.userSourcesOnly.value) {
      try {
        latest = await _latest();
      } catch (_) {}
    }
    final seen = <String>{};
    DeckItem item(Manga m, {String? kicker, String? meta, required String action, required VoidCallback open}) {
      MangaSites.noteSeries(m); // (its cover may want its site's Referer)
      return DeckItem(
        id: m.id,
        title: m.title,
        cover: m.cover,
        kicker: kicker,
        meta: meta ?? [m.type, m.year].nonNulls.where((s) => s.isNotEmpty).join('  ·  '),
        action: action,
        icon: Icons.menu_book_rounded,
        fallback: Icons.menu_book_rounded,
        onOpen: open,
      );
    }

    return [
      for (final p in reading.take(3))
        if (seen.add(p.manga.id))
          item(p.manga, kicker: tr('Continue reading'), meta: p.chapterLabel != null ? shownChapter(p.chapterLabel!) : tr('Chapter {n}', {'n': p.chapterIndex + 1}), action: tr('Read on'), open: () => resumeReading(context, p)),
      for (final m in latest)
        if (seen.add(m.id)) item(m, kicker: tr('Just updated'), action: tr('See it'), open: () => openManga(context, m)),
    ].take(CoverDeck.most).toList();
  }();

  /// Every source, the order its sliders go in: the built-in one, your pinned sites, then the
  /// rest, English first, then each language (most sites first); 18+ ones only when shown.
  List<_Provider> _providers(BuildContext context, {bool searching = false}) {
    if (AppSettings.userSourcesOnly.value) return const [];
    final adult = MangaSites.adult.value;
    final pinned = MangaSites.pinned.value;
    final activeSites = MangaSites.active;
    final langs = activeSites.map((l) => l.lang.split('-').first).toSet().toList();
    final at = {for (final (i, s) in activeSites.indexed) s.id: i};
    int rank(MangaSite s) {
      final p = pinned.indexOf(s.id);
      if (p >= 0) return p;
      final l = s.lang.split('-').first;
      return 1000 + (l == 'en' ? 0 : 1 + langs.indexOf(l)) * 1000 + at[s.id]!;
    }

    final pinnedSet = pinned.toSet();
    final sites = [
      for (final s in activeSites)
        if ((adult || !s.nsfw) &&
            (!searching || s.searchable) &&
            (searching || pinnedSet.contains(s.id) || (_medium == MangaMedium.comics && s.comic)) &&
            switch (_medium) {
              MangaMedium.all => true,
              MangaMedium.manga => !s.comic,
              MangaMedium.comics => s.comic,
            })
          s,
    ]..sort((a, b) => rank(a) - rank(b));
    return [
      if (_medium != MangaMedium.comics)
        _Provider(
          key: 'builtin',
          name: _builtInName,
          list: tr('Latest'),
          latest: _latest,
          search: (q) => mangaService.searchManga(q, page: 1),
          open: (q) => MangaPage(builtIn: true, initialQuery: q),
        ),
      for (final s in sites) _Provider.site(s),
    ];
  }

  List<Widget> _providerSliders(BuildContext context, double coverW) => [
        if (_medium != MangaMedium.comics)
          SliverToBoxAdapter(
            child: ValueListenableBuilder<bool>(
              valueListenable: AppSettings.userSourcesOnly,
              builder: (context, userOnly, _) {
                if (userOnly) return const SizedBox.shrink();
                final all = _providers(context);
                if (all.isEmpty) return const SizedBox.shrink();
                return _providerShelf(context, all.first, coverW);
              },
            ),
          ),
        SliverToBoxAdapter(child: _PluginShelves(coverW: coverW)),
        ListenableBuilder(
          listenable: Listenable.merge([MangaSites.pinned, MangaSites.adult, AppSettings.userSourcesOnly]),
          builder: (context, _) {
            final all = _providers(context);
            final rest = _medium == MangaMedium.comics ? all : (all.length > 1 ? all.skip(1).toList() : const <_Provider>[]);
            return SliverList.builder(itemCount: rest.length, itemBuilder: (context, i) => _providerShelf(context, rest[i], coverW));
          },
        ),
      ];

  /// [p]'s slider: its first list, or what a search [found]; ending in a card that opens it.
  Widget _providerShelf(BuildContext context, _Provider p, double coverW, {List<Manga>? found}) => Shelf<Object>(
        key: ValueKey('provider/${p.key}/${found == null ? '' : '$_searchGen/$_query'}'),
        title: found == null ? '${p.name} · ${tr(p.list)}' : tr('Results from {name}', {'name': p.name}),
        hideOnError: true,
        load: () async {
          final l = found ?? await p.latest();
          return l.isEmpty ? const <Object>[] : <Object>[...l.take(19), p];
        },
        itemWidth: coverW,
        itemHeight: coverW * 1.5 + 38,
        itemBuilder: (context, item, _) => switch (item) {
          final Manga m => MangaCard(
            manga: m,
            heroTag: 'manga/${p.key}/${m.id}',
            onTap: () => openManga(context, m, heroTag: 'manga/${p.key}/${m.id}'),
          ),
          _ => _SeeAll(open: () => p.open(found == null ? null : _query), width: coverW, height: coverW * 1.5),
        },
      );

  Widget _mergedSearchShelf(double coverW) {
    final merged = mergeByTitle<Manga>(
      items: [for (final r in _found) ...r.items],
      titleOf: (m) => m.title,
      idOf: (m) => m.id,
      coverOf: (m) => m.coverNormal ?? m.coverSmall ?? '',
      sourceKeyOf: mangaSourceKey,
    )..sort((a, b) => b.sourceCount.compareTo(a.sourceCount));
    if (merged.isEmpty) return const SizedBox.shrink();
    return Shelf<MergedGroup<Manga>>(
      key: ValueKey('manga/merged/$_query/${merged.length}/${_found.length}'),
      title: tr('Merged Matches'),
      load: () async => merged,
      itemWidth: coverW,
      itemHeight: coverW * 1.5 + 38,
      itemBuilder: (context, grp, i) {
        final m = grp.primary;
        final srcName = mangaSourceName(m);
        return MangaCard(
          manga: m,
          heroTag: 'manga/merged/${m.id}/$i',
          caption: grp.alternates.isEmpty ? srcName : '$srcName +${grp.alternates.length}',
          sourceBadge: grp.sourceCount > 1 ? trn(grp.sourceCount, '{n} sources', '{n} sources') : null,
          onTap: () => openManga(context, m, heroTag: 'manga/merged/${m.id}/$i', alternates: grp.alternates),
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
    if (_found.isEmpty && _asked > 0) {
      return EmptyState(icon: Icons.search_off_rounded, title: tr('No results for "{query}"', {'query': _query}), body: tr('None of the {asked} sources has it. Try another title.', {'asked': _asked}));
    }
    return const SizedBox(height: 12);
  }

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
    return captionedGrid(
      maxWidth: coverW,
      aspect: 1.5,
      caption: 40,
      itemCount: _items.length,
      itemBuilder: (context, i) {
        final m = _items[i];
        final tag = 'manga/grid/${m.id}';
        return FadeSlideIn(
          key: ValueKey(m.id),
          delay: Duration(milliseconds: 25 * (i % 12)),
          offset: 10,
          child: MangaCard(manga: m, heroTag: tag, onTap: () => openManga(context, m, heroTag: tag)),
        );
      },
    );
  }

  Widget _footer() {
    if (_error != null) {
      return EmptyState(
        icon: Icons.wifi_off_rounded,
        title: tr("Couldn't load manga"),
        body: tr('Check your connection and try again.'),
        action: (tr('Retry'), _loadMore),
      );
    }
    if (_done && _items.isEmpty) {
      return EmptyState(
        icon: Icons.search_off_rounded,
        title: _query.isEmpty ? tr('Nothing here yet') : tr('No results for "{query}"', {'query': _query}),
        body: tr('Try a different title or tag.'),
      );
    }
    if (_loading && _items.isNotEmpty) {
      return Padding(
        padding: EdgeInsets.all(28),
        child: Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: VyseColors.accent))),
      );
    }
    return const SizedBox(height: 12);
  }
}

class _ContinueShelf extends StatelessWidget {
  const _ContinueShelf({required this.coverW});
  final double coverW;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: MangaHistory.revision,
        builder: (context, rev, _) => FutureBuilder<List<MangaProgress>>(
          key: ValueKey(rev),
          future: MangaHistory.load(),
          builder: (context, snap) {
            final rows = snap.data ?? const <MangaProgress>[];
            if (rows.isEmpty) return const SizedBox.shrink();
            return Shelf<MangaProgress>(
              key: ValueKey('continue/$rev'),
              title: tr('Continue reading'),
              load: () async => rows,
              itemWidth: coverW,
              itemHeight: coverW * 1.5 + 38,
              itemBuilder: (context, p, _) {
                final tag = 'manga/continue/${p.manga.id}';
                return MangaCard(
                  manga: p.manga,
                  heroTag: tag,
                  caption: p.chapterLabel != null ? shownChapter(p.chapterLabel!) : tr('Chapter {n}', {'n': p.chapterIndex + 1}),
                  onTap: () => resumeReading(context, p),
                  onRemove: () => MangaHistory.remove(p.manga),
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
  Widget build(BuildContext context) => ValueListenableBuilder<List<Manga>>(
        valueListenable: MangaFavorites.items,
        builder: (context, favs, _) {
          if (favs.isEmpty) return const SizedBox.shrink();
          return Shelf<Object>(
            key: ValueKey('favs/${favs.length}/${favs.first.id}'),
            title: tr('Favorites'),
            load: () async => <Object>[...favs.take(19), const _FavoritesSeeAll()],
            itemWidth: coverW,
            itemHeight: coverW * 1.5 + 38,
            maxItems: 20,
            itemBuilder: (context, item, _) => switch (item) {
              final Manga m => MangaCard(
                manga: m,
                heroTag: 'manga/favs/${m.id}',
                onTap: () => openManga(context, m, heroTag: 'manga/favs/${m.id}'),
              ),
              _ => _SeeAll(open: () => const _AllMangaFavoritesPage(), width: coverW, height: coverW * 1.5),
            },
          );
        },
      );
}

class _FavoritesSeeAll {
  const _FavoritesSeeAll();
}

/// Full grid view of all saved manga favorites with instant filtering.
class _AllMangaFavoritesPage extends StatefulWidget {
  const _AllMangaFavoritesPage();

  @override
  State<_AllMangaFavoritesPage> createState() => _AllMangaFavoritesPageState();
}

class _AllMangaFavoritesPageState extends State<_AllMangaFavoritesPage> {
  final _scroll = ScrollController();
  final _search = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    _search.addListener(() {
      final q = _search.text.trim().toLowerCase();
      if (q != _query && mounted) setState(() => _query = q);
    });
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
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
    return ColoredBox(
      color: VyseColors.bg,
      child: PageScrollbar(
        controller: _scroll,
        child: ValueListenableBuilder<List<Manga>>(
          valueListenable: MangaFavorites.items,
          builder: (context, favs, _) {
            final shown = _query.isEmpty
                ? favs
                : [for (final m in favs) if (m.title.toLowerCase().contains(_query)) m];
            return CustomScrollView(
              controller: _scroll,
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(inset, top, right, 18),
                  sliver: SliverToBoxAdapter(
                    child: SectionHeader(
                      title: tr('Manga Favorites'),
                      subtitle: trn(favs.length, '{n} saved', '{n} saved'),
                    ),
                  ),
                ),
                if (favs.isNotEmpty)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(inset, 0, right, 16),
                    sliver: SliverToBoxAdapter(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 420),
                          child: VyseSearchField(controller: _search, hint: tr('Search favorites'), height: 42),
                        ),
                      ),
                    ),
                  ),
                if (shown.isEmpty)
                  SliverToBoxAdapter(
                    child: EmptyState(
                      icon: Icons.bookmark_border_rounded,
                      title: _query.isEmpty ? tr('No favorites yet') : tr('No favorite matching "{q}"', {'q': _query}),
                      body: _query.isEmpty ? tr('Bookmark a manga to keep it here.') : tr('Try another title.'),
                    ),
                  )
                else
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(inset, 0, right, 0),
                    sliver: captionedGrid(
                      maxWidth: coverW,
                      aspect: 1.5,
                      caption: 40,
                      itemCount: shown.length,
                      itemBuilder: (context, i) {
                        final m = shown[i];
                        final tag = 'manga/allfavs/${m.id}';
                        return MangaCard(
                          manga: m,
                          heroTag: tag,
                          caption: mangaSourceName(m),
                          onTap: () => openManga(context, m, heroTag: tag),
                        );
                      },
                    ),
                  ),
                SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Your comic plugins on the Manga page: a shelf of each one's first list, ending in a card that
/// opens all of its lists. A plugin that finds nothing, or fails, isn't shown. (A search asks
/// them with every other source.)
class _PluginShelves extends StatelessWidget {
  const _PluginShelves({required this.coverW});
  final double coverW;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([Addons.list, MangaSites.adult]),
    builder: (context, _) {
      final addons = Addons.list.value;
      final showAdult = MangaSites.adult.value;
      return FutureBuilder<List<ComicSource>>(
        // (asked again when your addons change: a repository added, a plugin turned off)
        key: ValueKey(Object.hashAll([showAdult, for (final a in addons) if (a.plugins) '${a.manifestUrl}${a.enabled}${a.comicsOff.join(',')}|${a.pluginsOff.join(',')}|${a.adultOn.join(',')}'])),
        future: PluginComics.sources(),
        builder: (context, snap) {
          final sources = [
            for (final s in snap.data ?? const <ComicSource>[])
              if (s.shelves.isNotEmpty &&
                  (showAdult || (!s.plugin.isAdult && !s.addon.isAdult && !s.plugin.catalogs.any((c) => Addons.isAdultRepo('${c.type} ${c.name}')))))
                s,
          ];
          if (sources.isEmpty) return const SizedBox.shrink();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final s in sources)
                Shelf<Object>(
                  key: ValueKey('comics/${s.key}'),
                  title: '${s.name} · ${s.shelves.first.name}',
                  hideOnError: true,
                  load: () async {
                    final l = await PluginComics.page(s, s.shelves.first);
                    return l.isEmpty ? const <Object>[] : <Object>[...l.take(19), s];
                  },
                  itemWidth: coverW,
                  itemHeight: coverW * 1.5 + 38,
                  itemBuilder: (context, item, _) => switch (item) {
                    final Manga m => MangaCard(
                      manga: m,
                      heroTag: 'manga/plugin/${s.key}/${m.id}',
                      onTap: () => openManga(context, m, heroTag: 'manga/plugin/${s.key}/${m.id}'),
                    ),
                    _ => _SeeAll(open: () => MangaPage(source: s), width: coverW, height: coverW * 1.5),
                  },
                ),
            ],
          );
        },
      );
    },
  );
}

/// The end of a site's or comic plugin's shelf: all of its lists, on a page of its own.
class _SeeAll extends StatelessWidget {
  const _SeeAll({required this.open, required this.width, required this.height});
  final Widget Function() open;
  final double width, height;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(
        width: width,
        height: height,
        child: OutlineCard(
          label: tr('See all'),
          onTap: () => Navigator.of(context).push(ShellRoute(child: open())),
          builder: (hovered) => ColoredBox(
            color: hovered ? VyseColors.surfaceHi : const Color(0xFF0D0D0F),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.arrow_forward_rounded, size: 26, color: hovered ? VyseColors.text : VyseColors.textDim),
                const SizedBox(height: 8),
                Text(tr('See all'), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: hovered ? VyseColors.text : VyseColors.textDim)),
              ],
            ),
          ),
        ),
      ),
    ],
  );
}

/// A source with a slider on the Manga page: the built-in one, a comic plugin, a site.
class _Provider {
  const _Provider({required this.key, required this.name, required this.list, required this.latest, this.search, required this.open});

  factory _Provider.site(MangaSite s) => _Provider(
        key: 'site/${s.id}',
        name: s.name,
        list: s.lists.first,
        latest: () => SiteComics.page(s, s.lists.first),
        search: s.searchable ? (q) => SiteComics.search(s, q) : null,
        open: (q) => MangaPage(site: s, initialQuery: q),
      );

  factory _Provider.plugin(ComicSource c) => _Provider(
        key: 'plugin/${c.key}',
        name: c.name,
        list: c.shelves.isEmpty ? 'Latest' : c.shelves.first.name,
        latest: () => c.shelves.isEmpty ? Future.value(const <Manga>[]) : PluginComics.page(c, c.shelves.first),
        search: c.search == null ? null : (q) => PluginComics.page(c, c.search!, search: q),
        open: (q) => MangaPage(source: c, initialQuery: q),
      );

  final String key, name;

  /// The list its slider shows.
  final String list;
  final Future<List<Manga>> Function() latest;
  final Future<List<Manga>> Function(String query)? search;

  /// Its own page (searching for a query, from a search's slider).
  final Widget Function(String? query) open;
}
