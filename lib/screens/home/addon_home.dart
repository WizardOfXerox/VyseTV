import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../core/tv_theme.dart' show tvLook;
import '../../data/app_settings.dart';
import '../../data/catalog/meta_addons.dart';
import '../../data/catalog/tmdb.dart';
import '../../data/catalog/unreleased.dart';
import '../../data/sources/addons.dart';
import '../../dpad/dpad_reveal.dart';
import '../../widgets/common.dart';
import '../../widgets/media_rows.dart';
import '../../widgets/tv.dart' show TvCard;
import '../profile/profile_page.dart';
import 'home_look.dart' show CardShape;
import '../../core/look.dart';

/// For a page that follows your addons (Settings > Addons): when they change while a frame is
/// being built (the list is first read by a page that is being built), [then] runs after it
/// instead. True: put off.
bool afterBuild(VoidCallback then) {
  if (SchedulerBinding.instance.schedulerPhase != SchedulerPhase.persistentCallbacks) return false;
  WidgetsBinding.instance.addPostFrameCallback((_) => then());
  return true;
}

/// Your metadata addons on Home: each addon's first catalogs as rows and the next ones as
/// collection cards (the genre cards' look, two rows of them), in your order in Settings > Addons.
/// With TMDB off, the hero and the genre cards come from them too.
abstract final class AddonHome {
  /// How many of an addon's catalogs are rows; the rest are collection cards.
  static const rows = 5;

  /// Whether [addon] (and optional [catalog]) may appear on Home under Content visibility.
  static bool isAllowedOnHome(Addon addon, [AddonCatalog? catalog]) {
    if (AppSettings.showAdultHomeCatalogs.value) return true;
    if (catalog == null && addon.isAdult) return false;
    if (!addon.plugins && addon.isAdult) return false;
    if (catalog != null && catalog.isAdult) return false;
    return true;
  }

  /// [a]'s catalogs that are rows on Home, and the rest, of which the first two rows are cards (a
  /// catalog that needs a genre picked is a card: it opens on its first genre).
  static (List<CatalogRef>, List<CatalogRef>) split(Addon a) {
    if (!isAllowedOnHome(a)) {
      return const ([], []);
    }
    // (those you turned off, or hidden 18+ catalogs, are left out, and the next ones take their place)
    final board = [for (final c in a.catalogs) if (c.board && a.catalogOn(c) && isAllowedOnHome(a, c)) CatalogRef(a, c)];
    final more = [for (final c in a.catalogs) if (!c.board && c.browsable && a.catalogOn(c) && isAllowedOnHome(a, c)) CatalogRef(a, c)];
    return (board.take(rows).toList(), [...board.skip(rows), ...more]);
  }

  /// The hero's titles with TMDB off: those of your first catalogs that have a backdrop.
  static Future<List<Media>> hero() async {
    final refs = [for (final r in MetaAddons.catalogs) if (r.catalog.board && isAllowedOnHome(r.addon, r.catalog)) r].take(3);
    var art = <Media>[];
    Object? error;
    for (final r in refs) {
      try {
        art = [...art, ...Unreleased.browsing(await MetaAddons.page(r.addon, r.catalog)).where((m) => m.backdropPath != null && !art.any((x) => x.key == m.key))];
        if (art.length >= 8) break;
      } catch (e) {
        error = e;
      }
    }
    if (art.isEmpty && error != null) throw error;
    return art;
  }

  /// The catalog the genre cards come from with TMDB off: the first one that lists by genre.
  static CatalogRef? get genreSource => [
    for (final r in MetaAddons.catalogs)
      if (r.catalog.board && r.catalog.genres.isNotEmpty && isAllowedOnHome(r.addon, r.catalog)) r,
  ].firstOrNull;
}

/// A catalog's heading: its name and what it lists, then the addon's name, quieter.
class CatalogTitle extends StatelessWidget {
  const CatalogTitle({super.key, required this.ref});
  final CatalogRef ref;

  @override
  Widget build(BuildContext context) {
    final bundledPlugin = ref.addon.plugins && ref.catalog.id.contains('/');
    return Row(
      children: [
        Flexible(child: ownText(ref.title, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis)),
        if (!bundledPlugin) ...[
          const SizedBox(width: 10),
          ownText(
            ref.addon.name,
            maxLines: 1,
            softWrap: false,
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, letterSpacing: 0, color: VyseColors.textFaint),
          ),
        ],
      ],
    );
  }
}

/// The end of a catalog's row: the whole catalog on Discover.
class _SeeAll {
  const _SeeAll();
}

