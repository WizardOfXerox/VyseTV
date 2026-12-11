// Scratch test bed for automatic subtitle sync on real films (not for the repo).
// Part 1 (VYSE_BED=fetch): for each title, a website stream, the app's subtitle files and six
// 45-second stretches of the film's sound (ffmpeg), cached under the scratchpad.
// Part 2 (default): every method on the cached sound, against the file as it is and the file
// moved by known amounts (shifted, other frame rate, a cut), each method's error measured
// against its own answer for the file as it is.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/sources/film_sources/common.dart';
import 'package:vyse_tv/data/sources/film_sources/scrapers.dart';
import 'package:vyse_tv/data/subtitles/auto_sync.dart';
import 'package:vyse_tv/data/subtitles/silero_vad.dart';
import 'package:vyse_tv/data/subtitles/sound_sync.dart';
import 'package:vyse_tv/data/subtitles/subtitles.dart' as sub;
import 'package:vyse_tv/data/subtitles/voice_activity.dart' as webrtc;
import 'package:vyse_tv/data/subtitles/whisper_sync.dart';
import 'package:vyse_tv/data/subtitles/word_sync.dart';
import 'package:vyse_tv/screens/player/subtitle_sync_panel.dart' show parseCues;

const scratch = 'C:/Users/Ayman/AppData/Local/Temp/claude/s/424118794269/scratchpad';
const titles = [
  ('interstellar', 157336, false, null, null),
  ('inception', 27205, false, null, null),
  ('matrix', 603, false, null, null),
  ('breakingbad', 1396, true, 1, 1),
];
const tryOrder = ['vidlink', 'vidup', 'rivestream', '3eyedraven', 'vidbolt', 'vidly', 'purstream', 'fsonline', 'cinejoy', 'vidlux'];

String ffHeaders(Map<String, String> h) => h.entries.where((e) => e.key.toLowerCase() != 'user-agent').map((e) => '${e.key}: ${e.value}\r\n').join();

Future<bool> grab(String url, Map<String, String> h, double at, double length, String out) async {
  final ua = h.entries.firstWhere((e) => e.key.toLowerCase() == 'user-agent', orElse: () => const MapEntry('', 'Mozilla/5.0')).value;
  final r = await Process.run('ffmpeg', [
    '-y', '-v', 'error', '-user_agent', ua, if (ffHeaders(h).isNotEmpty) ...['-headers', ffHeaders(h)],
    '-ss', '$at', '-i', url, '-t', '$length', '-vn', '-ac', '1', '-ar', '16000', '-f', 's16le', out,
  ]).timeout(const Duration(minutes: 3));
  return r.exitCode == 0 && File(out).existsSync() && File(out).lengthSync() > 16000 * 2 * 10;
}

Future<double?> duration(String url, Map<String, String> h) async {
  final ua = h.entries.firstWhere((e) => e.key.toLowerCase() == 'user-agent', orElse: () => const MapEntry('', 'Mozilla/5.0')).value;
  final r = await Process.run('ffprobe', ['-v', 'error', '-user_agent', ua, if (ffHeaders(h).isNotEmpty) ...['-headers', ffHeaders(h)], '-show_entries', 'format=duration', '-of', 'csv=p=0', url]);
  return double.tryParse('${r.stdout}'.trim());
}

Int16List pcmOf(String path) {
  final b = File(path).readAsBytesSync();
  return Int16List.view(b.buffer, b.offsetInBytes, b.length ~/ 2);
}

/// Film time of the file's time [c] by [m].
double filmAt(SyncMap m, double c) {
  var at = c * m.parts.first.$2 + m.parts.first.$3;
  for (final (from, speed, shift) in m.parts) {
    final f = c * speed + shift;
    if (f >= from) at = f;
  }
  return at;
}

