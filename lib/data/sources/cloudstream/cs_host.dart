// The one CloudStream engine this device runs (or borrows): started the first time an extension is
// needed, asleep again when nothing has asked for a while, started anew after a crash (but not for
// ever). Nothing here runs until the engine is turned on in Settings › Sources › Addons.

import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../../core/lang.dart';
import '../../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../../core/platform/tizen_tv.dart' show LinuxTv;
import '../../net.dart' show EncryptedDns;
import '../plugins/js_plugins.dart' show PluginLog;
import 'cs_engine.dart';
import 'cs_web.dart';

/// Starts an engine: a Java process, the one inside the app, or another device's.
typedef CsStart = Future<CsTransport> Function();

/// A site of an extension: what it is asked by.
@immutable
class CsProvider {
  const CsProvider({required this.name, required this.path, this.mainUrl = '', this.lang = '', this.types = const [], this.sections = const [], this.oneByOne = false});
  final String name, path, mainUrl, lang;

  /// CloudStream's kinds of title.
  final List<String> types;

  /// The rows of its main page ('': its only one, which has no name), and whether it wants them
  /// asked for one after another.
  final List<String> sections;
  final bool oneByOne;
  bool get adult => types.contains('NSFW');

  static CsProvider? of(Object? j, String path) {
    if (j is! Map || j['name'] is! String) return null;
    List<String> l(Object? v) => [for (final x in v is List ? v : const []) '$x'];
    final rows = l(j['sections']);
    return CsProvider(
      name: j['name'] as String,
      path: path,
      mainUrl: '${j['mainUrl'] ?? ''}',
      lang: '${j['lang'] ?? ''}',
      types: l(j['types']),
      // (the engine tells no row without a name: a page of only that one looks like none)
      sections: j['hasMainPage'] != true ? const [] : rows.isEmpty ? const [''] : rows,
      oneByOne: j['sequentialMainPage'] == true,
    );
  }
}

/// An extension the engine has open.
@immutable
class CsLoaded {
  const CsLoaded({required this.providers, this.hasSettings = false, this.notes = const []});
  final List<CsProvider> providers;

  /// It has a settings screen of its own, which VyseTV can't show yet.
  final bool hasSettings;
  final List<String> notes;
}

/// So many at once; the rest wait their turn.
class CsTurns {
  CsTurns(this.places);
  final int places;
  var _in = 0;
  final _waiting = Queue<Completer<void>>();

  Future<T> run<T>(Future<T> Function() work) async {
    if (_in < places) {
      _in++;
    } else {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    }
    try {
      return await work();
    } finally {
      if (_waiting.isNotEmpty) {
        _waiting.removeFirst().complete();
      } else {
        _in--;
      }
    }
  }
}

abstract final class CsHost {
  /// How this device gets an engine; null while there is none (not turned on, not downloaded, or a
  /// device that can't have one). Set by cs_setup.dart.
  static CsStart? start;

  /// The engine is another device's (cs_lend.dart): nothing of an extension is on this one.
  static bool borrowed = false;

  /// There is an engine to ask.
  static bool get ready => start != null;

  /// What the engine is told as it starts (its repositories).
  static Future<List<Map<String, Object?>>> Function() repositories = () async => const [];

  /// Set by the app where it can open pages (cs_browser.dart); without it an extension that needs
  /// one fails, and the log says so.
  static CsWeb? web;

  static bool get _tv => PlatformDetector.isTV() || LinuxTv.isTv;

  /// Extensions opened at once: opening one may mean converting it, the heaviest thing there is.
  static final _opening = CsTurns(_tv ? 1 : math.max(1, math.min(3, Platform.numberOfProcessors ~/ 4)));

  static CsEngine? _engine;
  static Future<CsEngine>? _starting;
  static CsWebLink? _webLink;
  static final _open = <String, Future<CsLoaded>>{};
  static Timer? _quiet;

  /// How long the engine stays after the last thing it was asked.
  @visibleForTesting
  static Duration quietAfter = _tv ? const Duration(seconds: 90) : const Duration(minutes: 10);

  /// The engine's crashes of late, for the limit: [_mostCrashes] within [_crashSpan], then it rests.
  static final _crashes = <DateTime>[];
  static const _mostCrashes = 3;
  static const _crashSpan = Duration(minutes: 10);

  /// Extensions at work when the engine crashed, and how often: one there twice sits out until the
  /// app starts again.
  static final _suspects = <String, int>{};
  static final _working = <String, int>{};

  /// The last engine ended on purpose: what it left unanswered is nobody's crash.
  static CsEngine? _meant;

