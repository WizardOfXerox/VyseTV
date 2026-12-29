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

/// A stretch of the film's sound as decoded: 16 kHz mono from [at] seconds, and roughly where
/// people speak in it (WebRTC's detector: a hundredth of Silero's work).
class Sound {
  const Sound(this.at, this.pcm, this.speech);
  final double at;
  final Int16List pcm;
  final Uint8List speech;

  /// Pieces of [seconds] for Whisper, the one with the most talk first; none for a piece with
  /// hardly any (Whisper makes words up over music and silence).
  List<Sound> pieces({int seconds = 15}) {
    final out = <(double, Sound)>[];
    final n = seconds * 100;
    for (var a = 0; a + n <= speech.length + 100; a += n) {
      final b = a + n > speech.length ? speech.length : a + n;
      if ((b - a) < 800 || b * 160 > pcm.length) continue;
      var talk = 0;
      for (var i = a; i < b; i++) {
        talk += speech[i];
      }
      final share = talk / (b - a);
      if (share >= .2) out.add((share, Sound(at + a / 100, Int16List.sublistView(pcm, a * 160, b * 160), Uint8List.sublistView(speech, a, b))));
    }
    out.sort((x, y) => y.$1.compareTo(x.$1));
    return [for (final (_, s) in out) s];
  }

  /// As Whisper takes it.
  Float32List get samples {
    final out = Float32List(pcm.length);
    for (var i = 0; i < pcm.length; i++) {
      out[i] = pcm[i] / 32768;
    }
    return out;
  }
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
  /// came first. One stretch at a time.
  Future<Heard?> hear(String url, Map<String, String> headers, double at, {double length = 45}) => _next((run) async {
    final bytes = await _decode(url, headers, at, length, run);
    if (bytes == null) return null;
    final silero = await sileroModel();
    final speech = await _voices(bytes, silero);
    return run == _run ? Heard(at, speech) : null;
  });

  /// The same stretch as sound, for the words in it (word_vote.dart).
  Future<Sound?> fetch(String url, Map<String, String> headers, double at, {double length = 30}) => _next((run) async {
    final bytes = await _decode(url, headers, at, length, run);
    if (bytes == null) return null;
    final (pcm, speech) = await _heardIn(bytes);
    return run == _run ? Sound(at, pcm, speech) : null;
  });

  // (functions of their own: a closure made in the methods above would take the listener, which
  // can't be sent, along to the isolate)
  static Future<Uint8List> _voices(Uint8List bytes, Uint8List? silero) => Isolate.run(() => speechIn(_samples(bytes), silero));

  static Future<(Int16List, Uint8List)> _heardIn(Uint8List bytes) => Isolate.run(() {
    final pcm = _samples(bytes);
    return (pcm, detectSpeech(pcm));
  });

  static Int16List _samples(Uint8List bytes) {
    final pcm = Int16List(bytes.length ~/ 2);
    final data = ByteData.sublistView(bytes);
    for (var i = 0; i < pcm.length; i++) {
      pcm[i] = data.getInt16(i * 2, Endian.little);
    }
    return pcm;
  }

  Future<T?> _next<T>(Future<T?> Function(int run) work) {
    final run = _run;
    final done = Completer<T?>();
    _queue = _queue.then((_) async {
      if (run != _run) return done.complete(null);
      try {
        done.complete(await work(run));
      } catch (_) {
        done.complete(null);
      }
    });
    return done.future;
  }

  Future<Uint8List?> _decode(String url, Map<String, String> headers, double at, double length, int run) async {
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
      return bytes;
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
