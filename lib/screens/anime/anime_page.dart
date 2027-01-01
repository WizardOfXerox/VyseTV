import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/anime/anilist.dart';
import '../../data/anime/anime_dubs.dart';
import '../../data/app_settings.dart';
import '../../data/catalog/discover.dart';
import '../../data/catalog/meta_addons.dart';
import '../../data/sources/addons.dart';
import '../../dpad/dpad_root.dart' show backBindings;
import '../../widgets/dub_widgets.dart';
import '../../widgets/browse_bar.dart';
import '../../widgets/common.dart';
import '../../widgets/dialogs/section_extensions_dialog.dart';
import '../../widgets/cover_deck.dart';
import '../../widgets/voice_search.dart';
import '../../widgets/media_rows.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart' show NetImage, GenreChip, GenreLegend;
import '../details/details_page.dart' show openAnime, animeColor, airsIn;
import '../discover/discover_page.dart' show CatalogBar, DiscoverCatalogGroup;
import '../home/addon_home.dart' show CatalogShelf, afterBuild;
import '../../core/look.dart';
import '../../widgets/ambient.dart';
import '../../widgets/liquid.dart';

/// The Anime tab: AniList's catalogue with search and every filter AniList's own browse page has.
class AnimePage extends StatefulWidget {
  const AnimePage({super.key, this.title = 'Anime', this.initial = const AnimeQuery()});
  final String title;
  final AnimeQuery initial;

  @override
  State<AnimePage> createState() => _AnimePageState();
}

