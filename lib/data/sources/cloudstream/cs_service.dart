// The CloudStream engine where it is no program of its own (packages/vyse_cloudstream): on Android a
// process beside the app's, on an iPhone a Java machine inside the app when the build has one. It
// opens the downloaded engine and is spoken to a line at a time, as the Java program on a computer
// is (cs_process.dart).

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'cs_engine.dart';

class CsService implements CsTransport {
  CsService._(this._run);
  final int _run;
  final _lines = StreamController<String>();
  final _ended = Completer<String>();

  static const _channel = MethodChannel('vyse/cloudstream');
  static final _runs = <int, CsService>{};
  static var _count = 0;

  /// iPhone: this build has a Java machine in it.
  static Future<bool> there() async {
    try {
      return await _channel.invokeMethod<bool>('there') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Starts the engine in [home] (Android: its `engine.apk`; iPhone: its `lib`), with [data] as its folder.
  static Future<CsService> start(Directory home, Directory data) async {
    _channel.setMethodCallHandler(_heard);
    final s = CsService._(++_count);
    _runs[s._run] = s;
    try {
      await _channel.invokeMethod<void>('start', {'run': s._run, 'home': home.path, 'apk': '${home.path}/engine.apk', 'data': data.path});
      return s;
    } on PlatformException catch (e) {
      s._end(e.message ?? e.code);
      throw CsError('EngineStopped', e.message ?? e.code);
    } on MissingPluginException {
      s._end('this build has no place for it');
      throw const CsError('EngineStopped', 'this build has no place for it');
    }
  }

  /// Drops the settings extensions kept (Android holds those itself, apart from the engine's folder).
  static Future<void> forget() => _channel.invokeMethod<void>('forget', {'run': 0});

  static Future<void> _heard(MethodCall c) async {
    final a = c.arguments;
    if (a is! Map) return;
    final s = _runs[a['run']];
    if (c.method == 'line') s?._lines.add('${a['line']}');
    if (c.method == 'ended') s?._end('${a['why']}');
  }

  void _end(String why) {
    if (_runs.remove(_run) == null) return;
    _ended.complete(why);
    unawaited(_lines.close());
  }

  @override
  Stream<String> get lines => _lines.stream;

  @override
  Future<String> get ended => _ended.future;

  @override
  void send(String line) => _tell('send', {'run': _run, 'line': line});

  /// (what comes of it is heard as `line` and `ended`; one that fails on its way is nobody's error)
  static void _tell(String method, Map<String, Object?> what) => unawaited(_channel.invokeMethod<void>(method, what).catchError((Object _) {}));

  @override
  Future<void> close() async {
    if (_ended.isCompleted) return;
    _tell('stop', {'run': _run});
    await _ended.future.timeout(const Duration(seconds: 3), onTimeout: () => '');
  }
}
