// Downloading the CloudStream engine (cs_setup.dart): only what the release key signed, only the
// file the list says, nothing outside its folder, and what worked before stays when something fails.

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart' as pc;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/sources/cloudstream/cs_host.dart';
import 'package:vyse_tv/data/sources/cloudstream/cs_setup.dart';

import 'fake_cloudstream.dart';

final _params = pc.ECDomainParameters('prime256v1');

String _public(BigInt secret) => [for (final b in (_params.G * secret)!.getEncoded(false)) b.toRadixString(16).padLeft(2, '0')].join();

String _sign(List<int> message, BigInt secret) {
  final random = pc.FortunaRandom()..seed(pc.KeyParameter(Uint8List.fromList([for (var i = 0; i < 32; i++) Random(7).nextInt(256)])));
  final signer = pc.ECDSASigner(pc.SHA256Digest())
    ..init(true, pc.ParametersWithRandom(pc.PrivateKeyParameter<pc.ECPrivateKey>(pc.ECPrivateKey(secret, _params)), random));
  final s = signer.generateSignature(Uint8List.fromList(message)) as pc.ECSignature;
  List<int> number(BigInt v) {
    var h = v.toRadixString(16);
    if (h.length.isOdd) h = '0$h';
    final b = [for (var i = 0; i < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)];
    if (b.first >= 0x80) b.insert(0, 0);
    return [0x02, b.length, ...b];
  }

  final body = [...number(s.r), ...number(s.s)];
  return base64.encode([0x30, body.length, ...body]);
}

final _ours = BigInt.parse('1234567890123456789012345678901234567890'), _theirs = BigInt.parse('999999999999999999999');

