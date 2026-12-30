// The updater: is there a newer VyseTV, and if so fetch it, check it, and put it in place.
//
// The app asks its update address (and, failing that, the account server and the spare names, all
// at once) for a small signed file, latest.json, that names the newest version and where each
// platform's build can be downloaded. The names are the user's own, so one can be pointed
// elsewhere if the server is lost. The downloads can sit on any host (the file lists one or more
// direct https links per platform, tried in order), so they can move without a new version of the
// app. Nothing is believed unless the release key signed
// it (update_signature.dart), and no download is used unless its SHA-256 matches the signed file.
//
// Putting it in place, by platform:
//  * Android: the APK for this device's processor is handed to the system installer;
//  * Windows: the zip is unpacked, the app closes, its files are replaced, and it starts again;
//  * Linux: the AppImage file is swapped for the new one and started again;
//  * macOS: the disk image opens, to drag VyseTV to Applications;
//  * iPhone / iPad: a sideloaded app can't replace itself, so the download link is opened.

import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:ui' show AppExitType;

import 'package:crypto/crypto.dart' as crypto;
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/lang.dart';
import '../server_config.dart' show updateListAddresses;
import '../../core/platform/apple_tv.dart';
import '../../core/platform/webos.dart';
import '../../core/platform/tizen_tv.dart';
import '../app_settings.dart';
import '../net.dart';
import 'update_signature.dart';

/// One platform's build: where to get it (tried in order) and what it must hash to.
class UpdateFile {
  const UpdateFile({required this.urls, required this.sha256, required this.size});
  final List<String> urls;
  final String sha256;
  final int size;

  static UpdateFile? fromJson(Object? j) {
    if (j is! Map) return null;
    final urls = [
      if (j['url'] is String) j['url'] as String,
      if (j['urls'] is List)
        for (final u in j['urls'] as List)
          if (u is String) u,
    ].where((u) => u.startsWith('https://')).toList();
    final sum = '${j['sha256'] ?? ''}'.toLowerCase();
    if (urls.isEmpty || !RegExp(r'^[0-9a-f]{64}$').hasMatch(sum)) return null;
    return UpdateFile(urls: urls, sha256: sum, size: (j['size'] as num?)?.toInt() ?? 0);
  }
}

/// What the signed file says.
class UpdateInfo {
  const UpdateInfo({required this.version, required this.notes, required this.date, required this.files, required this.page});
  final String version;
  final String notes;
  final String date;
  final Map<String, UpdateFile> files;

  /// A page about the release, to open when this platform has no build in the list.
  final String? page;

  static UpdateInfo fromJson(Map<String, dynamic> j) {
    final version = '${j['version'] ?? ''}'.trim();
    if (!RegExp(r'^\d+(\.\d+){0,3}').hasMatch(version)) throw const FormatException('no version');
    final page = j['page'] is String && (j['page'] as String).startsWith('https://') ? j['page'] as String : null;
    return UpdateInfo(
      version: version,
      notes: '${j['notes'] ?? ''}'.trim(),
      date: '${j['date'] ?? ''}'.trim(),
      page: page,
      files: {
        if (j['files'] is Map)
          for (final e in (j['files'] as Map).entries) '${e.key}': ?UpdateFile.fromJson(e.value),
      },
    );
  }
}

enum UpdateStage {
  /// Nothing asked yet.
  idle,
  checking,
  upToDate,

  /// A newer version exists ([Updater.info]).
  available,
  downloading,
  verifying,

  /// Fetched and checked; the platform's own step is next or under way.
  installing,

  /// The system has taken over (Android's installer, the Mac's disk image): the rest is yours.
  handedOver,
  failed,
}

class Updater extends ChangeNotifier {
  Updater._();
  static final instance = Updater._();

  /// Where the signed file is asked for: the first, and the others when it has none ([findList]).
  /// Its signature sits next to it, at the same address plus ".sig".
  /// The addresses are this build's own (server_config.dart). None is trusted for being asked:
  /// only the release key's signature counts.
  static const manifestUrls = updateListAddresses;

  static const _channel = MethodChannel('vyse/update');

  /// This copy's version ("1.0.0"); empty until [initialize].
  String current = '';
  UpdateStage stage = UpdateStage.idle;
  UpdateInfo? info;

