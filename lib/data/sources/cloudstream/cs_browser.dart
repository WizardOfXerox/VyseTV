// The pages CloudStream extensions need: opened in the device's own browser (packages/vyse_browser),
// out of sight, one short job at a time, and closed right after.
//
// A site that checks its visitors is opened in such a page first: most checks let a real browser
// through by themselves. One that wants a person gets none: that source fails, and nothing is ever
// put before whoever is watching. Nothing here clicks, types or answers for them either, the page
// goes by the browser's own name, and no service is asked. What a site gives the browser (its pass,
// a cookie) is what the engine's own requests to that site carry.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:vyse_browser/vyse_browser.dart';

import '../../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../../core/platform/tizen_tv.dart' show LinuxTv;
import 'cs_host.dart';
import 'cs_web.dart';

/// A cookie of a site's check.
@immutable
class CsCookie {
  const CsCookie(this.name, this.value, {this.expires, this.secure = false});
  final String name, value;
  final DateTime? expires;
  final bool secure;
  bool get over => expires != null && expires!.isBefore(DateTime.now());
}

/// What a page shows: its title, where it is, whether it has loaded and whether a check runs.
typedef CsLook = ({String title, String href, bool ready, bool checking});

/// One page, never shown. The real one is [CsBrowserPage]; tests have
/// their own.
abstract interface class CsPage {
  Future<void> load(String url, {Map<String, String> headers = const {}});
  Future<CsLook?> look();
  Future<List<CsCookie>> cookies(String url);
  Future<String> get userAgent;
  Future<({int status, String url, Map<String, String> headers, String body})> send(String url, {String method, Map<String, String> headers, String? body});

  /// The requests it makes, until it closes (or its browser ends).
  Stream<({String url, String? method})> requests();
  Future<String> run(String script);
  Future<void> close();
}

class CsBrowserPage implements CsPage {
  CsBrowserPage(this.browser);
  final VyseBrowser browser;

  static Future<CsPage> open() async => CsBrowserPage(await VyseBrowser.create());

  @override
  Future<void> load(String url, {Map<String, String> headers = const {}}) => browser.load(url, headers: headers);

  /// Only what any page may know of itself; a check's own parts are never looked for.
  @override
  Future<CsLook?> look() async {
    try {
      final l = jsonDecode(await browser.evaluate(
        "(function(){return [document.title, location.href, document.readyState, typeof window._cf_chl_opt !== 'undefined' || typeof window.gokuProps !== 'undefined'];})()",
        timeout: const Duration(seconds: 4),
      ));
      if (l is! List || l.length != 4) return null;
      final title = '${l[0]}';
      return (title: title, href: '${l[1]}', ready: l[2] != 'loading', checking: l[3] == true || CsBrowser.checkTitle(title));
    } catch (_) {
      return null; // (between two pages)
    }
  }

  @override
  Future<List<CsCookie>> cookies(String url) async => [for (final c in await browser.cookies(url)) CsCookie(c.name, c.value, expires: c.expires, secure: c.secure)];

  @override
  Future<String> get userAgent => browser.userAgent;

  @override
  Future<({int status, String url, Map<String, String> headers, String body})> send(String url, {String method = 'GET', Map<String, String> headers = const {}, String? body}) async {
    final r = await browser.fetchInPage(InPageRequest(url, method: method, headers: headers, body: body));
    return (status: r.status, url: '${r.url}', headers: r.headers, body: r.body);
  }

  @override
  Stream<({String url, String? method})> requests() async* {
    await browser.setCapture(true);
    await for (final e in browser.events) {
      if (e is RendererGone) return;
      if (e is CapturedRequest) yield (url: '${e.url}', method: e.method);
    }
  }

  @override
  Future<String> run(String script) => browser.evaluate(script);

  @override
  Future<void> close() => browser.dispose();
}

class CsBrowser implements CsWeb {
  CsBrowser({this.open = CsBrowserPage.open, this.kept, this.patience = const Duration(seconds: 15), this.every = const Duration(milliseconds: 600)});

  final Future<CsPage> Function() open;

  /// Where the passes are kept between starts; null: nowhere.
  final Future<File> Function()? kept;

  /// How long a check may take to let the browser through by itself.
  final Duration patience, every;

