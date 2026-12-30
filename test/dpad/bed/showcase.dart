// The app's main pages as a person sees them, over artwork that looks like artwork
// (scene_art.dart): for judging the look. Every page says its name and its overflows as it is done.
import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/lang.dart';
import 'package:vyse_tv/core/lean.dart';
import 'package:vyse_tv/core/liquid.dart';
import 'package:vyse_tv/core/nav.dart' show rootNavigatorKey;
import 'package:vyse_tv/core/theme.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/screens/details/details_page.dart';
import 'package:vyse_tv/screens/details/person_page.dart';
import 'package:vyse_tv/screens/home/home_page.dart';
import 'package:vyse_tv/screens/player/player_chrome.dart' show PlayKey;
import 'package:vyse_tv/screens/player/sources_page.dart';
import 'package:vyse_tv/screens/search/search_page.dart';
import 'package:vyse_tv/data/audiobooks/audiobook_downloads.dart';
import 'package:vyse_tv/data/downloads/download_shelves.dart';
import 'package:vyse_tv/data/downloads/downloads.dart';
import 'package:vyse_tv/screens/downloads/downloads_page.dart' show DownloadsPage, SavedSetPage;
import 'package:vyse_tv/data/live_tv/sports_schedule.dart';
import 'package:vyse_tv/data/sources/addons.dart';
import 'package:vyse_tv/screens/audiobooks/audiobooks_page.dart';
import 'package:vyse_tv/screens/manga/manga_page.dart';

import 'package:vyse_tv/widgets/common.dart' show Pressable, showToast;
import 'package:vyse_tv/widgets/dialogs/p2p_consent.dart';

import '../harness.dart';
import 'phase6_pages.dart' as six;
import 'many_downloads.dart';
import 'phase7_pages.dart' as seven;
import 'phase8_pages.dart' as eight;
import 'phase9_pages.dart' as nine;
import 'scene_art.dart';

const _only = String.fromEnvironment('ONLY');

/// `--dart-define=GLASS=true`: the same pages in Liquid Glass, in a folder of their own.
const _glass = bool.fromEnvironment('GLASS');

/// `--dart-define=LANGUAGE=ar`: each page is opened in English (the tests find their way by its
/// words), then the language is changed while it is up, as Settings does.
const _language = String.fromEnvironment('LANGUAGE');

Future<void> _translate(WidgetTester t, String page) async {
  if (_language.isEmpty) return;
  // ignore: invalid_use_of_visible_for_testing_member
  Lang.put(_language, Lang.parse(File('assets/lang/$_language.json').readAsStringSync()));
  await Bed.settle(t, rounds: 4);
  // the page starts again in its new language, and Servers looks over the network again with it:
  // let that end (it is under the fold on a phone and a TV, so there is no text to wait for)
  if (page != 'servers') return;
  for (var i = 0; i < 3; i++) {
    await Bed.realIo(t);
    await t.pump(const Duration(seconds: 2));
  }
}

const _tunes = <String, Map<String, Object>>{
  'clear': {'blur': 50, 'panelBlur': 75, 'tint': 80, 'light': 120},
  'frosted': {'blur': 260, 'panelBlur': 160, 'bend': 40, 'split': 0, 'tint': 115},
  'liquid': {'blur': 50, 'panelBlur': 45, 'bend': 75, 'edge': 230, 'split': 240, 'tint': 70, 'zoom': 200, 'light': 130},
  'pink': {'colour': 'FF6FA8', 'colourAmount': 60, 'angle': 90},
  'zero': {'blur': 0, 'panelBlur': 0, 'bend': 0, 'edge': 20, 'split': 0, 'zoom': 0, 'light': 0, 'round': 0, 'tint': 0, 'bright': 50, 'rich': 0},
  'most': {'blur': 300, 'panelBlur': 300, 'bend': 250, 'edge': 300, 'split': 400, 'zoom': 600, 'light': 250, 'round': 500, 'tint': 180, 'bright': 160, 'rich': 200},
};

