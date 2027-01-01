// VyseTV addition (not in upstream).
//
// The player draws the video on a native surface *behind* the Flutter
// window, so the video only shows where Flutter leaves pixels transparent.
// Upstream only plays full screen on a transparent route, so that is enough
// there. VyseTV also shows video inside screens that paint their own
// background (watch-party tiles, the room page's theater mode, the shell), so
// this widget first clears ("punches") the pixels under the video, then lays
// Upstream's [Video] on top. Controls drawn above it still paint normally.
//
// On Linux X11 there is no native surface: mpv draws into a Flutter texture
// (linux/runner/mpv/vyse_texture_fallback.h), shown here instead of the hole.
//
// It also keeps the screen awake while the video plays, which media_kit's
// Video used to do on its own.
//
// Limits: a hole only clears what was painted in the same compositing pass, so
// an ancestor that renders through an offscreen layer (Opacity fades,
// BackdropFilter, ShaderMask) hides the video while that effect is active.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/platform/apple_tv.dart';
import '../core/platform/tizen_tv.dart';
import '../core/platform/webos.dart';
import '../core/platform/webos_window.dart';
import 'player/platform/player_linux.dart';
import 'player/player.dart';
import 'video.dart';

class VyseVideo extends StatefulWidget {
  const VyseVideo({super.key, required this.player, this.backgroundColor = const Color(0xFF000000)});

  final Player player;

  /// Painted until the first video frame arrives.
  final Color backgroundColor;

  @override
  State<VyseVideo> createState() => _VyseVideoState();
}

class _VyseVideoState extends State<VyseVideo> {
  StreamSubscription<bool>? _playing;
  StreamSubscription<bool>? _buffering;

  /// The screen stays awake a while after the video stops, not just while it plays: Media3
  /// says "not playing" for every stop to load more, and letting the wake lock go then, on a
  /// TV nobody has touched for a quarter of an hour, starts its screen saver over the film
  /// (testers' Fire TVs: black after 15 to 20 minutes, the sound going on).
  Timer? _sleep;
  static const _grace = Duration(seconds: 30);
  StreamSubscription<void>? _loaded;
  StreamSubscription<void>? _restart;
  StreamSubscription<void>? _started;

  /// Whether the current file has shown a frame. Upstream's [Video] paints its
  /// background (opaque) until it hears the next playback-restart; a Video
  /// mounted mid-playback (picture-in-picture, leaving it, a rebuilt page)
  /// would stay black until a seek. The player already knows: start from that.
  final _firstFrame = ValueNotifier(false);
  bool _awake = false;
  int? _textureId; // Linux X11 fallback

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(VyseVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.player, widget.player)) {
      _playing?.cancel();
      _buffering?.cancel();
      _loaded?.cancel();
      _restart?.cancel();
      _started?.cancel();
      _textureId = null;
      _listen();
    }
  }

  void _listen() {
    _wake();
    _playing = widget.player.streams.playing.listen((_) => _wake());
    _buffering = widget.player.streams.buffering.listen((_) => _wake());
    _firstFrame.value = widget.player.state.hasRenderedFrame;
    _restart = widget.player.streams.playbackRestart.listen((_) => _firstFrame.value = true);
    _started = widget.player.streams.fileStarted.listen((_) => _firstFrame.value = false);
    final player = widget.player;
    if (!kIsWeb && Platform.isLinux && player is PlayerLinux) {
      // the texture exists once the player has started; ask again with every file
      _loaded = player.streams.fileLoaded.listen((_) => _checkTexture(player));
      _checkTexture(player);
    }
  }

  Future<void> _checkTexture(PlayerLinux player) async {
    final id = await player.vyseTextureId();
    if (mounted && id != _textureId) setState(() => _textureId = id);
  }

  /// Awake while the video plays or loads; asleep [_grace] after it stops for good (paused,
  /// ended, failed).
  void _wake() {
    final s = widget.player.state;
    if (s.playing || s.buffering) {
      _sleep?.cancel();
      _sleep = null;
      _setAwake(true);
    } else if (_awake) {
      _sleep ??= Timer(_grace, () {
        _sleep = null;
        if (mounted) _setAwake(false);
      });
    }
  }

  void _setAwake(bool on) {
    if (on == _awake) return;
    _awake = on;
    // (an LG TV asks the app before its screen saver starts: answered by the app's own side)
    if (WebOS.isTv) return unawaited(WebosWindow.keepAwake(on));
    // (not on a Samsung TV: it stays awake by itself while its own player shows a video, and the
    // wakelock's Linux side asks a desktop's session bus, which a TV does not have)
    if (LinuxTv.isTv) return;
    // (an Apple TV: wakelock_plus has no tvOS side; the app's own does the same)
    if (AppleTv.isTv) return unawaited(AppleTv.keepAwake(on));
    unawaited((on ? WakelockPlus.enable() : WakelockPlus.disable()).catchError((Object _) {}));
  }

  @override
  void dispose() {
    _playing?.cancel();
    _buffering?.cancel();
    _sleep?.cancel();
    _loaded?.cancel();
    _restart?.cancel();
    _started?.cancel();
    _firstFrame.dispose();
    _setAwake(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final texture = _textureId;
    return Stack(
      fit: StackFit.expand,
      children: [
        // Own repaint boundary: a single small picture, never worth raster
        // caching, so the clear always reaches the window's pixels.
        if (texture == null) const RepaintBoundary(child: CustomPaint(painter: _VideoHolePainter(), child: SizedBox.expand())),
        // still there with a texture: it reports the size mpv renders at
        Video(player: widget.player, backgroundColor: widget.backgroundColor, hasFirstFrame: _firstFrame),
        if (texture != null) Positioned.fill(child: Texture(textureId: texture, filterQuality: FilterQuality.medium)),
      ],
    );
  }
}

class _VideoHolePainter extends CustomPainter {
  const _VideoHolePainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..blendMode = BlendMode.clear);
  }

  @override
  bool shouldRepaint(_VideoHolePainter oldDelegate) => false;
}
