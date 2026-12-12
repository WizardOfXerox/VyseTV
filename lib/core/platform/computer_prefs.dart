import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
// shared_preferences' own platform interface (the store behind SharedPreferences and
// SharedPreferencesAsync). It comes with shared_preferences, at the version pubspec.lock pins.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/types.dart';

import '../logs/start_log.dart';
import 'tizen_tv.dart' show LinuxTv;

/// How a settings file that didn't read was dealt with as VyseTV started.
enum PrefsRepairKind {
  /// What could still be read from the file was kept (and the copy filled in the rest).
  salvaged,

  /// Nothing in the file could be read: the copy made at an earlier start was used.
  fromCopy,

  /// Nothing could be read and there was no copy: VyseTV started as new.
  startedNew,
}

class PrefsRepair {
  const PrefsRepair(this.kind, this.kept);
  final PrefsRepairKind kind;

  /// How many saved values VyseTV started with.
  final int kept;
}

/// The saved settings on a computer, kept so their file can never keep VyseTV from opening.
///
/// On Windows and Linux shared_preferences keeps everything in one file, shared_preferences.json
/// in VyseTV's data folder. Its own store there writes the whole file over itself for every
/// change, and reads it at the start with nothing to fall back on. A file caught half-written
/// (the power going, a laptop's battery, an antivirus stepping in, two copies of VyseTV writing
/// at once) no longer reads. Every setting is read before the first page is drawn, and the
/// window only shows once a page is drawn: so VyseTV ran without ever showing its window, at
/// every start, until the file was deleted by hand (two testers on Windows, 2026-12-12: "it
/// doesn't open, but it's there in Task Manager"; a file cut short did exactly that here).
///
/// So on a computer VyseTV keeps that same file itself:
///
///  * A change is written to a new file beside it, which then takes the file's place in one
///    step: the file is the old one or the new one, whole, never part of each. Changes made
///    together are written once.
///  * A copy of a file that read well is kept beside it (`.bak`), made once at each start.
///  * A file that doesn't read is not the end. What can still be read from it is kept (a file
///    cut short still has nearly everything), the copy fills in the rest, the damaged file is
///    set aside (`.damaged`) and VyseTV opens.
///
/// Both of shared_preferences' APIs go through it and share one set of values. (The package's
/// own two stores each kept their own and each wrote the whole file from it, so a change made
/// through one was undone by the next change through the other.)
class ComputerPrefs extends SharedPreferencesStorePlatform {
  ComputerPrefs({Future<Directory> Function()? folder}) : _folder = folder ?? getApplicationSupportDirectory;

  /// Puts this in place of the store shared_preferences registered, for both of its APIs.
  /// Called once, first thing as the app starts on Windows or Linux (not on an LG or a Samsung
  /// TV: theirs are kept the TV's own way).
  static void install() {
    if (kIsWeb || !(Platform.isWindows || Platform.isLinux) || LinuxTv.isTv) return;
    if (SharedPreferencesStorePlatform.instance is ComputerPrefs) return;
    final store = ComputerPrefs();
    SharedPreferencesStorePlatform.instance = store;
    SharedPreferencesAsyncPlatform.instance = ComputerPrefsAsync(store);
  }

  /// The file's name in VyseTV's data folder: the one shared_preferences has always used there.
  static const fileName = 'shared_preferences.json';

  /// Set when the file didn't read as VyseTV started, and how that was dealt with.
  static PrefsRepair? repair;

  final Future<Directory> Function() _folder;
  final _data = <String, Object>{};
  Future<void>? _loaded;
  File? _file;

  /// The file could not even be opened (something else holds it): its values are not known, so
  /// nothing is written over them. What changes lasts until VyseTV closes.
  var _leaveFileAlone = false;
  var _unsaved = false;
  Completer<bool>? _writing;

  /// Done once this start's copy of the file has been made (or didn't need making).
  @visibleForTesting
  Future<void> copyMade = Future<void>.value();

  /// How many times the file has been written (tests).
  @visibleForTesting
  int writes = 0;

  // ── reading ──

  Future<void> _ready() => _loaded ??= _load();

  Future<void> _load() async {
    try {
      final dir = await _folder();
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final file = _file = File('${dir.path}${Platform.pathSeparator}$fileName');
      _sweep(dir);
      if (!file.existsSync()) return; // the first start
      List<int>? bytes;
      for (var attempt = 0; bytes == null && attempt < 6; attempt++) {
        try {
          bytes = file.readAsBytesSync();
        } on FileSystemException catch (e) {
          if (attempt == 5) {
            _leaveFileAlone = true;
            StartLog.note('the settings file could not be opened (${StartLog.describe(e)}): started without it, and left it as it is');
            return;
          }
          await Future<void>.delayed(const Duration(milliseconds: 150));
        }
      }
      _take(file, bytes!);
    } catch (e, s) {
      // nowhere to keep them: the settings last until VyseTV closes
      _file = null;
      StartLog.failed('the settings folder', e, s);
    }
  }

