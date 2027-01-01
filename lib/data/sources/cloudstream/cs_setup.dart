// Turning CloudStream extensions on and off (Settings › Sources › Addons). Extensions are Android programs,
// so they need an engine: some 60 MB that VyseTV doesn't come with. It is downloaded the day
// someone turns this on, and until then nothing of it is there, runs, or slows anything down.
//
// What can be downloaded is said by a list signed with the release key, as updates are
// (data/updates/update_signature.dart), and a download is used only when it is the file the list
// says. It is unpacked beside the engine in use, tried, and only then takes its place.

import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/lang.dart';
import '../../../core/platform/tizen_tv.dart' show LinuxTv;
import '../../net.dart';
import '../../server_config.dart' show updateListAddresses;
import '../../updates/update_signature.dart';
import '../addons.dart';
import 'cs_browser.dart';
import 'cs_engine.dart';
import 'cs_host.dart';
import 'cs_lend.dart';
import 'cs_process.dart';
import 'cs_service.dart';

/// One device's engine, as the signed list has it.
@immutable
class CsPack {
  const CsPack({required this.version, required this.urls, required this.size, required this.sha256, this.unpacked = 0});

  /// Counts up by one with each release of the engine.
  final int version;
  final List<String> urls;
  final int size, unpacked;
  final String sha256;

  /// What the list's text says there is for [key]; null when nothing. Throws when it isn't a list
  /// of engines (a list of updates is signed with the same key, and must never pass for one).
  static CsPack? read(String text, String key, {bool http = false}) {
    final j = jsonDecode(text);
    if (j is! Map || j['what'] != 'vyse-cloudstream-engine') throw const FormatException('not a list of engines');
    final p = j['packs'] is Map ? (j['packs'] as Map)[key] : null;
    if (p is! Map) return null;
    final urls = [for (final u in p['urls'] is List ? p['urls'] as List : const []) if (u is String && (u.startsWith('https://') || (http && u.startsWith('http://')))) u];
    final sum = '${p['sha256'] ?? ''}'.toLowerCase();
    if (p['version'] is! int || p['size'] is! int || urls.isEmpty || !RegExp(r'^[0-9a-f]{64}$').hasMatch(sum)) return null;
    return CsPack(version: p['version'] as int, urls: urls, size: p['size'] as int, sha256: sum, unpacked: p['unpacked'] is int ? p['unpacked'] as int : 0);
  }
}

enum CsStage {
  /// Turned off (or never turned on).
  off,
  looking,
  downloading,
  unpacking,

  /// There, and on.
  on,
}

/// What Settings shows.
@immutable
class CsStatus {
  const CsStatus(this.stage, {this.version = 0, this.progress = 0, this.size = 0, this.used = 0, this.error});
  final CsStage stage;
  final int version;
  final double progress;

  /// The download's size, and what the engine takes on this device, in bytes.
  final int size, used;

  /// Why the last try didn't work, fit to show.
  final String? error;
  bool get busy => stage == CsStage.looking || stage == CsStage.downloading || stage == CsStage.unpacking;
}

class CsSetupFailed implements Exception {
  const CsSetupFailed(this.message);
  final String message;
  @override
  String toString() => message;
}

abstract final class CsSetup {
  static final status = ValueNotifier<CsStatus>(const CsStatus(CsStage.off));

  static const _onKey = 'cloudstream.on';

  /// The list's name, beside the list of updates.
  static const listName = 'cloudstream.json';

  @visibleForTesting
  static Directory? debugRoot;
  @visibleForTesting
  static List<String>? debugLists;
  @visibleForTesting
  static String debugKey = updatePublicKey;
  @visibleForTesting
  static Future<CsTransport> Function(Directory home, Directory data)? debugStart;

  /// Which engine this device takes; null: it can't run one.
  static String? get packKey => LinuxTv.isTv
      ? null
      : switch (Abi.current()) {
          // (Windows on ARM runs the other kind too)
          Abi.windowsX64 || Abi.windowsArm64 => 'windows-x64',
          Abi.linuxX64 => 'linux-x64',
          Abi.linuxArm64 => 'linux-arm64',
          // (one for every phone and TV: Android itself runs it)
          Abi.androidArm || Abi.androidArm64 || Abi.androidX64 => 'android',
          // (only a build with a Java machine in it: packages/vyse_cloudstream/ios)
          Abi.iosArm64 => _machine ? 'ios' : null,
          _ => null,
        };

