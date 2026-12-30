import 'dart:io';

import 'package:flutter/services.dart';

import '../../core/lang.dart';
import '../../core/platform/platform_detector.dart';
import '../../core/platform/tizen_tv.dart' show LinuxTv;

/// Whether this device can be asked for an EPUB file of the person's own: a computer, or an
/// Android phone or tablet. (Not a TV: most have no file picker, and nobody reads a book on one
/// from a USB stick. Not an iPhone yet: its picker isn't built.)
bool get canPickEpub =>
    !LinuxTv.isTv && !PlatformDetector.isTV() && (Platform.isWindows || Platform.isAndroid || Platform.isMacOS || Platform.isLinux);

/// The system's own dialog for an EPUB file, as the player's is for a subtitle file: Windows'
/// Open dialog owned by the app's window (the runner's vyse/folders), Android's document picker
/// (vyse/files: the file comes back copied into the app's cache, so no storage permission is
/// needed), a Mac's and a Linux desktop's own. Its path, or null when nothing was picked.
Future<String?> pickEpubFile() async {
  if (Platform.isWindows) {
    return const MethodChannel('vyse/folders').invokeMethod<String>('pickFile', {
      'title': tr('Choose an EPUB book'),
      'pattern': '*.epub',
      'patternName': 'EPUB books (*.epub)',
    });
  }
  if (Platform.isAndroid) return const MethodChannel('vyse/files').invokeMethod<String>('pickBook');
  if (Platform.isMacOS) {
    final r = await Process.run('osascript', ['-e', 'POSIX path of (choose file of type {"epub", "org.idpf.epub-container"} with prompt "Choose an EPUB book")']).timeout(const Duration(minutes: 5));
    final out = r.stdout.toString().trim();
    return out.isEmpty ? null : out;
  }
  if (Platform.isLinux) {
    final r = await Process.run('zenity', ['--file-selection', '--title=${tr('Choose an EPUB book')}', '--file-filter=EPUB books | *.epub', '--file-filter=All files | *']).timeout(const Duration(minutes: 5));
    final out = r.stdout.toString().trim();
    return out.isEmpty ? null : out;
  }
  return null;
}
