// Plugin repository files in the shapes VyseTV reads (lib/data/sources/plugins/js_plugins.dart):
// a "plugins" list written as a scraper list (entries with a `filename`, no `url`), as
// WizardOfXerox's VyseTV-Extensions writes its All Scrapers bundle, is read as a scraper list.
// With VYSE_EXT_DIR set to a folder holding that repository's four bundle files, they are read too.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/sources/plugins/js_plugins.dart';

const _base = 'https://raw.githubusercontent.com/WizardOfXerox/VyseTV-Extensions/main/';

void main() {
  test('a "plugins" list of filename entries is read as a scraper list', () {
    const text = '''
{"name": "Bundle", "plugins": [
  {"id": "kissasian", "name": "KissAsian", "filename": "kissasian/kissasian.js", "enabled": true,
   "supportedTypes": ["series", "movie"], "resources": ["catalog", "meta", "stream"],
   "catalogs": [{"id": "k", "name": "Korean Drama", "type": "series", "extra": [{"name": "search"}]}]},
  {"id": "xoxocomic", "name": "XoxoComic", "filename": "xoxocomic/xoxocomic.js", "supportedTypes": ["manga"]},
  {"id": "off", "name": "Off", "filename": "off/off.js", "enabled": false}
]}''';
    final r = parseRepoFile(text, '${_base}manifest.json');
    expect(r.name, 'Bundle');
    expect([for (final p in r.plugins) p.id], ['kissasian', 'xoxocomic'], reason: 'one its maker turned off is left out');
    expect(r.plugins.first.url, '${_base}kissasian/kissasian.js');
    expect(r.plugins.first.scraper, isTrue);
    expect(r.plugins.first.catalogs, isNotEmpty);
    expect(r.plugins[1].comic, isTrue);
  });

  test('a "plugins" list with urls is still a repo.json', () {
    final r = parseRepoFile('{"name": "Novels", "plugins": [{"id": "nb", "name": "NovelBuddy", "url": "nb/nb.js", "novel": true}]}', '${_base}novels.json');
    expect(r.plugins.single.url, '${_base}nb/nb.js');
    expect(r.plugins.single.novel, isTrue);
    expect(r.plugins.single.scraper, isFalse);
  });

  test('isPluginRepo accepts Cloudstream pluginLists and parseRepoFile rejects binary .cs3 archives clearly', () {
    expect(isPluginRepo({'name': 'CS Repo', 'pluginLists': ['https://example.com/plugins.json']}), isTrue);

    const cs3Only = '[{"name": "Sora", "internalName": "Sora", "url": "https://example.com/Sora.cs3", "tvTypes": ["Movie", "TvSeries"], "apiVersion": 1}]';
    expect(isPluginRepo(jsonDecode(cs3Only)), isTrue);
    expect(
      () => parseRepoFile(cs3Only, 'https://example.com/plugins.json'),
      throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('.cs3'))),
    );

    const csJs = '[{"name": "JS Provider", "internalName": "jsprov", "url": "https://example.com/jsprov.js", "tvTypes": ["TvSeries", "AnimeMovie"], "language": "en"}]';
    final parsed = parseRepoFile(csJs, 'https://example.com/plugins.json');
    expect(parsed.plugins.single.id, 'jsprov');
    expect(parsed.plugins.single.types, containsAll(['tv', 'anime']));
  });

  final dir = Platform.environment['VYSE_EXT_DIR'];
  test('VyseTV-Extensions: every bundle reads', () {
    for (final (file, want) in const [('manifest.json', 8), ('sfw.json', 5), ('shorts.json', 2), ('novels.json', 1)]) {
      final r = parseRepoFile(File('$dir${Platform.pathSeparator}$file').readAsStringSync(), '$_base$file');
      // ignore: avoid_print
      print('$file: "${r.name}" ${r.plugins.length} plugins: ${[for (final p in r.plugins) '${p.name}${p.comic ? ' (comic)' : ''}${p.novel ? ' (novel)' : ''} ${p.catalogs.length} catalogs'].join(', ')}');
      expect(r.plugins.length, want, reason: file);
    }
  }, skip: dir == null ? 'set VYSE_EXT_DIR to read the live files' : false);
}
