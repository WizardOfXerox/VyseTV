import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/baked_gradient.dart';
import '../../core/compat.dart' show tickersOn;
import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/platform/desktop_window_layout.dart';
import '../../core/look.dart';
import '../../core/nav.dart';
import '../../core/nav_sections.dart';
import '../../core/theme.dart';
import '../../core/tv_theme.dart';
import '../../data/account/account.dart';
import '../../data/app_settings.dart';
import '../../data/sources/debrid/debrid.dart' show Debrid;
import '../../data/party/alerts.dart';
import '../../data/party/dms.dart';
import '../../data/party/lounges.dart';
import '../../data/party/friends.dart';
import '../../data/party/party_music.dart';
import '../../data/party/watch_party.dart';
import '../../data/anime/anilist.dart' show AniList;
import '../../data/catalog/discover.dart';
import '../../data/catalog/tmdb.dart' show Media, Tmdb;
import '../../data/discord/discord_status.dart';
import '../../data/downloads/downloads.dart' show Downloads, DownloadState;
import '../../data/lan_sync/lan_bubble_sync.dart';
import '../../data/playback/watch_next.dart';
import '../../data/playback/watch_progress.dart';
import '../../data/updates/updater.dart';
import '../../dpad/covered_route_focus_boundary.dart';
import '../../dpad/dpad_reveal.dart';
import '../../dpad/dpad_root.dart' show DpadBackScope;
import '../../dpad/dpad_traversal.dart';
import '../../dpad/input_mode_tracker.dart';
import '../../dpad/key_event_utils.dart';
import '../../core/platform/apple_tv.dart';
import '../../core/platform/app_wakelock.dart';
import '../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../core/platform/tizen_tv.dart' show LinuxTv;
import '../../widgets/dialogs/first_run_dialog.dart' show askFirstRun;
import '../../widgets/dialogs/update_dialog.dart';
import '../../widgets/liquid_lens.dart' show LiquidTop;
import '../../widgets/common.dart';
import '../../widgets/tv.dart';
import '../../widgets/dialogs/p2p_consent.dart';
import '../../widgets/audiobook_widgets.dart';
import '../anime/anime_page.dart';
import '../discover/discover_page.dart';
import '../downloads/downloads_page.dart';
import '../home/home_page.dart';
import '../home/up_next.dart';
import '../player/player_page.dart' show DockedPlayer, DockedPlayerMode, PlayerEpisode, openPlayer;
import 'docked_player_pane.dart';
import '../live_tv/live_tv_page.dart';
import '../library/history_page.dart';
import '../library/my_list_page.dart';
import '../profile/lan_sync_settings.dart' show showBubbleOfferDialogIfPending;
import 'floating.dart';
import '../party/dm_page.dart' show openDm, MiniChat;
import '../party/party_page.dart';
import '../party/party_widgets.dart' show PartyAvatar;
import '../../data/party/rooms.dart';
import '../../data/party/voice.dart';
import '../party/rooms_view.dart' show openRoom;
import '../party/lounges_view.dart' show openLounge;
import '../manga/manga_page.dart';
import '../novel/novels_page.dart';
import '../audiobooks/audiobooks_page.dart';
import '../music/music_shell.dart';
import '../radio/radio_page.dart';
import '../profile/profile_page.dart';
import '../search/search_page.dart';
import '../servers/servers_page.dart';
import '../../widgets/liquid.dart';
import '../../core/liquid.dart';

/// What each sidebar entry shows, by its id (the sections themselves are in core/nav_sections.dart;
/// their place in the navbar is the user's to change). Movies / TV / Anime / Top Rated are
/// Discover with presets.
/// The update box is on its way up by itself (or has been) this run of the app: once per start.
bool _updateOffered = false;

/// A section's page, started over when the interface's language changes: what it worked out as it
/// loaded (a row's heading, a card's words) is in the language it loaded in.
class _InItsLanguage extends StatelessWidget {
  const _InItsLanguage({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<String>(valueListenable: Lang.code, builder: (context, code, _) => KeyedSubtree(key: ValueKey(code), child: child));
}

Widget _tabRoot(NavItem item) => switch (item.id) {
      'home' => const HomePage(),
      'discover' => const DiscoverPage(),
      'search' => const SearchPage(),
      'movies' => DiscoverPage(
          title: 'Movies',
          subtitle: tr('Every film on TMDB'),
          initial: const DiscoverQuery(type: MediaType.movie),
        ),
      'tv' => DiscoverPage(
          title: 'TV Shows',
          subtitle: tr('Series from around the world'),
          initial: const DiscoverQuery(type: MediaType.tv),
        ),
      'anime' => const AnimePage(),
      'shorts' => DiscoverPage(
          title: 'Shorts',
          subtitle: tr('Vertical short dramas and micro-series'),
          initial: const DiscoverQuery(type: MediaType.shorts),
        ),
      'top' => DiscoverPage(
          title: tr('Top Rated'),
          subtitle: tr('The highest-rated titles of all time'),
          initial: const DiscoverQuery(sort: SortBy.topRated),
        ),
      'party' => const PartyPage(),
      'list' => const MyListPage(),
      'downloads' => const DownloadsPage(),
      'history' => const HistoryPage(),
      'servers' => const ServersPage(),
      'manga' => const MangaPage(),
      'novels' => const NovelsPage(),
      'music' => const MusicShell(),
      'audiobooks' => const AudiobooksPage(),
      'radio' => const RadioPage(),
      'live' => const LiveTvPage(),
      _ => _PlaceholderPage(item: item),
    };

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();

  /// For a page over the shell (the sources page, the player: they open on the app's own
  /// navigator) that opens a page belonging beside the rail: the navigator of the tab on screen,
  /// once what covers the shell has closed. Null when there's no shell.
  static NavigatorState? uncover() {
    final s = _AppShellState._live;
    if (s == null || !s.mounted) return null;
    final route = s._route;
    if (route != null && route.isActive) rootNavigatorKey.currentState?.popUntil((r) => r == route);
    return s._nav(s._current).currentState;
  }
}

class _AppShellState extends State<AppShell> {
  static _AppShellState? _live;

  /// The route the shell is on (the intro may be under it).
  ModalRoute<Object?>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  /// The section on screen, by id. The app opens on the first one the navbar shows.
  String _current = NavLayout.visible.first.id;

  /// Tabs that have been opened at least once in this session, kept alive across tab switches.
  late final List<String> _visited = [_current];

  /// Whether that section has been in the navbar since it opened. One that never was (Party,
  /// hidden, opened by a notification) stays until you leave it; one that was and got switched
  /// off in Settings is left for the first section (see [_settle]).
  bool _inBar = true;

  /// Settings pages open inside each tab's navigator, keyed by section id.
  final _settingsCounts = <String, int>{};
  int get _settingsOpen => _settingsCounts[_current] ?? 0;
  bool _railOpen = false;
  StreamSubscription<(String, DmMessage)>? _dms;
  StreamSubscription<ReplyNotice>? _replies;
  StreamSubscription<String>? _p2pAsks;
  WatchState? _lastWatch;
  Set<String>? _requests; // who had asked to be friends, as of the last update

  /// Someone new asked to be friends (the first load only notes who's already waiting).
  /// A newer version turned up (the check runs by itself after start-up): the update box comes
  /// up once, when nothing else is over the app. Over a player or another box it waits.
  void _updateChanged() {
    final u = Updater.instance.newer;
    if (u == null || Updater.instance.stage != UpdateStage.available || _updateOffered || !Updater.instance.shouldOffer(u)) return;
    _updateOffered = true;
    void offer([int tries = 0]) {
      // opened from Settings in the meantime, or no longer on offer: nothing to bring up
      if (!mounted || Updater.instance.shownThisRun || Updater.instance.newer == null || Updater.instance.busy) return;
      if (Navigator.of(context, rootNavigator: true).canPop()) {
        // something is open on top (the player, a dialog): look again in a while
        if (tries < 40) Timer(const Duration(minutes: 3), () => offer(tries + 1));
        return;
      }
      showUpdateDialog(context);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => offer());
    // (a frame is asked for: on a still screen none may come until a key is pressed, and the box
    // would then come up under that key press instead of now)
    WidgetsBinding.instance.scheduleFrame();
  }

