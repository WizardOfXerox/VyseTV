import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import '../layout.dart';

/// Multi-screen window geometry, proportional default sizing (720p..4K), and
/// Steam Game Mode / Gamescope fullscreen handling for desktop platforms.
abstract final class DesktopWindowLayout {
  static const _prefsKey = 'desktop.window.bounds';
  static const minWindowSize = Size(400, 640);
  static Timer? _saveDebounce;

  /// True when launched inside SteamOS Game Mode / Gamescope / Big Picture compositor.
  static bool isGameModeEnvironment([Map<String, String>? env]) {
    final e = env ?? Platform.environment;
    for (final key in const ['GAMESCOPE_WAYLAND_DISPLAY', 'SteamTenfoot', 'SteamGamepadUI', 'STEAM_GAMEPADUI']) {
      if ((e[key] ?? '').trim().isNotEmpty) return true;
    }
    return false;
  }

  /// Proportional initial window size for [displaySize], keeping small laptop panels
  /// unclipped while opening cleanly sized on 1440p, 4K, and ultrawide monitors.
  static Size defaultWindowSizeForDisplay(Size displaySize) {
    final maxW = (displaySize.width * 0.94).clamp(minWindowSize.width, 3840.0);
    final maxH = (displaySize.height * 0.94).clamp(minWindowSize.height, 2160.0);
    final w = (displaySize.width * 0.80).clamp(960.0, 2320.0).clamp(minWindowSize.width, maxW);
    final h = (displaySize.height * 0.82).clamp(640.0, 1360.0).clamp(minWindowSize.height, maxH);
    return Size(w.roundToDouble(), h.roundToDouble());
  }

  /// Fits [saved] window bounds cleanly inside the matching connected display in [displays],
  /// or returns a centered default rect on the primary display when disconnected/unset.
  static Rect resolveBoundsForDisplays({
    Rect? saved,
    required List<Rect> displays,
    Size fallbackDisplay = const Size(1920, 1080),
  }) {
    final areas = displays.isNotEmpty
        ? displays
        : <Rect>[Offset.zero & fallbackDisplay];

    if (saved == null || saved.width < minWindowSize.width || saved.height < minWindowSize.height) {
      final primary = areas.first;
      final size = defaultWindowSizeForDisplay(primary.size);
      return Rect.fromCenter(center: primary.center, width: size.width, height: size.height);
    }

    // Pick the connected display containing the saved center, or largest intersection area, else primary.
    Rect target = areas.first;
    final centerHit = areas.where((d) => d.contains(saved.center));
    if (centerHit.isNotEmpty) {
      target = centerHit.first;
    } else {
      double bestArea = 0;
      for (final d in areas) {
        final inter = saved.intersect(d);
        if (!inter.isEmpty) {
          final a = inter.width * inter.height;
          if (a > bestArea) {
            bestArea = a;
            target = d;
          }
        }
      }
    }

    final w = saved.width.clamp(minWindowSize.width, target.width);
    final h = saved.height.clamp(minWindowSize.height, target.height);
    final maxLeft = (target.right - w).clamp(target.left, target.right);
    final maxTop = (target.bottom - h).clamp(target.top, target.bottom);
    final left = saved.left.clamp(target.left, maxLeft);
    final top = saved.top.clamp(target.top, maxTop);
    return Rect.fromLTWH(left.roundToDouble(), top.roundToDouble(), w.roundToDouble(), h.roundToDouble());
  }

  static Future<({List<Rect> areas, Size primarySize})> _connectedDisplays() async {
    try {
      final all = await screenRetriever.getAllDisplays();
      final primary = await screenRetriever.getPrimaryDisplay();
      Rect rectOf(Display d) {
        final pos = d.visiblePosition ?? Offset.zero;
        final sz = d.visibleSize ?? d.size;
        return Rect.fromLTWH(pos.dx, pos.dy, sz.width, sz.height);
      }
      final areas = <Rect>[
        rectOf(primary),
        for (final d in all)
          if (d.id != primary.id) rectOf(d),
      ];
      final pSize = primary.visibleSize ?? primary.size;
      return (areas: areas, primarySize: pSize);
    } catch (_) {
      return (areas: const <Rect>[], primarySize: const Size(1920, 1080));
    }
  }

