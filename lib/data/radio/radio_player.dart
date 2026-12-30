import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/lang.dart';
import '../../models/radio/radio_station.dart';
import '../../mpv/mpv.dart';
import '../playback/audio_focus.dart';
import 'radio_library.dart';
import 'radio_service.dart';

/// Singleton audio player dedicated to live internet radio stations.
///
/// Uses its own audio-only mpv core (`Player.audio(radio: true)`), claims
/// [AudioFocus], stops live network streams cleanly when paused/parked so
/// idle radio doesn't buffer endlessly in the background, and polls ICY
/// `media-title` metadata for the current song title.
class RadioPlayer extends ChangeNotifier {
  RadioPlayer._() {
    _created = this;
    _player.streams.playing.listen((v) {
      if (_parked) return;
      playing = v;
      if (v) {
        if (buffering) buffering = false;
        loading = false;
        error = null;
        _startMetadataPoll();
      } else {
        _metaTimer?.cancel();
      }
      notifyListeners();
    });
    _player.streams.buffering.listen((v) {
      if (_parked) return;
      buffering = v && !playing;
      notifyListeners();
    });
    _player.streams.fileLoaded.listen((_) {
      if (_parked) return;
      if (loading || (playing && buffering)) {
        loading = false;
        if (playing) buffering = false;
        notifyListeners();
      }
    });
    _player.streams.position.listen((p) {
      if (_parked || p <= Duration.zero) return;
      if (loading || (playing && buffering)) {
        loading = false;
        if (playing) buffering = false;
        notifyListeners();
      }
    });
    _player.streams.error.listen((e) {
      if (_parked || current == null) return;
      final msg = e.message.trim();
      error = msg.isEmpty ? tr('Stream interrupted') : msg;
      playing = false;
      loading = false;
      notifyListeners();
    });
  }

  static final instance = RadioPlayer._();
  static RadioPlayer? _created;

  final _player = Player.audio(radio: true);

  RadioStation? current;
  List<RadioStation> queue = const [];
  bool playing = false;
  bool buffering = false;
  bool loading = false;
  String? error;
  String? liveTrack;

  DateTime? sleepAt;
  Timer? _sleepTimer;
  Timer? _metaTimer;

  bool _parked = false;
  int _generation = 0;

  bool get active => current != null;
  bool get busy => (loading || buffering) && !playing;

  /// For tests: [station] on show as playing (or paused), as if it had started, with nothing
  /// sent to the audio engine.
  @visibleForTesting
  void debugShow(RadioStation station, {List<RadioStation>? queue, bool playing = true}) {
    current = station;
    this.queue = queue ?? [station];
    this.playing = playing;
    loading = false;
    buffering = false;
    error = null;
    notifyListeners();
  }
  bool get sleeping => sleepAt != null;

  int get currentIndex {
    final c = current;
    if (c == null) return -1;
    return queue.indexWhere((s) => s.id == c.id);
  }

  bool get hasNext => queue.length > 1;
  bool get hasPrev => queue.length > 1;

  /// Plays [station] and optionally replaces the station-surfing queue with [queue].
  Future<void> play(RadioStation station, {List<RadioStation>? queue}) async {
    final gen = ++_generation;
    _parked = false;
    AudioFocus.claim(this, _park);

    if (queue != null && queue.isNotEmpty) {
      this.queue = List.unmodifiable(
        queue.any((s) => s.id == station.id) ? queue : [station, ...queue],
      );
    } else if (!this.queue.any((s) => s.id == station.id)) {
      this.queue = List.unmodifiable([station, ...this.queue].take(60));
    }

    current = station;
    error = null;
    liveTrack = station.nowPlaying;
    playing = false;
    loading = true;
    buffering = false;
    notifyListeners();

    unawaited(RadioLibrary.recordRecent(station));
    RadioService.instance.registerClick(station);

    try {
      final url = await RadioService.instance.resolvePlayableUrl(station);
      if (gen != _generation) return;
      await _player.open(Media(url), play: true);
      if (gen != _generation) return;
      playing = true;
      buffering = false;
      _pollMetadata();
    } catch (e) {
      if (gen == _generation) {
        playing = false;
        buffering = false;
        error = tr("Couldn't tune {name}", {'name': station.name});
      }
    } finally {
      if (gen == _generation) {
        loading = false;
        notifyListeners();
      }
    }
  }

  /// Toggles live playback: pausing parks & tears down the HTTP stream rather
  /// than buffering endlessly, and resuming reconnects straight to the live edge.
  Future<void> toggle() async {
    final s = current;
    if (s == null) return;
    if (playing || busy) {
      await pause();
    } else {
      await play(s);
    }
  }

  Future<void> pause() async {
    if (current == null) return;
    _park();
  }

  void _park() {
    _parked = true;
    _generation++;
    _metaTimer?.cancel();
    loading = false;
    playing = false;
    buffering = false;
    notifyListeners();
    unawaited(_player.stop().catchError((Object _) {}));
  }

  Future<void> next() async {
    if (queue.isEmpty) return;
    if (queue.length == 1) {
      await play(queue.first);
      return;
    }
    final idx = currentIndex;
    final nextIdx = idx < 0 ? 0 : (idx + 1) % queue.length;
    await play(queue[nextIdx]);
  }

  Future<void> previous() async {
    if (queue.isEmpty) return;
    if (queue.length == 1) {
      await play(queue.first);
      return;
    }
    final idx = currentIndex;
    final prevIdx = idx <= 0 ? queue.length - 1 : idx - 1;
    await play(queue[prevIdx]);
  }

  void setSleep(Duration? after) {
    _sleepTimer?.cancel();
    sleepAt = after == null ? null : DateTime.now().add(after);
    if (after != null) {
      _sleepTimer = Timer(after, () {
        sleepAt = null;
        pause();
      });
    }
    notifyListeners();
  }

  Future<void> stop() async {
    _parked = false;
    _generation++;
    _metaTimer?.cancel();
    _sleepTimer?.cancel();
    sleepAt = null;
    playing = false;
    buffering = false;
    loading = false;
    current = null;
    liveTrack = null;
    error = null;
    notifyListeners();
    try {
      await _player.stop();
    } catch (_) {}
    AudioFocus.release(this);
  }

  void _startMetadataPoll() {
    _metaTimer?.cancel();
    _metaTimer = Timer.periodic(const Duration(seconds: 6), (_) => _pollMetadata());
  }

  Future<void> _pollMetadata() async {
    final c = current;
    if (c == null || _parked || !playing) return;
    try {
      final raw = (await _player.getProperty('media-title'))?.trim() ?? '';
      if (raw.isEmpty || _parked || !identical(current, c)) return;
      // Ignore raw filename/station-name echoes that carry no actual song title.
      final lower = raw.toLowerCase();
      if (lower == c.name.toLowerCase() ||
          lower.startsWith('http://') ||
          lower.startsWith('https://') ||
          lower.endsWith('.mp3') ||
          lower.endsWith('.aac') ||
          lower.endsWith('.m3u8')) {
        return;
      }
      if (raw != liveTrack) {
        liveTrack = raw;
        notifyListeners();
      }
    } catch (_) {}
  }

  /// Stops active radio if a player instance exists (e.g. during profile switch).
  static Future<void> stopIfAny() async => _created?.stop();
}
