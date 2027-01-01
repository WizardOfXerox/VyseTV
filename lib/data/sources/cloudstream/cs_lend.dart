// The CloudStream engine of another VyseTV device at home, for those that can't run one (LG and
// Samsung TVs, Apple TV): a computer or an Android device lends its engine to the devices it is
// paired with (data/lan_sync/), once its owner turned that on.
//
// What may be asked is little: whether it lends, and for the extensions picked on the lending
// device itself, to open one, to search, to open a title, its rows and its links. No address of a
// file, no extension to install, no setting. The film itself never passes through: the TV plays
// the link. Every request is signed with the paired devices' key, as their sync is.
//
// The answer is a text to a line: {"event": "linkFound", …} for each link as it is found, empty
// ones to show it is still at it, and {"result": …} or {"error": …} at the end.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/lang.dart';
import '../../lan_sync/lan_bubble_sync.dart';
import '../../lan_sync/lan_sync_models.dart' show LanPeerInfo;
import '../addons.dart';
import '../plugins/js_plugins.dart' show PluginRepos;
import 'cs_engine.dart';
import 'cs_host.dart';

const _route = '/v1/cloudstream';

/// The lending side.
abstract final class CsLend {
  static const _key = 'cloudstream.lend';

  /// Turned on by this device's owner; off until then.
  static final on = ValueNotifier<bool>(false);

  @visibleForTesting
  static LanBubbleNode? debugNode;
  static LanBubbleNode get _node => debugNode ?? LanBubbleSync.instance;

  static final _turns = CsTurns(6);
  static final _calls = <String, Completer<void>>{};

  static Future<void> start() async {
    if ((await SharedPreferences.getInstance()).getBool(_key) == true) _listen(true);
  }

  static Future<void> set(bool lend) async {
    _listen(lend);
    await (await SharedPreferences.getInstance()).setBool(_key, lend);
  }

  static void _listen(bool lend) {
    on.value = lend;
    lend ? _node.registerRoute(_route, _answer) : _node.unregisterRoute(_route);
  }

  static Future<void> _answer(HttpRequest req, List<int> body, String from) async {
    final res = req.response;
    Object? j;
    try {
      j = jsonDecode(utf8.decode(body));
    } catch (_) {}
    if (req.method != 'POST' || j is! Map) {
      res.statusCode = HttpStatus.badRequest;
      return res.close();
    }
    // (what this device borrows itself isn't lent on)
    final lends = on.value && CsHost.ready && !CsHost.borrowed;
    res.headers.contentType = ContentType('application', 'json', charset: 'utf-8');
    res.bufferOutput = false;
    void line(Map<String, Object?> what) {
      try {
        res.write('${jsonEncode(what)}\n');
      } catch (_) {} // (it has left)
    }

    if (j['method'] == 'hello') {
      line({'result': {'lends': lends}});
      return res.close();
    }
    final call = '$from|${j['call']}';
    if (j['method'] == 'stop') {
      final c = _calls[call];
      if (c != null && !c.isCompleted) c.complete();
      line({'result': const <String, Object?>{}});
      return res.close();
    }
    final stop = _calls[call] = Completer<void>();
    final alive = Timer.periodic(const Duration(seconds: 8), (_) {
      try {
        res.write('\n');
      } catch (_) {}
    });
    unawaited(res.done.then((_) {}, onError: (Object _) {}).whenComplete(() {
      if (!stop.isCompleted) stop.complete();
    }));
    try {
      if (!lends) throw CsError('NotLent', tr('That device does not share its CloudStream engine right now.'));
      final what = j;
      line({'result': await _turns.run(() => _do(what, line, stop.future))});
    } on CsError catch (e) {
      line({'error': {'type': e.type, 'message': e.message}});
    } catch (e) {
      line({'error': {'type': '${e.runtimeType}', 'message': '$e'}});
    } finally {
      alive.cancel();
      _calls.remove(call);
      try {
        await res.close();
      } catch (_) {}
    }
  }

