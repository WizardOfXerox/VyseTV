// VyseTV: hand the stream to another player app. Windows looks for the usual
// players where they install; Android asks the system (upstream's
// ExternalPlayerChannel.kt, vyse/external_player). The stream URL is
// whatever VyseTV is playing — for torrents that's VyseTV's own local stream,
// so VyseTV has to stay open (paused) while the other app plays.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/lang.dart';
import '../../core/platform/apple_tv.dart';

/// A subtitle track handed to an external player alongside the video.
class ExternalSubtitle {
  const ExternalSubtitle({required this.uri, this.name, this.enabled = true});
  final String uri;
  final String? name;
  final bool enabled;

  Map<String, Object?> toJson() => {
    'uri': uri,
    if (name != null && name!.trim().isNotEmpty) 'name': name!.trim(),
    'enabled': enabled,
  };
}

class ExternalPlayer {
  const ExternalPlayer(this.name, this.exe, this._args);
  final String name;
  final String? exe; // Windows: the program; null on Android (system chooser)
  final List<String> Function(String url, Duration start, String? title, Map<String, String> headers, List<ExternalSubtitle> subtitles) _args;

  static const _android = MethodChannel('vyse/external_player');

  @visibleForTesting
  static List<String> vlcArgs(String url, Duration start, String? title, Map<String, String> h, [List<ExternalSubtitle> subtitles = const []]) => [
    url,
    if (start > Duration.zero) '--start-time=${start.inSeconds}',
    if (title != null) '--meta-title=$title',
    if (h['User-Agent'] != null) '--http-user-agent=${h['User-Agent']}',
    if (h['Referer'] != null) '--http-referrer=${h['Referer']}',
    for (final s in subtitles.where((x) => x.enabled)) '--sub-file=${s.uri}',
  ];

  @visibleForTesting
  static List<String> mpcArgs(String url, Duration start, String? title, Map<String, String> h, [List<ExternalSubtitle> subtitles = const []]) {
    final active = subtitles.where((x) => x.enabled).firstOrNull;
    return [
      url,
      if (start > Duration.zero) ...['/start', '${start.inMilliseconds}'],
      if (active != null) ...['/sub', active.uri],
    ];
  }

  @visibleForTesting
  static List<String> potArgs(String url, Duration start, String? title, Map<String, String> h, [List<ExternalSubtitle> subtitles = const []]) {
    String two(int n) => n.toString().padLeft(2, '0');
    final active = subtitles.where((x) => x.enabled).firstOrNull;
    return [
      url,
      if (start > Duration.zero) '/seek=${two(start.inHours)}:${two(start.inMinutes % 60)}:${two(start.inSeconds % 60)}',
      if (active != null) '/sub=${active.uri}',
    ];
  }

  /// The players this device has.
  static Future<List<ExternalPlayer>> available() async {
    if (kIsWeb) return const [];
    if (Platform.isAndroid) return [ExternalPlayer('Another app', null, (_, _, _, _, _) => const [])];
    // (an Apple TV: the player apps on it that take a link, VLC and Infuse)
    if (AppleTv.isTv) return [for (final name in await AppleTv.externalPlayers()) ExternalPlayer(name, null, (_, _, _, _, _) => const [])];
    String? first(List<String> paths) {
      for (final p in paths) {
        if (p.isNotEmpty && File(p).existsSync()) return p;
      }
      return null;
    }

    final env = Platform.environment;
    if (Platform.isMacOS) {
      final home = env['HOME'] ?? '';
      final vlc = first([
        '/Applications/VLC.app/Contents/MacOS/VLC',
        if (home.isNotEmpty) '$home/Applications/VLC.app/Contents/MacOS/VLC',
      ]);
      return [if (vlc != null) ExternalPlayer('VLC', vlc, vlcArgs)];
    }
    if (Platform.isLinux) {
      final home = env['HOME'] ?? '';
      final vlc = first([
        '/usr/bin/vlc',
        '/usr/local/bin/vlc',
        '/snap/bin/vlc',
        '/var/lib/flatpak/exports/bin/org.videolan.VLC',
        if (home.isNotEmpty) '$home/.local/share/flatpak/exports/bin/org.videolan.VLC',
      ]);
      return [if (vlc != null) ExternalPlayer('VLC', vlc, vlcArgs)];
    }
    if (!Platform.isWindows) return const [];
    final pf = env['ProgramFiles'] ?? r'C:\Program Files';
    final pf86 = env['ProgramFiles(x86)'] ?? r'C:\Program Files (x86)';

    final found = <ExternalPlayer>[];
    final vlc = first(['$pf\\VideoLAN\\VLC\\vlc.exe', '$pf86\\VideoLAN\\VLC\\vlc.exe']);
    if (vlc != null) found.add(ExternalPlayer('VLC', vlc, vlcArgs));
    // No entry for a separate mpv: VyseTV's own player is mpv. The player's menu has
    // "Copy link" instead (player_page.dart), which works with any app.
    final mpc = first(['$pf\\MPC-HC\\mpc-hc64.exe', '$pf86\\MPC-HC\\mpc-hc.exe', '$pf\\MPC-BE x64\\mpc-be64.exe', '$pf\\MPC-BE\\mpc-be64.exe']);
    if (mpc != null) {
      found.add(ExternalPlayer(mpc.contains('MPC-BE') ? 'MPC-BE' : 'MPC-HC', mpc, mpcArgs));
    }
    final pot = first(['$pf\\DAUM\\PotPlayer\\PotPlayerMini64.exe', '$pf86\\DAUM\\PotPlayer\\PotPlayerMini.exe']);
    if (pot != null) {
      found.add(ExternalPlayer('PotPlayer', pot, potArgs));
    }
    return found;
  }

  /// Opens [url] in this player. Returns null on success, otherwise what went wrong.
  Future<String?> open(
    String url, {
    Duration start = Duration.zero,
    String? title,
    Map<String, String> headers = const {},
    List<ExternalSubtitle> subtitles = const [],
  }) async {
    try {
      if (AppleTv.isTv) {
        // (the link alone: neither app takes headers or a start; a torrent's stream ends when
        // tvOS puts VyseTV to sleep behind the other app)
        return await AppleTv.openExternal(name, url) ? null : tr("Couldn't open {name}", {'name': name});
      }
      if (exe == null) {
        // Android answers only when the other app closes; an error (no app) comes at once.
        final call = _android.invokeMethod('openVideo', {
          'filePath': url,
          'title': title,
          'startPositionMs': start.inMilliseconds,
          if (subtitles.isNotEmpty) 'subtitles': [for (final s in subtitles) s.toJson()],
        });
        try {
          await call.timeout(const Duration(seconds: 2));
        } on TimeoutException {
          unawaited(call.catchError((Object _) => null));
        }
        return null;
      }
      await Process.start(exe!, _args(url, start, title, headers, subtitles), mode: ProcessStartMode.detached);
      return null;
    } on PlatformException catch (e) {
      return e.code == 'APP_NOT_FOUND' ? tr('No app on this device can play it') : tr("Couldn't open {name}", {'name': name});
    } catch (_) {
      return tr("Couldn't open {name}", {'name': name});
    }
  }
}
