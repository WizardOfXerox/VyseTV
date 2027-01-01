import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../core/look.dart';
import '../../core/format.dart';
import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../data/catalog/discover.dart';
import '../../data/catalog/meta_addons.dart';
import '../../data/app_settings.dart';
import '../../data/catalog/tmdb.dart';
import '../../data/catalog/tmdb_reach.dart';
import '../../data/sources/addons.dart';
import '../../data/sources/plugins/plugin_catalogs.dart' show PluginCatalogs;
import '../../dpad/dpad_traversal.dart' show DpadRail;
import '../../widgets/browse_bar.dart';
import '../../widgets/common.dart';
import '../../widgets/dialogs/section_extensions_dialog.dart';
import '../../widgets/cover_deck.dart';
import '../../widgets/dialogs/tmdb_help.dart' show installTmdbHelp;
import '../../widgets/media_rows.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart' show NetImage, GenreChip, GenreLegend, VyseSearchField;
import '../home/addon_home.dart' show NoMetadata, afterBuild;
import '../profile/plugin_index_page.dart' show PluginIndexPage;
import '../../widgets/ambient.dart';
import '../../widgets/liquid.dart';
import '../../core/liquid.dart';
import '../../widgets/in_language.dart';

/// One logical source/extension in Discover's top bar, grouping its feeds (e.g., Popular, Latest,
/// Recently Uploaded) under a single pill instead of repeating the extension name per catalog.
@immutable
class DiscoverCatalogGroup {
  const DiscoverCatalogGroup({
    required this.key,
    required this.label,
    required this.addon,
    required this.feeds,
    required this.note,
  });

  final String key;
  final String label;
  final Addon addon;
  final List<({CatalogRef ref, String label})> feeds;
  final String? note;

  CatalogRef get defaultCatalog => feeds.first.ref;

  bool contains(CatalogRef? c) => c != null && feeds.any((f) => f.ref == c);

  static int _feedRank(String rawLabel) {
    final low = rawLabel.trim().toLowerCase();
    if (low == 'popular' || low.startsWith('popular ') || low == 'trending' || low.startsWith('trending ') || low == 'hot' || low == 'featured') {
      return 0;
    }
    if (low == 'top rated' || low == 'top' || low.startsWith('top ') || low == 'best' || low == 'highest rated') {
      return 1;
    }
    if (low == 'latest' ||
        low.startsWith('latest ') ||
        low == 'recent' ||
        low.startsWith('recent') ||
        low == 'newest' ||
        low == 'new' ||
        low.startsWith('new ')) {
      return 2;
    }
    if (low == 'a-z' || low == 'a–z' || low == 'alphabetical') {
      return 3;
    }
    if (low == 'oldest') {
      return 4;
    }
    return 5;
  }

  static List<DiscoverCatalogGroup> group(List<CatalogRef> catalogs) {
    if (catalogs.isEmpty) return const [];
    final buckets = <String, ({String label, Addon addon, List<({CatalogRef ref, String feed})> items})>{};
    final order = <String>[];
    for (final r in catalogs) {
      final isPlugin = r.addon.plugins && r.catalog.id.contains('/');
      final String key;
      final String groupLabel;
      final String feedLabel;
      if (isPlugin) {
        final sep = r.catalog.name.indexOf(' · ');
        if (sep > 0) {
          groupLabel = r.catalog.name.substring(0, sep).trim();
          feedLabel = r.catalog.name.substring(sep + 3).trim();
        } else {
          final plain = PluginCatalogs.plainName(r.catalog.name);
          groupLabel = plain.isNotEmpty ? plain : r.addon.name;
          feedLabel = r.catalog.name.isNotEmpty ? r.catalog.name : MetaAddons.typeLabel(r.catalog.type);
        }
        final pluginId = r.catalog.id.substring(0, r.catalog.id.indexOf('/'));
        key = 'plugin:${groupLabel.trim().toLowerCase().isNotEmpty ? groupLabel.trim().toLowerCase() : pluginId.toLowerCase()}';
      } else {
        key = '${r.addon.manifestUrl}|addon';
        groupLabel = r.addon.name;
        feedLabel = r.catalog.name.isNotEmpty ? r.catalog.name : MetaAddons.typeLabel(r.catalog.type);
      }
      final existing = buckets[key];
      if (existing == null) {
        order.add(key);
        buckets[key] = (label: groupLabel, addon: r.addon, items: [(ref: r, feed: feedLabel)]);
      } else {
        existing.items.add((ref: r, feed: feedLabel));
      }
    }

    final out = <DiscoverCatalogGroup>[];
    for (final key in order) {
      final b = buckets[key]!;
      final counts = <String, int>{};
      for (final item in b.items) {
        final low = item.feed.toLowerCase();
        counts[low] = (counts[low] ?? 0) + 1;
      }
      final indexed = [
        for (var i = 0; i < b.items.length; i++)
          (
            index: i,
            rank: _feedRank(b.items[i].feed),
            ref: b.items[i].ref,
            label: (counts[b.items[i].feed.toLowerCase()] ?? 0) > 1
                ? '${b.items[i].feed} · ${MetaAddons.typeLabel(b.items[i].ref.catalog.type)}'
                : b.items[i].feed,
          ),
      ]..sort((a, c) => a.rank != c.rank ? a.rank.compareTo(c.rank) : a.index.compareTo(c.index));

      out.add(
        DiscoverCatalogGroup(
          key: key,
          label: b.label,
          addon: b.addon,
          feeds: [for (final e in indexed) (ref: e.ref, label: e.label)],
          note: null,
        ),
      );
    }
    return out;
  }
}

/// Browse everything on TMDB: a filter column on the left, sort pills and an endless poster grid
/// on the right. On tablets and phones the filters live in a sheet. With metadata addons on, a
/// row of their catalogs above lets you browse one of those instead (its genres in place of the
/// sort and filters); with TMDB off, only those.
class DiscoverPage extends StatefulWidget {
  const DiscoverPage({
    super.key,
    this.title = 'Discover',
    this.subtitle = 'Movies and TV shows',
    this.initial = const DiscoverQuery(),
    this.logo,
    this.catalog,
    this.genre,
  });

  final String title;
  final String subtitle;
  final DiscoverQuery initial;

  /// Studio / network logo shown above the title.
  final String? logo;

  /// Opens on one of your metadata addons' catalogs, at [genre] when given.
  final CatalogRef? catalog;
  final String? genre;