  /// Links as they are found, by the word their search was asked with.
  static final _told = <String, void Function(Map<String, Object?> found)>{};
  static var _tellCount = 0;

  /// It runs now (Settings shows it).
  static final running = ValueNotifier<bool>(false);

  @visibleForTesting
  static Future<void> debugReset() async {
    start = null;
    borrowed = false;
    web = null;
    await stop();
    _crashes.clear();
    _suspects.clear();
    _working.clear();
    _told.clear();
    repositories = () async => const [];
  }

  static void log(String who, String what) => PluginLog.add(who, [what]);

  /// The running engine, started when it isn't. Throws a [CsError] fit to show.
  static Future<CsEngine> engine() {
    final now = _engine;
    if (now != null && now.running) {
      touch();
      _tellDns(now);
      return Future.value(now);
    }
    return _starting ??= _start().whenComplete(() => _starting = null);
  }

  static Future<CsEngine> _start() async {
    final how = start;
    if (how == null) throw CsError('EngineStopped', tr('CloudStream support is not turned on.'));
    _crashes.removeWhere((t) => DateTime.now().difference(t) > _crashSpan);
    if (_crashes.length >= _mostCrashes) {
      throw CsError('EngineStopped', tr('The CloudStream engine stopped several times, so it rests for a few minutes.'));
    }
    final CsEngine e;
    try {
      e = CsEngine(await how());
    } catch (x) {
      _crashes.add(DateTime.now());
      log('CloudStream', 'the engine did not start: $x');
      rethrow;
    }
    try {
      await e.ask('hello', const {}, const Duration(seconds: 30)).result;
      // (told before the first extension opens; one that fails is no reason to have no engine)
      Future<void> tell(String method, Map<String, Object?> params) async {
        try {
          await e.ask(method, params, const Duration(seconds: 10)).result;
        } catch (x) {
          log('CloudStream', '$method: $x');
        }
      }

      // Extensions' own windows can't be shown yet: they stay out of sight.
      await tell('showWindows', const {'on': false});
      await tell('setLanguage', {'language': Lang.code.value.replaceAll('_', '-')});
      await tell('setRepositories', {'repositories': await repositories()});
      _dns = null;
      _tellDns(e);
      if (web case final w?) {
        await tell('setClearances', w.clearances());
        _webLink = CsWebLink(e, w);
      }
    } catch (x) {
      unawaited(e.close());
      _crashes.add(DateTime.now());
      log('CloudStream', 'the engine did not answer: $x');
      rethrow;
    }
    if (start == null) {
      // (turned off meanwhile)
      unawaited(e.close());
      throw CsError('EngineStopped', tr('CloudStream support is not turned on.'));
    }
    e.events.listen((v) => _onEvent(e, v));
    unawaited(e.ended.then((why) => _onEnd(e, why)));
    _open.clear();
    _engine = e;
    running.value = true;
    touch();
    return e;
  }

  /// The server of Settings > Encrypted DNS the engine was last told of; '' for none.
  static String? _dns;

  /// Extensions' sites are looked up the way the rest of VyseTV's are.
  static void _tellDns(CsEngine e) {
    final now = '${EncryptedDns.server ?? ''}';
    if (now == (_dns ?? '')) return;
    _dns = now;
    e.ask('setDns', {'on': now.isNotEmpty}, const Duration(seconds: 10));
  }

  static Future<void> _lookUp(CsEngine e, Object? rid, String host) async {
    String? address;
    try {
      address = (await EncryptedDns.lookup(host, type: InternetAddressType.IPv4)).firstOrNull?.address;
    } catch (_) {}
    e.ask('dnsReply', {'rid': rid, 'address': ?address}, const Duration(seconds: 10));
  }

  static void _onEvent(CsEngine e, Map<String, Object?> v) {
    switch (v['event']) {
      case 'dnsRequest' when v['host'] is String:
        unawaited(_lookUp(e, v['rid'], v['host'] as String));
      case 'linkFound':
        _told[v['tell']]?.call(v);
      case 'outOfMemory':
        log('CloudStream', 'the engine ran out of memory');
        unawaited(_renew(e));
      case 'webRequest' when _webLink == null:
        // (nobody can open a page here: the extension is told so at once)
        e.ask('webReply', {'rid': v['rid']});
        log('CloudStream', '${Uri.tryParse('${v['url']}')?.host ?? 'a site'} needs a web browser, which this device does not have here');
    }
  }

