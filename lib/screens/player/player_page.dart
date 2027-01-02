import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/look.dart';
import '../../core/liquid.dart';
import '../../core/nav.dart' show rootNavigatorKey;
import '../../core/logs/sub_log.dart';
import '../../core/theme.dart';
import '../../data/app_settings.dart';
import '../../data/playback/audio_focus.dart';
import '../../data/playback/decode_check.dart';
import '../../data/playback/seek_thumbs.dart';
import '../../data/anime/anilist.dart' show Anime, AniList;
import '../../data/anime/anime_dubs.dart';
import '../../data/sources/addons.dart';
import '../../data/sources/badges.dart';
import '../../data/sources/png_hls_proxy.dart';
import '../../data/sources/debrid/debrid.dart';
import '../../data/downloads/downloads.dart';
import '../../data/sources/torrents.dart';
import '../../data/usenet/usenet_engine.dart';
import '../../data/usenet/usenet_play.dart';
import '../../data/usenet/usenet_stats.dart' show UsenetDiagnostics, UsenetStartupTrace;
import '../../data/anime/anime_sources.dart';
import '../../data/anime/anime_tmdb.dart';
import '../../data/playback/chapter_skip_intervals.dart';
import '../../data/playback/intro_db.dart';
import '../../data/party/lan_watch_party.dart';
import '../../data/party/party.dart' show PartyPresence;
import '../../data/party/rooms.dart' show Rooms;
import '../../data/party/voice.dart';
import '../party/party_strip.dart';
import '../party/rooms_view.dart' show openRoom;
import '../../data/party/watch_party.dart';
import '../../data/account/account.dart' show Account;
import '../../data/sources/film_sources/film_sources.dart';
import '../../data/sources/film_sources/source_settings.dart';
import '../../data/live_tv/iptv_playback.dart' show IptvPlayback;
import '../../data/playback/outside_play.dart';
import '../../data/playback/playback_failure.dart';
import '../../data/playback/playback_report.dart';
import '../../data/playback/playback_heuristics.dart';
import '../../data/playback/player_buffer.dart';
import '../../data/playback/player_engine.dart';
import 'chapters_panel.dart';
import 'pause_overlay.dart';
import 'player_stats_hud.dart';
import '../../data/playback/separate_player_window.dart';
import '../../data/sources/sources.dart';
import '../../data/sources/hybrid_sources.dart';
import '../../data/sources/server_health.dart';
import '../../data/sources/stream_match.dart';
import '../../data/playback/stream_proxy.dart';
import '../../data/playback/understood.dart';
import '../../widgets/ambient.dart' show lightColour;
import '../../widgets/dub_widgets.dart';
import '../../mpv/mpv.dart' as pz;
import '../../mpv/support/relay_log.dart';
import '../../data/playback/watch_next.dart';
import '../../data/playback/watch_progress.dart';
import '../home/up_next.dart';
import '../../data/trackers/media_ref.dart';
import '../../data/trackers/tracker_hub.dart';
import '../../data/subtitles/auto_sync.dart';
import '../../data/subtitles/mkv_subtitle_index.dart';
import '../../data/subtitles/sound_listener.dart';
import '../../data/subtitles/sound_sync.dart';
import '../../data/subtitles/subtitle_style.dart';
import '../../data/subtitles/subtitle_choice.dart';
import '../../data/subtitles/subtitle_match.dart';
import '../../data/subtitles/subtitles.dart' as sub;
import '../../data/subtitles/subtitle_tts.dart';
import '../../data/subtitles/sync_memory.dart';
import '../../data/subtitles/whisper_sync.dart';
import '../../data/subtitles/word_sync.dart';
import '../../data/subtitles/word_vote.dart';
import '../../data/catalog/meta_addons.dart';
import '../../data/catalog/tmdb.dart' hide Video;
import '../../data/discord/discord_status.dart';
import '../../widgets/common.dart';
import '../../widgets/dialogs/debrid_consent.dart';
import '../../widgets/dialogs/p2p_consent.dart';
import '../../widgets/hero_carousel.dart' show screenDecodeWidth;
import '../shell/shell.dart' show WindowBar;
import '../../dpad/dpad_picture.dart';
import '../../dpad/dpad_root.dart' show backBindings;
import '../../dpad/dpad_traversal.dart';
import '../../dpad/focusable_wrapper.dart';
import '../../dpad/input_mode_tracker.dart';
import 'player_chrome.dart';
import 'player_deck.dart';
import 'player_stage.dart';
import 'player_episodes.dart';
import 'content_warning_overlay.dart';
import '../../data/sources/last_source.dart';
import '../../data/catalog/content_warning.dart';
import '../../data/catalog/title_facts.dart';
import '../../data/sources/regions.dart';
import 'player_info.dart';
import 'player_menus.dart';
import 'caption_overlay.dart';
import 'insight_overlay.dart';
import '../../data/anime/anime_insight.dart';
import 'picture_shape.dart';
import 'seek_burst.dart';
import 'sources_page.dart';
import 'volume_slider.dart';
import '../../media_servers/media_servers.dart' show serverError;
import '../../data/lan_sync/lan_bubble_sync.dart';
import '../../data/lan_sync/lan_handoff.dart';
import '../../data/lan_sync/lan_handoff_router.dart';
import '../../data/lan_sync/lan_sync_models.dart' show LanPeerInfo;
import '../../data/cast/cast_client.dart';
import '../../data/cast/cast_models.dart';
import 'lan_handoff_sheet.dart';
import 'subtitle_sync_panel.dart';
import '../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../core/nav_sections.dart';
import '../../widgets/liquid.dart';
import '../../data/catalog/local_text.dart';

/// Opens [PlayerPage] directly when receiving a LAN bubble playback handoff.
Future<bool> openPlayerFromLanHandoff(HandoffPayload payload) async {
  final nav = rootNavigatorKey.currentState;
  final media = payload.media;
  if (nav == null || media == null) return false;
  await LanHandoffRouter.closeActiveFullscreenPlayerIfAny();
  if (!nav.mounted) return false;
  final ep = payload.season != null && payload.episode != null
      ? PlayerEpisode(season: payload.season!, number: payload.episode!, name: payload.episodeName)
      : null;
  var pick = payload.source != null
      ? WatchParty.sourcePick(WatchState(media: media, season: payload.season, episode: payload.episode, source: payload.source))
      : null;
  if (pick != null && pick.stream.url.isEmpty && pick.stream.plugin == null) {
    pick = null;
  }

  OutsidePlayback? lanStreamServer;
  if (payload.lanStreamPath case final path?) {
    final peer = LanBubbleSync.instance.peers.value.where((p) => p.deviceId == payload.fromDeviceId).firstOrNull;
    if (peer != null) {
      final url = 'http://${peer.host}:${peer.port}$path';
      final hdrs = LanBubbleSync.instance.buildSignedHeaders('GET', path);
      lanStreamServer = DirectPlayback(
        title: payload.title,
        url: url,
        headers: hdrs,
        label: tr('From {device}', {'device': payload.fromDeviceName}),
        note: tr('Streaming from device on LAN'),
        downloadable: false,
        poster: media.posterPath,
        backdrop: media.backdropPath,
      );
    }
  }

  final fallbackServer = payload.directStreamUrl == null
      ? null
      : DirectPlayback(
          title: payload.title,
          url: payload.directStreamUrl!,
          headers: payload.directStreamHeaders ?? const {},
          hls: payload.directStreamHls,
          label: payload.server ?? 'LAN Handoff',
          note: 'Continued from ${payload.fromDeviceName}',
          poster: media.posterPath,
          backdrop: media.backdropPath,
          lookup: media.tmdbKnown && !payload.outside
              ? {
                  'tmdb': media.id,
                  'tv': media.isTv,
                  if (ep != null) ...{'season': ep.season, 'episode': ep.number},
                }
              : null,
        );

  AnimeTarget? animeTarget;
  if (media.anime && pick == null && lanStreamServer == null && !payload.outside) {
    try {
      animeTarget = AnimeTarget(await AniList.details(media.id));
    } catch (_) {}
  }

  final directServer = lanStreamServer ??
      (pick == null && animeTarget == null && (payload.outside || !media.tmdbKnown || payload.server == null)
          ? fallbackServer
          : null);

  unawaited(
    nav.push(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 300),
        reverseTransitionDuration: const Duration(milliseconds: 220),
        pageBuilder: (_, _, _) => PlayerPage(
          media: media,
          episode: ep,
          pick: directServer == null ? pick : null,
          anime: directServer == null ? animeTarget : null,
          server: directServer,
          initialServer: payload.server,
          handoffFallback: directServer == null ? fallbackServer : null,
          startAt: payload.positionMs > 0 ? Duration(milliseconds: payload.positionMs) : null,
          initialSubDelay: payload.subDelay,
          initialRate: payload.rate,
        ),
        transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
      ),
    ),
  );
  return true;
}

/// The episode being played, when the title is a show.
class PlayerEpisode {
  const PlayerEpisode({required this.season, required this.number, this.name, this.runtime});
  final int season;
  final int number;
  final String? name;
  final int? runtime;

  // anime episodes are numbered straight through (season 0 here): no season in the code
  String get code => '${season == 0 ? '' : 'S${season.toString().padLeft(2, '0')}'}E${number.toString().padLeft(2, '0')}';
}

/// In a room you own, whatever you play is shared with the room the moment you press Play: it
/// plays inside the room, like a screen share, and everyone there follows you. Only the title and
/// timeline are shared; each device finds and plays its own copy of the video.
///
/// [again]: picked up from Continue watching. With Streaming mode off, the source it was last
/// played from plays again when its addon still has it (LastSource).
Future<void> openPlayer(BuildContext context, Media media, {PlayerEpisode? episode, int? runtime, bool party = false, bool again = false}) async {
  if (media.anime) {
    // from My List, Continue watching or History: the anime player, with AniList's details
    final Anime a;
    try {
      a = await AniList.details(media.id);
    } catch (_) {
      if (context.mounted) {
        showToast(context, Text(tr("Couldn't reach AniList"), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
      }
      return;
    }
    if (!context.mounted) return;
    return openAnimePlayer(context, a, episode: episode?.number ?? 1, again: again);
  }
  // A collection from a metadata addon (TMDB Collections and the like): its first film not
  // watched to the end plays, as the film it is.
  if (media.isAddon && episode == null) {
    final part = await MetaAddons.partToPlay(media, (p) => WatchProgress.find(p)?.finished ?? false);
    if (!context.mounted) return;
    if (part != null) media = part;
  }
  // A title from a metadata addon, with Streaming mode on: VyseTV's sources play it as its TMDB
  // match. One that can't be matched plays from your addons' sources, and says so.
  if (media.isAddon && !media.tmdbKnown && AppSettings.streamingMode.value) {
    Media? twin;
    var unreachable = false;
    try {
      twin = await MetaAddons.twin(media);
    } catch (_) {
      unreachable = true;
    }
    if (!context.mounted) return;
    if (twin == null || !twin.tmdbKnown) {
      final why = unreachable ? tr("Couldn't reach TMDB to find {title}", {'title': media.shown}) : tr("{title} isn't on TMDB", {'title': media.shown});
      return openSources(context, media, episode: episode, runtime: runtime, notice: tr('{why}, so it plays from your addons', {'why': why}));
    }
    media = twin;
  }
  // your room (streaming mode off: once you've picked a source for it)
  if (Rooms.mine.value?.iOwn == true && AppSettings.streamingMode.value) {
    final at = WatchProgress.resumeSeconds(media, season: episode?.season, episode: episode?.number);
    unawaited(WatchParty.host(media, season: episode?.season, episode: episode?.number, episodeName: episode?.name, position: at).catchError((Object _) {}));
    return openRoom(Navigator.of(context), theater: true);
  }
  // Streaming mode off: you pick a source from your addons first, always. "Autoplay the best
  // source" only chooses for the next episode (see _loadPicked).
  if (!AppSettings.streamingMode.value && !party) return openSources(context, media, episode: episode, runtime: runtime, again: again ? LastSource.of(media) : null);
  return openPlayerPage(
    Navigator.of(context, rootNavigator: true),
    PlayerPage(media: media, episode: episode, runtime: runtime, party: party),
  );
}

/// Plays episode [episode] of an anime from the anime servers. It's saved to Continue watching
/// and History (and synced) like any title, and in a room you own it plays for the room.
Future<void> openAnimePlayer(BuildContext context, Anime a, {int episode = 1, int? episodes, Map<int, String> names = const {}, bool again = false}) {
  final ep = a.isMovie ? null : PlayerEpisode(season: 0, number: episode, name: names[episode]);
  if (Rooms.mine.value?.iOwn == true && AppSettings.streamingMode.value) {
    final at = WatchProgress.resumeSeconds(a.media, season: ep?.season, episode: ep?.number);
    unawaited(WatchParty.host(a.media, season: ep?.season, episode: ep?.number, episodeName: ep?.name, position: at).catchError((Object _) {}));
    return openRoom(Navigator.of(context), theater: true);
  }
  if (!AppSettings.streamingMode.value) {
    return openSources(
      context,
      a.media,
      episode: ep,
      runtime: a.duration,
      anime: AnimeTarget(a, episodes: episodes ?? a.aired ?? a.episodes, names: names),
      again: again ? LastSource.of(a.media) : null,
    );
  }
  return openPlayerPage(
    Navigator.of(context, rootNavigator: true),
    PlayerPage(
      media: a.media,
      episode: ep,
      runtime: a.duration,
      anime: AnimeTarget(a, episodes: episodes ?? a.aired ?? a.episodes, names: names),
    ),
  );
}

/// "Autoplay the best source" is on and there are addons to ask: the Next episode button plays
/// the best match by your autoplay order. It never starts anything by itself, and opening a
/// title always shows its sources. Not in a room you own: there you pick what the room watches.
bool get _playsBest => AppSettings.autoplayBest.value && Addons.streamAddons.isNotEmpty && Rooms.mine.value?.iOwn != true;

/// A party player for [media] (an episode for shows): anime ones get their AniList details first.
Future<Widget> partyPlayer(Media media, PlayerEpisode? episode, {Key? key, bool embedded = false, bool expanded = false, VoidCallback? onExpand}) async {
  final a = media.anime ? await AniList.details(media.id) : null;
  return PlayerPage(
    key: key,
    media: a?.media ?? media,
    episode: episode,
    party: true,
    embedded: embedded,
    expanded: expanded,
    onExpand: onExpand,
    anime: a == null ? null : AnimeTarget(a, episodes: a.aired ?? a.episodes),
  );
}

typedef _Tab = MenuTab;
typedef _Srv = SourceState;





const _speeds = [.5, .75, 1.0, 1.25, 1.5, 2.0];
const _moreSpeeds = [.25, 1.75, 2.5, 3.0, 4.0, 8.0]; // the player goes 0.25x to 8x

/// Single-line display label for a Hybrid extension/addon link without repeating the source name
/// when `stream.text` starts with it (e.g. `StreamPlay\n4K · HubCloud`).
String hybridStreamLabel(AddonStream s) {
  final head = s.sourceName.trim();
  final lower = head.toLowerCase();
  String? detail;
  for (final raw in [s.description, s.text]) {
    for (final line in raw.split('\n')) {
      final t = line.trim();
      if (t.isNotEmpty && t.toLowerCase() != lower) {
        detail = t;
        break;
      }
    }
    if (detail != null) break;
  }
  if (detail == null) return head;
  return head.isEmpty ? detail : '$head · $detail';
}

String _speedLabel(double s) => s == 1 ? tr('Normal') : '${s == s.roundToDouble() ? s.toInt() : s}×';

/// Full-screen player. Fetches sources, plays via the player in lib/mpv (mpv; on an Android TV,
/// Media3 unless Settings says mpv: PlayerEngine). Shows controls, subtitle sync, episodes.
/// controls and the settings panel. Esc leaves, S opens settings, C subtitles, F full screen.
class PlayerPage extends StatefulWidget {
  /// Tests: a phone's or a tablet's touch screen (double tap to skip, hold for 2x, swipes),
  /// whatever the computer running them is.
  @visibleForTesting
  static bool? debugTouch;

  /// Tests: whether a video counts as playing (its picture is there, nothing went wrong), in
  /// place of what the page knows: the test bed's stand-in engine never plays, and its title
  /// has no sources.
  @visibleForTesting
  static bool? debugStarted;

  const PlayerPage({
    super.key,
    required this.media,
    this.episode,
    this.runtime,
    this.party = false,
    this.embedded = false,
    this.expanded = false,
    this.onExpand,
    this.anime,
    this.pick,
    this.server,
    this.initialServer,
    this.handoffFallback,
    this.mini = false,
    this.onMinimize,
    this.onRestore,
    this.onClose,
    this.startAt,
    this.initialSubDelay,
    this.initialRate,
  }) : _session = null;

  /// The page a minimized player comes back to: the same player, carried over.
  PlayerPage._resume(MiniSession session)
    : media = session.page.media,
      episode = session.page.episode,
      runtime = session.page.runtime,
      party = session.page.party,
      embedded = false,
      expanded = false,
      onExpand = null,
      anime = session.page.anime,
      pick = session.page.pick,
      server = session.page.server,
      initialServer = session.page.initialServer,
      handoffFallback = session.page.handoffFallback,
      mini = false,
      onMinimize = null,
      onRestore = null,
      onClose = null,
      startAt = null,
      initialSubDelay = null,
      initialRate = null,
      _session = session;

  final Media media;
  final MiniSession? _session;

  /// Embedded: shown in the small window over the app ([onRestore] and [onClose] are its
  /// buttons). A player on its own page minimizes by itself ([MiniPlayer]).
  final bool mini;

  /// Embedded: the minimize button (the room moves the player to the small window).
  final VoidCallback? onMinimize;
  final VoidCallback? onRestore;
  final VoidCallback? onClose;

  /// Played from your own Plex, Jellyfin or Emby server: its stream, subtitles and episodes,
  /// with your progress going back to the server instead of VyseTV's history.
  final OutsidePlayback? server;

  /// Preferred built-in server or anime server name carried across from a LAN device handoff.
  final String? initialServer;

  /// Direct HTTP(S) fallback supplied by a LAN handoff if re-resolving [pick]/[anime]/film servers yields nothing.
  final OutsidePlayback? handoffFallback;

  /// A stream picked from your addons on the sources screen: it plays as it is (no server
  /// search), and the next episode comes from the same addon, the same release when it can.
  final AddonPick? pick;

  /// An anime from AniList: played from the anime servers.
  final AnimeTarget? anime;
  final PlayerEpisode? episode;

  /// Part of the room's watch party: the host's player reports, everyone else's follows.
  final bool party;

  /// Shown inside the room (like a screen share) instead of as its own page.
  final bool embedded;

  /// Embedded and filling the window right now.
  final bool expanded;

  /// Embedded: full screen on / off (the room does it).
  final VoidCallback? onExpand;

  /// Minutes, for films (episodes carry their own).
  final int? runtime;
  final Duration? startAt;
  final double? initialSubDelay;
  final double? initialRate;

  @override
  State<PlayerPage> createState() => _PlayerHostState();
}

/// A player on its own page that can be minimized. The page shows it, or the small window over
/// the app does: the same player either way (its key moves it across without a restart).
class MiniSession {
  MiniSession._(this.page);
  final PlayerPage page; // what it plays
  final _key = GlobalKey();

  String get title => page.media.shown;

  String get subtitle {
    final ep = page.episode;
    if (ep == null) return '';
    final label = episodeLabel(ep.season, ep.number);
    return ep.name == null || ep.name!.trim().isEmpty ? label : '$label · ${LocalText.name(ep.name!)}';
  }

  Widget view({
    required bool mini,
    bool embedded = false,
    bool expanded = false,
    bool docked = false,
    VoidCallback? onMinimize,
    VoidCallback? onExpand,
    VoidCallback? onClose,
  }) =>
      _PlayerView(
        page,
        key: _key,
        mini: mini,
        embedded: embedded || page.embedded,
        expanded: expanded || page.expanded,
        docked: docked,
        onMinimize: onMinimize,
        onExpand: onExpand ?? page.onExpand,
        onRestore: MiniPlayer.restore,
        onClose: onClose ?? MiniPlayer.close,
      );
}

enum DockedPlayerMode { split, full }

/// In-app docked player pane (desktop/tablet side-by-side split, phone top 16:9 split, or
/// full Player tab keeping navigation visible). Uses the same [MiniSession] key as [MiniPlayer]
/// and full-screen [PlayerPage], so switching between Split, Player tab, PiP, and Fullscreen
/// never restarts playback.
class DockedPlayer {
  static final session = ValueNotifier<MiniSession?>(null);
  static final mode = ValueNotifier<DockedPlayerMode>(DockedPlayerMode.split);

  static void open(PlayerPage page) {
    MiniPlayer.session.value = null;
    MiniPlayer.room.value = false;
    mode.value = DockedPlayerMode.split;
    session.value = MiniSession._(page);
  }

  static void toggleMode() {
    if (session.value == null) return;
    mode.value = mode.value == DockedPlayerMode.split ? DockedPlayerMode.full : DockedPlayerMode.split;
  }

  /// Moves the playing session into the existing floating mini PiP window without restarting.
  static void toPip() {
    final s = session.value;
    if (s == null) return;
    session.value = null;
    MiniPlayer.minimize(s);
  }

  /// Promotes the playing session to a full-screen [PlayerPage] route without restarting.
  static void toFullscreen() {
    final s = session.value, nav = rootNavigatorKey.currentState;
    if (s == null || nav == null) return;
    session.value = null;
    nav.push(PageRouteBuilder<void>(
      transitionDuration: Duration.zero,
      reverseTransitionDuration: const Duration(milliseconds: 260),
      pageBuilder: (_, _, _) => PlayerPage._resume(s),
      transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
    ));
  }

  static void close() {
    session.value = null;
  }
}

bool get playerOpensInPopup => playersCanMinimize && AppSettings.openInPopup.value;

/// Opens [page] directly in a separate OS window / Android task when enabled on non-TV
/// devices, otherwise pushes it full-screen on [nav].
Future<void> openPlayerPage(NavigatorState nav, PlayerPage page, {bool replace = false}) async {
  if (playerOpensInPopup && !page.party && SeparatePlayerWindow.supported) {
    final launched = await SeparatePlayerWindow.open(page);
    if (launched) {
      if (replace && nav.canPop()) nav.pop();
      return;
    }
  }
  final route = PageRouteBuilder<void>(
    transitionDuration: const Duration(milliseconds: 360),
    reverseTransitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (_, _, _) => page,
    transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
  );
  await (replace ? nav.pushReplacement(route) : nav.push(route));
}

/// The player, minimized: a small window that stays over every page while you do something
/// else (the floating layer draws it). One video at a time: a film or show you opened
/// ([session]), or your room's watch party ([room], which the room page hands over).
class MiniPlayer {
  static final session = ValueNotifier<MiniSession?>(null);
  static final room = ValueNotifier<bool>(false);

  /// Opens [page] directly inside the docked Player pane (non-TV devices).
  static void open(PlayerPage page) {
    DockedPlayer.open(page);
  }

  static void minimize(MiniSession s) {
    room.value = false;
    session.value = s;
  }

  /// Back to its own page, where it left off.
  static void restore() {
    final s = session.value, nav = rootNavigatorKey.currentState;
    if (s == null || nav == null) return;
    session.value = null;
    // no fade: a fading page hides the video until it's done (see VyseVideo)
    nav.push(PageRouteBuilder<void>(
      transitionDuration: Duration.zero,
      reverseTransitionDuration: const Duration(milliseconds: 260),
      pageBuilder: (_, _, _) => PlayerPage._resume(s),
      transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
    ));
  }

  static void close() {
    session.value = null;
    room.value = false;
  }
}

/// Where a [PlayerPage] sits: it draws the player itself, except while that player is in the
/// small window.
class _PlayerHostState extends State<PlayerPage> {
  late final MiniSession _session = widget._session ?? MiniSession._(widget);
  bool _left = false; // minimized from here: this page is on its way out

  @override
  void initState() {
    super.initState();
    if (widget.embedded) return;
    // one video at a time: one in the small window or docked pane makes way for this one
    final other = MiniPlayer.session.value;
    final docked = DockedPlayer.session.value;
    if ((other != null && !identical(other, _session)) || (docked != null && !identical(docked, _session)) || MiniPlayer.room.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (other != null && identical(MiniPlayer.session.value, other)) MiniPlayer.session.value = null;
        if (docked != null && identical(DockedPlayer.session.value, docked)) DockedPlayer.session.value = null;
        MiniPlayer.room.value = false;
      });
    }
  }

  void _minimize() {
    final nav = Navigator.of(context), route = ModalRoute.of(context);
    _left = true;
    MiniPlayer.minimize(_session);
    if (route == null || route.isCurrent) {
      nav.pop();
    } else {
      nav.removeRoute(route);
    }
    // the sources list it was picked from goes too: minimizing takes you back to the app
    nav.popUntil((r) => r.settings.name != SourcesPage.route);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget;
    // in the room: the room moves it between its tile, full screen and the small window
    if (p.embedded) return _PlayerView(p, mini: p.mini, onMinimize: p.onMinimize, onRestore: p.onRestore, onClose: p.onClose);
    return ValueListenableBuilder<MiniSession?>(
      valueListenable: MiniPlayer.session,
      builder: (context, mini, _) => _left || identical(mini, _session) ? const SizedBox.shrink() : _session.view(mini: false, onMinimize: playersCanMinimize && p.onClose == null ? _minimize : null, onClose: p.onClose),
    );
  }
}

/// The player itself: see [PlayerPage] for what each of these is.
class _PlayerView extends StatefulWidget {
  _PlayerView(
    PlayerPage p, {
    super.key,
    required this.mini,
    bool? embedded,
    bool? expanded,
    this.docked = false,
    this.onMinimize,
    VoidCallback? onExpand,
    this.onRestore,
    this.onClose,
  })
    : media = p.media,
      episode = p.episode,
      runtime = p.runtime,
      party = p.party,
      embedded = embedded ?? p.embedded,
      expanded = expanded ?? p.expanded,
      onExpand = onExpand ?? p.onExpand,
      anime = p.anime,
      pick = p.pick,
      server = p.server,
      initialServer = p.initialServer,
      handoffFallback = p.handoffFallback,
      startAt = p.startAt,
      initialSubDelay = p.initialSubDelay,
      initialRate = p.initialRate;

  final Media media;
  final PlayerEpisode? episode;
  final int? runtime;
  final bool party;
  final bool embedded;
  final bool expanded;
  final bool docked;
  final VoidCallback? onExpand;
  final AnimeTarget? anime;
  final AddonPick? pick;
  final OutsidePlayback? server;
  final String? initialServer;
  final OutsidePlayback? handoffFallback;
  final Duration? startAt;
  final double? initialSubDelay;
  final double? initialRate;
  final bool mini;
  final VoidCallback? onMinimize;
  final VoidCallback? onRestore;
  final VoidCallback? onClose;

  @override
  State<_PlayerView> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<_PlayerView> with WidgetsBindingObserver {
  /// Android stopped the app (Home, another app, the TV going to sleep) with the video playing:
  /// it pauses, whichever engine plays it. (Media3 played on, sound and all, behind the home
  /// screen.) Not in picture-in-picture, where the app is only paused, and not in a watch
  /// party, where a pause would be everyone's.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && defaultTargetPlatform == TargetPlatform.iOS) {
      final d = _duration.value;
      if (d > Duration.zero && _position.value > d) {
        _position.value = d - const Duration(seconds: 1);
      }
      return;
    }
    if (state != AppLifecycleState.paused || defaultTargetPlatform != TargetPlatform.android) return;
    if (pz.Pip.active.value || widget.party || widget.embedded || !_playing) return;
    unawaited(_player.pause());
  }

  late final Future<String?> _logo = widget.server != null
      ? Future.value(widget.server!.logo)
      : widget.anime != null
      ? Future.value()
      : HomeFeed.instance.logo(widget.media);
  late PlayerEpisode? _ep = widget.episode;
  late final EpisodeStore? _store = widget.server != null
      ? widget.server!.episodes
      : widget.episode == null || !widget.media.isTv
      ? null
      : (widget.anime != null ? AnimeEpisodeStore(widget.anime!.anime) : EpisodeStore(widget.media));
  bool _episodes = false;
  EpisodeInfo? _upNext;
  EpisodeInfo? _nextFound; // looked up when an episode starts

  /// The next episode, unless it is held back for its dub (asked each time: Sub and Dub can be
  /// switched while it plays).
  EpisodeInfo? get _nextInfo => switch (_nextFound) {
    final next? when _dubWait(next) == null => next,
    _ => null,
  };
  bool _upNextDismissed = false; // put away over the credits
  bool _endDismissed = false; // put away once the episode ended
  bool _atEnd = false; // the episode has played to its end (the engine said so)
  bool _upNextAtEnd = false; // the card on show is the one for the end, not the credits'

  /// Whether the next episode plays by itself once this one ends.
  bool get _autoNext => AppSettings.autoNext.value && _sleepMinutes != -1;

  // ── player (lib/mpv); the video is a native surface behind Flutter ──
  // On an Android TV the engine is Media3 unless Settings says mpv (PlayerEngine). A watch
  // party stays on mpv: its video sits in a tile, which only the mpv side can place.
  late final _player = pz.Player(useExoPlayer: PlayerEngine.forFullScreen && !widget.party && !widget.embedded && !widget.mini);

  /// This player is a Media3 one. Subtitles, seeking and the picture go through what both of its
  /// cores understand (Media3, and the mpv it hands a video to when it can't play it), never
  /// through mpv's own commands; and what only mpv can do stays out of the menus.
  late final bool _media3 = _player.playerType == 'exoplayer';

  /// This player is a TV's own (an LG TV's, webOS, or a Samsung TV's, Tizen): the TV fetches,
  /// decodes and shows the video itself, and hands subtitle lines over for the app to draw.
  late final bool _tvPlayer = _player.playerType == 'webos' || _player.playerType == 'tizen';

  /// Not mpv itself: Media3, or an LG TV's player. A subtitle file is handed over through the
  /// player's own interface and its tracks are read from what it lists, never through mpv's
  /// properties and commands; HLS is seeked by the engine; and the menus leave out what only
  /// mpv does (its shaders, its second subtitle).
  late final bool _notMpv = _media3 || _tvPlayer;
  // One video widget for the page's whole life: picture-in-picture moves it rather than
  // building a new one, so the native surface never loses its place.
  final _videoKey = GlobalKey();
  final _subs = <StreamSubscription<Object?>>[];
  final _position = ValueNotifier(Duration.zero);
  final _duration = ValueNotifier(Duration.zero);
  bool _buffering = true;
  bool _started = false; // first frame shown; the backdrop stays away after that

  // The content warning (Settings > Appearance > Player): the title's rating and what's in it,
  // top left for 7 seconds once a film or an episode starts.
  ContentWarning? _warning;
  bool _warningUp = false;
  String? _warnedFor; // the episode it was shown for ('' a film)
  Timer? _warningTimer;
  bool _playing = false;
  String? _error;

  // ── sources & subtitles ──
  List<StreamSource> _sources = [];
  bool _loadingSources = true; // still looking for the first server that plays
  List<Segment> _apiSegments = const [];
  List<Segment> _chapterSegments = const [];
  List<Segment> _segments = const []; // merged intro / recap / credits / preview

  void _recomputeSegments() {
    _segments = mergeSkipSegments(_apiSegments, _chapterSegments, isMovie: !widget.media.isTv);
  }
  Segment? _segNow; // the skippable segment playing right now
  final _segDismissed = <Segment>{};
  SeekThumbTrack? _thumbs;
  DateTime _savedAt = DateTime.fromMillisecondsSinceEpoch(0);
  Duration? _resumeAt; // where this film or episode was left last time
  FilmSession? _session;
  FilmLink? _playingLink; // the film or episode link on screen
  FilmLink? _wanted; // the last one you picked, while it's being checked
  HybridSourcesCoordinator? _hybrid;
  Timer? _hybridTimer;
  VoidCallback? _hybridListener;
  bool _durationRejected = false;
  bool _hostOrder = false; // a party guest, asking the host's sources in the host's order
  bool _allAtOnce = false; // every source asked together (Settings > Sources; never as a party guest)
  final _serverState = <String, _Srv>{}; // per server name; missing = not asked yet
  final _serverPing = <String, int>{}; // per server name; response latency in ms
  bool _userPicked = false; // a server was chosen by hand, so the start-up fallback stops
  // playing a source picked from your addons (in a watch party: the one the host shared)
  late AddonPick? _pick = widget.pick ?? (widget.party ? WatchParty.sourcePick(WatchParty.state.value) : null);
  bool _sourcesOverlay = false; // the sources list over the video ("Choose another source")
  final _buffered = ValueNotifier(Duration.zero); // how far ahead the player has it
  List<PlayerChapter> _chapters = const []; // the file's chapters, for the rail
  late Duration? _resumeOverride = widget.startAt; // switching source or LAN handoff: carry on from here
  List<sub.SubtitleTrack> _addonSubs = const []; // your subtitle addons' files for this video
  List<sub.SubtitleTrack> _siteSubs = const []; // anime: the subtitle sites', by the episode's place on TMDB
  int? _siteSubsFor; // the load they were asked for (once each)
  String? _torrent; // info hash of the torrent playing (through our engine)

  // A Usenet release playing through this device's Usenet engine (lib/data/usenet): its session
  // is ours, let go when another source plays or the page goes.
  UsenetSession? _usenet;
  UsenetFallback? _usenetFallback; // the Usenet results after the one picked, should it not play
  bool _usenetGoesOn = false; // the next load carries on down [_usenetFallback], not afresh
  bool _usenetFrame = false; // its first frame has shown
  UsenetStartupTrace? _usenetTrace; // how its start went (Settings > Usenet > Diagnostics)
  bool _usenetTrying = false; // a release that stopped for good is being replaced
  String? _torrentNote; // "12 peers · 4.1 MB/s", under the spinner while it loads
  String? _loadNote; // "Getting it from Real-Debrid…", "Waiting for the host's stream…"
  String? _sharedUrl; // a party guest playing the host's own link
  String? _sharedSkip; // the host's link that wouldn't play here: we found our own
  Timer? _torrentTimer;
  List<sub.SubtitleTrack> _subtitleTracks = [];
  List<sub.SubtitleTrack> _builtIn = const []; // inside the video file, and files in the torrent
  String? _embeddedSid; // a track inside the video file is showing (mpv's id for it)
  bool _subsChosen = false; // picked by hand: built-in tracks arriving later don't take over
  Timer? _scanTimer;
  sub.SubtitleTrack? _activeSubTrack;
  sub.SubtitleTrack? _secondarySubTrack;
  bool _insightOpen = false;
  List<InSightCue> _insightCues = const [];
  String? _secondarySubPath;

  bool _chrome = true;
  bool _typing = false; // a text field has focus: keys are for it, not the player shortcuts
  // D-pad. The player has two states (see DpadPicture). Controls hidden: focus rests on the
  // picture and the keys do what they always did: Left and Right seek, and because they are
  // the picture's own keys they do not start D-pad mode. OK, Up or Down bring the controls up.
  // Controls shown: focus is on a control, arrows move between controls, the seek bar is one
  // of them, and Back hides the controls again; Back once more leaves.
  late final _picture = DpadPicture(
    debugLabel: 'player',
    ownsKey: (key) => key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight,
    // which keys the picture takes depends on whether it holds focus
    onChanged: () {
      if (mounted) setState(() {});
    },
    // a key pressed on a control keeps the controls up
    onKeyOnControls: () {
      if (mounted && _chrome) _poke();
    },
  );
  FocusNode get _keys => _picture.node;

  // The menus that open over the picture, in place. Each keeps the arrows to itself while it
  // is open; closing it puts focus back on the control it was opened from.
  final _panelRegion = DpadRegionNode(debugLabel: 'player menu');
  final _syncRegion = DpadRegionNode(debugLabel: 'subtitle sync');
  final _episodesRegion = DpadRegionNode(debugLabel: 'episodes');
  final _sourcesRegion = DpadRegionNode(debugLabel: 'other sources');

  /// The menu that is open over the picture, if one is.
  DpadRegionNode? get _openMenu => _sourcesOverlay ? _sourcesRegion : (_panel ? _panelRegion : (_sync ? _syncRegion : (_episodes ? _episodesRegion : null)));

  /// Focus back onto the picture, if it is on one of the player's controls. (Not in a room's
  /// tile: there focus is the room's, and stays on the tile.)
  void _focusPicture() {
    if (!_tile) _picture.toPicture();
  }

  // In a Party room, before it fills the window, the player is a tile on the room's page. To
  // a D-pad the tile is one stop: OK makes it fill the window (where the two states apply),
  // Right steps onto its controls, and they stay up while focus is on the tile.
  final _tileNode = FocusNode(debugLabel: 'room player tile');
  bool get _tile => widget.embedded && !widget.expanded && !widget.mini;
  bool get _tileHeld => _tile && DpadPicture.dpad && _keys.hasFocus && !_keys.hasPrimaryFocus;

  /// OK, Up or Down on the picture: the controls come up and, with a D-pad, focus goes onto
  /// them, Play first (or into the menu a mouse or a letter key opened).
  void _enterControls() {
    if (_locked) return;
    _poke();
    _picture.toControls(shown: () => mounted && _chromeUp);
  }

  /// OK on the picture. If the picture is offering something (Skip intro, the next episode),
  /// OK takes it: on a remote that is the one button under your thumb when the offer comes
  /// up. Otherwise it brings the controls up.
  void _okOnPicture() {
    if (_openMenu == null && !_locked) {
      final next = _upNext;
      if (next != null) return _goTo(next, next: true);
      if (_segNow != null) return _skipSegment();
    }
    _enterControls();
  }

  /// Back by key. One thing per press: close the menu that is open; else, with a D-pad, hide
  /// the controls while they are up (from the controls, focus returns to the picture; on the
  /// picture, they came up as the video opened or for a seek); else what Back always did
  /// (leave full screen, then leave the player). Before the picture is there, and on an error,
  /// Back leaves at once: nobody waits out a loading screen to get away from it.
  void _backKey() {
    final shown = PlayerPage.debugStarted ?? (_started && _error == null);
    if (!_locked && _chrome && (_picture.backToPicture(shown: shown) || (shown && DpadPicture.dpad && _openMenu == null && !_sourcesOverlay && !_episodes && !_sync && !_panel && (!widget.embedded || widget.expanded)))) {
      _hide?.cancel();
      _picture.toPicture();
      setState(() => _chrome = false);
      return;
    }
    _back();
  }

  // ── touch: lock and swipe gestures ──
  static final _deviceTouch = !kIsWeb && (Platform.isAndroid || Platform.isIOS) && !PlatformDetector.isTV(); // (a TV has no touchscreen)
  static bool get _touch => PlayerPage.debugTouch ?? _deviceTouch;
  bool _locked = false; // UI hidden, touches ignored
  bool _lockHint = false; // unlock button, shown for a moment after a tap while locked
  Timer? _lockTimer;
  String? _hud; // 'volume' or 'brightness' while a swipe adjusts it
  double _hudValue = 0;
  Timer? _hudTimer;
  double? _brightness;
  bool _brightnessChanged = false;
  bool _dragBrightness = false;
  double _swipeLevel = 0; // where the swipe has the volume, before it rests on 100% (snapToFullVolume)
  bool _panel = false;
  bool _sync = false; // subtitle sync panel
  double _subOffset = 0; // seconds added to subtitle times
  bool _fullscreen = false;
  _Tab _tab = _Tab.sources;
  Timer? _hide;
  Timer? _noteTimer;
  String? _note; // brief line under the spinner after a switch

  int _source = 1;
  List<StreamVariant> _variants = const []; // renditions of the current server; empty = just one
  int? _variant; // index into [_variants]; null = Auto
  String _playUrl = ''; // upstream playlist being played: the source, or one of its variants
  int _videoW = 0, _videoH = 0;

  // ── Player extras: picture, sleep timer, display, other players (More tab) ──
  late final _effects = pz.PictureEffects(_player);
  late final _display = pz.DisplayMatch(_player);
  int _zoom = 100; // %, this session only
  bool _loop = false;
  StreamSubscription<pz.PlayerError>? _timelineSub;
  Timer? _timelineTimer;
  StreamSubscription<void>? _sharedSub;
  Timer? _sharedTimer;

  // ── the picture's shape (picture_shape.dart) and, on a phone, which way the screen is turned ──

  /// Fit, Fill and Stretch come from Settings (this screen's); a forced shape lasts until the
  /// player closes.
  PictureShape _shape = PictureShape.remembered(AppSettings.pictureShape.value);

  /// What the engine was last given, so a size change or a new file writes only what changed.
  final _shapeSent = <String, String>{};
  Size? _shapeBox; // the picture's box when Stretch was last worked out

  /// The phone was turned from the player: it is let go of when the player closes, or shrinks.
  bool _turned = false;
  int? _sleepMinutes; // null: off; -1: at the end of this episode
  DateTime? _sleepAt;
  Timer? _sleepTimer;
  bool _pipOk = false;
  List<pz.ExternalPlayer> _externals = const [];
  bool _displayTried = false; // refresh-rate matching runs once per video
  bool _panelOverDock = false; // a short window: the panel needs the dock's room
  bool _subsLoading = true;
  int _animeSubJobs = 0;
  List<pz.AudioTrack> _audioTracks = const [];
  pz.AudioTrack? _audioNow;
  List<SyncCue> _cues = const []; // lines of the subtitle in use, for the sync panel
  // ── automatic subtitle sync (data/subtitles/auto_sync.dart): the downloaded file in use is
  // timed by the video's own subtitles, read from the video file's index, or heard as the film
  // plays (mpv keeps the video's own track on, hidden, as its second subtitle) ──
  List<Span>? _syncFile; // the file being timed; null when nothing is
  int _syncRun = 0; // the newest attempt: an older one that answers late is dropped
  SyncMap? _syncMap; // where the file's lines belong, followed as the film plays
  bool _syncSaid = false; // the "synced" note was shown for this file
  String? _indexFor; // the video whose index was read for this file
  AutoSync? _autoSync; // listening by ear, for the file in use; null when not
  String? _autoSyncSid; // the video's own track it listens to (mpv's number for it)
  String? _autoSyncUrl; // the video it listens on: another one starts it over
  int _autoSyncLooked = 0; // lines heard at the last look
  bool _autoSyncBusy = false; // a look is under way
  DateTime _syncReported = DateTime(0); // when a party last heard of a change
  double? _autoOffset; // the delay it set last (the next file may be timed too); null once you set one
  String? _autoOffsetFor; // the subtitle (its link) that delay was worked out for
  pz.Media? _lastOpened; // what the player opened last (the sound is heard from it)
  String? _earFor; // the video listened to by ear for this file
  bool _earAtWork = false; // a stretch of the film's sound is being fetched and heard right now
  String? _earGaveWayFor; // the video whose listening was stopped because the film had to load
  final _ear = SoundListener(); // hears stretches of its sound (sound_listener.dart)
  Future<WhisperEngine?>? _whisper; // the words spoken, when that is on (whisper_sync.dart)
  Timer? _checkTimer; // the next look ahead, after a fit found by listening
  String _syncBy = ''; // what the fit followed was found by, for the menu
  int _syncPlaces = 0; // stretches of the film that agree with it
  double _syncAgreed = 0; // where the film was last heard to agree with it (film seconds)
  (double, double)? _syncDoubt; // a shift heard once, ahead, that the map doesn't have, and where
  String? _syncStatus; // what the automatic sync is doing, or found, for the file in use
  bool _syncDone = false; // it has finished with this file (fits, or gave up): Sync now may try again
  double _beforeSync = 0; // the file's delay before the automatic sync changed it, for Undo
  String _subtitle = AppSettings.subtitlesEnabled ? AppSettings.subtitleLanguage.value : 'Off';
  double _speed = 1;
  double _volume = playersHaveVolume ? AppSettings.defaultVolume.value.toDouble().clamp(0, 100) : 100; // (on a TV the remote sets the volume)

  // ── watch party ──
  Timer? _partyTimer;
  int _partyTicks = 0;
  Timer? _partyDebounce;
  int? _partySubBusy; // the load whose host's subtitle is being put on here
  String? _partySubFor; // the host's subtitle (its link) this player has answered: on, or tried
  bool _partySubExact = false; // what's on is the host's own file (this device's link to it)
  String? _partySubSaid; // the host's subtitle we said wouldn't load here (said once)
  final _subFailed = <String>{}; // subtitle links that wouldn't load for this video
  DateTime? _partyJumpAt; // when a follower last jumped to catch up
  DateTime _partySteadyAt = DateTime.now(); // when playback last came back from buffering
  Timer? _stallTimer;
  Timer? _swapTimer;
  Timer? _startTimer;
  Timer? _veilTimer;
  Timer? _audiosTimer; // every source asked at once: when the links' sound tracks are read
  (StreamSource, int)? _watched; // what the start-up watch is on: the source and its load
  bool _stalled = false; // buffering for over a second: the room waits for us
  bool _autoPaused = false; // the host paused because someone is loading
  List<String> _waitingFor = const [];
  bool _ownSubs = false; // a follower picked their own subtitles: the host's no longer apply
  bool _ownAudio = false; // a follower picked their own sound: the host's no longer applies
  String? _hostAudioFor; // the host's sound last put on here (each pick of theirs once)
  DateTime? _commandAt; // a follower with control just played, paused or seeked
  bool get _host => widget.party && WatchParty.canControl;
  bool get _follower => widget.party && !WatchParty.canControl;

  /// The title's own language, as TMDB writes it ('en'): the sources' country tags and the
  /// servers in your language (Settings > Playback) go by it.
  String? _ownLanguage;

  bool _immersive = false;

  void _enterImmersive() {
    if (widget.mini || widget.docked || widget.embedded || tvMenus) return;
    if (defaultTargetPlatform != TargetPlatform.android && defaultTargetPlatform != TargetPlatform.iOS) return;
    _immersive = true;
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
  }

  void _exitImmersive() {
    if (!_immersive) return;
    _immersive = false;
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _enterImmersive();
    _picture.attach();
    AppSettings.videoBrightness.addListener(_pictureBrightnessChanged);
    TitleFacts.language(widget.media).then((l) {
      if (!mounted || l == null) return;
      setState(() => _ownLanguage = l);
      _subsFollowSound();
    });
    if (!widget.mini) {
      ContentWarning.of(widget.media).then((w) {
        if (!mounted || w == null) return;
        _warning = w;
        if (_started) _showWarning();
      });
    }
    SubLog.line('==== player opened: ${widget.media.title}${widget.media.isTv ? ' (show)' : ''}');
    if (SubLog.enabled) unawaited(_player.setLogLevel('info').catchError((Object _) {}));
    _poke();
    _scheduleUpNext();
    if (widget.party) {
      WatchParty.playerOpen++;
      WatchParty.state.addListener(_partyChanged);
      // host: a heartbeat every 4 s; followers: drift checks every second
      _partyTimer = Timer.periodic(const Duration(seconds: 1), (_) => _partyTick());
      WidgetsBinding.instance.addPostFrameCallback((_) => _partyChanged());
      _subs.add(WatchParty.commands.listen(_onCommand));
    }
    _subs
      ..add(_player.streams.playing.listen((v) {
        if (_pipOk) unawaited(pz.Pip.setAutoReady(v && !widget.mini, width: _videoW > 0 ? _videoW : 16, height: _videoH > 0 ? _videoH : 9));
        if (mounted) setState(() => _playing = v);
        _updatePauseOverlayTimer(v);
        if (!v) {
          _saveProgress();
          WatchNext.flush();
          unawaited(SubtitleTts.stop());
        }
        if (v) _track(playing: true);
        if (v) _discord();
        _publishLanPresence();
        _partyReport();
      }))
      ..add(_player.streams.buffering.listen((v) {
        if (!mounted) return;
        setState(() => _buffering = v);
        // the film comes first: it has stopped to load while its sound was being listened to
        if (v && _earAtWork && _started && !_reopening && DateTime.now().difference(_seekAt) > const Duration(seconds: 3)) _earGivesWay();
        // the report card counts a stop to load again (a seek's own loading is not one)
        if (v && _reportFrame && !_reopening && DateTime.now().difference(_seekAt) > const Duration(seconds: 3)) _editReport((r) => r.withRebuffer());
        _swapTimer?.cancel();
        if (v && !widget.party && !_reopening && AppSettings.autoSourceSwap.value && _started && _playing) {
          final id = _loadId;
          _swapTimer = Timer(const Duration(seconds: 20), () {
            if (!mounted || id != _loadId || !_buffering || _reopening || !_playing) return;
            _autoSwapFromStall(id);
          });
        }
        if (!widget.party) return;
        _stallTimer?.cancel();
        if (v) {
          _stallTimer = Timer(const Duration(seconds: 1), () => _setStalled(true));
        } else {
          _partySteadyAt = DateTime.now();
          _partyJumpAt = null;
          _setStalled(false);
        }
      }))
      ..add(_player.streams.position.listen((p) {
        if (_reopening) return;
        p += _offsetDur;
        final d = _duration.value;
        if (p < Duration.zero) p = Duration.zero;
        if (d > Duration.zero && p > d) p = d;
        final target = _seekTarget;
        if (target != null) {
          // mpv reports the old spot for a moment after a seek; keep the bar on the target
          final landed = (p - target).abs() < const Duration(milliseconds: 1500);
          if (!landed && DateTime.now().difference(_seekAt) < const Duration(seconds: 15)) return;
          _seekTarget = null;
          _position.value = p; // land the bar right away
          _discord(); // (Discord's bar too)
        }
        final secs = p.inMilliseconds / 1000;
        _autoSync?.position(secs);
        _applySyncMap(secs);
        if (SubtitleTts.enabled.value && _started && _playing && !_buffering) {
          if (_cues.isNotEmpty) {
            final at = secs - _subOffset;
            final spoken = _cues.where((c) => c.start <= at && at < c.end).map((c) => c.text).join(' ');
            if (spoken.isNotEmpty) unawaited(SubtitleTts.speakCue(spoken));
          } else if (!_notMpv) {
            unawaited(_player.getProperty('sub-text').then((t) {
              if (t != null && t.trim().isNotEmpty && SubtitleTts.enabled.value && _playing) {
                unawaited(SubtitleTts.speakCue(t));
              }
            }).catchError((Object _) {}));
          } else if (_player.currentSubText.trim().isNotEmpty) {
            unawaited(SubtitleTts.speakCue(_player.currentSubText));
          }
        }
        if (_veil && !_buffering && mounted) setState(() => _veil = false);
        // mpv reports the position every frame; the bar only needs a few updates a second,
        // and each update rebuilds it
        if ((p - _position.value).abs() >= const Duration(milliseconds: 200)) _position.value = p;
        _checkUpNext(p);
        _checkSegment(p);
        if (DateTime.now().difference(_savedAt) > const Duration(seconds: 10)) _saveProgress();
        if (!_started && !_buffering && p > Duration.zero && mounted) {
          setState(() => _started = true);
          _discord();
          _showWarning();
          // (Streaming mode off: where it played from, for picking it up again)
          final pick = _pick;
          if (pick != null && !widget.party) LastSource.remember(widget.media, pick.stream, season: _ep?.season, episode: _ep?.number);
        }
      }))
      ..add(_player.streams.duration.listen((d) {
        if (!_reopening && d > Duration.zero) {
          _duration.value = d + _offsetDur;
          _checkDurationGuard(d + _offsetDur);
        }
      }))
      ..add(_player.videoSize.listen(_onVideoSize))
      ..add(_player.streams.completed.listen((done) {
        if (done && _loop && !widget.party) {
          _player.seek(Duration.zero);
          _player.play();
          return;
        }
        if (done && _sleepMinutes == -1) _sleepNow();
        // (the position stops moving at the end: mark finished automatically and offer Up next)
        _atEnd = done;
        if (done) {
          _markCurrentFinished();
          _checkUpNext(_position.value);
          if (!_loop && !widget.party && (_nextInfo == null || !_autoNext)) {
            _poke();
            if (AppSettings.returnToSourcesOnEnd.value &&
                !widget.embedded &&
                !widget.mini &&
                !_follower &&
                _sources.isNotEmpty &&
                mounted) {
              setState(() {
                _panel = _sync = _episodes = false;
                _sourcesOverlay = true;
              });
            }
          }
        }
      }))
      ..add(_player.streams.buffer.listen((b) => _buffered.value = b + _offsetDur))
      ..add(_player.streams.tracks.listen((t) {
        final audio = t.audio.where((a) => a.id != 'auto' && a.id != 'no').toList();
        if (mounted) setState(() => _audioTracks = audio);
        if (audio.isNotEmpty) _soundKnownFor = _loadId;
        _audioByLanguage(audio);
        _subsFollowSound();
        _scanTimer?.cancel();
        _scanTimer = Timer(const Duration(milliseconds: 300), _scanEmbedded);
        // after every load (a reopen for a seek, a quality or server switch), make sure the
        // subtitle you picked is the one showing
        // (on Media3 always: it turns a file's default track on by itself, also with subtitles off)
        if (_subPath != null || _embeddedSid != null || _media3) {
          _subCheckTimer?.cancel();
          _subCheckTimer = Timer(const Duration(milliseconds: 700), () => _checkSubs('tracks changed'));
        }
      }))
      ..add(_player.streams.track.listen((t) {
        if (!mounted) return;
        setState(() => _audioNow = t.audio);
        _subsFollowSound();
      }))
      ..add(_player.streams.log.listen(_mpvLog))
      ..add(_player.streams.log.listen(_watchForDroppedPart))
      ..add(_player.streams.log.listen(_watchForBusyServer))
      // (the report card: the first frame, and why it did not play)
      ..add(_player.streams.playbackRestart.listen((_) {
        // (a seek has landed: the next of a run of skips may go, and the picture is back)
        _veilTimer?.cancel();
        if (_veil && mounted) setState(() => _veil = false);
        _seekBurst.landed();
        _frozen.frame();
        _reportFirstFrame();
        _usenetFirstFrame();
      }))
      ..add(_player.streams.fileLoaded.listen((_) {
        unawaited(_applyShape(fresh: true));
        // (another file, as another quality can be: Automatic upscaling looks at it anew)
        _tuning?.cancel();
        _tuningFor = null;
      }))
      // (why it did not play: on the report card, and said on screen when it ended the video)
      // (a source of the same size, but HDR where the last was not, or the other way round)
      ..add(_player.streams.playbackRestart.listen((_) {
        _restarts++;
        unawaited(_applyPicture());
      }))
      ..add(_player.streams.fileLoadFailed.listen((_) => _gaveUp = true))
      ..add(_player.streams.error.listen(_onPlayerError))
      ..add(_player.secondaryLines.listen(_autoSyncHeard))
      ;
    if (_media3) {
      _subs
        // Media3 styles its subtitles once a video is open, and doesn't say when the picture's
        // size changes: both are done as each video starts showing
        ..add(_player.streams.fileLoaded.listen((_) => unawaited(_applySubtitleStyle())))
        ..add(_player.streams.playbackRestart.listen((_) => unawaited(_readVideoSize())))
        ..add(_player.streams.backendSwitched.listen((_) => _handedToMpv()));
      // Settings > Playback: a video Media3 can't play goes to mpv, or is said not to play
      unawaited(_player.setAllowMpvFallback(PlayerEngine.handOver));
    }
    if (!_notMpv) unawaited(_effects.keepShaders());
    // How far ahead it loads (Settings > Playback > Buffering): about three minutes unless it was
    // set otherwise. 4K runs ~16 Mbps (~360 MB for 3 min), held in memory.
    //
    // Not the byte limits on Android. mpv fills whatever it is allowed, and its Android core
    // sets its own limits from the device's memory class as it starts (32 to 100 MB ahead,
    // narrowed again when Android says memory is short). These two used to replace that with
    // 528 MB on every phone and TV, also on the mpv a Media3 player hands a video to. A
    // 15 Mbps film never gets there in three minutes; a 4K HDR or Dolby Vision remux at
    // 60 to 80 Mbps fills it in under a minute, on TVs with 2 GB in all, where Android then
    // takes the app or its decoder. Upstream never sends them.
    if (_media3) unawaited(_player.setProperty('exo-buffer-tier', PlayerBuffer.media3));
    for (final (k, v) in PlayerBuffer.now) {
      unawaited(_player.setProperty(k, v));
    }
    // mpv draws the subtitles; VyseTV's subtitle settings become its style
    unawaited(_applySubtitleStyle());
    for (final setting in _subtitleSettings) {
      setting.addListener(_subtitleStyleChanged);
    }
    // sound and picture settings (Audio and More tabs)
    unawaited(_applySound());
    unawaited(_applyPicture());
    for (final setting in _soundSettings) {
      setting.addListener(_soundChanged);
    }
    for (final setting in _pictureSettings) {
      setting.addListener(_pictureChanged);
    }
    _lanPartySub = LanWatchParty.instance.remoteSync.listen(_onLanPartySync);
    AppSettings.autoSyncSubtitles.addListener(_autoSyncSetting);
    pz.Pip.active.addListener(_pipChanged);
    pz.Pip.isSupported().then((ok) {
      if (mounted && ok && !widget.embedded) setState(() => _pipOk = true);
    });
    pz.ExternalPlayer.available().then((list) {
      if (mounted) setState(() => _externals = list);
    });
    FocusManager.instance.addListener(_onFocusChange);
    // start the player where the volume control says it is
    unawaited(_player.setVolume(_volume));
    if (_touch) {
      ScreenBrightness.instance.application.then<void>((b) => _brightness = b, onError: (Object _) {});
    }
    if (widget.initialSubDelay != null) _subOffset = widget.initialSubDelay!;
    if (widget.initialRate != null) {
      _speed = widget.initialRate!;
      unawaited(_player.setRate(_speed));
    }
    if (!widget.embedded && !widget.mini) {
      LanHandoffRouter.registerFullscreenPlayerCloser(_closeForHandoff);
      LanHandoffService.instance.attachActivePlayer(_handoffDelegate);
    }
    _openSideways();
    _loadAndPlay();
    // Opened from a plain Play button: fill in the episode's name and length.
    final ep = _ep;
    if (_store != null && ep != null && ep.name == null) {
      _store.season(ep.season).then((eps) {
        final hit = eps.where((x) => x.number == ep.number).firstOrNull;
        if (mounted && hit != null && _ep == ep) setState(() => _ep = hit.toPlayer());
      }, onError: (Object _) {});
    }
  }

  @override
  void didUpdateWidget(_PlayerView old) {
    super.didUpdateWidget(old);
    // the room just went full screen with it: Esc, space and the arrows work straight away
    if (widget.expanded && !old.expanded) _keys.requestFocus();
    // and back to the room's tile: with a D-pad, the ring is on the tile it came from
    if (!widget.expanded && old.expanded && widget.embedded && !widget.mini && DpadPicture.dpad && _keys.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _tile) _tileNode.requestFocus();
      });
    }
    // a watch party's room: sideways while its player fills the window, as you hold it on its tile
    if (widget.embedded && !widget.mini && old.expanded != widget.expanded) {
      if (widget.expanded) {
        _openSideways();
      } else {
        _letGoOfTurn();
      }
    }
    if (old.mini != widget.mini || old.docked != widget.docked) {
      unawaited(_applyShape());
      // (the app around the small window or docked pane goes back to how the phone is held, and
      // the player is sideways again when it's back in full screen)
      if (widget.mini || widget.docked) {
        _letGoOfTurn();
      } else {
        _openSideways();
      }
      // Android would shrink the whole app around a player that's already a small window
      if (_pipOk) unawaited(pz.Pip.setAutoReady(_playing && !widget.mini, width: _videoW > 0 ? _videoW : 16, height: _videoH > 0 ? _videoH : 9));
      // back from the small window or docked pane: the controls show, and the keys are the player's again
      if (!widget.mini) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _poke();
          if (!widget.embedded || widget.expanded) _keys.requestFocus();
        });
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppSettings.videoBrightness.removeListener(_pictureBrightnessChanged);
    _pauseOverlayTimer?.cancel();
    _warningTimer?.cancel();
    _tuning?.cancel();
    _subCheckTimer?.cancel();
    _audiosTimer?.cancel();
    _syncTimer?.cancel();
    _cancelHybrid();
    SubLog.line('==== player closed');
    _exitImmersive();
    _letGoOfTurn();
    // (kept after the page has gone: Settings shows the last playback's report card)
    if (_report.value case final r?) unawaited(PlaybackReport.keep(r.closed(_reportClock.elapsedMilliseconds)));
    for (final setting in _subtitleSettings) {
      setting.removeListener(_subtitleStyleChanged);
    }
    for (final setting in _soundSettings) {
      setting.removeListener(_soundChanged);
    }
    for (final setting in _pictureSettings) {
      setting.removeListener(_pictureChanged);
    }
    _lanPartySub?.cancel();
    AppSettings.autoSyncSubtitles.removeListener(_autoSyncSetting);
    unawaited(SubtitleTts.stop());
    pz.Pip.active.removeListener(_pipChanged);
    if (_pipOk) unawaited(pz.Pip.setAutoReady(false));
    // the desktop mini player is the app window itself: give it back its size
    if (pz.Pip.active.value) unawaited(pz.Pip.exit());
    _sleepTimer?.cancel();
    _tapSkipTimer?.cancel();
    _ear.stop();
    _checkTimer?.cancel();
    unawaited(_whisper?.then((w) => w?.close()));
    unawaited(_display.restore());
    _scanTimer?.cancel();
    _saveProgress();
    WatchNext.flush();
    if (widget.server case final s?) unawaited(s.close()); // tells the server, then its pages reload
    TrackerHub.playerClosed(this);
    _torrentTimer?.cancel();
    if (_torrent != null) unawaited(Torrents.release(_torrent!)); // stop downloading it
    _releaseUsenet(); // the engine lets the release go
    _hide?.cancel();
    _noteTimer?.cancel();
    _reopenTimer?.cancel();
    _veilTimer?.cancel();
    _seekBurst.cancel();
    _frozen.stop();
    // (for every player, not only one in a room: it was left running for 25 seconds after
    // the page had gone)
    _startTimer?.cancel();
    _swapTimer?.cancel();
    FocusManager.instance.removeListener(_onFocusChange);
    _picture.dispose();
    _thumbs?.dispose();
    _thumbs = null;
    _tileNode.dispose();
    _panelRegion.dispose();
    _syncRegion.dispose();
    _episodesRegion.dispose();
    _sourcesRegion.dispose();
    _lockTimer?.cancel();
    _hudTimer?.cancel();
    _timelineTimer?.cancel();
    _timelineSub?.cancel();
    _sharedTimer?.cancel();
    _sharedSub?.cancel();
    // give the screen its own brightness back
    if (_brightnessChanged) ScreenBrightness.instance.resetApplicationScreenBrightness().catchError((Object _) {});
    for (final s in _subs) {
      s.cancel();
    }
    if (_fullscreen && isDesktopNative) windowManager.setFullScreen(false);
    AudioFocus.release(this);
    if (widget.party) {
      WatchParty.playerOpen--;
      WatchParty.state.removeListener(_partyChanged);
      _partyTimer?.cancel();
      _partyDebounce?.cancel();
      _stallTimer?.cancel();
      // the host leaving pauses everyone where they are (unless the watch was just stopped)
      if (WatchParty.state.value != null) _partyReport(playing: false);
      if (_follower) WatchParty.wait(false); // nobody waits for a player that's closed
    }
    _player.dispose();
    if (!widget.embedded && !widget.mini) {
      LanHandoffRouter.unregisterFullscreenPlayerCloser(_closeForHandoff);
      LanHandoffService.instance.detachActivePlayer(_handoffDelegate);
    }
    PartyPresence.stopped();
    DiscordStatus.video.hide(this);
    _position.dispose();
    _duration.dispose();
    _fastTimer?.cancel();
    _buffered.dispose();
    super.dispose();
  }

  void _onVideoSize((int, int) s) {
    if (!mounted || (s.$1 == _videoW && s.$2 == _videoH)) return;
    final first = _videoW == 0 && s.$1 > 0;
    setState(() {
      _videoW = s.$1;
      _videoH = s.$2;
    });
    // ambient lighting needs the picture's shape; refresh matching needs it decoding
    if (s.$1 > 0) unawaited(_applyPicture());
    if (first) unawaited(_maybeMatchDisplay());
  }

  /// Media3: the picture's size, asked for once frames are showing.
  Future<void> _readVideoSize() async {
    try {
      final w = double.tryParse(await _player.getProperty('dwidth') ?? '')?.round() ?? 0;
      final h = double.tryParse(await _player.getProperty('dheight') ?? '')?.round() ?? 0;
      if (w > 0 && h > 0) _onVideoSize((w, h));
    } catch (_) {}
  }

  /// Media3 couldn't play this video and its plugin carried on with mpv, at the same spot. The
  /// tracks come again under mpv's own numbers, so a subtitle from inside the file is found
  /// again by what it is; and mpv seeks fMP4 streams by reopening them, as on the mpv engine.
  void _handedToMpv() {
    if (!mounted) return;
    final why = _player.handOver;
    SubLog.line('Media3 handed this video to mpv (${why?.kind ?? '?'}: ${why?.reason ?? ''})');
    // The report card keeps what Media3 knew of the video and what it gave it up for; the next
    // first frame is mpv's.
    final facts = _player.handOverFacts ?? const <String, Object?>{};
    _reportFrame = false;
    _editReport(
      (r) => r
          .withMedia3((facts['stats'] as Map?)?.cast<String, Object?>() ?? const {})
          .withHandOver(kind: why?.kind ?? 'error', reason: why?.reason ?? '', detail: facts['detail'] as String? ?? '', afterMs: facts['afterMs'] as int? ?? _reportClock.elapsedMilliseconds),
    );
    // (held a little longer than other notes: it is what a tester reads back to us)
    _switch(PlayerEngine.handOverNote(why), () {}, hold: const Duration(seconds: 5));
    // mpv starts on the file from nothing, so it gets the time any player gets to start one. The
    // clock used to run on from when Media3 opened it; on a slow host that left mpv a few
    // seconds, and the link was given up on while mpv was still opening it ("it says media3
    // can't play this one - using mpv, and then it skips to another source").
    final watched = _watched;
    if (watched != null && (_startTimer?.isActive ?? false)) _watchStart(watched.$1, watched.$2);
    final t = _activeSubTrack;
    if (t != null && _isBuiltIn(t.url)) {
      _embeddedSid = null;
      _rePick = (t.lang, t.release);
    }
    final url = _playUrl;
    if (_sources.isNotEmpty && _sources[_source].hls) {
      final src = _sources[_source];
      // Auto: Media3 was given the whole master, and its plugin carried on with mpv on it
      if (src.qualities.isEmpty && _variant == null && _variants.isNotEmpty && url == src.url) {
        unawaited(_narrowForMpv(src));
        return;
      }
      StreamProxy.instance.fragmentedStart(url, 0).then((start) {
        if (mounted && url == _playUrl && start != null) _fragmented = true;
      }, onError: (Object _) {});
    }
  }

  /// Media3 was playing a whole master (Auto) when it handed the video to mpv, and its plugin
  /// carried on with mpv on that master. mpv is never handed a master with several qualities
  /// (FFmpeg opens and probes every one of them, one after another, before it plays a frame: see
  /// [_playSource]), so it is opened again here, where the video is, on the quality it starts on
  /// on the mpv engine ([_mpvStart]), from the master narrowed to that one.
  Future<void> _narrowForMpv(StreamSource src) async {
    // (a size you chose is kept; "Best there is" starts where mpv starts by itself: this is
    // the way out for a video Media3 could not play, not the place to ask the most of the device)
    final pick = (AppSettings.preferredQuality.value == 'best' ? null : _preferredPick(_variants)) ?? _mpvStart(_variants);
    final at = _position.value;
    final url = StreamProxy.narrow(src.url, _variants[pick].url);
    setState(() => _variant = pick);
    _playUrl = url;
    final proxy = StreamProxy.instance;
    final frag = await proxy.fragmentedStart(url, 0).then((s) => s != null, onError: (Object _) => false);
    final tl = frag ? await proxy.timeline(url).catchError((Object _) => null) : null;
    if (!mounted || url != _playUrl || src != _sources[_source]) return;
    _timeline = tl;
    _fragmented = frag && tl == null;
    _holdAt(at);
    final watched = _watched;
    final watching = watched != null && (_startTimer?.isActive ?? false);
    final reopen = _reopenAt(at);
    // (the reopen is the newest load from here, numbered as it starts: the start-up watch goes
    // on with it)
    if (watching) _watchStart(watched.$1, _openSeq);
    await reopen;
  }

  (String, String)? _rePick; // a built-in subtitle to find again after Media3 handed over to mpv

  int _loadId = 0;
  final _subCache = <String, String>{};

  // fMP4 servers can't be seeked by mpv; they reopen a playlist trimmed at the target instead,
  // and everything mpv reports is shifted by where that playlist starts.
  bool _fragmented = false;

  /// Media3 seeks every kind of HLS stream itself, so nothing is trimmed or reopened for it
  /// (until it hands a video to mpv: [_handedToMpv]). An LG TV's player does too.
  bool get _nativeHlsSeek => _notMpv && !_player.mpvCore;
  String? _timeline; // fMP4 played as a segment timeline (StreamProxy.timeline): seeks natively
  double _offset = 0;
  // Opens of the same video at another spot still on their way. Counted, not a flag: a run of
  // skips on an fMP4 stream could start a reopen while the one before was still opening, and the
  // first to finish cleared the flag for both (the bar and the black veil then went by a file
  // that was being replaced).
  int _reopens = 0;
  bool get _reopening => _reopens > 0;
  bool _veil = false; // black over the video while a reopen swaps streams, so it doesn't flicker
  Timer? _reopenTimer;
  Duration get _offsetDur => Duration(milliseconds: (_offset * 1000).round());

  Duration? _seekTarget; // where the bar stays until the player catches up
  DateTime _seekAt = DateTime.now();

  void _holdAt(Duration t) {
    _seekTarget = t;
    _seekAt = DateTime.now();
    _position.value = t;
  }

  /// Timestamp to resume from when switching or retrying a source: prefers the explicit
  /// [candidate], then live playback position, then the session's last resume point, and finally
  /// saved WatchProgress for the same episode.
  Duration? _resumeTimestamp({Duration? candidate}) {
    if (candidate != null && candidate > const Duration(seconds: 5)) return candidate;
    final pos = _position.value;
    if (pos > const Duration(seconds: 5)) return pos;
    final r = _resumeAt;
    if (r != null && r > const Duration(seconds: 5)) return r;
    final ep = _ep;
    final saved = widget.server != null ? null : WatchProgress.find(widget.media);
    if (saved != null &&
        saved.season == ep?.season &&
        saved.episode == ep?.number &&
        saved.fraction < WatchProgress.finishedAt &&
        saved.position > const Duration(seconds: 5)) {
      return saved.position;
    }
    return null;
  }

  /// Seeking from the controls, keys or panels. In a watch party, the host or a member the owner
  /// gave control (the host's player does it for everyone).
  StreamSubscription<LanWatchState>? _lanPartySub;
  bool _applyingLanParty = false;

  void _lanPartyPublish({Duration? position, bool? playing}) {
    if (_applyingLanParty) return;
    final room = LanWatchParty.instance.current.value;
    if (room == null || !LanWatchParty.instance.canControl) return;
    final w = room.watch;
    if (w != null && w.media.key != widget.media.key) return;
    unawaited(LanWatchParty.instance.broadcastWatch(LanWatchState(
      mediaJson: LanWatchState.mediaToJson(widget.media),
      season: _ep?.season,
      episode: _ep?.number,
      episodeName: _ep?.name,
      positionSec: (position ?? _position.value).inMilliseconds / 1000.0,
      playing: playing ?? _playing,
      rate: _speed,
      subDelay: _subOffset,
    )));
  }

  void _onLanPartySync(LanWatchState w) {
    if (!mounted || w.media.key != widget.media.key) return;
    if (_ep?.season != w.season || _ep?.number != w.episode) return;
    _applyingLanParty = true;
    try {
      final wantSec = w.expectedPositionSeconds();
      final curSec = _position.value.inMilliseconds / 1000.0;
      if ((wantSec - curSec).abs() > 2.2) {
        _seekTo(Duration(milliseconds: (wantSec * 1000).round()));
      }
      if (w.playing != _playing) {
        w.playing ? _player.play() : _player.pause();
      }
    } finally {
      _applyingLanParty = false;
    }
  }

  void _seek(Duration to) {
    if (_follower) {
      if (!WatchParty.canCommand) return _hostOnly();
      _commandAt = DateTime.now();
      _seekTo(to);
      _sendCommand('seek', position: to.inMilliseconds / 1000);
      return;
    }
    _seekTo(to);
    _partyReport(position: to);
    _lanPartyPublish(position: to);
  }

  /// The bar goes to [to] at once; the engine gets it through [_seekBurst]: at once when nothing
  /// is moving, and from a run of skips (taps, a held key) only where the run ended.
  void _seekTo(Duration to) {
    final end = _duration.value;
    if (end <= Duration.zero || _sources.isEmpty) return;
    final cap = end > const Duration(seconds: 5) ? end - const Duration(seconds: 2) : end;
    final t = to < Duration.zero ? Duration.zero : (to > cap ? cap : to);
    if (_started) {
      _resumeAt = t > const Duration(seconds: 5) ? t : null;
    }
    _holdAt(t);
    _poke();
    _seekBurst.request(t);
  }

  // A run of skips reaches the engine as one seek in flight, the newest target winning; and a
  // picture a seek left stuck is brought back (see seek_burst.dart).
  late final _seekBurst = SeekBurst(_engineSeek);
  late final _frozen = FrozenPictureWatch(stuckNow: _pictureStuck, reseek: _engineSeek, reopen: (at) => unawaited(_reopenHere(at)));

  /// One seek, handed to the engine.
  void _engineSeek(Duration t) {
    if (!mounted || _sources.isEmpty) return;
    _frozen.sent(t);
    // (the relay carries on no piece the player asked for before this: it has moved on)
    StreamProxy.instance.seeked();
    if (_subPath != null || _embeddedSid != null) SubLog.line('SEEK to ${_secs(t)} (${_fragmented ? 'fMP4: may reopen' : 'plain seek'}) offset=$_offset');
    if (!_fragmented) {
      _player.seek(t);
      return;
    }
    _reopenTimer?.cancel();
    final seq = ++_seekSeq;
    _cached(t).then((hit) {
      if (!mounted || seq != _seekSeq) return;
      // already downloaded: mpv jumps inside its cache, no reopen and no black screen
      if (hit) {
        SubLog.line('  in cache: seek without reopening');
        _player.seek(t - _offsetDur);
        return;
      }
      // held arrow keys and quick clicks settle into one reopen
      _reopenTimer = Timer(const Duration(milliseconds: 220), () => _reopenAt(t));
    });
  }

  int _seekSeq = 0;

  /// Whether [t] sits in the stretch mpv has cached around the playhead (up to ~3 min ahead,
  /// some behind). Seeking there never touches the network, so fMP4 streams don't need a reopen.
  Future<bool> _cached(Duration t) async {
    final mpv = _player;
    if (_reopening) return false;
    try {
      final state = json.decode(await mpv.getProperty('demuxer-cache-state') ?? '');
      final now = double.parse(await mpv.getProperty('time-pos') ?? '');
      final at = t.inMilliseconds / 1000 - _offset;
      for (final r in (state['seekable-ranges'] as List? ?? const [])) {
        final start = (r['start'] as num).toDouble();
        final end = (r['end'] as num).toDouble();
        // the range the playhead is in, with a margin so mpv never falls back to a real seek
        if (now >= start && now <= end + 1 && at >= start + .5 && at <= end - 2) return true;
      }
    } catch (_) {}
    return false;
  }

  Future<void> _reopenAt(Duration t) async {
    final src = _sources[_source];
    final from = _playUrl;
    final secs = t.inMilliseconds / 1000;
    final id = _loadId;
    final seq = ++_openSeq;
    final proxy = StreamProxy.instance;
    var counted = false;
    try {
      final frag = _fragmented;
      final tl = _timeline;
      final start = frag ? await proxy.fragmentedStart(from, secs) ?? 0 : 0.0;
      final url = tl ?? (frag ? await proxy.wrap(from, from: secs) : await proxy.wrap(from));
      if (!mounted || id != _loadId || seq != _openSeq || src != _sources[_source] || from != _playUrl) return;
      final play = _playing;
      _reopens++;
      counted = true;
      setState(() => _veil = true);
      SubLog.line('REOPEN at ${secs.toStringAsFixed(2)}s: playlist starts at ${start.toStringAsFixed(3)}s (was offset $_offset)${tl != null ? ' timeline' : ''}');
      _offset = start;
      await _prepOpen();
      // the trimmed playlist begins at its segment's start; a short seek inside it lands exactly
      final into = Duration(milliseconds: ((secs - start) * 1000).round());
      await _open(pz.Media(url, start: frag ? (into > const Duration(milliseconds: 200) ? into : null) : t), play: play);
      _veilTimer?.cancel();
      _veilTimer = Timer(const Duration(milliseconds: 2500), () {
        if (mounted && _veil && seq == _openSeq) setState(() => _veil = false);
      });
      if (tl != null) _watchTimeline(tl, seq);
    } catch (_) {
      if (mounted) setState(() => _veil = false);
    } finally {
      if (counted) _reopens--;
    }
  }

  /// Whether, for a seek to [to], the picture looks stuck at this moment: playing, not loading,
  /// the clock not gone on past the spot, and the video waiting in the buffer past it, so what is
  /// missing is the decoder's output ([_frozen] counts these moments). (Media3 says it is loading
  /// until its first frame there, so on Media3 its own watchdogs see to it: the frame watchdog and
  /// the buffering-stall one, which opens it again where it is.)
  bool _pictureStuck(Duration to) {
    if (!mounted || !_started || _reopening || !_playing || _buffering || _sources.isEmpty) return false;
    final at = _player.state.position + _offsetDur;
    if (at > to + const Duration(milliseconds: 1500)) return false;
    return _buffered.value >= to + const Duration(seconds: 2);
  }

  /// Opens what is playing again at [at], for a picture a seek left stuck that a second seek did
  /// not bring back: a new decoder. (Media3: prepared again at that spot.) An fMP4 stream on mpv
  /// is reopened as for a far seek.
  Future<void> _reopenHere(Duration at) async {
    final m = _lastOpened;
    if (!mounted || _sources.isEmpty || m == null) return;
    SubLog.line('the picture did not come back after a seek: opening it again at ${_secs(at)}');
    if (_fragmented || _timeline != null) return _reopenAt(at);
    _holdAt(at);
    _reopens++;
    try {
      await _prepOpen();
      await _open(m.copyWith(start: at));
    } catch (_) {
    } finally {
      _reopens--;
    }
  }

  /// If mpv can't play the segment timeline (no length after a while, or an error before it
  /// starts), go back to reopening trimmed playlists.
  void _watchTimeline(String tl, int seq) {
    _timelineTimer?.cancel();
    _timelineSub?.cancel();
    void check() {
      _timelineTimer?.cancel();
      _timelineTimer = null;
      _timelineSub?.cancel();
      _timelineSub = null;
      if (!mounted || seq != _openSeq || _timeline != tl || _player.state.duration > Duration.zero) return;
      _timeline = null;
      _fragmented = true;
      _reopenAt(_position.value);
    }
    _timelineTimer = Timer(const Duration(seconds: 12), check);
    _timelineSub = _player.streams.error.listen((_) => check());
  }

  int _openSeq = 0; // the newest load; an older one that finishes late is ignored
  String? _subPath; // the subtitle in use, as a file mpv loads with every open

  /// Hands mpv the subtitle file and its timing before a load, so the right line is up from
  /// the first frame instead of being added once the stream is already playing.
  Future<void> _prepOpen() async {
    final mpv = _player;
    if (_subPath != null || _embeddedSid != null) {
      SubLog.line('PREP open: sub-delay=${(_subOffset - _offset).toStringAsFixed(3)} file=${_subPath == null ? '-' : _subPath!.split(Platform.pathSeparator).last} built-in=${_embeddedSid ?? '-'}');
    }
    await mpv.setProperty('sub-delay', (_subOffset - _offset).toStringAsFixed(3));
    if (_notMpv) return; // the file goes in with the video itself: see _open
    await _mpvBrightness();
    final path = _subPath;
    if (path == null) {
      await mpv.command(['change-list', 'sub-files', 'clr', '']);
    } else {
      await mpv.setProperty('sub-files', path);
    }
    // mpv only switches an external file on by itself when its language is a wanted one
    final lang = path == null ? null : RegExp(r'\.([a-z]{2,3})\.\w+$').firstMatch(path)?[1];
    if (lang != null) await mpv.setProperty('slang', lang);
    await mpv.setProperty('sid', _subPath != null ? 'auto' : (_embeddedSid ?? 'no'));
  }

  /// Shows the content warning for 7 seconds, once for the film and once for each episode.
  void _showWarning() {
    final ep = _ep;
    final key = ep == null ? '' : '${ep.season}/${ep.number}';
    if (_warning == null || !AppSettings.contentWarning.value || widget.mini || widget.embedded || _warnedFor == key) return;
    _warnedFor = key;
    setState(() => _warningUp = true);
    _pauseOverlayTimer?.cancel();
    _warningTimer?.cancel();
    _warningTimer = Timer(const Duration(seconds: 7), () {
      if (mounted) setState(() => _warningUp = false);
    });
  }

  // ── Brightness (Settings > Playback > Player, or [ ] \ in the player) ──

  /// The picture's brightness in percent: 100 is as it comes.
  int get _pictureBrightness => AppSettings.videoBrightness.value.clamp(50, 200);

  void _pictureBrightnessChanged() {
    if (!mounted) return;
    if (_notMpv) {
      setState(() {}); // (the dimming over the picture)
    } else {
      unawaited(_mpvBrightness());
    }
  }

  /// mpv draws it itself, on the GPU: mostly gamma, so black bars stay black, and a little
  /// brightness when dimming.
  Future<void> _mpvBrightness() async {
    final b = _pictureBrightness;
    final gamma = ((b - 100) * .5).round().clamp(-50, 50);
    final bright = b < 100 ? ((b - 100) * .2).round() : 0;
    try {
      await _player.setProperty('gamma', '$gamma');
      await _player.setProperty('brightness', '$bright');
    } catch (_) {}
  }

  /// [ dimmer, ] brighter (10% a press, 50% to 200%), \ back to as it comes.
  void _stepBrightness(int by) {
    final b = by == 0 ? 100 : (_pictureBrightness + by).clamp(50, 200);
    AppSettings.videoBrightness.set(b);
    final note = b == 100
        ? tr('Brightness: as it comes')
        : (_notMpv && b > 100 ? tr('Brighter needs the mpv player (Settings > Playback)') : tr('Brightness {b}%', {'b': b}));
    _switch(note, () {});
  }

  void _toggleLoop() {
    setState(() => _loop = !_loop);
    if (!_notMpv) {
      unawaited(_player.setProperty('loop-file', _loop ? 'inf' : 'no').catchError((Object _) {}));
    }
    _switch(_loop ? 'Loop: On' : 'Loop: Off', () {});
  }

  void _skip85() {
    if (_follower) return _hostOnly();
    final target = _position.value + const Duration(seconds: 85);
    final dur = _duration.value;
    _seek(dur > Duration.zero && target > dur ? dur : target);
    _switch('Skipped +85s', () {});
  }
  Future<void> _takeSnapshot() async {
    if (_notMpv) return;
    try {
      final dir = Directory('${Directory.systemTemp.path}${Platform.pathSeparator}vyse_snapshots');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final name = 'vyse_${DateTime.now().millisecondsSinceEpoch}.png';
      final path = '${dir.path}${Platform.pathSeparator}$name';
      await _player.command(['screenshot-to-file', path, 'subtitles']);
      if (!mounted) return;
      showToast(context, Text(tr('Saved snapshot: {name}', {'name': name}), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.camera_alt_rounded);
    } catch (_) {
      if (!mounted) return;
      showToast(context, Text(tr('Snapshot failed on this video output'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
    }
  }

  bool _externalLaunched = false;

  Future<bool> _tryPreferredExternal(pz.Media m) async {
    final list = _externals.isNotEmpty ? _externals : await pz.ExternalPlayer.available();
    if (list.isEmpty) return false;
    final want = AppSettings.externalPlayerName.value.trim().toLowerCase();
    final chosen = want.isEmpty
        ? list.first
        : (list.where((p) => p.name.toLowerCase() == want).firstOrNull ?? list.first);
    final ep = _ep;
    final title = ep == null ? widget.media.shown : '${widget.media.shown} · ${ep.code}';
    final err = await chosen.open(m.uri, start: m.start ?? Duration.zero, title: title, headers: m.headers ?? const {});
    if (!mounted) return err == null;
    if (err == null) {
      _externalLaunched = true;
      showToast(context, Text(tr('Playing in {name} · VyseTV paused', {'name': chosen.name}), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.open_in_new_rounded);
      return true;
    }
    showToast(context, ownText(err, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
    return false;
  }

  /// Opens [m]. Media3 and an LG TV's player take the subtitle file in use along with the video
  /// (mpv was told in [_prepOpen]), and put it on.
  Future<void> _open(pz.Media m, {bool play = true}) async {
    final proxied = await PngHlsProxy.instance.rewriteIfNeeded(m.uri, headers: m.headers);
    if (proxied != m.uri) m = pz.Media(proxied, start: m.start, headers: m.headers);
    _lastOpened = m;
    if (play && AppSettings.preferExternalPlayer.value && !widget.party && !widget.embedded && !widget.mini && !_externalLaunched) {
      if (await _tryPreferredExternal(m)) {
        play = false;
      }
    }
    // (Media3: whether there is a smaller quality to go to, should this picture be too big for
    // the device's decoder: see _stepDown)
    if (_media3) await _player.setProperty('vyse-lower-quality', _stepDownTarget() != null ? 'yes' : 'no');
    if (!_notMpv) return _player.open(m, play: play);
    final path = _subPath;
    await _player.open(m, play: play, externalSubtitles: path == null ? null : [_subFile(path)]);
    // a file picked while this open was on its way reached the player before the video did,
    // and went with the one before it: hand it over again
    final now = _subPath;
    if (now != null && now != path && mounted) {
      await _player.addSubtitleFile(Uri.file(now).toString(), title: _activeSubTrack?.language, language: _activeSubTrack?.lang);
    }
  }

  /// A subtitle file of ours, the way Media3 is handed one.
  pz.SubtitleTrack _subFile(String path) => pz.SubtitleTrack.uri(
    Uri.file(path).toString(),
    title: _activeSubTrack?.language,
    language: RegExp(r'\.([a-z]{2,3})\.\w+$').firstMatch(path)?[1],
    isDefault: true,
  );

  /// A subtitle track inside the video file, as the list names it: `mpv-sid:3` (mpv's number
  /// for it), `exo-sid:3_0` (Media3's) or `lgs-sid:tv:0` (an LG TV's). All three are as long:
  /// what follows the first eight characters is the engine's own id.
  static bool _isBuiltIn(String url) => url.startsWith('mpv-sid:') || url.startsWith('exo-sid:') || url.startsWith('lgs-sid:');

  /// It came with the video: a track inside its file, or a subtitle file in its torrent. Made for
  /// this very video, so it is in time as it is and the automatic sync never touches it.
  static bool _cameWithVideo(sub.SubtitleTrack? t) => t != null && (t.provider == 'Built in' || _isBuiltIn(t.url));
  String get _sidPrefix => _tvPlayer ? 'lgs-sid:' : (_media3 ? 'exo-sid:' : 'mpv-sid:');

  /// The subtitle file the video engine is handed. [opening]: with the opening line in its
  /// first ten seconds (data/subtitles/opening_line.dart); only this copy has it, and no other
  /// line of it is moved. Not the second subtitle of two: one opening line is enough.
  Future<String> _writeSub(sub.SubtitleTrack track, String content, {bool opening = true}) async {
    final dir = Directory('${Directory.systemTemp.path}${Platform.pathSeparator}vyse_subs');
    await dir.create(recursive: true);
    final ext = content.trimLeft().startsWith('WEBVTT') ? 'vtt' : (content.contains('[Script Info]') ? 'ass' : 'srt');
    final lang = track.lang.split('-').first.toLowerCase().replaceAll(RegExp('[^a-z]'), '');
    final file = File('${dir.path}${Platform.pathSeparator}${track.url.hashCode.toUnsigned(32)}${lang.length >= 2 && lang.length <= 3 ? '.$lang' : ''}${opening ? '' : '.2'}.$ext');
    // Preserve clean user subtitles without injecting third-party promo opening text.
    await file.writeAsString(content);
    return file.path;
  }

  Future<void> _pickQuality(int? i, {String? note}) async {
    if (i == _variant || _sources.isEmpty) return;
    final src = _sources[_source];
    final at = _position.value;
    _switch(note ?? (i == null ? tr('Picking quality') : tr('Switching to {label}', {'label': _variants[i].label})), () => _variant = i,
        hold: note == null ? const Duration(milliseconds: 2400) : const Duration(seconds: 5));
    // (Auto on mpv: the highest quality, as mpv took from a whole master, but opened by itself:
    // mpv is never given a master with several qualities, see _playSource)
    _playUrl = i != null
        ? _variants[i].url
        : (src.hls && !_nativeHlsSeek && _variants.isNotEmpty ? StreamProxy.narrow(src.url, _highest.url) : src.url);
    if (!src.hls && !(!_notMpv && _isDashUrl(_playUrl))) {
      // otra: plain video files (addon links, some anime servers) or native Media3/TV DASH
      _playUrl = i != null ? _variants[i].url : src.url;
      // another file of the same episode: open it where we are
      _holdAt(at);
      await _prepOpen();
      await _open(pz.Media(_playUrl, headers: src.headers, start: at), play: _playing);
      return;
    }
    final url = _playUrl;
    final frag = !_nativeHlsSeek && await StreamProxy.instance.fragmentedStart(url, 0).then((s) => s != null, onError: (Object _) => false);
    final tl = frag ? await StreamProxy.instance.timeline(url).catchError((Object _) => null) : null;
    if (!mounted || url != _playUrl) return;
    _timeline = tl;
    _fragmented = frag && tl == null;
    _holdAt(at);
    await _reopenAt(at);
  }

  void _pickSource(int i, {Duration? at}) {
    if (i == _source) return;
    final resume = _resumeTimestamp(candidate: at);
    if (resume != null) _resumeAt = resume;
    _switch(tr('Switching to {server}', {'server': _sources[i].server}), () => _source = i);
    _playSource(_sources[i], at: resume);
    if (widget.anime != null) _useAnimeExtras(_sources[i], _loadId); // skip times from this stream, subs from all
  }

  /// The sound picked in the Audio menu while watching, by its name; it comes before Settings >
  /// Playback > Audio language for the rest of this sitting.
  String? _audioWanted;
  int _audioSetFor = -1; // the load whose sound was already put on the language wanted

  /// Puts the sound on the language wanted ([_audioWanted], or Settings > Playback > Audio
  /// language) once a load's tracks are known, when the video has it and isn't on it already.
  void _audioByLanguage(List<pz.AudioTrack> audio) {
    final host = _follower && !_ownAudio ? WatchParty.state.value?.audio : null;
    final want = host ?? _audioWanted ?? AppSettings.audioLanguage.value;
    if (want.isEmpty || audio.length < 2 || _audioSetFor == _openSeq) return;
    final seq = _openSeq;
    final match = audio.where((t) => _audioName(t) == want).firstOrNull ??
        audio.where((t) => (t.title ?? '').toLowerCase().contains(want.toLowerCase())).firstOrNull;
    if (match == null) return;
    _audioSetFor = seq;
    // (after the track the file starts on is reported, so the change isn't undone by it)
    Timer(const Duration(milliseconds: 250), () {
      if (!mounted || seq != _openSeq || _audioNow?.id == match.id) return;
      unawaited(_player.selectAudioTrack(match).catchError((Object _) {}));
    });
  }

  String _audioName(pz.AudioTrack t) {
    final lang = t.language;
    if (lang != null && lang.isNotEmpty && lang != 'und') return sub.languageName(lang);
    final title = t.title;
    if (title != null && title.isNotEmpty) return title;
    // one unnamed track, on a link whose source says what language it's in: that's the language
    // ('English sub' says the subtitles, not the sound)
    final said = _films ? _playingLink?.audio : null;
    if (said != null && _audioTracks.length == 1 && audioLabel(said) == said) return said;
    return 'Track ${t.id}';
  }

  /// [_audioName] for the screen (the name itself is compared, and sent to the room).
  String _audioShown(pz.AudioTrack t) {
    final name = _audioName(t);
    return name == 'Track ${t.id}' ? tr('Track {id}', {'id': t.id}) : tr(name);
  }

  String _audioInfo(pz.AudioTrack t, {required bool single}) {
    final ch = t.channels;
    return [
      if (t.title != null && t.title!.isNotEmpty && t.title != _audioName(t)) t.title!,
      switch (ch) { 1 => trAs('Mono (sound)', 'Mono'), 2 => tr('Stereo'), 6 => '5.1', 8 => '7.1', null => null, _ => trn(ch, '{n} channels', '{n} channels') },
      if (t.codec != null && t.codec!.isNotEmpty) t.codec!.toUpperCase(),
      if (single) tr('the only audio on this server'),
    ].whereType<String>().join(' · ');
  }

  /// The quality playing: the picture's own size once it is showing (a server's label can
  /// promise more than it sends: a 1080p film was marked 4K, 2026-12-10), the server's labels
  /// until then.
  String get _nowQuality {
    if (_videoW > 0) return qualityLabel(_videoW, _videoH);
    final v = _variant;
    if (v != null && v < _variants.length) return _variants[v].label;
    if (_variants.isNotEmpty) return _variants.first.label; // Auto: mpv takes the best stream
    return _sources.isEmpty ? '' : _sources[_source].quality;
  }

  /// A master playlist offers "Auto"; separate per-quality streams don't.
  bool get _hasAuto => _sources.isNotEmpty && _sources[_source].qualities.isEmpty && _variants.length > 1;

  /// The highest quality: the first, unless this device's decoders may not take it.
  StreamVariant get _highest => _variants.firstWhere((v) => !v.decoderDoubt, orElse: () => _variants.first);

  /// The quality Settings > Playback > Preferred quality asks for among [variants]: Best there is
  /// (the tallest, or the highest bitrate when no sizes are given), or a height (that, or the
  /// tallest below it; none below: the smallest). Null: Automatic, or nothing to choose from.
  static int? _preferredPick(List<StreamVariant> variants) {
    final want = AppSettings.preferredQuality.value;
    if (want == 'auto' || variants.length < 2) return null;
    final sized = [for (var i = 0; i < variants.length; i++) if (variants[i].lines > 0) i];
    if (want == 'best') {
      if (sized.isEmpty) {
        var top = 0;
        for (var i = 1; i < variants.length; i++) {
          if (variants[i].bandwidth > variants[top].bandwidth) top = i;
        }
        return top;
      }
      return sized.reduce((a, b) => variants[b].lines > variants[a].lines || (variants[b].lines == variants[a].lines && variants[b].bandwidth > variants[a].bandwidth) ? b : a);
    }
    final h = int.tryParse(want);
    if (h == null || sized.isEmpty) return null;
    int? best, smallest;
    for (final i in sized) {
      final l = variants[i].lines;
      // (a 1920x800 film is "1080p": its width says so, see StreamVariant.lines)
      if (l <= h && (best == null || l > variants[best].lines)) best = i;
      if (smallest == null || l < variants[smallest].lines) smallest = i;
    }
    return best ?? smallest;
  }

  /// Where mpv starts on a master that has no 1080p (it is never given the whole master): the
  /// best at or below 1080p, else the smallest; a master that gives no sizes, its highest
  /// bitrate (what mpv took from the whole master).
  static int _mpvStart(List<StreamVariant> variants) {
    int? best, smallest;
    for (var i = 0; i < variants.length; i++) {
      final l = variants[i].lines;
      if (l <= 0) continue;
      if (l <= 1080 && (best == null || l > variants[best].lines)) best = i;
      if (smallest == null || l < variants[smallest].lines) smallest = i;
    }
    if (best != null) return best;
    if (smallest != null) return smallest;
    var top = 0;
    for (var i = 1; i < variants.length; i++) {
      if (variants[i].bandwidth > variants[top].bandwidth) top = i;
    }
    return top;
  }

  /// The quality to go to when the one playing is too big for this device's decoder: the best at
  /// or below 1080p, else the next smaller one. [failedLines]: how tall the refused picture was,
  /// when known (Auto). Null when there is nothing smaller, or the quality playing is no bigger
  /// than 1080p.
  int? _stepDownTarget({int? failedLines}) {
    if (_variants.length < 2) return null;
    final v = _variant;
    final now = failedLines != null && failedLines > 0 ? failedLines : (v != null && v < _variants.length ? _variants[v].lines : 0);
    // (Auto, or a size not said: anything up to 1080p is smaller than what was refused)
    final top = now > 0 ? now : 100000;
    if (top <= 1080) return null;
    int? best, next;
    for (var i = 0; i < _variants.length; i++) {
      final l = _variants[i].lines;
      if (l <= 0 || l >= top || i == v) continue;
      if (l <= 1080 && (best == null || l > _variants[best].lines)) best = i;
      if (next == null || l > _variants[next].lines) next = i;
    }
    return best ?? next;
  }

  /// Media3 said the picture is too big for this device's decoder (pz.PlayerError.videoTooBig):
  /// the next smaller quality is opened at the same spot, with a line saying so, and the report
  /// card keeps what the decoder said. False when there is nothing smaller to go to.
  bool _stepDown(pz.PlayerError e) {
    if (_sources.isEmpty || _source >= _sources.length) return false;
    final m = RegExp(r'(\d+)×(\d+)').firstMatch(e.message);
    final failed = m == null ? null : StreamVariant.linesOf(qualityLabel(int.parse(m[1]!), int.parse(m[2]!)));
    final to = _stepDownTarget(failedLines: failed);
    if (to == null) return false;
    final v = _variant;
    final from = v != null && v < _variants.length ? _variants[v].label : (m == null ? tr('this quality') : qualityLabel(int.parse(m[1]!), int.parse(m[2]!)));
    final label = _variants[to].label;
    final src = _sources[_source];
    _gaveUp = false;
    SubLog.line('Media3: $from is too big for this device\'s decoder, stepping down to $label (${PlaybackReport.scrub(e.message)})');
    unawaited(() async {
      // what the decoder said of the picture it refused, before the smaller one replaces it
      Map<String, dynamic> stats = const {};
      try {
        stats = await _player.getStats();
      } catch (_) {}
      if (!mounted || _sources.isEmpty || _sources[_source] != src) return;
      final said = [
        PlaybackReport.scrub(e.message),
        if (stats['videoTrackSupport'] is String) stats['videoTrackSupport'] as String,
        if (stats['videoDecoderLimit'] is String) stats['videoDecoderLimit'] as String,
      ].join('\n');
      _editReport((r) => r.withStepDown(from: from, to: label, why: said));
      await _pickQuality(to, note: tr("This TV can't decode {from} here · playing {label}", {'from': from, 'label': label}));
      if (mounted && !_started && _sources.isNotEmpty && _sources[_source] == src) _watchStart(src, _openSeq);
    }());
    return true;
  }

  /// Subtitle files are timed from the start of the film; mpv's clock starts at [_offset].
  /// mpv draws subtitles itself: full ASS/SSA styling via libass, and on Android's hardware
  /// path its own subtitle plane (Media3 draws its own too). An LG TV's player draws none for a
  /// subtitle file: there the lines come out of the engine as text and the app draws them
  /// (caption_overlay.dart).
  late final bool _mpvSubtitles = !_tvPlayer;

  static List<Listenable> get _subtitleSettings => SubtitleStyle.settings;

  void _subtitleStyleChanged() => unawaited(_applySubtitleStyle());

  /// VyseTV's subtitle settings as mpv's style for plain-text subtitles (SRT, VTT). Styled ASS keeps
  /// its own look (mpv's default sub-ass-override=scale only scales it).
  Future<void> _applySubtitleStyle() async {
    // (drawn by the app from the settings as they stand: caption_overlay.dart listens itself)
    if (!_mpvSubtitles) return;
    // font, colours, outline, shadow, box, placement, styled-subtitle policy (Settings > Subtitles)
    await SubtitleStyle.apply(_player);
    // apply() put sub-pos back to its resting place: let the next frame lift it again if needed
    _subPos = -1;
    if (mounted) setState(() {});
  }

  /// Where mpv puts the subtitles (`sub-pos`, % of the height). They stay where they are when the
  /// controls show (they used to lift above them; the user preferred them still).
  double _subPos = 100;

  void _syncSubPos(double pos) {
    final p = pos.clamp(0.0, 100.0).roundToDouble();
    if (p == _subPos) return;
    _subPos = p;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _subPos != p) return;
      _player.setProperty('sub-pos', p.toStringAsFixed(0)).catchError((Object _) {});
    });
  }

  // ── sound (Audio tab) ──

  static final List<Listenable> _soundSettings = [
    AppSettings.audioDelayMs,
    AppSettings.audioPassthrough,
    AppSettings.audioChannels,
    AppSettings.volumeLevelling,
    AppSettings.hdrOutput,
  ];

  void _soundChanged() {
    unawaited(_applySound());
    if (mounted) setState(() {});
  }

  pz.AudioChannelLimit get _channelLimit => switch (AppSettings.audioChannels.value) {
    'surround51' => pz.AudioChannelLimit.surround51,
    'stereo' => pz.AudioChannelLimit.stereo,
    _ => pz.AudioChannelLimit.original,
  };

  /// Lip-sync, channel limit, levelling, passthrough and HDR output, as the player takes
  /// them. Its own queue settles the order (levelling and stereo turn passthrough off).
  Future<void> _applySound() async {
    // An LG TV's player takes none of these: it decodes or sends the sound on as the TV's own
    // sound settings say, and has no delay, channel limit or levelling to set.
    if (_tvPlayer) return;
    Future<void> safe(Future<void> Function() f) async {
      try {
        await f();
      } catch (_) {}
    }

    await safe(() => _player.setProperty('audio-delay', (AppSettings.audioDelayMs.value / 1000).toStringAsFixed(3)));
    await safe(() => _player.setAudioChannelLimit(_channelLimit, centerBoostDb: 0, normalize: true));
    await safe(() => _player.setAudioNormalization(AppSettings.volumeLevelling.value));
    if (AppSettings.nightModeAudio.value && !_notMpv) {
      await safe(() => _player.setAudioEqualizer(nightModeAudioFilter));
    }
    // (not once this device has refused the sound untouched: see _soundDropped)
    await safe(() => _player.setAudioPassthrough(AppSettings.audioPassthrough.value && !_passthroughGivenUp));
    // (Linux too: its player keeps HDR off until it is asked for, and was never asked. There
    // "yes" allows it: the picture is only sent as HDR when the desktop and the screen take it.)
    if (Platform.isWindows || Platform.isLinux) await safe(() => _player.setProperty('hdr-enabled', AppSettings.hdrOutput.value ? 'yes' : 'no'));
  }

  void _nudgeDelay(int ms) => AppSettings.audioDelayMs.set((AppSettings.audioDelayMs.value + ms).clamp(-5000, 5000));

  String get _delayLabel {
    final ms = AppSettings.audioDelayMs.value;
    if (ms == 0) return tr('In sync');
    return '${ms > 0 ? '+' : '−'}${(ms.abs() / 1000).toStringAsFixed(2)} s';
  }

  // ── picture (More tab) ──

  static final List<Listenable> _pictureSettings = [AppSettings.upscaler, AppSettings.ambientLight, ...AppSettings.glowLook];

  void _pictureChanged() {
    // (what was measured is not of the upscaler picked now: Automatic starts its look over)
    _tuning?.cancel();
    _tuningFor = null;
    unawaited(_applyPicture());
    if (mounted) setState(() {});
  }

  Future<void> _applyPicture() async {
    if (_notMpv) return; // upscaling and ambient lighting are mpv shaders
    final auto = pz.Upscaler.chosen(AppSettings.upscaler.value) == pz.Upscaler.auto, before = _effects.running;
    await _effects.apply(
      upscaler: pz.Upscaler.running(AppSettings.upscaler.value, anime: _isAnime, level: _autoLevel),
      sdrOnly: auto,
      // (the glow fills black bars: with the picture cropped, stretched or forced to a shape
      // there are none of the picture's own)
      ambient: AppSettings.ambientLight.value && _shapeNow == PictureShape.fit,
      videoAspect: _videoW > 0 && _videoH > 0 ? _videoW / _videoH : null,
      glow: _glow,
    );
    if (!mounted) return;
    if (_effects.running != before) setState(() {}); // (More names what runs)
    // (asked again: another may have been picked while this one was going on)
    if (_isAnime && pz.Upscaler.chosen(AppSettings.upscaler.value) == pz.Upscaler.auto) _tuneUpscaler();
  }

  bool get _isAnime => widget.anime != null || widget.media.anime;

  /// Automatic upscaling: how strong it is on this device, until the app closes. Once it was
  /// too much, it doesn't go up again.
  static pz.Upscaler _autoLevel = pz.Upscaler.anime4k;
  static bool _autoMayRise = true;
  Timer? _tuning;
  int? _tuningFor; // the load ([_openSeq]) it looks at, or has settled for

  /// Counts up each time playback starts anew (a seek, another source): the frames dropped on
  /// the way there are not the upscaler's.
  int _restarts = 0;

  /// Looks at how the upscaler runs for the first half minute of playing, and steps it up or down.
  void _tuneUpscaler() {
    if (_tuningFor == _openSeq || _autoLevel.isOff) return;
    _tuning?.cancel();
    final load = _tuningFor = _openSeq;
    var looks = 0, reading = false;
    ({int restarts, int dropped})? before;
    _tuning = Timer.periodic(const Duration(seconds: 5), (timer) async {
      if (reading || load != _openSeq) return;
      // (a pause or a window out of sight drops frames of its own)
      if (!_playing || _buffering || _effects.running.isOff || WidgetsBinding.instance.lifecycleState == AppLifecycleState.hidden) {
        before = null;
        return;
      }
      final level = _effects.running, restarts = _restarts;
      reading = true;
      final now = await _effects.load();
      final fps = double.tryParse(await _player.getProperty('container-fps').catchError((Object _) => null) ?? '') ?? 0;
      reading = false;
      // (another video, a seek or another upscaler meanwhile: this says nothing about Automatic)
      if (!mounted || !timer.isActive || load != _openSeq || restarts != _restarts || _effects.running != level) return;
      final dropped = now.dropped, was = before;
      if (dropped == null) return;
      before = (restarts: restarts, dropped: dropped);
      if (was == null || was.restarts != restarts || dropped < was.dropped) return;
      final next = pz.Upscaler.tuned(level, gpuMs: now.gpuMs, dropped: dropped - was.dropped, fps: fps, mayRise: _autoMayRise);
      if (next != level) {
        if (next != pz.Upscaler.anime4kHq) _autoMayRise = false;
        _autoLevel = next;
        before = null; // (the change itself may cost a frame or two)
        looks = 0; // (the new level gets its own half minute)
        unawaited(_applyPicture());
      }
      if (++looks >= 6 || next.isOff) timer.cancel();
    });
  }

  /// How that glow looks (Settings > Appearance > Ambient light).
  static pz.BarGlow get _glow {
    final c = lightColour(AppSettings.glowColour.value);
    return pz.BarGlow(
      power: AppSettings.glowPower.value / 100,
      rich: AppSettings.glowRich.value / 100,
      soft: AppSettings.glowSoft.value / 100,
      fade: AppSettings.glowFade.value / 100,
      colour: c == null ? null : (c.r, c.g, c.b),
      amount: c == null ? 0 : AppSettings.glowColourAmount.value / 100,
    );
  }

  void _stepGlow(int by) => AppSettings.glowPower.set(by == 0 ? 100 : (AppSettings.glowPower.value + by).clamp(20, 300));

  void _setZoom(int percent) {
    final z = percent.clamp(50, 200);
    setState(() => _zoom = z);
    // Apple scales its video layer; everywhere else mpv zooms (video-zoom is log2)
    _player.setVideoZoom(z / 100).catchError((Object _) {});
    if (!Platform.isIOS && !Platform.isMacOS) {
      _player.setProperty('video-zoom', (math.log(z / 100) / math.ln2).toStringAsFixed(4)).catchError((Object _) {});
    }
    unawaited(_applyShape()); // (subtitles keep to the screen once the picture runs off it)
  }

  /// The shape in use: Fit in a small window (picture-in-picture, the mini player), where a
  /// cropped or stretched picture is no use.
  PictureShape get _shapeNow => widget.mini || pz.Pip.active.value ? PictureShape.fit : _shape;

  void _setShape(PictureShape s, {bool note = false}) {
    if (s.kept) AppSettings.pictureShape.set(s.id);
    if (note) {
      _switch(tr('Aspect ratio: {label}', {'label': s.label}), () => _shape = s);
    } else {
      setState(() => _shape = s);
    }
    unawaited(_applyShape());
    unawaited(_applyPicture()); // ambient lighting goes with Fit only
  }

  /// Tells the engine the shape, as upstream's player does: Media3's picture frame first, then
  /// mpv's properties (which Media3's plugin also takes the forced shape from, and keeps for the
  /// mpv it may hand the video to). [fresh]: a new file is open, so everything is said again.
  Future<void> _applyShape({bool fresh = false}) async {
    if (fresh) _shapeSent.clear();
    final s = _shapeNow;
    final box = (_videoKey.currentContext?.findRenderObject() as RenderBox?)?.size;
    _shapeBox = box;
    final want = {
      'fit': '${s.boxFit}',
      'video-aspect-override': s.aspectOverride(box),
      'panscan': s.panscan,
      'sub-ass-force-margins': s.forceMargins(zoomPercent: _zoom) ? 'yes' : 'no',
    };
    for (final MapEntry(:key, :value) in want.entries) {
      if (_shapeSent[key] == value) continue;
      _shapeSent.remove(key); // (a write that fails is tried again next time)
      try {
        if (key == 'fit') {
          await _player.setBoxFitMode(s.boxFit);
        } else {
          await _player.setProperty(key, value);
        }
        _shapeSent[key] = value;
      } catch (_) {}
    }
  }

  /// On a phone: the screen turns the other way and stays there while the player is open, even
  /// with the phone's rotation lock on (people watch with it on, and wanted a button).
  void _turn() {
    final size = MediaQuery.sizeOf(context);
    _turned = true;
    unawaited(SystemChrome.setPreferredOrientations(
      size.width > size.height ? const [DeviceOrientation.portraitUp] : const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
    ));
    _poke();
  }

  /// Settings > Appearance, on a phone or tablet: the player opens sideways (and stays so until
  /// you turn it with the button, shrink it to the small window or leave). Off: it goes the way
  /// the device is held. Not for a player in a watch party's room until it fills the window.
  void _openSideways() {
    if (!_turnable || widget.mini || widget.docked || (widget.embedded && !widget.expanded) || !AppSettings.playSideways.value) return;
    _turned = true;
    unawaited(SystemChrome.setPreferredOrientations(const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]));
  }

  /// The phone follows its own rotation setting again.
  void _letGoOfTurn() {
    if (!_turned) return;
    _turned = false;
    unawaited(SystemChrome.setPreferredOrientations(const []));
  }

  /// A phone or a small tablet held in the hand, where the rotate button goes.
  bool get _turnable => (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS) && !tvMenus;

  // ── sleep timer ──

  void _setSleep(int minutes) {
    _sleepTimer?.cancel();
    setState(() {
      _sleepMinutes = minutes == 0 ? null : minutes;
      _sleepAt = minutes > 0 ? DateTime.now().add(Duration(minutes: minutes)) : null;
    });
    if (minutes > 0) _sleepTimer = Timer(Duration(minutes: minutes), _sleepNow);
  }

  void _sleepNow() {
    _sleepTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _sleepMinutes = null;
      _sleepAt = null;
      _upNext = null;
    });
    _player.pause();
    showToast(context, Text(tr('Sleep timer: paused'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.bedtime_rounded);
  }

  String get _sleepTitle {
    final at = _sleepAt;
    if (_sleepMinutes == -1) return tr('Pauses when this episode ends');
    if (at != null) return tr('Pauses at {TimeOfDay}', {'TimeOfDay': TimeOfDay.fromDateTime(at).format(context)});
    return tr('Pause playback after');
  }

  // ── display and other players ──

  /// Refresh-rate matching (off by default): once per video, full screen on Windows,
  /// never in a watch party (switching pauses for a moment).
  Future<void> _maybeMatchDisplay() async {
    if (!AppSettings.matchRefreshRate.value || widget.party || widget.embedded || _displayTried) return;
    if (Platform.isWindows && !_fullscreen) return;
    _displayTried = true;
    final id = _loadId;
    var fps = 0.0;
    // (Media3 works the rate out from the frames it has shown: ask again for a few seconds)
    for (var tries = 0; tries < (_notMpv ? 6 : 1) && fps <= 0; tries++) {
      if (tries > 0) await Future<void>.delayed(const Duration(seconds: 1));
      if (!mounted || id != _loadId) return;
      String? raw;
      try {
        raw = await _player.getProperty('container-fps');
      } catch (_) {}
      fps = double.tryParse(raw ?? '') ?? 0;
    }
    if (!mounted || id != _loadId || fps <= 0) return;
    await _display.match(fps: fps, duration: _duration.value, width: _videoW, height: _videoH);
  }

  void _pipChanged() {
    if (mounted) setState(() {});
    unawaited(_applyShape()); // (a small window shows the whole picture)
  }

  /// What picture-in-picture shows: the video alone (Android, iPhone, Mac), or on Windows and
  /// Linux, where the app window itself becomes the small player, the video with a few controls.
  Widget _pipView() {
    final video = pz.VyseVideo(key: _videoKey, player: _player);
    if (kIsWeb || !(Platform.isWindows || Platform.isLinux)) return Material(color: Colors.transparent, child: video);
    return Material(
      color: Colors.transparent,
      child: CallbackShortcuts(
        bindings: {
          ...backBindings(pz.Pip.exit), // Escape, a remote's Back, a controller's B
          const SingleActivator(LogicalKeyboardKey.space): _togglePause,
        },
        child: Focus(
          autofocus: true,
          child: _MiniPlayer(video: video, playing: _playing, onTogglePause: _togglePause, onExpand: pz.Pip.exit),
        ),
      ),
    );
  }

  Future<void> _enterPip() async {
    setState(() {
      _panel = false;
      _chrome = false;
    });
    final err = await pz.Pip.enter(width: _videoW > 0 ? _videoW : 16, height: _videoH > 0 ? _videoH : 9);
    if (err != null && mounted) {
      showToast(context, ownText(err, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.picture_in_picture_alt_rounded);
    }
  }

  /// The address being played, as it is: for a torrent that is VyseTV's own engine on this
  /// device (127.0.0.1). Never offered in a watch party, where the link may be the host's.
  bool get _canCopyLink => !widget.party && _playUrl.isNotEmpty && !AppSettings.hideCopyAndDownload.value;

  bool get _linkIsLocal {
    final host = Uri.tryParse(_playUrl)?.host ?? '';
    return host == '127.0.0.1' || host == 'localhost' || host == '::1';
  }

  /// More → Download. Not in a watch party (the link there may be the host's own), not for a
  /// title from your server (it keeps its own copies), not for something already downloaded.
  bool get _canDownload {
    // (nothing is downloaded on a TV: see NavLayout.downloadsHere)
    if (!NavLayout.downloadsHere || AppSettings.hideCopyAndDownload.value || widget.party || _sources.isEmpty || _playUrl.isEmpty || _loadingSources) return false;
    final s = widget.server;
    return s == null || (s is DirectPlayback && s.downloadable && !s.isLocal);
  }

  /// Saves what's playing to this device, fetched the way it streams: a file as a file, a stream
  /// piece by piece through the relay, a torrent through the torrent engine. It carries on after
  /// the player closes; Downloads in the navbar shows how far it is.
  Future<void> _download() async {
    if (!_canDownload) return;
    final src = _sources[_source];
    final ep = _ep;
    final url = _playUrl;
    final u = Uri.tryParse(url.split('#').first);
    final detail = ep != null ? [ep.code, ?ep.name].join(' · ') : (widget.media.year ?? '');
    void say(String text, {IconData icon = Icons.download_rounded}) {
      if (mounted) showToast(context, ownText(text, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: icon);
    }

    try {
      final lookup = await _downloadLookup();
      final meta = <String, Object?>{
        'lookup': ?lookup,
        if (widget.anime != null || widget.media.anime) 'anime': true,
        if (ep != null) 'ep': {'s': ep.season, 'e': ep.number, 'name': ?ep.name},
      };
      final DownloadRequest r;
      // through the torrent engine: its address is on this device and names the torrent and file
      final hash = _torrent ?? (_linkIsLocal ? u?.queryParameters['link'] : null);
      final index = int.tryParse(u?.queryParameters['index'] ?? '');
      if (hash != null && hash.isNotEmpty && index != null && _linkIsLocal) {
        final file = await Torrents.fileOf(hash, index);
        r = DownloadRequest(
          title: widget.media.title,
          detail: detail,
          poster: widget.media.poster(),
          kind: DownloadKind.torrent,
          url: url,
          torrentHash: hash,
          torrentFile: index,
          trackers: _pick?.stream.trackers ?? const [],
          torrentTitle: _pick?.stream.release,
          extension: RegExp(r'\.([A-Za-z0-9]{2,4})$').firstMatch(file?.path ?? '')?[1],
          meta: meta,
        );
      } else if (_linkIsLocal || u == null || !u.scheme.startsWith('http')) {
        // a manifest VyseTV wrote for this play (some of Movy's servers): nothing to fetch as it is
        throw DownloadRefused(tr("This source can't be downloaded. Pick another one from Sources and try again."));
      } else {
        r = DownloadRequest(
          title: widget.media.title,
          detail: detail,
          poster: widget.media.poster(),
          kind: src.hls ? DownloadKind.hls : DownloadKind.file,
          url: url,
          headers: src.headers,
          exactHeaders: widget.server is DirectPlayback || _pick?.stream.exactHeaders == true,
          audioLanguage: _audioNow?.language,
          subtitleLanguage: AppSettings.subtitlesEnabled ? AppSettings.subtitleLanguage.value : null,
          meta: meta,
        );
      }
      final item = await Downloads.instance.add(r);
      say(tr('Added to Downloads: {value}', {'value': [widget.media.title, ?ep?.code].join(' · ')}));
      unawaited(_saveSubtitleWith(item));
      if (mounted) setState(() => _panel = false); // the menu is done; the notice says the rest
    } on DownloadRefused catch (e) {
      say(e.message, icon: Icons.error_outline_rounded);
    } catch (_) {
      say(tr("Couldn't start the download."), icon: Icons.error_outline_rounded);
    }
  }

  /// The subtitle that goes with a download: the one on now (not one inside the video: that
  /// comes along in the file), else the first in your language. Saved beside it, it plays with
  /// it offline. And what the title is, so more can be looked up when it plays.
  Future<void> _saveSubtitleWith(DownloadItem d) async {
    try {
      final on = _activeSubTrack;
      sub.SubtitleTrack? track = on != null && !_cameWithVideo(on) ? on : null;
      if (track == null && on == null) {
        var pool = _subtitleTracks;
        if (pool.isEmpty && AppSettings.subtitlesEnabled && d.subtitleLookup != null) {
          final lk = d.subtitleLookup!;
          final tmdbId = (lk['tmdb'] as num?)?.toInt();
          if (tmdbId != null) {
            pool = await sub.fetchSubtitlesFor(
              tmdbId,
              tv: lk['tv'] == true,
              season: (lk['season'] as num?)?.toInt(),
              episode: (lk['episode'] as num?)?.toInt(),
            ).timeout(const Duration(seconds: 8), onTimeout: () => const []);
          }
        }
        final mine = sub.inLanguage(pool, sub.preferredLang()).where((t) => !_isBuiltIn(t.url) && t.provider != 'Built in').toList();
        track = mine.where((t) => !t.translated).firstOrNull ?? mine.firstOrNull;
      }
      if (track != null) {
        final content = _subCache[track.url] ?? await sub.fetchSubtitleContent(track);
        await Downloads.instance.saveSubtitle(d, content, lang: track.lang, language: track.language);
      }
    } catch (_) {}
  }

  /// What a download is, for its subtitles: the TMDB title and episode (an anime's episode as
  /// TMDB counts it, when it is found there).
  Future<Map<String, Object?>?> _downloadLookup() async {
    final ep = _ep;
    try {
      final a = widget.anime;
      if (a != null) {
        final spot = await AnimeTmdb.find(a.anime, ep?.number ?? 1).timeout(const Duration(seconds: 6));
        if (spot == null) return null;
        return {'tmdb': spot.tmdbId, 'tv': !spot.movie, 'season': ?spot.season, 'episode': ?spot.episode};
      }
      if (!widget.media.tmdbKnown || widget.server != null) return null;
      final (s, e) = await MetaAddons.tmdbEpisode(widget.media, ep?.season, ep?.number);
      return {'tmdb': widget.media.id, 'tv': widget.media.isTv, 'season': ?s, 'episode': ?e};
    } catch (_) {
      return null;
    }
  }

  Future<void> _copyLink() async {
    if (!_canCopyLink) return;
    await Clipboard.setData(ClipboardData(text: _playUrl));
    if (!mounted) return;
    showToast(context, Text(tr('Link copied'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.link_rounded);
  }

  Future<void> _openExternal(pz.ExternalPlayer p) async {
    if (_playUrl.isEmpty || widget.party) return;
    final ep = _ep;
    final title = ep == null ? widget.media.shown : '${widget.media.shown} · ${ep.code}';
    final headers = _sources.isEmpty ? const <String, String>{} : _sources[_source].headers;
    final activeSub = _activeSubTrack;
    final subPath = _subPath;
    final subtitles = <pz.ExternalSubtitle>[
      if (subPath != null && subPath.isNotEmpty)
        pz.ExternalSubtitle(uri: subPath, name: activeSub?.language, enabled: true)
      else if (activeSub != null && activeSub.url.startsWith('http'))
        pz.ExternalSubtitle(uri: activeSub.url, name: activeSub.language, enabled: true),
    ];
    final err = await p.open(_playUrl, start: _position.value, title: title, headers: headers, subtitles: subtitles);
    if (!mounted) return;
    if (err == null) {
      unawaited(_player.pause());
      setState(() => _panel = false);
    }
    showToast(
      context,
      ownText(err ?? tr('Playing in {name} · VyseTV is paused', {'name': p.name}), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      icon: err == null ? Icons.open_in_new_rounded : Icons.error_outline_rounded,
    );
  }

  void _applySubDelay() {
    _player.setProperty('sub-delay', (_subOffset - _offset).toStringAsFixed(3));
  }

  Future<void> _loadAndPlay({bool keepHybrid = false}) async {
    final id = ++_loadId;
    _externalLaunched = false;
    _durationRejected = false;
    if (!keepHybrid) _cancelHybrid();
    final ep = _ep;
    final viaNext = _nextPressed; // only this load: an episode picked in the list isn't "next"
    _nextPressed = false;
    final saved = widget.server != null ? null : WatchProgress.find(widget.media);
    final room = widget.party ? WatchParty.state.value : null;
    if (_follower &&
        _resumeOverride == null &&
        room != null &&
        !room.isMusic &&
        !room.isLive &&
        room.media.key == widget.media.key &&
        room.season == ep?.season &&
        room.episode == ep?.number &&
        room.now > 5) {
      _resumeOverride = Duration(milliseconds: (room.now * 1000).round());
    }
    _resumeAt = _resumeOverride ??
        (saved != null && saved.season == ep?.season && saved.episode == ep?.number && saved.fraction < WatchProgress.finishedAt ? saved.position : null);
    _resumeOverride = null;
    if (_resumeAt != null && _resumeAt! > const Duration(seconds: 5)) {
      _holdAt(_resumeAt!);
    } else {
      _seekTarget = null;
      _position.value = Duration.zero;
    }
    // carrying on with this film or episode: the subtitle and timing you had beat Settings
    final sameEp = saved != null && saved.season == ep?.season && saved.episode == ep?.number;
    _restoreSub = sameEp && !_follower ? saved.subtitle : null;
    _autoSubOn = false;
    _autoOffset = null;
    if (_restoreSub != null && _restoreSub!['off'] != true) {
      _subOffset = saved!.subDelay;
      // timed by the automatic sync, not by you: it may be timed again (another source, a later spot)
      if (_restoreSub!['autoSync'] == true) {
        _autoOffset = _subOffset;
        _autoOffsetFor = _restoreSub!['url'] as String?;
      }
    } else {
      _subOffset = 0;
    }
    _player.stop();
    _subPath = null;
    _autoSyncStop();
    setState(() {
      _loadingSources = true;
      _started = false;
      _atEnd = false;
      _duration.value = Duration.zero;
      _error = null;
      _failure = null;
      _loadNote = null;
      _sources = [];
      _source = 0;
      _apiSegments = const [];
      _chapterSegments = const [];
      _segments = const [];
      _segNow = null;
      _segDismissed.clear();
      _serverState.clear();
      _serverPing.clear();
      _userPicked = false;
      _chapters = const [];
      _buffered.value = Duration.zero;
      _subtitleTracks = [];
      _builtIn = const [];
      _embeddedSid = null;
      _subsChosen = false;
      _activeSubTrack = null;
      _secondarySubTrack = null;
      _secondarySubPath = null;
      _cues = const [];
      _subsLoading = true;
    });
    _animeStreams.clear();
    _addonSubs = const [];
    _siteSubs = const [];
    _animeSubJobs = 0;
    _subFailed.clear();
    _partySubFor = null;
    _partySubExact = false;
    _partySubSaid = null;
    if (widget.server != null) return _loadServer(id);
    // a party guest plays the host's exact link when they share one
    _sharedUrl = null;
    if (_follower && await _playShared(id)) return;
    if (!mounted || id != _loadId) return;
    if (_pick != null) return _loadPicked(id, viaNext: viaNext);
    // the host shared a source but is still finding this episode's: wait for it
    if (_follower && WatchParty.state.value?.source != null) return;
    if (widget.anime != null) return _loadAnime(id);
    // A title from a metadata addon plays from the film sources as its TMDB match, with its
    // episodes where TMDB counts them. One that isn't matched has nothing for them to find.
    if (!widget.media.tmdbKnown) {
      setState(() {
        _loadingSources = false;
        _error = tr("{title} isn't on TMDB, so VyseTV's sources can't find it. Turn off Streaming mode to play it from your addons.", {'title': widget.media.shown});
      });
      return;
    }
    final (fs, fe) = await MetaAddons.tmdbEpisode(widget.media, ep?.season, ep?.number);
    if (!mounted || id != _loadId) return;
    final subs = _filmSubtitles(ep);
    if (!widget.media.isTv || ep != null) {
      fetchSegments(tmdbId: widget.media.id, season: fs, episode: fe).then((s) {
        if (mounted && id == _loadId) {
          setState(() {
            _apiSegments = s;
            _recomputeSegments();
          });
        }
      });
    }
    // A party guest looks in the host's sources, in the host's order, starting with the one
    // they're playing; everyone else in their own (Settings → Sources).
    final host = _follower ? WatchParty.state.value : null;
    final theirs = filmSourcesFrom(host?.sources ?? const []);
    _hostOrder = theirs.isNotEmpty;
    final session = _session = FilmSession(
      tmdbId: widget.media.id,
      isTv: widget.media.isTv,
      season: fs,
      episode: fe,
      order: _hostOrder ? theirs : activeFilmSources(),
      dash: _notMpv || !Platform.isLinux,
      onChange: () {
        if (mounted && id == _loadId) setState(() {});
      },
    )..warmUp();
    _playingLink = null;
    _wanted = null;
    // One source at a time: the first link that plays is used, and nothing else is asked
    // unless you pick another source from the menu.
    // (in a party the host's source; carrying on, the one it played from last time)
    // With Ask every source at once, all of them together instead, and the first link that
    // plays from any of them starts (not held for the source it played from last time); the
    // lookups still running carry on in the background for the Sources menu.
    _allAtOnce = !_hostOrder && askAllSourcesAtOnce;
    final first = host?.server ?? widget.initialServer ?? saved?.server;
    bool stop() => !mounted || id != _loadId || _userPicked;
    // Settings > Playback > Audio language, with servers in it first: a title not in that
    // language already starts on a server that says it is (a dubbed one), when one plays
    final want = AppSettings.audioLanguage.value;
    FilmLink? inLanguage;
    if (first == null && want.isNotEmpty && AppSettings.audioServers.value) {
      final own = _ownLanguage ?? await TitleFacts.language(widget.media);
      if (!mounted || id != _loadId) return;
      if (!sameLanguage(own, want)) {
        setState(() => _loadNote = tr('Looking for a server in {want}…', {'want': want}));
        inLanguage = await session.firstHitIn(want, stop: stop);
        if (!mounted || id != _loadId) return;
        setState(() => _loadNote = null);
      }
    }
    // (every source asked at once, with a quality preferred: the best of the links that answer
    // in the first seconds, not the first; said while it waits)
    final gathering = inLanguage == null && _allAtOnce && AppSettings.preferredQuality.value != 'auto';
    if (gathering) setState(() => _loadNote = tr('Finding the best quality…'));
    final hit = inLanguage ?? await (_allAtOnce ? _hitAll(session, stop) : session.firstHit(first: first, stop: stop));
    if (!mounted || id != _loadId) return;
    if (gathering && _loadNote == tr('Finding the best quality…')) setState(() => _loadNote = null);
    if (!_userPicked) {
      if (hit == null) {
        if (widget.handoffFallback != null && !_handoffFallbackTried) {
          _handoffFallbackTried = true;
          return _loadServer(id, widget.handoffFallback);
        }
        if (!_follower && Addons.streamAddons.isNotEmpty) {
          final hybridHits = _hybrid?.state.value.items ?? const <AddonPick>[];
          if (hybridHits.isNotEmpty) {
            _useBest(hybridHits);
            return _loadPicked(id);
          }
          setState(() => _loadNote = 'Checking installed extensions…');
          final foundExt = await _findBest(ep);
          if (!mounted || id != _loadId || _userPicked) return;
          if (foundExt.isNotEmpty) {
            _useBest(foundExt);
            return _loadPicked(id);
          }
        }
        setState(() {
          _loadNote = null;
          _loadingSources = false;
          _error = tr('No sources found');
        });
      } else {
        await _playLink(hit);
        if (effectiveSourceMode == SourceMode.hybrid && !_follower && !widget.party && Addons.streamAddons.isNotEmpty) {
          _hybridTimer?.cancel();
          _hybridTimer = Timer(const Duration(milliseconds: 1200), () {
            if (mounted && id == _loadId) unawaited(_startHybridBackground(id, ep));
          });
        }
        // every source asked at once: once the film is going, what each link offers to hear is
        // read too (its playlist or file's track list), for the Audio menu
        // (a timer the player keeps: it goes with the player, or with this film when another
        // is loaded)
        if (_allAtOnce) {
          _audiosTimer?.cancel();
          _audiosTimer = Timer(const Duration(seconds: 20), () {
            if (mounted && id == _loadId) unawaited(session.readAudios(skip: (l) => l == _playingLink));
          });
        }
      }
    }
    _loadSubtitles(id, await subs);
  }

  // ── a party guest: the host's own stream ──

  /// The link the host is streaming this episode from, when they share one: everyone in the
  /// room plays the same file (their debrid link, their source's stream). Waits a while for it
  /// while the host is still finding theirs. False: find our own (the host streams peer to peer
  /// or from their own server, theirs wouldn't play here, or none came).
  Future<bool> _playShared(int id) async {
    Map<String, dynamic>? link() {
      final s = WatchParty.state.value, ep = _ep;
      if (s == null || s.isMusic || s.isLive || s.media.key != widget.media.key || s.season != ep?.season || s.episode != ep?.number) return null;
      return s.link;
    }

    var l = link();
    if (l == null) {
      setState(() => _loadNote = tr("Waiting for the host's stream…"));
      final until = DateTime.now().add(const Duration(seconds: 25));
      while (l == null && DateTime.now().isBefore(until)) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (!mounted || id != _loadId) return true;
        l = link();
      }
      setState(() => _loadNote = null);
    }
    final m = l;
    final url = m?['url'];
    if (m == null || url is! String || url.isEmpty || url == _sharedSkip) return false;
    final headers = <String, String>{
      if (m['headers'] is Map) for (final e in (m['headers'] as Map).entries) '${e.key}': '${e.value}',
    };
    final src = StreamSource(
      url: url,
      server: '${m['server'] ?? 'Host'}',
      quality: '${m['quality'] ?? ''}',
      referrer: '${m['referrer'] ?? ''}',
      userAgent: '${m['userAgent'] ?? ''}',
      headers: headers,
      hls: m['hls'] != false,
      audio: m['audio'] is String ? m['audio'] as String : null,
      qualities: [
        if (m['qualities'] is List)
          for (final q in m['qualities'] as List)
            if (q is Map && q['url'] is String) (label: '${q['label'] ?? ''}', url: q['url'] as String),
      ],
    );
    final proxy = StreamProxy.instance;
    proxy.useHeaders(src.url, headers);
    for (final q in src.qualities) {
      proxy.useHeaders(q.url, headers);
    }
    _sharedUrl = url;
    final ep = _ep;
    // this device's own subtitle list, asked for now rather than once the video is open (the
    // host's subtitle is looked up in it: their links to some files only work for them)
    final subs = widget.anime == null ? _filmSubtitles(ep) : null;
    if (widget.anime == null && widget.media.tmdbKnown && !widget.media.isAddon && (!widget.media.isTv || ep != null)) {
      fetchSegments(tmdbId: widget.media.id, season: ep?.season, episode: ep?.number).then((s) {
        if (mounted && id == _loadId) {
          setState(() {
            _apiSegments = s;
            _recomputeSegments();
          });
        }
      });
    }
    setState(() {
      _sources = [src];
      _source = 0;
      _loadingSources = false;
      _serverState[src.server] = _Srv.ready;
    });
    final room = WatchParty.state.value;
    await _playSource(src, at: room != null && room.now > 5 ? Duration(milliseconds: (room.now * 1000).round()) : _resumeAt);
    if (!mounted || id != _loadId) return true;
    _watchShared(url, id);
    if (subs == null) {
      _fetchAddonSubs(id);
      _useAnimeExtras(src, id);
    } else {
      _loadSubtitles(id, await subs);
    }
    return true;
  }

  /// The host's link won't play here (tied to their connection, say): find our own. As soon as
  /// the player gives up on it, or when no picture has come in 20 s (a link whose list opens but
  /// whose video is refused never ends in an error, it just waits). The whole room waits while a
  /// guest loads, so this mustn't hang on.
  void _watchShared(String url, int id) {
    _sharedTimer?.cancel();
    _sharedSub?.cancel();
    void give() {
      _sharedTimer?.cancel();
      _sharedTimer = null;
      _sharedSub?.cancel();
      _sharedSub = null;
      if (!mounted || id != _loadId || _sharedUrl != url || _started) return;
      _sharedSkip = url;
      _sharedUrl = null;
      _switch(tr("The host's stream won't play here. Finding another"), () {});
      _loadAndPlay();
    }

    _sharedSub = _player.streams.fileLoadFailed.listen((_) => give());
    _sharedTimer = Timer(const Duration(seconds: 20), give);
  }

  /// The stream playing here, for the room's guests to play too (see [_playShared]). `own`: it
  /// only exists on this machine (our torrent engine, your own media server) or none was found,
  /// so guests look for their own. Null while it's still loading.
  Map<String, dynamic>? get _shareLink {
    if (widget.server != null) return const {'own': true};
    // a plugin's link is often only good for whoever asked: guests run the plugin themselves
    if (_pick?.stream.plugin != null) return const {'own': true};
    if (_loadingSources) return null;
    if (_torrent != null) return const {'own': true};
    if (_sources.isEmpty || _source >= _sources.length) return _error != null ? const {'own': true} : null;
    final s = _sources[_source];
    final host = Uri.tryParse(s.url)?.host ?? '';
    if (!s.url.startsWith('http') || host.isEmpty || host == 'localhost' || host == '127.0.0.1' || host == '::1') return const {'own': true};
    final l = <String, dynamic>{
      'url': s.url,
      'server': s.server,
      'quality': s.quality,
      'hls': s.hls,
      if (s.headers.isNotEmpty) 'headers': s.headers,
      if (s.referrer.isNotEmpty) 'referrer': s.referrer,
      if (s.userAgent.isNotEmpty) 'userAgent': s.userAgent,
      'audio': ?s.audio,
      if (s.qualities.isNotEmpty) 'qualities': [for (final q in s.qualities.take(4)) {'label': q.label, 'url': q.url}],
    };
    // the room's state has a size cap: the other qualities go first
    if (jsonEncode(l).length > 3000) l.remove('qualities');
    return jsonEncode(l).length > 3000 ? const {'own': true} : l;
  }

  // ── your own server (Plex, Jellyfin, Emby) ──

  Future<void> _loadServer(int id, [OutsidePlayback? override]) async {
    final ServerStream stream;
    try {
      stream = await (override ?? widget.server!).open(_ep);
    } catch (e) {
      if (!mounted || id != _loadId) return;
      setState(() {
        _loadingSources = false;
        _subsLoading = false;
        _error = serverError(e);
      });
      return;
    }
    if (!mounted || id != _loadId) return;
    final src = stream.source;
    stream.segments?.then((s) {
      if (mounted && id == _loadId) setState(() => _segments = s);
    });
    setState(() {
      _sources = [src];
      _source = 0;
      _loadingSources = false;
      _serverState[src.server] = _Srv.ready;
    });
    _resumeAt ??= stream.resumeAt;
    await _playSource(src, at: _resumeAt);
    if (!mounted || id != _loadId) return;
    _loadSubtitles(id, stream.subtitles);
    // (a download: the subtitle sites' too, for its title, after its own)
    stream.moreSubtitles?.then((more) {
      if (mounted && id == _loadId && more.isNotEmpty) _loadSubtitles(id, [...stream.subtitles, ...more]);
    });
  }

  // ── a source picked from your addons ──

  /// Your subtitle addons' files for the episode now playing (none when you have none), and
  /// those of the stream picked from your addons (its own, and the addons asked with its file's
  /// name and size, as Stremio asks).
  Future<List<sub.SubtitleTrack>> _addonSubtitles(PlayerEpisode? ep) async {
    final picked = _pick?.stream;
    final own = picked?.subtitles ?? const <sub.SubtitleTrack>[];
    if (Addons.subtitleAddons.isEmpty) return own;
    try {
      final t = await Addons.target(widget.media, season: ep?.season, episode: ep?.number, anime: widget.anime?.anime);
      return [...own, ...await Addons.subtitles(t, filename: picked?.filename, size: picked?.sizeBytes)];
    } catch (_) {
      return own;
    }
  }

  /// Films and shows: the usual subtitle sites plus your subtitle addons. (A title from a
  /// metadata addon: the sites only once it is matched to TMDB, with its episode where TMDB
  /// counts it.) Adult/hentai streams (e.g. Hentaigasm hardsubbed MP4s) never pull mainstream
  /// TMDB/addon subtitles so unrelated shows' captions can't be overlaid on top.
  Future<List<sub.SubtitleTrack>> _filmSubtitles(PlayerEpisode? ep) async {
    final picked = _pick?.stream;
    final adultPicked = picked != null &&
        (picked.addon.isAdult ||
            Addons.isAdultRepo('${picked.sourceName} ${picked.addon.name} ${picked.name} ${picked.url}'));
    if (MetaAddons.isAdultOrigin(widget.media) || adultPicked) {
      return picked?.subtitles ?? const <sub.SubtitleTrack>[];
    }
    Future<List<sub.SubtitleTrack>> sites() async {
      if (!widget.media.tmdbKnown) return const [];
      final (s, e) = await MetaAddons.tmdbEpisode(widget.media, ep?.season, ep?.number);
      return sub.fetchSubtitles(widget.media, season: s, episode: e);
    }

    final l = await Future.wait([
      sites().catchError((Object _) => <sub.SubtitleTrack>[]),
      _addonSubtitles(ep),
    ]);
    return [...l[0], ...l[1]];
  }

  void _finishAnimeSubJob(int id) {
    if (id != _loadId) return;
    if (_animeSubJobs > 0) _animeSubJobs--;
    if (!mounted) return;
    if (_sources.isNotEmpty && _source < _sources.length) {
      _useAnimeExtras(_sources[_source], id);
    } else if (_animeSubJobs == 0 && _subsLoading) {
      setState(() => _subsLoading = false);
    }
  }

  /// Anime: the addons' files join the servers' in the merged menu as they arrive, and so do
  /// the subtitle sites' ([_fetchSiteSubs]).
  void _fetchAddonSubs(int id) {
    _animeSubJobs++;
    _addonSubtitles(_ep).then((l) {
      if (mounted && id == _loadId && l.isNotEmpty) _addonSubs = l;
    }).whenComplete(() => _finishAnimeSubJob(id));
    _fetchSiteSubs(id);
  }

  /// Anime: the subtitle sites' files (OpenSubtitles and the rest, asked by TMDB's numbers), once
  /// the episode is found on TMDB (data/anime/anime_tmdb.dart): AniList counts a cour's episodes
  /// from 1, TMDB by seasons of the whole show.
  void _fetchSiteSubs(int id) {
    final a = widget.anime?.anime;
    if (a == null || _siteSubsFor == id) return;
    _siteSubsFor = id;
    final n = _ep?.number ?? 1;
    final titles = <String>{
      if (a.english.trim().isNotEmpty) a.english.trim(),
      if (a.romaji.trim().isNotEmpty) a.romaji.trim(),
      if (a.native.trim().isNotEmpty) a.native.trim(),
      for (final syn in a.synonyms.take(2))
        if (syn.trim().isNotEmpty) syn.trim(),
    }.toList();
    _animeSubJobs++;
    unawaited(() async {
      try {
        final spot = await AnimeTmdb.find(a, n).catchError((Object _) => null);
        SubLog.line(spot == null ? 'ANIME on TMDB: episode $n not found' : 'ANIME on TMDB: episode $n is $spot');
        if (!mounted || id != _loadId) return;
        final l = await sub.fetchSubtitlesFor(
          spot?.tmdbId ?? 0,
          tv: spot != null ? !spot.movie : a.format != 'MOVIE',
          season: spot?.season ?? 1,
          episode: spot?.episode ?? n,
          imdbId: spot?.imdbId,
          anilistId: a.id,
          titles: titles,
          anime: (id: a.id, episode: n),
        );
        if (!mounted || id != _loadId || l.isEmpty) return;
        _siteSubs = l;
      } catch (e) {
        SubLog.line('ANIME on TMDB: $e');
      } finally {
        _finishAnimeSubJob(id);
      }
    }());
  }

  /// Peers and speed for the torrent playing, once a second, for the line under the spinner.
  void _watchTorrent(String hash) {
    _torrent = hash;
    _torrentTimer?.cancel();
    _torrentTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (!mounted || _torrent != hash || !(_buffering || _loadingSources)) return;
      final t = await Torrents.stats(hash);
      if (t == null || !mounted || _torrent != hash) return;
      final speed = t.downloadSpeed >= 1e6 ? '${(t.downloadSpeed / 1e6).toStringAsFixed(1)} MB/s' : '${(t.downloadSpeed / 1e3).round()} KB/s';
      final note = t.fileStats.isEmpty
          ? (t.activePeers > 0 ? tr('Getting the file list from {activePeers} peers…', {'activePeers': t.activePeers}) : tr('Finding peers…'))
          : tr('{activePeers} peers · {speed}', {'activePeers': t.activePeers, 'speed': speed});
      if (note != _torrentNote) setState(() => _torrentNote = note);
    });
  }

  // ── built-in subtitles ──

  /// Text subtitle tracks inside the video file (an MKV's), from mpv's track list. Pictures (PGS,
  /// VobSub) are left out: they have no text for the overlay to draw.
  Future<void> _scanEmbedded() async {
    if (!mounted) return;
    final mpv = _player;
    final id = _loadId;
    Future<String> get(String p) async {
      try {
        return await mpv.getProperty(p) ?? '';
      } catch (_) {
        return '';
      }
    }

    final found = <sub.SubtitleTrack>[];
    if (_notMpv) {
      // Media3 (and the mpv it hands over to) lists its tracks itself, under its own ids; so
      // does an LG TV's player
      for (final t in _player.state.tracks.subtitle) {
        if (t.isExternal || t.id == 'no' || t.id == 'auto') continue;
        final codec = (t.codec ?? '').toLowerCase();
        final lang = t.language ?? '';
        found.add(sub.subtitleTrack(
          'builtin-${t.id}',
          'Built in',
          lang.isEmpty ? 'und' : lang,
          '$_sidPrefix${t.id}',
          release: [if ((t.title ?? '').isNotEmpty) t.title!, if (t.isForced) 'Forced'].join(' · '),
          format: codec.contains('ass') || codec.contains('ssa') ? 'ass' : 'srt',
        ));
      }
    }
    final n = _notMpv ? 0 : int.tryParse(await get('track-list/count')) ?? 0;
    for (var i = 0; i < n; i++) {
      if (await get('track-list/$i/type') != 'sub' || await get('track-list/$i/external') == 'yes') continue;
      final codec = (await get('track-list/$i/codec')).toLowerCase();
      if (!const {'subrip', 'srt', 'ass', 'ssa', 'webvtt', 'mov_text', 'text'}.contains(codec)) continue;
      final sid = await get('track-list/$i/id');
      final lang = await get('track-list/$i/lang');
      final title = await get('track-list/$i/title');
      final forced = await get('track-list/$i/forced') == 'yes';
      found.add(sub.subtitleTrack(
        'builtin-$sid',
        'Built in',
        lang.isEmpty ? 'und' : lang,
        'mpv-sid:$sid',
        release: [if (title.isNotEmpty) title, if (forced) 'Forced'].join(' · '),
        format: codec == 'ass' || codec == 'ssa' ? 'ass' : 'srt',
      ));
    }
    if (!mounted || id != _loadId) return;
    // the file's chapters, for the rail
    final chapters = <PlayerChapter>[];
    final count = int.tryParse(await get('chapter-list/count')) ?? 0;
    for (var i = 0; i < count; i++) {
      final at = double.tryParse(await get('chapter-list/$i/time'));
      if (at == null) continue;
      final title = (await get('chapter-list/$i/title')).trim();
      chapters.add(PlayerChapter(Duration(milliseconds: ((at + _offset) * 1000).round()), title.isEmpty ? tr('Chapter {n}', {'n': i + 1}) : title));
    }
    if (!mounted || id != _loadId) return;
    final files = _builtIn.where((t) => !_isBuiltIn(t.url));
    setState(() {
      _builtIn = [...found, ...files];
      _chapters = chapters;
      _chapterSegments = ChapterSkipIntervals.fromChapters(chapters, _duration.value);
      _recomputeSegments();
    });
    // after Media3 handed over to mpv: the track that was on, under its new id
    final again = _rePick;
    if (again != null && found.isNotEmpty) {
      _rePick = null;
      final t = found.where((b) => b.lang == again.$1 && b.release == again.$2).firstOrNull ?? found.where((b) => b.lang == again.$1).firstOrNull;
      if (t != null) {
        unawaited(_setSubtitleTrack(t));
        return;
      }
    }
    _pickBuiltIn(id);
    unawaited(_autoSyncArm());
  }

  /// The badges for what's on screen: the addon stream's, or the picture size on our own servers.
  List<SourceBadge> get _nowBadges {
    final p = _pick?.stream;
    if (p != null) return p.badges;
    final w = _videoW;
    if (w <= 0) return const [];
    return Badges.of(w >= 3000 ? '2160p' : (w >= 1800 ? '1080p' : (w >= 1200 ? '720p' : '480p')));
  }

  /// Subtitle files that came in the torrent, served by the engine; the language is read from
  /// the file name ("Movie.en.srt", "Subs/2_English.srt").
  Future<void> _torrentSubtitles(String hash, int id) async {
    final files = await Torrents.subtitleFiles(hash);
    if (files.isEmpty || !mounted || id != _loadId) return;
    final tracks = <sub.SubtitleTrack>[];
    for (final (i, f) in files.indexed) {
      final name = f.path.split(RegExp(r'[/\\]')).last;
      final words = name.replaceFirst(RegExp(r'\.[^.]+$'), '').split(RegExp(r'[\s._\-\[\]()]+')).where((w) => w.isNotEmpty).toList();
      String? lang;
      for (final w in words.reversed.take(3)) {
        lang = sub.exactLanguage(w);
        if (lang != null) break;
      }
      final ext = name.split('.').last.toLowerCase();
      tracks.add(sub.subtitleTrack('torrent-$i', 'Built in', lang ?? 'und', f.url, release: name, format: ext == 'ssa' ? 'ass' : ext));
    }
    if (!mounted || id != _loadId) return;
    setState(() => _builtIn = [..._builtIn.where((t) => _isBuiltIn(t.url)), ...tracks]);
    _pickBuiltIn(id);
  }

  /// With subtitles turning on by themselves, a built-in track in the Settings language (timed
  /// to this very file) beats one found online, unless one was picked by hand.
  void _pickBuiltIn(int id) {
    final r = _restoreSub;
    if (r != null && !_subsChosen && !_follower && id == _loadId) {
      // the one you had was inside the video: it's back as soon as the file lists it
      final url = r['url'];
      if (url is String && _isBuiltIn(url) && !url.startsWith(_sidPrefix)) {
        // remembered under the other engine's number for it: Settings' default takes over
        _restoreSub = null;
      } else {
        if (url is String && _isBuiltIn(url)) {
          final t = _builtIn.where((b) => b.url == url).firstOrNull;
          if (t != null) {
            _restoreSub = null;
            _subsChosen = true;
            _setSubtitleTrack(t);
          }
        }
        return; // the one you had comes first; nothing is picked for you meanwhile
      }
    }
    if (!AppSettings.subtitlesEnabled || _subsChosen || _follower || id != _loadId) return;
    if (Understood.used) {
      final knows = _soundUnderstood;
      if (knows == null) return; // (the sound's language isn't known yet: _subsFollowSound decides)
      if (knows) return _foreignParts();
    }
    if (_activeSubTrack?.provider == 'Built in' && !_partialOn) return;
    final pick = _fullBuiltIn;
    if (pick != null) _setSubtitleTrack(pick);
  }

  /// The video's own subtitle to start with: a whole one in your language before one for its
  /// signs or foreign parts only.
  sub.SubtitleTrack? get _fullBuiltIn {
    final mine = sub.inLanguage(_builtIn, sub.preferredLang());
    return mine.where((t) => !Understood.partial(t)).firstOrNull ?? mine.firstOrNull;
  }

  // ── subtitles by what is heard (Settings > Playback > Subtitles: Languages you understand) ──

  /// Whether what is heard is in a language you understand; null while that isn't known.
  bool? get _soundUnderstood {
    // (the tracks of what played before say nothing about this one)
    final loaded = _soundKnownFor == _loadId;
    final now = loaded ? _audioTracks.where((t) => t.id == _audioNow?.id).firstOrNull ?? _audioTracks.firstOrNull : null;
    // the track's own word for it first
    final said = Understood.knows(now?.language) ?? Understood.knows(languageOf(now?.title));
    if (said != null) return said;
    // then the link's (a dubbed one), an anime server's (none: as it was made), the title's own
    final link = _films ? Understood.knows(languageOf(_playingLink?.audio)) : null;
    if (link != null) return link;
    if (widget.anime != null && _sources.isNotEmpty) return Understood.knows(_sources[_source].audio ?? 'Japanese');
    final own = Understood.knows(_ownLanguage);
    if (own != null) return own;
    // (nothing says, with the video on: subtitles then, rather than none)
    return loaded ? false : null;
  }

  int _soundKnownFor = -1; // the load whose sound tracks are in
  String? _soundDecided; // the load, and what its subtitles were decided on
  bool _autoSubOn = false; // the one on was put on for you
  bool get _partialOn => _activeSubTrack != null && _activeSubTrack!.provider == 'Built in' && Understood.partial(_activeSubTrack!);

  /// The sound's language became known, or another sound was picked: subtitles on for one you
  /// don't understand, off (but for the foreign parts) for one you do. One you picked stays.
  void _subsFollowSound() {
    if (!Understood.used || _subsChosen || _follower || _restoreSub != null || !mounted) return;
    final knows = _soundUnderstood;
    if (knows == null) return;
    final decided = '$_loadId/$knows';
    if (_soundDecided == decided) return;
    _soundDecided = decided;
    if (knows) return _foreignParts();
    final inside = _fullBuiltIn;
    if (inside != null) {
      _autoSubOn = true;
      _setSubtitleTrack(inside);
    } else if (_subtitleTracks.isNotEmpty) {
      _pickFromFiles(_loadId);
    }
  }

  /// You understand what is heard: only the video's own subtitle for its foreign parts, when it
  /// has one in your language.
  void _foreignParts() {
    final part = AppSettings.foreignParts.value ? sub.inLanguage(_builtIn.where((t) => _isBuiltIn(t.url)).toList(), sub.preferredLang()).where(Understood.partial).firstOrNull : null;
    if (part != null) {
      if (_activeSubTrack?.url != part.url) {
        _autoSubOn = true;
        _setSubtitleTrack(part);
      }
    } else if (_autoSubOn) {
      // (on already, or still on its way)
      _autoSubOn = false;
      _setSubtitleTrack(null);
    } else if (_activeSubTrack == null && _subtitle != 'Off') {
      setState(() => _subtitle = 'Off');
    }
  }

  /// The first file in your language from the subtitle sites, once per load.
  void _pickFromFiles(int id) {
    final mine = sub.inLanguage(_subtitleTracks, sub.preferredLang());
    final pick = mine.where((t) => !t.translated).firstOrNull ?? mine.firstOrNull;
    if (pick != null) {
      _subsPicked = id;
      _autoSubOn = true;
      unawaited(_autoSubtitle(id, mine));
    } else if (_activeSubTrack == null && _subtitle != 'Off') {
      setState(() => _subtitle = 'Off'); // the CC button stops claiming captions are on
    }
  }

  /// Another source picked in the overlay: plays from where the video is now. (The old one's
  /// torrent, if it was one, is let go once the new one takes over.)
  void _usePick(AddonPick p) {
    setState(() => _sourcesOverlay = false);
    final now = _pick?.stream;
    if (now != null && p.stream.sameAs(now)) return;
    final wantedAt = _resumeTimestamp();
    if (wantedAt != null) _resumeAt = wantedAt;
    _resumeOverride = wantedAt;
    _pick = p;
    // picked by hand: the next episodes follow this one, not the best
    _bestPicked = false;
    final keepHybrid = _session != null && _hybrid != null && widget.server == null && widget.anime == null;
    if (keepHybrid) {
      final items = _hybrid!.state.value.items;
      final sameAddon = [
        for (final h in items)
          if (!h.stream.sameAs(p.stream) &&
              !ReportedBadStreams.isBad(h.stream) &&
              h.stream.addon.manifestUrl == p.stream.addon.manifestUrl)
            h,
      ];
      final otherAddon = [
        for (final h in items)
          if (!h.stream.sameAs(p.stream) &&
              !ReportedBadStreams.isBad(h.stream) &&
              h.stream.addon.manifestUrl != p.stream.addon.manifestUrl)
            h,
      ];
      _bestRest = [...sameAddon, ...otherAddon];
      _bestTries = 0;
    } else {
      _bestRest = const [];
    }
    _switch(tr('Switching to {name}', {'name': p.stream.sourceName}), () {});
    _loadAndPlay(keepHybrid: keepHybrid);
  }

  // ── "Autoplay the best source" (Settings → Playback, for streaming mode off) ──
  // It never plays anything by itself. You pick the first source; the Next episode button (the
  // Up next card too) then plays the best match for the next one, by your autoplay order.

  bool _bestPicked = false; // what's playing was chosen for you (by Next), not picked by hand
  List<AddonPick> _bestRest = const []; // the next best ones, should it not play
  int _bestTries = 0;
  List<AddonPick> _againRest = const []; // a party guest's: the host's plugin's next closest links here
  int _againTries = 0;

  /// Next was pressed for the episode about to load. [_loadAndPlay] takes it and clears it.
  bool _nextPressed = false;

  bool get _autoBest => _bestPicked && AppSettings.autoplayBest.value;

  /// Your addons' streams for [ep] in the order to try them: your autoplay order from Settings,
  /// or best first without one ([Addons.best]). Without the ones that would have to ask first:
  /// a torrent goes through your debrid service, or peer to peer once you've allowed that
  /// (never for a room, where everyone has to). Among equals, [like]'s release.
  Future<List<AddonPick>> _findBest(PlayerEpisode? ep, {AddonPick? like}) async {
    try {
      final t = like?.target.withEpisode(ep?.season, ep?.number) ??
          await Addons.target(widget.media, season: ep?.season, episode: ep?.number, anime: widget.anime?.anime);
      final p2p = !AppSettings.disableTorrentDebrid.value && AppSettings.p2pStreaming.value && !widget.party;
      // (a room plays no Usenet release: each one is your own providers')
      final list = await Addons.best(t, where: (s) => (!s.torrent || (!AppSettings.disableTorrentDebrid.value && (Debrid.active || p2p))) && !(s.usenet && widget.party));
      final group = like?.stream.bingeGroup;
      if (group != null && list.isNotEmpty) {
        final same = list.takeWhile((s) => s.rank == list.first.rank).where((s) => s.bingeGroup == group).firstOrNull;
        if (same != null) {
          list
            ..remove(same)
            ..insert(0, same);
        }
      }
      // Settings > Playback > Audio language, servers in it first: the streams that say they're
      // in it lead, each in the order above (for a title not in that language already)
      final want = AppSettings.audioLanguage.value;
      if (want.isNotEmpty && AppSettings.audioServers.value && !sameLanguage(_ownLanguage, want)) {
        final inIt = [for (final s in list) if (s.languages.any((l) => sameLanguage(l, want))) s];
        if (inIt.isNotEmpty && inIt.length < list.length) {
          list
            ..removeWhere(inIt.contains)
            ..insertAll(0, inIt);
        }
      }
      return [for (final s in list) AddonPick(s, t)];
    } catch (_) {
      return const [];
    }
  }

  void _useBest(List<AddonPick> found) {
    _pick = found.first;
    _bestRest = found.sublist(1);
    _bestPicked = true;
    _bestTries = 0;
    final s = found.first.stream;
    showToast(
      context,
      Text(
        tr('Best source: {source}', {'source': [if (s.quality != 'SD') s.quality, ?s.audio, ?s.channels, s.sourceName].join(' · ')}),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      icon: Icons.auto_awesome_rounded,
    );
  }

  /// The best source didn't play: the next one down your order, a few times over. [like]: the
  /// quality to keep to ('1080p'), the ones of that size first, then the nearest sizes, each in
  /// your order.
  bool _nextBest(int id, {String? like}) {
    if (!mounted || id != _loadId) return false;
    // a party guest's link from the host's plugin: the next most like the host's
    if (_follower && _againRest.isNotEmpty && _againTries < 3 && _pick?.stream.plugin != null) {
      _againTries++;
      _pick = _againRest.first;
      _againRest = _againRest.sublist(1);
      setState(() {
        _error = null;
        _loadingSources = true;
        _loadNote = tr("That one didn't play. Trying the next closest…");
      });
      unawaited(_loadPicked(id));
      return true;
    }
    if ((!_autoBest && !AppSettings.autoSourceSwap.value) || _bestRest.isEmpty || _bestTries >= 6) return false;
    final candidates = [for (final p in _bestRest) if (!ReportedBadStreams.isBad(p.stream)) p];
    if (candidates.isEmpty) {
      _bestRest = const [];
      return false;
    }
    if (like != null && like.isNotEmpty) {
      int rank(String q) => const {'4K': 5, '1440p': 4, '1080p': 3, '720p': 2, '480p': 1}[q] ?? 0;
      final want = rank(like);
      if (want > 0) {
        final order = {for (var i = 0; i < candidates.length; i++) candidates[i]: i};
        int away(AddonPick p) => p.stream.qualityRank == 0 ? 9 : (p.stream.qualityRank - want).abs();
        candidates.sort((a, b) => away(a) != away(b) ? away(a).compareTo(away(b)) : order[a]!.compareTo(order[b]!));
      }
    }
    _bestTries++;
    _pick = candidates.first;
    _bestRest = candidates.sublist(1);
    setState(() {
      _error = null;
      _loadingSources = true;
      _loadNote = tr("That one didn't play. Trying the next source…");
    });
    unawaited(_loadPicked(id));
    return true;
  }

  void _autoSwapFromStall(int id) {
    if (!mounted || id != _loadId || _reopening) return;
    unawaited(_swapAway(id, stalled: true));
  }

  /// The quality to keep to when swapping: the picture's own size once it showed, else what the
  /// source said.
  String get _swapQuality {
    if (_videoW > 0) return qualityLabel(_videoW, _videoH);
    final l = _playingLink;
    if (_pick == null && l != null) return l.quality;
    return _pick?.stream.quality ?? (_sources.isEmpty ? '' : _sources[_source].quality);
  }

  String? _swapFetchedFor; // the episode whose other streams were looked up for a swap

  /// Settings > Playback > Auto-swap stalled sources: what's playing never started (nothing
  /// loaded in time) or stopped to load for good, so another source plays it, of the same
  /// quality when there is one (1080p for 1080p), from where it was. Your own pick too (a
  /// source picked from the list used to sit on the spinner). Not a torrent still finding
  /// peers, and in a watch party only the host's own way of carrying on.
  Future<bool> _swapAway(int id, {required bool stalled}) async {
    if (!mounted || id != _loadId || _reopening || !AppSettings.autoSourceSwap.value) return false;
    final like = _swapQuality;
    final label = like.isEmpty || like == 'Auto' || like == 'SD' ? tr('another source') : tr('another {quality} source', {'quality': like});
    void say() {
      if (!mounted) return;
      showToast(
        context,
        ownText(stalled ? tr('Source stalled · switching to {label}…', {'label': label}) : tr("Source didn't start · switching to {label}…", {'label': label}), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        icon: Icons.swap_horiz_rounded,
      );
    }

    final pick = _pick;
    if (pick != null) {
      if (_torrent != null) return false;
      // a stream picked from the list: the others for this episode, looked up once
      final ep = _ep, key = '${ep?.season}/${ep?.number}';
      if (_bestRest.isEmpty && !widget.party && _swapFetchedFor != key) {
        _swapFetchedFor = key;
        final found = await _findBest(ep, like: pick);
        if (!mounted || id != _loadId) return false;
        bool same(AddonStream a, AddonStream b) => a.url == b.url && a.infoHash == b.infoHash && a.fileIdx == b.fileIdx && a.addon.id == b.addon.id;
        _bestRest = [for (final p in found) if (!same(p.stream, pick.stream)) p];
      }
      final wantedAt = _resumeTimestamp();
      if (!_nextBest(id, like: like)) return false;
      if (wantedAt != null) _resumeAt = wantedAt;
      _resumeOverride = wantedAt;
      say();
      return true;
    }
    final session = _session, l = _playingLink, seq = _openSeq;
    if (!_films || session == null || l == null || _sources.isEmpty || _source >= _sources.length || l.stream != _sources[_source]) return false;
    final wantedAt = _resumeTimestamp();
    session.giveUp(l, wholeSource: stalled);
    say();
    setState(() {
      _error = null;
      _failure = null;
      _loadingSources = true;
      _loadNote = stalled ? tr('That one stalled. Trying {label}…', {'label': label}) : tr("That one didn't start. Trying {label}…", {'label': label});
    });
    bool stop() => !mounted || id != _loadId || seq != _openSeq;
    final next = await session.firstHitLike(after: l, quality: like, stop: stop);
    if (!mounted || id != _loadId) return true;
    if (next == null || stop()) {
      setState(() {
        _loadingSources = false;
        _loadNote = null;
      });
      return false;
    }
    if (wantedAt != null) _resumeAt = wantedAt;
    _resumeOverride = wantedAt;
    setState(() => _loadNote = null);
    await _playLink(next, at: wantedAt);
    return true;
  }

  void _cancelHybrid() {
    _hybridTimer?.cancel();
    _hybridTimer = null;
    final h = _hybrid;
    final l = _hybridListener;
    if (h != null && l != null) h.state.removeListener(l);
    _hybridListener = null;
    h?.cancel();
    _hybrid = null;
  }

  Future<void> _startHybridBackground(
    int id,
    PlayerEpisode? ep, {
    bool bypassCache = false,
    bool bypassCooldown = false,
  }) async {
    if (!mounted || id != _loadId || _follower || widget.party || widget.server != null) return;
    if (Addons.streamAddons.isEmpty) return;
    final prev = _hybrid;
    if (prev != null && !bypassCache && !bypassCooldown) return;
    _cancelHybrid();
    try {
      final t = await Addons.target(widget.media, season: ep?.season, episode: ep?.number, anime: widget.anime?.anime);
      if (!mounted || id != _loadId) return;
      final year = int.tryParse(widget.media.year ?? '');
      final coord = HybridSourcesCoordinator(
        target: t,
        wantedTitles: [widget.media.title, if (widget.media.shown != widget.media.title) widget.media.shown],
        isMovie: !widget.media.isTv,
        wantedYear: year,
        wantedSeason: ep?.season,
        wantedEpisode: ep?.number,
      );
      void listener() {
        if (mounted && identical(_hybrid, coord)) setState(() {});
      }
      _hybrid = coord;
      _hybridListener = listener;
      coord.state.addListener(listener);
      await coord.start(bypassCache: bypassCache, bypassCooldown: bypassCooldown);
    } catch (_) {}
  }

  void _checkDurationGuard(Duration actual) {
    if (!AppSettings.durationGuard.value || _follower || widget.party || widget.server != null || _durationRejected) return;
    if (_source == -1 && _pick == null && _playingLink == null) return;
    final expected = widget.runtime;
    if (expected == null || expected <= 0) return;
    final ok = StreamMatch.isDurationPlausible(
      actual,
      expectedMinutes: expected,
      isMovie: !widget.media.isTv,
      isShortOrLive: widget.media.kind.toLowerCase().contains('short'),
    );
    if (ok) return;
    _durationRejected = true;
    final gotMin = (actual.inSeconds / 60).round();
    if (mounted) {
      showToast(
        context,
        Text(
          tr('Skipped wrong-length video ({got}m vs ~{exp}m) · switching source', {'got': gotMin, 'exp': expected}),
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        icon: Icons.warning_amber_rounded,
      );
    }
    _reportBadCurrentSource();
  }

  void _reportBadCurrentSource() {
    if (_follower) return _hostOnly();
    final id = _loadId;
    final currentPick = _pick;
    if (currentPick != null) {
      ReportedBadStreams.report(currentPick.stream);
      final host = Uri.tryParse(currentPick.stream.addon.base)?.host ?? currentPick.stream.addon.manifestUrl;
      if (host.isNotEmpty) ServerHealth.instance.recordFailure(host);
      final wantedAt = _resumeTimestamp();
      if (wantedAt != null) _resumeAt = wantedAt;
      _resumeOverride = wantedAt;
      if (_nextBest(id)) {
        showToast(context, Text(tr('Flagged bad source · switching to next…'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.flag_rounded);
        return;
      }
      if (!widget.embedded) {
        setState(() {
          _panel = false;
          _sourcesOverlay = true;
        });
        showToast(context, Text(tr('Flagged bad source · choose another source'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.flag_rounded);
      }
      return;
    }
    if (_films && _playingLink != null) {
      final host = Uri.tryParse(_playingLink!.stream?.url ?? '')?.host ?? '';
      if (host.isNotEmpty) ServerHealth.instance.recordFailure(host);
      final wantedAt = _resumeTimestamp();
      if (wantedAt != null) _resumeAt = wantedAt;
      _resumeOverride = wantedAt;
      final session = _session;
      final alt = session?.sources
          .expand((s) => s.links)
          .where((l) => l != _playingLink && l.state == FilmState.ready)
          .firstOrNull;
      if (alt != null) {
        showToast(context, Text(tr('Flagged bad source · switching to {name}…', {'name': alt.name}), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.flag_rounded);
        unawaited(_playLink(alt, at: wantedAt));
        return;
      }
      final hybridHits = _hybrid?.state.value.items ?? const <AddonPick>[];
      if (hybridHits.isNotEmpty) {
        _useBest(hybridHits);
        unawaited(_loadPicked(id));
        return;
      }
      if (!widget.embedded && Addons.streamAddons.isNotEmpty) {
        setState(() {
          _panel = false;
          _sourcesOverlay = true;
        });
      }
      return;
    }
    if (_films && _sources.isNotEmpty && _source < _sources.length) {
      unawaited(_moveOn(_sources[_source], _openSeq, id, busy: true));
    }
  }

  /// Nothing to play [ep] from by itself: its sources screen, to pick from.
  void _toSources(PlayerEpisode? ep) {
    if (widget.embedded) return;
    if (widget.mini) {
      // the small window has no page of its own to swap for the list
      showToast(
        context,
        Text(
          tr("Couldn't find a source for {value}", {'value': ep == null ? widget.media.shown : episodeLabel(ep.season, ep.number)}),
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        icon: Icons.error_outline_rounded,
      );
      widget.onClose?.call();
      return;
    }
    Navigator.of(context).pushReplacement(PageRouteBuilder(
      settings: const RouteSettings(name: SourcesPage.route),
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (_, _, _) => SourcesPage(media: widget.media, episode: ep, runtime: widget.runtime, anime: widget.anime),
      transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
    ));
  }

  /// Plays the picked stream. Another episode comes from the same addon, the same release when
  /// it has it. The exception is the Next episode button with "Autoplay the best source" on
  /// ([viaNext]): then every addon is asked and the best match by your autoplay order plays,
  /// staying with the source you had only when nothing fits. An episode picked in the list is
  /// never chosen for you. When nothing has the episode, its sources screen opens.
  Future<void> _loadPicked(int id, {bool viaNext = false}) async {
    final ep = _ep;
    var pick = _pick!;
    final t = pick.target;
    if (ep != null && (t.episode != ep.number || (!t.anime && t.season != ep.season))) {
      if (_follower) return; // the host sends the next episode's source
      AddonPick? next;
      if (viaNext && _playsBest) {
        setState(() => _loadNote = tr('Finding the best source…'));
        final found = await _findBest(ep, like: pick);
        if (!mounted || id != _loadId) return;
        _loadNote = null;
        if (found.isNotEmpty) {
          _useBest(found);
          next = found.first;
        }
      }
      if (next == null) {
        next = await Addons.follow(pick, ep.season, ep.number);
        if (!mounted || id != _loadId) return;
        // following what you picked: there's no "next best" lined up behind it
        _bestPicked = false;
        _bestRest = const [];
      }
      if (next == null) return _toSources(ep);
      pick = _pick = next;
    } else if (!_bestPicked && pick.rest.isNotEmpty) {
      _bestRest = [for (final s in pick.rest) AddonPick(s, t)];
      _bestTries = 0;
    }
    // a watch party's guest: the host's plugin runs here and finds this device's own link,
    // the one most like the host's (theirs is often only good for them)
    if (pick.stream.findHere) {
      final ref = pick.stream.plugin!;
      _againRest = const [];
      setState(() => _loadNote = tr("Finding the host's stream with {name}…", {'name': ref.name}));
      final found = await Addons.pluginAgain(pick);
      if (!mounted || id != _loadId) return;
      if (found.isEmpty) {
        if (widget.handoffFallback != null && !_handoffFallbackTried) {
          _handoffFallbackTried = true;
          setState(() => _loadNote = null);
          return _loadServer(id, widget.handoffFallback);
        }
        setState(() {
          _loadNote = null;
          _loadingSources = false;
          _error = Addons.canFind(ref)
              ? tr("{name} found nothing for this on your device. Ask the host to pick another source.", {'name': ref.name})
              : tr('The host plays this with {name}, a CloudStream extension you do not have on this device. Ask the host to pick another source.', {'name': ref.name});
        });
        return;
      }
      pick = _pick = found.first;
      _againRest = found.sublist(1);
      _againTries = 0;
    }
    // a torrent from the last episode stops downloading
    final was = _torrent;
    if (was != null && was != pick.stream.infoHash) {
      _torrent = null;
      unawaited(Torrents.release(was));
    }
    // a Usenet release from before, with something else to play now: the engine lets it go (the
    // next Usenet release's open lets go of it by itself, once that one is ready)
    if (!pick.stream.usenet) _releaseUsenet();
    // a Usenet release plays from your own providers through this device's engine: nobody else
    // in a room could play it
    if (pick.stream.usenet && widget.party) {
      setState(() {
        _loadingSources = false;
        _error = tr("Usenet sources play from your own providers, so they can't be played in a room. Pick another source.");
      });
      return;
    }
    if (pick.stream.torrent && AppSettings.disableTorrentDebrid.value) {
      setState(() {
        _loadingSources = false;
        _error = tr('Torrent and Debrid sources are disabled in Privacy settings.');
      });
      return;
    }
    // debrid on: the service fetches the torrent and hands back an HTTPS link, no P2P here
    final viaDebrid = pick.stream.torrent && Debrid.active;
    // P2P turned off since (the next episode's torrent, say): ask before the engine starts
    if (pick.stream.torrent && !viaDebrid && !await allowP2p(context)) {
      if (!mounted || id != _loadId) return;
      setState(() {
        _loadingSources = false;
        _error = tr('P2P streaming is off. Pick another source.');
      });
      return;
    }
    if (!mounted || id != _loadId) return;
    // Your room, through your debrid account: everyone there plays the link it makes. Asked
    // once per room; the sources list asks first, this catches every other way in (the next
    // episode, a source changed from the player, the room reopened after a restart).
    if (viaDebrid && _host && !await allowDebridInRoom(context)) {
      if (!mounted || id != _loadId) return;
      setState(() {
        _loadingSources = false;
        _error = tr('Not shared with the room. Pick another source.');
      });
      return;
    }
    if (!mounted || id != _loadId) return;
    final StreamSource src;
    if (viaDebrid) {
      final st = pick.stream;
      setState(() => _loadNote = tr('Getting it from {name}…', {'name': Debrid.name}));
      try {
        final f = await Debrid.resolve(st, season: widget.anime != null ? null : ep?.season, episode: ep?.number, episodeTitle: ep?.name);
        if (!mounted || id != _loadId) return;
        unawaited(Torrents.forgetPrepared());
        _loadNote = null;
        src = StreamSource(url: f.downloadUrl, server: st.sourceName, quality: st.quality, referrer: '', userAgent: '', hls: false);
      } catch (e) {
        if (!mounted || id != _loadId) return;
        if (_nextBest(id)) return;
        final why = '$e'.replaceFirst(RegExp(r'^\w*Exception[^:]*:\s*'), '').trim();
        setState(() {
          _loadNote = null;
          _loadingSources = false;
          _error = why.isEmpty || why.length > 140
              ? tr("{name} couldn't get this one. Try another source.", {'name': Debrid.name})
              : tr("{name} couldn't get this one: {why}. Try another source.", {'name': Debrid.name, 'why': why});
        });
        return;
      }
    } else if (pick.stream.torrent) {
      // peer to peer: our engine fetches it and the player streams it from 127.0.0.1
      final st = pick.stream;
      _watchTorrent(st.infoHash!);
      setState(() => _torrentNote = tr('Finding peers…'));
      try {
        // the season and episode are for a source that names no file (the built-in one): the
        // episode's file is then found by name. Anime has no season number here, as with debrid.
        final url = await Torrents.open(
          st.infoHash!,
          fileIdx: st.fileIdx,
          filename: st.filename,
          trackers: st.trackers,
          title: st.release,
          season: widget.anime != null ? null : ep?.season,
          episode: ep?.number,
          episodeTitle: ep?.name,
        );
        if (!mounted || id != _loadId) return;
        unawaited(_torrentSubtitles(st.infoHash!, id));
        unawaited(Torrents.forgetPrepared()); // ones only pointed at on the sources list go
        src = StreamSource(url: url, server: st.sourceName, quality: st.quality, referrer: '', userAgent: '', hls: false);
      } catch (e) {
        if (!mounted || id != _loadId) return;
        if (_nextBest(id)) return;
        setState(() {
          _loadingSources = false;
          _error = e is EpisodeNotInTorrent
              ? tr("This torrent doesn't have that episode. Try another source.")
              : tr('No peers for this torrent right now. Try another source.');
        });
        return;
      }
    } else if (pick.stream.usenet) {
      final opened = await _openUsenet(id, ep);
      if (opened == null) return;
      src = opened;
    } else {
      src = Addons.sourceOf(pick);
    }
    if (widget.anime == null && widget.media.tmdbKnown && !widget.media.isAddon && (!widget.media.isTv || ep != null)) {
      fetchSegments(tmdbId: widget.media.id, season: ep?.season, episode: ep?.number).then((s) {
        if (mounted && id == _loadId) {
          setState(() {
            _apiSegments = s;
            _recomputeSegments();
          });
        }
      });
    }
    setState(() {
      _sources = [src];
      _source = 0;
      _loadingSources = false;
      _loadNote = null;
      _serverState[src.server] = _Srv.ready;
    });
    await _playSource(src, at: _resumeAt);
    if (!mounted || id != _loadId) return;
    if (widget.anime != null) {
      // the anime servers' subtitles (MegaPlay, ReCloud…) and your addons', together
      _fetchAddonSubs(id);
      _useAnimeExtras(src, id);
    } else {
      _loadSubtitles(id, await _filmSubtitles(ep));
    }
  }

  // ── Usenet ──

  /// Opens the picked Usenet release in the engine, which the player then streams from
  /// 127.0.0.1. One that won't open is followed, with Automatic Usenet fallback on (Settings >
  /// Usenet), by the Usenet results listed after it, within the tries and the time allowed.
  /// Null when nothing opened (why is on screen) or this load was replaced.
  Future<StreamSource?> _openUsenet(int id, PlayerEpisode? ep) async {
    final goesOn = _usenetGoesOn && _usenetFallback != null;
    _usenetGoesOn = false;
    final fb = goesOn ? _usenetFallback! : (_usenetFallback = UsenetFallback.take(_pick!.stream));
    var pick = _pick!;
    var first = !goesOn;
    while (true) {
      final st = pick.stream;
      setState(() => _loadNote = first ? tr('Opening Usenet stream…') : fb.nextMessage());
      final clock = Stopwatch()..start();
      final trace = UsenetStartupTrace();
      try {
        final session = await UsenetPlay.open(st, season: widget.anime != null ? null : ep?.season, episode: ep?.number, allowance: fb.allowance(initial: first), trace: trace);
        // (a replacement opened after Automatic Usenet fallback was turned off isn't played)
        if (!mounted || id != _loadId || (!first && !fb.enabled)) {
          if (UsenetEngine.instance.owned == session.id) unawaited(UsenetEngine.instance.release(session.id));
          if (mounted && id == _loadId) {
            setState(() {
              _loadNote = null;
              _loadingSources = false;
              _error = tr('No more working Usenet releases. Pick another source.\n{failureMessage}', {'failureMessage': fb.failureMessage});
            });
          }
          return null;
        }
        fb.opened(clock.elapsed);
        _usenet = session;
        _usenetFrame = false;
        _usenetTrace = trace
          ..mark('resolved')
          ..mark('prepare');
        _pick = pick;
        unawaited(_usenetSubtitles(session, id));
        return StreamSource(url: session.url, server: st.sourceName, quality: st.quality, referrer: '', userAgent: '', hls: false);
      } catch (e) {
        if (!mounted || id != _loadId) return null;
        fb.failed(st, e, clock.elapsed);
        final next = fb.next();
        if (next != null) {
          pick = AddonPick(next, pick.target);
          first = false;
          continue;
        }
        if (_nextBest(id)) return null;
        setState(() {
          _loadNote = null;
          _loadingSources = false;
          _error = _usenetWhy(e, fb);
        });
        return null;
      }
    }
  }

  /// Why no Usenet release played, for the middle of the screen.
  static String _usenetWhy(Object e, UsenetFallback fb) {
    final why = UsenetPlay.explanation(e is UsenetEngineError ? e.kind : null);
    if (fb.attempts > 0) return tr('No more working Usenet releases. Pick another source.\n{why}', {'why': why ?? fb.failureMessage});
    return why ?? tr('{UsenetPlay}. Try another source.', {'UsenetPlay': UsenetPlay.shortReason(e).replaceAll(RegExp(r'[.\s]+$'), '')});
  }

  /// Subtitle files that came in the release, served by the engine.
  Future<void> _usenetSubtitles(UsenetSession session, int id) async {
    if (session.subtitles.isEmpty || !mounted || id != _loadId) return;
    final tracks = <sub.SubtitleTrack>[
      for (final (i, f) in session.subtitles.indexed)
        sub.subtitleTrack(
          'usenet-$i',
          'Built in',
          sub.exactLanguage(f.lang) ?? (f.lang.isEmpty ? 'und' : f.lang),
          f.url,
          release: f.filename,
          format: _subFormat(f.filename),
        ),
    ];
    setState(() => _builtIn = [..._builtIn.where((t) => _isBuiltIn(t.url)), ...tracks]);
    _pickBuiltIn(id);
  }

  static String _subFormat(String name) {
    final ext = name.split('.').last.toLowerCase();
    return ext == 'ssa' ? 'ass' : ext;
  }

  /// The Usenet release playing, if the player is on its engine address now.
  bool get _onUsenet {
    final u = _usenet;
    if (u == null || _sources.isEmpty || _source >= _sources.length) return false;
    return _sources[_source].url == u.url;
  }

  /// The first frame of a Usenet release: it plays with your providers (AVAILABLE on the
  /// sources list for two weeks, and counted in Settings > Usenet's statistics).
  void _usenetFirstFrame() {
    if (_usenetFrame || !_onUsenet) return;
    _usenetFrame = true;
    final s = _pick?.stream;
    if (s != null && s.usenet) UsenetPlay.played(s);
    final trace = _usenetTrace, session = _usenet;
    _usenetTrace = null;
    if (trace != null && session != null) unawaited(UsenetDiagnostics.instance.record(session, trace..mark('first_frame')));
  }

  /// The player gave a Usenet release up. The engine says whether the release itself is the
  /// trouble (articles gone or damaged on your providers, a provider refusing): then it is
  /// remembered as unplayable and, with Automatic Usenet fallback on, the next Usenet result
  /// plays from where this one stopped. Anything else goes the usual way ([_playerFailed]).
  Future<void> _usenetTrouble(pz.PlayerError e, {required bool ended}) async {
    final session = _usenet!, s = _pick?.stream, seq = _openSeq, id = _loadId;
    final d = await UsenetEngine.instance.diagnostics(session.id);
    if (!mounted || seq != _openSeq || id != _loadId || _usenet?.id != session.id) return;
    final kind = '${d?['streamFailure'] ?? ''}';
    if (s == null || !s.usenet || !UsenetPlay.permanentKinds.contains(kind)) {
      if (ended) await _playerFailed(e);
      return;
    }
    if (_usenetTrying) return;
    UsenetPlay.unplayable(s, kind);
    final fb = _usenetFallback;
    fb?.failed(s, UsenetEngineError(tr('Usenet stream stopped'), kind: kind, scope: kind.startsWith('provider') ? UsenetFailureScope.provider : UsenetFailureScope.source), Duration.zero);
    final next = fb?.next();
    if (next == null || _pick == null) {
      _startTimer?.cancel();
      setState(() {
        _error = UsenetPlay.explanation(kind) ?? tr('This Usenet release stopped. Try another source.');
        _loadingSources = false;
        _loadNote = null;
        _buffering = false;
        _veil = false;
      });
      _poke();
      return;
    }
    // the next release, from where this one stopped
    _usenetTrying = true;
    _resumeOverride = _position.value > const Duration(seconds: 1) ? _position.value : _resumeAt;
    _pick = AddonPick(next, _pick!.target);
    _usenetGoesOn = true;
    final why = UsenetPlay.shortReason(UsenetEngineError('', kind: kind)).replaceAll(RegExp(r'[.\s]+$'), '');
    _switch(tr('{why}. Trying the next release…', {'why': why}), () {});
    try {
      await _loadAndPlay();
    } finally {
      _usenetTrying = false;
    }
  }

  /// Lets the Usenet release go (another source plays, or the page goes).
  void _releaseUsenet() {
    final u = _usenet;
    _usenet = null;
    _usenetFrame = false;
    if (u != null && UsenetEngine.instance.owned == u.id) unawaited(UsenetEngine.instance.release(u.id));
  }

  // ── anime ──

  final _animeStreams = <String, AnimeStream>{}; // server name → its stream, with subtitles and skip times

  /// The servers on offer: the anime ones for anime, the film ones otherwise.
  List<({String name, String? audio, String? note})> get _servers => widget.server != null
      ? [(name: widget.server!.label, audio: null, note: widget.server!.note)]
      : _pick != null
      ? [
          (
            name: _pick!.stream.sourceName,
            audio: null,
            note: [?_pick!.stream.source, ?_pick!.stream.hdr, ?_pick!.stream.sizeLabel, if (_pick!.stream.cached) 'cached'].join(' · '),
          ),
        ]
      : widget.anime != null
      ? [for (final s in animeServersFor(widget.anime!.anime)) (name: s.name, audio: s.audio, note: tr(s.note))]
      // films: Movy's servers, for the dubbed-audio rows (the Sources menu has its own pane)
      : [
          for (final l in _session?.links ?? const <FilmLink>[])
            if (l.source.scraper == null && l.state != FilmState.dead) (name: l.name, audio: l.audio, note: null),
        ];

  bool get _films => widget.server == null && _pick == null && widget.anime == null;

  /// The other languages the source that's playing has, each on a link of its own (VidBolt can
  /// have twenty): one row per language, on the first of its links that hasn't failed. Movy's
  /// dubbed servers have their own rows.
  List<MenuAudio> get _linkLanguages {
    final now = _playingLink, session = _session;
    if (!_films || now == null || session == null || now.source.scraper == null) return const [];
    final seen = <String>{?now.audio?.toLowerCase()};
    return [
      for (final l in session.links)
        if (l.source == now.source && l != now && l.audio != null && l.state != FilmState.dead && seen.add(l.audio!.toLowerCase()))
          MenuAudio(
            title: tr(audioLabel(l.audio!)),
            detail: [l.name, if (l.quality.isNotEmpty) l.quality, ?l.format].join(' · '),
            onTap: () => _tapLink(l),
          ),
    ];
  }

  /// The languages the other links found offer to hear, and not this one (nor the playing
  /// source's other links, listed above them): read from their playlists or files, or as their
  /// source labels them. One row a language, on the best link that has it (one that played
  /// first, then in the Sources order); a pick switches to it with that sound chosen.
  List<MenuAudio> get _otherSourceLanguages {
    final now = _playingLink, session = _session;
    if (!_films || now == null || session == null) return const [];
    String? named(({String lang, String name}) t) {
      final code = t.lang.trim().toLowerCase();
      if (code.isNotEmpty && code != 'und' && code != 'mul') return sub.languageName(code);
      final n = t.name.trim();
      // (a name that isn't a language says nothing: "Audio 1", "Stereo", "Default")
      if (n.isEmpty || RegExp(r'^(audio|track|stereo|mono|default|main|original|surround|aac|ac3|eac3|dd)\b|^\d', caseSensitive: false).hasMatch(n)) return null;
      return n;
    }

    final have = {
      for (final t in _audioTracks) _audioName(t).toLowerCase(),
      if (now.source.scraper != null)
        for (final l in session.links)
          if (l.source == now.source && l != now && l.state != FilmState.dead && l.audio?.toLowerCase() != now.audio?.toLowerCase()) ?l.audio?.trim().toLowerCase(),
    };
    final found = <String, List<FilmLink>>{};
    for (final s in session.sources) {
      for (final l in s.links) {
        if (l == now || l.state == FilmState.dead || (l.source == now.source && l.audio != null)) continue;
        final names = <String>{
          for (final t in l.tracks ?? const <({String lang, String name})>[]) ?named(t),
          // (a link its source says is in a language, with no list of its own)
          if ((l.tracks?.isEmpty ?? true) && l.audio != null && audioLabel(l.audio!) == l.audio) l.audio!,
        };
        for (final n in names) {
          if (!have.contains(n.toLowerCase())) (found[n] ??= []).add(l);
        }
      }
    }
    int rank(FilmLink l) => l.state == FilmState.ready ? 0 : 1;
    return [
      for (final MapEntry(key: name, value: links) in (found.entries.toList()..sort((a, b) => a.key.compareTo(b.key))))
        () {
          final best = ([...links]..sort((a, b) => rank(a).compareTo(rank(b)))).first;
          final more = {for (final l in links) l.source}.length - 1;
          return MenuAudio(
            title: tr(name),
            detail: [best.source.name, if (best.source.scraper == null || best.name.isNotEmpty) best.name, if (more > 0) trn(more, 'and {n} more source', 'and {n} more sources')].join(' · '),
            onTap: () {
              _audioWanted = name; // (put on when its tracks are known: _audioByLanguage)
              _audioSetFor = -1;
              _tapLink(best);
            },
          );
        }(),
    ];
  }

  /// While the first link is being found: which source it's on.
  String? get _searchNote {
    final session = _session;
    if (!_loadingSources || !_films || session == null) return null;
    final list = session.sources;
    if (_allAtOnce) {
      // (Movy isn't counted: it has nothing to look up, its servers are known from the start)
      final done = list.where((s) => !s.isMovy && (s.state == FilmState.ready || s.state == FilmState.dead)).length;
      return trn(list.length, 'Asking all {n} sources at once  ·  {done} answered', 'Asking all {n} sources at once  ·  {done} answered', {'done': done});
    }
    for (var i = 0; i < list.length; i++) {
      final s = list[i];
      final l = s.links.where((l) => l.state == FilmState.trying).firstOrNull;
      if (s.state == FilmState.trying || l != null) {
        return tr('Trying {value}  ·  {n} of {n2}', {'value': s.isMovy && l != null ? l.name : s.source.name, 'n': i + 1, 'n2': list.length});
      }
    }
    return null;
  }

  /// Anime: the anime servers in order, each with a 2.5 s head start, as for films. The dub
  /// first when that's what was last picked (falling back to the original when there's none),
  /// otherwise the original only. Subtitles and skip times come with whichever stream plays.
  Future<void> _loadAnime(int id) async {
    _fetchAddonSubs(id);
    final all = animeServersFor(widget.anime!.anime);
    final want = AppSettings.animeAudio.value;
    final dub = want.isNotEmpty && all.any((s) => s.audio == want);
    final baseOrder = [...all.where((s) => dub ? s.audio == want : s.audio == null), if (dub) ...all.where((s) => s.audio == null)];
    final preferredName = widget.initialServer;
    final order = preferredName == null || preferredName.isEmpty
        ? baseOrder
        : [
            ...baseOrder.where((s) => s.name == preferredName),
            ...baseOrder.where((s) => s.name != preferredName),
          ];
    final first = Completer<StreamSource?>();
    final asked = <Future<void>>[];
    for (final server in order) {
      if (first.isCompleted || !mounted || id != _loadId || _userPicked) break;
      final f = _resolveAnime(server, id).then((s) {
        if (s != null && !first.isCompleted) first.complete(s);
      });
      asked.add(f);
      await Future.any([f, Future<void>.delayed(const Duration(milliseconds: 2500))]);
    }
    if (!first.isCompleted) {
      unawaited(Future.wait(asked).then((_) {
        if (!first.isCompleted) first.complete(null);
      }));
    }
    final found = await first.future;
    if (!mounted || id != _loadId || _userPicked) return;
    if (found == null) {
      if (widget.handoffFallback != null && !_handoffFallbackTried) {
        _handoffFallbackTried = true;
        return _loadServer(id, widget.handoffFallback);
      }
      if (!_follower && Addons.streamAddons.isNotEmpty) {
        setState(() => _loadNote = 'Checking installed extensions…');
        final foundExt = await _findBest(_ep);
        if (!mounted || id != _loadId || _userPicked) return;
        if (foundExt.isNotEmpty) {
          _useBest(foundExt);
          return _loadPicked(id);
        }
      }
      setState(() {
        _loadNote = null;
        _loadingSources = false;
        _subsLoading = false;
        _error = tr('No sources found');
      });
      return;
    }
    setState(() {
      _loadingSources = false;
      _source = _sources.indexOf(found);
    });
    await _playSource(found, at: _resumeAt);
    _useAnimeExtras(found, id);
  }

  Future<StreamSource?> _resolveAnime(AnimeServer server, int id) async {
    final have = _sources.where((s) => s.server == server.name).firstOrNull;
    if (have != null) return have;
    setState(() => _serverState[server.name] = _Srv.loading);
    final sw = Stopwatch()..start();
    final found = await server.fetch(widget.anime!.anime, _ep?.number ?? 1);
    sw.stop();
    if (!mounted || id != _loadId) return null;
    setState(() {
      _serverState[server.name] = found == null ? _Srv.dead : _Srv.ready;
      if (found != null) {
        final ms = sw.elapsedMilliseconds;
        _serverPing[server.name] = ms < 1 ? 1 : ms;
        _sources.add(found.source);
        _animeStreams[server.name] = found;
      } else {
        _serverPing.remove(server.name);
      }
    });
    // a newly resolved source may carry subtitles the playing source doesn't — refresh the
    // merged subtitle list so they show up immediately
    if (found != null && found.subtitles.isNotEmpty && _source >= 0 && _source < _sources.length) {
      _useAnimeExtras(_sources[_source], id);
    }
    return found?.source;
  }

  int _subsSweep = -1; // the load whose subtitle servers were asked

  /// Resolves, in the background, every subtitle-carrying server not yet asked (ones still
  /// loading add theirs when they land). Each one that answers refreshes the merged menu.
  Future<void> _sweepSubtitles(int id) async {
    final rest = [
      for (final s in animeServersFor(widget.anime!.anime))
        if (s.subtitles && !_animeStreams.containsKey(s.name) && _serverState[s.name] == null) s,
    ];
    if (rest.isEmpty) return;
    _animeSubJobs++;
    try {
      await Future.wait(rest.map((s) => _resolveAnime(s, id)));
    } finally {
      _finishAnimeSubJob(id);
    }
  }

  /// The skip times from the playing source, and subtitles aggregated from every resolved source
  /// (so you always get the full subtitle menu, whichever server is playing the video).
  void _useAnimeExtras(StreamSource src, int id) {
    if (!mounted || id != _loadId) return;
    final s = _animeStreams[src.server]; // null for a source picked from your addons
    if (s != null) setState(() => _segments = s.segments);
    // once per episode: ask every server that carries subtitles, so their tracks join the menu
    // without anyone opening them
    if (_subsSweep != id) {
      _subsSweep = id;
      unawaited(_sweepSubtitles(id));
    }
    // merge subtitles from all resolved sources, the playing source first; the same file once
    final seen = <String>{};
    final all = <sub.SubtitleTrack>[];
    for (final name in [src.server, ..._animeStreams.keys.where((k) => k != src.server)]) {
      for (final t in _animeStreams[name]?.subtitles ?? const <sub.SubtitleTrack>[]) {
        if (seen.add(t.url)) all.add(t);
      }
    }
    for (final t in _addonSubs) {
      if (seen.add(t.url)) all.add(t);
    }
    // (the sites' last: the servers' own are timed to the video playing; these fill in languages)
    for (final t in _siteSubs) {
      if (seen.add(t.url)) all.add(t);
    }
    _loadSubtitles(id, all);
  }

  Future<void> _pickAnime(AnimeServer server) async {
    if (_serverState[server.name] == _Srv.loading) return;
    final id = _loadId;
    final wantedAt = _resumeTimestamp();
    if (wantedAt != null) _resumeAt = wantedAt;
    _userPicked = true;
    AppSettings.animeAudio.set(server.audio ?? ''); // the next episode starts in the same language
    final found = await _resolveAnime(server, id);
    if (!mounted || id != _loadId) return;
    if (found == null) {
      showToast(
        context,
        Text(tr("{name} doesn't have this one", {'name': server.name}), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        icon: Icons.error_outline_rounded,
      );
      return;
    }
    final i = _sources.indexOf(found);
    if (_loadingSources) {
      setState(() {
        _loadingSources = false;
        _error = null;
        _source = i;
      });
      await _playSource(found, at: wantedAt);
      _useAnimeExtras(found, id);
    } else {
      _pickSource(i, at: wantedAt);
    }
  }

  /// A server picked from the Sources list or a dubbed audio row, by name.
  void _pickNamed(String name) {
    if (widget.anime != null) {
      final s = animeServers.where((x) => x.name == name).firstOrNull;
      if (s != null) _pickAnime(s);
    } else {
      final l = _session?.links.where((x) => x.source.scraper == null && x.name == name).firstOrNull;
      if (l != null) _tapLink(l);
    }
  }

  /// The next anime episode, while there is one out.
  void _animeNext() {
    final t = widget.anime!, ep = _ep;
    final n = (ep?.number ?? 1) + 1;
    if (ep == null || (t.episodes != null && n > t.episodes!)) {
      showToast(context, Text(tr("That's the latest episode"), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.check_rounded);
      return;
    }
    _saveProgress();
    _finishedOnMoving();
    _switch(tr('Loading E{n}', {'n': n}), () {
      _ep = PlayerEpisode(season: 0, number: n, name: t.names[n]);
      _upNext = null;
      _episodes = false;
      _subOffset = 0;
    });
    _poke();
    _nextPressed = true;
    _loadAndPlay();
    _partyReport(position: Duration.zero);
  }

  /// Plays [l], which answered: the first one, or in place of what's on.
  /// [at]: where to start it, in place of where the film was left last time (carrying on after
  /// a link that failed in the middle of a film).
  Future<void> _playLink(FilmLink l, {Duration? at}) async {
    final src = l.stream;
    if (src == null || !mounted) return;
    final wantedAt = _resumeTimestamp(candidate: at ?? _resumeOverride);
    _resumeOverride = null;
    if (wantedAt != null) _resumeAt = wantedAt;
    var i = _sources.indexOf(src);
    if (i < 0) {
      _sources.add(src);
      i = _sources.length - 1;
    }
    _playingLink = l;
    if (_loadingSources || i == _source) {
      // nothing is playing yet
      setState(() {
        _loadingSources = false;
        _error = null;
        _source = i;
      });
      await _playSource(src, at: wantedAt);
    } else {
      _pickSource(i, at: wantedAt);
    }
    _partyReport();
  }

  /// From the Sources menu (or a dubbed audio row): check that link now and switch to it. The
  /// start-up search stops here.
  Future<void> _tapLink(FilmLink l) async {
    final session = _session;
    if (session == null || (_pick == null && l == _playingLink)) return;
    final id = _loadId;
    final wantedAt = _resumeTimestamp();
    if (wantedAt != null) _resumeAt = wantedAt;
    _userPicked = true;
    _startTimer?.cancel();
    _wanted = l;
    final src = await session.open(l);
    if (!mounted || id != _loadId || _wanted != l) return;
    _wanted = null;
    if (src == null) {
      final what = l.source.scraper == null ? l.name : tr('{name} on {name2}', {'name': l.name, 'name2': l.source.name});
      final msg = l.format == 'DASH' && !session.dash ? tr("{what} is DASH, which this player can't play", {'what': what}) : tr("{what} isn't playing this one", {'what': what});
      showToast(context, ownText(msg, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
      return;
    }
    _pick = null;
    _bestRest = const [];
    _bestTries = 0;
    await _playLink(l, at: wantedAt);
  }

  int _subsPicked = -1; // the load whose subtitle was picked automatically

  void _loadSubtitles(int id, List<sub.SubtitleTrack> tracks) {
    try {
      if (!mounted || id != _loadId) return;
      setState(() {
        _subtitleTracks = _withStreamSubs(tracks);
        _subsLoading = widget.anime != null && _animeSubJobs > 0;
      });
      // with Auto-enable subtitles on, the first track in the Settings language (none in it: off)
      if (_follower && !_ownSubs) {
        _partyFollow(); // the host's subtitle, not ours
      } else if (_restoreSub != null && !_subsChosen) {
        _resumeSubtitle(id);
      } else if (AppSettings.subtitlesEnabled && !_subsChosen && _subsPicked != id && _activeSubTrack?.provider != 'Built in') {
        // once per episode: later refreshes (anime servers adding their tracks) keep what's on,
        // or off. (By what is heard: once its language is known, and only for one you don't know)
        final knows = Understood.used ? _soundUnderstood : false;
        if (knows == false) {
          _pickFromFiles(id);
        } else if (knows == true) {
          _foreignParts();
        }
      }
    } catch (_) {}
  }

  /// The automatic subtitle: the file in your language that suits the video best ([_bestFirst]),
  /// and when that one won't load, the next (up to five), before saying it couldn't. Stops as soon as another
  /// is picked (by you, or by a newer load). It used to try the first only, and one link that
  /// failed left a film with no subtitles while others in your language were in the list (which
  /// file comes first changes with which sites answered in time).
  Future<void> _autoSubtitle(int id, List<sub.SubtitleTrack> mine) async {
    final real = mine.where((t) => !t.translated).toList();
    final order = real.isNotEmpty ? await _bestFirst(id, real) : mine.take(1).toList();
    if (order == null) return; // (another was picked meanwhile)
    sub.SubtitleTrack? first;
    var tried = 0;
    for (final t in order) {
      if (tried >= 5) break;
      if (_subFailed.contains(t.url)) continue;
      tried++;
      first ??= t;
      final seq = _subSeq;
      if (await _setSubtitleTrack(t, quiet: true)) return;
      if (!mounted || id != _loadId || _subsChosen || _subSeq != seq + 1) return;
      SubLog.line('  the automatic pick tries the next ${t.language} file');
    }
    if (first == null || !mounted || id != _loadId) return;
    showToast(
      context,
      ownText(
        tried == 1 ? tr("Couldn't load {language} subtitles from {provider}. Try another.", {'language': tr(first.language), 'provider': first.provider}) : trn(tried, "Couldn't load any of {n} {language} subtitles. Try another.", "Couldn't load any of {n} {language} subtitles. Try another.", {'language': tr(first.language)}),
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      icon: Icons.error_outline_rounded,
    );
  }

  /// [mine], the ones that suit this video best first (subtitle_choice.dart). Five are fetched
  /// and looked into, those whose names suit it first, and five more (twice at most) while none
  /// is for a video this long; the rest stay behind them as they were. Null when another subtitle
  /// was picked, or another video opened, while it looked. Three at a time: a site asked for
  /// six at once refused some of them.
  ///
  /// It waits for the slow sites 2.5 seconds at most once one has answered, and on mpv for the
  /// video to start, so its real length is known (there is nothing to read before that). Media3
  /// and a TV's own player take a file without a stop only as the video opens: there the title's
  /// running time has to do until the video has started.
  Future<List<sub.SubtitleTrack>?> _bestFirst(int id, List<sub.SubtitleTrack> mine) async {
    final seq = _subSeq;
    bool over() => !mounted || id != _loadId || _subsChosen || _subSeq != seq;
    final own = _ownFiles, ownUrls = {for (final t in own) t.url};
    final name = _pick?.stream.filename;
    final open = mine.where((t) => !_subFailed.contains(t.url)).toList();
    final all = byName(open.where((t) => t.lang == open.first.lang).toList(), videoName: name, own: ownUrls);
    if (all.length < 2) return mine;
    final got = <String, SubtitleCandidate>{};
    Future<void> look(sub.SubtitleTrack t) async {
      try {
        got[t.url] = SubtitleCandidate(t, _spans(parseCues(_subCache[t.url] ??= await sub.fetchSubtitleContent(t))));
      } catch (e) {
        SubLog.line('CHOICE ${t.provider} ${SubLog.clip(t.release, 50)}: would not load ($e)');
      }
    }

    // a file that came with the stream, in another language: in time with it, so a guide to the rest
    final guide = own.where((t) => !all.any((f) => f.url == t.url)).firstOrNull;
    const step = Duration(milliseconds: 100), each = 5;
    var ranked = const <SubtitleScore>[];
    for (var round = 0; round < 3 && round * each < all.length; round++) {
      final waiting = [...all.skip(round * each).take(each), if (round == 0) ?guide];
      final before = got.length;
      var lanes = 3;
      for (var n = lanes; n > 0; n--) {
        unawaited(() async {
          while (waiting.isNotEmpty && !over()) {
            await look(waiting.removeAt(0));
          }
          lanes--;
        }());
      }
      for (var i = 0, since = 0; lanes > 0 && i < 80 && since < 25; i++) {
        await Future<void>.delayed(step);
        if (over()) return null;
        if (got.length > before) since++;
      }
      waiting.clear();
      for (var i = 0; i < 200 && !_notMpv && !_started; i++) {
        await Future<void>.delayed(step);
        if (over()) return null;
      }
      if (over()) return null;
      final exact = _started && _duration.value > Duration.zero;
      final minutes = _ep?.runtime ?? (_ep == null ? widget.runtime : null);
      final length = exact ? _duration.value.inMilliseconds / 1000 : (minutes == null || minutes <= 0 ? null : minutes * 60.0);
      ranked = rankSubtitles(
        [for (final t in all) ?got[t.url]],
        length: length,
        rough: !exact,
        videoName: name,
        own: ownUrls,
        reference: guide == null ? null : got[guide.url]?.lines,
      );
      if (ranked.isNotEmpty && suits(ranked.first.file, length, rough: !exact)) break;
    }
    for (final s in ranked) {
      SubLog.line('CHOICE ${s.score.toStringAsFixed(0)}: ${s.file.track.provider} ${SubLog.clip(s.file.track.release, 50)}${s.why.isEmpty ? '' : ' (${s.why})'}');
    }
    final best = [for (final s in ranked) s.file.track];
    return [...best, ...mine.where((t) => !best.any((b) => b.url == t.url))];
  }

  static List<Span> _spans(Iterable<SyncCue> cues) => [for (final c in cues) (c.start, c.end)];

  /// The subtitle files that came with the stream playing (a source's own captions, a torrent's
  /// files): made for this very video, so the others can be timed by them. Whole ones only.
  List<sub.SubtitleTrack> get _ownFiles => [
    if (_source < _sources.length) ..._sources[_source].subtitles,
    ..._builtIn.where((t) => !_isBuiltIn(t.url)),
  ].where((t) => !t.translated && !Understood.partial(t)).toList();

  /// [tracks] with the playing link's own subtitle files first (a Cinejoy server's captions, made
  /// for that very stream), in place of any other link's.
  List<sub.SubtitleTrack> _withStreamSubs(List<sub.SubtitleTrack> tracks) {
    final own = _sources.isEmpty || _source >= _sources.length ? const <sub.SubtitleTrack>[] : _sources[_source].subtitles;
    final rest = tracks.where((t) => !sub.fromStream(t));
    if (own.isEmpty && rest.length == tracks.length) return tracks;
    return [...own, ...rest];
  }

  /// The subtitle you had when you left this film or episode, to put back (WatchEntry.subtitle).
  Map<String, dynamic>? _restoreSub;

  /// What to remember with your progress: the subtitle on, "off" if you turned them off, or null
  /// when nothing was chosen (Settings decides next time).
  Map<String, dynamic>? get _subMemo {
    final t = _activeSubTrack;
    if (t != null) {
      return {
        'id': t.id,
        'provider': t.provider,
        'lang': t.lang,
        'language': t.language,
        'release': t.release,
        'url': t.url,
        'format': t.format,
        if (t.translated) 'translated': true,
        // the timing is the automatic sync's, not yours (see _loadAndPlay)
        if (_autoOffset != null && _autoOffset == _subOffset) 'autoSync': true,
      };
    }
    return _subsChosen ? const {'off': true} : null;
  }

  /// Puts back the subtitle (and its delay) you had: the same file from the list when it's there,
  /// otherwise straight from its link. If it can't be loaded any more, Settings' default takes over.
  Future<void> _resumeSubtitle(int id) async {
    final r = _restoreSub;
    if (r == null) return;
    if (r['off'] == true) {
      _restoreSub = null;
      _subsChosen = true;
      await _setSubtitleTrack(null);
      return;
    }
    final url = '${r['url'] ?? ''}';
    if (url.isEmpty) {
      _restoreSub = null;
      return;
    }
    if (_isBuiltIn(url)) return; // waits for the file's own tracks (_pickBuiltIn)
    _restoreSub = null;
    final listed = _subtitleTracks.where((t) => t.url == url || (t.provider == r['provider'] && t.id == r['id'])).firstOrNull;
    final track = listed ??
        sub.SubtitleTrack(
          id: '${r['id'] ?? url}',
          provider: '${r['provider'] ?? 'Subtitles'}',
          lang: '${r['lang'] ?? 'und'}',
          language: '${r['language'] ?? 'Subtitles'}',
          release: '${r['release'] ?? ''}',
          url: url,
          format: '${r['format'] ?? 'srt'}',
          translated: r['translated'] == true,
        );
    _subsChosen = true;
    await _setSubtitleTrack(track);
    if (!mounted || id != _loadId || _activeSubTrack != null) return;
    // gone from where it came from: Settings' default, at no delay
    _subsChosen = false;
    if (_subOffset != 0) {
      setState(() => _subOffset = 0);
      _applySubDelay();
    }
    _loadSubtitles(id, _subtitleTracks);
  }

  int _subSeq = 0; // the newest pick; an older one that finishes late is dropped
  Timer? _subCheckTimer;
  Timer? _syncTimer;

  static String _secs(Duration d) => '${(d.inMilliseconds / 1000).toStringAsFixed(2)}s';

  /// Puts [track] on (null: off). True once it's on; false when it couldn't be loaded (said so
  /// unless [quiet]) or another was picked meanwhile.
  Future<bool> _setSubtitleTrack(sub.SubtitleTrack? track, {bool quiet = false}) async {
    final seq = ++_subSeq;
    SubLog.line(track == null
        ? 'PICK off'
        : 'PICK ${track.language} · ${track.provider} · ${track.format}${track.translated ? ' · translated' : ''} · ${SubLog.clip(track.release, 50)} · ${SubLog.clip(track.url, 90)}');
    _embeddedSid = null;
    if (track != null && _isBuiltIn(track.url)) {
      // a track inside the video file: the player already has it
      final sid = track.url.substring(8);
      _subPath = null;
      _autoSyncLeaves(); // (in time already; and it may be the one listened to)
      try {
        if (_notMpv) {
          final t = _player.state.tracks.subtitle.where((x) => x.id == sid).firstOrNull;
          if (t != null) await _player.selectSubtitleTrack(t);
        } else {
          await _player.command(['change-list', 'sub-files', 'clr', '']);
          await _player.setProperty('sid', sid);
        }
      } catch (e) {
        SubLog.line('  built-in #$sid FAILED: $e');
      }
      _embeddedSid = sid;
      if (mounted) setState(() { _activeSubTrack = track; _subtitle = track.language; _cues = const []; _insightCues = const []; });
      _partyReport();
      unawaited(_checkSubs('after pick'));
      return true;
    }
    if (track == null) {
      _subPath = null;
      _autoSyncStop();
      if (!_notMpv && _secondarySubPath == null) {
        await _player.command(['change-list', 'sub-files', 'clr', '']);
        await _player.selectSubtitleTrack(pz.SubtitleTrack.off);
      } else if (!_notMpv) {
        await _player.setProperty('sid', 'no');
      } else {
        await _player.selectSubtitleTrack(pz.SubtitleTrack.off);
      }
      if (mounted) setState(() { _activeSubTrack = null; _subtitle = 'Off'; _cues = const []; _insightCues = const []; });
      _syncTimer?.cancel();
      _partyReport();
      return true;
    }
    try {
      if (track.translated && !_subCache.containsKey(track.url) && mounted) {
        showToast(context, Text(tr('Translating subtitles to {tr}…', {'tr': tr(track.language)}), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.translate_rounded);
      }
      final sw = Stopwatch()..start();
      final cached = _subCache.containsKey(track.url);
      final content = _subCache[track.url] ??= await sub.fetchSubtitleContent(track);
      if (seq != _subSeq || !mounted) {
        SubLog.line('  dropped: another subtitle was picked while this one loaded');
        return false;
      }
      final cues = parseCues(content);
      _insightCues = AnimeInSight.parseCues(content);
      SubLog.line('  ${cached ? 'cached' : 'downloaded in ${sw.elapsedMilliseconds} ms'}: ${content.length} chars, ${cues.length} lines'
          '${cues.isEmpty ? '' : ' from ${cues.first.start.toStringAsFixed(1)}s to ${cues.last.end.toStringAsFixed(1)}s'}, starts "${SubLog.clip(content, 50)}"');
      if (cues.isEmpty) SubLog.line('  WARNING: no lines could be read from it');
      final path = await _writeSub(track, content);
      // a timing auto-sync worked out belonged to the file before: this one starts from none. It
      // used to keep it, and a file auto-sync then couldn't time sat that far off, out of sight,
      // until the player was opened again (the user's Android TV, 2026-12-11, both engines). A
      // timing you set yourself stays.
      if (_autoOffsetFor != track.url && _autoOffset != null && (_subOffset - _autoOffset!).abs() < .01 && _subOffset != 0) {
        SubLog.line('  the ${_subOffset}s auto-sync set for the file before is taken off');
        _autoOffset = null;
        if (mounted) setState(() => _subOffset = 0);
        _applySubDelay();
      }
      _subPath = path;
      _subRetried = null;
      _subLooks = 0;
      final mpv = _player;
      if (_notMpv) {
        // (a video not open yet takes the file with its open: see _open)
        await mpv.addSubtitleFile(Uri.file(path).toString(), title: track.language, language: track.lang);
        SubLog.line('  handed to ${_tvPlayer ? "the TV's player" : 'Media3'}: ${path.split(Platform.pathSeparator).last}');
      } else {
        if (_secondarySubPath == null) await mpv.setProperty('sub-files', path);
        await mpv.command(['sub-add', path, 'select', track.language, track.lang]);
        SubLog.line('  handed to mpv: ${path.split(Platform.pathSeparator).last}');
        await _dropOtherSubs(path);
      }
      if (mounted) setState(() { _activeSubTrack = track; _subtitle = track.language; _cues = cues; });
      _autoSyncStart();
      _warnIfShort(cues);
      _partyReport();
      unawaited(_checkSubs('after pick'));
      if (SubLog.enabled) _syncTimer ??= Timer.periodic(const Duration(seconds: 8), (_) => _syncProbe());
      return true;
    } catch (e) {
      SubLog.line('  FAILED: $e');
      _subFailed.add(track.url);
      if (mounted && seq == _subSeq && !quiet) {
        showToast(
          context,
          Text(tr("Couldn't load {language} subtitles from {provider}. Try another.", {'language': tr(track.language), 'provider': track.provider}), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          icon: Icons.error_outline_rounded,
        );
      }
      return false;
    }
  }

  /// What mpv has for subtitles, written to the log; and if the file you picked isn't the one
  /// selected (a reload can leave another track on, or none), it's put back.
  Future<void> _checkSubs(String why, {bool retried = false}) async {
    if (_notMpv) return _checkSubsMedia3(why);
    final mpv = _player;
    final path = _subPath;
    String norm(String x) => x.replaceAll('\\', '/').toLowerCase();
    try {
      Future<String> get(String name) async => (await mpv.getProperty(name)) ?? '';
      final n = int.tryParse(await get('track-list/count')) ?? 0;
      final rows = <String>[];
      String? ours;
      var oursOn = false;
      for (var i = 0; i < n; i++) {
        if (await get('track-list/$i/type') != 'sub') continue;
        final id = await get('track-list/$i/id');
        final ext = await get('track-list/$i/external') == 'yes';
        final file = await get('track-list/$i/external-filename');
        final on = await get('track-list/$i/selected') == 'yes';
        final lang = await get('track-list/$i/lang');
        final codec = await get('track-list/$i/codec');
        final def = await get('track-list/$i/default') == 'yes';
        rows.add('#$id${on ? '(on)' : ''} ${ext ? 'file ${file.split(RegExp(r'[\\/]')).last}' : 'in-stream${def ? ' default' : ''}'} $lang $codec');
        if (path != null && ext && norm(file) == norm(path)) {
          ours = id;
          if (on) oursOn = true;
        }
      }
      SubLog.line('CHECK ($why): sid=${await get('sid')} sub-delay=${await get('sub-delay')} visible=${await get('sub-visibility')} '
          'offset=$_offset yours=$_subOffset · ${rows.isEmpty ? 'no subtitle tracks' : rows.join(' | ')}');
      if (_embeddedSid != null) {
        if (await get('sid') != _embeddedSid) {
          SubLog.line('  FIX: built-in #$_embeddedSid was not on, selecting it');
          await mpv.setProperty('sid', _embeddedSid!);
        }
        return;
      }
      if (path == null) return;
      if (ours == null) {
        // mpv may still be loading it with the video: look again before adding a second copy
        if (!retried) {
          _subCheckTimer?.cancel();
          _subCheckTimer = Timer(const Duration(milliseconds: 1500), () => _checkSubs('look again', retried: true));
          return;
        }
        SubLog.line('  FIX: your subtitle file was not loaded, adding it again');
        await mpv.command(['sub-add', path, 'select']);
      } else if (!oursOn) {
        SubLog.line('  FIX: your subtitle file was loaded but not on, selecting #$ours');
        await mpv.setProperty('sid', ours);
      }
    } catch (e) {
      SubLog.line('CHECK ($why) failed: $e');
    }
  }

  String? _subRetried; // the subtitle file Media3 was handed a second time (never a third)
  int _subLooks = 0; // times Media3 was looked at again for the file just picked, while it reloaded

  /// The same check on a Media3 player, through what it reports itself: the track that should
  /// be on is on, and with subtitles off nothing is (Media3 turns a file's default track on by
  /// itself).
  Future<void> _checkSubsMedia3(String why) async {
    try {
      final tracks = _player.state.tracks.subtitle;
      final on = _player.state.track.subtitle;
      final onId = on == null || on.id == 'no' ? null : on.id;
      SubLog.line('CHECK ($why, ${_tvPlayer ? 'the TV' : 'Media3'}${_player.mpvCore ? ' on mpv' : ''}): on=${onId ?? '-'} yours=${_embeddedSid ?? _subPath?.split(Platform.pathSeparator).last ?? '-'} '
          '· ${tracks.isEmpty ? 'no subtitle tracks' : tracks.map((t) => '#${t.id}${t.isExternal ? ' file' : ''} ${t.language ?? ''}').join(' | ')}');
      final sid = _embeddedSid;
      if (sid != null) {
        final t = tracks.where((x) => x.id == sid).firstOrNull;
        if (t != null && onId != sid) await _player.selectSubtitleTrack(t);
        return;
      }
      final path = _subPath;
      if (path == null) {
        if (onId != null && _activeSubTrack == null) await _player.selectSubtitleTrack(pz.SubtitleTrack.off);
        return;
      }
      if (tracks.isEmpty && _player.state.tracks.audio.isEmpty) return; // nothing is loaded yet
      final uri = Uri.file(path).toString();
      final name = path.split(Platform.pathSeparator).last;
      final ours = tracks.where((x) => x.isExternal && (x.uri == uri || (x.uri ?? '').endsWith(name))).firstOrNull;
      if (ours != null) {
        // (an earlier file can still be attached, and Media3 may have put that one on)
        if (ours.id != onId) await _player.selectSubtitleTrack(ours);
      } else if (why == 'after pick' || (_buffering && _subLooks < 8)) {
        // Media3 is preparing the video again with the file, and still lists the tracks from
        // before: look once that has had time, and again while the video is still loading (a TV
        // reloading slowly isn't a file that failed: handing it over again then started yet
        // another reload). (Handing it over again now, as this did, spent the one retry before
        // there was anything to retry.)
        _subLooks++;
        _subCheckTimer?.cancel();
        _subCheckTimer = Timer(const Duration(milliseconds: 2500), () => _checkSubs('look again'));
      } else if (_subRetried != path) {
        _subRetried = path;
        SubLog.line('  FIX: your subtitle file was not loaded, handing it over again');
        await _player.addSubtitleFile(Uri.file(path).toString(), title: _activeSubTrack?.language, language: _activeSubTrack?.lang);
      }
    } catch (e) {
      SubLog.line('CHECK ($why) failed: $e');
    }
  }

  /// Removes subtitle files mpv still holds from earlier picks (and second copies of [keep]).
  Future<void> _dropOtherSubs(String keep) async {
    final mpv = _player;
    String norm(String x) => x.replaceAll('\\', '/').toLowerCase();
    try {
      Future<String> get(String name) async => (await mpv.getProperty(name)) ?? '';
      final n = int.tryParse(await get('track-list/count')) ?? 0;
      final drop = <String>[];
      var kept = false;
      final keepSec = _secondarySubPath == null ? null : norm(_secondarySubPath!);
      for (var i = 0; i < n; i++) {
        if (await get('track-list/$i/type') != 'sub' || await get('track-list/$i/external') != 'yes') continue;
        final id = await get('track-list/$i/id');
        final fileNorm = norm(await get('track-list/$i/external-filename'));
        final mine = fileNorm == norm(keep) || (keepSec != null && fileNorm == keepSec);
        final on = await get('track-list/$i/selected') == 'yes';
        if (mine && (!kept || on) && !drop.contains(id)) {
          kept = true;
          continue;
        }
        drop.add(id);
      }
      for (final id in drop) {
        await mpv.command(['sub-remove', id]);
      }
      if (drop.isNotEmpty) SubLog.line('  removed old subtitle tracks ${drop.map((d) => '#$d').join(', ')}');
    } catch (e) {
      SubLog.line('  removing old tracks failed: $e');
    }
  }

  /// A file whose lines stop long before the film ends is for something else (a making-of, a
  /// trailer, another film of the same name): it looks like nothing was added, so say so.
  void _warnIfShort(List<SyncCue> cues) {
    final total = _duration.value.inMilliseconds / 1000;
    if (cues.isEmpty || total < 600) return;
    final end = cues.last.end;
    if (end >= total * .6) return;
    String clock(double s) => '${s ~/ 3600 > 0 ? '${s ~/ 3600}:' : ''}${((s % 3600) ~/ 60).toString().padLeft(s ~/ 3600 > 0 ? 2 : 1, '0')}:${(s % 60).floor().toString().padLeft(2, '0')}';
    SubLog.line('  WARNING: its lines end at ${end.toStringAsFixed(0)}s of a ${total.toStringAsFixed(0)}s video');
    if (!mounted) return;
    showToast(
      context,
      Text(tr('These subtitles stop at {end} of {total}. They are probably for another video; try another.', {'end': clock(end), 'total': clock(total)}), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      icon: Icons.warning_amber_rounded,
    );
  }

  // ── automatic subtitle sync ──

  /// Starts timing the downloaded file just put on by the video's own subtitles: from the video
  /// file's index when it keeps one (whatever the engine), and on mpv also as it plays, with the
  /// video's own track on, hidden; with none of its own, by the speech in its sound (whatever
  /// the engine). Not when it is off in Settings, for a party guest on the
  /// host's subtitles (the host's timing comes with them), or when the timing is yours: set by
  /// hand, or remembered that way. And never for a subtitle that came with the video (inside its
  /// file, or a file in its torrent): that one is in time already.
  void _autoSyncStart() {
    if (_cameWithVideo(_activeSubTrack)) return _autoSyncLeaves();
    _autoSyncStop();
    if (!AppSettings.autoSyncSubtitles.value || _hostTimed || _subPath == null || _cues.isEmpty) return;
    if (_subOffset != 0 && _subOffset != _autoOffset) return;
    final file = _syncFile = [for (final c in _cues) (c.start, c.end)];
    _syncSaid = false;
    _beforeSync = _subOffset;
    _syncSay(tr('Getting ready to time this file…'));
    if (!_notMpv) {
      _autoSync = AutoSync(file);
      _autoSyncUrl = _playUrl;
      _autoSyncLooked = 0;
    }
    unawaited(_autoSyncArm());
  }

  /// A subtitle that came with the video is on: nothing times it, and a delay the automatic sync
  /// set for the file before it doesn't stay on it. (A delay you set yourself does.)
  void _autoSyncLeaves() {
    _autoSyncStop();
    final its = _autoOffset != null && (_subOffset - _autoOffset!).abs() < .01;
    _autoOffset = null;
    if (!its || _subOffset == 0 || !mounted) return;
    SubLog.line('AUTO-SYNC leaves it alone: it came with the video (the ${_subOffset}s set for the file before is taken off)');
    setState(() => _subOffset = 0);
    _applySubDelay();
  }

  /// The video's own text subtitle to time a file by: a full one (not only the forced lines),
  /// plain before styled (ASS signs and songs blur the timing), without sound descriptions when
  /// there is a choice, in the file's language first, then English.
  sub.SubtitleTrack? _autoSyncRef() {
    final want = _activeSubTrack?.lang;
    int rank(sub.SubtitleTrack t) =>
        (t.format == 'ass' ? 8 : 0) + (RegExp(r'\b(SDH|CC)\b').hasMatch(t.release) ? 4 : 0) + (t.lang == want ? 0 : (t.lang == 'en' ? 1 : 2));
    sub.SubtitleTrack? best;
    for (final t in _builtIn) {
      if (!t.url.startsWith('mpv-sid:') || t.release.contains('Forced')) continue;
      if (best == null || rank(t) < rank(best)) best = t;
    }
    return best;
  }

  /// Looks for the video's own subtitles, again after each open: in the file's index (once for
  /// each video), and on mpv as it plays, with the video's own track as its hidden second subtitle
  /// (every open starts with none). Another video (a source or server switch) starts over.
  Future<void> _autoSyncArm() async {
    final file = _syncFile;
    if (file == null) return;
    final src = _source < _sources.length ? _sources[_source] : null;
    if (src != null && !src.hls && _playUrl.isNotEmpty && _indexFor != _playUrl) {
      _indexFor = _playUrl;
      unawaited(_autoSyncFromIndex(_syncRun, _playUrl, src.headers, file));
    }
    // a website's stream keeps no index (and rarely subtitles of its own): by ear
    if (src != null && src.hls) unawaited(_autoSyncByEar());
    if (_autoSync == null || _notMpv || _secondarySubTrack != null) return;
    final ref = _autoSyncRef();
    if (ref == null) return; // nothing of the video's own to go by (yet)
    if (_autoSyncUrl != _playUrl) {
      _autoSync = AutoSync(file);
      _autoSyncUrl = _playUrl;
      _autoSyncLooked = 0;
    }
    final sid = ref.url.substring('mpv-sid:'.length);
    if (sid == _autoSyncSid && _player.state.track.secondarySubtitle?.id == sid) return;
    _autoSyncSid = sid;
    if (_syncMap == null) _syncSay(tr("Following the video's own subtitles as it plays…"));
    SubLog.line('AUTO-SYNC listening to built-in #$sid (${ref.language}${ref.release.isEmpty ? '' : ' · ${ref.release}'}, ${ref.format})');
    try {
      await _player.setProperty('secondary-sub-visibility', 'no'); // first: it never shows
      await _player.setProperty('secondary-sub-delay', '0');
      if (_autoSyncSid != sid) return; // stopped meanwhile (another subtitle, your own timing)
      await _player.setProperty('secondary-sid', sid);
    } catch (e) {
      SubLog.line('  AUTO-SYNC could not put it on: $e');
    }
  }

  /// The video's own subtitles from the file's index: the whole film at once. A fit is followed
  /// from then on, and the hidden track is taken off (there is nothing more to learn). With no
  /// index, by ear.
  Future<void> _autoSyncFromIndex(int run, String url, Map<String, String> headers, List<Span> file) async {
    if (_syncMap == null) _syncSay(tr("Reading the video's own subtitles…"));
    final tracks = await MkvSubtitleIndex.read(url, headers: headers);
    if (run != _syncRun || !mounted) return;
    // a full text track (not only the forced lines), plain before styled (ASS signs and songs
    // blur the timing), without sound descriptions when there is a choice, in the file's
    // language first, then English
    final want = (_activeSubTrack?.lang ?? '').toLowerCase();
    bool same(String a, String b) => a.length >= 2 && b.length >= 2 && a.substring(0, 2) == b.substring(0, 2);
    int rank(MkvSubtitleTrack t) =>
        (t.codec.contains('ASS') || t.codec.contains('SSA') ? 8 : 0) +
        (t.hearingImpaired || RegExp(r'\b(SDH|CC)\b').hasMatch(t.name) ? 4 : 0) +
        (same(t.lang.toLowerCase(), want) ? 0 : (t.lang.toLowerCase().startsWith('en') ? 1 : 2));
    MkvSubtitleTrack? ref;
    for (final t in tracks ?? const <MkvSubtitleTrack>[]) {
      if (!t.text || t.forced || t.lines.length < 50) continue;
      if (ref == null || rank(t) < rank(ref)) ref = t;
    }
    if (ref == null) {
      SubLog.line('AUTO-SYNC no index of the video\'s own subtitles${tracks == null ? '' : ' (${tracks.length} subtitle tracks indexed)'}');
      return _autoSyncByEar();
    }
    final end = math.max(ref.lines.last.$2, _duration.value.inMilliseconds / 1000);
    final v = await fitInBackground(ref.lines, file, [(0, end + 1)], whole: true);
    if (run != _syncRun || !mounted) return;
    SubLog.line('AUTO-SYNC from the index ($ref): ${v.kind.name}: ${v.why}');
    if (v.kind != AutoSyncKind.fits) {
      // another file may be for this cut
      if (await _tryOthersBy(run, ref.lines, [(0, end + 1)], whole: true)) return;
      if (run != _syncRun || !mounted) return;
      // (mpv may still hear something as it plays)
      if (_autoSyncSid != null) return _syncSay(tr("Following the video's own subtitles as it plays…"));
      return _syncSay(tr("No clear match with the video's own subtitles. Try another file"), done: true);
    }
    _stopListening();
    _follow(v.map!, by: "the video's own subtitles");
  }

  /// The file timed by one that came with the stream or the torrent ([_ownFiles]), in whatever
  /// language: whole, so it is known at once, and nothing has to be listened to. When the file in
  /// use doesn't fit it, the others in its language are tried. True when that settled it.
  Future<bool> _autoSyncFromOwn(int run) async {
    final active = _activeSubTrack, file = _syncFile;
    final own = _ownFiles;
    if (active == null || file == null || own.any((t) => t.url == active.url)) return false;
    final refs = [...own.where((t) => t.lang == active.lang), ...own.where((t) => t.lang != active.lang && t.lang == 'en'), ...own.where((t) => t.lang != active.lang && t.lang != 'en')];
    for (final r in refs.take(2)) {
      if (_syncMap == null) _syncSay(tr("Reading the video's own subtitles…"));
      final List<Span> lines;
      try {
        lines = _spans(parseCues(_subCache[r.url] ??= await sub.fetchSubtitleContent(r)));
      } catch (_) {
        continue;
      }
      if (run != _syncRun || !mounted) return true;
      if (lines.length < 50) continue;
      final v = await fitInBackground(lines, file, [(0, _wholeOf(lines))], whole: true);
      if (run != _syncRun || !mounted) return true;
      SubLog.line('AUTO-SYNC by the ${r.language} file that came with the stream: ${v.kind.name}: ${v.why}');
      if (v.kind == AutoSyncKind.fits) {
        // (checked by ear a few minutes on, where the film can be heard)
        _follow(v.map!, by: "the video's own subtitles", listened: _torrent == null && !_tvPlayer);
        return true;
      }
      if (await _tryOthersBy(run, lines, [(0, _wholeOf(lines))], whole: true)) return true;
      if (run != _syncRun || !mounted) return true;
    }
    return false;
  }

  double _wholeOf(List<Span> lines) => math.max(lines.last.$2, _started ? _duration.value.inMilliseconds / 1000 : 0) + 1;

  /// Takes the video's own track off mpv's second subtitle.
  void _stopListening() {
    _autoSync = null;
    final sid = _autoSyncSid;
    _autoSyncSid = null;
    if (sid != null && !_notMpv) unawaited(_player.setProperty('secondary-sid', 'no').catchError((Object _) {}));
  }

  Future<void> _setSecondarySubtitleTrack(sub.SubtitleTrack? track) async {
    if (_notMpv) return;
    final mpv = _player;
    if (track == null) {
      _secondarySubPath = null;
      if (mounted) setState(() => _secondarySubTrack = null);
      try {
        await mpv.setProperty('secondary-sid', 'no');
        await mpv.setProperty('secondary-sub-visibility', 'no');
      } catch (_) {}
      return;
    }
    _stopListening();
    try {
      String sid;
      if (_isBuiltIn(track.url)) {
        sid = track.url.substring(8);
        _secondarySubPath = null;
      } else {
        final content = _subCache[track.url] ??= await sub.fetchSubtitleContent(track);
        final path = await _writeSub(track, content, opening: false);
        _secondarySubPath = path;
        await mpv.command(['sub-add', path, 'auto', track.language, track.lang]);
        final n = int.tryParse((await mpv.getProperty('track-list/count')) ?? '') ?? 0;
        final wantNorm = path.replaceAll('\\', '/').toLowerCase();
        String? found;
        for (var i = 0; i < n; i++) {
          if (await mpv.getProperty('track-list/$i/type') != 'sub') continue;
          final extFile = ((await mpv.getProperty('track-list/$i/external-filename')) ?? '').replaceAll('\\', '/').toLowerCase();
          if (extFile == wantNorm) {
            found = await mpv.getProperty('track-list/$i/id');
            break;
          }
        }
        if (found == null || found.isEmpty) throw StateError('Secondary track not registered');
        sid = found;
      }
      await mpv.setProperty('secondary-sub-visibility', 'yes');
      await mpv.setProperty('secondary-sid', sid);
      if (mounted) setState(() => _secondarySubTrack = track);
    } catch (_) {
      if (mounted) {
        showToast(context, Text(tr("Couldn't load dual subtitle ({tr}).", {'tr': tr(track.language)}), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
      }
    }
  }

  /// The system's own picker for a subtitle file: Windows' Open dialog, owned by the app's window
  /// so it opens in front of it, full screen too (the runner's vyse/folders), or Android's
  /// document picker (vyse/files: the file comes back copied into the app's cache, so no storage
  /// permission is needed). Null when nothing was picked; throws where the device has none.
  Future<String?> _systemSubtitlePicker() => Platform.isWindows
      ? const MethodChannel('vyse/folders').invokeMethod<String>('pickFile', {'title': tr('Choose a subtitle file')})
      : const MethodChannel('vyse/files').invokeMethod<String>('pickSubtitle');

  Future<String?> _pickLocalSubtitlePath() async {
    try {
      // (it was a hidden PowerShell window's dialog, which could open behind the player)
      if (Platform.isWindows) return await _systemSubtitlePicker();
      if (Platform.isMacOS) {
        final r = await Process.run('osascript', ['-e', 'POSIX path of (choose file of type {"srt","vtt","ass","ssa","sub"})']).timeout(const Duration(minutes: 2));
        final out = r.stdout.toString().trim();
        return out.isEmpty ? null : out;
      }
      if (Platform.isLinux) {
        final r = await Process.run('zenity', ['--file-selection', '--title=Select subtitle file', '--file-filter=Subtitles | *.srt *.vtt *.ass *.ssa *.sub']).timeout(const Duration(minutes: 2));
        final out = r.stdout.toString().trim();
        return out.isEmpty ? null : out;
      }
    } catch (_) {}
    return null;
  }

  /// "Load local file…": a subtitle file of your own. Windows and Android open the system's
  /// picker at once (1.1.0 only had a box to type a path into on a phone, which Android doesn't
  /// let an app read anyway); elsewhere, or on a device without a picker (many TVs), the path
  /// is asked for, with a Browse button on a Mac or Linux.
  Future<void> _loadLocalSubtitle() async {
    String? picked;
    var asked = false;
    if (Platform.isWindows || Platform.isAndroid) {
      try {
        picked = await _systemSubtitlePicker();
        asked = true;
      } catch (e) {
        SubLog.line('LOCAL: no file picker here ($e), asking for a path');
      }
    }
    if (!asked) picked = await _askSubtitlePath();
    if (!mounted || picked == null || picked.isEmpty) return;
    final file = File(picked);
    if (!file.existsSync()) {
      showToast(context, Text(tr('Subtitle file not found at that path.'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
      return;
    }
    SubLog.line('LOCAL: ${picked.split(RegExp(r'[\\/]')).last} (${file.lengthSync()} bytes)');
    final track = sub.localSubtitleTrack(picked);
    setState(() {
      if (!_subtitleTracks.any((t) => t.url == track.url)) {
        _subtitleTracks = [track, ..._subtitleTracks];
      }
      _subsChosen = true;
    });
    if (_follower) _ownSubs = true;
    await _setSubtitleTrack(track);
  }

  /// The path of a subtitle file, typed (or found with Browse where there is one).
  Future<String?> _askSubtitlePath() async {
    final ctl = TextEditingController();
    final canBrowse = Platform.isWindows || Platform.isMacOS || Platform.isLinux;
    _typing = true;
    String? picked;
    try {
      picked = await showVyseDialog<String>(
        context: context,
        builder: (ctx) => VyseAlertDialog(
          backgroundColor: VyseColors.surfaceHi,
          title: Text(tr('Load local subtitle'), style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: ctl,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                  decoration: InputDecoration(
                    labelText: tr('Subtitle file path (.srt, .vtt, .ass)'),
                    labelStyle: const TextStyle(color: Colors.white70),
                  ),
                ),
                if (canBrowse) ...[
                  const SizedBox(height: 12),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        final path = await _pickLocalSubtitlePath();
                        if (path != null && ctx.mounted) ctl.text = path;
                      },
                      icon: const Icon(Icons.folder_open_rounded, size: 18),
                      label: Text(tr('Browse…')),
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text.trim().replaceAll('"', '')), child: Text(tr('Load'))),
          ],
        ),
      );
    } finally {
      _typing = false;
      ctl.dispose();
    }
    return picked;
  }

  /// "Sync automatically" turned off or on while you watch (in the subtitle menu, or Settings):
  /// off stops it and undoes a timing it set; on lines the file up now, even over a timing of
  /// your own (you asked it to).
  void _autoSyncSetting() {
    if (!mounted) return;
    if (AppSettings.autoSyncSubtitles.value) {
      if (_syncFile == null && _subPath != null && !_cameWithVideo(_activeSubTrack) && !_hostTimed) {
        _autoOffset = _subOffset;
        _autoOffsetFor = _activeSubTrack?.url;
        _autoSyncStart();
      }
    } else {
      final its = _autoOffset != null && (_subOffset - _autoOffset!).abs() < .01;
      _autoSyncStop();
      _autoOffset = null;
      if (its && _subOffset != 0) {
        _subOffset = 0;
        _applySubDelay();
        if (widget.party) _partyReport();
      }
    }
    setState(() {});
  }

  /// What "Sync automatically" is doing for this video, under it in the subtitle menu: what it
  /// is working on, what it found, or why it can't (it used to say "Lines them up with the
  /// video" through all of those, so a file it couldn't time looked like a switch that did
  /// nothing).
  String get _autoSyncNote {
    final on = AppSettings.autoSyncSubtitles.value;
    if (!on) return tr('Lines them up with the video');
    if (_cameWithVideo(_activeSubTrack)) return tr('Not for built-in subtitles: they came timed for this video');
    if (_hostTimed) return tr("The host's timing is used");
    if (_subPath == null) return tr('Pick a subtitle and it is lined up with the video');
    if (_subOffset != 0 && _subOffset != _autoOffset && _syncMap == null) return tr('Your own timing comes first. Sync now to replace it');
    return _syncStatus ?? tr('Lines them up with the video');
  }

  /// The automatic sync says [s] under its switch. [done]: it has finished with this file (it
  /// fits, or it gave up), so Sync now may start it over.
  void _syncSay(String? s, {bool done = false}) {
    _syncStatus = s;
    _syncDone = done;
    if (mounted) setState(() {});
  }

  /// A party guest on the host's own subtitle file: the host's timing is used, nothing is timed
  /// here. (On another file in its place, or their own, it is timed here like anyone's.)
  bool get _hostTimed => _follower && !_ownSubs && _partySubExact;

  /// Follow the host (the subtitle menu, once a guest picked their own): the host's file and
  /// timing again, from now on.
  void _followHostSubs() {
    _ownSubs = false;
    _partySubFor = null;
    _partySubSaid = null;
    _autoSyncStop();
    _autoOffset = null;
    setState(() {});
    _partyFollow();
  }

  /// Follow the host (the Audio menu, once a guest picked their own sound): the host's pick
  /// again, or this device's own preference when they picked none.
  void _followHostAudio() {
    _ownAudio = false;
    _audioWanted = null;
    _hostAudioFor = null;
    setState(() {});
    _partyFollow();
  }

  /// Sync now (the subtitle menu): the file in use timed again from the start, every way there
  /// is, even over a timing of your own or a listening that had to stop for the film once.
  bool get _canSyncNow =>
      AppSettings.autoSyncSubtitles.value &&
      _subPath != null &&
      _cues.isNotEmpty &&
      !_cameWithVideo(_activeSubTrack) &&
      !_hostTimed &&
      (_syncFile == null || _syncDone);

  void _syncNow() {
    if (!_canSyncNow) return;
    SubLog.line('AUTO-SYNC now (asked for)');
    if (_syncKey(_activeSubTrack) case final key?) SyncMemory.forget(key); // (heard afresh)
    _earGaveWayFor = null;
    _autoOffset = _subOffset; // (yours to replace: you asked)
    _autoOffsetFor = _activeSubTrack?.url;
    _autoSyncStart();
  }

  /// Undo (the subtitle menu): the timing the automatic sync set is taken off, back to what
  /// the file had before it, and nothing times this file again until you ask.
  void _undoSync() {
    final back = _beforeSync;
    SubLog.line('AUTO-SYNC undone: back to ${back}s');
    if (_syncKey(_activeSubTrack) case final key?) SyncMemory.forget(key);
    _autoSyncStop();
    _autoOffset = null;
    _syncSay(tr('Undone. Sync now to time it again'), done: true);
    setState(() => _subOffset = back);
    _applySubDelay();
    if (widget.party) _partyReport();
  }

  void _autoSyncStop() {
    _syncRun++;
    _checkTimer?.cancel();
    _syncDoubt = null;
    _syncFile = null;
    _syncMap = null;
    _indexFor = null;
    _ear.stop();
    _earFor = null;
    _syncStatus = null;
    _syncDone = false;
    _stopListening();
  }

  /// The file timed by the film's speech (sound_sync.dart), for a video with nothing of its own
  /// to go by: no index, and on mpv no text subtitles to follow as it plays. Once the film is
  /// playing, two stretches of its sound, where the file has dialogue, are decoded ahead by
  /// mpv's listener core (nothing is played out loud) and heard for speech; then two more if
  /// that wasn't clear. Only a clear fit is followed. Not for a torrent: the stretches would
  /// come from its peers, taking from the film's own download.
  Future<void> _autoSyncByEar() async {
    final media = _lastOpened;
    if (_syncFile == null || media == null || _earFor == media.uri || _syncMap != null) return;
    _earFor = media.uri;
    final run = _syncRun;
    if (await _autoSyncFromOwn(run) || run != _syncRun || !mounted) return;
    // the film playing, its length and tracks known (and not competing with its start)
    for (var i = 0; i < 90 && (!_started || _duration.value <= Duration.zero || _reopening); i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
      if (run != _syncRun || !mounted) return;
    }
    if (!_started || _syncMap != null) return;
    if (!_notMpv && _autoSyncRef() != null) return; // its own subtitles, followed as it plays
    // timed before, for this video and file (or handed over by _tryOtherFiles)
    final key = _syncKey(_activeSubTrack);
    final remembered = key == null ? null : SyncMemory.recall(key);
    if (remembered != null) {
      SubLog.line('AUTO-SYNC remembered for this video and file: ${remembered.map}');
      return _follow(remembered.map, by: remembered.by, listened: _torrent == null && !_tvPlayer);
    }
    if (_torrent != null) {
      return _syncSay(tr("Not for this torrent: it has no subtitles of its own to go by, and listening would slow its download"), done: true);
    }
    // (an LG TV has no second player to hear the film with: its one decoder is showing it)
    if (_tvPlayer) return _syncSay(tr("Not on this TV: its one player is busy showing the film"), done: true);
    // (the film had to stop for it once: not again, unless you ask)
    if (_earGaveWayFor == media.uri) return _syncSay(tr('Stopped while the film loaded. Sync now to try again'), done: true);
    final lines = spokenLines([for (final c in _cues) (c.start, c.end, c.text)]);
    final ear = await _earSource(media);
    if (run != _syncRun || !mounted) return;
    if (tooHeavyToHear(lines: ear.tall, tv: PlatformDetector.isTV())) {
      SubLog.line('AUTO-SYNC by ear: not on a TV for a ${ear.tall}p stream with no smaller version (it would take from the film)');
      return _syncSay(tr('Not on a TV for a {tall}p stream with no smaller version: listening would slow the film', {'tall': ear.tall}), done: true);
    }
    final (:url, :headers, :offset) = (url: ear.url, headers: ear.headers, offset: ear.offset);
    final whisper = await _whisperEngine();
    if (run != _syncRun || !mounted) return;
    final spots = listenAt(
      lines,
      _duration.value.inMilliseconds / 1000,
      _position.value.inMilliseconds / 1000,
      count: whisper == null ? 4 : 8,
      length: whisper == null ? 45 : 30,
    );
    SubLog.line('AUTO-SYNC by ear: listening at ${spots.map((s) => '${s.round()}s').join(', ')}${ear.lighter == null ? '' : ' (to the ${ear.lighter} version)'}');
    final cues = [for (final c in _cues) (c.start, c.end, c.text)];
    var heard = <Heard>[];
    try {
      if (whisper != null) {
        final words = await _hearWords(run, media, url, headers, offset, spots, whisper, cues);
        if (words == null) return; // in time, or stopped
        heard = words;
      } else {
        for (var k = 0; k < spots.length; k++) {
          _syncSay(tr('Listening to the dialogue ({n} of {total})…', {'n': k + 1, 'total': spots.length}));
          _earAtWork = true;
          final h = await _ear.hear(url, headers, spots[k] - offset);
          _earAtWork = false;
          if (_earGaveWayFor == media.uri) return;
          if (run != _syncRun || !mounted || _syncMap != null) return;
          SubLog.line('  heard ${spots[k].round()}s: ${h == null ? 'nothing' : '${(h.speech.where((x) => x == 1).length / h.speech.length * 100).round()}% speech'}');
          if (h != null) heard.add(Heard(spots[k], h.speech));
          if (heard.length < 2 || (k != 1 && k != spots.length - 1)) continue;
          final v = await fitToSpeechInBackground(heard, lines);
          if (run != _syncRun || !mounted) return;
          SubLog.line('AUTO-SYNC by ear: ${v.kind.name}: ${v.why}');
          if (v.kind == AutoSyncKind.fits) return _follow(v.map!, by: 'the dialogue', places: heard.length, listened: true);
        }
      }
      if (run == _syncRun && mounted && _syncMap == null) {
        if (heard.isNotEmpty && await _tryOtherFiles(run, heard)) return;
        if (run != _syncRun || !mounted) return;
        // (a source may serve a dub: Whisper says what language the sound is in)
        final heardIn = <String, int>{};
        for (final x in heard) {
          final l = x.words?.language ?? '';
          if (l.length >= 2) heardIn[l] = (heardIn[l] ?? 0) + 1;
        }
        final sound = heardIn.isEmpty ? null : (heardIn.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
        final mine = _activeSubTrack?.lang ?? '';
        final dub = sound != null && mine.length >= 2 && sound.substring(0, 2) != mine.substring(0, 2).toLowerCase();
        _syncSay(
          heard.isEmpty
              ? tr("Couldn't get the film's sound to listen to. Sync now to try again")
              : dub
              ? tr("No clear match: this stream's sound is in {tr}, so a {tr2} file timed for the original may not fit. Try another source", {'tr': tr(sub.languageName(sound)), 'tr2': tr(_activeSubTrack!.language)})
              : tr('No clear match with the dialogue. Try another file'),
          done: true,
        );
      }
    } finally {
      _earAtWork = false;
      if (run == _syncRun && mounted) _ear.stop(); // nothing more to hear
    }
  }

  /// The words spoken, a quarter of a minute at a time (word_vote.dart): each piece of talk
  /// heard is asked where the file belongs, and the first clear answer is followed at once,
  /// usually from the first or second piece; one more stretch further on then checks it, and
  /// finds a file made for another speed. The next stretch is fetched while Whisper hears the
  /// last (not on a TV, where the film needs the line). What was heard when nothing fits; null
  /// when a timing is followed, or the listening was stopped.
  Future<List<Heard>?> _hearWords(
    int run,
    pz.Media media,
    String url,
    Map<String, String> headers,
    double offset,
    List<double> spots,
    WhisperEngine whisper,
    List<(double, double, String)> cues,
  ) async {
    final clock = Stopwatch()..start();
    final tv = PlatformDetector.isTV();
    final heard = <Heard>[];
    final bridges = <String, List<(double, double, String)>?>{}; // fetched once, by link
    var fetching = 0;
    Future<Sound?> fetch(int k) {
      fetching++;
      _earAtWork = true;
      return _ear.fetch(url, headers, spots[k] - offset).whenComplete(() {
        if (--fetching == 0 && run == _syncRun) _earAtWork = false;
      });
    }

    bool over() => run != _syncRun || !mounted || _earGaveWayFor == media.uri;
    var language = _whisperCode(_audioNow?.language);
    ({SyncMap map, String by, int agree})? found;
    Future<Sound?>? ahead;
    var foreign = 0;
    for (var k = 0; k < spots.length; k++) {
      if (found == null) _syncSay(tr('Listening to the dialogue and its words ({n} of {total})…', {'n': k + 1, 'total': spots.length}));
      final sound = await (ahead ?? fetch(k));
      ahead = null;
      if (over()) return null;
      final pieces = sound?.pieces() ?? const <Sound>[];
      SubLog.line('  heard ${spots[k].round()}s (${clock.elapsedMilliseconds} ms in): ${sound == null ? 'nothing' : '${pieces.length} pieces with talk'}');
      if (!tv && found == null && k + 1 < spots.length) ahead = fetch(k + 1);
      final before = found?.agree ?? 0;
      for (final piece in pieces) {
        final said = await whisper.hear(piece.samples, piece.at, language: language);
        if (over()) return null;
        if (said == null) continue;
        final sure = said.words.where((w) => w.sure >= .5).length;
        SubLog.line('    ${(piece.at + offset).round()}s: ${said.words.length} words, $sure clear (${said.language}, ${clock.elapsedMilliseconds} ms in)');
        // (known from the first clear talk on: finding it out costs a second look)
        if (language == 'auto' && sure >= 8) language = said.language;
        final at = piece.at + offset;
        heard.add(Heard(at, piece.speech, words: _filmWords(HeardWords(piece.at, piece.at + piece.speech.length / 100, said.words, language: said.language), offset)));
        final p = await placeInBackground(heard, cues);
        if (over()) return null;
        SubLog.line('AUTO-SYNC by the words: ${p.map ?? 'unclear'}: ${p.why}');
        if (p.map != null) {
          found = (map: p.map!, by: 'the words spoken', agree: p.agree);
        } else if (found == null && heard.length >= 2) {
          // a file in another language than the film's: through one in the film's language
          final through = await _syncThroughBridge(run, heard, cues, bridges);
          if (over()) return null;
          if (through != null) found = (map: through.map, by: through.by, agree: 1);
          if (through == null && sure >= 8 && !_filesIn(said.language)) foreign++;
        }
        if (found != null) {
          _follow(found.map, by: found.by, places: found.agree, listened: true);
          if (p.map == null || found.agree >= 2) break; // (the other piece has nothing to add)
        }
      }
      // checked by a stretch well away from the first
      if (found != null && (k > 0 && found.agree > before && found.agree >= 2 || found.by != 'the words spoken' || k >= 3)) break;
      if (foreign >= 3) {
        SubLog.line('  the sound is in ${heard.last.words?.language}, and no subtitle file is');
        break;
      }
    }
    SubLog.line('AUTO-SYNC by the words: ${found == null ? 'no fit' : 'done'} after ${clock.elapsedMilliseconds} ms');
    return found == null ? heard : null;
  }

  /// Whether a subtitle file here is in [language].
  bool _filesIn(String language) {
    if (language.length < 2) return false;
    final l = language.substring(0, 2);
    return _subtitleTracks.any((t) => !t.translated && t.lang.toLowerCase().startsWith(l)) || (_activeSubTrack?.lang.toLowerCase().startsWith(l) ?? false);
  }

  /// A sound track's language as Whisper takes it, or 'auto' when it isn't said.
  static String _whisperCode(String? language) {
    final l = (language ?? '').toLowerCase().split(RegExp('[-_]')).first;
    if (l.length == 2) return l;
    return const {
          'eng': 'en', 'ara': 'ar', 'fre': 'fr', 'fra': 'fr', 'ger': 'de', 'deu': 'de', 'spa': 'es', 'ita': 'it', 'por': 'pt', 'rus': 'ru',
          'jpn': 'ja', 'kor': 'ko', 'chi': 'zh', 'zho': 'zh', 'hin': 'hi', 'tur': 'tr', 'pol': 'pl', 'dut': 'nl', 'nld': 'nl', 'swe': 'sv', //
        }[l] ??
        'auto';
  }

  /// The film stopped to load while its sound was being listened to: the listening ends there,
  /// for this video. Timing the subtitles is not worth a film that stutters; they keep the
  /// timing they have.
  void _earGivesWay() {
    _earAtWork = false;
    _earGaveWayFor = _lastOpened?.uri;
    _ear.stop();
    SubLog.line('AUTO-SYNC by ear: the film stopped to load, so the listening stops for this video');
    if (_syncMap == null) _syncSay(tr('Stopped while the film loaded. Sync now to try again'), done: true);
  }

  /// What a timing is remembered by (sync_memory.dart): the title and episode, the server
  /// (without its size: every size of a stream is one release), the stream's length, and the
  /// subtitle file [t]. Null until the video's length is known.
  String? _syncKey(sub.SubtitleTrack? t) {
    final src = _sources.isEmpty || _source >= _sources.length ? null : _sources[_source];
    final length = _duration.value.inSeconds;
    if (t == null || src == null || length <= 0) return null;
    final m = widget.media;
    final server = src.server.replaceAll(RegExp(r'\s*\([^)]*\)\s*$'), '');
    return '${m.isTv ? 'tv' : 'movie'}:${m.addonId ?? ''}:${m.id}:${_ep?.season ?? ''}x${_ep?.number ?? ''}|$server|$length|${t.url}';
  }

  /// The file in use fits nothing heard: the other files in its language (up to five, none
  /// made by translation) are timed against the same stretches, nothing more listened to.
  /// The first that fits is remembered with its timing; picked by the app, it is switched to
  /// (and in time at once); picked by you, it is named instead, yours stays. True when one fit.
  Future<bool> _tryOtherFiles(int run, List<Heard> heard) => _tryOthers(run, (lines) async {
    if (heard.any((h) => h.words != null)) {
      final p = await placeInBackground(heard, lines);
      return (AutoSyncVerdict(p.map == null ? AutoSyncKind.unclear : AutoSyncKind.fits, map: p.map, why: p.why), 'the words spoken');
    }
    return (await fitToSpeechInBackground(heard, spokenLines(lines)), 'the dialogue');
  });

  /// The same, judged by the video's own subtitles ([video], known within [known]).
  Future<bool> _tryOthersBy(int run, List<Span> video, List<Span> known, {bool whole = false}) => _tryOthers(
    run,
    (lines) async => (await fitInBackground(video, [for (final l in lines) (l.$1, l.$2)], known, whole: whole), "the video's own subtitles"),
  );

  Future<bool> _tryOthers(int run, Future<(AutoSyncVerdict, String)> Function(List<(double, double, String)>) judge) async {
    final active = _activeSubTrack;
    if (active == null) return false;
    final others = _subtitleTracks.where((t) => t.lang == active.lang && t.url != active.url && !t.translated && !_cameWithVideo(t)).take(5).toList();
    for (var i = 0; i < others.length; i++) {
      final t = others[i];
      _syncSay(tr('No clear match for this file. Trying another {tr} file ({n} of {n2})…', {'tr': tr(active.language), 'n': i + 1, 'n2': others.length}));
      final List<SyncCue> cues;
      try {
        cues = parseCues(_subCache[t.url] ??= await sub.fetchSubtitleContent(t));
      } catch (_) {
        continue;
      }
      if (run != _syncRun || !mounted) return true;
      if (cues.length < 50) continue;
      final lines = [for (final c in cues) (c.start, c.end, c.text)];
      final (v, by) = await judge(lines);
      if (run != _syncRun || !mounted) return true;
      SubLog.line('AUTO-SYNC another file (${t.provider} ${t.release}): ${v.kind.name}: ${v.why}');
      if (v.kind != AutoSyncKind.fits) continue;
      if (_syncKey(t) case final key?) SyncMemory.remember(key, v.map!, by);
      final name = t.release.isEmpty ? t.provider : t.release;
      if (_subsChosen) {
        _syncSay(tr('No clear match for this file. Another {tr} file fits this video: {name}', {'tr': tr(active.language), 'name': name}), done: true);
        return true;
      }
      showToast(context, Text(tr('Switched to a {tr} subtitle that fits this video', {'tr': tr(active.language)}), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.subtitles_rounded);
      unawaited(_setSubtitleTrack(t));
      return true;
    }
    return false;
  }

  /// The file in use, in another language than the film's (or one its words don't fit), timed
  /// through a file in the film's language (word_sync.dart's fitThroughBridge): up to three of
  /// the language Whisper heard most are tried, each fetched once ([fetched]).
  Future<({SyncMap map, String by})?> _syncThroughBridge(
    int run,
    List<Heard> heard,
    List<(double, double, String)> cues,
    Map<String, List<(double, double, String)>?> fetched,
  ) async {
    final count = <String, int>{};
    for (final h in heard) {
      final w = h.words;
      if (w != null && w.language.length >= 2) count[w.language] = (count[w.language] ?? 0) + 1;
    }
    if (count.isEmpty) return null;
    final spoken = (count.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
    final active = _activeSubTrack;
    final bridges = _subtitleTracks
        .where((t) => t.url != active?.url && !t.translated && !_cameWithVideo(t) && t.lang.toLowerCase().startsWith(spoken.substring(0, 2)))
        .take(3)
        .toList();
    for (var i = 0; i < bridges.length; i++) {
      final t = bridges[i];
      final file = '${RegExp('^[AEIOU]').hasMatch(t.language) ? 'an' : 'a'} ${t.language} file';
      _syncSay(tr('Timing it through a {language} file ({n} of {total})…', {'language': tr(t.language), 'n': i + 1, 'total': bridges.length}));
      if (!fetched.containsKey(t.url)) {
        try {
          fetched[t.url] = [for (final c in parseCues(_subCache[t.url] ??= await sub.fetchSubtitleContent(t))) (c.start, c.end, c.text)];
        } catch (_) {
          fetched[t.url] = null;
        }
      }
      if (run != _syncRun || !mounted) return null;
      final bridge = fetched[t.url];
      if (bridge == null || bridge.length < 50) continue;
      final v = await placeInBackground(heard, bridge, then: cues);
      if (run != _syncRun || !mounted) return null;
      SubLog.line('AUTO-SYNC through ${t.language} (${t.provider} ${t.release}): ${v.map ?? 'unclear'}: ${v.why}');
      if (v.map != null) return (map: v.map!, by: 'the words spoken, through $file');
    }
    return null;
  }

  /// What is listened to: the smallest version of the stream there is. The sound is the same in
  /// every size and comes inside the picture's own pieces, so the 4K one costs ten times the
  /// 480p one for nothing. With no smaller version it is the film's own stream. [offset]: a
  /// stream opened part way along counts its time from there; [tall]: its picture's height;
  /// [lighter]: the smaller version's label, when it is one.
  Future<({String url, Map<String, String> headers, double offset, int tall, String? lighter})> _earSource(pz.Media media) async {
    final src = _sources.isEmpty || _source >= _sources.length ? null : _sources[_source];
    final light = _variants.length > 1 ? StreamVariant.lightest(_variants) : null;
    if (src != null && light != null && light.url != _playUrl) {
      try {
        return (
          url: src.hls ? await StreamProxy.instance.wrap(light.url) : light.url,
          headers: src.hls ? const <String, String>{} : src.headers,
          offset: 0.0,
          tall: light.lines,
          lighter: light.label,
        );
      } catch (_) {}
    }
    return (url: media.uri, headers: media.headers ?? const <String, String>{}, offset: _offset, tall: StreamVariant.linesOf(qualityLabel(_videoW, _videoH)), lighter: null);
  }

  /// Whisper, loaded once for this player when sync by the words spoken is on and its model is
  /// here (Settings > Subtitles > Timing); null otherwise.
  Future<WhisperEngine?> _whisperEngine() async {
    if (WhisperEngine.debugEngine case final engine?) return engine;
    if (!AppSettings.subtitleSyncAi.value || !whisperOffered) return null;
    return _whisper ??= () async {
      final path = await WhisperModels.instance.find();
      return path == null ? null : WhisperEngine.open(path, WhisperModel.forDevice);
    }();
  }

  /// [w]'s times on the film's clock: a stream opened part way along counts from there.
  static HeardWords _filmWords(HeardWords w, double offset) => offset == 0
      ? w
      : HeardWords(w.start + offset, w.end + offset, [for (final x in w.words) SpokenWord(x.start + offset, x.end + offset, x.text, x.sure)], language: w.language);

  /// A line of the video's own track, as it shows (hidden). Every 8 lines once there are enough
  /// (every 40 after a couple of hundred), a look at where the file fits, away from the screen's
  /// thread. A fit is followed, and the listening goes on, so a part further on that needs
  /// another shift is found too. Only a clear answer changes anything.
  void _autoSyncHeard((double, double) line) {
    final a = _autoSync;
    if (a == null || _reopening) return;
    if (!AppSettings.autoSyncSubtitles.value) return _autoSyncStop();
    a.line(line.$1 + _offset, line.$2 + _offset);
    final every = a.lineCount < AutoSync.maxLines ? 8 : 40;
    if (_autoSyncBusy || a.lineCount < minLines || a.lineCount - _autoSyncLooked < every) return;
    _autoSyncLooked = a.lineCount;
    _autoSyncBusy = true;
    final run = _syncRun, heard = a.lineCount;
    fitInBackground(a.heard, a.file, a.played).then((v) {
      _autoSyncBusy = false;
      if (run != _syncRun || !mounted || _autoSync != a) return;
      SubLog.line('AUTO-SYNC as it plays: ${v.kind.name}: ${v.why}');
      if (v.kind == AutoSyncKind.fits) return _follow(v.map!, by: "the video's own subtitles");
      // nothing clear after a couple of hundred lines, and nothing found before: let it go
      if (heard >= AutoSync.maxLines && _syncMap == null) {
        final lines = a.heard, played = a.played;
        _stopListening();
        unawaited(_tryOthersBy(run, lines, played).then((found) {
          if (!found && run == _syncRun && mounted) _syncSay(tr("No clear match with the video's own subtitles. Try another file"), done: true);
        }));
      }
    }, onError: (Object e) {
      _autoSyncBusy = false;
      SubLog.line('AUTO-SYNC failed: $e');
      if (run == _syncRun && _syncMap == null) _syncSay(tr('Something went wrong timing it. Sync now to try again'), done: true);
    });
  }

  /// Follows [m] from now on: the file's delay is kept to it as the film plays. [by]: what it
  /// was timed by, and [places] how many stretches of the film agreed, for the menu.
  void _follow(SyncMap m, {required String by, int places = 0, bool listened = false}) {
    _syncMap = m;
    _syncBy = by;
    _syncPlaces = places;
    _syncSayFit();
    _applySyncMap(_position.value.inMilliseconds / 1000);
    if (listened) {
      if (_syncKey(_activeSubTrack) case final key?) SyncMemory.remember(key, m, by);
      _syncAgreed = _position.value.inMilliseconds / 1000;
      _syncDoubt = null;
      _checkLater(_syncRun, const Duration(minutes: 3));
    }
  }

  void _syncSayFit() {
    final m = _syncMap;
    if (m == null) return;
    final shift = m.parts.last.$3;
    // (what it was found by is kept in English, with the file's timing)
    final through = RegExp(r'^the words spoken, through an? (.+) file$').firstMatch(_syncBy)?[1];
    final by = through == null ? tr(_syncBy) : tr('the words spoken, through {language}', {'language': tr(through)});
    _syncSay([
      m.simple
          ? tr('Synced by {by} ({shift}s)', {'by': by, 'shift': '${shift >= 0 ? '+' : '−'}${shift.abs().toStringAsFixed(1)}'})
          : tr('Synced by {by}, all the way through', {'by': by}),
      if (_syncPlaces > 1) trn(_syncPlaces, 'checked at {n} places', 'checked at {n} places'),
    ].join(tr(', ')), done: true);
  }

  void _checkLater(int run, Duration wait) {
    _checkTimer?.cancel();
    _checkTimer = Timer(wait, () => unawaited(_checkAhead(run)));
  }

  /// After a fit found by listening: every few minutes, 30 seconds just ahead of where the film
  /// plays (where the file has lines) are heard and checked against the map. A stretch that
  /// agrees adds to "checked at"; one that doesn't is heard again a minute on, and when that
  /// says the same, the map takes a new part from between the two (a scene one release has and
  /// the other hasn't, or a file that slowly slides). Same rules as the first listening: the
  /// lightest version, never on a TV for a stream over 1080p, and none once the film had to
  /// stop to load for it.
  Future<void> _checkAhead(int run) async {
    final media = _lastOpened, m = _syncMap;
    if (run != _syncRun || !mounted || m == null || media == null || _earGaveWayFor == media.uri) return;
    if (!_playing || _reopening || _earAtWork) return _checkLater(run, const Duration(minutes: 1));
    final now = _position.value.inMilliseconds / 1000, end = _duration.value.inMilliseconds / 1000;
    // the first 30 s from 20 s ahead holding six of the file's lines, by the map
    double? at;
    for (var t = now + 20; t + 30 <= end && t < now + 600; t += 10) {
      final inside = _cues.where((c) {
        final (speed, shift) = m.partAt(t);
        final f = c.start * speed + shift;
        return f >= t && f <= t + 30;
      }).length;
      if (inside >= 6) {
        at = t;
        break;
      }
    }
    if (at == null) return _checkLater(run, const Duration(minutes: 5));
    final ear = await _earSource(media);
    if (run != _syncRun || !mounted || tooHeavyToHear(lines: ear.tall, tv: PlatformDetector.isTV())) return;
    final whisper = await _whisperEngine();
    _earAtWork = true;
    final cues = [for (final c in _cues) (c.start, c.end, c.text)];
    double? local;
    if (whisper == null) {
      final h = await _ear.hear(ear.url, ear.headers, at - ear.offset, length: 30);
      _earAtWork = false;
      if (run != _syncRun || !mounted || _syncMap == null || _earGaveWayFor == media.uri) return;
      if (h == null) return _checkLater(run, const Duration(minutes: 5));
      local = checkSpeech(Heard(at, h.speech), spokenLines(cues), m);
    } else {
      final sound = await _ear.fetch(ear.url, ear.headers, at - ear.offset);
      _earAtWork = false;
      if (run != _syncRun || !mounted || _syncMap == null || _earGaveWayFor == media.uri) return;
      final piece = sound?.pieces().firstOrNull;
      if (piece == null) return _checkLater(run, const Duration(minutes: 5));
      final said = await whisper.hear(piece.samples, piece.at, language: _whisperCode(_audioNow?.language));
      if (run != _syncRun || !mounted || _syncMap == null) return;
      if (said != null) {
        final words = _filmWords(HeardWords(piece.at, piece.at + piece.speech.length / 100, said.words, language: said.language), ear.offset);
        local = await checkInBackground(Heard(piece.at + ear.offset, piece.speech, words: words), cues, m);
        if (run != _syncRun || !mounted || _syncMap == null) return;
      }
    }
    final (speed, expected) = m.partAt(at);
    const near = .35;
    SubLog.line('AUTO-SYNC ahead at ${at.round()}s: ${local == null ? 'unclear' : 'shift ${local.toStringAsFixed(2)}s, the map has ${expected.toStringAsFixed(2)}s'}');
    if (local == null) return _checkLater(run, const Duration(minutes: 4));
    if ((local - expected).abs() <= near) {
      _syncPlaces++;
      _syncAgreed = at + 30;
      _syncDoubt = null;
      _syncSayFit();
      return _checkLater(run, const Duration(minutes: 5));
    }
    final doubt = _syncDoubt;
    if (doubt == null || (doubt.$1 - local).abs() > near) {
      // once could be a stray: heard again a minute on
      _syncDoubt = (local, at);
      return _checkLater(run, const Duration(minutes: 1));
    }
    final from = (_syncAgreed + doubt.$2) / 2;
    SubLog.line('AUTO-SYNC ahead: a new part from ${from.round()}s, shift ${((local + doubt.$1) / 2).toStringAsFixed(2)}s');
    _syncMap = m.from(from, speed, (local + doubt.$1) / 2);
    if (_syncKey(_activeSubTrack) case final key?) SyncMemory.remember(key, _syncMap!, _syncBy);
    _syncPlaces += 2;
    _syncAgreed = at + 30;
    _syncDoubt = null;
    _syncSayFit();
    _applySyncMap(_position.value.inMilliseconds / 1000);
    _checkLater(run, const Duration(minutes: 5));
  }

  /// The file's delay for this moment of the film [t], by the map being followed. The first
  /// change says so; the ones after (a file that slides, a part with another shift) are quiet.
  void _applySyncMap(double t) {
    final m = _syncMap;
    if (m == null || !mounted) return;
    final d = (m.delayAt(t) * 100).round() / 100;
    if ((d - _subOffset).abs() < .05) return;
    _autoOffset = d;
    _autoOffsetFor = _activeSubTrack?.url;
    setState(() => _subOffset = d);
    _applySubDelay();
    // (a party's guests on the host's subtitles follow the host's delay)
    if (widget.party && DateTime.now().difference(_syncReported) > const Duration(seconds: 5)) {
      _syncReported = DateTime.now();
      _partyReport();
    }
    if (_syncSaid) return;
    _syncSaid = true;
    showToast(
      context,
      ownText(
        m.simple ? tr('Subtitles synced to the video ({value}{d}s)', {'value': d >= 0 ? '+' : '−', 'd': d.abs().toStringAsFixed(1)}) : tr('Subtitles synced to the video, all the way through'),
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      icon: Icons.subtitles_rounded,
    );
  }

  static String _plain(String s) => s.replaceAll(RegExp(r'<[^>]*>|\{[^}]*\}'), '').replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();

  /// Every few seconds while a subtitle file is on: the line mpv shows next to the line the file
  /// says should be up now, and how far off it is when they differ.
  Future<void> _syncProbe() async {
    if (_notMpv || !mounted || _subPath == null || _cues.isEmpty || !_started || !_playing || _reopening) return;
    try {
      final tp = double.tryParse(await _player.getProperty('time-pos') ?? '');
      if (tp == null) return;
      final shown = await _player.getProperty('sub-text') ?? '';
      final film = tp + _offset; // where we are in the film
      final at = film - _subOffset; // the file's clock
      final want = _cues.where((c) => c.start <= at && at < c.end).map((c) => c.text).join(' / ');
      if (shown.trim().isEmpty && want.trim().isEmpty) return;
      final same = _plain(shown) == _plain(want) || (_plain(want).isNotEmpty && _plain(shown).contains(_plain(want)));
      var drift = '';
      if (!same && shown.trim().isNotEmpty) {
        final p = _plain(shown);
        SyncCue? best;
        for (final c in _cues) {
          if (_plain(c.text) == p && (best == null || (c.start - at).abs() < (best.start - at).abs())) best = c;
        }
        if (best != null) drift = tr(' · mpv is showing the line from {start}s, {value}s off', {'start': best.start.toStringAsFixed(1), 'value': (at - best.start).toStringAsFixed(1)});
      }
      SubLog.line('SYNC film ${film.toStringAsFixed(1)}s (mpv ${tp.toStringAsFixed(1)} + offset ${_offset.toStringAsFixed(1)}): '
          'shows "${SubLog.clip(shown, 45)}" · file says "${SubLog.clip(want, 45)}"${same ? '' : '  <-- DIFFERENT$drift'}');
    } catch (_) {}
  }

  /// mpv's own messages about subtitles and loading, plus every warning and error.
  void _mpvLog(pz.PlayerLog l) {
    if (!SubLog.enabled) return;
    final t = l.text.trim();
    if (t.isEmpty) return;
    final level = l.level.name;
    final subby = l.prefix.contains('sub') || l.prefix.contains('ass') || RegExp(r'\b(Subs|subtitle|sub-|--sid)', caseSensitive: false).hasMatch(t);
    if (subby || level == 'warn' || level == 'error' || level == 'fatal') SubLog.line('mpv [${l.prefix}] $level: ${SubLog.clip(t, 200)}');
  }

  // ── Half a video: a picture with no sound, or sound over a black screen ──

  int _droppedAt = -1; // the open whose dropped half has been said
  final _droppedParts = <String>{};
  bool _passthroughGivenUp = false; // this device refused the sound untouched: decoded from here on

  /// mpv gives up one half of a video and plays on with the other, saying so only in its log
  /// (PlaybackFailure.droppedPart). That was the other way to a silent film or a black screen
  /// with nothing said. (Media3 hands such a video to mpv itself.)
  void _watchForDroppedPart(pz.PlayerLog l) {
    // a Samsung TV: the video went to the TV's basic player (player_tizen.dart)
    if (l.prefix == 'tv-basic') {
      _editReport((r) => r.withTvBasicPlayer(l.text.trim()));
      SubLog.line("the TV's streaming player gave way to its basic player: ${l.text.trim()}");
      return;
    }
    final part = PlaybackFailure.droppedPart(
      error: l.level == pz.PlayerLogLevel.error || l.level == pz.PlayerLogLevel.fatal,
      prefix: l.prefix,
      text: l.text,
    );
    if (part == null || !mounted) return;
    if (_droppedAt != _openSeq) {
      _droppedAt = _openSeq;
      _droppedParts.clear();
    }
    if (!_droppedParts.add(part)) return;
    // (the track playing now: mpv deselects it right after this line)
    final track = _audioNow ?? _audioTracks.firstOrNull;
    _editReport((r) => r.withDropped(part, l.text.trim()));
    SubLog.line('mpv gave up the $part of this video: ${l.text.trim()}');
    unawaited(part == 'audio' ? _soundDropped(track) : _pictureDropped());
  }

  /// Media3 is waiting on a server that said it is busy (HTTP 429, or 503 with a Retry-After; see
  /// ServerBusyPolicy on Android): said on screen while it waits, kept for the report card, and
  /// the start watch given the time it waits, so the link is not given up on meanwhile.
  void _watchForBusyServer(pz.PlayerLog l) {
    if (l.prefix != 'server-busy' || !mounted) return;
    final line = l.text.trim();
    final secs = int.tryParse(RegExp(r'in (\d+) s').firstMatch(line)?[1] ?? '') ?? 30;
    SubLog.line('the server is busy: $line');
    _editReport((r) => r.withServerBusy(line));
    _switch(tr('The server is busy · trying again in {secs} s', {'secs': secs}), () {}, hold: Duration(seconds: secs < 3 ? 3 : (secs > 65 ? 65 : secs)));
    final w = _watched;
    if (w != null && !_started) _watchStart(w.$1, w.$2, extra: Duration(seconds: secs + 5));
  }

  /// No sound. When it was being sent on untouched (Passthrough) and this device would not open
  /// its output for it, it is decoded here instead from now on, and the track put back on; a
  /// track nothing here can decode says so.
  Future<void> _soundDropped(pz.AudioTrack? track) async {
    final seq = _openSeq;
    void say(String line) {
      if (!mounted || seq != _openSeq || widget.mini) return;
      showToast(
        context,
        ownText(line, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        icon: Icons.volume_off_rounded,
      );
    }

    if (_player.audioPassthroughActive && !_passthroughGivenUp && !_notMpv) {
      _passthroughGivenUp = true;
      try {
        await _player.setAudioPassthrough(false);
        if (track != null && mounted && seq == _openSeq) await _player.selectAudioTrack(track);
      } catch (_) {}
      return say(tr('This device would not take the sound untouched · decoding it here for now'));
    }
    say(tr("No sound: this device can't play this audio track · try another track or source"));
  }

  /// No picture, the sound playing on: said in the middle of the screen once mpv has in fact
  /// let the picture go (it tries software decoding first).
  Future<void> _pictureDropped() async {
    final seq = _openSeq;
    await Future<void>.delayed(const Duration(seconds: 2));
    if (!mounted || seq != _openSeq) return;
    String? vid;
    try {
      vid = await _player.getProperty('vid');
    } catch (_) {}
    if (!mounted || seq != _openSeq || (vid != null && vid != 'no')) return;
    final w = (title: tr('No picture'), why: tr("this device can't decode this video's picture"), hint: tr('Pick another source'));
    _editReport((r) => r.withFailure('no picture'));
    setState(() {
      _failure = w;
      _error = PlaybackFailure.line(w);
      _veil = false;
    });
    _poke();
  }

  bool _gaveUp = false; // the player ended the video with an error: its words come next
  ({String title, String why, String hint})? _failure; // why it did not play, on screen

  /// [_failure] while it is still the trouble on screen (anything that clears or replaces
  /// [_error], a new open or a search for the next link, takes it down with it).
  ({String title, String why, String hint})? get _failureNow {
    final f = _failure;
    return f != null && _error == PlaybackFailure.line(f) ? f : null;
  }

  /// The player's errors. Every one goes on the report card. One that ended the video (it would
  /// not open, nothing here decodes it, the link died) is also said on screen: [_playerFailed].
  void _onPlayerError(pz.PlayerError e) {
    // (a picture too big for the decoder, with a smaller quality to go to: that one plays instead)
    if (e.cause == pz.PlayerError.videoTooBig && _stepDown(e)) return;
    final relay = RelayLog.instance;
    _editReport((r) => relay.used ? r.withFailure(e.message).withRelay(relay.line) : r.withFailure(e.message));
    final ended = _gaveUp ||
        const {pz.PlayerError.playerInitFailed, pz.PlayerError.serverHttp404, pz.PlayerError.serverHttp500, pz.PlayerError.audioOutputFailed}.contains(e.cause);
    _gaveUp = false;
    // a Usenet release: the engine knows whether the release itself is the trouble
    if (_onUsenet) {
      unawaited(_usenetTrouble(e, ended: ended));
      return;
    }
    if (ended) unawaited(_playerFailed(e));
  }

  /// The player gave the video up. That used to end as a black, silent screen: the spinner went
  /// and nothing took its place, whatever the cause (testers: "a black screen, no audio" on
  /// Dolby Vision and HDR films). A link that was picked for you is moved on from, as one that
  /// never starts is; anything else says why it did not play, in the middle of the screen, with
  /// the controls up so another source is a key away.
  Future<void> _playerFailed(pz.PlayerError e) async {
    if (!mounted) return;
    // (a segment timeline that would not open goes back to trimmed playlists by itself)
    if (_timeline != null && _player.state.duration == Duration.zero) return;
    final seq = _openSeq, id = _loadId;
    final src = _sources.isEmpty || _source >= _sources.length ? null : _sources[_source];
    SubLog.line('the player gave the video up: ${PlaybackReport.scrub(e.message)}');
    // (a server that kept saying it is busy refuses its other links too: 111477's limit is per
    // client, so the next source is asked instead)
    // (also a link switched to that never showed a picture: the film goes on, from where it
    // was, on the next link that plays)
    if ((!_started || !_reportFrame) && src != null && await _moveOn(src, seq, id, busy: e.cause == pz.PlayerError.serverHttp429)) return;
    if (!_started && _tryHandoffRecovery(id, seq, failedUrl: _playUrl.isNotEmpty ? _playUrl : src?.url)) return;
    if (!mounted || seq != _openSeq || id != _loadId) return;
    final w = PlaybackFailure.words(
      e.message,
      cause: e.cause,
      started: _started,
      handOverOff: _media3 && !_player.mpvCore && !PlayerEngine.handOver,
      otherSources: widget.server == null,
    );
    _startTimer?.cancel();
    setState(() {
      _failure = w;
      _error = PlaybackFailure.line(w);
      _loadingSources = false;
      _loadNote = null;
      _buffering = false;
      _veil = false;
    });
    _poke();
  }

  bool _handoffFallbackTried = false;
  bool _handoffTmdbFallbackTried = false;

  Future<void> _closeForHandoff() async {
    if (!mounted) return;
    await Navigator.of(context).maybePop();
  }

  /// When a handed-over source/pick fails on this device before starting playback, fall back
  /// first to [widget.handoffFallback] (sender's direct stream + headers), then to local TMDB discovery.
  bool _tryHandoffRecovery(int id, int seq, {String? failedUrl}) {
    if (!mounted || seq != _openSeq || id != _loadId || _userPicked || widget.server != null) return false;
    final fb = widget.handoffFallback;
    if (!_handoffFallbackTried && fb != null) {
      _handoffFallbackTried = true;
      final sameUrl = fb is DirectPlayback && failedUrl != null && fb.url == failedUrl;
      if (!sameUrl) {
        setState(() {
          _error = null;
          _failure = null;
          _loadingSources = true;
          _loadNote = 'Trying handoff stream directly…';
        });
        unawaited(_loadServer(id, fb));
        return true;
      }
    }
    if (!_handoffTmdbFallbackTried && _pick != null && widget.media.tmdbKnown && !widget.media.anime && !widget.media.isAddon) {
      _handoffTmdbFallbackTried = true;
      _pick = null;
      setState(() {
        _error = null;
        _failure = null;
        _loadingSources = true;
        _loadNote = 'Handoff source unavailable · finding another…';
      });
      unawaited(_loadAndPlay());
      return true;
    }
    return false;
  }

  /// Carries the search on past a link that will not play: an addon's next best, or the next
  /// film source that answers. A link you picked yourself is moved on from too, with Settings >
  /// Playback > Auto-swap stalled sources on, as one that stalls is (it used to stop on "Pick
  /// another source"; the user, 2026-12-12: "a link fails, it doesn't try the next link").
  /// False when there is nothing to move on to, or your own pick stays with Auto-swap off.
  Future<bool> _moveOn(StreamSource src, int seq, int id, {bool busy = false}) async {
    if (!mounted || seq != _openSeq || id != _loadId) return false;
    if (_userPicked && !(AppSettings.autoSourceSwap.value && _pick == null)) return false;
    if (_pick != null) return _nextBest(id);
    final session = _session, l = _playingLink;
    if (session == null || l == null || l.stream != src) return false;
    session.giveUp(l, wholeSource: busy);
    // (the search is on again: it stops for a pick of yours, and that pick is the one given up)
    _userPicked = false;
    // where the film was, when it had been playing or resumed before this failure
    final at = _resumeTimestamp();
    if (at != null) _resumeAt = at;
    setState(() {
      _error = null;
      _failure = null;
      _loadingSources = true;
      _loadNote = tr("That one didn't play. Trying the next…");
    });
    bool stop() => !mounted || id != _loadId || seq != _openSeq || _userPicked;
    final next = await _carryOn(session, l, stop);
    if (!mounted || id != _loadId) return true;
    if (next == null || stop()) {
      // (nothing else answers: what the first one said is what is shown)
      setState(() {
        _loadingSources = false;
        _loadNote = null;
      });
      return _userPicked || seq != _openSeq;
    }
    setState(() => _loadNote = null);
    await _playLink(next, at: at);
    return true;
  }

  /// A link that was picked for you and never gets going shouldn't leave you on the spinner:
  /// after a while, carry on the search from there, one at a time, to the next that plays.
  void _watchStart(StreamSource src, int seq, {Duration extra = Duration.zero}) {
    _startTimer?.cancel();
    _watched = null;
    // (your own pick is moved on from too, with Auto-swap stalled sources on)
    if (_userPicked && !AppSettings.autoSourceSwap.value) return;
    _watched = (src, seq);
    // (a disc's clip from the Usenet engine, .ts or .m2ts, reads a lot before it starts: longer)
    final clip = UsenetEngine.instance.isEngineUrl(src.url) && RegExp(r'\.(m2ts|mts|ts)$', caseSensitive: false).hasMatch(Uri.tryParse(src.url)?.path ?? '');
    _startTimer = Timer(Duration(seconds: clip ? 90 : 25) + extra, () async {
      final session = _session, l = _playingLink, id = _loadId;
      if (!mounted || seq != _openSeq || _player.state.duration > Duration.zero) return;
      // nothing loaded: another source, of the same quality first (a torrent still finding
      // peers is left be)
      if (AppSettings.autoSourceSwap.value && (_pick != null || _films)) {
        await _swapAway(id, stalled: false);
        return;
      }
      if (session == null || l == null || l.stream != src || _userPicked) {
        return;
      }
      session.giveUp(l);
      bool stop() => !mounted || id != _loadId || seq != _openSeq || _userPicked;
      final next = await _carryOn(session, l, stop);
      if (next != null && !stop()) await _playLink(next);
    });
  }

  /// The next link that plays after [l] (already given up): the next in order, or, with every
  /// source asked at once, the first to play from any of them (with a quality preferred: the
  /// best of the links that have answered, at once).
  Future<FilmLink?> _carryOn(FilmSession session, FilmLink l, bool Function() stop) =>
      _allAtOnce ? _hitAll(session, stop, gather: false) : session.firstHit(after: l, stop: stop);

  /// Every source asked at once. Settings > Playback > Preferred quality on Automatic: the
  /// first link that plays ([FilmSession.firstHitAll]). On Best there is, or a size: the links
  /// that answer are gathered for a few seconds ([gather]; about twenty are enough) and the
  /// best of them plays ([FilmSession.bestHitAll]).
  Future<FilmLink?> _hitAll(FilmSession session, bool Function() stop, {bool gather = true}) {
    final want = AppSettings.preferredQuality.value;
    if (want == 'auto') return session.firstHitAll(stop: stop);
    return session.bestHitAll(stop: stop, lines: want == 'best' ? null : int.tryParse(want), wait: gather ? const Duration(seconds: 5) : Duration.zero);
  }

  // ── Stream info and the report card (player_info.dart, data/playback/playback_report.dart) ──

  /// What is playing and how it went, for the Stream info menu; the newest is kept for Settings.
  final _report = ValueNotifier<PlaybackReport?>(null);
  final _reportClock = Stopwatch(); // since this video was opened
  bool _reportFrame = false; // its first frame has shown

  void _editReport(PlaybackReport Function(PlaybackReport r) change) {
    final r = _report.value;
    // (not once the page has gone: what was kept as it closed is the last word)
    if (r == null || !mounted) return;
    final next = change(r);
    if (identical(next, r)) return;
    _report.value = next;
    unawaited(PlaybackReport.keep(next));
  }

  /// A new report, for [src] being opened now.
  void _beginReport(StreamSource src) {
    final l = _films ? _playingLink : null;
    final addon = _pick?.stream.sourceName;
    final ep = _ep;
    _reportClock
      ..reset()
      ..start();
    _reportFrame = false;
    _saidLesser = false;
    _report.value = PlaybackReport.begin(
      title: ep == null ? widget.media.shown : '${widget.media.shown} · ${episodeLabel(ep.season, ep.number)}',
      source: l?.source.name ?? addon ?? widget.server?.label ?? src.server,
      link: _torrent != null
          ? tr('Torrent')
          : _usenet?.url == src.url
          ? tr('Usenet · {filename}', {'filename': _usenet!.filename})
          : (l != null ? [l.name, l.quality, ?l.format].where((x) => x.isNotEmpty).join(' · ') : [if (addon != null || widget.server != null) src.server, src.quality].where((x) => x.isNotEmpty).toSet().join(' · ')),
      url: src.url,
      // (a Media3 player that has handed one video to mpv plays the next ones on mpv too)
      engine: _tvPlayer ? _player.playerType : (!_media3 ? 'mpv' : (_player.mpvCore ? 'mpv-kept' : 'media3')),
    );
    unawaited(PlaybackReport.keep(_report.value!));
    unawaited(PlaybackReport.device().then((caps) => _editReport((r) => r.withDevice(caps))));
  }

  void _reportFirstFrame() {
    if (_reportFrame || _report.value == null) return; // (a seek shows a first frame too)
    _reportFrame = true;
    _editReport((r) => r.withFirstFrame(_reportClock.elapsedMilliseconds));
    unawaited(_refreshReport().then((_) => _sayLesser()));
  }

  bool _saidLesser = false; // this video's "plays as …" note has been shown

  /// Once per video, when it plays in a lesser form than the link carries (Dolby Vision shown
  /// as HDR10, HDR on a screen without it, Atmos decoded here): a line saying so and why, so a
  /// fallback is never silent. The sound output can open a moment after the first frame, so
  /// the player is read once more when it had nothing to say of it yet.
  Future<void> _sayLesser({bool again = true}) async {
    if (!mounted || _saidLesser || widget.mini) return;
    final report = _report.value;
    if (report == null) return;
    final line = report.lesser;
    if (line == null) {
      if (!again || report.heard.isNotEmpty) return;
      final seq = _openSeq;
      await Future<void>.delayed(const Duration(seconds: 3));
      if (!mounted || seq != _openSeq) return;
      await _refreshReport();
      return _sayLesser(again: false);
    }
    _saidLesser = true;
    showToast(
      context,
      ownText(line, maxLines: 4, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      icon: Icons.info_outline_rounded,
    );
  }

  /// mpv's own names for what the report shows, where the engine has no stats call (a desktop).
  static const _reportProperties = [
    'video-codec', 'video-params/w', 'video-params/h', 'video-params/gamma', 'video-bitrate', 'container-fps', 'hwdec-current',
    'audio-codec-name', 'audio-params/samplerate', 'audio-params/hr-channels', 'audio-params/format', 'audio-out-params/hr-channels',
    'current-tracks/audio/codec-profile',
    'current-tracks/audio/demux-channel-count', 'current-tracks/audio/demux-samplerate',
  ];

  /// Reads the player again for the report: the picture and the sound as the engine has them,
  /// and the audio track and subtitle in use. Asked for when the first frame shows, and every
  /// couple of seconds while Stream info is open.
  Future<void> _refreshReport() async {
    if (_report.value == null) return;
    // a Usenet release: what the engine says of it now
    final u = _usenet;
    if (u != null && _onUsenet) {
      unawaited(UsenetEngine.instance.diagnostics(u.id).then((d) {
        if (d != null && mounted && _usenet?.id == u.id) _editReport((r) => r.withUsenet(UsenetPlay.liveFacts(u, d)));
      }));
    }
    final media3 = _media3 && !_player.mpvCore;
    Map<String, Object?> facts;
    try {
      facts = await _player.getStats();
      if (!media3 && facts['video-params/w'] == null && _player.mpvCore && _player.playerType != 'exoplayer') {
        facts = {
          for (final name in _reportProperties) name: await _player.getProperty(name),
          'dvSourceProfile': int.tryParse(await _player.getProperty('current-tracks/video/dolby-vision-profile') ?? ''),
        };
      }
    } catch (_) {
      facts = const {};
    }
    if (!mounted) return;
    final audio = _audioNow;
    final t = _activeSubTrack;
    _editReport((r) {
      r = _tvPlayer ? r.withTv(facts) : (media3 ? r.withMedia3(facts) : r.withMpv(facts));
      r = r.withSoundSettings(
        passthrough: AppSettings.audioPassthrough.value,
        decodeForced: AppSettings.volumeLevelling.value || AppSettings.audioChannels.value == 'stereo',
      );
      if (audio != null) r = r.withAudio(language: _audioName(audio), codec: audio.codec, channels: audio.channels, sampleRate: audio.sampleRate);
      return t == null
          ? r.withSubtitle()
          : r.withSubtitle(
              name: t.release.isEmpty ? t.language : t.release,
              language: t.language,
              origin: t.provider == 'Built in'
                  ? (_isBuiltIn(t.url) ? 'Inside the file' : (_onUsenet ? 'A file in the release' : 'A file in the torrent'))
                  : (t.translated ? '${t.provider}, translated' : t.provider),
            );
    });
  }

  /// Everything plays through the local relay, which sends each host the headers it expects.
  static bool _isDashUrl(String url) {
    final u = Uri.tryParse(url);
    return u != null && (u.scheme == 'http' || u.scheme == 'https') && u.path.toLowerCase().endsWith('.mpd');
  }

  Future<void> _playSource(StreamSource src, {Duration? at}) async {
    AudioFocus.claim(this, _player.pause);
    setState(() {
      _error = null;
      _failure = null;
    });
    _beginReport(src);
    final resume = _resumeTimestamp(candidate: at);
    // (a run of skips on the video before is over)
    _seekBurst.cancel();
    _frozen.stop();
    if (resume != null) {
      _resumeAt = resume;
      _holdAt(resume);
    }
    _reopenTimer?.cancel();
    final seq = ++_openSeq;
    _watchStart(src, seq);
    _offset = 0;
    _fragmented = false;
    _timeline = null;
    _playUrl = src.url;
    setState(() {
      _variant = null;
      _variants = const [];
      _videoW = _videoH = 0;
      _displayTried = false;
      _thumbs?.dispose();
      _thumbs = null;
      // (the link's own subtitle files, in place of another link's)
      _subtitleTracks = _withStreamSubs(_subtitleTracks);
    });
    if (src.thumbsVtt case final vttUrl?) {
      unawaited(SeekThumbTrack.load(vttUrl, headers: src.headers).then((t) {
        if (!mounted || src.url != _sources.elementAtOrNull(_source)?.url) {
          t?.dispose();
          return;
        }
        setState(() => _thumbs = t);
      }));
    }
    final files = [for (final q in src.qualities) StreamVariant(url: q.url, name: q.label)];
    final hd = files.indexWhere((v) => v.label == '1080p');
    final own = src.playsUrlFirst ? files.indexWhere((v) => v.url == src.url) : -1;
    final wanted = _preferredPick(files);
    final chosenFile = files.isEmpty ? null : (wanted ?? (own >= 0 ? own : (hd >= 0 ? hd : 0)));
    final entryUrl = chosenFile == null ? src.url : files[chosenFile].url;
    // PNG-wrapped HLS (e.g. rou.video's roUd chunks) must go through PngHlsProxy BEFORE
    // StreamProxy wraps the URL into 127.0.0.1 (otherwise StreamProxy hides it from PngHlsProxy
    // and passes the raw zlib-compressed PNG straight to mpv/Media3).
    if (isPngWrappedHlsUrl(entryUrl)) {
      final unwrapped = await PngHlsProxy.instance.rewriteIfNeeded(entryUrl, headers: src.headers);
      if (!mounted || seq != _openSeq) return;
      _playUrl = unwrapped;
      setState(() {
        _variants = files;
        _variant = chosenFile;
      });
      await _prepOpen();
      await _player.setProperty('network-timeout', '60');
      await _open(pz.Media(unwrapped, start: resume));
      return;
    }
    // mpv on Android phones / desktops has no libmpv DASH demuxer (`Failed to recognize file format.`);
    // HTTP(S) .mpd manifests go through StreamProxy, which converts SegmentTemplate MPDs into fMP4 HLS.
    final proxyDash = !_notMpv && _isDashUrl(entryUrl);
    if (!src.hls && !proxyDash) {
      setState(() {
        _variants = files;
        _variant = chosenFile;
      });
      _playUrl = entryUrl;
      await _prepOpen();
      // a torrent can make the player wait on pieces still arriving: let it wait (2 min)
      // instead of giving up on the stream at 60 s
      await _player.setProperty('network-timeout', _torrent != null ? '120' : '60');
      await _open(pz.Media(_playUrl, headers: src.headers, start: resume));
      return;
    }
    _playUrl = entryUrl;
    final proxy = StreamProxy.instance;
    if (proxyDash && (src.headers.isNotEmpty || src.referrer.isNotEmpty || src.userAgent.isNotEmpty)) {
      proxy.useHeaders(entryUrl, {
        if (src.userAgent.isNotEmpty) 'User-Agent': src.userAgent,
        if (src.referrer.isNotEmpty) 'Referer': src.referrer,
        ...src.headers,
      });
    }
    // Read the server's qualities first so playback starts on the right one: 1080p when it's
    // there. (mpv can't switch quality on its own, so "Auto" would always take the 4K stream.)
    final listed = proxyDash && src.qualities.isEmpty
        ? await proxy.variants(entryUrl).catchError((Object _) => const <StreamVariant>[])
        : (src.qualities.isNotEmpty
            ? files
            : await proxy.variants(entryUrl).catchError((Object _) => const <StreamVariant>[]));
    if (!mounted || _playUrl != entryUrl) return;
    // (a quality bigger than 1080p that this device's decoders don't take is left out)
    final variants = await DecodeCheck.playable(listed);
    if (!mounted || _playUrl != entryUrl) return;
    final hdVar = variants.indexWhere((v) => v.label == '1080p');
    // (a film source's link starts on the size its source picked: CNO's is its 4K)
    final ownVar = src.playsUrlFirst ? variants.indexWhere((v) => v.url == src.url) : -1;
    // (Settings > Playback > Preferred quality, when it isn't Automatic, comes before both)
    // "Best there is" on Media3 or a TV's own player, with a master playlist: the whole master.
    // Those players choose among its sizes as they play, and go as high as the line carries;
    // pinned to the top size they could only stop to load on a slower line. (It is the default
    // since 2026-12-12, so this is what a TV does unless a size is chosen.)
    final adaptive = _nativeHlsSeek && src.qualities.isEmpty && AppSettings.preferredQuality.value == 'best';
    var pick = adaptive ? null : (_preferredPick(variants) ?? (ownVar >= 0 ? ownVar : (hdVar >= 0 ? hdVar : (src.qualities.isNotEmpty ? 0 : null))));
    // mpv is never handed a master with several qualities: FFmpeg opens and probes every one of
    // them and their sound and subtitles, one after another, before it plays a frame (a 4K
    // master took longer than the start watch). It plays one, picked here, from a master narrowed
    // to it. (Media3 and a TV's player take the whole master and choose themselves.)
    final mpvPicked = pick == null && variants.isNotEmpty && !_nativeHlsSeek;
    if (mpvPicked) pick = _mpvStart(variants);
    setState(() {
      _variants = variants;
      _variant = pick;
    });
    final url0 = pick == null ? entryUrl : (mpvPicked ? StreamProxy.narrow(entryUrl, variants[pick].url) : variants[pick].url);
    _playUrl = url0;
    final frag = !_nativeHlsSeek && await proxy.fragmentedStart(url0, 0).then((s) => s != null, onError: (Object _) => false);
    final tl = frag ? await proxy.timeline(url0).catchError((Object _) => null) : null;
    if (!mounted || _playUrl != url0 || seq != _openSeq) return;
    _timeline = tl;
    _fragmented = frag && tl == null;
    if (tl != null) {
      if (resume != null) _holdAt(resume);
      await _prepOpen();
      await _open(pz.Media(tl, start: resume));
      _watchTimeline(tl, seq);
    } else if (resume != null && frag) {
      // fMP4 can't start mid-way by seeking; open a playlist trimmed at that point
      final secs = resume.inMilliseconds / 1000;
      final start = await proxy.fragmentedStart(url0, secs) ?? 0;
      final url = await proxy.wrap(url0, from: secs);
      if (!mounted || _playUrl != url0 || seq != _openSeq) return;
      _holdAt(resume);
      _reopens++;
      setState(() => _veil = true);
      _offset = start;
      try {
        await _prepOpen();
        await _open(pz.Media(url, start: Duration(milliseconds: ((secs - start) * 1000).round())));
      } finally {
        _reopens--;
      }
    } else {
      final url = await proxy.wrap(url0);
      if (!mounted || _playUrl != url0 || seq != _openSeq) return;
      if (resume != null) _holdAt(resume);
      await _prepOpen();
      await _open(pz.Media(url, start: resume));
    }
  }

  void _switch(String note, VoidCallback change, {Duration hold = const Duration(milliseconds: 2400)}) {
    setState(() {
      change();
      _note = note;
    });
    _noteTimer?.cancel();
    _noteTimer = Timer(hold, () {
      if (mounted) setState(() => _note = null);
    });
  }

  void _setSpeed(double raw, {bool announce = false}) {
    if (_follower) return _hostOnly();
    final clamped = raw.clamp(0.25, 8.0);
    final next = (clamped * 20).roundToDouble() / 20;
    setState(() => _speed = next);
    _fast();
    _partyReport();
    if (announce && mounted) {
      showToast(context, Text(tr('Speed {speedLabel}', {'speedLabel': _speedLabel(next)}), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.speed_rounded);
    }
  }

  void _openPanel([_Tab? tab]) {
    // On a TV each menu is a screen of its own, and Settings is three of them side by side
    // (tv_menus.dart): asked for by itself, it opens on the first of the three.
    if (tvMenus) tab ??= _Tab.quality;
    // (on the player's own layout each menu has its own key, and Settings is the rest of them)
    if (_stage) tab ??= _panel ? _tab : _Tab.more;
    setState(() {
      if (_stage) _episodes = false;
      if (_panel && (tab == null || tab == _tab)) {
        _panel = false;
      } else {
        _panel = true;
        if (tab != null) _tab = tab;
      }
    });
    // (the Audio menu lists what the other links found offer to hear: read when it opens)
    if (_panel && _tab == _Tab.audio && _films) unawaited(_session?.readAudios(skip: (l) => l == _playingLink));
    _poke();
  }

  Future<void> _toggleFullscreen() async {
    if (widget.embedded) return widget.onExpand?.call(); // the room fills the window with it
    if (!isDesktopNative) return;
    _fullscreen = !_fullscreen;
    await windowManager.setFullScreen(_fullscreen);
    if (mounted) setState(() {});
    // refresh-rate matching only holds while full screen
    if (_fullscreen) {
      _displayTried = false;
      unawaited(_maybeMatchDisplay());
    } else {
      unawaited(_display.restore());
    }
  }

  void _openSync() {
    setState(() {
      _panel = false;
      _episodes = false;
      _sync = true;
    });
  }

  void _toggleEpisodes() {
    if (_store == null) return;
    setState(() {
      _panel = false;
      _sync = false;
      _episodes = !_episodes;
    });
    if (_stage) _poke(); // (the tools are its menu bar)
  }

  /// Finds the next episode ahead of time; the card itself waits for the end of this one.
  void _scheduleUpNext() {
    _nextFound = null;
    _upNextDismissed = false;
    _endDismissed = false;
    _atEnd = false;
    final store = _store, ep = _ep;
    if (store == null || ep == null) return;
    store.after(ep).then((next) {
      if (mounted && _ep == ep && next != null && !next.upcoming) _nextFound = next;
    }, onError: (Object _) {});
  }

  /// The wait for [e]'s dub, when anime are to be heard in English: the player used to go on to it
  /// all the same, in Japanese.
  DubWait? _dubWait(EpisodeInfo e) {
    final a = widget.anime?.anime;
    return a == null ? AnimeDubs.waitForMedia(widget.media, season: e.season, episode: e.number) : AnimeDubs.waitFor(a.id, e.number);
  }

  /// The card shows for the last stretch of the episode, where the credits usually roll:
  /// 4% of its length, kept between 30 and 90 seconds. Seeking back before that hides it.
  /// Which skippable part is playing. Show credits hand over to the up-next card instead.
  void _checkSegment(Duration p) {
    final d = _duration.value;
    if (d <= Duration.zero) return;
    Segment? now;
    for (final s in _segments) {
      if (_segDismissed.contains(s) || !s.covers(p, d) || !skipOffered(s.kind)) continue;
      if (s.kind == SegmentKind.credits && widget.media.isTv && _nextInfo != null) continue;
      now = s;
      break;
    }
    if (now != _segNow && mounted) setState(() => _segNow = now);
  }

  void _skipSegment() {
    final s = _segNow;
    if (s == null) return;
    setState(() {
      _segDismissed.add(s);
      _segNow = null;
    });
    final end = s.end;
    if (end == null || end >= _duration.value - const Duration(seconds: 2)) {
      // credits that run to the very end: the film is done
      if (s.kind == SegmentKind.credits && !widget.media.isTv && !widget.embedded) _leave();
      return;
    }
    _seek(end);
  }

  /// The next episode is offered in two places. Over the credits, as their skip button, unless
  /// that button is off (Settings > Playback > Skip buttons): then the credits play with nothing
  /// over them. And once the episode has ended: with Auto next episode on, the card counts down
  /// there and plays it. It never counts down before the end: the credits, and any scene after
  /// them, are the episode's too.
  void _checkUpNext(Duration p) {
    if (_follower) return; // the host moves everyone on
    final next = _nextInfo, d = _duration.value;
    if (next == null) {
      // (switched to Dub under the card, and that one isn't out in English)
      if (_upNext != null) setState(() => _upNext = null);
      return;
    }
    if (d <= Duration.zero || _seekTarget != null) return;
    final ended = _atEnd || p >= d - const Duration(seconds: 1);
    // TheIntroDB's credits start when it has one; otherwise the last 4% (30-90s)
    final credits = _segments.where((s) => s.kind == SegmentKind.credits && s.start > d * .5).lastOrNull;
    final lead = Duration(milliseconds: (d.inMilliseconds * .04).round().clamp(30000, 90000));
    final inCredits = skipOffered(SegmentKind.credits) && (credits != null ? p >= credits.start : p >= d - lead);
    final show = ended && _autoNext ? !_endDismissed : inCredits && !_upNextDismissed;
    if (!ended && !inCredits) {
      // back before the credits: offered again when they come round
      _upNextDismissed = false;
      _endDismissed = false;
    }
    final card = show ? next : null;
    final atEnd = show && ended && _autoNext;
    if (!identical(card, _upNext) || atEnd != _upNextAtEnd) {
      setState(() {
        _upNext = card;
        _upNextAtEnd = atEnd;
      });
    }
  }

  /// Switches to episode [e]. [next]: it was asked for with the Next button or the Up next
  /// card, which is when "Autoplay the best source" chooses the source; an episode picked in
  /// the list stays with the source you have.
  void _goTo(EpisodeInfo e, {bool next = false}) {
    if (_follower) return _hostOnly();
    _saveProgress();
    if (next) _finishedOnMoving();
    _switch(tr('Loading {episodeLabel}', {'episodeLabel': episodeLabel(e.season, e.number)}), () {
      _ep = e.toPlayer();
      _upNext = null;
      _episodes = false;
      _subOffset = 0;
    });
    _scheduleUpNext();
    _poke();
    _nextPressed = next;
    _loadAndPlay();
    _partyReport(position: Duration.zero);
  }

  /// Marks the active film or episode finished and notifies connected trackers.
  void _markCurrentFinished({bool movingOut = false}) {
    final d = _duration.value;
    if (!_started || d <= Duration.zero || _follower) return;
    final server = widget.server;
    final ep = _ep;
    if (server != null) {
      server.progress(d, d, paused: true);
      return;
    }
    if (ep == null) {
      if (!movingOut) {
        TrackerHub.markFilm(widget.media, watched: true, runtime: widget.runtime ?? d.inMinutes);
      }
      return;
    }
    TrackerHub.markEpisodes(widget.media, [(season: ep.season, number: ep.number, name: ep.name, runtime: ep.runtime)], watched: true);
    final anime = widget.anime;
    if (anime != null) TrackerHub.animeEpisodeFinished(anime.anime, ep.number);
  }

  /// Moving on to the next episode from this one's credits (the Up next card, OK on the
  /// picture, Next): this one counts as watched, as if it had played to the end.
  void _finishedOnMoving() {
    final ep = _ep, d = _duration.value, p = _position.value;
    if (ep == null || !_started || d <= Duration.zero || _follower) return;
    final lead = Duration(milliseconds: (d.inMilliseconds * .04).round().clamp(30000, 90000));
    final credits = _segments.where((s) => s.kind == SegmentKind.credits && s.start > d * .5).lastOrNull;
    final inCredits = _upNext != null || p >= (credits?.start ?? d - lead) || p.inMilliseconds >= d.inMilliseconds * 0.88;
    if (!inCredits) return;
    _markCurrentFinished(movingOut: true);
  }

  Future<void> _playNext() async {
    if (_follower) return _hostOnly();
    if (widget.anime != null && _store == null) return _animeNext();
    final store = _store, ep = _ep;
    if (store == null || ep == null) return;
    final next = await store.after(ep).catchError((Object _) => null);
    if (!mounted) return;
    if (next == null || next.upcoming) {
      showToast(context, Text(tr("That's the latest episode"), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.check_rounded);
    } else if (_dubWait(next) case final wait?) {
      // (the episode list still plays it, for who would rather not wait)
      showToast(context, ownText(dubWaitText(next.number, wait), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.mic_none_rounded);
    } else {
      _goTo(next, next: true);
    }
  }

  /// The episode before this one (Previous episode, P): from a season's first episode, the last
  /// of the season before.
  Future<void> _playPrevious() async {
    if (_follower) return _hostOnly();
    final store = _store, ep = _ep;
    if (store == null || ep == null) return;
    final prev = await store.before(ep).catchError((Object _) => null);
    if (!mounted) return;
    if (prev == null) {
      showToast(context, Text(tr("That's the first episode"), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.first_page_rounded);
    } else {
      _goTo(prev);
    }
  }

  void _back() {
    if (_sourcesOverlay) {
      setState(() => _sourcesOverlay = false); // back to the video, still playing
      return;
    }
    if (_locked) {
      _setLocked(false);
    } else if (_chaptersOpen) {
      setState(() => _chaptersOpen = false);
    } else if (_episodes) {
      setState(() => _episodes = false);
    } else if (_sync) {
      setState(() => _sync = false);
    } else if (_panel) {
      setState(() => _panel = false);
    } else if (_fullscreen) {
      _toggleFullscreen();
    } else if (widget.embedded) {
      if (widget.expanded) widget.onExpand?.call(); // back to the room
    } else {
      _leave();
    }
  }

  /// Closes the player: its page, or the small window when it's minimized.
  void _leave() {
    _finishedOnMoving();
    _saveProgress();
    if (widget.mini || widget.docked) return widget.onClose?.call();
    if (!Navigator.of(context).canPop() && widget.onClose != null) {
      widget.onClose!.call();
      return;
    }
    Navigator.of(context).maybePop();
  }

  /// Shrinks the player to a small window over the app. It keeps playing there while you do
  /// something else; its page closes.
  void _minimize() {
    final go = widget.onMinimize;
    if (go == null || _locked || pz.Pip.active.value) return;
    if (_fullscreen) unawaited(_toggleFullscreen());
    setState(() => _panel = _sync = _episodes = _sourcesOverlay = false);
    _saveProgress();
    go();
  }

  /// Minimized: the picture in a small window, with play/pause, back to full size and close on
  /// it. Where the window sits, and dragging it, are the floating layer's.
  Widget _miniView() {
    final next = _follower ? null : _upNext;
    return Material(
      color: Colors.transparent,
      child: _MiniWindow(
        video: pz.VyseVideo(key: _videoKey, player: _player),
        cover: _veil ? const ColoredBox(color: Colors.black) : (_started ? null : RepaintBoundary(child: _Backdrop(media: widget.media))),
        busy: _loadingSources || _buffering,
        error: _error,
        playing: _playing,
        position: _position,
        duration: _duration,
        onTogglePause: _togglePause,
        onRestore: () => widget.onRestore?.call(),
        onClose: () => widget.onClose?.call(),
        next: next == null
            ? null
            : _MiniNext(
                key: ValueKey('${next.season}/${next.number}'),
                label: episodeLabel(next.season, next.number),
                auto: _upNextAtEnd,
                onPlay: () => _goTo(next, next: true),
              ),
      ),
    );
  }

  void _setLocked(bool locked) {
    _lockTimer?.cancel();
    _hide?.cancel();
    setState(() {
      _locked = locked;
      _chrome = !locked;
      _panel = false;
      if (locked) {
        _sync = false;
        _episodes = false;
        _sourcesOverlay = false;
      }
    });
    if (locked) {
      _flashUnlock();
    } else {
      _lockHint = false;
      _poke();
    }
  }

  void _flashUnlock() {
    _lockTimer?.cancel();
    setState(() => _lockHint = true);
    _lockTimer = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) setState(() => _lockHint = false);
    });
  }

  bool get _canSwipe => _touch && !_locked && !_panel && !_sync && !_episodes && (!widget.embedded || widget.expanded);

  void _swipeStart(DragStartDetails d, double width) {
    _dragBrightness = d.localPosition.dx < width / 2;
    _swipeLevel = _volume;
    _showHud();
  }

  /// A swipe across 70% of the screen's height covers the whole range (the volume's: 0 to 130%,
  /// the boost included, where the player has one).
  void _swipeUpdate(DragUpdateDetails d, double height) {
    final step = -d.delta.dy / (height * .7);
    if (_dragBrightness) {
      final b = ((_brightness ?? .5) + step).clamp(0.0, 1.0);
      _brightness = b;
      _brightnessChanged = true;
      ScreenBrightness.instance.setApplicationScreenBrightness(b).catchError((Object _) {});
    } else {
      final top = volumeTopOf(_player);
      _swipeLevel = (_swipeLevel + step * top).clamp(0.0, top);
      _volume = snapToFullVolume(_swipeLevel, top);
      _player.setVolume(_volume);
    }
    _showHud();
  }

  void _onPointerSignal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent || _touch || !playersHaveVolume) return;
    if (_locked || _panel || _episodes || _sync || _sourcesOverlay || _chaptersOpen) return;
    final dy = e.scrollDelta.dy;
    if (dy == 0) return;
    final top = volumeTopOf(_player);
    final next = wheelVolumeNext(_volume, dy, top);
    if (next == _volume) return;
    setState(() {
      _volume = next;
      _hud = 'volume';
      _hudValue = next;
    });
    _player.setVolume(next);
    _hudTimer?.cancel();
    _hudTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _hud = null);
    });
  }

  void _swipeEnd() {
    _hudTimer?.cancel();
    _hudTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _hud = null);
    });
  }

  void _showHud() {
    _hudTimer?.cancel();
    setState(() {
      _hud = _dragBrightness ? 'brightness' : 'volume';
      _hudValue = _dragBrightness ? (_brightness ?? .5) : _volume;
    });
  }

  void _onFocusChange() {
    final typing = FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() != null;
    if (typing != _typing && mounted) setState(() => _typing = typing);
  }

  // ── watch party ──

  void _hostOnly() => showToast(
    context,
    Text(tr('The host controls playback in a watch party'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
    icon: Icons.groups_rounded,
  );

  void _say(String text) => showToast(context, ownText(text, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.groups_rounded);

  /// A follower with control asks the host's player to play, pause or seek.
  void _sendCommand(String action, {double? position}) {
    WatchParty.command(action, position: position).catchError((Object e) {
      if (mounted) _say(Account.describe(e));
    });
  }

  /// The host's player carries out a member's play, pause or seek, and tells the room who did it.
  void _onCommand(WatchCommand c) {
    if (!_host || !mounted) return;
    switch (c.action) {
      case 'pause':
        _autoPaused = false;
        _player.pause();
        _say(tr('{byName} paused', {'byName': c.byName}));
      case 'play':
        if (_autoPaused) {
          _autoPaused = false;
          WatchParty.skipWaiting();
        }
        _player.play();
        _say(tr('{byName} pressed play', {'byName': c.byName}));
      case 'seek':
        final p = c.position;
        if (p == null) return;
        final to = Duration(milliseconds: (p * 1000).round());
        _seekTo(to);
        _partyReport(position: to);
        _say(tr('{byName} skipped to {to}', {'byName': c.byName, 'to': _clockOf(to)}));
    }
  }

  static String _clockOf(Duration t) {
    final h = t.inHours, m = t.inMinutes % 60, s = t.inSeconds % 60;
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}' : '$m:${s.toString().padLeft(2, '0')}';
  }

  /// The host's player tells the room what it's doing (followers never report).
  void _partyReport({Duration? position, bool? playing}) {
    if (!_host || !mounted) return;
    // the room is on a song, live TV or another title now: this player closing (or still
    // running a moment) mustn't put its title back over it
    final room = WatchParty.state.value;
    if (room != null && (room.isMusic || room.isLive || room.media.key != widget.media.key)) return;
    final ep = _ep, t = _activeSubTrack;
    WatchParty.report(WatchState(
      media: widget.media,
      season: ep?.season,
      episode: ep?.number,
      episodeName: ep?.name,
      position: (position ?? _position.value).inMilliseconds / 1000,
      playing: playing ?? (_playing && !_stalled),
      rate: _speed,
      subtitle: t == null
          ? null
          : {'id': t.id, 'provider': t.provider, 'lang': t.lang, 'language': t.language, 'release': t.release, 'url': t.url, 'format': t.format, 'translated': t.translated},
      subDelay: _subOffset,
      audio: _audioWanted,
      by: Account.user.value?.id ?? '',
      source: _pick == null ? null : WatchParty.sourceJson(_pick!),
      // guests look in these, in this order, starting with the one playing here
      sources: _films ? [for (final s in activeFilmSources()) s.id] : null,
      server: _films ? _playingLink?.partyKey : null,
      link: _shareLink,
    ));
  }

  void _partyTick() {
    _partyTicks++;
    final names = WatchParty.blocking();
    if (!listEquals(names, _waitingFor) && mounted) setState(() => _waitingFor = names);
    if (_host) {
      // pause while someone is loading, carry on once they're ready
      if (names.isNotEmpty && _playing && _started && !_autoPaused) {
        _autoPaused = true;
        _player.pause();
      } else if (names.isEmpty && _autoPaused) {
        _autoPaused = false;
        _player.play();
      }
      if (_started && _partyTicks % 4 == 0) _partyReport();
    } else {
      WatchParty.wait(_error == null && (!_started || _stalled));
      _partyFollow();
    }
  }

  /// Buffering for over a second (or back from it). The host's room pauses with it; a follower's
  /// waiting is sent on the next tick.
  void _setStalled(bool v) {
    if (_stalled == v) return;
    _stalled = v;
    if (_host && _started) _partyReport();
  }

  /// Something changed in the room's watch: a new title or episode, or the host's state.
  void _partyChanged() {
    if (!mounted || !widget.party) return;
    final s = WatchParty.state.value;
    if (s == null) {
      if (_follower) {
        _player.pause();
        showToast(context, Text(tr('The watch party ended'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.groups_rounded);
      }
      return;
    }
    if (s.isMusic || s.isLive) {
      // whatever plays next in the room ends this: the video stops, a full-screen one closes
      _player.pause();
      if (!widget.embedded) _leave();
      return;
    }
    if (!_follower || s.mine) return;
    if (s.media.key != widget.media.key) {
      if (widget.embedded) return; // the room swaps in a player for it
      if (widget.mini) return _leave(); // no page of its own to open the new one on
      // the host picked something else: open it in place of this one
      final ep = s.season != null && s.episode != null ? PlayerEpisode(season: s.season!, number: s.episode!, name: s.episodeName) : null;
      final nav = Navigator.of(context);
      partyPlayer(s.media, ep).then((page) {
        if (!mounted) return;
        nav.pushReplacement(PageRouteBuilder(
          transitionDuration: const Duration(milliseconds: 360),
          pageBuilder: (_, _, _) => page,
          transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
        ));
      }, onError: (Object _) {});
      return;
    }
    if (widget.media.isTv && s.season != null && s.episode != null && (s.season != _ep?.season || s.episode != _ep?.number)) {
      _saveProgress();
      _switch(tr('Loading {episodeLabel}', {'episodeLabel': episodeLabel(s.season, s.episode!)}), () {
        _ep = PlayerEpisode(season: s.season!, number: s.episode!, name: s.episodeName);
        _upNext = null;
        _episodes = false;
      });
      _pick = WatchParty.sourcePick(s);
      _scheduleUpNext();
      _loadAndPlay();
      return;
    }
    // the host is streaming a link everyone can play (or another one now): play that too
    final hostUrl = s.link?['url'];
    if (hostUrl is String && hostUrl != _sharedUrl && hostUrl != _sharedSkip) {
      if (s.source != null) _pick = WatchParty.sourcePick(s) ?? _pick;
      _resumeOverride = Duration(milliseconds: (s.now * 1000).round());
      _switch(tr("Playing the host's stream"), () {});
      _loadAndPlay();
      return;
    }
    // the host shared a source (or another one): play that exact one, from where they are
    if (s.source != null || _pick != null) {
      final shared = WatchParty.sourcePick(s);
      if (s.source != null && shared == null) return; // theirs for this episode isn't ready yet
      if (shared?.stream.partyKey != _pick?.stream.partyKey) {
        _pick = shared;
        _resumeOverride = Duration(milliseconds: (s.now * 1000).round());
        _switch(tr('Switching source'), () {});
        _loadAndPlay();
        return;
      }
    }
    _partyFollow();
  }

  /// Puts the host's subtitle ([h], null: off) on here: this device's own copy of the same file,
  /// from the list it fetched itself (a link the host got may not answer this device); failing
  /// that the host's link; then another file in the same language, saying so. Each subtitle the
  /// host picks is answered once: one that won't load isn't tried, and reported, every second.
  Future<void> _followSubtitle(Map<String, dynamic>? h, String? want) async {
    final id = _loadId;
    _partySubBusy = id;
    var answered = false;
    bool stale() => !mounted || id != _loadId || _ownSubs || '${WatchParty.state.value?.subtitle?['url']}' != '${h?['url']}';
    try {
      if (h == null) {
        answered = await _setSubtitleTrack(null);
        _partySubExact = true;
        return;
      }
      final host = hostSubtitle(h);
      final copy = subtitleCopy(host, [..._builtIn, ..._subtitleTracks], failed: _subFailed);
      _partySubExact = true; // (so its sync isn't started here: the host's timing is used)
      final tries = [
        ?copy,
        // the host's link (a track inside the video only when this is the host's very file)
        if (copy?.url != host.url && !_subFailed.contains(host.url) && (!_isBuiltIn(host.url) || _sharedUrl != null)) host,
      ];
      for (final t in tries) {
        if (await _setSubtitleTrack(t, quiet: true)) {
          _partySubExact = true;
          answered = true;
          return;
        }
        if (stale()) return;
      }
      _partySubExact = false;
      answered = true;
      final near = subtitleNear(host, [..._builtIn, ..._subtitleTracks], failed: _subFailed);
      final shown = near != null && await _setSubtitleTrack(near, quiet: true);
      if (stale() || _partySubSaid == want) return;
      _partySubSaid = want;
      _say(shown
          ? tr("The host's subtitles didn't load here. Showing other {tr} ones.", {'tr': tr(host.language)})
          : tr("The host's {tr} subtitles didn't load here. Pick others in Subtitles.", {'tr': tr(host.language)}));
    } finally {
      if (_partySubBusy == id) _partySubBusy = null;
      if (answered && id == _loadId) _partySubFor = want;
    }
  }

  /// Followers match the host: speed, subtitle file and timing, play/pause, then position.
  /// Syncplay's thresholds: over 5 s behind or 4 s ahead jumps (the room waits while that
  /// loads), smaller gaps close by playing a touch faster or slower. Never while buffering or just
  /// after it.
  void _partyFollow() {
    final s = WatchParty.state.value;
    if (s == null || !_follower || s.mine || !mounted) return;

    // the host's subtitle, once this device's own list is in and the video is playing (a player
    // with nothing open can't take a subtitle file: the host's link failing here used to report
    // the subtitle failing, every second)
    final h = s.subtitle;
    final want = h == null ? null : '${h['url']}';
    if (!_ownSubs && !_subsLoading && _started && _partySubBusy != _loadId) {
      if (want != _partySubFor) {
        unawaited(_followSubtitle(h, want));
      } else if (h != null && !_partySubExact) {
        // another file (or none) is on in its place: its own may have turned up since
        final copy = subtitleCopy(hostSubtitle(h), [..._builtIn, ..._subtitleTracks], failed: _subFailed);
        if (copy != null && copy.url != _activeSubTrack?.url) unawaited(_followSubtitle(h, want));
      }
    }
    // (the host's timing is for the host's file: another one on here is timed here)
    if (!_ownSubs && _partySubExact && (_subOffset - s.subDelay).abs() > .01) {
      setState(() => _subOffset = s.subDelay);
      _applySubDelay();
    }
    // the sound the host picked, once each time they pick, until a guest picks their own
    final hostAudio = s.audio;
    if (!_ownAudio && hostAudio != null && hostAudio != _hostAudioFor && _audioTracks.length > 1) {
      final match = _audioTracks.where((t) => _audioName(t) == hostAudio).firstOrNull;
      if (match != null) {
        _hostAudioFor = hostAudio;
        if (match.id != _audioNow?.id) unawaited(_player.selectAudioTrack(match).catchError((Object _) {}));
      }
    }

    // just played, paused or seeked for the room: give the host a moment to catch up
    final at = _commandAt;
    if (at != null && DateTime.now().difference(at) < const Duration(seconds: 3)) return;

    if (s.playing != _playing && _started) s.playing ? _player.play() : _player.pause();

    var rate = s.rate;
    final now = DateTime.now(), jump = _partyJumpAt;
    if (jump != null && !_buffering && now.difference(jump) > const Duration(seconds: 4)) _partyJumpAt = null; // landed in what was already loaded
    final steady = !_buffering && _partyJumpAt == null && now.difference(_partySteadyAt) > const Duration(milliseconds: 1500);
    if (_started && !_reopening && _seekTarget == null && _sources.isNotEmpty && steady) {
      final want = s.now + (s.playing ? .1 : 0); // ~what the message took to arrive
      final diff = want - _position.value.inMilliseconds / 1000; // > 0: behind the host
      if (s.playing ? (diff > 5 || diff < -4) : diff.abs() > 1.5) {
        _partyJumpAt = DateTime.now();
        _seekTo(Duration(milliseconds: (want * 1000).round()));
      } else if (s.playing && diff.abs() > .3) {
        rate = s.rate * (1 + (diff > 0 ? 1 : -1) * (diff.abs() > 2 ? .1 : .05));
      }
    }
    if (_speed != s.rate && mounted) setState(() => _speed = s.rate);
    if ((_player.state.rate - rate).abs() > .001) _player.setRate(rate);
  }

  /// For the home page's Continue watching row.
  /// Simkl follows what's playing here: start, pause and stop, as they happen.
  void _track({bool? playing}) {
    if (widget.server != null) return; // your server keeps track itself
    final d = _duration.value;
    if (!_started || d <= Duration.zero) return;
    final ep = _ep;
    TrackerHub.playback(
      this,
      MediaRef.playing(widget.media, anime: widget.anime?.anime, season: ep?.season, episode: ep?.number),
      playing: playing ?? _playing,
      position: _position.value,
      duration: d,
    );
  }

  /// Your Discord status, on a computer: what's on, which episode, where, and whether it's
  /// paused (data/discord). Told on play and pause, a landed seek, and with every save.
  void _discord() {
    if (!DiscordStatus.here || !mounted || !_started) return;
    final m = widget.media, ep = _ep, server = widget.server != null;
    // (your own server's pictures and pages are its own: only TMDB's are shown for them)
    final tmdbPoster = !(m.posterPath ?? 'http').startsWith('http');
    DiscordStatus.video.show(
      this,
      NowWatching(
        title: m.title,
        year: m.year,
        image: server && !tmdbPoster ? null : discordImage(m.poster('w500')),
        link: server || !m.tmdbKnown && !m.anime ? null : m.tmdbUrl,
        show: m.isTv && ep != null,
        anime: m.anime || widget.anime != null,
        // AniList's 18+ mark; an anime played without its details only when adult titles were never allowed
        adult: widget.anime?.anime.isAdult ?? (m.anime && AppSettings.animeAdult.value),
        season: ep?.season,
        episode: ep?.number,
        episodeName: ep?.name,
        position: _position.value,
        duration: _duration.value,
        paused: !_playing,
        watchParty: widget.party,
        at: DateTime.now(),
      ),
    );
  }

  void _saveProgress() {
    _discord();
    if (!_started || _sources.isEmpty) return;
    final d = _duration.value;
    if (d <= Duration.zero) return;
    final server = widget.server;
    if (server != null) {
      server.progress(_position.value, d, paused: !_playing);
      _savedAt = DateTime.now();
      return;
    }
    final ep = _ep;
    final m = widget.media;
    WatchProgress.record(
      widget.media,
      position: _position.value,
      duration: d,
      season: ep?.season,
      episode: ep?.number,
      episodeName: ep?.name,
      subtitle: _subMemo,
      subDelay: _subMemo == null ? 0 : _subOffset,
      server: _films ? _playingLink?.partyKey : null,
    );
    _savedAt = DateTime.now();
    // an anime episode (or film) watched to VyseTV's "finished" point: AniList
    // hear about it
    final finishedNow = _position.value.inMilliseconds >= d.inMilliseconds * WatchProgress.finishedAt;
    if (finishedNow && ep != null && m.isTv) {
      UpNext.lookUp(WatchProgress.entries.value);
    }
    final anime = widget.anime;
    final n = ep?.number ?? (anime?.anime.isMovie == true ? 1 : null);
    if (anime != null && n != null && finishedNow) {
      TrackerHub.animeEpisodeFinished(anime.anime, n);
    }
    _track();
    if (widget.anime != null) {
      // not a TMDB title: Party shows its name and episode, no TMDB poster
      PartyPresence.watching(title: m.title, tv: m.isTv, episode: ep?.number);
      _publishLanPresence();
      return;
    }
    // "Watching …" in Party (only changes reach the server)
    PartyPresence.watching(title: m.title, tv: m.isTv, season: ep?.season, episode: ep?.number, poster: m.posterPath, tmdbId: m.id);
    _publishLanPresence();
  }

  late final _handoffDelegate = HandoffPlayerDelegate(
    capturePayload: _buildLanPayload,
    pauseOrYield: () async {
      await _player.pause();
    },
    applyCommand: (cmd) async {
      switch (cmd.type) {
        case LanRemoteCommandType.togglePause:
          _togglePause();
        case LanRemoteCommandType.play:
          if (!_playing) _togglePause();
        case LanRemoteCommandType.pause:
          if (_playing) _togglePause();
        case LanRemoteCommandType.seekByMs:
          final delta = Duration(milliseconds: (cmd.numValue ?? 0).round());
          _seek(_position.value + delta);
        case LanRemoteCommandType.seekToMs:
          _seek(Duration(milliseconds: (cmd.numValue ?? 0).round()));
        case LanRemoteCommandType.setSubDelay:
          if (mounted) setState(() => _subOffset = cmd.numValue ?? 0);
          _applySubDelay();
        case LanRemoteCommandType.setRate:
          if (_follower) {
            _hostOnly();
            break;
          }
          final next = (cmd.numValue ?? 1.0).clamp(0.25, 8.0);
          if (mounted) setState(() => _speed = next);
          await _player.setRate(next);
          _partyReport();
        case LanRemoteCommandType.nextEpisode:
          if (_store != null || widget.anime != null) _playNext();
        case LanRemoteCommandType.previousEpisode:
          if (_store != null) _playPrevious();
        case LanRemoteCommandType.stop:
          await _player.pause();
          if (mounted) Navigator.of(context).maybePop();
          return null;
      }
      final payload = await _buildLanPayload();
      return LanPlaybackPresence(
        peer: LanPeerInfo(
          deviceId: LanBubbleSync.instance.identity.value.deviceId,
          deviceName: LanBubbleSync.instance.identity.value.deviceName,
          platform: LanBubbleSync.instance.identity.value.platform,
          host: '127.0.0.1',
          port: LanBubbleSync.instance.httpPort,
          bubbleId: LanBubbleSync.instance.config.value.bubbleId,
        ),
        title: payload.title,
        subtitle: payload.subtitle,
        positionMs: payload.positionMs,
        durationMs: payload.durationMs,
        playing: payload.playing,
        updatedMs: DateTime.now().millisecondsSinceEpoch,
      );
    },
  );

  Future<HandoffPayload> _buildLanPayload() async {
    final m = widget.media;
    final ep = _ep;
    final subTrack = _activeSubTrack;
    final id = LanBubbleSync.instance.identity.value;
    final activeSrc = _sources.isNotEmpty && _source >= 0 && _source < _sources.length ? _sources[_source] : null;
    final rawUrl = _playUrl.isNotEmpty ? _playUrl : (activeSrc?.url ?? '');
    String? lanStreamPath;
    String? directUrl;
    Map<String, String>? directHeaders;
    if (rawUrl.isNotEmpty && !rawUrl.startsWith('http://') && !rawUrl.startsWith('https://')) {
      final f = File(rawUrl);
      if (f.existsSync()) {
        lanStreamPath = LanHandoffService.instance.registerLocalFileStream(f);
      }
    } else {
      directUrl = HandoffPayload.sanitizeDirectUrl(activeSrc?.url) ?? HandoffPayload.sanitizeDirectUrl(rawUrl);
      if (directUrl != null && activeSrc != null) {
        final hdrs = <String, String>{
          ...activeSrc.headers,
          if (activeSrc.referrer.isNotEmpty &&
              !(activeSrc.headers.containsKey('Referer') || activeSrc.headers.containsKey('referer')))
            'Referer': activeSrc.referrer,
          if (activeSrc.userAgent.isNotEmpty &&
              !(activeSrc.headers.containsKey('User-Agent') || activeSrc.headers.containsKey('user-agent')))
            'User-Agent': activeSrc.userAgent,
        };
        if (hdrs.isNotEmpty) directHeaders = hdrs;
      }
    }
    return HandoffPayload(
      id: m.key,
      kind: 'video',
      profileId: LanBubbleSync.instance.currentProfileId,
      fromDeviceId: id.deviceId,
      fromDeviceName: id.deviceName,
      title: m.title,
      subtitle: ep != null ? '${ep.code}${ep.name != null ? ' · ${ep.name}' : ''}' : (m.year ?? ''),
      mediaJson: {
        'id': m.id,
        'title': m.title,
        'tv': m.isTv,
        'overview': m.overview,
        'poster_path': m.posterPath,
        'backdrop_path': m.backdropPath,
        'vote_average': m.rating,
        'genre_ids': m.genreIds,
        'date': m.date.isNotEmpty ? m.date : (m.year ?? ''),
        if (m.anime) 'anime': true,
        ...m.addonFields,
      },
      season: ep?.season,
      episode: ep?.number,
      episodeName: ep?.name,
      positionMs: _position.value.inMilliseconds,
      durationMs: _duration.value.inMilliseconds,
      rate: _speed,
      playing: _playing,
      subtitleTrack: subTrack == null
          ? null
          : {
              'id': subTrack.id,
              'provider': subTrack.provider,
              'lang': subTrack.lang,
              'language': subTrack.language,
              'release': subTrack.release,
              'url': subTrack.url,
              'format': subTrack.format,
              'translated': subTrack.translated,
            },
      subDelay: _subOffset,
      source: _pick == null ? null : WatchParty.sourceJson(_pick!),
      server: _films ? _playingLink?.partyKey : (activeSrc?.server.isNotEmpty == true ? activeSrc!.server : widget.server?.label),
      outside: widget.server != null,
      directStreamUrl: directUrl,
      directStreamHeaders: directHeaders,
      directStreamHls: activeSrc?.hls,
      lanStreamPath: lanStreamPath,
      sentAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  void _publishLanPresence() {
    if (widget.embedded || widget.mini || !LanBubbleSync.instance.isRunning) return;
    unawaited(_buildLanPayload().then((p) {
      if (mounted) LanHandoffService.instance.publishLocalPlayback(p);
    }));
  }

  Future<CastMediaItem?> _buildCastMedia() async {
    if (_playUrl.isEmpty) return null;
    final src = _sources.isNotEmpty && _source < _sources.length ? _sources[_source] : null;
    final headers = <String, String>{
      if (src != null) ...src.headers,
      if (src != null && src.referrer.isNotEmpty && !(src.headers.containsKey('Referer') || src.headers.containsKey('referer')))
        'Referer': src.referrer,
      if (src != null && src.userAgent.isNotEmpty && !(src.headers.containsKey('User-Agent') || src.headers.containsKey('user-agent')))
        'User-Agent': src.userAgent,
    };
    final subTrack = _activeSubTrack;
    final subPath = _subPath;
    final subs = <CastSubtitle>[
      if (subPath != null && subPath.isNotEmpty)
        CastSubtitle(
          url: subPath,
          title: subTrack?.language.isNotEmpty == true ? subTrack!.language : 'Subtitles',
          language: subTrack?.lang.isNotEmpty == true ? subTrack!.lang : 'en',
        )
      else if (subTrack != null && (subTrack.url.startsWith('http://') || subTrack.url.startsWith('https://')))
        CastSubtitle(
          url: subTrack.url,
          title: subTrack.language.isNotEmpty ? subTrack.language : 'Subtitles',
          language: subTrack.lang.isNotEmpty ? subTrack.lang : 'en',
          headers: headers,
        ),
    ];
    final ep = _ep;
    return CastMediaItem(
      title: widget.media.title,
      subtitle: ep != null ? '${episodeLabel(ep.season, ep.number)}${ep.name == null ? '' : ' · ${ep.name}'}' : (widget.media.year ?? ''),
      streamUrl: _playUrl,
      posterUrl: widget.media.poster('w500') ?? widget.media.backdrop('w780'),
      headers: headers,
      position: _position.value,
      subtitles: subs,
    );
  }

  void _openSwitchDevice() {
    unawaited(
      showLanSwitchDeviceDialog(
        context,
        capturePayload: _buildLanPayload,
        captureCastMedia: _buildCastMedia,
        onCastStarted: () {
          if (mounted) unawaited(_player.pause());
        },
      ),
    );
  }

  void _togglePause() {
    if (_follower) {
      if (!WatchParty.canCommand) return _hostOnly();
      final pause = WatchParty.state.value?.playing ?? _playing;
      _commandAt = DateTime.now();
      pause ? _player.pause() : _player.play(); // right away here; the host's player does it for everyone
      _sendCommand(pause ? 'pause' : 'play');
      return;
    }
    if (_autoPaused) {
      // the host plays anyway
      _autoPaused = false;
      WatchParty.skipWaiting();
    }
    if (!_playing) AudioFocus.claim(this, _player.pause);
    final willPlay = !_playing;
    _player.playOrPause();
    _lanPartyPublish(playing: willPlay);
  }

  /// Double-click is worked out by hand: a GestureDetector onDoubleTap holds every click on the
  /// screen (buttons included) for ~300ms while it waits for a second one.
  DateTime? _lastTap;
  bool _isDoubleTap() {
    final now = DateTime.now();
    final hit = _lastTap != null && now.difference(_lastTap!) < const Duration(milliseconds: 300);
    _lastTap = hit ? null : now;
    return hit;
  }

  // ── a phone or a tablet: double-tap a side to skip, hold for 2x ──
  int _tapSkip = 0; // the side being skipped by taps: -1 back, 1 forward; 0 none
  int _tapSkips = 0; // skips in this run of taps
  Timer? _tapSkipTimer;
  int _touchSide = 0; // the side of the last single tap, and when it was
  DateTime? _touchAt;
  bool _chromeBeforeTaps = false; // the controls showed before the first tap of the run
  bool _held = false; // held down: playing at 2x

  /// A tap on the picture. On a phone or a tablet, a double tap on the left or right half skips
  /// back or forward, and while that goes on each tap on the same side skips again (the first
  /// tap's showing or hiding of the controls is undone). Otherwise: the controls, the panels,
  /// and a double click for full screen, as before.
  void _pictureTap(double x, double width) {
    _keys.requestFocus(); // clicking the picture leaves any text field
    if (_locked) return _flashUnlock();
    if (_touch && _canSwipe) {
      final side = x < width / 2 ? -1 : 1;
      final now = DateTime.now();
      if (_tapSkip == side) return _skipByTap(side);
      final last = _touchAt;
      if (last != null && side == _touchSide && now.difference(last) < const Duration(milliseconds: 300)) {
        _touchAt = null;
        return _skipByTap(side);
      }
      _touchAt = now;
      _touchSide = side;
      _chromeBeforeTaps = _chrome;
    }
    // a click on the picture brings the controls up or puts them away (it paused, with the fork,
    // and the user wanted it back, 2026-12-11); a double click is full screen; Space pauses
    if (_sync || _episodes) {
      setState(() => _sync = _episodes = false);
      if (_stage) _poke();
    } else if (_panel) {
      setState(() => _panel = false);
      if (_stage) _poke();
    } else if (!_touch && _isDoubleTap()) {
      _toggleFullscreen();
    } else if (_chrome) {
      setState(() => _chrome = false);
    } else {
      _poke();
    }
  }

  void _skipByTap(int side) {
    if (_follower && !WatchParty.canCommand) return _hostOnly();
    _seek(_position.value + Duration(seconds: AppSettings.seekSeconds.value * side));
    // (the controls stay as they were before the taps)
    if (!_chromeBeforeTaps) _hide?.cancel();
    setState(() {
      _chrome = _chromeBeforeTaps;
      if (_tapSkip != side) _tapSkips = 0;
      _tapSkip = side;
      _tapSkips++;
    });
    if (_chromeBeforeTaps) _poke();
    _tapSkipTimer?.cancel();
    _tapSkipTimer = Timer(const Duration(milliseconds: 800), () {
      if (mounted) setState(() => _tapSkip = _tapSkips = 0);
    });
  }

  /// Held down on the picture: 2x until let go (playing, and not in a watch party, where the
  /// room keeps everyone at one speed).
  void _holdStart() {
    if (!_canSwipe || _locked || widget.party || !_playing || _speed >= 2.0) return;
    HapticFeedback.lightImpact();
    setState(() => _held = true);
    _fast();
  }

  void _holdEnd() {
    if (!_held) return;
    if (mounted) setState(() => _held = false);
    _fast();
  }

  /// What the player is asked for: 2x while held down, else the speed picked.
  double get _wantedSpeed => _held ? 2 : _speed;
  final _speedGuard = SpeedGuard();
  Timer? _fastTimer;
  double? _sentRate;

  /// Sets the speed, and while it is faster than normal looks four times a second whether enough
  /// is loaded to keep it up ([SpeedGuard]). Not in a party, where the room sets the speed, nor on
  /// a TV's own player, which doesn't say what it has loaded.
  void _fast() {
    _fastTimer?.cancel();
    if (!mounted) return;
    _speedGuard.reset();
    _sentRate = null;
    _keepFast();
    if (_wantedSpeed > 1 && !widget.party && !_tvPlayer) _fastTimer = Timer.periodic(const Duration(milliseconds: 250), (_) => _keepFast());
  }

  void _keepFast() {
    if (!mounted) return;
    final wanted = _wantedSpeed, was = _speedGuard.easing;
    var rate = wanted;
    if (wanted > 1 && !widget.party && !_tvPlayer) {
      if (_seekTarget != null || _reopening || !_playing) {
        if (_sentRate == null) _sendRate(wanted);
        return;
      }
      // (nothing said about what is loaded: nothing to go by)
      if (_buffered.value > Duration.zero) rate = _speedGuard.rate(wanted, ahead: _buffered.value - _position.value, left: _duration.value - _position.value, buffering: _buffering);
    }
    _sendRate(rate);
    if (was != _speedGuard.easing) setState(() {});
  }

  void _sendRate(double rate) {
    if (_sentRate == rate) return;
    _sentRate = rate;
    _player.setRate(rate);
  }


  /// Shows the controls and restarts the idle timer. They stay while the panel is open.
  /// The list behind the player's More key is open: the controls stay up under it.
  bool _moreOpen = false;
  Offset? _lastHoverPos;
  static const double _hoverWakeDistance = 32.0;
  static const double _hoverKeepDistance = 4.0;

  bool _showStats = false;
  bool _chaptersOpen = false;
  bool _pauseOverlayShown = false;
  Timer? _pauseOverlayTimer;

  void _updatePauseOverlayTimer(bool playing) {
    _pauseOverlayTimer?.cancel();
    if (playing || widget.mini || widget.party || !AppSettings.pauseOverlay.value) {
      if (_pauseOverlayShown && mounted) setState(() => _pauseOverlayShown = false);
      return;
    }
    _pauseOverlayTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted || _playing || !_started || _buffering || _error != null) return;
      if (_panel || _episodes || _sync || _chaptersOpen || _sourcesOverlay) return;
      setState(() => _pauseOverlayShown = true);
    });
  }

  bool get _isHi10p => indicatesH264Hi10p([_pick?.stream.filename, _pick?.stream.text, _playUrl, widget.media.title]);

  void _applyNightModeAudio() {
    if (_notMpv) return;
    unawaited(_player.setAudioEqualizer(AppSettings.nightModeAudio.value ? nightModeAudioFilter : '').catchError((Object _) {}));
  }

  void _onMore(bool open) {
    if (!mounted) return;
    _moreOpen = open;
    _poke();
  }

  void _onPointerHover(PointerHoverEvent e) {
    final prev = _lastHoverPos;
    if (prev == null) {
      _lastHoverPos = e.position;
      return;
    }
    if (isPointerTremble(lastX: prev.dx, lastY: prev.dy, nextX: e.position.dx, nextY: e.position.dy)) return;
    final dist = (e.position - prev).distance;
    if (!_chrome) {
      // Ignore tiny cursor jitter / desk drift so controls only wake on deliberate movement.
      if (dist < _hoverWakeDistance) return;
      _lastHoverPos = e.position;
      _poke();
    } else if (dist >= _hoverKeepDistance) {
      _lastHoverPos = e.position;
      _poke();
    }
  }

  void _poke() {
    if (_locked) return;
    _hide?.cancel();
    if (!_chrome) setState(() => _chrome = true);
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted && !_panel && !_sync && !_episodes && !_tileHeld && !_moreOpen) {
        setState(() => _chrome = false);
        _focusPicture(); // a control that is no longer shown must not keep focus
      }
    });
  }

  String _value(_Tab t) => switch (t) {
    _Tab.sources => _sources.isEmpty ? tr('Loading…') : [_nowQuality, _sources[_source].server].where((x) => x.isNotEmpty).join(' · '),
    _Tab.quality => _variant != null ? _variants[_variant!].label : (_variants.length > 1 ? tr('Auto') : _nowQuality),
    _Tab.audio => _audioNow == null ? '' : _audioShown(_audioNow!),
    _Tab.subtitles => _subOffset == 0 ? tr(_subtitle) : '${tr(_subtitle)} · ${_subOffset > 0 ? '+' : ''}${_subOffset}s',
    _Tab.speed => _speedLabel(_speed),
    _Tab.more => [
        if (!_notMpv && !_effects.running.isOff) tr(pz.Upscaler.chosen(AppSettings.upscaler.value).label),
        if (_shape != PictureShape.fit) _shape.label,
        if (_zoom != 100) '$_zoom%',
        if (_sleepMinutes != null) tr('Sleep'),
      ].join(' · '),
    _Tab.info => _report.value?.title ?? '',
  };

  /// Compact interactive overlay for the phone's top 16:9 docked player pane: avoids
  /// vertical overflow while keeping seek, play/pause, CC, speed, settings, and expand live.
  Widget _compactDockedView() {
    void openMenuInTab(_Tab tab) {
      widget.onExpand?.call();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openPanel(tab);
      });
    }

    String fmt(Duration d) {
      final total = d.inSeconds < 0 ? 0 : d.inSeconds;
      final h = total ~/ 3600;
      final m = (total % 3600) ~/ 60;
      final s = total % 60;
      final mm = h > 0 ? m.toString().padLeft(2, '0') : '$m';
      final ss = s.toString().padLeft(2, '0');
      return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
    }

    return Material(
      color: Colors.black,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _chromeUp ? () => setState(() => _chrome = false) : _poke,
        onDoubleTapDown: (d) {
          final w = MediaQuery.sizeOf(context).width;
          if (w <= 0) return;
          final by = AppSettings.seekSeconds.value;
          _seek(_position.value + Duration(seconds: d.localPosition.dx < w / 2 ? -by : by));
          _poke();
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            pz.VyseVideo(key: _videoKey, player: _player),
            if (_veil)
              const ColoredBox(color: Colors.black)
            else if (!_started)
              RepaintBoundary(child: _Backdrop(media: widget.media)),
            if (!_mpvSubtitles)
              Positioned.fill(
                child: CaptionOverlay(
                  lines: _player.subText,
                  initial: _player.currentSubText,
                  pictureAspect: _shapeNow == PictureShape.fit && _zoom <= 100 && _videoW > 0 && _videoH > 0 ? _videoW / _videoH : null,
                  pictures: _tvPlayer ? _player.subPicture : null,
                  initialPicture: _player.currentSubPicture,
                  videoHeight: _videoH,
                ),
              ),
            if (_loadingSources || _buffering)
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.6, color: Colors.white)),
                    if ((_loadNote ?? _searchNote ?? _torrentNote) case final n?) ...[
                      const SizedBox(height: 8),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Text(n, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 11.5)),
                      ),
                    ],
                  ],
                ),
              )
            else if (_error != null)
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(_error!, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 12)),
                ),
              ),
            if (_chromeUp) ...[
              const Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [Color(0xD9000000), Color(0x33000000), Color(0x66000000)],
                        stops: [0, .5, 1],
                      ),
                    ),
                  ),
                ),
              ),
              if (!_loadingSources && _error == null)
                Center(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _IconBtn(icon: Icons.replay_10_rounded, tooltip: tr('Back'), size: 28, onTap: () { _seek(_position.value - Duration(seconds: AppSettings.seekSeconds.value)); _poke(); }),
                      const SizedBox(width: 12),
                      _PhonePlay(paused: !_playing, buffering: _buffering, onPause: () { _togglePause(); _poke(); }, size: 48),
                      const SizedBox(width: 12),
                      _IconBtn(icon: Icons.forward_10_rounded, tooltip: tr('Forward'), size: 28, onTap: () { _seek(_position.value + Duration(seconds: AppSettings.seekSeconds.value)); _poke(); }),
                    ],
                  ),
                ),
              Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 6, 4),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ValueListenableBuilder<Duration>(
                        valueListenable: _position,
                        builder: (context, pos, _) {
                          final dur = _duration.value;
                          final maxMs = dur.inMilliseconds > 0 ? dur.inMilliseconds.toDouble() : 1.0;
                          final curMs = pos.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();
                          return Row(
                            children: [
                              Text(fmt(pos), style: const TextStyle(color: Colors.white, fontSize: 10.5, fontFeatures: [FontFeature.tabularFigures()])),
                              Expanded(
                                child: SliderTheme(
                                  data: SliderTheme.of(context).copyWith(
                                    trackHeight: 2.5,
                                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5.5),
                                    overlayShape: const RoundSliderOverlayShape(overlayRadius: 11),
                                    activeTrackColor: VyseColors.accent,
                                    inactiveTrackColor: Colors.white24,
                                    thumbColor: Colors.white,
                                  ),
                                  child: Slider(
                                    value: curMs,
                                    max: maxMs,
                                    onChanged: (v) { _seek(Duration(milliseconds: v.round())); _poke(); },
                                  ),
                                ),
                              ),
                              Text(fmt(dur), style: TextStyle(color: Colors.white.withValues(alpha: .78), fontSize: 10.5, fontFeatures: const [FontFeature.tabularFigures()])),
                            ],
                          );
                        },
                      ),
                      Row(
                        children: [
                          _IconBtn(icon: Icons.subtitles_rounded, tooltip: tr('Subtitles'), size: 19, onTap: () => openMenuInTab(_Tab.subtitles)),
                          _IconBtn(icon: Icons.speed_rounded, tooltip: tr('Speed'), size: 19, onTap: () => openMenuInTab(_Tab.speed)),
                          if (_store != null || widget.anime != null)
                            _IconBtn(icon: Icons.skip_next_rounded, tooltip: tr('Next episode'), size: 21, onTap: _playNext),
                          _IconBtn(icon: Icons.tune_rounded, tooltip: tr('Settings'), size: 19, onTap: () => openMenuInTab(_Tab.more)),
                          const Spacer(),
                          _IconBtn(icon: Icons.open_in_full_rounded, tooltip: tr('Expand player tab'), size: 18, onTap: () => widget.onExpand?.call()),
                          _IconBtn(icon: Icons.fullscreen_rounded, tooltip: tr('Full screen'), size: 21, onTap: DockedPlayer.toFullscreen),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.mini) return _miniView();
    final size = MediaQuery.sizeOf(context);
    if (widget.docked && size.height < 300) return _compactDockedView();
    // Phone controls apply only to mobile/touch viewports, never narrow desktop windows.
    final phone = PlatformDetector.isMobile(context) && (Layout.isPhone(context) || (_touch && size.shortestSide < 600));
    final safe = MediaQuery.paddingOf(context);
    // embedded in the room there's no window chrome over it (full screen on desktop when expanded)
    final rawTop = _fullscreen || widget.docked || (widget.embedded && (!widget.expanded || isDesktopNative)) ? 0.0 : Layout.windowChrome(context);
    final top = widget.embedded && !widget.expanded ? rawTop : math.max(rawTop, safe.top);
    final bottomInset = safe.bottom;
    final side = phone ? 16.0 : 32.0;
    final leftInset = widget.embedded && !widget.expanded ? side : side + safe.left;
    final rightInset = widget.embedded && !widget.expanded ? side : side + safe.right;
    // the rail and the dock; and with what's playing above them
    final showInfo = !widget.embedded || widget.expanded;
    // (VyseTV's own layout: what's playing is at the top, so the foot is the rail and the tools)
    final stage = _stage;
    final upright = phone && size.height >= size.width;
    final short = size.height < 520;
    // a menu is open on the player's own layout: it stands over the tools, in place of the title
    // and the transport (player_deck.dart)
    final deck = stage && (_panel || _episodes);
    // the title large over the rail, where the window has the height for it
    final card = stage && !phone && !short && showInfo;
    // (Liquid Glass: a phone's keys are on the rail's own line, with no row under it)
    final quiet = stage && Liquid.on;
    final dockH = (stage ? (phone ? (quiet ? 92.0 : (upright ? 148.0 : 126.0)) : (quiet ? 128.0 : 142.0)) : (phone ? 112.0 : 118.0)) + bottomInset;
    // (a short window gives a menu everything but the tools)
    final deckFoot = deck && short ? (phone ? (quiet ? 12.0 : 68.0) : 80.0) + bottomInset : dockH + 10;
    final deckTop = top + (short ? 8.0 : (phone ? 76.0 : 84.0));
    final barH = dockH + (showInfo && !stage ? (phone ? 96.0 : 124.0) : (card ? 170.0 : 0));
    // (a TV's menu takes the whole screen: the dock steps aside, as for the episodes)
    _panelOverDock = _panel && (tvMenus || (short && !stage));
    if (_mpvSubtitles && size.height > 0) {
      final rest = SubtitleStyle.basePosition;
      // bottom subtitles clear the controls while they show; top ones stay put
      _syncSubPos(rest);
    }
    // the whole width of a phone held upright; a phone on its side keeps the picture in view
    // (on a TV both are the whole screen, like the menus: tv_menus.dart)
    final syncW = tvMenus || size.width < 640 ? size.width : (phone ? math.min(500.0, size.width * .62) : math.min(540.0, size.width * .5));
    final episodesW = tvMenus || size.width < 640 ? size.width : (phone ? math.min(460.0, size.width * .6) : math.min(560.0, math.max(400.0, size.width * .5)));

    // Stretch follows the picture's box (a phone turned, a window resized): looked at once laid out
    if (_shape == PictureShape.stretch) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final box = (_videoKey.currentContext?.findRenderObject() as RenderBox?)?.size;
        if (box != null && box != _shapeBox) unawaited(_applyShape());
      });
    }
    final dpadNow = InputModeTracker.isKeyboardMode(context);
    // a menu opened or closed since the last build: focus follows it (after this frame), and
    // back on the controls their idle clock starts over
    _picture.menuIs(_openMenu, returned: _poke);

    // picture-in-picture: the small window shows the video and nothing else
    if (pz.Pip.active.value) return _pipView();
    return CallbackShortcuts(
      // while typing (e.g. the sync panel's search), letters, space and arrows go to the text
      bindings: _typing
          ? {const SingleActivator(LogicalKeyboardKey.escape): _keys.requestFocus}
          : _locked
              ? {
                  const SingleActivator(LogicalKeyboardKey.keyL): () => _setLocked(false),
                  const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false): _flashUnlock,
                  const SingleActivator(LogicalKeyboardKey.goBack, includeRepeats: false): _flashUnlock,
                }
              : {
        // Back: Escape, a remote's Back, a controller's B. Held, it is still one Back. (With
        // a D-pad on a room's tile, Back is the room's: the tile does nothing with it.)
        if (!(_tile && dpadNow)) ...{
          const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false): _backKey,
          const SingleActivator(LogicalKeyboardKey.goBack, includeRepeats: false): _backKey,
          const SingleActivator(LogicalKeyboardKey.browserBack, includeRepeats: false): _backKey,
          const SingleActivator(LogicalKeyboardKey.gameButtonB, includeRepeats: false): _backKey,
        },
        // a remote's media keys and Bluetooth headset hook, wherever focus is
        const SingleActivator(LogicalKeyboardKey.mediaPlayPause, includeRepeats: false): _togglePause,
        const SingleActivator(LogicalKeyboardKey.headsetHook, includeRepeats: false): _togglePause,
        const SingleActivator(LogicalKeyboardKey.mediaPlay, includeRepeats: false): () {
          if (!_playing) _togglePause();
        },
        const SingleActivator(LogicalKeyboardKey.mediaPause, includeRepeats: false): () {
          if (_playing) _togglePause();
        },
        const SingleActivator(LogicalKeyboardKey.mediaFastForward): () => _seek(_position.value + Duration(seconds: AppSettings.seekSeconds.value)),
        const SingleActivator(LogicalKeyboardKey.mediaSkipForward): () => _seek(_position.value + Duration(seconds: AppSettings.seekSeconds.value)),
        const SingleActivator(LogicalKeyboardKey.mediaRewind): () => _seek(_position.value - Duration(seconds: AppSettings.seekSeconds.value)),
        const SingleActivator(LogicalKeyboardKey.mediaSkipBackward): () => _seek(_position.value - Duration(seconds: AppSettings.seekSeconds.value)),
        const SingleActivator(LogicalKeyboardKey.mediaTrackNext, includeRepeats: false): _playNext,
        const SingleActivator(LogicalKeyboardKey.mediaTrackPrevious, includeRepeats: false): _playPrevious,
        const SingleActivator(LogicalKeyboardKey.space): _togglePause,
        const SingleActivator(LogicalKeyboardKey.keyS): () => _openPanel(),
        const SingleActivator(LogicalKeyboardKey.keyC): () => _openPanel(_Tab.subtitles),
        const SingleActivator(LogicalKeyboardKey.keyF): _toggleFullscreen,
        const SingleActivator(LogicalKeyboardKey.keyE): _toggleEpisodes,
        const SingleActivator(LogicalKeyboardKey.keyN): _playNext,
        const SingleActivator(LogicalKeyboardKey.keyP): _playPrevious,
        const SingleActivator(LogicalKeyboardKey.keyA): () {
          _setShape(_shape.next, note: true);
          _poke();
        },
        const SingleActivator(LogicalKeyboardKey.keyD): _openSwitchDevice,
        const SingleActivator(LogicalKeyboardKey.keyR): _toggleLoop,
        const SingleActivator(LogicalKeyboardKey.keyK): _skip85,
        const SingleActivator(LogicalKeyboardKey.keyL): () => _setLocked(!_locked),
        if (_pipOk) const SingleActivator(LogicalKeyboardKey.keyI, includeRepeats: false): _enterPip,
        const SingleActivator(LogicalKeyboardKey.keyM): _minimize,
        const SingleActivator(LogicalKeyboardKey.bracketLeft): () => _stepBrightness(-10),
        const SingleActivator(LogicalKeyboardKey.bracketRight): () => _stepBrightness(10),
        const SingleActivator(LogicalKeyboardKey.backslash): () => _stepBrightness(0),
        const SingleActivator(LogicalKeyboardKey.comma): () => _setSpeed(_speed - 0.05, announce: true),
        const SingleActivator(LogicalKeyboardKey.period): () => _setSpeed(_speed + 0.05, announce: true),
        // With focus on the picture (the controls hidden, or a mouse in charge) the arrows
        // are the player's: Left and Right seek, as always; Up, Down and OK bring the controls
        // up. With focus on a control they move between controls instead.
        if (_keys.hasPrimaryFocus) ...{
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _seek(_position.value - Duration(seconds: AppSettings.seekSeconds.value)),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () => _seek(_position.value + Duration(seconds: AppSettings.seekSeconds.value)),
          const SingleActivator(LogicalKeyboardKey.arrowUp, includeRepeats: false): _enterControls,
          const SingleActivator(LogicalKeyboardKey.arrowDown, includeRepeats: false): _enterControls,
          const SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false): _okOnPicture,
          const SingleActivator(LogicalKeyboardKey.numpadEnter, includeRepeats: false): _okOnPicture,
          const SingleActivator(LogicalKeyboardKey.select, includeRepeats: false): _okOnPicture,
          const SingleActivator(LogicalKeyboardKey.gameButtonA, includeRepeats: false): _okOnPicture,
        },
      },
      child: Focus(
        focusNode: _keys,
        autofocus: !widget.embedded, // in the room, the chat box keeps the keyboard until you click the video
        // (the room's tile as a focus stop; anywhere else this is nothing at all)
        child: FocusableWrapper(
         focusNode: _tileNode,
         canRequestFocus: _tile,
         // (focus moves to the picture first: the tile stops being a control as the window fills)
         onSelect: () {
           _keys.requestFocus();
           widget.onExpand?.call();
         },
         onFocusChange: (_) {
           if (mounted && _tile) _poke();
         },
         disableScale: true,
         borderRadius: 12,
         child: Material(
          // Transparent: the video is a native surface behind Flutter (see VyseVideo).
          color: Colors.transparent,
          child: Listener(
            onPointerSignal: _onPointerSignal,
            child: MouseRegion(
            cursor: _chrome || _sync || _episodes ? MouseCursor.defer : SystemMouseCursors.none,
            onHover: _onPointerHover,
            onExit: (_) => _lastHoverPos = null,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragStart: _canSwipe ? (d) => _swipeStart(d, size.width) : null,
              onVerticalDragUpdate: _canSwipe ? (d) => _swipeUpdate(d, size.height) : null,
              onVerticalDragEnd: _canSwipe ? (_) => _swipeEnd() : null,
              onTapUp: (d) => _pictureTap(d.localPosition.dx, size.width),
              onLongPressStart: _touch && _canSwipe ? (_) => _holdStart() : null,
              onLongPressEnd: _touch ? (_) => _holdEnd() : null,
              onLongPressCancel: _touch ? _holdEnd : null,
              child: Stack(children: [
                // The player: mpv renders into a native surface behind Flutter; VyseVideo
                // clears the pixels here so it shows through whatever the page paints below.
                Positioned.fill(child: pz.VyseVideo(key: _videoKey, player: _player)),
                // (Media3 and a TV's player can't change the picture: dimmer is a shade over it)
                if (_notMpv && _pictureBrightness < 100)
                  Positioned.fill(child: IgnorePointer(child: ColoredBox(color: Colors.black.withValues(alpha: (100 - _pictureBrightness) / 100)))),
                if (_veil) const Positioned.fill(child: ColoredBox(color: Colors.black)),
                if (!_started)
                  Positioned.fill(child: RepaintBoundary(child: _Backdrop(media: widget.media))),
                // on a phone the middle button turns into the spinner while the controls are up
                if (stage ? (_loadingSources || _buffering) && !_chromeUp : _loadingSources || (_buffering && (!phone || !_chromeUp)))
                  Center(child: RepaintBoundary(child: _Spinner(note: _error ?? _note ?? _loadNote ?? (_torrent != null ? _torrentNote : _searchNote))))
                // the player gave the video up: why, where the spinner was
                else if (_failureNow case final f? when !(phone && _chromeUp) && !deck)
                  Center(child: RepaintBoundary(child: PlaybackProblem(title: f.title, why: f.why, hint: f.hint))),
                // a phone or a tablet: what taps on a side skipped, and 2x while held
                if (_tapSkip != 0)
                  Positioned(
                    top: 0,
                    bottom: 0,
                    left: _tapSkip < 0 ? leftInset + 24 : null,
                    right: _tapSkip > 0 ? rightInset + 24 : null,
                    child: Center(child: _SkipBadge(forward: _tapSkip > 0, seconds: _tapSkips * AppSettings.seekSeconds.value)),
                  ),
                if (_held) Positioned(top: top + 18, left: 0, right: 0, child: Center(child: _FastBadge(loading: _speedGuard.easing))),
                // the content warning, top left, where it clears the title bar: it stays put
                // when the controls come and go (it used to drop down as they came up)
                if (_warning case final w?)
                  PositionedDirectional(
                    start: side + 12 + startToEnd(MediaQuery.paddingOf(context)).left,
                    top: top + (stage ? (phone || short ? 122 : 92) : (phone ? 70 : 104)),
                    child: AnimatedOpacity(
                      opacity: _warningUp && !_panel && !_episodes && !_sync ? 1 : 0,
                      duration: const Duration(milliseconds: 450),
                      child: ContentWarningOverlay(warning: w, scale: tvMenus ? 1.3 : (phone ? .9 : 1)),
                    ),
                  ),
                if (AppSettings.letterboxMask.value && _videoW > 0 && _videoH > 0 && size.height > 0) ...[
                  Builder(builder: (context) {
                    final screenAspect = size.width / size.height;
                    final videoAspect = _videoW / _videoH;
                    if (videoAspect <= screenAspect + 0.05) return const SizedBox.shrink();
                    final renderedH = size.width / videoAspect;
                    final bar = math.max(0.0, (size.height - renderedH) / 2);
                    if (bar < 4) return const SizedBox.shrink();
                    return IgnorePointer(
                      child: Stack(
                        children: [
                          Positioned(top: 0, left: 0, right: 0, height: bar, child: const ColoredBox(color: Colors.black)),
                          Positioned(bottom: 0, left: 0, right: 0, height: bar, child: const ColoredBox(color: Colors.black)),
                        ],
                      ),
                    );
                  }),
                ],
                if (_pauseOverlayShown && !_playing && !widget.mini && !_panel && !_episodes && !_sync && !_chaptersOpen)
                  Positioned.fill(
                    child: PauseOverlay(
                      title: widget.media.shown,
                      subtitle: _ep == null ? null : '${episodeLabel(_ep!.season, _ep!.number)}${_ep!.name == null ? '' : ' · ${LocalText.name(_ep!.name!)}'}',
                      overview: widget.media.overview,
                      position: _position.value,
                      duration: _duration.value,
                      onResume: () {
                        setState(() => _pauseOverlayShown = false);
                        _togglePause();
                      },
                    ),
                  ),
                if (_chaptersOpen && _chapters.isNotEmpty)
                  Positioned(
                    top: 0,
                    right: 0,
                    bottom: 0,
                    child: ChaptersSidePanel(
                      chapters: _chapters,
                      position: _position.value,
                      onJump: (at) {
                        _seek(at);
                        setState(() => _chaptersOpen = false);
                      },
                      onClose: () => setState(() => _chaptersOpen = false),
                    ),
                  ),
                if (_showStats)
                  PositionedDirectional(
                    start: leftInset,
                    top: top + (phone ? 64 : 84),
                    child: PlayerStatsHud(
                      player: _player,
                      position: _position,
                      duration: _duration,
                      isHi10p: _isHi10p,
                      nightMode: AppSettings.nightModeAudio.value,
                      onClose: () => setState(() => _showStats = false),
                    ),
                  ),
                if (_insightOpen && widget.anime != null && widget.anime!.anime.characters.isNotEmpty)
                  PositionedDirectional(
                    end: side + 12 + startToEnd(MediaQuery.paddingOf(context)).right,
                    top: top + (phone ? 64 : 84),
                    child: InSightOverlay(
                      characters: widget.anime!.anime.characters,
                      cues: _insightCues,
                      position: _position,
                      onClose: () => setState(() => _insightOpen = false),
                    ),
                  ),
                // Shade behind the controls, so they read over any picture.
                _fade(
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: SizedBox(
                      height: barH + 120,
                      width: double.infinity,
                      child: const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [Color(0xE6000000), Color(0xA6000000), Color(0x00000000)],
                            stops: [0, .5, 1],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                _fade(
                  Align(
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      height: stage && showInfo ? top + 190 : 130,
                      width: double.infinity,
                      child: const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x8C000000), Color(0x00000000)]),
                        ),
                      ),
                    ),
                  ),
                ),
                // mpv and Media3 draw their own subtitles (see _mpvSubtitles). An LG TV's player
                // hands a subtitle file's lines over as text: drawn here, where Settings puts
                // them, and they stay there when the controls show.
                if (!_mpvSubtitles)
                  Positioned.fill(
                    child: CaptionOverlay(
                      lines: _player.subText,
                      initial: _player.currentSubText,
                      pictureAspect: _shapeNow == PictureShape.fit && _zoom <= 100 && _videoW > 0 && _videoH > 0 ? _videoW / _videoH : null,
                      // (a Samsung TV's player hands a Blu-ray's picture subtitles over too)
                      pictures: _tvPlayer ? _player.subPicture : null,
                      initialPicture: _player.currentSubPicture,
                      videoHeight: _videoH,
                    ),
                  ),
                if (stage) Positioned.fill(child: DeckShade(open: deck)),
                // Top: back, and the room's and the lock's buttons.
                _fade(
                  shown: !(deck && short),
                  Align(
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(math.max(0.0, leftInset - 10), top + (phone ? 10 : 18), math.max(0.0, rightInset - 10), 0),
                      child: stage
                          ? StageTop(
                              onEdge: _picture.toWindowBar,
                              phone: phone,
                              leading: [
                        if ((!widget.embedded || widget.expanded) && !widget.docked) ...[
                          _IconBtn(icon: Icons.arrow_back_rounded, tooltip: widget.embedded ? tr('Back to the room (Esc)') : tr('Back (Esc)'), onTap: _back),
                          const SizedBox(width: 8),
                        ],
                              ],
                              trailing: [
                        if (widget.anime != null && widget.anime!.anime.characters.isNotEmpty)
                          _IconBtn(
                            icon: Icons.groups_rounded,
                            tooltip: tr('InSight'),
                            onTap: () => setState(() => _insightOpen = !_insightOpen),
                          ),
                        if (widget.party) const _VoiceButtons(),
                        if (_touch) _IconBtn(icon: Icons.lock_open_rounded, tooltip: tr('Lock'), onTap: () => _setLocked(true)),
                        if (widget.onMinimize != null)
                          _IconBtn(icon: Icons.keyboard_arrow_down_rounded, tooltip: tr('Minimize: keep watching in a small window (M)'), size: 28, onTap: _minimize),
                              ],
                              title: showInfo && !card ? widget.media.shown : null,
                              logo: _logo,
                              episode: _ep == null ? null : '${episodeLabel(_ep!.season, _ep!.number)}${_ep!.name == null ? '' : '  ·  ${LocalText.name(_ep!.name!)}'}',
                              source: _value(_Tab.sources),
                              addon: _pick?.stream.addon,
                              badges: _nowBadges,
                              // (Liquid Glass: in More, with what it is)
                              onSource: showInfo && !deck && !quiet ? () => _openPanel(_Tab.sources) : null,
                            )
                          : DpadRail(onEdge: _picture.toWindowBar, child: Row(children: [
                        if ((!widget.embedded || widget.expanded) && !widget.docked) ...[
                          _IconBtn(icon: Icons.arrow_back_rounded, tooltip: widget.embedded ? tr('Back to the room (Esc)') : tr('Back (Esc)'), onTap: _back),
                          const SizedBox(width: 8),
                        ],
                        if (widget.onMinimize != null)
                          _IconBtn(icon: Icons.keyboard_arrow_down_rounded, tooltip: tr('Minimize: keep watching in a small window (M)'), size: 28, onTap: _minimize),
                        const Spacer(),
                        if (widget.anime != null && widget.anime!.anime.characters.isNotEmpty)
                          _IconBtn(
                            icon: Icons.groups_rounded,
                            tooltip: tr('InSight'),
                            onTap: () => setState(() => _insightOpen = !_insightOpen),
                          ),
                        if (widget.party) const _VoiceButtons(),
                        if (_touch) _IconBtn(icon: Icons.lock_open_rounded, tooltip: tr('Lock'), onTap: () => _setLocked(true)),
                      ])),
                    ),
                  ),
                ),
                if (stage ? phone || _failureNow == null : phone && !_loadingSources)
                  _fade(
                    shown: !deck,
                    Center(
                      child: stage
                          ? StageTransport(
                              scale: phone ? 1 : (size.height < 620 ? 1.15 : 1.4),
                              play: phone
                                  ? _PhonePlay(paused: !_playing && !_loadingSources, buffering: _buffering || _loadingSources, onPause: _togglePause, size: 74)
                                  : PlayKey(paused: !_playing, waiting: _loadingSources || (_buffering && _playing), onTap: _togglePause, size: size.height < 620 ? 76 : 98),
                              seekSeconds: AppSettings.seekSeconds.value,
                              onBack: () => _seek(_position.value - Duration(seconds: AppSettings.seekSeconds.value)),
                              onForward: () => _seek(_position.value + Duration(seconds: AppSettings.seekSeconds.value)),
                              onPrevious: _store == null ? null : _playPrevious,
                              onNext: _store == null && widget.anime == null ? null : _playNext,
                              note: _error ?? _note ?? (_loadingSources || _buffering ? _loadNote ?? (_torrent != null ? _torrentNote : _searchNote) : null),
                            )
                          : _PhoneTransport(
                              paused: !_playing,
                              buffering: _buffering,
                              note: _error ?? _note,
                              onPause: _togglePause,
                              onSeek: _seek,
                              position: _position,
                            ),
                    ),
                  ),
                // Bottom: what's playing, the rail, the dock.
                _fade(
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(leftInset, 0, rightInset, (phone ? 8 : 12) + bottomInset),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (showInfo && !stage) ...[
                            ConstrainedBox(
                              constraints: BoxConstraints(maxWidth: phone ? double.infinity : size.width * .55),
                              child: NowPlaying(
                                title: widget.media.shown,
                                logo: _logo,
                                episode: _ep == null ? null : '${episodeLabel(_ep!.season, _ep!.number)}${_ep!.name == null ? '' : '  ·  ${LocalText.name(_ep!.name!)}'}',
                                source: _value(_Tab.sources),
                                addon: _pick?.stream.addon,
                                addonLabel: _pick?.stream.sourceName,
                                badges: _nowBadges,
                                phone: phone,
                                onSource: () => _openPanel(_Tab.sources),
                              ),
                            ),
                            SizedBox(height: phone ? 10 : 16),
                          ],
                          if (card && !deck)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 16),
                              child: ConstrainedBox(
                                constraints: BoxConstraints(maxWidth: math.min(620, size.width * .45)),
                                child: StageTitle(
                                  title: widget.media.shown,
                                  logo: _logo,
                                  episode: _ep == null ? null : '${episodeLabel(_ep!.season, _ep!.number)}${_ep!.name == null ? '' : '  ·  ${LocalText.name(_ep!.name!)}'}',
                                  about: _started && !_playing && size.height >= 680 ? widget.media.overview : null,
                                  media: widget.server == null && widget.anime == null ? widget.media : null,
                                ),
                              ),
                            ),
                          if (stage && deck && short)
                            const SizedBox.shrink()
                          else if (stage)
                            StageRail(
                              position: _position,
                              duration: _duration,
                              chapters: _chapters,
                              rate: _speed,
                              phone: phone,
                              aside: [if (upright && !quiet) ..._tools(phone: true, landscape: false).where((t) => t.aside)],
                              keys: quiet && phone ? StageKeys(tools: _tools(phone: true, landscape: !upright), onMore: _onMore, width: 44) : null,
                              rail: _rail(),
                            )
                          else ...[
                            RailCaption(position: _position, duration: _duration, chapters: _chapters, rate: _speed),
                            _rail(),
                          ],
                          if (quiet && phone)
                            const SizedBox.shrink()
                          else if (stage && phone)
                            ValueListenableBuilder<CastDevice?>(
                              valueListenable: CastController.instance.activeDevice,
                              builder: (_, castDev, _) => StagePhoneTools(
                                tools: [
                                  for (final t in _tools(phone: true, landscape: !upright, casting: castDev != null))
                                    // (upright, Sources is the button under the title)
                                    if (!upright || (!t.aside && !(showInfo && t.label == tr('Sources')))) t,
                                ],
                              ),
                            )
                          else if (stage)
                            ValueListenableBuilder<CastDevice?>(
                              valueListenable: CastController.instance.activeDevice,
                              builder: (_, castDev, _) => StageDock(
                                // (none on a device whose own keys set it)
                                volume: !playersHaveVolume
                                    ? null
                                    : (slider) => PlayerVolume(
                                        volume: _volume,
                                        max: volumeTopOf(_player), // (130: the boost, where mpv plays)
                                        slider: slider,
                                        onVolume: (v) {
                                          setState(() => _volume = v);
                                          _player.setVolume(v);
                                        },
                                      ),
                                tools: _tools(phone: false, landscape: size.width > size.height, casting: castDev != null),
                                onMore: _onMore,
                              ),
                            )
                          else if (phone)
                            ValueListenableBuilder<CastDevice?>(
                              valueListenable: CastController.instance.activeDevice,
                              builder: (_, castDev, _) => PhoneTools(
                                subtitlesOn: _subtitle != 'Off',
                                onSubtitles: () => _openPanel(_Tab.subtitles),
                                onAudio: () => _openPanel(_Tab.audio),
                                onSpeed: () => _openPanel(_Tab.speed),
                                speedActive: _speed != 1.0,
                                onSettings: _openPanel,
                                onEpisodes: _store == null ? null : _toggleEpisodes,
                                onNext: _store == null && widget.anime == null ? null : _playNext,
                                onPrevious: _store == null ? null : _playPrevious,
                                onSkipIntro: widget.party ? null : _skip85,
                                onLoop: widget.party ? null : _toggleLoop,
                                loop: _loop,
                                shapeLabel: _shape == PictureShape.fit ? null : _shape.label,
                                onShape: () {
                                  _setShape(_shape.next, note: true);
                                  _poke(); // (the controls stay up to read what it changed to)
                                },
                                landscape: size.width > size.height,
                                onRotate: _turnable ? _turn : null,
                                onSwitchDevice: !widget.embedded && !widget.mini ? _openSwitchDevice : null,
                                casting: castDev != null,
                              ),
                            )
                          else if (tvMenus)
                            TvDock(
                              paused: !_playing,
                              subtitlesOn: _subtitle != 'Off',
                              onPause: _togglePause,
                              onSubtitles: () => _openPanel(_Tab.subtitles),
                              onAudio: () => _openPanel(_Tab.audio),
                              onSources: () => _openPanel(_Tab.sources),
                              onSettings: _openPanel,
                              onInfo: () => _openPanel(_Tab.info),
                              onEpisodes: _store == null ? null : _toggleEpisodes,
                              onNext: _store == null && widget.anime == null ? null : _playNext,
                              onPrevious: _store == null ? null : _playPrevious,
                              onSwitchDevice: !widget.embedded && !widget.mini ? _openSwitchDevice : null,
                            )
                          else
                            ValueListenableBuilder<CastDevice?>(
                              valueListenable: CastController.instance.activeDevice,
                              builder: (_, castDev, _) => PlayerDock(
                                paused: !_playing,
                                seekSeconds: AppSettings.seekSeconds.value,
                                volume: _volume,
                                maxVolume: volumeTopOf(_player), // (130: the boost, where mpv plays)
                                showVolume: playersHaveVolume, // (a TV: the remote sets it)
                                subtitlesOn: _subtitle != 'Off',
                                fullscreen: _fullscreen,
                                onPause: _togglePause,
                                onBack: () => _seek(_position.value - Duration(seconds: AppSettings.seekSeconds.value)),
                                onForward: () => _seek(_position.value + Duration(seconds: AppSettings.seekSeconds.value)),
                                onVolume: (v) {
                                  setState(() => _volume = v);
                                  _player.setVolume(v);
                                },
                                onSubtitles: () => _openPanel(_Tab.subtitles),
                                onAudio: () => _openPanel(_Tab.audio),
                                onSpeed: () => _openPanel(_Tab.speed),
                                onSources: () => _openPanel(_Tab.sources),
                                onSettings: _openPanel,
                                onEpisodes: _store == null ? null : _toggleEpisodes,
                                onNext: _store == null && widget.anime == null ? null : _playNext,
                                onPrevious: _store == null ? null : _playPrevious,
                                onAspectRatio: () {
                                  _setShape(_shape.next, note: true);
                                  _poke();
                                },
                                shapeActive: _shape != PictureShape.fit,
                                onLoop: widget.party ? null : _toggleLoop,
                                loop: _loop,
                                onSkipIntro: widget.party ? null : _skip85,
                                onSwitchDevice: !widget.embedded && !widget.mini ? _openSwitchDevice : null,
                                casting: castDev != null,
                                landscape: size.width > size.height,
                                onRotate: _turnable && !widget.embedded && !widget.mini ? _turn : null,
                                onPip: _pipOk && !widget.embedded ? _enterPip : null,
                                onFullscreen: widget.docked ? DockedPlayer.toFullscreen : (isDesktopNative ? _toggleFullscreen : null),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                // Settings panel.
                Positioned.fill(
                  child: ExcludeFocus(
                    excluding: !_panel,
                    child: DpadRegion(
                      node: _panelRegion,
                      child: PlayerPanel(
                        open: _panel,
                        tab: _tab,
                        side: math.max(leftInset, rightInset),
                        top: stage ? deckTop : top,
                        dockH: dockH,
                        onTab: (t) => setState(() => _tab = t),
                        body: _body,
                        // (a TV's screens: any menu's contents, and what each has in use)
                        bodyOf: _pane,
                        // (a link that will not play, picked here: said here)
                        value: (t) => stage && t == _Tab.sources && _failureNow != null ? _error! : _value(t),
                        deck: stage ? deckFoot : null,
                        onClose: () {
                          setState(() => _panel = false);
                          _poke();
                        },
                      ),
                    ),
                  ),
                ),
                // Subtitle sync, from the right edge like the home rail.
                AnimatedPositionedDirectional(
                  duration: const Duration(milliseconds: 340),
                  curve: Curves.easeOutCubic,
                  top: 0,
                  bottom: 0,
                  width: syncW,
                  end: _sync || tvMenus ? 0 : -syncW,
                  child: IgnorePointer(
                    ignoring: !_sync,
                    child: AnimatedOpacity(
                      opacity: _sync ? 1 : 0,
                      duration: const Duration(milliseconds: 220),
                      child: ExcludeFocus(
                        excluding: !_sync,
                        child: DpadRegion(
                        node: _syncRegion,
                        child: SubtitleSyncPanel(
                        cues: _cues,
                        position: _position,
                        duration: _duration,
                        playing: _playing,
                        onPlayPause: _togglePause,
                        onSeekBy: (s) => _seek(_position.value + Duration(milliseconds: (s * 1000).round())),
                        offset: _subOffset,
                        onOffset: (v) {
                          if (_follower) _ownSubs = true; // their own timing from now on
                          // yours from now on: the automatic sync stops for this file
                          _autoOffset = null;
                          _autoSyncStop();
                          setState(() => _subOffset = v);
                          _applySubDelay();
                          // the sync panel nudges in small steps: send where it settles
                          _partyDebounce?.cancel();
                          _partyDebounce = Timer(const Duration(milliseconds: 400), _partyReport);
                        },
                        onClose: () => setState(() => _sync = false),
                      ),
                      ),
                      ),
                    ),
                  ),
                ),
                if (stage && _store != null && _ep != null)
                  Positioned.fill(
                    child: ExcludeFocus(
                      excluding: !_episodes,
                      child: DpadRegion(
                        node: _episodesRegion,
                        child: DeckFrame(
                            open: _episodes,
                            title: tr('Episodes'),
                            wide: true,
                            side: side,
                            top: deckTop,
                            bottom: deckFoot,
                            onClose: () {
                              setState(() => _episodes = false);
                              _poke();
                            },
                            body: (fit) => EpisodeStrip(store: _store, current: _ep!, onPick: _goTo, height: fit.maxBody),
                          ),
                      ),
                    ),
                  )
                else if (_store != null && _ep != null)
                  AnimatedPositionedDirectional(
                    duration: const Duration(milliseconds: 340),
                    curve: Curves.easeOutCubic,
                    top: 0,
                    bottom: 0,
                    width: episodesW,
                    end: _episodes || tvMenus ? 0 : -episodesW,
                    child: IgnorePointer(
                      ignoring: !_episodes,
                      child: AnimatedOpacity(
                        opacity: _episodes ? 1 : 0,
                        duration: const Duration(milliseconds: 220),
                        child: TickerMode(
                          enabled: _episodes,
                          child: ExcludeFocus(
                            excluding: !_episodes,
                            child: DpadRegion(
                              node: _episodesRegion,
                              child: EpisodesPanel(
                                store: _store,
                                current: _ep!,
                                onPick: _goTo,
                                onPrevious: _playPrevious,
                                onClose: () => setState(() => _episodes = false),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (widget.party)
                  Positioned(
                    top: MediaQuery.paddingOf(context).top + (phone ? 64 : 84),
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: AnimatedOpacity(
                        opacity: (_chrome && !_locked) || _waitingFor.isNotEmpty ? 1 : 0,
                        duration: const Duration(milliseconds: 200),
                        child: Center(child: _PartyPill(host: _host, control: WatchParty.canCommand, waitingFor: _waitingFor)),
                      ),
                    ),
                  ),
                // The room: who's in the call, its chat, and a talk button on phones.
                if (widget.party && (!widget.embedded || widget.expanded))
                  PositionedDirectional(
                    start: side + startToEnd(MediaQuery.paddingOf(context)).left,
                    top: top + (phone ? 104 : 124),
                    child: Offstage(
                      offstage: size.width < 640 && (_sync || _episodes || _panel), // they fill a narrow screen
                      child: PartyStrip(controlsUp: _chromeUp && !_locked, touch: _touch, compact: phone, onDone: _keys.requestFocus),
                    ),
                  ),
                // Skip intro / recap / preview / credits.
                AnimatedPositionedDirectional(
                  duration: const Duration(milliseconds: 320),
                  curve: Curves.easeOutCubic,
                  end: rightInset,
                  bottom: _chrome && !_locked ? dockH + 10 : 24 + bottomInset,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 260),
                    transitionBuilder: (child, a) => FadeTransition(
                      opacity: a,
                      child: SlideTransition(position: Tween(begin: Offset(.15 * onward, 0), end: Offset.zero).animate(a), child: child),
                    ),
                    child: _segNow == null || _upNext != null || _sync || _episodes || _locked || _panel
                        ? const SizedBox.shrink()
                        : _SkipButton(
                            key: ValueKey(_segNow),
                            segment: _segNow!,
                            position: _position,
                            duration: _duration,
                            compact: phone,
                            onTap: _skipSegment,
                          ),
                  ),
                ),
                // Up next: rides above the controls, drops lower when they hide.
                AnimatedPositionedDirectional(
                  duration: const Duration(milliseconds: 320),
                  curve: Curves.easeOutCubic,
                  end: rightInset,
                  start: phone ? leftInset : null,
                  width: phone ? null : 440,
                  bottom: _chrome ? dockH + 10 : 24 + bottomInset,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 320),
                    transitionBuilder: (child, a) => FadeTransition(
                      opacity: a,
                      child: SlideTransition(position: Tween(begin: Offset(.12 * onward, 0), end: Offset.zero).animate(a), child: child),
                    ),
                    child: _upNext == null || _sync || _episodes || _locked
                        ? const SizedBox.shrink()
                        : UpNextCard(
                            key: ValueKey('${_upNext!.season}/${_upNext!.number}'),
                            episode: _upNext!,
                            auto: _upNextAtEnd,
                            compact: phone,
                            countdown: upNextWait,
                            onPlay: () {
                              final next = _upNext;
                              if (next != null) _goTo(next, next: true);
                            },
                            onDismiss: () => setState(() {
                              if (_upNextAtEnd) {
                                _endDismissed = true;
                              } else {
                                _upNextDismissed = true;
                              }
                              _upNext = null;
                              _upNextAtEnd = false;
                            }),
                          ),
                  ),
                ),
                ValueListenableBuilder<CastDevice?>(
                  valueListenable: CastController.instance.activeDevice,
                  builder: (_, castDev, _) {
                    if (castDev == null || _locked) return const SizedBox.shrink();
                    return Positioned(
                      top: top + (phone ? 60 : 72),
                      left: 0,
                      right: 0,
                      child: Center(
                        child: Glass(
                          radius: 999,
                          opacity: .84,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.cast_connected_rounded, size: 16, color: VyseColors.accent),
                              const SizedBox(width: 8),
                              Text(
                                'Casting to ${castDev.name}',
                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(width: 10),
                              Pressable(
                                onTap: _openSwitchDevice,
                                builder: (_, hovered, _) => Text(
                                  'Controls',
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: hovered ? VyseColors.text : VyseColors.accent),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Pressable(
                                onTap: () => unawaited(CastController.instance.disconnect(stopMedia: true)),
                                builder: (_, hovered, _) => Text(
                                  'Stop',
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: hovered ? VyseColors.text : VyseDark.textDim),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
                if (_locked)
                  PositionedDirectional(
                    start: leftInset,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: IgnorePointer(
                        ignoring: !_lockHint,
                        child: AnimatedOpacity(
                          opacity: _lockHint ? 1 : 0,
                          duration: const Duration(milliseconds: 200),
                          child: _UnlockButton(onTap: () => _setLocked(false)),
                        ),
                      ),
                    ),
                  ),
                if (_hud != null)
                  Align(
                    alignment: const Alignment(0, -.55),
                    child: IgnorePointer(child: _SwipeHud(brightness: _hud == 'brightness', value: _hudValue, maxVolume: volumeTopOf(_player))),
                  ),
                // "Choose another source": the same sources list, over the video that keeps playing
                if (_sourcesOverlay)
                  Positioned.fill(
                    child: DpadRegion(
                      node: _sourcesRegion,
                      child: SourcesPage(
                        media: widget.media,
                        episode: _ep,
                        runtime: widget.runtime,
                        anime: widget.anime,
                        overlay: true,
                        playing: _pick?.stream,
                        onClose: () => setState(() => _sourcesOverlay = false),
                        onPick: _usePick,
                      ),
                    ),
                  ),
                if (isDesktopNative && !_fullscreen && !widget.embedded)
                  Positioned(top: 0, left: 0, right: 0, child: DpadRegion(node: _picture.windowBar, child: const WindowBar())),
              ]),
            ),
            ),
          ),
         ),
        ),
      ),
    );
  }

  /// The player's own layout (a TV has its own, whatever is chosen).
  bool get _stage => AppSettings.playerStage && !tvMenus;

  // (on the player's own layout the episodes are a menu over the tools, which stay)
  bool get _chromeUp => _chrome && !_sync && (!_episodes || _stage) && !_panelOverDock;

  Widget _rail() => PlayerRail(
    position: _position,
    duration: _duration,
    buffered: _buffered,
    chapters: _chapters,
    marks: _segments,
    thumbs: _thumbs,
    onSeek: _seek,
    seekSeconds: AppSettings.seekSeconds.value,
  );

  /// Everything the classic dock's keys do, for VyseTV's own layout (player_stage.dart).
  List<StageTool> _tools({required bool phone, required bool landscape, bool casting = false}) => [
    if (_store != null) StageTool(label: tr('Episodes'), main: true, icon: Icons.video_library_outlined, tooltip: phone ? tr('Episodes') : tr('Episodes (E)'), open: _episodes, onTap: _toggleEpisodes),
    StageTool(
      label: tr('Subtitles'),
      main: true,
      icon: _subtitle != 'Off' ? Icons.closed_caption_rounded : Icons.closed_caption_off_outlined,
      tooltip: phone ? tr('Subtitles') : tr('Subtitles (C)'),
      on: _subtitle != 'Off',
      open: _panel && _tab == _Tab.subtitles,
      onTap: () => _openPanel(_Tab.subtitles),
    ),
    StageTool(label: tr('Audio'), detail: _value(_Tab.audio), icon: Icons.graphic_eq_rounded, tooltip: tr('Audio'), open: _panel && _tab == _Tab.audio, onTap: () => _openPanel(_Tab.audio)),
    StageTool(label: tr('Quality'), detail: _value(_Tab.quality), icon: Icons.high_quality_outlined, tooltip: tr('Quality'), open: _panel && _tab == _Tab.quality, onTap: () => _openPanel(_Tab.quality)),
    StageTool(label: tr('Sources'), detail: _value(_Tab.sources), icon: Icons.stream_rounded, tooltip: tr('Sources'), open: _panel && _tab == _Tab.sources, onTap: () => _openPanel(_Tab.sources)),
    StageTool(label: _speed == 1 ? tr('Speed') : _speedLabel(_speed), detail: _value(_Tab.speed), icon: Icons.speed_rounded, tooltip: tr('Speed'), on: _speed != 1, open: _panel && _tab == _Tab.speed, onTap: () => _openPanel(_Tab.speed)),
    if (!widget.party)
      StageTool(
        label: tr('Skip +85s'),
        icon: Icons.double_arrow_rounded,
        tooltip: phone ? tr('Skip +85s') : tr('Skip +85s (K)'),
        onTap: _skip85,
      ),
    if (!widget.party)
      StageTool(
        label: _loop ? tr('Loop: On') : tr('Loop: Off'),
        icon: _loop ? Icons.repeat_one_rounded : Icons.repeat_rounded,
        tooltip: phone ? (_loop ? tr('Loop: On') : tr('Loop: Off')) : (_loop ? tr('Loop: On (R)') : tr('Loop: Off (R)')),
        on: _loop,
        onTap: _toggleLoop,
      ),
    if (!widget.embedded && !widget.mini)
      StageTool(
        label: tr('Cast'),
        icon: casting ? Icons.cast_connected_rounded : Icons.cast_rounded,
        tooltip: phone ? tr('Cast / Devices') : tr('Cast / Switch device (D)'),
        on: casting,
        onTap: _openSwitchDevice,
      ),
    StageTool(
      label: _shape == PictureShape.fit ? tr('Picture') : _shape.label,
      detail: _shape.label,
      icon: Icons.aspect_ratio_rounded,
      tooltip: phone ? tr('Aspect ratio') : tr('Aspect ratio (A)'),
      on: _shape != PictureShape.fit,
      aside: true,
      wordless: true,
      onTap: () {
        _setShape(_shape.next, note: true);
        _poke(); // (the controls stay up to read what it changed to)
      },
    ),
    if (_turnable && !widget.embedded && !widget.mini)
      StageTool(
        label: tr('Rotate'),
        main: true,
        icon: landscape ? Icons.stay_current_portrait_rounded : Icons.screen_rotation_rounded,
        tooltip: landscape ? tr('Turn upright') : tr('Turn sideways'),
        aside: true,
        wordless: true,
        onTap: _turn,
      ),
    StageTool(label: tr('Settings'), icon: Icons.tune_rounded, tooltip: phone ? tr('Settings') : tr('Settings (S)'), open: _panel && (_tab == _Tab.more || _tab == _Tab.info), onTap: () => _openPanel(_panel && _tab == _Tab.info ? _Tab.info : _Tab.more)),
    if (_pipOk && !widget.embedded) StageTool(label: tr('Pop out'), icon: Icons.picture_in_picture_alt_rounded, tooltip: tr('Picture-in-picture (I)'), wordless: true, aside: true, onTap: _enterPip),
    if (!phone && (isDesktopNative || widget.docked))
      StageTool(
        label: tr('Full screen'),
        main: true,
        icon: !widget.docked && _fullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
        tooltip: tr('Full screen (F)'),
        wordless: true,
        onTap: widget.docked ? DockedPlayer.toFullscreen : _toggleFullscreen,
      ),
  ];

  Widget _fade(Widget child, {bool shown = true}) {
    final up = _chromeUp && shown;
    return IgnorePointer(
    ignoring: !up,
    // hidden controls take no taps, and no focus either
    child: ExcludeFocus(
      excluding: !up,
      // quick to appear, slower to fade away
      child: AnimatedOpacity(
        opacity: up ? 1 : 0,
        duration: Duration(milliseconds: up ? 110 : 280),
        child: RepaintBoundary(child: child),
      ),
    ),
  );
  }

  /// Films and shows: each source in the order it's asked, opening to its links.
  Widget _filmSourcesPane(FilmSession session) {
    SourceState? shown(FilmState s) => switch (s) {
      FilmState.untried => null,
      FilmState.trying => SourceState.loading,
      FilmState.ready => SourceState.ready,
      FilmState.dead => SourceState.dead,
    };
    final hState = _hybrid?.state.value;
    final grouped = <String, List<AddonPick>>{};
    for (final p in hState?.items ?? const <AddonPick>[]) {
      grouped.putIfAbsent(p.stream.addon.name, () => []).add(p);
    }
    final extraSources = <MenuFilmSource>[
      for (final entry in grouped.entries)
        () {
          final first = entry.value.first.stream.addon;
          final badge = first.cloudstream
              ? 'CloudStream'
              : first.plugins
                  ? 'Plugin'
                  : first.builtIn
                      ? 'Built-in'
                      : 'Stremio';
          return MenuFilmSource(
            id: 'hybrid:${first.manifestUrl}',
            name: entry.key,
            note: badge,
            state: SourceState.ready,
            links: [
              for (final p in entry.value)
                MenuLink(
                  name: hybridStreamLabel(p.stream),
                  quality: p.stream.quality == 'SD' ? null : p.stream.quality,
                  format: p.stream.torrent ? 'Torrent' : (p.stream.usenet ? 'Usenet' : null),
                  state: SourceState.ready,
                  current: _pick != null && p.stream.sameAs(_pick!.stream),
                  onTap: () {
                    setState(() => _panel = false);
                    _usePick(p);
                  },
                ),
            ],
          );
        }(),
    ];
    return FilmSourcesPane(
      hostOrder: _hostOrder,
      allAtOnce: _allAtOnce,
      extraSources: extraSources,
      extraLoading: hState?.loading ?? false,
      extraPendingCount: hState?.pending.length ?? 0,
      onRefreshExtra: !_follower && !widget.party && Addons.streamAddons.isNotEmpty
          ? () => unawaited(_startHybridBackground(_loadId, _ep, bypassCache: true, bypassCooldown: true))
          : null,
      onReportBad: !_follower ? _reportBadCurrentSource : null,
      sources: [
        for (final s in session.sources)
          MenuFilmSource(
            id: s.source.id,
            name: s.source.name,
            note: tr(s.source.note),
            servers: s.isMovy,
            state: s.isMovy ? SourceState.ready : shown(s.state),
            pingMs: s.pingMs,
            // (what its links are in, once it has looked: Movy's servers say from the start)
            regions: s.isMovy || s.state == FilmState.ready
                ? regionsOf([for (final l in s.links) if (l.state != FilmState.dead) l.audio], original: _ownLanguage)
                : const [],
            links: [
              for (final l in s.links)
                MenuLink(
                  name: l.name,
                  quality: switch (l == _playingLink ? _nowQuality : l.quality) {
                    '' => null,
                    final q => q,
                  },
                  format: l.format,
                  audio: l.audio,
                  pingMs: l.pingMs,
                  state: shown(l.state),
                  current: _pick == null && l == _playingLink,
                  unsupported: l.format == 'DASH' && !(_session?.dash ?? true),
                  onTap: () => _tapLink(l),
                ),
            ],
            onOpen: s.isMovy ? null : () => session.scrape(s),
          ),
      ],
      onMore: !widget.embedded && Addons.streamAddons.isNotEmpty
          ? () => setState(() {
              _panel = false;
              _sourcesOverlay = true;
            })
          : null,
    );
  }

  Widget _body(PanelFit fit) => _pane(_tab, fit);

  /// What [tab]'s menu holds.
  Widget _pane(_Tab tab, PanelFit fit) => switch (tab) {
    _Tab.sources when _session != null && widget.server == null && widget.anime == null => _filmSourcesPane(_session!),
    _Tab.sources => SourcesPane(
      now: _pick == null
          ? null
          : MenuNow(
              title: _value(_Tab.sources),
              leading: AddonLogo(addon: _pick!.stream.addon, size: 30, label: _pick!.stream.sourceName),
              badges: _nowBadges.isEmpty ? null : BadgeRow(badges: _nowBadges, height: 14),
            ),
      onReportBad: (_pick != null || (_films && _session != null)) && !_follower ? _reportBadCurrentSource : null,
      onMore: widget.embedded || (_pick == null && Addons.streamAddons.isEmpty)
          ? null
          : () => setState(() {
              _panel = false;
              _sourcesOverlay = true;
            }),
      sources: [
        for (final s in _servers)
          () {
            final i = _sources.indexWhere((x) => x.server == s.name);
            final current = i >= 0 && i == _source && !_loadingSources;
            return MenuSource(
              name: s.name,
              note: s.note == null ? null : tr(s.note!),
              quality: i < 0 ? null : switch (current ? _nowQuality : _sources[i].quality) { '' => null, final q => q },
              pingMs: _serverPing[s.name],
              state: _serverState[s.name] ?? _Srv.ready,
              current: current,
              onTap: () => current ? null : _pickNamed(s.name),
            );
          }(),
      ],
    ),
    _Tab.quality => QualityPane(
      auto: _variants.length > 1 && _hasAuto
          ? MenuQuality(
              label: tr('Auto'),
              detail: tr('Highest this server has ({label})', {'label': _variants.first.label}),
              selected: _variant == null,
              onTap: () => _pickQuality(null),
            )
          : null,
      only: _variants.length > 1
          ? null
          : MenuQuality(
              label: _nowQuality.isEmpty ? tr('Loading…') : _nowQuality,
              detail: [
                if (_videoW > 0) '$_videoW×$_videoH',
                if (_sources.isNotEmpty) tr('the only quality on {server}', {'server': _sources[_source].server}),
              ].join(' · '),
            ),
      items: [
        if (_variants.length > 1)
          for (var i = 0; i < _variants.length; i++)
            MenuQuality(
              label: _variants[i].label,
              detail: [
                if (_variants[i].width > 0) '${_variants[i].width}×${_variants[i].height}',
                if (_variants[i].bandwidth > 0 && _variants[i].width > 0) tr('{value} Mbps', {'value': (_variants[i].bandwidth / 1e6).toStringAsFixed(1)}),
                if (_variants[i].decoderDoubt) tr("this TV's decoder may not play it"),
              ].join(' · '),
              selected: _variant == i,
              onTap: () => _pickQuality(i),
            ),
      ],
    ),
    _Tab.audio => AudioPane(
      tracks: [
        for (final t in _audioTracks)
          MenuAudio(
            title: _audioShown(t),
            detail: _audioInfo(t, single: _audioTracks.length == 1),
            current: t.id == _audioNow?.id,
            onTap: () {
              if (t.id == _audioNow?.id) return;
              if (_follower) _ownAudio = true; // theirs from now on (Follow the host takes it back)
              _switch(tr('Switching to {audioShown}', {'audioShown': _audioShown(t)}), () {});
              _audioWanted = _audioName(t); // (and kept through reopens and the next episodes)
              _audioSetFor = _openSeq;
              _player.selectAudioTrack(t);
            },
          ),
      ],
      // the source that's playing, when its languages are links of their own (a party's guest
      // plays the host's link: the host switches the room's source, so theirs are only named)
      links: _follower ? const [] : _linkLanguages,
      others: _follower ? const [] : _otherSourceLanguages,
      hostPicks: _follower ? [for (final l in [..._linkLanguages, ..._otherSourceLanguages]) l.title] : const [],
      follow: _follower && _ownAudio
          ? MenuAudio(title: tr("Follow the host's audio"), detail: WatchParty.state.value?.audio ?? tr('Your own preference, as the host picked none'), onTap: _followHostAudio)
          : null,
      linksCaption: tr('Also on {name}', {'name': _playingLink?.source.name ?? ''}),
      elsewhere: [
        // other languages live on their own servers
        for (final s in _servers)
          if (s.audio != null &&
              (_sources.isEmpty || _sources[_source].server != s.name) &&
              s.audio!.toLowerCase() != _playingLink?.audio?.toLowerCase() &&
              _servers.where((x) => x.audio == s.audio && _serverState[x.name] != _Srv.dead).firstOrNull == s)
            MenuAudio(title: tr(s.audio!), detail: tr('Dubbed · switches to {name}', {'name': s.name}), onTap: () => _pickNamed(s.name)),
        // on an anime dub: back to the original
        if (widget.anime != null && _sources.isNotEmpty && _sources[_source].audio != null)
          for (final s in _servers.where((s) => s.audio == null && _serverState[s.name] != _Srv.dead).take(1))
            MenuAudio(title: tr('Japanese'), detail: tr('Original audio · switches to {name}', {'name': s.name}), onTap: () => _pickNamed(s.name)),
      ],
      // (none of it on an LG TV: the sound is the TV's own to decode or pass on, see _applySound)
      sound: _tvPlayer ? const [] : [
        MenuStepper(
          title: tr('Audio sync'),
          detail: tr('Fixes lip-sync · + plays the sound later'),
          label: _delayLabel,
          changed: AppSettings.audioDelayMs.value != 0,
          onMinus: () => _nudgeDelay(-50),
          onPlus: () => _nudgeDelay(50),
          onReset: () => AppSettings.audioDelayMs.set(0),
        ),
        MenuChoice<String>(
          title: tr('Channels'),
          detail: tr('Stereo folds surround down for headphones and TV speakers'),
          // (Media3 has no 5.1 limit: it plays that choice as Original)
          value: _media3 && AppSettings.audioChannels.value == 'surround51' ? 'original' : AppSettings.audioChannels.value,
          options: [('original', tr('Original')), if (!_media3) const ('surround51', '5.1'), ('stereo', tr('Stereo'))],
          onChanged: AppSettings.audioChannels.set,
        ),
        MenuToggle(
          title: tr('Volume levelling'),
          detail: tr('Evens out quiet talk and loud action'),
          value: AppSettings.volumeLevelling.value,
          onChanged: AppSettings.volumeLevelling.set,
        ),
        if (!Platform.isIOS)
          MenuToggle(
            title: tr('Passthrough'),
            detail: tr('Sends Dolby and DTS, Atmos too, untouched to a TV or receiver that takes them · not with levelling, stereo or other speeds'),
            value: AppSettings.audioPassthrough.value,
            onChanged: AppSettings.audioPassthrough.set,
          ),
      ],
    ),
    _Tab.subtitles => SubtitlesPane(
      fit: fit,
      offset: _subOffset,
      tracks: [..._builtIn, ..._subtitleTracks],
      loading: _subsLoading,
      active: _activeSubTrack,
      art: widget.media.backdrop('w780'),
      onTrack: (t) {
        if (_follower) _ownSubs = true; // anyone can pick their own; the host's stop applying
        _subsChosen = true;
        _setSubtitleTrack(t);
      },
      onSync: _openSync,
      autoSync: AppSettings.autoSyncSubtitles.value,
      autoSyncNote: _autoSyncNote,
      onAutoSync: AppSettings.autoSyncSubtitles.set,
      onSyncNow: _canSyncNow ? _syncNow : null,
      onUndoSync: _syncMap != null ? _undoSync : null,
      onFollowHost: _follower && _ownSubs ? _followHostSubs : null,
      onLoadLocal: _loadLocalSubtitle,
      readAloud: SubtitleTts.enabled.value,
      onReadAloud: SubtitleTts.supported ? () => setState(() => SubtitleTts.toggle()) : null,
      secondaryActive: _secondarySubTrack,
      onSecondaryTrack: _notMpv ? _setSecondarySubtitleTrack : null,
    ),
    _Tab.speed => SpeedPane(
      speeds: [for (final s in _speeds) (s, _speedLabel(s))],
      more: [for (final s in _moreSpeeds) (s, _speedLabel(s))],
      value: _speed,
      position: _position,
      duration: _duration,
      onChanged: _setSpeed,
    ),
    _Tab.more => MorePane(
      sections: [
        (tr('Picture'), [
          MenuChoice<PictureShape>(
            title: tr('Aspect ratio'),
            detail: tr('Fill crops it to the screen, Stretch pulls it to it. 16:9, 4:3 and 21:9 last until the player closes'),
            value: _shape,
            options: [for (final s in PictureShape.values) (s, s.label)],
            onChanged: _setShape,
          ),
          MenuStepper(
            title: tr('Zoom'),
            detail: tr('Crop the black bars, or shrink the picture'),
            label: '$_zoom%',
            changed: _zoom != 100,
            onMinus: () => _setZoom(_zoom - 5),
            onPlus: () => _setZoom(_zoom + 5),
            onReset: () => _setZoom(100),
          ),
          MenuStepper(
            title: tr('Brightness'),
            detail: tr('Adjust picture luminance (50%–200%)'),
            label: '$_pictureBrightness%',
            changed: _pictureBrightness != 100,
            onMinus: () => _stepBrightness(-10),
            onPlus: () => _stepBrightness(10),
            onReset: () => _stepBrightness(0),
          ),
          // (ambient lighting and upscaling are mpv shaders: not offered on a Media3 player or
          // an LG TV's)
          if (!_notMpv)
            MenuToggle(
              title: tr('Ambient lighting'),
              detail: tr('Fills the black bars with a soft glow of the picture'),
              value: AppSettings.ambientLight.value,
              onChanged: (on) {
                AppSettings.ambientLight.set(on);
                // (it glows in the black bars of a picture shown whole)
                if (on && _shape != PictureShape.fit) _setShape(PictureShape.fit);
              },
            ),
          if (!_notMpv && AppSettings.ambientLight.value)
            MenuStepper(
              title: tr('Glow brightness'),
              detail: tr('Its colours and the rest are in Settings, under Ambient light'),
              label: '${AppSettings.glowPower.value}%',
              changed: AppSettings.glowPower.value != 100,
              onMinus: () => _stepGlow(-20),
              onPlus: () => _stepGlow(20),
              onReset: () => _stepGlow(0),
            ),
        ]),
        (tr('Controls'), [
          if (!tvMenus)
            MenuChoice<String>(
              title: tr('Player layout'),
              detail: tr('VyseTV: Play in the middle, menus over the picture. Classic: the one before it'),
              value: AppSettings.playerStage ? 'stage' : 'classic',
              options: [('stage', tr('VyseTV')), ('classic', tr('Classic'))],
              onChanged: (v) => setState(() => AppSettings.playerLook.set(v)),
            ),
          if (!widget.party)
            MenuToggle(
              title: tr('Loop video'),
              detail: tr('Replay automatically when this video ends (R)'),
              value: _loop,
              onChanged: (_) => _toggleLoop(),
            ),
          if (!widget.party && !widget.embedded && !widget.mini)
            MenuToggle(
              title: tr('Return to sources on end'),
              detail: tr('Open the sources list when playback finishes without a next episode'),
              value: AppSettings.returnToSourcesOnEnd.value,
              onChanged: (on) {
                AppSettings.returnToSourcesOnEnd.set(on);
                setState(() {});
              },
            ),
          if (!widget.party)
            MenuToggle(
              title: tr('Auto-swap stalled sources'),
              detail: tr('Switch to another source if playback stalls or fails to start'),
              value: AppSettings.autoSourceSwap.value,
              onChanged: (on) {
                AppSettings.autoSourceSwap.set(on);
                setState(() {});
              },
            ),
          if (!widget.party)
            MenuRow(
              title: tr('Skip +85s'),
              detail: tr('Jump forward past openings or recaps (K)'),
              onTap: _skip85,
            ),
          if (!_notMpv)
            MenuRow(
              title: tr('Take snapshot'),
              detail: tr('Save the current video frame as a PNG image'),
              onTap: _takeSnapshot,
            ),
          MenuRow(
            title: _locked ? tr('Unlock controls') : tr('Lock screen controls'),
            detail: tr('Prevent accidental taps or key presses (L)'),
            onTap: () {
              setState(() => _panel = false);
              _setLocked(!_locked);
            },
          ),
        ]),
        if (!_notMpv)
          (tr('Audio & diagnostics'), [
            MenuToggle(
              title: tr('Night mode (dialogue boost)'),
              detail: tr('Boosts quiet speech and softens loud explosions'),
              value: AppSettings.nightModeAudio.value,
              onChanged: (on) {
                AppSettings.nightModeAudio.set(on);
                _applyNightModeAudio();
                setState(() {});
              },
            ),
            MenuToggle(
              title: tr('Stats for nerds'),
              detail: tr('Live codec, resolution, FPS, dropped frames, and audio HUD'),
              value: _showStats,
              onChanged: (on) => setState(() => _showStats = on),
            ),
            MenuToggle(
              title: tr('Pause overlay'),
              detail: tr('Show title, overview, and finish time after pausing 4s'),
              value: AppSettings.pauseOverlay.value,
              onChanged: (on) {
                AppSettings.pauseOverlay.set(on);
                if (!on) _pauseOverlayShown = false;
                setState(() {});
              },
            ),
            MenuToggle(
              title: tr('OLED letterbox mask'),
              detail: tr('Mask ultra-wide top and bottom bars with pure black'),
              value: AppSettings.letterboxMask.value,
              onChanged: (on) {
                AppSettings.letterboxMask.set(on);
                setState(() {});
              },
            ),
            if (_chapters.isNotEmpty)
              MenuRow(
                title: tr('Chapters ({n})', {'n': _chapters.length}),
                detail: tr('Jump to any embedded video chapter'),
                selected: _chaptersOpen,
                start: false,
                onTap: () => setState(() {
                  _panel = false;
                  _chaptersOpen = true;
                }),
              ),
          ]),
        if (!_notMpv)
          (tr('Upscaling'), [
            // (on a TV only the ones its graphics chip runs smoothly: see Upscaler.offered)
            for (final u in pz.Upscaler.offered)
              MenuRow(title: tr(u.label), detail: tr(u.detail), selected: pz.Upscaler.chosen(AppSettings.upscaler.value).id == u.id, start: false, onTap: () => AppSettings.upscaler.set(u.id)),
          ]),
        if (!widget.party)
          (tr('Sleep timer'), [
            MenuChoice<int>(
              title: _sleepTitle,
              value: _sleepMinutes ?? 0,
              options: [(0, tr('Off')), (15, tr('{m}m', {'m': 15})), (30, tr('{m}m', {'m': 30})), (60, tr('{h}h', {'h': 1})), (90, tr('{h}h', {'h': '1½'})), (-1, tr('Episode'))],
              onChanged: _setSleep,
            ),
          ]),
        (tr('Display'), [
          // (an LG TV says it is Linux; its player and panel do HDR by themselves)
          if ((Platform.isWindows || Platform.isLinux) && !_tvPlayer)
            MenuToggle(
              title: tr('HDR'),
              detail: tr('Real HDR on an HDR screen · off maps it to SDR'),
              value: AppSettings.hdrOutput.value,
              onChanged: AppSettings.hdrOutput.set,
            ),
          if (Platform.isWindows || Platform.isAndroid)
            MenuToggle(
              title: tr('Match refresh rate'),
              detail: Platform.isWindows ? tr("Switches the screen to the video's frame rate in full screen") : tr("Switches the screen to the video's frame rate"),
              value: AppSettings.matchRefreshRate.value,
              onChanged: (on) {
                AppSettings.matchRefreshRate.set(on);
                setState(() {});
                if (on) {
                  _displayTried = false;
                  unawaited(_maybeMatchDisplay());
                } else {
                  unawaited(_display.restore());
                }
              },
            ),
        ]),
        (tr('Open'), [
          if (!widget.embedded && !widget.mini)
            MenuRow(
              title: tr('Cast to TV / Switch device'),
              detail: tr('Stream to Chromecast, DLNA TVs, or another VyseTV device (D)'),
              chevron: true,
              onTap: () {
                setState(() => _panel = false);
                _openSwitchDevice();
              },
            ),
          if (_pipOk) MenuRow(title: tr('Picture-in-picture'), detail: tr('Keep watching in a small window'), chevron: true, onTap: _enterPip),
          if (_canDownload)
            MenuRow(
              title: tr('Download'),
              detail: tr('Saves it to this device · see Downloads'),
              onTap: _download,
            ),
          if (_canCopyLink)
            MenuRow(
              title: tr('Copy link'),
              // (a portal's address has its sign-in in it: said here, before it is pasted somewhere)
              detail: _linkIsLocal
                  ? tr('Plays on this device only, while VyseTV stays open')
                  : (widget.server is IptvPlayback ? tr("The stream address · it holds your portal's sign-in") : tr('The stream address, to paste into another app')),
              onTap: _copyLink,
            ),
          // not in a watch party: another app would be handed the room's link
          if (!widget.party)
            for (final p in _externals)
              MenuRow(title: tr('Open in {name}', {'name': p.name}), detail: tr('From where you are · VyseTV pauses'), chevron: true, onTap: () => _openExternal(p)),
        ]),
        (tr('This video'), [
          MenuRow(
            title: tr('Stream info'),
            detail: tr('What is playing, and a card for reporting a problem'),
            chevron: true,
            start: false,
            onTap: () => setState(() => _tab = _Tab.info),
          ),
        ]),
      ],
    ),
    // (in the card it is reached from More, and goes back to it; a TV has a key for it)
    _Tab.info => InfoPane(report: _report, onRefresh: () => unawaited(_refreshReport()), onBack: tvMenus ? null : () => setState(() => _tab = _Tab.more)),
  };
}

// ───────────────────────── Backdrop & loading ─────────────────────────

class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.media});
  final Media media;

  @override
  Widget build(BuildContext context) {
    final url = media.backdrop(Layout.isPhone(context) ? 'w1280' : 'original');
    return Stack(fit: StackFit.expand, children: [
      if (url != null)
        CachedNetworkImage(
          imageUrl: url,
          fit: BoxFit.cover,
          filterQuality: FilterQuality.low,
          memCacheWidth: screenDecodeWidth(context),
          fadeInDuration: const Duration(milliseconds: 500),
          placeholder: (_, _) => media.backdrop() == null
              ? const ColoredBox(color: Colors.black)
              : Image(image: ResizeImage(CachedNetworkImageProvider(media.backdrop()!), width: screenDecodeWidth(context)), fit: BoxFit.cover),
          errorWidget: (_, _, _) => const ColoredBox(color: Colors.black),
        ),
      ColoredBox(color: Colors.black.withValues(alpha: .55)),
      const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x99000000), Color(0x00000000), Color(0x00000000), Color(0xCC000000)],
            stops: [0, .2, .65, 1],
          ),
        ),
      ),
    ]);
  }
}

/// What taps on a side of the picture skipped, at that side.
class _SkipBadge extends StatelessWidget {
  const _SkipBadge({required this.forward, required this.seconds});
  final bool forward;
  final int seconds;

  @override
  Widget build(BuildContext context) {
    final icon = Icon(forward ? Icons.fast_forward_rounded : Icons.fast_rewind_rounded, size: 22, color: Colors.white);
    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: .55), borderRadius: BorderRadius.circular(28)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (!forward) ...[icon, const SizedBox(width: 6)],
          ownText(
            tr('{n}s', {'n': '${forward ? '+' : '−'}$seconds'}),
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Colors.white, fontFeatures: [FontFeature.tabularFigures()]),
          ),
          if (forward) ...[const SizedBox(width: 6), icon],
        ]),
      ),
    );
  }
}

/// Shown while the picture is held down: playing at 2x.
class _FastBadge extends StatelessWidget {
  const _FastBadge({this.loading = false});

  /// At normal speed for a moment, to load ahead.
  final bool loading;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: .55), borderRadius: BorderRadius.circular(24)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        const Text('2x', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Colors.white)),
        const SizedBox(width: 4),
        if (loading)
          const Padding(padding: EdgeInsets.all(2), child: SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)))
        else
          const Icon(Icons.fast_forward_rounded, size: 18, color: Colors.white),
      ]),
    ),
  );
}

class _Spinner extends StatelessWidget {
  const _Spinner({this.note});
  final String? note;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      SizedBox.square(
        dimension: 46,
        child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white, strokeCap: StrokeCap.round),
      ),
      AnimatedSize(
        duration: const Duration(milliseconds: 200),
        child: note == null
            ? const SizedBox(width: 0)
            : Padding(
                padding: const EdgeInsets.only(top: 16),
                child: ownText(note!, style: const TextStyle(fontSize: 13, color: VyseDark.textDim)),
              ),
      ),
    ]),
  );
}

/// Why the video is not playing, where the spinner was: what happened, why, and what to do.
class PlaybackProblem extends StatelessWidget {
  const PlaybackProblem({super.key, required this.title, required this.why, required this.hint});
  final String title;
  final String why;
  final String hint;

  static String _sentence(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: LayoutBuilder(
      builder: (context, box) {
        // A watch party's tile is too small for the three lines: there, what happened and why.
        if (box.maxHeight < 260 || box.maxWidth < 300) {
          return Padding(
            padding: const EdgeInsets.all(12),
            child: ownText(
              why.isEmpty ? title : '$title: $why',
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5, height: 1.3, fontWeight: FontWeight.w600, color: Colors.white),
            ),
          );
        }
        return ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.error_outline_rounded, size: 34, color: Colors.white),
              const SizedBox(height: 12),
              ownText(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: Colors.white)),
              for (final line in [why, hint])
                if (line.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: ownText(_sentence(line), textAlign: TextAlign.center, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, height: 1.35, color: VyseDark.textDim)),
                  ),
            ]),
          ),
        );
      },
    ),
  );
}

/// A phone's Play / pause.
class _PhonePlay extends StatelessWidget {
  const _PhonePlay({required this.paused, required this.buffering, required this.onPause, this.size = 62});
  final bool paused;
  final bool buffering;
  final VoidCallback onPause;
  final double size;

  @override
  Widget build(BuildContext context) => Pressable(
          onTap: onPause,
          autofocus: true, // with a D-pad, the controls start here when they come up
          builder: (context, _, pressed) => Squish(
            scale: pressed ? .92 : 1,
            duration: const Duration(milliseconds: 120),
            // buffering: the spinner takes the button's place (it still pauses), not a ring
            // squeezed round its corners
            child: SizedBox.square(
              dimension: size + 10,
              child: Center(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 160),
                  child: buffering && !paused
                      ? const SizedBox.square(
                          key: ValueKey('wait'),
                          dimension: 46,
                          child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white, strokeCap: StrokeCap.round),
                        )
                      : Liquid.on
                      ? VideoGlass(
                          key: const ValueKey('button'),
                          child: SizedBox.square(dimension: size, child: Icon(paused ? Icons.play_arrow_rounded : Icons.pause_rounded, size: size * .62, color: Colors.white)),
                        )
                      : Container(
                          key: const ValueKey('button'),
                          width: size,
                          height: size,
                          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(size * .42)),
                          child: Icon(paused ? Icons.play_arrow_rounded : Icons.pause_rounded, size: size * .58, color: Colors.black),
                        ),
                ),
              ),
            ),
          ),
        );
}

class _PhoneTransport extends StatelessWidget {
  const _PhoneTransport({required this.paused, required this.buffering, required this.note, required this.onPause, required this.onSeek, required this.position});
  final bool paused;
  final bool buffering;
  final String? note;
  final VoidCallback onPause;
  final ValueChanged<Duration> onSeek;
  final ValueListenable<Duration> position;

  // (the same way round in every language, as the picture and the seek bar are)
  @override
  Widget build(BuildContext context) => LeftToRight(child: Builder(builder: _build));

  Widget _build(BuildContext context) {
    final seek = AppSettings.seekSeconds.value;
    final (back, fwd) = skipIcons(seek);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Row(mainAxisSize: MainAxisSize.min, children: [
        _IconBtn(icon: back, tooltip: tr('Back {seek}s', {'seek': seek}), size: 30, onTap: () => onSeek(position.value - Duration(seconds: seek))),
        const SizedBox(width: 36),
        _PhonePlay(paused: paused, buffering: buffering, onPause: onPause),
        const SizedBox(width: 36),
        _IconBtn(icon: fwd, tooltip: tr('Forward {seek}s', {'seek': seek}), size: 30, onTap: () => onSeek(position.value + Duration(seconds: seek))),
      ]),
      if (note != null) ...[
        const SizedBox(height: 14),
        // (a short note sits as it did; a long one, why a link did not play, wraps in the middle)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: ownText(note!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12.5, color: VyseDark.textDim)),
        ),
      ],
    ]);
  }
}

class _IconBtn extends StatelessWidget {
  const _IconBtn({required this.icon, required this.tooltip, required this.onTap, this.size = 24});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: tooltip,
    onTap: onTap,
    builder: (context, hovered, pressed) => Squish(
      scale: pressed ? .88 : (hovered ? 1.12 : 1),
      duration: const Duration(milliseconds: 130),
      child: Liquid.on
          ? Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: VideoGlass(lit: hovered, child: SizedBox.square(dimension: math.max(44, size + 16), child: Icon(icon, size: size, color: Colors.white))),
            )
          : SizedBox.square(dimension: size + 20, child: Icon(icon, size: size, color: hovered ? Colors.white : const Color(0xFFE8E9F0))),
    ),
  );
}

/// "Skip intro" and friends: a glass pill with a thin line showing how far through the part
/// playback is.
class _SkipButton extends StatelessWidget {
  const _SkipButton({super.key, required this.segment, required this.position, required this.duration, required this.compact, required this.onTap});
  final Segment segment;
  final ValueListenable<Duration> position;
  final ValueListenable<Duration> duration;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, pressed) => Squish(
      scale: pressed ? .95 : (hovered ? 1.03 : 1),
      duration: const Duration(milliseconds: 140),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(compact ? 22 : 26),
        child: Container(
          decoration: Look.box(
            color: hovered ? const Color(0xF51D1D20) : (Liquid.on ? const Color(0xB3161618) : const Color(0xE6161618)),
            borderRadius: BorderRadius.circular(compact ? 22 : 26),
          ),
          child: Stack(children: [
            Padding(
              padding: EdgeInsetsDirectional.fromSTEB(compact ? 16 : 20, compact ? 10 : 13, compact ? 14 : 18, compact ? 10 : 13),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                ownText(
                  segment.kind.action,
                  style: TextStyle(fontSize: compact ? 13.5 : 15, fontWeight: FontWeight.w800, letterSpacing: -.1),
                ),
                const SizedBox(width: 8),
                Icon(Icons.fast_forward_rounded, size: compact ? 18 : 20, color: VyseColors.accent),
              ]),
            ),
            // progress through the part
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: ValueListenableBuilder<Duration>(
                valueListenable: position,
                builder: (context, p, _) {
                  final end = segment.end ?? duration.value;
                  final span = (end - segment.start).inMilliseconds;
                  final f = span <= 0 ? 0.0 : ((p - segment.start).inMilliseconds / span).clamp(0.0, 1.0);
                  return Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: FractionallySizedBox(
                      widthFactor: f,
                      child: Container(height: 2.5, color: VyseColors.accent.withValues(alpha: .85)),
                    ),
                  );
                },
              ),
            ),
          ]),
        ),
      ),
    ),
  );
}

class _UnlockButton extends StatelessWidget {
  const _UnlockButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: tr('Unlock'),
    onTap: onTap,
    builder: (context, _, pressed) => Squish(
      scale: pressed ? .92 : 1,
      duration: const Duration(milliseconds: 120),
      child: Container(
        padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 18, 12),
        decoration: Look.box(color: Colors.black.withValues(alpha: .6), borderRadius: BorderRadius.circular(28)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.lock_rounded, size: 22),
          const SizedBox(width: 8),
          Text(tr('Tap to unlock'), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
        ]),
      ),
    ),
  );
}

/// The level while a swipe changes volume or brightness. The volume's bar runs to [maxVolume],
/// marked at 100%; above it (the boost) the bar's end and the number wear the accent.
class _SwipeHud extends StatelessWidget {
  const _SwipeHud({required this.brightness, required this.value, this.maxVolume = fullVolume});
  final bool brightness;

  /// Brightness: 0 to 1. Volume: 0 to [maxVolume], in percent.
  final double value;
  final double maxVolume;

  @override
  Widget build(BuildContext context) {
    final percent = brightness ? value * 100 : value;
    final boosted = !brightness && volumeBoosted(percent);
    final icon = brightness
        ? (value < .35 ? Icons.brightness_low_rounded : (value < .7 ? Icons.brightness_medium_rounded : Icons.brightness_high_rounded))
        : (value == 0 ? Icons.volume_off_rounded : (value < 50 ? Icons.volume_down_rounded : Icons.volume_up_rounded));
    final boost = !brightness && maxVolume > fullVolume;
    return Container(
      width: 200,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: .62), borderRadius: BorderRadius.circular(30)),
      child: Row(children: [
        Icon(icon, size: 20, color: boosted ? VyseColors.accent : null),
        const SizedBox(width: 12),
        Expanded(
          child: LevelBar(
            value: brightness ? value : value / maxVolume,
            mark: boost ? fullVolume / maxVolume : null,
          ),
        ),
        const SizedBox(width: 12),
        // as wide as "100%" at any text size, so the number never drops to a second line
        Stack(alignment: AlignmentDirectional.centerEnd, children: [
          const Opacity(opacity: 0, child: Text('100%', softWrap: false, style: _number)),
          ownText(
            '${percent.round()}%',
            softWrap: false,
            semanticsLabel: brightness ? tr('Brightness {percent}%', {'percent': percent.round()}) : tr('Volume {percent}%', {'percent': percent.round()}),
            style: boosted ? _number.copyWith(color: VyseColors.accent) : _number,
          ),
        ]),
      ]),
    );
  }

  static const _number = TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()]);
}

/// "Watch party" over the video: who's in charge.
class _PartyPill extends StatelessWidget {
  const _PartyPill({required this.host, this.control = false, this.waitingFor = const []});
  final bool host;
  final bool control; // may play and pause for everyone
  final List<String> waitingFor; // people still loading

  @override
  Widget build(BuildContext context) {
    final n = waitingFor.length;
    return Glass(
      solid: true, // over the video: a blur can't see the player's native video surface
      radius: 20,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(n > 0 ? Icons.hourglass_top_rounded : Icons.groups_rounded, size: 16, color: VyseColors.accent),
          const SizedBox(width: 8),
          ownText(
            n > 0
                ? (n == 1
                      ? tr('Waiting for {name} to load…', {'name': waitingFor.first})
                      : trn(n - 1, 'Waiting for {name} and {n} more to load…', 'Waiting for {name} and {n} more to load…', {'name': waitingFor.first}))
                : host
                ? tr("Watch party · you're the host")
                : control
                ? tr('Watch party · you can play and pause for everyone')
                : tr('Watch party · the host controls playback'),
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

/// Mute and deafen for the room's voice call, without leaving the video.
class _VoiceButtons extends StatelessWidget {
  const _VoiceButtons();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([Voice.state, Voice.micOn, Voice.noMic, Voice.deafened, Voice.pushToTalk, Voice.talking]),
    builder: (context, _) {
      if (Voice.state.value != VoiceState.on) return const SizedBox.shrink();
      final deaf = Voice.deafened.value;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // (a device with no microphone listens only: no mic button)
          if (Voice.noMic.value)
            const SizedBox.shrink()
          else if (Voice.pushToTalk.value)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Icon(
                Voice.talking.value ? Icons.mic_rounded : Icons.mic_none_rounded,
                size: 22,
                color: Voice.talking.value ? const Color(0xFF3DDC97) : VyseDark.textDim,
              ),
            )
          else
            _IconBtn(
              icon: Voice.micOn.value && !deaf ? Icons.mic_rounded : Icons.mic_off_rounded,
              tooltip: Voice.micOn.value && !deaf ? tr('Mute') : tr('Unmute'),
              onTap: Voice.toggleMic,
            ),
          _IconBtn(icon: deaf ? Icons.headset_off_rounded : Icons.headset_rounded, tooltip: deaf ? tr('Undeafen') : tr('Deafen'), onTap: Voice.toggleDeafen),
          const SizedBox(width: 6),
        ],
      );
    },
  );
}

/// The desktop mini player: drag it anywhere, hover for play/pause and "back to the full window".
class _MiniPlayer extends StatefulWidget {
  const _MiniPlayer({required this.video, required this.playing, required this.onTogglePause, required this.onExpand});
  final Widget video;
  final bool playing;
  final VoidCallback onTogglePause;
  final Future<void> Function() onExpand;

  @override
  State<_MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends State<_MiniPlayer> {
  bool _hover = false;

  // D-pad: focus on one of its buttons shows them, as hover does
  final _within = FocusNode(debugLabel: 'small player', canRequestFocus: false, skipTraversal: true);

  @override
  void dispose() {
    _within.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shown = _hover || (_within.hasFocus && InputModeTracker.isKeyboardMode(context));
    return Focus(
      focusNode: _within,
      onFocusChange: (_) => setState(() {}),
      child: _face(shown),
    );
  }

  Widget _face(bool shown) => MouseRegion(
    onEnter: (_) => setState(() => _hover = true),
    onExit: (_) => setState(() => _hover = false),
    child: Stack(
      fit: StackFit.expand,
      children: [
        widget.video,
        DragToMoveArea(
          child: GestureDetector(behavior: HitTestBehavior.translucent, onDoubleTap: widget.onExpand, child: const SizedBox.expand()),
        ),
        IgnorePointer(
          ignoring: !shown,
          child: AnimatedOpacity(
            opacity: shown ? 1 : 0,
            duration: const Duration(milliseconds: 160),
            child: Stack(
              children: [
                // (only a shade: what is pressed on it is the picture under it, to drag the window
                // by or double click. It used to take both for itself, and since it is there
                // whenever the mouse is, a mouse could never move the window)
                const Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.center, colors: [Color(0x99000000), Color(0x00000000)]),
                      ),
                    ),
                  ),
                ),
                PositionedDirectional(
                  top: 6,
                  end: 6,
                  child: Row(
                    children: [
                      _MiniButton(icon: widget.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, tip: widget.playing ? tr('Pause') : tr('Play'), onTap: widget.onTogglePause),
                      const SizedBox(width: 4),
                      _MiniButton(icon: Icons.open_in_full_rounded, tip: tr('Back to the full window'), onTap: () => widget.onExpand()),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

class _MiniButton extends StatelessWidget {
  const _MiniButton({required this.icon, required this.tip, required this.onTap, this.size = 34, this.start = false});
  final IconData icon;
  final String tip;
  final VoidCallback onTap;
  final double size;

  /// Where a D-pad lands in the small window.
  final bool start;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tip,
    child: Pressable(
      onTap: onTap,
      autofocus: start,
      builder: (context, hovered, _) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.black.withValues(alpha: hovered ? .7 : .5)),
        child: Icon(icon, size: size * .56, color: Colors.white),
      ),
    ),
  );
}

/// The minimized player's face: the picture, and on hover or a tap its buttons.
class _MiniWindow extends StatefulWidget {
  const _MiniWindow({
    required this.video,
    required this.busy,
    required this.playing,
    required this.position,
    required this.duration,
    required this.onTogglePause,
    required this.onRestore,
    required this.onClose,
    this.cover,
    this.error,
    this.next,
  });
  final Widget video;
  final Widget? cover; // over the picture until there is one
  final bool busy;
  final String? error;
  final bool playing;
  final ValueListenable<Duration> position;
  final ValueListenable<Duration> duration;
  final VoidCallback onTogglePause;
  final VoidCallback onRestore;
  final VoidCallback onClose;
  final Widget? next;

  @override
  State<_MiniWindow> createState() => _MiniWindowState();
}

class _MiniWindowState extends State<_MiniWindow> {
  bool _show = false;
  Timer? _hide;

  // D-pad: whatever hover reveals, focus reveals. While a D-pad has focus on one of the
  // buttons they stay shown; they go when focus leaves the small window.
  final _within = FocusNode(debugLabel: 'mini player', canRequestFocus: false, skipTraversal: true);
  bool get _held => _within.hasFocus && InputModeTracker.currentMode == InputMode.keyboard;

  void _onFocus(bool inside) {
    if (_held) {
      _hide?.cancel();
      if (!_show) setState(() => _show = true);
    } else if (!inside) {
      _conceal();
    }
  }

  Offset? _lastHoverPos;

  void _onHover(PointerHoverEvent e) {
    final prev = _lastHoverPos;
    if (prev == null) {
      _lastHoverPos = e.position;
      return;
    }
    final dist = (e.position - prev).distance;
    if (!_show) {
      if (dist < 18.0) return;
      _lastHoverPos = e.position;
      _reveal();
    } else if (dist >= 4.0) {
      _lastHoverPos = e.position;
      _reveal();
    }
  }

  void _reveal() {
    _hide?.cancel();
    if (!_show) setState(() => _show = true);
    _hide = Timer(const Duration(seconds: 3), _conceal);
  }

  void _conceal() {
    _hide?.cancel();
    if (_held) return;
    if (mounted && _show) setState(() => _show = false);
  }

  @override
  void dispose() {
    _hide?.cancel();
    _within.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _within,
    onFocusChange: _onFocus,
    child: _window(context),
  );

  Widget _window(BuildContext context) => MouseRegion(
    onEnter: (e) {
      _lastHoverPos = e.position;
      _reveal();
    },
    onHover: _onHover,
    onExit: (_) {
      _lastHoverPos = null;
      _conceal();
    },
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _show ? _conceal() : _reveal(),
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.video,
          ?widget.cover,
          if (widget.busy)
            const Center(
              child: SizedBox.square(dimension: 26, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white, strokeCap: StrokeCap.round)),
            )
          else if (widget.error != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: ownText(
                  widget.error!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 11.5, color: VyseDark.textDim),
                ),
              ),
            ),
          // only the buttons fade: a fade over the picture itself would hide it (see VyseVideo)
          IgnorePointer(
            ignoring: !_show,
            child: AnimatedOpacity(
              opacity: _show ? 1 : 0,
              duration: const Duration(milliseconds: 160),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const ColoredBox(color: Color(0x73000000)),
                  PositionedDirectional(top: 6, start: 6, child: _MiniButton(icon: Icons.open_in_full_rounded, tip: tr('Back to full size'), onTap: widget.onRestore)),
                  PositionedDirectional(top: 6, end: 6, child: _MiniButton(icon: Icons.close_rounded, tip: tr('Close'), onTap: widget.onClose)),
                  Center(
                    child: _MiniButton(
                      icon: widget.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      tip: widget.playing ? tr('Pause') : tr('Play'),
                      size: 44,
                      start: true,
                      onTap: () {
                        widget.onTogglePause();
                        _reveal();
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (widget.next != null) PositionedDirectional(end: 6, bottom: 8, child: widget.next!),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: IgnorePointer(
              child: ValueListenableBuilder<Duration>(
                valueListenable: widget.position,
                builder: (context, p, _) {
                  final d = widget.duration.value.inMilliseconds;
                  return LinearProgressIndicator(
                    value: d <= 0 ? 0 : (p.inMilliseconds / d).clamp(0.0, 1.0),
                    minHeight: 2.5,
                    color: VyseColors.accent,
                    backgroundColor: const Color(0x33FFFFFF),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// "Up next" in the small window: a pill that plays the next episode when pressed, and by
/// itself after [upNextWait] with autoplay on, like the full-size card (the ring round its icon
/// is the wait).
class _MiniNext extends StatefulWidget {
  const _MiniNext({super.key, required this.label, required this.auto, required this.onPlay});
  final String label;
  final bool auto;
  final VoidCallback onPlay;

  @override
  State<_MiniNext> createState() => _MiniNextState();
}

class _MiniNextState extends State<_MiniNext> with SingleTickerProviderStateMixin {
  // a clock, not a flourish: it keeps its length where animations are cut short (core/lean.dart)
  late final _timer = AnimationController(vsync: this, duration: upNextWait, animationBehavior: AnimationBehavior.preserve);

  @override
  void initState() {
    super.initState();
    _timer.addStatusListener((s) {
      if (s == AnimationStatus.completed) widget.onPlay();
    });
    if (widget.auto) _timer.forward();
  }

  @override
  void didUpdateWidget(_MiniNext old) {
    super.didUpdateWidget(old);
    // (the episode ended while it was showing: the countdown starts now)
    if (widget.auto && !old.auto) _timer.forward(from: 0);
    if (!widget.auto && old.auto) _timer.reset();
  }

  @override
  void dispose() {
    _timer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: tr('Play the next episode'),
    onTap: widget.onPlay,
    builder: (context, hovered, _) => Container(
      padding: const EdgeInsetsDirectional.fromSTEB(6, 5, 10, 5),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: hovered ? .88 : .72), borderRadius: BorderRadius.circular(22)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: 20,
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (widget.auto)
                  AnimatedBuilder(
                    animation: _timer,
                    builder: (context, _) => CircularProgressIndicator(value: _timer.value, strokeWidth: 2, color: VyseColors.accent, backgroundColor: const Color(0x33FFFFFF)),
                  ),
                const Icon(Icons.skip_next_rounded, size: 14, color: Colors.white),
              ],
            ),
          ),
          const SizedBox(width: 6),
          ownText(widget.label, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Colors.white)),
        ],
      ),
    ),
  );
}