  /// 0 to 1 while downloading (null: the size isn't known).
  double? progress;
  int received = 0;

  /// In words, when [stage] is failed.
  String? error;
  DateTime? checkedAt;

  String? _platform;
  bool _cancel = false;
  HttpClient? _client;
  Timer? _timer;
  Future<UpdateInfo?>? _checking;

  bool get busy => stage == UpdateStage.checking || stage == UpdateStage.downloading || stage == UpdateStage.verifying || stage == UpdateStage.installing;

  /// The newer version, when there is one for this copy to move to.
  UpdateInfo? get newer => info != null && current.isNotEmpty && compareVersions(info!.version, current) > 0 ? info : null;

  /// This device's build in the list, if it has one.
  UpdateFile? get file => _setupFile ?? info?.files[_platform];

  /// The list's name for the Windows installer (the plain `windows-x64` entry is a zip of the
  /// program's folder).
  static const _setupKey = 'windows-x64-setup';

  /// Whether this copy was put here by the installer: its uninstaller sits next to the program.
  /// Such a copy updates through the next installer, so Windows' list of installed apps keeps
  /// the right version; a copy unzipped by hand has its files swapped instead.
  static final bool _installed = Platform.isWindows && File('${File(Platform.resolvedExecutable).parent.path}\\unins000.exe').existsSync();

  UpdateFile? get _setupFile => _installed ? info?.files[_setupKey] : null;

  /// A TV that cannot put a package in place by itself (LG, Samsung, Apple TV: each is installed
  /// from a computer or a phone). The update box there shows a QR code to [phoneLink] instead of
  /// an Update button, and nothing is downloaded on the TV.
  static bool get byPhone => LinuxTv.isTv || AppleTv.isTv;

  /// What the QR code on such a TV opens: the release page (it says which file is for which TV
  /// and how to put it on), or this TV's file when the release has no page.
  String? get phoneLink => newer?.page ?? file?.urls.first;

  /// What pressing Update does here, in a few words.
  String get how {
    if (byPhone) return tr('Scan the code with your phone: it opens the new version for this TV and how to put it on');
    if (file == null) return tr('Opens the download page');
    if (Platform.isAndroid) return tr('Downloads it, then Android asks to install');
    if (Platform.isWindows) return tr('Downloads it, then VyseTV restarts');
    if (Platform.isLinux) return _appImage == null ? tr('Opens the download') : tr('Downloads it, then VyseTV restarts');
    if (Platform.isMacOS) return tr('Downloads it and opens the disk image');
    return tr('Opens the download');
  }

  static String? get _appImage {
    final p = Platform.environment['APPIMAGE'];
    return p == null || p.isEmpty ? null : p;
  }

  Future<void> initialize() async {
    if (current.isNotEmpty) return;
    try {
      current = (await PackageInfo.fromPlatform()).version;
    } catch (_) {}
    _platform = await _platformKey();
    notifyListeners();
    // (an LG, Samsung or Apple TV is asked too: it cannot put a package in place by itself,
    // but it can say there is a new one, and show a code that takes a phone to it: [byPhone])
    // quietly, a little after start-up and then a few times a day while VyseTV stays open
    if (AppSettings.updateAuto.value) {
      Timer(const Duration(seconds: 6), () => unawaited(check()));
    }
    _timer ??= Timer.periodic(const Duration(hours: 6), (_) {
      if (AppSettings.updateAuto.value && !busy) unawaited(check());
      if (!busy) unawaited(_tidy());
    });
    unawaited(_tidy());
  }

