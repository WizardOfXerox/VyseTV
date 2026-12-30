import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

import '../../core/lang.dart';
import '../../models/novel/novel.dart';
import 'novel_plugins.dart' show NovelSource;

/// EPUB files of your own, read in the Novels reader beside what the novel plugins find. A
/// reader, 2026-12-12: "Reading ePUBS from Local Storage. Adding the option to use epubs we
/// download ourselves would be great".
///
/// A book added is copied into the app's own folder (the file picked may be on a cloud drive,
/// or in a cache Android empties), read for its name, author, cover and chapters, and kept in a
/// list on this device ([items]). To the rest of Novels it is a novel like any other, from a
/// source of its own ([source]): Continue reading, Favorites, the reader's settings and its
/// translation all work on it. Its chapters are the files of the book in reading order (the
/// "spine"), named by its table of contents where that names them.
///
/// Nothing of it leaves the device: what the account keeps of a book you read is its name and
/// where you are, and pictures are addressed as `vyse-book://`, never by a path.
abstract final class LocalEpubs {
  static const repo = 'local:epub';
  static const pluginId = 'epub';
  static const source = NovelSource(repoUrl: repo, pluginId: pluginId, name: 'Your EPUB files');

  /// The address of a picture inside an added book: `vyse-book://<book>/<file>`.
  static const scheme = 'vyse-book://';

  static const _key = 'device.epubs';

  /// The largest book taken, so a wrong file picked is not copied for minutes.
  static const maxBytes = 400 * 1024 * 1024;

  static bool owns(Novel n) => n.sourceRepo == repo;
  static bool isSource(NovelSource s) => s.repoUrl == repo;

  /// The books added on this device, the newest first.
  static final items = ValueNotifier<List<Novel>>(const []);

  static Directory? _root;

  /// For tests: the folder books are kept in, in place of the app's own.
  @visibleForTesting
  static Directory? debugRoot;

  static Future<Directory> _folder() async {
    final known = debugRoot ?? _root;
    if (known != null) return known;
    final base = await getApplicationSupportDirectory();
    return _root = Directory(p.join(base.path, 'epubs'));
  }

  static Future<void>? _initFuture;

  /// Reads the list of books (main.dart, as the app starts). Calling directly reloads from disk.
  static Future<void> initialize() => _initFuture = _doInitialize();

  static Future<void> _ensureInitialized() => _initFuture ??= _doInitialize();

