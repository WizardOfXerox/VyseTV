import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/lang.dart';
import '../core/platform/platform_detector.dart' show PlatformDetector;

/// One accent for the app: progress, the visor and a remote's ring. (These were whole looks, each
/// with its own coloured background. The ids are the same, so a saved choice keeps its colour;
/// the background is black, or the artwork's light: widgets/ambient.dart.)
class AppTheme {
  const AppTheme(this.id, this._name, this._blurb, this.color, {this.solidColor, String? solidBlurb}) : _solidBlurb = solidBlurb;
  final String id;
  final String _name;
  String get name => tr(_name);
  final String _blurb;
  String get blurb => tr(_blurb);
  final Color color;

  /// In the Solid style ([AppSettings.themeStyle]): its own colour and words, where they differ.
  final Color? solidColor;
  final String? _solidBlurb;
  String? get solidBlurb => _solidBlurb == null ? null : tr(_solidBlurb);

  /// Its colour and words in the style picked.
  Color get swatch => AppSettings.solidStyle ? (solidColor ?? color) : color;
  String get about => AppSettings.solidStyle ? (solidBlurb ?? blurb) : blurb;
}

const appThemes = [
  // VyseTV's own: amber. In the Solid style: your system's colours
  // (Material You), or monochrome like the logo, and on a TV the logo's white on dark.
  AppTheme('vyse', 'Vyse', 'The amber of the visor', Color(0xFFFFA53A), solidColor: Color(0xFFF1F1F1), solidBlurb: 'Your system colours, or monochrome like the logo'),
  AppTheme('crimson', 'Crimson', 'Cinema red', Color(0xFFE5383B)),
  AppTheme('abyss', 'Abyss', 'Clear blue', Color(0xFF3B82F6)),
  AppTheme('amber', 'Amber', 'Warm gold', Color(0xFFF59E0B)),
  AppTheme('bloom', 'Bloom', 'Soft rose', Color(0xFFEC4899)),
  AppTheme('canopy', 'Canopy', 'Emerald', Color(0xFF10B981)),
  AppTheme('glacier', 'Glacier', 'Cyan frost', Color(0xFF06B6D4)),
  AppTheme('violet', 'Violet', 'Dusk purple', Color(0xFF8B5CF6)),
];

/// A saved preference you can listen to.
class Setting<T> extends ValueNotifier<T> {
  Setting(this.key, this.fallback) : super(fallback);
  final String key;
  final T fallback;

  void set(T v) {
    value = v;
    AppSettings._save(key, v);
  }

  void readFrom(SharedPreferences p) {
    final v = p.get(key);
    if (v != null) value = v is T ? v as T : fallback;
  }

  void reloadFrom(SharedPreferences p) {
    final v = p.get(key);
    value = v != null && v is T ? v as T : fallback;
  }
}

/// Everything on the Profile page, kept on this device until accounts land.
class AppSettings {
  static SharedPreferences? _prefs;

  // Profile
  static final displayName = Setting<String>('profile.name', 'Guest');
  static final avatarUrl = Setting<String?>('profile.avatar', null);
  static final avatarLabel = Setting<String?>('profile.avatarLabel', null);

  // Appearance
  /// The interface's language: '' (the device's, where there is a file for it) or a file's name
  /// in assets/lang ('en', 'ar'). Read through Lang (core/lang.dart).
  static final language = Setting<String>('look.language', '');
  static final themeId = Setting<String>('look.theme', 'vyse');
  static AppTheme get theme => appThemes.firstWhere((t) => t.id == themeId.value, orElse: () => appThemes.first);

  /// Dark (the default), light, or as the system is: 'dark', 'light' or 'system'. A TV is always
  /// dark.
  static final themeMode = Setting<String>('look.mode', 'dark');

  /// How a theme colours the app: 'glow' (VyseTV's own: deep navy, the theme's colour in the
  /// accents and as a light glowing behind the pages) or 'solid' (the whole app in the theme's
  /// colours, Material You's tones, no glow).
  static final themeStyle = Setting<String>('look.style', 'glow');
  static bool get solidStyle => themeStyle.value == 'solid';

  /// What is behind the pages: '' (the light of the artwork they are about, VyseTV's own),
  /// 'black', 'white', or a colour of your own in six hex digits. Read through pageColour
  /// (core/theme.dart).
  static final pageBack = Setting<String>('look.back', '');

  /// Settings > Appearance > Ambient light: the light behind the pages (widgets/ambient.dart), in
  /// percent of how VyseTV draws it (100: as it comes): how bright, how far down the page, how
  /// rich its colours, how soft; and how much it moves (0: still).
  static final ambientPower = Setting<int>('look.ambient.light', 100);
  static final ambientReach = Setting<int>('look.ambient.reach', 100);
  static final ambientRich = Setting<int>('look.ambient.rich', 100);
  static final ambientSoft = Setting<int>('look.ambient.soft', 100);
  static final ambientDrift = Setting<int>('look.ambient.drift', 0);

  /// Colours of your own in that light: '' (the artwork's), 'accent', or six hex digits; a second
  /// one for the far corner ('' the same); and how much of them there is over the artwork's (100:
  /// nothing else).
  static final ambientColour = Setting<String>('look.ambient.colour', '');
  static final ambientColour2 = Setting<String>('look.ambient.colour2', '');
  static final ambientColourAmount = Setting<int>('look.ambient.colourAmount', 60);

  static final List<Setting<Object?>> ambientLook = [ambientPower, ambientReach, ambientRich, ambientSoft, ambientDrift, ambientColour, ambientColour2, ambientColourAmount];

