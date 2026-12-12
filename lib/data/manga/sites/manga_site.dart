// Manga sites built into VyseTV (ported from the manga downloader in Downloads/manga-downloader-master,
// which reads a pasted series link; the lists and the search are VyseTV's own): each site's
// latest list, its search, a series' chapters and a chapter's pages, for the Manga page and the
// reader, the way your comic plugins' are.
//
// A series goes by `ms:<site id>:<its page's link>`, a chapter by `ms:<site id>:ch:<its link>`.

import 'dart:convert';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;

import '../../../models/manga/manga.dart';
import '../../../models/manga/manga_chapter.dart';
import '../../net.dart';

const siteUA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

/// A site that answered with something other than a page (a 403, a Cloudflare wall).
class SiteError implements Exception {
  const SiteError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// One manga site.
abstract class MangaSite {
  MangaSite({required this.name, required String base, required this.lang, this.nsfw = false, this.comic = false})
      : base = base.endsWith('/') ? base.substring(0, base.length - 1) : base;

  final String name;

  /// Its address, without the last slash: https://example.com
  final String base;

  /// Its language, as a code: en, es, pt-BR, ja...
  final String lang;

  /// Mostly adult series.
  final bool nsfw;

  /// Western comics & graphic novels source (shown in Comics mode/tab).
  final bool comic;

  String get host => Uri.parse(base).host;

  /// Its key: its address without the scheme or www.
  String get id => host.startsWith('www.') ? host.substring(4) : host;

  /// Its lists, the first shown first (Latest, Popular...).
  List<String> get lists => const ['Latest'];

  /// It can be searched.
  bool get searchable => true;

  /// A page of [list], one of [lists] (1 is the first).
  Future<List<Manga>> list(String list, int page);

  /// A page of what a search for [query] finds.
  Future<List<Manga>> search(String query, int page);

  /// [m]'s details and its chapters, in the site's own order.
  Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m);

  /// The pictures of chapter [link] (its page's address), in order.
  Future<List<String>> pages(String link);

  /// What its pictures (covers and pages) are asked for with.
  Map<String, String> get imageHeaders => {'Referer': '$base/', 'User-Agent': siteUA};

  // ---- for the engines ----

  /// A series of this site's, by its page's [link].
  Manga manga({required String link, required String title, String? cover, String? author, List<String> tags = const [], String? status, String? synopsis, String? year}) => Manga(
        id: 'ms:$id:$link',
        title: title,
        url: link,
        coverNormal: cover,
        coverSmall: cover,
        author: author,
        tags: tags,
        type: name,
        status: status,
        synopsis: synopsis,
        year: year,
      );

  /// A chapter of this site's, by its page's [link].
  MangaChapter chapter({required String link, required String title, double? number, String? name}) =>
      MangaChapter(id: 'ms:$id:ch:$link', rawName: title, url: link, number: number, name: name);

  // (Cloudflare turns away a page asked for without a browser's Accept)
  Map<String, String> get headers => {
        'User-Agent': siteUA,
        'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8',
        'Accept-Language': 'en-US,en;q=0.9',
        'Referer': '$base/',
      };

  Future<http.Response> send(String url, {String method = 'GET', Map<String, String> headers = const {}, Object? body, Duration timeout = const Duration(seconds: 20)}) async {
    final rq = http.Request(method, Uri.parse(url))..headers.addAll({...this.headers, ...headers});
    if (body is String) {
      rq.body = body;
    } else if (body is Map<String, String>) {
      rq.bodyFields = body;
    }
    final r = await netClient.send(rq).timeout(timeout);
    return http.Response.fromStream(r).timeout(timeout);
  }

  /// [url]'s text; a page that isn't there, or a wall, throws.
  Future<String> text(String url, {String method = 'GET', Map<String, String> headers = const {}, Object? body}) async {
    final r = await send(url, method: method, headers: headers, body: body);
    final t = utf8.decode(r.bodyBytes, allowMalformed: true);
    if (r.statusCode >= 400) {
      if (t.contains('Just a moment') || t.contains('cf-chl') || t.contains('challenge-platform')) throw const SiteError('The site asks for a browser check');
      throw SiteError('The site answered ${r.statusCode}');
    }
    return t;
  }

