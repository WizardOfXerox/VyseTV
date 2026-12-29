// Brings the language files up to date with the app's texts:
//
//   dart run tool/lang/update.dart          writes assets/lang/en.json, and in every other file adds
//                                           the lines it lacks (empty: English shows until they are
//                                           filled) and takes out the ones the app no longer has
//   dart run tool/lang/update.dart --check  changes nothing, only says what is missing
import 'dart:convert';
import 'dart:io';

import 'scan.dart';

void main(List<String> args) {
  final check = args.contains('--check');
  final scan = scanProject('.');
  scan.problems.forEach(stdout.writeln);
  final english = <String, Object?>{
    '@language': 'English',
    for (final t in scan.texts.values) t.key: t.one == null ? t.english : {'one': t.one, 'other': t.english},
  };
  final folder = Directory('assets/lang');
  if (!check) _write(File('${folder.path}/en.json'), english);
  stdout.writeln('en: ${scan.texts.length} texts');

  for (final f in folder.listSync().whereType<File>().where((f) => f.path.endsWith('.json')).toList()..sort((a, b) => a.path.compareTo(b.path))) {
    final code = f.uri.pathSegments.last.replaceAll('.json', '');
    if (code == 'en') continue;
    final had = (json.decode(f.readAsStringSync()) as Map).cast<String, Object?>();
    bool empty(Object? v) => v == null || v == '' || (v is Map && (v['other'] ?? '') == '');
    final missing = [for (final k in scan.texts.keys) if (empty(had[k])) k];
    final gone = [for (final k in had.keys) if (!_about(k) && !scan.texts.containsKey(k)) k];
    stdout.writeln('$code: ${missing.length} to translate, ${gone.length} no longer in the app');
    for (final k in missing.take(20)) {
      stdout.writeln('  + ${jsonEncode(k)}');
    }
    for (final k in gone.take(20)) {
      stdout.writeln('  - ${jsonEncode(k)}');
    }
    if (check) continue;
    _write(f, {
      for (final e in had.entries)
        if (_about(e.key)) e.key: e.value,
      for (final t in scan.texts.values) t.key: had[t.key] ?? (t.one == null ? '' : {'one': '', 'other': ''}),
    });
  }
}

/// One text to a line, so a language file reads (and compares) line by line.
void _write(File f, Map<String, Object?> texts) =>
    f.writeAsStringSync('{\n${texts.entries.map((e) => '  ${jsonEncode(e.key)}: ${jsonEncode(e.value)}').join(',\n')}\n}\n');

/// What a file says about itself, rather than a text.
bool _about(String key) => key == '@language' || key == '@direction';
