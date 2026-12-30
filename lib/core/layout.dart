import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'platform/platform_detector.dart' show PlatformDetector;
import 'platform/tizen_tv.dart';

/// A desktop with a window of its own. (An LG or a Samsung TV runs Linux too, and has none.)
bool get isDesktopNative =>
    !kIsWeb &&
    !LinuxTv.isTv &&
    (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS);

bool get isMacNative => !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

/// Windows and Linux draw their own min/max/close; macOS keeps its traffic lights.
bool get hasCustomWindowButtons => isDesktopNative && !isMacNative;

/// Whether the Mac window is full screen, from the window's own events (main.dart). However it
/// got there: the green button, or a player's full screen button.
final macFullScreen = ValueNotifier<bool>(false);

/// Whether the app's window fills the screen, on any computer (main.dart): the window bar that
/// pages without their own get steps aside.
final windowFullScreen = ValueNotifier<bool>(false);

/// Sits above every page so they follow [macFullScreen]: in full screen a Mac takes its traffic
/// lights away, and the strip kept free for them at the top goes with them.
class MacFullScreenScope extends InheritedNotifier<ValueNotifier<bool>> {
  MacFullScreenScope({super.key, required super.child}) : super(notifier: macFullScreen);

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<MacFullScreenScope>()?.notifier?.value ?? false;
}

enum FormFactor { phone, tablet, desktop }

/// Whether players show a volume control and remember a volume of their own. Not on a TV: its
/// remote sets the volume, and a player there plays at full volume.
bool get playersHaveVolume => !PlatformDetector.isTV();

/// Whether a player can be shrunk to a small window that stays over the app while you do
/// something else (its arrow-down button, or M). Not on a TV: nothing floats over a TV's pages.
/// There is no pointer to move the window or put it away with, and the video is on a surface
/// of its own behind the interface, of which a small window shows a corner, not the picture
/// made smaller (testers saw a black square with the bottom of the film cut off).
bool get playersCanMinimize => !PlatformDetector.isTV();

/// Pages that need the whole phone screen (chats, rooms) raise this while open; the phone's
/// bottom tab bar stays hidden while it's above zero.
final hideBottomBar = ValueNotifier<int>(0);

/// A page showing something over the whole window (a room's watch party in full screen): the
/// shell's rail, bars and glow step aside while it's above zero.
final fullWindow = ValueNotifier<int>(0);

/// A part of the window that lays out its own pages (the music frame, beside its sidebar):
/// pages inside start [inset] from its left edge, with no window chrome above them.
class LayoutFrame extends InheritedWidget {
  const LayoutFrame({super.key, required this.inset, required super.child});
  final double inset;

  static LayoutFrame? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<LayoutFrame>();

  @override
  bool updateShouldNotify(LayoutFrame old) => old.inset != inset;
}

class Layout {
  static const railCollapsed = 72.0;
  static const railExpanded = 280.0;

  static FormFactor of(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final w = size.width;
    if (w < 640) return FormFactor.phone;
    // Phones in landscape keep phone navigation instead of collapsing vertically into a tablet rail,
    // while unfolded foldables (e.g. Z Fold ~674dp+) and tablets use tablet layout.
    if (size.shortestSide < 520 &&
        (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS)) {
      return FormFactor.phone;
    }
    if (w < 1100) return FormFactor.tablet;
    return FormFactor.desktop;
  }

  static bool isPhone(BuildContext context) => of(context) == FormFactor.phone;

  static bool isLandscape(BuildContext context) {
    final s = MediaQuery.sizeOf(context);
    return s.width > s.height;
  }

  static bool isShort(BuildContext context) => MediaQuery.sizeOf(context).height < 520;

  static bool isLandscapePhone(BuildContext context) => isPhone(context) && isLandscape(context) && MediaQuery.sizeOf(context).width >= 560;

  static bool isLargeDesktop(BuildContext context) => MediaQuery.sizeOf(context).width >= 1600;

  /// Bottom clearance reserved for the phone tab bar (compact on short landscape phones).
  static double phoneBarClearance(BuildContext context) => isShort(context) ? 58 : 88;

  /// Left edge of page content, clearing the floating rail.
  static double inset(BuildContext context) => LayoutFrame.of(context)?.inset ?? switch (of(context)) {
        FormFactor.phone => 16,
        FormFactor.tablet => railCollapsed + 24,
        FormFactor.desktop => railCollapsed + 38,
      };

  /// Space eaten at the top by window chrome or the status bar.
  static double topChrome(BuildContext context) => LayoutFrame.of(context) != null ? 0 : windowChrome(context);

  /// Window chrome / status bar only (same as [topChrome] now that the nav lives in the rail).
  static double windowChrome(BuildContext context) {
    if (hasCustomWindowButtons) return 36;
    if (isMacNative) return MacFullScreenScope.of(context) ? 0 : 28;
    return MediaQuery.paddingOf(context).top;
  }
}