  void _remoteSignedOutChanged() {
    final msg = Account.remoteSignedOut.value;
    if (msg == null || !mounted) return;
    Account.remoteSignedOut.value = null;
    showToast(
      context,
      ownText(msg, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      icon: Icons.logout_rounded,
    );
  }

  void _pairOfferChanged() {
    if (!mounted || LanBubbleSync.instance.pendingPairOffer.value == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(showBubbleOfferDialogIfPending(context, LanBubbleSync.instance));
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  static const _deepLinkChannel = MethodChannel('vyse/deep_link');
  bool _handlingPlayLink = false;

  Future<void> _handleIncomingDeepLink(String? raw) async {
    if (!mounted || raw == null || raw.trim().isEmpty) return;
    final playTarget = WatchNext.parsePlayUri(raw);
    if (playTarget != null) {
      await _handleWatchNextDeepLink(playTarget);
      return;
    }
    final bubbleId = await LanBubbleSync.instance.handleDeepLinkUri(raw);
    if (!mounted || bubbleId == null) return;
    showToast(
      context,
      Text(
        tr('Joined LAN Bubble {bubbleId}', {'bubbleId': bubbleId}),
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      icon: Icons.hub_rounded,
    );
  }

  Future<void> _handleWatchNextDeepLink(WatchNextTarget target) async {
    if (!mounted || _handlingPlayLink) return;
    _handlingPlayLink = true;
    try {
      // Close any existing player or modal stacked over the shell before resuming.
      final route = _route;
      final root = rootNavigatorKey.currentState;
      if (route != null && route.isActive && root != null && root.canPop()) {
        root.popUntil((r) => r == route);
        await Future<void>.delayed(Duration.zero);
      }
      if (!mounted) return;

      if (target.isDownload) {
        final downloadId = target.downloadId!;
        await Downloads.instance.initialize();
        if (!mounted) return;
        final item = Downloads.instance.items
            .where((d) => d.id == downloadId && d.state == DownloadState.done)
            .firstOrNull;
        if (item == null) {
          unawaited(WatchNext.removeById(WatchNext.downloadProviderId(downloadId)));
          _showResumeUnavailable();
          return;
        }
        await playDownloadItem(context, item);
        return;
      }

      final key = target.key;
      if (key == null || key.isEmpty) return;

      final entry = WatchProgress.entries.value.where((e) => e.media.key == key).firstOrNull;
      if (entry != null) {
        final PlayerEpisode? ep;
        if (target.season != null && target.episode != null) {
          if (entry.season == target.season && entry.episode == target.episode) {
            ep = PlayerEpisode(season: entry.season!, number: entry.episode!, name: entry.episodeName);
          } else {
            final upNext = UpNext.of(entry);
            ep = upNext != null && upNext.season == target.season && upNext.number == target.episode
                ? upNext
                : PlayerEpisode(season: target.season!, number: target.episode!);
          }
        } else if (entry.season != null && entry.episode != null) {
          ep = entry.finished
              ? UpNext.of(entry)
              : PlayerEpisode(season: entry.season!, number: entry.episode!, name: entry.episodeName);
        } else {
          ep = null;
        }
        await openPlayer(context, entry.media, episode: ep, again: true);
        return;
      }

      // Fallback when the title is not in local WatchProgress (e.g. removed or switched profile):
      // resolve TMDB or AniList IDs directly when possible.
      final resolved = await _resolveMediaKey(key);
      if (!mounted) return;
      if (resolved == null) {
        unawaited(WatchNext.removeById(key));
        _showResumeUnavailable();
        return;
      }
      final ep = target.season != null && target.episode != null
          ? PlayerEpisode(season: target.season!, number: target.episode!)
          : null;
      await openPlayer(context, resolved, episode: ep, again: true);
    } finally {
      _handlingPlayLink = false;
    }
  }

  Future<Media?> _resolveMediaKey(String key) async {
    final parts = key.split('/');
    if (parts.length != 2) return null;
    final id = int.tryParse(parts[1]);
    if (id == null || id <= 0) return null;
    try {
      switch (parts[0]) {
        case 'movie':
          return (await Tmdb.details(Media(id: id, title: '', isTv: false))).media;
        case 'tv':
          return (await Tmdb.details(Media(id: id, title: '', isTv: true))).media;
        case 'anime':
          return (await AniList.details(id)).media;
        default:
          return null;
      }
    } catch (_) {
      return null;
    }
  }

  void _showResumeUnavailable() {
    if (!mounted) return;
    showToast(
      context,
      Text(
        tr('This title is no longer available to resume'),
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      icon: Icons.info_outline_rounded,
    );
  }

  void _friendsChanged() {
    final lists = Friends.lists.value;
    if (identical(lists, FriendLists.empty)) {
      _requests = null; // signed out, or another account
      return;
    }
    final was = _requests;
    _requests = {for (final p in lists.incoming) p.id};
    if (was == null || !mounted || Account.user.value?.statusMode == 'dnd') return;
    final fresh = [for (final p in lists.incoming) if (!was.contains(p.id)) p];
    if (fresh.isEmpty) return;
    showToast(
      context,
      ownText(
        fresh.length == 1 ? tr('{name} sent you a friend request', {'name': fresh.first.name}) : trn(fresh.length, '{n} new friend requests', '{n} new friend requests'),
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      icon: Icons.person_add_alt_1_rounded,
    );
  }

  /// The host started something in your room: say so (unless you're already watching).
  void _watchChanged() {
    final s = WatchParty.state.value, was = _lastWatch;
    _lastWatch = s;
    if (s == null || s.mine || WatchParty.playerOpen > 0 || s.sameTitle(was) || !mounted) return;
    if (s.isMusic && (was?.isMusic == true || PartyMusic.listening.value)) return; // said once, not every song
    showToast(
      context,
      ownText(
        s.isMusic ? tr('Music is on in your room. Open the room to listen along.') : tr('{title} is on in your room. Open the room to watch together.', {'title': s.media.shown}),
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      icon: Icons.groups_rounded,
    );
  }

  // ── D-pad: the shell's three regions (see lib/dpad/dpad_traversal.dart) ──
  // Arrows stay inside the navbar, the page or the window buttons; these say how to cross.
  late final _navRegion = DpadRegionNode(debugLabel: 'navbar', onExit: _leaveNav);
  late final _pageRegion = DpadRegionNode(debugLabel: 'page', onExit: _leavePage);
  late final _windowRegion = DpadRegionNode(debugLabel: 'window buttons', onExit: _leaveWindow);

  /// One focus node per navbar entry (by section id, and 'profile'), so focus can be put on
  /// the entry of the section on screen.
  final _navNodes = <String, FocusNode>{};
  FocusNode _navNode(String id) => _navNodes.putIfAbsent(id, () => FocusNode(debugLabel: 'navbar: $id'));

  /// The section on screen, for the tab navigators: the one fading out gives up focus at once.
  late final _section = ValueNotifier<String>(_current);
  AppLifecycleListener? _lifecycle;
  bool _appForeground = true;

  void _syncKeepAwake() {
    AppWakelock.set('idle', AppSettings.keepAwakeIdle.value && _appForeground);
  }

  bool get _phone => Layout.isPhone(context);
  bool get _dpad => InputModeTracker.currentMode == InputMode.keyboard;

  /// Off the page: Left reaches the rail (Down reaches the bottom bar on a phone).
  bool _leavePage(TraversalDirection d) {
    // the now-playing bar floats over the foot of the page: Down off the page reaches it
    if (d == TraversalDirection.down && _intoNowPlaying()) return true;
    return mirrored(d) == (_phone ? TraversalDirection.down : TraversalDirection.left) && _focusNav();
  }

  // The now-playing bar (a song or an audiobook going on while you browse) is a place of its
  // own between the page and, on a phone, the navbar under it.
  late final _nowRegion = DpadRegionNode(debugLabel: 'now playing', onExit: _leaveNowPlaying);

  bool _intoNowPlaying() => _nowRegion.context != null && Dpad.stopsUnder(_nowRegion).isNotEmpty && Dpad.enter(_nowRegion);

  bool _leaveNowPlaying(TraversalDirection d) => switch (mirrored(d)) {
        TraversalDirection.up => _focusPage(),
        TraversalDirection.down => _phone && _focusNav(),
        TraversalDirection.left => !_phone && _focusNav(),
        _ => false,
      };

  /// Off the navbar: Right (Up on a phone) is back to the page, where you left it. Up from
  /// the top of the rail reaches the window buttons.
  bool _leaveNav(TraversalDirection d) {
    // (on a phone the now-playing bar sits just above the navbar: it is the first step up)
    if (_phone && d == TraversalDirection.up && _intoNowPlaying()) return true;
    if (mirrored(d) == (_phone ? TraversalDirection.up : TraversalDirection.right)) return _focusPage();
    if (!_phone && d == TraversalDirection.up) return Dpad.enter(_windowRegion);
    return false;
  }

  bool _leaveWindow(TraversalDirection d) => (d == TraversalDirection.down || d == TraversalDirection.left) && _focusNav();

  /// Focus onto the navbar: the entry of the section on screen, when the bar shows it.
  bool _focusNav() => Dpad.enter(_navRegion, prefer: _navNodes[_current]);

  // A page that wants the whole screen on a phone (a conversation, a room) says so from its
  // initState and takes it back in its dispose: in the middle of a frame, when nothing
  // outside that page may be rebuilt. So the bar follows once that frame is done. (Rebuilt
  // then and there, a debug build threw instead and left the bar over the page's text box.)
  late final _barHiders = ValueNotifier<int>(hideBottomBar.value);
  double _splitFraction = 0.66;
  late final _dockedChanges = Listenable.merge([DockedPlayer.session, DockedPlayer.mode]);

  void _dockedChanged() {
    if (mounted) setState(() {});
  }

  void _barAsked() {
    void follow() => _barHiders.value = hideBottomBar.value;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => follow());
    } else {
      follow();
    }
  }

  bool _focusPage() => Dpad.enter(_pageRegion);

  @override
  void initState() {
    super.initState();
    _live = this;
    AppSettings.keepAwakeIdle.addListener(_syncKeepAwake);
    _lifecycle = AppLifecycleListener(
      onResume: () {
        _appForeground = true;
        _syncKeepAwake();
      },
      onInactive: () {
        _appForeground = true;
        _syncKeepAwake();
      },
      onHide: () {
        _appForeground = false;
        _syncKeepAwake();
      },
      onPause: () {
        _appForeground = false;
        _syncKeepAwake();
      },
    );
    _syncKeepAwake();
    DiscordStatus.section.value = _current; // ("Browsing Home" on a computer's Discord status)
    // the minimized player and the floating chat live over every page from here on
    WidgetsBinding.instance.addPostFrameCallback((_) => FloatingLayer.attach());
    unawaited(askFirstRun()); // (a first start's questions; nothing at any other)
    WatchParty.state.addListener(_watchChanged);
    // the room's host wants to play a torrent together: P2P streaming is off here, so ask
    _p2pAsks = WatchParty.p2pAsks.listen((who) async {
      if (!mounted) return;
      unawaited(WatchParty.replyP2p(Debrid.active || await allowP2p(context, who: who)));
    });
    Friends.lists.addListener(_friendsChanged);
    NavLayout.changes.addListener(_layoutChanged);
    hideBottomBar.addListener(_barAsked);
    // (to the navbar entry it was entered from, which the navbar remembers)
    FloatingLayer.onLeave = () => Dpad.enter(_navRegion);
    Updater.instance.addListener(_updateChanged);
    LanBubbleSync.instance.pendingPairOffer.addListener(_pairOfferChanged);
    Account.remoteSignedOut.addListener(_remoteSignedOutChanged);
    _dockedChanges.addListener(_dockedChanged);
    _deepLinkChannel.setMethodCallHandler((call) async {
      if (call.method == 'onLink') {
        unawaited(_handleIncomingDeepLink(call.arguments as String?));
      }
    });
    unawaited(
      _deepLinkChannel
          .invokeMethod<String>('getInitialLink')
          .then(_handleIncomingDeepLink)
          .catchError((Object _) {}),
    );
    unawaited(Updater.instance.initialize());
    if (AppleTv.isTv) FocusManager.instance.addListener(_menuToSystem);
    // a tapped notification: the conversation, or the room, in the Party tab (also when the
    // navbar hides Party: it opens anyway, with nothing lit in the bar)
    PartyAlerts.onOpen = (target) {
      if (!mounted) return;
      if (_current != 'party') _go('party');
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final nav = _nav('party').currentState;
        if (nav == null) return;
        if (target == 'room') {
          openRoom(nav);
        } else if (target.startsWith('lounge:')) {
          final id = target.substring(7);
          final l = [...Lounges.mine.value, ...Lounges.official.value].where((l) => l.id == id).firstOrNull;
          openLounge(nav, l ?? Lounge(id: id, name: tr('Lounge')));
        } else if (target.startsWith('dm:')) {
          final p = Dms.threads.value.where((t) => t.partner.id == target.substring(3)).firstOrNull?.partner;
          if (p != null && Dms.openWith != p.id) openDm(nav, p);
        }
      });
    };
    // someone replied to you, in a lounge that isn't on screen or in your room while its chat isn't
    _replies = Lounges.notices.listen((n) {
      final m = n.message;
      if (!mounted || Account.user.value?.statusMode == 'dnd' || PartyMutes.has(m.user)) return;
      if (n.kind == 'lounge' && Lounges.openId == n.placeId) return;
      if (n.kind == 'room' && PartyAlerts.roomChatsOpen > 0) return;
      showToast(
        context,
        Text.rich(
          TextSpan(children: [
            TextSpan(text: tr('{name} replied in {placeName}  ', {'name': m.name, 'placeName': n.placeName}), style: const TextStyle(fontWeight: FontWeight.w800)),
            TextSpan(text: m.body.replaceAll('\n', ' '), style: TextStyle(color: VyseColors.textDim)),
          ]),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 13, color: VyseColors.text),
        ),
        icon: Icons.reply_rounded,
        onTap: () => PartyAlerts.onOpen?.call(n.kind == 'lounge' ? 'lounge:${n.placeId}' : 'room'),
      );
    });
    // a DM arriving while its chat isn't open (and not on Do not disturb)
    _dms = Dms.events.listen((ev) {
      final (action, m) = ev;
      if (action != 'create' || m.mine || Dms.openWith == m.sender || Account.user.value?.statusMode == 'dnd' || PartyMutes.has(m.sender) || !mounted) {
        return;
      }
      final from = Dms.threads.value.where((t) => t.partner.id == m.sender).firstOrNull?.partner;
      final who = from?.name ?? 'A friend';
      showToast(
        context,
        Text.rich(
          TextSpan(children: [
            TextSpan(text: '$who  ', style: const TextStyle(fontWeight: FontWeight.w800)),
            TextSpan(text: m.body.replaceAll('\n', ' '), style: TextStyle(color: VyseColors.textDim)),
          ]),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 13, color: VyseColors.text),
        ),
        icon: Icons.chat_bubble_rounded,
        // pressing it opens their chat in a small window that stays over whatever you're doing
        onTap: from == null ? null : () => MiniChat.open(from),
      );
    });
  }

  @override
  void dispose() {
    if (_live == this) _live = null;
    AppSettings.keepAwakeIdle.removeListener(_syncKeepAwake);
    AppWakelock.set('idle', false);
    _lifecycle?.dispose();
    _lifecycle = null;
    FloatingLayer.onLeave = null;
    FloatingLayer.detach();
    WatchParty.state.removeListener(_watchChanged);
    Friends.lists.removeListener(_friendsChanged);
    NavLayout.changes.removeListener(_layoutChanged);
    hideBottomBar.removeListener(_barAsked);
    Updater.instance.removeListener(_updateChanged);
    LanBubbleSync.instance.pendingPairOffer.removeListener(_pairOfferChanged);
    Account.remoteSignedOut.removeListener(_remoteSignedOutChanged);
    _dockedChanges.removeListener(_dockedChanged);
    _deepLinkChannel.setMethodCallHandler(null);
    if (AppleTv.isTv) {
      FocusManager.instance.removeListener(_menuToSystem);
      AppleTv.setMenuToSystem(false);
    }
    _dms?.cancel();
    _replies?.cancel();
    _p2pAsks?.cancel();
    _navRegion.dispose();
    _pageRegion.dispose();
    _windowRegion.dispose();
    _nowRegion.dispose();
    for (final n in _navNodes.values) {
      n.dispose();
    }
    _section.dispose();
    super.dispose();
  }

  /// One navigator per tab, so details pages open beside the rail instead of over it.
  final _navigators = <String, GlobalKey<NavigatorState>>{};
  GlobalKey<NavigatorState> _nav(String id) => _navigators.putIfAbsent(id, GlobalKey<NavigatorState>.new);

  /// Apple TV: at the top (the first section, its navbar entry focused, nothing open over it)
  /// the remote's Menu goes to the system and the Apple TV's home screen comes up, as in any
  /// Apple TV app; anywhere else it is the app's Back ([_onSystemBack]). Asked again whenever
  /// focus moves, which it does whenever any of those changes.
  void _menuToSystem() {
    if (!mounted) return;
    final top =
        _current == NavLayout.visible.first.id &&
        _navRegion.hasFocus &&
        !FloatingLayer.region.hasFocus &&
        !(_nav(_current).currentState?.canPop() ?? false) &&
        !(rootNavigatorKey.currentState?.canPop() ?? false);
    AppleTv.setMenuToSystem(top);
  }

  void _closeProfileIn(String tabId) {
    if ((_settingsCounts[tabId] ?? 0) <= 0) return;
    final nav = _nav(tabId).currentState;
    if (nav == null) return;
    var closedProfile = false;
    nav.popUntil((r) {
      if (closedProfile || r.isFirst) return true;
      closedProfile = r.settings.name == ProfilePage.route;
      return false;
    });
  }

  void _go(String id) {
    final prev = _current;
    if (prev != id) {
      _closeProfileIn(prev);
      _closeProfileIn(id);
    }
    setState(() {
      _current = id;
      if (!_visited.contains(id)) _visited.add(id);
      _inBar = NavLayout.shows(id);
    });
    _section.value = id;
    _gone.value = _tops[id] ?? 0;
    DiscordStatus.section.value = id;
    DiscordStatus.inSettings.value = _settingsOpen > 0;
  }

  void _select(String id) {
    if (DockedPlayer.session.value != null && DockedPlayer.mode.value == DockedPlayerMode.full) {
      DockedPlayer.mode.value = DockedPlayerMode.split;
    }
    if (id == _current) {
      // Tapping the current tab again returns to its root (e.g. Home from a details page).
      _nav(id).currentState?.popUntil((r) => r.isFirst);
    } else {
      _go(id);
    }
    // With a D-pad, choosing a section is also going to it: focus moves onto its page (and
    // the rail closes), as the pointer moves off the rail after a click.
    if (_dpad) _focusPage();
  }

  /// The navbar changed (Settings → Appearance, or another device through the account): the
  /// rail and the bottom bar redraw, and the section on screen is checked.
  void _layoutChanged() {
    if (!mounted) return;
    setState(() {});
    _settle();
  }

  /// The section on screen was switched off: go to the first one still showing. Not while
  /// Settings is open inside it, or the page with the switch would vanish under the hand that
  /// flipped it; that case is settled when Settings closes.
  void _settle() {
    if (!mounted) return;
    if (NavLayout.shows(_current)) {
      _inBar = true;
    } else if (_inBar && _settingsOpen == 0) {
      _go(NavLayout.visible.first.id);
    }
  }

  bool get _profileOpen => (_settingsCounts[_current] ?? 0) > 0;

  /// A Settings page opened or closed in the navigator of section [id].
  void _settingsRoute(String id, bool opened) {
    final prev = _settingsCounts[id] ?? 0;
    final next = opened ? prev + 1 : (prev > 0 ? prev - 1 : 0);
    _settingsCounts[id] = next;
    if (id != _current) return; // the tab is offstage
    if ((prev > 0) != (next > 0) && mounted) setState(() {});
    if (!opened) {
      // after the pop that reported it has finished
      scheduleMicrotask(_settle);
    }
    DiscordStatus.inSettings.value = next > 0;
  }

  /// Profile & settings open inside the current tab, so Back returns to where you were.
  void _openProfile() {
    final nav = _nav(_current).currentState;
    if (nav == null) return;
    var open = false;
    nav.popUntil((r) {
      open = r.settings.name == ProfilePage.route;
      return true;
    });
    if (!open) nav.push(ShellRoute(settings: const RouteSettings(name: ProfilePage.route), child: const ProfilePage()));
    if (_dpad) _focusPage();
  }

  /// Back, whoever sent it: the system (Android's button or gesture) or a key (Escape, a
  /// remote's Back, a controller's B, which DpadRoot turns into this). One press, one thing:
  /// leave the page that is open in this section; else, with a D-pad, step from the page to
  /// the navbar; else go to the first section; else leave the app (not on a desktop, where
  /// Escape must never close the window).
  void _onSystemBack() {
    final byKey = BackKeyCoordinator.consumeIfHandled();
    // out of the mini player or the floating chat: back to the navbar, where they are entered
    if (byKey && FloatingLayer.region.hasFocus) {
      Dpad.enter(_navRegion);
      return;
    }
    // a page with pages of its own inside it (Music) goes back one of those first
    if (DpadBackScope.handle()) return;
    final nav = _nav(_current).currentState;
    // home is the first section the navbar shows, whichever that is
    final home = NavLayout.visible.first.id;
    if (nav != null && nav.canPop()) {
      nav.pop();
      return;
    }
    if (DockedPlayer.session.value != null && DockedPlayer.mode.value == DockedPlayerMode.full) {
      DockedPlayer.mode.value = DockedPlayerMode.split;
      return;
    }
    // A key while a mouse or a finger is in charge only ever leaves a page: Escape must not
    // send a desktop user to another section.
    if (byKey && !_dpad) return;
    if (byKey && !_navRegion.hasFocus && _focusNav()) return;
    if (_current != home) {
      _go(home);
      if (byKey) {
        _focusNav();
        // A section's navigator takes focus for itself when it first appears (Flutter's
        // Navigator autofocuses, whoever holds focus). This Back was to the navbar: once the
        // new section is up and has done that, focus goes back where it was put.
        WidgetsBinding.instance.addPostFrameCallback((_) => scheduleMicrotask(() {
              if (mounted && !_navRegion.hasFocus) _focusNav();
            }));
      }
    } else if (!isDesktopNative) {
      // An LG or a Samsung TV asks first: there Back is the remote's busiest key, and one press
      // too many closed the app (an LG tester, 2026-11-27: "Add a confirmation prompt when
      // exiting the app via the back button").
      if (LinuxTv.isTv) {
        unawaited(_askToLeave());
      } else {
        SystemNavigator.pop();
      }
    }
  }

  bool _asking = false;

  /// "Leave VyseTV?", with Stay where Enter lands. Back closes it, staying.
  Future<void> _askToLeave() async {
    if (_asking) return;
    _asking = true;
    try {
      final leave = await showVyseDialog<bool>(
        context: context,
        builder: (ctx) => VyseAlertDialog(
          title: Text(tr('Leave VyseTV?'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          actions: [
            TextButton(autofocus: true, onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Stay'))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: VyseColors.accent, foregroundColor: Colors.black),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('Leave'), style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
          ],
        ),
      );
      if (leave == true) await SystemNavigator.pop();
    } finally {
      _asking = false;
    }
  }

  /// How far the page has gone up under the status bar, 0 to 1 ([LiquidTop] melts it away there).
  final _gone = ValueNotifier<double>(0);
  final _tops = <String, double>{};

  bool _scrolled(ScrollMetrics at, BuildContext? from) {
    // (the page's own, not a list or a row within it)
    if (at.axis != Axis.vertical || from == null || !at.hasViewportDimension || at.viewportDimension < MediaQuery.sizeOf(context).height * .7 || !tickersOn(from)) return false;
    final gone = (at.pixels / 28).clamp(0.0, 1.0);
    _tops[_current] = gone;
    if (gone == _gone.value) return false;
    // (said during layout, when nothing may be built again)
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _gone.value = gone;
      });
    } else {
      _gone.value = gone;
    }
    return false;
  }

  /// The now-playing bar, out of the way of the Radio page's own card while it shows.
  Widget _nowPlaying() => ValueListenableBuilder<int>(
    valueListenable: RadioMiniBar.pagesOpen,
    builder: (context, open, _) => ActiveMiniPlayer(radioOnScreen: _current == 'radio' || open > 0),
  );

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final id = _current;

    // Keep visited tabs mounted in an IndexedStack so switching tabs preserves
    // scroll position, pushed pages, filters, and open forms; keyed by section id
    // so navbar reordering never resets a tab.
    final activeIndex = _visited.indexOf(id);
    final page = IndexedStack(
      index: activeIndex < 0 ? 0 : activeIndex,
      sizing: StackFit.expand,
      children: [
        for (final tabId in _visited)
          TickerMode(
            key: ValueKey('tab:$tabId'),
            enabled: tabId == id,
            child: _TabNavigator(
              key: ValueKey(tabId),
              id: tabId,
              current: _section,
              navigatorKey: _nav(tabId),
              root: _tabRoot(navItem(tabId)),
              onSettings: (opened) => _settingsRoute(tabId, opened),
            ),
          ),
      ],
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onSystemBack();
      },
      // while the player or a dialog is over the shell, nothing in it can take focus (R7)
      child: CoveredRouteFocusBoundary(child: _scaffold(context, phone, page)),
    );
  }