  static Future<String> _platformKey() async {
    if (Platform.isAndroid) {
      try {
        final abis = (await DeviceInfoPlugin().androidInfo).supportedAbis;
        for (final abi in abis) {
          if (const {'arm64-v8a', 'armeabi-v7a', 'x86_64'}.contains(abi)) return 'android-$abi';
        }
      } catch (_) {}
      return 'android-arm64-v8a';
    }
    if (Platform.isWindows) return 'windows-x64';
    // (an LG TV says it is Linux; a Linux desktop's build is not for it. The package for older
    // webOS brings a runtime of its own, in runtime/ beside the program: tool/webos/older.sh)
    if (WebOS.isTv) return Directory('${File(Platform.resolvedExecutable).parent.path}/runtime').existsSync() ? 'webos-older' : 'webos';
    // (a Samsung TV: the package for its Tizen version)
    if (TizenTv.isTv) return 'tizen-${TizenTv.packageApi}';
    // (an Apple TV says it is iOS; an iPhone's build is not for it)
    if (AppleTv.isTv) return 'tvos';
    if (Platform.isLinux) return Abi.current() == Abi.linuxArm64 ? 'linux-arm64' : 'linux-x64';
    if (Platform.isMacOS) return 'macos';
    if (Platform.isIOS) return 'ios';
    return Platform.operatingSystem;
  }

