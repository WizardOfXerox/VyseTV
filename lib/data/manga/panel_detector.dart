// Pure-Dart comic panel detection inspired by Readest's Panel View (`#10046`).
// Scans grayscale rows/columns of a decoded RGBA/BGRA image to find continuous gutter lines
// (near-white or near-black horizontal/vertical separators) and emits reading-order normalized
// rectangles (`0..1` coordinates) so MangaReaderPage can step panel by panel without ML deps.

import 'dart:typed_data';
import 'dart:ui' show Rect;

/// Detects reading-order panel bounds (normalized to `[0, 1] x [0, 1]`) from raw 4-byte-per-pixel
/// RGBA image bytes. Returns `[Rect.fromLTWH(0, 0, 1, 1)]` when no clear gutters are found.
List<Rect> detectComicPanels({
  required Uint8List rgbaBytes,
  required int width,
  required int height,
  bool rightToLeft = false,
  int minGutterPx = 6,
  double minPanelFraction = 0.08,
  double gutterUniformity = 0.94,
}) {
  const full = Rect.fromLTWH(0, 0, 1, 1);
  if (width < 32 || height < 32 || rgbaBytes.length < width * height * 4) {
    return const [full];
  }

  // Sample average edge luminance to recognize white-page vs dark-page gutters.
  final bgLuma = _estimateBorderLuma(rgbaBytes, width, height);
  final stepX = (width / 120).ceil().clamp(1, 8);
  final stepY = (height / 160).ceil().clamp(1, 8);

  bool isGutterPixel(int px, int py) {
    final idx = (py * width + px) * 4;
    final luma = (rgbaBytes[idx] * 299 + rgbaBytes[idx + 1] * 587 + rgbaBytes[idx + 2] * 114) ~/ 1000;
    return (luma - bgLuma).abs() <= 24;
  }

  // 1. Find horizontal gutter bands across the full page height.
  final rowIsGutter = List<bool>.filled(height, false);
  for (var y = 0; y < height; y++) {
    var total = 0, match = 0;
    for (var x = 0; x < width; x += stepX) {
      total++;
      if (isGutterPixel(x, y)) match++;
    }
    rowIsGutter[y] = total > 0 && (match / total) >= gutterUniformity;
  }

  final rows = _extractContentBands(rowIsGutter, minGutterPx, (height * minPanelFraction).round());
  if (rows.isEmpty) return const [full];

  // 2. Inside each horizontal row band, find vertical gutters to split side-by-side panels.
  final panels = <Rect>[];
  for (final row in rows) {
    final colIsGutter = List<bool>.filled(width, false);
    for (var x = 0; x < width; x++) {
      var total = 0, match = 0;
      for (var y = row.$1; y < row.$2; y += stepY) {
        total++;
        if (isGutterPixel(x, y)) match++;
      }
      colIsGutter[x] = total > 0 && (match / total) >= gutterUniformity;
    }
    final cols = _extractContentBands(colIsGutter, minGutterPx, (width * minPanelFraction).round());
    final orderedCols = rightToLeft ? cols.reversed.toList() : cols;
    if (orderedCols.isEmpty) {
      panels.add(Rect.fromLTRB(0, row.$1 / height, 1, row.$2 / height));
    } else {
      for (final col in orderedCols) {
        panels.add(Rect.fromLTRB(col.$1 / width, row.$1 / height, col.$2 / width, row.$2 / height));
      }
    }
  }

  if (panels.length <= 1) return const [full];
  return panels;
}

int _estimateBorderLuma(Uint8List b, int w, int h) {
  var sum = 0, count = 0;
  void sample(int x, int y) {
    final i = (y * w + x) * 4;
    sum += (b[i] * 299 + b[i + 1] * 587 + b[i + 2] * 114) ~/ 1000;
    count++;
  }

  final stepX = (w / 24).ceil().clamp(1, w);
  final stepY = (h / 24).ceil().clamp(1, h);
  for (var x = 0; x < w; x += stepX) {
    sample(x, 0);
    sample(x, h - 1);
  }
  for (var y = 0; y < h; y += stepY) {
    sample(0, y);
    sample(w - 1, y);
  }
  return count == 0 ? 255 : sum ~/ count;
}

List<(int, int)> _extractContentBands(List<bool> isGutter, int minGutter, int minContent) {
  final bands = <(int, int)>[];
  var start = -1;
  var gutterRun = 0;
  for (var i = 0; i < isGutter.length; i++) {
    if (!isGutter[i]) {
      if (start < 0) start = i;
      gutterRun = 0;
    } else if (start >= 0) {
      gutterRun++;
      if (gutterRun >= minGutter) {
        final end = i - gutterRun + 1;
        if (end - start >= minContent) bands.add((start, end));
        start = -1;
        gutterRun = 0;
      }
    }
  }
  if (start >= 0) {
    final end = isGutter.length - gutterRun;
    if (end - start >= minContent) bands.add((start, end));
  }
  return bands;
}