  Widget _scaffold(BuildContext context, bool phone, Widget page) {
    // read above the Scaffold: inside it, the keyboard's height is already taken out
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    // the navbar's sections: the user's order, without the ones they hid
    final sections = NavLayout.visible;
    final mq = MediaQuery.of(context);
    final docked = playersCanMinimize ? DockedPlayer.session.value : null;
    final dockedMode = DockedPlayer.mode.value;
    final dockedFull = docked != null && dockedMode == DockedPlayerMode.full;
    const dividerW = 8.0;
    final topChrome = Layout.windowChrome(context);
    final sideAvailW = math.max(0.0, mq.size.width - Layout.railCollapsed);
    final sideSplit = docked != null && !phone && !dockedFull && sideAvailW >= 680;
    final topSplit = docked != null && !dockedFull && !sideSplit;
    final sidePlayerW = sideSplit ? (sideAvailW * _splitFraction).clamp(380.0, math.max(380.0, sideAvailW - 300.0)).toDouble() : 0.0;
    final phoneVideoH = topSplit ? math.min(mq.size.width * 9 / 16, math.max(160.0, mq.size.height * 0.36)) : 0.0;
    final phoneDockedH = topSplit ? mq.padding.top + 38.0 + phoneVideoH : 0.0;

    return Scaffold(
      backgroundColor: VyseColors.bg,
      body: ValueListenableBuilder<int>(
        valueListenable: fullWindow,
        builder: (context, full, _) {
          final showDocked = full == 0 && docked != null;
          final activeSideSplit = showDocked && sideSplit;
          final activeTopSplit = showDocked && topSplit;
          final activeDockedFull = showDocked && dockedFull;
          final pageLeft = activeSideSplit ? Layout.railCollapsed : 0.0;
          final pageRight = activeSideSplit ? sidePlayerW + dividerW : 0.0;
          final pageTop = activeTopSplit ? phoneDockedH : 0.0;
          final pageNode = DpadRegion(
            node: _pageRegion,
            child: Liquid.on
                ? NotificationListener<ScrollMetricsNotification>(
                    onNotification: (n) => _scrolled(n.metrics, n.context),
                    child: NotificationListener<ScrollUpdateNotification>(
                      onNotification: (n) => _scrolled(n.metrics, n.context),
                      child: page,
                    ),
                  )
                : page,
          );
          final scopedPage = activeSideSplit
              ? MediaQuery(
                  data: mq.copyWith(size: Size(math.max(0.0, mq.size.width - pageLeft - pageRight), mq.size.height)),
                  child: pageNode,
                )
              : activeTopSplit
                  ? MediaQuery(
                      data: mq.copyWith(
                        size: Size(mq.size.width, math.max(0.0, mq.size.height - pageTop)),
                        padding: mq.padding.copyWith(top: 0),
                        viewPadding: mq.viewPadding.copyWith(top: 0),
                      ),
                      child: pageNode,
                    )
                  : pageNode;
          return Stack(children: [
        Positioned(
          left: pageLeft,
          right: pageRight,
          top: pageTop,
          bottom: 0,
          // what the shell's own furniture covers: a focused control is scrolled clear of it
          // (the bottom bar only while it is there: a conversation or a room hides it)
          child: ValueListenableBuilder<int>(
            valueListenable: _barHiders,
            child: scopedPage,
            builder: (context, hiders, region) => DpadInsets(
              insets: full > 0
                  ? EdgeInsets.zero
                  : startToEnd(EdgeInsets.only(
                      top: activeTopSplit ? 0 : topChrome,
                      left: phone || activeSideSplit ? 0 : Layout.railCollapsed,
                      bottom: phone && hiders == 0 ? Layout.phoneBarClearance(context) + mq.padding.bottom : 0,
                    )),
              child: region!,
            ),
          ),
        ),
        if (activeSideSplit)
          Positioned(
            top: topChrome,
            bottom: 0,
            right: sidePlayerW,
            width: dividerW,
            child: MouseRegion(
              cursor: SystemMouseCursors.resizeLeftRight,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragUpdate: (d) {
                  if (sideAvailW <= 0) return;
                  setState(() {
                    _splitFraction = (_splitFraction - d.delta.dx / sideAvailW).clamp(0.45, 0.78);
                  });
                },
                child: ColoredBox(
                  color: const Color(0xFF0A0A0D),
                  child: Center(
                    child: Container(
                      width: 2,
                      height: 44,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: .22),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (activeSideSplit)
          Positioned(
            top: topChrome,
            bottom: 0,
            right: 0,
            width: sidePlayerW,
            child: DockedPlayerPane(session: docked, mode: dockedMode, compact: false),
          ),
        if (activeTopSplit)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: phoneDockedH,
            child: ColoredBox(
              color: const Color(0xFF0A0A0D),
              child: Padding(
                padding: EdgeInsets.only(top: mq.padding.top),
                child: DockedPlayerPane(session: docked, mode: dockedMode, compact: true),
              ),
            ),
          ),
        if (activeDockedFull)
          Positioned(
            top: phone ? mq.padding.top : topChrome,
            left: phone ? 0 : Layout.railCollapsed,
            right: 0,
            bottom: phone && !keyboardOpen ? Layout.phoneBarClearance(context) + mq.padding.bottom : 0,
            child: DockedPlayerPane(session: docked, mode: dockedMode, compact: false),
          ),
        if (full == 0) ...[
        if (Liquid.on && Layout.windowChrome(context) > 0)
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: Layout.windowChrome(context) + 26,
            child: IgnorePointer(
              child: ValueListenableBuilder<double>(
                valueListenable: _gone,
                builder: (context, gone, _) => LiquidTop(solid: Layout.windowChrome(context) * .55, shown: gone),
              ),
            ),
          ),
        if (!phone) ...[
          // Darkens the page behind the labels while the rail is open; tapping outside on touch
          // foldables/tablets dismisses focus so the rail closes again.
          Positioned.fill(
            child: IgnorePointer(
              ignoring: !_railOpen,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _railOpen ? () => FocusManager.instance.primaryFocus?.unfocus() : null,
                child: AnimatedOpacity(
                  opacity: _railOpen ? 1 : 0,
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeOut,
                  // (the page's colour all the way across the open rail, then fading: it faded from the start,
                  // and a bright poster behind the labels drowned the ring on them, a Samsung
                  // tester, 2026-11-27)
                  child: LayoutBuilder(builder: (context, c) {
                    final w = c.maxWidth <= 0 ? 1.0 : c.maxWidth;
                    final rail = (Layout.railExpanded / w).clamp(.1, .6).toDouble();
                    // (on a TV from a strip of itself, core/baked_gradient.dart)
                    return GradientBox(
                      gradient: LinearGradient(
                        begin: AlignmentDirectional.centerStart,
                        end: AlignmentDirectional.centerEnd,
                        // (the glass rail is read by its own tint)
                        colors: Liquid.on
                            ? [VyseColors.bg.withValues(alpha: .5), VyseColors.bg.withValues(alpha: .35), VyseColors.bg.withValues(alpha: 0)]
                            : [VyseColors.bg.withValues(alpha: .95), VyseColors.bg.withValues(alpha: .9), VyseColors.bg.withValues(alpha: 0)],
                        stops: [0, rail, (rail + .25).clamp(rail, 1.0).toDouble()],
                      ),
                    );
                  }),
                ),
              ),
            ),
          ),
          PositionedDirectional(
            start: 0,
            top: 0,
            bottom: 0,
            child: DpadRegion(
              node: _navRegion,
              child: SideRail(
                items: sections,
                selected: _current,
                profileOpen: _profileOpen,
                onSelect: _select,
                onProfile: _openProfile,
                onOpenChanged: (v) => setState(() => _railOpen = v),
                region: _navRegion,
                focusNodeFor: _navNode,
              ),
            ),
          ),
        ],
        // Now-playing bar: above the bottom bar on phones, floating bottom-center elsewhere. Not on
        // a TV, where it would sit over every page with no way to put it away (Music has its own).
        // (Left out, not replaced: everything in this Stack is positioned, and one child that is
        // not would size the whole Stack to itself.)
        if (!PlatformDetector.isTV()) ...[
          if (phone)
            Positioned(left: 12, right: 12, bottom: (Layout.isShort(context) ? 54 : 84) + MediaQuery.paddingOf(context).bottom, child: DpadRegion(node: _nowRegion, child: _nowPlaying()))
          // Music on a desktop has its own player bar along the bottom
          else if (!(_current == 'music' && Layout.of(context) == FormFactor.desktop))
            PositionedDirectional(
              start: Layout.railCollapsed + 24,
              end: activeSideSplit ? sidePlayerW + dividerW + 24 : 24,
              bottom: 20,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: DpadRegion(node: _nowRegion, child: _nowPlaying()),
                ),
              ),
            ),
        ],
        if (phone)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            // out of the way while typing (it would sit right on top of the text box) and on
            // pages that ask for the whole screen
            child: ValueListenableBuilder<int>(
              valueListenable: _barHiders,
              builder: (_, hiders, _) => hiders > 0 || keyboardOpen
                  ? const SizedBox.shrink()
                  : DpadRegion(
                      node: _navRegion,
                      child: BottomBar(items: sections, selected: _current, profileOpen: _profileOpen, onSelect: _select, onProfile: _openProfile, focusNodeFor: _navNode),
                    ),
            ),
          ),
        if (isDesktopNative) Positioned(top: 0, left: 0, right: 0, child: DpadRegion(node: _windowRegion, child: const WindowBar())),
        // who's in your room's call, on every page
        PositionedDirectional(top: Layout.windowChrome(context) + 10, end: phone ? 12 : 18, child: _VoiceDots(onTap: () => PartyAlerts.onOpen?.call('room'))),
        ],
      ]);
        },
      ),
    );
  }
}

