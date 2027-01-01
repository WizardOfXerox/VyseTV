// The pages CloudStream extensions need (cs_browser.dart), with pretended pages: a check that lets
// the browser through by itself, one that wants a person, what is kept of it, and requests watched.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/sources/cloudstream/cs_browser.dart';
import 'package:vyse_tv/data/sources/cloudstream/cs_host.dart';
import 'package:vyse_tv/data/sources/cloudstream/cs_setup.dart';
import 'package:vyse_tv/data/sources/plugins/js_plugins.dart' show PluginLog;

import 'fake_cloudstream.dart';

/// A page whose check is over after [looks] looks (null: never).
class _Page implements CsPage {
  _Page({this.looks, this.title = 'Just a moment...', this.pass = 'one', this.asks = const []});
  final int? looks;
  final String title, pass;
  final List<String> asks;
  final loaded = <String>[], sent = <String>[];
  Map<String, String> headers = const {};
  var seen = 0, closed = false;

  @override
  Future<void> load(String url, {Map<String, String> headers = const {}}) async {
    loaded.add(url);
    this.headers = headers;
  }

  bool get _over => looks != null && seen > looks!;

  @override
  Future<CsLook?> look() async {
    seen++;
    return (title: _over ? 'The site' : title, href: loaded.last, ready: true, checking: !_over);
  }

  @override
  Future<List<CsCookie>> cookies(String url) async => _over ? [CsCookie('cf_clearance', pass, secure: true), const CsCookie('login', 'mine')] : const [];

  @override
  Future<String> get userAgent async => 'The browser itself';

  @override
  Future<({int status, String url, Map<String, String> headers, String body})> send(String url, {String method = 'GET', Map<String, String> headers = const {}, String? body}) async {
    sent.add('$method $url ${headers.keys.join(',')}');
    return (status: 200, url: url, headers: const {'content-type': 'text/html'}, body: 'hello');
  }

  @override
  Stream<({String url, String? method})> requests() async* {
    for (final a in asks) {
      yield (url: a, method: 'GET');
    }
    await Completer<void>().future;
  }

  @override
  Future<String> run(String script) async => '"ran"';

  @override
  Future<void> close() async => closed = true;
}

