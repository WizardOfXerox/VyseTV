// Reads the app's source for the texts of its interface: every tr(), trAs(), trn(), trSpans() and trAround(),
// and the constant tables named in const_texts.txt. No package needed.
// Used by update.dart (writes the language files) and test/lang_test.dart (checks them).
import 'dart:io';

/// One text of the interface: its line in a language file, its English, and whether it counts.
class LangText {
  LangText(this.key, this.english, this.where, {this.one});
  final String key;
  final String english;

  /// `lib/file.dart:12`.
  final String where;

  /// The singular of a text with a count in it (trn), null for the others.
  final String? one;
}

class LangScan {
  /// Every text, by key, in the order of the files.
  final texts = <String, LangText>{};

  /// What the scan can't read: a tr() of a text that isn't written there, a table that is gone.
  final problems = <String>[];

  void _add(LangText t) {
    final had = texts[t.key];
    if (had == null) {
      texts[t.key] = t;
    } else if (had.one == null && t.one != null) {
      texts[t.key] = t;
    } else if (had.english != t.english && had.key == had.english) {
      // (the line is a text of its own: a trAs beside it shares its translation)
    } else if (had.english != t.english && t.key != t.english) {
      problems.add('${t.where}: "${t.key}" is also ${had.where}, with another English text');
    }
  }
}

/// Scans [root] (the project's folder).
LangScan scanProject(String root) {
  final scan = LangScan();
  final files = Directory('$root/lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart')).toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  final rules = <(String, List<String>)>[];
  for (final line in File('$root/tool/lang/const_texts.txt').readAsLinesSync()) {
    final l = line.startsWith('key: ') ? line : line.trimRight();
    if (l.trim().isEmpty || l.startsWith('#')) continue;
    if (l.startsWith('key: ')) {
      scan._add(LangText(l.substring(5), l.substring(5), 'tool/lang/const_texts.txt'));
      continue;
    }
    final p = l.trim().split(RegExp(r'\s+'));
    rules.add((p.first, p.sublist(1)));
  }
  final met = <String>{};
  for (final f in files) {
    final path = f.path.replaceAll(r'\', '/').split('/lib/').last;
    // (the backend's own code: its texts aren't the interface's to change)
    if (path.startsWith('services/') || path.startsWith('models/') || path == 'core/lang.dart') {
      if (path != 'core/lang.dart') continue;
    }
    final source = f.readAsStringSync();
    final wanted = [for (final r in rules) if (source.contains(r.$1.split(':').last)) r];
    if (wanted.isEmpty && !source.contains(RegExp(r'\btr(n|As|Spans|Around)?\('))) continue;
    final reader = _Reader(source)..read();
    for (final tokens in reader.parts) {
      _calls(scan, tokens, 'lib/$path', reader);
      for (final r in wanted) {
        if (_table(scan, tokens, r.$1, r.$2, 'lib/$path', reader)) met.add(r.$1);
      }
    }
  }
  for (final r in rules) {
    if (!met.contains(r.$1)) scan.problems.add('const_texts.txt: nothing found for "${r.$1}"');
  }
  return scan;
}

// ── tr(), trAs(), trn(), trSpans(), trAround() ──

void _calls(LangScan scan, List<_Token> t, String path, _Reader r) {
  for (var i = 0; i + 1 < t.length; i++) {
    final name = t[i].word;
    if (!const {'tr', 'trAs', 'trn', 'trSpans', 'trAround'}.contains(name) || t[i + 1].mark != '(') continue;
    if (i > 0 && (t[i - 1].mark == '.' || t[i - 1].word == 'String' || t[i - 1].mark == '>')) continue;
    final where = '$path:${r.line(t[i].at)}';
    final args = _arguments(t, i + 1);
    List<_Token> at(int n) => n < args.length ? args[n].$2 : const [];
    switch (name) {
      case 'tr' || 'trSpans' || 'trAround':
        for (final text in _said(at(0), where, scan)) {
          scan._add(LangText(text, text, where));
        }
      case 'trAs':
        final key = _said(at(0), where, scan), text = _said(at(1), where, scan);
        if (key.length == 1 && text.length == 1) scan._add(LangText(key.single, text.single, where));
      case 'trn':
        final one = _said(at(1), where, scan), other = _said(at(2), where, scan);
        if (one.length == 1 && other.length == 1) scan._add(LangText(other.single, other.single, where, one: one.single));
    }
  }
}

