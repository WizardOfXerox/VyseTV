// What went wrong as VyseTV started, written down. Two testers on Windows had VyseTV running with
// no window (2026-12-12) and there was nothing to tell why: what a start prints goes nowhere on
// a computer. So each step of the start that fails, or that the start is still waiting for after
// ten seconds, gets a line in %TEMP%\vyse_start.log (the temporary folder on a Mac or Linux),
// which keeps its last 200 lines.
//
// A line says which step, the kind of error and where in the code. It never carries the error's
// own text when that text can quote what was being read: a file that doesn't read as JSON is
// reported with a piece of the file, and the settings file holds sign-ins.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

abstract final class StartLog {
  static File? _file;
  static bool _opened = false;

  /// Where the log is.
  static String get path => '${Directory.systemTemp.path}${Platform.pathSeparator}vyse_start.log';

  static bool get _kept => !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  /// Writes [what] down, with the time.
  static void note(String what) {
    debugPrint('VyseTV start: $what');
    if (!_kept) return;
    try {
      final file = _file ??= File(path);
      if (!_opened) {
        _opened = true;
        _trim(file);
      }
      file.writeAsStringSync('${DateTime.now().toIso8601String().substring(0, 19)}  $what\n', mode: FileMode.append, flush: true);
    } catch (_) {}
  }

  /// A step of the start that failed: which, the kind of error, and the top of where it happened.
  static void failed(String step, Object error, StackTrace stack) => note('$step failed: ${describe(error)}${_where(stack)}');

  /// The error in a few words that can't carry what was being read.
  static String describe(Object error) {
    if (error is FormatException) return 'FormatException${error.offset == null ? '' : ' at ${error.offset}'}';
    if (error is FileSystemException) return 'FileSystemException (${error.osError?.errorCode ?? 'no code'})';
    final text = '$error'.replaceAll(RegExp(r'\s+'), ' ');
    return '${error.runtimeType}: ${text.length > 160 ? '${text.substring(0, 160)}...' : text}';
  }

  static String _where(StackTrace stack) {
    final frames = '$stack'.split('\n').where((l) => l.trim().isNotEmpty).take(4).map((l) => l.replaceAll(RegExp(r'\s+'), ' ').trim());
    return frames.isEmpty ? '' : '  [${frames.join(' | ')}]';
  }

  /// Runs [step] and waits for it. Whatever goes wrong in it is written down and the start goes
  /// on: nothing here may keep VyseTV from opening. A step still not done after ten seconds gets
  /// a line too, so a start that hangs says where.
  static Future<void> step(String name, FutureOr<void> Function() step) async {
    final slow = Timer(const Duration(seconds: 10), () => note('still waiting for $name after 10 s'));
    try {
      await step();
    } catch (e, s) {
      failed(name, e, s);
    } finally {
      slow.cancel();
    }
  }

  static void _trim(File file) {
    try {
      if (!file.existsSync()) return;
      final lines = file.readAsLinesSync();
      if (lines.length > 200) file.writeAsStringSync('${lines.sublist(lines.length - 150).join('\n')}\n', flush: true);
    } catch (_) {}
  }
}
