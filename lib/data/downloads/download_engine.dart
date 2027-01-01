// Tadami-inspired download engine helpers:
//  * token-bucket bandwidth limiter
//  * Wi-Fi / offline network policy monitor
//  * rolling speed history for sparkline UI
//  * novel anti-ban throttle (delay + jitter + timeout + failure cooldown)
//  * multi-connection HTTP Range downloader with resume
//  * manga CBZ archive packer (with ComicInfo.xml) + tall-image splitter
//  * novel format converter (HTML / TXT / Markdown)
//  * external downloader launcher & OS download notifications

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/lang.dart';

enum DownloadNetworkStatus { ready, noWifi, offline }

/// Smooth token-bucket rate limiter shared across active HTTP workers.
class DownloadRateLimiter {
  DownloadRateLimiter({this.kbpsProvider});
  int Function()? kbpsProvider;

  double _tokens = 0;
  DateTime _last = DateTime.now();

  /// Waits if needed so aggregate throughput stays near [kbpsProvider] KB/s.
  /// 0 or negative means unlimited (immediate return).
  Future<void> consume(int bytes, {bool Function()? cancelled}) async {
    final kbps = kbpsProvider?.call() ?? 0;
    if (kbps <= 0 || bytes <= 0) return;
    final rate = kbps * 1024.0;
    final now = DateTime.now();
    final elapsed = now.difference(_last).inMicroseconds / 1e6;
    _last = now;
    _tokens = math.min(rate, _tokens + elapsed * rate);
    _tokens -= bytes;
    if (_tokens >= 0) return;
    final waitUs = ((-_tokens) / rate * 1e6).round().clamp(0, 2000000);
    if (waitUs <= 0) return;
    if (cancelled?.call() == true) return;
    await Future<void>.delayed(Duration(microseconds: waitUs));
  }
}

/// Rolling bytes/sec samples for the Downloads speed sparkline.
class DownloadSpeedTracker {
  DownloadSpeedTracker({this.maxSamples = 30});
  final int maxSamples;
  final List<double> _samples = [];

  List<double> get samples => List.unmodifiable(_samples);
  double get current => _samples.isEmpty ? 0 : _samples.last;
  double get peak => _samples.isEmpty ? 0 : _samples.reduce(math.max);

  void record(double bytesPerSec) {
    final v = bytesPerSec.isFinite && bytesPerSec >= 0 ? bytesPerSec : 0.0;
    _samples.add(v);
    while (_samples.length > maxSamples) {
      _samples.removeAt(0);
    }
  }

  void clear() => _samples.clear();
}

/// Tracks connectivity for Wi-Fi-only gating and Downloads network banner.
class DownloadNetworkPolicy extends ChangeNotifier {
  DownloadNetworkPolicy._();
  static final instance = DownloadNetworkPolicy._();

  @visibleForTesting
  static DownloadNetworkStatus? debugStatus;

  DownloadNetworkStatus _last = DownloadNetworkStatus.ready;
  StreamSubscription<List<ConnectivityResult>>? _sub;
  bool _started = false;

  DownloadNetworkStatus get status => debugStatus ?? _last;

  void start() {
    if (_started || debugStatus != null) return;
    try {
      ServicesBinding.instance;
    } catch (_) {
      return;
    }
    _started = true;
    unawaited(refresh());
    try {
      _sub = Connectivity().onConnectivityChanged.listen(
        _apply,
        onError: (Object _) {},
      );
    } catch (_) {}
  }

  Future<DownloadNetworkStatus> refresh() async {
    if (debugStatus case final s?) return s;
    try {
      final results = await Connectivity().checkConnectivity().timeout(
        const Duration(seconds: 3),
        onTimeout: () => const [ConnectivityResult.other],
      );
      _apply(results);
    } catch (_) {
      _last = DownloadNetworkStatus.ready;
    }
    return _last;
  }

  void _apply(List<ConnectivityResult> results) {
    final next = classify(results);
    if (next == _last) return;
    _last = next;
    notifyListeners();
  }

