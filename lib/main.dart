import 'dart:async';
import 'dart:io';

import 'core/accent.dart';
import 'data/account/account.dart';
import 'data/account/account_sync.dart';
import 'data/account/local_accounts.dart';
import 'data/lan_sync/lan_background.dart';
import 'data/lan_sync/lan_bubble_sync.dart';
import 'data/lan_sync/lan_handoff_router.dart';
import 'data/sources/addons.dart' show Addons;
import 'data/sources/cloudstream/cs_setup.dart' show CsSetup;
import 'data/sources/badges.dart' show Badges;
import 'data/audiobooks/audiobook_player.dart' show AudiobookPlayer;
import 'data/live_tv/live_favorites.dart' show LiveFavorites;
import 'services/iptv/iptv_settings.dart' show IptvSettings;
import 'services/iptv/iptv_storage.dart' show IptvStore;
import 'services/iptv/m3u_store.dart' show M3uStore;
import 'data/discord/discord_presence.dart' show DiscordPresence;
import 'data/playback/now_playing.dart';
import 'data/playback/watch_next.dart';
import 'data/usage/usage_count.dart';
import 'data/manga/manga_library.dart' show MangaFavorites, MangaHistory;
import 'data/manga/sites/site_list.dart' show MangaSites;
import 'data/merge/cross_source_merge.dart' show MergedMangaLinks, MergedNovelLinks;
import 'data/novel/local_epub.dart';
import 'data/novel/novel_library.dart' show NovelFavorites, NovelHistory, NovelReaderSettings, NovelSourcesPrefs;
import 'data/radio/radio_library.dart' show RadioLibrary;
import 'data/translation/local_model_manager.dart' show LocalModelManager;
import 'data/translation/translation_settings.dart' show AiTranslationSettings;
import 'data/party/alerts.dart' show PartyAlerts;
import 'data/party/dms.dart' show Dms;
import 'data/party/friends.dart' show Friends;
import 'data/party/party.dart' show PartyPresence;
import 'data/party/party_live.dart' show PartyLive;
import 'data/party/party_music.dart' show PartyMusic;
import 'data/party/lan_watch_party.dart' show LanWatchParty;
import 'data/party/lounges.dart' show Lounges;
import 'data/party/rooms.dart' show Rooms;
import 'data/party/voice.dart' show Voice;
import 'data/party/watch_party.dart' show WatchParty;
import 'data/app_settings.dart';
import 'data/net.dart' show EncryptedDns;
import 'data/catalog/tmdb.dart' show MyList;
import 'data/catalog/tmdb_key.dart' show TmdbKey;
import 'data/downloads/downloads.dart';
import 'data/first_run.dart' show FirstRun;
import 'data/downloads/downloads.dart' show Downloads;
import 'data/music/music_downloads.dart' show MusicDownloads;
import 'data/novel/novel_downloads.dart' show NovelDownloads;
import 'data/subtitles/subtitles.dart' as subs;
import 'data/translation/translation_service.dart' show AiTranslationService;
import 'data/usenet/usenet.dart';
import 'data/sources/torrents.dart' show Torrents;
import 'data/music/music_library.dart' show MusicLibrary;
import 'data/sources/debrid/debrid.dart' show Debrid;
import 'data/sources/film_sources/febbox_account.dart' show FebBox;
import 'data/anime/anilist.dart' show AniList;
import 'data/anime/anime_sources.dart' show AnimeTarget;
import 'data/playback/separate_player_window.dart';
import 'data/playback/watch_progress.dart';
import 'screens/player/player_page.dart' show PlayerPage;
import 'data/trackers/list_statuses.dart';
import 'data/trackers/tracker_hub.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import 'core/frame_timing.dart';
import 'core/selftest.dart';
import 'core/platform/smooth_motion.dart';
import 'core/interface_scale.dart';
import 'core/lang.dart';
import 'core/layout.dart';
import 'core/platform/window_background.dart';
import 'core/lean.dart';
import 'core/liquid.dart';
import 'core/nav.dart' show rootNavigatorKey;
import 'core/logs/perf.dart';
import 'core/logs/stalls.dart';
import 'core/logs/start_log.dart';
import 'core/theme.dart';
import 'core/tv_theme.dart' show tvLook;
import 'dpad/dpad_root.dart';
import 'dpad/gamepad.dart';
import 'dpad/input_mode_tracker.dart';
import 'core/platform/apple_tv.dart';
import 'core/platform/computer_prefs.dart';
import 'core/platform/desktop_window_layout.dart';
import 'core/platform/device_performance.dart';
import 'core/platform/gpu_texture_cap.dart';
import 'core/platform/platform_detector.dart' show PlatformDetector, TvDetectionService;
import 'core/platform/webos.dart';
import 'core/platform/tizen_tv.dart';
import 'core/platform/tv_secrets.dart';
import 'core/platform/webos_window.dart';
import 'screens/home/up_next.dart' show UpNext;
import 'screens/shell/intro_screen.dart';
import 'screens/shell/shell.dart' show WindowBarLayer;
import 'data/profiles/profiles.dart';
import 'widgets/common.dart' show showToast;
import 'widgets/section_chrome.dart' show NetImage;
import 'services/iptv/iptv_settings.dart';