/// Everyone in your room's voice call, as small faces at the top right of every page; a green
/// ring while they talk. Tapping opens the room.
class _VoiceDots extends StatelessWidget {
  const _VoiceDots({required this.onTap});
  final VoidCallback onTap;

  static const _green = Color(0xFF3DDC97);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([Voice.state, Voice.inCall, Voice.speaking, Rooms.mine]),
    builder: (context, _) {
      final members = Rooms.mine.value?.members ?? const <RoomMember>[];
      final call = Voice.inCall.value, talking = Voice.speaking.value;
      final people = [for (final m in members) if (call.containsKey(m.id)) m];
      if (Voice.state.value != VoiceState.on || people.isEmpty) return const SizedBox.shrink();
      final shown = people.take(6).toList();
      return Pressable(
        tooltip: tr('Open the room'),
        onTap: onTap,
        builder: (context, hovered, _) => Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(color: Colors.black.withValues(alpha: hovered ? .7 : .5), borderRadius: BorderRadius.circular(26)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final m in shown)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1.5),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: talking.contains(m.id) ? _green : Colors.transparent, width: 2)),
                    child: PartyAvatar(url: m.avatarUrl, name: m.name, size: 24),
                  ),
                ),
              if (people.length > shown.length)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: ownText('+${people.length - shown.length}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                ),
            ],
          ),
        ),
      );
    },
  );
}

