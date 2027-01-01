// A CloudStream engine that is no engine: it answers VyseTV's questions from what a test says.

import 'dart:async';
import 'dart:convert';

import 'package:vyse_tv/data/sources/cloudstream/cs_engine.dart';

typedef FakeAnswer = FutureOr<Object?> Function(Map<String, Object?> params);

/// What a [FakeAnswer] throws to answer with an error.
class FakeError {
  const FakeError(this.type, [this.message = '']);
  final String type, message;
}

class FakeCloudStream implements CsTransport {
  FakeCloudStream(this.answers);

  /// By method; a method that isn't here answers with nothing.
  final Map<String, FakeAnswer> answers;

  /// Every request, in order.
  final asked = <({String method, Map<String, Object?> params})>[];
  Iterable<Map<String, Object?>> of(String method) => asked.where((a) => a.method == method).map((a) => a.params);

  final _lines = StreamController<String>();
  final _ended = Completer<String>();
  final _cancelled = <int>{};
  var closed = false;

  @override
  Stream<String> get lines => _lines.stream;
  @override
  Future<String> get ended => _ended.future;

  void event(Map<String, Object?> e) => _lines.add(jsonEncode(e));

  /// The engine is gone, all at once.
  void crash([String why = 'crashed']) {
    if (!_ended.isCompleted) _ended.complete(why);
  }

  @override
  Future<void> close() async {
    closed = true;
    crash('closed');
  }

  @override
  void send(String line) {
    final j = (jsonDecode(line) as Map).cast<String, Object?>();
    final id = (j['id'] as num).toInt(), method = '${j['method']}';
    final params = ((j['params'] as Map?) ?? const {}).cast<String, Object?>();
    asked.add((method: method, params: params));
    unawaited(() async {
      Map<String, Object?> out;
      if (method == 'cancel') {
        final what = (params['id'] as num).toInt();
        _cancelled.add(what);
        _say({'id': what, 'error': {'type': 'Cancelled', 'message': ''}});
        return _say({'id': id, 'result': true});
      }
      try {
        out = {'id': id, 'result': await answers[method]?.call(params)};
      } on FakeError catch (e) {
        out = {'id': id, 'error': {'type': e.type, 'message': e.message}};
      }
      if (!_cancelled.contains(id)) _say(out);
    }());
  }

  void _say(Map<String, Object?> j) {
    if (!_ended.isCompleted && !_lines.isClosed) _lines.add(jsonEncode(j));
  }
}

/// A site of an extension, as the engine describes it.
Map<String, Object?> fakeSite(String name, {List<String> types = const ['Movie', 'TvSeries'], List<String> rows = const [], String lang = 'en', bool oneByOne = false, bool? home}) => {
  'name': name,
  'mainUrl': 'https://$name.example',
  'lang': lang,
  'types': types,
  'hasMainPage': home ?? rows.isNotEmpty,
  'sections': rows,
  'sequentialMainPage': oneByOne,
};