  static DownloadNetworkStatus classify(List<ConnectivityResult> results) {
    if (results.isEmpty || (results.length == 1 && results.first == ConnectivityResult.none)) {
      return DownloadNetworkStatus.offline;
    }
    final hasUnmetered = results.contains(ConnectivityResult.wifi) ||
        results.contains(ConnectivityResult.ethernet) ||
        results.contains(ConnectivityResult.other);
    if (hasUnmetered) return DownloadNetworkStatus.ready;
    return DownloadNetworkStatus.noWifi;
  }

  bool allowsStart({required bool wifiOnly}) {
    final s = status;
    if (s == DownloadNetworkStatus.offline) return false;
    if (wifiOnly && s == DownloadNetworkStatus.noWifi) return false;
    return true;
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}

/// Anti-ban throttle & failure cooldown for Light Novel chapter downloads (Tadami parity).
class NovelThrottle {
  NovelThrottle({math.Random? random}) : _rng = random ?? math.Random();
  final math.Random _rng;

  DateTime? _nextAllowed;
  DateTime? _cooldownUntil;

  /// Pure computation of the wait before the next novel request.
  static Duration computeWait({
    required int delayMs,
    required int jitterMs,
    required int randomJitterMs,
    DateTime? now,
    DateTime? nextAllowed,
    DateTime? cooldownUntil,
  }) {
    final t = now ?? DateTime.now();
    var target = t;
    if (cooldownUntil != null && cooldownUntil.isAfter(target)) {
      target = cooldownUntil;
    }
    if (nextAllowed != null && nextAllowed.isAfter(target)) {
      target = nextAllowed;
    }
    final wait = target.difference(t);
    return wait.isNegative ? Duration.zero : wait;
  }

  Future<void> waitTurn({
    required int delayMs,
    required int jitterMs,
    required bool Function() cancelled,
  }) async {
    final safeDelay = delayMs.clamp(0, 15000);
    final safeJitter = jitterMs.clamp(0, 10000);
    final extra = safeJitter > 0 ? _rng.nextInt(safeJitter + 1) : 0;
    final wait = computeWait(
      delayMs: safeDelay,
      jitterMs: safeJitter,
      randomJitterMs: extra,
      nextAllowed: _nextAllowed,
      cooldownUntil: _cooldownUntil,
    );
    _nextAllowed = DateTime.now().add(wait + Duration(milliseconds: safeDelay + extra));
    if (wait > Duration.zero && !cancelled()) {
      var remaining = wait;
      while (remaining > Duration.zero && !cancelled()) {
        final step = remaining > const Duration(milliseconds: 250)
            ? const Duration(milliseconds: 250)
            : remaining;
        await Future<void>.delayed(step);
        remaining -= step;
      }
    }
  }

  void noteFailure(int cooldownMs) {
    if (cooldownMs <= 0) return;
    _cooldownUntil = DateTime.now().add(Duration(milliseconds: cooldownMs.clamp(0, 600000)));
  }

  void reset() {
    _nextAllowed = null;
    _cooldownUntil = null;
  }
}

/// Multi-connection HTTP Range downloader (Tadami TurboDownloadManager parity).
/// Returns `true` if it completed the download, or `false` if the server does not support
/// ranged parallel downloads (caller should fall back to single-stream download).
class MultiConnDownloader {
  static const int minParallelBytes = 4 * 1024 * 1024; // 4 MiB

