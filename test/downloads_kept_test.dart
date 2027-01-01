// What was downloaded is still in Downloads after the app is closed and opened again. Manga
// chapters were not (a tester, 2027-01-01): their pages stayed on the device and the list
// forgot them.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/downloads/downloads.dart';
import 'package:vyse_tv/data/manga/manga_downloads.dart';

void main() {
  late Directory dir;
  final all = Downloads.instance;
  final sep = Platform.pathSeparator;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.initialize();
  });
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('vyse_dl_kept_');
    all.useFolder(dir);
  });
  tearDown(() async {
    await all.debugSaveNow(); // (one may still be writing)
    await Future<void>.delayed(const Duration(milliseconds: 100));
    all.debugSet(const []);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  /// A chapter as a download leaves it on the device.
  String chapter(String series, String name) {
    final d = Directory('${dir.path}${sep}Manga$sep$series$sep$name')..createSync(recursive: true);
    for (final p in ['001.jpg', '002.jpg']) {
      File('${d.path}$sep$p').writeAsBytesSync(List.filled(100, 7));
    }
    File('${d.path}${sep}pages.json').writeAsStringSync(json.encode(['001.jpg', '002.jpg']));
    return d.path;
  }

  Map<String, Object?> item(String path, {String kind = 'manga', String url = 'site:ch-223'}) => {
    'id': '1', 'title': 'The Greatest Estate Developer', 'detail': 'Chapter 223', 'kind': kind, 'url': url,
    'path': path, 'added': '2026-12-30T10:00:00', 'state': 'done', 'parts': 2, 'partsDone': 2, 'received': 200, 'total': 200,
    'meta': {'series': {'id': 'site:estate', 'title': 'The Greatest Estate Developer', 'url': ''}, 'chapter': {'id': url, 'name': 'Chapter 223', 'url': '', 'number': 223}},
  };
  void saved(List<Map<String, Object?>> items) => File('${dir.path}${sep}downloads.json').writeAsStringSync(json.encode(items));
  List<Map> written() => (json.decode(File('${dir.path}${sep}downloads.json').readAsStringSync()) as List).cast<Map>();

  test('a manga chapter is there after a restart, and opens', () async {
    saved([item(chapter('The Greatest Estate Developer', 'Chapter 223'))]);
    await all.debugRestart();
    expect(all.items.map((d) => d.detail), ['Chapter 223']);
    expect(await all.chapterPages('site:ch-223'), hasLength(2));
  });

  test('chapters the list already forgot are found again by their folders, once', () async {
    chapter('The Greatest Estate Developer', 'Chapter 223');
    chapter('The Greatest Estate Developer', 'Chapter 224');
    chapter('Another One', 'Chapter 1');
    Directory('${dir.path}${sep}Manga${sep}Another One${sep}Chapter 2').createSync(); // (never finished)
    await all.debugRestart();
    await all.debugRestart();
    expect(all.items, hasLength(3));
    final series = savedSeries();
    expect(series, hasLength(2));
    final estate = series.values.firstWhere((l) => l.length == 2);
    expect(estate.map((d) => d.detail), ['Chapter 223', 'Chapter 224']);
    expect(seriesOf(estate.first).title, 'The Greatest Estate Developer');
    expect(await all.chapterPages(chapterOf(estate.first).id), hasLength(2));
  });

  test('downloading a found chapter again keeps its pages and gives it its record', () async {
    final path = chapter('The Greatest Estate Developer', 'Chapter 223');
    await all.debugRestart();
    await all.add(DownloadRequest(
      title: 'The Greatest Estate Developer', detail: 'Chapter 223', kind: DownloadKind.manga, url: 'site:ch-223',
      meta: (item(path)['meta']! as Map).cast<String, Object?>(),
    ));
    expect(all.items, hasLength(1));
    expect(all.items.single.path, path);
    expect(all.items.single.state, DownloadState.done);
    expect(await all.chapterPages('site:ch-223'), hasLength(2));
    // the list lost altogether: the record beside the pages brings it back whole
    File('${dir.path}${sep}downloads.json').deleteSync();
    await all.debugRestart();
    expect(all.items.single.url, 'site:ch-223');
  });

  test("an iPhone's folder after an update", () {
    const now = '/var/mobile/Containers/Data/Application/NEW-1/Documents';
    expect(Downloads.inHomeNow('/var/mobile/Containers/Data/Application/OLD-9/Documents/Downloads/Film.mp4', now), '$now/Downloads/Film.mp4');
    expect(Downloads.inHomeNow('/storage/emulated/0/Download/VyseTV/Film.mp4', now), '/storage/emulated/0/Download/VyseTV/Film.mp4');
  });

  test('a file deleted outside the app leaves the list; one on a drive taken out waits for it', () async {
    final film = File('${dir.path}${sep}Film.mp4');
    final usb = '${dir.path}${sep}usb${sep}Other.mp4';
    saved([
      {...item(film.path, kind: 'file', url: 'http://a.test/1'), 'id': 'gone'},
      {...item(usb, kind: 'file', url: 'http://a.test/2'), 'id': 'away'},
      {...item(chapter('S', 'Chapter 1'), url: 'x'), 'id': 'here'},
    ]);
    await all.debugRestart();
    expect(all.items.map((d) => d.id), ['here']);
    all.remember(all.items.single, const Duration(seconds: 1), const Duration(seconds: 9));
    await all.debugSaveNow();
    expect(written().map((j) => j['id']), unorderedEquals(['here', 'away']));
    File(usb)..createSync(recursive: true)..writeAsStringSync('film');
    await all.debugRestart();
    expect(all.items.map((d) => d.id), unorderedEquals(['here', 'away']));
  });
}
