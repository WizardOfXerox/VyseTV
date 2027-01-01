// VyseTV: picture-in-picture for the player.
//
// Android, iOS and macOS use the system's own picture-in-picture through the
// `vyse/pip` channel (MainActivity.kt on Android, upstream's MpvPlayerPlugin
// + MpvPipController on Apple). Windows and Linux have no system PiP, so the app
// window itself becomes the small player: borderless, always on top, draggable, in the
// corner of the screen or where it was last left; it goes back to how it was on exit.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/lang.dart';
import '../../core/platform/tizen_tv.dart';
import '../../data/app_settings.dart';

abstract final class Pip {
  static const _channel = MethodChannel('vyse/pip');

  /// True while the video is in picture-in-picture (system PiP, or the desktop mini player).
  static final active = ValueNotifier(false);

  static bool _listening = false;
  static bool? _supported;

  // (not an LG TV, which says it is Linux: a TV has no small-window player)
  static bool get _desktopMini => !kIsWeb && !LinuxTv.isTv && (Platform.isWindows || Platform.isLinux);
  static bool get _system => !kIsWeb && (Platform.isAndroid || Platform.isIOS || Platform.isMacOS);

  static void _listen() {
    if (_listening || !_system) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onPipChanged') active.value = call.arguments == true;
    });
  }

  static Future<bool> isSupported() async {
    if (_desktopMini) return true;
    if (!_system) return false;
    _listen();
    try {
      return _supported ??= await _channel.invokeMethod<bool>('isSupported') ?? false;
    } catch (_) {
      return _supported = false;
    }
  }

  /// Enters picture-in-picture. Returns null on success, otherwise what went wrong.
  static Future<String?> enter({int width = 16, int height = 9}) async {
    if (_desktopMini) return _enterMini(width, height);
    _listen();
    try {
      final r = await _channel.invokeMapMethod<String, dynamic>('enter', {'width': width, 'height': height});
      if (r?['success'] == true) return null;
      return switch (r?['errorCode']) {
        'permission_disabled' => tr('Picture-in-picture is turned off for VyseTV in Android settings'),
        'android_version' => tr('Picture-in-picture needs Android 8 or newer'),
        'not_supported' => tr("This device doesn't do picture-in-picture"),
        _ => tr("Couldn't start picture-in-picture"),
      };
    } catch (_) {
      return tr("Couldn't start picture-in-picture");
    }
  }

  /// Leaves picture-in-picture (the desktop mini player, or Apple's PiP window).
  static Future<void> exit() async {
    if (_desktopMini) return _exitMini();
    if (!_system) return;
    try {
      await _channel.invokeMethod('exit');
    } catch (_) {}
  }

  /// While playing, going home shrinks the video instead of stopping it (Android and iOS
  /// handle this themselves once told the player is ready; a Mac when the player's window goes
  /// out of sight). Only with Settings' "Picture-in-picture when you leave" on (on unless
  /// turned off); turned off or on while the player is open, it is said again at once.
  static Future<void> setAutoReady(bool ready, {int width = 16, int height = 9}) async {
    if (!_system || !(await isSupported())) return;
    _autoAsked = (ready: ready, width: width, height: height);
    if (!_followingSetting) {
      _followingSetting = true;
      AppSettings.autoPip.addListener(() {
        final asked = _autoAsked;
        if (asked != null) unawaited(_sayAuto(asked.ready, asked.width, asked.height));
      });
    }
    await _sayAuto(ready, width, height);
  }

  static ({bool ready, int width, int height})? _autoAsked;
  static bool _followingSetting = false;

  static Future<void> _sayAuto(bool ready, int width, int height) async {
    try {
      await _channel.invokeMethod('setAutoPipReady', {'ready': ready && AppSettings.autoPip.value, 'width': width, 'height': height});
    } catch (_) {}
  }

  // ── desktop mini player ──

  static const _smallest = Size(200, 120);
  static Rect? _savedBounds;
  static Display? _savedOn;
  static bool _savedFullScreen = false;
  static bool _savedMaximized = false;

  static Future<String?> _enterMini(int width, int height) async {
    if (active.value) return null;
    try {
      _savedFullScreen = await windowManager.isFullScreen();
      _savedMaximized = await windowManager.isMaximized();
      if (_savedFullScreen) await windowManager.setFullScreen(false);
      if (_savedMaximized) await windowManager.unmaximize();
      _savedBounds = await windowManager.getBounds();

      // where it was left, unless that screen is gone
      _savedOn = await _displayAt(_times(_savedBounds!, _scale).center);
      final left = _left;
      final there = left == null ? null : await _displayAt(left.center);
      final display = there ?? _savedOn ?? await _primary();
      final area = display == null ? Offset.zero & const Size(1920, 1080) : _areaOf(display);
      final aspect = width > 0 && height > 0 ? (width / height).clamp(.5, 3.0) : 16 / 9;

      await windowManager.setMinimumSize(_smallest);
      await windowManager.setAlwaysOnTop(true);
      await _move(place(area, aspect, there == null ? null : _times(left!, 1 / _scaleOf(there))), display);
      active.value = true;
      return null;
    } catch (_) {
      await _exitMini();
      return tr("Couldn't shrink the window");
    }
  }

  static Future<void> _exitMini() async {
    if (!active.value) return;
    active.value = false;
    try {
      final now = _times(await windowManager.getBounds(), _scale);
      if (await _displayAt(now.center) != null && !await windowManager.isMaximized() && !await windowManager.isFullScreen()) {
        AppSettings.popoutPlace.set([now.left, now.top, now.width, now.height].map((v) => v.round()).join(','));
      }
    } catch (_) {}
    try {
      await windowManager.setAlwaysOnTop(false);
      await windowManager.setMinimumSize(const Size(400, 640)); // main.dart's
      final b = _savedBounds;
      if (b != null) await _move(b, _savedOn);
      if (_savedMaximized) await windowManager.maximize();
      if (_savedFullScreen) await windowManager.setFullScreen(true);
    } catch (_) {}
  }

  /// Where the small player was last left, as "left,top,width,height" in the screens' pixels:
  /// what else is measured here is in the scale of the screen it is on, and there two screens of
  /// different scales can overlap.
  static Rect? get _left {
    final n = [for (final v in AppSettings.popoutPlace.value.split(',')) double.tryParse(v)].nonNulls.toList();
    return n.length == 4 && n[2] > 0 && n[3] > 0 ? Rect.fromLTWH(n[0], n[1], n[2], n[3]) : null;
  }

  /// The small player on a screen's [area], at the picture's shape: about a fifth of it wide at
  /// the bottom right, or as wide as it was [left] and there. A picture of another shape keeps to
  /// the edges it was at, and all of it stays on the screen.
  @visibleForTesting
  static Rect place(Rect area, double aspect, [Rect? left]) {
    const margin = 24.0;
    var w = left == null ? (area.width * .22).clamp(320.0, 640.0) : left.width.clamp(math.min<double>(math.max(_smallest.width, _smallest.height * aspect), area.width), area.width);
    final tallest = left == null ? area.height - margin * 2 : area.height;
    if (w / aspect > tallest) w = tallest * aspect;
    final h = w / aspect;
    if (left == null) return Rect.fromLTWH(area.right - w - margin, area.bottom - h - margin, w, h);
    double along(double at, double size, double from, double room, double now) {
      final free = room - size;
      return from + (free <= 0 ? 0 : ((at - from) / free).clamp(0.0, 1.0)) * (room - now);
    }

    return Rect.fromLTWH(along(left.left, left.width, area.left, area.width, w), along(left.top, left.height, area.top, area.height, h), w, h);
  }

  /// Puts the window at [bounds] of the screen [to]. They are passed on in the scale of the screen
  /// the window is on, so to a screen with another scale it goes over first, and is measured there.
  static Future<void> _move(Rect bounds, Display? to) async {
    final ratio = to == null ? 1.0 : _scaleOf(to) / _scale;
    if ((ratio - 1).abs() > .01) {
      await windowManager.setBounds(_times(bounds, ratio));
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
    await windowManager.setBounds(whole(bounds, _scale));
  }

  /// [r] on whole pixels at [scale]. What sets the window drops what is behind the point, so 430
  /// that comes out as 429.9999 would be a pixel less each time the small player opens.
  @visibleForTesting
  static Rect whole(Rect r, double scale) {
    double at(double v) {
      final px = (v * scale).round();
      return (px + (px < 0 ? -.25 : .25)) / scale;
    }

    return Rect.fromLTWH(at(r.left), at(r.top), at(r.width), at(r.height));
  }

  static Rect _times(Rect r, double by) => Rect.fromLTWH(r.left * by, r.top * by, r.width * by, r.height * by);

  static double get _scale => WidgetsBinding.instance.platformDispatcher.implicitView?.devicePixelRatio ?? 1;
  static double _scaleOf(Display d) => (d.scaleFactor ?? 1).toDouble();
  static Rect _areaOf(Display d) => (d.visiblePosition ?? Offset.zero) & (d.visibleSize ?? d.size);

  /// The screen [point] (in pixels) is on.
  static Future<Display?> _displayAt(Offset point) async {
    try {
      for (final d in await screenRetriever.getAllDisplays()) {
        if (_times(_areaOf(d), _scaleOf(d)).contains(point)) return d;
      }
    } catch (_) {}
    return null;
  }

  static Future<Display?> _primary() async {
    try {
      return await screenRetriever.getPrimaryDisplay();
    } catch (_) {
      return null;
    }
  }
}