class _AnimePageState extends State<AnimePage> {
  late var _q = widget.initial;
  final _items = <Anime>[];
  final _ids = <int>{};
  var _page = 0;
  var _hasMore = true;
  var _total = 0;
  var _loading = false;
  var _reloading = false; // new filters on their way while the old results stay up
  Object? _error;
  var _generation = 0; // each new result set; pages from an older one are dropped
  Timer? _debounce;
  var _searching = false; // the search box is open
  final _changed = ValueNotifier<int>(0); // the filter drawer follows the page through this
  final _scroll = ScrollController();
  final _filterScroll = ScrollController();
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  DiscoverController? _ext;
  late bool _allTab = widget.initial.activeFilters == 0 && widget.initial.search.trim().isEmpty;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.hasClients && _scroll.position.extentAfter < 1000) {
        if (_ext?.catalog != null) {
          _ext!.loadMore();
        } else {
          _fills = 0;
          _more();
        }
      }
    });
    // AniList names streaming services; its filter takes their ids
    AniList.streamingSites().then((sites) {
      for (final s in sites) {
        AnimeQuery.streamingIds[s.name] = s.ids;
      }
    }, onError: (Object _) {});
    AniList.tags().then((tags) => _adultTags.addAll([for (final t in tags) if (t.adult) t.name]), onError: (Object _) {});
    AppSettings.animeAdult.addListener(_adultChanged);
    Addons.list.addListener(_addonsChanged);
    AppSettings.showAdultHomeCatalogs.addListener(_addonsChanged);
    unawaited(AnimeDubs.load());
    _load();
  }

  /// Adult tags, so they can come off the query when the 18+ switch goes off.
  static final _adultTags = <String>{};

  /// What goes to AniList: never anything adult while the switch is off.
  AnimeQuery get _sent => AppSettings.animeAdult.value ? _q : _q.withoutAdult(_adultTags);

  // switched off (here or on another device): take adult titles, extensions, and tags out
  void _adultChanged() {
    if (!AppSettings.animeAdult.value) {
      _apply(_q.withoutAdult(_adultTags));
      final cur = _ext?.catalog;
      if (cur != null && !_allowedCatalog(cur)) {
        _browseExtension(null, all: _animeCatalogs.isNotEmpty);
        return;
      }
    }
    if (mounted) setState(() {});
  }

  void _addonsChanged() {
    if (!mounted || afterBuild(_addonsChanged)) return;
    if (_ext?.catalog != null && !_animeCatalogs.contains(_ext!.catalog)) {
      _browseExtension(null, all: _animeCatalogs.isNotEmpty);
      return;
    }
    setState(() {});
  }

  bool _allowedCatalog(CatalogRef r) =>
      AppSettings.showAdultHomeCatalogs.value ||
      AppSettings.animeAdult.value ||
      (!r.catalog.isAdult && (r.addon.plugins || !r.addon.isAdult));

  List<CatalogRef> get _animeCatalogs => [
    for (final r in MetaAddons.catalogs)
      if (r.catalog.browsable && Addons.isAnimeCatalog(r.addon, r.catalog) && _allowedCatalog(r)) r,
  ];

  bool _allowedOnAllShelf(CatalogRef r) => _allowedCatalog(r);

  List<CatalogRef> get _shelfCatalogs => [
    for (final r in _animeCatalogs)
      if (_allowedOnAllShelf(r)) r,
  ];

  List<({String label, CatalogRef ref})> _searchShelves(List<DiscoverCatalogGroup> groups) {
    final out = <({String label, CatalogRef ref})>[];
    for (final g in groups) {
      final hit = g.feeds.where((f) => f.ref.catalog.search && _allowedOnAllShelf(f.ref)).firstOrNull;
      if (hit != null) out.add((label: g.label, ref: hit.ref));
    }
    return out;
  }

  DiscoverCatalogGroup? _extGroupFor(CatalogRef? cat, List<DiscoverCatalogGroup> groups) {
    if (cat == null) return null;
    for (final g in groups) {
      if (g.contains(cat)) return g;
    }
    return null;
  }

  void _onExtChanged() {
    if (mounted) setState(() {});
  }

  void _browseExtension(CatalogRef? ref, {bool all = false}) {
    if (ref == null) {
      _allTab = all;
      _ext?.removeListener(_onExtChanged);
      _ext?.dispose();
      _ext = null;
      if (_searching) _search.clear();
      if (_q.search.isNotEmpty) _q = _q.copyWith(search: '');
      if (mounted) setState(() {});
      return;
    }
    _allTab = false;
    _search.clear();
    if (_q.search.isNotEmpty) _q = _q.copyWith(search: '');
    final genre = ref.catalog.genreRequired ? ref.catalog.genres.firstOrNull : null;
    if (_ext == null) {
      _ext = DiscoverController(const DiscoverQuery(), ref, genre)..addListener(_onExtChanged);
    } else {
      _ext!.setSearch('');
      _ext!.browse(ref, genre: genre);
    }
    if (mounted) setState(() {});
    if (_scroll.hasClients && _scroll.offset > 0) {
      _scroll.animateTo(0, duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
    }
  }

  @override
  void dispose() {
    _ext?.removeListener(_onExtChanged);
    _ext?.dispose();
    AppSettings.showAdultHomeCatalogs.removeListener(_addonsChanged);
    Addons.list.removeListener(_addonsChanged);
    AppSettings.animeAdult.removeListener(_adultChanged);
    _debounce?.cancel();
    _changed.dispose();
    _scroll.dispose();
    _filterScroll.dispose();
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _notify() {
    if (mounted) setState(() {});
    _changed.value++;
  }

  // With more any-of genres than AniList is asked a page each for, the any-ofs are checked here
  // (genrePlan) and a page can come back too short to scroll, so nothing would ask for more:
  // the next page comes by itself, a few at most.
  var _fills = 0;
  void _fill() {
    if (_loading || !_hasMore || _error != null || _fills >= 4) return;
    if (!_sent.genrePlan.check && _items.isNotEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _loading || !_scroll.hasClients || _scroll.position.extentAfter >= 1000) return;
      _fills++;
      _more();
    });
  }

  Future<void> _load() async {
    final gen = ++_generation;
    _fills = 0;
    _loading = true;
    _reloading = _items.isNotEmpty;
    _error = null;
    _notify();
    try {
      final r = await AniList.browse(_sent);
      if (!mounted || gen != _generation) return;
      _items
        ..clear()
        ..addAll(r.items);
      _ids
        ..clear()
        ..addAll(r.items.map((a) => a.id));
      _page = 1;
      _hasMore = r.hasMore;
      _total = r.total;
    } catch (e) {
      if (!mounted || gen != _generation) return;
      _error = e;
    }
    _loading = _reloading = false;
    _notify();
    _fill();
  }

  Future<void> _more() async {
    if (_loading || !_hasMore || _error != null || _items.isEmpty) return;
    final gen = _generation;
    _loading = true;
    _notify();
    try {
      final r = await AniList.browse(_sent, page: _page + 1);
      if (!mounted || gen != _generation) return;
      var added = 0;
      for (final a in r.items) {
        if (_ids.add(a.id)) {
          _items.add(a);
          added++;
        }
      }
      _page++;
      _hasMore = r.hasMore && (added > 0 || (_sent.genrePlan.check && r.items.isNotEmpty));
    } catch (e) {
      if (!mounted || gen != _generation) return;
      _error = e;
    }
    _loading = false;
    _notify();
    _fill();
  }

  void _retry() {
    if (_items.isEmpty) {
      _load();
    } else {
      _error = null;
      _more();
    }
  }

  void _apply(AnimeQuery q, {bool debounce = false}) {
    _q = q;
    _notify();
    _debounce?.cancel();
    if (debounce) {
      _debounce = Timer(const Duration(milliseconds: 450), _load);
    } else {
      _load();
    }
    if (_scroll.hasClients && _scroll.offset > 0) {
      _scroll.animateTo(0, duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
    }
  }

  void _toggleSearch() {
    if (_searching) {
      _closeSearch();
    } else {
      setState(() => _searching = true);
      WidgetsBinding.instance.addPostFrameCallback((_) => _searchFocus.requestFocus());
    }
  }

  void _closeSearch() {
    final had = _search.text.isNotEmpty;
    _search.clear();
    setState(() => _searching = false);
    if (had) {
      if (_ext?.catalog != null) {
        _ext!.setSearch('');
      } else {
        _apply(_q.copyWith(search: ''));
      }
    }
  }

  Widget _showButton(BuildContext context, VoidCallback close, {double radius = 23}) => ValueListenableBuilder<int>(
        valueListenable: _changed,
        builder: (context, _, _) => Pressable(
          onTap: close,
          builder: (context, hovered, pressed) => Squish(
            scale: pressed ? .97 : 1,
            duration: const Duration(milliseconds: 120),
            child: Container(
              height: 46,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: hovered ? Colors.white : const Color(0xFFF1F1F5), borderRadius: BorderRadius.circular(radius)),
              child: _loading && (_reloading || _items.isEmpty)
                  ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                  : Text(tr('Show {countLabel}', {'countLabel': _countLabel(_total)}), style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w700, fontSize: 14)),
            ),
          ),
        ),
      );

  /// Desktop: a panel that slides in from the right, the results staying in view beside it.
  void _openFilterDrawer() {
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: tr('Filters'),
      barrierColor: Colors.black.withValues(alpha: .45),
      transitionDuration: const Duration(milliseconds: 340),
      transitionBuilder: (_, a, _, child) => SlideTransition(
        position: Tween(begin: Offset(onward, 0), end: Offset.zero).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
        child: child,
      ),
      pageBuilder: (panel, _, _) => Align(
        alignment: AlignmentDirectional.centerEnd,
        child: Material(
          color: VyseColors.surface,
          child: Container(
            width: 420,
            decoration: Look.box(color: Look.fill),
            child: Column(children: [
              Padding(
                padding: EdgeInsetsDirectional.fromSTEB(24, Layout.topChrome(context) + 8, 12, 4),
                child: ValueListenableBuilder<int>(
                  valueListenable: _changed,
                  builder: (context, _, _) => Row(children: [
                    Icon(Icons.tune_rounded, size: 20, color: VyseColors.accent),
                    const SizedBox(width: 10),
                    Expanded(child: Text(tr('Filters'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800))),
                    if (_q.activeFilters > 0) TextButton(onPressed: () => _apply(_q.cleared()), child: Text(tr('Clear all'))),
                    IconButton(onPressed: () => Navigator.pop(panel), icon: Icon(Icons.close_rounded, color: VyseColors.textDim)),
                  ]),
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  controller: _filterScroll,
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                  child: ValueListenableBuilder<int>(
                    valueListenable: _changed,
                    builder: (context, _, _) => _AnimeFilters(query: _q, onChanged: _apply),
                  ),
                ),
              ),
              Padding(padding: const EdgeInsets.fromLTRB(24, 8, 24, 20), child: _showButton(context, () => Navigator.pop(panel))),
            ]),
          ),
        ),
      ),
    );
  }

  void _openFilterSheet() {
    showVyseSheet<void>(
      context: context,
      useRootNavigator: true, // over the navbar: inside the section the bar covers its Show button
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: .6),
      builder: (sheet) => DraggableScrollableSheet(
        initialChildSize: .86,
        minChildSize: .5,
        maxChildSize: .95,
        builder: (context, sc) => Container(
          decoration: BoxDecoration(
            color: VyseColors.surface,
            borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
          ),
          child: Column(children: [
            Expanded(
              child: ListView(controller: sc, padding: const EdgeInsets.fromLTRB(18, 10, 18, 18), children: [
                Center(
                  child: Container(width: 38, height: 4, decoration: BoxDecoration(color: VyseColors.strokeHi, borderRadius: BorderRadius.circular(2))),
                ),
                ValueListenableBuilder<int>(
                  valueListenable: _changed,
                  builder: (context, _, _) => _AnimeFilters(query: _q, onChanged: _apply),
                ),
              ]),
            ),
            SafeArea(
              top: false,
              child: Padding(padding: const EdgeInsets.fromLTRB(18, 8, 18, 14), child: _showButton(context, () => Navigator.pop(sheet), radius: 12)),
            ),
          ]),
        ),
      ),
    );
  }

  /// The page opens with its deck (widgets/cover_deck.dart) unless something is searched for.
  bool get _deckOn => _q.search.trim().isEmpty && _error == null && (_items.length >= _deckFrom || (_items.isEmpty && _loading));
  static const _deckFrom = 16;
  late final _genres = AniList.genres();

  static final _tags = RegExp(r'<[^>]*>');

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final ff = Layout.of(context);
    final side = phone ? 16.0 : Layout.inset(context);
    final right = phone ? 16.0 : 40.0;
    final top = Layout.topChrome(context) + (phone ? 12 : 26);
    final maxExtent = switch (ff) {
      FormFactor.phone => 128.0,
      FormFactor.tablet => 160.0,
      FormFactor.desktop => (MediaQuery.sizeOf(context).width * .11).clamp(160.0, 210.0),
    };

    final baseCatalogs = _animeCatalogs;
    final ext = _ext;
    final extCat = ext?.catalog;
    // Keep a manually opened extension visible in the bar so it is highlighted instead of AniList
    // and its short name is used in the subtitle instead of the parent repo name.
    final catalogs = [
      ...baseCatalogs,
      if (extCat != null && !baseCatalogs.any((c) => c.key == extCat.key)) extCat,
    ];
    final groups = DiscoverCatalogGroup.group(catalogs);
    final extGroup = _extGroupFor(extCat, groups);
    final allActive = extCat == null && _allTab && groups.isNotEmpty;
    final trimmedSearch = _q.search.trim();
    final browseAllShelves = allActive && trimmedSearch.isEmpty && _q.activeFilters == 0 ? _shelfCatalogs : const <CatalogRef>[];
    final searchAllShelves = allActive && trimmedSearch.isNotEmpty ? _searchShelves(groups) : const <({String label, CatalogRef ref})>[];
    final extFeeds = extGroup?.feeds ?? (extCat == null ? const <({CatalogRef ref, String label})>[] : [(ref: extCat, label: extCat.catalog.name)]);
    final subtitle = extCat != null
        ? tr('From {label}', {'label': extGroup?.label ?? extCat.addon.name}) + ((ext?.total ?? 0) > 0 ? '  ·  ${_countLabel(ext!.total)}' : '')
        : allActive
            ? (_total > 0 ? '${tr('From All sources')}  ·  ${_countLabel(_total)}' : tr('From All sources'))
            : (_total > 0 ? '${tr('From AniList')}  ·  ${_countLabel(_total)}' : tr('From AniList'));

    return ColoredBox(
      color: Ambient.base(context),
      child: LitBy(art: _deckOn ? null : _items.firstOrNull?.banner ?? _items.firstOrNull?.cover, child: PageScrollbar(
        controller: _scroll,
        child: CustomScrollView(controller: _scroll, slivers: [
          SliverPadding(
            padding: EdgeInsetsDirectional.fromSTEB(side, top, right, 0),
            sliver: SliverToBoxAdapter(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      if (Navigator.of(context).canPop()) ...[
                        Transform.translate(offset: Offset(-8 * onward, 0), child: _BackLink(onTap: () => Navigator.of(context).maybePop())),
                        const SizedBox(height: 10),
                      ],
                      Text(tr(widget.title), style: Look.display(phone ? 34 : 44)),
                      const SizedBox(height: 6),
                      ownText(
                        subtitle,
                        style: TextStyle(color: VyseColors.textDim, fontSize: 13),
                      ),
                    ]),
                  ),
                  _RoundButton(
                    icon: Icons.extension_outlined,
                    tooltip: 'Extensions',
                    onTap: () => showSectionExtensionsDialog(
                      context,
                      kind: SectionExtensionKind.anime,
                      onOpenCatalog: _browseExtension,
                    ),
                  ),
                  const SizedBox(width: 10),
                  _RoundButton(
                    icon: _searching ? Icons.close_rounded : Icons.search_rounded,
                    tooltip: _searching ? tr('Close search') : tr('Search anime'),
                    active: _searching,
                    onTap: _toggleSearch,
                  ),
                ]),
                AnimatedSize(
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                  alignment: AlignmentDirectional.topStart,
                  child: !_searching
                      ? const SizedBox(width: double.infinity)
                      : Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: _SearchField(
                            controller: _search,
                            focus: _searchFocus,
                            onChanged: (v) {
                              if (extCat != null) {
                                _ext?.setSearch(v, debounce: true);
                              } else {
                                _apply(_q.copyWith(search: v), debounce: true);
                              }
                            },
                            onClose: _closeSearch,
                          ),
                        ),
                ),
                if (groups.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  CatalogBar(
                    defaultLabel: 'AniList',
                    groups: groups,
                    includeDefault: true,
                    includeAll: true,
                    allSelected: allActive,
                    onPickAll: () => _browseExtension(null, all: true),
                    selectedGroup: extGroup,
                    onPickGroup: (g) => _browseExtension(g?.defaultCatalog),
                  ),
                ],
                SizedBox(height: groups.isNotEmpty ? 12 : 18),
                if (extCat == null) ...[
                  if (_deckOn) ...[
                    CoverDeck(
                      items: [
                        for (final (i, a) in _items.take(_items.length >= _deckFrom ? CoverDeck.most : 0).indexed)
                          DeckItem(
                            id: '${a.id}',
                            title: a.media.title,
                            cover: a.cover,
                            art: a.banner ?? a.cover,
                            kicker: '${_q.sort.label}  ·  ${i + 1}',
                            meta: [
                              animeFormats[a.format] ?? a.format,
                              if (a.year != null) '${a.year}',
                              if (a.episodes != null) trn(a.episodes!, '{n} episode', '{n} episodes'),
                              if (a.score != null) '${a.score}%',
                            ].where((s) => s.isNotEmpty).join('  ·  '),
                            about: a.description.replaceAll(_tags, ' ').replaceAll(RegExp(r'\s+'), ' ').trim(),
                            action: tr('See it'),
                            icon: Icons.arrow_forward_rounded,
                            onOpen: () => openAnime(context, a),
                          ),
                      ],
                    ),
                    SizedBox(height: phone ? 24 : 30),
                  ],
                  BrowseBar(
                    menus: [
                      FutureBuilder<List<String>>(
                        future: _genres,
                        builder: (context, snap) {
                          final picked = {..._q.genres, ..._q.genresAnd, ..._q.genresNot};
                          return PickMenu<String>(
                            name: tr('Genre'),
                            resting: '',
                            options: [
                              (value: '', label: tr('Any genre'), note: null),
                              for (final g in snap.data ?? const <String>[]) if (!adultGenres.contains(g)) (value: g, label: tr(g), note: null),
                            ],
                            selected: picked.length == 1 ? picked.first : '',
                            label: picked.length > 1
                                ? trn(picked.length, '{n} picked', '{n} picked')
                                : (picked.isEmpty ? null : (_q.genresNot.isNotEmpty ? tr('Not {first}', {'first': tr(picked.first)}) : tr(picked.first))),
                            onPick: (g) => _apply(_q.copyWith(genres: g.isEmpty ? const {} : {g}, genresAnd: const {}, genresNot: const {})),
                          );
                        },
                      ),
                      // the page starts on the order in use
                      PickMenu<AnimeSort>(
                        name: tr('Sort'),
                        start: true,
                        options: [
                          for (final s in AnimeSort.values)
                            (value: s, label: _q.search.trim().isNotEmpty && s == AnimeSort.trending ? tr('Best match') : s.label, note: null),
                        ],
                        selected: _q.sort,
                        onPick: (s) => _apply(_q.copyWith(sort: s)),
                      ),
                    ],
                    trailing: [
                      FiltersButton(key: const ValueKey('filters'), count: _q.activeFilters, onTap: ff == FormFactor.desktop ? _openFilterDrawer : _openFilterSheet),
                    ],
                  ),
                  _ActiveFilters(query: _q, onChanged: _apply),
                ] else if (extFeeds.length > 1 || extCat.catalog.genres.isNotEmpty) ...[
                  BrowseBar(
                    menus: [
                      if (extFeeds.length > 1)
                        PickMenu<CatalogRef>(
                          name: tr('Feed'),
                          start: true,
                          options: [
                            for (final f in extFeeds) (value: f.ref, label: f.label, note: null),
                          ],
                          selected: extCat,
                          onPick: _browseExtension,
                        ),
                      if (extCat.catalog.genres.isNotEmpty)
                        PickMenu<String>(
                          name: tr('Genre'),
                          resting: '',
                          options: [
                            if (!extCat.catalog.genreRequired) (value: '', label: tr('All genres'), note: null),
                            for (final g in extCat.catalog.genres) (value: g, label: g, note: null),
                          ],
                          selected: ext!.genre ?? '',
                          onPick: (g) => ext.browse(extCat, genre: g.isEmpty ? null : g),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                AnimatedOpacity(
                  opacity: (extCat != null ? (ext?.reloading ?? false) : _reloading) ? 1 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: ClipRRect(
                    borderRadius: BorderRadius.all(Radius.circular(2)),
                    child: LinearProgressIndicator(minHeight: 2, color: VyseColors.accent, backgroundColor: Color(0x14FFFFFF)),
                  ),
                ),
                const SizedBox(height: 10),
              ]),
            ),
          ),
          if (browseAllShelves.isNotEmpty)
            for (final r in browseAllShelves)
              SliverToBoxAdapter(
                child: CatalogShelf(
                  key: ValueKey('anime-ext/${r.key}'),
                  ref: r,
                  posterWidth: (maxExtent * .85).clamp(112.0, 165.0),
                ),
              ),
          if (searchAllShelves.isNotEmpty)
            for (final s in searchAllShelves)
              SliverToBoxAdapter(
                child: CatalogShelf(
                  key: ValueKey('anime-all-search/${s.ref.key}/$trimmedSearch'),
                  ref: s.ref,
                  posterWidth: (maxExtent * .85).clamp(112.0, 165.0),
                  search: trimmedSearch,
                  titleOverride: '${s.label} · Search',
                ),
              ),
          if (browseAllShelves.isNotEmpty || searchAllShelves.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.only(bottom: phone ? 6 : 10),
                child: ShelfHeader(title: tr('AniList Catalog')),
              ),
            ),
          SliverPadding(
            padding: EdgeInsetsDirectional.fromSTEB(side, 0, right, 0),
            // (names under covers: Settings > Appearance > Home, followed at once)
            sliver: extCat != null
                ? _extGrid(ext!, extCat, maxExtent)
                : ValueListenableBuilder<bool>(valueListenable: PosterNames.changes, builder: (context, _, _) => _grid(maxExtent)),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsetsDirectional.fromSTEB(side, 24, right, phone ? 110 + MediaQuery.paddingOf(context).bottom : 48),
              child: extCat != null ? _extFooter(ext!) : _footer(),
            ),
          ),
        ]),
      )),
    );
  }

  Widget _extGrid(DiscoverController ext, CatalogRef cat, double maxExtent) {
    final shape = MetaAddons.shapeOf(cat);
    final delegate = SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: maxExtent * switch (shape) { 'landscape' => 1.8, 'square' => 1.15, _ => 1.0 },
      childAspectRatio: switch (shape) { 'landscape' => 16 / 9, 'square' => 1.0, _ => 2 / 3 },
      mainAxisSpacing: 14,
      crossAxisSpacing: 12,
    );
    if (ext.initialLoading || (ext.items.isEmpty && ext.loading)) {
      return SliverGrid(
        gridDelegate: delegate,
        delegate: SliverChildBuilderDelegate(
          (_, i) => FadeSlideIn(
            delay: Duration(milliseconds: 20 * (i % 12)),
            offset: 6,
            child: const Shimmer(child: SkeletonBox(width: double.infinity, height: double.infinity, radius: 7)),
          ),
          childCount: 18,
        ),
      );
    }
    if (ext.items.isEmpty) {
      if (ext.error == null && ext.search.isNotEmpty) {
        return SliverToBoxAdapter(
          child: _Message(
            icon: Icons.search_off_rounded,
            title: tr('Nothing matches "{search}"', {'search': ext.search}),
            body: tr('{name} found no matching titles.', {'name': cat.addon.name}),
            action: tr('Clear search'),
            onAction: _closeSearch,
          ),
        );
      }
      return SliverToBoxAdapter(
        child: _Message(
          icon: ext.error != null ? Icons.wifi_off_rounded : Icons.travel_explore_rounded,
          title: ext.error != null ? tr("Couldn't reach {name}", {'name': cat.addon.name}) : tr('Nothing here'),
          body: ext.error != null ? tr('Check your connection and try again.') : (ext.genre == null ? tr('{name} lists nothing here.', {'name': cat.addon.name}) : tr('{name} lists nothing here for {genre}.', {'name': cat.addon.name, 'genre': tr(ext.genre!)})),
          action: tr('Retry'),
          onAction: ext.retry,
        ),
      );
    }
    return SliverAnimatedOpacity(
      opacity: ext.reloading ? .35 : 1,
      duration: const Duration(milliseconds: 220),
      sliver: SliverGrid(
        gridDelegate: delegate,
        delegate: SliverChildBuilderDelegate(
          (_, i) {
            final m = ext.items[i];
            return FadeSlideIn(
              key: ValueKey('anime-ext/${ext.generation}/${m.key}'),
              delay: Duration(milliseconds: 22 * (i % 20)),
              offset: 12,
              child: PosterCard(media: m, heroTag: 'anime-ext/${cat.key}/${m.key}', named: true),
            );
          },
          childCount: ext.items.length,
        ),
      ),
    );
  }

  Widget _extFooter(DiscoverController ext) {
    if (ext.items.isEmpty) return const SizedBox.shrink();
    if (ext.error != null) return Center(child: TextButton(onPressed: ext.retry, child: const Text("Couldn't load more · Retry")));
    if (ext.loading && !ext.reloading) {
      return Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: VyseColors.accent)));
    }
    if (!ext.hasMore) return Center(child: Text("That's everything", style: TextStyle(color: VyseColors.textFaint, fontSize: 12)));
    return const SizedBox(height: 22);
  }

  Widget _grid(double maxExtent) {
    // each anime's name under its cover, the same height under every one (the rows stay level)
    final named = PosterNames.on;
    final nameH = named ? CardName.heightOf(context) : 0.0;
    final delegate = PosterGridDelegate(
      maxCrossAxisExtent: maxExtent,
      extra: nameH,
      mainAxisSpacing: 14,
      crossAxisSpacing: 12,
    );
    if (_items.isEmpty && _loading) {
      return SliverGrid(
        gridDelegate: delegate,
        delegate: SliverChildBuilderDelegate(
          (_, i) => FadeSlideIn(
            delay: Duration(milliseconds: 20 * (i % 12)),
            offset: 6,
            child: PosterSkeleton(extra: nameH),
          ),
          childCount: 18,
        ),
      );
    }
    if (_items.isEmpty) {
      return SliverToBoxAdapter(
        child: _error != null
            ? _Message(
                icon: Icons.wifi_off_rounded,
                title: tr("Couldn't reach AniList"),
                body: tr('Check your connection and try again.'),
                action: tr('Retry'),
                onAction: _retry,
              )
            : _Message(
                icon: Icons.travel_explore_rounded,
                title: tr('Nothing matches'),
                body: _q.search.trim().isNotEmpty ? tr('Try another name, or fewer filters.') : tr('Try removing a filter or widening a range.'),
                action: tr('Clear filters'),
                onAction: () => _apply(_q.cleared()),
              ),
      );
    }
    // (the first of them are in the deck)
    final from = _deckOn ? CoverDeck.most : 0;
    return SliverAnimatedOpacity(
      opacity: _reloading ? .35 : 1,
      duration: const Duration(milliseconds: 220),
      sliver: SliverGrid(
        gridDelegate: delegate,
        delegate: SliverChildBuilderDelegate(
          (_, i) {
            final a = _items[from + i];
            return FadeSlideIn(
              key: ValueKey('$_generation/${a.id}'),
              delay: Duration(milliseconds: 22 * (i % 20)),
              offset: 12,
              child: AnimeCard(anime: a, heroTag: 'anime/${a.id}', named: named),
            );
          },
          childCount: _items.length - from,
        ),
      ),
    );
  }

  Widget _footer() {
    if (_items.isEmpty) return const SizedBox.shrink();
    if (_error != null) return Center(child: TextButton(onPressed: _retry, child: Text(tr("Couldn't load more · Retry"))));
    if (_loading && !_reloading) {
      return Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: VyseColors.accent)));
    }
    if (!_hasMore) return Center(child: Text(tr("That's everything"), style: TextStyle(color: VyseColors.textFaint, fontSize: 12)));
    return const SizedBox(height: 22);
  }
}

