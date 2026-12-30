// Cross-source manga quality probing & mirror failover modeled after KuroKomik's
// `panelWidth` / `lookForSharper` strategy:
// 1. Uses server-reported widths (median) when at least half of a chapter's panels include them.
// 2. Otherwise probes at most two sample images (`min(1, len-1)` and `len >> 1`) using HTTP
//    `Range: bytes=0-65535` and parses PNG / JPEG / GIF / WebP header dimensions without
//    decoding full bitmaps.
// 3. Remembers winning sharper mirrors (`>= 1.2x` wider) per normalized series key (capped at 500).

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Minimum relative width increase required before switching to another mirror's scans.
const double kSharperWidthRatio = 1.2;

/// Maximum remembered series->source winners persisted locally.
const int kBestMangaCopyLimit = 500;

/// Picks up to two representative panel indices (matching KuroKomik's low-bandwidth probe).
List<int> samplePanelIndices(int count) {
  if (count <= 0) return const [];
  final first = count > 1 ? 1 : 0;
  final mid = count >> 1;
  return first == mid ? [first] : [first, mid];
}

/// Computes the median width when at least half of [reportedWidths] are positive.
int? medianReportedWidth(Iterable<int?> reportedWidths, int totalPanels) {
  if (totalPanels <= 0) return null;
  final positive = [for (final w in reportedWidths) if (w != null && w > 0) w]..sort();
  if (positive.isEmpty || positive.length < (totalPanels / 2)) return null;
  return positive[positive.length >> 1];
}

/// True when [candidateWidth] is meaningfully sharper than [currentWidth].
bool shouldUpgradeSource(
  int currentWidth,
  int candidateWidth, {
  double minRatio = kSharperWidthRatio,
}) {
  if (currentWidth <= 0 || candidateWidth <= 0) return false;
  return candidateWidth >= (currentWidth * minRatio);
}

/// Reads width in pixels directly from PNG, GIF, JPEG, or WebP container headers.
/// Returns `null` if [bytes] is truncated or uses an unrecognized format.
int? parseImageWidthFromHeader(Uint8List bytes) {
  final len = bytes.length;
  if (len < 10) return null;

  // PNG: 8-byte signature + IHDR length(4) + 'IHDR'(4) + width(4 BE) + height(4 BE)
  if (len >= 24 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0D &&
      bytes[5] == 0x0A &&
      bytes[6] == 0x1A &&
      bytes[7] == 0x0A &&
      bytes[12] == 0x49 &&
      bytes[13] == 0x48 &&
      bytes[14] == 0x44 &&
      bytes[15] == 0x52) {
    final w = (bytes[16] << 24) | (bytes[17] << 16) | (bytes[18] << 8) | bytes[19];
    return w > 0 && w <= 32768 ? w : null;
  }

  // GIF: 'GIF87a' / 'GIF89a' + width(2 LE) + height(2 LE)
  if (len >= 10 &&
      bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x38 &&
      (bytes[4] == 0x37 || bytes[4] == 0x39) &&
      bytes[5] == 0x61) {
    final w = bytes[6] | (bytes[7] << 8);
    return w > 0 && w <= 32768 ? w : null;
  }

  // WebP: 'RIFF' + size(4) + 'WEBP'
  if (len >= 30 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    final c0 = bytes[12], c1 = bytes[13], c2 = bytes[14], c3 = bytes[15];
    // VP8X (extended): canvas width minus 1 at bytes 24..26 (24-bit LE)
    if (c0 == 0x56 && c1 == 0x50 && c2 == 0x38 && c3 == 0x58) {
      final w = 1 + (bytes[24] | (bytes[25] << 8) | (bytes[26] << 16));
      return w > 0 && w <= 32768 ? w : null;
    }
    // VP8L (lossless): signature 0x2F at byte 20, width minus 1 in low 14 bits at 21..22
    if (c0 == 0x56 && c1 == 0x50 && c2 == 0x38 && c3 == 0x4C && bytes[20] == 0x2F) {
      final w = 1 + (bytes[21] | ((bytes[22] & 0x3F) << 8));
      return w > 0 && w <= 32768 ? w : null;
    }
    // VP8  (lossy): frame tag + start code 9D 01 2A at bytes 23..25, width(14-bit LE) at 26..27
    if (c0 == 0x56 &&
        c1 == 0x50 &&
        c2 == 0x38 &&
        c3 == 0x20 &&
        bytes[23] == 0x9D &&
        bytes[24] == 0x01 &&
        bytes[25] == 0x2A) {
      final w = (bytes[26] | (bytes[27] << 8)) & 0x3FFF;
      return w > 0 && w <= 32768 ? w : null;
    }
  }

  // JPEG: walk markers until SOF0..SOF3 / SOF5..SOF7 / SOF9..SOF11 / SOF13..SOF15
  if (bytes[0] == 0xFF && bytes[1] == 0xD8) {
    var i = 2;
    while (i + 3 < len) {
      if (bytes[i] != 0xFF) {
        i++;
        continue;
      }
      while (i < len && bytes[i] == 0xFF) {
        i++;
      }
      if (i >= len) break;
      final marker = bytes[i++];
      if (marker == 0xD8 || marker == 0xD9 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
        continue;
      }
      if (i + 1 >= len) break;
      final segLen = (bytes[i] << 8) | bytes[i + 1];
      if (segLen < 2) break;
      final isSof = (marker >= 0xC0 && marker <= 0xC3) ||
          (marker >= 0xC5 && marker <= 0xC7) ||
          (marker >= 0xC9 && marker <= 0xCB) ||
          (marker >= 0xCD && marker <= 0xCF);
      if (isSof) {
        if (i + 6 >= len) break;
        final w = (bytes[i + 5] << 8) | bytes[i + 6];
        return w > 0 && w <= 32768 ? w : null;
      }
      i += segLen;
    }
  }

  return null;
}