  @override
  State<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends State<DiscoverPage> {
  /// The addon catalogs this page can show (its type's, for the Movies and TV Shows pages).
  /// None on a page that is TMDB's own (a studio, a service, a genre of TMDB's). Read again when
  /// your addons change in Settings (a section's page stays while you're away from it).
  late List<CatalogRef> _catalogs = _fitting();
  late List<DiscoverCatalogGroup> _groups = DiscoverCatalogGroup.group(_catalogs);

  static bool _isShortsCatalog(AddonCatalog c) =>
      c.type == 'shorts' || c.type == 'short' || c.name.toLowerCase().contains('short');

  bool get _hasTmdbFeed => Addons.tmdbOn && widget.initial.type != MediaType.shorts;

  List<CatalogRef> _fitting() {
    final q = widget.initial;
    final opened = widget.catalog;
    final tmdbOnly = opened == null &&
        (widget.logo != null ||
            q.countries.isNotEmpty ||
            q.providers.isNotEmpty ||
            q.companies.isNotEmpty ||
            q.networks.isNotEmpty ||
            q.hasGenres);
    if (tmdbOnly && Addons.tmdbOn) return const <CatalogRef>[];
    bool fits(AddonCatalog c, Addon addon) {
      if (opened != null) {
        if (Addons.isAnimeCatalog(opened.addon, opened.catalog)) return Addons.isAnimeCatalog(addon, c);
        if (_isShortsCatalog(opened.catalog)) return _isShortsCatalog(c);
        if (opened.catalog.type == 'movie') return c.type == 'movie' && !Addons.isAnimeCatalog(addon, c);
        return c.type != 'movie' && !_isShortsCatalog(c) && !Addons.isAnimeCatalog(addon, c);
      }
      return switch (q.type) {
        MediaType.movie => c.type == 'movie' && !Addons.isAnimeCatalog(addon, c),
        MediaType.shorts => _isShortsCatalog(c),
        MediaType.tv => c.type != 'movie' && !_isShortsCatalog(c) && !Addons.isAnimeCatalog(addon, c),
        MediaType.all => true,
      };
    }

    final allowAdult = AppSettings.showAdultHomeCatalogs.value;
    final all = [
      for (final r in MetaAddons.catalogs)
        if (r.catalog.browsable &&
            fits(r.catalog, r.addon) &&
            (allowAdult || (!r.catalog.isAdult && (r.addon.plugins || !r.addon.isAdult))))
          r,
    ];
    return [if (opened != null && !all.contains(opened)) opened, ...all];
  }

  SectionExtensionKind? get _extensionKind => switch (widget.initial.type) {
    MediaType.movie => SectionExtensionKind.movies,
    MediaType.tv => SectionExtensionKind.tv,
    MediaType.shorts => SectionExtensionKind.shorts,
    MediaType.all => null,
  };
  /// Where it starts: the catalog asked for, or with TMDB off the first group's default feed.
  late final CatalogRef? _first = widget.catalog ?? (_hasTmdbFeed ? null : _groups.firstOrNull?.defaultCatalog);

  /// TMDB is off and none of your catalogs fits this page: nothing to ask anyone.
  bool get _empty => !_hasTmdbFeed && (_made?.catalog ?? _first) == null && _catalogs.isEmpty;

  DiscoverCatalogGroup? _groupFor(CatalogRef? cat) {
    if (cat == null) return null;
    for (final g in _groups) {
      if (g.contains(cat)) return g;
    }
    return null;
  }

  /// Your addons changed: the catalogs on offer follow, and what's on show moves to one that is
  /// still there (TMDB turned off: the first catalog; back on, or the catalog gone: TMDB).
  void _onAddons() {
    if (!mounted) return;
    if (afterBuild(_onAddons)) return;
    setState(() {
      _catalogs = _fitting();
      _groups = DiscoverCatalogGroup.group(_catalogs);
      final made = _made;
      if (made == null) return;
      final cat = made.catalog;
      if (cat != null && !_catalogs.contains(cat)) {
        _browse(_hasTmdbFeed ? null : _groups.firstOrNull?.defaultCatalog);
      } else if (cat == null && !_hasTmdbFeed && _groups.isNotEmpty) {
        _browse(_groups.first.defaultCatalog);
      }
    });
  }

  DiscoverController? _made;
  DiscoverController get _c => _made ??= DiscoverController(
    widget.initial,
    _first,
    widget.genre ?? (_first?.catalog.genreRequired == true ? _first!.catalog.genres.firstOrNull : null),
  );
  final _scroll = ScrollController();
  final _filterScroll = ScrollController();
  final _search = TextEditingController();

  void _browse(CatalogRef? r) {
    _c.browse(r, genre: r != null && r.catalog.genreRequired ? r.catalog.genres.firstOrNull : null);
    if (_scroll.hasClients && _scroll.offset > 0) {
      _scroll.animateTo(0, duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
    }
  }

  void _pickGroup(DiscoverCatalogGroup? g) {
    if (g == null) {
      _browse(null);
      return;
    }
    if (g.contains(_c.catalog)) return;
    _browse(g.defaultCatalog);
  }

  void _pickFeed(CatalogRef next) {
    final currentGenre = _c.genre;
    final preserved = currentGenre != null && next.catalog.genres.contains(currentGenre) ? currentGenre : null;
    final genre = preserved ?? (next.catalog.genreRequired ? next.catalog.genres.firstOrNull : null);
    _c.browse(next, genre: genre);
    if (_scroll.hasClients && _scroll.offset > 0) {
      _scroll.animateTo(0, duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
    }
  }

  void _pickGenre(String? g) {
    final r = _c.catalog;
    if (r == null) return;
    _c.browse(r, genre: g);
    if (_scroll.hasClients && _scroll.offset > 0) {
      _scroll.animateTo(0, duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
    }
  }

  /// TMDB can be reached again (data/catalog/tmdb_reach.dart): a page that failed asks again; one
  /// still on its way asks again if it fails.
  void _onReach() {
    final c = _made;
    if (!mounted || c == null || c.catalog != null) return;
    if (c.loading) {
      if (!_waiting) c.addListener(_afterLoad);
      _waiting = true;
    } else if (c.error != null) {
      c.retry();
    }
  }

  bool _waiting = false;
  void _afterLoad() {
    final c = _made;
    if (c == null || c.loading) return;
    c.removeListener(_afterLoad);
    _waiting = false;
    if (mounted && c.error != null) c.retry();
  }

  @override
  void initState() {
    super.initState();
    installTmdbHelp();
    TmdbReach.retry.addListener(_onReach);
    Addons.list.addListener(_onAddons);
    AppSettings.showAdultHomeCatalogs.addListener(_onAddons);
    _search.addListener(() => _c.setSearch(_search.text, debounce: true));
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 1000) _c.loadMore();
    });
  }

  @override
  void dispose() {
    TmdbReach.retry.removeListener(_onReach);
    Addons.list.removeListener(_onAddons);
    AppSettings.showAdultHomeCatalogs.removeListener(_onAddons);
    _made?.dispose();
    _search.dispose();
    _scroll.dispose();
    _filterScroll.dispose();
    super.dispose();
  }

  // With short pages (dense TMDB genre filters, or short initial extension pages on wide screens),
  // a single batch may leave the viewport short of scroll threshold; auto-load up to a cap.
  int _fillFor = -1, _fills = 0;
  void _fill() {
    final c = _c, q = c.query;
    if (c.loading || !c.hasMore || c.error != null) return;
    final tmdbAuto = c.catalog == null && q.sides.any((tv) => q.genreAsks(tv: tv).check);
    final catAuto = c.catalog != null && _scroll.hasClients && _scroll.position.extentAfter < 1000;
    if (!tmdbAuto && !catAuto) return;
    if (_fillFor != c.generation) {
      _fillFor = c.generation;
      _fills = 0;
    }
    if (_fills >= (c.catalog != null ? 2 : 4)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || c.loading || !_scroll.hasClients || _scroll.position.extentAfter >= 1000) return;
      _fills++;
      c.loadMore();
    });
  }

  void _apply(DiscoverQuery q, {bool debounce = false}) {
    if (q.type == MediaType.shorts) {
      final shorts = [
        for (final r in MetaAddons.catalogs)
          if (r.catalog.browsable && _isShortsCatalog(r.catalog)) r,
      ];
      if (shorts.isNotEmpty) {
        _browse(shorts.first);
      } else {
        showToast(
          context,
          Text(tr('No Shorts sources installed. Open Browse plugins > Shorts to install DramaBox or ReelShort.'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          icon: Icons.smart_display_rounded,
        );
      }
      return;
    }
    _c.update(q, debounce: debounce);
    if (_scroll.hasClients && _scroll.offset > 0) {
      _scroll.animateTo(0, duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
    }
  }

  String get _applyButtonLabel => trn(_c.total, 'Show {n} titles', 'Show {n} titles', {'n': fmtThousands(_c.total)});

  /// Desktop: a panel that slides in from the right edge, results stay visible beside it.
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
            width: 400,
            decoration: Look.box(color: Look.fill),
            child: ListenableBuilder(
              listenable: _c,
              builder: (context, _) {
                return Column(children: [
                  Padding(
                    padding: EdgeInsetsDirectional.fromSTEB(24, Layout.topChrome(context) + 8, 12, 4),
                    child: Row(children: [
                      Icon(Icons.tune_rounded, size: 20, color: VyseColors.accent),
                      const SizedBox(width: 10),
                      Expanded(child: Text(tr('Filters'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800))),
                      if (_c.query.activeFilters > 0)
                        TextButton(
                          onPressed: () => _apply(_c.query.cleared()),
                          child: Text(tr('Clear all')),
                        ),
                      IconButton(
                        onPressed: () => Navigator.pop(panel),
                        icon: Icon(Icons.close_rounded, color: VyseColors.textDim),
                      ),
                    ]),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      controller: _filterScroll,
                      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                      child: _FilterPanel(query: _c.query, onChanged: _apply),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
                    child: Pressable(
                      onTap: () => Navigator.pop(panel),
                      builder: (context, hovered, pressed) => Squish(
                        scale: pressed ? .97 : 1,
                        duration: const Duration(milliseconds: 120),
                        child: Container(
                          height: 46,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: hovered ? Colors.white : const Color(0xFFF1F1F5),
                            borderRadius: BorderRadius.circular(23),
                          ),
                          child: _c.initialLoading || _c.reloading
                              ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                              : ownText(_applyButtonLabel,
                                  style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w700, fontSize: 14)),
                        ),
                      ),
                    ),
                  ),
                ]);
              },
            ),
          ),
        ),
      ),
    );
  }

  void _openFilterSheet() {
    showVyseSheet<void>(
      context: context,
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
          child: ListenableBuilder(
            listenable: _c,
            builder: (context, _) {
              return Column(children: [
                Expanded(
                  child: ListView(controller: sc, padding: const EdgeInsets.fromLTRB(18, 10, 18, 18), children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(color: VyseColors.strokeHi, borderRadius: BorderRadius.circular(2)),
                      ),
                    ),
                    const SizedBox(height: 14),
                    _FilterPanel(query: _c.query, onChanged: _apply),
                  ]),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 8, 18, 14),
                    child: Pressable(
                      onTap: () => Navigator.pop(sheet),
                      builder: (context, hovered, pressed) => Squish(
                        scale: pressed ? .97 : 1,
                        duration: const Duration(milliseconds: 120),
                        child: Container(
                          height: 46,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                          child: _c.initialLoading || _c.reloading
                              ? const SizedBox.square(
                                  dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                              : ownText(_applyButtonLabel,
                                  style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w700, fontSize: 14)),
                        ),
                      ),
                    ),
                  ),
                ),
              ]);
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Layout.of(context) == FormFactor.desktop;
    final top = Layout.topChrome(context) + (Layout.isPhone(context) ? 12 : 26);

    if (_empty) {
      final phone = Layout.isPhone(context);
      final isShorts = widget.initial.type == MediaType.shorts;
      final extKind = _extensionKind;
      return ColoredBox(
        color: Ambient.base(context),
        child: ListView(
          padding: EdgeInsetsDirectional.fromSTEB(phone ? 16.0 : Layout.inset(context), top, phone ? 16.0 : 40.0, 40),
          children: [
            _Header(
              title: tr(widget.title),
              subtitle: tr('From your addons'),
              total: 0,
              logo: null,
              extensionsKind: widget.logo == null ? extKind : null,
            ),
            NoMetadata(
              compact: true,
              message: isShorts
                  ? tr('No Shorts sources installed yet. Install DramaBox, ReelShort, or ShortTV in Browse plugins.')
                  : tr('TMDB is off and none of your metadata addons has a catalog for this page. Turn one on in Settings > Sources > Addons.'),
            ),
            if (extKind != null || isShorts) ...[
              const SizedBox(height: 16),
              Center(
                child: Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    if (extKind != null)
                      PillButton(
                        label: tr('Add {label} extension', {'label': extKind.label}),
                        icon: Icons.extension_outlined,
                        primary: true,
                        onTap: () => showSectionExtensionsDialog(context, kind: extKind),
                      ),
                    if (isShorts)
                      PillButton(
                        label: tr('Browse Shorts plugins'),
                        icon: Icons.extension_rounded,
                        primary: extKind == null,
                        onTap: () => Navigator.of(context).push(ShellRoute<void>(child: const PluginIndexPage(shortsOnly: true))),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      );
    }

    return ColoredBox(
      color: Ambient.base(context),
      child: Stack(children: [
        // Soft haze in the theme's accent, in the corner so the page isn't a flat slab.
        ListenableBuilder(
          listenable: _c,
          builder: (context, _) {
            _fill();
            final cat = _c.catalog;
            final group = _groupFor(cat);
            final feeds = group?.feeds ?? (cat == null ? const <({CatalogRef ref, String label})>[] : [(ref: cat, label: cat.catalog.name)]);
            // TMDB (while it's on and applicable) and grouped extension sources, when there's a choice
            final choices = (_hasTmdbFeed && widget.catalog == null ? 1 : 0) + _groups.length;
            final first = _c.items.firstOrNull;
            return LitBy(art: _deckOn(_c) ? null : first?.backdrop('w780') ?? first?.poster(), child: _Results(
              controller: _c,
              scroll: _scroll,
              top: top,
              header: _Header(
                title: tr(widget.title),
                subtitle: cat == null ? tr(widget.subtitle) : tr('From {label}', {'label': group?.label ?? cat.addon.name}),
                total: _c.total,
                logo: widget.logo,
                extensionsKind: widget.catalog == null && widget.logo == null ? _extensionKind : null,
                onOpenCatalog: _browse,
              ),
              searchController: _search,
              searchHint: cat != null ? tr('Search {label}', {'label': group?.label ?? cat.addon.name}) : tr('Search {tr}', {'tr': tr(widget.title)}),
              onSearchSubmit: (v) => _c.setSearch(v, debounce: false),
              onClearSearch: () {
                _search.clear();
                _c.setSearch('', debounce: false);
              },
              onApply: _apply,
              onOpenFilters: desktop ? _openFilterDrawer : _openFilterSheet,
              sources: choices < 2
                  ? null
                  : PickMenu<String>(
                      name: tr('Source'),
                      options: [
                        if (_hasTmdbFeed && widget.catalog == null) (value: 'tmdb', label: 'TMDB', note: null),
                        for (final g in _groups) (value: g.key, label: g.label, note: g.note),
                      ],
                      selected: group?.key ?? 'tmdb',
                      onPick: (k) => _pickGroup(k == 'tmdb' ? null : _groups.firstWhere((g) => g.key == k)),
                    ),
              extensionFeeds: cat == null ? null : feeds,
              selectedGenre: _c.genre,
              onPickFeed: _pickFeed,
              onPickGenre: _pickGenre,
              initialType: widget.initial.type,
            ));
          },
        ),
      ]),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.title,
    required this.subtitle,
    required this.total,
    this.logo,
    this.extensionsKind,
    this.onOpenCatalog,
  });
  final String title;
  final String subtitle;
  final int total;
  final String? logo;
  final SectionExtensionKind? extensionsKind;
  final ValueChanged<CatalogRef>? onOpenCatalog;

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.of(context).canPop();
    final phone = Layout.isPhone(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (canPop) ...[
        Transform.translate(offset: Offset(-8 * onward, 0), child: _BackLink(onTap: () => Navigator.of(context).maybePop())),
        const SizedBox(height: 10),
      ],
      if (logo != null) ...[
        FadeSlideIn(offset: 10, child: StudioLogo(url: logo!, height: phone ? 46 : 56)),
        const SizedBox(height: 14),
      ],
      FadeSlideIn(
        offset: 10,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: ownText(title, style: Look.display(phone ? 34 : 44)),
            ),
            if (extensionsKind != null) ...[
              const SizedBox(width: 12),
              PillButton(
                label: tr('Extensions'),
                icon: Icons.extension_outlined,
                onTap: () => showSectionExtensionsDialog(context, kind: extensionsKind!, onOpenCatalog: onOpenCatalog),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 6),
      FadeSlideIn(
        delay: const Duration(milliseconds: 60),
        offset: 8,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(
            child: ownText(subtitle,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: VyseColors.textDim, fontSize: 13)),
          ),
          if (total > 0) ...[
            Text('  ·  ', style: TextStyle(color: VyseColors.textFaint, fontSize: 13)),
            // Count rolls to the new number instead of jumping.
            TweenAnimationBuilder<double>(
              tween: Tween(end: total.toDouble()),
              duration: const Duration(milliseconds: 700),
              curve: Curves.easeOutCubic,
              builder: (_, v, _) => Text(trn(v.round(), '{n} title', '{n} titles', {'n': fmtThousands(v.round())}),
                  style: TextStyle(color: VyseColors.textFaint, fontSize: 13, fontFeatures: [FontFeature.tabularFigures()])),
            ),
          ],
        ]),
      ),
    ]);
  }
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
            borderRadius: BorderRadius.circular(Look.chip),
            color: hovered ? Look.fillHover : Colors.transparent,
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.chevron_left_rounded, size: 20, color: hovered ? VyseColors.text : VyseColors.textDim),
            Text(tr('Back'),
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: hovered ? VyseColors.text : VyseColors.textDim)),
          ]),
        ),
      );
}