/// AniList stops counting at 5,000.
String _countLabel(int n) => n >= 5000 ? tr('5,000+ titles') : trn(n, '{n} title', '{n} titles', {'n': fmtThousands(n)});

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.tooltip, required this.onTap, this.active = false});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) => Pressable(
        tooltip: tooltip,
        onTap: onTap,
        builder: (context, hovered, pressed) => Squish(
          scale: pressed ? .92 : 1,
          duration: const Duration(milliseconds: 120),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            width: 42,
            height: 42,
            decoration: Look.box(
              shape: BoxShape.circle,
              color: active ? VyseColors.accent.withValues(alpha: .22) : VyseColors.ink.withValues(alpha: hovered ? .14 : .07),
            ),
            child: Icon(icon, size: 21, color: active ? VyseColors.accent : VyseColors.text),
          ),
        ),
      );
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.focus, required this.onChanged, required this.onClose});
  final TextEditingController controller;
  final FocusNode focus;
  final ValueChanged<String> onChanged;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
        bindings: backBindings(onClose), // Escape, a remote's Back, a controller's B
        child: TextField(
          controller: controller,
          focusNode: focus,
          onChanged: onChanged,
          textInputAction: TextInputAction.search,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
          decoration: InputDecoration(
            hintText: tr('Search anime by name (English, romaji or Japanese)'),
            hintStyle: TextStyle(color: VyseColors.textFaint),
            prefixIcon: Icon(Icons.search_rounded, color: VyseColors.textDim),
            // (and on a TV a microphone after it: say what to look for)
            suffixIcon: withVoiceSearch(
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: controller,
                builder: (context, v, _) => v.text.isEmpty
                    ? const SizedBox.shrink()
                    : IconButton(
                        tooltip: tr('Clear'),
                        onPressed: () {
                          controller.clear();
                          onChanged('');
                          focus.requestFocus();
                        },
                        icon: Icon(Icons.close_rounded, size: 18, color: VyseColors.textDim),
                      ),
              ),
              controller: controller,
              onHeard: onChanged,
              prompt: tr('Search anime'),
            ),
            filled: true,
            fillColor: VyseColors.ink.withValues(alpha: .06),
            contentPadding: const EdgeInsets.symmetric(vertical: 14),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide(color: VyseColors.stroke)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide(color: VyseColors.stroke)),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide(color: VyseColors.accent.withValues(alpha: .6))),
          ),
        ),
      );
}

