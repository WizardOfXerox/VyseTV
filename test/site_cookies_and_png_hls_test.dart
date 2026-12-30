import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/sources/png_hls_proxy.dart';
import 'package:vyse_tv/data/sources/site_cookies.dart';

Uint8List _buildPngWithRoUd(Uint8List payload, {required bool compressed}) {
  final magic = [137, 80, 78, 71, 13, 10, 26, 10];
  final body = compressed ? zlib.encode(payload) : payload;
  final chunkData = Uint8List.fromList([compressed ? 1 : 0, ...body]);
  final bb = BytesBuilder();
  bb.add(magic);
  final lenBytes = ByteData(4)..setUint32(0, chunkData.length, Endian.big);
  bb.add(lenBytes.buffer.asUint8List());
  bb.add(ascii.encode('roUd'));
  bb.add(chunkData);
  bb.add([0, 0, 0, 0]); // CRC placeholder
  return bb.toBytes();
}

void main() {
  group('PngHlsProxy helpers', () {
    test('unwrapRouPng decodes compressed playlist and raw MPEG-TS', () {
      const playlist = '#EXTM3U\n#EXTINF:10,\nseg0.png\n';
      final wrapped = _buildPngWithRoUd(Uint8List.fromList(utf8.encode(playlist)), compressed: true);
      final out = unwrapRouPng(wrapped);
      expect(out.wrapped, isTrue);
      expect(utf8.decode(out.bytes), playlist);

      final ts = Uint8List.fromList([0x47, 0x40, 0x11, 0x10, 0x00]);
      final wrappedTs = _buildPngWithRoUd(ts, compressed: false);
      final outTs = unwrapRouPng(wrappedTs);
      expect(outTs.wrapped, isTrue);
      expect(outTs.bytes, ts);

      final plain = Uint8List.fromList(utf8.encode('hello'));
      final pass = unwrapRouPng(plain);
      expect(pass.wrapped, isFalse);
      expect(pass.bytes, plain);
    });

    test('rewriteHlsPlaylist rewrites segments and URI attributes', () {
      const pl = '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="key.bin"\n#EXTINF:6,\nhttps://cdn.example.com/C-000.png?v=6\n';
      final rw = rewriteHlsPlaylist(
        pl,
        Uri.parse('https://rou.video/api/hls/abc'),
        (u) => 'http://127.0.0.1:9999/seg?url=${Uri.encodeQueryComponent('$u')}',
      );
      expect(rw, contains('URI="http://127.0.0.1:9999/seg?url='));
      expect(rw, contains('https%3A%2F%2Frou.video%2Fapi%2Fhls%2Fkey.bin'));
      expect(rw, contains('https%3A%2F%2Fcdn.example.com%2FC-000.png%3Fv%3D6'));
    });

    test('isPngWrappedHlsUrl matches rou.video /api/hls/ and unwrapPng=1', () {
      expect(isPngWrappedHlsUrl('https://rou.video/api/hls/ckxriefs5000213be6m3uqlwi'), isTrue);
      expect(isPngWrappedHlsUrl('https://example.com/stream.m3u8?unwrapPng=1'), isTrue);
      expect(isPngWrappedHlsUrl('https://example.com/stream.m3u8'), isFalse);
    });
  });

  group('SiteCookies helpers', () {
    test('detects Cloudflare challenge responses cleanly', () {
      expect(isCloudflareChallenge(403, {'server': 'cloudflare'}, ''), isTrue);
      expect(isCloudflareChallenge(503, {'cf-ray': 'abc-MNL'}, ''), isTrue);
      expect(isCloudflareChallenge(200, {}, '<title>Just a moment...</title>'), isTrue);
      expect(isCloudflareChallenge(200, {'server': 'cloudflare'}, '<html><body>OK</body></html>'), isFalse);
    });

    test('normalizes host, merges cookies, and matches parent domains', () {
      expect(normalizeCookieHost('https://www.Jable.TV/videos/1'), 'jable.tv');
      expect(mergeCookieHeaders('a=2; c=3', 'a=1; cf_clearance=xyz'), 'a=2; cf_clearance=xyz; c=3');
      expect(parseCookieMap('cf_clearance=xyz; foo=bar'), {'cf_clearance': 'xyz', 'foo': 'bar'});
    });

    test('SiteCookies.applyTo injects saved cookie and matching UA on subdomain', () async {
      SiteCookies.entries.value = {
        'jable.tv': const SiteCookieEntry(host: 'jable.tv', cookie: 'cf_clearance=ok123', userAgent: 'WebViewUA/1.0', updatedAt: 1),
      };
      final hdrs = <String, String>{'User-Agent': 'OldUA', 'Cookie': 'lang=en'};
      SiteCookies.applyTo(Uri.parse('https://www.jable.tv/latest/'), hdrs);
      expect(hdrs['User-Agent'], 'WebViewUA/1.0');
      expect(hdrs['Cookie'], contains('cf_clearance=ok123'));
      expect(hdrs['Cookie'], contains('lang=en'));
    });
  });
}
