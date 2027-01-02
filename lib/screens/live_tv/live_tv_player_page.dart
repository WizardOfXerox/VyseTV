import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../core/theme.dart';
import '../../data/cast/cast_client.dart';
import '../../data/cast/cast_models.dart';
import '../../data/live_tv/live_guide.dart' show guideTime;
import '../../data/discord/discord_status.dart';
import '../../data/lan_sync/lan_bubble_sync.dart';
import '../../data/lan_sync/lan_handoff.dart';
import '../../data/lan_sync/lan_handoff_router.dart';
import '../../data/lan_sync/lan_sync_models.dart';
import '../../data/playback/audio_focus.dart';
import '../../data/playback/player_engine.dart';
import '../../data/live_tv/live_tv.dart';
import '../../data/live_tv/live_dvr.dart';
import '../../data/live_tv/live_favorites.dart';
import 'multiview_page.dart';
import '../../data/party/party_live.dart';
import '../../data/party/rooms.dart';
import '../../data/party/watch_party.dart';
import '../../models/iptv/iptv_models.dart';
import '../../mpv/mpv.dart';
import '../../data/app_settings.dart';
import '../../dpad/dpad_picture.dart';
import '../../dpad/dpad_traversal.dart';
import '../../dpad/input_mode_tracker.dart';
import '../../widgets/audiobook_widgets.dart' show SeekBar;
import '../../widgets/common.dart';
import '../../widgets/section_chrome.dart';
import '../player/lan_handoff_sheet.dart' show showLanSwitchDeviceDialog;
import '../player/picture_shape.dart';
import '../player/picture_shape_button.dart';
import '../player/volume_slider.dart';
import '../party/rooms_view.dart' show openRoom;
import '../shell/shell.dart' show WindowBar;
import '../../core/look.dart';

Future<void> openLivePlayer(BuildContext context, List<LiveItem> items, int index) {
  final tab = Navigator.of(context); // the room opens here, beside the rail
  return Navigator.of(context, rootNavigator: true).push(PageRouteBuilder(
      transitionDuration: const Duration(milliseconds: 420),
      reverseTransitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (_, _, _) => LiveTvPlayerPage(items: items, index: index, tab: tab),
      transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
    ));
}

/// Full-screen video. Controls fade after a few idle seconds. Space plays / pauses, ↑ ↓ change
/// channel, F toggles full screen, M mutes, C shows the channel list, Esc leaves.
///
/// With a D-pad it has the film player's two states (see DpadPicture). The picture in charge:
/// Up and Down change channel as always (and a remote's channel keys do too), OK brings the
/// controls up. The controls shown: arrows move between them, Back hides them, Back again
/// leaves. The channel list opens in place and keeps the arrows while it is open.
class LiveTvPlayerPage extends StatefulWidget {
  const LiveTvPlayerPage({
    super.key,
    required this.items,
    required this.index,
    this.tab,
    this.initialPosition,
    this.startPaused = false,
  });
  final List<LiveItem> items;
  final int index;
  final NavigatorState? tab;
  final Duration? initialPosition;
  final bool startPaused;

  @override
  State<LiveTvPlayerPage> createState() => _LiveTvPlayerPageState();
}

