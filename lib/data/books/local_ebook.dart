import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:xml/xml.dart';

import '../../models/manga/manga.dart';
import '../../models/manga/manga_chapter.dart';
import '../../models/novel/novel.dart';
import '../novel/novel_plugins.dart' show NovelSource;

/// Lightweight ZIP entry extracted from the Central Directory (supports STORED 0 and DEFLATE 8).
class ZipEntry {
  const ZipEntry({
    required this.name,
    required this.method,
    required this.compressedSize,
    required this.uncompressedSize,
    required this.localHeaderOffset,
  });

  final String name;
  final int method;
  final int compressedSize;
  final int uncompressedSize;
  final int localHeaderOffset;
}

/// Pure-Dart ZIP archive reader backed by `dart:io` `ZLibCodec(raw: true)`.
class ZipArchive {
  ZipArchive._(this._bytes, this._entries);

  final Uint8List _bytes;
  final Map<String, ZipEntry> _entries;

  Iterable<String> get names => _entries.keys;

  static ZipArchive parse(Uint8List bytes) {
    final len = bytes.length;
    if (len < 22) throw const FormatException('Not a valid ZIP archive (too small)');
    final data = ByteData.sublistView(bytes);
    // Scan backward up to 65 KB for End of Central Directory signature 0x06054b50.
    final minOff = len > 65557 ? len - 65557 : 0;
    var eocd = -1;
    for (var i = len - 22; i >= minOff; i--) {
      if (bytes[i] == 0x50 && bytes[i + 1] == 0x4B && bytes[i + 2] == 0x05 && bytes[i + 3] == 0x06) {
        eocd = i;
        break;
      }
    }
    if (eocd < 0) throw const FormatException('ZIP end-of-central-directory record missing');
    final count = data.getUint16(eocd + 10, Endian.little);
    final cdSize = data.getUint32(eocd + 12, Endian.little);
    final cdOffset = data.getUint32(eocd + 16, Endian.little);
    if (cdOffset + cdSize > len) throw const FormatException('ZIP central directory exceeds file length');

    final entries = <String, ZipEntry>{};
    var pos = cdOffset;
    for (var i = 0; i < count && pos + 46 <= cdOffset + cdSize; i++) {
      if (data.getUint32(pos, Endian.little) != 0x02014B50) break;
      final method = data.getUint16(pos + 10, Endian.little);
      final compSize = data.getUint32(pos + 20, Endian.little);
      final uncompSize = data.getUint32(pos + 24, Endian.little);
      final nameLen = data.getUint16(pos + 28, Endian.little);
      final extraLen = data.getUint16(pos + 30, Endian.little);
      final commentLen = data.getUint16(pos + 32, Endian.little);
      final localOff = data.getUint32(pos + 42, Endian.little);
      if (compSize == 0xFFFFFFFF || uncompSize == 0xFFFFFFFF || localOff == 0xFFFFFFFF) {
        throw const FormatException('ZIP64 archives over 4 GB are not supported');
      }
      final nameStart = pos + 46;
      if (nameStart + nameLen > len) break;
      final name = utf8.decode(bytes.sublist(nameStart, nameStart + nameLen), allowMalformed: true).replaceAll(r'\', '/');
      entries[name] = ZipEntry(
        name: name,
        method: method,
        compressedSize: compSize,
        uncompressedSize: uncompSize,
        localHeaderOffset: localOff,
      );
      pos = nameStart + nameLen + extraLen + commentLen;
    }
    return ZipArchive._(bytes, entries);
  }

  Uint8List? readBytes(String name) {
    final norm = name.replaceAll(r'\', '/');
    final e = _entries[norm] ??
        _entries.entries.where((kv) => kv.key.toLowerCase() == norm.toLowerCase()).firstOrNull?.value;
    if (e == null) return null;
    final off = e.localHeaderOffset;
    if (off + 30 > _bytes.length) return null;
    final data = ByteData.sublistView(_bytes);
    if (data.getUint32(off, Endian.little) != 0x04034B50) return null;
    final nameLen = data.getUint16(off + 26, Endian.little);
    final extraLen = data.getUint16(off + 28, Endian.little);
    final start = off + 30 + nameLen + extraLen;
    final end = start + e.compressedSize;
    if (end > _bytes.length) return null;
    final raw = Uint8List.sublistView(_bytes, start, end);
    if (e.method == 0) return raw;
    if (e.method == 8) return Uint8List.fromList(ZLibCodec(raw: true).decode(raw));
    throw UnsupportedError('Unsupported ZIP compression method ${e.method} in ${e.name}');
  }

  String? readString(String name) {
    final b = readBytes(name);
    return b == null ? null : utf8.decode(b, allowMalformed: true);
  }
}

/// Loaded local EPUB ready to open directly inside [NovelReaderPage].
class OpenedEpub {
  const OpenedEpub({required this.source, required this.novel, required this.chapters});
  final NovelSource source;
  final Novel novel;
  final List<NovelChapter> chapters;
}

/// Loaded local CBZ archive ready to open directly inside [MangaReaderPage].
class OpenedCbz {
  const OpenedCbz({required this.manga, required this.chapters});
  final Manga manga;
  final List<MangaChapter> chapters;
}

/// Opens local `.epub` books and `.cbz` comic archives purely in Dart with no native dependencies.
abstract final class LocalEbooks {
  static const _epubSource = NovelSource(
    repoUrl: 'local-epub://library',
    pluginId: 'local-epub',
    name: 'Local EPUB',
    lang: 'en',
  );

  static final _epubHtmlByChapter = <String, String>{};
  static final _cbzPagesByChapter = <String, List<String>>{};

  static String? cachedChapterHtml(String path) => _epubHtmlByChapter[path];
  static List<String>? cachedComicPages(String chapterId) => _cbzPagesByChapter[chapterId];

  static Future<OpenedEpub> openEpubFile(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) throw FileSystemException('EPUB file not found', filePath);
    final bytes = await file.readAsBytes();
    final zip = await compute(ZipArchive.parse, bytes);
    return _buildEpub(filePath, p.basenameWithoutExtension(filePath), zip);
  }

  @visibleForTesting
  static OpenedEpub parseEpubBytes(Uint8List bytes, {String name = 'Book'}) {
    final zip = ZipArchive.parse(bytes);
    return _buildEpub('memory://$name', name, zip);
  }

  static OpenedEpub _buildEpub(String filePath, String fallbackTitle, ZipArchive zip) {
    var opfPath = '';
    final container = zip.readString('META-INF/container.xml');
    if (container != null) {
      try {
        final doc = XmlDocument.parse(container);
        opfPath = doc.findAllElements('rootfile').firstOrNull?.getAttribute('full-path') ?? '';
      } catch (_) {}
    }
    if (opfPath.isEmpty) {
      opfPath = zip.names.firstWhere((n) => n.toLowerCase().endsWith('.opf'), orElse: () => '');
    }
    if (opfPath.isEmpty) throw const FormatException('Not a valid EPUB: missing package .opf manifest');

    final opfRaw = zip.readString(opfPath);
    if (opfRaw == null) throw FormatException('Missing OPF entry $opfPath');
    final opf = XmlDocument.parse(opfRaw);
    final opfDir = p.posix.dirname(opfPath);

    final title = opf
            .findAllElements('*')
            .where((e) => e.localName == 'title')
            .map((e) => e.innerText.trim())
            .firstWhere((t) => t.isNotEmpty, orElse: () => fallbackTitle);
    final author = opf
        .findAllElements('*')
        .where((e) => e.localName == 'creator')
        .map((e) => e.innerText.trim())
        .firstWhere((t) => t.isNotEmpty, orElse: () => '');

    final manifest = <String, String>{};
    for (final item in opf.findAllElements('*').where((e) => e.localName == 'item')) {
      final id = item.getAttribute('id') ?? '';
      final href = item.getAttribute('href') ?? '';
      if (id.isNotEmpty && href.isNotEmpty) manifest[id] = _safeDecodeFull(href);
    }

    final spineHrefs = <String>[];
    for (final ref in opf.findAllElements('*').where((e) => e.localName == 'itemref')) {
      final idref = ref.getAttribute('idref') ?? '';
      final href = manifest[idref];
      if (href != null) spineHrefs.add(href);
    }
    if (spineHrefs.isEmpty) {
      spineHrefs.addAll(manifest.values.where((h) => h.endsWith('.xhtml') || h.endsWith('.html') || h.endsWith('.htm')));
    }
    if (spineHrefs.isEmpty) throw const FormatException('No readable chapters found inside EPUB');

    final bookKey = _fnv1aHex(filePath);
    final chapters = <NovelChapter>[];
    for (var i = 0; i < spineHrefs.length; i++) {
      final rel = spineHrefs[i].split('#').first;
      final full = opfDir == '.' || opfDir.isEmpty ? rel : p.posix.normalize(p.posix.join(opfDir, rel));
      final html = zip.readString(full) ?? zip.readString(rel);
      if (html == null || html.trim().isEmpty) continue;
      final chapKey = 'local-epub://$bookKey/$i/${Uri.encodeComponent(rel)}';
      _epubHtmlByChapter[chapKey] = html;
      final heading = RegExp(r'<h[1-3][^>]*>(.*?)</h[1-3]>|<title[^>]*>(.*?)</title>', caseSensitive: false, dotAll: true)
          .firstMatch(html);
      final rawTitle = (heading?.group(1) ?? heading?.group(2) ?? '').replaceAll(RegExp(r'<[^>]+>'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
      final chapName = rawTitle.isNotEmpty && rawTitle.toLowerCase() != title.toLowerCase()
          ? rawTitle
          : 'Chapter ${chapters.length + 1}';
      chapters.add(NovelChapter(name: chapName, path: chapKey, chapterNumber: chapters.length + 1.0));
    }

    if (chapters.isEmpty) throw const FormatException('EPUB chapters contained no text content');
    return OpenedEpub(
      source: _epubSource,
      novel: Novel(
        id: 'local-epub:$bookKey',
        title: title,
        path: filePath,
        sourceRepo: _epubSource.repoUrl,
        sourcePluginId: _epubSource.pluginId,
        sourceName: _epubSource.name,
        author: author,
      ),
      chapters: chapters,
    );
  }

  static const _imageExt = {'.jpg', '.jpeg', '.png', '.webp', '.gif', '.bmp'};

  /// Extracts a local `.cbz` archive's images to temporary storage and opens in [MangaReaderPage].
  static Future<OpenedCbz> openCbzFile(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) throw FileSystemException('CBZ file not found', filePath);
    final bytes = await file.readAsBytes();
    final zip = await compute(ZipArchive.parse, bytes);

    final imageNames = [
      for (final name in zip.names)
        if (!name.endsWith('/') && _imageExt.contains(p.extension(name).toLowerCase())) name,
    ]..sort((a, b) => _naturalCompare(a, b));
    if (imageNames.isEmpty) throw const FormatException('No images found in CBZ archive');

    final tmp = await getTemporaryDirectory();
    final key = '${_fnv1aHex(filePath)}_${bytes.length}';
    final outDir = Directory(p.join(tmp.path, 'vyse_cbz', key));
    if (!await outDir.exists()) await outDir.create(recursive: true);

    final pageUris = <String>[];
    for (var i = 0; i < imageNames.length; i++) {
      final imgName = imageNames[i];
      final ext = p.extension(imgName).toLowerCase();
      final target = File(p.join(outDir.path, '${(i + 1).toString().padLeft(4, '0')}$ext'));
      if (!await target.exists()) {
        final raw = zip.readBytes(imgName);
        if (raw == null || raw.isEmpty) continue;
        await target.writeAsBytes(raw);
      }
      pageUris.add(Uri.file(target.path).toString());
    }
    if (pageUris.isEmpty) throw const FormatException('Could not extract images from CBZ archive');

    final chId = 'local-cbz:$key';
    _cbzPagesByChapter[chId] = pageUris;
    final title = p.basenameWithoutExtension(filePath);
    return OpenedCbz(
      manga: Manga(id: 'local-cbz-series:$key', title: title, url: filePath),
      chapters: [MangaChapter(id: chId, rawName: title, url: filePath, number: 1)],
    );
  }

  static int _naturalCompare(String a, String b) {
    final re = RegExp(r'(\d+|\D+)');
    final ma = re.allMatches(a.toLowerCase()).map((m) => m.group(0)!).toList();
    final mb = re.allMatches(b.toLowerCase()).map((m) => m.group(0)!).toList();
    final n = ma.length < mb.length ? ma.length : mb.length;
    for (var i = 0; i < n; i++) {
      final na = int.tryParse(ma[i]);
      final nb = int.tryParse(mb[i]);
      final cmp = na != null && nb != null ? na.compareTo(nb) : ma[i].compareTo(mb[i]);
      if (cmp != 0) return cmp;
    }
    return ma.length.compareTo(mb.length);
  }

  static String _safeDecodeFull(String s) {
    try {
      return Uri.decodeFull(s);
    } catch (_) {
      return s;
    }
  }

  static String _fnv1aHex(String s) {
    var h = 0x811c9dc5;
    for (final b in utf8.encode(s)) {
      h ^= b;
      h = (h * 0x01000193) & 0xFFFFFFFF;
    }
    return h.toRadixString(16).padLeft(8, '0');
  }
}
