import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Reads active subtitle lines aloud (Accessibility / AI Voice Subtitle Reader) without any external
/// plugin dependency: Android TextToSpeech via `vyse/tts`, Windows System.Speech, macOS `say`,
/// or Linux `spd-say` / `espeak-ng`.
class SubtitleTts {
  static const _channel = MethodChannel('vyse/tts');
  static final enabled = ValueNotifier<bool>(false);
  static String _lastSpoken = '';
  static Process? _proc;

  /// Native/desktop TTS engines supported on Android, Windows, macOS, and Linux.
  static bool get supported => !kIsWeb && (Platform.isAndroid || Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  static void toggle() => setEnabled(!enabled.value);

  static void setEnabled(bool value) {
    if (enabled.value == value) return;
    enabled.value = value;
    if (!value) stop();
  }

  /// Speaks [rawLine] when enabled and distinct from the previous spoken line.
  static Future<void> speakCue(String rawLine) async {
    if (!enabled.value || kIsWeb) return;
    final clean = _cleanText(rawLine);
    if (clean.isEmpty || clean == _lastSpoken) return;
    _lastSpoken = clean;
    await stopProcessOnly();
    try {
      if (Platform.isAndroid) {
        await _channel.invokeMethod<void>('speak', {'text': clean});
        return;
      }
      if (Platform.isWindows) {
        final escaped = clean.replaceAll("'", "''");
        _proc = await Process.start(
          'powershell.exe',
          [
            '-NoProfile',
            '-NonInteractive',
            '-WindowStyle',
            'Hidden',
            '-Command',
            "Add-Type -AssemblyName System.Speech; (New-Object System.Speech.Synthesis.SpeechSynthesizer).Speak('$escaped')",
          ],
          mode: ProcessStartMode.normal,
        );
        return;
      }
      if (Platform.isMacOS) {
        _proc = await Process.start('say', [clean]);
        return;
      }
      if (Platform.isLinux) {
        _proc = await Process.start('spd-say', [clean]).catchError((Object _) => Process.start('espeak-ng', [clean]));
      }
    } catch (_) {}
  }

  static Future<void> stop() async {
    _lastSpoken = '';
    await stopProcessOnly();
    if (!kIsWeb && Platform.isAndroid) {
      try {
        await _channel.invokeMethod<void>('stop');
      } catch (_) {}
    }
  }

  static Future<void> stopProcessOnly() async {
    try {
      _proc?.kill();
    } catch (_) {}
    _proc = null;
  }

  static String _cleanText(String s) => s
      .replaceAll(RegExp(r'\{\\[^}]*\}'), '') // ASS override tags
      .replaceAll(RegExp(r'<[^>]+>'), ' ') // HTML / VTT formatting tags
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}
