import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Windows: the colour the window paints behind the app (windows/runner/flutter_window.cpp,
/// "vyse/window"). While the window is resized, Windows shows it where the picture hasn't caught
/// up yet; it was left unpainted and flashed white (2026-12-11). Nothing on other systems.
class WindowBackground {
  static const _channel = MethodChannel('vyse/window');
  static int? _sent;

  /// Sends [color] when it changed: the app's background, as the theme has it.
  static void follow(Color color) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return;
    final argb = color.toARGB32();
    if (argb == _sent) return;
    _sent = argb;
    _channel.invokeMethod<void>('background', argb).catchError((Object _) {});
  }
}
