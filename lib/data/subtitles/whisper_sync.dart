// The words spoken in a film, for subtitle sync (word_sync.dart): Whisper (OpenAI, MIT licence)
// through whisper.cpp (MIT), built into the app's native AI library beside the llama runtime
// (android/app/src/main/cpp/vysetv_whisper.cpp). The model is downloaded once, by the person,
// from whisper.cpp's own page (Settings > Subtitles > Timing) and checked against its known
// SHA-256. Everything runs on the device; nothing is sent anywhere.
//
// Where: every device whose build carries the native library: Windows, Linux, Android (64-bit
// with the llama runtime, 32-bit on its own), and the Apple builds. Not LG or Samsung TVs, which
// have no way to hear the film's sound. A TV gets the small model and two of its cores, so the
// film keeps the rest.

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart' as crypto;
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/lang.dart';
import '../../core/platform/apple_tv.dart' show AppleTv;
import '../../core/platform/platform_detector.dart' show PlatformDetector;
import 'word_sync.dart' show SpokenWord;

/// What Whisper heard in a stretch: the language it took the speech for, and the words.
class WhisperHeard {
  const WhisperHeard(this.language, this.words);
  final String language;
  final List<SpokenWord> words;
}

/// A Whisper model the app can use: the multilingual ones, compressed. Tiny as q8_0: a little
/// bigger than q5_1, and a third quicker (its numbers need no unpacking), which a TV needs.
class WhisperModel {
  const WhisperModel._(this.name, this.file, this.bytes, this.sha256, this.aheads, [this.before]);
  final String name;
  final String file;
  final int bytes;
  final String sha256;

  /// whisper.cpp's alignment heads for this size: the words' times by DTW. Whisper's own times
  /// are off by seconds now and then, in the middle of words it heard perfectly.
  final int aheads;

  /// The file earlier versions downloaded for this size: used while it is there.
  final WhisperModel? before;

  String get url => 'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/$file';
  String get size => '${(bytes / 1e6).round()} MB';

  static const tiny = WhisperModel._('Tiny', 'ggml-tiny-q8_0.bin', 43537433, 'c2085835d3f50733e2ff6e4b41ae8a2b8d8110461e18821b09a15c40c42d1cca', 4, _tinyBefore);
  static const _tinyBefore = WhisperModel._('Tiny', 'ggml-tiny-q5_1.bin', 32152673, '818710568da3ca15689e31a743197b520007872ff9576237bda97bd1b469c3d7', 4);
  static const base = WhisperModel._('Base', 'ggml-base-q5_1.bin', 59707625, '422f1ae452ade6f30a004d7e5c6a43195e4433bc370bf23fac9cc591f01a8898', 6);

  /// The one for this device: Base on a computer, Tiny on a phone or a TV.
  static WhisperModel get forDevice => !_tv && (Platform.isWindows || Platform.isLinux || Platform.isMacOS) ? base : tiny;
}

bool get _tv => PlatformDetector.isTV() || AppleTv.isTv;

/// Cores Whisper may use: two on a TV (the film keeps the rest), else up to four (0).
int get whisperThreads => _tv ? 2 : 0;

/// Whether this device can sync by the words spoken: the native library is in this build (LG
/// and Samsung TVs have none: they can't hear the film's sound anyway).
bool get whisperOffered => WhisperRuntime.available;

abstract final class WhisperRuntime {
  /// A library to use instead (tests: the one built beside them).
  static String? debugLibrary;

  static DynamicLibrary open() {
    final own = debugLibrary ?? Platform.environment['VYSE_WHISPER_LIB'];
    if (own != null && own.isNotEmpty) return DynamicLibrary.open(own);
    if (Platform.isWindows) return DynamicLibrary.open('vysetv_llama.dll');
    if (Platform.isAndroid) return DynamicLibrary.open('libvysetv_llama.so');
    if (Platform.isLinux) {
      final bundled = p.join(File(Platform.resolvedExecutable).parent.path, 'lib', 'libvysetv_llama.so');
      return DynamicLibrary.open(File(bundled).existsSync() ? bundled : 'libvysetv_llama.so');
    }
    if (Platform.isMacOS || Platform.isIOS) return DynamicLibrary.process(); // (linked into the app)
    throw UnsupportedError('no Whisper on ${Platform.operatingSystem}');
  }

  static bool? _available;
  static bool get available => _available ??= () {
    try {
      return open().providesSymbol('vysetv_whisper_transcribe');
    } catch (_) {
      return false;
    }
  }();
}

