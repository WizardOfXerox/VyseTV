// What the CloudStream engine asks of a web browser. Some extensions need one: a site that checks
// its visitors before it lets them in, or a page whose own scripts make the video's address. The
// engine asks ("webRequest"), the app opens the page in the device's own browser, and tells the
// engine what came of it. The page is the device's real browser with its own name; where a check
// wants a person, that source fails: nobody is asked, and nothing answers it for them.
//
// This file has no browser in it: cs_browser.dart does, where the device has one.

import 'dart:async';

import 'cs_engine.dart';

/// The app's side of it.
abstract interface class CsWeb {
  /// The passes sites gave this device's browser, as the engine's `setClearances` takes them:
  /// {sites: [{site, cookies, userAgent, secure?, browserOnly?}], moves: {host: origin}}.
  Map<String, Object?> clearances();

  /// Fires when [clearances] changed.
  Stream<void> get changed;

  /// The site of [url] answers only its own pages; it moved from one address to another; or that
  /// move no longer holds.
  void browserOnly(String url);
  void moved(String from, String to);
  void moveDropped(String from);

  /// The answer to one request, by its `op`: `solve` (a check to pass: {cookies, userAgent,
  /// earned}), `fetch` (a request sent from one of the site's pages: {status, url, headers,
  /// body}), `resolve` (a page opened out of sight, each request it makes told to [onRequest]
  /// until that says true; [onOpened] once it is there, false: nobody waits any more). Empty when
  /// it couldn't.
  Future<Map<String, Object?>> answer(
    Map<String, Object?> request, {
    required Future<bool> Function() onOpened,
    required Future<bool> Function(String url, String? method) onRequest,
    required Future<void> Function(String result) onScript,
  });
}

/// One running engine and [CsWeb], joined.
class CsWebLink {
  CsWebLink(this._engine, this._web) {
    _events = _engine.events.listen(_on);
    _changes = _web.changed.listen((_) {
      _resend?.cancel();
      _resend = Timer(const Duration(milliseconds: 300), () => _engine.ask('setClearances', _web.clearances(), _wait));
    });
  }

  final CsEngine _engine;
  final CsWeb _web;
  late final StreamSubscription<Map<String, Object?>> _events;
  late final StreamSubscription<void> _changes;
  Timer? _resend;
  var _closed = false;

  static const _wait = Duration(seconds: 10);

  void close() {
    _closed = true;
    _resend?.cancel();
    unawaited(_events.cancel());
    unawaited(_changes.cancel());
  }

  void _on(Map<String, Object?> e) {
    switch (e) {
      case {'event': 'siteBrowserOnly', 'url': final String url}:
        _web.browserOnly(url);
      case {'event': 'siteMoved', 'from': final String from, 'to': final String to}:
        _web.moved(from, to);
      case {'event': 'siteMoveDropped', 'from': final String from}:
        _web.moveDropped(from);
      case {'event': 'webRequest', 'rid': final num rid, 'op': final String op}:
        unawaited(_answer(e, rid.toInt(), op));
    }
  }

  /// Every request is answered, with nothing when the app couldn't: the extension waits for it.
  Future<void> _answer(Map<String, Object?> request, int rid, String op) async {
    var answer = const <String, Object?>{};
    var live = true;
    if (const {'solve', 'fetch', 'resolve'}.contains(op)) {
      Future<bool> ask(String method, Map<String, Object?> params) async {
        if (!live || _closed) return method != 'webStarted';
        final r = await _engine.ask(method, {'rid': rid, ...params}, _wait).result;
        return r == true || (r is Map && r['value'] == true);
      }

      try {
        answer = await _web.answer(
          request,
          onOpened: () => ask('webStarted', const {}),
          onRequest: (url, method) => ask('webCaptured', {'url': url, 'method': ?method}),
          onScript: (result) => ask('webScript', {'result': result}),
        );
      } catch (_) {
        answer = const {};
      }
    }
    live = false;
    if (!_closed) _engine.ask('webReply', {...answer, 'rid': rid}, _wait);
  }
}
