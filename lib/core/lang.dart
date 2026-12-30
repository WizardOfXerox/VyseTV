// The interface's language.
//
// ADDING A LANGUAGE: copy assets/lang/en.json to assets/lang/<code>.json (fr.json, tr.json,
// pt_BR.json), put your words on the right of each line and the language's own name after
// "@language". That is all: the app finds the file by itself and lists it in Settings >
// Appearance > Language. (assets/lang/README.md says the rest: values in braces, plurals.)
//
// In the code the English text is written where it is shown, and is also its key:
//
//   Text(tr('Home'))
//   Text(tr('Season {n}', {'n': season}))                   a value in the text
//   Text(trn(count, '{n} episode', '{n} episodes'))         a count: the file has its plural forms
//   Text(trAs('Light (of the app)', 'Light'))               one word that needs two translations
//
// What a file doesn't have is shown in English. Never build a sentence from translated pieces
// (word order differs), and never translate a string that is saved, compared or used as a key.
import 'dart:async';
import 'dart:convert';
import 'dart:math' show min;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/cupertino.dart' show CupertinoLocalizations, DefaultCupertinoLocalizations;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show DefaultMaterialLocalizations, MaterialLocalizations;
import 'package:flutter/services.dart' show AssetManifest, LogicalKeyboardKey, rootBundle;
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart' show Intl;

import '../data/app_settings.dart';

/// [text], in the interface's language. `{name}` in it is filled in from [values].
String tr(String text, [Map<String, Object?>? values]) => Lang._fill(Lang._text(text) ?? text, values);

/// The same for a [text] that needs a translation of its own here ("Light" the look, "Light" the
/// weight of a letter): [key] is its line in the file. English shows [text].
String trAs(String key, String text, [Map<String, Object?>? values]) => Lang._fill(Lang._text(key) ?? text, values);

/// A text with a count in it: [one] and [other] in English, whose `{n}` is [n] (written as
/// [values] has it, when it does: 1,204). In a language's file the line's key is [other] and its
/// value the language's plural forms (zero, one, two, few, many, other).
String trn(num n, String one, String other, [Map<String, Object?>? values]) {
  final all = {'n': n, ...?values};
  return Lang._fill(Lang._plural(other, n) ?? (n == 1 ? one : other), all);
}

/// The [texts] of a table by their names, each in the interface's language.
Map<K, String> trAll<K>(Map<K, String> texts) => {for (final e in texts.entries) e.key: tr(e.value)};

/// A text whose values are drawn their own way (a name in bold, a link): its pieces in the
/// language's order, [values] in the places of their `{name}`.
List<InlineSpan> trSpans(String text, Map<String, InlineSpan> values) {
  final t = Lang._text(text) ?? text;
  final out = <InlineSpan>[];
  var at = 0;
  for (final m in Lang._slot.allMatches(t)) {
    final span = values[m[1]];
    if (span == null) continue;
    if (m.start > at) out.add(TextSpan(text: t.substring(at, m.start)));
    out.add(span);
    at = m.end;
  }
  if (at < t.length) out.add(TextSpan(text: t.substring(at)));
  return out;
}

/// What a text has before and after its `{name}`, where a button goes in its place.
(String, String) trAround(String text, String name) {
  final t = Lang._text(text) ?? text;
  final at = t.indexOf('{$name}');
  return at < 0 ? (t, '') : (t.substring(0, at), t.substring(at + name.length + 2));
}

/// Letter spacing for the interface's language: [spacing], or none in a script whose letters are
/// joined (Arabic), where any would pull them apart or over each other.
double tracking(double spacing) => Lang.joined ? 0 : spacing;

/// The height of a line of a heading, as a share of its letters: [height], or more in a script
/// that goes further under and over its line (Arabic's dots and marks).
double leading(double height) => Lang.joined && height < 1.32 ? 1.32 : height;

/// A text that is not the interface's (a film's title, a person's name, a message), in an
/// interface written from right to left: it keeps its own order, so "Dune (2021)" isn't shown as
/// "(Dune (2021". As it is otherwise. The names a site gives when it has none ("Episode 5",
/// "Season 2", "Chapter 12") are the interface's words: those are translated.
String own(String text) => Lang._isolated(Lang._numbered(text));