  Future<Directory> _folder() async {
    final d = Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}updates');
    await d.create(recursive: true);
    return d;
  }

  /// Old downloads of updates that were installed, or given up on.
  Future<void> _tidy() async {
    try {
      final d = await _folder();
      final now = DateTime.now();
      await for (final f in d.list()) {
        try {
          final age = now.difference((await f.stat()).modified);
          if (downloadIsStale(f.uri.pathSegments.lastWhere((s) => s.isNotEmpty), age, current: current, android: Platform.isAndroid)) await f.delete(recursive: true);
        } catch (_) {} // (one that's in use doesn't keep the rest)
      }
    } catch (_) {}
  }

  /// Whether a downloaded file ([name], last written [age] ago) is of no more use. Android keeps
  /// its own copy of what it installs, and a TV has little room (each APK is about 90 MB, and
  /// they stayed for two days, 2026-12-29): there it goes as soon as this copy is that version,
  /// and one that was never installed, or only half fetched, goes after half an hour.
  @visibleForTesting
  static bool downloadIsStale(String name, Duration age, {required String current, required bool android}) {
    if (!android) return age > const Duration(days: 2);
    final version = RegExp(r'^VyseTV-(\d+(?:\.\d+)*)\.apk$').firstMatch(name)?[1];
    if (version != null && current.isNotEmpty && compareVersions(version, current) <= 0) return true;
    return age > const Duration(minutes: 30);
  }

  // ── asking ──

  /// Asks whether there's a newer version. Answers it when there is one, null when this copy is
  /// current or the question couldn't be settled ([stage] and [error] say which). Several calls
  /// at once share one request.
  Future<UpdateInfo?> check() => _checking ??= _check().whenComplete(() => _checking = null);

  Future<UpdateInfo?> _check() async {
    if (busy && stage != UpdateStage.checking) return newer;
    if (current.isEmpty) await initialize();
    stage = UpdateStage.checking;
    error = null;
    notifyListeners();
    try {
      info = await findList(manifestUrls);
      checkedAt = DateTime.now();
      stage = newer != null ? UpdateStage.available : UpdateStage.upToDate;
    } on _Untrusted {
      stage = UpdateStage.failed;
      error = tr("The update information couldn't be verified, so it was ignored.");
    } on FormatException {
      stage = UpdateStage.failed;
      error = tr("The update information couldn't be read.");
    } catch (_) {
      stage = UpdateStage.failed;
      error = tr("Couldn't check for updates. Check your connection and try again.");
    }
    notifyListeners();
    return newer;
  }

  /// The signed list from [addresses]. The first is asked by itself. When it doesn't answer, or
  /// has nothing the release key signed, all the others are asked at once and the newest version
  /// among them counts: an old server that still answers can't hide what a spare name says.
  @visibleForTesting
  static Future<UpdateInfo> findList(List<String> addresses, {String publicKey = updatePublicKey}) async {
    // (the minute in the address keeps a cache in between from answering with an old file)
    final stamp = DateTime.now().millisecondsSinceEpoch ~/ 60000;
    Object? last;
    Future<UpdateInfo?> ask(String url) async {
      try {
        final got = await Future.wait([
          netClient.get(Uri.parse('$url?t=$stamp'), headers: const {'Cache-Control': 'no-cache'}),
          netClient.get(Uri.parse('$url.sig?t=$stamp'), headers: const {'Cache-Control': 'no-cache'}),
        ]).timeout(const Duration(seconds: 12));
        if (got[0].statusCode != 200 || got[1].statusCode != 200) throw const HttpException('not there');
        final Uint8List signature;
        try {
          signature = base64.decode(got[1].body.replaceAll(RegExp(r'\s'), ''));
        } catch (_) {
          // (a web page: a site of another kind that answers every address with its own page,
          // or a Wi-Fi's sign-in page)
          throw const HttpException('no signature there');
        }
        if (!updateSignatureIsValid(got[0].bodyBytes, signature, publicKey: publicKey)) throw const _Untrusted();
        return UpdateInfo.fromJson(json.decode(utf8.decode(got[0].bodyBytes)) as Map<String, dynamic>);
      } catch (e) {
        // what's remembered is the most telling failure: a file that failed the check, over
        // one that couldn't be read, over a place that didn't answer
        if (e is _Untrusted || (e is FormatException && last is! _Untrusted) || last == null) last = e;
        return null;
      }
    }

    var found = addresses.isEmpty ? null : await ask(addresses.first);
    if (found == null) {
      for (final u in await Future.wait(addresses.skip(1).map(ask))) {
        if (u != null && (found == null || compareVersions(u.version, found.version) > 0)) found = u;
      }
    }
    return found ?? (throw last ?? const HttpException('not there'));
  }

  /// "Not this one": the automatic check stops offering [version].
  void skip(String version) => AppSettings.updateSkipped.set(version);

  /// The update box has been up since VyseTV started (by itself, or from Settings). It comes up
  /// by itself once per start at most: after "Later" it waits for the next start.
  bool shownThisRun = false;

  /// Whether the automatic check should bring [u] up by itself.
  bool shouldOffer(UpdateInfo u) => !shownThisRun && AppSettings.updateAuto.value && AppSettings.updateSkipped.value != u.version;

  // ── getting it ──

  void cancel() {
    if (stage != UpdateStage.downloading) return;
    _cancel = true;
    try {
      _client?.close(force: true);
    } catch (_) {}
  }

  /// Fetches the newer version, checks it, and puts it in place the way this platform allows.
  /// Where there's nothing to fetch for this platform, the download page is opened instead.
  Future<void> update() async {
    final u = newer;
    if (u == null || busy || byPhone) return;
    final f = file;
    final external = f == null || Platform.isIOS || (Platform.isLinux && _appImage == null);
    if (external) {
      final link = f?.urls.first ?? u.page;
      final ok = link != null && await launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication).catchError((Object _) => false);
      stage = ok ? UpdateStage.handedOver : UpdateStage.failed;
      error = ok ? null : tr("There's no download for this device in this release yet.");
      notifyListeners();
      return;
    }
    _cancel = false;
    error = null;
    try {
      final got = await _download(u, f);
      if (got == null) {
        stage = UpdateStage.available; // called off
        notifyListeners();
        return;
      }
      stage = UpdateStage.installing;
      notifyListeners();
      await _install(got, u);
    } on _Failed catch (e) {
      stage = UpdateStage.failed;
      error = e.message;
      notifyListeners();
    } catch (_) {
      stage = UpdateStage.failed;
      error = tr("The update couldn't be installed. Try again.");
      notifyListeners();
    }
  }

  String _name(UpdateInfo u, String url) {
    final ext = Platform.isAndroid ? 'apk' : (Platform.isWindows ? (_setupFile != null ? 'exe' : 'zip') : (Platform.isMacOS ? 'dmg' : (Platform.isLinux ? 'AppImage' : (RegExp(r'\.([A-Za-z0-9]{2,8})$').firstMatch(Uri.parse(url).path)?[1] ?? 'bin'))));
    return 'VyseTV-${u.version.replaceAll(RegExp(r'[^0-9A-Za-z.]'), '_')}.$ext';
  }

  @visibleForTesting
  Future<File?> download(UpdateInfo u, UpdateFile f) => _download(u, f);

  /// The checked file, or null when it was called off. Each address is tried in turn, whatever
  /// host it is on; one that answers with the wrong bytes is as good as one that doesn't answer.
  Future<File?> _download(UpdateInfo u, UpdateFile f) async {
    final dir = await _folder();
    final file = File('${dir.path}${Platform.pathSeparator}${_name(u, f.urls.first)}');
    if (await file.exists() && await _hash(file) == f.sha256) return file; // fetched before
    final part = File('${file.path}.part');
    if (Platform.isAndroid) {
      // (an older version's download, or half of one, would only take the room this one needs)
      try {
        await for (final f in dir.list()) {
          await f.delete(recursive: true);
        }
      } catch (_) {}
    }
    Object? last;
    for (final url in f.urls) {
      stage = UpdateStage.downloading;
      progress = f.size > 0 ? 0 : null;
      received = 0;
      notifyListeners();
      final client = _client = resilientHttpClient()..connectionTimeout = const Duration(seconds: 20);
      try {
        final rq = await client.getUrl(Uri.parse(url));
        rq.headers.removeAll(HttpHeaders.acceptEncodingHeader);
        // (some hosts turn away a program that doesn't say what it is)
        rq.headers.set(HttpHeaders.userAgentHeader, 'VyseTV/${current.isEmpty ? '1' : current}');
        final res = await rq.close().timeout(const Duration(seconds: 30));
        if (res.statusCode != 200) {
          await res.drain<void>().catchError((Object _) {});
          throw HttpException('HTTP ${res.statusCode}');
        }
        final total = f.size > 0 ? f.size : res.contentLength;
        final out = _DigestSink();
        final hasher = crypto.sha256.startChunkedConversion(out);
        final sink = part.openWrite();
        var shown = DateTime.now();
        try {
          await for (final chunk in res.timeout(const Duration(seconds: 60))) {
            if (_cancel) break;
            sink.add(chunk);
            hasher.add(chunk);
            received += chunk.length;
            if (DateTime.now().difference(shown) > const Duration(milliseconds: 150)) {
              shown = DateTime.now();
              progress = total > 0 ? (received / total).clamp(0, 1) : null;
              notifyListeners();
            }
          }
        } finally {
          await sink.flush().catchError((Object _) {});
          await sink.close().catchError((Object _) {});
        }
        if (_cancel) {
          await part.delete().catchError((Object _) => part);
          return null;
        }
        hasher.close();
        stage = UpdateStage.verifying;
        progress = 1;
        notifyListeners();
        if (out.value?.toString() != f.sha256 || (f.size > 0 && received != f.size)) {
          await part.delete().catchError((Object _) => part);
          throw _Failed(tr("The download didn't match the release, so it wasn't used."));
        }
        if (await file.exists()) await file.delete();
        await part.rename(file.path);
        return file;
      } catch (e) {
        if (_cancel) {
          await part.delete().catchError((Object _) => part);
          return null;
        }
        last = e;
        await part.delete().catchError((Object _) => part); // (half a file is of no use, and may be why there's no room)
      } finally {
        client.close(force: true);
        _client = null;
      }
    }
    if (last is _Failed) throw last;
    if (last is FileSystemException) throw _Failed(tr("There's no room to download the update, or the folder can't be written to."));
    throw _Failed(tr("Couldn't download the update. Check your connection and try again."));
  }

  static Future<String> _hash(File f) async => (await crypto.sha256.bind(f.openRead()).first).toString();

  // ── putting it in place ──

  Future<void> _install(File f, UpdateInfo u) async {
    if (Platform.isAndroid) {
      try {
        await _channel.invokeMethod<bool>('install', {'path': f.path});
      } on PlatformException catch (e) {
        throw _Failed(e.message ?? tr("Android couldn't open the installer."));
      }
      stage = UpdateStage.handedOver;
      notifyListeners();
      return;
    }
    if (Platform.isMacOS) {
      final ok = await launchUrl(Uri.file(f.path)).catchError((Object _) => false);
      if (!ok) throw _Failed(tr("The disk image couldn't be opened. It's in your temporary folder."));
      stage = UpdateStage.handedOver;
      notifyListeners();
      return;
    }
    if (Platform.isLinux) return _installAppImage(f);
    if (Platform.isWindows) return _setupFile != null ? _installWithSetup(f) : _installWindows(f, u);
    throw _Failed(tr("This device can't install the update by itself."));
  }

  /// The installer does the work: it shows its progress, closes VyseTV if it is still open,
  /// replaces the files and (asked to with relaunch=1) starts VyseTV again.
  Future<void> _installWithSetup(File setup) async {
    try {
      await Process.start(setup.path, const ['/SILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CLOSEAPPLICATIONS', '/relaunch=1'], mode: ProcessStartMode.detached);
    } catch (_) {
      throw _Failed(tr("The installer couldn't be started. Try again."));
    }
    await _quit();
  }

  /// The running AppImage is one file: the new one takes its name (the running copy keeps
  /// working from the old file until it closes), then starts.
  Future<void> _installAppImage(File f) async {
    final target = _appImage;
    if (target == null) throw _Failed(tr("VyseTV wasn't started from an AppImage, so it can't replace itself."));
    final staged = File('$target.new');
    try {
      await f.copy(staged.path);
      final chmod = await Process.run('chmod', ['755', staged.path]);
      if (chmod.exitCode != 0) throw const FileSystemException('chmod');
      await staged.rename(target);
    } catch (_) {
      await staged.delete().catchError((Object _) => staged);
      throw _Failed(tr("The AppImage's folder can't be written to. Download the new one and replace it by hand."));
    }
    await f.delete().catchError((Object _) => f);
    // the new copy starts clear of this one's own library paths
    final env = Map<String, String>.from(Platform.environment)
      ..remove('LD_LIBRARY_PATH')
      ..remove('APPDIR')
      ..remove('APPIMAGE')
      ..remove('ARGV0')
      ..remove('OWD')
      ..remove('GST_PLUGIN_SYSTEM_PATH_1_0')
      ..remove('GST_PLUGIN_SCANNER_1_0')
      ..remove('GST_REGISTRY_1_0');
    await Process.start(target, const [], mode: ProcessStartMode.detached, environment: env, includeParentEnvironment: false);
    await _quit();
  }

  /// The zip is unpacked next to the download; a small script then waits for VyseTV to close,
  /// copies the new files over the old ones, starts VyseTV and cleans up after itself.
  Future<void> _installWindows(File zip, UpdateInfo u) async {
    final exe = File(Platform.resolvedExecutable);
    final appDir = exe.parent;
    // can the app's own folder be written to? (not under Program Files without asking)
    try {
      final probe = File('${appDir.path}\\.vyse-update-test');
      await probe.writeAsString('ok');
      await probe.delete();
    } catch (_) {
      throw _Failed(tr("VyseTV's folder can't be written to from here. Unzip the new version over it by hand."));
    }
    final unpack = Directory('${zip.parent.path}\\unpacked-${u.version}');
    if (await unpack.exists()) await unpack.delete(recursive: true);
    await unpack.create(recursive: true);
    // Windows 10 and later carry tar, which reads zips; PowerShell is the slower way round
    var done = false;
    try {
      done = (await Process.run('tar', ['-xf', zip.path, '-C', unpack.path])).exitCode == 0;
    } catch (_) {}
    if (!done) {
      try {
        final r = await Process.run('powershell.exe', [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          "Expand-Archive -LiteralPath '${zip.path.replaceAll("'", "''")}' -DestinationPath '${unpack.path.replaceAll("'", "''")}' -Force",
        ]);
        done = r.exitCode == 0;
      } catch (_) {}
    }
    if (!done) throw _Failed(tr("The update couldn't be unpacked."));
    // the folder that holds the program, wherever the zip put it
    Directory? fresh;
    await for (final e in unpack.list(recursive: true)) {
      if (e is File && e.path.toLowerCase().endsWith('\\${exe.uri.pathSegments.last.toLowerCase()}')) {
        fresh = e.parent;
        break;
      }
    }
    if (fresh == null) throw _Failed(tr("The update doesn't look like VyseTV, so it wasn't used."));
    final script = File('${zip.parent.path}\\vyse-update.cmd');
    await script.writeAsString(windowsUpdateScript(pid: pid, src: fresh.path, dst: appDir.path, exe: exe.uri.pathSegments.last, unpack: unpack.path, zip: zip.path));
    // started with no window at all (the runner's own way): if that channel isn't present or fails,
    // launch via PowerShell -WindowStyle Hidden instead of a bare detached cmd.exe so child tools
    // never flash visible console windows while waiting for the app to exit.
    final cmd = '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}\\System32\\cmd.exe';
    var started = false;
    try {
      started = await const MethodChannel('vyse/process').invokeMethod<bool>('startHidden', '"$cmd" /d /c "${script.path}"') ?? false;
    } catch (_) {}
    if (!started) {
      final ps = '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}\\System32\\WindowsPowerShell\\v1.0\\powershell.exe';
      final escapedScript = script.path.replaceAll("'", "''");
      final escapedCmd = cmd.replaceAll("'", "''");
      try {
        await Process.start(
          ps,
          [
            '-NoProfile',
            '-NonInteractive',
            '-WindowStyle',
            'Hidden',
            '-Command',
            "Start-Process -WindowStyle Hidden -FilePath '$escapedCmd' -ArgumentList '/d','/c','\"$escapedScript\"'",
          ],
          mode: ProcessStartMode.detached,
          runInShell: false,
        );
        started = true;
      } catch (_) {}
    }
    if (!started) await Process.start('cmd.exe', ['/d', '/c', script.path], mode: ProcessStartMode.detached, runInShell: false);
    await _quit();
  }

  /// Closes VyseTV the way its window's close button does, so everything it runs shuts down. On
  /// Windows, where the update waits for this process to be gone, it ends at once instead: once
  /// its window had closed, the process could take a minute letting go of its libraries, and the
  /// update waited all that time (a tester's PC, 2026-12-11). What VyseTV keeps is saved as it
  /// changes; the half second lets a write under way finish. The torrent engine goes with it.
  Future<void> _quit() async {
    if (Platform.isWindows) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      Process.killPid(pid, ProcessSignal.sigkill);
    }
    try {
      await ServicesBinding.instance.exitApplication(AppExitType.required).timeout(const Duration(seconds: 4));
    } catch (_) {}
    exit(0);
  }
}