class _TabNavigator extends StatefulWidget {
  const _TabNavigator({super.key, required this.id, required this.current, required this.navigatorKey, required this.root, required this.onSettings});

  /// This tab's section, and the section on screen. While they differ this tab is the one
  /// fading out, and nothing in it can hold or take focus.
  final String id;
  final ValueListenable<String> current;
  final GlobalKey<NavigatorState> navigatorKey;
  final Widget root;

  /// A Settings page opened (true) or closed (false) in this tab.
  final ValueChanged<bool> onSettings;

  @override
  State<_TabNavigator> createState() => _TabNavigatorState();
}

class _TabNavigatorState extends State<_TabNavigator> {
  // Nested navigators need their own HeroController for poster flights.
  final _heroes = HeroController(createRectTween: (b, e) => MaterialRectArcTween(begin: b, end: e));
  late final _settings = _SettingsWatch((opened) => widget.onSettings(opened));

  @override
  void dispose() {
    _heroes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
        valueListenable: widget.current,
        builder: (context, now, child) => ExcludeFocus(excluding: now != widget.id, child: child!),
        child: Navigator(
          key: widget.navigatorKey,
          observers: [_heroes, _settings],
          onGenerateInitialRoutes: (_, _) => [ShellRoute(child: _InItsLanguage(child: widget.root))],
        ),
      );
}

/// Tells the shell when Settings (any route named [ProfilePage.route]) enters or leaves a tab:
/// hiding the section you're in waits for it to close.
class _SettingsWatch extends NavigatorObserver {
  _SettingsWatch(this.onChange);
  final ValueChanged<bool> onChange;

  void _report(Route<dynamic>? route, bool opened) {
    if (route?.settings.name == ProfilePage.route) onChange(opened);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _report(route, true);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _report(route, false);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _report(route, false);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _report(oldRoute, false);
    _report(newRoute, true);
  }
}

// ───────────────────────── Desktop / tablet: icon rail ─────────────────────────

class SideRail extends StatefulWidget {
  const SideRail({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelect,
    required this.onOpenChanged,
    required this.onProfile,
    this.profileOpen = false,
    this.region,
    this.focusNodeFor,
  });

  /// Whether Profile/Settings is open over the current section.
  final bool profileOpen;

  /// The rail's focus region: the rail opens while focus is in it, as it does under the mouse.
  final FocusScopeNode? region;

  /// The focus node for an entry (a section id, or 'profile').
  final FocusNode Function(String id)? focusNodeFor;

  /// The sections to show, in order (Settings → Appearance → Navigation).
  final List<NavItem> items;

  /// The id of the section on screen. It may be one the navbar hides: then nothing is lit.
  final String selected;
  final ValueChanged<String> onSelect;
  final ValueChanged<bool> onOpenChanged;
  final VoidCallback onProfile;

  @override
  State<SideRail> createState() => _SideRailState();
}

class _SideRailState extends State<SideRail> {
  bool _open = false;
  bool _hovered = false;

  void _setOpen(bool v) {
    if (v == _open) return;
    setState(() => _open = v);
    widget.onOpenChanged(v);
  }

  /// Open under the mouse, or while a D-pad's focus is in it.
  void _sync() {
    if (!mounted) return;
    _setOpen(_hovered || ((widget.region?.hasFocus ?? false) && InputModeTracker.currentMode == InputMode.keyboard));
  }

  @override
  void initState() {
    super.initState();
    widget.region?.addListener(_sync);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // the mouse taking over closes a rail that focus had opened (after this build: opening
    // or closing rebuilds the shell)
    InputModeTracker.isKeyboardMode(context);
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
  }

  @override
  void dispose() {
    widget.region?.removeListener(_sync);
    super.dispose();
  }

  // VyseTV's own look (Settings > Appearance > Style); Material 3's, or the TV look's, in _m3
  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) {
    final top = Layout.topChrome(context);
    final items = widget.items;
    return MouseRegion(
      onEnter: (_) {
        _hovered = true;
        _sync();
      },
      onExit: (_) {
        _hovered = false;
        _sync();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutQuart,
        width: _open ? Layout.railExpanded : Layout.railCollapsed,
        child: LayoutBuilder(builder: (context, c) {
          final itemH = c.maxHeight < 480 ? 38.0 : (c.maxHeight < 620 ? 46.0 : 60.0);
          return Column(children: [
            SizedBox(height: top + (isDesktopNative ? 0 : (c.maxHeight < 480 ? 8 : 18))),
            _RailBrand(open: _open),
            // (on a TV the y's tail hangs into this gap: it needs it all)
            SizedBox(height: tvLook ? 26 : (c.maxHeight < 480 ? 8 : (c.maxHeight < 620 ? 20 : 44))),
            Expanded(
              child: SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                child: Stack(children: [
                  Column(children: [
                    for (final item in items)
                      _RailItem(
                        key: ValueKey(item.id),
                        item: item,
                        height: itemH,
                        active: !widget.profileOpen && item.id == widget.selected,
                        open: _open,
                        onTap: () => widget.onSelect(item.id),
                        focusNode: widget.focusNodeFor?.call(item.id),
                      ),
                  ]),
                ]),
              ),
            ),
            _RailFloating(open: _open),
            _RailProfile(open: _open, active: widget.profileOpen, onTap: widget.onProfile, focusNode: widget.focusNodeFor?.call('profile')),
            const SizedBox(height: 20),
          ]);
        }),
      ),
    );
  }

  Widget _vyse(BuildContext context) {
    final top = Layout.topChrome(context);
    final items = widget.items;
    final at = items.indexWhere((s) => s.id == widget.selected);
    return MouseRegion(
      onEnter: (_) {
        _hovered = true;
        _sync();
      },
      onExit: (_) {
        _hovered = false;
        _sync();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutQuart,
        width: _open ? Layout.railExpanded : Layout.railCollapsed,
        child: _railGlass(context, LayoutBuilder(builder: (context, c) {
          final itemH = c.maxHeight < 480 ? 38.0 : (c.maxHeight < 620 ? 46.0 : 60.0);
          // (inside the glass the mark keeps clear of its end)
          final end = Liquid.on && c.maxHeight >= 620 ? 12.0 : 0.0;
          return Column(children: [
            SizedBox(height: top + end + (isDesktopNative ? 0 : (c.maxHeight < 480 ? 8 : 18))),
            _RailBrand(open: _open),
            SizedBox(height: c.maxHeight < 480 ? 8 : (c.maxHeight < 620 ? 20 : 44 - end * 1.5)),
            Expanded(
              child: SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                child: Stack(children: [
                  // The visor: a slit of light at the window's edge that glides to the selected item.
                  // (in glass a drop lies under it instead)
                  if (at >= 0 && !Liquid.on && !widget.profileOpen)
                  AnimatedPositionedDirectional(
                    duration: const Duration(milliseconds: 420),
                    curve: Curves.easeOutCubic,
                    start: 0,
                    top: at * itemH + (itemH - 24) / 2,
                    height: 24,
                    width: 4,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: VyseColors.accent,
                        borderRadius: const BorderRadiusDirectional.horizontal(end: Radius.circular(4)),
                      ),
                    ),
                  ),
                  LiquidTrack(
                    selected: widget.profileOpen ? 'profile' : widget.selected,
                    inset: EdgeInsets.symmetric(horizontal: 14, vertical: itemH < 44 ? 1 : (itemH - 46).clamp(2.0, 10.0) / 2 + 1),
                    child: Column(children: [
                      for (final item in items)
                        LiquidSpot(
                          key: ValueKey('spot:${item.id}'),
                          id: item.id,
                          child: _RailItem(
                            key: ValueKey(item.id),
                            item: item,
                            height: itemH,
                            active: !widget.profileOpen && item.id == widget.selected,
                            open: _open,
                            onTap: () => widget.onSelect(item.id),
                            focusNode: widget.focusNodeFor?.call(item.id),
                          ),
                        ),
                    ]),
                  ),
                ]),
              ),
            ),
            _RailFloating(open: _open),
            _RailProfile(open: _open, active: widget.profileOpen, onTap: widget.onProfile, focusNode: widget.focusNodeFor?.call('profile')),
            const SizedBox(height: 20),
          ]);
        })),
      ),
    );
  }
  /// In Liquid Glass the rail is a tall piece of it, clear of the window's edges.
  Widget _railGlass(BuildContext context, Widget child) => !Liquid.on
      ? child
      : Stack(children: [
          Positioned(
            left: 8,
            right: 8,
            top: Layout.topChrome(context) + (isDesktopNative ? 0 : 8),
            bottom: 10,
            child: LiquidPane(radius: 30, tint: _open ? .5 : .12, child: const SizedBox.expand()),
          ),
          Positioned.fill(child: child),
        ]);
}