List<int> _zip(Map<String, String> files) {
  final a = Archive();
  for (final e in files.entries) {
    a.addFile(ArchiveFile.string(e.key, e.value));
  }
  return ZipEncoder().encode(a);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  late HttpServer server;
  final pages = <String, List<int>>{};
  final started = <FakeCloudStream>[];
  var answers = true;
  late Directory root;

  String at(String path) => 'http://127.0.0.1:${server.port}/$path';

  /// Serves version [v] of an engine with [files]; [say] changes what the list says of it.
  void release(int v, Map<String, String> files, {BigInt? key, Map<String, Object?> say = const {}, String what = 'vyse-cloudstream-engine'}) {
    final zip = _zip(files);
    pages['e$v.zip'] = zip;
    final list = utf8.encode(jsonEncode({
      'what': what,
      'packs': {
        CsSetup.packKey: {'version': v, 'urls': [at('gone.zip'), at('e$v.zip')], 'size': zip.length, 'sha256': '${sha256.convert(zip)}', 'unpacked': 100, ...say},
      },
    }));
    pages['cloudstream.json'] = list;
    pages['cloudstream.json.sig'] = utf8.encode(_sign(list, key ?? _ours));
  }

  List<String> there() => [for (final f in root.listSync()) f.uri.pathSegments.where((s) => s.isNotEmpty).last]..sort();

  setUpAll(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      final p = pages[r.uri.path.substring(1)];
      r.response.statusCode = p == null ? 404 : 200;
      if (p != null) r.response.add(p);
      await r.response.close();
    });
  });
  tearDownAll(() => server.close(force: true));

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await CsHost.debugReset();
    CsSetup.debugReset();
    pages.clear();
    started.clear();
    answers = true;
    root = Directory.systemTemp.createTempSync('vyse_cs_setup_');
    CsSetup.debugRoot = root;
    CsSetup.debugLists = [at('cloudstream.json')];
    CsSetup.debugKey = _public(_ours);
    CsSetup.debugStart = (home, data) async {
      final f = FakeCloudStream({'hello': (_) => answers ? {'protocol': 1} : throw const FakeError('Broken')});
      started.add(f);
      return f;
    };
  });
  tearDown(() async {
    await CsHost.debugReset();
    CsSetup.debugReset();
    try {
      root.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('turned on: downloaded, checked, tried, and asleep until it is needed', () async {
    release(1, {'lib/engine.jar': 'one', 'runtime/bin/java': 'java'});
    final seen = <CsStage>{};
    CsSetup.status.addListener(() => seen.add(CsSetup.status.value.stage));
    await CsSetup.turnOn();
    expect(CsSetup.status.value.error, isNull);
    expect(seen, {CsStage.looking, CsStage.downloading, CsStage.unpacking, CsStage.on});
    expect(CsSetup.status.value.version, 1);
    expect(CsSetup.status.value.used, greaterThan(0));
    expect(File('${root.path}/engine-1/lib/engine.jar').readAsStringSync(), 'one');
    expect(there(), ['current', 'data', 'engine-1', 'install.lock']);
    expect(started.single.closed, isTrue, reason: 'only tried: nothing runs now');
    expect(CsHost.ready, isTrue);
    expect(CsHost.running.value, isFalse);
    await CsHost.engine();
    expect(started, hasLength(2));
  });

  test('the next start: on as it was left, and nothing started for it', () async {
    release(1, {'lib/a': 'a'});
    await CsSetup.turnOn();
    CsHost.start = null;
    started.clear();
    final root1 = root, start = CsSetup.debugStart;
    CsSetup.debugReset();
    CsSetup.debugRoot = root1;
    CsSetup.debugStart = start;
    await CsSetup.start();
    expect(CsHost.ready, isTrue);
    expect(CsSetup.status.value.stage, CsStage.on);
    expect(started, isEmpty);
  });

  test('never turned on: looks at nothing, makes no folder', () async {
    await CsSetup.start();
    expect(CsHost.ready, isFalse);
    expect(there(), isEmpty);
  });

  Future<void> refused(String part) async {
    await CsSetup.turnOn();
    expect(CsSetup.status.value.stage, CsStage.off);
    expect(CsSetup.status.value.error, contains(part));
    expect(CsHost.ready, isFalse);
    expect(there().where((f) => f.startsWith('engine') || f.startsWith('unpacking') || f == 'current'), isEmpty);
  }

  test('a list somebody else signed is not used', () async {
    release(1, {'lib/a': 'a'}, key: _theirs);
    await refused('not signed by VyseTV');
  });

  test("a signed list that is no list of engines (the updates') is not used", () async {
    release(1, {'lib/a': 'a'}, what: 'something else');
    await refused("Couldn't reach");
  });

  test('a file that is not the one the list says', () async {
    release(1, {'lib/a': 'a'}, say: {'sha256': 'a' * 64});
    await refused("didn't match");
    release(1, {'lib/a': 'a'}, say: {'size': 10});
    await refused("didn't match");
    pages.remove('e1.zip');
    release(1, {'lib/a': 'a'});
    pages.remove('e1.zip');
    await refused("Couldn't download");
  });

  test('nothing is written outside its folder', () async {
    for (final bad in ['../evil.txt', 'lib/../../evil.txt', '/evil.txt', r'lib\..\..\evil.txt', 'C:/evil.txt']) {
      release(1, {bad: 'x'});
      await refused('leads outside');
      expect(File('${root.parent.path}/evil.txt').existsSync(), isFalse, reason: bad);
    }
  });

  test('one that unpacks to far more than it says', () async {
    release(1, {'lib/a': 'a' * (3 * 1024 * 1024)});
    await refused('more than it says');
  });

  test('one that does not start is not used; a failed update keeps the engine there was', () async {
    answers = false;
    release(1, {'lib/a': 'a'});
    await refused('does not start');
    answers = true;
    await CsSetup.turnOn();
    expect(CsSetup.status.value.stage, CsStage.on);
    answers = false;
    release(2, {'lib/a': 'b'});
    await CsSetup.turnOn(update: true);
    expect((CsSetup.status.value.stage, CsSetup.status.value.version), (CsStage.on, 1));
    expect(CsSetup.status.value.error, contains('does not start'));
    expect(there().where((f) => f.startsWith('engine')), ['engine-1']);
    answers = true;
    await CsSetup.turnOn(update: true);
    expect(CsSetup.status.value.version, 2);
    expect(there().where((f) => f.startsWith('engine')), ['engine-2']);
    // an older list later on changes nothing
    release(1, {'lib/a': 'a'});
    await CsSetup.turnOn(update: true);
    expect(CsSetup.status.value.version, 2);
  });

  test('turned off it stays on the device; removed, it is gone', () async {
    release(1, {'lib/a': 'a'});
    await CsSetup.turnOn();
    await CsHost.engine();
    await CsSetup.turnOff();
    expect(started.last.closed, isTrue);
    expect(CsHost.ready, isFalse);
    expect(there(), contains('engine-1'));
    pages.clear(); // (turning it on again needs no download)
    await CsSetup.turnOn();
    expect(CsHost.ready, isTrue);
    await CsSetup.turnOff(remove: true);
    expect(there(), ['install.lock']);
  });
}
