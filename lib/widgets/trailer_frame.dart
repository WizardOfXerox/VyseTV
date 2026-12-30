import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/compat.dart';
import '../core/lang.dart';
import '../core/platform/platform_detector.dart' show PlatformDetector;
import '../data/app_settings.dart';
import '../data/playback/audio_focus.dart';
import '../data/trailers/yt_trailer.dart';
import '../mpv/mpv.dart';
import 'common.dart' show Pressable;

/// [child] (a title's artwork in its frame) with the trailer playing in its place after a moment,
/// on a computer: once, with no sound until it is asked for, and the artwork again at its end.
///
/// The app has one video player. This one is the last in line for it: it does not start while
/// anything else has it, and is gone the moment anything else wants it (PlayerBase.onWanted), the
/// page is left or covered. The video is a surface of the system's behind the window, which can't
/// keep up with a page being scrolled: while it moves, the artwork is back.
class TrailerFrame extends StatefulWidget {
  const TrailerFrame({super.key, required this.videos, required this.child, required this.radius, required this.onOpen});

  /// The title's trailers by their YouTube ids, the best first (the next is for one that doesn't
  /// play in this country); none while they aren't known.
  final List<String> videos;
  final Widget child;
  final double radius;

  /// Opens the one that plays in the player.
  final void Function(String id) onOpen;

  /// Whether this device plays them by themselves at all.
  static bool get offered =>
      !kIsWeb &&
      !PlatformDetector.isTV() &&
      const [TargetPlatform.windows, TargetPlatform.macOS, TargetPlatform.linux].contains(defaultTargetPlatform);

  @override
  State<TrailerFrame> createState() => _TrailerFrameState();
}

class _TrailerFrameState extends State<TrailerFrame> {
  Player? _player;
  final _subs = <StreamSubscription<Object?>>[];
  Timer? _wait, _look;
  ScrollPosition? _scroll;
  Rect? _at;
  String? _id; // the one that plays

  /// It has a picture; the page is moving; its sound is on; it ran, or could not.
  bool _shows = false, _moving = false, _loud = false, _over = false;
  int _turn = 0;

  bool get _may => mounted && !_over && TrailerFrame.offered && AppSettings.trailerAuto.value && widget.videos.isNotEmpty && tickersOn(context) && (ModalRoute.of(context)?.isCurrent ?? true);

  @override
  void initState() {
    super.initState();
    AppSettings.trailerAuto.addListener(_weigh);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scroll = Scrollable.maybeOf(context)?.position;
    if (!identical(scroll, _scroll)) {
      _scroll?.removeListener(_scrolled);
      _scroll?.isScrollingNotifier.removeListener(_scrolled);
      _scroll = scroll
        ?..addListener(_scrolled)
        ..isScrollingNotifier.addListener(_scrolled);
    }
    _weigh();
  }

  @override
  void didUpdateWidget(TrailerFrame old) {
    super.didUpdateWidget(old);
    if (!listEquals(old.videos, widget.videos)) {
      _drop();
      _over = false;
    }
    _weigh();
  }

  @override
  void dispose() {
    AppSettings.trailerAuto.removeListener(_weigh);
    _scroll?.removeListener(_scrolled);
    _scroll?.isScrollingNotifier.removeListener(_scrolled);
    _drop();
    super.dispose();
  }

  void _weigh() {
    if (!_may) return _drop();
    if (_player != null || _wait != null) return;
    // (long enough for the page to have come in, and for somebody only passing through)
    _wait = Timer(const Duration(milliseconds: 1400), _start);
  }

