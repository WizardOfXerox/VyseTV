// Custom `MangaSite` scrapers for live KuroKomik mirrors that aren't standard Madara/Themesia:
// - `MgekoSite` (`https://www.mgeko.cc`, English)
// - `ManhwaIndoSite` (`https://manhwaindo.im`, Indonesian)
// - `VoratoonSite` (`https://voratoon.co`, Indonesian)
// Selectors verified against live HTML on 2026-12-30.

import '../../../models/manga/manga.dart';
import '../../../models/manga/manga_chapter.dart';
import 'manga_site.dart';

double? _extractChapterNumber(String raw) {
  final m = RegExp(r'(?:chapter|ch\.?|bab)\s*([\d]+(?:\.[\d]+)?)', caseSensitive: false).firstMatch(raw);
  if (m != null) return double.tryParse(m.group(1)!);
  final tail = RegExp(r'chapter[-/]([\d]+(?:\.[\d]+)?)', caseSensitive: false).firstMatch(raw);
  return tail == null ? null : double.tryParse(tail.group(1)!);
}

String _cleanCover(String? src, String Function(String?) abs) {
  if (src == null) return '';
  final t = src.trim();
  if (t.isEmpty || t.startsWith('data:')) return '';
  return abs(t);
}

/// Mgeko (`https://www.mgeko.cc`, English).
class MgekoSite extends MangaSite {
  MgekoSite() : super(name: 'Mgeko', base: 'https://www.mgeko.cc', lang: 'en');

  static final _seriesRe = RegExp(r'^https://(?:www\.)?mgeko\.cc/manga/[^/?#]+/?$');

  @override
  List<String> get lists => const ['Latest', 'Popular'];

  @override
  Future<List<Manga>> list(String list, int page) async {
    final order = list == 'Popular' ? 'views' : 'new';
    final d = await doc('$base/jumbo/manga/?results=$page&filter=$order');
    return _parseCards(d);
  }

  @override
  Future<List<Manga>> search(String query, int page) async {
    final q = Uri.encodeQueryComponent(query.trim());
    final d = await doc('$base/search/?search=$q&page=$page');
    return _parseCards(d);
  }

  List<Manga> _parseCards(dynamic d) {
    final seen = <String>{};
    final out = <Manga>[];
    for (final a in d.querySelectorAll('a[href*="/manga/"]')) {
      final link = abs(a.attributes['href']);
      if (!_seriesRe.hasMatch(link) || !seen.add(link)) continue;
      final img = a.querySelector('img');
      final titleRaw = (a.attributes['title'] ?? img?.attributes['alt'] ?? a.text).trim();
      final title = titleRaw.replaceAll(RegExp(r'\s+'), ' ');
      if (title.isEmpty) continue;
      final cover = _cleanCover(img?.attributes['data-src'] ?? img?.attributes['src'], abs);
      out.add(manga(link: link, title: title, cover: cover.isEmpty ? null : cover));
    }
    return out;
  }

  @override
  Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m) async {
    final seriesUrl = m.url.endsWith('/') ? m.url : '${m.url}/';
    final d = await doc(seriesUrl);
    final title = (d.querySelector('h1.novel-title, h1')?.text ?? m.title).trim();
    final coverEl = d.querySelector('figure.cover img, .cover img');
    final cover = _cleanCover(coverEl?.attributes['data-src'] ?? coverEl?.attributes['src'], abs);
    final syn = d.querySelector('.description, p.description')?.text.trim();

    dynamic chDoc = d;
    try {
      chDoc = await doc('${seriesUrl}all-chapters/');
    } catch (_) {}

    final seen = <String>{};
    final chapters = <MangaChapter>[];
    for (final a in chDoc.querySelectorAll('a[href*="/reader/en/"]')) {
      final link = abs(a.attributes['href']);
      if (!seen.add(link)) continue;
      final raw = (a.querySelector('.chapter-title, strong, span')?.text ?? a.text).replaceAll(RegExp(r'\s+'), ' ').trim();
      if (raw.isEmpty) continue;
      final num = _extractChapterNumber(raw) ?? _extractChapterNumber(link);
      chapters.add(chapter(link: link, title: raw, number: num));
    }
    final nextManga = manga(
      link: seriesUrl,
      title: title.isEmpty ? m.title : title,
      cover: cover.isNotEmpty ? cover : m.coverNormal,
      synopsis: (syn != null && syn.isNotEmpty) ? syn : m.synopsis,
    );
    return (manga: nextManga, chapters: chapters);
  }

  @override
  Future<List<String>> pages(String link) async {
    final d = await doc(link);
    final out = <String>[];
    final seen = <String>{};
    for (final img in d.querySelectorAll('#chapter-reader img, .chapter-reader img')) {
      final src = _cleanCover(img.attributes['src'] ?? img.attributes['data-src'], abs);
      if (src.isEmpty || src.contains('logo') || src.contains('banner')) continue;
      if (seen.add(src)) out.add(src);
    }
    return out;
  }
}

/// ManhwaIndo (`https://manhwaindo.im`, Indonesian).
class ManhwaIndoSite extends MangaSite {
  ManhwaIndoSite() : super(name: 'ManhwaIndo', base: 'https://manhwaindo.im', lang: 'id');

  static final _seriesRe = RegExp(r'^https://(?:www\.)?manhwaindo\.im/komik/[^/?#]+/?$');
  static final _imgRe = RegExp(r'https://img\d*\.bacamanga\.io/[^"\\\s]+', caseSensitive: false);

  @override
  List<String> get lists => const ['Latest'];

  @override
  Future<List<Manga>> list(String list, int page) async => _parseCards(await doc('$base/komik/?page=$page'));