/// An anime's cover card: title, format, year and score on hover; the next episode or the
/// format in the corner.
class AnimeCard extends StatelessWidget {
  const AnimeCard({super.key, required this.anime, this.heroTag, this.named = false, this.corner, this.detail, this.badge});
  final Anime anime;
  final String? heroTag; // the cover flies to the details page (only where it's unique on screen)

  /// Its name, kind and year under the cover ([PosterNames]), [CardName.heightOf] of its height;
  /// under the mouse only the rest then.
  final bool named;

  /// What its corner says instead of the next episode or the format, and the line under its name
  /// instead of the kind and year (the calendar: which episode comes out, and when).
  final String? corner;
  final String? detail;

  /// In the other corner.
  final Widget? badge;

  @override
  Widget build(BuildContext context) {
    final a = anime;
    final tag = heroTag;
    final tint = animeColor(a) ?? VyseColors.surface;
    final cover = Layout.isPhone(context) ? a.coverSmall : a.cover;
    final badge = corner ??
        (a.nextEpisode != null && a.nextEpisodeAt != null
            ? 'EP ${a.nextEpisode} · ${airsIn(a.nextEpisodeAt!)}'
            : (a.format != 'TV' && a.format.isNotEmpty ? a.formatLabel : null));
    return OutlineCard(
      label: a.title,
      art: a.banner ?? a.cover,
      onTap: () => openAnime(context, a, heroTag: tag),
      below: named ? CardName(title: a.title, detail: detail ?? [if (a.formatLabel.isNotEmpty) a.formatLabel, if (a.year != null) '${a.year}'].join(' · ')) : null,
      builder: (hovered) => Stack(fit: StackFit.expand, children: [
        // (the decode width is worked out outside the Hero, so its flight back keeps this copy)
        LayoutBuilder(
          builder: (context, c) => _MaybeHero(
            tag: tag,
            child: cover == null
                ? Container(
                    color: tint.withValues(alpha: .35),
                    padding: const EdgeInsets.all(12),
                    alignment: Alignment.center,
                    child: ownText(a.title, textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: VyseColors.textDim)),
                  )
                : CachedNetworkImage(
                    imageUrl: cover,
                    httpHeaders: NetImage.effectiveHeaders(cover),
                    fit: BoxFit.cover,
                    memCacheWidth: NetImage.note(cover, decodeWidth(context, coverWidth(c))),
                    fadeInDuration: const Duration(milliseconds: 300),
                    placeholder: (_, _) => ColoredBox(color: tint.withValues(alpha: .35)),
                    errorWidget: (_, _, _) => ColoredBox(color: tint.withValues(alpha: .35)),
                  ),
          ),
        ),
        AnimatedOpacity(
          opacity: hovered ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          child: const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.center, colors: [Color(0xF0000000), Color(0x00000000)]),
            ),
          ),
        ),
        Positioned(
          left: 10,
          right: 10,
          bottom: 9,
          child: AnimatedOpacity(
            opacity: hovered ? 1 : 0,
            duration: const Duration(milliseconds: 200),
            child: AnimatedSlide(
              offset: Offset(0, hovered ? 0 : .3),
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                // (named: the name is under the cover already)
                if (!named) ...[
                  ownText(a.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, height: 1.2, color: Colors.white)),
                  const SizedBox(height: 3),
                ],
                Row(children: [
                  Expanded(
                    child: ownText(
                      [a.formatLabel, if (a.year != null) '${a.year}', if (a.episodes != null && !a.isMovie) trn(a.episodes!, '{n} ep', '{n} ep')].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10.5, color: VyseColors.textDim),
                    ),
                  ),
                  if (a.score != null) ...[
                    const Icon(Icons.star_rounded, size: 12, color: VyseColors.star),
                    const SizedBox(width: 2),
                    ownText('${a.score}%', style: const TextStyle(fontSize: 10.5, color: VyseColors.star)),
                  ],
                ]),
              ]),
            ),
          ),
        ),
        Positioned(
          top: 7,
          left: 7,
          right: 7,
          child: Row(children: [
            if (badge != null)
              Flexible(
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(end: 4),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                    decoration: BoxDecoration(color: Colors.black.withValues(alpha: .65), borderRadius: BorderRadius.circular(4)),
                    child: ownText(badge, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800, letterSpacing: tracking(.4))),
                  ),
                ),
              ),
            DubTag(id: a.id, idMal: a.idMal),
          ]),
        ),
        if (this.badge case final own?) PositionedDirectional(top: 7, end: 7, child: own),
      ]),
    );
  }
}

