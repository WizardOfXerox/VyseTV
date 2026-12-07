import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'cast_models.dart';

class RelayedCastMedia {
  const RelayedCastMedia({
    required this.streamUrl,
    required this.subtitles,
    required this.contentType,
  });

  final String streamUrl;
  final List<CastSubtitle> subtitles;
  final String contentType;
}

/// Lightweight local LAN HTTP relay for Cast/DLNA playback.
///
/// Serves local files, loopback proxy streams (`127.0.0.1`, e.g. TorrServer),
/// header-protected streams (`Referer` / `User-Agent` / `Cookie` / `Origin`),
/// rewritten HLS playlists, and SRT->WebVTT subtitles with HTTP Range & CORS.
class CastMediaRelay {
  CastMediaRelay._();

  static final CastMediaRelay instance = CastMediaRelay._();

  HttpServer? _server;
  String _lanHost = '127.0.0.1';
  int _seq = 0;

  final Map<String, _RelayTarget> _targets = {};
  final Map<String, _RelaySub> _subs = {};

  Future<RelayedCastMedia> prepare(CastMediaItem item, {required String targetDeviceHost}) async {
    _lanHost = await resolveLanIpFor(targetDeviceHost);
    final srv = await _ensureServer();
    final port = srv.port;
    final mime = item.inferredContentType();

    final uri = Uri.tryParse(item.streamUrl.trim());
    final isLocalFile = _isLocalFilePath(item.streamUrl);
    final isLoopback = uri != null &&
        (uri.host == '127.0.0.1' || uri.host.toLowerCase() == 'localhost' || uri.host == '::1');
    final needsRelay = isLocalFile || isLoopback || item.headers.isNotEmpty;

    String finalStreamUrl = item.streamUrl.trim();
    if (needsRelay) {
      final token = 'm${++_seq}_${DateTime.now().millisecondsSinceEpoch}';
      _targets[token] = _RelayTarget(
        url: item.streamUrl.trim(),
        isLocalFile: isLocalFile,
        headers: Map<String, String>.from(item.headers),
        contentType: mime,
      );
      final ext = _extFor(item.streamUrl, mime);
      finalStreamUrl = 'http://$_lanHost:$port/m/$token$ext';
    }

    final relayedSubs = <CastSubtitle>[];
    for (final s in item.subtitles) {
      final subToken = 'sub${++_seq}';
      _subs[subToken] = _RelaySub(url: s.url, headers: Map<String, String>.from(s.headers));
      relayedSubs.add(
        CastSubtitle(
          url: 'http://$_lanHost:$port/sub/$subToken.vtt',
          title: s.title,
          language: s.language,
          mimeType: 'text/vtt',
        ),
      );
    }

    return RelayedCastMedia(
      streamUrl: finalStreamUrl,
      subtitles: relayedSubs,
      contentType: mime,
    );
  }

  Future<void> clearAll() async {
    _targets.clear();
    _subs.clear();
  }

  Future<void> stop() async {
    _targets.clear();
    _subs.clear();
    final s = _server;
    _server = null;
    if (s != null) {
      await s.close(force: true);
    }
  }

  Future<HttpServer> _ensureServer() async {
    final existing = _server;
    if (existing != null) return existing;
    final srv = await HttpServer.bind(InternetAddress.anyIPv4, 0, shared: true);
    _server = srv;
    srv.listen(_handleRequest, onError: (_) {});
    return srv;
  }

  static bool _isLocalFilePath(String raw) {
    final t = raw.trim();
    if (t.startsWith('file://')) return true;
    if (t.startsWith('http://') || t.startsWith('https://')) return false;
    return t.startsWith('/') || RegExp(r'^[A-Za-z]:[\\/]').hasMatch(t);
  }

  static String _extFor(String raw, String mime) {
    final lower = raw.toLowerCase().split('?').first;
    if (lower.endsWith('.m3u8')) return '.m3u8';
    if (lower.endsWith('.mpd')) return '.mpd';
    if (lower.endsWith('.mp4')) return '.mp4';
    if (lower.endsWith('.webm')) return '.webm';
    if (lower.endsWith('.mkv')) return '.mkv';
    if (lower.endsWith('.ts')) return '.ts';
    if (mime.contains('mpegURL')) return '.m3u8';
    return '.mp4';
  }

  static void _addCors(HttpResponse res) {
    res.headers.set('Access-Control-Allow-Origin', '*');
    res.headers.set('Access-Control-Allow-Methods', 'GET, HEAD, OPTIONS');
    res.headers.set('Access-Control-Allow-Headers', '*');
    res.headers.set('Access-Control-Expose-Headers', '*');
  }

