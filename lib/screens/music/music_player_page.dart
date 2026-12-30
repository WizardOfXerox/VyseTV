import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import '../../core/accent.dart';
import 'package:flutter/services.dart';

import '../../core/compat.dart' show reorderTo;
import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/platform/platform_detector.dart';
import '../../core/theme.dart';
import '../../core/lean.dart';
import '../../data/app_settings.dart';
import '../../data/downloads/downloads.dart' show DownloadState, Downloads;
import '../../data/lan_sync/lan_handoff_router.dart' show LanHandoffRouter;
import '../../data/music/music_downloads.dart';
import '../../data/music/music_player.dart';
import '../../data/party/rooms.dart';
import '../../data/party/watch_party.dart';
import '../../models/music/music_track.dart';
import '../../dpad/dpad_picture.dart';
import '../../dpad/dpad_seek.dart';
import '../../dpad/dpad_traversal.dart';
import '../../dpad/focus_navigation_intent.dart' show DirectionalShortcutFocusNode;
import '../../widgets/common.dart';
import '../../widgets/follow_hold.dart';
import '../../widgets/music_widgets.dart';
import '../../widgets/section_chrome.dart';
import 'music_detail_pages.dart';
import '../party/party_music_room.dart' show shareMusicWithRoom;
import '../player/lan_handoff_sheet.dart' show showLanSwitchDeviceDialog;
import '../shell/shell.dart' show WindowBar;
import 'music_ui.dart' show LikeButton, showAddToPlaylist;
import '../../widgets/liquid.dart';
import '../../core/look.dart';

/// Full-screen player: blurred artwork, big cover, seek bar and transport, with Lyrics and Up next
/// beside it on wide screens (tabs on phones). Space plays / pauses, ← → seek, Esc closes. On a
/// TV it also has Screen off.
class MusicPlayerPage extends StatefulWidget {
  const MusicPlayerPage({super.key});

  /// Whether a full player is on screen (or under something opened from it).
  static bool get isOpen => _MusicPlayerPageState._open > 0;

  @override
  State<MusicPlayerPage> createState() => _MusicPlayerPageState();
}

/// The keys a TV keeps for its own volume: they never wake the screen, and they still reach it.
final _volumeKeys = <LogicalKeyboardKey>{LogicalKeyboardKey.audioVolumeUp, LogicalKeyboardKey.audioVolumeDown, LogicalKeyboardKey.audioVolumeMute};

class _MusicPlayerPageState extends State<MusicPlayerPage> {
  static int _open = 0;
  final _p = MusicPlayer.instance;

  // Screen off (a TV's): the screen goes black while the music plays on, so nothing stays still
  // long enough to burn into the panel (a tester's request). A dim line with the time and the
  // song moves about now and then. Any key, or a touch, brings the page back and does nothing
  // else: Back doesn't leave the page, OK presses nothing, Play doesn't pause. Only the TV's
  // own volume keys go on to the TV, and leave the screen off.
  bool _dark = false;
  late final _darkNode = DirectionalShortcutFocusNode(debugLabel: 'screen off', skipTraversal: true, consumesDirectionalKeys: (_) => false);
  FocusNode? _beforeDark;
  LogicalKeyboardKey? _waking; // the key that brought the page back, until it is let go
  Timer? _darkTick;
  final _random = math.Random();
  Alignment _lineAt = const Alignment(0, .3);

  /// Phone only: 0 artwork, 1 lyrics, 2 queue. Wide screens: 1 lyrics, 2 queue in the side panel.
  int _view = 0;
  int _panel = 1;

  // D-pad. As in the audiobook player: no picture to rest on, so with a D-pad focus goes
  // straight onto the controls (Play first). Left and Right seek five seconds, as always,
  // while a mouse is in charge.
  late final _picture = DpadPicture(
    debugLabel: 'music player',
    controlsAlwaysShown: true,
    ownsKey: (key) => key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight,
    onChanged: () {
      if (mounted) setState(() {});
    },
  );

