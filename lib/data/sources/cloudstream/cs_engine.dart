// The CloudStream engine, as VyseTV talks to it: one JSON request per line, one answer per line,
// events in between (engine/engine-core's Engine.kt in the engine's own source says them all).
// Where the engine runs is a [CsTransport]'s business: a Java process on a computer
// (cs_process.dart), inside the app on a phone, or another VyseTV device at home.
//
// The protocol is SkyStream's cs3_engine's (GPL-3.0), with links told as they are found.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

/// The line to a running engine.
abstract interface class CsTransport {
  /// What the engine writes, a line at a time.
  Stream<String> get lines;

  void send(String line);

  /// Completes once the engine is gone, with why.
  Future<String> get ended;

  /// Ends the engine, and completes once it is gone.
  Future<void> close();
}

/// What the engine answered a request with instead of a result.
class CsError implements Exception {
  const CsError(this.type, this.message, {this.outOfMemory = false});

  /// The class of what went wrong ("java.io.IOException"), or one of the engine's own words:
  /// Cancelled, EngineStopped.
  final String type, message;
  final bool outOfMemory;

  bool get cancelled => type == 'Cancelled';
  bool get stopped => type == 'EngineStopped';

  /// Without the package names, for the log.
  @override
  String toString() {
    final kind = type.split('.').last;
    return message.isEmpty ? kind : '$kind: $message';
  }
}

/// One request: its answer, and the way to take it back.
class CsCall {
  CsCall._(this.result, this._cancel);
  final Future<Object?> result;
  final void Function() _cancel;

  /// Nobody waits for it any more: the engine ends it, the extension's requests with it.
  void cancel() => _cancel();
}

/// A running engine.
class CsEngine {
  CsEngine(this._transport) {
    _sub = _transport.lines.listen(_onLine, onError: (Object _) {});
    unawaited(_transport.ended.then(_onEnd));
  }

  final CsTransport _transport;
  late final StreamSubscription<String> _sub;
  final _waiting = <int, Completer<Object?>>{};
  final _events = StreamController<Map<String, Object?>>.broadcast();
  final _ended = Completer<String>();
  var _count = 0;
  String? _reason;

  /// What the engine says by itself ({"event": …}).
  Stream<Map<String, Object?>> get events => _events.stream;

  /// Completes once it is gone, with why.
  Future<String> get ended => _ended.future;
  bool get running => _reason == null;

  /// How many requests are on their way.
  int get busy => _waiting.length;

  /// Asks [method]. The answer fails with a [CsError]; past [limit] the request is taken back and
  /// the answer is a [TimeoutException].
  CsCall ask(String method, [Map<String, Object?> params = const {}, Duration? limit]) {
    if (_reason case final why?) {
      final f = Future<Object?>.error(CsError('EngineStopped', why));
      f.ignore();
      return CsCall._(f, () {});
    }
    final id = ++_count;
    final done = Completer<Object?>();
    _waiting[id] = done;
    void cancel() {
      if (done.isCompleted || !running) return;
      final at = ++_count;
      _waiting[at] = Completer<Object?>()..future.ignore();
      _write({'id': at, 'method': 'cancel', 'params': {'id': id}});
    }

    _write({'id': id, 'method': method, 'params': params});
    final Future<Object?> result = limit == null
        ? done.future
        : done.future.timeout(limit, onTimeout: () {
            cancel();
            _waiting.remove(id);
            throw TimeoutException(method, limit);
          });
    result.ignore(); // (whoever asked may have left)
    return CsCall._(result, cancel);
  }

  void _write(Map<String, Object?> request) {
    try {
      _transport.send(jsonEncode(request));
    } catch (_) {
      // (it is going: its end answers what waits)
    }
  }

  Future<void> close() async {
    await _transport.close();
  }

  /// A long answer (a show's thousand episodes) is read away from the interface.
  static const _longLine = 96 * 1024;

  void _onLine(String line) {
    if (line.length > _longLine) {
      unawaited(compute(_decode, line).then(_onMessage, onError: (Object _) {}));
    } else {
      _onMessage(_decode(line));
    }
  }

  static Object? _decode(String line) {
    try {
      return jsonDecode(line);
    } catch (_) {
      return null; // (not the engine's: something wrote to its output)
    }
  }

  void _onMessage(Object? j) {
    if (j is! Map) return;
    if (j['event'] is String) {
      if (!_events.isClosed) _events.add(j.cast<String, Object?>());
      return;
    }
    final id = j['id'];
    final waiting = id is num ? _waiting.remove(id.toInt()) : null;
    if (waiting == null || waiting.isCompleted) return;
    if (j['error'] case final Map e) {
      waiting.completeError(CsError('${e['type'] ?? 'Error'}', '${e['message'] ?? ''}', outOfMemory: e['outOfMemory'] == true));
    } else {
      waiting.complete(j['result']);
    }
  }

  void _onEnd(String why) {
    _reason = why;
    final left = [..._waiting.values];
    _waiting.clear();
    for (final w in left) {
      if (!w.isCompleted) w.completeError(CsError('EngineStopped', why));
    }
    unawaited(_sub.cancel());
    unawaited(_events.close());
    if (!_ended.isCompleted) _ended.complete(why);
  }
}
