// The real CloudStream engine through the app's own code (cs_process.dart, cs_host.dart): only
// where one is. VYSE_CS_ENGINE is its folder (tool/cloudstream/build_pack.py makes one, with
// `runtime` and `lib` in it) and VYSE_CS_PLUGIN an extension's file.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/sources/cloudstream/cs_host.dart';
import 'package:vyse_tv/data/sources/cloudstream/cs_process.dart';

void main() {
  final home = Platform.environment['VYSE_CS_ENGINE'] ?? '', plugin = Platform.environment['VYSE_CS_PLUGIN'] ?? '';
  final skip = home.isEmpty || plugin.isEmpty ? 'set VYSE_CS_ENGINE and VYSE_CS_PLUGIN' : null;

  test('starts, opens an extension, answers, and is gone once closed', skip: skip, timeout: const Timeout(Duration(minutes: 2)), () async {
    final data = Directory.systemTemp.createTempSync('vyse cs é ');
    late CsProcess p;
    CsHost.start = () async => p = await CsProcess.start(Directory(home), data);
    final clock = Stopwatch()..start();
    final e = await CsHost.engine();
    final up = clock.elapsedMilliseconds;
    final hello = await e.ask('hello').result as Map;
    expect(hello, isNotEmpty);
    clock.reset();
    final x = await CsHost.open(plugin);
    final opened = clock.elapsedMilliseconds;
    expect(x.providers, isNotEmpty);
    clock.reset();
    await CsHost.stop();
    final closed = clock.elapsedMilliseconds;
    // ignore: avoid_print
    print('started in $up ms, opened ${x.providers.map((p) => p.name).join(', ')} in $opened ms, closed in $closed ms');
    if (Platform.isWindows) {
      final left = await Process.run('tasklist', ['/FI', 'PID eq ${p.pid}', '/NH']);
      expect('${left.stdout}', isNot(contains('java')));
    }
    CsHost.start = null;
    data.deleteSync(recursive: true);
  });
}