class _MaybeHero extends StatelessWidget {
  const _MaybeHero({required this.tag, required this.child});
  final String? tag;
  final Widget child;

  @override
  Widget build(BuildContext context) => tag == null ? child : Hero(tag: tag!, child: child);
}

class _BackLink extends StatelessWidget {
  const _BackLink({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        builder: (context, hovered, _) => AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsetsDirectional.fromSTEB(6, 5, 12, 5),
          decoration: Look.box(
            borderRadius: BorderRadius.circular(12),
            color: hovered ? VyseColors.ink.withValues(alpha: .1) : Colors.transparent,
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.chevron_left_rounded, size: 20, color: hovered ? VyseColors.text : VyseColors.textDim),
            Text(tr('Back'), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: hovered ? VyseColors.text : VyseColors.textDim)),
          ]),
        ),
      );
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.title, required this.body, required this.action, required this.onAction});
  final IconData icon;
  final String title;
  final String body;
  final String action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 60),
        child: Center(
          child: Column(children: [
            Icon(icon, size: 40, color: VyseColors.textFaint),
            const SizedBox(height: 12),
            ownText(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            ownText(body, textAlign: TextAlign.center, style: TextStyle(color: VyseColors.textDim)),
            const SizedBox(height: 14),
            TextButton(onPressed: onAction, child: ownText(action)),
          ]),
        ),
      );
}