  static bool get supported => packKey != null;

  /// Whether this build has a remote signed engine list configured (self-built forks often leave
  /// `updateListAddresses` empty and must install an engine file locally or borrow one over LAN).
  static bool get hasRemoteList => (debugLists ?? updateListAddresses).isNotEmpty;

  static var _machine = false;

  static Future<Directory> root() async => debugRoot ?? Directory('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}cloudstream');

  static String _in(Directory d, String name) => '${d.path}${Platform.pathSeparator}$name';

  static var _begun = false;

  /// As VyseTV starts: only looks whether it is on, and starts nothing.
  static Future<void> start() async {
    if (_begun) return;
    _begun = true;
    try {
      if (Platform.isIOS) _machine = await CsService.there();
      await CsBorrow.start();
      if (!supported || CsBorrow.from.value != null) return;
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_onKey) != true) return;
      final v = await _installed();
      if (v == null) return;
      _turnOn(v);
      await CsLend.start();
      unawaited(_measure());
    } catch (e) {
      CsHost.log('CloudStream', '$e');
    }
  }

  /// The version in use: the one `current` names, when its files are there.
  static Future<int?> _installed() async {
    final r = await root();
    final f = File(_in(r, 'current'));
    if (!f.existsSync()) return null;
    final v = int.tryParse(f.readAsStringSync().trim());
    return v != null && Directory(_in(r, 'engine-$v')).existsSync() ? v : null;
  }

  static void _turnOn(int version) {
    CsBorrow.release();
    status.value = CsStatus(CsStage.on, version: version, used: status.value.used);
    CsHost.repositories = () async => [
      for (final a in Addons.list.value)
        if (a.cloudstream && a.enabled) {'name': a.name, 'url': a.manifestUrl},
    ];
    CsHost.start = () async {
      final r = await root();
      if (CsHost.web == null && CsBrowser.supported && debugStart == null) {
        final web = CsBrowser(kept: () async => File(_in(await root(), 'passes.json')));
        await web.load();
        CsHost.web = web;
      }
      return _run(Directory(_in(r, 'engine-$version')), Directory(_in(r, 'data')));
    };
  }

  static Future<CsTransport> _run(Directory home, Directory data) async {
    data.createSync(recursive: true);
    // (held while it runs: another VyseTV window doesn't take these files away from under it)
    final held = await File(_in(home, 'in-use')).open(mode: FileMode.append);
    try {
      await held.lock(FileLock.shared);
    } catch (_) {}
    try {
      final t = await (debugStart ?? (Platform.isAndroid || Platform.isIOS ? CsService.start : CsProcess.start))(home, data);
      unawaited(t.ended.whenComplete(held.close));
      return t;
    } catch (_) {
      await held.close();
      rethrow;
    }
  }

  static HttpClient? _client;
  static var _cancelled = false;

  static void cancel() {
    _cancelled = true;
    _client?.close(force: true);
  }

  static void _check() {
    if (_cancelled) throw const CsSetupFailed('');
  }

  /// What there is to download for this device; throws a [CsSetupFailed].
  static Future<CsPack> find() async {
    final key = packKey;
    if (key == null) throw CsSetupFailed(tr('This device can not run CloudStream extensions.'));
    final lists = debugLists ?? [for (final u in updateListAddresses) u.replaceFirst(RegExp(r'[^/]+$'), listName)];
    if (lists.isEmpty) {
      throw CsSetupFailed(tr('This custom build has no CloudStream engine server configured. Install an engine pack (.zip or engine.apk) from this device, or use another device\'s engine.'));
    }
    CsPack? best;
    var untrusted = false, read = false;
    final stamp = DateTime.now().millisecondsSinceEpoch ~/ 60000;
    Future<void> ask(String url) async {
      try {
        final got = await Future.wait([netClient.get(Uri.parse('$url?t=$stamp')), netClient.get(Uri.parse('$url.sig?t=$stamp'))]).timeout(const Duration(seconds: 12));
        if (got.any((r) => r.statusCode != 200)) return;
        final sig = base64.decode(got[1].body.replaceAll(RegExp(r'\s'), ''));
        if (!updateSignatureIsValid(got[0].bodyBytes, sig, publicKey: debugKey)) {
          untrusted = true;
          return;
        }
        final p = CsPack.read(utf8.decode(got[0].bodyBytes), key, http: debugLists != null);
        read = true;
        if (p != null && (best == null || p.version > best!.version)) best = p;
      } catch (_) {}
    }

    if (lists.isNotEmpty) await ask(lists.first);
    if (best == null) await Future.wait(lists.skip(1).map(ask));
    if (best case final b?) return b;
    throw CsSetupFailed(
      read
          ? tr('There is no CloudStream engine for this device yet.')
          : untrusted
          ? tr("The engine's list is not signed by VyseTV, so it was not used.")
          : tr("Couldn't reach the engine's download. Check your connection and try again."),
    );
  }

  /// Turns it on: the engine is downloaded when it isn't there (or, with [update], when there is
  /// a newer one). Never throws: [status] says what came of it.
  static Future<void> turnOn({bool update = false}) async {
    if (status.value.busy) return;
    _cancelled = false;
    final before = status.value;
    final had = await _installed();
    try {
      if (had == null || update) {
        status.value = const CsStatus(CsStage.looking);
        final pack = await find();
        if (had == null || pack.version > had) {
          await _install(pack);
        } else {
          _turnOn(had);
        }
      } else {
        _turnOn(had);
      }
      await (await SharedPreferences.getInstance()).setBool(_onKey, true);
      await _measure();
    } catch (e) {
      final why = _cancelled
          ? null
          : switch (e) {
              CsSetupFailed() => e.message,
              FileSystemException() => tr("There's no room for the engine, or its folder can't be written to."),
              _ => '$e',
            };
      // (an update that failed leaves what was there)
      status.value = CsStatus(before.stage == CsStage.on ? CsStage.on : CsStage.off, version: before.version, used: before.used, error: why);
    }
  }

  /// Installs a local CloudStream engine pack (`.zip` from `build_pack.py`, or raw `engine.apk` on
  /// Android), verifies it starts with a `hello` handshake, and turns CloudStream on. Never throws.
  static Future<void> installLocal(String path) async {
    if (status.value.busy) return;
    _cancelled = false;
    final before = status.value;
    final src = File(path);
    if (!src.existsSync()) {
      status.value = CsStatus(before.stage == CsStage.on ? CsStage.on : CsStage.off, version: before.version, used: before.used, error: tr('That engine file could not be read.'));
      return;
    }
    final r = await root();
    r.createSync(recursive: true);
    final lock = await File(_in(r, 'install.lock')).open(mode: FileMode.append);
    final version = math.max((await _installed() ?? 0) + 1, 1);
    final fresh = Directory(_in(r, 'unpacking-$version'));
    try {
      try {
        await lock.lock();
      } catch (_) {
        throw CsSetupFailed(tr('Another VyseTV window is already doing that.'));
      }
      status.value = CsStatus(CsStage.unpacking, size: src.lengthSync(), progress: 1);
      if (fresh.existsSync()) fresh.deleteSync(recursive: true);
      fresh.createSync(recursive: true);
      final lower = path.toLowerCase();
      if (lower.endsWith('.apk')) {
        if (!Platform.isAndroid) throw CsSetupFailed(tr('Only Android uses engine.apk. On computers, pick the .zip pack for this system.'));
        await src.copy(_in(fresh, 'engine.apk'));
      } else if (lower.endsWith('.zip')) {
        await compute(_unpack, (src.path, fresh.path, 0));
        if (Platform.isAndroid && !File(_in(fresh, 'engine.apk')).existsSync()) {
          throw CsSetupFailed(tr('That .zip does not contain engine.apk for Android.'));
        }
        if ((Platform.isLinux || Platform.isMacOS) && debugStart == null) {
          await Process.run('chmod', ['-R', 'u+rwX', fresh.path]);
          await Process.run('chmod', ['+x', '${fresh.path}/runtime/bin/java', '${fresh.path}/runtime/lib/jspawnhelper']);
        }
      } else {
        throw CsSetupFailed(tr('Pick a CloudStream engine .zip pack or engine.apk.'));
      }
      _check();
      if (Platform.isAndroid) await CsHost.stop();
      if (!Platform.isIOS) await _try(fresh, Directory(_in(r, 'data')));
      _check();
      await CsHost.stop();
      final home = Directory(_in(r, 'engine-$version'));
      if (home.existsSync()) await _away(home);
      await _rename(fresh, home.path);
      final next = File(_in(r, 'current.new'))..writeAsStringSync('$version', flush: true);
      next.renameSync(_in(r, 'current'));
      _turnOn(version);
      await (await SharedPreferences.getInstance()).setBool(_onKey, true);
      await _tidy(r, version);
      await _measure();
    } catch (e) {
      final why = _cancelled
          ? null
          : switch (e) {
              CsSetupFailed() => e.message,
              FileSystemException() => tr("There's no room for the engine, or its folder can't be written to."),
              _ => '$e',
            };
      status.value = CsStatus(before.stage == CsStage.on ? CsStage.on : CsStage.off, version: before.version, used: before.used, error: why);
    } finally {
      try {
        if (fresh.existsSync()) fresh.deleteSync(recursive: true);
      } catch (_) {}
      await lock.close();
    }
  }

  static Future<void> _install(CsPack pack) async {
    final r = await root();
    r.createSync(recursive: true);
    final lock = await File(_in(r, 'install.lock')).open(mode: FileMode.append);
    final file = File(_in(r, 'engine-${pack.version}.zip.part'));
    final fresh = Directory(_in(r, 'unpacking-${pack.version}'));
    try {
      try {
        await lock.lock();
      } catch (_) {
        throw CsSetupFailed(tr('Another VyseTV window is already doing that.'));
      }
      status.value = CsStatus(CsStage.downloading, size: pack.size);
      await _download(pack, file);
      status.value = CsStatus(CsStage.unpacking, size: pack.size, progress: 1);
      if (fresh.existsSync()) fresh.deleteSync(recursive: true);
      await compute(_unpack, (file.path, fresh.path, pack.unpacked));
      if ((Platform.isLinux || Platform.isMacOS) && debugStart == null) {
        await Process.run('chmod', ['-R', 'u+rwX', fresh.path]);
        await Process.run('chmod', ['+x', '${fresh.path}/runtime/bin/java', '${fresh.path}/runtime/lib/jspawnhelper']);
      }
      _check();
      // it has to answer before it takes the old one's place (an iPhone can try only the one it
      // goes on to use)
      // (Android has one process for it: the old engine makes room first)
      if (Platform.isAndroid) await CsHost.stop();
      if (!Platform.isIOS) await _try(fresh, Directory(_in(r, 'data')));
      _check();
      await CsHost.stop();
      final home = Directory(_in(r, 'engine-${pack.version}'));
      if (home.existsSync()) await _away(home);
      await _rename(fresh, home.path);
      final next = File(_in(r, 'current.new'))..writeAsStringSync('${pack.version}', flush: true);
      next.renameSync(_in(r, 'current'));
      _turnOn(pack.version);
      await _tidy(r, pack.version);
    } finally {
      for (final x in [file, fresh]) {
        try {
          if (x.existsSync()) x.deleteSync(recursive: true);
        } catch (_) {}
      }
      await lock.close();
    }
  }

  static Future<void> _try(Directory home, Directory data) async {
    final e = CsEngine(await _run(home, data));
    try {
      await e.ask('hello', const {}, const Duration(seconds: 40)).result;
    } catch (x) {
      CsHost.log('CloudStream', 'the new engine did not answer: $x');
      throw CsSetupFailed(tr('The engine was downloaded but does not start on this device.'));
    } finally {
      await e.close();
    }
  }

  /// (a virus scanner may still have a new file open on Windows)
  static Future<void> _rename(Directory d, String to) async {
    for (var i = 0; ; i++) {
      try {
        d.renameSync(to);
        return;
      } on FileSystemException {
        if (i >= 9) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }
  }

  static Future<void> _download(CsPack pack, File to) async {
    Object? last;
    for (final url in pack.urls) {
      _check();
      final client = _client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
      final out = to.openWrite();
      final sum = _Sum();
      final hash = crypto.sha256.startChunkedConversion(sum);
      var got = 0, shown = 0;
      try {
        final r = await (await client.getUrl(Uri.parse(url))).close().timeout(const Duration(seconds: 30));
        if (r.statusCode != 200) throw HttpException('HTTP ${r.statusCode}');
        await out.addStream(r.timeout(const Duration(seconds: 40)).map((b) {
          got += b.length;
          if (got > pack.size) throw const _Wrong();
          hash.add(b);
          if (got - shown > pack.size ~/ 200 || got == pack.size) {
            shown = got;
            status.value = CsStatus(CsStage.downloading, size: pack.size, progress: got / math.max(1, pack.size));
          }
          return b;
        }));
        await out.flush();
        await out.close();
        hash.close();
        if (got != pack.size || sum.value.toString() != pack.sha256) throw const _Wrong();
        return;
      } catch (e) {
        try {
          await out.close();
        } catch (_) {}
        _check();
        if (e is FileSystemException) rethrow; // (no room: another address won't help)
        last = e;
      } finally {
        client.close(force: true);
        _client = null;
      }
    }
    throw CsSetupFailed(last is _Wrong ? tr("The download didn't match what VyseTV expects, so it wasn't used.") : tr("Couldn't download the engine. Check your connection and try again."));
  }

  /// Unpacks a zip into a new folder. Nothing in it may reach outside.
  static void _unpack((String, String, int) job) {
    final (from, to, size) = job;
    final input = InputFileStream(from);
    try {
      final zip = ZipDecoder().decodeStream(input);
      final base = Directory(to)..createSync(recursive: true);
      final most = size > 0 ? size + 1024 * 1024 : 512 * 1024 * 1024;
      var total = 0;
      for (final f in zip) {
        final name = f.name;
        if (f.isSymbolicLink || name.startsWith('/') || name.contains(r'\') || name.contains(':') || name.split('/').contains('..')) {
          throw FormatException('a path that leads outside: $name');
        }
        if (!f.isFile) continue;
        if ((total += f.size) > most) throw const FormatException('it unpacks to more than it says');
        final out = File('${base.path}${Platform.pathSeparator}${name.replaceAll('/', Platform.pathSeparator)}');
        out.parent.createSync(recursive: true);
        final stream = OutputFileStream(out.path);
        try {
          f.writeContent(stream);
        } finally {
          stream.closeSync();
        }
      }
    } finally {
      input.closeSync();
    }
  }

  /// Takes [home] away unless a VyseTV window runs the engine in it.
  static Future<void> _away(Directory home) async {
    final f = File(_in(home, 'in-use'));
    if (f.existsSync()) {
      final h = await f.open(mode: FileMode.append);
      try {
        await h.lock();
      } finally {
        await h.close();
      }
    }
    home.deleteSync(recursive: true);
  }

  static Future<void> _tidy(Directory r, int keep) async {
    for (final d in r.listSync()) {
      final name = d.uri.pathSegments.where((s) => s.isNotEmpty).last;
      if (d is! Directory || !RegExp(r'^(engine|unpacking)-\d+$').hasMatch(name) || name == 'engine-$keep') continue;
      try {
        await _away(d);
      } catch (_) {} // (in use: the next time)
    }
  }

  static Future<void> _measure() async {
    final path = (await root()).path;
    final used = await compute(_sizeOf, path);
    final s = status.value;
    if (s.stage == CsStage.on) status.value = CsStatus(s.stage, version: s.version, used: used, error: s.error);
  }

  static int _sizeOf(String path) {
    var n = 0;
    try {
      for (final f in Directory(path).listSync(recursive: true, followLinks: false)) {
        if (f is File) n += f.lengthSync();
      }
    } catch (_) {}
    return n;
  }

  /// Turns it off; with [remove], the engine and what the extensions kept go too. Your
  /// repositories, and which extensions you picked, stay.
  static Future<void> turnOff({bool remove = false}) async {
    if (status.value.busy) return;
    CsHost.start = null;
    await CsHost.stop();
    await (await SharedPreferences.getInstance()).setBool(_onKey, false);
    status.value = const CsStatus(CsStage.off);
    if (!remove) return;
    final r = await root();
    try {
      final current = File(_in(r, 'current'));
      if (current.existsSync()) current.deleteSync();
      await _tidy(r, -1);
      if (r.listSync().any((d) => RegExp(r'engine-\d+$').hasMatch(d.path))) throw const FileSystemException('in use');
      final data = Directory(_in(r, 'data'));
      if (data.existsSync()) data.deleteSync(recursive: true);
      if (Platform.isAndroid && debugStart == null) await CsService.forget();
    } catch (e) {
      status.value = CsStatus(CsStage.off, error: tr('Some of its files are still in use. Close other VyseTV windows and try again.'));
      CsHost.log('CloudStream', '$e');
    }
  }

  @visibleForTesting
  static void debugReset() {
    _begun = false;
    _cancelled = false;
    debugRoot = null;
    debugLists = null;
    debugKey = updatePublicKey;
    debugStart = null;
    status.value = const CsStatus(CsStage.off);
  }
}

class _Wrong implements Exception {
  const _Wrong();
}

class _Sum implements Sink<crypto.Digest> {
  crypto.Digest? value;
  @override
  void add(crypto.Digest d) => value = d;
  @override
  void close() {}
}