// ───────────────────────── Results column ─────────────────────────

/// Whether the page opens with its deck (widgets/cover_deck.dart): what it shows is upright
/// posters, and nothing is being searched for.
bool _deckOn(DiscoverController c) =>
    c.search.isEmpty && c.error == null && (c.catalog == null || MetaAddons.shapeOf(c.catalog!) == 'poster') && (c.items.length >= _deckFrom || c.initialLoading || (c.items.isEmpty && c.loading));

/// Fewer titles than this go straight to the grid. With as many, the first are in the deck and
/// the grid goes on from there.
const _deckFrom = 16;

class _Results extends StatelessWidget {
  const _Results({
    required this.controller,
    required this.scroll,
    required this.top,
    required this.header,
    required this.searchController,
    required this.searchHint,
    required this.onSearchSubmit,
    required this.onClearSearch,
    required this.onApply,
    required this.onOpenFilters,
    this.sources,
    this.extensionFeeds,
    this.selectedGenre,
    this.onPickFeed,
    this.onPickGenre,
    this.initialType = MediaType.all,
  });

  /// What the page is for: All offers films and series to pick between.
  final MediaType initialType;

  final DiscoverController controller;
  final ScrollController scroll;
  final double top;
  final Widget? header;
  final TextEditingController searchController;
  final String searchHint;
  final ValueChanged<String> onSearchSubmit;
  final VoidCallback onClearSearch;
  final void Function(DiscoverQuery q, {bool debounce}) onApply;
  final VoidCallback onOpenFilters;

