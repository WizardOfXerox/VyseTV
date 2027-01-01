// Videos an extension wants to fetch in its own way: some sites sign every request, and the
// extension does the signing ("interceptor"). The player can't, so it opens an address of this
// small server on this device, which has the engine fetch each piece the way the extension says.
//
//   http://127.0.0.1:<port>/<key>/<link>/<scheme>/<host>/<path…>?<query>
//
// The address keeps the site's own path, so what a playlist names from where it stands (a piece
// next to it) comes here by itself; what it names in full is written anew.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;

import 'cs_host.dart';

/// Where the engine fetches for the player: its port on this device, and the word it wants.
typedef CsEndpoint = ({int port, String token});

class CsRelay {
  CsRelay._();
  static final instance = CsRelay._();

  static final String _key = () {
    final r = Random.secure();
    return base64Url.encode(List<int>.generate(24, (_) => r.nextInt(256))).replaceAll('=', '');
  }();

  Future<HttpServer>? _server;
  final _links = <String, ({CsEndpoint endpoint, String handle, Map<String, String> headers})>{};
  final _client = HttpClient()
    ..autoUncompress = false
    ..connectionTimeout = const Duration(seconds: 10);
  var _count = 0;

  /// The address the player opens for [url], which [handle]'s extension fetches. [headers]: what
  /// the link is asked with.
  Future<String> wrap(String url, {required CsEndpoint endpoint, required String handle, Map<String, String> headers = const {}}) async {
    final s = await (_server ??= _listen());
    final id = '${++_count}';
    _links[id] = (endpoint: endpoint, handle: handle, headers: headers);
    if (_links.length > 400) _links.remove(_links.keys.first);
    return _address(s.port, id, Uri.parse(url));
  }

  Future<HttpServer> _listen() async {
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    s.listen((r) => unawaited(_handle(r)));
    return s;
  }

  static String _address(int port, String id, Uri u) =>
      'http://127.0.0.1:$port/$_key/$id/${u.scheme}/${u.authority}${u.path.isEmpty ? '/' : u.path}${u.hasQuery ? '?${u.query}' : ''}';

  /// What an address of this server stands for.
  static ({String id, Uri url})? _read(Uri u) {
    // (by the text: the site's path is to arrive as it was written)
    final m = RegExp(r'^/([^/]+)/([^/]+)/(https?)/([^/]+)(/.*)?$').firstMatch(u.path);
    if (m == null || m[1] != _key) return null;
    final to = Uri.tryParse('${m[3]}://${m[4]}${m[5] ?? '/'}${u.hasQuery ? '?${u.query}' : ''}');
    return to == null ? null : (id: m[2]!, url: to);
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      final to = _read(req.uri);
      final link = to == null ? null : _links[to.id];
      if (to == null || link == null || (req.method != 'GET' && req.method != 'HEAD')) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
      CsHost.touch();
      final range = req.headers.value(HttpHeaders.rangeHeader);
      final h = base64Url.encode(utf8.encode(jsonEncode([
        for (final e in link.headers.entries) [e.key, e.value],
        if (range != null) ['Range', range],
      ]))).replaceAll('=', '');
      final ask = Uri(
        scheme: 'http',
        host: '127.0.0.1',
        port: link.endpoint.port,
        path: '/v1/fetch',
        queryParameters: {'handle': link.handle, 'url': '${to.url}', 'h': h},
      );
      final rq = await _client.openUrl(req.method, ask);
      rq.headers
        ..removeAll(HttpHeaders.acceptEncodingHeader)
        ..set('X-Sky-Token', link.endpoint.token);
      final up = await rq.close();
      final from = Uri.tryParse(up.headers.value('X-Sky-Final-Url') ?? '') ?? to.url;
      final type = (up.headers.value(HttpHeaders.contentTypeHeader) ?? '').toLowerCase();
      res.statusCode = up.statusCode;
      final text = up.statusCode == 200 && req.method == 'GET' &&
          (type.contains('mpegurl') || from.path.endsWith('.m3u8') || to.url.path.endsWith('.m3u8') || type.contains('dash+xml') || from.path.endsWith('.mpd'));
      if (text) {
        final bytes = await up.fold<List<int>>(<int>[], (a, b) => a.length > 16 * 1024 * 1024 ? a : (a..addAll(b)));
        final plain = bytes.length > 2 && bytes[0] == 0x1f && bytes[1] == 0x8b ? gzip.decode(bytes) : bytes;
        final body = utf8.decode(plain, allowMalformed: true);
        final out = utf8.encode(body.contains('#EXTM3U') ? rewrite(body, from, (u) => _address(req.connectionInfo!.localPort, to.id, u)) : body);
        res.headers.set(HttpHeaders.contentTypeHeader, body.contains('#EXTM3U') ? 'application/vnd.apple.mpegurl' : (type.isEmpty ? 'application/dash+xml' : type));
        res.contentLength = out.length;
        res.add(out);
        await res.close();
        return;
      }
      for (final name in const ['content-type', 'content-range', 'accept-ranges', 'content-encoding', 'last-modified', 'etag']) {
        final v = up.headers.value(name);
        if (v != null) res.headers.set(name, v);
      }
      res.contentLength = up.contentLength;
      res.bufferOutput = false;
      final alive = Timer.periodic(const Duration(seconds: 30), (_) => CsHost.touch());
      try {
        await res.addStream(up);
      } finally {
        alive.cancel();
      }
      await res.close();
    } catch (_) {
      try {
        res.statusCode = HttpStatus.badGateway;
      } catch (_) {} // (it had begun)
      try {
        await res.close();
      } catch (_) {}
    }
  }

  /// Playlist [text], found at [from], with every address in it made one of [to]'s.
  static String rewrite(String text, Uri from, String Function(Uri u) to) {
    String one(String s) {
      try {
        final u = from.resolve(s.trim());
        return u.scheme == 'http' || u.scheme == 'https' ? to(u) : s;
      } catch (_) {
        return s;
      }
    }

    final uri = RegExp(r'URI="([^"]+)"');
    return const LineSplitter().convert(text).map((l) {
      final t = l.trim();
      if (t.isEmpty) return l;
      return t.startsWith('#') ? l.replaceAllMapped(uri, (m) => 'URI="${one(m[1]!)}"') : one(t);
    }).join('\n');
  }

  /// Ends the server (a test's end).
  Future<void> close() async {
    final s = await _server;
    _server = null;
    _links.clear();
    await s?.close(force: true);
  }
}