/// Phones and tablets: draw edge-to-edge so devices with a 3-button or gesture navigation bar
/// keep system controls visible (issues #1 / #12). The video player enters immersive mode on its own.
void _configureSystemBars() {
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarContrastEnforced: false,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarIconBrightness: Brightness.light,
  ));
}

/// A step of the start that must never keep the app from opening: what goes wrong in it, at
/// once or later, is logged and the start goes on.
void _safely(FutureOr<void> Function() step) {
  try {
    final started = step();
    if (started is Future<void>) unawaited(started.then<void>((_) {}, onError: _startFailed));
  } catch (e, s) {
    _startFailed(e, s);
  }
}

// (written down where it can be asked for: core/logs/start_log.dart)
void _startFailed(Object e, StackTrace s) => StartLog.failed('a part of the start', e, s);

Future<void> main(List<String> args) async {
  // A build's own check, asked for by the GitHub jobs (VYSE_SELFTEST): it reports and quits
  final selfTest = SelfTest.asked;
  if (selfTest != null) await SelfTest.run(selfTest);
  VyseBinding.ensureInitialized(); // (Flutter's own, with reduce-motion in the app's hands: core/lean.dart)

  final playerWindowPath = SeparatePlayerWindow.argPath(args);
  if (playerWindowPath != null) {
    await _runStandalonePlayer(playerWindowPath);
    return;
  }
  // Everything that is read before the first page. On a computer the window only shows once a
  // page has been drawn, so whatever goes wrong in here must never stop the start: VyseTV then
  // ran with no window at all, at every start (two testers on Windows, 2026-12-12; the settings
  // file not reading does it). A step that fails is written down and the start goes on.
  try {
    await _prepare();
  } catch (e, s) {
    StartLog.failed('the start', e, s);
  }
  NetImage.headersFor = MangaSites.headersFor;
  NetImage.localFile = LocalEpubs.fileFor; // (pictures of an EPUB of your own)
  runApp(const VyseApp());
  WidgetsBinding.instance.addPostFrameCallback((_) {
    _safely(LocalEpubs.initialize);
    _safely(NovelReaderSettings.reload);
    _safely(AiTranslationSettings.reload);
    _safely(LocalModelManager.instance.refresh);
    _safely(Usenet.initialize);
  });
  // game controllers, as the remote's keys (Settings can turn them off)
  Gamepad.instance.start();
  // (an LG TV: the remote's Back key is asked for again once the first page is up)
  if (WebOS.isTv) WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(WebosWindow.keepBackKey()));
  // (an Android TV: a renderer picked in Settings drew, so it stays picked)
  confirmRendererOnceDrawn();
  startPerfLog();
  StallLog.start(); // a computer: freezes of a second or more, to %TEMP%\vyse_stalls.log
  // (a computer: your Discord status, once the intro is over and the app is up; nothing at all on
  // a phone or a TV)
  Timer(const Duration(seconds: 6), DiscordPresence.startForApp);
  // (a computer: the settings file didn't read at this start, and what was done about it)
  _tellOfRepair();
}