  Future<void> _handleRequest(HttpRequest req) async {
    final res = req.response;
    _addCors(res);
    if (req.method == 'OPTIONS') {
      res.statusCode = HttpStatus.noContent;
      await res.close();
      return;
    }

    final segs = req.uri.pathSegments;
    try {
      if (segs.length >= 2 && segs[0] == 'm') {
        final rawToken = segs[1].split('.').first;
        final target = _targets[rawToken];
        if (target == null) {
          res.statusCode = HttpStatus.notFound;
          await res.close();
          return;
        }
        if (target.isLocalFile) {
          await _serveLocalFile(req, target);
        } else {
          await _proxyHttp(req, res, target.url, target.headers, token: rawToken, defaultMime: target.contentType);
        }
        return;
      }

      if (segs.length >= 2 && segs[0] == 's') {
        final target = _targets[segs[1]];
        final encoded = req.uri.queryParameters['u'] ?? '';
        if (target == null || encoded.isEmpty) {
          res.statusCode = HttpStatus.notFound;
          await res.close();
          return;
        }
        final upstreamUrl = utf8.decode(base64Url.decode(base64Url.normalize(encoded)));
        await _proxyHttp(req, res, upstreamUrl, target.headers, token: segs[1]);
        return;
      }

      if (segs.length >= 2 && segs[0] == 'sub') {
        final token = segs[1].split('.').first;
        final sub = _subs[token];
        if (sub == null) {
          res.statusCode = HttpStatus.notFound;
          await res.close();
          return;
        }
        await _serveSubtitle(res, sub);
        return;
      }

      res.statusCode = HttpStatus.notFound;
      await res.close();
    } catch (_) {
      try {
        res.statusCode = HttpStatus.badGateway;
        await res.close();
      } catch (_) {}
    }
  }

