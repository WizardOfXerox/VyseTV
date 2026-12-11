// Hears stretches of a video's sound for subtitle sync by ear (sound_sync.dart). mpv's listener
// core, an audio-only player of its own that plays nothing out loud, decodes each stretch to a
// file (16 kHz mono, far faster than real time: it doesn't wait for the clock), starting and
// stopping exactly where asked; the voice detector then marks where people speak: Silero
// (silero_vad.dart), or WebRTC's (voice_activity.dart) if Silero's model can't be read.

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show rootBundle;

import '../../mpv/mpv.dart' as pz;
import 'silero_vad.dart';
import 'sound_sync.dart';
import 'voice_activity.dart';
import 'whisper_sync.dart' show WhisperEngine;
import 'word_sync.dart' show HeardWords;

/// Silero's model, read from the app once (null: not to be had, WebRTC's detector instead).
Future<Uint8List?>? _silero;
Future<Uint8List?> sileroModel() => debugSileroModel?.call() ?? (_silero ??= rootBundle
    .load('assets/models/silero/ggml-silero-v6.2.0.bin')
    .then<Uint8List?>((b) => b.buffer.asUint8List(b.offsetInBytes, b.lengthInBytes))
    .catchError((Object _) => null));

/// Tests whose made-up voices only WebRTC's detector takes for speech: `() async => null`.
@visibleForTesting
Future<Uint8List?> Function()? debugSileroModel;

/// Where people speak in [pcm] (16 kHz mono, 16-bit), 10 ms at a time: by Silero when its
/// model [silero] is given and reads, otherwise by WebRTC's detector.
Uint8List speechIn(Int16List pcm, Uint8List? silero) {
  if (silero != null) {
    try {
      return SileroVad.parse(silero).detectSpeech(pcm);
    } catch (_) {}
  }
  return detectSpeech(pcm);
}

/// One for each player, which [stop]s it when its video or subtitles change and when it closes.
class SoundListener {
  pz.Player? _core;
  Future<void> _queue = Future.value();
  int _run = 0;
  Completer<void>? _stopped; // completed by [stop], for the stretch being decoded

  /// Lets go of anything being heard or waiting to be (another video, the player closed, or
  /// nothing more to hear): the stretch being decoded is dropped at once, so it never holds up
  /// the next video's, and the core goes (a new one is made when next needed; one left idle
  /// would keep an iPhone's sound session on after the film).
  void stop() {
    _run++;
    _queue = Future.value();
    _stopped?.complete();
    _stopped = null;
    final core = _core;
    _core = null;
    if (core != null) unawaited(core.dispose().catchError((Object _) {}));
  }

  /// The speech in [length] seconds of [url] (opened with [headers]) from [at] seconds; null
  /// when the sound could not be had (the host refused, no sound track, too slow) or [stop]
  /// came first. With [whisper], the words spoken in it as well. One stretch at a time.
  Future<Heard?> hear(String url, Map<String, String> headers, double at, {double length = 45, WhisperEngine? whisper}) {
    final run = _run;
    final done = Completer<Heard?>();
    _queue = _queue.then((_) async {
      if (run != _run) return done.complete(null);
      try {
        done.complete(await _hear(url, headers, at, length, run, whisper));
      } catch (_) {
        done.complete(null);
      }
    });
    return done.future;
  }

  Future<Heard?> _hear(String url, Map<String, String> headers, double at, double length, int run, WhisperEngine? whisper) async {
    final stopped = (_stopped ??= Completer<void>()).future;
    final core = _core ??= pz.Player.audio(listener: true);
    final dir = Directory('${Directory.systemTemp.path}${Platform.pathSeparator}vyse_sound')..createSync(recursive: true);
    final file = File('${dir.path}${Platform.pathSeparator}${DateTime.now().microsecondsSinceEpoch}.pcm');
    try {
      // to the file, never the speakers: an output that can't be had plays nothing at all
      for (final (name, value) in [
        ('ao', 'pcm'),
        ('ao-pcm-file', file.path),
        ('ao-pcm-waveheader', 'no'),
        ('audio-format', 's16'),
        ('audio-samplerate', '16000'),
        ('audio-channels', 'mono'),
        ('hr-seek', 'yes'),
        ('end', (at + length).toStringAsFixed(3)),
        ('volume', '100'),
        ('mute', 'no'),
        ('vid', 'no'),
        ('sid', 'no'),
      ]) {
        if (run != _run) return null;
        await core.setProperty(name, value);
      }
      if (run != _run) return null;
      final end = core.streams.completed.firstWhere((c) => c);
      await core.open(pz.Media(url, headers: headers, start: Duration(milliseconds: (at * 1000).round())));
      await Future.any([end, stopped]).timeout(const Duration(seconds: 90));
      if (run != _run) return null; // (stopped, the core with it: it may be another video's now)
      await core.stop();
      if (!file.existsSync()) return null;
      final bytes = await file.readAsBytes();
      if (bytes.length < 16000 * 2 * 10) return null; // under ten seconds of sound
      final silero = await sileroModel();
      final speech = await Isolate.run(() {
        final pcm = Int16List(bytes.length ~/ 2);
        final data = ByteData.sublistView(bytes);
        for (var i = 0; i < pcm.length; i++) {
          pcm[i] = data.getInt16(i * 2, Endian.little);
        }
        return speechIn(pcm, silero);
      });
      if (whisper == null || run != _run) return Heard(at, speech);
      final pcm = Float32List(bytes.length ~/ 2);
      final data = ByteData.sublistView(bytes);
      for (var i = 0; i < pcm.length; i++) {
        pcm[i] = data.getInt16(i * 2, Endian.little) / 32768;
      }
      final words = await whisper.hear(pcm, at);
      if (run != _run) return null;
      return Heard(at, speech, words: words == null ? null : HeardWords(at, at + pcm.length / 16000, words.words, language: words.language));
    } on TimeoutException {
      if (run == _run) await core.stop();
      return null;
    } finally {
      try {
        if (file.existsSync()) file.deleteSync();
      } catch (_) {}
    }
  }
}