/// The texts an argument can be: one, or the two of `a ? 'one' : 'other'`. None for a value: it is
/// a text of a table or a "key:" line of const_texts.txt.
List<String> _said(List<_Token> arg, String where, LangScan scan) {
  if (arg.length == 1 && arg.single.text != null) return [if (!arg.single.filled) arg.single.text!];
  final q = arg.indexWhere((x) => x.mark == '?');
  if (q < 0) return const [];
  return [
    for (var i = q + 1; i < arg.length; i++)
      if (arg[i].text != null && !arg[i].filled && const {'?', ':'}.contains(arg[i - 1].mark) && (i + 1 == arg.length || arg[i + 1].mark == ':')) arg[i].text!,
  ];
}

// ── the tables of const_texts.txt ──

bool _table(LangScan scan, List<_Token> t, String rule, List<String> which, String path, _Reader r) {
  void add(_Token x) {
    if (x.text!.trim().isEmpty || !x.text!.contains(RegExp('[A-Za-z]'))) return;
    scan._add(LangText(x.text!, x.text!, '$path:${r.line(x.at)}'));
  }

  // (a text, or either of the two of `Platform.isIOS ? 'one' : 'other'`)
  void addAll(List<_Token> arg) {
    for (final x in arg) {
      if (x.text != null && !x.filled) add(x);
    }
  }

  void pick(List<(String?, List<_Token>)> args) {
    var n = 0;
    for (final (name, arg) in args) {
      if (name == null) {
        if (which.contains('$n')) addAll(arg);
        n++;
      } else if (which.contains(name)) {
        addAll(arg);
      }
    }
  }

  var found = false;
  if (rule.startsWith('enum:')) {
    final name = rule.substring(5);
    for (var i = 0; i + 1 < t.length; i++) {
      if (t[i].word != 'enum' || t[i + 1].word != name) continue;
      var at = i + 2;
      while (at < t.length && t[at].mark != '{') {
        at++;
      }
      at++;
      while (at < t.length && t[at].mark != ';' && t[at].mark != '}') {
        if (t[at].word != null && at + 1 < t.length && t[at + 1].mark == '(') {
          pick(_arguments(t, at + 1));
          found = true;
          at = _close(t, at + 1);
        }
        at++;
      }
    }
  } else if (rule.startsWith('var:')) {
    final name = rule.substring(4);
    for (var i = 0; i + 1 < t.length; i++) {
      if (t[i].word != name || t[i + 1].mark != '=') continue;
      found = true;
      var end = i + 2, depth = 0;
      while (end < t.length && (depth > 0 || t[end].mark != ';')) {
        if (_opens.contains(t[end].mark)) depth++;
        if (_closes.contains(t[end].mark)) depth--;
        end++;
      }
      final said = t.sublist(i + 2, end);
      if (which.contains('*')) {
        for (var k = 0; k < said.length; k++) {
          // (a map's keys are names, its values the texts)
          if (said[k].text != null && !said[k].filled && !(k + 1 < said.length && said[k + 1].mark == ':')) add(said[k]);
        }
      } else {
        for (var k = 0; k < said.length; k++) {
          if (said[k].mark != '(') continue;
          final args = _arguments(said, k);
          var n = 0;
          for (final (field, arg) in args) {
            if (field == null ? which.contains('*$n') : which.contains(field)) addAll(arg);
            if (field == null) n++;
          }
        }
      }
    }
  } else {
    for (var i = 0; i + 1 < t.length; i++) {
      if (t[i].word != rule || t[i + 1].mark != '(') continue;
      final args = _arguments(t, i + 1);
      // (not its own constructor)
      if (args.any((a) => a.$2.any((x) => x.word == 'this' || x.word == 'required'))) continue;
      found = true;
      pick(args);
    }
  }
  return found;
}

const _opens = {'(', '[', '{'}, _closes = {')', ']', '}'};

int _close(List<_Token> t, int open) {
  var depth = 0;
  for (var i = open; i < t.length; i++) {
    if (_opens.contains(t[i].mark)) depth++;
    if (_closes.contains(t[i].mark) && --depth == 0) return i;
  }
  return t.length - 1;
}