Future<void> _tuned(Map<String, Object> to) async {
  for (final s in AppSettings.glassLook) {
    s.value = to[s.key.split('.').last] ?? s.fallback;
    addTearDown(() => s.value = s.fallback);
  }
}

/// Three moments of a notice coming, then two of them, over the page that is up.
Future<void> _notice(WidgetTester t, {required bool two}) async {
  final page = t.element(find.byType(HomePage).first);
  showToast(page, const Text('Added to My List'), icon: Icons.check_rounded);
  await t.pump();
  await t.pump(); // (its clock starts with the frame after the one that brings it)
  if (!two) {
    for (final (i, ms) in const [130, 90, 90, 90, 120, 160].indexed) {
      await t.pump(Duration(milliseconds: ms));
      await Bed.picture(t, 'showcase/${_glass ? 'glass/' : ''}notice_moment_$i');
    }
  }
  await t.pump(const Duration(milliseconds: 1200));
  if (!two) return;
  showToast(page, const Text('Mara Ellison: are you watching the new episode tonight? It is a long message'), icon: Icons.chat_bubble_rounded, onTap: () {});
  await t.pump();
  await t.pump();
  await t.pump(const Duration(milliseconds: 1300));
}


Future<void> bootShowcase(TargetPlatform as) async {
  await Bed.boot(as: as);
  CachedNetworkImageProvider.defaultCacheManager = Bed.images = SceneImages();
  await Bed.withContent();
}

Future<void> _page(WidgetTester t, String id) async {
  await Bed.pumpShell(t);
  await Bed.openSection(t, id);
  await Bed.settle(t, rounds: 4);
}

/// Brings the row over the grid up to the middle of the page.
Future<void> _toBar(WidgetTester t) async {
  await Scrollable.ensureVisible(t.element(find.byKey(const ValueKey('filters'))), alignment: .35);
  await Bed.settle(t, rounds: 3);
}

Future<void> _discoverBar(WidgetTester t) async {
  final before = Addons.list.value;
  addTearDown(() => Addons.list.value = before);
  await Bed.pumpShell(t);
  Addons.list.value = [
    ...before,
    for (final n in const ['Harbour', 'Tidewrack', 'Kite Box', 'Short Reel', 'Lantern'])
      Addon(
        manifestUrl: 'https://$n.test/repo.json', id: 'plugins.$n', name: n, streams: true, plugins: true, meta: true,
        catalogs: [AddonCatalog(type: 'series', id: '$n/popular', name: '$n · Popular'), AddonCatalog(type: 'series', id: '$n/latest', name: '$n · Latest')], //
      ),
  ];
  await Bed.openSection(t, 'discover');
  await Bed.settle(t, rounds: 4);
  await _toBar(t);
}

Future<void> _scrollHome(WidgetTester t, double by) async {
  final p = t.state<ScrollableState>(find.descendant(of: find.byType(HomePage), matching: find.byType(Scrollable)).first).position;
  p.jumpTo(by.clamp(0.0, p.maxScrollExtent));
  await Bed.settle(t, rounds: 5);
}

/// [body] with Settings > Appearance set so, put back at the end of the test.
Future<void> _in(WidgetTester t, Future<void> Function() body, {String? mode, String? style, String? theme, int? scale}) async {
  addTearDown(() {
    AppSettings.themeMode.set('dark');
    AppSettings.themeStyle.set('glow');
    AppSettings.themeId.set('vyse');
    AppSettings.uiScale.set(100);
    VyseColors.use(schemeFor(Brightness.dark));
  });
  if (mode != null) AppSettings.themeMode.set(mode);
  if (style != null) AppSettings.themeStyle.set(style);
  if (theme != null) AppSettings.themeId.set(theme);
  if (scale != null) AppSettings.uiScale.set(scale);
  await body();
}