  void _take(File file, List<int> bytes) {
    final whole = bytes.isEmpty ? null : readWhole(bytes);
    if (whole != null) {
      _data.addAll(whole);
      copyMade = _keepCopy(file, bytes);
      return;
    }
    // It doesn't read. (An empty file is one caught between being emptied and being written.)
    Map<String, Object>? copy;
    try {
      final bak = File('${file.path}.bak');
      if (bak.existsSync()) copy = readWhole(bak.readAsBytesSync());
    } catch (_) {}
    if (bytes.isEmpty && copy == null) return; // nothing was ever saved
    final salvaged = bytes.isEmpty ? const <String, Object>{} : salvage(bytes);
    if (copy != null) _data.addAll(copy);
    _data.addAll(salvaged);
    final kind = salvaged.isNotEmpty ? PrefsRepairKind.salvaged : (copy != null ? PrefsRepairKind.fromCopy : PrefsRepairKind.startedNew);
    repair = PrefsRepair(kind, _data.length);
    StartLog.note(
      'the settings file did not read (${_shape(bytes)}): ${salvaged.length} values read from it, '
      '${copy == null ? 'no copy' : 'a copy with ${copy.length}'}; started with ${_data.length}',
    );
    if (bytes.isNotEmpty) {
      try {
        file.copySync('${file.path}.damaged');
      } catch (_) {}
    }
    _write(); // it reads again from here on
  }

  /// A few measurements of a file that didn't read, none of them a piece of it.
  static String _shape(List<int> bytes) {
    if (bytes.isEmpty) return 'empty';
    final zeros = bytes.every((b) => b == 0);
    var text = true;
    try {
      utf8.decode(bytes);
    } on FormatException {
      text = false;
    }
    return '${bytes.length} bytes${zeros ? ', every one zero' : (text ? '' : ', not text')}';
  }

  /// The file's values when the whole of it reads, null when it doesn't.
  @visibleForTesting
  static Map<String, Object>? readWhole(List<int> bytes) {
    try {
      final j = const Utf8Decoder().fuse(const JsonDecoder()).convert(bytes);
      return j is Map ? _plainAll(j) : null;
    } catch (_) {
      return null;
    }
  }

  static Map<String, Object> _plainAll(Map<dynamic, dynamic> j) {
    final out = <String, Object>{};
    for (final e in j.entries) {
      final v = _plain(e.value);
      if (e.key is String && v != null) out[e.key as String] = v;
    }
    return out;
  }

  /// The value as the store keeps it: a bool, int, double, String or `List<String>` (null: none
  /// of those, or a number the file can't hold).
  static Object? _plain(Object? v) => switch (v) {
    bool() || int() || String() => v,
    double d => d.isFinite ? d : null,
    List<dynamic> l => <String>[for (final x in l) x is String ? x : '$x'],
    _ => null,
  };

  static bool _same(Object? a, Object? b) => a is List && b is List ? listEquals(a, b) : a == b;

  /// What can still be read from a file that doesn't read as a whole: each `"name": value` from
  /// the top, up to the first one that is damaged or cut short. (The file is one flat list of
  /// them. One cut short loses its tail; one written by two copies of VyseTV at once is a whole
  /// list with the end of another after it.)
  @visibleForTesting
  static Map<String, Object> salvage(List<int> bytes) {
    final out = <String, Object>{};
    final s = utf8.decode(bytes, allowMalformed: true);
    var i = _skipSpace(s, 0);
    if (i >= s.length || s.codeUnitAt(i) != 0x7B /* { */) return out;
    i++;
    while (true) {
      final keyStart = _skipSpace(s, i);
      if (keyStart >= s.length || s.codeUnitAt(keyStart) != 0x22 /* " */) break;
      final keyEnd = _stringEnd(s, keyStart);
      if (keyEnd < 0) break;
      final colon = _skipSpace(s, keyEnd);
      if (colon >= s.length || s.codeUnitAt(colon) != 0x3A /* : */) break;
      final from = _skipSpace(s, colon + 1);
      final to = _valueEnd(s, from);
      if (to < 0) break;
      // (only a value with something after it is whole: 12 may be the start of 1234)
      final next = _skipSpace(s, to);
      if (next >= s.length) break;
      final after = s.codeUnitAt(next);
      if (after != 0x2C /* , */ && after != 0x7D /* } */) break;
      try {
        final key = json.decode(s.substring(keyStart, keyEnd));
        final value = _plain(json.decode(s.substring(from, to)));
        if (key is String && value != null) out[key] = value;
      } catch (_) {
        break;
      }
      if (after == 0x7D) break; // the end of the list: what follows is not ours
      i = next + 1;
    }
    return out;
  }