Future<void> _runStandalonePlayer(String payloadPath) async {
  try {
    ComputerPrefs.install();
    if (!kIsWeb && !AppleTv.isTv && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS)) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarContrastEnforced: false,
        statusBarIconBrightness: Brightness.light,
        systemNavigationBarIconBrightness: Brightness.light,
      ));
    }
    await Profiles.prepare().timeout(const Duration(seconds: 4), onTimeout: () {});
    await AppSettings.initialize();
    await Lang.start();
    _safely(EncryptedDns.start);
    _safely(Addons.start);
    _safely(CsSetup.start);
    await Future.wait([
      for (final step in <Future<Object?>>[
        WatchProgress.initialize(),
        Debrid.initialize(),
        FebBox.initialize(),
        TmdbKey.initialize(),
        Account.initialize(),
      ])
        step.timeout(const Duration(seconds: 4), onTimeout: () => null).then<void>((_) {}, onError: _startFailed),
    ]);
  } catch (e, s) {
    StartLog.failed('standalone player start', e, s);
  }
  final payload = await SeparatePlayerWindow.readAndDelete(payloadPath);
  if (payload == null) {
    if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      exit(0);
    }
    await SystemNavigator.pop();
    return;
  }
  LanBubbleSync.instance.initializeReadOnly(
    initialIdentity: payload.parsedLanIdentity,
    initialConfig: payload.parsedLanConfig,
    initialPeers: payload.parsedLanPeers,
  );
  if (isDesktopNative) {
    try {
      await DesktopWindowLayout.initialize(backgroundColor: Colors.black, title: payload.windowTitle);
      if (isMacNative) windowManager.addListener(_MacFullScreenWatch());
      windowManager.addListener(_FullScreenWatch());
    } catch (_) {}
  }
  runApp(_StandalonePlayerApp(payload: payload));
}

class _StandalonePlayerApp extends StatefulWidget {
  const _StandalonePlayerApp({required this.payload});
  final PlayerWindowPayload payload;

  @override
  State<_StandalonePlayerApp> createState() => _StandalonePlayerAppState();
}

class _StandalonePlayerAppState extends State<_StandalonePlayerApp> {
  AnimeTarget? _anime;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _loadAnime();
  }

  Future<void> _loadAnime() async {
    final aid = widget.payload.animeId;
    if (aid != null && widget.payload.directPlayback == null) {
      try {
        final a = await AniList.details(aid);
        if (mounted) _anime = AnimeTarget(a, episodes: a.aired ?? a.episodes);
      } catch (_) {}
    }
    if (mounted) setState(() => _ready = true);
  }

  void _closeWindow() {
    if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      exit(0);
    }
    unawaited(() async {
      await SystemChrome.setPreferredOrientations(const []);
      final handled = await SeparatePlayerWindow.closeAndroidWindow();
      if (!handled) await SystemNavigator.pop();
    }());
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.payload;
    final home = !_ready
        ? const ColoredBox(color: Colors.black, child: Center(child: CircularProgressIndicator()))
        : PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) _closeWindow();
            },
            child: PlayerPage(
              media: p.media,
              episode: p.playerEpisode,
              runtime: p.runtime,
              anime: p.directPlayback == null ? _anime : null,
              server: p.directPlayback,
              initialServer: p.initialServer,
              startAt: p.startAtMs != null && p.startAtMs! > 0 ? Duration(milliseconds: p.startAtMs!) : null,
              initialSubDelay: p.initialSubDelay,
              initialRate: p.initialRate,
              onClose: _closeWindow,
            ),
          );
    return MaterialApp(
      navigatorKey: rootNavigatorKey,
      title: p.windowTitle,
      debugShowCheckedModeBanner: false,
      locale: Lang.locale,
      supportedLocales: [Lang.locale],
      localizationsDelegates: Lang.delegates,
      theme: buildVyseTheme(brightness: Brightness.dark, system: null),
      darkTheme: buildVyseTheme(brightness: Brightness.dark, system: null),
      themeMode: ThemeMode.dark,
      scrollBehavior: const VyseScrollBehavior(),
      home: home,
    );
  }
}