  Future<Document> doc(String url, {String method = 'GET', Map<String, String> headers = const {}, Object? body}) async =>
      html.parse(await text(url, method: method, headers: headers, body: body));

  Future<dynamic> jsonOf(String url, {String method = 'GET', Map<String, String> headers = const {}, Object? body}) async =>
      json.decode(await text(url, method: method, headers: {'Accept': 'application/json, */*', ...headers}, body: body));

  /// [href] made whole against [from] (this site, else).
  String abs(String? href, [String? from]) {
    final h = (href ?? '').trim();
    if (h.isEmpty) return '';
    if (h.startsWith('//')) return 'https:$h';
    if (h.startsWith('http')) return h;
    try {
      return Uri.parse(from ?? '$base/').resolve(h).toString();
    } catch (_) {
      return '';
    }
  }

  /// A picture element's real address: its lazy one first (data-src and kin), else src.
  String img(Element? e, [String? from]) {
    if (e == null) return '';
    for (final a in const ['data-src', 'data-lazy-src', 'data-lzl-src', 'data-original', 'data-cfsrc', 'data-wpfc-original-src', 'src']) {
      final v = e.attributes[a]?.trim() ?? '';
      if (v.isEmpty || v.startsWith('data:') || v == '#') continue;
      return abs(v, from);
    }
    final set = (e.attributes['data-srcset'] ?? e.attributes['srcset'] ?? '').trim();
    if (set.isNotEmpty) return abs(set.split(',').first.trim().split(' ').first, from);
    return '';
  }
}

Document parseHtml(String s) => html.parse(s);

/// The text of [e], its spaces made single.
String clean(String? s) => (s ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();

final _numberWords = RegExp(
    r'(?:chapter|chapitre|cap[ií]tulo|capitolo|cap|ch|chap|episode|ep|issue|tpb|bölüm|bolum|глава|розділ|chương|ตอน(?:ที่)?|第|rozdział|kapitel|hoofdstuk)\.?\s*[#:\-_\s]*(\d+(?:[.,]\d+)?)',
    caseSensitive: false);
final _anyNumber = RegExp(r'\d+(?:\.\d+)?');

/// The chapter number its title or link gives (Chapter 12, Bölüm 3, ch-4.5), or nothing.
double? chapterNumberOf(String title, [String? link]) {
  final m = _numberWords.firstMatch(title);
  if (m != null) return double.tryParse(m.group(1)!.replaceAll(',', '.'));
  final only = _anyNumber.allMatches(title).toList();
  if (only.length == 1) return double.tryParse(only.single.group(0)!);
  if (link != null) {
    final u = RegExp(r'(?:chapter|chap|capitulo|ch|bolum|episode)[-_/](\d+(?:[.-]\d+)?)', caseSensitive: false).firstMatch(link);
    if (u != null) return double.tryParse(u.group(1)!.replaceAll('-', '.'));
  }
  return null;
}

/// A chapter page's pictures when its reader's markup isn't known: the part of the page with the
/// most pictures (logos, icons and spacers left out).
List<String> bestPictures(MangaSite s, Document d, String link) {
  var best = <String>[];
  for (final sel in const ['.reading-content img', '#readerarea img', '#chapter-reader img', '.reader img', '#reader img', '.entry-content img', '.chapter-content img', '.page-break img', 'article img', 'main img', 'img']) {
    final l = <String>[];
    for (final e in d.querySelectorAll(sel)) {
      final u = s.img(e, link);
      if (u.isEmpty || u.endsWith('.svg') || u.endsWith('.gif') || RegExp(r'logo|icon|avatar|banner|button|spacer|loading', caseSensitive: false).hasMatch(u)) continue;
      l.add(u);
    }
    if (l.length > best.length + 2) best = l;
  }
  return {...best}.toList();
}
