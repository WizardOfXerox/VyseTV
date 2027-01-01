import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;
import 'dart:typed_data';

import '../../core/platform/tizen_tv.dart' show LinuxTv;
import '../../mpv/support/relay_log.dart';
import 'ts_demask.dart';

/// Local HLS relay on 127.0.0.1, modelled on the London relay's stream-proxy + nginx pipes.
///
/// * Playlists are fetched with spoofed Referer/Origin and every URL is rewritten back through here.
/// * Segments are piped with the same headers, no compression, and their real content type.
/// * mpv's HLS demuxer can't seek inside fMP4 playlists (it reads the new segment with stale
///   sample offsets). Those play as an EDL timeline of their segments instead ([timeline]);
///   when that isn't possible, `from` trims a playlist to start at the segment holding that
///   second and the player reopens it instead of seeking.
class StreamProxy {
  StreamProxy._();
  static final instance = StreamProxy._();

  static const _ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  HttpServer? _server;
  Future<HttpServer>? _starting;
  HttpClient _client = _newClient();
  DateTime _lastGet = DateTime.now();

  static HttpClient _newClient() => HttpClient()
    ..autoUncompress = false
    ..idleTimeout = const Duration(seconds: 30)
    ..maxConnectionsPerHost = 16
    ..connectionTimeout = const Duration(seconds: 10);

  /// Drops idle keep-alive sockets so half-open connections left behind after a
  /// long pause or seek timeout are replaced cleanly while active reads finish.
  void resetIdleConnections() {
    final old = _client;
    _client = _newClient();
    old.close(force: false);
  }
  final _vod = <String, String>{}; // finished (VOD) playlists never change; keep their text
  final _hosts = <String, Map<String, String>>{}; // hosts that want their own headers (anime sources)
  final _exact = <String>{}; // of those, the ones that get nothing else (a link you pasted, a CloudStream extension's)
  final _lent = <String>{}; // of those, the ones that have a playlist's (the next playlist's replace them)

  /// The headers [url]'s host insists on (Referer, Origin, a cookie…), sent instead of the
  /// spoofed ones. The hosts its playlists point to (segment CDNs) get the same, unless they
  /// have their own.
  ///
  /// [exact]: and nothing more. Without it the relay still adds the Referer and Origin it sends
  /// everywhere (Movy's), which the sources were tested with; a link of your own gets none, nor
  /// does a CloudStream extension's: it says itself what its site wants.
  void useHeaders(String url, Map<String, String> headers, {bool exact = false}) {
    final host = Uri.parse(url).host;
    if (exact) {
      _exact.add(host);
      _hosts[host] = headers;
      _lent.remove(host);
      return;
    }
    // (an earlier link's "nothing more" is not this one's)
    if (_exact.remove(host)) {
      _hosts.remove(host);
      _lent.remove(host);
    }
    if (headers.isNotEmpty) {
      _hosts[host] = headers;
      _lent.remove(host);
    }
  }

  // ── for downloads ──

  /// A playlist's text, fetched as the relay fetches it for the player (same headers). The
  /// part after a `#` (a master narrowed to one quality) is not sent.
  Future<String> fetchText(String url) => _text(url.split('#').first);

  /// A piece of a stream (a segment, an init section, a key), fetched as for the player.
  Future<HttpClientResponse> fetch(String url, {String? range}) => _get(url, range: range);

  final _folders = <String, String>{}; // token → a downloaded stream's folder

  /// A random secret at the start of every address this relay hands out. 127.0.0.1 keeps other
  /// devices out, but any other app on this device could still reach the port and have the relay
  /// fetch whatever it liked; without the key it gets a 404.
  static final String _key = () {
    final r = Random.secure();
    return base64Url.encode(List<int>.generate(24, (_) => r.nextInt(256))).replaceAll('=', '');
  }();

  static String _root(int port) => 'http://127.0.0.1:$port/$_key';

  /// An address the player can open for a stream saved in [dir] (its playlists and pieces, with
  /// the names they have on disk): `<answer>/index.m3u8`. Served from this device only.
  Future<String> serveFolder(String dir) async {
    final s = await _start();
    final token = _enc(dir);
    _folders[token] = dir;
    return '${_root(s.port)}/files/$token';
  }

  Future<HttpServer> _start() => _starting ??= () async {
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    s.listen(_handle);
    return _server = s;
  }();

  /// A URL mpv can open in place of [url], optionally starting at the segment holding [from].
  Future<String> wrap(String url, {double? from}) async {
    final s = await _start();
    RelayLog.instance.start();
    return '${_root(s.port)}/hls/${_enc(url)}.m3u8${from == null ? '' : '?from=${from.toStringAsFixed(3)}'}';
  }

  /// Whether the pieces of a playlist get a file ending in their address here (`.ts`, `.m4s`,
  /// `.mp4` for the init section). mpv and Media3 look at what a piece holds; a TV's own player
  /// (an LG's, a Samsung's) may go by the name, and the real names are often made up (`.jpg`,
  /// `.html`, none at all) to look like something else.
  static bool get namesPieces => LinuxTv.isTv;

  /// The ending a piece's address gets on a TV: its own when it is a real one, else what the
  /// playlist says it is ([fmp4]: the playlist has an init section).
  static String pieceEnding(String url, {required bool fmp4, bool init = false, bool key = false, bool subtitles = false}) {
    if (key) return '.key';
    if (init) return '.mp4';
    final name = Uri.tryParse(url)?.pathSegments.where((p) => p.isNotEmpty).lastOrNull ?? '';
    final dot = name.lastIndexOf('.');
    final own = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
    if (const {'ts', 'aac', 'ac3', 'ec3', 'mp3', 'm4a', 'm4s', 'mp4', 'm4v', 'vtt', 'webvtt'}.contains(own)) return '.$own';
    if (subtitles) return '.vtt';
    return fmp4 ? '.m4s' : '.ts';
  }

  /// For fMP4 streams: where a playlist trimmed at [from] really starts (in seconds).
  /// Null when the stream is MPEG-TS, which mpv seeks normally.
  Future<double?> fragmentedStart(String url, double from) async {
    var text = await _text(url);
    var base = url;
    if (text.contains('#EXT-X-STREAM-INF')) {
      final variant = _onlyOf(url) ??
          const LineSplitter().convert(text).map((l) => l.trim()).firstWhere((l) => l.isNotEmpty && !l.startsWith('#'), orElse: () => '');
      if (variant.isEmpty) return null;
      base = Uri.parse(url).resolve(variant).toString();
      text = await _text(base);
    }
    if (!text.contains('#EXT-X-MAP')) return null;
    return _trim(text, from).start;
  }

  /// Off for now: after seeking around, mpv carried on from wherever it was last reading and
  /// jumped ahead (a Movy episode skipped 32:01 to 32:30 every time). Without it, fMP4 streams use
  /// trimmed playlists, reopened on far seeks.
  static const _useTimeline = false;

