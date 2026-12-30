// Disguised MPEG-TS / fMP4 demasking inspired by Yorumi's `demask_mpegts` and Hikari's
// `DisguisedHls` interceptor. Some HLS hosts disguise video segments as PNG/GIF/JPEG/BMP/WebP
// images (prepending a tiny valid image header before the real TS/fMP4 payload).

import 'dart:typed_data';

const _tsPacketSize = 188;
const _tsSyncByte = 0x47;

bool _startsWith(Uint8List b, List<int> sig) {
  if (b.length < sig.length) return false;
  for (var i = 0; i < sig.length; i++) {
    if (b[i] != sig[i]) return false;
  }
  return true;
}

/// True when [bytes] starts with a recognized image header (PNG, JPEG, GIF, BMP, or WebP) that
/// hosts sometimes prepend to hide MPEG-TS or fMP4 segments.
bool looksLikeDisguisedImageHeader(Uint8List b) {
  if (b.length < 4) return false;
  // PNG: 89 50 4E 47 0D 0A 1A 0A
  if (_startsWith(b, const [0x89, 0x50, 0x4E, 0x47])) return true;
  // JPEG: FF D8 FF
  if (_startsWith(b, const [0xFF, 0xD8, 0xFF])) return true;
  // GIF: GIF87a / GIF89a
  if (_startsWith(b, const [0x47, 0x49, 0x46, 0x38])) return true;
  // BMP: BM
  if (_startsWith(b, const [0x42, 0x4D])) return true;
  // WebP: RIFF....WEBP
  if (b.length >= 12 &&
      _startsWith(b, const [0x52, 0x49, 0x46, 0x46]) &&
      b[8] == 0x57 &&
      b[9] == 0x45 &&
      b[10] == 0x42 &&
      b[11] == 0x50) {
    return true;
  }
  return false;
}

bool _isTsTriadAt(Uint8List b, int offset) {
  if (offset < 0 || offset + _tsPacketSize * 2 >= b.length) return false;
  return b[offset] == _tsSyncByte &&
      b[offset + _tsPacketSize] == _tsSyncByte &&
      b[offset + _tsPacketSize * 2] == _tsSyncByte;
}

bool _isFmp4BoxAt(Uint8List b, int offset) {
  if (offset < 0 || offset + 8 > b.length) return false;
  final a = b[offset + 4], c = b[offset + 5], d = b[offset + 6], e = b[offset + 7];
  final isFtyp = a == 0x66 && c == 0x74 && d == 0x79 && e == 0x70;
  final isStyp = a == 0x73 && c == 0x74 && d == 0x79 && e == 0x70;
  final isMoof = a == 0x6D && c == 0x6F && d == 0x6F && e == 0x66;
  if (!isFtyp && !isStyp && !isMoof) return false;
  final size = (b[offset] << 24) | (b[offset + 1] << 16) | (b[offset + 2] << 8) | b[offset + 3];
  return size >= 8 && offset + size <= b.length + 16;
}

/// Returns the byte offset where an MPEG-TS or fMP4 payload begins if [bytes] begins with a
/// disguised image header; returns `0` when [bytes] is already clean or not disguised media.
///
/// Only scans the first [maxScanBytes] bytes (default 4 KiB) to stay fast and zero-allocation.
int findDisguisedMediaOffset(Uint8List bytes, {int maxScanBytes = 4096}) {
  if (bytes.length < 16) return 0;
  // Already starts with a valid TS packet triad or fMP4 box — fast path.
  if (_isTsTriadAt(bytes, 0) || _isFmp4BoxAt(bytes, 0)) return 0;
  // Only strip prefixes when we actually recognize an image disguise header.
  if (!looksLikeDisguisedImageHeader(bytes)) return 0;

  final limit = bytes.length < maxScanBytes ? bytes.length : maxScanBytes;
  // Look for PNG IEND chunk first (`IEND` + 4-byte CRC).
  if (_startsWith(bytes, const [0x89, 0x50, 0x4E, 0x47])) {
    for (var i = 8; i + 8 <= limit; i++) {
      if (bytes[i] == 0x49 &&
          bytes[i + 1] == 0x45 &&
          bytes[i + 2] == 0x4E &&
          bytes[i + 3] == 0x44) {
        final after = i + 8;
        if (_isTsTriadAt(bytes, after) || _isFmp4BoxAt(bytes, after)) {
          return after;
        }
        // Check a small slack after IEND in case of padding bytes.
        for (var j = after; j < after + 32 && j < limit; j++) {
          if (_isTsTriadAt(bytes, j) || _isFmp4BoxAt(bytes, j)) return j;
        }
        break;
      }
    }
  }

  for (var i = 4; i < limit; i++) {
    if (bytes[i] == _tsSyncByte && _isTsTriadAt(bytes, i)) return i;
    if (_isFmp4BoxAt(bytes, i)) return i;
  }
  return 0;
}

/// Returns a zero-copy view starting at the real MPEG-TS / fMP4 payload if [bytes] is
/// image-disguised; otherwise returns [bytes] unchanged.
Uint8List demaskMediaSegment(Uint8List bytes) {
  final offset = findDisguisedMediaOffset(bytes);
  if (offset <= 0 || offset >= bytes.length) return bytes;
  return Uint8List.sublistView(bytes, offset);
}
