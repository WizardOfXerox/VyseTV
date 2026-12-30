// Audiobooks in Downloads: each chapter a numbered sound file in the book's own folder, once, and
// a saved book's list with room for the chapters that aren't here.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/audiobooks/audiobook_downloads.dart';
import 'package:vyse_tv/data/downloads/downloads.dart';
import 'package:vyse_tv/models/audiobook/audiobook_model.dart';

class _Real extends HttpOverrides {}

class _Paths extends PathProviderPlatform {
  _Paths(this.dir);
  final String dir;
  @override
  Future<String?> getTemporaryPath() async => dir;
  @override
  Future<String?> getApplicationSupportPath() async => dir;
  @override
  Future<String?> getApplicationDocumentsPath() async => dir;
  @override
  Future<String?> getDownloadsPath() async => dir;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a book: numbered files in its folder, each once; one that is gone; the rest later', () async {
    HttpOverrides.global = _Real();
    final tmp = Directory.systemTemp.createTempSync('vyse_books_');
    PathProviderPlatform.instance = _Paths(tmp.path);
    SharedPreferences.setMockInitialValues({});
    await AppSettings.initialize();
    final host = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    host.listen((req) async {
      final gone = req.uri.path.contains('gone');
      req.response
        ..headers.contentType = gone ? ContentType.html : ContentType('audio', 'mpeg')
        ..add(gone ? '<html>gone</html>'.codeUnits : List.filled(4000, req.uri.path.length));
      await req.response.close();
    });
    addTearDown(() => host.close(force: true));
    final d = Downloads.instance;
    await d.initialize();
    final book = Audiobook(uuid: 'u1', audioBookId: 'a1', dynamicSlugId: 's1', title: 'He Who: Fights?', coverImage: '', source: 'x', pageUrl: 'https://books.test/1');
    final at = 'http://127.0.0.1:${host.port}';
    final chapters = [
      AudiobookChapter(title: 'Opening', url: '$at/1.mp3'),
      AudiobookChapter(title: 'Two / Three', url: '$at/2.M4B?t=9'),
      AudiobookChapter(title: 'Lost', url: '$at/gone'),
      AudiobookChapter(title: 'Last', url: '$at/4.mp3'),
    ];
    expect(await downloadBook(book, chapters, which: [0, 1, 2]), 3);
    expect(await downloadBook(book, chapters, which: [0]), 0, reason: 'once');
    bool still() => d.items.any((i) => i.state == DownloadState.queued || i.state == DownloadState.running);
    for (var i = 0; i < 900 && still(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    final saved = savedBooks()['u1']!;
    expect([for (final s in saved) s.bookChapter], [0, 1, 2]);
    final names = [for (final s in saved) s.path.split(Platform.pathSeparator).last];
    expect(names[0], '01 - Opening.mp3');
    expect(names[1], allOf(startsWith('02 - Two'), endsWith('.m4b')));
    expect(File(saved[0].path).lengthSync(), 4000);
    expect(File(saved[0].path).parent.path, File(saved[1].path).parent.path);
    expect(File(saved[0].path).parent.parent.path, endsWith('Audiobooks'));
    expect(saved[2].state, DownloadState.failed);
    expect(saved[2].error, contains('chapter'));
    expect(d.savedBookChapter('u1', 0), saved[0]);
    expect(d.savedBookChapter('u1', 2), isNull);
    expect(bookOf(saved[0]).title, 'He Who: Fights?');
    final list = chaptersOf(saved);
    expect(list, hasLength(4));
    expect([list[0].title, list[3].title, list[3].url], ['Opening', 'Chapter 4', '']);
    for (final s in saved) {
      await d.remove(s);
    }
    expect(savedBooks(), isEmpty);
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  }, timeout: const Timeout(Duration(minutes: 1)));
}