  static Future<void> _doInitialize() async {
    await _folder();
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      final decoded = raw == null || raw.isEmpty ? const <Object?>[] : jsonDecode(raw);
      items.value = [
        if (decoded is List)
          for (final e in decoded) ?Novel.fromJson(e),
      ];
    } catch (_) {
      items.value = const [];
    }
  }

  static Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode([for (final n in items.value) n.toJson()]));
  }

  /// The file a `vyse-book://` address names, or null (the folder isn't known yet, or the
  /// address is not one of these). For the image widget, which builds without waiting.
  static File? fileFor(String url) {
    final root = debugRoot ?? _root;
    if (root == null || !url.startsWith(scheme)) return null;
    final rest = url.substring(scheme.length);
    final slash = rest.indexOf('/');
    if (slash <= 0) return null;
    final book = rest.substring(0, slash), name = rest.substring(slash + 1);
    if (!_plain(book) || !_plain(name)) return null;
    return File(p.join(root.path, book, name));
  }

  // (a name with nothing in it that could leave its folder)
  static bool _plain(String s) => s.isNotEmpty && !s.contains('..') && RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(s);

  static String _bookFile(Directory root, String book) => p.join(root.path, book, 'book.epub');

  /// Adds the EPUB at [path] (a file the person picked): copied in, read, and put first in
  /// [items]. The same file added again is the same book. Throws an [EpubException] with words
  /// for the person when it isn't an EPUB that can be read.
  static Future<Novel> add(String path) async {
    await _ensureInitialized();
    final picked = File(path);
    if (!picked.existsSync()) throw EpubException(tr("That file isn't there any more."));
    final size = picked.lengthSync();
    if (size > maxBytes) throw EpubException(tr('That file is too big to be a book.'));
    if (size < 64) throw EpubException(tr("That file is empty, or isn't an EPUB."));
    final root = await _folder();
    final book = 'b${_hash('${p.basename(path).toLowerCase()}|$size')}';
    final dir = Directory(p.join(root.path, book))..createSync(recursive: true);
    final kept = File(_bookFile(root, book));
    try {
      if (!kept.existsSync() || kept.lengthSync() != size) await picked.copy(kept.path);
      final read = await compute(_readBook, (file: kept.path, folder: dir.path, book: book));
      final novel = Novel(
        id: 'epub:$book',
        title: read.title.isEmpty ? p.basenameWithoutExtension(path) : read.title,
        path: book,
        sourceRepo: repo,
        sourcePluginId: pluginId,
        sourceName: 'EPUB',
        cover: read.cover == null ? '' : '$scheme$book/${read.cover}',
        author: read.author,
        summary: read.summary,
        genres: read.genres,
      );
      items.value = [novel, ...items.value.where((n) => n.id != novel.id)];
      await _save();
      return novel;
    } on EpubException {
      _forget(dir);
      rethrow;
    } catch (_) {
      _forget(dir);
      throw EpubException(tr("That file couldn't be read as an EPUB."));
    }
  }

  static void _forget(Directory dir) {
    try {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } catch (_) {}
  }

  /// Takes [n] off the device: its file, its pictures, its place in [items].
  static Future<void> remove(Novel n) async {
    if (!owns(n) || !_plain(n.path)) return;
    await _ensureInitialized();
    final root = await _folder();
    _forget(Directory(p.join(root.path, n.path)));
    items.value = [...items.value.where((e) => e.id != n.id)];
    await _save();
  }

  /// Whether [n]'s file is on this device (a book read on another one is in Continue reading
  /// here too, by name only).
  static Future<bool> has(Novel n) async {
    if (!_plain(n.path)) return false;
    return File(_bookFile(await _folder(), n.path)).existsSync();
  }

  /// [n] with its chapters, as a plugin's details are.
  static Future<NovelDetails> details(Novel n) async {
    if (!await has(n)) throw EpubException(tr("This book's file isn't on this device. Add the EPUB again to read it here."));
    final root = await _folder();
    final read = await compute(_readBook, (file: _bookFile(root, n.path), folder: p.join(root.path, n.path), book: n.path));
    return NovelDetails(
      novel: n,
      chapters: [
        for (var i = 0; i < read.chapters.length; i++)
          NovelChapter(name: read.chapters[i].name, path: '${n.path}::${read.chapters[i].file}', chapterNumber: (i + 1).toDouble()),
      ],
      totalPages: 1,
    );
  }

  /// A chapter's text as the reader takes it: the body of its page in the book, with its
  /// pictures taken out of the book and addressed where the reader can show them.
  static Future<String> chapterHtml(NovelChapter ch) async {
    final at = ch.path.indexOf('::');
    if (at <= 0) throw EpubException(tr("That chapter isn't in the book."));
    final book = ch.path.substring(0, at), file = ch.path.substring(at + 2);
    if (!_plain(book)) throw EpubException(tr("That chapter isn't in the book."));
    final root = await _folder();
    final epub = _bookFile(root, book);
    if (!File(epub).existsSync()) throw EpubException(tr("This book's file isn't on this device. Add the EPUB again to read it here."));
    return compute(_readChapter, (file: epub, folder: p.join(root.path, book), book: book, chapter: file));
  }

  static String _hash(String s) {
    var h = 2166136261;
    for (final b in utf8.encode(s)) {
      h = ((h ^ b) * 16777619) & 0xFFFFFFFF;
    }
    return h.toRadixString(16).padLeft(8, '0');
  }
}