void main() {
  final pages = <_Page>[];
  late _Page Function() next;
  late Directory dir;

  CsBrowser browser() => CsBrowser(
    open: () async {
      pages.add(next());
      return pages.last;
    },
    kept: () async => File('${dir.path}/passes.json'),
    patience: const Duration(milliseconds: 120),
    every: const Duration(milliseconds: 5),
  );

  Future<Map<String, Object?>> ask(CsBrowser b, Map<String, Object?> r, {Future<bool> Function(String, String?)? onRequest, Future<bool> Function()? onOpened}) =>
      b.answer(r, onOpened: onOpened ?? () async => true, onRequest: onRequest ?? (_, _) async => false, onScript: (_) async {});

  setUp(() {
    pages.clear();
    PluginLog.lines.value = const [];
    dir = Directory.systemTemp.createTempSync('vyse_cs_web_');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('a check that lets the browser through: its pass goes to the engine, a sign-in stays in the browser', () async {
    next = () => _Page(looks: 2);
    final b = browser();
    var told = 0;
    b.changed.listen((_) => told++);
    final a = await ask(b, {'op': 'solve', 'url': 'https://www.site.test/film/1'});
    expect(a, {'cookies': {'cf_clearance': 'one'}, 'secure': ['cf_clearance'], 'userAgent': 'The browser itself', 'earned': true});
    expect(pages.single.closed, isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(told, 1);
    // asked again: the same pass, and no page
    expect((await ask(b, {'op': 'solve', 'url': 'https://cdn.site.test/x'}))['earned'], isFalse);
    expect(pages, hasLength(1));
    // the next start still has it
    final c = browser();
    await c.load();
    expect(c.clearances()['sites'], [{'site': 'site.test', 'cookies': {'cf_clearance': 'one'}, 'secure': ['cf_clearance'], 'userAgent': 'The browser itself'}]);
    expect(File('${dir.path}/passes.json').readAsStringSync(), isNot(contains('mine')));
  });

  test('several requests to one site open one page', () async {
    next = () => _Page(looks: 3);
    final b = browser();
    final l = await Future.wait([for (var i = 0; i < 5; i++) ask(b, {'op': 'solve', 'url': 'https://site.test/$i'})]);
    expect(l.every((a) => a['earned'] == true), isTrue);
    expect(pages, hasLength(1));
  });

  test('a check that wants a person fails, asks nobody, and is not tried over and over', () async {
    next = () => _Page();
    final b = browser();
    expect(await ask(b, {'op': 'solve', 'url': 'https://site.test/film'}), isEmpty);
    expect(await ask(b, {'op': 'solve', 'url': 'https://site.test/other'}), isEmpty);
    expect(pages.single.closed, isTrue);
    expect(PluginLog.lines.value.where((l) => l.contains('its sources are left out')), hasLength(1));
  });

  test('a site that blocks this device is no check either', () async {
    next = () => _Page(title: 'Sorry, you have been blocked');
    expect(await ask(browser(), {'op': 'solve', 'url': 'https://site.test/'}), isEmpty);
  });

  test('a pass that ran out is got anew', () async {
    var n = 0;
    next = () => _Page(looks: 1, pass: 'pass${n++}');
    final b = browser();
    await ask(b, {'op': 'solve', 'url': 'https://site.test/'});
    // (given only now: the site lets nothing but the browser through)
    final a = await ask(b, {'op': 'solve', 'url': 'https://site.test/', 'failed': {'cf_clearance': 'pass0'}});
    expect((a['earned'], pages.length), (true, 1));
  });

  test("a request sent from the site's own page", () async {
    next = () => _Page(looks: 1);
    final a = await ask(browser(), {'op': 'fetch', 'url': 'https://site.test/api', 'method': 'POST', 'headers': {'X-A': '1', 'Cookie': 'c', 'User-Agent': 'u'}, 'body': 'x'});
    expect((a['status'], a['body']), (200, 'hello'));
    expect(pages.single.loaded, ['https://site.test/']);
    expect(pages.single.sent, ['POST https://site.test/api X-A']);
    expect(pages.single.closed, isTrue);
  });

  test("a page's requests are told until the extension has the one it waits for", () async {
    next = () => _Page(asks: ['https://a.test/1.js', 'https://a.test/v.m3u8', 'https://a.test/2.js']);
    final heard = <String>[];
    await ask(browser(), {'op': 'resolve', 'url': 'https://a.test/embed', 'headers': {'Referer': 'r', 'User-Agent': 'u'}, 'timeoutMs': 5000}, onRequest: (u, _) async {
      heard.add(u);
      return u.endsWith('.m3u8');
    });
    expect(heard, ['https://a.test/1.js', 'https://a.test/v.m3u8']);
    expect(pages.single.headers, {'Referer': 'r'});
    expect(pages.single.closed, isTrue);
    // nobody waits any more: it closes without loading
    await ask(browser(), {'op': 'resolve', 'url': 'https://a.test/embed'}, onOpened: () async => false);
    expect(pages.last.loaded, isEmpty);
    expect(pages.last.closed, isTrue);
  });

  test('only web addresses are opened, and a device without a browser answers nothing', () async {
    next = () => _Page(looks: 0);
    for (final u in ['file:///C:/x', 'javascript:alert(1)', 'about:blank', '']) {
      expect(await ask(browser(), {'op': 'solve', 'url': u}), isEmpty);
    }
    expect(pages, isEmpty);
    next = () => throw UnsupportedError('none');
    expect(await ask(browser(), {'op': 'resolve', 'url': 'https://a.test/'}), isEmpty);
  });

  test('a site by its name', () {
    expect([for (final h in ['www.site.test', 'a.b.site.co.uk', 'me.github.io', 'x.me.github.io', '127.0.0.1', 'site.in']) CsBrowser.siteOf(h)],
        ['site.test', 'site.co.uk', 'me.github.io', 'me.github.io', '127.0.0.1', 'site.in']);
  });

  test('sites that moved', () {
    final b = browser();
    b.moved('https://old.test/a', 'https://new.test/a');
    expect(b.clearances()['moves'], {'old.test': 'https://new.test'});
    b.moved('https://old.test/a', 'https://www.old.test/a');
    expect(b.clearances()['moves'], isEmpty);
    b.moved('https://old.test/a', 'file:///x');
    expect(b.clearances()['moves'], isEmpty);
  });

  test('joined to the engine: told the passes as it starts, each request answered', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    CsSetup.debugReset();
    await CsHost.debugReset();
    next = () => _Page(looks: 1);
    final b = browser();
    CsHost.web = b;
    final replies = <Map<String, Object?>>[];
    final engine = FakeCloudStream({
      'hello': (_) => {'protocol': 1},
      'webReply': (p) {
        replies.add(p);
        return true;
      },
    });
    CsHost.start = () async => engine;
    await CsHost.engine();
    expect(engine.of('setClearances'), hasLength(1));
    engine.event({'event': 'webRequest', 'rid': 7, 'op': 'solve', 'url': 'https://site.test/'});
    for (var i = 0; i < 100 && replies.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect((replies.single['rid'], jsonEncode(replies.single['cookies'])), (7, '{"cf_clearance":"one"}'));
    await CsHost.debugReset();
  });
}
