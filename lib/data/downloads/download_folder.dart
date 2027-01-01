// Settings > Playback > Downloads > Folder (a tester's ask, 2026-12-10: downloads on another
// drive, on a computer and on an Android TV with a USB drive). On Windows, Windows' own folder
// picker (the runner's "vyse/folders" channel). On Android, phones and TVs alike, a choice of
// the device's drives: the device itself, or a USB drive or memory card, where VyseTV has a
// folder of its own it can write to without asking for any permission (Android keeps such a
// folder for each app on every drive; it goes when VyseTV is uninstalled).
//
// A phone's or tablet's usual folder is Download/VyseTV, in the phone's own Download folder
// (asked for 2027-01-01): any file app shows it, and it stays when VyseTV is uninstalled.
// Android 11 and later let an app make files there without a permission; before that the
// person is asked once, and a no keeps the app's own folder. (A TV keeps the app's own.)

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/lang.dart';
import '../../core/platform/platform_detector.dart';
import '../app_settings.dart';

/// A drive downloads can go on (Android).
typedef DownloadDrive = ({String path, String label, bool removable});

abstract final class DownloadFolder {
  static const _channel = MethodChannel('vyse/folders');

  /// Whether a folder is picked with the system's own picker here (Windows).
  static bool get picks => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  /// Whether a drive is picked from a list here (Android, a TV included).
  static bool get drives => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static const _files = MethodChannel('vyse/files');
  static bool _asked = false;

  /// Download/VyseTV on a phone or tablet, or null: not one, or it may not be written to.
  /// [ask]: a download is starting, so the person may be asked (once while the app is open).
  static Future<String?> shared({bool ask = false}) async {
    if (!drives || PlatformDetector.isTV()) return null;
    final now = ask && !_asked;
    if (now) _asked = true;
    try {
      return await _files.invokeMethod<String>('sharedDownloads', {'ask': now});
    } catch (_) {
      return null;
    }
  }

  /// Whether the folder can be changed on this device at all.
  static bool get changeable => picks || drives;

  /// Windows' "Select Folder" dialog, opened at [start]. Null when nothing was picked.
  static Future<String?> pick({String? start}) async {
    try {
      return await _channel.invokeMethod<String>('pick', {'title': tr('Choose where downloads go'), 'start': ?start});
    } catch (_) {
      return null;
    }
  }

  /// The drives this Android device has now, the device itself first ('' as its path: the usual
  /// folder). A USB drive or memory card shows while it is plugged in.
  static Future<List<DownloadDrive>> androidDrives() async {
    if (debugDrives case final d?) return d;
    final out = <DownloadDrive>[(path: '', label: tr('This device'), removable: false)];
    try {
      final dirs = await getExternalStorageDirectories(type: StorageDirectory.downloads) ?? const <Directory>[];
      for (final d in dirs.skip(1)) {
        // /storage/1A2B-3C4D/Android/data/<app>/files/Download: the drive's name is its id
        final id = RegExp(r'^/storage/([^/]+)/').firstMatch(d.path)?[1];
        out.add((path: d.path, label: id == null ? tr('USB drive or memory card') : tr('USB drive or memory card ({id})', {'id': id}), removable: true));
      }
    } catch (_) {}
    return out;
  }

  /// For tests: the drives [androidDrives] answers.
  @visibleForTesting
  static List<DownloadDrive>? debugDrives;

  /// Where new downloads go from now on ('' the usual folder).
  static void use(String folder) => AppSettings.downloadFolder.set(folder);
}