  Future<void> _serveLocalFile(HttpRequest req, _RelayTarget target) async {
    final res = req.response;
    final path = target.url.startsWith('file://') ? Uri.parse(target.url).toFilePath() : target.url;
    final file = File(path);
    if (!await file.exists()) {
      res.statusCode = HttpStatus.notFound;
      await res.close();
      return;
    }
    final len = await file.length();
    res.headers.set(HttpHeaders.contentTypeHeader, target.contentType);
    res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');

    final rangeHeader = req.headers.value(HttpHeaders.rangeHeader);
    if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
      final parts = rangeHeader.substring(6).split('-');
      final start = int.tryParse(parts[0].trim()) ?? 0;
      final endReq = parts.length > 1 ? int.tryParse(parts[1].trim()) : null;
      final end = (endReq ?? (len - 1)).clamp(start, len - 1);
      res.statusCode = HttpStatus.partialContent;
      res.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$len');
      res.headers.contentLength = (end - start) + 1;
      await res.addStream(file.openRead(start, end + 1));
    } else {
      res.statusCode = HttpStatus.ok;
      res.headers.contentLength = len;
      await res.addStream(file.openRead());
    }
    await res.close();
  }

  Future<void> _proxyHttp(
    HttpRequest req,
    HttpResponse res,
    String url,
    Map<String, String> headers, {
    required String token,
    String? defaultMime,
  }) async {
    final client = HttpClient()..badCertificateCallback = (_, _, _) => true;
    try {
      final upReq = await client.openUrl(req.method == 'HEAD' ? 'HEAD' : 'GET', Uri.parse(url));
      headers.forEach((k, v) {
        if (k.trim().isNotEmpty && v.trim().isNotEmpty) {
          upReq.headers.set(k, v);
        }
      });
      final range = req.headers.value(HttpHeaders.rangeHeader);
      if (range != null && range.isNotEmpty) {
        upReq.headers.set(HttpHeaders.rangeHeader, range);
      }

      final upRes = await upReq.close().timeout(const Duration(seconds: 20));
      final ct = upRes.headers.contentType?.mimeType.toLowerCase() ?? '';
      final isPlaylist = url.toLowerCase().contains('.m3u8') || ct.contains('mpegurl');

      if (isPlaylist && req.method != 'HEAD' && upRes.statusCode >= 200 && upRes.statusCode < 300) {
        final bodyBytes = await upRes.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
        final text = utf8.decode(bodyBytes, allowMalformed: true);
        final rewritten = rewriteHlsPlaylist(
          text,
          baseUrl: url,
          proxyPrefix: 'http://$_lanHost:${_server!.port}/s/$token?u=',
        );
        final outBytes = utf8.encode(rewritten);
        res.statusCode = HttpStatus.ok;
        res.headers.set(HttpHeaders.contentTypeHeader, 'application/vnd.apple.mpegurl; charset=utf-8');
        res.headers.contentLength = outBytes.length;
        res.add(outBytes);
        await res.close();
        return;
      }

      res.statusCode = upRes.statusCode;
      res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      final upCt = upRes.headers.value(HttpHeaders.contentTypeHeader) ?? defaultMime;
      if (upCt != null && upCt.isNotEmpty) {
        res.headers.set(HttpHeaders.contentTypeHeader, upCt);
      }
      final upRange = upRes.headers.value(HttpHeaders.contentRangeHeader);
      if (upRange != null) {
        res.headers.set(HttpHeaders.contentRangeHeader, upRange);
      }
      if (upRes.contentLength >= 0) {
        res.headers.contentLength = upRes.contentLength;
      }
      if (req.method != 'HEAD') {
        await res.addStream(upRes);
      }
      await res.close();
    } finally {
      client.close();
    }
  }

  Future<void> _serveSubtitle(HttpResponse res, _RelaySub sub) async {
    String rawText;
    if (_isLocalFilePath(sub.url)) {
      final path = sub.url.startsWith('file://') ? Uri.parse(sub.url).toFilePath() : sub.url;
      rawText = await File(path).readAsString();
    } else {
      final r = await http.get(Uri.parse(sub.url), headers: sub.headers).timeout(const Duration(seconds: 12));
      if (r.statusCode < 200 || r.statusCode >= 300) {
        res.statusCode = r.statusCode;
        await res.close();
        return;
      }
      rawText = utf8.decode(r.bodyBytes, allowMalformed: true);
    }

    final vtt = rawText.trimLeft().startsWith('WEBVTT') ? rawText : srtToWebVtt(rawText);
    final bytes = utf8.encode(vtt);
    res.statusCode = HttpStatus.ok;
    res.headers.set(HttpHeaders.contentTypeHeader, 'text/vtt; charset=utf-8');
    res.headers.contentLength = bytes.length;
    res.add(bytes);
    await res.close();
  }

  /// Rewrites relative/absolute URIs in an HLS `.m3u8` playlist onto [proxyPrefix].
  @visibleForTesting
  static String rewriteHlsPlaylist(
    String playlist, {
    required String baseUrl,
    required String proxyPrefix,
  }) {
    final base = Uri.parse(baseUrl);
    String wrap(String raw) {
      final abs = base.resolve(raw.trim()).toString();
      final b64 = base64Url.encode(utf8.encode(abs)).replaceAll('=', '');
      return '$proxyPrefix$b64';
    }

    final lines = playlist.split(RegExp(r'\r?\n'));
    final out = <String>[];
    for (final line in lines) {
      final t = line.trim();
      if (t.isEmpty) {
        out.add('');
      } else if (t.startsWith('#')) {
        if (t.contains('URI="')) {
          out.add(t.replaceAllMapped(RegExp(r'URI="([^"]+)"'), (m) => 'URI="${wrap(m.group(1)!)}"'));
        } else {
          out.add(t);
        }
      } else {
        out.add(wrap(t));
      }
    }
    return out.join('\n');
  }

  /// Converts standard `.srt` subtitles to WebVTT for Chromecast/browser players.
  @visibleForTesting
  static String srtToWebVtt(String srt) {
    final clean = srt.replaceFirst('\uFEFF', '').replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final converted = clean.replaceAllMapped(
      RegExp(r'(\d{2}:\d{2}:\d{2}),(\d{3})'),
      (m) => '${m.group(1)}.${m.group(2)}',
    );
    return 'WEBVTT\n\n$converted';
  }

  /// Picks the local IPv4 address best matching [targetHost]'s subnet.
  static Future<String> resolveLanIpFor(String targetHost) async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      final targetParts = targetHost.split('.');
      String? samePrefix;
      String? rfc1918;
      String? first;

      for (final nic in interfaces) {
        for (final addr in nic.addresses) {
          final ip = addr.address;
          first ??= ip;
          final parts = ip.split('.');
          if (targetParts.length == 4 && parts.length == 4) {
            if (parts[0] == targetParts[0] && parts[1] == targetParts[1] && parts[2] == targetParts[2]) {
              samePrefix ??= ip;
            }
          }
          if (ip.startsWith('192.168.') || ip.startsWith('10.') || _is172Private(parts)) {
            rfc1918 ??= ip;
          }
        }
      }
      return samePrefix ?? rfc1918 ?? first ?? '127.0.0.1';
    } catch (_) {
      return '127.0.0.1';
    }
  }

  static bool _is172Private(List<String> parts) {
    if (parts.length != 4 || parts[0] != '172') return false;
    final second = int.tryParse(parts[1]) ?? -1;
    return second >= 16 && second <= 31;
  }
}

class _RelayTarget {
  const _RelayTarget({
    required this.url,
    required this.isLocalFile,
    required this.headers,
    required this.contentType,
  });

  final String url;
  final bool isLocalFile;
  final Map<String, String> headers;
  final String contentType;
}

class _RelaySub {
  const _RelaySub({required this.url, required this.headers});
  final String url;
  final Map<String, String> headers;
}
