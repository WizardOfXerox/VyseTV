import 'dart:async';

import 'package:flutter/material.dart';

import '../data/anime/anilist.dart';
import '../data/catalog/discover.dart';
import '../data/catalog/meta_addons.dart';
import '../data/catalog/tmdb.dart';
import '../data/sources/addons.dart' show Addons;
import '../dpad/covered_route_focus_boundary.dart';
import '../screens/details/details_page.dart';
import '../screens/discover/discover_page.dart';
import '../screens/details/person_page.dart';
import '../screens/search/search_page.dart';
import '../screens/shell/shell.dart' show AppShell;
import '../widgets/ambient.dart';
import 'lang.dart';

/// The app's own navigator, under every tab's: full-screen pages (the player) open here, and
/// what floats over every page (the mini player, the mini chat) sits in its overlay.
final rootNavigatorKey = GlobalKey<NavigatorState>();

/// Pages inside the shell crossfade with a little depth: the incoming page settles from 1.02,
/// the outgoing one sinks to 0.97 and fades. The sidebar never moves.
Widget _depth(Animation<double> a, Animation<double> secondary, Widget child) {
  final inT = CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
  final outT = CurvedAnimation(parent: secondary, curve: Curves.easeInOutCubic);
  return FadeTransition(
    opacity: Tween(begin: 1.0, end: 0.0).animate(outT),
    child: ScaleTransition(
      scale: Tween(begin: 1.0, end: .97).animate(outT),
      child: FadeTransition(
        opacity: inT,
        child: ScaleTransition(scale: Tween(begin: 1.02, end: 1.0).animate(inT), child: child),
      ),
    ),
  );
}

/// The navigator a page beside the rail opens in from [context]: its own tab's; from a page over
/// the shell (the sources page, the player: they open on the app's own navigator, where a page
/// of the shell's would have no rail, no backdrop and no page style), the tab on screen's, once
/// what covers the shell has closed.
NavigatorState besideRail(BuildContext context) {
  final nav = Navigator.of(context);
  if (nav != rootNavigatorKey.currentState) return nav;
  return AppShell.uncover() ?? nav;
}

class ShellRoute<T> extends PageRouteBuilder<T> {
  ShellRoute({required Widget child, super.settings})
      : super(
          transitionDuration: const Duration(milliseconds: 560),
          reverseTransitionDuration: const Duration(milliseconds: 420),
          // while another page is over this one, nothing in it can take focus (R7)
          pageBuilder: (_, _, _) => CoveredRouteFocusBoundary(child: Ambient(child: child)),
          transitionsBuilder: (_, a, s, child) => _depth(a, s, child),
        );
}

/// Opens a Discover grid pre-filtered by [query] (genre tiles, platform tiles, genre chips).
Future<void> openDiscover(
  BuildContext context, {
  required String title,
  String? subtitle,
  required DiscoverQuery query,
}) =>
    besideRail(context).push(ShellRoute(child: DiscoverPage(title: title, subtitle: subtitle ?? tr('Movies and TV shows'), initial: query)));

/// Opens a Stremio link in VyseTV (`stremio:///detail/…`, a search, a catalog of one of your
/// addons; the same after Stremio Web's `#`). False when it isn't one VyseTV can open.
Future<bool> openStremioLink(BuildContext context, String link) async {
  switch (StremioLink.parse(link)) {
    case StremioDetail(:final type, :final id):
      unawaited(openDetails(context, MetaAddons.bare(type, id)));
      return true;
    case StremioSearch(:final query):
      unawaited(besideRail(context).push(ShellRoute(child: SearchPage(query: query))));
      return true;
    case StremioDiscover(:final manifestUrl, :final type, :final catalogId, :final genre):
      final url = Addons.normalize(manifestUrl);
      final ref = MetaAddons.allCatalogs.where((r) => r.addon.manifestUrl == url && r.catalog.type == type && r.catalog.id == catalogId).firstOrNull;
      if (ref == null) return false;
      unawaited(openCatalog(context, ref, genre: genre));
      return true;
    case null:
      return false;
  }
}

/// Opens Discover on one of your metadata addons' catalogs ([genre] picked, when given).
Future<void> openCatalog(BuildContext context, CatalogRef ref, {String? genre}) => besideRail(context).push(ShellRoute(
      child: DiscoverPage(title: genre ?? ref.title, subtitle: tr('From {name}', {'name': ref.addon.name}), catalog: ref, genre: genre),
    ));

Future<void> openPerson(BuildContext context, {required int id, required String name, String? profilePath, String? heroTag}) =>
    besideRail(context).push(ShellRoute(
      child: PersonPage(id: id, name: name, profilePath: profilePath, heroTag: heroTag),
    ));

/// A studio or network page: its logo over an endless, filterable grid of everything it made.
Future<void> openStudio(BuildContext context, Studio s) => besideRail(context).push(ShellRoute(
      child: DiscoverPage(
        title: s.name,
        subtitle: [s.kind, ?s.country].join(' · '),
        logo: s.logo,
        initial: s.isNetwork
            ? DiscoverQuery(type: MediaType.tv, networks: {s.id})
            : DiscoverQuery(companies: {s.id}),
      ),
    ));

/// Opens the details page for [media]. Pass [heroTag] (the tag on the card's poster) to fly the
/// poster into place.
Future<void> openDetails(BuildContext context, Media media, {String? heroTag}) => media.anime
    ? openAnime(context, Anime.fromMedia(media), heroTag: heroTag)
    : besideRail(context).push(ShellRoute(child: DetailsPage(media: media, heroTag: heroTag)));