  /// An fMP4 stream as an mpv EDL timeline: one entry per segment, all sharing the init
  /// fragment. mpv opens whichever segment a seek lands in, so even a far seek stays in the same
  /// stream: no reopen, no black screen. Null when the stream can't be described that way
  /// (MPEG-TS, encrypted, byte ranges, live).
  Future<String?> timeline(String url) async {
    if (!_useTimeline) return null;
    final port = (await _start()).port;
    var text = await _text(url);
    var media = url;
    final audio = <({String url, String? lang, String? name})>[];
    if (text.contains('#EXT-X-STREAM-INF')) {
      // the best rendition, and the separate audio it plays with (if any)
      final lines = const LineSplitter().convert(text).map((l) => l.trim()).toList();
      String? best, group;
      var bw = -1;
      for (var i = 0; i < lines.length; i++) {
        if (!lines[i].startsWith('#EXT-X-STREAM-INF')) continue;
        final b = int.tryParse(RegExp(r'[^-]BANDWIDTH=(\d+)').firstMatch(lines[i])?.group(1) ?? '') ?? 0;
        final next = lines.skip(i + 1).firstWhere((l) => l.isNotEmpty && !l.startsWith('#'), orElse: () => '');
        final only = _onlyOf(url);
        if (only != null && Uri.parse(url).resolve(next).toString() != only) continue; // a quality was picked
        if (next.isNotEmpty && b > bw) {
          bw = b;
          best = next;
          group = _attr(lines[i], 'AUDIO');
        }
      }
      if (best == null) return null;
      for (final l in lines) {
        if (!l.startsWith('#EXT-X-MEDIA:') || _attr(l, 'TYPE') != 'AUDIO' || _attr(l, 'GROUP-ID') != group) continue;
        final u = _attr(l, 'URI');
        if (u != null) audio.add((url: Uri.parse(url).resolve(u).toString(), lang: _attr(l, 'LANGUAGE'), name: _attr(l, 'NAME')));
      }
      media = Uri.parse(url).resolve(best).toString();
    }
    final video = await _dash(media, port);
    if (video == null) return null;
    final parts = ['# mpv EDL v0', '!no_chapters', ...video];
    for (final a in audio) {
      final lines = await _dash(a.url, port);
      if (lines == null) return null;
      parts.add('!new_stream');
      if (a.lang != null || a.name != null) {
        parts.add('!track_meta${a.lang == null ? '' : ',lang=${_esc(a.lang!)}'}${a.name == null ? '' : ',title=${_esc(a.name!)}'}');
      }
      parts.addAll(lines);
    }
    final dir = Directory('${Directory.systemTemp.path}${Platform.pathSeparator}vyse_edl');
    await dir.create(recursive: true);
    final file = File('${dir.path}${Platform.pathSeparator}${media.hashCode.toUnsigned(32)}_$port.edl');
    await file.writeAsString('${parts.join('\n')}\n');
    return file.path;
  }