  /// The menu of sources to browse (TMDB + extensions), when there's a choice.
  final Widget? sources;

  /// The selected extension's feeds (e.g., Popular, Latest, Recently Uploaded).
  final List<({CatalogRef ref, String label})>? extensionFeeds;
  final String? selectedGenre;
  final ValueChanged<CatalogRef>? onPickFeed;
  final ValueChanged<String?>? onPickGenre;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final q = c.query;
    final cat = c.catalog;
    final phone = Layout.isPhone(context);
    final ff = Layout.of(context);
    final side = phone ? 16.0 : Layout.inset(context);
    final right = phone ? 16.0 : 40.0;

    final maxExtent = switch (ff) {
      FormFactor.phone => 128.0,
      FormFactor.tablet => 160.0,
      FormFactor.desktop => (MediaQuery.sizeOf(context).width * .11).clamp(160.0, 210.0),
    };

    return PageScrollbar(
      controller: scroll,
      child: CustomScrollView(controller: scroll, slivers: [
        SliverPadding(
          padding: EdgeInsetsDirectional.fromSTEB(side, top, right, 0),
          sliver: SliverToBoxAdapter(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (header != null) ...[header!, const SizedBox(height: 20)],
              if (phone) ...[
                VyseSearchField(
                  controller: searchController,
                  hint: searchHint,
                  height: 44,
                  busy: c.reloading && c.search.isNotEmpty,
                  onSubmit: onSearchSubmit,
                ),
                const SizedBox(height: 18),
              ],
              if (_deckOn(c)) ...[
                CoverDeck(
                  items: [
                    for (final (i, m) in c.items.take(c.items.length >= _deckFrom ? CoverDeck.most : 0).indexed)
                      DeckItem(
                        id: m.key,
                        title: m.shown,
                        cover: m.poster('w500'),
                        art: m.backdrop('w780') ?? m.poster(),
                        kicker: cat != null ? cat.catalog.name : '${q.sort.label}  ·  ${i + 1}',
                        meta: [m.kind, ?m.year, if (m.rating > 0) '★ ${m.rating.toStringAsFixed(1)}'].join('  ·  '),
                        about: m.overview,
                        media: m,
                        action: tr('See it'),
                        icon: Icons.arrow_forward_rounded,
                        onOpen: () => openDetails(context, m),
                      ),
                  ],
                ),
                SizedBox(height: phone ? 24 : 30),
              ],
              _bar(context, phone),
              if (cat == null) _ActiveFilters(query: q, onChanged: onApply),
              const SizedBox(height: 16),
              // Thin progress line while a new result set is on its way.
              AnimatedOpacity(
                opacity: c.reloading ? 1 : 0,
                duration: const Duration(milliseconds: 200),
                child: ClipRRect(
                  borderRadius: BorderRadius.all(Radius.circular(2)),
                  child: LinearProgressIndicator(
                    minHeight: 2,
                    color: VyseColors.accent,
                    backgroundColor: Color(0x14FFFFFF),
                  ),
                ),
              ),
              const SizedBox(height: 10),
            ]),
          ),
        ),
        SliverPadding(
          padding: EdgeInsetsDirectional.fromSTEB(side, 0, right, 0),
          // (names under posters: Settings > Appearance > Home, followed at once)
          sliver: ValueListenableBuilder<bool>(
            valueListenable: PosterNames.changes,
            builder: (context, _, _) => _grid(context, maxExtent),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsetsDirectional.fromSTEB(side, 24, right, phone ? 110 + MediaQuery.paddingOf(context).bottom : 48),
            child: _footer(context),
          ),
        ),
      ]),
    );
  }

  static List<Pick<MediaType>> get _kinds => [
    (value: MediaType.all, label: tr('Everything'), note: null),
    (value: MediaType.movie, label: tr('Films'), note: null),
    (value: MediaType.tv, label: tr('Series'), note: null),
  ];

  /// What to show, in one row: the kind, the genre, the order and where from; search and the
  /// rest of the filters at its end. An addon's catalog has its own genres and feeds in their
  /// place, and nothing more to filter by.
  Widget _bar(BuildContext context, bool phone) {
    final q = controller.query;
    final cat = controller.catalog;
    final feeds = extensionFeeds ?? const [];
    final picked = {...q.genres, ...q.genresAnd, ...q.genresNot};
    void kind(MediaType t) => onApply(q.copyWith(type: t).availableGenresOnly());
    return BrowseBar(
      kinds: cat != null || initialType != MediaType.all
          ? null
          : (context, wide) => wide
                ? KindWords(options: _kinds, selected: q.type, onPick: kind)
                : PickMenu(name: tr('Show'), options: _kinds, selected: q.type, onPick: kind),
      menus: [
        if (cat == null) ...[
          PickMenu<String>(
            name: tr('Genre'),
            entry: true,
            resting: '',
            options: [
              (value: '', label: tr('Any genre'), note: null),
              for (final g in discoverGenres) if (q.genreAvailable(g)) (value: g.name, label: tr(g.name), note: null),
            ],
            selected: picked.length == 1 ? picked.first : '',
            label: picked.length > 1 ? trn(picked.length, '{n} picked', '{n} picked') : (q.genresNot.isNotEmpty ? tr('Not {first}', {'first': tr(picked.first)}) : null),
            onPick: (g) => onApply(q.copyWith(genres: g.isEmpty ? const {} : {g}, genresAnd: const {}, genresNot: const {})),
          ),
          PickMenu<SortBy>(
            name: tr('Sort'),
            options: [for (final s in SortBy.values) (value: s, label: s.label, note: null)],
            selected: q.sort,
            onPick: (s) => onApply(q.copyWith(sort: s)),
          ),
        ] else ...[
          if (cat.catalog.genres.isNotEmpty)
            PickMenu<String>(
              name: tr('Genre'),
              entry: true,
              resting: '',
              options: [
                if (!cat.catalog.genreRequired) (value: '', label: tr('Any genre'), note: null),
                for (final g in cat.catalog.genres) (value: g, label: tr(g), note: null),
              ],
              selected: selectedGenre ?? '',
              onPick: (g) => onPickGenre?.call(g.isEmpty ? null : g),
            ),
          if (feeds.length > 1)
            PickMenu<CatalogRef>(
              name: tr('List'),
              entry: cat.catalog.genres.isEmpty,
              options: [for (final f in feeds) (value: f.ref, label: f.label, note: null)],
              selected: cat,
              onPick: (r) => onPickFeed?.call(r),
            ),
        ],
        ?sources,
      ],
      trailing: [
        if (!phone)
          SizedBox(
            width: 220,
            child: VyseSearchField(
              controller: searchController,
              hint: tr('Search'),
              height: 40,
              busy: controller.reloading && controller.search.isNotEmpty,
              onSubmit: onSearchSubmit,
            ),
          ),
        if (cat == null) FiltersButton(key: const ValueKey('filters'), count: q.activeFilters, onTap: onOpenFilters),
      ],
    );
  }

  Widget _grid(BuildContext context, double maxExtent) {
    final c = controller;
    // an addon catalog of square or landscape pictures: cards of that shape
    final shape = c.catalog == null ? 'poster' : MetaAddons.shapeOf(c.catalog!);
    // each title's name under its card, the same height under every one (the rows stay level)
    final named = PosterNames.on;
    final nameH = named ? CardName.heightOf(context) : 0.0;
    final delegate = PosterGridDelegate(
      maxCrossAxisExtent: maxExtent * switch (shape) { 'landscape' => 1.8, 'square' => 1.15, _ => 1.0 },
      aspectRatio: switch (shape) { 'landscape' => 16 / 9, 'square' => 1.0, _ => 2 / 3 },
      extra: nameH,
      mainAxisSpacing: 14,
      crossAxisSpacing: 12,
    );

    if (c.initialLoading || (c.items.isEmpty && c.loading)) {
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

    final cat = c.catalog;
    if (c.items.isEmpty && c.error == null && c.search.isNotEmpty) {
      return SliverToBoxAdapter(
        child: _Message(
          icon: Icons.search_off_rounded,
          title: tr('Nothing matches "{search}"', {'search': c.search}),
          body: cat != null ? tr('{name} found no matching titles.', {'name': cat.addon.name}) : tr('Try another search term or adjust filters.'),
          action: tr('Clear search'),
          onAction: onClearSearch,
        ),
      );
    }

    if (c.items.isEmpty && cat != null) {
      return SliverToBoxAdapter(
        child: _Message(
          icon: c.error != null ? Icons.wifi_off_rounded : Icons.travel_explore_rounded,
          title: c.error != null ? tr("Couldn't reach {name}", {'name': cat.addon.name}) : tr('Nothing here'),
          body: c.error != null ? tr('Check your connection and try again.') : (c.genre == null ? tr('{name} lists nothing here.', {'name': cat.addon.name}) : tr('{name} lists nothing here for {genre}.', {'name': cat.addon.name, 'genre': tr(c.genre!)})),
          action: tr('Retry'),
          onAction: c.retry,
        ),
      );
    }

    if (c.items.isEmpty) {
      return SliverToBoxAdapter(
        child: c.error != null
            ? ValueListenableBuilder<bool>(
                // (with no network at all it says so: nothing VyseTV changes would help)
                valueListenable: TmdbReach.offline,
                builder: (context, offline, _) => _Message(
                  icon: Icons.wifi_off_rounded,
                  title: offline ? tr("You're offline") : tr("Couldn't reach TMDB"),
                  body: offline ? tr('Connect to the internet and try again.') : tr('Check your connection and try again.'),
                  action: tr('Retry'),
                  onAction: c.retry,
                ),
              )
            : _Message(
                icon: Icons.travel_explore_rounded,
                title: tr('Nothing matches these filters'),
                body: tr('Try widening the years, lowering the rating, or removing a genre.'),
                action: tr('Clear filters'),
                onAction: () => onApply(c.query.cleared()),
              ),
      );
    }

    // (the first of them are in the deck)
    final from = _deckOn(c) ? CoverDeck.most : 0;
    return SliverAnimatedOpacity(
      opacity: c.reloading ? .35 : 1,
      duration: const Duration(milliseconds: 220),
      sliver: SliverGrid(
        gridDelegate: delegate,
        delegate: SliverChildBuilderDelegate(
          (_, i) {
            final m = c.items[from + i];
            return FadeSlideIn(
              key: ValueKey('${c.generation}/${m.key}'),
              delay: Duration(milliseconds: 22 * (i % 20)),
              offset: 12,
              child: _DiscoverCard(media: m, showKind: cat == null && c.query.type == MediaType.all, named: named),
            );
          },
          childCount: c.items.length - from,
        ),
      ),
    );
  }

  Widget _footer(BuildContext context) {
    final c = controller;
    if (c.items.isEmpty) return const SizedBox.shrink();
    if (c.error != null) {
      return Center(child: TextButton(onPressed: c.retry, child: Text(tr("Couldn't load more · Retry"))));
    }
    if (c.loading && !c.reloading) {
      return Center(
        child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: VyseColors.accent)),
      );
    }
    if (!c.hasMore) {
      return Center(
        child: Text(tr("That's everything"), style: TextStyle(color: VyseColors.textFaint, fontSize: 12)),
      );
    }
    return const SizedBox(height: 22);
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.title, required this.body, required this.action, required this.onAction});
  final IconData icon;
  final String title;
  final String body;
  final String action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) => FadeSlideIn(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 70),
          child: Column(children: [
            Container(
              width: 64,
              height: 64,
              decoration: Look.box(shape: BoxShape.circle, color: VyseColors.ink.withValues(alpha: .05)),
              child: Icon(icon, size: 28, color: VyseColors.textDim),
            ),
            const SizedBox(height: 16),
            ownText(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            ownText(body, textAlign: TextAlign.center, style: TextStyle(color: VyseColors.textDim, fontSize: 13)),
            const SizedBox(height: 18),
            _Chip(label: action, selected: true, onTap: onAction),
          ]),
        ),
      );
}