  /// The same for the glow in a video's black bars ([ambientLight], mpv/extras/picture_effects.dart),
  /// and how much it fades toward the edge of the screen (0: not at all).
  static final glowPower = Setting<int>('play.ambient.light', 100);
  static final glowRich = Setting<int>('play.ambient.rich', 100);
  static final glowSoft = Setting<int>('play.ambient.soft', 100);
  static final glowFade = Setting<int>('play.ambient.fade', 0);
  static final glowColour = Setting<String>('play.ambient.colour', '');
  static final glowColourAmount = Setting<int>('play.ambient.colourAmount', 60);

  static final List<Setting<Object?>> glowLook = [glowPower, glowRich, glowSoft, glowFade, glowColour, glowColourAmount];

  /// Live TV's times of day on the 12-hour clock ("5:05 PM"), read through guideTime.
  static final clock12 = Setting<bool>('live.clock12', false);

  /// Liquid Glass over whichever style is picked (core/liquid.dart).
  static final liquidGlass = Setting<bool>('look.liquid', false);

  /// The same for this TV, off until it is turned on there: [liquidGlass] follows the account,
  /// and turning it on on a phone does not turn it on in the living room. And how finely it is
  /// drawn there: as well as the TV can.
  static final glassTv = Setting<bool>('device.glass.tv', false);
  static final glassTvQuality = Setting<String>('device.glass.tvQuality', 'auto');

  /// Settings > Appearance > Liquid Glass, in percent of how VyseTV draws it (100: as it comes),
  /// but for the light's angle: degrees, clockwise from the top.
  static final glassBlur = Setting<int>('look.glass.blur', 100);
  static final glassPanelBlur = Setting<int>('look.glass.panelBlur', 100);
  static final glassBend = Setting<int>('look.glass.bend', 100);
  static final glassEdge = Setting<int>('look.glass.edge', 100);
  static final glassSplit = Setting<int>('look.glass.split', 100);
  static final glassZoom = Setting<int>('look.glass.zoom', 100);
  static final glassLight = Setting<int>('look.glass.light', 100);
  static final glassRound = Setting<int>('look.glass.round', 100);
  static final glassAngle = Setting<int>('look.glass.angle', 330);
  static final glassSecond = Setting<int>('look.glass.second', 100);
  static final glassBleed = Setting<int>('look.glass.bleed', 100);
  static final glassReact = Setting<int>('look.glass.react', 100);

  /// The tab that is open in the glass navbar: how large, how round, how dark and how blurred.
  static final glassTabSize = Setting<int>('look.glass.tabSize', 100);
  static final glassTabRound = Setting<int>('look.glass.tabRound', 100);
  static final glassTabDark = Setting<int>('look.glass.tabDark', 100);
  static final glassTabBlur = Setting<int>('look.glass.tabBlur', 100);

  /// How much a page blurs as it goes under the status bar.
  static final glassTop = Setting<int>('look.glass.top', 100);
  static final glassTint = Setting<int>('look.glass.tint', 100);
  static final glassBright = Setting<int>('look.glass.bright', 100);
  static final glassRich = Setting<int>('look.glass.rich', 100);
  static final glassVideo = Setting<int>('look.glass.video', 100);
  static final glassSpeed = Setting<int>('look.glass.speed', 100);
  static final glassBounce = Setting<int>('look.glass.bounce', 100);

  /// A colour in the glass: '' none, 'accent', or six hex digits; and how much of it.
  static final glassColour = Setting<String>('look.glass.colour', '');
  static final glassColourAmount = Setting<int>('look.glass.colourAmount', 30);

  /// How finely this device draws it: 'auto', 'painted', 'standard', 'high' or 'ultra' (as it comes); and
  /// whether it goes on when frames are late. The device's own: a strong phone's choice is not a
  /// weak one's.
  static final glassQuality = Setting<String>('device.glass.quality', 'ultra');
  static final glassKeep = Setting<bool>('device.glass.keep', false);

  /// What the glass looks like and how it moves, wherever it is drawn.
  static final List<Setting<Object?>> glassLook = [
    glassBlur, glassPanelBlur, glassBend, glassEdge, glassSplit, glassZoom, glassLight, glassRound, glassAngle, glassSecond, glassBleed, glassReact, //
    glassTint, glassBright, glassRich, glassTabSize, glassTabRound, glassTabDark, glassTabBlur, glassTop, //
    glassVideo, glassSpeed, glassBounce, glassColour, glassColourAmount,
  ];

  /// A phone's navbar: 'slide' (every section in a bar that slides sideways) or 'more' (the
  /// first few, and the rest behind More).
  static final phoneNav = Setting<String>('look.phoneNav', 'slide');

  /// The size of the whole interface, in percent of its own (Settings > Appearance > Interface
  /// size): a zoom, for a screen where everything is too small or too big.
  static final uiScale = Setting<int>('device.scale', 100);

  /// The navbar: section ids in your order ('' = the default order) and the ones you hid, both
  /// comma-separated. Read and written through NavLayout (core/nav_sections.dart).
  static final navOrder = Setting<String>('look.navOrder', '');
  static final navOff = Setting<String>('look.navOff', '');

  /// Home (Settings > Appearance > Home). Read through HomeLook (screens/home/home_look.dart).
  /// The cards of its rows: 'classic', 'posters', 'backdrops' or 'mixed'; and their size:
  /// 'smaller', 'standard' or 'larger'.
  static final homeCards = Setting<String>('look.home.cards', 'classic');
  static final homeCardSize = Setting<String>('look.home.size', 'standard');
  // the slideshow at the top; the genre and collection cards
  static final homeHero = Setting<bool>('look.home.hero', true);
  static final homeCategories = Setting<bool>('look.home.categories', true);
  // backdrop cards show the title's logo art (true) or its name; posters their name below
  static final homeLogos = Setting<bool>('look.home.logos', true);
  // (on by default on a phone or tablet, which has no pointer to bring a poster's name up:
  // the user's ask, 2026-12-10, titles under posters everywhere)
  /// Settings > Appearance > Home: your Stremio addons' catalogs as rows on Home, and your
  /// plugin repositories' (the user's ask, 2026-12-11: Home with them "feels ugly"). Off: Home
  /// leaves them out; they're still in Discover.
  static final homeAddonRows = Setting<bool>('look.home.addonRows', true);
  static final homePluginRows = Setting<bool>('look.home.pluginRows', true);