  @override
  Future<List<Manga>> search(String query, int page) async {
    final q = Uri.encodeQueryComponent(query.trim());
    return _parseCards(await doc('$base/komik/?q=$q&page=$page'));
  }

  List<Manga> _parseCards(dynamic d) {
    final seen = <String>{};
    final out = <Manga>[];
    for (final a in d.querySelectorAll('a[href*="/komik/"]')) {
      final link = abs(a.attributes['href']);
      if (!_seriesRe.hasMatch(link) || link.contains('/chapter-') || !seen.add(link)) continue;
      final img = a.querySelector('img');
      final title = (a.attributes['title'] ?? img?.attributes['alt'] ?? a.text).replaceAll(RegExp(r'\s+'), ' ').trim();
      if (title.isEmpty || title.toLowerCase().startsWith('chapter')) continue;
      final cover = _cleanCover(img?.attributes['data-src'] ?? img?.attributes['src'], abs);
      out.add(manga(link: link, title: title, cover: cover.isEmpty ? null : cover));
    }
    return out;
  }

  @override
  Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m) async {
    final d = await doc(m.url);
    final title = (d.querySelector('h1')?.text ?? m.title).trim();
    final coverEl = d.querySelector('img[src*="bacamanga"], img[src*="/og/"], main img');
    final cover = _cleanCover(coverEl?.attributes['data-src'] ?? coverEl?.attributes['src'], abs);

    final seen = <String>{};
    final chapters = <MangaChapter>[];
    for (final a in d.querySelectorAll('a[href*="/chapter-"]')) {
      final link = abs(a.attributes['href']);
      if (!link.startsWith(m.url) || !seen.add(link)) continue;
      final raw = a.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      final label = raw.isEmpty ? link.split('/').last : raw;
      chapters.add(chapter(link: link, title: label, number: _extractChapterNumber(link) ?? _extractChapterNumber(label)));
    }
    return (
      manga: manga(link: m.url, title: title.isEmpty ? m.title : title, cover: cover.isNotEmpty ? cover : m.coverNormal),
      chapters: chapters,
    );
  }

  @override
  Future<List<String>> pages(String link) async {
    final rawHtml = await text(link);
    final seen = <String>{};
    final out = <String>[];
    for (final match in _imgRe.allMatches(rawHtml)) {
      final url = match.group(0)!;
      if (seen.add(url)) out.add(url);
    }
    return out;
  }
}

/// Voratoon (`https://voratoon.co`, Indonesian).
class VoratoonSite extends MangaSite {
  VoratoonSite() : super(name: 'Voratoon', base: 'https://voratoon.co', lang: 'id');

  static final _seriesRe = RegExp(r'^https://(?:www\.)?voratoon\.co/series/[^/?#]+/?$');

  @override
  List<String> get lists => const ['Latest', 'Popular'];

  @override
  Future<List<Manga>> list(String list, int page) async {
    final sort = list == 'Popular' ? 'popular' : 'newseries';
    return _parseCards(await doc('$base/browse?sort=$sort&page=$page'));
  }

  @override
  Future<List<Manga>> search(String query, int page) async {
    final q = Uri.encodeQueryComponent(query.trim());
    return _parseCards(await doc('$base/browse?q=$q&page=$page'));
  }

  List<Manga> _parseCards(dynamic d) {
    final seen = <String>{};
    final out = <Manga>[];
    for (final a in d.querySelectorAll('a[href*="/series/"]')) {
      final link = abs(a.attributes['href']);
      if (!_seriesRe.hasMatch(link) || !seen.add(link)) continue;
      final img = a.querySelector('img');
      final title = (a.attributes['title'] ?? img?.attributes['alt'] ?? a.text).replaceAll(RegExp(r'\s+'), ' ').trim();
      if (title.isEmpty) continue;
      final cover = _cleanCover(img?.attributes['data-src'] ?? img?.attributes['src'], abs);
      out.add(manga(link: link, title: title, cover: cover.isEmpty ? null : cover));
    }
    return out;
  }

  @override
  Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m) async {
    final d = await doc(m.url);
    final title = (d.querySelector('h1')?.text ?? m.title).trim();
    final coverEl = d.querySelector('img[src*="/cover/"], main img');
    final cover = _cleanCover(coverEl?.attributes['data-src'] ?? coverEl?.attributes['src'], abs);

    final seen = <String>{};
    final chapters = <MangaChapter>[];
    for (final a in d.querySelectorAll('a[href*="/chapter/"]')) {
      final link = abs(a.attributes['href']);
      if (!link.startsWith(m.url) || !seen.add(link)) continue;
      final raw = a.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      final label = raw.isEmpty ? link.split('/').last : raw;
      chapters.add(chapter(link: link, title: label, number: _extractChapterNumber(link) ?? _extractChapterNumber(label)));
    }
    return (
      manga: manga(link: m.url, title: title.isEmpty ? m.title : title, cover: cover.isNotEmpty ? cover : m.coverNormal),
      chapters: chapters,
    );
  }

  @override
  Future<List<String>> pages(String link) async {
    final d = await doc(link);
    final seen = <String>{};
    final out = <String>[];
    for (final img in d.querySelectorAll('img')) {
      final src = _cleanCover(img.attributes['data-src'] ?? img.attributes['src'], abs);
      if (src.isEmpty) continue;
      final low = src.toLowerCase();
      if (low.contains('/ads/') ||
          low.contains('/background/') ||
          low.contains('/cover/') ||
          low.contains('logo') ||
          low.contains('avatar') ||
          low.contains('icon')) {
        continue;
      }
      if (seen.add(src)) out.add(src);
    }
    return out;
  }
}