  @override
  void initState() {
    super.initState();
    _open++;
    _picture.attach();
    FocusManager.instance.addEarlyKeyEventHandler(_darkKeys);
  }

  @override
  void dispose() {
    _open--;
    FocusManager.instance.removeEarlyKeyEventHandler(_darkKeys);
    _darkTick?.cancel();
    _darkNode.dispose();
    _picture.dispose();
    super.dispose();
  }

  void _close() => Navigator.of(context).maybePop();

  void _screenOff() {
    if (_dark) return;
    _beforeDark = FocusManager.instance.primaryFocus;
    _waking = null;
    setState(() => _dark = true);
    // focus waits on the black screen itself (it draws no ring), not on a button hidden under it
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _dark) _darkNode.requestFocus();
    });
    _darkTick = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() => _lineAt = Alignment(_random.nextDouble() * 1.6 - .8, _random.nextDouble() * 1.6 - .8));
    });
  }

  void _wake() {
    if (!_dark) return;
    _darkTick?.cancel();
    _darkTick = null;
    final back = _beforeDark;
    _beforeDark = null;
    // back where you were (on Screen off), else onto the controls
    if (back != null && Dpad.isStop(back)) {
      back.requestFocus();
    } else {
      _picture.node.requestFocus();
    }
    setState(() => _dark = false);
  }

  /// Every key, before anything else sees it, while the screen is off and for the rest of the
  /// press that turns it back on (its repeats and its release).
  KeyEventResult _darkKeys(KeyEvent event) {
    final key = event.logicalKey;
    if (!_dark && _waking == null) return KeyEventResult.ignored;
    if (_volumeKeys.contains(key)) return KeyEventResult.ignored;
    if (_dark) {
      // (only a key going down: the release of the OK that pressed Screen off comes after)
      if (event is KeyDownEvent) {
        _waking = key;
        _wake();
      }
      return KeyEventResult.handled;
    }
    if (key != _waking) return KeyEventResult.ignored;
    // a fresh press of it: its release was lost somewhere, and this one is a press like any other
    if (event is KeyDownEvent) {
      _waking = null;
      return KeyEventResult.ignored;
    }
    if (event is KeyUpEvent) _waking = null;
    return KeyEventResult.handled;
  }

  void _seekBy(int seconds) {
    final d = _p.position.value + Duration(seconds: seconds);
    _p.seek(d < Duration.zero ? Duration.zero : d);
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final top = Layout.windowChrome(context);
    _picture.watchMode(context);
    // (Back with the screen off, however it comes: the screen comes back, the page stays)
    return PopScope(
      canPop: !_dark,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _wake();
      },
      child: CallbackShortcuts(
        bindings: {
          // Back: Escape, a remote's Back, a controller's B. Held, it is still one Back.
          const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false): _close,
          const SingleActivator(LogicalKeyboardKey.goBack, includeRepeats: false): _close,
          const SingleActivator(LogicalKeyboardKey.browserBack, includeRepeats: false): _close,
          const SingleActivator(LogicalKeyboardKey.gameButtonB, includeRepeats: false): _close,
          const SingleActivator(LogicalKeyboardKey.space): _p.toggle,
          // a remote's media keys, wherever focus is
          const SingleActivator(LogicalKeyboardKey.mediaPlayPause, includeRepeats: false): _p.toggle,
          const SingleActivator(LogicalKeyboardKey.mediaTrackNext, includeRepeats: false): _p.next,
          const SingleActivator(LogicalKeyboardKey.mediaTrackPrevious, includeRepeats: false): _p.previous,
          const SingleActivator(LogicalKeyboardKey.mediaFastForward): () => _seekBy(5),
          const SingleActivator(LogicalKeyboardKey.mediaRewind): () => _seekBy(-5),
          // with focus on the page itself (a mouse in charge) Left and Right seek, as always
          if (_picture.onPicture) ...{
            const SingleActivator(LogicalKeyboardKey.arrowRight): () => _seekBy(5),
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _seekBy(-5),
            const SingleActivator(LogicalKeyboardKey.arrowUp, includeRepeats: false): _picture.toControls,
            const SingleActivator(LogicalKeyboardKey.arrowDown, includeRepeats: false): _picture.toControls,
            const SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false): _picture.toControls,
            const SingleActivator(LogicalKeyboardKey.select, includeRepeats: false): _picture.toControls,
            const SingleActivator(LogicalKeyboardKey.gameButtonA, includeRepeats: false): _picture.toControls,
          },
        },
        child: Focus(
          focusNode: _picture.node,
          autofocus: true,
          child: Stack(fit: StackFit.expand, children: [
            // (not drawn at all while the screen is off: on a TV the cover's wash costs a draw)
            Offstage(offstage: _dark, child: _page(phone, top)),
            if (_dark) _ScreenOff(node: _darkNode, lineAt: _lineAt, onWake: _wake),
          ]),
        ),
      ),
    );
  }

  Widget _page(bool phone, double top) {
    final dark = ThemeData(
      brightness: Brightness.dark,
      colorScheme: schemeFor(Brightness.dark),
      scaffoldBackgroundColor: VyseDark.bg,
      useMaterial3: true,
    );
    return Theme(
      data: dark,
      child: Scaffold(
        backgroundColor: VyseDark.bg,
        body: ListenableBuilder(
          listenable: _p,
          builder: (context, _) {
            final t = _p.current;
            if (t == null) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _close();
              });
              return const SizedBox.shrink();
            }
            return Stack(children: [
              Positioned.fill(child: _Backdrop(url: t.coverUrl)),
              SafeArea(
                top: false,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(phone ? 20 : 40, top + (phone ? 8 : 16), phone ? 20 : 40, phone ? 16 : 28),
                  child: Column(children: [
                    _topBar(t),
                    SizedBox(height: phone ? 12 : 24),
                    Expanded(child: phone ? _phoneBody(t) : _wideBody(t)),
                  ]),
                ),
              ),
              if (isDesktopNative) Positioned(top: 0, left: 0, right: 0, child: DpadRegion(node: _picture.windowBar, child: const WindowBar())),
            ]);
          },
        ),
      ),
    );
  }

  Widget _topBar(MusicTrack t) => DpadRail(onEdge: _picture.toWindowBar, child: Row(children: [
        GlassIconButton(icon: Icons.keyboard_arrow_down_rounded, label: tr('Close (Esc)'), size: 40, onTap: _close),
        const Spacer(),
        Column(children: [
          Text(tr('NOW PLAYING'), style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: tracking(1.2), color: VyseDark.textDim)),
          const SizedBox(height: 2),
          ownText(t.album, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
        ]),
        const Spacer(),
        // (in words, not an icon alone: a TV shows no tooltips)
        if (PlatformDetector.isTV()) ...[
          PillButton(icon: Icons.bedtime_rounded, label: tr('Screen off'), onTap: _screenOff),
          const SizedBox(width: 8),
        ],
        if (Rooms.mine.value != null && WatchParty.canControl && WatchParty.state.value?.isMusic != true) ...[
          GlassIconButton(icon: Icons.groups_rounded, label: tr('Play in my room'), size: 40, onTap: () => shareMusicWithRoom(context)),
          const SizedBox(width: 8),
        ],
        GlassIconButton(
          icon: Icons.devices_rounded,
          label: tr('Switch device'),
          size: 40,
          onTap: () => unawaited(
            showLanSwitchDeviceDialog(
              context,
              capturePayload: LanHandoffRouter.captureMusicPayload,
            ),
          ),
        ),
        const SizedBox(width: 8),
        GlassIconButton(
          icon: Icons.more_horiz_rounded,
          label: tr('More'),
          size: 40,
          onTap: () {
            final size = MediaQuery.sizeOf(context);
            showTrackMenu(context, t, Offset(size.width - 60, 80));
          },
        ),
      ]));

  Widget _phoneBody(MusicTrack t) => Column(children: [
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 280),
            child: switch (_view) {
              1 => _LyricsView(key: ValueKey('lyrics/${t.id}'), track: t),
              2 => const _QueueView(key: ValueKey('queue')),
              _ => Center(key: const ValueKey('art'), child: _Cover(track: t)),
            },
          ),
        ),
        const SizedBox(height: 18),
        _Info(track: t),
        const SizedBox(height: 14),
        _Seek(player: _p),
        const SizedBox(height: 8),
        _Transport(player: _p),
        const SizedBox(height: 12),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          FilterChipPill(label: tr('Lyrics'), icon: Icons.lyrics_outlined, selected: _view == 1, onTap: () => setState(() => _view = _view == 1 ? 0 : 1)),
          const SizedBox(width: 8),
          FilterChipPill(label: tr('Up next'), icon: Icons.queue_music_rounded, selected: _view == 2, onTap: () => setState(() => _view = _view == 2 ? 0 : 2)),
        ]),
      ]);

  Widget _wideBody(MusicTrack t) => Row(children: [
        Expanded(
          flex: 5,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Flexible(child: _Cover(track: t)),
                const SizedBox(height: 28),
                _Info(track: t),
                const SizedBox(height: 18),
                _Seek(player: _p),
                const SizedBox(height: 10),
                _Transport(player: _p),
                // (on a TV the remote sets the volume)
                if (playersHaveVolume) ...[
                  const SizedBox(height: 14),
                  _Volume(player: _p),
                ],
              ]),
            ),
          ),
        ),
        const SizedBox(width: 40),
        Expanded(
          flex: 4,
          child: Glass(
            radius: 22,
            opacity: .35,
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Row(children: [
                  FilterChipPill(label: tr('Lyrics'), icon: Icons.lyrics_outlined, selected: _panel == 1, onTap: () => setState(() => _panel = 1)),
                  const SizedBox(width: 8),
                  FilterChipPill(label: tr('Up next'), icon: Icons.queue_music_rounded, selected: _panel == 2, onTap: () => setState(() => _panel = 2)),
                ]),
              ),
              Expanded(
                // one list to a D-pad: Right from the player's buttons comes into it
                child: DpadRail(
                  axis: Axis.vertical,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 280),
                    child: _panel == 1 ? _LyricsView(key: ValueKey('lyrics/${t.id}'), track: t) : const _QueueView(key: ValueKey('queue')),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ]);
}