  Future<void> _start() async {
    final turn = ++_turn;
    final first = await YtTrailer.firstOf(widget.videos);
    if (turn != _turn || !_may) return;
    if (first == null || PlayerBase.videoTaken) {
      _over = true;
      return;
    }
    final (id, found) = first;
    _id = id;
    final player = Player();
    _player = player;
    if (player is PlayerBase) player.onWanted = _drop;
    _subs
      ..add(player.streams.playbackRestart.listen((_) {
        if (mounted && identical(_player, player)) setState(() => _shows = true);
      }))
      ..add(player.streams.completed.listen((done) {
        if (done && identical(_player, player)) _end();
      }))
      ..add(player.streams.error.listen((_) {
        if (identical(_player, player)) _end();
      }));
    _look = Timer.periodic(const Duration(milliseconds: 350), (_) => _follow());
    setState(() {});
    try {
      final media = await YtTrailer.one(found);
      if (!identical(_player, player)) return;
      await player.setVolume(0);
      if (!identical(_player, player)) return;
      await player.open(media);
    } catch (_) {
      if (identical(_player, player)) _end();
    }
  }

  void _end() {
    _over = true;
    _drop();
  }

  void _drop() {
    _turn++;
    _wait?.cancel();
    _wait = null;
    _look?.cancel();
    final player = _player;
    if (player == null) return;
    _player = null;
    // (seen once: coming back to the page doesn't start it again)
    _over = _over || _shows;
    _shows = _loud = false;
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    AudioFocus.release(this);
    unawaited(player.dispose().catchError((Object _) {}));
    _redraw();
  }

  /// Built again with the next frame, which is asked for: this is told while pages are built, too.
  void _redraw() {
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (mounted) setState(() => _at = _place);
      })
      ..scheduleFrame();
  }

  Rect? get _place {
    final box = context.findRenderObject();
    return box is RenderBox && box.attached && box.hasSize ? box.localToGlobal(Offset.zero) & box.size : null;
  }

  /// What moves the frame without building it (words arriving beside it) moves the video too.
  void _follow() {
    if (!mounted || _player == null || _moving) return;
    final now = _place;
    if (now != _at) setState(() => _at = now);
  }

  void _scrolled() {
    if (_player == null || !mounted) return;
    final place = _place, view = _scroll?.context.notificationContext?.findRenderObject();
    var whole = true;
    if (place != null && view is RenderBox && view.hasSize) {
      final top = view.localToGlobal(Offset.zero).dy;
      whole = place.top >= top - 1 && place.bottom <= top + view.size.height + 1;
    }
    final moving = !whole || (_scroll?.isScrollingNotifier.value ?? false);
    if (moving == _moving) return;
    _moving = moving;
    moving ? _player?.pause() : _player?.play();
    _redraw();
  }

  void _sound() {
    final player = _player;
    if (player == null) return;
    setState(() => _loud = !_loud);
    if (_loud) {
      AudioFocus.claim(this, () => _player?.pause());
    } else {
      AudioFocus.release(this);
    }
    unawaited(player.setVolume(_loud ? 100 : 0));
  }

  Widget _key(IconData icon, String label, VoidCallback onTap) => Pressable(
    onTap: onTap,
    tooltip: label,
    focusRadius: 20,
    builder: (context, hovered, _) => Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.black.withValues(alpha: hovered ? .72 : .46)),
      child: Icon(icon, size: 20, color: Colors.white),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final player = _player;
    final on = player != null && _shows && !_moving;
    return Stack(
      children: [
        if (player != null)
          Positioned.fill(
            child: ClipRRect(borderRadius: BorderRadius.circular(widget.radius), child: VyseVideo(player: player)),
          ),
        // (over the video, which is behind the window: gone, it is seen)
        IgnorePointer(
          ignoring: on,
          child: AnimatedOpacity(opacity: on ? 0 : 1, duration: Duration(milliseconds: _moving ? 0 : 600), child: widget.child),
        ),
        if (on)
          PositionedDirectional(
            end: 14,
            bottom: 14,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _key(_loud ? Icons.volume_up_rounded : Icons.volume_off_rounded, _loud ? tr('Sound off') : tr('Sound on'), _sound),
                const SizedBox(width: 8),
                _key(Icons.fullscreen_rounded, tr('Watch the trailer'), () => widget.onOpen(_id!)),
              ],
            ),
          ),
      ],
    );
  }
}