  static Future<Object?> _do(Map j, void Function(Map<String, Object?>) line, Future<void> stop) async {
    final repo = j['repo'], id = j['extension'];
    final picked = Addons.list.value.any((a) => a.cloudstream && a.enabled && a.manifestUrl == repo && a.picked.contains(id));
    if (repo is! String || id is! String || !picked) {
      throw CsError('NotPicked', tr('That extension is not picked on the device that shares its engine.'));
    }
    final open = (await PluginRepos.csOpen(repo, id)).open;
    if (j['method'] == 'loadPlugin') {
      return {
        'providers': [
          for (final p in open.providers)
            {
              'name': p.name, 'mainUrl': p.mainUrl, 'lang': p.lang, 'types': p.types,
              'hasMainPage': p.sections.isNotEmpty, 'sections': p.sections, 'sequentialMainPage': p.oneByOne,
            },
        ],
        'hasSettings': open.hasSettings,
        'notes': open.notes,
      };
    }
    final p = open.providers.where((p) => p.name == j['provider']).firstOrNull;
    if (p == null) throw const CsError('NoSite', 'the extension has no such site');
    final given = j['params'] is Map ? j['params'] as Map : const {};
    String text(String k) => given[k] is String ? given[k] as String : throw CsError('BadRequest', 'no $k');
    final page = given['page'] is int ? given['page'] as int : null;
    return switch (j['method']) {
      'search' => CsHost.ask(p, 'search', {'query': text('query'), 'page': ?page}, limit: const Duration(seconds: 25), stop: stop),
      'load' => CsHost.ask(p, 'load', {'url': text('url')}, limit: const Duration(seconds: 30), stop: stop),
      'mainPage' => CsHost.ask(p, 'mainPage', {'section': text('section'), 'page': page ?? 1}, limit: const Duration(seconds: 60), stop: stop),
      'loadLinks' => CsHost.links(p, text('data'), stop: stop, onFound: line),
      _ => throw const CsError('BadRequest', 'not something that is lent'),
    };
  }

  @visibleForTesting
  static void debugReset() {
    if (on.value) _listen(false);
    debugNode = null;
    _calls.clear();
  }
}

/// A paired device whose engine this one uses.
typedef CsLender = ({String id, String name});

/// The borrowing side.
abstract final class CsBorrow {
  static const _key = 'cloudstream.borrow';

  /// Whose engine this device uses; null: nobody's.
  static final from = ValueNotifier<CsLender?>(null);

  @visibleForTesting
  static LanBubbleNode? debugNode;
  static LanBubbleNode get node => debugNode ?? LanBubbleSync.instance;

  static Future<void> start() async {
    final j = (await SharedPreferences.getInstance()).getStringList(_key);
    if (j != null && j.length == 2) _use((id: j[0], name: j[1]));
  }

  /// The paired devices that lend theirs now.
  static Future<List<CsLender>> find() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final there = [for (final p in node.peers.value) if (p.isOnline(now, ttl: const Duration(seconds: 60))) p];
    final all = await Future.wait([
      for (final p in there)
        () async {
          try {
            final r = await node.signedPost(p, _route, const {'method': 'hello'}, timeout: const Duration(seconds: 5));
            return r['result'] is Map && (r['result'] as Map)['lends'] == true ? (id: p.deviceId, name: p.deviceName) : null;
          } catch (_) {
            return null; // (an older VyseTV, or one that doesn't share)
          }
        }(),
    ]);
    return [...all.nonNulls];
  }

  static Future<void> use(CsLender? who) async {
    final prefs = await SharedPreferences.getInstance();
    who == null ? await prefs.remove(_key) : await prefs.setStringList(_key, [who.id, who.name]);
    if (who == null) {
      if (from.value == null) return;
      from.value = null;
      CsHost.borrowed = false;
      CsHost.start = null;
      await CsHost.stop();
    } else {
      await CsHost.stop();
      _use(who);
    }
  }

  /// This device has an engine of its own now.
  static void release() {
    if (from.value == null) return;
    from.value = null;
    CsHost.borrowed = false;
    unawaited(SharedPreferences.getInstance().then((p) => p.remove(_key)));
  }

  static void _use(CsLender who) {
    from.value = who;
    CsHost.borrowed = true;
    CsHost.start = () async => CsBorrowed(node, who);
  }

  /// What stands for extension [id] of the repository at [repo], in place of a file's path.
  static String path(String repo, String id) => 'lent:${jsonEncode([repo, id])}';

  static (String, String)? _read(Object? path) {
    if (path is! String || !path.startsWith('lent:')) return null;
    final j = jsonDecode(path.substring(5));
    return j is List && j.length == 2 ? ('${j[0]}', '${j[1]}') : null;
  }

  @visibleForTesting
  static void debugReset() {
    from.value = null;
    CsHost.borrowed = false;
    debugNode = null;
  }
}

/// Another device's engine, asked as one of this device's own is.
class CsBorrowed implements CsTransport {
  CsBorrowed(this._node, this._who);
  final LanBubbleNode _node;
  final CsLender _who;
  final _lines = StreamController<String>();
  final _ended = Completer<String>();
  final _calls = <Object?, HttpClient>{};

  /// Names this device's calls at the lender, one start of the app told from the next.
  static final _run = DateTime.now().microsecondsSinceEpoch.toRadixString(36);