  /// The devices with a browser VyseTV can open a page in. (On Linux it may still lack WebKitGTK:
  /// the first page says so.)
  static bool get supported =>
      !kIsWeb && !LinuxTv.isTv && (Platform.isWindows || Platform.isAndroid || Platform.isMacOS || Platform.isLinux || (Platform.isIOS && !PlatformDetector.isTV()));

  final _sites = <String, _Pass>{};
  final _moves = <String, String>{};
  final _changed = StreamController<void>.broadcast();
  final _solving = <String, Future<bool>>{};

  /// Sites whose check didn't go through of late: not tried again at once for every request.
  final _refused = <String, DateTime>{};
  final _pages = CsTurns(PlatformDetector.isTV() ? 1 : 2);

  @override
  Stream<void> get changed => _changed.stream;

  static final _checkTitles = RegExp(r'^(just a moment|un momento|un instant|einen moment|attention required|ddos-guard|verification\.\.\.|making sure you|checking your browser|vercel security checkpoint)', caseSensitive: false);
  static bool checkTitle(String title) => _checkTitles.hasMatch(title.trim());

  static final _blockTitles = RegExp(r'(sorry, you have been blocked|access denied|attention required! \| cloudflare)', caseSensitive: false);

  /// The cookies a check leaves. A site's others (a sign-in's) stay in the browser.
  static bool checkCookie(String n) =>
      n == 'cf_clearance' || n == '_cfuvid' || n.startsWith('__cf') || n.startsWith('cf_chl') || n.startsWith('__ddg') || n == 'aws-waf-token' || n == '_vcrcs' || n.contains('anubis-auth') || n.startsWith('ha-waf-');

  /// Names many sites share an ending of: each is a site of its own under them.
  static const _shared = {
    'github.io', 'gitlab.io', 'pages.dev', 'workers.dev', 'vercel.app', 'netlify.app', 'web.app', 'firebaseapp.com', 'herokuapp.com', 'onrender.com', 'fly.dev', 'blogspot.com', 'wordpress.com', 'glitch.me', 'surge.sh', 'deno.dev', 'r2.dev',
  };

  /// The site a host belongs to: example.co.uk of www.example.co.uk.
  static String siteOf(String host) {
    host = host.toLowerCase();
    if (host.contains(':') || RegExp(r'^[\d.]+$').hasMatch(host)) return host;
    final p = host.split('.');
    if (p.length <= 2) return host;
    final two = p.sublist(p.length - 2).join('.');
    final wide = _shared.contains(two) || (p.last.length == 2 && const {'co', 'com', 'net', 'org', 'gov', 'edu', 'ac', 'gob', 'nom', 'or', 'ne', 'go', 'in'}.contains(p[p.length - 2]));
    return wide ? p.sublist(p.length - 3).join('.') : two;
  }

  static String _site(String url) => siteOf(Uri.tryParse(url)?.host ?? '');

  // ── what is kept ──

