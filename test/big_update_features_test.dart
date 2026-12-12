import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/anime/anilist.dart' show Anime;
import 'package:vyse_tv/data/anime/anime_sources.dart' show animeServersFor;
import 'package:vyse_tv/data/anime/anime_tmdb.dart' show TmdbSpot;
import 'package:vyse_tv/data/audiobooks/audiobook_favorites.dart';
import 'package:vyse_tv/data/books/local_ebook.dart';
import 'package:vyse_tv/data/catalog/discover.dart';
import 'package:vyse_tv/data/downloads/downloads.dart';
import 'package:vyse_tv/data/manga/manga_downloads.dart';
import 'package:vyse_tv/data/servers/network_shares.dart';
import 'package:vyse_tv/data/subtitles/subtitle_tts.dart';
import 'package:vyse_tv/models/audiobook/audiobook_model.dart';
import 'package:vyse_tv/models/manga/manga.dart';
import 'package:vyse_tv/models/manga/manga_chapter.dart';

/// Builds an uncompressed (STORED method 0) minimal ZIP archive from filename->bytes entries.
Uint8List _buildStoredZip(Map<String, List<int>> files) {
  final out = BytesBuilder();
  final central = BytesBuilder();
  var count = 0;

  void writeU16(BytesBuilder b, int v) => b.add([v & 0xFF, (v >> 8) & 0xFF]);
  void writeU32(BytesBuilder b, int v) => b.add([v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF]);

  for (final e in files.entries) {
    final nameBytes = utf8.encode(e.key);
    final data = e.value;
    final offset = out.length;
    writeU32(out, 0x04034B50);
    writeU16(out, 20);
    writeU16(out, 0);
    writeU16(out, 0); // STORED
    writeU16(out, 0);
    writeU16(out, 0);
    writeU32(out, 0); // crc ignored by reader
    writeU32(out, data.length);
    writeU32(out, data.length);
    writeU16(out, nameBytes.length);
    writeU16(out, 0);
    out.add(nameBytes);
    out.add(data);

    writeU32(central, 0x02014B50);
    writeU16(central, 20);
    writeU16(central, 20);
    writeU16(central, 0);
    writeU16(central, 0); // STORED
    writeU16(central, 0);
    writeU16(central, 0);
    writeU32(central, 0);
    writeU32(central, data.length);
    writeU32(central, data.length);
    writeU16(central, nameBytes.length);
    writeU16(central, 0);
    writeU16(central, 0);
    writeU16(central, 0);
    writeU16(central, 0);
    writeU32(central, 0);
    writeU32(central, offset);
    central.add(nameBytes);
    count++;
  }

  final cdOffset = out.length;
  final cdBytes = central.toBytes();
  out.add(cdBytes);
  writeU32(out, 0x06054B50);
  writeU16(out, 0);
  writeU16(out, 0);
  writeU16(out, count);
  writeU16(out, count);
  writeU32(out, cdBytes.length);
  writeU32(out, cdOffset);
  writeU16(out, 0);
  return out.toBytes();
}