class _DiscoverCard extends StatelessWidget {
  const _DiscoverCard({required this.media, required this.showKind, this.named = false});
  final Media media;
  final bool showKind;

  /// Its name and year under it ([PosterNames]); under the mouse only its rating then.
  final bool named;

  @override
  Widget build(BuildContext context) => InLanguage(media: media, builder: _drawn);

  Widget _drawn(BuildContext context) {
    final tag = 'discover/${media.key}';
    return OutlineCard(
      label: media.shown,
      art: media.backdrop('w780') ?? media.poster(),
      onTap: () => openDetails(context, media, heroTag: tag),
      below: named ? CardName(title: media.shown, detail: media.year ?? media.kind) : null,
      builder: (hovered) => Stack(fit: StackFit.expand, children: [
        // Decoded at the card's size (an addon's poster can be 2000 pixels wide), worked out
        // outside the Hero so that its flight back keeps this very copy.
        LayoutBuilder(
          builder: (context, c) => Hero(
            tag: tag,
            child: media.poster() == null
                ? Container(
                    color: VyseColors.surfaceHi,
                    padding: const EdgeInsets.all(12),
                    alignment: Alignment.center,
                    child: ownText(media.shown,
                        textAlign: TextAlign.center,
                        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: VyseColors.textDim)),
                  )
                : CachedNetworkImage(
                    imageUrl: media.poster()!,
                    httpHeaders: NetImage.effectiveHeaders(media.poster()!),
                    fit: BoxFit.cover,
                    memCacheWidth: NetImage.note(media.poster()!, decodeWidth(context, coverWidth(c))),
                    fadeInDuration: const Duration(milliseconds: 300),
                    placeholder: (_, _) => ColoredBox(color: VyseColors.surface),
                    errorWidget: (_, _, _) => ColoredBox(color: VyseColors.surface),
                  ),
          ),
        ),
        AnimatedOpacity(
          opacity: hovered ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          child: const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.center,
                colors: [Color(0xF0000000), Color(0x00000000)],
              ),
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
                // (named: the name is under the card already)
                if (!named) ...[
                  ownText(media.shown,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, height: 1.2, color: Colors.white)),
                  const SizedBox(height: 3),
                ],
                Row(children: [
                  if (!named) ownText(media.year ?? '—', style: TextStyle(fontSize: 10.5, color: VyseColors.textDim)),
                  const Spacer(),
                  const Icon(Icons.star_rounded, size: 12, color: VyseColors.star),
                  const SizedBox(width: 2),
                  ownText(media.rating.toStringAsFixed(1), style: const TextStyle(fontSize: 10.5, color: VyseColors.star)),
                ]),
              ]),
            ),
          ),
        ),
        if (showKind && media.isTv)
          PositionedDirectional(
            top: 7,
            start: 7,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
              decoration: BoxDecoration(color: Colors.black.withValues(alpha: .6), borderRadius: BorderRadius.circular(4)),
              child: Text(trAs('Series (one)', 'Series'), style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800, letterSpacing: tracking(.4), color: Colors.white)),
            ),
          ),
      ]),
    );
  }
}

