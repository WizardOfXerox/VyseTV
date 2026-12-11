import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/subtitles/silero_vad.dart';
import 'package:vyse_tv/data/subtitles/voice_activity.dart' as webrtc;

// Scratch: the app's Dart Silero against whisper.cpp's own, on the same sound.
const scratch = 'C:/Users/Ayman/AppData/Local/Temp/claude/s/424118794269/scratchpad';

Int16List wav(String path) {
  final b = File(path).readAsBytesSync();
  final d = ByteData.sublistView(b);
  var at = 12;
  while (at + 8 < b.length) {
    final id = String.fromCharCodes(b, at, at + 4), size = d.getUint32(at + 4, Endian.little);
    if (id == 'data') {
      final out = Int16List(size ~/ 2);
      for (var i = 0; i < out.length; i++) {
        out[i] = d.getInt16(at + 8 + i * 2, Endian.little);
      }
      return out;
    }
    at += 8 + size;
  }
  throw 'no data';
}

typedef _ProbsC = Int32 Function(Pointer<Utf8>, Pointer<Float>, Int32, Pointer<Float>, Int32);
typedef _ProbsD = int Function(Pointer<Utf8>, Pointer<Float>, int, Pointer<Float>, int);

Float32List native(String model, Float32List pcm) {
  final lib = DynamicLibrary.open('$scratch/wbuild/out/Release/vysetv_whisper.dll');
  final f = lib.lookupFunction<_ProbsC, _ProbsD>('vysetv_vad_probs');
  final p = calloc<Float>(pcm.length), out = calloc<Float>(pcm.length ~/ 512 + 2);
  p.asTypedList(pcm.length).setAll(0, pcm);
  final m = model.toNativeUtf8();
  final n = f(m, p, pcm.length, out, pcm.length ~/ 512 + 2);
  final r = Float32List.fromList(out.asTypedList(n < 0 ? 0 : n));
  calloc.free(p);
  calloc.free(out);
  calloc.free(m);
  return r;
}

void main() {
  for (final version in ['v5.1.2', 'v6.2.0']) {
    test('Dart Silero $version = whisper.cpp Silero', () {
      final model = '$scratch/models/ggml-silero-$version.bin';
      final vad = SileroVad.parse(File(model).readAsBytesSync());
      for (final name in ['tts', 'mix']) {
        final pcm16 = wav('$scratch/films/$name.wav');
        final pcm = Float32List(pcm16.length);
        for (var i = 0; i < pcm.length; i++) {
          pcm[i] = pcm16[i] / 32768;
        }
        final sw = Stopwatch()..start();
        final mine = vad.probabilities(pcm);
        final ms = sw.elapsedMilliseconds;
        final theirs = native(model, pcm);
        var worst = 0.0, agree = 0;
        for (var i = 0; i < mine.length && i < theirs.length; i++) {
          final d = (mine[i] - theirs[i]).abs();
          if (d > worst) worst = d;
          if ((mine[i] >= .5) == (theirs[i] >= .5)) agree++;
        }
        final speech = vad.detectSpeech(pcm16), old = webrtc.detectSpeech(pcm16);
        int share(Uint8List s) => (s.where((x) => x == 1).length * 100 / s.length).round();
        print('$version $name: ${mine.length} windows (native ${theirs.length}) in $ms ms for ${(pcm.length / 16000).toStringAsFixed(1)} s · '
            'worst diff ${worst.toStringAsFixed(4)} · same side of 0.5: $agree/${mine.length} · speech: Silero ${share(speech)}%, WebRTC ${share(old)}%');
        expect(mine.length, theirs.length);
        expect(worst, lessThan(.02));
      }
    });
  }
}