/// The screen turned off: black, with a dim line (the time, the song) that moves now and then.
/// The page's own key handler wakes it; this holds focus meanwhile and answers a touch.
class _ScreenOff extends StatelessWidget {
  const _ScreenOff({required this.node, required this.lineAt, required this.onWake});
  final FocusNode node;
  final Alignment lineAt;
  final VoidCallback onWake;

  @override
  Widget build(BuildContext context) {
    final p = MusicPlayer.instance;
    final dim = Colors.white.withValues(alpha: .22);
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (_) => onWake(),
      child: Focus(
        focusNode: node,
        // (whatever the page's handler left: the TV's volume goes on to the TV)
        onKeyEvent: (_, event) => _volumeKeys.contains(event.logicalKey) ? KeyEventResult.ignored : KeyEventResult.handled,
        // (a Material of its own for the text: this sits beside the page's Scaffold, not in it)
        child: Material(
          type: MaterialType.transparency,
          child: ColoredBox(
            color: Colors.black,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(40),
                child: Align(
                  alignment: lineAt,
                  child: ListenableBuilder(
                    listenable: p,
                    builder: (context, _) {
                      final t = p.current;
                      final time = MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.now(), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context));
                      return Column(mainAxisSize: MainAxisSize.min, children: [
                        ownText(time, style: TextStyle(fontSize: 34, fontWeight: FontWeight.w300, color: dim, fontFeatures: const [FontFeature.tabularFigures()])),
                        if (t != null) ...[
                          const SizedBox(height: 4),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 420),
                            child: ownText('${t.title}  ·  ${t.artist}',
                                maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: dim)),
                          ),
                        ],
                        const SizedBox(height: 10),
                        Text(tr('Press any key'), style: TextStyle(fontSize: 11, color: Colors.white.withValues(alpha: .14))),
                      ]);
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.url});
  final String url;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 800),
        child: Stack(key: ValueKey(url), fit: StackFit.expand, children: [
          // Lean (a TV): the cover as a wash of its colours in one draw, not blurred live (ArtWash)
          if (Lean.on)
            ArtWash(url: url, sigma: 70, filter: ArtWash.veil(VyseDark.bg.withValues(alpha: .45)))
          else
            ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 70, sigmaY: 70),
              child: Transform.scale(scale: 1.3, child: Opacity(opacity: .55, child: NetImage(url: url))),
            ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x99000000), Color(0xE6000000)],
              ),
            ),
          ),
        ]),
      );
}