class _RailBrand extends StatelessWidget {
  const _RailBrand({required this.open});
  final bool open;

  /// The circle's size: TV M3's drawer header is smaller than the desktop rail's.
  static double get _mark => tvLook ? 28 : 34;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 44,
        child: Row(children: [
          SizedBox(width: Layout.railCollapsed, child: Center(child: VyseMark(size: _mark))),
          Expanded(
            child: AnimatedOpacity(
              opacity: open ? 1 : 0,
              duration: const Duration(milliseconds: 200),
              child: const VyseWordmark(fontSize: 24),
            ),
          ),
        ]),
      );
}

class _RailItem extends StatelessWidget {
  const _RailItem({
    super.key,
    required this.item,
    required this.height,
    required this.active,
    required this.open,
    required this.onTap,
    this.focusNode,
  });

  final NavItem item;
  final double height;
  final bool active;
  final bool open;
  final VoidCallback onTap;
  final FocusNode? focusNode;

  // the ring sits where the lit capsule of the selected entry sits
  // VyseTV's own look (Settings > Appearance > Style); Material 3's, or the TV look's, in _newLook
  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _newLook(context);

  Widget _newLook(BuildContext context) => tvLook
      ? tvRailEntry(
          context,
          onTap: onTap,
          focusNode: focusNode,
          height: height,
          selected: active,
          open: open,
          label: item.label,
          icon: (color) => _NavIcon(item: item, active: active, color: color, size: 24),
        )
      : _m3(context);

  Widget _vyse(BuildContext context) => Pressable(
        onTap: onTap,
        focusNode: focusNode,
        focusRadius: 14,
        focusInset: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        builder: (context, hovered, pressed) {
          final color = active || hovered ? VyseColors.text : VyseColors.textFaint;
          return SizedBox(
            height: height,
            child: Row(children: [
              SizedBox(
                width: Layout.railCollapsed,
                child: Center(
                  child: Squish(
                    scale: pressed ? .86 : 1,
                    duration: const Duration(milliseconds: 120),
                    child: _NavIcon(item: item, active: active, color: color, size: 25),
                  ),
                ),
              ),
              Expanded(
                child: AnimatedOpacity(
                  opacity: open ? 1 : 0,
                  duration: Duration(milliseconds: open ? 240 : 100),
                  child: AnimatedSlide(
                    offset: Offset(open ? 0 : -.2 * onward, 0),
                    duration: const Duration(milliseconds: 280),
                    curve: Curves.easeOutCubic,
                    child: ownText(
                      item.label,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.clip,
                      style: TextStyle(
                        color: color,
                        fontSize: 18,
                        letterSpacing: -.2,
                        fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ]),
          );
        },
      );

  /// Phone and PC: M3's `NavigationRail`. The selected section's icon sits in a 56 x 32 pill;
  /// opened (under the mouse, or with focus in it) the rail is extended and the pill takes the
  /// label in as well.
  Widget _m3(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final pill = (height - 8).clamp(32.0, 56.0);
    return Pressable(
      onTap: onTap,
      focusNode: focusNode,
      focusRadius: open ? pill / 2 : 16,
      focusInset: open
          ? EdgeInsets.symmetric(horizontal: 12, vertical: (height - pill) / 2)
          : EdgeInsetsDirectional.fromSTEB((Layout.railCollapsed - 56) / 2, (height - 32) / 2, 0, (height - 32) / 2),
      builder: (context, hovered, pressed) {
        final fg = active ? s.onSecondaryContainer : s.onSurfaceVariant;
        final layer = s.onSurface.withValues(alpha: pressed ? .10 : (hovered ? .08 : 0));
        final fill = active ? Color.alphaBlend(layer, s.secondaryContainer) : layer;
        return SizedBox(
          height: height,
          child: LayoutBuilder(builder: (context, c) => Stack(children: [
            AnimatedPositionedDirectional(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              start: open ? 12 : (Layout.railCollapsed - 56) / 2,
              width: open ? (c.maxWidth - 24).clamp(56.0, double.infinity) : 56,
              top: (height - (open ? pill : 32)) / 2,
              height: open ? pill : 32,
              child: DecoratedBox(decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(open ? pill / 2 : 16))),
            ),
            Row(children: [
              SizedBox(width: Layout.railCollapsed, child: Center(child: _NavIcon(item: item, active: active, color: fg, size: 24))),
              Expanded(
                child: AnimatedOpacity(
                  opacity: open ? 1 : 0,
                  duration: Duration(milliseconds: open ? 200 : 80),
                  child: ownText(
                    item.label,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.clip,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(color: fg, fontWeight: active ? FontWeight.w700 : FontWeight.w500),
                  ),
                ),
              ),
            ]),
          ])),
        );
      },
    );
  }
}

class _RailProfile extends StatelessWidget {
  const _RailProfile({required this.open, required this.onTap, this.active = false, this.focusNode});
  final bool open;
  final bool active;
  final VoidCallback onTap;
  final FocusNode? focusNode;

  // VyseTV's own look (Settings > Appearance > Style); Material 3's, or the TV look's, in _m3
  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) => tvLook
      ? tvRailEntry(
          context,
          onTap: onTap,
          focusNode: focusNode,
          height: 56,
          open: open,
          selected: active,
          label: AppSettings.displayName.value,
          icon: (_) => const Avatar(size: 32),
        )
      : Pressable(
        onTap: onTap,
        focusNode: focusNode,
        focusRadius: 14,
        focusInset: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        builder: (context, hovered, _) => SizedBox(
          height: 56,
          child: Row(children: [
            SizedBox(
              width: Layout.railCollapsed,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: active ? VyseColors.accent : Colors.transparent, width: 2),
                  ),
                  child: const Avatar(size: 32),
                ),
              ),
            ),
            Expanded(
              child: AnimatedOpacity(
                opacity: open ? 1 : 0,
                duration: const Duration(milliseconds: 200),
                child: ValueListenableBuilder(
                  valueListenable: AppSettings.displayName,
                  builder: (context, name, _) => ownText(name,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                        color: active || hovered ? VyseColors.text : VyseColors.textDim,
                      )),
                ),
              ),
            ),
          ]),
        ),
      );

  Widget _vyse(BuildContext context) => Pressable(
        onTap: onTap,
        focusNode: focusNode,
        focusRadius: 14,
        focusInset: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        builder: (context, hovered, _) => SizedBox(
          height: 56,
          child: Stack(children: [
            if (active && !Liquid.on)
              PositionedDirectional(
                start: 0,
                top: 16,
                bottom: 16,
                width: 4,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: VyseColors.accent,
                    borderRadius: const BorderRadiusDirectional.horizontal(end: Radius.circular(4)),
                  ),
                ),
              ),
            Row(children: [
              SizedBox(
                width: Layout.railCollapsed,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: active ? VyseColors.accent : Colors.transparent, width: 2),
                    ),
                    child: const Avatar(size: 32),
                  ),
                ),
              ),
              Expanded(
                child: AnimatedOpacity(
                  opacity: open ? 1 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: ValueListenableBuilder(
                    valueListenable: AppSettings.displayName,
                    builder: (context, name, _) => ownText(name,
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                          color: active || hovered ? VyseColors.text : VyseColors.textDim,
                        )),
                  ),
                ),
              ),
            ]),
          ]),
        ),
      );
}

/// D-pad only: the way to the mini player or the floating chat, while one of them is up. They
/// float over every page and never take focus by themselves; this entry is how a remote gets
/// to them. A mouse just clicks them, so it never sees this.
class _RailFloating extends StatelessWidget {
  const _RailFloating({required this.open});
  final bool open;

  @override
  Widget build(BuildContext context) {
    if (!InputModeTracker.isKeyboardMode(context)) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: FloatingLayer.changes,
      builder: (context, _) {
        if (!FloatingLayer.showing) return const SizedBox.shrink();
        final chat = FloatingLayer.chatOnly;
        if (tvLook) {
          return tvRailEntry(
            context,
            onTap: FloatingLayer.enter,
            height: 56,
            open: open,
            label: chat ? tr('Chat') : tr('Mini player'),
            icon: (color) => Icon(chat ? Icons.chat_bubble_outline_rounded : Icons.picture_in_picture_alt_rounded, size: 24, color: color),
          );
        }
        return Pressable(
          onTap: FloatingLayer.enter,
          focusRadius: 14,
          focusInset: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          builder: (context, hovered, _) => SizedBox(
            height: 56,
            child: Row(children: [
              SizedBox(
                width: Layout.railCollapsed,
                child: Center(
                  child: Icon(chat ? Icons.chat_bubble_outline_rounded : Icons.picture_in_picture_alt_rounded, size: 23, color: hovered ? VyseColors.text : VyseColors.textDim),
                ),
              ),
              Expanded(
                child: AnimatedOpacity(
                  opacity: open ? 1 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: ownText(
                    chat ? tr('Chat') : tr('Mini player'),
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: hovered ? VyseColors.text : VyseColors.textDim),
                  ),
                ),
              ),
            ]),
          ),
        );
      },
    );
  }
}

class _NavIcon extends StatelessWidget {
  const _NavIcon({required this.item, required this.active, required this.color, this.size = 19});
  final NavItem item;
  final bool active;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final icon = item.glyph != null
        ? Text(item.glyph!,
            style: TextStyle(fontSize: size * .9, height: 1, color: color, fontWeight: active ? FontWeight.w700 : FontWeight.w400))
        : Icon(active ? item.activeIcon : item.icon, size: size, color: color);
    if (item.id != 'party') return icon;
    // unread messages and friend requests
    return ValueListenableBuilder<int>(
      valueListenable: Dms.badge,
      child: icon,
      builder: (context, n, child) => n == 0
          ? child!
          : Stack(clipBehavior: Clip.none, children: [
              child!,
              PositionedDirectional(
                end: -8,
                top: -6,
                child: Container(
                  constraints: const BoxConstraints(minWidth: 18),
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFF4D4F),
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(color: VyseColors.bg, width: 2),
                  ),
                  child: ownText(n > 99 ? '99+' : '$n',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 10, height: 1.2, fontWeight: FontWeight.w800, color: Colors.white)),
                ),
              ),
            ]),
    );
  }
}

