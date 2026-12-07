import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/nav.dart' show rootNavigatorKey;
import '../../models/audiobook/audiobook_model.dart';
import '../../models/music/music_track.dart';
import '../../models/radio/radio_station.dart';
import '../../screens/audiobooks/audiobook_player_page.dart' show AudiobookPlayerPage;
import '../../screens/live_tv/live_tv_player_page.dart' show LiveTvPlayerPage;
import '../../screens/music/music_detail_pages.dart' show showMusicPlayer;
import '../../screens/player/player_page.dart' show openPlayerFromLanHandoff;
import '../audiobooks/audiobook_player.dart';
import '../live_tv/live_tv.dart' show LiveItem;
import '../music/music_downloads.dart';
import '../music/music_player.dart';
import '../radio/radio_player.dart';
import 'lan_bubble_sync.dart';
import 'lan_handoff.dart';
import 'lan_sync_models.dart';

/// Unified router and standby coordinator connecting all VyseTV media players
/// (Video, Live TV, Music, Audiobooks, Radio) with [LanHandoffService].
abstract final class LanHandoffRouter {
  static final List<Future<void> Function()> _fullscreenClosers = [];
  static bool _started = false;
  static int _lastAudioPublishMs = 0;
  static String _lastAudioKey = '';
  static bool _lastAudioPlaying = false;

  /// Registers an active foreground player closer (called by fullscreen video / Live TV players).
  static void registerFullscreenPlayerCloser(Future<void> Function() closer) {
    _fullscreenClosers.remove(closer);
    _fullscreenClosers.add(closer);
  }

  /// Unregisters a foreground player closer on dispose.
  static void unregisterFullscreenPlayerCloser(Future<void> Function() closer) {
    _fullscreenClosers.remove(closer);
  }

  /// Pops any currently open fullscreen video/Live TV player so incoming handoffs never stack two native cores.
  static Future<void> closeActiveFullscreenPlayerIfAny() async {
    if (_fullscreenClosers.isEmpty) return;
    final closers = [..._fullscreenClosers];
    for (final c in closers) {
      try {
        await c();
      } catch (_) {}
    }
    // Give Flutter & native player plugins a brief frame to tear down single-instance cores before re-init.
    await Future<void>.delayed(const Duration(milliseconds: 140));
  }

  /// Initializes incoming handoff dispatch and background audio monitoring once.
  static void start() {
    LanHandoffService.instance.start(
      onIncomingHandoff: openLanHandoff,
      onPrimaryDetached: _syncAudioPresence,
    );
    if (_started) return;
    _started = true;

    LanHandoffService.instance.attachStandbyAudioDelegate(_standbyAudioDelegate);
    MusicPlayer.instance.addListener(_onAudioStateChanged);
    MusicPlayer.instance.position.addListener(_onAudioTick);
    AudiobookPlayer.instance.addListener(_onAudioStateChanged);
    AudiobookPlayer.instance.position.addListener(_onAudioTick);
    RadioPlayer.instance.addListener(_onAudioStateChanged);
    LanBubbleSync.instance.config.addListener(_onAudioStateChanged);
    _syncAudioPresence();
  }

  static final _standbyAudioDelegate = HandoffPlayerDelegate(
    capturePayload: captureActiveAudioPayload,
    pauseOrYield: pauseActiveAudio,
    applyCommand: _applyAudioCommand,
  );

  static String? _activeAudioKind() {
    final m = MusicPlayer.instance;
    final a = AudiobookPlayer.instance;
    final r = RadioPlayer.instance;
    if (m.current != null && (m.playing || m.resolving || m.buffering)) return 'music';
    if (a.book != null && (a.playing || a.loading || a.buffering)) return 'audiobook';
    if (r.current != null && (r.playing || r.loading || r.buffering)) return 'radio';
    if (m.current != null) return 'music';
    if (a.book != null) return 'audiobook';
    if (r.current != null) return 'radio';
    return null;
  }

  static void _onAudioStateChanged() => _syncAudioPresence(force: true);