  /// Settings > Appearance > Home: Continue watching as a row each for films, series and anime.
  static final homeContinueKinds = Setting<bool>('look.home.continueKinds', false);

  static final homeNames = Setting<bool>('look.home.names', defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  /// A film's page lists every film of its series in release order, in a Franchise tab of its
  /// own (Settings > Appearance). Off: no Franchise tab.
  static final franchise = Setting<bool>('look.franchise', true);

  /// A title's page (Settings > Appearance > Title pages): 'new' (its artwork in a frame beside the
  /// words) or 'old' (its artwork behind the whole page).
  static final detailsPage = Setting<String>('look.details', 'new');

  /// The new page, on a computer: its trailer plays in the frame by itself, with no sound.
  static final trailerAuto = Setting<bool>('look.details.trailer', true);

  /// Where titles not out yet show (Settings > Appearance > Unreleased titles): 'browse' (not on
  /// Home, Discover or catalog rows, but Search finds them), 'everywhere' (not in Search
  /// either) or 'show' (everything). Read through Unreleased (data/catalog/unreleased.dart).
  static final unreleased = Setting<String>('look.unreleased', 'browse');

  // My List page
  static final myListGrid = Setting<bool>('list.grid', true);
  static final myListSort = Setting<int>('list.sort', 0);

  // Party: the member list beside the page (wide screens)
  static final partyMembers = Setting<bool>('party.members', true);

  // Party: sounds for people coming and going and for messages
  static final partySounds = Setting<bool>('party.sounds', true);

  // Party: people whose messages make no sound or notification (user ids, comma-separated)
  static final partyMuted = Setting<String>('party.muted', '');

  // Anime: adult titles may show (turned on in the filters, after saying you're 18 or older)
  static final animeAdult = Setting<bool>('anime.adult', false);

  // Anime: the audio language to start on ('' = the original; 'English', 'Hindi': that dub,
  // when there is one), as last picked by hand
  static final animeAudio = Setting<String>('anime.audio', '');

  // Stremio addons you installed (JSON list; their links can hold your debrid keys, so they
  // travel only to your own account)
  static final addons = Setting<String>('addons.list', '[]');
  static final showAdultHomeCatalogs = Setting<bool>('addons.adultHome', false);

  /// User Sources Only (Issue #5): hides built-in film, anime, manga, and novel scrapers so only
  /// user-installed JS plugins, Stremio addons, media servers, IPTV, and local libraries run.
  static const bool defaultUserSourcesOnly = bool.fromEnvironment('USER_SOURCES_ONLY');
  static final userSourcesOnly = Setting<bool>('sources.userOnly', defaultUserSourcesOnly);

  // Playback
  static final streamingMode = Setting<bool>('play.streaming', true);
  /// 3-way playback source strategy: `'builtIn'`, `'hybrid'`, or `'picker'`. Empty inherits from
  /// legacy [streamingMode] (`true` -> `hybrid`, `false` -> `picker`).
  static final sourceMode = Setting<String>('play.sourceMode', '');
  static final hybridIncludeStremio = Setting<bool>('play.hybrid.stremio', true);
  static final hybridIncludePlugins = Setting<bool>('play.hybrid.plugins', true);
  static final hybridIncludeCloudStream = Setting<bool>('play.hybrid.cloudstream', true);
  static final hybridIncludeTorrents = Setting<bool>('play.hybrid.torrents', true);
  static final hybridIncludeUsenet = Setting<bool>('play.hybrid.usenet', true);
  static final durationGuard = Setting<bool>('play.durationGuard', true);
  static final autoNext = Setting<bool>('play.autoNext', true);
  static final autoplayBest = Setting<bool>('play.autoplayBest', false);
  // Your own order for it (AutoplayOrder): its steps as JSON, '' for the built-in order; and
  // whether something outside your steps may play when none of them has a source
  static final autoplayOrder = Setting<String>('play.autoplayOrder', '');
  static final autoplayRest = Setting<bool>('play.autoplayRest', true);
  static final hideCamStreams = Setting<bool>('play.hideCam', false);
  static final hideSuspiciousStreams = Setting<bool>('play.hideSuspicious', false);
  static final partyRelayUrl = Setting<String>('play.partyRelayUrl', '');
  static final autoSourceSwap = Setting<bool>('play.autoSourceSwap', true);
  static final reportedBadStreams = Setting<String>('play.badStreams', '[]');
  static final autoSubtitles = Setting<bool>('play.autoSubs', true);
  static final keepAwakeIdle = Setting<bool>('play.keepAwakeIdle', false);
  static final musicEqPreset = Setting<String>('music.eqPreset', 'off');
  /// Whether subtitles should start automatically (off when Auto-enable is off or Default language is Off/None).
  static bool get subtitlesEnabled {
    if (!autoSubtitles.value) return false;
    final lang = subtitleLanguage.value.trim().toLowerCase();
    return lang.isNotEmpty && lang != 'off' && lang != 'none';
  }
  static final avoidSoftwareAv1 = Setting<bool>('play.avoidSoftAv1', true);
  static final seekSeconds = Setting<int>('play.seek', 10);

  /// The quality a link starts on when it comes in several (Settings > Playback > Quality):
  /// 'auto' (as each source plays best: most start on 1080p, CNO on its 4K), 'best' (the
  /// highest there is), or a height: '2160', '1080', '720', '480' (that, or the nearest below).
  /// With every source asked at once it also picks the link: anything but 'auto' waits a few
  /// seconds for links and plays the best of them (FilmSession.bestHitAll), 'auto' the first
  /// that plays. 'best' unless chosen otherwise (the user, 2026-12-12: "default it to best
  /// there is"; it was 'auto').
  static final preferredQuality = Setting<String>('play.quality', 'best');

  /// Default player volume on platforms with a software volume slider (10..100).
  static final defaultVolume = Setting<int>('play.volume', 80);

  /// Seconds the Next episode countdown runs before it plays by itself (5 to 60).
  static final autoNextSeconds = Setting<int>('play.autoNextSeconds', 10);

  /// The sound a video starts in when it has several, by language name ('English', 'Japanese'),
  /// or '' for the video's own default.
  static final audioLanguage = Setting<String>('play.audioLang', '');

  /// With an [audioLanguage] picked and a title that isn't in it already: the servers that say
  /// they're in it (a dubbed server, a link in that language) are tried first.
  static final audioServers = Setting<bool>('play.audioServers', true);

  /// Settings > Playback > Downloads: the folder new downloads go in on this device ('' the
  /// usual one: Downloads/VyseTV on a computer, the app's own on a phone or TV). On Android a
  /// USB drive's or memory card's folder for VyseTV.
  static final downloadFolder = Setting<String>('device.downloadFolder', '');

  // Tadami-inspired download engine & automation settings.
  static final downloadOnlyWifi = Setting<bool>('device.dl.wifiOnly', false);
  static final downloadSpeedLimitKbps = Setting<int>('device.dl.speedLimitKbps', 0);
  static final downloadHeavySlots = Setting<int>('device.dl.heavySlots', 2);
  static final downloadLightSlots = Setting<int>('device.dl.lightSlots', 4);
  static final downloadPageConcurrency = Setting<int>('device.dl.pageConcurrency', 4);
  static final downloadHlsConcurrency = Setting<int>('device.dl.hlsConcurrency', 4);
  static final downloadVideoConnections = Setting<int>('device.dl.videoConnections', 4);
  static final downloadResumableVideo = Setting<bool>('device.dl.resumableVideo', true);
  static final novelDownloadDelayMs = Setting<int>('device.dl.novelDelayMs', 1200);
  static final novelDownloadJitterMs = Setting<int>('device.dl.novelJitterMs', 400);
  static final novelDownloadTimeoutMs = Setting<int>('device.dl.novelTimeoutMs', 30000);
  static final novelDownloadCooldownMs = Setting<int>('device.dl.novelCooldownMs', 60000);
  static final novelDownloadFormat = Setting<String>('device.dl.novelFormat', 'html');
  static final novelDownloadTranslated = Setting<bool>('device.dl.novelTranslated', false);
  static final saveMangaAsCbz = Setting<bool>('device.dl.saveCbz', false);
  static final splitTallMangaImages = Setting<bool>('device.dl.splitTall', false);
  static final autoDeleteAfterRead = Setting<bool>('device.dl.autoDeleteRead', false);
  static final autoDeleteKeepSlots = Setting<int>('device.dl.autoDeleteKeep', 0);
  static final autoDownloadWhileReading = Setting<int>('device.dl.autoNextChapters', 0);
  static final downloadNotifications = Setting<bool>('device.dl.notifications', true);
  static final externalDownloaderUrl = Setting<String>('device.dl.externalUrl', '');

  /// Where the popped-out player was left on this device's screens (Pip).
  static final popoutPlace = Setting<String>('device.popout.place', '');

  /// Settings > Appearance > Smooth motion (an Android phone or tablet): the screen's fastest
  /// refresh rate, 90 or 120 Hz, while VyseTV is in front (core/platform/smooth_motion.dart).
  static final smoothMotion = Setting<bool>('device.smoothMotion', true);

  /// The picture's brightness in the player, in percent (50 to 200; 100 is as it comes).
  static final videoBrightness = Setting<int>('device.brightness', 100);

  /// The content warning (rating and what's in it) the player shows for a few seconds when a
  /// film or an episode starts (Settings > Appearance > Player).
  static final contentWarning = Setting<bool>('look.contentWarning', true);

  /// The player's layout on phones and computers: 'stage' (VyseTV's: what is playing along the
  /// top, tools in words) or 'classic' (all of it along the bottom, tools as icons). Both do the
  /// same things. A TV has a layout of its own for its remote.
  static final playerLook = Setting<String>('look.player', 'stage');
  static bool get playerStage => playerLook.value != 'classic';

  /// Streaming mode off: the source each title was last played from (data/sources/last_source.dart),
  /// on this device only.
  static final lastSources = Setting<String>('device.lastSources', '{}');
  // Skip buttons the player doesn't offer (SegmentKind names, comma-separated: intro, recap,
  // preview, credits); that part then just plays
  static final skipButtonsOff = Setting<String>('play.skipOff', '');
  // P2P (torrent) sources: off until you allow them, since peers can see your IP address
  static final p2pStreaming = Setting<bool>('play.p2p', false);

  // Film and TV sources (Settings > Sources): the order they're asked in (source ids,
  // comma-separated; '' = the default, Movy first) and the ones turned off
  static final sourceOrder = Setting<String>('sources.order', '');
  static final sourcesOff = Setting<String>('sources.off', '');
  // Ask every source at once (Settings > Sources > Built-in sources, TVs too): a play asks
  // bounded waves of sources together, the best link of the first seconds plays (or the first,
  // with the quality on Automatic), and the rest keep looking. This device's own, never synced.
  // Off by default so playback starts cleanly from the ordered sources first (v1.0.9 behavior)
  // without flooding connections.
  static final sourcesAllAtOnce = Setting<bool>('device.sourcesAllAtOnce', false);

  // Anime lists: episodes you finish here update AniList (once connected)
  static final trackAniList = Setting<bool>('trackers.anilist', true);
  // Manga too: a chapter read to its last page counts on your AniList manga list
  static final trackAniListManga = Setting<bool>('trackers.anilistManga', true);
  // finishing episode 1 of something already Completed starts a rewatch there
  static final trackRewatches = Setting<bool>('trackers.rewatches', false);
  // Simkl: what you watch (start / pause / stop), My List as "plan to watch", and, only if
  // turned on, History removals (which clear that title's watch history on Simkl)
  static final simklScrobble = Setting<bool>('trackers.simkl', true);
  static final simklList = Setting<bool>('trackers.simkl.list', true);
  static final simklHistory = Setting<bool>('trackers.simkl.history', false);
  // Trakt: the same three (History removals only take off plays VyseTV itself sent)
  static final traktScrobble = Setting<bool>('trackers.trakt', true);
  static final traktList = Setting<bool>('trackers.trakt.list', true);
  static final traktHistory = Setting<bool>('trackers.trakt.history', false);
  // WeTrakr: the same three (My List as its planning list; History removals clear that title's
  // watch history there)
  static final wetrakrScrobble = Setting<bool>('trackers.wetrakr', true);
  static final wetrakrList = Setting<bool>('trackers.wetrakr.list', true);
  static final wetrakrHistory = Setting<bool>('trackers.wetrakr.history', false);

  // Subtitles
  static final subtitleLanguage = Setting<String>('subs.lang', 'English');

  /// The languages you understand, by name with commas between ('English,Arabic'), read through
  /// Understood (data/playback/understood.dart). With any picked, subtitles start by themselves
  /// only when what is heard is in none of them; '' (none picked): whatever is heard.
  static final understood = Setting<String>('subs.understood', '');

  /// And when you do understand it: the video's own subtitles for the parts spoken in another
  /// language, or for its signs.
  static final foreignParts = Setting<bool>('subs.foreignParts', true);
  // A downloaded subtitle lined up with the video's own subtitles, when it has some
  static final autoSyncSubtitles = Setting<bool>('subs.autoSync', true);
  // ...and also by the words spoken in the film (Whisper, on this device, after its model is
  // downloaded): Settings > Subtitles > Timing. This device only, as the model is.
  static final subtitleSyncAi = Setting<bool>('device.subs.syncAi', false);
  /// On-demand subtitle translation engine: `'google'` (default) or `'ai'` (uses AiTranslationService).
  static final subtitleTranslateEngine = Setting<String>('subs.translateEngine', 'google');
  /// Persisted JSON array of Seanime-style anime auto-download rules.
  static final autoDownloadRulesJson = Setting<String>('device.dl.autoRules', '[]');
  // Timings the automatic sync found by listening, per video and subtitle file (sync_memory.dart)
  static final subtitleSyncMemory = Setting<String>('device.subs.syncMemory', '{}');
  // Optional API keys for extra subtitle sources (Settings > Subtitles > Sources & API keys); synced across devices.
  static final wyzieApiKey = Setting<String>('subs.key.wyzie', '');
  static final jimakuApiKey = Setting<String>('subs.key.jimaku', '');
  static final openSubtitlesApiKey = Setting<String>('subs.key.opensubtitles', '');
  static final subdlApiKey = Setting<String>('subs.key.subdl', '');
  // (on a TV, read from across the room, they start larger; a size the user chose is kept)
  static final subtitleSize = Setting<int>('subs.size', PlatformDetector.isTV() ? 44 : 28);
  static final subtitleColor = Setting<int>('subs.color', 0xFFFFFFFF);
  // How bright subtitles are over an HDR video, in nits (mpv's sub-hdr-peak); 0: SDR white
  // (203 nits, mpv's own). Every colour is about as bright there, so this is what dims them.
  static final subtitleHdrPeak = Setting<int>('subs.hdrPeak', 100);
  static final subtitleBackground = Setting<int>('subs.bg', 75);
  // How mpv/libass draws them (Settings > Subtitles). Tenths are stored as ints (25 = 2.5).
  static final subtitleFont = Setting<String>('subs.font', ''); // '' = Go Noto, bundled
  static final subtitleBold = Setting<bool>('subs.bold', true);
  static final subtitleItalic = Setting<bool>('subs.italic', false);
  static final subtitleBackColor = Setting<int>('subs.bgColor', 0xFF000000); // the box, its opacity is subs.bg
  static final subtitleOutline = Setting<int>('subs.outline', 25);
  static final subtitleOutlineColor = Setting<int>('subs.outlineColor', 0xFF000000);
  static final subtitleShadow = Setting<int>('subs.shadow', 10);
  static final subtitleShadowColor = Setting<int>('subs.shadowColor', 0xA0000000);
  static final subtitleBlur = Setting<int>('subs.blur', 0);
  static final subtitleSpacing = Setting<int>('subs.spacing', 0);
  static final subtitleTop = Setting<bool>('subs.top', false);
  static final subtitleLift = Setting<int>('subs.lift', 0); // % of the height from its edge
  static final subtitleOnPicture = Setting<bool>('subs.onPicture', false); // never in the black bars
  static final subtitleAss = Setting<String>('subs.ass', 'scale'); // styled subs: scale, force, strip

  // Player (mpv). `device.` keys describe this device's screen and speakers, so they stay
  // here and never sync to the account (see [synced]).
  static final audioDelayMs = Setting<int>('device.audioDelay', 0); // lip-sync, + = audio later
  // Dolby and DTS go to the TV or receiver as they are, not decoded here. Atmos only gets there
  // that way, so on an Android TV it starts on (as upstream has it): both engines send only what
  // the TV's sound output says it takes and decode the rest. Off until 2026-11-25, when testers
  // with Atmos systems never got Atmos. A choice made by hand is kept.
  static bool get passthroughStartsOn => defaultTargetPlatform == TargetPlatform.android && PlatformDetector.isTV();
  static final audioPassthrough = Setting<bool>('device.passthrough', passthroughStartsOn);
  static final audioChannels = Setting<String>('device.channels', 'original'); // original, surround51, stereo
  static final hdrOutput = Setting<bool>('device.hdr', true);
  static final matchRefreshRate = Setting<bool>('device.matchRefresh', false);
  // The video engine on an Android TV: '' (not chosen: Media3), 'media3' or 'mpv'. Read through
  // PlayerEngine (data/playback/player_engine.dart).
  static final playerEngine = Setting<String>('device.engine', '');
  // Media3 hands a video it can't play to mpv, which carries on from the same spot (on unless
  // turned off). Read through PlayerEngine.handOver.
  static final mpvHandOver = Setting<bool>('device.handOver', true);
  // A Samsung TV: film files (a torrent's, a link's) play through the TV converter
  // (core/platform/tv_converter.dart), which hands the TV's player what it plays best. Off: the
  // file goes to the TV's player as it is. Read by PlayerTizen.
  static final tvConverter = Setting<bool>('device.tvConverter', true);
  // How Media3 decodes video on an Android TV: 'auto' (the TV's own decoders, and FFmpeg in the
  // app for what they can't decode, up to 1080p), 'hardware' or 'software'. Read through
  // PlayerEngine.videoDecoding.
  static final videoDecoding = Setting<String>('device.videoDecoding', 'auto');
  // Fewer animations and less paint, for a TV's chip: '' (not chosen: on for an Android TV),
  // 'on' or 'off'. Read through Lean (core/lean.dart).
  static final leanMotion = Setting<String>('device.lean', '');
  // A TV: Flutter's frame graphs and a line of what the app runs with, over every page, for
  // testers (core/frame_timing.dart)
  static final frameTiming = Setting<bool>('device.frameTiming', false);
  // An Android TV: what draws the app, '' (the automatic choice), 'skia' or 'impeller'. Read by
  // the activity before the engine starts (RendererChoice in FlutterRendererPolicy.kt), so it
  // applies at the next start.
  static final renderer = Setting<String>('device.renderer', '');
  // The picture's shape on this screen: 'fit', 'fill' or 'stretch' (screens/player/picture_shape.dart).
  static final pictureShape = Setting<String>('device.shape', 'fit');
  // A phone or tablet: the player turns the screen sideways as it opens (off: it goes the way
  // the device is held)
  static final playSideways = Setting<bool>('device.playSideways', true);
  // A phone, tablet or Mac: a playing video goes on in a small window when you leave it (a
  // phone's home screen; a Mac's window covered, minimised or hidden). Off: it stays in the
  // app. Read by Pip (mpv/extras/pip.dart).
  static final autoPip = Setting<bool>('device.autoPip', true);
  // How much of a video loads ahead, and how much there has to be before it goes on after a stop
  // to load (0: automatic). See playback/player_buffer.dart.
  static final bufferSize = Setting<String>('device.buffer', 'auto');
  static final bufferWait = Setting<int>('device.bufferWait', 0);
  static final preferExternalPlayer = Setting<bool>('device.externalPlayer', false);
  static final externalPlayerName = Setting<String>('device.externalPlayerName', '');
  static final volumeLevelling = Setting<bool>('play.levelling', false);
  static final upscaler = Setting<String>('play.upscaler', 'auto');
  static final ambientLight = Setting<bool>('play.ambient', false);

  /// Your Party profile shows your library (My List, liked songs, public playlists, artists).
  static final partyLibrary = Setting<bool>('party.library', true);

  /// When the queue runs out, keep going with songs like the last one.
  static final musicAutoplay = Setting<bool>('music.autoplay', true);

  /// Debrid (Settings → Debrid): which service, and whether torrents go through it. On this
  /// device only, like the key itself (in the keychain).
  static final debridProvider = Setting<String>('device.debrid.provider', '');
  static final debridOn = Setting<bool>('device.debrid.on', true);

  // Updates: whether VyseTV looks for a newer version by itself, and a version you said no to.
  static final updateAuto = Setting<bool>('device.update.auto', true);
  static final updateSkipped = Setting<String>('device.update.skipped', '');

  // Addons: when their manifests were last read again (ms since 1970), to keep them current.
  static final addonsRefreshed = Setting<int>('device.addons.refreshed', 0);
  static final addonsAutoUpdate = Setting<bool>('addons.autoUpdate', true);
  static final syncDebridKeys = Setting<bool>('sync.debridKeys', false);
  static final hideSpoilers = Setting<bool>('look.hideSpoilers', false);
  static final hideCopyAndDownload = Setting<bool>('play.hideCopyDownload', false);
  static final disableTorrentDebrid = Setting<bool>('play.disableTorrents', false);
  static final disableLiveTvSources = Setting<bool>('live.disabled', false);

  // Torrents (Settings > Playback > Torrents). Memory (MB), what loads before playing (MB) and
  // connections describe this device, 0 being its default (Torrents has them); your trackers,
  // one per line, travel with your account.
  static final torrentMemory = Setting<int>('device.torrent.memory', 0);
  static final torrentPreload = Setting<int>('device.torrent.preload', 0);
  static final torrentConnections = Setting<int>('device.torrent.connections', 0);
  static final torrentUpload = Setting<bool>('device.torrent.upload', true);
  static final torrentTrackers = Setting<String>('play.trackers', '');
  static final publicTrackers = Setting<bool>('play.publicTrackers', true);

  // Usenet (Settings > Usenet > Playback and engine): this device's engine, never synced. Your
  // providers, indexers and search filters are in the keychain (lib/data/usenet/usenet_sources.dart).
  static final usenetAllowPrivate = Setting<bool>('device.usenet.allowPrivateNetwork', false);
  static final usenetSearchUserAgent = Setting<String>('device.usenet.searchUserAgent', '');
  static final usenetDownloadUserAgent = Setting<String>('device.usenet.downloadUserAgent', '');
  static final usenetFallback = Setting<bool>('device.usenet.fallback', false);
  static final usenetFallbackMax = Setting<int>('device.usenet.fallbackMax', 5);
  static final usenetHoleFilling = Setting<bool>('device.usenet.holeFilling', false);
  static final usenetMaxMissing = Setting<int>('device.usenet.maxMissing', 5);
  static final usenetMaxConsecutiveMissing = Setting<int>('device.usenet.maxConsecutiveMissing', 2);
  static final usenetPrefetch = Setting<bool>('device.usenet.prefetch', false);
  static final usenetCacheNzb = Setting<bool>('device.usenet.cacheNzb', true);
  static final usenetFastMkv = Setting<bool>('device.usenet.fastMkv', true);
  static final usenetFastNzb = Setting<bool>('device.usenet.fastNzb', true);
  static final usenetPrewarm = Setting<bool>('device.usenet.prewarm', false);
  static final usenetProfile = Setting<String>('device.usenet.profile', 'balanced');
  static final usenetReadAhead = Setting<int>('device.usenet.readAhead', 0);
  static final usenetMaxConnections = Setting<int>('device.usenet.maxConnections', 0);

  // Encrypted DNS (Settings > Playback > Network): the DNS-over-HTTPS server names are looked
  // up with, '' (off: the network's own DNS), 'cloudflare', 'google', 'quad9' or 'custom', and
  // the custom server's address. The network belongs to the device, so neither syncs. Read
  // through EncryptedDns (data/net.dart).
  static final dns = Setting<String>('device.dns', '');
  static final dnsUrl = Setting<String>('device.dns.url', '');

  // Discord (Settings > Account > Discord, on a computer): your Discord status says what you watch,
  // listen to and read here; Show titles off says only what kind of thing (no names, no
  // pictures). Read by DiscordPresence (data/discord). This computer's own, never synced.
  static final discord = Setting<bool>('device.discord', true);
  static final discordTitles = Setting<bool>('device.discord.titles', true);

  // Game controllers: an Xbox, PlayStation, Switch Pro or other controller moves the focus,
  // presses, goes back, and plays, pauses, seeks and skips in the player (dpad/gamepad.dart).
  // Off: the app leaves controllers alone (an Android device's own handling of one stays). This
  // device's own, never synced.
  static final gamepad = Setting<bool>('device.gamepad', true);

  // Whether this device is in VyseTV's count of devices in use (data/usage/usage_count.dart: a
  // random number, the kind of device and the app's version, once a day and while open; no
  // account and nothing you watch). This device's own, never synced.
  static final usageCount = Setting<bool>('device.usageCount', true);

  // Android TV and Google TV: publish in-progress titles and next episodes to the TV launcher's
  // Watch Next (Continue Watching) row (data/playback/watch_next.dart). This device's own,
  // never synced.
  static final androidTvWatchNext = Setting<bool>('device.androidTvWatchNext', true);

  /// Playing a movie or episode that's downloaded on this device asks whether to use the local
  /// file or find a stream again. Off plays the downloaded file straight away.
  static final askWhenDownloaded = Setting<bool>('play.askWhenDownloaded', true);

  /// Non-TV devices (phones, tablets, computers): open movies and episodes directly in a
  /// separate VyseTV Player window / Android task so you can browse freely.
  /// Always ignored on TVs.
  static final openInPopup = Setting<bool>('play.openInPopup', false);

  /// Late-night dialogue boost + dynamic range compression (mpv audio filter).
  static final nightModeAudio = Setting<bool>('play.nightModeAudio', false);

  /// Show Netflix/Prime-style title & overview overlay after pausing for 4 seconds.
  static final pauseOverlay = Setting<bool>('play.pauseOverlay', true);

  /// Mask ultra-wide letterbox edges with pure black for OLED displays.
  static final letterboxMask = Setting<bool>('play.letterboxMask', false);

  /// Device-local selective sync: keep UI theme/tabs/layout independent across devices when off.
  static final syncUiLayout = Setting<bool>('device.syncUiLayout', true);

  /// Device-local selective sync: keep subtitle font/size/colors independent across devices when off.
  static final syncSubtitleLook = Setting<bool>('device.syncSubtitleLook', true);

  static const Set<String> _subtitleLookKeys = {
    'subs.size', 'subs.color', 'subs.hdrPeak', 'subs.bg', 'subs.font',
    'subs.bold', 'subs.italic', 'subs.bgColor', 'subs.outline', 'subs.outlineColor',
    'subs.shadow', 'subs.shadowColor', 'subs.blur', 'subs.spacing', 'subs.top',
    'subs.lift', 'subs.onPicture', 'subs.ass',
  };

  static bool shouldSyncKey(String key) {
    if (key.startsWith('profile.') || key.startsWith('device.')) return false;
    if (!syncUiLayout.value && key.startsWith('look.')) return false;
    if (!syncSubtitleLook.value && _subtitleLookKeys.contains(key)) return false;
    return true;
  }

  static List<Setting<Object?>> get _all => [
        displayName, avatarUrl, avatarLabel, language, themeId, themeMode, themeStyle, pageBack, ...ambientLook, liquidGlass, ...glassLook, glassQuality, glassKeep, glassTv, glassTvQuality, phoneNav, uiScale, navOrder, navOff,
        homeCards, homeCardSize, homeHero, homeCategories, homeLogos, homeNames, homeAddonRows, homePluginRows, homeContinueKinds, franchise, detailsPage, trailerAuto, unreleased, playerLook,
        addons, userSourcesOnly, showAdultHomeCatalogs, streamingMode, sourceMode, hybridIncludeStremio, hybridIncludePlugins, hybridIncludeCloudStream, hybridIncludeTorrents, hybridIncludeUsenet, durationGuard, autoNext, autoplayBest, autoplayOrder, autoplayRest, hideCamStreams, hideSuspiciousStreams, partyRelayUrl, autoSourceSwap, reportedBadStreams, autoSubtitles, keepAwakeIdle, avoidSoftwareAv1, seekSeconds, skipButtonsOff, p2pStreaming, sourceOrder, sourcesOff, sourcesAllAtOnce, trackAniList, trackAniListManga, trackRewatches, simklScrobble, simklList, simklHistory,
        traktScrobble, traktList, traktHistory, wetrakrScrobble, wetrakrList, wetrakrHistory,
        subtitleLanguage, autoSyncSubtitles, subtitleSyncAi, subtitleSyncMemory, subtitleTranslateEngine, autoDownloadRulesJson,
        wyzieApiKey, jimakuApiKey, openSubtitlesApiKey, subdlApiKey,
        subtitleSize, subtitleColor, subtitleHdrPeak,
        subtitleBackground, subtitleFont, subtitleBold, subtitleItalic, subtitleBackColor, subtitleOutline, subtitleOutlineColor,
        subtitleShadow, subtitleShadowColor, subtitleBlur, subtitleSpacing, subtitleTop, subtitleLift, subtitleOnPicture, subtitleAss,
        audioDelayMs, audioPassthrough, audioChannels, hdrOutput, matchRefreshRate, playerEngine, mpvHandOver, bufferSize, bufferWait, tvConverter, videoDecoding, leanMotion, frameTiming, renderer, pictureShape, playSideways, autoPip, preferExternalPlayer, externalPlayerName, volumeLevelling,
        upscaler, ambientLight, ...glowLook, clock12, understood, foreignParts, partyLibrary, musicAutoplay, musicEqPreset, debridProvider, debridOn, syncDebridKeys, addonsAutoUpdate, updateAuto, updateSkipped, addonsRefreshed,
        hideSpoilers, hideCopyAndDownload, disableTorrentDebrid, disableLiveTvSources,
        torrentMemory, torrentPreload, torrentConnections, torrentUpload, torrentTrackers, publicTrackers, myListGrid, myListSort, partyMembers, partySounds, partyMuted, animeAdult, animeAudio,
        usenetAllowPrivate, usenetSearchUserAgent, usenetDownloadUserAgent, usenetFallback, usenetFallbackMax, usenetHoleFilling, usenetMaxMissing,
        usenetMaxConsecutiveMissing, usenetPrefetch, usenetCacheNzb, usenetFastMkv, usenetFastNzb, usenetPrewarm, usenetProfile, usenetReadAhead, usenetMaxConnections,
        dns, dnsUrl, discord, discordTitles, gamepad, usageCount, androidTvWatchNext,
        preferredQuality, defaultVolume, autoNextSeconds, audioLanguage, audioServers, askWhenDownloaded, openInPopup, nightModeAudio, pauseOverlay, letterboxMask, downloadFolder, popoutPlace,
        downloadOnlyWifi, downloadSpeedLimitKbps, downloadHeavySlots, downloadLightSlots,
        downloadPageConcurrency, downloadHlsConcurrency, downloadVideoConnections, downloadResumableVideo,
        novelDownloadDelayMs, novelDownloadJitterMs, novelDownloadTimeoutMs, novelDownloadCooldownMs,
        novelDownloadFormat, novelDownloadTranslated, saveMangaAsCbz, splitTallMangaImages,
        autoDeleteAfterRead, autoDeleteKeepSlots, autoDownloadWhileReading, downloadNotifications,
        externalDownloaderUrl, smoothMotion, videoBrightness, contentWarning, lastSources,
        syncUiLayout, syncSubtitleLook,
      ];

  static Future<void> initialize() async {
    final p = _prefs = await SharedPreferences.getInstance();
    for (final s in _all) {
      s.readFrom(p);
    }
  }

  /// Reads every setting again (another profile's are in place): one not saved goes back to its
  /// default.
  static void reload() {
    final p = _prefs;
    if (p == null) return;
    for (final s in _all) {
      s.reloadFrom(p);
    }
  }

  /// Every setting's saved name (a new profile can start with the settings of the one in use).
  static Set<String> get keys => {for (final s in _all) s.key};

  static void _save(String key, Object? v) {
    final p = _prefs;
    if (p == null) return;
    switch (v) {
      case null:
        p.remove(key);
      case bool b:
        p.setBool(key, b);
      case int i:
        p.setInt(key, i);
      case String s:
        p.setString(key, s);
    }
  }

  // ── account sync (name and avatar travel on the account itself) ──

  static List<Setting<Object?>> get synced =>
      _all.where((s) => shouldSyncKey(s.key)).toList();
  static final Listenable anySynced = Listenable.merge(synced);

  static Future<Map<String, Map<String, dynamic>>> syncSnapshot() async => {for (final s in synced) s.key: {'v': s.value}};

  static Future<void> syncApply(String key, Map<String, dynamic>? data) async {
    if (data == null || !shouldSyncKey(key)) return;
    final s = synced.where((x) => x.key == key).firstOrNull;
    if (s == null) return;
    var v = data['v'];
    if (v is double && s.fallback is int) v = v.toInt();
    try {
      s.set(v);
    } catch (_) {
      // wrong type from an older build: keep ours
    }
  }

  /// Back to defaults. Kept: the profile (name and avatar), installed addons (they can hold debrid
  /// keys) and the people you muted, which are yours rather than preferences.
  static void resetPreferences() {
    for (final s in _all) {
      if (s == displayName || s == avatarUrl || s == avatarLabel || s == addons || s == partyMuted) continue;
      s.set(s.fallback);
    }
  }
}