// ───────────────────────── Sort + active filters ─────────────────────────

String _range(int? lo, int? hi, String unit) =>
    lo != null && hi != null ? tr('{from}–{to}$unit', {'from': lo, 'to': hi}) : (lo != null ? tr('{from}+$unit', {'from': lo}) : tr('up to {to}$unit', {'to': hi}));

/// A removable pill for every active filter, so what narrows the grid is always in view.
class _ActiveFilters extends StatelessWidget {
  const _ActiveFilters({required this.query, required this.onChanged});
  final AnimeQuery query;
  final void Function(AnimeQuery q, {bool debounce}) onChanged;

  @override
  Widget build(BuildContext context) {
    final q = query;
    Set<String> minus(Set<String> s, String x) => {...s}..remove(x);
    // (a genre's pill wears its chip's colour and mark: any of, must have, not)
    final genrePills = <(String, AnimeQuery, GenreMode)>[
      // (one genre on its own is already what the Genre menu says)
      if (q.genres.length > 1 || q.genresAnd.isNotEmpty || q.genresNot.isNotEmpty)
        for (final g in q.genres) (tr(g), q.withGenre(g, GenreMode.off), GenreMode.or),
      for (final g in q.genresAnd) (tr('Must have {g}', {'g': tr(g)}), q.withGenre(g, GenreMode.off), GenreMode.and),
      for (final g in q.genresNot) (tr('Not {g}', {'g': tr(g)}), q.withGenre(g, GenreMode.off), GenreMode.not),
    ];
    final pills = <(String, AnimeQuery)>[
      for (final t in q.tags) (t, q.copyWith(tags: minus(q.tags, t))),
      for (final t in q.tagsNot) (tr('Not {t}', {'t': t}), q.copyWith(tagsNot: minus(q.tagsNot, t))),
      for (final f in q.formats) (animeFormats[f] ?? f, q.copyWith(formats: minus(q.formats, f))),
      for (final s in q.statuses) (animeStatuses[s] ?? s, q.copyWith(statuses: minus(q.statuses, s))),
      if (q.dubbed case final dubbed?) (dubbed ? tr('Dub') : tr('Sub'), q.copyWith(dubbed: null)),
      if (q.season != null) (animeSeasons[q.season] ?? q.season!, q.copyWith(season: null)),
      if (q.yearFrom != null || q.yearTo != null)
        (
          q.yearFrom == q.yearTo ? '${q.yearFrom}' : (q.yearFrom != null && q.yearTo != null ? '${q.yearFrom}–${q.yearTo}' : (q.yearFrom != null ? tr('{yearFrom} on', {'yearFrom': q.yearFrom}) : tr('Until {yearTo}', {'yearTo': q.yearTo}))),
          q.copyWith(yearFrom: null, yearTo: null),
        ),
      for (final s in q.sources) (animeSources[s] ?? s, q.copyWith(sources: minus(q.sources, s))),
      if (q.country != null) (animeCountries[q.country] ?? q.country!, q.copyWith(country: null)),
      for (final s in q.streaming) (tr('On {s}', {'s': s}), q.copyWith(streaming: minus(q.streaming, s))),
      if (q.episodesMin != null || q.episodesMax != null) (_range(q.episodesMin, q.episodesMax, ' episodes'), q.copyWith(episodesMin: null, episodesMax: null)),
      if (q.durationMin != null || q.durationMax != null) (_range(q.durationMin, q.durationMax, ' min'), q.copyWith(durationMin: null, durationMax: null)),
      if (q.scoreMin != null || q.scoreMax != null) (tr('Score {range}', {'range': _range(q.scoreMin, q.scoreMax, '%')}), q.copyWith(scoreMin: null, scoreMax: null)),
      if (q.doujin) (tr('Doujin'), q.copyWith(doujin: false)),
      if (q.tagRank != null && (q.tags.isNotEmpty || q.tagsNot.isNotEmpty)) (tr('Tags {tagRank}%+', {'tagRank': q.tagRank}), q.copyWith(tagRank: null)),
      if (q.adult == AdultFilter.only) (tr('Adult only'), q.copyWith(adult: AdultFilter.include)),
      if (q.adult == AdultFilter.include) (tr('Incl. adult'), q.copyWith(adult: AdultFilter.hide)),
    ];
    return AnimatedSize(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      alignment: AlignmentDirectional.topStart,
      child: pills.isEmpty && genrePills.isEmpty
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                for (final (label, next, mode) in [...genrePills, for (final (l, n) in pills) (l, n, GenreMode.off)])
                  Pressable(
                    key: ValueKey(label),
                    onTap: () => onChanged(next),
                    builder: (context, hovered, _) {
                      final tint = mode == GenreMode.off ? VyseColors.accent : GenreChip.tone(mode);
                      final mark = GenreChip.mark(mode);
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        padding: EdgeInsetsDirectional.fromSTEB(mark == null ? 10 : 7, 5, 6, 5),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          color: tint.withValues(alpha: hovered ? .24 : .14),
                        ),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          if (mark != null) ...[Icon(mark, size: 13, color: tint), const SizedBox(width: 3)],
                          ownText(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                          const SizedBox(width: 4),
                          Icon(Icons.close_rounded, size: 14, color: VyseColors.textDim),
                        ]),
                      );
                    },
                  ),
                Pressable(
                  onTap: () => onChanged(q.cleared()),
                  builder: (context, hovered, _) => Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    child: Text(tr('Clear all'),
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: hovered ? VyseColors.accent : VyseColors.textDim)),
                  ),
                ),
              ]),
            ),
    );
  }
}

// ───────────────────────── Filter panel ─────────────────────────

/// Every AniList filter. Genres take four taps (any of, must have, not, off), tags three
/// (include, exclude, off).
class _AnimeFilters extends StatefulWidget {
  const _AnimeFilters({required this.query, required this.onChanged});
  final AnimeQuery query;
  final void Function(AnimeQuery q, {bool debounce}) onChanged;

  @override
  State<_AnimeFilters> createState() => _AnimeFiltersState();
}

class _AnimeFiltersState extends State<_AnimeFilters> {
  final _genres = AniList.genres();
  final _tags = AniList.tags();
  final _sites = AniList.streamingSites();
  final _tagSearch = TextEditingController();

  @override
  void dispose() {
    _tagSearch.dispose();
    super.dispose();
  }

  AnimeQuery get q => widget.query;
  bool get _adult => AppSettings.animeAdult.value;