/// What VyseTV reads and starts before its first page is drawn.
Future<void> _prepare() async {
  // A computer: the settings file is kept so that it can't stop the start, before anything
  // reads a setting (core/platform/computer_prefs.dart)
  ComputerPrefs.install();
  // An LG TV older than webOS 24 has no key service for sign-ins and keys: see the class.
  if (LinuxTv.isTv) TvSecrets.install();
  // Apple TV: the plugins Flutter's tool does not register there, and the rest of what an
  // Apple TV needs first (core/platform/apple_tv.dart)
  AppleTv.install();
  // a device's first start? Asked before anything below saves something of its own
  await StartLog.step('the first start', FirstRun.look);
  // the profile picked last time is put in place before anything reads its data
  await Profiles.prepare().timeout(const Duration(seconds: 4), onTimeout: () {});
  // Android TV and Google TV: known before anything is drawn, so the app opens in D-pad mode
  // there, with the ring on its first control (an LG, a Samsung and an Apple TV likewise)
  if (!kIsWeb && (defaultTargetPlatform == TargetPlatform.android || LinuxTv.isTv || AppleTv.isTv)) {
    // Upstream's lighter tier for weak boxes (a 32-bit system, or about 2 GB of memory): no glow
    // round the focused control, focus moves at once instead of animating, smaller caches.
    // It was in the app but never asked, so every TV got the full tier.
    // (Both asked at once: neither needs the other's answer.)
    await Future.wait([
      TvDetectionService.getInstance().then((_) {}, onError: (Object _) {}),
      DevicePerformance.getInstance().then((_) => _safely(Lean.decide), onError: (Object _) {}),
    ]);
  }
  unawaited(GpuTextureCap.loadAndMaybeProbe().then((_) {}, onError: (Object _) {}));
  // (an Apple TV says it is iOS, and has no system bars)
  if (!kIsWeb && !AppleTv.isTv && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS)) {
    _configureSystemBars();
  }
  await StartLog.step('the Live TV settings', IptvSettings.initialize);
  await StartLog.step('the settings', AppSettings.initialize);
  // the interface's language (assets/lang), before anything says a word
  await StartLog.step('the language', Lang.start);
  // 90/120 Hz screens on an Android phone: Settings > Appearance > Smooth motion
  _safely(SmoothMotion.start);
  // Settings > Playback > Network > Encrypted DNS: with a server chosen, every HttpClient made
  // from here on (package:http, images, WebSockets, the relays) looks names up with it
  // (data/net.dart). Before anything else goes online, so the long-lived clients get it too.
  _safely(EncryptedDns.start);
  _safely(FirstRun.start); // (the languages of a first start, while the opening plays)
  _safely(NetImage.installCache);
  // On a TV the interface is drawn the lean way (fewer frames, less paint), unless Settings says not
  _safely(Lean.decide);
  await StartLog.step('the torrent engine', Torrents.initialize); // iPhone and iPad: is the engine in this build (instant elsewhere)
  _safely(Downloads.instance.initialize); // the saved list; nothing starts by itself
  _safely(Addons.start);
  _safely(CsSetup.start); // CloudStream extensions: only whether they are on; nothing starts
  _safely(Badges.start);
  // Read together: each of these reads only its own saved data and the settings above, never
  // what another of them reads, and the first frame waits for all of them. One after another,
  // every keychain read (Debrid's five, FebBox's, the TMDB key's, Usenet's) was a trip to the
  // Android side and back before the next was even asked for; now they are all asked at once
  // (the keychain still answers them in turn) while the rest is read in the meantime.
  // (One that fails leaves its own part empty or off; the app still opens.)
  await Future.wait([
    for (final step in <Future<Object?>>[
    WatchProgress.initialize(),
    UpNext.initialize(), // Continue watching's next episodes, as last found
    MyList.initialize(),
    ListStatuses.reload(), // (which of them AniList has as paused or finished)
    MusicLibrary.initialize(),
    NovelFavorites.reload(),
    NovelSourcesPrefs.reload(),
    MergedNovelLinks.reload(),
    MergedMangaLinks.reload(),
    RadioLibrary.reload(),
    Debrid.initialize(),
    FebBox.initialize(), // (its token, from the keychain: the FebBox source is asked with one)
    TmdbKey.initialize(), // (your own TMDB key, from the keychain: TMDB is asked with it)
    Account.initialize(),
    ])
      step.timeout(const Duration(seconds: 4), onTimeout: () => null).then<void>((_) {}, onError: _startFailed),
  ]);
  // Party and the rest that follow the account: most of it runs only once someone is signed in,
  // so a part that fails as it starts stays off, and the app opens all the same.
  _safely(PartyPresence.start);
  _safely(Friends.start);
  _safely(Dms.start);
  _safely(Rooms.start);
  _safely(Lounges.start);
  _safely(Voice.start);
  _safely(WatchParty.start);
  _safely(PartyMusic.start);
  // music and audiobooks in the media notification and on the lock screen (phones and tablets)
  _safely(NowPlaying.start);
  // Android TV and Google TV: in-progress titles and next episodes in the launcher's Watch Next row
  _safely(WatchNext.start);
  // this device, in the count of devices that use VyseTV (Settings > About turns it off)
  _safely(UsageCount.start);
  _safely(MusicDownloads.ensureWired);
  _safely(NovelDownloads.ensureWired);
  Downloads.translateNovelHtml = (html) async {
    final blocks = AiTranslationService.extractChapterBlocks(html);
    if (blocks.isEmpty) return html;
    final out = StringBuffer();
    for (final b in blocks) {
      if (b.text.trim().isEmpty) continue;
      final t = await AiTranslationService.instance.translateQuick(b.text);
      out.writeln('<p>${t.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;')}</p>');
    }
    return out.toString();
  };
  subs.aiSubtitleTranslator = (lines, targetCode) async {
    final out = <String>[];
    for (final line in lines) {
      out.add(await AiTranslationService.instance.translateQuick(line, targetLangOverride: targetCode));
    }
    return out;
  };
  _safely(PartyLive.start);
  _safely(PartyAlerts.start);
  final syncSources = <SyncSource>[
    SyncSource(
      kind: 'progress',
      snapshot: WatchProgress.syncSnapshot,
      apply: WatchProgress.syncApply,
      changes: WatchProgress.entries,
      timeOf: (d) {
        final u = (d['u'] as num?)?.toInt();
        return (u != null && u > 0) ? u : null;
      },
      merge: WatchProgress.syncMerge,
      isReady: () => WatchProgress.isReady,
    ),
    SyncSource(
      kind: 'mylist',
      snapshot: MyList.syncSnapshot,
      apply: MyList.syncApply,
      changes: MyList.items,
      timeOf: (d) {
        final a = (d['a'] as num?)?.toInt();
        return (a != null && a > 0) ? a : null;
      },
      isReady: () => MyList.isReady,
    ),
    SyncSource(
      kind: 'settings',
      snapshot: AppSettings.syncSnapshot,
      apply: AppSettings.syncApply,
      changes: AppSettings.anySynced,
      remoteWinsFirst: true,
    ),
    SyncSource(kind: 'manga_fav', snapshot: MangaFavorites.syncSnapshot, apply: MangaFavorites.syncApply, changes: MangaFavorites.items),
    SyncSource(
      kind: 'manga_read',
      snapshot: MangaHistory.syncSnapshot,
      apply: MangaHistory.syncApply,
      changes: MangaHistory.revision,
      timeOf: (d) {
        final t = (d['t'] as num?)?.toInt();
        return (t != null && t > 0) ? t : null;
      },
    ),
    SyncSource(
      kind: 'manga_sites',
      snapshot: MangaSites.syncSnapshot,
      apply: MangaSites.syncApply,
      changes: MangaSites.changes,
      remoteWinsFirst: true,
    ),
    SyncSource(kind: 'novel_fav', snapshot: NovelFavorites.syncSnapshot, apply: NovelFavorites.syncApply, changes: NovelFavorites.items),
    SyncSource(
      kind: 'novel_read',
      snapshot: NovelHistory.syncSnapshot,
      apply: NovelHistory.syncApply,
      changes: NovelHistory.revision,
      timeOf: (d) {
        final t = (d['t'] as num?)?.toInt();
        return (t != null && t > 0) ? t : null;
      },
    ),
    SyncSource(
      kind: 'novel_prefs',
      snapshot: NovelSourcesPrefs.syncSnapshot,
      apply: NovelSourcesPrefs.syncApply,
      changes: NovelSourcesPrefs.changes,
      remoteWinsFirst: true,
    ),
    SyncSource(kind: 'live_fav', snapshot: LiveFavorites.syncSnapshot, apply: LiveFavorites.syncApply, changes: LiveFavorites.changes),
    SyncSource(
      kind: 'iptv_settings',
      snapshot: IptvSettings.syncSnapshot,
      apply: IptvSettings.syncApply,
      changes: IptvSettings.changeNotifier,
      remoteWinsFirst: true,
    ),
    SyncSource(kind: 'iptv_portals', snapshot: IptvStore.syncSnapshot, apply: IptvStore.syncApply, changes: IptvStore.changes),
    SyncSource(kind: 'iptv_m3u', snapshot: M3uStore.syncSnapshot, apply: M3uStore.syncApply, changes: M3uStore.changes),
    SyncSource(kind: 'radio_fav', snapshot: RadioLibrary.syncSnapshot, apply: RadioLibrary.syncApply, changes: RadioLibrary.favorites),
    SyncSource(kind: 'radio_custom', snapshot: RadioLibrary.syncCustomSnapshot, apply: RadioLibrary.syncCustomApply, changes: RadioLibrary.custom),
    SyncSource(kind: 'radio_recents', snapshot: RadioLibrary.syncRecentsSnapshot, apply: RadioLibrary.syncRecentsApply, changes: RadioLibrary.recents),
    SyncSource(
      kind: 'novel_merged',
      snapshot: MergedNovelLinks.syncSnapshot,
      apply: MergedNovelLinks.syncApply,
      changes: MergedNovelLinks.revision,
      isReady: () => MergedNovelLinks.isReady,
    ),
    SyncSource(
      kind: 'manga_merged',
      snapshot: MergedMangaLinks.syncSnapshot,
      apply: MergedMangaLinks.syncApply,
      changes: MergedMangaLinks.revision,
      isReady: () => MergedMangaLinks.isReady,
    ),
    SyncSource(
      kind: 'audiobooks',
      snapshot: AudiobookPlayer.syncSnapshot,
      apply: AudiobookPlayer.syncApply,
      changes: AudiobookPlayer.syncRevision,
    ),
    SyncSource(
      kind: 'debrid_keys',
      snapshot: Debrid.syncSnapshot,
      apply: Debrid.syncApply,
      changes: Debrid.syncRevision,
      timeOf: (d) => (d['u'] as num?)?.toInt(),
      isReady: () => Debrid.isReady,
    ),
    ...MusicLibrary.syncSources,
  ];
  await AccountSync.initialize(syncSources)
      .timeout(const Duration(seconds: 4), onTimeout: () {})
      .then<void>((_) {}, onError: _startFailed);
  // Local household accounts replicate strictly inside the HMAC-authenticated LAN bubble.
  unawaited(LanBubbleSync.initialize([...syncSources, LocalAccounts.syncSource]).then((_) {
    LanHandoffRouter.start();
    LanWatchParty.instance.start();
    LanBackground.attachLifecycleObserver();
  }));
  // Trakt, Simkl, AniList: sign-ins on this device, and updates still waiting to go out
  unawaited(TrackerHub.initialize());

  // Full-screen backdrops are ~15 MB each at 1440p. With Flutter's default 100 MB cache, flipping
  // in and out of the spotlight evicted and re-decoded them (and the posters) mid-animation,
  // which measured as 200-800 ms stalls. Desktops have the memory to keep them.
  final cache = PaintingBinding.instance.imageCache;
  if (isDesktopNative || kIsWeb) {
    cache.maximumSizeBytes = 768 << 20;
    cache.maximumSize = 3000;
    // The GPU-side texture cache is sized from the screen (~175 MB at 1440p), so the same
    // images were being evicted from VRAM and re-uploaded on every spotlight transition.
    if (isDesktopNative) {
      SystemChannels.skia.invokeMethod<void>('Skia.setResourceCacheMaxBytes', 1024 << 20);
    }
  } else if (DevicePerformance.isReduced) {
    // a weak box (see above): upstream's figure for them
    cache.maximumSize = 400;
    cache.maximumSizeBytes = 64 << 20;
  } else if (PlatformDetector.isTV()) {
    // TV boxes share little memory with the video decoder's 4K buffers. Upstream, which runs on
    // them, keeps 64 to 128 MB; half of a phone's here.
    cache.maximumSize = 500;
    cache.maximumSizeBytes = 128 << 20;
  } else {
    cache.maximumSizeBytes = 256 << 20;
  }

  if (isDesktopNative) {
    await DesktopWindowLayout.initialize(backgroundColor: VyseColors.bg, title: tr('VyseTV'));
    if (isMacNative) {
      windowManager.waitUntilReadyToShow().then((_) async {
        macFullScreen.value = await windowManager.isFullScreen();
      });
    }
    if (isMacNative) windowManager.addListener(_MacFullScreenWatch());
    // (Windows and Linux: the window bar of pages without their own steps aside in full screen)
    windowManager.addListener(_FullScreenWatch());
  }
}