  /// One fMP4 media playlist as EDL lines: the init fragment, then each segment with its length.
  Future<List<String>?> _dash(String url, int port) async {
    final text = await _text(url);
    if (!text.contains('#EXT-X-ENDLIST') || text.contains('#EXT-X-BYTERANGE')) return null;
    if ('#EXT-X-MAP'.allMatches(text).length != 1 || RegExp(r'#EXT-X-KEY:.*METHOD=(?!NONE)').hasMatch(text)) return null;
    final base = Uri.parse(url);
    String piped(String u) => '${_root(port)}/seg/${_enc(base.resolve(u).toString())}';
    final out = <String>[];
    double? dur;
    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXT-X-MAP:')) {
        final m = _uriRe.firstMatch(line), u = m?.group(1) ?? m?.group(2) ?? m?.group(3);
        if (u == null) return null;
        out.add('!mp4_dash,init=${_esc(piped(u))}');
      } else if (line.startsWith('#EXTINF:')) {
        dur = double.tryParse(line.substring(8).split(',').first);
      } else if (!line.startsWith('#')) {
        if (dur == null || out.isEmpty) return null;
        out.add('${_esc(piped(line))},length=${dur.toStringAsFixed(3)}');
        dur = null;
      }
    }
    return out.length > 1 ? out : null;
  }

  /// The renditions a master playlist offers, best first. Empty for a single-quality stream.
  ///
  /// Each keeps what the master says of it: its size, bitrate, CODECS and frame rate (so the
  /// player can ask this device's decoders about it before playing it). One quality per size;
  /// qualities that give no size are each kept, told apart by their bitrate (they used to be
  /// folded into one "Auto", which left mpv the whole master to read, every variant of it).
  Future<List<StreamVariant>> variants(String url) async {
    final text = await _text(url);
    if (!text.contains('#EXT-X-STREAM-INF')) return const [];
    final base = Uri.parse(url);
    // audio kept as its own track (anime sources): a quality's own playlist is silent, so each
    // quality plays as the master narrowed to it
    // (what a line says comes in any order: YouTube's name the address before the type)
    final splitAudio = const LineSplitter().convert(text).map((l) => l.trim()).any(
      (l) => l.startsWith('#EXT-X-MEDIA:') && _attr(l, 'TYPE') == 'AUDIO' && _attr(l, 'URI') != null,
    );
    final out = <StreamVariant>[];
    final seen = <String>{};
    String? inf;
    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trim();
      if (line.startsWith('#EXT-X-STREAM-INF')) {
        inf = line;
      } else if (inf != null && line.isNotEmpty && !line.startsWith('#')) {
        final res = RegExp(r'RESOLUTION=(\d+)x(\d+)').firstMatch(inf);
        final bw = int.tryParse(RegExp(r'[^-]BANDWIDTH=(\d+)').firstMatch(inf)?.group(1) ?? '') ?? 0;
        final w = int.tryParse(res?.group(1) ?? '') ?? 0, h = int.tryParse(res?.group(2) ?? '') ?? 0;
        final v = base.resolve(line).toString();
        final key = w > 0 || h > 0 ? '${w}x$h' : (bw > 0 ? 'bw$bw' : v);
        if (seen.add(key)) {
          out.add(StreamVariant(
            url: splitAudio ? _narrowed(url, v) : v,
            width: w,
            height: h,
            bandwidth: bw,
            codecs: _attr(inf, 'CODECS'),
            frameRate: double.tryParse(_attr(inf, 'FRAME-RATE') ?? '') ?? 0,
          ));
        }
        inf = null;
      }
    }
    out.sort((a, b) => b.width != a.width ? b.width - a.width : b.bandwidth - a.bandwidth);
    return out;
  }

  Future<void> close() async {
    await _server?.close(force: true);
    _server = null;
    _starting = null;
  }

  // ── routes ──

  Future<void> _handle(HttpRequest req) async {
    final all = req.uri.pathSegments;
    // (no key, no answer: see [_key])
    if (all.isEmpty || all.first != _key) {
      req.response.statusCode = HttpStatus.notFound;
      try {
        await req.response.close();
      } catch (_) {}
      return;
    }
    final seg = all.sublist(1);
    final log = RelayLog.instance;
    try {
      // (an address's own name is base64url, which has no dot: what follows one is the ending a
      // TV's player was given, see namesPieces)
      if (seg.length == 2 && seg[0] == 'hls') {
        log.playlists++;
        await _playlist(req, _dec(seg[1].split('.').first), double.tryParse(req.uri.queryParameters['from'] ?? ''),
            subtitles: req.uri.queryParameters['sub'] == '1');
      } else if (seg.length == 2 && seg[0] == 'seg') {
        log.pieces++;
        final dot = seg[1].indexOf('.');
        await _segment(req, _dec(seg[1].split('.').first), ending: dot < 0 ? '' : seg[1].substring(dot));
      } else if (seg.length >= 3 && seg[0] == 'files') {
        await _saved(req, seg[1], seg.sublist(2));
      } else {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      }
    } catch (e) {
      final what = seg.isNotEmpty && seg[0] == 'hls' ? 'playlist' : 'piece';
      String host = '';
      try {
        host = seg.length == 2 ? Uri.parse(_dec(seg[1].split('.').first)).host : '';
      } catch (_) {}
      log.trouble(what, e is HttpException ? e.message : e.runtimeType.toString(), host: host);
      try {
        req.response.statusCode = HttpStatus.badGateway;
        await req.response.close();
      } catch (_) {}
    }
  }

  Future<void> _playlist(HttpRequest req, String target, double? from, {bool subtitles = false}) async {
    var text = await _text(target);
    if (!text.contains('#EXTM3U')) throw const HttpException('not a playlist');
    final base = Uri.parse(target);
    final port = _server!.port;
    final q = from == null ? '' : '?from=${from.toStringAsFixed(3)}';
    // (on a TV a subtitle rendition says it is one, so its pieces are named as WebVTT)
    String hls(String u, {bool sub = false}) =>
        '${_root(port)}/hls/${_enc(u)}.m3u8$q${sub && namesPieces ? '${q.isEmpty ? '?' : '&'}sub=1' : ''}';
    final fmp4 = text.contains('#EXT-X-MAP');
    String piped(String u, {bool init = false, bool key = false}) =>
        '${_root(port)}/seg/${_enc(u)}${namesPieces ? pieceEnding(u, fmp4: fmp4, init: init, key: key, subtitles: subtitles) : ''}';
    final own = _hosts[base.host];
    String abs(String u) {
      final r = base.resolve(u).toString();
      final host = Uri.parse(r).host;
      if (own == null) {
        // (a playlist that wants nothing of its own doesn't go on with another's)
        if (_lent.remove(host)) {
          _hosts.remove(host);
          _exact.remove(host);
        }
      } else {
        // (one video host can serve several sites, each with a Referer of its own: the site
        // playing now is the one that counts)
        if (host != base.host && (!_hosts.containsKey(host) || _lent.contains(host))) {
          _hosts[host] = own;
          _lent.add(host);
          _exact.contains(base.host) ? _exact.add(host) : _exact.remove(host);
        }
      }
      return r;
    }

    final master = text.contains('#EXT-X-STREAM-INF');
    if (!master && from != null && text.contains('#EXT-X-MAP')) text = _trim(text, from).text;
    final only = master ? _onlyOf(target) : null;
    // a master narrowed to one quality keeps only the sound and subtitle renditions that quality
    // names (its AUDIO and SUBTITLES groups), and no I-frame playlists: mpv's HLS reader opens and
    // probes every playlist a master lists, one after another, and one that fails to open fails
    // the whole stream (FFmpeg's hls.c). A quality that names no group keeps them all, as before.
    final groups = only == null ? null : _groupsOf(text, base, only);

    var streamInf = false;
    String? inf; // a narrowed master holds each quality's line until it knows which it is
    final out = StringBuffer();
    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#')) {
        if (line.startsWith('#EXT-X-STREAM-INF')) {
          streamInf = true;
          if (only != null) {
            inf = line;
            continue;
          }
        }
        if (groups != null && line.startsWith('#EXT-X-I-FRAME-STREAM-INF')) continue;
        if (groups != null && line.startsWith('#EXT-X-MEDIA:')) {
          final type = _attr(line, 'TYPE'), group = _attr(line, 'GROUP-ID');
          if (type == 'AUDIO' && groups.audio != null && group != groups.audio) continue;
          if (type == 'SUBTITLES' && groups.subtitles != null && group != groups.subtitles) continue;
        }
        if (line.startsWith('#EXT-X-MEDIA:') || line.startsWith('#EXT-X-I-FRAME-STREAM-INF')) {
          final sub = _attr(line, 'TYPE') == 'SUBTITLES';
          out.writeln(_replaceUri(line, (u) => hls(abs(u), sub: sub)));
        } else if (line.startsWith('#EXT-X-MAP:') || line.startsWith('#EXT-X-KEY:') || line.startsWith('#EXT-X-SESSION-KEY:')) {
          final init = line.startsWith('#EXT-X-MAP:');
          out.writeln(_replaceUri(line, (u) => piped(abs(u), init: init, key: !init)));
        } else {
          out.writeln(line);
        }
        continue;
      }
      final u = abs(line);
      if (only != null && streamInf) {
        if (u == only) {
          out
            ..writeln(inf)
            ..writeln(hls(u));
        }
        inf = null;
        streamInf = false;
      } else if (streamInf || (u.contains('.m3u8') && !_pieceUnder.hasMatch(u))) {
        out.writeln(hls(u));
        streamInf = false;
      } else {
        out.writeln(piped(u));
      }
    }
    final body = utf8.encode(out.toString());
    req.response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType('application', 'vnd.apple.mpegurl', charset: 'utf-8')
      ..headers.contentLength = body.length
      ..add(body);
    await req.response.close();
  }

  /// The AUDIO and SUBTITLES groups the quality [only] of a master ([text], at [base]) names.
  static ({String? audio, String? subtitles}) _groupsOf(String text, Uri base, String only) {
    String? inf;
    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trim();
      if (line.startsWith('#EXT-X-STREAM-INF')) {
        inf = line;
      } else if (inf != null && line.isNotEmpty && !line.startsWith('#')) {
        if (base.resolve(line).toString() == only) return (audio: _attr(inf, 'AUDIO'), subtitles: _attr(inf, 'SUBTITLES'));
        inf = null;
      }
    }
    return (audio: null, subtitles: null);
  }

  /// How long a piece's transfer may send nothing before it is asked again from the byte it got
  /// to (about Media3's own read timeout). Tests shorten it.
  static Duration stallAfter = const Duration(seconds: 8);

  /// How many times one piece is asked again after its transfer broke off.
  static const resumeTries = 3;

  int _seeks = 0;

  /// The player seeked. A piece asked for before this whose transfer then breaks off is not
  /// asked for again: the player has moved on from it (Media3 and mpv drop the piece they were
  /// reading when they seek out of what they hold), and nothing tells the relay so until it next
  /// writes to it, which a stalled host never lets it do. Carrying such pieces on held one of a
  /// host's connections each for up to three asks (half a minute or more apiece), and a run of
  /// skips on a stalling host used them all up, so the piece the player wanted next waited behind
  /// pieces nobody wanted. A piece the player still reads and that comes up short is asked for
  /// again by the player itself (Media3 carries on from the byte it reached).
  void seeked() {
    _seeks++;
    if (DateTime.now().difference(_lastGet) > const Duration(seconds: 90)) {
      resetIdleConnections();
    }
  }

  Future<void> _segment(HttpRequest req, String target, {String ending = ''}) async {
    final seeks = _seeks;
    final range = req.headers.value(HttpHeaders.rangeHeader);
    final hidden = _hidden[target];
    // a part of a piece hidden in a picture: the same part of the video inside it
    if (range != null && hidden != null) return _hiddenPart(req, target, range, hidden);
    // a cold CDN edge can stall or fail the first ask for a piece while it pulls it in (ReCloud's
    // does); a second ask usually gets it, so the player never sees that first failure
    HttpClientResponse? up;
    for (var i = 0; up == null; i++) {
      if (seeks != _seeks) {
        RelayLog.instance.dropped++;
        return req.response.close();
      }
      try {
        final r = await _get(target, range: range);
        if (seeks != _seeks) {
          unawaited(r.drain<void>().catchError((Object _) {}));
          RelayLog.instance.dropped++;
          return await req.response.close();
        }
        if (r.statusCode >= 500 && i == 0) {
          await r.drain<void>().timeout(const Duration(seconds: 3), onTimeout: () {});
          continue;
        }
        up = r;
      } catch (_) {
        if (i > 0 || seeks != _seeks) rethrow;
      }
    }
    if (up.statusCode >= 400) RelayLog.instance.trouble('piece', 'HTTP ${up.statusCode}', host: Uri.tryParse(target)?.host ?? '');
    final zipped = _gzipped(up);
    final body = StreamIterator<List<int>>(zipped ? up.cast<List<int>>().transform(gzip.decoder) : up);
    // the first bytes say whether the piece is video dressed up as a PNG picture
    final head = BytesBuilder(copy: false);
    ({int start, int? length})? inside;
    while (up.statusCode < 300) {
      bool moved;
      try {
        moved = await body.moveNext().timeout(stallAfter);
      } on TimeoutException {
        break;
      }
      if (!moved) break;
      head.add(body.current);
      final bytes = head.toBytes();
      if (_png(bytes)) {
        inside = hiddenVideo(bytes);
      } else if (looksLikeDisguisedImageHeader(bytes)) {
        final off = findDisguisedMediaOffset(bytes);
        if (off > 0) {
          inside = (start: off, length: null);
        } else if (bytes.length >= 4096) {
          break;
        }
      } else {
        break;
      }
      if (inside != null || bytes.length >= 65536) break;
    }
    // where this answer's bytes sit in the piece, so a transfer that breaks off can be carried on
    // with a range (not for a compressed answer, nor one whose length is not said)
    final span = zipped || up.statusCode >= 300 ? null : _span(up);
    final res = req.response;
    if (inside != null) {
      final total = zipped ? -1 : up.contentLength;
      final length = inside.length ?? (total >= 0 ? total - inside.start : null);
      if (length != null) _hidden[target] = (start: inside.start, length: length);
      if (range != null && length != null) {
        // asked for a part before the relay knew: ask again for that part of the video
        await body.cancel();
        return _hiddenPart(req, target, range, (start: inside.start, length: length));
      }
      res
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType('video', 'mp2t');
      if (length != null) res.headers.contentLength = length;
      res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      if (req.method != 'HEAD') await res.addStream(_window(_resumable(target, body, head.toBytes(), span, seeks: seeks), inside.start, length));
      await body.cancel();
      return res.close();
    }
    res.statusCode = up.statusCode;
    res.headers.contentType = _segmentType(up.headers.contentType, target, ending: ending);
    if (up.contentLength >= 0 && !zipped) res.headers.contentLength = up.contentLength;
    final cr = up.headers.value(HttpHeaders.contentRangeHeader);
    if (cr != null) res.headers.set(HttpHeaders.contentRangeHeader, cr);
    // (a busy host's "wait this long" goes on to the player, which waits it out: Media3's
    // ServerBusyPolicy on Android)
    final wait = up.headers.value(HttpHeaders.retryAfterHeader);
    if (up.statusCode >= 400 && wait != null) res.headers.set(HttpHeaders.retryAfterHeader, wait);
    res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    if (req.method == 'HEAD') {
      await body.cancel();
    } else {
      await res.addStream(_resumable(target, body, head.takeBytes(), span, seeks: seeks));
    }
    await res.close();
  }

  /// Where an answer's body sits in the file it is part of, first and last byte: from its
  /// Content-Range (206), or all of it (200 with a length). Null when that is not said.
  static ({int start, int end})? _span(HttpClientResponse up) {
    if (up.statusCode == HttpStatus.partialContent) {
      final m = RegExp(r'^bytes (\d+)-(\d+)/').firstMatch(up.headers.value(HttpHeaders.contentRangeHeader)?.trim() ?? '');
      if (m == null) return null;
      return (start: int.parse(m[1]!), end: int.parse(m[2]!));
    }
    if (up.statusCode == HttpStatus.ok && up.contentLength > 0) return (start: 0, end: up.contentLength - 1);
    return null;
  }

  /// A piece's bytes for the player: [head] (what was read to look at it), then the rest of
  /// [first]. When the piece's place is known ([span]) and its transfer breaks off (it ends short,
  /// fails, or sends nothing for [stallAfter]), the rest is asked for again with a range from the
  /// byte it got to, up to [resumeTries] times, and carried on in the same answer.
  ///
  /// FFmpeg drops the rest of a piece whose transfer ends early and goes on to the next (its
  /// hls.c), so mpv lost up to a whole piece of picture and sound each time a CDN cut one off,
  /// most of all at 4K, where a piece is 10 MB or more; Media3 carries a broken piece on itself.
  /// Without a known place nothing changes: the answer ends where the transfer did. Nor when the
  /// player has seeked since the piece was asked for ([seeks], see [seeked]).
  Stream<List<int>> _resumable(String target, StreamIterator<List<int>> first, Uint8List head, ({int start, int end})? span, {int? seeks}) async* {
    var it = first;
    var sent = 0;
    var tries = 0;
    final want = span == null ? null : span.end - span.start + 1;
    try {
      if (head.isNotEmpty) {
        sent += head.length;
        yield head;
      }
      while (true) {
        Object? broke;
        while (true) {
          bool more;
          try {
            more = span == null ? await it.moveNext() : await it.moveNext().timeout(stallAfter);
          } on TimeoutException {
            broke = 'sent nothing for ${stallAfter.inSeconds} s';
            break;
          } catch (e) {
            if (span == null) rethrow;
            broke = e is HttpException ? e.message : e.runtimeType;
            break;
          }
          if (!more) break;
          var c = it.current;
          // (never more than the piece holds)
          if (want != null && sent + c.length > want) c = c.sublist(0, want - sent);
          sent += c.length;
          if (c.isNotEmpty) yield c;
          if (want != null && sent >= want) return;
        }
        if (span == null || want == null || sent >= want) return;
        await it.cancel();
        final host = Uri.tryParse(target)?.host ?? '';
        if (seeks != null && seeks != _seeks) {
          RelayLog.instance.dropped++;
          return;
        }
        StreamIterator<List<int>>? next;
        while (next == null && tries < resumeTries && (seeks == null || seeks == _seeks)) {
          tries++;
          next = await _rest(target, span.start + sent, span.end);
        }
        if (next == null) {
          RelayLog.instance.trouble('piece', 'broke off at $sent of $want bytes${broke == null ? '' : ' ($broke)'}', host: host);
          return;
        }
        RelayLog.instance.resumed++;
        it = next;
      }
    } finally {
      await it.cancel();
    }
  }

  /// The bytes [from] to [to] of [target], when its host answers with exactly those.
  Future<StreamIterator<List<int>>?> _rest(String target, int from, int to) async {
    try {
      final r = await _get(target, range: 'bytes=$from-$to');
      final cr = r.headers.value(HttpHeaders.contentRangeHeader)?.trim() ?? '';
      if (r.statusCode != HttpStatus.partialContent || !cr.startsWith('bytes $from-') || _gzipped(r)) {
        // (a whole file sent instead of the part is not read: its connection is dropped)
        await r.listen(null).cancel();
        return null;
      }
      return StreamIterator<List<int>>(r);
    } catch (_) {
      return null;
    }
  }

  final _hidden = <String, ({int start, int length})>{}; // pieces hidden in a picture: where their video sits

  /// Some hosts dress MPEG-TS pieces up as PNG pictures (Cinejoy's Polaris, on TikTok's picture
  /// CDN: a 1x1 picture with the video in a chunk of its own; others put it after the picture's
  /// end). mpv opens such a piece as a picture, so the relay hands over the video alone. Where
  /// the video sits in [head] (the piece's first bytes), or null when it isn't one of those (or
  /// [head] is too short to tell).
  static ({int start, int? length})? hiddenVideo(List<int> head) {
    if (!_png(head)) return null;
    var at = 8;
    while (at + 8 <= head.length) {
      final size = (head[at] << 24) | (head[at + 1] << 16) | (head[at + 2] << 8) | head[at + 3];
      final type = String.fromCharCodes(head.sublist(at + 4, at + 8));
      final data = at + 8;
      if (type == 'IEND') {
        final after = data + size + 4;
        return after < head.length && head[after] == 0x47 ? (start: after, length: null) : null;
      }
      // MPEG-TS: packets of 188 bytes, each starting with 0x47
      if (data < head.length && head[data] == 0x47 && size >= 188 && (data + 188 >= head.length || head[data + 188] == 0x47)) {
        return (start: data, length: size);
      }
      at = data + size + 4;
    }
    return null;
  }

  static bool _png(List<int> b) =>
      b.length >= 8 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47 && b[4] == 0x0D && b[5] == 0x0A && b[6] == 0x1A && b[7] == 0x0A;

  /// [length] bytes from [start] of what [all] carries.
  static Stream<List<int>> _window(Stream<List<int>> all, int start, int? length) async* {
    var skip = start, left = length ?? -1;
    await for (var c in all) {
      if (skip >= c.length) {
        skip -= c.length;
        continue;
      }
      if (skip > 0) {
        c = c.sublist(skip);
        skip = 0;
      }
      if (left < 0) {
        yield c;
        continue;
      }
      if (c.length >= left) {
        if (left > 0) yield c.sublist(0, left);
        return;
      }
      left -= c.length;
      yield c;
    }
  }

  /// The part [range] asks for of the video hidden in a piece, fetched as that part of the piece.
  Future<void> _hiddenPart(HttpRequest req, String target, String range, ({int start, int length}) inside) async {
    final seeks = _seeks;
    final res = req.response;
    final m = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(range.trim());
    final a = int.tryParse(m?[1] ?? ''), b = int.tryParse(m?[2] ?? '');
    final from = a ?? (b == null ? 0 : (inside.length - b).clamp(0, inside.length));
    final to = a == null ? inside.length - 1 : ((b == null || b >= inside.length) ? inside.length - 1 : b);
    if (m == null || from > to) {
      res
        ..statusCode = HttpStatus.requestedRangeNotSatisfiable
        ..headers.set(HttpHeaders.contentRangeHeader, 'bytes */${inside.length}');
      return res.close();
    }
    HttpClientResponse? up;
    for (var i = 0; up == null; i++) {
      if (seeks != _seeks) {
        RelayLog.instance.dropped++;
        return res.close();
      }
      try {
        final r = await _get(target, range: 'bytes=${inside.start + from}-${inside.start + to}');
        if (r.statusCode >= 500 && i == 0) {
          await r.drain<void>().timeout(const Duration(seconds: 3), onTimeout: () {});
          continue;
        }
        up = r;
      } catch (_) {
        if (i > 0 || seeks != _seeks) rethrow;
      }
    }
    if (up.statusCode != HttpStatus.partialContent) {
      await up.drain<void>();
      res.statusCode = HttpStatus.badGateway;
      return res.close();
    }
    res
      ..statusCode = HttpStatus.partialContent
      ..headers.contentType = ContentType('video', 'mp2t')
      ..headers.contentLength = to - from + 1;
    res.headers
      ..set(HttpHeaders.contentRangeHeader, 'bytes $from-$to/${inside.length}')
      ..set(HttpHeaders.acceptRangesHeader, 'bytes');
    if (req.method == 'HEAD') {
      await up.drain<void>();
    } else {
      final first = inside.start + from;
      await res.addStream(_resumable(target, StreamIterator<List<int>>(up), Uint8List(0), _span(up) ?? (start: first, end: inside.start + to), seeks: seeks));
    }
    await res.close();
  }

  /// One file of a downloaded stream ([serveFolder]), whole or the range asked for.
  Future<void> _saved(HttpRequest req, String token, List<String> path) async {
    final dir = _folders[token];
    final res = req.response;
    if (dir == null || path.any((p) => p.isEmpty || p == '..' || p == '.' || p.contains('\\') || p.contains(':'))) {
      res.statusCode = HttpStatus.notFound;
      return res.close();
    }
    final file = File([dir, ...path].join(Platform.pathSeparator));
    if (!await file.exists()) {
      res.statusCode = HttpStatus.notFound;
      return res.close();
    }
    var length = await file.length();
    final name = path.last.toLowerCase();
    // a piece saved as it came: video hidden in a picture (see hiddenVideo) is served without it
    var base = 0;
    if (!name.endsWith('.m3u8') && !name.endsWith('.vtt') && !name.endsWith('.webvtt') && length > 8) {
      final head = await file.openRead(0, length < 65536 ? length : 65536).fold(BytesBuilder(copy: false), (b, c) => b..add(c));
      final inside = hiddenVideo(head.toBytes());
      if (inside != null) {
        base = inside.start;
        length = inside.length ?? length - base;
      }
    }
    res.headers.contentType = base > 0
        ? ContentType('video', 'mp2t')
        : name.endsWith('.m3u8')
        ? ContentType('application', 'vnd.apple.mpegurl', charset: 'utf-8')
        : name.endsWith('.ts')
        ? ContentType('video', 'mp2t')
        : name.endsWith('.vtt') || name.endsWith('.webvtt')
        ? ContentType('text', 'vtt', charset: 'utf-8')
        : name.endsWith('.m4s') || name.endsWith('.mp4') || name.endsWith('.m4a')
        ? ContentType('video', 'mp4')
        : ContentType.binary;
    res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    var start = 0, end = length - 1;
    final m = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(req.headers.value(HttpHeaders.rangeHeader) ?? '');
    if (m != null && length > 0) {
      final a = int.tryParse(m[1]!), b = int.tryParse(m[2]!);
      if (a == null && b != null) {
        start = length - b < 0 ? 0 : length - b; // the last b bytes
      } else if (a != null) {
        start = a;
        if (b != null && b < end) end = b;
      }
      if (start > end || start >= length) {
        res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        res.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$length');
        return res.close();
      }
      res.statusCode = HttpStatus.partialContent;
      res.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$length');
    }
    res.headers.contentLength = length == 0 ? 0 : end - start + 1;
    if (req.method != 'HEAD' && length > 0) await res.addStream(file.openRead(base + start, base + end + 1));
    await res.close();
  }

  // ── playlists ──

  Future<String> _text(String url) async {
    final clean = url.split('#').first;
    final hit = _vod[clean];
    if (hit != null) return hit;
    for (var i = 0;; i++) {
      try {
        final up = await _get(clean);
        final text = await utf8.decodeStream(_gzipped(up) ? up.cast<List<int>>().transform(gzip.decoder) : up).timeout(stallAfter * 2);
        if (up.statusCode >= 500 && i == 0) continue;
        if (up.statusCode >= 300) throw HttpException('playlist ${up.statusCode}');
        if (RegExp(r'<MPD\b', caseSensitive: false).hasMatch(text)) {
          final converted = _mpdToHls(clean, text);
          if (converted != null) return converted;
        }
        if (text.contains('#EXT-X-ENDLIST') || text.contains('#EXT-X-STREAM-INF')) _vod[clean] = text;
        return text;
      } catch (e) {
        if (i > 0 || e is HttpException) rethrow;
      }
    }
  }

  /// Translates a static MPEG-DASH `<MPD>` manifest using `<SegmentTemplate>` (`<SegmentTimeline>`
  /// or fixed `duration`) into a master HLS `#EXTM3U` playlist and per-track fMP4 VOD playlists
  /// cached in [_vod], so players without a DASH demuxer (Android/desktop libmpv) play all
  /// video and audio representations natively through the relay.
  String? _mpdToHls(String url, String mpd) {
    final mpdOpen = RegExp(r'<MPD\b([^>]*)>', caseSensitive: false).firstMatch(mpd);
    if (mpdOpen == null) return null;
    final mpdAttrs = mpdOpen.group(1) ?? '';
    if ((_xmlAttr(mpdAttrs, 'type') ?? 'static').toLowerCase() == 'dynamic') return null;

    final rootUri = Uri.parse(url);
    final totalSec = _isoDuration(_xmlAttr(mpdAttrs, 'mediaPresentationDuration'));
    final mpdBase = _resolveDirectBaseUrl(rootUri, mpd);

    final periodMatch = RegExp(r'<Period\b([^>]*)>(.*?)</Period>', caseSensitive: false, dotAll: true).firstMatch(mpd);
    final periodBody = periodMatch?.group(2) ?? mpd;
    final periodBase = _resolveDirectBaseUrl(mpdBase, periodBody);
    final periodTpl = _parseSegmentTemplate(periodBody, directOnly: true);

    final sets = RegExp(r'<AdaptationSet\b([^>]*)>(.*?)</AdaptationSet>', caseSensitive: false, dotAll: true).allMatches(periodBody);
    final videos = <_MpdTrack>[];
    final audios = <_MpdTrack>[];
    var trackIdx = 0;

    for (final setMatch in sets) {
      final setAttrs = setMatch.group(1) ?? '';
      final setBody = setMatch.group(2) ?? '';
      final setBase = _resolveDirectBaseUrl(periodBase, setBody);
      final setTpl = _mergeSegmentTemplate(_parseSegmentTemplate(setBody, directOnly: true), periodTpl);
      final setLang = _xmlAttr(setAttrs, 'lang') ?? '';
      final setContentType = (_xmlAttr(setAttrs, 'contentType') ?? '').toLowerCase();
      final setMime = (_xmlAttr(setAttrs, 'mimeType') ?? '').toLowerCase();
      final setFrameRate = _xmlAttr(setAttrs, 'frameRate');
      final maxW = int.tryParse(_xmlAttr(setAttrs, 'maxWidth') ?? '') ?? 0;
      final maxH = int.tryParse(_xmlAttr(setAttrs, 'maxHeight') ?? '') ?? 0;

      final reps = RegExp(r'<Representation\b([^>]*?)(?:/>|>(.*?)</Representation>)', caseSensitive: false, dotAll: true).allMatches(setBody);
      for (final repMatch in reps) {
        final repAttrs = repMatch.group(1) ?? '';
        final repBody = repMatch.group(2) ?? '';
        final repMime = (_xmlAttr(repAttrs, 'mimeType') ?? setMime).toLowerCase();
        final isVideo = setContentType == 'video' || repMime.startsWith('video/');
        final isAudio = !isVideo && (setContentType == 'audio' || repMime.startsWith('audio/') || setBody.contains('<AudioChannelConfiguration') || _xmlAttr(repAttrs, 'audioSamplingRate') != null);
        if (!isVideo && !isAudio) continue;

        final repBase = _resolveDirectBaseUrl(setBase, repBody);
        final tpl = _mergeSegmentTemplate(_parseSegmentTemplate(repBody, directOnly: false), setTpl);
        final repId = _xmlAttr(repAttrs, 'id') ?? '$trackIdx';
        final mediaPlaylist = _buildMpdTrackPlaylist(repBase, tpl, repId, totalSec);
        if (mediaPlaylist == null) continue;

        final trackUrl = _withQueryParam(url, '__mpd_track', '${isVideo ? 'v' : 'a'}${trackIdx++}');
        _vod[trackUrl] = mediaPlaylist;
        final w = int.tryParse(_xmlAttr(repAttrs, 'width') ?? '') ?? (isVideo ? maxW : 0);
        final h = int.tryParse(_xmlAttr(repAttrs, 'height') ?? '') ?? (isVideo ? maxH : 0);
        final bw = int.tryParse(_xmlAttr(repAttrs, 'bandwidth') ?? '') ?? (isVideo ? 1000000 : 128000);
        final codecs = _xmlAttr(repAttrs, 'codecs') ?? '';
        final fps = _parseFrameRate(_xmlAttr(repAttrs, 'frameRate') ?? setFrameRate);
        final lang = _xmlAttr(repAttrs, 'lang') ?? setLang;
        final track = _MpdTrack(
          url: trackUrl,
          width: w,
          height: h,
          bandwidth: bw,
          codecs: codecs,
          frameRate: fps,
          lang: lang,
          isMain: setBody.contains('value="main"'),
        );
        (isVideo ? videos : audios).add(track);
      }
    }

    if (videos.isEmpty) return null;
    videos.sort((a, b) => b.height != a.height ? b.height - a.height : b.bandwidth.compareTo(a.bandwidth));
    audios.sort((a, b) {
      if (a.isMain != b.isMain) return a.isMain ? -1 : 1;
      return b.bandwidth.compareTo(a.bandwidth);
    });

    final master = StringBuffer()
      ..writeln('#EXTM3U')
      ..writeln('#EXT-X-VERSION:7');
    final hasAudio = audios.isNotEmpty;
    if (hasAudio) {
      for (var i = 0; i < audios.length; i++) {
        final a = audios[i];
        final langAttr = a.lang.isNotEmpty ? ',LANGUAGE="${_escAttr(a.lang)}"' : '';
        final name = a.lang.isNotEmpty ? '${a.lang.toUpperCase()}${i > 0 ? ' ${i + 1}' : ''}' : 'Audio${i > 0 ? ' ${i + 1}' : ''}';
        master.writeln(
          '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="${_escAttr(name)}"$langAttr,DEFAULT=${i == 0 ? 'YES' : 'NO'},AUTOSELECT=YES,URI="${a.url}"',
        );
      }
    }
    final primaryAudioCodec = audios.isNotEmpty ? audios.first.codecs : '';
    for (final v in videos) {
      final codecs = [if (v.codecs.isNotEmpty) v.codecs, if (primaryAudioCodec.isNotEmpty) primaryAudioCodec].join(',');
      final attrs = <String>[
        'BANDWIDTH=${v.bandwidth}',
        if (v.width > 0 && v.height > 0) 'RESOLUTION=${v.width}x${v.height}',
        if (codecs.isNotEmpty) 'CODECS="${_escAttr(codecs)}"',
        if (v.frameRate > 0) 'FRAME-RATE=${v.frameRate.toStringAsFixed(3)}',
        if (hasAudio) 'AUDIO="audio"',
      ];
      master
        ..writeln('#EXT-X-STREAM-INF:${attrs.join(',')}')
        ..writeln(v.url);
    }
    final out = master.toString();
    _vod[url] = out;
    return out;
  }

  static String? _buildMpdTrackPlaylist(Uri baseUri, _SegmentTemplate tpl, String repId, double totalSec) {
    final media = tpl.media;
    if (media == null || media.isEmpty) return null;
    final scale = tpl.timescale > 0 ? tpl.timescale : 1;
    final segs = <({String uri, double dur})>[];
    var seq = tpl.startNumber;
    var maxDur = 1.0;

    if (tpl.timeline.isNotEmpty) {
      var curT = 0;
      for (final s in tpl.timeline) {
        if (s.t != null) curT = s.t!;
        if (s.d <= 0) continue;
        final count = s.r < 0 ? 1 : (1 + s.r).clamp(1, 50000);
        final dur = s.d / scale;
        if (dur > maxDur) maxDur = dur;
        for (var k = 0; k < count; k++) {
          final rel = _expandDashTemplate(media, repId, seq, curT);
          segs.add((uri: baseUri.resolve(rel).toString(), dur: dur));
          curT += s.d;
          seq++;
        }
      }
    } else if (tpl.duration > 0 && totalSec > 0) {
      final dur = tpl.duration / scale;
      maxDur = dur;
      final count = ((totalSec * scale) / tpl.duration).ceil().clamp(1, 50000);
      var curT = 0;
      for (var k = 0; k < count; k++) {
        final rel = _expandDashTemplate(media, repId, seq, curT);
        segs.add((uri: baseUri.resolve(rel).toString(), dur: dur));
        curT += tpl.duration;
        seq++;
      }
    }
    if (segs.isEmpty) return null;

    final out = StringBuffer()
      ..writeln('#EXTM3U')
      ..writeln('#EXT-X-VERSION:7')
      ..writeln('#EXT-X-TARGETDURATION:${maxDur.ceil().clamp(1, 3600)}')
      ..writeln('#EXT-X-PLAYLIST-TYPE:VOD');
    if (tpl.initialization != null && tpl.initialization!.isNotEmpty) {
      final initRel = _expandDashTemplate(tpl.initialization!, repId, tpl.startNumber, 0);
      out.writeln('#EXT-X-MAP:URI="${baseUri.resolve(initRel).toString()}"');
    }
    for (final s in segs) {
      out
        ..writeln('#EXTINF:${s.dur.toStringAsFixed(6)},')
        ..writeln(s.uri);
    }
    out.writeln('#EXT-X-ENDLIST');
    return out.toString();
  }

  static Uri _resolveDirectBaseUrl(Uri current, String xmlBody) {
    final stripped = xmlBody
        .replaceAll(RegExp(r'<Period\b.*?</Period>', caseSensitive: false, dotAll: true), '')
        .replaceAll(RegExp(r'<AdaptationSet\b.*?</AdaptationSet>', caseSensitive: false, dotAll: true), '')
        .replaceAll(RegExp(r'<Representation\b.*?(?:/>|>.*?</Representation>)', caseSensitive: false, dotAll: true), '');
    final m = RegExp(r'<BaseURL\b[^>]*>([^<]+)</BaseURL>', caseSensitive: false).firstMatch(stripped);
    if (m == null) return current;
    final raw = _xmlUnescape(m.group(1)!.trim());
    if (raw.isEmpty) return current;
    return current.resolve(raw);
  }

  static _SegmentTemplate _parseSegmentTemplate(String body, {required bool directOnly}) {
    final hay = directOnly
        ? body
            .replaceAll(RegExp(r'<AdaptationSet\b.*?</AdaptationSet>', caseSensitive: false, dotAll: true), '')
            .replaceAll(RegExp(r'<Representation\b.*?(?:/>|>.*?</Representation>)', caseSensitive: false, dotAll: true), '')
        : body;
    final m = RegExp(r'<SegmentTemplate\b([^>]*?)(?:/>|>(.*?)</SegmentTemplate>)', caseSensitive: false, dotAll: true).firstMatch(hay);
    if (m == null) return const _SegmentTemplate();
    final attrs = m.group(1) ?? '';
    final inner = m.group(2) ?? '';
    final timeline = <_TimelineEntry>[];
    final tlMatch = RegExp(r'<SegmentTimeline\b[^>]*>(.*?)</SegmentTimeline>', caseSensitive: false, dotAll: true).firstMatch(inner);
    if (tlMatch != null) {
      for (final sm in RegExp(r'<S\b([^>]*)/?>', caseSensitive: false).allMatches(tlMatch.group(1)!)) {
        final sa = sm.group(1) ?? '';
        final d = int.tryParse(_xmlAttr(sa, 'd') ?? '') ?? 0;
        if (d <= 0) continue;
        timeline.add((
          t: int.tryParse(_xmlAttr(sa, 't') ?? ''),
          d: d,
          r: int.tryParse(_xmlAttr(sa, 'r') ?? '') ?? 0,
        ));
      }
    }
    return _SegmentTemplate(
      timescale: int.tryParse(_xmlAttr(attrs, 'timescale') ?? '') ?? 0,
      startNumber: int.tryParse(_xmlAttr(attrs, 'startNumber') ?? '') ?? 1,
      duration: int.tryParse(_xmlAttr(attrs, 'duration') ?? '') ?? 0,
      initialization: _xmlAttr(attrs, 'initialization'),
      media: _xmlAttr(attrs, 'media'),
      timeline: timeline,
    );
  }

  static _SegmentTemplate _mergeSegmentTemplate(_SegmentTemplate child, _SegmentTemplate parent) => _SegmentTemplate(
    timescale: child.timescale > 0 ? child.timescale : parent.timescale,
    startNumber: child.media != null || child.initialization != null || child.timescale > 0 ? child.startNumber : parent.startNumber,
    duration: child.duration > 0 ? child.duration : parent.duration,
    initialization: child.initialization ?? parent.initialization,
    media: child.media ?? parent.media,
    timeline: child.timeline.isNotEmpty ? child.timeline : parent.timeline,
  );

  static String _expandDashTemplate(String template, String repId, int number, int time) {
    return template
        .replaceAll(r'$$', '\u0000')
        .replaceAll(r'$RepresentationID$', repId)
        .replaceAllMapped(RegExp(r'\$(Number|Time)(?:%0(\d+)d)?\$'), (m) {
          final val = m.group(1) == 'Number' ? number : time;
          final pad = int.tryParse(m.group(2) ?? '') ?? 0;
          final s = '$val';
          return pad > 0 && s.length < pad ? s.padLeft(pad, '0') : s;
        })
        .replaceAll('\u0000', r'$');
  }

  static String _withQueryParam(String url, String key, String value) {
    final u = Uri.parse(url);
    return u.replace(queryParameters: {...u.queryParameters, key: value}).toString();
  }

  static String? _xmlAttr(String attrs, String name) {
    final m = RegExp('\\b$name\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\')', caseSensitive: false).firstMatch(attrs);
    final v = m?.group(1) ?? m?.group(2);
    return v == null ? null : _xmlUnescape(v);
  }

  static String _xmlUnescape(String s) => s
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'");

  static String _escAttr(String s) => s.replaceAll('"', '');

  static double _parseFrameRate(String? raw) {
    if (raw == null || raw.trim().isEmpty) return 0;
    final parts = raw.trim().split('/');
    if (parts.length == 2) {
      final a = double.tryParse(parts[0]) ?? 0, b = double.tryParse(parts[1]) ?? 0;
      return a > 0 && b > 0 ? a / b : 0;
    }
    return double.tryParse(raw.trim()) ?? 0;
  }

  static double _isoDuration(String? raw) {
    if (raw == null) return 0;
    final m = RegExp(r'^PT(?:(\d+(?:\.\d+)?)H)?(?:(\d+(?:\.\d+)?)M)?(?:(\d+(?:\.\d+)?)S)?$', caseSensitive: false).firstMatch(raw.trim());
    if (m == null) return 0;
    final h = double.tryParse(m.group(1) ?? '') ?? 0;
    final min = double.tryParse(m.group(2) ?? '') ?? 0;
    final s = double.tryParse(m.group(3) ?? '') ?? 0;
    return h * 3600 + min * 60 + s;
  }

  /// Drops the segments that end before [from]. Header tags stay; per-segment tags go with
  /// their segment.
  static ({String text, double start}) _trim(String text, double from) {
    final out = StringBuffer();
    final pending = <String>[];
    var t = 0.0, start = 0.0;
    var keeping = false;
    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (keeping) {
        out.writeln(line);
        continue;
      }
      if (line.startsWith('#EXTINF') || line.startsWith('#EXT-X-BYTERANGE') || line.startsWith('#EXT-X-DISCONTINUITY') || line.startsWith('#EXT-X-PROGRAM-DATE-TIME')) {
        pending.add(line);
      } else if (line.startsWith('#')) {
        out.writeln(line);
      } else {
        final inf = pending.firstWhere((l) => l.startsWith('#EXTINF'), orElse: () => '#EXTINF:0');
        final dur = double.tryParse(inf.substring(8).split(',').first) ?? 0;
        if (t + dur > from) {
          keeping = true;
          start = t;
          pending.forEach(out.writeln);
          out.writeln(line);
        }
        pending.clear();
        t += dur;
      }
    }
    return (text: out.toString(), start: start);
  }

  // ── upstream ──

  Future<HttpClientResponse> _get(String url, {String? range}) async {
    _lastGet = DateTime.now();
    final uri = Uri.parse(url);
    final custom = _hosts[uri.host];
    final (referer, origin) = _spoof(uri.host);
    try {
      final rq = await _client.getUrl(uri);
      rq.headers
        ..removeAll(HttpHeaders.acceptEncodingHeader)
        ..set(HttpHeaders.userAgentHeader, _ua)
        ..set(HttpHeaders.acceptHeader, '*/*');
      if ((custom == null || custom.isEmpty) && referer.isNotEmpty && !_exact.contains(uri.host)) {
        rq.headers
          ..set(HttpHeaders.refererHeader, referer)
          ..set('Origin', origin);
      }
      custom?.forEach(rq.headers.set);
      if (range != null) rq.headers.set(HttpHeaders.rangeHeader, range);
      return await rq.close().timeout(const Duration(seconds: 20));
    } catch (e) {
      if (e is TimeoutException || e is SocketException) {
        resetIdleConnections();
      }
      rethrow;
    }
  }

  /// `.top` video hosts and the Movy API take movy.sx, as in the relay's `$pipe_referer` map;
  /// vimeos.net answers 403 to any site at all, so it gets neither; everything else (the
  /// workers.dev shards) answers to vidy.st.
  static (String, String) _spoof(String host) {
    if (host.endsWith('vimeos.net')) return ('', '');
    if (host.endsWith('.top') || host.contains('wecollege') || host.contains('movy.sx')) {
      return ('https://www.movy.sx/', 'https://www.movy.sx');
    }
    return ('https://www.vidy.st/', 'https://www.vidy.st');
  }

  /// Some hosts compress whatever they send, asked or not (the relay never asks).
  static bool _gzipped(HttpClientResponse r) => (r.headers.value(HttpHeaders.contentEncodingHeader) ?? '').contains('gzip');

  /// Disguised segments arrive as text/html or text/css; say what they really are.
  static ContentType _segmentType(ContentType? t, String url, {String ending = ''}) {
    // (asked by the ending the relay gave it, on a TV: what the playlist says it is, whatever
    // its host calls it)
    switch (ending) {
      case '.ts':
        return ContentType('video', 'mp2t');
      case '.m4s' || '.mp4' || '.m4v':
        return ContentType('video', 'mp4');
      case '.m4a':
        return ContentType('audio', 'mp4');
      case '.aac':
        return ContentType('audio', 'aac');
      case '.ac3':
        return ContentType('audio', 'ac3');
      case '.ec3':
        return ContentType('audio', 'eac3');
      case '.mp3':
        return ContentType('audio', 'mpeg');
      case '.vtt' || '.webvtt':
        return ContentType('text', 'vtt', charset: 'utf-8');
      case '.key':
        return ContentType('application', 'octet-stream');
    }
    final m = t?.mimeType ?? '';
    if (m.startsWith('video/') || m.startsWith('audio/')) return t!;
    if (url.contains('.m4s') || url.contains('.mp4')) return ContentType('video', 'mp4');
    return ContentType('video', 'mp2t');
  }

  // ── helpers ──

  /// [master] narrowed to one of its qualities, [variant], keeping the audio it plays with.
  static String _narrowed(String master, String variant) => '$master#only=${Uri.encodeComponent(variant)}';

  /// [master] narrowed to [variant] (one of its [variants]), for a player that is to get one
  /// quality with the sound and subtitles it names and nothing else; [variant] as it is when it
  /// already is one.
  static String narrow(String master, String variant) => _onlyOf(variant) != null ? variant : _narrowed(master.split('#').first, variant);

  /// The quality a narrowed master keeps, or null.
  static String? _onlyOf(String url) {
    final i = url.indexOf('#only=');
    return i < 0 ? null : Uri.decodeComponent(url.substring(i + 6));
  }

  /// A piece whose address goes on after its playlist's name, as YouTube's do
  /// (`…/playlist/index.m3u8/…/file/seg.ts`): not a playlist.
  static final _pieceUnder = RegExp(r'^[^?]*\.m3u8/[^?]*\.(ts|m4s|mp4|aac|m4a)(\?|$)', caseSensitive: false);

  // (in quotes an address may hold commas, as YouTube's do)
  static final _uriRe = RegExp(r'''URI=(?:"([^"]+)"|'([^']+)'|([^"',\s]+))''');
  static String _replaceUri(String line, String Function(String) f) => line.replaceFirstMapped(_uriRe, (m) => 'URI="${f((m.group(1) ?? m.group(2) ?? m.group(3))!)}"');
  static String? _attr(String line, String name) {
    final m = RegExp('(?:^|[,:])$name=(?:"([^"]*)"|([^,]*))').firstMatch(line);
    return m == null ? null : (m.group(1) ?? m.group(2));
  }

  /// EDL's length-prefixed value, safe for any characters.
  static String _esc(String s) => '%${utf8.encode(s).length}%$s';
  static String _enc(String s) => base64Url.encode(utf8.encode(s)).replaceAll('=', '');
  static String _dec(String s) => utf8.decode(base64Url.decode(base64Url.normalize(s)));
}