class _Cover extends StatelessWidget {
  const _Cover({required this.track});
  final MusicTrack track;

  @override
  Widget build(BuildContext context) => AspectRatio(
        aspectRatio: 1,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 420),
          transitionBuilder: (child, a) => FadeTransition(
            opacity: a,
            child: ScaleTransition(scale: Tween(begin: .94, end: 1.0).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)), child: child),
          ),
          child: Container(
            key: ValueKey(track.id),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
            ),
            child: Hero(tag: 'music/art', child: Artwork(url: track.coverUrl, radius: 18)),
          ),
        ),
      );
}

class _Info extends StatelessWidget {
  const _Info({required this.track});
  final MusicTrack track;

  @override
  Widget build(BuildContext context) {
    final p = MusicPlayer.instance;
    return Column(children: [
      ownText(track.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: tracking(-.6), height: leading(1.15))),
      const SizedBox(height: 6),
      Pressable(
        onTap: track.artistId.isEmpty
            ? null
            : () {
                // (opened from the navigator under the player: the player's own context is gone
                // once it has closed, and the artist then never opened, so the press only
                // minimized the player: a tester, 2026-12-14)
                final nav = Navigator.of(context);
                final under = nav.context;
                nav.maybePop();
                // Lands in whichever tab is showing; good enough for a jump to the artist.
                Future.delayed(const Duration(milliseconds: 380), () {
                  if (under.mounted) openArtist(under, track.artistId, track.artist);
                });
              },
        builder: (context, hovered, _) => ownText(track.artist,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: hovered ? VyseDark.text : accentOf(context))),
      ),
      const SizedBox(height: 6),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        LikeButton(track: track, size: 24),
        const SizedBox(width: 6),
        IconButton(
          tooltip: tr('Add to playlist'),
          iconSize: 22,
          color: VyseDark.textDim,
          onPressed: () => showAddToPlaylist(context, [track]),
          icon: const Icon(Icons.playlist_add_rounded),
        ),
        ListenableBuilder(
          listenable: Downloads.instance,
          builder: (context, _) {
            final item = MusicDownloads.itemFor(track.id);
            final done = item?.state == DownloadState.done;
            final active = item?.state == DownloadState.running || item?.state == DownloadState.queued;
            return IconButton(
              tooltip: done
                  ? tr('Remove downloaded song')
                  : active
                  ? tr('Downloading')
                  : tr('Download song for offline'),
              iconSize: 22,
              color: done || active ? accentOf(context) : VyseDark.textDim,
              onPressed: () async {
                if (done) {
                  await MusicDownloads.removeTrack(track.id);
                  if (context.mounted) showToast(context, Text(tr('Removed from Downloads')), icon: Icons.delete_outline_rounded);
                } else if (active) {
                  Downloads.instance.pause(item!);
                  if (context.mounted) showToast(context, Text(tr('Paused in Downloads')), icon: Icons.pause_rounded);
                } else {
                  await MusicDownloads.downloadTrack(track);
                  if (context.mounted) showToast(context, Text(tr('Downloading song')), icon: Icons.download_rounded);
                }
              },
              icon: Icon(
                done
                    ? Icons.download_done_rounded
                    : active
                    ? Icons.downloading_rounded
                    : Icons.download_rounded,
              ),
            );
          },
        ),
        IconButton(
          tooltip: tr('Start radio from this song'),
          iconSize: 21,
          color: VyseDark.textDim,
          onPressed: () => MusicPlayer.instance.startRadio(track),
          icon: const Icon(Icons.sensors_rounded),
        ),
        ValueListenableBuilder<String>(
          valueListenable: AppSettings.musicEqPreset,
          builder: (context, preset, _) {
            final active = preset != 'off';
            return IconButton(
              tooltip: tr('Equalizer ({preset})', {'preset': tr(musicEqLabel(preset))}),
              iconSize: 21,
              color: active ? accentOf(context) : VyseDark.textDim,
              onPressed: () => _pickEqPreset(context, preset),
              icon: const Icon(Icons.graphic_eq_rounded),
            );
          },
        ),
      ]),
      if (p.error != null) ...[
        const SizedBox(height: 6),
        ownText(p.error!, style: TextStyle(fontSize: 12, color: accentHotOf(context))),
      ],
    ]);
  }

  void _pickEqPreset(BuildContext context, String current) {
    showDialog<void>(
      context: context,
      builder: (dctx) => AlertDialog(
        backgroundColor: VyseDark.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(tr('Equalizer preset'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: VyseDark.text)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (id, label, _) in musicEqPresets)
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                title: Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: VyseDark.text)),
                trailing: id == current ? Icon(Icons.check_rounded, color: accentOf(dctx)) : null,
                onTap: () {
                  Navigator.pop(dctx);
                  unawaited(MusicPlayer.instance.setEqPreset(id));
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _Seek extends StatefulWidget {
  const _Seek({required this.player});
  final MusicPlayer player;

  @override
  State<_Seek> createState() => _SeekState();
}

class _SeekState extends State<_Seek> {
  double? _drag;

  // D-pad: one focus stop. Left and Right seek five seconds (further when held), Up and Down
  // move on.
  @override
  Widget build(BuildContext context) => LeftToRight(child: Builder(builder: _build));

  Widget _build(BuildContext context) => DpadSeekStop(
        position: () => widget.player.position.value,
        duration: () => widget.player.duration.value,
        onSeek: (to) => widget.player.seek(to),
        stepSeconds: () => 5,
        builder: _bar,
      );

  Widget _bar(BuildContext context, Duration? sentTo) => ValueListenableBuilder<Duration>(
        valueListenable: widget.player.duration,
        builder: (context, total, _) => ValueListenableBuilder<Duration>(
          valueListenable: widget.player.position,
          builder: (context, pos, _) {
            final max = total.inMilliseconds.toDouble().clamp(1.0, double.infinity);
            final value = (_drag ?? sentTo?.inMilliseconds.toDouble() ?? pos.inMilliseconds.toDouble()).clamp(0.0, max);
            const style = TextStyle(fontSize: 11.5, color: VyseDark.textDim, fontFeatures: [FontFeature.tabularFigures()]);
            return Column(children: [
              SliderTheme(
                data: SliderThemeData(
                  trackHeight: 4,
                  activeTrackColor: accentOf(context),
                  inactiveTrackColor: Colors.white.withValues(alpha: .14),
                  thumbColor: Colors.white,
                  overlayColor: accentOf(context).withValues(alpha: .15),
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                  trackShape: const RoundedRectSliderTrackShape(),
                ),
                child: VyseSlider(
                  value: value,
                  max: max,
                  onChanged: (v) => setState(() => _drag = v),
                  onChangeEnd: (v) {
                    widget.player.seek(Duration(milliseconds: v.round()));
                    setState(() => _drag = null);
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Row(children: [
                  ownText(fmtClock(Duration(milliseconds: value.round())), style: style),
                  const Spacer(),
                  ownText(fmtClock(total), style: style),
                ]),
              ),
            ]);
          },
        ),
      );
}

class _Transport extends StatelessWidget {
  const _Transport({required this.player});
  final MusicPlayer player;

  @override
  Widget build(BuildContext context) {
    final p = player;
    Widget side(IconData icon, String label, bool on, VoidCallback onTap) => IconButton(
          tooltip: label,
          onPressed: onTap,
          iconSize: 22,
          color: on ? accentOf(context) : VyseDark.textDim,
          icon: Icon(icon),
        );
    return LeftToRight(child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      side(Icons.shuffle_rounded, tr('Shuffle'), p.shuffle, p.toggleShuffle),
      const SizedBox(width: 10),
      IconButton(tooltip: tr('Previous'), onPressed: p.previous, iconSize: 34, icon: const Icon(Icons.skip_previous_rounded)),
      const SizedBox(width: 10),
      // With a D-pad, the page starts here. It stays while the song loads (a spinner in it), so
      // focus is on it from the start: on a TV the player comes up as a song is picked, before
      // it has been found, and with only a spinner here focus went to Close.
      DpadStart(
        child: PlayBubble(
          onTap: () {
            if (!p.busy) p.toggle();
          },
          size: 66,
          playing: p.playing,
          loading: p.busy,
        ),
      ),
      const SizedBox(width: 10),
      IconButton(tooltip: tr('Next'), onPressed: p.next, iconSize: 34, icon: const Icon(Icons.skip_next_rounded)),
      const SizedBox(width: 10),
      side(
        p.repeat == LoopMode.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
        switch (p.repeat) { LoopMode.off => tr('Repeat'), LoopMode.all => tr('Repeat all'), LoopMode.one => tr('Repeat one') },
        p.repeat != LoopMode.off,
        p.cycleRepeat,
      ),
    ]));
  }
}

class _Volume extends StatelessWidget {
  const _Volume({required this.player});
  final MusicPlayer player;

  @override
  Widget build(BuildContext context) => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(player.volume == 0 ? Icons.volume_off_rounded : Icons.volume_down_rounded, size: 18, color: VyseDark.textDim),
        SizedBox(
          width: 180,
          child: SliderTheme(
            data: SliderThemeData(
              trackHeight: 3,
              activeTrackColor: Colors.white.withValues(alpha: .8),
              inactiveTrackColor: Colors.white.withValues(alpha: .14),
              thumbColor: Colors.white,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
            ),
            // one focus stop for a D-pad: Left and Right turn it down and up
            child: DpadSlider(
              value: player.volume,
              max: 100,
              step: 5,
              onChanged: player.setVolume,
              child: VyseSlider(value: player.volume, max: 100, onChanged: player.setVolume),
            ),
          ),
        ),
        const Icon(Icons.volume_up_rounded, size: 18, color: VyseDark.textDim),
      ]);
}

