import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/catalog/discover.dart';
import 'package:vyse_tv/data/catalog/meta_addons.dart';
import 'package:vyse_tv/data/sources/addons.dart';
import 'package:vyse_tv/data/sources/plugins/js_plugins.dart';
import 'package:vyse_tv/screens/anime/anime_page.dart';
import 'package:vyse_tv/screens/discover/discover_page.dart';
import 'package:vyse_tv/screens/home/addon_home.dart';
import 'package:vyse_tv/widgets/dialogs/section_extensions_dialog.dart';
import 'package:vyse_tv/widgets/section_chrome.dart' show VyseSearchField;

void main() {
  test('DiscoverCatalogGroup collapses multi-feed extensions and ranks sort feeds', () {
    const hstreamAddon = Addon(
      manifestUrl: 'https://example.com/hstream/repo.json',
      id: 'plugins.hstream',
      name: 'HStream Extension',
      streams: true,
      plugins: true,
      meta: true,
    );
    const hmAddon = Addon(
      manifestUrl: 'https://example.com/hm/repo.json',
      id: 'plugins.hm',
      name: 'HentaiMama Extension',
      streams: true,
      plugins: true,
      meta: true,
    );
    const mixedAddon = Addon(
      manifestUrl: 'https://example.com/mixed/repo.json',
      id: 'plugins.mixed',
      name: 'CineRepo',
      streams: true,
      plugins: true,
      meta: true,
    );

    final refs = [
      const CatalogRef(
        hstreamAddon,
        AddonCatalog(type: 'series', id: 'hstream/recent', name: 'HStream · Recently Uploaded', genres: ['4K', 'Comedy']),
      ),
      const CatalogRef(
        hstreamAddon,
        AddonCatalog(type: 'series', id: 'hstream/popular', name: 'HStream · Popular', genres: ['3D', '4K', 'Comedy']),
      ),
      const CatalogRef(
        hmAddon,
        AddonCatalog(type: 'series', id: 'hm/uncensored', name: 'HentaiMama · Uncensored'),
      ),
      const CatalogRef(
        hmAddon,
        AddonCatalog(type: 'series', id: 'hm/latest', name: 'HentaiMama · Latest'),
      ),
      const CatalogRef(
        mixedAddon,
        AddonCatalog(type: 'movie', id: 'kiss/pop_m', name: 'KissAsian · Popular'),
      ),
      const CatalogRef(
        mixedAddon,
        AddonCatalog(type: 'series', id: 'kiss/pop_s', name: 'KissAsian · Popular'),
      ),
    ];

    final groups = DiscoverCatalogGroup.group(refs);
    expect(groups.map((g) => g.label), equals(['HStream', 'HentaiMama', 'KissAsian']));

    // HStream: Popular ranks ahead of Recently Uploaded, no redundant self-note.
    expect(groups[0].feeds.map((f) => f.label), equals(['Popular', 'Recently Uploaded']));
    expect(groups[0].defaultCatalog.catalog.id, equals('hstream/popular'));
    expect(groups[0].note, isNull);

    // HentaiMama: Latest ranks ahead of Uncensored.
    expect(groups[1].feeds.map((f) => f.label), equals(['Latest', 'Uncensored']));

    // KissAsian: Duplicate feed names across Movie/Series are disambiguated; long repo note stays hidden.
    expect(groups[2].feeds.map((f) => f.label), equals(['Popular · Movies', 'Popular · Series']));
    expect(groups[2].note, isNull);
  });

  testWidgets("Discover groups an extension's lists, and has them and its genres as menus in one row", (tester) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final prevAddons = Addons.list.value;
    addTearDown(() {
      Addons.list.value = prevAddons;
    });

    const extAddon = Addon(
      manifestUrl: 'https://example.com/ext/repo.json',
      id: 'plugins.ext',
      name: 'Demo Extension',
      streams: true,
      plugins: true,
      meta: true,
      catalogs: [
        AddonCatalog(type: 'series', id: 'demo/popular', name: 'Demo · Popular', genres: ['Action', 'Comedy']),
        AddonCatalog(type: 'series', id: 'demo/recent', name: 'Demo · Recently Uploaded', genres: ['Action', 'Drama']),
      ],
    );

    Addons.list.value = [
      Addon.tmdb.copyWith(enabled: false),
      extAddon,
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DiscoverPage(
            catalog: CatalogRef(extAddon, extAddon.catalogs.first),
          ),
        ),
      ),
    );
    await tester.pump();

    // One row: the genre and the list as menus, and no Filters (there is nothing more to filter by).
    expect(find.text('Popular'), findsOneWidget);
    expect(find.text('Recently Uploaded'), findsNothing);
    expect(find.text('Filters'), findsNothing);
    expect(find.text('Comedy'), findsNothing);

    await tester.tap(find.text('Genre'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Any genre'), findsOneWidget);
    expect(find.text('Action'), findsOneWidget);
    await tester.tap(find.text('Comedy'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Any genre'), findsNothing, reason: 'a pick closes the menu');
    expect(find.text('Comedy'), findsOneWidget, reason: 'and the menu says what is picked');

    await tester.tap(find.text('Popular'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Recently Uploaded'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Recently Uploaded'), findsOneWidget);
    expect(find.text('Popular'), findsNothing);
  });

  testWidgets('Discover, Movies, TV Shows, Shorts, and Top Rated each render an independent tab search field', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    const shortsAddon = Addon(
      manifestUrl: 'https://example.com/shorts/repo.json',
      id: 'plugins.shorts',
      name: 'Shorts Extension',
      streams: true,
      plugins: true,
      meta: true,
      catalogs: [
        AddonCatalog(type: 'shorts', id: 'shorts/trending', name: 'Trending Shorts', search: true),
      ],
    );
    Addons.list.value = [
      Addon.tmdb.copyWith(enabled: true),
      shortsAddon,
    ];

    for (final tab in [
      (title: 'Discover', query: const DiscoverQuery(), catalog: null as CatalogRef?),
      (title: 'Movies', query: const DiscoverQuery(type: MediaType.movie), catalog: null as CatalogRef?),
      (title: 'TV Shows', query: const DiscoverQuery(type: MediaType.tv), catalog: null as CatalogRef?),
      (title: 'Shorts', query: const DiscoverQuery(type: MediaType.shorts), catalog: CatalogRef(shortsAddon, shortsAddon.catalogs.first)),
      (title: 'Top Rated', query: const DiscoverQuery(sort: SortBy.topRated), catalog: null as CatalogRef?),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DiscoverPage(
              key: ValueKey(tab.title),
              title: tab.title,
              initial: tab.query,
              catalog: tab.catalog,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(VyseSearchField), findsOneWidget, reason: '${tab.title} must expose its own search box');

      await tester.enterText(find.byType(TextField), 'heavens');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      expect(find.text('heavens'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 400));
    }
  });
  testWidgets('Movies/TV filter out anime catalogs like AnimeXin while AnimePage exposes anime extensions', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final prevAddons = Addons.list.value;
    addTearDown(() => Addons.list.value = prevAddons);

    const mixedBundle = Addon(
      manifestUrl: 'https://example.com/bundle/manifest.json',
      id: 'plugins.bundle',
      name: 'VyseTV Extensions',
      streams: true,
      plugins: true,
      meta: true,
      catalogs: [
        AddonCatalog(type: 'series', id: 'kissasian/kissasian_kdrama', name: 'KissAsian · Korean Drama'),
        AddonCatalog(type: 'series', id: 'animexin/animexin_ongoing', name: 'AnimeXin · Ongoing Donghua'),
        AddonCatalog(type: 'movie', id: 'animexin/animexin_movies', name: 'AnimeXin · Donghua Movies'),
        AddonCatalog(type: 'series', id: 'hstream/hstream_popular', name: 'HStream · Popular', genres: ['Ahegao', 'Fantasy', 'Yuri']),
        AddonCatalog(type: 'shorts', id: 'dramabox/dramabox_latest', name: 'DramaBox · New Short Dramas'),
      ],
    );

    expect(Addons.isAnimeCatalog(mixedBundle, mixedBundle.catalogs[0]), isFalse);
    expect(Addons.isAnimeCatalog(mixedBundle, mixedBundle.catalogs[1]), isTrue);
    expect(Addons.isAnimeCatalog(mixedBundle, mixedBundle.catalogs[2]), isTrue);
    expect(Addons.isAnimeCatalog(mixedBundle, mixedBundle.catalogs[3]), isTrue);
    expect(Addons.isAnimeCatalog(mixedBundle, mixedBundle.catalogs[4]), isFalse);

    Addons.list.value = [
      Addon.tmdb.copyWith(enabled: true),
      mixedBundle,
    ];

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: DiscoverPage(
            title: 'TV Shows',
            initial: DiscoverQuery(type: MediaType.tv),
          ),
        ),
      ),
    );
    await tester.pump();

    // TV Shows keeps KissAsian in Source menu and excludes AnimeXin & DramaBox.
    expect(find.text('Source'), findsOneWidget);
    await tester.tap(find.text('Source'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('KissAsian'), findsOneWidget);
    expect(find.text('AnimeXin'), findsNothing);
    expect(find.text('DramaBox'), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Extensions'), findsOneWidget);

    await tester.tap(find.text('Extensions'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('TV Shows extensions'), findsOneWidget);
  });

  testWidgets('AnimePage exposes Anime Extensions action and opens Anime extensions dialog', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AnimePage(),
        ),
      ),
    );
    await tester.pump();

    expect(find.byTooltip('Extensions'), findsOneWidget);
    await tester.tap(find.byTooltip('Extensions'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Anime extensions'), findsOneWidget);
  });

  testWidgets('AnimePage shows AniList | Extension pill bar and switches into Anime extension feeds', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final prevAddons = Addons.list.value;
    final prevAdultHome = AppSettings.showAdultHomeCatalogs.value;
    final prevAnimeAdult = AppSettings.animeAdult.value;
    addTearDown(() {
      Addons.list.value = prevAddons;
      AppSettings.showAdultHomeCatalogs.value = prevAdultHome;
      AppSettings.animeAdult.value = prevAnimeAdult;
    });

    // Even with stale adult=true on a mixed plugin repo, SFW AnimeXin catalogs remain accessible.
    const staleMixedBundle = Addon(
      manifestUrl: 'https://example.com/vyse-bundle/manifest.json',
      id: 'plugins.vyse_bundle',
      name: 'VyseTV Extensions (All Scrapers)',
      streams: true,
      plugins: true,
      meta: true,
      adult: true,
      catalogs: [
        AddonCatalog(type: 'series', id: 'animexin/animexin_ongoing', name: 'AnimeXin · Ongoing Donghua', genres: ['Action', 'Fantasy']),
        AddonCatalog(type: 'series', id: 'animexin/animexin_latest', name: 'AnimeXin · Latest Donghua & Anime'),
        AddonCatalog(type: 'series', id: 'hstream/hstream_popular', name: 'HStream · Popular', genres: ['Ahegao', 'Yuri'], adult: true),
      ],
    );

    Addons.list.value = [staleMixedBundle];
    AppSettings.showAdultHomeCatalogs.value = false;
    AppSettings.animeAdult.value = false;

    expect(AddonHome.isAllowedOnHome(staleMixedBundle, staleMixedBundle.catalogs[0]), isTrue);
    expect(AddonHome.isAllowedOnHome(staleMixedBundle, staleMixedBundle.catalogs[2]), isFalse);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AnimePage(),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('All'), findsOneWidget);
    expect(find.text('AniList'), findsOneWidget);
    expect(find.text('AnimeXin'), findsOneWidget);
    expect(find.text('HStream'), findsNothing);
    expect(find.text('From All sources'), findsOneWidget);
    expect(find.text('AnimeXin · Ongoing Donghua · Series'), findsOneWidget);
    expect(find.text('HStream · Popular · Series'), findsNothing);

    AppSettings.animeAdult.value = true;
    await tester.pump();
    expect(find.text('HStream'), findsOneWidget);
    AppSettings.animeAdult.value = false;
    await tester.pump();
    expect(find.text('HStream'), findsNothing);
    await tester.scrollUntilVisible(find.text('AniList Catalog'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('AniList Catalog'), findsOneWidget);

    tester.state<ScrollableState>(find.byType(Scrollable).first).position.jumpTo(0);
    await tester.pump();
    await tester.tap(find.text('AniList'));
    await tester.pump();

    expect(find.text('From AniList'), findsOneWidget);
    expect(find.text('AnimeXin · Ongoing Donghua · Series'), findsNothing);
    expect(find.text('AniList Catalog'), findsNothing);

    await tester.tap(find.text('AnimeXin'));
    await tester.pump();

    // Feed and Genre are PickMenu dropdowns in AnimePage (same BrowseBar layout as Discover).
    expect(find.text('Latest Donghua & Anime'), findsOneWidget);
    await tester.tap(find.text('Latest Donghua & Anime'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Ongoing Donghua'), findsOneWidget);

    await tester.tap(find.text('Ongoing Donghua'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Genre'), findsOneWidget);
    await tester.tap(find.text('Genre'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('All genres'), findsOneWidget);
    expect(find.text('Action'), findsOneWidget);
    await tester.tap(find.text('Action'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('All'));
    await tester.pump();
    expect(find.text('From All sources'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('AniList Catalog'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('AniList Catalog'), findsOneWidget);
  });

  test('Addon.ofPlugins keeps mixed SFW+18+ bundle non-adult overall while gating adult plugin catalogs', () {
    final repo = PluginRepoInfo(
      url: 'https://example.com/all/manifest.json',
      name: 'VyseTV Extensions (All Scrapers)',
      plugins: [
        PluginEntry(
          id: 'animexin',
          name: 'AnimeXin',
          url: 'https://example.com/animexin.js',
          types: ['series', 'movie'],
          scraper: true,
          catalogs: [PluginCatalog(id: 'ongoing', name: 'Ongoing', type: 'series')],
        ),
        PluginEntry(
          id: 'hstream',
          name: 'HStream',
          url: 'https://example.com/hstream.js',
          types: ['series', 'movie'],
          scraper: true,
          adult: true,
          catalogs: [PluginCatalog(id: 'popular', name: 'Popular', type: 'series')],
        ),
      ],
    );

    final addon = Addon.ofPlugins(repo);
    expect(addon.isAdult, isFalse);
    expect(addon.catalogs.single.isAdult, isFalse);
    expect(addon.pluginOn(repo.plugins[0]), isTrue);
    expect(addon.pluginOn(repo.plugins[1]), isFalse);

    final withAdult = Addon.ofPlugins(repo, adultOn: const ['hstream']);
    expect(withAdult.isAdult, isFalse);
    expect(withAdult.catalogs[0].isAdult, isFalse);
    expect(withAdult.catalogs[1].isAdult, isTrue);
  });

  testWidgets('SectionExtensionsDialog exposes Open action for non-plugin catalogs', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final prevAddons = Addons.list.value;
    addTearDown(() => Addons.list.value = prevAddons);

    const animeAddon = Addon(
      manifestUrl: 'https://example.com/anime/manifest.json',
      id: 'org.demo.anime',
      name: 'Demo Anime Addon',
      streams: true,
      meta: true,
      catalogs: [
        AddonCatalog(type: 'anime', id: 'popular', name: 'Popular Anime'),
      ],
    );
    Addons.list.value = [animeAddon];

    CatalogRef? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showSectionExtensionsDialog(
                context,
                kind: SectionExtensionKind.anime,
                onOpenCatalog: (ref) => opened = ref,
              ),
              child: const Text('Open Dialog'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open Dialog'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Demo Anime Addon'), findsOneWidget);
    expect(find.text('Open'), findsOneWidget);
    await tester.tap(find.text('Open'));
    await tester.pump();
    expect(opened?.catalog.id, equals('popular'));
  });

  test('DiscoverQuery serializes countries, tracks activeFilters, and clears cleanly', () {
    const base = DiscoverQuery(type: MediaType.movie);
    expect(base.countries, isEmpty);
    expect(base.activeFilters, equals(0));
    expect(base.params(tv: false, page: 1).containsKey('with_origin_country'), isFalse);

    final withCountries = base.copyWith(countries: {'KR', 'JP'});
    expect(withCountries.activeFilters, equals(2));
    expect(withCountries.params(tv: false, page: 1)['with_origin_country'], anyOf('KR|JP', 'JP|KR'));
    expect(withCountries == base, isFalse);

    final cleared = withCountries.cleared();
    expect(cleared.countries, isEmpty);
    expect(cleared.activeFilters, equals(0));
    expect(countryName('KR'), equals('South Korea'));
  });
}