/// The player part-way through a title, its controls up.
Future<void> _playing(WidgetTester t, {bool series = false, String look = 'stage'}) async {
  addTearDown(() => AppSettings.playerLook.set('stage'));
  AppSettings.playerLook.set(look);
  await Bed.openPlayer(t, series: series);
  // (a TV plays with Media3, which reports on a channel of its own)
  Future<void> say(String name, Object value) async {
    try {
      await Bed.videoProperty(t, name, value);
    } on StateError {
      await Bed.exoProperty(t, name, value);
    }
  }

  await say('duration', 6840.0);
  await say('time-pos', 2475.0);
  await Bed.settle(t, rounds: 2);
  await showControls(t);
}

/// Brings the player's controls up the way a person does: the mouse moves, or a finger taps.
Future<void> showControls(WidgetTester t) async {
  final size = OnScreens.current.size;
  if (Bed.platform == TargetPlatform.windows) {
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset(size.width * .4, size.height * .4));
    await mouse.moveTo(Offset(size.width * .42, size.height * .42));
    await t.pump(const Duration(milliseconds: 400));
    await mouse.removePointer();
    await t.pump(const Duration(milliseconds: 100));
  } else if (find.byType(PlayKey).evaluate().isEmpty) {
    await t.pump(const Duration(milliseconds: 400));
  }
}

/// Opens the menu whose key says [tip] (a TV's has no Quality or Speed key: left closed).
Future<void> _menu(WidgetTester t, String tip) async {
  if (_glass && const ['Audio', 'Quality', 'Sources', 'Speed', 'Settings'].contains(tip)) {
    await _menu(t, 'More');
    if (find.text(tip).evaluate().isEmpty) return;
    await t.tap(find.text(tip).last);
    return Bed.settle(t, rounds: 4);
  }
  final key = find.byWidgetPredicate((w) => w is Pressable && (w.tooltip ?? '').split(' (').first == tip);
  if (key.evaluate().isEmpty) return;
  await t.tap(key.first);
  await Bed.settle(t, rounds: 4);
}