/// [own] as a Text, which also cuts it at its own end: an English title too long for its place
/// ends in "…" on the right, with the lines still against the interface's edge.
Text ownText(
  String text, {
  Key? key,
  TextStyle? style,
  TextAlign? textAlign,
  int? maxLines,
  TextOverflow? overflow,
  bool? softWrap,
  TextScaler? textScaler,
  StrutStyle? strutStyle,
  TextWidthBasis? textWidthBasis,
  TextHeightBehavior? textHeightBehavior,
  String? semanticsLabel,
}) {
  final shown = Lang._numbered(text), left = Lang._right && !Lang._plain && Lang._startsLeft(shown);
  return Text(
    left ? shown : Lang._isolated(shown),
    key: key,
    style: style,
    textDirection: left ? TextDirection.ltr : null,
    textAlign: !left
        ? textAlign
        : switch (textAlign) {
            null || TextAlign.start => TextAlign.right,
            TextAlign.end => TextAlign.left,
            _ => textAlign,
          },
    maxLines: maxLines,
    overflow: overflow,
    softWrap: softWrap,
    textScaler: textScaler,
    strutStyle: strutStyle,
    textWidthBasis: textWidthBasis,
    textHeightBehavior: textHeightBehavior,
    semanticsLabel: semanticsLabel,
  );
}

/// The same for someone's own words (a message, a subtitle): kept in order, never translated.
String apart(String text) => Lang._isolated(text);

/// Which way a row of the interface goes: 1 to the right, -1 to the left. For what is moved or
/// dragged by hand; padding, alignment and positions have their own "start" and "end".
double get onward => Lang.rtl ? -1 : 1;

/// The arrow keys that go on to what comes next, and back to what came before.
LogicalKeyboardKey get onwardKey => Lang.rtl ? LogicalKeyboardKey.arrowLeft : LogicalKeyboardKey.arrowRight;
LogicalKeyboardKey get backwardKey => Lang.rtl ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowLeft;

/// Which way an arrow goes through the interface: Left is back towards the start of a row and the
/// navbar, Right on to the end. In a language written from right to left, the other way round.
TraversalDirection mirrored(TraversalDirection d) => !Lang.rtl
    ? d
    : switch (d) {
        TraversalDirection.left => TraversalDirection.right,
        TraversalDirection.right => TraversalDirection.left,
        _ => d,
      };

/// The insets of a screen (a notch, a rail) with its left as the start: [e] itself, or mirrored.
EdgeInsets startToEnd(EdgeInsets e) => Lang.rtl ? EdgeInsets.fromLTRB(e.right, e.top, e.left, e.bottom) : e;