class Avatar extends StatelessWidget {
  const Avatar({super.key, this.size = 26});
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(1.5),
        decoration: Look.box(shape: BoxShape.circle, color: Look.fill),
        child: ProfileAvatar(size: size - 3),
      );
}

// ───────────────────────── Phone: flush bottom bar ─────────────────────────

// Not a section: always the last thing in the bar, whatever the navbar hides.
const _profileItem = NavItem('profile', 'Profile', Icons.person_outline_rounded, Icons.person_rounded);

// The way to the sections the bar has no room for (M3: three to five destinations).
const _moreItem = NavItem('more', 'More', Icons.more_horiz_rounded, Icons.more_horiz_rounded);

/// Phone: M3's NavigationBar. The first sections (in the order set in Settings → Appearance), More for
/// the rest, and Profile.
class BottomBar extends StatefulWidget {
  const BottomBar({super.key, required this.items, required this.selected, required this.onSelect, required this.onProfile, this.profileOpen = false, this.focusNodeFor});

  /// Whether Profile/Settings is open over the current section.
  final bool profileOpen;

  /// The focus node for an entry (a section id, 'more' or 'profile').
  final FocusNode Function(String id)? focusNodeFor;

  /// The sections to show, in order (Settings → Appearance → Navigation).
  final List<NavItem> items;

  /// The id of the section on screen. It may be one the navbar hides: then nothing is lit.
  final String selected;
  final ValueChanged<String> onSelect;
  final VoidCallback onProfile;

  /// With More (Settings > Appearance > Navigation > Phone navbar): how many destinations the
  /// bar holds, Profile included (Material 3's NavigationBar takes three to five). More sections
  /// than fit go behind More.
  static const most = 5;

  @override
  State<BottomBar> createState() => _BottomBarState();
}

class _BottomBarState extends State<BottomBar> {
  // ── the sliding bar: every section, in a bar that slides sideways ──

  static const _itemW = 74.0;

  /// The glass bar's drop is as far from the bar's end as from its top and foot, 4, and reaches a
  /// little into the tabs beside it.
  static const _dropIn = EdgeInsets.symmetric(horizontal: -5, vertical: 4);

  /// The room round the glass bar: as much under it as beside it, where the system leaves that
  /// free (a line to swipe, not three buttons).
  static EdgeInsets _clear(BuildContext context) {
    final foot = MediaQuery.paddingOf(context).bottom;
    final round = foot > 34.5 ? 12.0 : (foot * .62).clamp(12.0, 21.0);
    return EdgeInsets.fromLTRB(round, 14, round, foot > 34.5 ? foot + 8 : round);
  }
  final _scroll = ScrollController();

  /// Where the section on screen sits in the bar, -1 when the bar doesn't have it.
  static int _place(BottomBar w) => w.profileOpen ? w.items.length : w.items.indexWhere((s) => s.id == w.selected);

  bool get _sliding => AppSettings.phoneNav.value != 'more';

  @override
  void initState() {
    super.initState();
    AppSettings.phoneNav.addListener(_restyled);
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(animate: false));
  }

  @override
  void didUpdateWidget(BottomBar old) {
    super.didUpdateWidget(old);
    // another tab, or the same one moved by a reorder
    if (_place(old) != _place(widget)) WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
  }

  @override
  void dispose() {
    AppSettings.phoneNav.removeListener(_restyled);
    _scroll.dispose();
    super.dispose();
  }

  void _restyled() {
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(animate: false));
  }

  void _reveal({bool animate = true}) {
    if (!mounted || !_sliding || !_scroll.hasClients) return;
    final at = _place(widget);
    if (at < 0) return;
    final p = _scroll.position;
    final target = (at * _itemW - (p.viewportDimension - _itemW) / 2).clamp(0.0, p.maxScrollExtent);
    if (animate) {
      _scroll.animateTo(target, duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic);
    } else {
      _scroll.jumpTo(target);
    }
  }

  /// The finger has the glass bar's drop.
  bool _held = false;

  /// The glass bar gives a little while it does.
  Widget _gives(Widget bar) => AnimatedScale(scale: _held ? 1.025 : 1, duration: const Duration(milliseconds: 260), curve: Curves.easeOutBack, child: bar);

  void _hold(bool on) => setState(() => _held = on);

  void _picked(Object? id) => switch (id) {
    'profile' => widget.onProfile(),
    'more' => _openMore(),
    final String id => widget.onSelect(id),
    _ => null,
  };

  // ── with More: the first sections, and the rest in a sheet ──

  /// The sections in the bar itself; the rest are behind More.
  List<NavItem> get _shown {
    final all = widget.items;
    return all.length <= BottomBar.most - 1 ? all : all.take(BottomBar.most - 2).toList();
  }

  List<NavItem> get _more => widget.items.skip(_shown.length).toList();

  void _openMore() {
    final more = _more;
    showVyseSheet<void>(
      context: context,
      useRootNavigator: true,
      builder: (sheet) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
          child: Wrap(children: [
            for (final (i, item) in more.indexed)
              FractionallySizedBox(
                widthFactor: .25,
                child: _BottomItem(
                  item: item,
                  active: !widget.profileOpen && widget.selected == item.id,
                  // with a D-pad the sheet opens on the section on screen, or the first
                  autofocusFallback: !widget.profileOpen && (widget.selected == item.id || (i == 0 && !more.any((m) => m.id == widget.selected))),
                  onTap: () {
                    Navigator.of(sheet).pop();
                    widget.onSelect(item.id);
                  },
                ),
              ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_sliding) return _moreBar(context);
    // a bar of its own, clear of the screen's edges (solid: nothing is blurred behind it while
    // the page scrolls)
    return Stack(children: [
      if (!Liquid.on) Positioned.fill(
        child: IgnorePointer(
          child: GradientBox(
            gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [VyseColors.bg, VyseColors.bg.withValues(alpha: .85), VyseColors.bg.withValues(alpha: 0)], stops: const [0, .45, 1]),
          ),
        ),
      ),
      Padding(
        padding: Liquid.on
            ? _clear(context)
            : EdgeInsets.fromLTRB(12, Layout.isShort(context) ? 4 : 14, 12, math.max(Layout.isShort(context) ? 6 : 10, MediaQuery.paddingOf(context).bottom)),
        child: _slidingBar(context),
      ),
    ]);
  }

  Widget _slidingBar(BuildContext context) {
    final barH = Layout.isShort(context) ? 50.0 : 66.0;
    final solidBarH = Layout.isShort(context) ? 48.0 : 64.0;
    if (Liquid.on) {
      return _gives(LiquidPane(
        radius: barH / 2,
        tint: .06,
        light: .55,
        loose: true,
        child: SizedBox(
          height: barH,
          child: ClipPath(
           // (cut off at the bar's round ends; over and under it there is room for the drop)
           clipper: const _BarEnds(),
           child: SingleChildScrollView(
            clipBehavior: Clip.none,
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            child: LiquidTrack(
              selected: widget.profileOpen ? 'profile' : widget.selected,
              inset: _dropIn,
              anywhere: false,
              onPick: _picked,
              onHeld: _hold,
              lit: Row(children: [
                for (final item in [...widget.items, _profileItem]) SizedBox(width: _itemW, height: barH, child: _SlideFace(item: item, lit: true)),
              ]),
              child: Row(children: [
                for (final item in widget.items)
                  SizedBox(
                    width: _itemW,
                    height: barH,
                    child: LiquidSpot(
                      id: item.id,
                      child: _SlideItem(item: item, active: !widget.profileOpen && widget.selected == item.id, onTap: () => widget.onSelect(item.id), focusNode: widget.focusNodeFor?.call(item.id)),
                    ),
                  ),
                SizedBox(width: _itemW, height: barH, child: LiquidSpot(id: 'profile', child: _SlideItem(item: _profileItem, active: widget.profileOpen, onTap: widget.onProfile, focusNode: widget.focusNodeFor?.call('profile')))),
              ]),
            ),
           ),
          ),
        ),
      ));
    }
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: VyseColors.surfaceHi,
        borderRadius: BorderRadius.circular(Look.panel),
      ),
      child: SizedBox(
        height: solidBarH,
        child: ListView.builder(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          itemExtent: _itemW,
          itemCount: widget.items.length + 1,
          itemBuilder: (context, i) {
            if (i == widget.items.length) {
              return _SlideItem(item: _profileItem, active: widget.profileOpen, onTap: widget.onProfile, focusNode: widget.focusNodeFor?.call('profile'));
            }
            final item = widget.items[i];
            return _SlideItem(item: item, active: !widget.profileOpen && widget.selected == item.id, onTap: () => widget.onSelect(item.id), focusNode: widget.focusNodeFor?.call(item.id));
          },
        ),
      ),
    );
  }

  Widget _moreBar(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final shown = _shown;
    final more = _more;
    final barH = Layout.isShort(context) ? 52.0 : 66.0;
    if (Liquid.on) {
      final moreOn = more.any((m) => m.id == widget.selected);
      Widget spot(String id, Widget child) => Expanded(child: LiquidSpot(id: id, child: child));
      return Padding(
        padding: _clear(context),
        child: _gives(LiquidPane(
          radius: barH / 2,
          tint: .06,
          light: .55,
          loose: true,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          child: SizedBox(
            height: barH,
            child: LiquidTrack(
              selected: widget.profileOpen ? 'profile' : (moreOn ? 'more' : widget.selected),
              inset: _dropIn,
              onPick: _picked,
              onHeld: _hold,
              lit: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final item in [...shown, if (more.isNotEmpty) _moreItem, _profileItem]) Expanded(child: _SlideFace(item: item, lit: true)),
              ]),
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final item in shown)
                  spot(item.id, _SlideItem(item: item, active: !widget.profileOpen && widget.selected == item.id, onTap: () => widget.onSelect(item.id), focusNode: widget.focusNodeFor?.call(item.id))),
                if (more.isNotEmpty) spot('more', _SlideItem(item: _moreItem, active: !widget.profileOpen && moreOn, onTap: _openMore, focusNode: widget.focusNodeFor?.call('more'))),
                spot('profile', _SlideItem(item: _profileItem, active: widget.profileOpen, onTap: widget.onProfile, focusNode: widget.focusNodeFor?.call('profile'))),
              ]),
            ),
          ),
        )),
      );
    }
    // Material 3's NavigationBar: 80 dp on surfaceContainer (54 dp on short landscape phones)
    return Container(
      padding: EdgeInsets.only(bottom: bottom),
      color: Theme.of(context).colorScheme.surfaceContainer.withValues(alpha: lightEffects ? 1 : .9),
      child: SizedBox(
        height: Layout.isShort(context) ? 54 : 80,
        child: Row(children: [
          for (final item in shown)
            Expanded(
              child: _BottomItem(item: item, active: !widget.profileOpen && widget.selected == item.id, onTap: () => widget.onSelect(item.id), focusNode: widget.focusNodeFor?.call(item.id)),
            ),
          if (more.isNotEmpty)
            Expanded(
              child: _BottomItem(
                item: _moreItem,
                active: !widget.profileOpen && more.any((m) => m.id == widget.selected),
                onTap: _openMore,
                focusNode: widget.focusNodeFor?.call('more'),
              ),
            ),
          Expanded(child: _BottomItem(item: _profileItem, active: widget.profileOpen, onTap: widget.onProfile, focusNode: widget.focusNodeFor?.call('profile'))),
        ]),
      ),
    );
  }
}