  static int _skipSpace(String s, int i) {
    while (i < s.length) {
      final c = s.codeUnitAt(i);
      if (c != 0x20 && c != 0x0A && c != 0x0D && c != 0x09) break;
      i++;
    }
    return i;
  }

  /// [i] is at a string's opening quote: the place just after its closing one, or -1.
  static int _stringEnd(String s, int i) {
    for (var j = i + 1; j < s.length; j++) {
      final c = s.codeUnitAt(j);
      if (c == 0x5C /* \ */) {
        j++;
      } else if (c == 0x22) {
        return j + 1;
      }
    }
    return -1;
  }

  /// The place just after the value that starts at [i], or -1 when it has no end.
  static int _valueEnd(String s, int i) {
    if (i >= s.length) return -1;
    final c = s.codeUnitAt(i);
    if (c == 0x22) return _stringEnd(s, i);
    if (c == 0x5B /* [ */ || c == 0x7B) {
      var depth = 0;
      var j = i;
      while (j < s.length) {
        final d = s.codeUnitAt(j);
        if (d == 0x22) {
          j = _stringEnd(s, j);
          if (j < 0) return -1;
          continue;
        }
        if (d == 0x5B || d == 0x7B) depth++;
        if (d == 0x5D /* ] */ || d == 0x7D) {
          depth--;
          if (depth == 0) return j + 1;
        }
        j++;
      }
      return -1;
    }
    // a number, true or false: up to the comma, the brace or the space after it
    var j = i;
    while (j < s.length) {
      final d = s.codeUnitAt(j);
      if (d == 0x2C || d == 0x7D || d == 0x5D || d <= 0x20) break;
      j++;
    }
    return j > i ? j : -1;
  }

  // ── writing ──

  /// The copy of a file that read well, for a start that finds the file damaged: written off the
  /// interface's thread, all the way to the disk, and put in place in one step.
  Future<void> _keepCopy(File file, List<int> bytes) async {
    try {
      final tmp = File('${file.path}.bak.$pid.tmp');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename('${file.path}.bak');
    } catch (_) {}
  }