class StreamVariant {
  const StreamVariant({
    required this.url,
    this.width = 0,
    this.height = 0,
    this.bandwidth = 0,
    this.name,
    this.codecs,
    this.frameRate = 0,
    this.decoderDoubt = false,
  });
  final String url;
  final int width;
  final int height;
  final int bandwidth;
  final String? name;

  /// The master playlist's CODECS for it ("avc1.640033,mp4a.40.2"), when it says.
  final String? codecs;

  /// Its FRAME-RATE, when the master says (0 when not).
  final double frameRate;

  /// This device's decoders take its size but none lists its profile and level (TVs under-report
  /// those, so it is kept, and marked in the Quality menu). See DecodeCheck.
  final bool decoderDoubt;

  /// Named by its size; a quality the master gives no size for, by its bitrate.
  String get label => name ?? (width > 0 || height > 0 || bandwidth <= 0 ? qualityLabel(width, height) : '${(bandwidth / 1e6).toStringAsFixed(1)} Mbps');

  /// The same quality, marked as one this device's decoders may not play.
  StreamVariant doubted() =>
      StreamVariant(url: url, width: width, height: height, bandwidth: bandwidth, name: name, codecs: codecs, frameRate: frameRate, decoderDoubt: true);

  /// How tall its picture is by its name ('4K' is 2160, '1080p' 1080): 0 when it doesn't say.
  int get lines => linesOf(label);