final showcase = <String, Future<void> Function(WidgetTester t)>{
  'notice_one': (t) async {
    await Bed.pumpShell(t);
    await _notice(t, two: false);
  },
  'notice_two': (t) async {
    await Bed.pumpShell(t);
    await _notice(t, two: true);
  },
  'light_notice': (t) => _in(t, mode: 'light', () async {
    await Bed.pumpShell(t);
    await _notice(t, two: true);
  }),
  'dialog': (t) async {
    await Bed.pumpShell(t);
    unawaited(allowP2p(t.element(find.byType(HomePage).first)));
    await Bed.settle(t, rounds: 4);
  },
  'home_1': Bed.pumpShell,
  'home_2_rows': (t) async {
    await Bed.pumpShell(t);
    await _scrollHome(t, OnScreens.current.size.height * .78);
  },
  'home_3_pointed_at': (t) async {
    await Bed.pumpShell(t);
    await _scrollHome(t, OnScreens.current.size.height * .78);
    if (OnScreens.current.size.width < 1000) return;
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(Offset(OnScreens.current.size.width * .42, OnScreens.current.size.height * .5));
    await Bed.settle(t, rounds: 6);
  },
  'film': (t) async {
    await Bed.pumpShell(t);
    await Bed.push(t, DetailsPage(media: Bed.catalogue[0]));
    await Bed.settle(t, rounds: 4);
  },
  'series': (t) async {
    await Bed.pumpShell(t);
    await Bed.push(t, DetailsPage(media: Bed.catalogue[81]));
    await Bed.settle(t, rounds: 4);
  },
  'person': (t) async {
    await Bed.pumpShell(t);
    await Bed.push(t, const PersonPage(id: 500, name: 'Mara Ellison', profilePath: '/f500.jpg'));
    await Bed.settle(t, rounds: 4);
  },
  'search_1': (t) => _page(t, 'search'),
  'search_2_results': (t) async {
    await Bed.pumpShell(t);
    await Bed.push(t, SearchPage(query: 'night ${OnScreens.current.name}'));
    await Bed.settle(t, rounds: 8);
  },
  'discover': (t) => _page(t, 'discover'),
  'discover_bar': _discoverBar,
  'discover_genres': (t) async {
    await _discoverBar(t);
    await t.tap(find.text('Genre').first);
    await Bed.settle(t, rounds: 3);
  },
  // every few hundredths of a second of a menu opening, then closing
  'menu_moments': (t) async {
    await _discoverBar(t);
    await t.tap(find.text('Genre').first);
    await t.pump();
    await t.pump();
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 60));
      await Bed.picture(t, 'showcase/${_glass ? 'glass/' : ''}menu_open_$i');
    }
    await t.pump(const Duration(milliseconds: 600));
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    await t.pump();
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 52));
      await Bed.picture(t, 'showcase/${_glass ? 'glass/' : ''}menu_close_$i');
    }
    await Bed.settle(t, rounds: 2);
  },
  // what is behind the player's one key (Liquid Glass)
  'player_more': (t) async {
    await _playing(t, series: true);
    await _menu(t, 'More');
  },
  // the player's menu bar, from one menu to another
  'player_bar_moments': (t) async {
    await _playing(t, series: true);
    await _menu(t, 'Audio');
    final key = find.byWidgetPredicate((w) => w is Pressable && (w.tooltip ?? '').split(' (').first == 'Subtitles');
    await t.tap(key.first);
    await t.pump();
    await t.pump();
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 70));
      await Bed.picture(t, 'showcase/${_glass ? 'glass/' : ''}bar_$i');
    }
    await Bed.settle(t, rounds: 4);
  },
  'discover_sources': (t) async {
    await _discoverBar(t);
    await t.ensureVisible(find.text('TMDB').first);
    await t.tap(find.text('TMDB').first);
    await Bed.settle(t, rounds: 3);
  },
  'anime_bar': (t) async {
    await six.phase6Pages['Anime']!(t);
    await _toBar(t);
  },
  'anime': six.phase6Pages['Anime']!,
  'list': (t) => _page(t, 'list'),
  'history': (t) => _page(t, 'history'),
  'downloads': (t) => _page(t, 'downloads'),
  'downloads_full': (t) async {
    manyDownloads();
    addTearDown(() => Downloads.instance.debugSet(const []));
    await _page(t, 'downloads');
    await Bed.settle(t, rounds: 3);
  },
  'downloads_down': (t) async {
    manyDownloads();
    addTearDown(() => Downloads.instance.debugSet(const []));
    await _page(t, 'downloads');
    await t.scrollUntilVisible(find.text('Iron Sparrow'), 260, scrollable: find.descendant(of: find.byType(DownloadsPage), matching: find.byType(Scrollable)).first);
    await Bed.settle(t, rounds: 3);
  },
  'downloads_music': (t) async {
    manyDownloads();
    addTearDown(() => Downloads.instance.debugSet(const []));
    await _page(t, 'downloads');
    final music = find.descendant(of: find.byType(DownloadsPage), matching: find.text('Music'));
    await t.dragUntilVisible(find.descendant(of: find.byType(DownloadsPage), matching: find.text('All')), find.byType(DownloadsPage), const Offset(0, -120));
    if (music.evaluate().isEmpty) await t.drag(find.descendant(of: find.byType(DownloadsPage), matching: find.text('Films')).first, const Offset(-160, 0));
    await t.pump();
    await t.ensureVisible(music.first);
    await Bed.settle(t, rounds: 2);
    await t.tap(music.first);
    await Bed.settle(t, rounds: 3);
  },
  'downloads_show': (t) async {
    manyDownloads();
    addTearDown(() => Downloads.instance.debugSet(const []));
    await _page(t, 'downloads');
    await Bed.push(t, SavedSetPage(setKey: savedSets(Downloads.instance.items).firstWhere((s) => s.shelf == Shelf.shows).key));
    await Bed.settle(t, rounds: 3);
  },
  'ambient_settings': (t) async {
    await Bed.pumpShell(t);
    await eight.openSettings(t, 'Appearance', part: 'Ambient light');
    await Bed.settle(t, rounds: 3);
  },
  'ambient_vivid': (t) async {
    AppSettings.ambientPower.value = 230;
    AppSettings.ambientReach.value = 150;
    AppSettings.ambientRich.value = 150;
    addTearDown(() {
      for (final s in AppSettings.ambientLook) {
        s.value = s.fallback;
      }
    });
    await Bed.pumpShell(t);
    await eight.openSettings(t, 'Appearance', part: 'Ambient light');
    await Bed.settle(t, rounds: 3);
  },
  'subtitle_settings': (t) async {
    AppSettings.understood.value = 'English,Arabic';
    addTearDown(() => AppSettings.understood.value = '');
    await Bed.pumpShell(t);
    await eight.openSettings(t, 'Playback', part: 'Subtitles');
    await Bed.settle(t, rounds: 3);
  },
  'live': (t) async {
    final now = DateTime.now();
    Team team(String name, int n, String? score) => Team(name: name, short: name, logo: 'https://crest.test/w500/c$n.png', score: score);
    Match match(int i, int league, MatchState s, String status, String a, String b, [String? x, String? y]) => Match(
      id: 'm$i', league: leagues[league], leagueLogo: null, name: '$a v $b', start: now.add(Duration(hours: i)), state: s, status: status,
      home: team(a, i * 2, x), away: team(b, i * 2 + 1, y), broadcasts: const [], //
    );
    SportsSchedule.debugDay = (_) async => [
      match(1, 1, MatchState.live, "67'", 'Harbour City', 'Northbound', '2', '1'),
      match(2, 9, MatchState.live, 'Q3 4:12', 'Tidewrack', 'Old Pines', '78', '81'),
      for (var i = 3; i < 9; i++) match(i, i, MatchState.upcoming, '', ['Marrow', 'Kite Town', 'Sundial', 'Riverkeeper', 'Glasshouse', 'Stillwater'][i - 3], ['Far Country', 'Greywater', 'The Fold', 'Blue Hour', 'Winterline', 'Hollow Pine'][i - 3]),
    ];
    addTearDown(() => SportsSchedule.debugDay = null);
    await _page(t, 'live');
  },
  'servers': (t) => _page(t, 'servers'),
  'music': seven.phase7Pages['Music, with a song on']!,
  'music_player': seven.phase7Pages['Music, the full player']!,
  'manga': (t) async {
    const names = ['Paper Lanterns', 'Iron Sparrow', 'Glass Orchard', 'Saltwater Saints', 'The Hollow Crown', 'Signal Fires', 'Winter Atlas', 'Tin Soldier Blues', 'Moonlit Courier', 'Ashfall Academy', 'Quiet Thunder'];
    MangaPage.debugLatest = () async => [for (final (i, n) in names.indexed) Bed.mangaCalled(n, i)];
    addTearDown(() => MangaPage.debugLatest = null);
    await seven.phase7Pages['Manga']!(t);
  },
  'manga_series': seven.phase7Pages['Manga, a series']!,
  'audiobooks': (t) async {
    const names = ['The Weather Station', 'Borrowed Time', 'Harbor of Stars', 'A Quiet Year', 'The Cartographer', 'Second Wind', 'Paper Moons', 'Northbound', 'Small Hours', 'Kite Season'];
    AudiobooksPage.debugSearch = (q) async => [
      for (final (i, n) in names.indexed)
        Bed.bookCalled(n, '$q/$i'),
    ];
    addTearDown(() => AudiobooksPage.debugSearch = null);
    await seven.phase7Pages['Audiobooks']!(t);
  },
  'downloads_book': (t) async {
    await t.runAsync(() => downloadBook(Bed.books[0], Bed.bookChapters));
    addTearDown(() async {
      for (final d in savedBooks().values.expand((l) => l).toList()) {
        await Downloads.instance.remove(d);
      }
    });
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 700)));
    await _page(t, 'downloads');
    await Bed.settle(t, rounds: 3);
  },
  'audiobook_page': (t) async {
    await Bed.pumpShell(t);
    await seven.phase7Pages['Audiobooks, a book']!(t);
  },
  'novels': (t) => _page(t, 'novels'),
  'radio': (t) => _page(t, 'radio'),
  'party': nine.phase9Pages['Party']!,
  'party_room': nine.phase9Pages['Party, a room']!,
  'party_chat': nine.phase9Pages['Party, a conversation']!,
  // the other looks people choose
  'light_home': (t) => _in(t, mode: 'light', () => Bed.pumpShell(t)),
  'old_film': (t) => _old(t, () async {
    await Bed.pumpShell(t);
    await Bed.push(t, DetailsPage(media: Bed.catalogue[0]));
    await Bed.settle(t, rounds: 4);
  }),
  'old_series': (t) => _old(t, () async {
    await Bed.pumpShell(t);
    await Bed.push(t, DetailsPage(media: Bed.catalogue[81]));
    await Bed.settle(t, rounds: 4);
  }),
  'back_white_home': (t) => _on(t, 'white', () => Bed.pumpShell(t)),
  'back_plum_home': (t) => _on(t, '1A0F1E', () => Bed.pumpShell(t)),
  'back_black_film': (t) => _on(t, 'black', () async {
    await Bed.pumpShell(t);
    await Bed.push(t, DetailsPage(media: Bed.catalogue[0]));
    await Bed.settle(t, rounds: 4);
  }),
  'light_film': (t) => _in(t, mode: 'light', () async {
    await Bed.pumpShell(t);
    await Bed.push(t, DetailsPage(media: Bed.catalogue[0]));
    await Bed.settle(t, rounds: 4);
  }),
  'light_settings': (t) => _in(t, mode: 'light', () => eight.openSettings(t, 'Appearance')),
  'solid_home': (t) => _in(t, style: 'solid', theme: 'violet', () => Bed.pumpShell(t)),
  'solid_film': (t) => _in(t, style: 'solid', theme: 'violet', () async {
    await Bed.pumpShell(t);
    await Bed.push(t, DetailsPage(media: Bed.catalogue[0]));
    await Bed.settle(t, rounds: 4);
  }),
  'size_75_series': (t) => _in(t, scale: 75, () async {
    await Bed.pumpShell(t);
    await Bed.push(t, DetailsPage(media: Bed.catalogue[81]));
    await Bed.settle(t, rounds: 4);
  }),
  'size_150_home': (t) => _in(t, scale: 150, () => Bed.pumpShell(t)),
  'size_150_series': (t) => _in(t, scale: 150, () async {
    await Bed.pumpShell(t);
    await Bed.push(t, DetailsPage(media: Bed.catalogue[81]));
    await Bed.settle(t, rounds: 4);
  }),
  'settings': (t) => eight.openSettings(t, 'Appearance'),
  'settings_look': (t) => eight.openSettings(t, 'Appearance', part: 'Look'),
  'glass_settings': (t) => eight.openSettings(t, 'Appearance', part: 'Liquid Glass'),
  'glass_settings_down': (t) async {
    await eight.openSettings(t, 'Appearance', part: 'Liquid Glass');
    Liquid.choice.set(true);
    await Bed.settle(t, rounds: 2);
    await _tuned(const {});
    await t.scrollUntilVisible(find.text('Bending'), 200, scrollable: find.ancestor(of: find.text('Blur'), matching: find.byType(Scrollable)).last);
    await Bed.settle(t, rounds: 3);
  },
  // Home and a menu with the glass's settings at their ends
  for (final MapEntry(:key, :value) in _tunes.entries) ...{
    'tuned_${key}_home': (t) async {
      await _tuned(value);
      await Bed.pumpShell(t);
      await _scrollHome(t, OnScreens.current.size.height * .78);
    },
    'tuned_${key}_menu': (t) async {
      await _tuned(value);
      await _discoverBar(t);
      await t.tap(find.text('Genre').first);
      await Bed.settle(t, rounds: 4);
    },
  },
  'settings_subtitles': (t) => eight.openSettings(t, 'Subtitles'),
  if (_language.isNotEmpty)
    for (final tab in eight.settingsTabs) 'settings_all_${tab.replaceAll(RegExp('[^A-Za-z]'), '_')}': (t) => eight.openSettings(t, tab),
  'sources': (t) async {
    await Bed.pumpShell(t);
    unawaited(rootNavigatorKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => SourcesPage(media: Bed.catalogue[0]))));
    await Bed.settle(t, rounds: 6);
  },
  'player_film': (t) => _playing(t),
  'player_series': (t) => _playing(t, series: true),
  'player_series_classic': (t) => _playing(t, series: true, look: 'classic'),
  'player_menu': (t) async {
    await _playing(t, series: true);
    await t.sendKeyEvent(LogicalKeyboardKey.keyC);
    await Bed.settle(t, rounds: 3);
  },
  'player_episodes': (t) async {
    await _playing(t, series: true);
    await _menu(t, 'Episodes');
  },
  'player_audio': (t) async {
    await _playing(t, series: true);
    await _menu(t, 'Audio');
  },
  'player_quality': (t) async {
    await _playing(t, series: true);
    await _menu(t, 'Quality');
  },
  'player_sources': (t) async {
    await _playing(t, series: true);
    await _menu(t, 'Sources');
  },
  'player_speed': (t) async {
    await _playing(t, series: true);
    await _menu(t, 'Speed');
  },
  'player_settings': (t) async {
    await _playing(t, series: true);
    await _menu(t, 'Settings');
  },
  'player_remote': (t) async {
    await _playing(t, series: true);
    await Bed.dpadMode(t);
    await Bed.down(t);
  },
};

