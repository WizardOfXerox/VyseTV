import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/platform/platform_detector.dart';
import '../../core/platform/tizen_tv.dart';
import '../../core/platform/webos.dart';
import '../account/account.dart' show accountServer;
import '../app_settings.dart';
import '../net.dart';

/// How many devices use VyseTV: this one says "I'm open" to VyseTV's own server (the account
/// server, pb_hooks/usage.pb.js) when the app starts and every quarter of an hour while it is in
/// front. The server counts devices per day; its owner reads the totals on the admin page.
///
/// What is sent: a random number made on this device for this alone ([_id]; it is not the
/// device's own id, and nothing else in the app uses it), which kind of device this is
/// ("windows", "android-tv"...), and the app's version. No account, no name, nothing watched,
/// read or searched. The server keeps a hash of the number with the first and the last day it
/// was seen; it does not keep the address it came from.
///
/// Settings > About > "Count this device" turns it off ([AppSettings.usageCount], this
/// device's own). A build with no server of its own (server_config.dart left empty) says
/// nothing to anyone.
abstract final class UsageCount {
  static const _idKey = 'device.usage.id';

  /// How often it says so while the app is in front. (The server calls a device "open now" for
  /// a little longer than this after its last word.)
  static const every = Duration(minutes: 15);

  /// For tests: the server asked and what asks it, in place of the app's own.
  @visibleForTesting
  static String? debugServer;
  @visibleForTesting
  static http.Client? debugClient;
  @visibleForTesting
  static String? debugVersion;

  static String get _server => debugServer ?? accountServer;

  /// Whether there is a server to tell (the Settings row shows only then).
  static bool get available => _server.isNotEmpty;

  static Timer? _timer;
  static AppLifecycleListener? _life;
  static DateTime? _told;
  static bool _busy = false;

  /// Starts counting (main.dart, once the app is drawn).
  static void start() {
    if (_timer != null || _server.isEmpty) return;
    _timer = Timer.periodic(every, (_) => unawaited(tell()));
    _life = AppLifecycleListener(onResume: () => unawaited(tell()));
    AppSettings.usageCount.addListener(_switched);
    unawaited(tell());
  }

  // (turned back on: counted again from now, not from the next quarter of an hour)
  static void _switched() {
    if (AppSettings.usageCount.value) unawaited(tell());
  }

  @visibleForTesting
  static void debugReset() {
    _timer?.cancel();
    _timer = null;
    _life?.dispose();
    _life = null;
    AppSettings.usageCount.removeListener(_switched);
    _told = null;
    _busy = false;
  }

  /// Which kind of device this is, in the server's words.
  static String get platform {
    if (WebOS.isTv) return 'lg';
    if (TizenTv.isTv) return 'samsung';
    if (PlatformDetector.isAppleTV()) return 'apple-tv';
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => PlatformDetector.isTVDevice() ? 'android-tv' : 'android',
      TargetPlatform.iOS => 'ios',
      TargetPlatform.windows => 'windows',
      TargetPlatform.macOS => 'macos',
      TargetPlatform.linux => 'linux',
      TargetPlatform.fuchsia => 'other',
    };
  }

  /// This device's number for the count: 32 random hex digits, made the first time and kept.
  static Future<String> _id() async {
    final prefs = await SharedPreferences.getInstance();
    final have = prefs.getString(_idKey);
    if (have != null && RegExp(r'^[0-9a-f]{32}$').hasMatch(have)) return have;
    final random = Random.secure();
    final made = [for (var i = 0; i < 16; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
    await prefs.setString(_idKey, made);
    return made;
  }

  static Future<String> _version() async {
    if (debugVersion != null) return debugVersion!;
    try {
      return (await PackageInfo.fromPlatform()).version;
    } catch (_) {
      return '';
    }
  }

  /// Says "this device is open", unless it is switched off, the app is not in front, or it was
  /// said less than [every] ago. Nothing is retried: the next turn says it again.
  static Future<void> tell() async {
    if (_server.isEmpty || !AppSettings.usageCount.value || _busy) return;
    final state = WidgetsBinding.instance.lifecycleState;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) return;
    final now = DateTime.now();
    final told = _told;
    if (told != null && now.difference(told) < every - const Duration(minutes: 1)) return;
    _busy = true;
    try {
      final r = await (debugClient ?? netClient)
          .post(
            Uri.parse('$_server/api/vyse/hello'),
            headers: const {'Content-Type': 'application/json'},
            body: json.encode({'id': await _id(), 'platform': platform, 'version': await _version()}),
          )
          .timeout(const Duration(seconds: 15));
      if (r.statusCode == 200) _told = now;
    } catch (_) {
      // (offline, or the server away: it is only a count)
    } finally {
      _busy = false;
    }
  }
}
