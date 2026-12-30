// Open Library + Project Gutenberg (Gutendex) book catalog modeled after Caye's `caye.books` plugin.
// Uses official public JSON APIs with no API keys required:
// - Project Gutenberg (via Gutendex): https://gutendex.com/books/
// - Open Library Search: https://openlibrary.org/search.json

import 'dart:convert';

import 'package:http/http.dart' as http;

/// A public-domain or cataloged book returned by Project Gutenberg or Open Library.
class CatalogBook {
  const CatalogBook({
    required this.id,
    required this.source,
    required this.title,
    required this.authors,
    this.year,
    this.coverUrl,
    this.epubUrl,
    this.textUrl,
    this.htmlUrl,
    this.archiveId,
    this.languages = const [],
    this.subjects = const [],
    this.downloadCount,
  });

  final String id;
  final String source; // 'gutenberg' | 'openlibrary'
  final String title;
  final List<String> authors;
  final int? year;
  final String? coverUrl;
  final String? epubUrl;
  final String? textUrl;
  final String? htmlUrl;
  final String? archiveId;
  final List<String> languages;
  final List<String> subjects;
  final int? downloadCount;

  bool get isReadable =>
      (epubUrl != null && epubUrl!.isNotEmpty) ||
      (textUrl != null && textUrl!.isNotEmpty) ||
      (htmlUrl != null && htmlUrl!.isNotEmpty);

  String get authorLine => authors.isEmpty ? 'Unknown' : authors.join(', ');
}

/// Pure parser for Gutendex JSON responses (`https://gutendex.com/books/`).
List<CatalogBook> parseGutendexBooks(String jsonBody) {
  final root = jsonDecode(jsonBody);
  if (root is! Map<String, dynamic>) return const [];
  final results = root['results'];
  if (results is! List) return const [];
  final out = <CatalogBook>[];
  for (final raw in results) {
    if (raw is! Map) continue;
    final id = raw['id'];
    final title = '${raw['title'] ?? ''}'.trim();
    if (id == null || title.isEmpty) continue;
    final authors = <String>[];
    if (raw['authors'] is List) {
      for (final a in raw['authors'] as List) {
        if (a is Map && a['name'] != null) {
          final n = '${a['name']}'.trim();
          if (n.isNotEmpty) authors.add(n);
        }
      }
    }
    final formats = raw['formats'] is Map ? (raw['formats'] as Map) : const {};
    String? pickFormat(List<String> keys) {
      for (final k in keys) {
        final v = formats[k];
        if (v is String && v.startsWith('http')) return v;
      }
      return null;
    }

    final cover = pickFormat(const ['image/jpeg', 'image/png']);
    final epub = pickFormat(const ['application/epub+zip']);
    final text = pickFormat(const [
      'text/plain; charset=utf-8',
      'text/plain; charset=us-ascii',
      'text/plain',
    ]);
    final html = pickFormat(const ['text/html; charset=utf-8', 'text/html']);

    final langs = raw['languages'] is List
        ? [for (final l in raw['languages'] as List) '$l'.trim()].where((s) => s.isNotEmpty).toList()
        : const <String>[];
    final subjects = raw['subjects'] is List
        ? [for (final s in raw['subjects'] as List) '$s'.trim()].where((s) => s.isNotEmpty).take(6).toList()
        : const <String>[];

    out.add(CatalogBook(
      id: 'gutenberg:$id',
      source: 'gutenberg',
      title: title,
      authors: authors,
      coverUrl: cover,
      epubUrl: epub,
      textUrl: text,
      htmlUrl: html,
      languages: langs,
      subjects: subjects,
      downloadCount: (raw['download_count'] as num?)?.toInt(),
    ));
  }
  return out;
}

/// Pure parser for Open Library Search JSON (`https://openlibrary.org/search.json`).
List<CatalogBook> parseOpenLibrarySearch(String jsonBody) {
  final root = jsonDecode(jsonBody);
  if (root is! Map<String, dynamic>) return const [];
  final docs = root['docs'];
  if (docs is! List) return const [];
  final out = <CatalogBook>[];
  for (final raw in docs) {
    if (raw is! Map) continue;
    final key = '${raw['key'] ?? ''}'.trim();
    final title = '${raw['title'] ?? ''}'.trim();
    if (key.isEmpty || title.isEmpty) continue;
    final authors = raw['author_name'] is List
        ? [for (final a in raw['author_name'] as List) '$a'.trim()].where((s) => s.isNotEmpty).toList()
        : const <String>[];
    final coverId = (raw['cover_i'] as num?)?.toInt();
    final iaList = raw['ia'] is List ? (raw['ia'] as List) : const [];
    final iaId = iaList.isNotEmpty ? '${iaList.first}'.trim() : null;
    final cover = coverId != null
        ? 'https://covers.openlibrary.org/b/id/$coverId-M.jpg'
        : (iaId != null && iaId.isNotEmpty ? 'https://archive.org/services/img/$iaId' : null);
    final langs = raw['language'] is List
        ? [for (final l in raw['language'] as List) '$l'.trim()].where((s) => s.isNotEmpty).toList()
        : const <String>[];
    final subjects = raw['subject'] is List
        ? [for (final s in raw['subject'] as List) '$s'.trim()].where((s) => s.isNotEmpty).take(6).toList()
        : const <String>[];
    final gutenbergId = raw['id_project_gutenberg'] is List && (raw['id_project_gutenberg'] as List).isNotEmpty
        ? '${(raw['id_project_gutenberg'] as List).first}'.trim()
        : null;

    out.add(CatalogBook(
      id: 'openlibrary:$key',
      source: 'openlibrary',
      title: title,
      authors: authors,
      year: (raw['first_publish_year'] as num?)?.toInt(),
      coverUrl: cover,
      epubUrl: gutenbergId != null ? 'https://www.gutenberg.org/ebooks/$gutenbergId.epub.images' : null,
      textUrl: gutenbergId != null ? 'https://www.gutenberg.org/cache/epub/$gutenbergId/pg$gutenbergId.txt' : null,
      archiveId: iaId != null && iaId.isNotEmpty ? iaId : null,
      languages: langs,
      subjects: subjects,
    ));
  }
  return out;
}

/// Client for searching Project Gutenberg (public-domain readable books) and Open Library.
class OpenBooksClient {
  OpenBooksClient({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static const _ua = 'VyseTV/1.1 (+https://github.com/ayman700-UX/VyseTV)';

  Future<List<CatalogBook>> searchGutenberg(
    String query, {
    String? language,
    int page = 1,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final params = <String, String>{'page': '$page'};
    final q = query.trim();
    if (q.isNotEmpty) params['search'] = q;
    if (language != null && language.trim().isNotEmpty) params['languages'] = language.trim().toLowerCase();
    final uri = Uri.https('gutendex.com', '/books/', params);
    final res = await _client.get(uri, headers: const {'User-Agent': _ua}).timeout(timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) return const [];
    return parseGutendexBooks(res.body);
  }

  Future<List<CatalogBook>> searchOpenLibrary(
    String query, {
    int limit = 20,
    int page = 1,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final uri = Uri.https('openlibrary.org', '/search.json', {
      'q': q,
      'page': '$page',
      'limit': '$limit',
      'fields': 'key,title,author_name,first_publish_year,cover_i,ia,language,subject,id_project_gutenberg',
    });
    final res = await _client.get(uri, headers: const {'User-Agent': _ua}).timeout(timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) return const [];
    return parseOpenLibrarySearch(res.body);
  }

  void close() => _client.close();
}