  static Future<bool> tryDownload({
    required String url,
    required Map<String, String> headers,
    required String destPath,
    required int connections,
    required bool Function() stopped,
    required void Function(int received, int total) onProgress,
    required DownloadRateLimiter limiter,
    HttpClient Function()? clientFactory,
  }) async {
    final conns = connections.clamp(1, 8);
    if (conns <= 1) return false;
    final makeClient = clientFactory ?? HttpClient.new;
    final probe = makeClient()..connectionTimeout = const Duration(seconds: 20);
    int total = -1;
    bool acceptsRanges = false;
    try {
      final rq = await probe.getUrl(Uri.parse(url));
      headers.forEach(rq.headers.set);
      if (!headers.keys.any((k) => k.toLowerCase() == 'user-agent')) {
        rq.headers.set(
          HttpHeaders.userAgentHeader,
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
        );
      }
      rq.headers.removeAll(HttpHeaders.acceptEncodingHeader);
      rq.headers.set(HttpHeaders.rangeHeader, 'bytes=0-15');
      final res = await rq.close().timeout(const Duration(seconds: 20));
      final type = (res.headers.contentType?.mimeType ?? '').toLowerCase();
      final cr = res.headers.value(HttpHeaders.contentRangeHeader) ?? '';
      final head = <int>[];
      await for (final chunk in res) {
        final take = math.min(chunk.length, 32 - head.length);
        if (take > 0) head.addAll(chunk.take(take));
        if (head.length >= 32 || res.statusCode == HttpStatus.ok) break;
      }
      if (type == 'text/html' || type.contains('mpegurl')) return false;
      final headText = utf8.decode(head, allowMalformed: true).trimLeft().toLowerCase();
      if (headText.startsWith('#extm3u') || headText.startsWith('<!doc') || headText.startsWith('<html')) {
        return false;
      }
      if (res.statusCode == HttpStatus.partialContent) {
        final m = RegExp(r'/(\d+)$').firstMatch(cr);
        if (m != null) {
          total = int.parse(m.group(1)!);
          acceptsRanges = true;
        }
      }
    } catch (_) {
      return false;
    } finally {
      probe.close(force: true);
    }

    if (!acceptsRanges || total < minParallelBytes || stopped()) return false;

    final partSize = (total + conns - 1) ~/ conns;
    final ranges = <(int idx, int start, int end)>[
      for (var i = 0; i < conns; i++)
        if (i * partSize < total)
          (i, i * partSize, math.min(total - 1, (i + 1) * partSize - 1)),
    ];
    final segFiles = [for (final r in ranges) File('$destPath.seg${r.$1}')];
    await File(destPath).parent.create(recursive: true);

    final counts = List<int>.filled(ranges.length, 0);
    for (var i = 0; i < ranges.length; i++) {
      if (await segFiles[i].exists()) {
        final len = await segFiles[i].length();
        final expected = ranges[i].$3 - ranges[i].$2 + 1;
        counts[i] = len.clamp(0, expected);
      }
    }
    void emit() => onProgress(counts.fold(0, (a, b) => a + b), total);
    emit();

    Future<void> fetchSegment(int i) async {
      final (_, start, end) = ranges[i];
      final expected = end - start + 1;
      final seg = segFiles[i];
      var have = counts[i];
      if (have >= expected) return;

      for (var attempt = 1; ; attempt++) {
        if (stopped()) return;
        final c = makeClient()..connectionTimeout = const Duration(seconds: 20);
        try {
          final rq = await c.getUrl(Uri.parse(url));
          headers.forEach(rq.headers.set);
          if (!headers.keys.any((k) => k.toLowerCase() == 'user-agent')) {
            rq.headers.set(
              HttpHeaders.userAgentHeader,
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
            );
          }
          rq.headers.removeAll(HttpHeaders.acceptEncodingHeader);
          rq.headers.set(HttpHeaders.rangeHeader, 'bytes=${start + have}-$end');
          final res = await rq.close().timeout(const Duration(seconds: 30));
          if (res.statusCode != HttpStatus.partialContent) {
            await res.drain<void>().catchError((Object _) {});
            throw HttpException('segment $i HTTP ${res.statusCode}');
          }
          final sink = seg.openWrite(mode: have > 0 ? FileMode.append : FileMode.write);
          try {
            await for (final chunk in res.timeout(const Duration(seconds: 60))) {
              if (stopped()) break;
              await limiter.consume(chunk.length, cancelled: stopped);
              if (stopped()) break;
              sink.add(chunk);
              have += chunk.length;
              counts[i] = have;
              emit();
            }
          } finally {
            await sink.flush().catchError((Object _) {});
            await sink.close().catchError((Object _) {});
          }
          if (stopped()) return;
          if (have < expected) throw HttpException('segment $i ended early ($have/$expected)');
          return;
        } catch (_) {
          if (stopped() || attempt >= 3) rethrow;
          await Future<void>.delayed(Duration(milliseconds: 500 * attempt));
        } finally {
          c.close(force: true);
        }
      }
    }

    await Future.wait([for (var i = 0; i < ranges.length; i++) fetchSegment(i)]);
    if (stopped()) return true;

    final outTmp = File('$destPath.merge');
    final outSink = outTmp.openWrite();
    try {
      for (final seg in segFiles) {
        await outSink.addStream(seg.openRead());
      }
      await outSink.flush();
    } finally {
      await outSink.close();
    }
    if (stopped()) {
      await outTmp.delete().catchError((Object _) => outTmp);
      return true;
    }
    await outTmp.rename(destPath);
    for (final seg in segFiles) {
      await seg.delete().catchError((Object _) => seg);
    }
    onProgress(total, total);
    return true;
  }
}

/// Converts downloaded chapter HTML into `html`, plain `txt`, or `md` (Markdown).
String formatNovelChapter(String html, String format) {
  final fmt = format.toLowerCase();
  if (fmt != 'txt' && fmt != 'md') return html;

  var text = html
      .replaceAll(RegExp(r'<(script|style)[^>]*>[\s\S]*?</\1>', caseSensitive: false), '')
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');

  if (fmt == 'md') {
    text = text
        .replaceAllMapped(RegExp(r'<h([1-6])[^>]*>([\s\S]*?)</h\1>', caseSensitive: false), (m) => '${'#' * int.parse(m[1]!)} ${_stripTags(m[2]!)}\n\n')
        .replaceAllMapped(RegExp(r'<(strong|b)[^>]*>([\s\S]*?)</\1>', caseSensitive: false), (m) => '**${_stripTags(m[2]!)}**')
        .replaceAllMapped(RegExp(r'<(em|i)[^>]*>([\s\S]*?)</\1>', caseSensitive: false), (m) => '*${_stripTags(m[2]!)}*');
  }

  text = text.replaceAll(RegExp(r'</(p|div|h[1-6]|li|blockquote)>', caseSensitive: false), '\n\n');

  text = _stripTags(text)
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
  return text;
}

String _stripTags(String s) => s.replaceAll(RegExp(r'<[^>]+>'), '');

/// Packs downloaded manga pages in [dir] into `<dir>.cbz` with a `ComicInfo.xml` manifest.
/// Returns the CBZ file path, or null on failure.
Future<String?> packChapterAsCbz({
  required Directory dir,
  required List<String> pageFileNames,
  required String seriesTitle,
  required String chapterTitle,
}) async {
  try {
    final sep = Platform.pathSeparator;
    final archive = Archive();
    final xml = '<?xml version="1.0"?>\n'
        '<ComicInfo>\n'
        '  <Series>${_xmlEscape(seriesTitle)}</Series>\n'
        '  <Title>${_xmlEscape(chapterTitle)}</Title>\n'
        '  <PageCount>${pageFileNames.length}</PageCount>\n'
        '</ComicInfo>\n';
    final xmlBytes = utf8.encode(xml);
    archive.addFile(ArchiveFile('ComicInfo.xml', xmlBytes.length, xmlBytes));

    for (final name in pageFileNames) {
      final f = File('${dir.path}$sep$name');
      if (!await f.exists()) continue;
      final bytes = await f.readAsBytes();
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }

    final encoded = ZipEncoder().encode(archive);
    final cbzPath = '${dir.path}.cbz';
    await File(cbzPath).writeAsBytes(encoded, flush: true);
    return cbzPath;
  } catch (_) {
    return null;
  }
}

String _xmlEscape(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

/// Splits very tall webtoon strip images into vertical PNG chunks when height > [maxHeight]
/// and aspect ratio is tall (`height > width * 2`). Falls back to returning `[rawBytes]` on error.
Future<List<Uint8List>> splitTallImageIfNeeded(
  Uint8List rawBytes, {
  int maxHeight = 2048,
}) async {
  ui.Codec? codec;
  ui.Image? img;
  try {
    codec = await ui.instantiateImageCodec(rawBytes);
    final frame = await codec.getNextFrame();
    img = frame.image;
    if (img.height <= maxHeight || img.height <= img.width * 2) {
      return [rawBytes];
    }
    final out = <Uint8List>[];
    for (var y = 0; y < img.height; y += maxHeight) {
      final sliceH = math.min(maxHeight, img.height - y);
      final rec = ui.PictureRecorder();
      final canvas = ui.Canvas(rec);
      canvas.drawImageRect(
        img,
        ui.Rect.fromLTWH(0, y.toDouble(), img.width.toDouble(), sliceH.toDouble()),
        ui.Rect.fromLTWH(0, 0, img.width.toDouble(), sliceH.toDouble()),
        ui.Paint(),
      );
      final pic = rec.endRecording();
      final partImg = await pic.toImage(img.width, sliceH);
      pic.dispose();
      final bd = await partImg.toByteData(format: ui.ImageByteFormat.png);
      partImg.dispose();
      if (bd != null) {
        out.add(bd.buffer.asUint8List());
      }
    }
    return out.isEmpty ? [rawBytes] : out;
  } catch (_) {
    return [rawBytes];
  } finally {
    img?.dispose();
    codec?.dispose();
  }
}

/// Launches [url] in a user-configured external downloader template (`{url}` replaced).
Future<bool> openInExternalDownloader(String template, String url) async {
  final t = template.trim();
  if (t.isEmpty || url.trim().isEmpty) return false;
  final target = t.contains('{url}') ? t.replaceAll('{url}', Uri.encodeComponent(url)) : t;
  final uri = Uri.tryParse(target);
  if (uri == null) return false;
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}

/// Lightweight OS download notification helper (throttled; safe no-op in headless/test runs).
class DownloadNotifier {
  DownloadNotifier._();
  static final instance = DownloadNotifier._();

  static const _channelId = 'vyse_downloads';
  static const _progressId = 44010;
  static const _doneId = 44011;

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _inited = false;
  int _notifGen = 0;
  DateTime _lastProgress = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> _ensureInit() async {
    if (_inited) return;
    _inited = true;
    try {
      const android = AndroidInitializationSettings('@mipmap/ic_launcher');
      const linux = LinuxInitializationSettings(defaultActionName: 'Open');
      await _plugin.initialize(
        settings: const InitializationSettings(android: android, linux: linux),
      );
    } catch (_) {}
  }

  /// Shows an indeterminate notification while resolving stream links for an episode batch.
  Future<void> showResolving({
    required bool enabled,
    required String title,
    required String body,
  }) async {
    if (!enabled) return;
    final gen = ++_notifGen;
    try {
      await _ensureInit();
      if (gen != _notifGen) return;
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          tr('Downloads'),
          channelDescription: tr('Download progress and completion alerts'),
          importance: Importance.low,
          priority: Priority.low,
          onlyAlertOnce: true,
          ongoing: true,
          showProgress: true,
          indeterminate: true,
        ),
      );
      await _plugin.show(
        id: _progressId,
        title: title,
        body: body,
        notificationDetails: details,
      );
    } catch (_) {}
  }

  Future<void> showProgress({
    required bool enabled,
    required int activeCount,
    required int percent,
    required String title,
  }) async {
    if (!enabled) {
      await clearProgress();
      return;
    }
    final now = DateTime.now();
    if (now.difference(_lastProgress) < const Duration(seconds: 1)) return;
    _lastProgress = now;
    final gen = ++_notifGen;
    try {
      await _ensureInit();
      if (gen != _notifGen) return;
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          tr('Downloads'),
          channelDescription: tr('Download progress and completion alerts'),
          importance: Importance.low,
          priority: Priority.low,
          onlyAlertOnce: true,
          ongoing: true,
          showProgress: true,
          maxProgress: 100,
          progress: percent.clamp(0, 100),
        ),
      );
      await _plugin.show(
        id: _progressId,
        title: title,
        body: trn(activeCount, '{n} download active', '{n} downloads active'),
        notificationDetails: details,
      );
    } catch (_) {}
  }

  Future<void> clearProgress() async {
    _notifGen++;
    try {
      await _plugin.cancel(id: _progressId);
    } catch (_) {}
  }

  Future<void> showComplete({
    required bool enabled,
    required String title,
    required bool failed,
  }) async {
    if (!enabled) return;
    try {
      await _ensureInit();
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          tr('Downloads'),
          channelDescription: tr('Download progress and completion alerts'),
          importance: Importance.defaultImportance,
          priority: Priority.defaultPriority,
        ),
      );
      await _plugin.show(
        id: _doneId,
        title: failed ? tr('Download failed') : tr('Download complete'),
        body: title,
        notificationDetails: details,
      );
    } catch (_) {}
  }
}