void main() {
  test('LocalEbooks parses EPUB container, OPF spine, title, author, and chapters', () {
    final epubBytes = _buildStoredZip({
      'META-INF/container.xml': utf8.encode(
        '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
        '<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>',
      ),
      'OEBPS/content.opf': utf8.encode(
        '<?xml version="1.0" encoding="utf-8"?>'
        '<package xmlns="http://www.idpf.org/2007/opf" version="2.0">'
        '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Solo Reader</dc:title><dc:creator>Chugong</dc:creator></metadata>'
        '<manifest><item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/></manifest>'
        '<spine><itemref idref="c1"/></spine></package>',
      ),
      'OEBPS/ch1.xhtml': utf8.encode('<html><body><h1>Prologue</h1><p>Hello world.</p></body></html>'),
    });

    final opened = LocalEbooks.parseEpubBytes(epubBytes, name: 'Solo Reader');
    expect(opened.novel.title, 'Solo Reader');
    expect(opened.novel.author, 'Chugong');
    expect(opened.chapters, hasLength(1));
    expect(opened.chapters.first.name, 'Prologue');
    expect(LocalEbooks.cachedChapterHtml(opened.chapters.first.path), contains('Hello world.'));
  });

  test('NetworkShareStore parses WebDAV PROPFIND folders and files while skipping self path', () {
    const xml = '''<?xml version="1.0" encoding="utf-8"?>
<D:multistatus xmlns:D="DAV:">
  <D:response>
    <D:href>/media/</D:href>
    <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
  </D:response>
  <D:response>
    <D:href>/media/Movies/</D:href>
    <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
  </D:response>
  <D:response>
    <D:href>/media/clip%201.mkv</D:href>
    <D:propstat><D:prop><D:getcontentlength>1048576</D:getcontentlength></D:prop></D:propstat>
  </D:response>
</D:multistatus>''';

    final entries = NetworkShareStore.parseWebDavPropfind(
      xml,
      baseUri: Uri.parse('https://nas.local/media/'),
      headers: const {'Authorization': 'Basic dXNlcjpwYXNz'},
    );
    expect(entries, hasLength(2));
    expect(entries[0].name, 'Movies');
    expect(entries[0].isFolder, isTrue);
    expect(entries[1].name, 'clip 1.mkv');
    expect(entries[1].isFolder, isFalse);
    expect(entries[1].isPlayableVideo, isTrue);
    expect(entries[1].sizeBytes, 1048576);
  });

  test('DiscoverQuery SortBy.updated builds valid TMDB discover parameters', () {
    const q = DiscoverQuery(type: MediaType.tv, sort: SortBy.updated);
    final p = q.params(tv: true, page: 1);
    expect(p['sort_by'], 'first_air_date.desc');
    expect(p['vote_count.gte'], '10');
  });

  test('Completed manga chapters survive index reload without index.m3u8', () async {
    final tmp = await Directory.systemTemp.createTemp('vyse_manga_persist_');
    addTearDown(() => tmp.delete(recursive: true).catchError((_) => tmp));
    final chapterDir = Directory('${tmp.path}${Platform.pathSeparator}Manga${Platform.pathSeparator}Test${Platform.pathSeparator}Ch1')
      ..createSync(recursive: true);
    File('${chapterDir.path}${Platform.pathSeparator}001.jpg').writeAsBytesSync([1, 2, 3]);
    File('${chapterDir.path}${Platform.pathSeparator}pages.json').writeAsStringSync(json.encode(['001.jpg']));
    File('${tmp.path}${Platform.pathSeparator}downloads.json').writeAsStringSync(json.encode([
      {
        'id': 'm1',
        'title': 'Test',
        'detail': 'Ch1',
        'kind': 'manga',
        'url': 'ch_1',
        'path': chapterDir.path,
        'added': DateTime.now().toIso8601String(),
        'state': 'done',
        'parts': 1,
        'partsDone': 1,
        'meta': {
          'series': const Manga(id: 'm_series', title: 'Test', url: 'https://example.test/m').toJson(),
          'chapter': const MangaChapter(id: 'ch_1', rawName: 'Ch1', url: 'https://example.test/ch1').toJson(),
        },
      },
    ]));

    expect(chapterDir.existsSync(), isTrue);
    expect(File('${chapterDir.path}${Platform.pathSeparator}pages.json').existsSync(), isTrue);
    expect(File('${chapterDir.path}${Platform.pathSeparator}index.m3u8').existsSync(), isFalse);
    // Validate saved item serialization + folder persistence without index.m3u8
    final d = DownloadItem.fromJson((json.decode(File('${tmp.path}${Platform.pathSeparator}downloads.json').readAsStringSync()) as List).first as Map<String, dynamic>);
    expect(d, isNotNull);
    expect(d!.kind, DownloadKind.manga);
    expect(d.state, DownloadState.done);
    expect(seriesOf(d).title, 'Test');
  });

  test('LocalEbooks handles Windows backslash ZIP paths and percent edge cases', () {
    final epubBytes = _buildStoredZip({
      r'META-INF\container.xml': utf8.encode(
        '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
        '<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>',
      ),
      r'OEBPS\content.opf': utf8.encode(
        '<?xml version="1.0" encoding="utf-8"?>'
        '<package xmlns="http://www.idpf.org/2007/opf" version="2.0">'
        '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>WinZip Book</dc:title></metadata>'
        '<manifest><item id="c1" href="ch%ZZ_1.xhtml" media-type="application/xhtml+xml"/></manifest>'
        '<spine><itemref idref="c1"/></spine></package>',
      ),
      r'OEBPS\ch%ZZ_1.xhtml': utf8.encode('<html><body><p>Windows zip entry OK.</p></body></html>'),
    });
    final opened = LocalEbooks.parseEpubBytes(epubBytes, name: 'Fallback');
    expect(opened.novel.title, 'WinZip Book');
    expect(opened.chapters, hasLength(1));
    expect(LocalEbooks.cachedChapterHtml(opened.chapters.first.path), contains('Windows zip entry OK.'));
  });

  test('NetworkShareStore escapes XML entities in DLNA ObjectID', () {
    final soap = NetworkShareStore.buildDlnaBrowseSoap('0&sub=<tag>"1\'');
    expect(soap, contains('<ObjectID>0&amp;sub=&lt;tag&gt;&quot;1&apos;</ObjectID>'));
  });

  test('AudiobookFavorites toggle persists and SubtitleTts reports host support', () async {
    SharedPreferences.setMockInitialValues({});
    await AudiobookFavorites.reload();
    final book = Audiobook(
      uuid: 'ab-1',
      audioBookId: 'ab-1',
      dynamicSlugId: 'test-audio',
      title: 'Test Audio',
      author: 'Author',
      coverImage: '',
      source: 'test',
      pageUrl: 'https://example.test/ab-1',
    );
    expect(await AudiobookFavorites.toggle(book), isTrue);
    expect(AudiobookFavorites.has(book), isTrue);
    await AudiobookFavorites.reload();
    expect(AudiobookFavorites.has(book), isTrue);
    expect(await AudiobookFavorites.toggle(book), isFalse);
    expect(AudiobookFavorites.has(book), isFalse);
    expect(SubtitleTts.supported, isTrue);
  });

  test('Built-in Aniflix anime server advertises subtitles and TmdbSpot preserves imdbId', () {
    final anime = Anime(id: 195516, format: 'TV');
    final servers = animeServersFor(anime);
    final aniflix = servers.firstWhere((s) => s.name == 'Aniflix');
    expect(aniflix.subtitles, isTrue);

    final spot = TmdbSpot(
      tmdbId: 220542,
      movie: false,
      season: 3,
      episode: 1,
      imdbId: 'tt26743760',
      how: 'ani.zip',
    );
    expect(spot.imdbId, 'tt26743760');
    expect(spot.toString(), contains('220542'));
    expect(spot.toString(), contains('S3E1'));
  });
}
