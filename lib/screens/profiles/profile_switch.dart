// Changing profile while VyseTV runs (the user, 2026-12-04: "why do we need an app restart? can
// we make it not restart and smooth"). What plays stops, syncing pauses, the profile's data is
// put in place (data/profiles/profiles.dart), every part of the app that keeps its data in
// memory reads it again, and the account it is signed in with takes over. The pages are then
// built afresh by the caller (Home, for the new profile).

import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;

import '../../core/nav_sections.dart' show NavLayout;
import '../../data/account/account.dart';
import '../../data/account/account_sync.dart';
import '../../data/lan_sync/lan_bubble_sync.dart';
import '../../data/app_settings.dart';
import '../../data/audiobooks/audiobook_player.dart';
import '../../data/catalog/tmdb.dart' show MyList;
import '../../data/live_tv/live_favorites.dart';
import '../../data/manga/manga_library.dart' show MangaFavorites, MangaHistory;
import '../../data/manga/sites/site_list.dart' show MangaSites;
import '../../data/merge/cross_source_merge.dart' show MergedMangaLinks, MergedNovelLinks;
import '../../data/novel/novel_library.dart' show NovelFavorites, NovelHistory, NovelReaderSettings, NovelSourcesPrefs;
import '../../data/novel/novel_plugins.dart' show NovelPlugins;
import '../../data/radio/radio_library.dart' show RadioLibrary;
import '../../data/radio/radio_player.dart' show RadioPlayer;
import '../../data/reels/reels_library.dart' show ReelsFavorites, ReelsFollows, ReelsHidden, ReelsSettings;
import '../../data/translation/translation_settings.dart' show AiTranslationSettings;
import '../../data/music/music_library.dart';
import '../../data/music/music_player.dart';
import '../../data/party/rooms.dart';
import '../../data/playback/watch_progress.dart';
import '../../data/profiles/profiles.dart';
import '../../data/trackers/tracker_hub.dart';
import '../home/up_next.dart';
import '../player/player_page.dart' show MiniPlayer;

/// Puts profile [id]'s data in place while the app runs. Nothing of one profile reaches the
/// other's account or lists on the way.
Future<void> switchProfile(String id) async {
  if (id == Profiles.active.value) return;
  // what plays stops, and the room you're in is left (it is your account's)
  MiniPlayer.close();
  await Future.wait([
    MusicPlayer.stopIfAny().catchError((Object _) {}),
    AudiobookPlayer.stopIfAny().catchError((Object _) {}),
    RadioPlayer.stopIfAny().catchError((Object _) {}),
    if (Rooms.mine.value != null) Rooms.leave().catchError((Object _) {}),
  ]);
  // no syncing while the data changes hands
  AccountSync.pause();
  LanBubbleSync.pause();
  try {
    await Profiles.swapTo(id);
    // the account first: a setting read in below that goes to the account (the name, the
    // avatar) goes to this profile's own
    try {
      await Account.reload();
    } catch (e) {
      debugPrint('Profiles: the account: $e');
    }
    AppSettings.reload();
    await Future.wait([
      WatchProgress.reload(),
      UpNext.reload(),
      MyList.reload(),
      MusicLibrary.reload(),
      MangaFavorites.reload(),
      MangaSites.reload(),
      NovelFavorites.reload(),
      NovelSourcesPrefs.reload(),
      NovelReaderSettings.reload(),
      MergedNovelLinks.reload(),
      MergedMangaLinks.reload(),
      if (NavLayout.reelsEnabled) ...[
        ReelsFavorites.reload(),
        ReelsFollows.reload(),
        ReelsHidden.reload(),
        ReelsSettings.reload(),
      ],
      RadioLibrary.reload(),
      AiTranslationSettings.reload(),
      LiveFavorites.reload(),
      AudiobookPlayer.reloadRecents(),
      TrackerHub.reload(),
    ].map((f) => f.catchError((Object _) {})));
    MangaHistory.reload();
    NovelHistory.reload();
    NovelPlugins.resetBootstrap();
    unawaited(NovelPlugins.ensureDefaultRepo());
  } finally {
    AccountSync.resume();
    await LanBubbleSync.resume();
  }
}