  static void _onAudioTick() {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastAudioPublishMs >= 5000) {
      _syncAudioPresence();
    }
  }

  static void _syncAudioPresence({bool force = false}) {
    if (!LanBubbleSync.instance.isRunning) return;
    if (LanHandoffService.instance.hasActiveDelegate) return;

    final kind = _activeAudioKind();
    if (kind == null) {
      if (_lastAudioKey.isNotEmpty) {
        _lastAudioKey = '';
        _lastAudioPlaying = false;
        LanHandoffService.instance.publishLocalPlayback(null, fromStandbyAudio: true);
      }
      return;
    }

    final (key, playing) = switch (kind) {
      'music' => ('music:${MusicPlayer.instance.current?.id}', MusicPlayer.instance.playing),
      'audiobook' => ('audiobook:${AudiobookPlayer.instance.book?.uuid}:${AudiobookPlayer.instance.chapter}', AudiobookPlayer.instance.playing),
      'radio' => ('radio:${RadioPlayer.instance.current?.id}:${RadioPlayer.instance.liveTrack ?? ''}', RadioPlayer.instance.playing),
      _ => ('', false),
    };

    final now = DateTime.now().millisecondsSinceEpoch;
    final changed = key != _lastAudioKey || playing != _lastAudioPlaying;
    if (!force && !changed && now - _lastAudioPublishMs < 5000) return;

    _lastAudioKey = key;
    _lastAudioPlaying = playing;
    _lastAudioPublishMs = now;
    unawaited(captureActiveAudioPayload().then((payload) {
      if (LanHandoffService.instance.hasActiveDelegate) return;
      LanHandoffService.instance.publishLocalPlayback(payload, fromStandbyAudio: true);
    }));
  }

  /// Captures the active non-video audio session (Music, Audiobook, or Radio), if any.
  static Future<HandoffPayload?> captureActiveAudioPayload() async => switch (_activeAudioKind()) {
        'music' => captureMusicPayload(),
        'audiobook' => captureAudiobookPayload(),
        'radio' => captureRadioPayload(),
        _ => null,
      };

  /// Pauses whichever background audio player is currently active.
  static Future<void> pauseActiveAudio() async {
    switch (_activeAudioKind()) {
      case 'music':
        MusicPlayer.instance.pause();
      case 'audiobook':
        AudiobookPlayer.instance.pause();
      case 'radio':
        await RadioPlayer.instance.pause();
    }
  }

  /// Captures the active [MusicPlayer] queue, track, position, and shuffle state.
  static Future<HandoffPayload?> captureMusicPayload() async {
    final p = MusicPlayer.instance;
    final t = p.current;
    if (t == null) return null;
    final id = LanBubbleSync.instance.identity.value;

    final start = (p.index - 20).clamp(0, p.queue.length);
    final end = (start + 80).clamp(0, p.queue.length);
    final slice = p.queue.sublist(start, end);
    final relIndex = (p.index - start).clamp(0, slice.isEmpty ? 0 : slice.length - 1);

    String? lanStreamPath;
    final localPath = await MusicDownloads.localPathFor(t.id);
    if (localPath != null) {
      final f = File(localPath);
      if (f.existsSync()) {
        lanStreamPath = LanHandoffService.instance.registerLocalFileStream(f);
      }
    }

    return HandoffPayload(
      id: 'music:${t.id}',
      kind: 'music',
      profileId: LanBubbleSync.instance.currentProfileId,
      fromDeviceId: id.deviceId,
      fromDeviceName: id.deviceName,
      title: t.title,
      subtitle: [t.artist, if (t.album.isNotEmpty) t.album].join(' · '),
      positionMs: p.position.value.inMilliseconds,
      durationMs: p.duration.value.inMilliseconds,
      playing: p.playing,
      directStreamUrl: HandoffPayload.sanitizeDirectUrl(t.previewUrl),
      lanStreamPath: lanStreamPath,
      source: {
        'tracks': [for (final x in slice) x.toJson()],
        'index': relIndex,
        'shuffled': p.shuffle,
      },
      sentAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// Captures the active [AudiobookPlayer] book, chapters, chapter index, position, and speed.
  static Future<HandoffPayload?> captureAudiobookPayload() async {
    final p = AudiobookPlayer.instance;
    final b = p.book;
    if (b == null) return null;
    final id = LanBubbleSync.instance.identity.value;
    final ch = p.currentChapter;
    return HandoffPayload(
      id: 'audiobook:${b.uuid}',
      kind: 'audiobook',
      profileId: LanBubbleSync.instance.currentProfileId,
      fromDeviceId: id.deviceId,
      fromDeviceName: id.deviceName,
      title: b.title,
      subtitle: ch == null ? (b.author ?? '') : '${ch.title} · ${p.chapter + 1}/${p.chapters.length}',
      positionMs: p.position.value.inMilliseconds,
      durationMs: p.duration.value.inMilliseconds,
      rate: p.speed,
      playing: p.playing,
      source: {
        'book': b.toJson(),
        'chapters': [for (final c in p.chapters) c.toJson()],
        'chapter': p.chapter,
      },
      sentAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// Captures the active [RadioPlayer] station and nearby queue slice.
  static Future<HandoffPayload?> captureRadioPayload() async {
    final p = RadioPlayer.instance;
    final s = p.current;
    if (s == null) return null;
    final id = LanBubbleSync.instance.identity.value;
    final cur = p.currentIndex;
    final queue = p.queue.isEmpty ? [s] : p.queue;
    final start = cur < 0 ? 0 : (cur - 15).clamp(0, queue.length);
    final end = (start + 40).clamp(0, queue.length);
    final slice = queue.sublist(start, end);

    return HandoffPayload(
      id: 'radio:${s.id}',
      kind: 'radio',
      profileId: LanBubbleSync.instance.currentProfileId,
      fromDeviceId: id.deviceId,
      fromDeviceName: id.deviceName,
      title: s.name,
      subtitle: p.liveTrack ?? (s.genre.isNotEmpty ? s.genre : s.country),
      playing: p.playing,
      directStreamUrl: HandoffPayload.sanitizeDirectUrl(s.streamUrl),
      source: {
        'station': s.toJson(),
        'queue': [for (final q in slice) q.toJson()],
      },
      sentAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  static Future<LanPlaybackPresence?> _applyAudioCommand(LanRemoteCommand cmd) async {
    final kind = _activeAudioKind();
    if (kind == null) return null;

    switch (kind) {
      case 'music':
        final p = MusicPlayer.instance;
        switch (cmd.type) {
          case LanRemoteCommandType.togglePause:
            await p.toggle();
          case LanRemoteCommandType.play:
            if (!p.playing) await p.toggle();
          case LanRemoteCommandType.pause:
            if (p.playing) p.pause();
          case LanRemoteCommandType.seekByMs:
            await p.seek(p.position.value + Duration(milliseconds: (cmd.numValue ?? 0).round()));
          case LanRemoteCommandType.seekToMs:
            await p.seek(Duration(milliseconds: (cmd.numValue ?? 0).round()));
          case LanRemoteCommandType.setSubDelay:
            break;
          case LanRemoteCommandType.setRate:
            await p.partyRate((cmd.numValue ?? 1.0).clamp(0.25, 4.0));
          case LanRemoteCommandType.nextEpisode:
            await p.next();
          case LanRemoteCommandType.previousEpisode:
            await p.previous();
          case LanRemoteCommandType.stop:
            await p.stop();
            return null;
        }
      case 'audiobook':
        final p = AudiobookPlayer.instance;
        switch (cmd.type) {
          case LanRemoteCommandType.togglePause:
            await p.toggle();
          case LanRemoteCommandType.play:
            if (!p.playing) await p.toggle();
          case LanRemoteCommandType.pause:
            p.pause();
          case LanRemoteCommandType.seekByMs:
            await p.skip(((cmd.numValue ?? 0) / 1000).round());
          case LanRemoteCommandType.seekToMs:
            await p.seek(Duration(milliseconds: (cmd.numValue ?? 0).round()));
          case LanRemoteCommandType.setSubDelay:
            break;
          case LanRemoteCommandType.setRate:
            await p.setSpeed((cmd.numValue ?? 1.0).clamp(0.5, 3.0));
          case LanRemoteCommandType.nextEpisode:
            await p.nextChapter();
          case LanRemoteCommandType.previousEpisode:
            await p.previousChapter();
          case LanRemoteCommandType.stop:
            await p.stop();
            return null;
        }
      case 'radio':
        final p = RadioPlayer.instance;
        switch (cmd.type) {
          case LanRemoteCommandType.togglePause:
            await p.toggle();
          case LanRemoteCommandType.play:
            if (!p.playing) await p.toggle();
          case LanRemoteCommandType.pause:
            await p.pause();
          case LanRemoteCommandType.seekByMs:
          case LanRemoteCommandType.seekToMs:
          case LanRemoteCommandType.setSubDelay:
          case LanRemoteCommandType.setRate:
            break;
          case LanRemoteCommandType.nextEpisode:
            await p.next();
          case LanRemoteCommandType.previousEpisode:
            await p.previous();
          case LanRemoteCommandType.stop:
            await p.stop();
            return null;
        }
    }

    final payload = await captureActiveAudioPayload();
    if (payload == null) return null;
    final id = LanBubbleSync.instance.identity.value;
    return LanPlaybackPresence(
      peer: LanPeerInfo(
        deviceId: id.deviceId,
        deviceName: id.deviceName,
        platform: id.platform,
        host: '127.0.0.1',
        port: LanBubbleSync.instance.httpPort,
        bubbleId: LanBubbleSync.instance.config.value.bubbleId,
      ),
      kind: payload.kind,
      title: payload.title,
      subtitle: payload.subtitle,
      positionMs: payload.positionMs,
      durationMs: payload.durationMs,
      playing: payload.playing,
      updatedMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// Dispatches an incoming [HandoffPayload] to the matching VyseTV player.
  static Future<bool> openLanHandoff(HandoffPayload payload) async {
    switch (payload.kind) {
      case 'video':
        await closeActiveFullscreenPlayerIfAny();
        return openPlayerFromLanHandoff(payload);
      case 'live_tv':
        await closeActiveFullscreenPlayerIfAny();
        return _openLiveTvHandoff(payload);
      case 'music':
        return _openMusicHandoff(payload);
      case 'audiobook':
        return _openAudiobookHandoff(payload);
      case 'radio':
        return _openRadioHandoff(payload);
      default:
        await closeActiveFullscreenPlayerIfAny();
        return openPlayerFromLanHandoff(payload);
    }
  }

  static Future<bool> _openLiveTvHandoff(HandoffPayload payload) async {
    final nav = rootNavigatorKey.currentState;
    if (nav == null) return false;
    final src = payload.source;
    final items = <LiveItem>[];
    if (src != null && src['items'] is List) {
      for (final raw in src['items'] as List) {
        if (raw is! Map) continue;
        final url = '${raw['url'] ?? ''}'.trim();
        final title = '${raw['title'] ?? ''}'.trim();
        if (url.isEmpty || title.isEmpty) continue;
        items.add(LiveItem(
          title: title,
          url: url,
          subtitle: raw['subtitle'] as String?,
          logo: raw['logo'] as String?,
          live: raw['live'] != false,
          favoriteKey: raw['favoriteKey'] as String?,
        ));
      }
    }
    if (items.isEmpty && payload.directStreamUrl != null) {
      items.add(LiveItem(
        title: payload.title,
        url: payload.directStreamUrl!,
        subtitle: payload.subtitle.isEmpty ? null : payload.subtitle,
        live: payload.durationMs <= 0,
      ));
    }
    if (items.isEmpty) return false;
    final idx = ((src?['index'] as num?)?.toInt() ?? 0).clamp(0, items.length - 1);
    final initialPos = !items[idx].live && payload.positionMs > 0
        ? Duration(milliseconds: payload.positionMs)
        : null;
    unawaited(
      nav.push(
        PageRouteBuilder<void>(
          transitionDuration: const Duration(milliseconds: 300),
          reverseTransitionDuration: const Duration(milliseconds: 220),
          pageBuilder: (_, _, _) => LiveTvPlayerPage(
            items: items,
            index: idx,
            initialPosition: initialPos,
            startPaused: !payload.playing,
          ),
          transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
        ),
      ),
    );
    return true;
  }

  static Future<bool> _openMusicHandoff(HandoffPayload payload) async {
    final src = payload.source;
    final tracks = <MusicTrack>[];
    if (src != null && src['tracks'] is List) {
      for (final raw in src['tracks'] as List) {
        if (raw is Map) {
          try {
            tracks.add(MusicTrack.fromJson(Map<String, dynamic>.from(raw)));
          } catch (_) {}
        }
      }
    }
    if (tracks.isEmpty) return false;
    final start = ((src?['index'] as num?)?.toInt() ?? 0).clamp(0, tracks.length - 1);
    final shuffled = src?['shuffled'] == true;

    await closeActiveFullscreenPlayerIfAny();
    final at = payload.positionMs > 0 ? Duration(milliseconds: payload.positionMs) : null;
    unawaited(
      MusicPlayer.instance.playQueue(tracks, start: start, shuffled: shuffled, at: at).then((_) async {
        if ((payload.rate - 1.0).abs() > 0.01) {
          await MusicPlayer.instance.partyRate(payload.rate);
        }
        if (!payload.playing) MusicPlayer.instance.pause();
      }),
    );
    showMusicPlayer();
    return true;
  }

  static Future<bool> _openAudiobookHandoff(HandoffPayload payload) async {
    final src = payload.source;
    if (src == null || src['book'] is! Map || src['chapters'] is! List) return false;
    final book = Audiobook.fromJson(Map<String, dynamic>.from(src['book'] as Map));
    final chapters = [
      for (final c in src['chapters'] as List)
        if (c is Map) AudiobookChapter.fromJson(Map<String, dynamic>.from(c)),
    ];
    if (chapters.isEmpty) return false;
    final ch = ((src['chapter'] as num?)?.toInt() ?? 0).clamp(0, chapters.length - 1);
    final at = payload.positionMs > 0 ? Duration(milliseconds: payload.positionMs) : Duration.zero;

    await closeActiveFullscreenPlayerIfAny();
    unawaited(
      AudiobookPlayer.instance.play(book, chapters, chapterIndex: ch, at: at).then((_) async {
        if ((payload.rate - 1.0).abs() > 0.01) {
          await AudiobookPlayer.instance.setSpeed(payload.rate);
        }
        if (!payload.playing) AudiobookPlayer.instance.pause();
      }),
    );

    final nav = rootNavigatorKey.currentState;
    if (nav != null) {
      unawaited(
        nav.push(
          PageRouteBuilder<void>(
            transitionDuration: const Duration(milliseconds: 300),
            reverseTransitionDuration: const Duration(milliseconds: 220),
            pageBuilder: (_, _, _) => const AudiobookPlayerPage(),
            transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
          ),
        ),
      );
    }
    return true;
  }

  static Future<bool> _openRadioHandoff(HandoffPayload payload) async {
    final src = payload.source;
    RadioStation? station;
    if (src != null && src['station'] is Map) {
      station = RadioStation.fromJson(Map<String, dynamic>.from(src['station'] as Map));
    } else if (payload.directStreamUrl != null) {
      station = RadioStation.custom(name: payload.title, streamUrl: payload.directStreamUrl!);
    }
    if (station == null) return false;

    final queue = <RadioStation>[];
    if (src != null && src['queue'] is List) {
      for (final raw in src['queue'] as List) {
        if (raw is Map) {
          queue.add(RadioStation.fromJson(Map<String, dynamic>.from(raw)));
        }
      }
    }

    await closeActiveFullscreenPlayerIfAny();
    unawaited(
      RadioPlayer.instance.play(station, queue: queue.isEmpty ? [station] : queue).then((_) async {
        if (!payload.playing) await RadioPlayer.instance.pause();
      }),
    );
    return true;
  }
}