/// Why a file could not be added or read, in words for the person.
class EpubException implements Exception {
  const EpubException(this.message);
  final String message;

  @override
  String toString() => message;
}

typedef EpubChapter = ({String name, String file});
typedef EpubBook = ({String title, String author, String summary, List<String> genres, String? cover, List<EpubChapter> chapters});

/// What an EPUB says of itself, read from its bytes. Public for the tests (the app reads books
/// on another isolate, through [LocalEpubs]).
@visibleForTesting
EpubBook readEpub(Archive zip, {void Function(String name, List<int> bytes)? keepCover}) => _read(zip, keepCover);

/// A chapter's body, with each picture handed to [keep] (its place in the book and its bytes),
/// which answers the address to show it by.
@visibleForTesting
String readEpubChapter(Archive zip, String chapter, String Function(String file, List<int> bytes) keep) => _chapter(zip, chapter, keep);

EpubBook _readBook(({String file, String folder, String book}) job) {
  final input = InputFileStream(job.file);
  try {
    final zip = ZipDecoder().decodeStream(input);
    return _read(zip, (name, bytes) => File(p.join(job.folder, name)).writeAsBytesSync(bytes));
  } finally {
    input.closeSync();
  }
}

String _readChapter(({String file, String folder, String book, String chapter}) job) {
  final input = InputFileStream(job.file);
  try {
    final zip = ZipDecoder().decodeStream(input);
    return _chapter(zip, job.chapter, (file, bytes) {
      final name = _pictureName(file);
      final out = File(p.join(job.folder, name));
      if (!out.existsSync()) out.writeAsBytesSync(bytes);
      return '${LocalEpubs.scheme}${job.book}/$name';
    });
  } finally {
    input.closeSync();
  }
}

// A picture's file name on the device: its place in the book, flattened to letters, digits,
// dots and dashes (two pictures called image1.jpg in two folders of a book stay two).
String _pictureName(String file) {
  final flat = file.replaceAll(RegExp(r'[^A-Za-z0-9.]+'), '-').replaceAll(RegExp(r'\.{2,}'), '.');
  final trimmed = flat.replaceAll(RegExp(r'^[-.]+'), '');
  return 'p-${trimmed.length > 80 ? trimmed.substring(trimmed.length - 80).replaceAll(RegExp(r'^[-.]+'), '') : trimmed}';
}

ArchiveFile? _entry(Archive zip, String name) {
  final hit = zip.find(name);
  if (hit != null && hit.isFile) return hit;
  // (some books write a name one way in their list and another in the zip)
  final lower = name.toLowerCase();
  for (final f in zip.files) {
    if (f.isFile && f.name.toLowerCase() == lower) return f;
  }
  return null;
}

String _text(ArchiveFile f) {
  final bytes = f.readBytes() ?? const <int>[];
  // (a byte order mark, and the odd book that is not UTF-8, must not stop it)
  return utf8.decode(bytes, allowMalformed: true).replaceFirst('﻿', '');
}

/// [href], as written in the file at [from], as a name in the zip.
String _resolve(String from, String href) {
  var h = href.split('#').first.split('?').first;
  try {
    h = Uri.decodeFull(h);
  } catch (_) {}
  if (h.startsWith('/')) return p.posix.normalize(h.substring(1));
  return p.posix.normalize(p.posix.join(p.posix.dirname(from), h));
}

XmlElement? _first(XmlNode node, String local) {
  for (final e in node.descendantElements) {
    if (e.name.local == local) return e;
  }
  return null;
}

Iterable<XmlElement> _all(XmlNode node, String local) => node.descendantElements.where((e) => e.name.local == local);

String _plainText(String s) => html_parser.parseFragment(s).text?.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';