/// The arguments between the bracket at [open] and its end: (name, what it is).
List<(String?, List<_Token>)> _arguments(List<_Token> t, int open) {
  final end = _close(t, open);
  final out = <(String?, List<_Token>)>[];
  var now = <_Token>[];
  void done() {
    if (now.isEmpty) return;
    final named = now.length > 1 && now[0].word != null && now[1].mark == ':';
    out.add(named ? (now[0].word, now.sublist(2)) : (null, now));
    now = [];
  }

  var depth = 0;
  for (var i = open + 1; i < end; i++) {
    if (_opens.contains(t[i].mark)) depth++;
    if (_closes.contains(t[i].mark)) depth--;
    if (depth == 0 && t[i].mark == ',') {
      done();
    } else {
      now.add(t[i]);
    }
  }
  done();
  return out;
}

// ── reading Dart ──

class _Token {
  _Token(this.at, {this.word, this.mark, this.text, this.filled = false});
  final int at;
  final String? word;
  final String? mark;
  final String? text;

  /// A text with a ${value} in it.
  final bool filled;
}

/// Cuts a file into words, marks and texts. The code inside a text's `${}` is a part of its own.
class _Reader {
  _Reader(this.s);
  final String s;
  final parts = <List<_Token>>[];
  List<int>? _lines;

  int line(int at) {
    final l = _lines ??= [for (var i = 0; i < s.length; i++) if (s.codeUnitAt(i) == 10) i];
    var a = 0, b = l.length;
    while (a < b) {
      final m = (a + b) >> 1;
      l[m] < at ? a = m + 1 : b = m;
    }
    return a + 1;
  }

  void read() => _code(0, false);

  static final _word = RegExp(r'[A-Za-z_$][\w$]*'), _number = RegExp(r'\d[\w.]*');

  int _code(int i, bool inside) {
    final out = <_Token>[];
    parts.add(out);
    var depth = 0;
    while (i < s.length) {
      final c = s[i];
      if (c.trim().isEmpty) {
        i++;
      } else if (s.startsWith('//', i)) {
        i = s.indexOf('\n', i);
        if (i < 0) break;
      } else if (s.startsWith('/*', i)) {
        final e = s.indexOf('*/', i);
        i = e < 0 ? s.length : e + 2;
      } else if (c == "'" || c == '"' || (c == 'r' && i + 1 < s.length && (s[i + 1] == "'" || s[i + 1] == '"') && (i == 0 || !RegExp(r'[\w$]').hasMatch(s[i - 1])))) {
        i = _text(i, out);
      } else if (_word.matchAsPrefix(s, i) case final m?) {
        out.add(_Token(i, word: m[0]));
        i = m.end;
      } else if (_number.matchAsPrefix(s, i) case final m?) {
        out.add(_Token(i, word: m[0]));
        i = m.end;
      } else {
        if (inside && c == '}' && depth == 0) return i + 1;
        if (c == '{') depth++;
        if (c == '}') depth--;
        final two = i + 1 < s.length ? s.substring(i, i + 2) : c;
        final mark = const {'==', '=>', '!=', '<=', '>=', '??', '?.', '..'}.contains(two) ? two : c;
        out.add(_Token(i, mark: mark));
        i += mark.length;
      }
    }
    return i;
  }

  int _text(int from, List<_Token> out) {
    var i = from;
    final raw = s[i] == 'r';
    if (raw) i++;
    final q = s[i];
    final end = s.startsWith(q * 3, i) ? q * 3 : q;
    i += end.length;
    final b = StringBuffer();
    var filled = false;
    while (i < s.length && !s.startsWith(end, i)) {
      final c = s[i];
      if (!raw && c == r'\') {
        final n = s[i + 1];
        if (n == 'u') {
          final m = RegExp(r'u\{([0-9a-fA-F]+)\}|u([0-9a-fA-F]{4})').matchAsPrefix(s, i + 1)!;
          b.writeCharCode(int.parse(m[1] ?? m[2]!, radix: 16));
          i = m.end;
          continue;
        }
        b.write(const {'n': '\n', 't': '\t', 'r': '\r'}[n] ?? n);
        i += 2;
      } else if (!raw && c == r'$') {
        filled = true;
        if (s[i + 1] == '{') {
          i = _code(i + 2, true);
        } else {
          i = _word.matchAsPrefix(s, i + 1)?.end ?? i + 1;
        }
      } else {
        b.write(c);
        i++;
      }
    }
    // Two texts one after the other are one.
    final last = out.isEmpty ? null : out.last;
    if (last?.text != null) {
      out[out.length - 1] = _Token(last!.at, text: last.text! + b.toString(), filled: last.filled || filled);
    } else {
      out.add(_Token(from, text: b.toString(), filled: filled));
    }
    return i + end.length;
  }
}