/// The size of a card for a catalog whose pictures are [shape] (`posterShape`: poster, square
/// or landscape), from the width of a poster card.
(double, double) cardSize(String shape, double posterWidth) => switch (shape) {
  'landscape' => (posterWidth * 1.85, posterWidth * 1.85 * 9 / 16),
  'square' => (posterWidth * 1.15, posterWidth * 1.15),
  _ => (posterWidth, posterWidth * 1.5),
};

/// One catalog as a row of cards in its pictures' shape, ending in a card that opens all of it.
class CatalogShelf extends StatefulWidget {
  const CatalogShelf({
    super.key,
    required this.ref,
    required this.posterWidth,
    this.look = const ShelfLook(),
    this.search,
    this.titleOverride,
  });
  final CatalogRef ref;
  final double posterWidth;

  /// How Settings > Appearance > Home draws it (out of the box: as the catalog's pictures are).
  final ShelfLook look;

  /// Optional search query passed to [MetaAddons.page] (e.g. Anime "All" tab search shelves).
  final String? search;

  /// Optional custom shelf title used instead of [CatalogTitle] (e.g. "AnimeXin · Search").
  final String? titleOverride;

  @override
  State<CatalogShelf> createState() => _CatalogShelfState();
}

/// What Settings > Appearance > Home asks of a row of an addon's titles: [shape] its cards (a
/// catalog of square or wide pictures keeps them), backdrops [landscapeWidth] wide, [logos] or
/// names on them, [names] under posters, and [standIns] for a title with no backdrop or logo.
class ShelfLook {
  const ShelfLook({this.shape = CardShape.poster, this.landscapeWidth = 0, this.logos = true, this.names = false, this.standIns = false});
  final CardShape shape;
  final double landscapeWidth;
  final bool logos;
  final bool names;
  final bool standIns;
}

class _CatalogShelfState extends State<CatalogShelf> {
  /// Posters until the first page says otherwise (a channel addon's square logos, say).
  late String _shape = MetaAddons.shapeOf(widget.ref);

  // (one that brings nothing back, or fails, isn't shown)
  @override
  Widget build(BuildContext context) {
    final ref = widget.ref;
    final look = widget.look;
    // backdrops for a catalog of posters, when the look asks for them
    final wide = look.shape == CardShape.backdrop && _shape == 'poster' && look.landscapeWidth > 0;
    var (w, h) = wide ? (look.landscapeWidth, look.landscapeWidth * 9 / 16) : cardSize(_shape, widget.posterWidth);
    // (a TV writes the title under every card itself: room for it, and no name of our own)
    final tv = tvLook;
    final named = look.names && !wide && !tv;
    if (named) h += CardName.height;
    final textH = tv ? TvCard.textHeight(context, subtitle: wide) : 0.0;
    h += textH;
    final q = widget.search?.trim();
    final hasSearch = q != null && q.isNotEmpty;
    return Shelf<Object>(
      title: widget.titleOverride ?? ref.title,
      titleWidget: widget.titleOverride != null ? null : CatalogTitle(ref: ref),
      hideOnError: true,
      load: () async {
        // (titles not out yet left out as Settings > Appearance > Unreleased titles says)
        final l = Unreleased.browsing(await MetaAddons.page(ref.addon, ref.catalog, search: hasSearch ? q : null));
        final shape = MetaAddons.shapeOf(ref);
        if (shape != _shape) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() => _shape = shape);
          });
        }
        return l.isEmpty ? const <Object>[] : <Object>[...l.take(19), if (!hasSearch) const _SeeAll()];
      },
      itemWidth: w,
      itemHeight: h,
      itemBuilder: (_, item, _) => switch (item) {
        final Media m when wide => LandscapeCard(media: m, logo: look.logos, standIns: look.standIns),
        final Media m => PosterCard(media: m, heroTag: 'home/${ref.key}/${m.key}', named: named),
        // (level with the pictures, above the names)
        _ when named || textH > 0 => Column(children: [
          Expanded(child: _SeeAllCard(onTap: () => openCatalog(context, ref))),
          SizedBox(height: named ? CardName.height : textH),
        ]),
        _ => _SeeAllCard(onTap: () => openCatalog(context, ref)),
      },
    );
  }
}