  @override
  Stream<String> get lines => _lines.stream;
  @override
  Future<String> get ended => _ended.future;

  void _say(Map<String, Object?> what) {
    if (!_lines.isClosed) _lines.add(jsonEncode(what));
  }

  void _fail(Object? id, String type, String message) => _say({'id': id, 'error': {'type': type, 'message': message}});

  LanPeerInfo? get _peer => _node.peers.value.where((p) => p.deviceId == _who.id).firstOrNull;

  @override
  void send(String line) {
    final j = jsonDecode(line) as Map;
    final id = j['id'], params = j['params'] is Map ? j['params'] as Map : const {};
    switch (j['method']) {
      case 'loadPlugin' || 'search' || 'load' || 'mainPage' || 'loadLinks':
        unawaited(_ask(id, j['method'] as String, params));
      case 'cancel':
        final at = params['id'];
        if (_calls.remove(at) case final c?) {
          c.close(force: true);
          _fail(at, 'Cancelled', '');
          _stop(at);
        }
        _say({'id': id, 'result': const <String, Object?>{}});
      case 'stopLinks':
        if (_told[params['tell']] case final at?) _stop(at);
        _say({'id': id, 'result': const <String, Object?>{}});
      case 'video':
        // (it signs each request of the film there, and the film doesn't go through that device)
        CsHost.log('CloudStream', tr('A link was left out: only {name} itself could play it.', {'name': _who.name}));
        _fail(id, 'NotLent', 'not lent');
      default:
        // what an engine of one's own is told as it starts
        _say({'id': id, 'result': const <String, Object?>{}});
    }
  }

  final _told = <Object?, Object?>{};

  void _stop(Object? at) {
    final p = _peer;
    if (p != null) _node.signedPost(p, _route, {'method': 'stop', 'call': '$_run.$at'}).ignore();
  }

  Future<void> _ask(Object? id, String method, Map params) async {
    final at = CsBorrow._read(params[method == 'loadPlugin' ? 'path' : 'plugin']);
    if (at == null) return _fail(id, 'BadRequest', 'not an extension of another device');
    final away = tr("{name} can't be reached. It has to be on, with VyseTV open, on the same network.", {'name': _who.name});
    final peer = _peer;
    if (peer == null) return _fail(id, 'Unreachable', away);
    final tell = params['tell'];
    if (tell != null) _told[tell] = id;
    final client = _calls[id] = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    var answered = false;
    try {
      final body = utf8.encode(jsonEncode({
        'method': method, 'call': '$_run.$id', 'repo': at.$1, 'extension': at.$2, 'provider': ?params['provider'],
        'params': {for (final k in const ['query', 'page', 'url', 'section', 'data']) k: ?params[k]},
      }));
      final req = await client.postUrl(peer.baseUri.replace(path: _route));
      _node.buildSignedHeaders('POST', _route, bodyBytes: body).forEach(req.headers.set);
      req.headers.contentType = ContentType.json;
      req.add(body);
      final res = await req.close();
      if (res.statusCode == HttpStatus.notFound) throw CsError('NotLent', tr('That device does not share its CloudStream engine right now.'));
      if (res.statusCode != HttpStatus.ok) throw HttpException('HTTP ${res.statusCode}');
      // (a word comes every few seconds while it works)
      await for (final l in utf8.decoder.bind(res).transform(const LineSplitter()).timeout(const Duration(seconds: 30))) {
        if (l.trim().isEmpty || !_calls.containsKey(id)) continue;
        final j = jsonDecode(l);
        if (j is! Map) continue;
        if (j['link'] is Map || j['subtitle'] is Map) {
          _say({'event': 'linkFound', 'tell': tell, 'link': ?j['link'], 'subtitle': ?j['subtitle'], 'held': ?j['held']});
        } else if (j.containsKey('result') || j['error'] is Map) {
          answered = true;
          _say({'id': id, 'result': ?j['result'], 'error': ?j['error']});
        }
      }
      if (!answered && _calls.containsKey(id)) _fail(id, 'Unreachable', away);
    } on CsError catch (e) {
      if (_calls.containsKey(id)) _fail(id, e.type, e.message);
    } catch (_) {
      if (!answered && _calls.containsKey(id)) _fail(id, 'Unreachable', away);
    } finally {
      _calls.remove(id);
      _told.remove(tell);
      client.close(force: true);
    }
  }

  @override
  Future<void> close() async {
    if (_ended.isCompleted) return;
    for (final at in [..._calls.keys]) {
      _calls.remove(at)?.close(force: true);
      _stop(at);
    }
    _ended.complete('closed');
    await _lines.close();
  }
}