/// A computer whose settings file didn't read at this start: says so once the app is up, since
/// what could not be brought back (a sign-in, some settings) would otherwise just be gone.
void _tellOfRepair() {
  final repair = ComputerPrefs.repair;
  if (repair == null) return;
  final what = switch (repair.kind) {
    PrefsRepairKind.salvaged => tr("VyseTV's settings file was damaged. What could be read from it was kept."),
    PrefsRepairKind.fromCopy => tr("VyseTV's settings file was damaged. An earlier copy of it was put back."),
    PrefsRepairKind.startedNew => tr("VyseTV's settings file was damaged and couldn't be read, so VyseTV started as new."),
  };
  var tries = 0;
  Timer.periodic(const Duration(seconds: 3), (t) {
    // (once the intro has given way to the app's pages)
    final context = rootNavigatorKey.currentContext;
    if (++tries < 3 || context == null) {
      if (tries > 20) t.cancel();
      return;
    }
    t.cancel();
    try {
      showToast(context, Text(what), icon: Icons.build_circle_outlined, stay: const Duration(seconds: 10));
    } catch (_) {}
  });
}

/// Whether the interface's language changed since the app was last built (Settings > Appearance >
/// Language): its words are read as the pages build, so they are all drawn again.
bool _languageChanged() {
  final was = _language;
  _language = Lang.code.value;
  return was != _language;
}

