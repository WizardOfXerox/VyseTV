// Where the updater looks (lib/data/updates/updater.dart): the first address by itself; when it
// has no signed list, every other at once, the newest version winning, and a site that answers
// with a page of its own passed over. And the download: any host's direct link, the next one when
// a link is dead or gives other bytes. The lists here are signed with a made-up key.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart' as pc;
import 'package:vyse_tv/data/updates/updater.dart';

import 'harness.dart';

final _params = pc.ECDomainParameters('prime256v1');
final _secret = BigInt.parse('1234567890123456789012345678901234567890');
final _public = [for (final b in (_params.G * _secret)!.getEncoded(false)) b.toRadixString(16).padLeft(2, '0')].join();

List<int> _sign(List<int> message) {
  final random = pc.FortunaRandom()..seed(pc.KeyParameter(Uint8List.fromList([for (var i = 0; i < 32; i++) Random(7).nextInt(256)])));
  final signer = pc.ECDSASigner(pc.SHA256Digest())
    ..init(true, pc.ParametersWithRandom(pc.PrivateKeyParameter<pc.ECPrivateKey>(pc.ECPrivateKey(_secret, _params)), random));
  final s = signer.generateSignature(Uint8List.fromList(message)) as pc.ECSignature;
  List<int> number(BigInt v) {
    var h = v.toRadixString(16);
    if (h.length.isOdd) h = '0$h';
    final b = [for (var i = 0; i < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)];
    if (b.first >= 0x80) b.insert(0, 0);
    return [0x02, b.length, ...b];
  }

  final body = [...number(s.r), ...number(s.s)];
  return utf8.encode(base64.encode([0x30, body.length, ...body]));
}

void main() {
  setUpAll(() => Bed.boot(as: TargetPlatform.windows));
  late FakeRoute route;
  final site = <String, FakeReply? Function(Uri uri)>{};
  FakeReply? Function(Uri) list(String version, {bool forged = false}) {
    final body = utf8.encode(json.encode({'version': version}));
    final sig = _sign(forged ? utf8.encode('something else') : body);
    return (uri) => switch (uri.path) {
      '/latest.json' => FakeReply(200, body),
      '/latest.json.sig' => FakeReply(200, sig, type: 'text/plain'),
      _ => null,
    };
  }

  FakeReply? page(Uri uri) => FakeReply(200, utf8.encode('<!doctype html><title>Another site</title>'), type: 'text/html');
  const all = ['https://first.test/latest.json', 'https://old.test/latest.json', 'https://page.test/latest.json', 'https://spare.test/latest.json'];
  Future<String> found() async => (await Updater.findList(all, publicKey: _public)).version;
  Set<String> asked() => {for (final s in Bed.http.seen) Uri.parse(s.split(' ').last).host};

  setUp(() {
    site.clear();
    Bed.http.seen.clear();
    route = Bed.http.route;
    Bed.http.route = (method, uri) => site[uri.host]?.call(uri);
  });
  tearDown(() => Bed.http.route = route);

  test('the first address answers: no other is asked', () async {
    site['first.test'] = list('1.2.0');
    site['spare.test'] = list('9.9.9');
    expect(await found(), '1.2.0');
    expect(asked(), {'first.test'});
  });

  test('it has none: the newest of the others, past an old server and a site that answers with a page', () async {
    site['old.test'] = list('1.1.9');
    site['page.test'] = page;
    site['spare.test'] = list('1.2.0');
    expect(await found(), '1.2.0');
  });

  test('it answers with nothing, or a page: the same', () async {
    site['spare.test'] = list('1.2.0');
    for (final empty in [page, (Uri uri) => const FakeReply(200, <int>[]), (Uri uri) => const FakeReply(451, <int>[])]) {
      site['first.test'] = empty;
      expect(await found(), '1.2.0');
    }
  });

  test('a list somebody else signed never counts', () async {
    site['first.test'] = page;
    site['spare.test'] = list('9.9.9', forged: true);
    await expectLater(found(), throwsA(anything));
    site['old.test'] = list('1.1.9');
    expect(await found(), '1.1.9');
  });

  test('the download: a dead link, then other bytes, then the right file from any host', () async {
    final build = utf8.encode('the new VyseTV');
    site['gitlab.test'] = (uri) => null;
    site['wrong.test'] = page;
    site['files.any-host.test'] = (uri) => uri.toString() == 'https://files.any-host.test/get?id=42' ? FakeReply(200, build, type: 'application/octet-stream') : null;
    final f = UpdateFile.fromJson({
      'urls': ['https://gitlab.test/a.zip', 'https://wrong.test/a.zip', 'https://files.any-host.test/get?id=42'],
      'sha256': crypto.sha256.convert(build).toString(),
      'size': build.length,
    })!;
    final got = await Updater.instance.download(UpdateInfo.fromJson({'version': '99.0.${DateTime.now().millisecondsSinceEpoch}'}), f);
    expect(await got!.readAsString(), 'the new VyseTV');
    await got.delete();
    expect(File('${got.path}.part').existsSync(), isFalse);
  });
}