/// Synced lyrics follow the song (tap a line to jump there); plain lyrics just scroll.
class _LyricsView extends StatefulWidget {
  const _LyricsView({super.key, required this.track});
  final MusicTrack track;

  @override
  State<_LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends State<_LyricsView> {
  final _p = MusicPlayer.instance;
  late final Future<LyricsData> _future = _p.lyricsFor(widget.track);
  final _keys = <GlobalKey>[];
  List<SyncedLyricLine> _lines = const [];
  int _current = -1;
  // scrolled by hand (or walked with a remote): the lyrics stay where they were put for a while
  final _hands = FollowHold();

  @override
  void initState() {
    super.initState();
    _p.position.addListener(_follow);
  }

  @override
  void dispose() {
    _p.position.removeListener(_follow);
    super.dispose();
  }

  void _follow() {
    if (_lines.isEmpty) return;
    final pos = _p.position.value + const Duration(milliseconds: 250);
    var i = -1;
    for (var j = 0; j < _lines.length; j++) {
      if (_lines[j].timestamp <= pos) {
        i = j;
      } else {
        break;
      }
    }
    if (i == _current) return;
    setState(() => _current = i);
    final ctx = i >= 0 && !_hands.held ? _keys[i].currentContext : null;
    if (ctx != null) {
      Scrollable.ensureVisible(ctx, alignment: .4, duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<LyricsData>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: accentOf(context))));
          }
          final d = snap.data;
          final synced = d != null && d.isSynced && d.syncedLines.isNotEmpty;
          if (d == null || (!synced && d.plainLyrics.trim().isEmpty)) {
            return EmptyState(icon: Icons.lyrics_outlined, title: tr('No lyrics'), body: tr("We couldn't find lyrics for this song."));
          }
          if (!synced) {
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
              child: ownText(d.plainLyrics, style: const TextStyle(fontSize: 17, height: 1.7, fontWeight: FontWeight.w600, color: Color(0xFFDCDCDC))),
            );
          }
          if (!identical(_lines, d.syncedLines)) {
            _lines = d.syncedLines;
            _keys
              ..clear()
              ..addAll(List.generate(_lines.length, (_) => GlobalKey()));
          }
          return EdgeFade(
            shader: (r) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.transparent, Colors.white, Colors.white, Colors.transparent],
              stops: [0, .1, .85, 1],
            ).createShader(r),
            child: _hands.watch(
              child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 40, 20, 200),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (var i = 0; i < _lines.length; i++)
                  Pressable(
                    key: _keys[i],
                    // (a line picked is where the song goes: the lyrics follow it again at once)
                    onTap: () {
                      _hands.release();
                      _p.seek(_lines[i].timestamp);
                    },
                    builder: (context, hovered, _) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      child: AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 260),
                        style: DefaultTextStyle.of(context).style.merge(TextStyle(
                          fontSize: i == _current ? 24 : 20,
                          height: 1.3,
                          fontWeight: FontWeight.w800,
                          letterSpacing: tracking(-.4),
                          color: i == _current
                              ? VyseDark.text
                              : hovered
                                  ? Colors.white.withValues(alpha: .7)
                                  : Colors.white.withValues(alpha: i < _current ? .35 : .45),
                        )),
                        child: ownText(_lines[i].text.isEmpty ? '♪' : _lines[i].text),
                      ),
                    ),
                  ),
              ]),
              ),
            ),
          );
        },
      );
}