  static void _onEnd(CsEngine e, String why) {
    if (_engine != e) return;
    _engine = null;
    _webLink?.close();
    _webLink = null;
    _open.clear();
    running.value = false;
    _quiet?.cancel();
    _crashes.add(DateTime.now());
    log('CloudStream', 'the engine stopped: ${why.length > 600 ? why.substring(why.length - 600) : why}');
  }

  /// An engine out of memory answers what it can and makes way for a fresh one.
  static Future<void> _renew(CsEngine e) async {
    if (_engine != e) return;
    _let(e);
    for (var i = 0; i < 20 && e.busy > 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    await e.close();
  }

  static void _let(CsEngine e) {
    _meant = e;
    _engine = null;
    _webLink?.close();
    _webLink = null;
    _open.clear();
    running.value = false;
    _quiet?.cancel();
  }

  /// Something still uses the engine (a question, a film played through it).
  static void touch() {
    _quiet?.cancel();
    _quiet = Timer(quietAfter, () {
      final e = _engine;
      if (e == null) return;
      if (e.busy > 0 || _working.isNotEmpty) return touch();
      unawaited(stop());
    });
  }

  /// Ends the engine; the next question starts it again.
  static Future<void> stop() async {
    _quiet?.cancel();
    final e = _engine;
    if (e == null) return;
    _let(e);
    await e.close();
  }

  /// Extension [path] opened (once; the engine keeps it). Throws a [CsError].
  static Future<CsLoaded> open(String path, {String name = '', String url = ''}) async {
    if ((_suspects[path] ?? 0) >= 2) throw const CsError('Skipped', 'the engine stopped twice while it was at work');
    final e = await engine();
    return _open[path] ??= () async {
      try {
        final r = await _opening.run(() => _at(e, path, () => e.ask('loadPlugin', {'path': path, if (url.isNotEmpty) 'url': url}, const Duration(minutes: 3)).result));
        final m = r is Map ? r : const {};
        return CsLoaded(
          providers: [for (final p in m['providers'] is List ? m['providers'] as List : const []) ?CsProvider.of(p, path)],
          hasSettings: m['hasSettings'] == true,
          notes: [for (final n in m['notes'] is List ? m['notes'] as List : const []) '$n'],
        );
      } catch (_) {
        unawaited(_open.remove(path)?.then<void>((_) {}, onError: (Object _) {}));
        rethrow;
      }
    }();
  }

  /// [path] is gone from this device, or has a newer version.
  static Future<void> forget(String path) async {
    if (_open.remove(path) == null) return;
    final e = _engine;
    if (e == null) return;
    try {
      await e.ask('unloadPlugin', {'path': path}, const Duration(seconds: 20)).result;
    } catch (_) {}
  }

  /// Provider [p] asked [method]. [stop]: nobody waits any more.
  static Future<Map<String, Object?>> ask(CsProvider p, String method, Map<String, Object?> params, {required Duration limit, Future<void>? stop}) async {
    final e = await engine();
    final call = e.ask(method, {'provider': p.name, 'plugin': p.path, ...params}, limit);
    unawaited(stop?.then((_) => call.cancel()));
    final r = await _at(e, p.path, () => call.result);
    return r is Map ? r.cast<String, Object?>() : const {};
  }

  /// [p]'s links for [data], each told to [onFound] as it is found ({link: …} or {subtitle: …});
  /// the answer has them all. [stop]: it answers at once with what it has.
  static Future<Map<String, Object?>> links(CsProvider p, String data, {required void Function(Map<String, Object?> found) onFound, Future<void>? stop}) async {
    final e = await engine();
    final tell = 'v${++_tellCount}';
    _told[tell] = onFound;
    unawaited(stop?.then((_) {
      if (_told.containsKey(tell)) e.ask('stopLinks', {'tell': tell}, const Duration(seconds: 10));
    }));
    try {
      final r = await _at(
        e,
        p.path,
        () => e.ask('loadLinks', {'provider': p.name, 'plugin': p.path, 'data': data, 'tell': tell}, const Duration(seconds: 150)).result,
      );
      return r is Map ? r.cast<String, Object?>() : const {};
    } finally {
      _told.remove(tell);
    }
  }

  static Future<T> _at<T>(CsEngine e, String path, Future<T> Function() work) async {
    _working[path] = (_working[path] ?? 0) + 1;
    touch();
    try {
      return await work();
    } on CsError catch (x) {
      if (x.stopped && !identical(e, _meant)) _suspects[path] = (_suspects[path] ?? 0) + 1;
      rethrow;
    } finally {
      final n = (_working[path] ?? 1) - 1;
      n <= 0 ? _working.remove(path) : _working[path] = n;
      touch();
    }
  }
}