/// Probes the pixel width of a single remote panel via a bounded `Range` request.
Future<int?> probePanelWidth(
  String url, {
  Map<String, String>? headers,
  http.Client? client,
  Duration timeout = const Duration(seconds: 5),
}) async {
  final uri = Uri.tryParse(url);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return null;
  final own = client == null ? http.Client() : null;
  final c = client ?? own!;
  try {
    final req = http.Request('GET', uri);
    if (headers != null) req.headers.addAll(headers);
    req.headers['Range'] = 'bytes=0-65535';
    final res = await c.send(req).timeout(timeout);
    if (res.statusCode != 200 && res.statusCode != 206) {
      unawaited(res.stream.drain<void>().catchError((Object _) {}));
      return null;
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in res.stream.timeout(timeout)) {
      builder.add(chunk);
      if (builder.length >= 65536) break;
      final w = parseImageWidthFromHeader(builder.toBytes());
      if (w != null) return w;
    }
    return parseImageWidthFromHeader(builder.toBytes());
  } catch (_) {
    return null;
  } finally {
    own?.close();
  }
}

/// Measures a chapter's typical panel width by probing at most two sample images.
Future<int> probeChapterPanelWidth(
  List<String> panelUrls, {
  List<int?>? reportedWidths,
  Map<String, String>? Function(String url)? headersFor,
  http.Client? client,
}) async {
  if (panelUrls.isEmpty) return 0;
  if (reportedWidths != null) {
    final med = medianReportedWidth(reportedWidths, panelUrls.length);
    if (med != null) return med;
  }
  final picks = samplePanelIndices(panelUrls.length);
  final widths = await Future.wait([
    for (final i in picks)
      probePanelWidth(
        panelUrls[i],
        headers: headersFor?.call(panelUrls[i]),
        client: client,
      ),
  ]);
  var best = 0;
  for (final w in widths) {
    if (w != null && w > best) best = w;
  }
  return best;
}

/// Result of comparing the current source against a sharper alternate mirror.
class SharperCopyMatch {
  const SharperCopyMatch({
    required this.sourceName,
    required this.sourceKey,
    required this.currentWidth,
    required this.candidateWidth,
    required this.panels,
  });

  final String sourceName;
  final String sourceKey;
  final int currentWidth;
  final int candidateWidth;
  final List<String> panels;

  double get gainRatio => currentWidth > 0 ? candidateWidth / currentWidth : 1.0;
}

/// Persisted cache of the sharpest verified source per normalized series key.
class BestMangaCopyStore {
  BestMangaCopyStore._();

  static const _prefKey = 'manga.best_copy.v1';
  static Map<String, String> _map = {};
  static bool _loaded = false;

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        _map = {
          for (final e in decoded.entries)
            if (e.key is String && e.value is String) e.key as String: e.value as String,
        };
      }
    } catch (_) {}
  }

  static String? preferredFor(String seriesKey) => _map[seriesKey];

  static Future<void> remember(String seriesKey, String sourceKey) async {
    if (seriesKey.isEmpty || sourceKey.isEmpty) return;
    _map.remove(seriesKey);
    _map[seriesKey] = sourceKey;
    while (_map.length > kBestMangaCopyLimit) {
      _map.remove(_map.keys.first);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefKey, jsonEncode(_map));
    } catch (_) {}
  }

  static Map<String, String> exportMap() => Map.unmodifiable(_map);

  static void debugReset() {
    _map = {};
    _loaded = true;
  }
}