/// A section in the sliding bar: its icon and name, a short line of the accent over the one on
/// screen.
class _SlideItem extends StatelessWidget {
  const _SlideItem({required this.item, required this.active, required this.onTap, this.focusNode});
  final NavItem item;
  final bool active;
  final VoidCallback onTap;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        focusNode: focusNode,
        focusRadius: 12,
        focusInset: const EdgeInsets.all(3),
        builder: (context, _, pressed) => Squish(
          scale: pressed ? .88 : 1,
          duration: const Duration(milliseconds: 120),
          // (glass marks it with the drop it lies on, and lights what is in the drop)
          child: Liquid.on ? _lit(context) : Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Visor(on: active, length: 18),
            const SizedBox(height: 6),
            _NavIcon(item: item, active: active, color: active ? VyseColors.text : Color.lerp(VyseColors.textDim, VyseColors.textFaint, .5)!, size: 21),
            const SizedBox(height: 4),
            ownText(item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: active ? VyseColors.text : VyseColors.textFaint,
                )),
          ]),
        ),
      );

  Widget _lit(BuildContext context) {
    final moving = LiquidTrack.moving(context);
    if (!active || moving == null) return _SlideFace(item: item, lit: active);
    return ValueListenableBuilder(valueListenable: moving, builder: (context, on, _) => _SlideFace(item: item, lit: !on));
  }
}

/// How a section looks in the glass bar: its solid icon and its name, in the accent when [lit].
class _SlideFace extends StatelessWidget {
  const _SlideFace({required this.item, required this.lit});
  final NavItem item;
  final bool lit;

  @override
  Widget build(BuildContext context) {
    final color = lit ? VyseColors.accent : VyseColors.text;
    return Column(mainAxisAlignment: MainAxisAlignment.center, children: [
      _NavIcon(item: item, active: true, color: color, size: 25),
      const SizedBox(height: 2),
      ownText(item.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: color)),
    ]);
  }
}

/// The sliding glass bar's round ends, with room over and under it.
class _BarEnds extends CustomClipper<Path> {
  const _BarEnds();
  static const _room = 10.0;

  @override
  Path getClip(Size size) => Path()..addRRect(RRect.fromLTRBR(0, -_room, size.width, size.height + _room, Radius.circular(size.height / 2 + _room)));

  @override
  bool shouldReclip(_BarEnds oldClipper) => false;
}

class _BottomItem extends StatelessWidget {
  const _BottomItem({required this.item, required this.active, required this.onTap, this.focusNode, this.autofocusFallback = false});
  final NavItem item;
  final bool active;
  final VoidCallback onTap;
  final FocusNode? focusNode;
  final bool autofocusFallback;

  // M3's NavigationBar destination: the icon in a 64 x 32 pill (filled when it is the section on
  // screen), the label under it
  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return Pressable(
      onTap: onTap,
      focusNode: focusNode,
      autofocusFallback: autofocusFallback,
      focusRadius: 16,
      focusInset: const EdgeInsets.fromLTRB(5, 12, 5, 36),
      builder: (context, hovered, pressed) {
        final layer = s.onSurface.withValues(alpha: pressed ? .10 : (hovered ? .08 : 0));
        return SizedBox(
          height: 80,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: 64,
              height: 32,
              decoration: BoxDecoration(
                color: active ? Color.alphaBlend(layer, s.secondaryContainer) : layer,
                borderRadius: BorderRadius.circular(22),
              ),
              child: Center(child: _NavIcon(item: item, active: active, color: active ? s.onSecondaryContainer : s.onSurfaceVariant, size: 24)),
            ),
            const SizedBox(height: 4),
            ownText(item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: active ? s.onSurface : s.onSurfaceVariant,
                    )),
          ]),
        );
      },
    );
  }
}

// ───────────────────────── Desktop window chrome ─────────────────────────

/// The window's bar: a strip to drag the window by and, on Windows and Linux, its buttons. A page
/// that places one itself (the shell, the players, the readers) owns its route's bar from then
/// on, shown or not (a player in full screen); every other page over the whole window gets
/// [WindowBarLayer]'s.
class WindowBar extends StatefulWidget {
  const WindowBar({super.key}) : _layer = false;
  const WindowBar._layer() : _layer = true;
  final bool _layer;

  @override
  State<WindowBar> createState() => _WindowBarState();
}

class _WindowBarState extends State<WindowBar> {
  Route<dynamic>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget._layer) return;
    _route = ModalRoute.of(context);
    WindowBarLayer._own(_route);
  }

  @override
  void dispose() {
    // (its page gone: let go of it; a page that only put its bar away, in full screen, keeps it)
    final route = _route;
    if (route != null && !route.isActive) WindowBarLayer._owners.remove(route);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        height: Layout.windowChrome(context),
        // (the window's own keys stay where the system has them)
        child: LeftToRight(child: Row(children: [
          const Expanded(child: DragToMoveArea(child: SizedBox.expand())),
          if (hasCustomWindowButtons) ...[
            ValueListenableBuilder<bool>(
              valueListenable: windowFullScreen,
              builder: (context, full, _) => _WinButton(
                icon: full ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
                onTap: DesktopWindowLayout.toggleFullScreen,
              ),
            ),
            _WinButton(icon: Icons.remove_rounded, onTap: () => windowManager.minimize()),
            _WinButton(
              icon: Icons.crop_square_rounded,
              onTap: DesktopWindowLayout.toggleMaximizeOrFullScreen,
            ),
            _WinButton(icon: Icons.close_rounded, danger: true, onTap: () => windowManager.close()),
          ],
        ])),
      );
}

/// Over the app's pages on Windows and Linux (never a Mac): the window's bar for the page on top when that page has
/// none of its own (2026-12-11, the user: "why do some pages not have a title bar": Sources,
/// Profiles and others pushed over the whole window had no way to move, shrink or close it).
/// Not in full screen, and not over a dialog's page that has its own.
class WindowBarLayer extends StatefulWidget {
  const WindowBarLayer({super.key, required this.child});
  final Widget child;

  /// On the app's navigator: the pages in it, the top one last (dialogs, sheets and menus left out).
  static final pages = _WindowPages();

  /// The pages that place their own [WindowBar].
  static final _owners = <Route<dynamic>>{};

  static void _own(Route<dynamic>? route) {
    if (route != null && _owners.add(route)) pages._changed();
  }

  @override
  State<WindowBarLayer> createState() => _WindowBarLayerState();
}

class _WindowPages extends NavigatorObserver with ChangeNotifier {
  final _list = <Route<dynamic>>[];

  Route<dynamic>? get top => _list.isEmpty ? null : _list.last;

  void _changed() => notifyListeners();

  void _add(Route<dynamic>? route) {
    if (route == null || route is PopupRoute) return;
    _list.add(route);
    notifyListeners();
  }

  void _drop(Route<dynamic>? route) {
    if (route == null) return;
    WindowBarLayer._owners.remove(route);
    if (_list.remove(route)) notifyListeners();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _add(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _drop(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _drop(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final at = oldRoute == null ? -1 : _list.indexOf(oldRoute);
    if (at >= 0 && newRoute != null && newRoute is! PopupRoute) {
      WindowBarLayer._owners.remove(oldRoute);
      _list[at] = newRoute;
      notifyListeners();
    } else {
      _drop(oldRoute);
      _add(newRoute);
    }
  }
}

class _WindowBarLayerState extends State<WindowBarLayer> {
  @override
  void initState() {
    super.initState();
    if (!hasCustomWindowButtons) return;
    WindowBarLayer.pages.addListener(_update);
    windowFullScreen.addListener(_update);
  }

  @override
  void dispose() {
    WindowBarLayer.pages.removeListener(_update);
    windowFullScreen.removeListener(_update);
    super.dispose();
  }

  // (the navigator tells of its pages while it builds: the bar follows once that frame is done)
  void _update() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    // (a Mac: its own title bar and traffic lights, as they were)
    if (!hasCustomWindowButtons) return widget.child;
    final top = WindowBarLayer.pages.top;
    final show = top != null && !WindowBarLayer._owners.contains(top) && !windowFullScreen.value;
    return Stack(fit: StackFit.expand, children: [
      widget.child,
      // (for the mouse: a remote's focus stays in the page's own route, and those pages had no
      // bar to reach before either)
      if (show) const Positioned(top: 0, left: 0, right: 0, child: ExcludeFocus(child: WindowBar._layer())),
    ]);
  }
}

class _WinButton extends StatelessWidget {
  const _WinButton({required this.icon, required this.onTap, this.danger = false});
  final IconData icon;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        builder: (context, hovered, _) => AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: 40,
          height: 32,
          color: hovered
              ? (danger ? const Color(0xFFE5383B) : VyseColors.ink.withValues(alpha: .08))
              : Colors.transparent,
          child: Icon(icon, size: 13, color: hovered ? (danger ? Colors.white : VyseColors.text) : Color.lerp(VyseColors.textDim, VyseColors.textFaint, .5)),
        ),
      );
}

// ───────────────────────── Placeholder for the pages we haven't built ─────────────────────────

class _PlaceholderPage extends StatelessWidget {
  const _PlaceholderPage({required this.item});
  final NavItem item;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsetsDirectional.only(start: Layout.isPhone(context) ? 0 : Layout.railCollapsed),
        child: Center(
          child: FadeSlideIn(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              _NavIcon(item: item, active: true, color: VyseColors.textDim, size: 40),
              const SizedBox(height: 18),
              ownText(item.label, style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: tracking(-.6))),
              const SizedBox(height: 6),
              Text(tr('Coming soon.'), style: TextStyle(color: VyseColors.textDim)),
            ]),
          ),
        ),
      );
}