class _SeeAllCard extends StatelessWidget {
  const _SeeAllCard({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => OutlineCard(
    label: tr('See all'),
    onTap: onTap,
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
  );
}

/// One metadata addon on Home: its first catalogs as rows, then two rows of collection cards (as
/// many as TMDB's genre cards). Every catalog is on Discover, in its list of catalogs.
class AddonSection extends StatelessWidget {
  const AddonSection({super.key, required this.addon, required this.posterWidth, this.looks = const [], this.collections = true});
  final Addon addon;
  final double posterWidth;

  /// How each of its rows is drawn, in order (Settings > Appearance > Home); a row past the end
  /// as its catalog's pictures are.
  final List<ShelfLook> looks;

  /// The collection cards after the rows ("More from …"). Off in Settings > Appearance > Home.
  final bool collections;

  /// Lazy builders for its rows and collection cards so off-screen addon sections on Home are
  /// not even allocated until scrolled near the viewport.
  List<({Key key, WidgetBuilder build})> pieceBuilders(BuildContext context) {
    final (rows, more) = AddonHome.split(addon);
    final cards = collections ? more.take(FanGrid.columns(context) * 2).toList() : const <CatalogRef>[];
    return [
      for (var i = 0; i < rows.length; i++)
        (
          key: ValueKey('catalog/${rows[i].key}'),
          build: (_) => CatalogShelf(
            key: ValueKey('catalog/${rows[i].key}'),
            ref: rows[i],
            posterWidth: posterWidth,
            look: i < looks.length ? looks[i] : const ShelfLook(),
          ),
        ),
      if (cards.isNotEmpty)
        (
          key: ValueKey('collections/${addon.manifestUrl}'),
          build: (_) => FanGrid(
            key: ValueKey('collections/${addon.manifestUrl}'),
            title: tr('More from {name}', {'name': addon.name}),
            tiles: [for (final r in cards) CollectionTile(key: ValueKey(r.key), ref: r)],
          ),
        ),
    ];
  }

  /// Its rows, then its collection cards, each keyed by what it shows.
  List<Widget> pieces(BuildContext context) => [for (final p in pieceBuilders(context)) p.build(context)];

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: pieces(context));
}

/// A catalog as a card: three of its posters fanned over its name. Opens it on Discover (on its
/// first genre, for one that lists a genre at a time).
class CollectionTile extends StatelessWidget {
  const CollectionTile({super.key, required this.ref});
  final CatalogRef ref;

  String? get _genre => ref.catalog.genreRequired ? ref.catalog.genres.firstOrNull : null;

  @override
  Widget build(BuildContext context) => FanTile(
    label: _genre == null ? ref.title : '${ref.title} · $_genre',
    load: () => MetaAddons.page(ref.addon, ref.catalog, genre: _genre),
    onTap: () => openCatalog(context, ref, genre: _genre),
  );
}

/// With TMDB off: the genre cards, from the first of your catalogs that lists by genre.
class AddonGenreGrid extends StatelessWidget {
  const AddonGenreGrid({super.key});

  @override
  Widget build(BuildContext context) {
    final ref = AddonHome.genreSource;
    if (ref == null) return const SizedBox.shrink();
    final genres = ref.catalog.genres.take(FanGrid.columns(context) * 2);
    return FanGrid(
      key: ValueKey('genres/${ref.key}'),
      title: tr('Explore genres'),
      tiles: [
        for (final g in genres)
          FanTile(
            key: ValueKey('${ref.key}/$g'),
            label: tr(g),
            load: () => MetaAddons.page(ref.addon, ref.catalog, genre: g),
            onTap: () => openCatalog(context, ref, genre: g),
          ),
      ],
    );
  }
}

/// TMDB is off and no metadata addon is on: nothing to browse, and where to fix that.
class NoMetadata extends StatelessWidget {
  const NoMetadata({super.key, this.compact = false, String? message}) : _message = message;
  final bool compact;
  final String? _message;
  String get message => _message ?? tr('TMDB is off and no metadata addon is on. Turn one on in Settings > Sources > Addons.');

  @override
  Widget build(BuildContext context) => DpadRevealBlock(
    child: Padding(
      padding: EdgeInsetsDirectional.fromSTEB(Layout.inset(context), compact ? 20 : 60, Layout.isPhone(context) ? 16 : 40, compact ? 20 : 60),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: Look.box(shape: BoxShape.circle, color: Colors.white.withValues(alpha: .05)),
            child: Icon(Icons.extension_outlined, size: 28, color: VyseColors.textDim),
          ),
          const SizedBox(height: 16),
          Text(tr('Nothing to browse'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          ownText(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(color: VyseColors.textDim, fontSize: 13),
          ),
          const SizedBox(height: 18),
          Pressable(
            onTap: () => unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ProfilePage(addons: true)))),
            builder: (context, hovered, _) => AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(26),
                color: hovered ? Colors.white : const Color(0xFFF1F1F5),
              ),
              child: Text(tr('Open Addons'), style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w700, fontSize: 13)),
            ),
          ),
        ],
      ),
    ),
  );
}