class _LiveTvPlayerPageState extends State<LiveTvPlayerPage> with WidgetsBindingObserver {
  /// Android stopped the app (Home, the TV going to sleep): the channel stops playing, as a
  /// film does. (Not in picture-in-picture, where the app is only paused.)
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.paused || defaultTargetPlatform != TargetPlatform.android) return;
    if (Pip.active.value || !_playing) return;
    unawaited(_player.pause());
  }

  // On an Android TV: Media3 unless Settings says mpv (PlayerEngine). A channel it can't play
  // is handed to mpv by its plugin.
  late final _player = Player(useExoPlayer: PlayerEngine.forFullScreen);
  final _subs = <StreamSubscription<Object?>>[];
  final _position = ValueNotifier(Duration.zero);
  final _duration = ValueNotifier(Duration.zero);

  late int _index = widget.index;
  bool _playing = false;
  bool _buffering = true;
  bool _chrome = true;
  bool _list = false;
  bool _fullscreen = false;
  bool _sharing = false;
  double _volume = 100;
  double _lastVolume = 100;
  String? _error;
  Future<List<EpgEntry>>? _epg;
  Timer? _hide;

  // ── reconnecting by itself (a tester's ask, 2026-12-10: a live channel that stopped, froze or
  // dropped stayed so until it was picked again) ──
  bool _userPaused = false; // paused on purpose: a stop is not a drop
  int _reconnects = 0; // tries in a row since it last played a while
  bool _reconnecting = false;
  Timer? _watchdog;
  Timer? _settled; // it has played long enough since a try: the count starts again
  DateTime _movedAt = DateTime.now(); // when the picture last moved on
  bool _movedSinceOpen = false;
  static const _tries = 6;

  LiveItem get _item => widget.items[_index];

  // The picture's shape (the button beside the controls; the film player's Aspect ratio): Fit,
  // Fill or Stretch as last picked on this device, a fixed shape until the player closes.
  PictureShape _shape = rememberedPictureShape();
  final _videoBox = GlobalKey();

  Size? get _box => (_videoBox.currentContext?.findRenderObject() as RenderBox?)?.size;

  void _nextShape() {
    final s = nextPictureShape(_shape);
    keepPictureShape(s);
    setState(() => _shape = s);
    unawaited(applyPictureShape(_player, s, _box));
    _poke();
  }

  late final _picture = DpadPicture(
    debugLabel: 'live player',
    // Up and Down are the picture's own (they change channel), and for something that is
    // not live so are Left and Right (they seek)
    ownsKey: (key) => key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown || !_item.live,
    onChanged: () {
      if (mounted) setState(() {});
    },
    onKeyOnControls: () {
      if (mounted && _chrome) _poke();
    },
  );
  final _listRegion = DpadRegionNode(debugLabel: 'channels');

  /// OK (and for a live channel Left or Right) on the picture: the controls come up and,
  /// with a D-pad, focus goes onto them, Play first, or into the channel list if it is open.
  void _enterControls() {
    _poke();
    _picture.toControls(shown: () => mounted && _chrome);
  }

  void _seekBy(int seconds) {
    final to = _position.value + Duration(seconds: seconds);
    _player.seek(to < Duration.zero ? Duration.zero : to);
    _poke();
  }

  /// Back by key. One thing per press. With a D-pad: close the channel list if it is open,
  /// else hide the controls and return to the picture; otherwise what Back always did.
  void _backKey() {
    if (_list && DpadPicture.dpad) return setState(() => _list = false);
    if (_chrome && _picture.backToPicture(shown: _error == null && !_buffering && !_reconnecting)) {
      _hide?.cancel();
      setState(() {
        _chrome = false;
        _list = false;
      });
      return;
    }
    _back();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Settings > Appearance, on a phone or tablet: sideways from the start (off: as it's held)
    if (_turnable && AppSettings.playSideways.value) {
      _turned = true;
      unawaited(SystemChrome.setPreferredOrientations(const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]));
    }
    _subs
      ..add(_player.streams.playing.listen((v) {
        setState(() => _playing = v);
        _discord();
        _publishLanPresence();
      }))
      ..add(_player.streams.buffering.listen((v) => setState(() => _buffering = v)))
      ..add(_player.streams.completed.listen((done) {
        // a live channel doesn't end: one that says it has, dropped
        if (done && _item.live && !_userPaused) unawaited(_reconnect());
      }))
      ..add(_player.streams.position.listen((p) {
        if (p != _position.value) _moved();
        // per-frame updates would rebuild the seek bar 60 times a second
        if ((p - _position.value).abs() >= const Duration(milliseconds: 200)) _position.value = p;
        // (a film from a portal has a bar on Discord too: where it is, now and then, for seeks)
        if (!_item.live && DateTime.now().difference(_toldDiscord) > const Duration(seconds: 10)) _discord();
        if (!_item.live && DateTime.now().difference(_lastLanPublish) > const Duration(seconds: 5)) {
          _publishLanPresence();
        }
      }))
      ..add(_player.streams.duration.listen((d) => _duration.value = d))
      ..add(_player.streams.error.listen((e) {
        // a live channel tries again by itself, a few times, before it says it isn't playing
        if (_item.live && !_userPaused && _reconnects < _tries) {
          unawaited(_reconnect());
          return;
        }
        setState(() => _error = e.message);
      }));
    _watchdog = Timer.periodic(const Duration(seconds: 2), (_) => _checkLive());
    LiveFavorites.load();
    LanHandoffRouter.registerFullscreenPlayerCloser(_closeForHandoff);
    LanHandoffService.instance.attachActivePlayer(_handoffDelegate);
    // After the first frame: claiming focus updates the shell's mini player.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _open(initialSeek: widget.initialPosition, play: !widget.startPaused);
    });
    _picture.attach();
    _poke();
  }

  // ── turning the screen (a phone or a tablet in the hand), as the film player does ──

  bool _turned = false;

  bool get _turnable => (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS) && !PlatformDetector.isTV();

  /// The screen turns the other way and stays so while the channel is open, even with the
  /// phone's rotation lock on.
  void _turn() {
    final size = MediaQuery.sizeOf(context);
    _turned = true;
    unawaited(SystemChrome.setPreferredOrientations(
      size.width > size.height ? const [DeviceOrientation.portraitUp] : const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
    ));
    _poke();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _hide?.cancel();
    _watchdog?.cancel();
    _settled?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    // the phone follows its own rotation setting again
    if (_turned) unawaited(SystemChrome.setPreferredOrientations(const []));
    if (_fullscreen && isDesktopNative) windowManager.setFullScreen(false);
    AudioFocus.release(this);
    DiscordStatus.channel.hide(this);
    _picture.dispose();
    _listRegion.dispose();
    _player.dispose();
    LanHandoffRouter.unregisterFullscreenPlayerCloser(_closeForHandoff);
    LanHandoffService.instance.detachActivePlayer(_handoffDelegate);
    _position.dispose();
    _duration.dispose();
    super.dispose();
  }

  /// When this channel was tuned in, and when Discord was last told (data/discord).
  DateTime _tunedAt = DateTime.now();
  DateTime _toldDiscord = DateTime.fromMillisecondsSinceEpoch(0);

  /// Your Discord status, on a computer: the channel, and how long it has been on.
  void _discord() {
    if (!DiscordStatus.here || !mounted) return;
    _toldDiscord = DateTime.now();
    final it = _item;
    DiscordStatus.channel.show(
      this,
      NowChannel(
        name: it.title,
        logo: discordImage(it.logo),
        live: it.live,
        paused: !_playing && !_buffering,
        since: _tunedAt,
        position: _position.value,
        duration: _duration.value,
        at: _toldDiscord,
      ),
    );
  }

  /// Everyone in your room watches this channel through one connection, on the relay. This player
  /// lets go of it first: most providers allow one at a time, and some take a while to free the
  /// slot, so the relay keeps trying for about half a minute. If it can't get in, this device
  /// opens the channel and sends it to the relay instead.
  Future<void> _share() async {
    if (_sharing) return;
    setState(() => _sharing = true);
    final nav = Navigator.of(context);
    final item = _item;
    showToast(context, Text(tr('Freeing the channel for your room. This can take up to a minute.'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.groups_rounded);
    try {
      await _player.stop();
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      await PartyLive.host(
        url: item.url,
        title: item.title,
        logo: item.logo,
        onUploading: () {
          if (!mounted) return;
          showToast(context, Text(tr("Our server couldn't open this channel. Sending it from your device instead."), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.upload_rounded);
        },
      );
    } on LiveShareError catch (e) {
      if (!mounted) return;
      setState(() => _sharing = false);
      showToast(context, ownText(e.message, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
      unawaited(_open());
      return;
    }
    if (!mounted) return; // they left while it opened: the room has it anyway
    nav.pop();
    await openRoom(widget.tab ?? nav, theater: true);
  }

  DateTime _lastLanPublish = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> _closeForHandoff() async {
    if (!mounted) return;
    await Navigator.of(context).maybePop();
  }

  late final _handoffDelegate = HandoffPlayerDelegate(
    capturePayload: _buildLanPayload,
    pauseOrYield: () async {
      await _player.pause();
    },
    applyCommand: (cmd) async {
      switch (cmd.type) {
        case LanRemoteCommandType.togglePause:
          _toggle();
        case LanRemoteCommandType.play:
          if (!_playing) _toggle();
        case LanRemoteCommandType.pause:
          if (_playing) _toggle();
        case LanRemoteCommandType.seekByMs:
          if (!_item.live) _seekBy(((cmd.numValue ?? 0) / 1000).round());
        case LanRemoteCommandType.seekToMs:
          if (!_item.live) {
            final to = Duration(milliseconds: (cmd.numValue ?? 0).round());
            await _player.seek(to < Duration.zero ? Duration.zero : to);
          }
        case LanRemoteCommandType.setSubDelay:
        case LanRemoteCommandType.setRate:
          break;
        case LanRemoteCommandType.nextEpisode:
          if (widget.items.length > 1) _zap(1);
        case LanRemoteCommandType.previousEpisode:
          if (widget.items.length > 1) _zap(-1);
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
        kind: 'live_tv',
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
    final it = _item;
    final id = LanBubbleSync.instance.identity.value;
    final total = widget.items.length;
    final start = (_index - 25).clamp(0, total);
    final end = (start + 60).clamp(0, total);
    final slice = widget.items.sublist(start, end);
    final relIndex = (_index - start).clamp(0, slice.isEmpty ? 0 : slice.length - 1);
    return HandoffPayload(
      id: 'live_tv:${it.favoriteKey ?? it.url}',
      kind: 'live_tv',
      profileId: LanBubbleSync.instance.currentProfileId,
      fromDeviceId: id.deviceId,
      fromDeviceName: id.deviceName,
      title: it.title,
      subtitle: it.subtitle ?? (it.live ? 'Live TV' : ''),
      positionMs: it.live ? 0 : _position.value.inMilliseconds,
      durationMs: it.live ? 0 : _duration.value.inMilliseconds,
      playing: _playing,
      directStreamUrl: HandoffPayload.sanitizeDirectUrl(it.url),
      source: {
        'index': relIndex,
        'items': [
          for (final x in slice)
            {
              'title': x.title,
              'url': x.url,
              if (x.subtitle != null) 'subtitle': x.subtitle,
              if (x.logo != null) 'logo': x.logo,
              'live': x.live,
              if (x.favoriteKey != null) 'favoriteKey': x.favoriteKey,
            },
        ],
      },
      sentAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  void _publishLanPresence() {
    if (!mounted || !LanBubbleSync.instance.isRunning) return;
    _lastLanPublish = DateTime.now();
    unawaited(_buildLanPayload().then((p) {
      if (mounted) LanHandoffService.instance.publishLocalPlayback(p);
    }));
  }

  Future<void> _open({Duration? initialSeek, bool play = true}) async {
    AudioFocus.claim(this, _pausedElsewhere);
    _userPaused = !play;
    _movedAt = DateTime.now();
    _movedSinceOpen = false;
    setState(() {
      _error = null;
      _buffering = true;
      _epg = _item.epg?.call();
    });
    _tunedAt = DateTime.now();
    LiveFavorites.recordRecent(FavoriteChannel(
      key: _item.favoriteKey ?? 'recent|${_item.url}',
      title: _item.title,
      url: _item.url,
      logo: _item.logo,
      from: _item.subtitle,
    ));
    _discord();
    _publishLanPresence();
    try {
      // (Media3 introduces itself to the provider the way mpv does, so a line that plays on one
      // plays on the other. An LG TV's player too: it cannot be told what to call itself, so
      // the channel is asked for through the relay on this device, which says it for it.)
      final asMpv = _player.playerType == 'exoplayer' || _player.playerType == 'webos' || _player.playerType == 'tizen';
      final start = !_item.live && initialSeek != null && initialSeek > Duration.zero ? initialSeek : null;
      await _player.open(
        Media(_item.url, headers: asMpv ? const {'User-Agent': 'libmpv'} : null, start: start),
        play: play,
      );
      // (said again for each channel: a new file is a new picture to the engines)
      if (mounted) unawaited(applyPictureShape(_player, _shape, _box));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  void _zap(int dir) {
    if (widget.items.length < 2) return;
    _index = (_index + dir) % widget.items.length;
    _reconnects = 0;
    _reconnecting = false;
    _open();
    _poke();
  }

  void _toggle() {
    if (!_playing) AudioFocus.claim(this, _pausedElsewhere);
    _userPaused = _playing;
    if (!_userPaused) _movedAt = DateTime.now(); // (a resumed channel has its time to get going)
    _player.playOrPause();
    _poke();
  }

  /// Something else started playing: this stops, on purpose.
  void _pausedElsewhere() {
    _userPaused = true;
    _player.pause();
  }

  /// The picture moved on: it is playing.
  void _moved() {
    _movedAt = DateTime.now();
    _movedSinceOpen = true;
    if (_reconnects > 0 && !(_settled?.isActive ?? false)) {
      _settled = Timer(const Duration(seconds: 20), () {
        _reconnects = 0;
        if (mounted) setState(() {});
      });
    }
    if (_reconnecting || _error != null) {
      setState(() {
        _reconnecting = false;
        _error = null;
      });
    }
  }

  /// Every two seconds, for a live channel that should be playing: one whose picture hasn't
  /// moved on for a while (loading that never ends, a frozen picture, a stop it didn't ask
  /// for) is opened again.
  void _checkLive() {
    if (!mounted || !_item.live || _userPaused || _reconnecting || _error != null) return;
    // (a channel just tuned in has longer to get going than one that was playing)
    final allowed = _movedSinceOpen ? const Duration(seconds: 12) : const Duration(seconds: 25);
    if (DateTime.now().difference(_movedAt) > allowed) unawaited(_reconnect());
  }

  /// Opens the channel again, after a wait that grows with each try (2, 4, 8, 16 seconds...);
  /// after [_tries] in a row, it says it isn't playing (Retry, Next channel).
  Future<void> _reconnect() async {
    if (!mounted || _reconnecting) return;
    _settled?.cancel();
    if (_reconnects >= _tries) {
      setState(() => _error ??= tr("The channel stopped and didn't come back"));
      return;
    }
    _reconnects++;
    setState(() => _reconnecting = true);
    final index = _index;
    await Future<void>.delayed(Duration(seconds: math.min(2 << (_reconnects - 1), 20)));
    if (!mounted || index != _index || !_reconnecting) return;
    await _open();
    if (mounted) setState(() => _reconnecting = false);
    _movedAt = DateTime.now();
  }

  void _setVolume(double v) {
    setState(() => _volume = v.clamp(0.0, volumeTopOf(_player)));
    _player.setVolume(_volume);
  }

  void _mute() {
    if (_volume > 0) {
      _lastVolume = _volume;
      _setVolume(0);
    } else {
      _setVolume(_lastVolume == 0 ? 100 : _lastVolume);
    }
  }

  Future<void> _toggleFullscreen() async {
    if (!isDesktopNative) return;
    _fullscreen = !_fullscreen;
    await windowManager.setFullScreen(_fullscreen);
    if (mounted) setState(() {});
  }

  void _back() {
    if (_fullscreen) {
      _toggleFullscreen();
    } else {
      Navigator.of(context).maybePop();
    }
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

  Offset? _lastHoverPos;
  static const double _hoverWakeDistance = 32.0;
  static const double _hoverKeepDistance = 4.0;

  void _onPointerHover(PointerHoverEvent e) {
    final prev = _lastHoverPos;
    if (prev == null) {
      _lastHoverPos = e.position;
      return;
    }
    final dist = (e.position - prev).distance;
    if (!_chrome) {
      if (dist < _hoverWakeDistance) return;
      _lastHoverPos = e.position;
      _poke();
    } else if (dist >= _hoverKeepDistance) {
      _lastHoverPos = e.position;
      _poke();
    }
  }

  /// Shows the controls and restarts the idle timer. The channel list goes with the rest of
  /// the controls (it used to stay up until it was closed by hand), a little later while it is
  /// open, since it is being read; moving in it or scrolling it keeps it up.
  void _poke() {
    _hide?.cancel();
    if (!_chrome) setState(() => _chrome = true);
    _hide = Timer(Duration(seconds: _list ? 8 : 3), () {
      if (mounted && _playing) {
        setState(() {
          _chrome = false;
          _list = false;
        });
        _picture.toPicture(); // a control that is no longer shown must not keep focus
      }
    });
  }

  void _toggleList() {
    setState(() => _list = !_list);
    _poke();
  }

  @override
  Widget build(BuildContext context) {
    final phone = PlatformDetector.isMobile(context) && Layout.isPhone(context);
    final top = _fullscreen ? 0.0 : Layout.windowChrome(context);
    final seek = AppSettings.seekSeconds.value;
    // the channel list opened or closed since the last build: focus follows it
    _picture.menuIs(_list ? _listRegion : null, returned: _poke);
    return CallbackShortcuts(
      bindings: {
        // Back: Escape, a remote's Back, a controller's B. Held, it is still one Back.
        const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false): _backKey,
        const SingleActivator(LogicalKeyboardKey.goBack, includeRepeats: false): _backKey,
        const SingleActivator(LogicalKeyboardKey.browserBack, includeRepeats: false): _backKey,
        const SingleActivator(LogicalKeyboardKey.gameButtonB, includeRepeats: false): _backKey,
        const SingleActivator(LogicalKeyboardKey.space): _toggle,
        const SingleActivator(LogicalKeyboardKey.keyF): _toggleFullscreen,
        const SingleActivator(LogicalKeyboardKey.keyM): _mute,
        const SingleActivator(LogicalKeyboardKey.keyC): _toggleList,
        // a remote's own keys, wherever focus is
        const SingleActivator(LogicalKeyboardKey.channelUp, includeRepeats: false): () => _zap(1),
        const SingleActivator(LogicalKeyboardKey.channelDown, includeRepeats: false): () => _zap(-1),
        const SingleActivator(LogicalKeyboardKey.mediaTrackPrevious, includeRepeats: false): () => _zap(-1),
        const SingleActivator(LogicalKeyboardKey.mediaTrackNext, includeRepeats: false): () => _zap(1),
        const SingleActivator(LogicalKeyboardKey.mediaPlayPause, includeRepeats: false): _toggle,
        const SingleActivator(LogicalKeyboardKey.mediaPlay, includeRepeats: false): () {
          if (!_playing) _toggle();
        },
        const SingleActivator(LogicalKeyboardKey.mediaPause, includeRepeats: false): () {
          if (_playing) _toggle();
        },
        // With focus on the picture (the controls hidden, or a mouse in charge) Up and Down
        // change channel, as always. With focus on a control they move between controls.
        if (_picture.onPicture) ...{
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => _zap(-1),
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => _zap(1),
          if (_item.live) ...{
            const SingleActivator(LogicalKeyboardKey.arrowLeft, includeRepeats: false): _enterControls,
            const SingleActivator(LogicalKeyboardKey.arrowRight, includeRepeats: false): _enterControls,
          } else ...{
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _seekBy(-seek),
            const SingleActivator(LogicalKeyboardKey.arrowRight): () => _seekBy(seek),
          },
          const SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false): _enterControls,
          const SingleActivator(LogicalKeyboardKey.numpadEnter, includeRepeats: false): _enterControls,
          const SingleActivator(LogicalKeyboardKey.select, includeRepeats: false): _enterControls,
          const SingleActivator(LogicalKeyboardKey.gameButtonA, includeRepeats: false): _enterControls,
        },
      },
      child: Focus(
        focusNode: _picture.node,
        autofocus: true,
        child: Scaffold(
          // Transparent: the video is a native surface *behind* Flutter (the player).
          backgroundColor: Colors.transparent,
          body: MouseRegion(
            cursor: _chrome ? MouseCursor.defer : SystemMouseCursors.none,
            onHover: _onPointerHover,
            onExit: (_) => _lastHoverPos = null,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              // (a click brings the controls up or puts them away, as in the film player; a double
              // click is full screen)
              onTap: () {
                if (!PlatformDetector.isMobile(context) && !PlatformDetector.isTV()) {
                  if (_isDoubleTap()) {
                    _toggle();
                    _toggleFullscreen();
                    _poke();
                  } else {
                    _toggle();
                  }
                } else if (_isDoubleTap()) {
                  _toggleFullscreen();
                } else if (_chrome) {
                  setState(() {
                    _chrome = false;
                    _list = false;
                  });
                } else {
                  _poke();
                }
              },
              child: Stack(children: [
                Positioned.fill(child: KeyedSubtree(key: _videoBox, child: VyseVideo(player: _player))),
                if ((_buffering || _reconnecting) && _error == null)
                  Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      SizedBox.square(dimension: 36, child: CircularProgressIndicator(strokeWidth: 2.6, color: VyseColors.accent)),
                      if (_reconnecting) ...[
                        const SizedBox(height: 14),
                        ownText(
                          _reconnects > 1 ? tr('Reconnecting… (try {reconnects} of {tries})', {'reconnects': _reconnects, 'tries': _tries}) : tr('Reconnecting…'),
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white, shadows: [Shadow(blurRadius: 8)]),
                        ),
                      ],
                    ]),
                  ),
                if (_error != null) Center(child: _errorCard()),
                // Top: back, title, LIVE.
                _fade(
                  Align(
                    alignment: Alignment.topCenter,
                    child: Container(
                      padding: EdgeInsets.fromLTRB(phone ? 12 : 24, top + 12, phone ? 12 : 24, 40),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0xCC000000), Color(0x00000000)],
                        ),
                      ),
                      child: DpadRail(onEdge: _picture.toWindowBar, child: Row(children: [
                        GlassIconButton(icon: Icons.arrow_back_rounded, label: tr('Back (Esc)'), size: 40, onTap: _back),
                        const SizedBox(width: 14),
                        if (_item.logo != null && _item.logo!.isNotEmpty) ...[
                          SizedBox(width: 44, height: 32, child: NetImage(url: _item.logo, fit: BoxFit.contain, fallback: Icons.live_tv_rounded, decodeWidth: NetImage.decodeWidthFor(context, 44))),
                          const SizedBox(width: 12),
                        ],
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                            ownText(_item.title,
                                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                            if (_item.subtitle != null)
                              ownText(_item.subtitle!,
                                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: VyseDark.textDim)),
                          ]),
                        ),
                        if (_item.live) const _LiveBadge(),
                        // Its star, for a channel from a portal, a playlist or the Favorites list.
                        // (Only a portal's had one, and only in the portal's own list.)
                        if (_item.favoriteKey case final key?) ...[
                          const SizedBox(width: 10),
                          ValueListenableBuilder<Set<String>>(
                            valueListenable: LiveFavorites.ids,
                            builder: (context, ids, _) {
                              final on = ids.contains(key);
                              return GlassIconButton(
                                icon: on ? Icons.star_rounded : Icons.star_border_rounded,
                                label: on ? tr('Remove from favorites') : tr('Add to favorites'),
                                size: 40,
                                onTap: () => LiveFavorites.toggleChannel(FavoriteChannel(key: key, title: _item.title, url: _item.url, logo: _item.logo, from: _item.subtitle)),
                              );
                            },
                          ),
                        ],
                        if (_item.live) ...[
                          const SizedBox(width: 10),
                          ValueListenableBuilder<List<DvrSession>>(
                            valueListenable: LiveDvrManager.instance.sessions,
                            builder: (_, _, _) {
                              final active = LiveDvrManager.instance.activeFor(_item.url);
                              final rec = active != null;
                              return GlassIconButton(
                                icon: rec ? Icons.stop_circle_rounded : Icons.fiber_manual_record_rounded,
                                label: rec ? tr('Stop recording') : tr('Record live stream'),
                                size: 40,
                                onTap: () {
                                  if (rec) {
                                    LiveDvrManager.instance.stopRecording(active.id);
                                    showToast(context, Text(tr('Recording stopped')), icon: Icons.stop_circle_rounded);
                                  } else {
                                    unawaited(LiveDvrManager.instance.startRecording(
                                      channelName: _item.title,
                                      url: _item.url,
                                    ));
                                    showToast(context, Text(tr('Recording started')), icon: Icons.fiber_manual_record_rounded);
                                  }
                                },
                              );
                            },
                          ),
                        ],
                        if (_item.live && widget.items.length > 1) ...[
                          const SizedBox(width: 10),
                          GlassIconButton(
                            icon: Icons.grid_view_rounded,
                            label: tr('Multiview'),
                            size: 40,
                            onTap: () => unawaited(openMultiview(context, widget.items, initialIndex: _index)),
                          ),
                        ],
                        if (_item.live && Rooms.mine.value != null && WatchParty.canControl) ...[
                          const SizedBox(width: 10),
                          _sharing
                              ? const SizedBox.square(dimension: 40, child: Padding(padding: EdgeInsets.all(10), child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white)))
                              : GlassIconButton(icon: Icons.groups_rounded, label: tr('Watch with my room'), size: 40, onTap: _share),
                        ],
                        if (_turnable) ...[
                          const SizedBox(width: 10),
                          Builder(builder: (context) {
                            final sideways = MediaQuery.sizeOf(context).width > MediaQuery.sizeOf(context).height;
                            return GlassIconButton(
                              icon: sideways ? Icons.stay_current_portrait_rounded : Icons.screen_rotation_rounded,
                              label: sideways ? tr('Turn upright') : tr('Turn sideways'),
                              size: 40,
                              onTap: _turn,
                            );
                          }),
                        ],
                        const SizedBox(width: 10),
                        ValueListenableBuilder<CastDevice?>(
                          valueListenable: CastController.instance.activeDevice,
                          builder: (_, castDev, _) => GlassIconButton(
                            icon: castDev != null ? Icons.cast_connected_rounded : Icons.cast_rounded,
                            label: castDev != null ? 'Casting to ${castDev.name}' : 'Switch device / Cast',
                            size: 40,
                            onTap: () => unawaited(
                              showLanSwitchDeviceDialog(
                                context,
                                capturePayload: _buildLanPayload,
                                captureCastMedia: () async => CastMediaItem(
                                  title: _item.title,
                                  subtitle: _item.subtitle ?? '',
                                  streamUrl: _item.url,
                                  posterUrl: _item.logo,
                                  isLive: _item.live,
                                  position: _item.live ? Duration.zero : _position.value,
                                ),
                                onCastStarted: () {
                                  if (mounted) unawaited(_player.pause());
                                },
                              ),
                            ),
                          ),
                        ),
                        if (widget.items.length > 1) ...[
                          const SizedBox(width: 10),
                          GlassIconButton(
                            icon: Icons.list_rounded,
                            label: tr('Channels (C)'),
                            size: 40,
                            onTap: _toggleList,
                          ),
                        ],
                      ])),
                    ),
                  ),
                ),
                // Bottom: EPG / seek, transport, volume, fullscreen.
                _fade(
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: Container(
                      padding: EdgeInsets.fromLTRB(phone ? 12 : 24, 50, phone ? 12 : 24, 18 + MediaQuery.paddingOf(context).bottom),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [Color(0xE6000000), Color(0x00000000)],
                        ),
                      ),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        if (_item.live && _epg != null) _EpgStrip(future: _epg!),
                        ValueListenableBuilder<Duration>(
                          valueListenable: _duration,
                          builder: (_, d, _) {
                            final canSeek = !_item.live || d > const Duration(seconds: 30);
                            if (!canSeek) return const SizedBox.shrink();
                            return SeekBar(position: _position, duration: _duration, onSeek: _player.seek);
                          },
                        ),
                        const SizedBox(height: 6),
                        LeftToRight(child: Row(children: [
                          if (widget.items.length > 1)
                            IconButton(tooltip: tr('Previous channel (↑)'), onPressed: () => _zap(-1), icon: const Icon(Icons.skip_previous_rounded)),
                          ValueListenableBuilder<Duration>(
                            valueListenable: _duration,
                            builder: (_, d, _) => (!_item.live || d > const Duration(seconds: 30))
                                ? IconButton(tooltip: tr('Back 10s'), onPressed: () => _seekBy(-10), icon: const Icon(Icons.replay_10_rounded))
                                : const SizedBox.shrink(),
                          ),
                          // with a D-pad, the controls start here when they come up
                          DpadStart(
                            child: IconButton(
                              tooltip: _playing ? tr('Pause') : tr('Play'),
                              iconSize: 34,
                              onPressed: _toggle,
                              icon: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                            ),
                          ),
                          ValueListenableBuilder<Duration>(
                            valueListenable: _duration,
                            builder: (_, d, _) => (!_item.live || d > const Duration(seconds: 30))
                                ? IconButton(tooltip: tr('Forward 10s'), onPressed: () => _seekBy(10), icon: const Icon(Icons.forward_10_rounded))
                                : const SizedBox.shrink(),
                          ),
                          if (widget.items.length > 1)
                            IconButton(tooltip: tr('Next channel (↓)'), onPressed: () => _zap(1), icon: const Icon(Icons.skip_next_rounded)),
                          const SizedBox(width: 8),
                          // (on a TV the remote sets the volume)
                          if (playersHaveVolume)
                          IconButton(
                            tooltip: tr('Mute (M)'),
                            onPressed: _mute,
                            icon: Icon(
                              _volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                              color: volumeBoosted(_volume) ? VyseColors.accent : null, // (boosted)
                            ),
                          ),
                          if (!phone && playersHaveVolume)
                            SizedBox(
                              width: 120,
                              child: SliderTheme(
                                data: SliderThemeData(
                                  trackHeight: 3,
                                  activeTrackColor: Colors.white,
                                  inactiveTrackColor: Colors.white.withValues(alpha: .2),
                                  thumbColor: Colors.white,
                                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                                ),
                                // a mouse's slider; a D-pad passes it over (Mute is beside it)
                                child: ExcludeFocus(
                                  excluding: InputModeTracker.isKeyboardMode(context),
                                  child: VolumeSlider(volume: _volume, max: volumeTopOf(_player), onChanged: _setVolume),
                                ),
                              ),
                            ),
                          const Spacer(),
                          PictureShapeButton(shape: _shape, onTap: _nextShape),
                          const SizedBox(width: 8),
                          if (isDesktopNative)
                            IconButton(
                              tooltip: tr('Full screen (F)'),
                              onPressed: _toggleFullscreen,
                              icon: Icon(_fullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded),
                            ),
                        ])),
                      ]),
                    ),
                  ),
                ),
                // Channel list for zapping.
                AnimatedPositionedDirectional(
                  duration: const Duration(milliseconds: 320),
                  curve: Curves.easeOutCubic,
                  top: top + 70,
                  bottom: 110,
                  end: _list ? 16 : -360,
                  width: phone ? 280 : 340,
                  // shut to focus while it is off screen; a region while it is open
                  // (moving or scrolling in it keeps it, and the controls, up)
                  child: Listener(
                    onPointerSignal: (_) => _poke(),
                    onPointerDown: (_) => _poke(),
                    child: Focus(
                      canRequestFocus: false,
                      skipTraversal: true,
                      onKeyEvent: (_, _) {
                        if (_list) _poke();
                        return KeyEventResult.ignored;
                      },
                      child: ExcludeFocus(excluding: !_list, child: DpadRegion(node: _listRegion, child: _channelList())),
                    ),
                  ),
                ),
                if (isDesktopNative && !_fullscreen)
                  Positioned(top: 0, left: 0, right: 0, child: DpadRegion(node: _picture.windowBar, child: const WindowBar())),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _fade(Widget child) => IgnorePointer(
        ignoring: !_chrome,
        // hidden controls are shut to focus as well as to the pointer
        child: ExcludeFocus(
          excluding: !_chrome,
          child: AnimatedOpacity(opacity: _chrome ? 1 : 0, duration: Duration(milliseconds: _chrome ? 110 : 280), child: RepaintBoundary(child: child)),
        ),
      );

  Widget _errorCard() => Glass(
        radius: 18,
        opacity: .8,
        padding: const EdgeInsets.all(22),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.signal_wifi_connected_no_internet_4_rounded, size: 32, color: VyseColors.alert),
          const SizedBox(height: 10),
          Text(tr("This stream isn't playing"), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(tr('The source may be offline or busy.'), style: const TextStyle(fontSize: 12.5, color: VyseDark.textDim)),
          const SizedBox(height: 14),
          Row(mainAxisSize: MainAxisSize.min, children: [
            TextButton(onPressed: _open, child: Text(tr('Retry'))),
            if (widget.items.length > 1) TextButton(onPressed: () => _zap(1), child: Text(tr('Next channel'))),
          ]),
        ]),
      );

  Widget _channelList() => Glass(
        radius: 18,
        opacity: .82,
        child: ListView.builder(
          padding: const EdgeInsets.all(8),
          itemCount: widget.items.length,
          itemBuilder: (context, i) {
            final it = widget.items[i];
            final current = i == _index;
            return Pressable(
              autofocus: current, // with a D-pad the list opens on the channel that is on
              onTap: () {
                _index = i;
                _open();
              },
              builder: (context, hovered, _) => Container(
                height: 52,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: Look.box(
                  borderRadius: BorderRadius.circular(14),
                  color: current ? VyseColors.accent.withValues(alpha: .16) : Colors.white.withValues(alpha: hovered ? .07 : 0),
                ),
                child: Row(children: [
                  SizedBox(width: 40, height: 28, child: NetImage(url: it.logo, fit: BoxFit.contain, fallback: Icons.live_tv_rounded, decodeWidth: NetImage.decodeWidthFor(context, 40))),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ownText(it.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: current ? FontWeight.w700 : FontWeight.w500,
                          color: current ? VyseColors.accent : VyseDark.text,
                        )),
                  ),
                ]),
              ),
            );
          },
        ),
      );
}

