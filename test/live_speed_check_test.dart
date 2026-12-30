// Timing a channel's copies so the fastest plays first (lib/data/live_tv/live_tv.dart, SpeedCheck),
// against a local server: an HLS stream that keeps up, one that can't, a plain stream, a dead link.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/live_tv/live_tv.dart';

void main() {
  late HttpServer server;
  late String base;
  var open = 0, peak = 0; // plain streams being sent at once

  setUpAll(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
    server.listen((rq) async {
      final r = rq.response;
      final path = rq.uri.path;
      if (path.endsWith('.m3u8')) {
        r.headers.contentType = ContentType('application', 'vnd.apple.mpegurl');
        final name = path.contains('slow') ? 'slow' : 'quick';
        r.write('#EXTM3U\n#EXT-X-TARGETDURATION:2\n#EXTINF:2.0,\n$name-1.ts\n#EXTINF:2.0,\n$name-2.ts\n');
      } else if (path.contains('/quick-')) {
        r.add(List<int>.filled(200 << 10, 0x47));
      } else if (path.contains('/slow-')) {
        await Future<void>.delayed(const Duration(milliseconds: 2600)); // longer than the piece lasts
        r.add(List<int>.filled(200 << 10, 0x47));
      } else if (path.endsWith('/plain.ts')) {
        open++;
        peak = open > peak ? open : peak;
        r.headers.contentType = ContentType('video', 'mp2t');
        for (var i = 0; i < 30; i++) {
          r.add(List<int>.filled(64 << 10, 0x47)); // ~2 MB a second for about 1.5 s
          await r.flush();
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        open--;
      } else {
        r.statusCode = 404;
      }
      await r.close();
    });
  });

  tearDownAll(() => server.close(force: true));

  test('an HLS copy that keeps up is fast; one slower than real time is slow', () async {
    final quick = await SpeedCheck.measureOne('$base/quick.m3u8');
    expect(quick.speed, StreamSpeed.fast, reason: quick.label);
    final slow = await SpeedCheck.measureOne('$base/slow.m3u8');
    expect(slow.speed, StreamSpeed.slow, reason: slow.label);
    expect(quick.score, greaterThan(slow.score));
  });

  test('a plain stream is timed by what arrives; a dead link is dead', () async {
    final plain = await SpeedCheck.measureOne('$base/plain.ts');
    expect(plain.speed, isNot(StreamSpeed.dead));
    expect(plain.label, endsWith('Mbps'));
    expect((await SpeedCheck.measureOne('$base/gone.ts')).speed, StreamSpeed.dead);
  });

  Future<void> settled(SpeedCheck s) {
    final done = Completer<void>();
    void check() {
      if (!s.busy && !done.isCompleted) done.complete();
    }
    s.addListener(check);
    return done.future.timeout(const Duration(seconds: 30));
  }

  test('the fastest first; not measured before slow; dead last', () async {
    final s = SpeedCheck();
    addTearDown(s.dispose);
    final quick = '$base/live/a/pw/quick.m3u8', slow = '$base/live/b/pw/slow.m3u8', gone = '$base/live/c/pw/gone.ts';
    final wait = settled(s);
    s.measure([slow, gone, quick]);
    await wait;
    final order = s.sorted([gone, slow, 'http://x/live/z/pw/1.ts', quick], (u) => u);
    expect(order, [quick, 'http://x/live/z/pw/1.ts', slow, gone]);
  });

  test("one account's copies: one connection, one timing, shared", () async {
    final s = SpeedCheck();
    addTearDown(s.dispose);
    peak = 0;
    final copies = [for (var i = 1; i <= 5; i++) '$base/live/same/pw/$i/plain.ts'];
    final wait = settled(s);
    s.measure(copies);
    await wait;
    expect(peak, 1, reason: 'never two connections to one account');
    expect({for (final u in copies) s.resultFor(u)?.label}.length, 1);
    expect(SpeedCheck.accountOf('http://h:8080/live/user/pass/123.ts'), SpeedCheck.accountOf('http://h:8080/live/user/pass/456.m3u8'));
    expect(SpeedCheck.accountOf('http://h:8080/user/pass/123'), isNot(SpeedCheck.accountOf('http://h:8080/other/pass/123')));
  });

  test('stop closes the connection being timed, before the player takes the account', () async {
    final s = SpeedCheck();
    addTearDown(s.dispose);
    open = 0;
    s.measure(['$base/live/d/pw/plain.ts']);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(open, 1);
    s.stop();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(s.busy, isFalse);
    s.measure(['$base/live/e/pw/plain.ts']);
    expect(s.busy, isFalse, reason: 'nothing is timed while playing');
    s.resume();
  });
}
