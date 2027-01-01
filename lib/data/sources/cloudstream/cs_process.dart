// The CloudStream engine as a program of its own beside VyseTV, on a computer: Java, with the
// engine's own files, spoken to over its input and output. What an extension does wrong ends that
// program, never VyseTV.
//
// An extension can do what a program of yours can do: Java offers no wall around it that would
// hold. What it isn't given is anything of VyseTV's: none of the app's environment or keys, and a
// folder of its own to call home.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'cs_engine.dart';

class CsProcess implements CsTransport {
  CsProcess._(this._process, {required bool detached}) {
    final out = Completer<void>();
    _process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(_lines.add, onError: (Object _) {}, onDone: () {
          if (!out.isCompleted) out.complete();
        });
    _process.stderr.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter()).listen((l) {
      _said.add(l.length > 400 ? l.substring(0, 400) : l);
      if (_said.length > 40) _said.removeAt(0);
    }, onError: (Object _) {});
    unawaited(_process.stdin.done.catchError((Object _) {}));
    unawaited(() async {
      int? code;
      if (detached) {
        await out.future;
      } else {
        code = await _process.exitCode;
        // (its last answers may still be on their way)
        await out.future.timeout(const Duration(seconds: 2), onTimeout: () {});
      }
      _ended.complete('${code == null ? 'it ended' : 'it ended with code $code'}${_said.isEmpty ? '' : '\n${_said.join('\n')}'}');
      await _lines.close();
    }());
  }

  final Process _process;
  final _lines = StreamController<String>();
  final _ended = Completer<String>();
  final _said = <String>[];
  Future<void>? _closing;

  int get pid => _process.pid;

  /// The most memory its own things may take, in MB.
  static const memory = 512;

  static const mainClass = 'dev.akash.cs3engine.jvm.MainKt';

  /// Starts the engine in [home] (its `runtime` and `lib`), with [data] as its folder.
  static Future<CsProcess> start(Directory home, Directory data, {int memoryMb = memory}) async {
    final s = Platform.pathSeparator;
    final tmp = Directory('${data.path}${s}tmp')..createSync(recursive: true);
    // On Linux it is no child of the app's: while Dart waits for a child it collects every other
    // one that ends too, and a library in the player that runs a helper then waits for ever.
    final detached = Platform.isLinux;
    final p = await Process.start(
      '${home.path}${s}runtime${s}bin${s}java${Platform.isWindows ? '.exe' : ''}',
      [
        '-XX:+UseSerialGC', '-XX:-ShrinkHeapInSteps', '-Xms48m', '-Xmx${memoryMb}m',
        '-XX:-CreateCoredumpOnCrash', '-XX:ErrorFile=${tmp.path}${s}crash.log',
        '-Dfile.encoding=UTF-8',
        '-Duser.home=${data.path}', '-Djava.io.tmpdir=${tmp.path}',
        '-cp', '${home.path}${s}lib$s*',
        mainClass, '--stdio', data.path,
      ],
      workingDirectory: data.path,
      environment: _environment(data.path, tmp.path),
      includeParentEnvironment: false,
      mode: detached ? ProcessStartMode.detachedWithStdio : ProcessStartMode.normal,
    );
    return CsProcess._(p, detached: detached);
  }

  /// What the system itself needs, and nothing of VyseTV's or yours.
  static Map<String, String> _environment(String home, String tmp) {
    final e = Platform.environment;
    return {
      for (final k in Platform.isWindows ? const ['SystemRoot', 'SystemDrive', 'windir', 'NUMBER_OF_PROCESSORS'] : const ['LANG', 'LC_ALL', 'TZ'])
        k: ?e[k],
      if (Platform.isWindows) ...{'TEMP': tmp, 'TMP': tmp, 'USERPROFILE': home} else ...{'HOME': home, 'TMPDIR': tmp},
    };
  }

  @override
  Stream<String> get lines => _lines.stream;

  @override
  Future<String> get ended => _ended.future;

  @override
  void send(String line) => _process.stdin.write('$line\n');

  /// Its input closed, the engine ends by itself; one that doesn't is ended. (VyseTV closing, or
  /// crashing, closes it too.)
  @override
  Future<void> close() => _closing ??= () async {
    try {
      await _process.stdin.close();
    } catch (_) {}
    await _ended.future.timeout(const Duration(seconds: 2), onTimeout: () {
      _process.kill(ProcessSignal.sigkill);
      return _ended.future.timeout(const Duration(seconds: 3), onTimeout: () => '');
    });
  }();
}