  static Future<({Rect? bounds, bool maximized})> _loadSaved() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return (bounds: null, maximized: false);
      final map = json.decode(raw);
      if (map is! Map) return (bounds: null, maximized: false);
      final x = (map['x'] as num?)?.toDouble();
      final y = (map['y'] as num?)?.toDouble();
      final w = (map['w'] as num?)?.toDouble();
      final h = (map['h'] as num?)?.toDouble();
      final max = map['max'] == true;
      if (x == null || y == null || w == null || h == null) return (bounds: null, maximized: max);
      return (bounds: Rect.fromLTWH(x, y, w, h), maximized: max);
    } catch (_) {
      return (bounds: null, maximized: false);
    }
  }

  /// Initializes and shows the desktop window without overriding native fullscreen in Game Mode
  /// and sizing cleanly for any primary or multi-monitor setup.
  static Future<void> initialize({required Color backgroundColor, String title = 'VyseTV'}) async {
    await windowManager.ensureInitialized();
    final gameMode = isGameModeEnvironment();
    bool alreadyFullScreen = false;
    try {
      alreadyFullScreen = await windowManager.isFullScreen();
    } catch (_) {}

    final fullStart = gameMode || alreadyFullScreen;
    final displays = await _connectedDisplays();
    final saved = await _loadSaved();
    final initialRect = fullStart
        ? null
        : resolveBoundsForDisplays(
            saved: saved.bounds,
            displays: displays.areas,
            fallbackDisplay: displays.primarySize,
          );

    final options = WindowOptions(
      title: title,
      size: initialRect?.size,
      minimumSize: minWindowSize,
      center: initialRect == null && !fullStart,
      backgroundColor: backgroundColor,
      titleBarStyle: TitleBarStyle.hidden,
    );

    windowManager.waitUntilReadyToShow(options, () async {
      if (!fullStart && initialRect != null) {
        try {
          await windowManager.setBounds(initialRect);
        } catch (_) {}
      }
      await windowManager.show();
      await windowManager.focus();
      if (fullStart) {
        try {
          await windowManager.setFullScreen(true);
        } catch (_) {}
        windowFullScreen.value = true;
      } else if (saved.maximized) {
        try {
          await windowManager.maximize();
        } catch (_) {}
      }
      if (isMacNative) {
        try {
          macFullScreen.value = await windowManager.isFullScreen();
        } catch (_) {}
      }
    });
  }

  /// Toggles native window fullscreen cleanly (used by F11 & top-right Fullscreen control).
  static Future<void> toggleFullScreen() async {
    try {
      final full = await windowManager.isFullScreen();
      await windowManager.setFullScreen(!full);
      windowFullScreen.value = !full;
      if (isMacNative) macFullScreen.value = !full;
    } catch (_) {}
  }

  /// Toggles maximize/restore; if the compositor ignores maximize (such as Steam Gamescope
  /// or some tiling Wayland sessions), falls back to toggling fullscreen instead.
  static Future<void> toggleMaximizeOrFullScreen() async {
    try {
      if (await windowManager.isFullScreen()) {
        await windowManager.setFullScreen(false);
        windowFullScreen.value = false;
        return;
      }
      if (await windowManager.isMaximized()) {
        await windowManager.unmaximize();
        return;
      }
      final before = await windowManager.getBounds();
      await windowManager.maximize();
      await Future<void>.delayed(const Duration(milliseconds: 120));
      final nowMax = await windowManager.isMaximized();
      final after = await windowManager.getBounds();
      if (!nowMax && (after.width - before.width).abs() < 8 && (after.height - before.height).abs() < 8) {
        await windowManager.setFullScreen(true);
        windowFullScreen.value = true;
      }
    } catch (_) {}
  }

  /// Debounced save of current monitor/bounds so multi-monitor placement persists across launches.
  static void scheduleSaveBounds() {
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 400), () async {
      try {
        if (await windowManager.isFullScreen() || await windowManager.isMinimized()) return;
        final max = await windowManager.isMaximized();
        final prefs = await SharedPreferences.getInstance();
        if (max) {
          final prev = await _loadSaved();
          final b = prev.bounds;
          await prefs.setString(
            _prefsKey,
            json.encode({
              if (b != null) ...{'x': b.left, 'y': b.top, 'w': b.width, 'h': b.height},
              'max': true,
            }),
          );
          return;
        }
        final b = await windowManager.getBounds();
        if (b.width < minWindowSize.width || b.height < minWindowSize.height) return;
        await prefs.setString(
          _prefsKey,
          json.encode({'x': b.left, 'y': b.top, 'w': b.width, 'h': b.height, 'max': false}),
        );
      } catch (_) {}
    });
  }
}