/// Keeps the one hash a finished download comes to.
class _DigestSink implements Sink<crypto.Digest> {
  crypto.Digest? value;
  @override
  void add(crypto.Digest data) => value = data;
  @override
  void close() {}
}

class _Untrusted implements Exception {
  const _Untrusted();
}

class _Failed implements Exception {
  const _Failed(this.message);
  final String message;
}

/// The script that puts a Windows update in place (see _installWindows): it waits for VyseTV
/// ([pid]) to be gone, ending it after about ten seconds, copies the new files from [src] over
/// [dst], starts [exe] again and cleans up ([unpack], [zip] and itself).
@visibleForTesting
String windowsUpdateScript({required int pid, required String src, required String dst, required String exe, required String unpack, required String zip}) => [
        '@echo off',
        'setlocal',
        'set "PID=$pid"',
        'set "SRC=$src"',
        'set "DST=$dst"',
        'set "EXE=$exe"',
        r'set "SYS=%SystemRoot%\System32"',
        r'set "PS=%SYS%\WindowsPowerShell\v1.0\powershell.exe"',
        // Wait for VyseTV to exit natively in a single silent PowerShell call (max 10s, then force
        // kill) instead of looping tasklist | find + ping 127.0.0.1 which opened console windows and
        // tripped heuristics.
        'if exist "%PS%" (',
        r'  "%PS%" -NoProfile -NonInteractive -WindowStyle Hidden -Command "try { $p = Get-Process -Id %PID% -ErrorAction SilentlyContinue; if ($p) { if (-not $p.WaitForExit(10000)) { Stop-Process -Id %PID% -Force -ErrorAction SilentlyContinue; [void]$p.WaitForExit(5000) } } } catch {}" >nul 2>&1',
        ') else (',
        r'  "%SYS%\taskkill.exe" /PID %PID% /F >nul 2>&1',
        ')',
        r'"%SYS%\robocopy.exe" "%SRC%" "%DST%" /E /R:8 /W:1 /NFL /NDL /NJH /NJS /NP >nul',
        r'start "" "%DST%\%EXE%"',
        'rmdir /s /q "$unpack" >nul 2>&1',
        'del "$zip" >nul 2>&1',
        '(goto) 2>nul & del "%~f0"',
        '',
].join('\r\n');
