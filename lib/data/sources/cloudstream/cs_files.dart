// CloudStream extensions' files on this device: each is downloaded when it is first used, checked
// against what its repository says of it, and kept beside the repository's other files. Its name
// says its version, so a newer one never overwrites one the engine has open.

import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../../core/lang.dart';
import '../../net.dart';
import '../plugins/js_plugins.dart' show PluginEntry;
import 'cs_host.dart';
import 'cs_repo.dart';

abstract final class CsFiles {
  static final _busy = <String, Future<String>>{};

  /// [e]'s file as it is named: its id, its version, and the start of its hash (some repositories
  /// change a file without a new version).
  static String nameOf(PluginEntry e) {
    final version = e.version.replaceAll(RegExp('[^A-Za-z0-9.]+'), '');
    final hash = e.cs?.hash ?? '';
    return '${e.id}_${version.length > 20 ? version.substring(0, 20) : version}${hash.length >= 8 ? '_${hash.substring(0, 8)}' : ''}.cs3';
  }

  /// Where [e]'s file is in [dir], downloaded when it isn't there. Throws a message fit to show.
  static Future<String> get(Directory dir, PluginEntry e) {
    final path = '${dir.path}${Platform.pathSeparator}${nameOf(e)}';
    return _busy[path] ??= () async {
      try {
        final f = File(path);
        if (!f.existsSync()) await _download(e, f);
        return path;
      } finally {
        unawaited(_busy.remove(path));
      }
    }();
  }

  static Future<void> _download(PluginEntry e, File to) async {
    final r = await netClient.send(http.Request('GET', Uri.parse(e.url))).timeout(const Duration(seconds: 30));
    if (r.statusCode != 200) {
      unawaited(r.stream.listen((_) {}, onError: (Object _) {}).cancel());
      throw HttpException('HTTP ${r.statusCode}');
    }
    final bytes = <int>[];
    await for (final part in r.stream.timeout(const Duration(seconds: 30))) {
      bytes.addAll(part);
      if (bytes.length > csMaxFile) throw FormatException(tr('That extension is too large.'));
    }
    if (!csHashOk(bytes, e.cs?.hash ?? '')) {
      throw FormatException(tr('The file is not the one its repository describes, so it was not installed.'));
    }
    to.parent.createSync(recursive: true);
    final part = File('${to.path}.part');
    await part.writeAsBytes(bytes, flush: true);
    await part.rename(to.path);
  }

  /// Whether [e] is on this device.
  static bool has(Directory dir, PluginEntry e) => File('${dir.path}${Platform.pathSeparator}${nameOf(e)}').existsSync();

  /// Takes away the files in [dir] that none of [entries] goes by any more (old versions, and
  /// extensions no longer listed).
  static Future<void> tidy(Directory dir, List<PluginEntry> entries) async {
    final keep = {for (final e in entries) if (e.cs != null) nameOf(e)};
    for (final f in _files(dir)) {
      final name = f.uri.pathSegments.last;
      if (keep.contains(name)) continue;
      await CsHost.forget(f.path);
      try {
        f.deleteSync();
      } catch (_) {} // (the engine still holds it: the next time)
    }
  }

  /// Has the engine let go of every extension in [dir] (it is about to be removed).
  static Future<void> release(Directory dir) async {
    for (final f in _files(dir)) {
      await CsHost.forget(f.path);
    }
  }

  static List<File> _files(Directory dir) {
    try {
      return [for (final f in dir.listSync()) if (f is File && f.path.endsWith('.cs3')) f];
    } catch (_) {
      return const [];
    }
  }
}