  /// What '4K', '1080p' and the like come to in lines; 0 for a name that is not a size.
  static int linesOf(String label) {
    if (label.toUpperCase() == '4K') return 2160;
    return int.tryParse(RegExp(r'^(\d{3,4})p$').firstMatch(label)?[1] ?? '') ?? 0;
  }

  /// The smallest of [all], for anything that needs the stream's sound and not its picture:
  /// by size, then by bitrate. Null when none of them says how big it is.
  static StreamVariant? lightest(List<StreamVariant> all) {
    StreamVariant? best;
    for (final v in all) {
      if (v.lines <= 0) continue;
      if (best == null || v.lines < best.lines || (v.lines == best.lines && v.bandwidth > 0 && v.bandwidth < best.bandwidth)) best = v;
    }
    return best;
  }
}

/// Named by width so widescreen films (1920x800) still read as 1080p.
String qualityLabel(int width, int height) {
  if (width >= 3200 || height >= 2000) return '4K';
  if (width >= 2500 && height >= 1300) return '1440p';
  if (width >= 1700 || height >= 1000) return '1080p';
  if (width >= 1200 || height >= 700) return '720p';
  if (width >= 800 || height >= 460) return '480p';
  if (width > 0) return '360p';
  return 'Auto';
}

typedef _TimelineEntry = ({int? t, int d, int r});

class _SegmentTemplate {
  const _SegmentTemplate({
    this.timescale = 0,
    this.startNumber = 1,
    this.duration = 0,
    this.initialization,
    this.media,
    this.timeline = const [],
  });
  final int timescale;
  final int startNumber;
  final int duration;
  final String? initialization;
  final String? media;
  final List<_TimelineEntry> timeline;
}

class _MpdTrack {
  const _MpdTrack({
    required this.url,
    required this.width,
    required this.height,
    required this.bandwidth,
    required this.codecs,
    required this.frameRate,
    required this.lang,
    required this.isMain,
  });
  final String url;
  final int width;
  final int height;
  final int bandwidth;
  final String codecs;
  final double frameRate;
  final String lang;
  final bool isMain;
}
