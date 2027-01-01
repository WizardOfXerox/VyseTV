import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/app_settings.dart';
import 'platform/desktop_window_layout.dart';
import 'tv_theme.dart' show tvLook;

/// Settings > Appearance > Interface size: the whole interface bigger or smaller, like a
/// browser's zoom. The app is laid out for a screen [AppSettings.uiScale] percent of the real
/// one's points (bigger: fewer points, so everything is drawn larger; smaller: more of them) and
/// drawn scaled to fill the real screen. Everything keeps its proportions, menus and sheets
/// included; pictures are decoded for the pixels they really cover. At 100% the scale is the
/// identity: nothing is drawn differently.
///
/// On a computer, Ctrl with + or - steps through the sizes, and Ctrl+0 goes back to 100%.
class InterfaceScale extends StatelessWidget {
  const InterfaceScale({super.key, required this.child});
  final Widget child;

  /// The sizes offered, in percent.
  ///
  /// Past 150% is for a TV: one that reports its panel's pixels as points (a 1080p set gives a
  /// 1920x1080 screen, a 4K one 3840x2160) leaves 150% drawing icons at phone size across a room.
  static const steps = [75, 85, 100, 115, 130, 150, 175, 200, 250, 300];

  /// The scale in use (1 at 100%), for what measures in the real screen's points.
  static double get factor => AppSettings.uiScale.value / 100;

  /// A point in the window (a pointer's place, a control's localToGlobal) where it is in the
  /// app's own space, where menus and the like are laid out: the window's at 100%. (The app is
  /// drawn scaled from the top left corner, so it is the window's divided by the scale: a menu
  /// placed at the window's point opened away from what was pressed at any other size.)
  static Offset inApp(Offset window) {
    final s = factor.clamp(.5, 3.0);
    return s == 1 ? window : window / s;
  }

  /// One size bigger ([dir] 1) or smaller (-1).
  static void step(int dir) {
    final now = AppSettings.uiScale.value;
    final next = dir > 0 ? steps.where((s) => s > now) : steps.reversed.where((s) => s < now);
    if (next.isNotEmpty) AppSettings.uiScale.set(next.first);
  }

  static bool get _keys =>
      !kIsWeb &&
      !tvLook &&
      switch (defaultTargetPlatform) {
        TargetPlatform.windows || TargetPlatform.macOS || TargetPlatform.linux => true,
        _ => false,
      };

  @override
  Widget build(BuildContext context) {
    final mac = defaultTargetPlatform == TargetPlatform.macOS;
    SingleActivator key(LogicalKeyboardKey k, {bool shift = false}) => SingleActivator(k, control: !mac, meta: mac, shift: shift);
    // (the same widgets whatever the size, so nothing under it is built anew when it changes)
    return CallbackShortcuts(
      bindings: !_keys
          ? const {}
          : {
              key(LogicalKeyboardKey.equal): () => step(1),
              key(LogicalKeyboardKey.equal, shift: true): () => step(1),
              key(LogicalKeyboardKey.add): () => step(1),
              key(LogicalKeyboardKey.numpadAdd): () => step(1),
              key(LogicalKeyboardKey.minus): () => step(-1),
              key(LogicalKeyboardKey.numpadSubtract): () => step(-1),
              key(LogicalKeyboardKey.digit0): () => AppSettings.uiScale.set(100),
              key(LogicalKeyboardKey.numpad0): () => AppSettings.uiScale.set(100),
              const SingleActivator(LogicalKeyboardKey.f11): () => DesktopWindowLayout.toggleFullScreen(),
            },
      child: ValueListenableBuilder<int>(
        valueListenable: AppSettings.uiScale,
        builder: (context, percent, _) {
          final s = (percent / 100).clamp(.5, 3.0);
          final mq = MediaQuery.of(context);
          if (s == 1) return child;
          final size = mq.size / s;
          return MediaQuery(
            data: mq.copyWith(
              size: size,
              devicePixelRatio: mq.devicePixelRatio * s,
              padding: mq.padding / s,
              viewPadding: mq.viewPadding / s,
              viewInsets: mq.viewInsets / s,
              systemGestureInsets: mq.systemGestureInsets / s,
            ),
            // (scaled by a FittedBox, whose child really is the bigger or smaller size: a
            // Transform over an OverflowBox kept the screen's own size under the transform, so
            // below 100% a tap on the bottom or right of the screen, mapped past it, reached
            // nothing: the navbar and Settings were out of reach)
            child: FittedBox(
              fit: BoxFit.fill,
              alignment: Alignment.topLeft,
              child: SizedBox(width: size.width, height: size.height, child: child),
            ),
          );
        },
      ),
    );
  }
}