  Future<void> load() async {
    try {
      final f = await kept?.call();
      if (f == null || !f.existsSync()) return;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map) return;
      for (final e in (j['sites'] is Map ? j['sites'] as Map : const {}).entries) {
        final p = _Pass.of(e.value);
        if (p != null && (p.live.isNotEmpty || p.browserOnly)) _sites['${e.key}'] = p;
      }
      for (final e in (j['moves'] is Map ? j['moves'] as Map : const {}).entries) {
        _moves['${e.key}'] = '${e.value}';
      }
    } catch (_) {
      // (unreadable: the sites check again)
    }
  }

  Future<void> _tell() async {
    if (!_changed.isClosed) _changed.add(null);
    try {
      final f = await kept?.call();
      if (f == null) return;
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode({'sites': {for (final e in _sites.entries) e.key: e.value.toJson()}, 'moves': _moves}));
    } catch (_) {}
  }

  @override
  Map<String, Object?> clearances() => {
    'sites': [
      for (final e in _sites.entries)
        if (e.value.live.isNotEmpty || e.value.browserOnly) {'site': e.key, ...e.value.answer(), if (e.value.browserOnly) 'browserOnly': true},
    ],
    'moves': _moves,
  };

  @override
  void browserOnly(String url) {
    final s = _site(url);
    if (s.isEmpty) return;
    _sites[s] = (_sites[s] ?? _Pass(const [], '', DateTime.now())).only();
    unawaited(_tell());
  }

  @override
  void moved(String from, String to) {
    final a = Uri.tryParse(from), b = Uri.tryParse(to);
    if (a == null || a.host.isEmpty || b == null || b.host.isEmpty || !(b.isScheme('http') || b.isScheme('https'))) return;
    if (siteOf(a.host) == siteOf(b.host)) {
      if (_moves.remove(a.host) != null) unawaited(_tell());
      return;
    }
    if (_moves.length > 200) _moves.remove(_moves.keys.first);
    _moves[a.host] = b.origin;
    unawaited(_tell());
  }

  @override
  void moveDropped(String from) {
    if (_moves.remove(Uri.tryParse(from)?.host ?? from) != null) unawaited(_tell());
  }

  // ── what the engine asks ──

  static Map<String, String> _texts(Object? m) => {if (m is Map) for (final e in m.entries) '${e.key}': '${e.value}'};

  @override
  Future<Map<String, Object?>> answer(
    Map<String, Object?> request, {
    required Future<bool> Function() onOpened,
    required Future<bool> Function(String url, String? method) onRequest,
    required Future<void> Function(String result) onScript,
  }) async {
    final url = '${request['url'] ?? ''}';
    final u = Uri.tryParse(url);
    if (u == null || u.host.isEmpty || !(u.isScheme('http') || u.isScheme('https'))) return const {};
    try {
      return switch (request['op']) {
        'solve' => await _solve(url, _texts(request['failed'])),
        'fetch' => await _fetch(url, request),
        'resolve' => await _resolve(url, request, onOpened, onRequest, onScript),
        _ => const {},
      };
    } catch (e) {
      // (the type alone: what a page says may hold an address or a cookie)
      CsHost.log('CloudStream', 'a page on ${u.host} did not work (${e.runtimeType})');
      return const {};
    }
  }

  Future<Map<String, Object?>> _solve(String url, Map<String, String> failed) async {
    final site = _site(url);
    final had = _sites[site];
    final live = had?.live ?? const [];
    // it met the check with the very pass there is: that one has run out
    final spent = failed.isNotEmpty && failed.entries.every((f) => live.any((c) => c.name == f.key && c.value == f.value));
    if (live.isNotEmpty && !spent) return {...had!.answer(), 'earned': false};
    // …unless it was given only now: then the site lets nothing but the browser itself through
    if (live.isNotEmpty && DateTime.now().difference(had!.at) < const Duration(seconds: 30)) return {...had.answer(), 'earned': true};
    if (!await pass(url)) return const {};
    return {...?_sites[site]?.answer(), 'earned': true};
  }

  /// Opens [url] out of sight until its check has let the browser through; false when it doesn't.
  Future<bool> pass(String url) {
    final site = _site(url);
    final no = _refused[site];
    if (no != null && DateTime.now().difference(no) < const Duration(minutes: 5)) return Future.value(false);
    return _solving[site] ??= _pages.run(() async {
      final page = await open();
      try {
        await page.load(url);
        final ok = await _watch(page, url);
        if (!ok) _refused[site] = DateTime.now();
        return ok;
      } finally {
        await page.close();
      }
    }).whenComplete(() {
      _solving.remove(site); // (in braces: handed back, it would wait for itself)
    });
  }

  /// Looks at [page] until the check on [url]'s site is over, for [patience] at most, and keeps the
  /// pass. False: it stays.
  Future<bool> _watch(CsPage page, String url) async {
    final site = _site(url);
    final clock = Stopwatch()..start();
    var checked = false;
    while (clock.elapsed < patience) {
      await Future<void>.delayed(every);
      final l = await page.look();
      if (l == null || !l.href.startsWith('http')) continue;
      if (_blockTitles.hasMatch(l.title)) {
        CsHost.log('CloudStream', '$site does not let this device in');
        return false;
      }
      if (l.checking) {
        checked = true;
        continue;
      }
      if (!l.ready) continue;
      final got = [for (final c in await page.cookies(l.href)) if (checkCookie(c.name) && !c.over) c];
      // (a page that never showed a check and left nothing: this address has none to pass)
      if (got.isEmpty && !checked && clock.elapsed < every * 4) continue;
      _sites[site] = _Pass(got, await page.userAgent, DateTime.now(), browserOnly: _sites[site]?.browserOnly ?? false);
      _refused.remove(site);
      await _tell();
      return true;
    }
    if (checked) CsHost.log('CloudStream', '$site wants to see a person: its sources are left out');
    return false;
  }

  /// A request sent from one of the site's own pages, for a site that answers nothing else.
  Future<Map<String, Object?>> _fetch(String url, Map<String, Object?> request) => _pages.run(() async {
    final page = await open();
    try {
      await page.load('${Uri.parse(url).origin}/');
      if (!await _watch(page, url)) return const {};
      final r = await page.send(
        url,
        method: '${request['method'] ?? 'GET'}',
        headers: {
          for (final e in _texts(request['headers']).entries)
            if (!const {'user-agent', 'cookie', 'host', 'content-length', 'accept-encoding', 'connection'}.contains(e.key.toLowerCase())) e.key: e.value,
        },
        body: request['body'] is String ? request['body'] as String : null,
      );
      return {'status': r.status, 'url': r.url, 'headers': r.headers, 'body': r.body};
    } finally {
      await page.close();
    }
  });

  /// A page opened for the requests it makes: the video's address is among them.
  Future<Map<String, Object?>> _resolve(
    String url,
    Map<String, Object?> request,
    Future<bool> Function() onOpened,
    Future<bool> Function(String url, String? method) onRequest,
    Future<void> Function(String result) onScript,
  ) => _pages.run(() async {
    final ms = request['timeoutMs'];
    final limit = Duration(milliseconds: ms is num ? ms.toInt().clamp(1000, 90000) : 60000);
    final script = request['script'];
    final page = await open();
    final done = Completer<void>();
    void finish() {
      if (!done.isCompleted) done.complete();
    }

    StreamSubscription<void>? heard;
    try {
      if (!await onOpened()) return const {};
      var told = Future<void>.value();
      var running = false;
      heard = page.requests().listen((r) {
        told = told.then((_) async {
          if (done.isCompleted) return;
          try {
            if (await onRequest(r.url, r.method)) finish();
          } catch (_) {
            finish();
          }
        });
        if (script is! String || script.isEmpty || running) return;
        running = true;
        unawaited(() async {
          try {
            final said = await page.run(script);
            if (!done.isCompleted) await onScript(said);
          } catch (_) {
          } finally {
            running = false;
          }
        }());
      }, onDone: finish);
      await page.load(url, headers: {
        for (final e in _texts(request['headers']).entries)
          if (!const {'user-agent', 'cookie', 'host', 'content-length'}.contains(e.key.toLowerCase())) e.key: e.value,
      });
      await done.future.timeout(limit, onTimeout: () {});
      return const {};
    } finally {
      finish();
      // (not waited for: the watch only ends once the page has closed)
      unawaited(heard?.cancel());
      await page.close();
    }
  });
}