/// What goes from left to right in every language: a video, its seek bar, the keys that move
/// through it.
class LeftToRight extends StatelessWidget {
  const LeftToRight({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Directionality(textDirection: TextDirection.ltr, child: child);
}

/// A page of someone's writing (a novel's paragraph) in the direction of its own language, in an
/// interface written from right to left. As it is otherwise.
class ItsOwnWay extends StatelessWidget {
  const ItsOwnWay({super.key, required this.text, required this.child});
  final String text;
  final Widget child;
  @override
  Widget build(BuildContext context) =>
      Lang.rtl && Lang._startsLeft(text) ? Directionality(textDirection: TextDirection.ltr, child: child) : child;
}

/// A language the interface can be shown in: a file in assets/lang.
@immutable
class AppLanguage {
  const AppLanguage(this.code, this.name);

  /// The file's name: `ar`, `pt_BR`.
  final String code;

  /// Its own name for itself: `العربية`.
  final String name;
}

abstract final class Lang {
  static const _folder = 'assets/lang/';
  static const _english = AppLanguage('en', 'English');

  /// The languages written from right to left. (A file can say so itself: "@direction": "rtl".)
  static const _rtl = {'ar', 'arc', 'ckb', 'dv', 'fa', 'he', 'iw', 'ps', 'sd', 'ug', 'ur', 'yi'};

  /// Those among them whose letters are joined.
  static const _joined = {'ar', 'ckb', 'fa', 'ps', 'sd', 'ug', 'ur'};

  /// What each file has: a text, or for a count its plural forms.
  static Map<String, Object?> _now = const {}, _en = const {};
  static List<String> _codes = const [];

  /// The language in use. Fires when it changes, once its texts are in place.
  static final code = ValueNotifier<String>('en');

  /// Every language there is a file for, English first: only the one in use beside it until
  /// [findNames] has looked.
  static final languages = ValueNotifier<List<AppLanguage>>(const [_english]);

  static bool _right = false;

  /// Whether the interface is written from right to left.
  static bool get rtl => _right;
  static bool get joined => _right && _joined.contains(_base(code.value));
  static TextDirection get direction => _right ? TextDirection.rtl : TextDirection.ltr;

  /// (English stays what Flutter takes without a word from the app)
  static Locale get locale {
    if (code.value == 'en') return const Locale('en', 'US');
    final p = code.value.split('_');
    return Locale(p.first, p.length > 1 ? p.last : null);
  }

  /// The start of a web page VyseTV serves to a phone or a browser, in the interface's language.
  static String get htmlTag => code.value == 'en' ? '<html lang="en">' : '<html lang="${code.value.replaceAll('_', '-')}" dir="${_right ? 'rtl' : 'ltr'}">';

  /// [text] in the interface's language if it is only a kind and its number ("Episode 5").
  static String _numbered(String text) {
    if (code.value == 'en' || _plain) return text;
    final m = _counted.firstMatch(text);
    if (m == null) return _placeholders.contains(text) ? tr(text) : text;
    final n = m[2]!;
    return switch (m[1]) {
      'Season' => tr('Season {n}', {'n': n}),
      'Episode' => tr('Episode {n}', {'n': n}),
      _ => tr('Chapter {n}', {'n': n}),
    };
  }

  static final _counted = RegExp(r'^(Season|Episode|Chapter) (\d+(?:\.\d+)?)$');

  static const _placeholders = {'Unknown artist', 'Unknown Artist', 'Your EPUB files', 'Local file', 'Image link'};

  static String _base(String code) => code.split('_').first.toLowerCase();

  /// Finds the languages and puts the one picked in place, before the first page is drawn.
  static Future<void> start() async {
    AppSettings.language.addListener(_follow);
    WidgetsBinding.instance.addObserver(_DeviceLanguage());
    try {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      _codes = [
        for (final path in manifest.listAssets())
          if (path.startsWith(_folder) && path.endsWith('.json')) path.substring(_folder.length, path.length - 5),
      ]..sort();
      _en = await _read('en') ?? const {};
      await _use(wanted);
      if (code.value != 'en') languages.value = [_english, AppLanguage(code.value, _named(_now) ?? code.value)];
    } catch (e) {
      debugPrint('Languages: $e');
    }
  }

  /// Whether there is a file for [code].
  static bool has(String code) => code == 'en' || _codes.contains(code);

  static void _follow() => unawaited(_use(wanted));

  /// The language to show: the one picked in Settings, else the first of the device's languages
  /// there is a file for, else English.
  static String get wanted {
    final picked = AppSettings.language.value;
    if (picked.isNotEmpty && _codes.contains(picked)) return picked;
    for (final l in PlatformDispatcher.instance.locales) {
      final full = '${l.languageCode}_${l.countryCode}';
      for (final c in [full, l.languageCode]) {
        final found = _codes.where((x) => x.toLowerCase() == c.toLowerCase()).firstOrNull;
        if (found != null) return found;
      }
      // (a device in English is in English, whatever it has second)
      if (l.languageCode == 'en') return 'en';
    }
    return 'en';
  }

  static int _asked = 0;

  static Future<void> _use(String to) async {
    final ask = ++_asked;
    if (to == code.value) return;
    final texts = to == 'en' ? const <String, Object?>{} : await _read(to);
    if (ask != _asked || texts == null) return; // (another was picked meanwhile; a file that doesn't read)
    put(to, texts);
  }

  /// Puts [texts] in place as language [to] (a test does it without a file).
  @visibleForTesting
  static void put(String to, Map<String, Object?> texts) {
    _now = texts;
    final says = texts['@direction'];
    _right = says is String ? says == 'rtl' : _rtl.contains(_base(to));
    code.value = to;
  }

  /// A file's texts, null when it can't be read (a comma missing): the app then stays as it is.
  static Future<Map<String, Object?>?> _read(String code) async {
    try {
      return parse(await rootBundle.loadString('$_folder$code.json', cache: false));
    } catch (e) {
      debugPrint('Language $code: $e');
      return null;
    }
  }

  @visibleForTesting
  static Map<String, Object?> parse(String file) => (json.decode(file) as Map).cast<String, Object?>();

  static Future<void>? _finding;

  /// Fills [languages], once: asked for by what is about to show the list. Not at the start of the
  /// app, and never by reading whole files: each is thousands of lines, and there can be many.
  static Future<void> findNames() => _finding ??= _nameThem();

  static Future<void> _nameThem() async {
    final out = <AppLanguage>[_english];
    for (final c in _codes) {
      if (c == 'en') continue;
      try {
        final file = await rootBundle.load('$_folder$c.json');
        out.add(AppLanguage(c, nameIn(Uint8List.sublistView(file)) ?? c));
      } catch (e) {
        debugPrint('Language $c: $e');
      }
    }
    languages.value = out;
  }

  static final _nameLine = RegExp(r'"@language"\s*:\s*("(?:[^"\\]|\\.)*")');

  static String? _named(Map<String, Object?> texts) {
    final name = texts['@language'];
    return name is String && name.trim().isNotEmpty ? name : null;
  }

  /// What a language's file calls it: from its first lines, where `@language` is, else from all of
  /// it. Null when it doesn't say.
  @visibleForTesting
  static String? nameIn(Uint8List file) {
    final top = utf8.decode(Uint8List.sublistView(file, 0, min(file.length, 2048)), allowMalformed: true);
    final line = _nameLine.firstMatch(top)?[1];
    return _named(line != null ? {'@language': json.decode(line)} : parse(utf8.decode(file)));
  }

  static bool _plain = false;

  /// What [make] writes, in English whatever the interface is in: a report that is sent to
  /// someone to read.
  static T inEnglish<T>(T Function() make) {
    final was = _plain;
    _plain = true;
    try {
      return make();
    } finally {
      _plain = was;
    }
  }

  // ── looking up ──

  static String? _text(String key) {
    final v = (_plain ? null : _now[key]) ?? _en[key];
    return v is String && v.isNotEmpty ? v : null;
  }

  static String? _plural(String key, num n) => (_plain ? null : _form(_now[key], n, code.value)) ?? _form(_en[key], n, 'en');

  static String? _form(Object? v, num n, String locale) {
    if (v is String) return v.isEmpty ? null : v;
    if (v is! Map) return null;
    String? f(String name) => v[name] is String && (v[name] as String).isNotEmpty ? v[name] as String : null;
    final other = f('other');
    if (other == null) return null;
    return Intl.pluralLogic<String>(n, zero: f('zero'), one: f('one'), two: f('two'), few: f('few'), many: f('many'), other: other, locale: locale);
  }

  static final _slot = RegExp(r'\{(\w+)\}');

  static String _fill(String text, Map<String, Object?>? values) {
    if (values == null || values.isEmpty) return text;
    return text.replaceAllMapped(_slot, (m) => values.containsKey(m[1]) ? _isolated('${values[m[1]]}') : m[0]!);
  }

  static final _leftToRight = RegExp(r'[A-Za-z\u00C0-\u024F\u0370-\u058F\u0900-\u1FFF\u3040-\uD7FF]|^\s*[-+\u2212]\s?\d');
  static final _dot = RegExp(r'\s+[·•]\s+');
  static final _rightToLeft = RegExp(r'[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFC]');

  // (U+2066 and U+2069: from the first to the second is written from left to right, on its own.
  // Line by line, as neither reaches past the end of one. A line with a word of the interface's
  // script in it, and a left-to-right interface's texts, are left exactly as they are.)
  static String _isolated(String text) {
    if (!_right || _plain || text.isEmpty) return text;
    if (text.contains('\n')) return text.split('\n').map(_isolated).join('\n');
    if (text.startsWith('\u2066')) return text;
    if (_startsLeft(text)) return '\u2066$text\u2069';
    // ("from AniList · 30 titles": each part by itself, or the number would go with the name)
    if (!text.contains(_dot) || !_leftToRight.hasMatch(text)) return text;
    final out = StringBuffer();
    var from = 0;
    void part(int to) {
      final p = text.substring(from, to);
      out.write('${_startsLeft(p) ? '\u2066' : '\u2067'}$p\u2069');
    }

    for (final m in _dot.allMatches(text)) {
      // (not a dot within a name already kept apart)
      final before = text.substring(0, m.start);
      if ('\u2066'.allMatches(before).length > '\u2069'.allMatches(before).length) continue;
      part(m.start);
      out.write(m[0]);
      from = m.end;
    }
    part(text.length);
    return out.toString();
  }

  /// Whether [text] is in a script written from left to right (or is a number with its sign).
  static bool _startsLeft(String text) => _leftToRight.hasMatch(text) && !_rightToLeft.hasMatch(text);

  /// Flutter's own words (Cut, Copy, Paste, Back...) from the same files, and the direction.
  static final delegates = <LocalizationsDelegate<Object>>[
    const _Delegate<MaterialLocalizations>(_MaterialWords.new),
    const _Delegate<CupertinoLocalizations>(_CupertinoWords.new),
    const _Delegate<WidgetsLocalizations>(_WidgetsWords.new),
  ];
}

/// The device's languages changed while the app runs.
class _DeviceLanguage with WidgetsBindingObserver {
  @override
  void didChangeLocales(List<Locale>? locales) {
    if (AppSettings.language.value.isEmpty) Lang._follow();
  }
}

class _Delegate<T extends Object> extends LocalizationsDelegate<T> {
  const _Delegate(this.make);
  final T Function() make;

  @override
  Type get type => T;
  @override
  bool isSupported(Locale locale) => true;
  @override
  Future<T> load(Locale locale) => SynchronousFuture(make());
  @override
  bool shouldReload(_Delegate<T> old) => false;
}

class _WidgetsWords extends DefaultWidgetsLocalizations {
  _WidgetsWords();
  @override
  TextDirection get textDirection => Lang.direction;
  @override
  String get copyButtonLabel => tr('Copy');
  @override
  String get cutButtonLabel => tr('Cut');
  @override
  String get pasteButtonLabel => tr('Paste');
  @override
  String get selectAllButtonLabel => tr('Select all');
}

class _MaterialWords extends DefaultMaterialLocalizations {
  _MaterialWords();
  @override
  String get backButtonTooltip => tr('Back');
  @override
  String get closeButtonTooltip => tr('Close');
  @override
  String get closeButtonLabel => tr('Close');
  @override
  String get cancelButtonLabel => tr('Cancel');
  @override
  String get okButtonLabel => tr('OK');
  @override
  String get deleteButtonTooltip => tr('Delete');
  @override
  String get clearButtonTooltip => tr('Clear text');
  @override
  String get copyButtonLabel => tr('Copy');
  @override
  String get cutButtonLabel => tr('Cut');
  @override
  String get pasteButtonLabel => tr('Paste');
  @override
  String get selectAllButtonLabel => tr('Select all');
  @override
  String get showMenuTooltip => tr('Show menu');
  @override
  String get modalBarrierDismissLabel => tr('Dismiss');
  @override
  String get searchFieldLabel => tr('Search');
}

class _CupertinoWords extends DefaultCupertinoLocalizations {
  _CupertinoWords();
  @override
  String get copyButtonLabel => tr('Copy');
  @override
  String get cutButtonLabel => tr('Cut');
  @override
  String get pasteButtonLabel => tr('Paste');
  @override
  String get selectAllButtonLabel => trAs('Select all', 'Select All');
  @override
  String get modalBarrierDismissLabel => tr('Dismiss');
}
