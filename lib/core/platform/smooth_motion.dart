// Settings > Appearance > Smooth motion: on an Android phone or tablet, the screen's fastest
// refresh rate (90 or 120 Hz) while VyseTV is in front; most phones hold an app to 60 Hz
// unless it asks. MainActivity asks with the window's preferredRefreshRate on the "vyse/display"
// channel, and again each time the app comes back to the front. (It used to be asked once, as
// the app started, with the window's display mode, which the player puts back to the screen's
// default when a video closes: after the first video the app was at 60 Hz again.) Never on a
// TV, where a mode change renegotiates HDMI. An iPhone or iPad with ProMotion runs at 120 Hz
// already (Info.plist); a computer draws at its screen's rate.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../data/app_settings.dart';
import 'platform_detector.dart';

abstract final class SmoothMotion {
  static const _channel = MethodChannel('vyse/display');

  /// Whether this device has the setting: an Android phone or tablet.
  static bool get offered => !kIsWeb && defaultTargetPlatform == TargetPlatform.android && !PlatformDetector.isTV();

  /// Tells the window now, and whenever the setting changes.
  static void start() {
    if (!offered) return;
    _tell();
    AppSettings.smoothMotion.addListener(_tell);
  }

  static void _tell() => unawaited(_channel.invokeMethod<void>('highRefresh', AppSettings.smoothMotion.value).catchError((Object _) {}));
}
