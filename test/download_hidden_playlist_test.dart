// A link the player was given as a file that is really an HLS playlist (some addons' hardsub
// links: no .m3u8 in the address, a playlist's type or none) downloads as a stream instead of
// failing with "This link isn't a video file"; a web page is still refused.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/downloads/downloads.dart';

const _playlist = '#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:2\n#EXTINF:2.0,\nseg0.ts\n#EXTINF:2.0,\nseg1.ts\n#EXT-X-ENDLIST\n';

void main() {
  late HttpServer server;
  late Directory dir;
  late String base;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.initialize();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
    server.listen((rq) async {
      final r = rq.response;
      switch (rq.uri.path) {
        case '/hardsub':
          r.headers.contentType = ContentType('application', 'octet-stream');
          r.write(_playlist);
        case '/typed/stream':
          r.headers.contentType = ContentType('application', 'vnd.apple.mpegurl');
          r.write(_playlist);
        case '/seg0.ts' || '/seg1.ts' || '/typed/seg0.ts' || '/typed/seg1.ts':
          r.headers.contentType = ContentType('video', 'mp2t');
          r.add(List<int>.generate(188 * 20, (i) => i % 188 == 0 ? 0x47 : i & 0xff));
        case '/called-a-page':
          r.headers.contentType = ContentType.html;
          r.write(_playlist);
        case '/video-called-a-page':
          r.headers.contentType = ContentType.html;
          r.add([0, 0, 0, 24, 0x66, 0x74, 0x79, 0x70, ...List.filled(400, 1)]);
        case '/page':
          r.headers.contentType = ContentType.html;
          r.write('<html><body>not a video</body></html>');
        default:
          r.statusCode = 404;
      }
      await r.close();
    });
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('vyse_dl_playlist_');
    Downloads.instance.useFolder(dir);
  });

  tearDown(() async {
    for (final d in [...Downloads.instance.items]) {
      await Downloads.instance.remove(d);
    }
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  tearDownAll(() => server.close(force: true));

  Future<DownloadItem> settle(DownloadItem d) async {
    final until = DateTime.now().add(const Duration(seconds: 30));
    while (d.state != DownloadState.done && d.state != DownloadState.failed && DateTime.now().isBefore(until)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return d;
  }

  for (final (name, path) in [('with no type and no .m3u8', '/hardsub'), ("with a playlist's type", '/typed/stream'), ('its host calls a web page', '/called-a-page')]) {
    test('a "file" that is a playlist $name downloads as a stream', () async {
      final d = await settle(await Downloads.instance.add(DownloadRequest(
        title: 'Witch Hat Atelier ${path.hashCode}',
        detail: 'S01E01 · The Magic That Started Everything',
        kind: DownloadKind.file,
        url: '$base$path',
      )));
      expect(d.error, isNull);
      expect(d.state, DownloadState.done);
      expect(d.kind, DownloadKind.hls);
      expect(FileSystemEntity.isDirectorySync(d.path), isTrue, reason: d.path);
      expect(File('${d.path}.part').existsSync(), isFalse);
      expect(d.parts, 2);
      expect(d.partsDone, 2);
    });
  }

  test('a video its host calls a web page is downloaded', () async {
    final d = await settle(await Downloads.instance.add(DownloadRequest(title: 'Odd host', detail: 'S01E01', kind: DownloadKind.file, url: '$base/video-called-a-page')));
    expect(d.error, isNull);
    expect(d.state, DownloadState.done);
    expect(File(d.path).lengthSync(), 408);
  });

  test('a web page is still refused', () async {
    final d = await settle(await Downloads.instance.add(DownloadRequest(title: 'A page', detail: 'S01E01', kind: DownloadKind.file, url: '$base/page')));
    expect(d.state, DownloadState.failed);
    expect(d.kind, DownloadKind.file);
    expect(d.error, contains("isn't a video file"));
  });
}