  /// Leftovers of writes that never finished (VyseTV ended between writing and moving).
  void _sweep(Directory dir) {
    try {
      final old = DateTime.now().subtract(const Duration(minutes: 2));
      for (final e in dir.listSync(followLinks: false)) {
        if (e is! File) continue;
        final name = e.path.substring(e.path.lastIndexOf(Platform.pathSeparator) + 1);
        if (!name.startsWith('$fileName.') || !name.endsWith('.tmp')) continue;
        try {
          if (e.statSync().modified.isBefore(old)) e.deleteSync();
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// Writes the file after a change: once for all the changes made together (before anything
  /// else gets a turn), true once it is written.
  Future<bool> _changed() {
    final waiting = _writing;
    if (waiting != null) return waiting.future;
    final done = _writing = Completer<bool>();
    scheduleMicrotask(() {
      _writing = null;
      done.complete(_write());
    });
    return done.future;
  }

  bool _write() {
    final file = _file;
    if (file == null || _leaveFileAlone) return false;
    try {
      final bytes = JsonUtf8Encoder().convert(_data);
      final tmp = File('${file.path}.$pid.tmp');
      tmp.writeAsBytesSync(bytes);
      var moved = false;
      for (var attempt = 0; !moved && attempt < 5; attempt++) {
        try {
          tmp.renameSync(file.path);
          moved = true;
        } on FileSystemException {
          // (something has the file open this instant: another copy of VyseTV reading it, an
          // antivirus)
          if (attempt < 4) sleep(const Duration(milliseconds: 3));
        }
      }
      if (!moved) {
        // still held: written over itself, the package's own way, sooner than not at all
        file.writeAsBytesSync(bytes);
        try {
          tmp.deleteSync();
        } catch (_) {}
      }
      writes++;
      _unsaved = false;
      return true;
    } catch (e) {
      _unsaved = true; // tried again with the next change
      debugPrint('Settings: the file could not be written: ${StartLog.describe(e)}');
      return false;
    }
  }

  // ── what both APIs ask ──

  Future<Object?> _read(String key) async {
    await _ready();
    final v = _data[key];
    return v is List<String> ? List<String>.of(v) : v;
  }

  Future<Map<String, Object>> _where(bool Function(String key) wanted) async {
    await _ready();
    return {
      for (final e in _data.entries)
        if (wanted(e.key)) e.key: e.value is List<String> ? List<String>.of(e.value as List<String>) : e.value,
    };
  }

  Future<bool> _set(String key, Object value) async {
    await _ready();
    final v = _plain(value);
    // (not a value the file can hold, a number that isn't one say: not kept, and the caller is told)
    if (v == null) return false;
    if (!_unsaved && _data.containsKey(key) && _same(_data[key], v)) return true; // as it was: nothing to write
    _data[key] = v is List<String> ? List<String>.of(v) : v;
    return _changed();
  }

  Future<bool> _forget(Iterable<String> keys) async {
    await _ready();
    var gone = false;
    for (final k in keys.toList()) {
      if (_data.remove(k) != null) gone = true;
    }
    if (!gone && !_unsaved) return true;
    return _changed();
  }

  // ── SharedPreferences (the legacy API: keys come with its "flutter." in front) ──

  @override
  Future<bool> setValue(String valueType, String key, Object value) => _set(key, value);

  @override
  Future<bool> remove(String key) => _forget([key]);

  @override
  Future<bool> clear() => clearWithParameters(ClearParameters(filter: PreferencesFilter(prefix: 'flutter.')));

  @override
  Future<bool> clearWithPrefix(String prefix) => clearWithParameters(ClearParameters(filter: PreferencesFilter(prefix: prefix)));

  @override
  Future<bool> clearWithParameters(ClearParameters parameters) async {
    await _ready();
    final f = parameters.filter;
    return _forget([for (final k in _data.keys) if (k.startsWith(f.prefix) && (f.allowList == null || f.allowList!.contains(k))) k]);
  }

  @override
  Future<Map<String, Object>> getAll() => getAllWithParameters(GetAllParameters(filter: PreferencesFilter(prefix: 'flutter.')));

  @override
  Future<Map<String, Object>> getAllWithPrefix(String prefix) => getAllWithParameters(GetAllParameters(filter: PreferencesFilter(prefix: prefix)));

  @override
  Future<Map<String, Object>> getAllWithParameters(GetAllParameters parameters) {
    final f = parameters.filter;
    return _where((k) => k.startsWith(f.prefix) && (f.allowList == null || f.allowList!.contains(k)));
  }
}

/// SharedPreferencesAsync and SharedPreferencesWithCache on a computer (the media servers'
/// settings use them): the same values and the same file as [ComputerPrefs], keys as they are
/// given.
final class ComputerPrefsAsync extends SharedPreferencesAsyncPlatform {
  ComputerPrefsAsync(this._store);
  final ComputerPrefs _store;

  @override
  Future<void> setString(String key, String value, SharedPreferencesOptions options) => _store._set(key, value);

  @override
  Future<void> setBool(String key, bool value, SharedPreferencesOptions options) => _store._set(key, value);

  @override
  Future<void> setDouble(String key, double value, SharedPreferencesOptions options) => _store._set(key, value);

  @override
  Future<void> setInt(String key, int value, SharedPreferencesOptions options) => _store._set(key, value);

  @override
  Future<void> setStringList(String key, List<String> value, SharedPreferencesOptions options) => _store._set(key, value);

  // (a value of another type is an error, as it was with the package's own store)
  @override
  Future<String?> getString(String key, SharedPreferencesOptions options) async => await _store._read(key) as String?;

  @override
  Future<bool?> getBool(String key, SharedPreferencesOptions options) async => await _store._read(key) as bool?;

  @override
  Future<double?> getDouble(String key, SharedPreferencesOptions options) async => await _store._read(key) as double?;

  @override
  Future<int?> getInt(String key, SharedPreferencesOptions options) async => await _store._read(key) as int?;

  @override
  Future<List<String>?> getStringList(String key, SharedPreferencesOptions options) async => await _store._read(key) as List<String>?;

  @override
  Future<void> clear(ClearPreferencesParameters parameters, SharedPreferencesOptions options) async {
    final allow = parameters.filter.allowList;
    await _store._ready();
    await _store._forget([for (final k in _store._data.keys) if (allow == null || allow.contains(k)) k]);
  }

  @override
  Future<Map<String, Object>> getPreferences(GetPreferencesParameters parameters, SharedPreferencesOptions options) {
    final allow = parameters.filter.allowList;
    return _store._where((k) => allow == null || allow.contains(k));
  }

  @override
  Future<Set<String>> getKeys(GetPreferencesParameters parameters, SharedPreferencesOptions options) async =>
      (await getPreferences(parameters, options)).keys.toSet();
}