class _LiveBadge extends StatelessWidget {
  const _LiveBadge();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: const Color(0xFFE5383B), borderRadius: BorderRadius.circular(5)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.circle, size: 7, color: Colors.white),
          const SizedBox(width: 5),
          Text(tr('LIVE'), style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, letterSpacing: tracking(.6), color: Colors.white)),
        ]),
      );
}

/// Now / next from the EPG, with a progress bar through the current programme.
class _EpgStrip extends StatelessWidget {
  const _EpgStrip({required this.future});
  final Future<List<EpgEntry>> future;

  @override
  Widget build(BuildContext context) => FutureBuilder<List<EpgEntry>>(
        future: future,
        builder: (context, snap) {
          final now = DateTime.now();
          final list = snap.data ?? const <EpgEntry>[];
          final i = list.indexWhere((e) => !e.start.isAfter(now) && e.stop.isAfter(now));
          if (i < 0) return const SizedBox.shrink();
          final cur = list[i];
          final next = i + 1 < list.length ? list[i + 1] : null;
          final span = cur.stop.difference(cur.start).inSeconds;
          final f = span <= 0 ? 0.0 : (now.difference(cur.start).inSeconds / span).clamp(0.0, 1.0);
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                ownText('${tr('NOW')}  ', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, color: VyseColors.accent, letterSpacing: tracking(.6))),
                Expanded(
                  child: ownText(cur.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                ),
                ownText('${guideTime(cur.start)} – ${guideTime(cur.stop)}', style: const TextStyle(fontSize: 12, color: VyseDark.textDim)),
              ]),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: f,
                  minHeight: 3,
                  backgroundColor: Colors.white.withValues(alpha: .15),
                  color: VyseColors.accent,
                ),
              ),
              if (next != null) ...[
                const SizedBox(height: 6),
                Text(tr('Next  {hm}  {title}', {'hm': guideTime(next.start), 'title': next.title}),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: VyseDark.textDim)),
              ],
            ]),
          );
        },
      );
}