// ───────────────────────── Addon catalogs ─────────────────────────

/// Horizontally scrollable pill switcher between a primary source ([defaultLabel], when
/// [includeDefault] is true) and grouped extension sources ([groups]).
class CatalogBar extends StatelessWidget {
  const CatalogBar({
    super.key,
    required this.groups,
    required this.includeDefault,
    required this.selectedGroup,
    required this.onPickGroup,
    this.defaultLabel = 'TMDB',
    this.includeAll = false,
    this.allSelected = false,
    this.onPickAll,
  });
  final List<DiscoverCatalogGroup> groups;
  final bool includeDefault;
  final DiscoverCatalogGroup? selectedGroup;
  final ValueChanged<DiscoverCatalogGroup?> onPickGroup;
  final String defaultLabel;
  final bool includeAll;
  final bool allSelected;
  final VoidCallback? onPickAll;

  @override
  Widget build(BuildContext context) {
    final selectedKey = allSelected && includeAll
        ? 'all'
        : (selectedGroup?.key ?? (includeDefault ? 'default' : (includeAll ? 'all' : 'default')));
    return _PillRow(
      options: [
        if (includeAll) (key: 'all', label: 'All', note: null),
        if (includeDefault) (key: 'default', label: defaultLabel, note: null),
        for (final g in groups) (key: g.key, label: g.label, note: g.note),
      ],
      selected: selectedKey,
      onPick: (k) {
        if (k == 'all') {
          onPickAll?.call();
          return;
        }
        onPickGroup(k == 'default' ? null : groups.firstWhere((g) => g.key == k));
      },
    );
  }
}

/// An extension's feeds (e.g., Popular, Latest, Recently Uploaded) shown in the same spot as
/// TMDB/AniList's sort bar. Public wrapper so [AnimePage] reuses [_FeedBar].
class CatalogFeedBar extends StatelessWidget {
  const CatalogFeedBar({super.key, required this.feeds, required this.selected, required this.onPick});
  final List<({CatalogRef ref, String label})> feeds;
  final CatalogRef selected;
  final ValueChanged<CatalogRef> onPick;

  @override
  Widget build(BuildContext context) => _FeedBar(feeds: feeds, selected: selected, onPick: onPick);
}

/// TMDB's / extension's sort bar.
class _FeedBar extends StatelessWidget {
  const _FeedBar({required this.feeds, required this.selected, required this.onPick});
  final List<({CatalogRef ref, String label})> feeds;
  final CatalogRef selected;
  final ValueChanged<CatalogRef> onPick;

  @override
  Widget build(BuildContext context) {
    if (feeds.isEmpty) return const SizedBox.shrink();
    return _PillRow(
      options: [
        for (final f in feeds) (key: f.ref.key, label: f.label, note: null),
      ],
      selected: selected.key,
      onPick: (k) => onPick(feeds.firstWhere((f) => f.ref.key == k).ref),
    );
  }
}

/// Pills in the sort bar's look, scrolling sideways; the one picked has the accent dot.
class _PillRow extends StatelessWidget {
  const _PillRow({required this.options, required this.selected, required this.onPick});
  final List<({String key, String label, String? note})> options;
  final String selected;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: .05),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white.withValues(alpha: .06)),
        ),
        child: DpadRail(
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            for (final o in options)
              Pressable(
                onTap: () => onPick(o.key),
                railEntry: o.key == selected,
                builder: (context, hovered, pressed) {
                  final on = o.key == selected;
                  return AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(9),
                      color: on ? const Color(0xFF242842) : Colors.white.withValues(alpha: hovered ? .05 : 0),
                      boxShadow: on ? [BoxShadow(color: Colors.black.withValues(alpha: .35), blurRadius: 10, offset: const Offset(0, 3))] : null,
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        width: on ? 6 : 0,
                        height: 6,
                        margin: EdgeInsets.only(right: on ? 7 : 0),
                        decoration: BoxDecoration(color: VyseColors.accent, shape: BoxShape.circle),
                      ),
                      Text(
                        o.label,
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: on ? FontWeight.w700 : FontWeight.w600,
                          color: on || hovered ? VyseColors.text : VyseColors.textDim,
                        ),
                      ),
                      if (o.note != null) ...[
                        const SizedBox(width: 6),
                        Text(o.note!, maxLines: 1, softWrap: false, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: VyseColors.textFaint)),
                      ],
                    ]),
                  );
                },
              ),
          ]),
        ),
      ),
    ),
  );
}

// ───────────────────────── Active filters ─────────────────────────

/// Removable pills for every active filter, so you always see (and can undo) what's narrowing the grid.
class _ActiveFilters extends StatelessWidget {
  const _ActiveFilters({required this.query, required this.onChanged});
  final DiscoverQuery query;
  final void Function(DiscoverQuery q, {bool debounce}) onChanged;

  @override
  Widget build(BuildContext context) {
    final q = query;
    // (a genre's pill wears its chip's colour and mark: any of, must have, not)
    (String, DiscoverQuery, GenreMode) genre(String g, String label, GenreMode m) => (label, q.withGenre(g, GenreMode.off), m);
    // (one genre on its own is already what the Genre menu says)
    final alone = q.genres.length == 1 && q.genresAnd.isEmpty && q.genresNot.isEmpty;
    final pills = <(String, DiscoverQuery, GenreMode)>[
      if (!alone) for (final g in q.genres) genre(g, tr(g), GenreMode.or),
      for (final g in q.genresAnd) genre(g, tr('Must have {g}', {'g': tr(g)}), GenreMode.and),
      for (final g in q.genresNot) genre(g, tr('Not {g}', {'g': tr(g)}), GenreMode.not),
      if (q.hasYears) (_yearLabel(q.yearFrom, q.yearTo), q.copyWith(yearFrom: null, yearTo: null), GenreMode.off),
      if (q.upcoming) (tr('Incl. upcoming'), q.copyWith(upcoming: false), GenreMode.off),
      if (q.hasRating) (_ratingLabel(q.minRating, q.maxRating), q.copyWith(minRating: 0, maxRating: 10), GenreMode.off),
      if (q.minVotes != null) (tr('{short}+ ratings', {'short': _short(q.minVotes!)}), q.copyWith(minVotes: null), GenreMode.off),
      if (q.language != null) (languageName(q.language), q.copyWith(language: null), GenreMode.off),
      for (final c in q.countries) (countryName(c), q.copyWith(countries: {...q.countries}..remove(c)), GenreMode.off),
      for (final p in q.providers) (_providerNames[p] ?? tr('Provider'), q.copyWith(providers: {...q.providers}..remove(p)), GenreMode.off),
    ];

    return AnimatedSize(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      alignment: AlignmentDirectional.topStart,
      child: pills.isEmpty
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                for (final (label, next, mode) in pills)
                  FadeSlideIn(
                    key: ValueKey(label),
                    offset: 0,
                    dx: -8,
                    child: _RemovablePill(label: label, genre: mode, onRemove: () => onChanged(next)),
                  ),
                Pressable(
                  onTap: () => onChanged(q.cleared()),
                  builder: (context, hovered, _) => Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    child: Text(tr('Clear all'),
                        style: TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w600, color: hovered ? VyseColors.accent : VyseColors.textDim)),
                  ),
                ),
              ]),
            ),
    );
  }
}

