import 'dart:async';

import 'package:wakelock_plus/wakelock_plus.dart';

import 'apple_tv.dart';
import 'tizen_tv.dart';
import 'webos.dart';
import 'webos_window.dart';

/// Coordinates screen wake-lock requests across independent owners (video playback,
/// keep-awake-idle setting, novel reader) so releasing one never drops another's active lock.
abstract final class AppWakelock {
  static final _reasons = <String>{};
  static bool _held = false;

  static void set(String reason, bool on) {
    if (on) {
      _reasons.add(reason);
    } else {
      _reasons.remove(reason);
    }
    final want = _reasons.isNotEmpty;
    if (want == _held) return;
    _held = want;
    if (WebOS.isTv) {
      unawaited(WebosWindow.keepAwake(want));
      return;
    }
    if (LinuxTv.isTv) return;
    if (AppleTv.isTv) {
      unawaited(AppleTv.keepAwake(want));
      return;
    }
    unawaited((want ? WakelockPlus.enable() : WakelockPlus.disable()).catchError((Object _) {}));
  }
}