/// What a site gave the browser once it let it in.
class _Pass {
  _Pass(this.cookies, this.agent, this.at, {this.browserOnly = false});
  final List<CsCookie> cookies;
  final String agent;
  final DateTime at;
  final bool browserOnly;

  List<CsCookie> get live => [for (final c in cookies) if (!c.over) c];
  _Pass only() => _Pass(cookies, agent, at, browserOnly: true);

  Map<String, Object?> answer() => {
    'cookies': {for (final c in live) c.name: c.value},
    'secure': [for (final c in live) if (c.secure) c.name],
    'userAgent': agent,
  };

  Map<String, Object?> toJson() => {
    'cookies': [for (final c in live) {'n': c.name, 'v': c.value, 's': c.secure, 'e': ?c.expires?.millisecondsSinceEpoch}],
    'agent': agent,
    'at': at.millisecondsSinceEpoch,
    if (browserOnly) 'only': true,
  };

  static _Pass? of(Object? j) => j is! Map
      ? null
      : _Pass(
          [
            for (final c in j['cookies'] is List ? j['cookies'] as List : const [])
              if (c is Map) CsCookie('${c['n']}', '${c['v']}', secure: c['s'] == true, expires: c['e'] is int ? DateTime.fromMillisecondsSinceEpoch(c['e'] as int) : null),
          ],
          '${j['agent'] ?? ''}',
          DateTime.fromMillisecondsSinceEpoch(j['at'] is int ? j['at'] as int : 0),
          browserOnly: j['only'] == true,
        );
}