void main() {
  final fetch = Platform.environment['VYSE_BED'] == 'fetch';

  test('fetch', () async {
    WhisperRuntime.debugLibrary = '$scratch/wbuild/out/Release/vysetv_whisper.dll';
    final ear = (await WhisperEngine.open('$scratch/models/${WhisperModel.tiny.file}', WhisperModel.tiny))!;
    Future<String> language(String pcmPath) async {
      final pcm = pcmOf(pcmPath);
      final f = Float32List(pcm.length);
      for (var i = 0; i < pcm.length; i++) {
        f[i] = pcm[i] / 32768;
      }
      return (await ear.hear(f, 0))?.language ?? '';
    }

    for (final (name, id, tv, s, e) in titles) {
      final dir = Directory('$scratch/films/$name')..createSync(recursive: true);
      final meta = File('${dir.path}/meta.json');
      if (meta.existsSync()) continue;
      final q = FilmQuery(tmdbId: id, isTv: tv, season: s, episode: e);
      // subtitles the app finds: English, and one other language
      final tracks = await sub.fetchSubtitlesFor(id, tv: tv, season: s, episode: e);
      final subs = <Map<String, String>>[];
      for (final want in ['en', 'es', 'fr', 'ar', 'pt', 'de']) {
        for (final t in tracks.where((t) => t.lang == want && !t.translated).take(want == 'en' ? 3 : 1)) {
          try {
            final text = await sub.fetchSubtitleContent(t);
            if (parseCues(text).length < 100) continue;
            final file = '${dir.path}/${t.lang}_${subs.length}.srt';
            File(file).writeAsStringSync(text);
            subs.add({'lang': t.lang, 'file': file, 'release': t.release, 'provider': t.provider});
          } catch (_) {}
        }
      }
      print('$name: ${tracks.length} subtitles found, kept ${subs.length}');
      if (subs.isEmpty) continue;
      // a stream ffmpeg can read
      FoundStream? stream;
      double? length;
      for (final sid in tryOrder) {
        final src = portedSources.firstWhere((x) => x.id == sid);
        try {
          final found = await src.scraper!(q).timeout(const Duration(seconds: 40));
          for (final f in found.take(2)) {
            final d = await duration(f.url, f.headers).timeout(const Duration(seconds: 40));
            if (d == null || d < 600) continue;
            if (!await grab(f.url, f.headers, d / 3, 30, '${dir.path}/probe.pcm')) continue;
            // (a source may serve a dub: the subtitles here are for the original sound)
            final lang = await language('${dir.path}/probe.pcm');
            print('  $name: ${src.name} (${f.server}) speaks "$lang"');
            if (lang != 'en') continue;
            stream = f;
            length = d;
            print('  $name: stream from ${src.name} (${f.server}), ${(d / 60).round()} min');
            break;
          }
        } catch (err) {
          print('  $name: ${src.name} failed: $err');
        }
        if (stream != null) break;
      }
      if (stream == null || length == null) {
        print('  $name: no stream');
        continue;
      }
      final cues = parseCues(File(subs.first['file']!).readAsStringSync());
      final spots = listenAt(spokenLines([for (final c in cues) (c.start, c.end, c.text)]), length, 0, count: 6);
      final got = <double>[];
      for (final at in spots) {
        if (await grab(stream.url, stream.headers, at, 45, '${dir.path}/spot_${at.round()}.pcm')) got.add(at);
      }
      print('  $name: heard ${got.length} of ${spots.length} stretches');
      meta.writeAsStringSync(jsonEncode({'source': stream.server, 'duration': length, 'spots': got, 'subs': subs}));
    }
    await ear.close();
  }, timeout: const Timeout(Duration(minutes: 60)), skip: !fetch);

  test('evaluate', () async {
    final silero = SileroVad.parse(File('$scratch/models/ggml-silero-v6.2.0.bin').readAsBytesSync());
    WhisperRuntime.debugLibrary = '$scratch/wbuild/out/Release/vysetv_whisper.dll';
    final engines = <String, WhisperEngine>{};
    for (final m in [WhisperModel.tiny, WhisperModel.base]) {
      final e = await WhisperEngine.open('$scratch/models/${m.file}', m);
      if (e != null) engines[m.name] = e;
    }
    print('whisper engines: ${engines.keys}');
    for (final (name, _, _, _, _) in titles) {
      final dir = '$scratch/films/$name';
      if (!File('$dir/meta.json').existsSync()) continue;
      final meta = jsonDecode(File('$dir/meta.json').readAsStringSync()) as Map<String, dynamic>;
      final spots = [for (final s in meta['spots'] as List) (s as num).toDouble()];
      print('\n=== $name (${meta['source']}), ${spots.length} stretches');
      // what each listener hears, once
      final heard = <String, List<Heard>>{'webrtc': [], 'silero': []};
      final words = <String, List<HeardWords>>{};
      for (final at in spots) {
        final pcm = pcmOf('$dir/spot_${at.round()}.pcm');
        heard['webrtc']!.add(Heard(at, webrtc.detectSpeech(pcm)));
        final sw = Stopwatch()..start();
        heard['silero']!.add(Heard(at, silero.detectSpeech(pcm)));
        final sileroMs = sw.elapsedMilliseconds;
        final f = Float32List(pcm.length);
        for (var i = 0; i < pcm.length; i++) {
          f[i] = pcm[i] / 32768;
        }
        final times = <String>['silero ${sileroMs}ms'];
        for (final MapEntry(key: model, value: engine) in engines.entries) {
          sw.reset();
          final w = await engine.hear(f, at);
          times.add('$model ${sw.elapsedMilliseconds}ms ${w?.language ?? '-'} ${w?.words.length ?? 0}w');
          if (w != null) (words[model] ??= []).add(HeardWords(at, at + pcm.length / 16000, w.words, language: w.language));
        }
        print('  ${at.round()}s: ${times.join(' · ')}');
      }
      if (words['Base'] case final b?) print('  base heard e.g.: ${b.first.words.take(14).map((w) => w.text).join(' ')}');

      final english = [
        for (final s in meta['subs'] as List)
          if ((s as Map)['lang'] == 'en') (s['file'] as String, [for (final c in parseCues(File(s['file'] as String).readAsStringSync())) (c.start, c.end, c.text)]),
      ];
      for (final s in meta['subs'] as List) {
        final info = s as Map<String, dynamic>;
        // the bridge: an English file other than this one
        final bridge = english.where((e) => e.$1 != info['file']).firstOrNull?.$2;
        final cues = [for (final c in parseCues(File(info['file'] as String).readAsStringSync())) (c.start, c.end, c.text)];
        print('  -- ${info['lang']} (${info['provider']}: ${(info['release'] as String).length > 50 ? (info['release'] as String).substring(0, 50) : info['release']}), ${cues.length} lines');
        final cutAt = spots.length > 2 ? (spots[spots.length ~/ 2 - 1] + spots[spots.length ~/ 2]) / 2 : 1e9;
        final perturbations = <String, double Function(double)>{
          'as is': (c) => c,
          '+6.4s': (c) => c + 6.4,
          '25fps': (c) => c * 23.976 / 25,
          'cut': (c) => c > cutAt - 20 ? c + 3.5 : c,
        };
        final base = <String, SyncMap?>{};
        for (final MapEntry(key: label, value: p) in perturbations.entries) {
          final moved = [for (final (a, b, t) in cues) (p(a), p(b), t)];
          final results = <String, AutoSyncVerdict>{
            'webrtc': fitToSpeech(heard['webrtc']!, spokenLines(moved)),
            'silero': fitToSpeech(heard['silero']!, spokenLines(moved)),
            for (final MapEntry(key: model, value: w) in words.entries) ...{
              '$model words': fitToWords(w, moved),
              if (bridge != null) '$model bridge': fitThroughBridge(w, bridge, moved),
            },
          };
          final line = <String>[];
          for (final MapEntry(key: method, value: v) in results.entries) {
            if (v.kind != AutoSyncKind.fits) {
              line.add('$method: -');
              continue;
            }
            if (label == 'as is') {
              base[method] = v.map;
              line.add('$method: ${v.map}');
              continue;
            }
            final b = base[method];
            if (b == null) {
              line.add('$method: ${v.map} (no base)');
              continue;
            }
            // over the lines in what was heard: where the moved file's line lands, against
            // where this method put the file's own line
            var worst = 0.0, sum = 0.0, n = 0;
            for (final (a, _, _) in cues) {
              final f = filmAt(b, a);
              if (!spots.any((s) => f >= s && f <= s + 45)) continue;
              final err = (filmAt(v.map!, p(a)) - f).abs();
              worst = worst > err ? worst : err;
              sum += err;
              n++;
            }
            line.add('$method: avg ${(sum / (n == 0 ? 1 : n)).toStringAsFixed(2)}s worst ${worst.toStringAsFixed(2)}s');
          }
          print('    $label: ${line.join(' | ')}');
        }
      }
    }
    for (final e in engines.values) {
      await e.close();
    }
  }, timeout: const Timeout(Duration(minutes: 60)), skip: fetch);
}
