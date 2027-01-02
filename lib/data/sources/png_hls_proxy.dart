// Local loopback proxy for PNG-wrapped HLS streams (used by rou.video's `roUd` PNG chunk wrapper).
//
// Each manifest/segment response is a valid PNG containing a custom `roUd` chunk (0x726f5564):
//   byte 0: flags (bit 0 = zlib deflate compressed)
//   byte 1..n: raw payload (m3u8 playlist text or MPEG-TS segment bytes)

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../net.dart';
import 'site_cookies.dart';

const _pngMagic = [137, 80, 78, 71, 13, 10, 26, 10];
const _roudType = 0x726f5564; // 'roUd'

/// Unwraps a PNG-wrapped `roUd` payload, returning the inner bytes and `true` if unwrapped.
/// Non-PNG inputs are returned unchanged with `wrapped: false`.
({Uint8List bytes, bool wrapped}) unwrapRouPng(Uint8List input) {
  if (input.length < _pngMagic.length) return (bytes: input, wrapped: false);
  for (var i = 0; i < _pngMagic.length; i++) {
    if (input[i] != _pngMagic[i]) return (bytes: input, wrapped: false);
  }
  final bd = ByteData.sublistView(input);
  var off = _pngMagic.length;
  while (off + 8 <= input.length) {
    final len = bd.getUint32(off, Endian.big);
    final type = bd.getUint32(off + 4, Endian.big);
    final dataStart = off + 8;
    if (dataStart + len > input.length) break;
    if (type == _roudType && len >= 1) {
      final flags = input[dataStart];
      final payload = Uint8List.sublistView(input, dataStart + 1, dataStart + len);
      if ((flags & 1) != 0) {
        return (bytes: Uint8List.fromList(zlib.decode(payload)), wrapped: true);
      }
      return (bytes: payload, wrapped: true);
    }
    off = dataStart + len + 4; // skip CRC
  }
  throw const FormatException('PNG-wrapped response has no roUd payload chunk');
}

/// Rewrites URI lines (and URI="...") in an HLS playlist through [rewrite].
String rewriteHlsPlaylist(String playlist, Uri baseUri, String Function(Uri resolved) rewrite) {
  final out = StringBuffer();
  final uriAttr = RegExp(r'URI="([^"]+)"');
  for (final rawLine in const LineSplitter().convert(playlist)) {
    final line = rawLine.trim();
    if (line.isEmpty) {
      out.writeln();
    } else if (line.startsWith('#')) {
      out.writeln(rawLine.replaceAllMapped(uriAttr, (m) {
        final resolved = baseUri.resolve(m.group(1)!);
        return 'URI="${rewrite(resolved)}"';
      }));
    } else {
      final resolved = baseUri.resolve(line);
      out.writeln(rewrite(resolved));
    }
  }
  return out.toString();
}

/// Returns true when [url] uses rou.video's PNG-wrapped HLS endpoint.
bool isPngWrappedHlsUrl(String url) {
  final u = Uri.tryParse(url);
  if (u == null) return false;
  if (u.host.toLowerCase().endsWith('rou.video') && u.path.startsWith('/api/hls/')) return true;
  return u.queryParameters['unwrapPng'] == '1';
}

class PngHlsProxy {
  PngHlsProxy._();
  static final instance = PngHlsProxy._();

  HttpServer? _server;
  Future<int>? _starting;

  Future<int> _ensureStarted() {
    if (_server != null) return Future.value(_server!.port);
    return _starting ??= _start().whenComplete(() => _starting = null);
  }

  Future<int> _start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    unawaited(server.forEach(_handle));
    return server.port;
  }

  /// If [url] is a PNG-wrapped HLS stream, returns a localhost URL that serves unwrapped
  /// `.m3u8` and MPEG-TS bytes directly to mpv/ExoPlayer. Otherwise returns [url] unchanged.
  Future<String> rewriteIfNeeded(String url, {Map<String, String>? headers}) async {
    if (!isPngWrappedHlsUrl(url)) return url;
    final port = await _ensureStarted();
    final ref = _header(headers, 'referer') ?? 'https://rou.video/';
    final origin = _header(headers, 'origin') ?? 'https://rou.video';
    final ua = _header(headers, 'user-agent') ?? '';
    return Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: port,
      path: '/hls',
      queryParameters: {
        'url': url,
        'ref': ref,
        'origin': origin,
        if (ua.isNotEmpty) 'ua': ua,
      },
    ).toString();
  }

  static String? _header(Map<String, String>? headers, String key) {
    if (headers == null) return null;
    for (final e in headers.entries) {
      if (e.key.toLowerCase() == key) return e.value;
    }
    return null;
  }

  Future<void> _handle(HttpRequest req) async {
    try {
      final path = req.uri.path;
      final targetStr = req.uri.queryParameters['url'];
      if ((path != '/hls' && path != '/seg') || targetStr == null || targetStr.isEmpty) {
        req.response.statusCode = HttpStatus.badRequest;
        await req.response.close();
        return;
      }
      final target = Uri.parse(targetStr);
      if (target.scheme != 'http' && target.scheme != 'https') {
        req.response.statusCode = HttpStatus.forbidden;
        await req.response.close();
        return;
      }
      final ref = req.uri.queryParameters['ref'] ?? 'https://rou.video/';
      final origin = req.uri.queryParameters['origin'] ?? 'https://rou.video';
      final ua = req.uri.queryParameters['ua'] ?? '';

      await SiteCookies.load();
      final reqHeaders = <String, String>{
        if (ua.isNotEmpty) 'User-Agent': ua,
        'Referer': ref,
        'Origin': origin,
      };
      SiteCookies.applyTo(target, reqHeaders);
      final upstream = await netClient.get(
        target,
        headers: reqHeaders,
      ).timeout(const Duration(seconds: 20));

      if (upstream.statusCode < 200 || upstream.statusCode >= 300) {
        req.response.statusCode = upstream.statusCode;
        await req.response.close();
        return;
      }

      final unwrapped = unwrapRouPng(upstream.bodyBytes);
      final looksPlaylist = path == '/hls' ||
          (unwrapped.bytes.length >= 7 &&
              utf8.decode(unwrapped.bytes.sublist(0, 7), allowMalformed: true) == '#EXTM3U');

      if (looksPlaylist) {
        final port = _server!.port;
        final text = utf8.decode(unwrapped.bytes, allowMalformed: true);
        final rewritten = rewriteHlsPlaylist(text, target, (resolved) {
          final isSub = resolved.path.endsWith('.m3u8') ||
              resolved.path.startsWith('/api/hls/') ||
              resolved.path.endsWith('/index.png');
          return Uri(
            scheme: 'http',
            host: '127.0.0.1',
            port: port,
            path: isSub ? '/hls' : '/seg',
            queryParameters: {
              'url': resolved.toString(),
              'ref': ref,
              'origin': origin,
              if (ua.isNotEmpty) 'ua': ua,
            },
          ).toString();
        });
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType('application', 'vnd.apple.mpegurl', charset: 'utf-8');
        req.response.write(rewritten);
      } else {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType('video', 'mp2t');
        req.response.add(unwrapped.bytes);
      }
      await req.response.close();
    } catch (_) {
      try {
        req.response.statusCode = HttpStatus.badGateway;
        await req.response.close();
      } catch (_) {}
    }
  }

  Future<void> dispose() async {
    final s = _server;
    _server = null;
    await s?.close(force: true);
  }
}
