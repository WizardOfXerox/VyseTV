// Sites read by their markup: a list page and a search page whose cards link to series, a series
// page whose rows link to chapters, a chapter page whose pictures are the pages (the downloader's
// plainhtml.go entries, with VyseTV's own lists and search).

import 'dart:convert';

import 'package:html/dom.dart';

import '../../../models/manga/manga.dart';
import '../../../models/manga/manga_chapter.dart';
import 'manga_site.dart';

/// The series [d] links to (cards), by their links matching [series], in the page's order: each
/// one's title (its link's text, title or picture's alt) and cover (a picture in the link, else
/// in the card around it). Within [scope] when given.
List<Manga> cardsByLink(MangaSite s, Document d, RegExp series, {String? scope, String? from, bool dropQuery = false}) {
  final roots = scope == null ? [d.documentElement!] : d.querySelectorAll(scope);
  final order = <String>[];
  // each series' best name so far, and how sure it is: a link's title (3), a heading in the
  // link (2), the link's own text (1), its picture's alt (0)
  final titles = <String, (int, String)>{};
  final covers = <String, String>{};
  final badge = RegExp(r'^(manga|manhwa|manhua|webtoon|novel|comic|comics|one-?shot|doujin(shi)?|new|hot|end|completed|ongoing|\d+(\.\d+)?|[\d.]+\s*%.*)$', caseSensitive: false);
  for (final a in [for (final r in roots) ...r.querySelectorAll('a[href]')]) {
    var link = s.abs(a.attributes['href'], from).split('#').first;
    if (dropQuery) link = link.split('?').first;
    if (!series.hasMatch(link)) continue;
    if (!titles.containsKey(link)) {
      order.add(link);
      titles[link] = (-1, '');
    }
    void offer(int rank, String? t) {
      final v = clean(t);
      if (v.isEmpty || v.length > 150 || badge.hasMatch(v) || RegExp(r'^(chapter|chap|ch\.|episode|ep\.|read)', caseSensitive: false).hasMatch(v)) return;
      if (rank > titles[link]!.$1) titles[link] = (rank, v);
    }

    offer(3, a.attributes['title']);
    final head = a.querySelector('h1, h2, h3, h4, h5, h6, .title, .tt');
    if (head != null) offer(2, head.attributes['title']?.isNotEmpty == true ? head.attributes['title'] : head.text);
    final copy = a.clone(true)..querySelectorAll('img, svg, script, style, .badge, .type, .tag, span[class*="badge"]').forEach((e) => e.remove());
    // (a card's text may lead with its type, status and score: "MANHUA Ongoing 4.7 Title")
    offer(1, clean(copy.text).replaceFirst(RegExp(r'^(manga|manhwa|manhua|webtoon|comic)\s+(ongoing|completed|hiatus|dropped|cancelled|finished)\s+([\d.]+\s+)?', caseSensitive: false), ''));
    offer(0, a.querySelector('img')?.attributes['alt']);
    if ((covers[link] ?? '').isEmpty) {
      var c = s.img(a.querySelector('img'), from);
      if (c.isEmpty) {
        // (the card around it, as long as it is this series' card alone)
        var box = a.parent;
        for (var i = 0; i < 3 && box != null && c.isEmpty; i++, box = box.parent) {
          final others = box.querySelectorAll('a[href]').map((x) => s.abs(x.attributes['href'], from).split('#').first).map((l) => dropQuery ? l.split('?').first : l).where(series.hasMatch).toSet();
          if (others.length > 1) break;
          c = s.img(box.querySelector('img'), from);
        }
      }
      covers[link] = c;
    }
  }
  return [
    for (final l in order)
      if (titles[l]!.$2.isNotEmpty) s.manga(link: l, title: titles[l]!.$2, cover: (covers[l] ?? '').isEmpty ? null : covers[l]),
  ];
}

/// A site described by its markup.
class SelectorSite extends MangaSite {
  SelectorSite(
    String name,
    String base,
    String lang, {
    super.nsfw,
    super.comic,
    required this.listUrls,
    this.searchUrl,
    required this.seriesLink,
    this.cardScope,
    required this.rows,
    this.rowLink,
    this.rowTitle,
    this.rowName,
    required this.images,
    this.titleSel = 'h1',
    this.coverSel,
    this.synopsisSel,
    this.tagSel,
    this.authorSel,
    this.statusSel,
    this.pagedRows = false,
    this.referer,
    this.scriptFirst = false,
    this.dropQuery = false,
  }) : super(name: name, base: base, lang: lang);

  /// Its cards' links carry a query that isn't the series' (?ref=browse).
  final bool dropQuery;

  /// Its chapter pages show one picture and list them all in a script.
  final bool scriptFirst;

  /// Each list's name and its page's address for page n (1 is the first).
  final Map<String, String Function(int page)> listUrls;

  /// A search's page; none: it can't be searched.
  final String Function(String query, int page)? searchUrl;

  /// A series page's address.
  final RegExp seriesLink;

  /// Where on a list or search page its cards are.
  final String? cardScope;