  /// Asks once that you're 18 or older, then lets adult titles in.
  Future<void> _allowAdult() async {
    final ok = await showVyseDialog<bool>(
      context: context,
      builder: (ctx) => VyseAlertDialog(
        backgroundColor: VyseColors.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        title: Text(tr('Adult anime (18+)'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
          child: Text(
            tr('This shows hentai and other titles AniList marks as adult, including explicit cover art. '
            "Only turn it on if you're 18 or older. You can turn it off again here."),
            style: TextStyle(color: VyseColors.textDim, height: 1.5),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: VyseColors.accent, foregroundColor: VyseColors.onAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr("I'm 18 or older"), style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    AppSettings.animeAdult.set(true);
    _set(q.copyWith(adult: AdultFilter.include));
  }
  void _set(AnimeQuery next, {bool debounce = false}) => widget.onChanged(next, debounce: debounce);

  Set<String> _flip(Set<String> s, String x) => s.contains(x) ? ({...s}..remove(x)) : {...s, x};

  /// A tag: off → include → exclude → off
  void _cycle(String x) {
    final inc = q.tags, exc = q.tagsNot;
    final (Set<String> i, Set<String> e) = inc.contains(x)
        ? ({...inc}..remove(x), {...exc, x})
        : (exc.contains(x) ? (inc, {...exc}..remove(x)) : ({...inc, x}, exc));
    _set(q.copyWith(tags: i, tagsNot: e));
  }

  int _state(String x) => q.tags.contains(x) ? 1 : (q.tagsNot.contains(x) ? 2 : 0);

  @override
  Widget build(BuildContext context) {
    final year = DateTime.now().year + 1;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _Label(tr('Genres')),
      const GenreLegend(),
      const SizedBox(height: 10),
      _Loaded<List<String>>(
        future: _genres,
        builder: (genres) => Wrap(spacing: 6, runSpacing: 6, children: [
          for (final g in genres)
            if (_adult || !adultGenres.contains(g)) GenreChip(label: tr(g), mode: q.genreMode(g), onTap: () => _set(q.cycleGenre(g))),
        ]),
      ),
      _Label(tr('Tags'), hint: tr('Tap once to include, twice to exclude')),
      _Loaded<List<AnimeTag>>(
        future: _tags,
        builder: (tags) => ValueListenableBuilder<TextEditingValue>(
          valueListenable: _tagSearch,
          builder: (context, v, _) {
            final picked = [...q.tags, ...q.tagsNot];
            final find = v.text.trim().toLowerCase();
            final matches = find.isEmpty
                ? const <AnimeTag>[]
                : tags.where((t) => !picked.contains(t.name) && (_adult || !t.adult) && (t.name.toLowerCase().contains(find) || t.category.toLowerCase().contains(find))).take(30).toList();
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(
                controller: _tagSearch,
                style: const TextStyle(fontSize: 13),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: tr('Find a tag: isekai, time travel, iyashikei…'),
                  hintStyle: TextStyle(color: VyseColors.textFaint, fontSize: 13),
                  prefixIcon: Icon(Icons.sell_outlined, size: 17, color: VyseColors.textDim),
                  filled: true,
                  fillColor: VyseColors.ink.withValues(alpha: .05),
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                ),
              ),
              if (picked.isNotEmpty || matches.isNotEmpty) const SizedBox(height: 10),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final t in picked) _TriChip(label: t, state: _state(t), onTap: () => _cycle(t)),
                for (final t in matches) _TriChip(label: t.name, state: 0, tooltip: t.description, onTap: () => _cycle(t.name)),
              ]),
              if (find.isNotEmpty && matches.isEmpty)
                Padding(padding: EdgeInsets.only(top: 8), child: Text(tr('No tag by that name'), style: TextStyle(fontSize: 12, color: VyseColors.textFaint))),
              if (picked.isNotEmpty)
                _Percent(
                  label: tr('Minimum tag relevance'),
                  value: q.tagRank ?? 0,
                  onChanged: (v) => _set(q.copyWith(tagRank: v == 0 ? null : v), debounce: true),
                ),
            ]);
          },
        ),
      ),
      _Label(tr('Format')),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final MapEntry(:key, :value) in animeFormats.entries)
          _Chip(label: value, selected: q.formats.contains(key), onTap: () => _set(q.copyWith(formats: _flip(q.formats, key)))),
      ]),
      _Label(tr('Airing status')),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final MapEntry(:key, :value) in animeStatuses.entries)
          _Chip(label: value, selected: q.statuses.contains(key), onTap: () => _set(q.copyWith(statuses: _flip(q.statuses, key)))),
      ]),
      _Label(tr('Audio')),
      Wrap(spacing: 6, runSpacing: 6, children: [
        // (nearly everything has subtitles: Sub is what has nothing else)
        for (final (dubbed, label) in [(true, tr('Dub')), (false, tr('Sub'))])
          _Chip(label: label, selected: q.dubbed == dubbed, onTap: () => _set(q.copyWith(dubbed: q.dubbed == dubbed ? null : dubbed))),
      ]),
      _Label(tr('Season')),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final MapEntry(:key, :value) in animeSeasons.entries)
          _Chip(label: value, selected: q.season == key, onTap: () => _set(q.copyWith(season: q.season == key ? null : key))),
      ]),
      _Label(tr('Year')),
      Row(children: [
        Expanded(
          child: _YearPick(
            label: q.yearFrom == null ? tr('From any year') : tr('From {yearFrom}', {'yearFrom': q.yearFrom}),
            active: q.yearFrom != null,
            first: year,
            onPicked: (y) => _set(q.copyWith(yearFrom: y, yearTo: y != null && q.yearTo != null && q.yearTo! < y ? y : q.yearTo)),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _YearPick(
            label: q.yearTo == null ? tr('To any year') : tr('To {yearTo}', {'yearTo': q.yearTo}),
            active: q.yearTo != null,
            first: year,
            onPicked: (y) => _set(q.copyWith(yearTo: y, yearFrom: y != null && q.yearFrom != null && q.yearFrom! > y ? y : q.yearFrom)),
          ),
        ),
      ]),
      _Label(tr('Streaming on')),
      _Loaded<List<StreamingSite>>(
        future: _sites,
        builder: (sites) => Wrap(spacing: 6, runSpacing: 6, children: [
          for (final s in sites) _Chip(label: s.name, selected: q.streaming.contains(s.name), onTap: () => _set(q.copyWith(streaming: _flip(q.streaming, s.name)))),
        ]),
      ),
      _Label(tr('Country of origin')),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final MapEntry(:key, :value) in animeCountries.entries)
          _Chip(label: value, selected: q.country == key, onTap: () => _set(q.copyWith(country: q.country == key ? null : key))),
      ]),
      _Label(tr('Source material')),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final MapEntry(:key, :value) in animeSources.entries)
          _Chip(label: value, selected: q.sources.contains(key), onTap: () => _set(q.copyWith(sources: _flip(q.sources, key)))),
      ]),
      _Range(
        label: tr('Episodes'),
        max: AnimeQuery.maxEpisodes,
        lo: q.episodesMin,
        hi: q.episodesMax,
        unit: '',
        onChanged: (lo, hi) => _set(q.copyWith(episodesMin: lo, episodesMax: hi), debounce: true),
      ),
      _Range(
        label: tr('Episode length'),
        max: AnimeQuery.maxDuration,
        lo: q.durationMin,
        hi: q.durationMax,
        unit: ' min',
        onChanged: (lo, hi) => _set(q.copyWith(durationMin: lo, durationMax: hi), debounce: true),
      ),
      _Range(
        label: tr('Average score'),
        max: 100,
        lo: q.scoreMin,
        hi: q.scoreMax,
        unit: '%',
        onChanged: (lo, hi) => _set(q.copyWith(scoreMin: lo, scoreMax: hi), debounce: true),
      ),
      const SizedBox(height: 18),
      Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('Doujin only'), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            SizedBox(height: 2),
            Text(tr('Self-published, unlicensed works'), style: TextStyle(fontSize: 11.5, color: VyseColors.textFaint)),
          ]),
        ),
        VyseSwitch(value: q.doujin, activeThumbColor: VyseColors.accent, onChanged: (v) => _set(q.copyWith(doujin: v))),
      ]),
      _Label(tr('Adult content (18+)')),
      if (!_adult)
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('Show adult anime'), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              SizedBox(height: 2),
              Text(tr('Hentai and other titles AniList marks 18+'), style: TextStyle(fontSize: 11.5, color: VyseColors.textFaint)),
            ]),
          ),
          VyseSwitch(value: false, activeThumbColor: VyseColors.accent, onChanged: (_) => _allowAdult()),
        ])
      else ...[
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final (f, label) in [(AdultFilter.hide, tr('Hide')), (AdultFilter.include, tr('Include')), (AdultFilter.only, tr('Only adult'))])
            _Chip(label: label, selected: q.adult == f, onTap: () => _set(q.copyWith(adult: f))),
        ]),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            style: TextButton.styleFrom(padding: EdgeInsets.zero, foregroundColor: VyseColors.textDim),
            onPressed: () => AppSettings.animeAdult.set(false),
            child: Text(tr('Turn adult content off'), style: const TextStyle(fontSize: 12)),
          ),
        ),
      ],
    ]);
  }
}