EpubBook _read(Archive zip, void Function(String name, List<int> bytes)? keepCover) {
  final container = _entry(zip, 'META-INF/container.xml');
  if (container == null) throw EpubException(tr("That file isn't an EPUB."));
  final rootfile = _first(XmlDocument.parse(_text(container)), 'rootfile')?.getAttribute('full-path');
  final opfFile = rootfile == null ? null : _entry(zip, rootfile);
  if (rootfile == null || opfFile == null) throw EpubException(tr("That EPUB has no list of its contents."));
  if (_entry(zip, 'META-INF/encryption.xml') case final lock?) {
    // (fonts scrambled by the publisher are common and harmless: only text that is locked stops it)
    if (RegExp(r'\.x?html', caseSensitive: false).hasMatch(_text(lock))) {
      throw EpubException(tr('That EPUB is copy-protected (DRM), so its text can not be read.'));
    }
  }
  final opf = XmlDocument.parse(_text(opfFile));

  String meta(String local) => _first(opf, local)?.innerText.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';

  // what the book is made of: id -> its file, kind and notes
  final manifest = <String, ({String file, String type, String properties})>{};
  for (final item in _all(opf, 'item')) {
    final id = item.getAttribute('id'), href = item.getAttribute('href');
    if (id == null || href == null) continue;
    manifest[id] = (file: _resolve(rootfile, href), type: item.getAttribute('media-type') ?? '', properties: item.getAttribute('properties') ?? '');
  }

  // its pages in reading order
  final spineElement = _first(opf, 'spine');
  final pages = <String>[
    for (final ref in spineElement == null ? const <XmlElement>[] : _all(spineElement, 'itemref'))
      if (manifest[ref.getAttribute('idref')] case final m? when ref.getAttribute('linear') != 'no' && _entry(zip, m.file) != null) m.file,
  ];
  if (pages.isEmpty) throw EpubException(tr('That EPUB has no pages to read.'));

  // the names its table of contents gives them: EPUB 3's own page of links, else EPUB 2's list
  final names = <String, String>{};
  final nav = manifest.values.where((m) => m.properties.split(' ').contains('nav')).firstOrNull;
  if (nav != null && _entry(zip, nav.file) != null) {
    final doc = html_parser.parse(_text(_entry(zip, nav.file)!));
    final toc = doc.querySelectorAll('nav').where((n) => (n.attributes['epub:type'] ?? n.attributes['type'] ?? '').contains('toc')).firstOrNull ?? doc.body;
    for (final a in toc?.querySelectorAll('a[href]') ?? const []) {
      final name = a.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (name.isNotEmpty) names.putIfAbsent(_resolve(nav.file, a.attributes['href']!), () => name);
    }
  }
  if (names.isEmpty) {
    final ncx = manifest[spineElement?.getAttribute('toc')] ?? manifest.values.where((m) => m.type == 'application/x-dtbncx+xml').firstOrNull;
    if (ncx != null && _entry(zip, ncx.file) != null) {
      try {
        for (final point in _all(XmlDocument.parse(_text(_entry(zip, ncx.file)!)), 'navPoint')) {
          final label = point.childElements.where((e) => e.name.local == 'navLabel').firstOrNull;
          final src = point.childElements.where((e) => e.name.local == 'content').firstOrNull?.getAttribute('src');
          final name = label?.innerText.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
          if (src != null && name.isNotEmpty) names.putIfAbsent(_resolve(ncx.file, src), () => name);
        }
      } catch (_) {
        // (a list that doesn't read: the pages are still there, numbered)
      }
    }
  }

  var unnamed = 0;
  final chapters = <EpubChapter>[
    for (final file in pages) (name: names[file] ?? _pageName(file, ++unnamed), file: file),
  ];

  // its cover: named as such (EPUB 3), pointed at (EPUB 2), or the picture called cover
  String? cover;
  if (keepCover != null) {
    final coverId = _all(opf, 'meta').where((m) => m.getAttribute('name') == 'cover').firstOrNull?.getAttribute('content');
    final picture = manifest.values.where((m) => m.properties.split(' ').contains('cover-image')).firstOrNull ??
        manifest[coverId] ??
        manifest.values.where((m) => m.type.startsWith('image/') && p.posix.basename(m.file).toLowerCase().contains('cover')).firstOrNull;
    final entry = picture == null || !picture.type.startsWith('image/') && !_isPicture(picture.file) ? null : _entry(zip, picture.file);
    final bytes = entry?.readBytes();
    if (bytes != null && bytes.isNotEmpty) {
      final ext = p.posix.extension(picture!.file).toLowerCase();
      cover = 'cover${RegExp(r'^\.(jpe?g|png|gif|webp|bmp)$').hasMatch(ext) ? ext : '.jpg'}';
      keepCover(cover, bytes);
    }
  }

  return (
    title: meta('title'),
    author: meta('creator'),
    summary: _plainText(meta('description')),
    genres: [for (final s in _all(opf, 'subject')) if (s.innerText.trim().isNotEmpty) s.innerText.trim()].take(8).toList(),
    cover: cover,
    chapters: chapters,
  );
}

