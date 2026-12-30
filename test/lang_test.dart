// The interface's languages (assets/lang, lib/core/lang.dart): that every file has every text with
// its placeholders and its plural forms, that a missing one falls back to English, and that no
// text was left in the code outside tr().
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/lang.dart';

import '../tool/lang/scan.dart';

/// What a file says about itself.
const _about = {'@language', '@direction'};

final _slot = RegExp(r'\{(\w+)\}');
Set<String> _slots(String s) => {for (final m in _slot.allMatches(s)) m[1]!};

Map<String, Object?> _file(String code) => Lang.parse(File('assets/lang/$code.json').readAsStringSync());

void main() {
  final scan = scanProject('.');
  final others = [
    for (final f in Directory('assets/lang').listSync())
      if (f.path.endsWith('.json') && !f.path.endsWith('en.json')) f.uri.pathSegments.last.replaceAll('.json', ''),
  ];

  tearDown(() => Lang.put('en', const {}));

  test('the scan reads the whole app', () {
    expect(scan.problems, isEmpty);
    expect(scan.texts.length, greaterThan(4000));
  });

  test('en.json has every text of the app, and nothing else', () {
    final en = _file('en')..removeWhere((k, _) => _about.contains(k));
    expect(scan.texts.keys.toSet().difference(en.keys.toSet()), isEmpty, reason: 'run: dart run tool/lang/update.dart');
    expect(en.keys.toSet().difference(scan.texts.keys.toSet()), isEmpty, reason: 'run: dart run tool/lang/update.dart');
    for (final t in scan.texts.values) {
      expect(en[t.key], t.one == null ? t.english : {'one': t.one, 'other': t.english}, reason: t.where);
    }
  });

  for (final code in others) {
    test('$code.json has every text, with its placeholders and forms', () {
      final file = _file(code);
      expect(file['@language'], isA<String>());
      final wrong = <String>[];
      for (final t in scan.texts.values) {
        final v = file[t.key];
        final want = _slots('${t.english}${t.one ?? ''}');
        if (v == null || v == '') {
          wrong.add('missing: ${t.key}');
        } else if (v is String) {
          if (_slots(v).difference(want).isNotEmpty) wrong.add('unknown placeholder: ${t.key}');
          if (t.one == null && want.difference(_slots(v)).isNotEmpty) wrong.add('lost a placeholder: ${t.key}');
        } else if (v is Map) {
          if (t.one == null) wrong.add('has forms, but no count: ${t.key}');
          if ('${v['other'] ?? ''}'.isEmpty) wrong.add('no "other": ${t.key}');
          for (final form in v.values) {
            if (_slots('$form').difference(want).isNotEmpty) wrong.add('unknown placeholder: ${t.key}');
          }
        }
      }
      expect(wrong, isEmpty);
      expect([for (final k in file.keys) if (!_about.contains(k) && !scan.texts.containsKey(k)) k], isEmpty);
    });
  }

  test("the user's own three words", () {
    final ar = _file('ar');
    expect([ar['Vyse'], ar['Home'], ar['Discover']], ['فايس', 'الواجهة', 'اكتشف']);
  });

  test('looking a text up: the language, then English, never blank', () {
    expect(tr('Home'), 'Home');
    expect(tr('Hello {name}', {'name': 'Sam'}), 'Hello Sam');
    expect(trn(1, '{n} film', '{n} films'), '1 film');
    expect(trn(3, '{n} film', '{n} films'), '3 films');
    Lang.put('fr', const {'Home': 'Accueil', 'Empty': '', '{n} films': {'one': '{n} film (fr)', 'other': '{n} films (fr)'}});
    expect(tr('Home'), 'Accueil');
    expect(tr('Empty'), 'Empty');
    expect(tr('Not there'), 'Not there');
    expect(trn(1, '{n} film', '{n} films'), '1 film (fr)');
    expect(Lang.rtl, isFalse);
    expect(tracking(-1), -1);
    expect(Lang.inEnglish(() => tr('Home')), 'Home');
  });

  test("Arabic: its six plural forms, its direction, and what isn't its own kept apart", () {
    Lang.put('ar', _file('ar'));
    expect(Lang.direction, TextDirection.rtl);
    expect(tracking(-1), 0);
    String n(int i) => trn(i, '{n} episode', '{n} episodes');
    expect([n(0), n(1), n(2), n(3), n(11), n(100)], ['لا حلقات', 'حلقة واحدة', 'حلقتان', '3 حلقات', '11 حلقة', '100 حلقة']);
    expect(own('Dune (2021)'), '\u2066Dune (2021)\u2069');
    // (each part of a line by itself, a number with its unit; a name's own dot is left alone)
    expect(own('جاهز · 300 MB'), '\u2067جاهز\u2069 · \u2066300 MB\u2069');
    expect(own('جاهز · \u2066A · B\u2069'), '\u2067جاهز\u2069 · \u2066\u2066A · B\u2069\u2069');
    expect(own('كثيب'), 'كثيب');
    expect(own('Episode 5'), tr('Episode {n}', {'n': 5}));
    expect(onwardKey == backwardKey, isFalse);
  });

  test("a language's own name is read from the top of its file", () {
    Uint8List bytes(String s) => Uint8List.fromList(utf8.encode(s));
    for (final code in others) {
      expect(Lang.nameIn(File('assets/lang/$code.json').readAsBytesSync()), _file(code)['@language'], reason: code);
    }
    // the top alone: the rest is never read, so a file cut there still has its name
    expect(Lang.nameIn(bytes('{"@language": "日本語", "Home": "${'ホ' * 3000}')), '日本語');
    expect(Lang.nameIn(bytes(r'{"@language" : "A \"b\""}')), 'A "b"');
    // somewhere else in the file, or not there
    expect(Lang.nameIn(bytes('{"Home": "${'x' * 5000}", "@language": "Français"}')), 'Français');
    expect(Lang.nameIn(bytes('{"Home": "x"}')), isNull);
  });

  testWidgets('the list: only the language in use until it is asked for, then every file', (t) async {
    expect(Lang.languages.value.map((l) => l.code), ['en']);
    await t.runAsync(() async {
      await Lang.start();
      expect(Lang.languages.value.map((l) => l.code), ['en'], reason: 'nothing more is read at the start');
      await Lang.findNames();
    });
    expect({for (final l in Lang.languages.value) l.code: l.name}, {'en': 'English', for (final c in others) c: _file(c)['@language']});
  });

  test('a file that is broken is refused, not shown', () {
    expect(() => Lang.parse('{"Home": "x",}'), throwsFormatException);
  });

  test('no text is written in the code outside tr()', () {
    // A sentence, or a word that starts with a capital, given straight to what shows or says it.
    final shown = RegExp(
      r'''(?:\bText\(|\b(?:tooltip|title|subtitle|label|hint|hintText|labelText|helperText|semanticLabel|body|message|text|action|blurb): )(?:const )?(['"])((?:(?!\1)[^\\\n]|\\.)*)\1''',
    );
    final word = RegExp(r'[A-Za-z]{2}');
    final allowed = {
      for (final l in File('tool/lang/plain_texts.txt').readAsLinesSync())
        if (l.trim().isNotEmpty && !l.startsWith('#')) l.trimRight(),
    };
    final found = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      final path = f.path.replaceAll(r'\', '/').split('lib/').last;
      if (!path.endsWith('.dart') || path.startsWith('services/') || path.startsWith('models/')) continue;
      if (!path.startsWith('screens/') && !path.startsWith('widgets/') && !path.startsWith('data/phone_edit')) continue;
      final lines = f.readAsLinesSync();
      for (final (i, line) in lines.indexed) {
        if (line.trimLeft().startsWith('//')) continue;
        for (final m in shown.allMatches(line)) {
          final text = m[2]!.replaceAll(RegExp(r'\$\{[^}]*(\}|$)|\$\w+'), '');
          if (!word.hasMatch(text)) continue;
          if (scan.texts.containsKey(m[2]) || allowed.contains(m[2])) continue; // (a table's: shown through tr)
          found.add('$path:${i + 1}: ${m[2]}');
        }
      }
    }
    expect(found, isEmpty, reason: 'write it as tr(\'…\'), or list it in tool/lang/plain_texts.txt if it is a name');
  });
}