/// Waits for one of AniList's lists (genres, tags, services), with a retry if it fails.
class _Loaded<T> extends StatelessWidget {
  const _Loaded({required this.future, required this.builder});
  final Future<T> future;
  final Widget Function(T value) builder;

  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
        future: future,
        builder: (context, s) {
          if (s.hasData) return builder(s.data as T);
          if (s.hasError) return Text(tr("Couldn't load these from AniList"), style: TextStyle(fontSize: 12, color: VyseColors.textFaint));
          return const Shimmer(child: SkeletonBox(width: double.infinity, height: 64, radius: 8));
        },
      );
}

class _Label extends StatelessWidget {
  const _Label(this.text, {this.hint});
  final String text;
  final String? hint;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 22, bottom: 10),
        child: Row(children: [
          ownText(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: VyseColors.textDim)),
          if (hint != null) ...[
            const SizedBox(width: 8),
            Flexible(child: ownText(hint!, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: VyseColors.textFaint))),
          ],
        ]),
      );
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => _TriChip(label: label, state: selected ? 1 : 0, onTap: onTap);
}

/// 0 off, 1 included (white), 2 excluded (red, struck through).
class _TriChip extends StatelessWidget {
  const _TriChip({required this.label, required this.state, required this.onTap, this.tooltip});
  final String label;
  final int state;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) => Pressable(
        tooltip: tooltip == null || tooltip!.isEmpty ? null : tooltip,
        onTap: onTap,
        builder: (context, hovered, pressed) => Squish(
          scale: pressed ? .93 : 1,
          duration: const Duration(milliseconds: 120),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: Look.box(
              borderRadius: BorderRadius.circular(12),
              color: switch (state) {
                1 => Colors.white,
                2 => const Color(0x33FF4D4F),
                _ => VyseColors.ink.withValues(alpha: hovered ? .12 : .05),
              },
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (state == 2) ...[const Icon(Icons.remove_circle_outline_rounded, size: 13, color: Color(0xFFFF8A8C)), const SizedBox(width: 4)],
              ownText(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  decoration: state == 2 ? TextDecoration.lineThrough : null,
                  decorationColor: const Color(0xFFFF8A8C),
                  color: switch (state) {
                    1 => Colors.black,
                    2 => const Color(0xFFFF8A8C),
                    _ => hovered ? VyseColors.text : VyseColors.textDim,
                  },
                ),
              ),
            ]),
          ),
        ),
      );
}

class _YearPick extends StatelessWidget {
  const _YearPick({required this.label, required this.active, required this.first, required this.onPicked});
  final String label;
  final bool active;
  final int first; // the newest year offered
  final ValueChanged<int?> onPicked;

  @override
  Widget build(BuildContext context) => VyseMenuButton<int>(
        tooltip: '',
        color: VyseColors.surfaceHi,
        constraints: const BoxConstraints(maxHeight: 320, minWidth: 140),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        onSelected: (y) => onPicked(y == 0 ? null : y),
        itemBuilder: (_) => [
          PopupMenuItem(value: 0, height: 34, child: Text(tr('Any year'), style: const TextStyle(fontSize: 13))),
          for (var y = first; y >= 1940; y--) PopupMenuItem(value: y, height: 34, child: ownText('$y', style: const TextStyle(fontSize: 13))),
        ],
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: Look.box(
            borderRadius: BorderRadius.circular(12),
            color: active ? Look.fillStrong : Look.fill,
          ),
          child: Row(children: [
            Expanded(child: ownText(label, style: TextStyle(fontSize: 12.5, color: active ? VyseColors.text : VyseColors.textDim))),
            Icon(Icons.expand_more_rounded, size: 16, color: VyseColors.textFaint),
          ]),
        ),
      );
}

/// A percentage slider; 0 means no minimum.
class _Percent extends StatefulWidget {
  const _Percent({required this.label, required this.value, required this.onChanged});
  final String label;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  State<_Percent> createState() => _PercentState();
}

class _PercentState extends State<_Percent> {
  double? _dragging;

  @override
  Widget build(BuildContext context) {
    final v = _dragging ?? widget.value.toDouble();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Row(children: [
          ownText(widget.label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: VyseColors.textDim)),
          const Spacer(),
          ownText(v == 0 ? tr('Any') : '${v.round()}%+', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: v == 0 ? VyseColors.textFaint : VyseColors.text)),
        ]),
      ),
      SliderTheme(
        data: SliderTheme.of(context).copyWith(
          activeTrackColor: VyseColors.accent,
          inactiveTrackColor: VyseColors.ink.withValues(alpha: .1),
          thumbColor: Colors.white,
          overlayColor: VyseColors.accent.withValues(alpha: .15),
          trackHeight: 3,
        ),
        child: VyseSlider(
          value: v,
          max: 100,
          divisions: 20,
          onChanged: (x) => setState(() => _dragging = x),
          onChangeEnd: (x) {
            setState(() => _dragging = null);
            widget.onChanged(x.round());
          },
        ),
      ),
    ]);
  }
}

/// A two-ended slider; at its ends a side means "no limit".
class _Range extends StatefulWidget {
  const _Range({required this.label, required this.max, required this.lo, required this.hi, required this.unit, required this.onChanged});
  final String label;
  final int max;
  final int? lo;
  final int? hi;
  final String unit;
  final void Function(int? lo, int? hi) onChanged;

  @override
  State<_Range> createState() => _RangeState();
}

class _RangeState extends State<_Range> {
  RangeValues? _dragging;

  RangeValues get _values => _dragging ?? RangeValues((widget.lo ?? 0).toDouble(), (widget.hi ?? widget.max).toDouble());

  @override
  Widget build(BuildContext context) {
    final v = _values;
    final lo = v.start.round(), hi = v.end.round();
    final any = lo == 0 && hi == widget.max;
    final text = any ? tr('Any') : '$lo–${hi == widget.max ? '${widget.max}+' : '$hi'}${widget.unit}';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.only(top: 22),
        child: Row(children: [
          ownText(widget.label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: VyseColors.textDim)),
          const Spacer(),
          ownText(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: any ? VyseColors.textFaint : VyseColors.text)),
        ]),
      ),
      SliderTheme(
        data: SliderTheme.of(context).copyWith(
          activeTrackColor: VyseColors.accent,
          inactiveTrackColor: VyseColors.ink.withValues(alpha: .1),
          thumbColor: Colors.white,
          overlayColor: VyseColors.accent.withValues(alpha: .15),
          trackHeight: 3,
        ),
        child: RangeSlider(
          values: v,
          max: widget.max.toDouble(),
          divisions: widget.max,
          onChanged: (r) => setState(() => _dragging = r),
          onChangeEnd: (r) {
            setState(() => _dragging = null);
            final a = r.start.round(), b = r.end.round();
            widget.onChanged(a == 0 ? null : a, b == widget.max ? null : b);
          },
        ),
      ),
    ]);
  }
}