bool _isPicture(String file) => RegExp(r'\.(jpe?g|png|gif|webp|bmp)$', caseSensitive: false).hasMatch(file);

/// A page the table of contents doesn't name: what its file is called when that says something
/// ("cover", "titlepage", "copyright"), else "Part 3".
String _pageName(String file, int n) {
  final stem = p.posix.basenameWithoutExtension(file).toLowerCase();
  final known = {
    'cover': tr('Cover'),
    'titlepage': tr('Title page'),
    'title': tr('Title page'),
    'copyright': tr('Copyright'),
    'dedication': tr('Dedication'),
    'toc': tr('Contents'),
    'nav': tr('Contents'),
    'contents': tr('Contents'),
    'preface': tr('Preface'),
    'foreword': tr('Foreword'),
    'prologue': tr('Prologue'),
    'epilogue': tr('Epilogue'),
    'afterword': tr('Afterword'),
    'acknowledgments': tr('Acknowledgments'),
    'acknowledgements': tr('Acknowledgements'),
    'about': tr('About the author'),
  };
  return known[stem] ?? tr('Part {n}', {'n': n});
}

String _chapter(Archive zip, String chapter, String Function(String file, List<int> bytes) keep) {
  final entry = _entry(zip, chapter);
  if (entry == null) throw EpubException(tr("That chapter isn't in the book."));
  final doc = html_parser.parse(_text(entry));
  final body = doc.body;
  if (body == null) return '';
  for (final e in body.querySelectorAll('script, style, link, iframe, object, embed')) {
    e.remove();
  }
  String? picture(String? src) {
    if (src == null || src.trim().isEmpty || src.startsWith('data:') || src.contains('://')) return src;
    final file = _resolve(chapter, src.trim());
    if (!_isPicture(file)) return null;
    final bytes = _entry(zip, file)?.readBytes();
    return bytes == null || bytes.isEmpty ? null : keep(file, bytes);
  }

  for (final img in body.querySelectorAll('img')) {
    final at = picture(img.attributes['src']);
    at == null ? img.remove() : img.attributes['src'] = at;
  }
  // a picture drawn the SVG way (most covers and full-page illustrations): as a plain picture
  for (final svg in body.querySelectorAll('svg')) {
    // (its address is "xlink:href" in most books and plain "href" in newer ones)
    final image = svg.querySelector('image');
    final href = image?.attributes.entries.where((a) => '${a.key}'.split(':').last == 'href').firstOrNull?.value;
    final at = picture(href);
    if (at == null) {
      svg.remove();
    } else {
      svg.replaceWith(doc.createElement('img')..attributes['src'] = at);
    }
  }
  return body.innerHtml;
}