/// Filled in as provider logos load, so pills can show names rather than ids.
final _providerNames = <int, String>{};

class _RemovablePill extends StatelessWidget {
  const _RemovablePill({required this.label, required this.onRemove, this.genre = GenreMode.off});
  final String label;
  final VoidCallback onRemove;

  /// A genre's pill: in its chip's colour, with its mark.
  final GenreMode genre;

  @override
  Widget build(BuildContext context) {
    final tint = genre == GenreMode.off ? VyseColors.accent : GenreChip.tone(genre);
    final mark = GenreChip.mark(genre);
    return Pressable(
      onTap: onRemove,
      builder: (context, hovered, _) => AnimatedContainer(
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
          Icon(Icons.close_rounded, size: 14, color: hovered ? VyseColors.text : VyseColors.textDim),
        ]),
      ),
    );
  }
}

// ───────────────────────── Filter panel ─────────────────────────

class _FilterPanel extends StatelessWidget {
  const _FilterPanel({required this.query, required this.onChanged});
  final DiscoverQuery query;
  final void Function(DiscoverQuery q, {bool debounce}) onChanged;

  static final _thisYear = DateTime.now().year;

  static List<(String, int?, int?)> get _decades => [
    (tr('This year'), _thisYear, _thisYear),
    ('2020s', 2020, 2029),
    ('2010s', 2010, 2019),
    ('2000s', 2000, 2009),
    ('1990s', 1990, 1999),
    (tr('Older'), null, 1989),
  ];

  @override
  Widget build(BuildContext context) {
    final q = query;

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(Icons.tune_rounded, size: 16, color: VyseColors.text),
        const SizedBox(width: 8),
        Text(tr('Filters'), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
        const Spacer(),
        AnimatedOpacity(
          opacity: q.activeFilters > 0 ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          child: IgnorePointer(
            ignoring: q.activeFilters == 0,
            child: Pressable(
              focusable: q.activeFilters > 0, // faded out, it is not a focus stop either
              onTap: () => onChanged(q.cleared()),
              builder: (context, hovered, _) => Text(tr('Reset'),
                  style: TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w600, color: hovered ? VyseColors.text : VyseColors.accent)),
            ),
          ),
        ),
      ]),
      _Label(tr('Type')),
      _Segmented(
        options: [tr('All'), tr('Movies'), tr('TV Shows'), tr('Shorts')],
        index: q.type.index.clamp(0, 3),
        // Drop genres the new catalogue can't filter by.
        onChanged: (i) => onChanged(q.copyWith(type: MediaType.values[i]).availableGenresOnly()),
      ),
      _Label(tr('Genres')),
      const GenreLegend(),
      const SizedBox(height: 10),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final g in discoverGenres)
          if (q.genreAvailable(g)) GenreChip(label: tr(g.name), mode: q.genreMode(g.name), onTap: () => onChanged(q.cycleGenre(g.name))),
      ]),
      if (q.type == MediaType.tv || q.type == MediaType.all) ...[
        _Label(tr('Networks')),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final (id, name) in const [
            (213, 'Netflix'),
            (49, 'HBO'),
            (2552, 'Apple TV+'),
            (2739, 'Disney+'),
            (1024, 'Prime Video'),
            (453, 'Hulu'),
            (88, 'FX'),
            (174, 'AMC'),
            (1112, 'Crunchyroll'),
            (4, 'BBC One'),
          ])
            _Chip(
              label: name,
              selected: q.networks.contains(id),
              onTap: () {
                final next = {...q.networks};
                if (!next.remove(id)) next.add(id);
                onChanged(q.copyWith(networks: next));
              },
            ),
        ]),
      ],
      _Label(tr('Release year')),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final (label, from, to) in _decades)
          _Chip(
            label: label,
            selected: q.yearFrom == from && q.yearTo == to,
            onTap: () => q.yearFrom == from && q.yearTo == to
                ? onChanged(q.copyWith(yearFrom: null, yearTo: null))
                : onChanged(q.copyWith(yearFrom: from, yearTo: to)),
          ),
      ]),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(
          child: _MenuButton<int?>(
            label: q.yearFrom?.toString() ?? tr('From'),
            active: q.yearFrom != null,
            options: [(null, tr('Any')), for (var y = _thisYear + 2; y >= 1920; y--) (y, '$y')],
            onSelected: (y) => onChanged(q.copyWith(
              yearFrom: y,
              yearTo: y != null && q.yearTo != null && q.yearTo! < y ? y : q.yearTo,
            )),
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 8),
          child: Text(tr('to'), style: TextStyle(fontSize: 12, color: VyseColors.textFaint)),
        ),
        Expanded(
          child: _MenuButton<int?>(
            label: q.yearTo?.toString() ?? tr('To'),
            active: q.yearTo != null,
            options: [(null, tr('Any')), for (var y = _thisYear + 2; y >= 1920; y--) (y, '$y')],
            onSelected: (y) => onChanged(q.copyWith(
              yearTo: y,
              yearFrom: y != null && q.yearFrom != null && q.yearFrom! > y ? y : q.yearFrom,
            )),
          ),
        ),
      ]),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(
          child: Text(tr('Include upcoming releases'), style: TextStyle(fontSize: 12.5, color: VyseColors.textDim)),
        ),
        _Toggle(value: q.upcoming, onChanged: (v) => onChanged(q.copyWith(upcoming: v))),
      ]),
      _Label(tr('Rating')),
      Wrap(spacing: 6, runSpacing: 6, children: [
        _Chip(
          label: tr('Any score'),
          icon: Icons.star_rounded,
          selected: !q.hasRating,
          onTap: () => onChanged(q.copyWith(minRating: 0, maxRating: 10)),
        ),
        for (final r in const [6, 7, 8, 9])
          _Chip(
            label: '$r+',
            icon: Icons.star_rounded,
            selected: q.minRating == r && q.maxRating == 10,
            onTap: () => onChanged(q.copyWith(minRating: r.toDouble(), maxRating: 10)),
          ),
      ]),
      const SizedBox(height: 6),
      SliderTheme(
        data: SliderThemeData(
          trackHeight: 3,
          activeTrackColor: VyseColors.accent,
          inactiveTrackColor: VyseColors.ink.withValues(alpha: .1),
          thumbColor: Colors.white,
          overlayColor: VyseColors.accent.withValues(alpha: .15),
          rangeThumbShape: const RoundRangeSliderThumbShape(enabledThumbRadius: 7, elevation: 2),
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
          rangeTrackShape: const RoundedRectRangeSliderTrackShape(),
          showValueIndicator: ShowValueIndicator.never,
          padding: EdgeInsets.zero,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: RangeSlider(
            values: RangeValues(q.minRating, q.maxRating),
            min: 0,
            max: 10,
            divisions: 20,
            onChanged: (v) => onChanged(q.copyWith(minRating: v.start, maxRating: v.end), debounce: true),
          ),
        ),
      ),
      ownText(q.hasRating ? _ratingLabel(q.minRating, q.maxRating) : tr('Any score'),
          style: TextStyle(fontSize: 11.5, color: VyseColors.textFaint)),
      _Label(tr('Number of ratings')),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final (label, v) in [(tr('Auto'), null), ('100+', 100), ('1K+', 1000), ('10K+', 10000)])
          _Chip(label: label, selected: q.minVotes == v, onTap: () => onChanged(q.copyWith(minVotes: v))),
      ]),
      _Label(tr('Original language')),
      _MenuButton<String?>(
        label: languageName(q.language),
        active: q.language != null,
        options: discoverLanguages,
        onSelected: (code) => onChanged(q.copyWith(language: code)),
      ),
      _Label(tr('Country')),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final (code, name) in discoverCountries)
          _Chip(
            label: name,
            selected: q.countries.contains(code),
            onTap: () {
              final set = {...q.countries};
              if (!set.remove(code)) set.add(code);
              onChanged(q.copyWith(countries: set));
            },
          ),
      ]),
      _Label(tr('Streaming on')),
      _ProviderPicker(
        selected: q.providers,
        onToggle: (id) {
          final set = {...q.providers};
          if (!set.remove(id)) set.add(id);
          onChanged(q.copyWith(providers: set));
        },
      ),
    ]);
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 22, bottom: 10),
        child: ownText(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: VyseColors.textDim)),
      );
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.selected, required this.onTap, this.icon});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Pressable(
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
              color: selected ? Colors.white : VyseColors.ink.withValues(alpha: hovered ? .12 : .05),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) ...[
                Icon(icon, size: 13, color: selected ? VyseColors.accentHot : VyseColors.star),
                const SizedBox(width: 4),
              ],
              ownText(label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: selected ? Colors.black : (hovered ? VyseColors.text : VyseColors.textDim),
                  )),
            ]),
          ),
        ),
      );
}