  /// A series page's chapter rows; [rowLink] the link in one (the row itself when it is the link),
  /// [rowTitle] its title, [rowName] the chapter's own name.
  final String rows;
  final String? rowLink, rowTitle, rowName;

  /// A chapter page's pictures.
  final String images;

  final String titleSel;
  final String? coverSel, synopsisSel, tagSel, authorSel, statusSel;

  /// Its chapter list goes on in pages (?page=2...).
  final bool pagedRows;

  /// What its pictures want as Referer, when not the site itself.
  final String? referer;

  @override
  List<String> get lists => listUrls.keys.toList();

  @override
  bool get searchable => searchUrl != null;

  @override
  Map<String, String> get imageHeaders => {...super.imageHeaders, 'Referer': ?referer};

  @override
  Future<List<Manga>> list(String list, int page) async {
    final url = (listUrls[list] ?? listUrls.values.first)(page);
    return cardsByLink(this, await doc(url), seriesLink, scope: cardScope, from: Uri.parse(url).host == host ? url : null, dropQuery: dropQuery);
  }

  @override
  Future<List<Manga>> search(String query, int page) async {
    if (searchUrl == null) return const [];
    final url = searchUrl!(query, page);
    return cardsByLink(this, await doc(url), seriesLink, scope: cardScope, from: Uri.parse(url).host == host ? url : null, dropQuery: dropQuery);
  }

  @override
  Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m) async {
    final d = await doc(m.url);
    var rowsFound = d.querySelectorAll(rows);
    if (pagedRows) {
      final seen = {for (final r in rowsFound) _link(r, m.url)};
      for (var p = 2; p <= 40; p++) {
        final more = (await doc('${m.url}${m.url.contains('?') ? '&' : '?'}page=$p')).querySelectorAll(rows).where((r) => seen.add(_link(r, m.url))).toList();
        if (more.isEmpty) break;
        rowsFound = [...rowsFound, ...more];
      }
    }
    return (manga: details(d, m), chapters: chaptersFrom(rowsFound, m.url));
  }

  String _link(Element r, String from) => abs((rowLink == null ? r : r.querySelector(rowLink!))?.attributes['href'], from);

  List<MangaChapter> chaptersFrom(List<Element> rowsFound, String from) {
    final out = <MangaChapter>[];
    final seen = <String>{};
    for (final r in rowsFound) {
      final link = _link(r, from);
      if (link.isEmpty || !seen.add(link)) continue;
      final te = rowTitle == null ? (rowLink == null ? r : r.querySelector(rowLink!)) : r.querySelector(rowTitle!);
      var title = clean(te?.text);
      if (title.isEmpty) title = clean(r.text);
      final own = rowName == null ? null : clean(r.querySelector(rowName!)?.text);
      out.add(chapter(link: link, title: title, number: chapterNumberOf(title, link), name: own == null || own.isEmpty ? null : own));
    }
    return out;
  }

  Manga details(Document d, Manga m) {
    final cover = coverSel == null ? '' : img(d.querySelector(coverSel!), m.url);
    String? textOf(String? sel) {
      if (sel == null) return null;
      final t = clean(d.querySelector(sel)?.text);
      return t.isEmpty ? null : t;
    }

    final title = clean(d.querySelector(titleSel)?.text);
    return manga(
      link: m.url,
      title: title.isEmpty || title.length > 200 ? m.title : title,
      cover: cover.isEmpty ? m.coverNormal : cover,
      synopsis: textOf(synopsisSel) ?? m.synopsis,
      author: textOf(authorSel),
      status: textOf(statusSel),
      tags: tagSel == null ? m.tags : {for (final a in d.querySelectorAll(tagSel!)) clean(a.text)}.where((t) => t.isNotEmpty).toList(),
    );
  }

  @override
  Future<List<String>> pages(String link) async {
    final page = await text(link);
    if (scriptFirst) {
      final s = scriptPages(page, link);
      if (s.isNotEmpty) return s;
    }
    final d = parseHtml(page);
    final out = [for (final e in d.querySelectorAll(images)) img(e, link)].where((u) => u.isNotEmpty).toList();
    if (out.length > 1) return out;
    final script = scriptPages(page, link);
    if (script.isNotEmpty) return script;
    final best = bestPictures(this, d, link);
    return best.length > out.length ? best : out;
  }

  /// Pages kept in the chapter page's scripts (a `var pages = [...]`, `chapImages`, a ts_reader blob).
  List<String> scriptPages(String page, String link) {
    final ci = RegExp(r"var chapImages = '([^']+)'").firstMatch(page)?.group(1);
    if (ci != null) return [for (final s in ci.split(',')) if (s.trim().isNotEmpty) abs(s.trim(), link)];
    final pagesVar = RegExp(r'var pages\s*=\s*(\[.*?\]);', dotAll: true).firstMatch(page)?.group(1);
    if (pagesVar != null) {
      try {
        final l = json.decode(pagesVar) as List;
        final out = [
          for (final p in l)
            if (p is Map && (p['image'] ?? p['url']) is String) abs('${p['image'] ?? p['url']}', link) else if (p is String) abs(p, link),
        ];
        if (out.isNotEmpty) return out;
      } catch (_) {}
    }
    return const [];
  }
}