Future<void> _old(WidgetTester t, Future<void> Function() page) async {
  AppSettings.detailsPage.set('old');
  addTearDown(() => AppSettings.detailsPage.set('new'));
  await page();
}

Future<void> _on(WidgetTester t, String back, Future<void> Function() page) async {
  AppSettings.pageBack.set(back);
  addTearDown(() => AppSettings.pageBack.set(''));
  await page();
}

/// One test per page, so a page that breaks is named and the rest are still taken.
/// [also]: more screens for the player's pages alone (a phone on its side, a small window).
void showcaseTests(TargetPlatform as, List<Screen> screens, {List<Screen> also = const []}) {
  setUpAll(() => bootShowcase(as));
  for (final e in showcase.entries) {
    if (_only.isNotEmpty && !_only.split(',').any((o) => e.key.startsWith(o))) continue;
    testWidgets(e.key, (t) async {
      final tv = OnScreens.current == Screens.tv;
      if (tv) Lean.debugOn = true;
      Liquid.choice.set(_glass);
      addTearDown(() => Liquid.choice.set(false));
      addTearDown(() => Lean.debugOn = null);
      // back to English once the page is gone (Servers would look over the network again)
      // ignore: invalid_use_of_visible_for_testing_member
      if (_language.isNotEmpty) addTearDown(() => Lang.put('en', const {}));
      final over = await Bed.overflows(() async {
        await e.value(t);
        if (tv && !e.key.startsWith('player')) {
          await Bed.dpadMode(t);
          await Bed.down(t);
        }
        await _translate(t, e.key);
        await Bed.picture(t, 'showcase/${_glass ? 'glass/' : ''}${e.key}');
      });
      debugPrint('SHOT ${e.key} ${OnScreens.current.tag}${over.isEmpty ? '' : '  OVERFLOWS ${over.toSet().join(' | ')}'}');
      if (e.key.contains('notice')) await t.pump(const Duration(seconds: 7));
      if (e.key.contains('notice')) await t.pump(const Duration(seconds: 2));
      if (e.key.startsWith('player')) await Bed.closePlayer(t);
      if (e.key.startsWith('music') || e.key.startsWith('audio')) await seven.quiet(t);
      if (e.key.startsWith('party')) nine.signOut();
      expect(over, isEmpty);
    }, variant: OnScreens([...screens, if (e.key.startsWith('player')) ...also]));
  }
}