String _language = Lang.code.value;

/// Whether Liquid Glass went on or off since the app was last built: like a change of colours,
/// it has every page drawn again.
bool _glassChanged() {
  final was = _glass;
  _glass = Liquid.on;
  return was != _glass;
}

bool _glass = Liquid.on;

class VyseApp extends StatelessWidget {
  const VyseApp({super.key, this.home = const IntroScreen()});

  /// The first page: the intro, which leads to the shell. Tests start further in.
  final Widget home;

  // InputModeTracker knows whether a remote (or the keyboard's arrows) or a pointer is in
  // charge. Focus is only ever drawn for the first; a mouse or a finger sees no change.
  //
  // The theme: Material 3 from the theme picked in Settings > Appearance, or, for the default
  // one, Material You's colours (Android 12+) or Windows' accent (DynamicColorBuilder), light or
  // dark as set there. A TV is always dark, in TV Material 3.
  @override
  Widget build(BuildContext context) => InputModeTracker(
        child: SystemColors(
          builder: (light, dark) => ListenableBuilder(
            listenable: Listenable.merge([AppSettings.themeId, AppSettings.themeMode, AppSettings.themeStyle, AppSettings.pageBack, Liquid.choice, Lang.code]),
            builder: (context, _) => MaterialApp(
              title: tr('VyseTV'),
              navigatorKey: rootNavigatorKey,
              // (which page is on top: the window bar for pages without their own, WindowBarLayer)
              navigatorObservers: [WindowBarLayer.pages],
              debugShowCheckedModeBanner: false,
              locale: Lang.locale,
              supportedLocales: [Lang.locale],
              localizationsDelegates: Lang.delegates,
              theme: buildVyseTheme(brightness: Brightness.light, system: light),
              darkTheme: buildVyseTheme(brightness: Brightness.dark, system: dark),
              // (a background of your own says it: dark words on a light one, light on a dark)
              themeMode: switch (tvLook ? 'dark' : pageBrightness?.name ?? AppSettings.themeMode.value) {
                'light' => ThemeMode.light,
                'system' => ThemeMode.system,
                _ => ThemeMode.dark,
              },
              scrollBehavior: const VyseScrollBehavior(),
              home: home,
              builder: (context, child) {
                // the app's own colours follow the scheme in use: when it changes (a theme picked,
                // light or dark, the system's colours), every page is drawn again once
                if (VyseColors.use(Theme.of(context).colorScheme) | _glassChanged() | _languageChanged()) {
                  WidgetsBinding.instance.addPostFrameCallback((_) => rebuildForTheme());
                }
                // (Windows: what the window shows while it's resized, before the picture catches up)
                WindowBackground.follow(VyseColors.bg);
                // (a TV: Settings > Appearance > Interface > Show frame timing, over everything;
                // Settings > Appearance > Interface size: everything, menus and sheets too)
                return FrameTimingReadout(
                  child: InterfaceScale(
                    child: _TvTextSize(
                      child: MacFullScreenScope(child: withThemeAccent(DpadRoot(onBack: () => rootNavigatorKey.currentState?.maybePop(), child: WindowBarLayer(child: child ?? const SizedBox.shrink())))),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
}

/// On an LG or a Samsung TV, text at the app's own size. Samsung's engine passes the TV's font
/// size setting in as a text scale of up to 2.5, and the TV's interface, made for its own menus,
/// grew past the boxes it sits in (a tester's Tizen 8 set: "History" cut to "Historv", season
/// numbers over the Play and Save buttons). An Android TV keeps its own scale, as before.
class _TvTextSize extends StatelessWidget {
  const _TvTextSize({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!LinuxTv.isTv) return child;
    return MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling), child: child);
  }
}

/// Keeps [macFullScreen] in step with the Mac window.
class _MacFullScreenWatch with WindowListener {
  @override
  void onWindowEnterFullScreen() => macFullScreen.value = true;

  @override
  void onWindowLeaveFullScreen() => macFullScreen.value = false;
}

/// Keeps [windowFullScreen] and persisted multi-monitor bounds in sync on desktop.
class _FullScreenWatch with WindowListener {
  @override
  void onWindowEnterFullScreen() => windowFullScreen.value = true;

  @override
  void onWindowLeaveFullScreen() => windowFullScreen.value = false;

  @override
  void onWindowMove() => DesktopWindowLayout.scheduleSaveBounds();

  @override
  void onWindowResize() => DesktopWindowLayout.scheduleSaveBounds();

  @override
  void onWindowMaximize() => DesktopWindowLayout.scheduleSaveBounds();

  @override
  void onWindowUnmaximize() => DesktopWindowLayout.scheduleSaveBounds();
}