typedef _OpenC = Pointer<Void> Function(Pointer<Utf8>, Int32);
typedef _OpenD = Pointer<Void> Function(Pointer<Utf8>, int);
typedef _CloseC = Void Function(Pointer<Void>);
typedef _CloseD = void Function(Pointer<Void>);
typedef _RunC = Pointer<Utf8> Function(Pointer<Void>, Pointer<Float>, Int32, Pointer<Utf8>, Int32);
typedef _RunD = Pointer<Utf8> Function(Pointer<Void>, Pointer<Float>, int, Pointer<Utf8>, int);
typedef _FreeC = Void Function(Pointer<Utf8>);
typedef _FreeD = void Function(Pointer<Utf8>);

/// A loaded model, in an isolate of its own (a stretch takes a second or more, never on the
/// screen's thread). One stretch at a time; [abort] stops the one under way.
class WhisperEngine {
  WhisperEngine._(this._to, this._handle, this._isolate);
  final SendPort _to;
  final int _handle;
  final Isolate _isolate;
  Future<void> _queue = Future.value();
  bool _closed = false;

  /// Used instead of a loaded model: tests only.
  static WhisperEngine? debugEngine;

  /// [model]'s file at [path] loaded, or null (no library, or the file doesn't load).
  static Future<WhisperEngine?> open(String path, WhisperModel model) async {
    if (!WhisperRuntime.available) return null;
    final from = ReceivePort();
    final isolate = await Isolate.spawn(_worker, (from.sendPort, WhisperRuntime.debugLibrary), debugName: 'whisper');
    final to = await from.first as SendPort;
    final back = ReceivePort();
    to.send(('open', back.sendPort, path, model.aheads));
    final handle = await back.first as int;
    if (handle == 0) {
      isolate.kill();
      return null;
    }
    return WhisperEngine._(to, handle, isolate);
  }

  /// The words in [pcm] (16 kHz mono, -1..1), their times counted from [start] (film
  /// seconds); null when stopped or failed. [language]: a code, or 'auto'.
  Future<WhisperHeard?> hear(Float32List pcm, double start, {String language = 'auto'}) {
    final done = Completer<WhisperHeard?>();
    _queue = _queue.then((_) async {
      if (_closed) return done.complete(null);
      final back = ReceivePort();
      _to.send(('run', back.sendPort, TransferableTypedData.fromList([pcm]), (language, whisperThreads)));
      // (never waits for ever: a worker that died answers nothing)
      final text = await back.first.timeout(const Duration(minutes: 5), onTimeout: () => null) as String?;
      back.close();
      WhisperHeard? heard;
      try {
        heard = text == null ? null : parseWhisper(text, start);
      } catch (_) {}
      done.complete(heard);
    });
    return done.future;
  }

  /// Stops the stretch being heard (its [hear] answers null soon after).
  void abort() {
    if (_closed) return;
    try {
      WhisperRuntime.open().lookupFunction<_CloseC, _CloseD>('vysetv_whisper_abort')(Pointer.fromAddress(_handle));
    } catch (_) {}
  }

  Future<void> close() async {
    if (_closed) return;
    abort();
    _closed = true;
    await _queue;
    final back = ReceivePort();
    _to.send(('close', back.sendPort, '', 0));
    await back.first.timeout(const Duration(seconds: 10), onTimeout: () => null);
    _isolate.kill();
  }
}

/// The library's answer for a stretch starting at [start] film seconds.
@visibleForTesting
WhisperHeard parseWhisper(String json, double start) {
  final m = jsonDecode(json) as Map<String, dynamic>;
  final words = <SpokenWord>[];
  for (final w in (m['words'] as List? ?? const [])) {
    final l = w as List;
    final t0 = (l[0] as num).toDouble(), t1 = (l[1] as num).toDouble(), dtw = (l[2] as num).toDouble();
    // (DTW's time, where there is one, is the word's own, .3 s late on films; t0 is the
    // piece's, now and then seconds off)
    words.add(SpokenWord(start + (dtw >= 0 ? (dtw - .3).clamp(0, double.infinity) : t0), start + t1, l[3] as String, (l[4] as num).toDouble()));
  }
  return WhisperHeard(m['lang'] as String? ?? '', words);
}