class _Segmented extends StatelessWidget {
  const _Segmented({required this.options, required this.index, required this.onChanged});
  final List<String> options;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Container(
        height: 36,
        padding: const EdgeInsets.all(3),
        decoration: Look.box(
          color: VyseColors.ink.withValues(alpha: .05),
          borderRadius: BorderRadius.circular(14),
        ),
        child: LayoutBuilder(builder: (context, c) {
          final w = c.maxWidth / options.length;
          return Stack(children: [
            AnimatedPositionedDirectional(
              duration: const Duration(milliseconds: 320),
              curve: Curves.easeOutBack,
              start: index * w,
              top: 0,
              bottom: 0,
              width: w,
              child: Container(
                decoration: Look.box(
                  color: VyseColors.ink.withValues(alpha: .14),
                  borderRadius: BorderRadius.circular(11),
                ),
              ),
            ),
            Row(children: [
              for (var i = 0; i < options.length; i++)
                SizedBox(
                  width: w,
                  child: Pressable(
                    onTap: () => onChanged(i),
                    builder: (context, hovered, _) => Center(
                      child: AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 200),
                        style: DefaultTextStyle.of(context).style.merge(TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: i == index ? VyseColors.text : (hovered ? VyseColors.text : VyseColors.textFaint),
                        )),
                        child: ownText(options[i]),
                      ),
                    ),
                  ),
                ),
            ]),
          ]);
        }),
      );
}

class _Toggle extends StatelessWidget {
  const _Toggle({required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Liquid.on
    ? Pressable(onTap: () => onChanged(!value), focusRadius: 14, builder: (context, _, _) => LiquidSwitch(value: value, onChanged: onChanged))
    : Pressable(
        onTap: () => onChanged(!value),
        builder: (context, hovered, _) => AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          width: 36,
          height: 21,
          padding: const EdgeInsets.all(2.5),
          decoration: Look.box(
            borderRadius: BorderRadius.circular(15),
            color: value ? VyseColors.accent : VyseColors.ink.withValues(alpha: hovered ? .2 : .13),
          ),
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutBack,
            alignment: value ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
            child: Container(
              width: 16,
              height: 16,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white,
              ),
            ),
          ),
        ),
      );
}

/// Chip-styled dropdown that opens a dark popup menu under itself.
class _MenuButton<T> extends StatelessWidget {
  const _MenuButton({required this.label, required this.active, required this.options, required this.onSelected});
  final String label;
  final bool active;
  final List<(T, String)> options;
  final ValueChanged<T> onSelected;

  Future<void> _open(BuildContext context) async {
    final box = context.findRenderObject()! as RenderBox;
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final topLeft = box.localToGlobal(Offset(0, box.size.height + 4), ancestor: overlay);
    final picked = await showVyseMenu<int>(
      context: context,
      position: RelativeRect.fromRect(topLeft & Size(box.size.width, 0), Offset.zero & overlay.size),
      constraints: BoxConstraints(minWidth: box.size.width, maxWidth: box.size.width + 60, maxHeight: 320),
      color: VyseColors.surfaceHi,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      items: [
        for (var i = 0; i < options.length; i++)
          PopupMenuItem<int>(
            value: i,
            height: 34,
            child: ownText(options[i].$2,
                style: TextStyle(
                  fontSize: 13,
                  color: options[i].$2 == label ? VyseColors.accent : VyseColors.text,
                  fontWeight: options[i].$2 == label ? FontWeight.w700 : FontWeight.w500,
                )),
          ),
      ],
    );
    if (picked != null) onSelected(options[picked].$1);
  }

  @override
  Widget build(BuildContext context) => Builder(
        builder: (context) => Pressable(
          onTap: () => _open(context),
          builder: (context, hovered, _) => AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: Look.box(
              borderRadius: BorderRadius.circular(12),
              color: VyseColors.ink.withValues(alpha: hovered ? .1 : .05),
            ),
            child: Row(children: [
              Expanded(
                child: ownText(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: active ? VyseColors.text : VyseColors.textDim)),
              ),
              Icon(Icons.expand_more_rounded, size: 16, color: hovered ? VyseColors.text : VyseColors.textFaint),
            ]),
          ),
        ),
      );
}

class _ProviderPicker extends StatefulWidget {
  const _ProviderPicker({required this.selected, required this.onToggle});
  final Set<int> selected;
  final ValueChanged<int> onToggle;

  @override
  State<_ProviderPicker> createState() => _ProviderPickerState();
}

class _ProviderPickerState extends State<_ProviderPicker> {
  late final _providers = HomeFeed.instance.providers();

  @override
  Widget build(BuildContext context) => FutureBuilder<List<WatchProvider>>(
        future: _providers,
        builder: (context, snap) {
          final list = snap.data;
          if (list == null) {
            return Shimmer(
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                for (var i = 0; i < 10; i++) const SkeletonBox(width: 40, height: 40, radius: 10),
              ]),
            );
          }
          for (final p in list) {
            _providerNames[p.id] = p.name;
          }
          return Wrap(spacing: 8, runSpacing: 8, children: [
            for (final p in list)
              Pressable(
                tooltip: p.name,
                onTap: () => widget.onToggle(p.id),
                builder: (context, hovered, pressed) {
                  final on = widget.selected.contains(p.id);
                  return Squish(
                    scale: pressed ? .9 : (hovered ? 1.06 : 1),
                    duration: const Duration(milliseconds: 160),
                    child: Stack(clipBehavior: Clip.none, children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        width: 40,
                        height: 40,
                        decoration: Look.box(
                          borderRadius: BorderRadius.circular(14),
                          color: Look.fill,
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: AnimatedOpacity(
                          opacity: on || hovered || widget.selected.isEmpty ? 1 : .45,
                          duration: const Duration(milliseconds: 180),
                          child: p.logo == null
                              ? Center(child: ownText(p.name.characters.first, style: const TextStyle(fontWeight: FontWeight.w800)))
                              : CachedNetworkImage(imageUrl: p.logo!, fit: BoxFit.cover, memCacheWidth: decodeWidth(context, 40)),
                        ),
                      ),
                      PositionedDirectional(
                        end: -4,
                        top: -4,
                        child: AnimatedScale(
                          scale: on ? 1 : 0,
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutBack,
                          child: Container(
                            width: 16,
                            height: 16,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: VyseColors.accent,
                              border: Border.all(color: VyseColors.bg, width: 2),
                            ),
                            child: const Icon(Icons.check_rounded, size: 9, color: Colors.black),
                          ),
                        ),
                      ),
                    ]),
                  );
                },
              ),
          ]);
        },
      );
}

// ───────────────────────── Formatting ─────────────────────────

String _short(int n) => n >= 1000 ? '${n ~/ 1000}K' : '$n';

String _ratingLabel(double min, double max) =>
    max >= 10 ? '★ ${min.toStringAsFixed(min % 1 == 0 ? 0 : 1)}+' : '★ ${min.toStringAsFixed(1)} – ${max.toStringAsFixed(1)}';

String _yearLabel(int? from, int? to) {
  if (from != null && to != null) return from == to ? '$from' : '$from – $to';
  if (from != null) return tr('From {from}', {'from': from});
  return tr('Before {n}', {'n': to! + 1});
}