class _QueueView extends StatelessWidget {
  const _QueueView({super.key});

  @override
  Widget build(BuildContext context) {
    final p = MusicPlayer.instance;
    return ListenableBuilder(
      listenable: p,
      builder: (context, _) {
        final up = p.upNext;
        if (up.isEmpty) {
          return EmptyState(icon: Icons.queue_music_rounded, title: tr('Nothing up next'), body: tr('Use "Play next" or "Add to queue" on any song.'));
        }
        return ReorderableListView.builder(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 40),
          buildDefaultDragHandles: false,
          itemCount: up.length,
          // ignore: deprecated_member_use
          onReorder: reorderTo((from, to) => p.reorder(p.index + 1 + from, p.index + 1 + to)),
          itemBuilder: (context, i) {
            final t = up[i];
            return Pressable(
              key: ValueKey('q/$i/${t.id}'),
              onTap: () => p.jumpTo(p.index + 1 + i),
              builder: (context, hovered, _) => Container(
                height: 58,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: Look.box(
                  borderRadius: BorderRadius.circular(14),
                  color: Colors.white.withValues(alpha: hovered ? .06 : 0),
                ),
                child: Row(children: [
                  ReorderableDragStartListener(
                    index: i,
                    child: const MouseRegion(
                      cursor: SystemMouseCursors.grab,
                      child: Padding(padding: EdgeInsets.all(6), child: Icon(Icons.drag_indicator_rounded, size: 18, color: VyseDark.textFaint)),
                    ),
                  ),
                  Artwork(url: t.coverUrl, size: 40, radius: 6),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      ownText(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      ownText(t.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: VyseDark.textDim)),
                    ]),
                  ),
                  // came on its own (autoplay or radio), not added by you
                  if (p.autoIds.contains(t.id))
                    Container(
                      margin: const EdgeInsetsDirectional.only(start: 6),
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: Look.box(borderRadius: BorderRadius.circular(5), color: Colors.white.withValues(alpha: .08)),
                      child: Text(tr('Autoplay'), style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: VyseDark.textFaint)),
                    ),
                  IconButton(
                    tooltip: tr('Remove'),
                    iconSize: 16,
                    color: VyseDark.textFaint,
                    onPressed: () => p.removeAt(p.index + 1 + i),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ]),
              ),
            );
          },
        );
      },
    );
  }
}