void _worker((SendPort, String?) start) {
  final (out, library) = start;
  if (library != null) WhisperRuntime.debugLibrary = library;
  final inbox = ReceivePort();
  out.send(inbox.sendPort);
  final lib = WhisperRuntime.open();
  final open = lib.lookupFunction<_OpenC, _OpenD>('vysetv_whisper_open');
  final close = lib.lookupFunction<_CloseC, _CloseD>('vysetv_whisper_close');
  final run = lib.lookupFunction<_RunC, _RunD>('vysetv_whisper_transcribe');
  final free = lib.lookupFunction<_FreeC, _FreeD>('vysetv_whisper_free');
  var handle = nullptr.cast<Void>();
  inbox.listen((message) {
    // ('open', reply, model path, alignment heads) / ('run', reply, sound, (language, cores)) / ('close', …)
    final (op, reply, payload, extra) = message as (String, SendPort, Object, Object);
    if (op == 'open') {
      final path = (payload as String).toNativeUtf8();
      handle = open(path, extra as int);
      calloc.free(path);
      reply.send(handle.address);
    } else if (op == 'run') {
      final pcm = (payload as TransferableTypedData).materialize().asFloat32List();
      final buffer = calloc<Float>(pcm.length);
      buffer.asTypedList(pcm.length).setAll(0, pcm);
      final (language, threads) = extra as (String, int);
      final lang = language.toNativeUtf8();
      final answer = handle == nullptr ? nullptr.cast<Utf8>() : run(handle, buffer, pcm.length, lang, threads);
      calloc.free(buffer);
      calloc.free(lang);
      if (answer == nullptr) {
        reply.send(null);
      } else {
        // (Whisper's pieces are bytes: one can end part way through a character, in Chinese or
        // Japanese say, and a strict decoding would throw here, and the stretch never answer)
        final bytes = answer.cast<Uint8>().asTypedList(answer.length);
        String? text;
        try {
          text = utf8.decode(bytes, allowMalformed: true);
        } catch (_) {}
        free(answer);
        reply.send(text);
      }
    } else {
      if (handle != nullptr) close(handle);
      handle = nullptr.cast<Void>();
      reply.send(true);
      inbox.close();
    }
  });
}

/// The model on this device: where it is, and getting it (Settings > Subtitles > Timing).
class WhisperModels {
  WhisperModels._();
  static final instance = WhisperModels._();

  /// 0..1 while downloading; null otherwise.
  final progress = ValueNotifier<double?>(null);

  /// The last thing to say about it ("Downloading 12 / 60 MB", "Couldn't download: …").
  final status = ValueNotifier<String?>(null);

  /// The model's file once it's here and whole.
  final ready = ValueNotifier<String?>(null);

  @visibleForTesting
  Directory? debugDirectory;
  http.Client? _client;

  Future<File> _file(WhisperModel m) async {
    final base = debugDirectory ?? await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, 'whisper_models'));
    await dir.create(recursive: true);
    return File(p.join(dir.path, m.file));
  }

  /// Looks for [m] (this device's, by default) on disk.
  Future<String?> find([WhisperModel? m]) async {
    String? here;
    for (WhisperModel? model = m ?? WhisperModel.forDevice; model != null && here == null; model = model.before) {
      final f = await _file(model);
      if (await f.exists() && await f.length() == model.bytes) here = f.path;
    }
    return ready.value = here;
  }

  /// Downloads [m] (this device's, by default) from whisper.cpp's page, checks it, keeps it.
  /// True once it is here.
  Future<bool> download([WhisperModel? m]) async {
    final model = m ?? WhisperModel.forDevice;
    if (progress.value != null) return false;
    if (await find(model) != null) return true;
    final target = await _file(model);
    final part = File('${target.path}.part');
    final client = _client = http.Client();
    progress.value = 0;
    status.value = tr('Connecting…');
    try {
      final res = await client.send(http.Request('GET', Uri.parse(model.url))).timeout(const Duration(seconds: 25));
      if (res.statusCode != 200) throw HttpException('the server said ${res.statusCode}');
      final sink = part.openWrite();
      final digest = _DigestSink();
      final hash = crypto.sha256.startChunkedConversion(digest);
      var got = 0;
      try {
        // (a line that went quiet ends it: someone may be waiting on it with nothing else to press)
        await for (final chunk in res.stream.timeout(const Duration(seconds: 30))) {
          sink.add(chunk);
          hash.add(chunk);
          got += chunk.length;
          progress.value = (got / model.bytes).clamp(0, 1);
          status.value = tr('Downloading {done} / {size}', {'done': (got / 1e6).round(), 'size': model.size});
        }
      } finally {
        await sink.close();
        hash.close();
      }
      if ('${digest.value}' != model.sha256) throw FormatException(tr('the file arrived damaged'));
      if (await target.exists()) await target.delete();
      await part.rename(target.path);
      ready.value = target.path;
      status.value = null;
      return true;
    } catch (e) {
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {}
      status.value = _client == null ? null : tr("Couldn't download it: {why}", {'why': e is HttpException ? e.message : e is FormatException ? e.message : tr('no connection')});
      return false;
    } finally {
      client.close();
      _client = null;
      progress.value = null;
    }
  }

  void cancel() {
    final c = _client;
    _client = null;
    c?.close();
  }

  Future<void> delete([WhisperModel? m]) async {
    for (WhisperModel? model = m ?? WhisperModel.forDevice; model != null; model = model.before) {
      final f = await _file(model);
      if (await f.exists()) await f.delete();
    }
    ready.value = null;
  }
}

class _DigestSink implements Sink<crypto.Digest> {
  crypto.Digest? value;
  @override
  void add(crypto.Digest data) => value = data;
  @override
  void close() {}
}
