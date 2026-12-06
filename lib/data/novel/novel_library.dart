import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/novel/novel.dart';

/// Favorite Light Novels persisted in `SharedPreferences` (synced across devices).
abstract final class NovelFavorites {
  static const _key = 'novel.favorites';
  static final items = ValueNotifier<List<Novel>>(const []);

  static Future<void> reload() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) {
      items.value = const [];
      return;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        items.value = const [];
        return;
      }
      items.value = [for (final e in decoded) ?Novel.fromJson(e)];
    } catch (_) {
      items.value = const [];
    }
  }

  static bool contains(Novel n) => items.value.any((e) => e.id == n.id);

  static Future<void> toggle(Novel n) async {
    final cur = [...items.value];
    final idx = cur.indexWhere((e) => e.id == n.id);
    if (idx >= 0) {
      cur.removeAt(idx);
    } else {
      cur.insert(0, n);
    }
    items.value = cur;
    await _save();
  }

  static Future<void> updateMetadata(Novel n) async {
    final cur = [...items.value];
    final idx = cur.indexWhere((e) => e.id == n.id);
    if (idx < 0) return;
    cur[idx] = n;
    items.value = cur;
    await _save();
  }

  static Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode([for (final n in items.value) n.toJson()]));
  }

  // ── account sync ──

  static Future<Map<String, Map<String, dynamic>>> syncSnapshot() async {
    if (items.value.isEmpty) await reload();
    return {
      for (final n in items.value) n.id: n.toJson().map((k, v) => MapEntry(k, v as dynamic)),
    };
  }

  static Future<void> syncApply(String id, Map<String, dynamic>? data) async {
    final cur = [...items.value];
    if (data == null) {
      cur.removeWhere((e) => e.id == id);
    } else {
      final parsed = Novel.fromJson(data);
      if (parsed == null) return;
      final idx = cur.indexWhere((e) => e.id == id);
      if (idx >= 0) {
        cur[idx] = parsed;
      } else {
        cur.insert(0, parsed);
      }
    }
    items.value = cur;
    await _save();
  }
}

/// Saved reading position inside a [Novel].
@immutable
class NovelProgress {
  const NovelProgress({
    required this.novel,
    required this.chapterIndex,
    required this.scrollFraction,
    this.chapterName,
    this.updatedAt = 0,
  });

  final Novel novel;
  final int chapterIndex;
  final double scrollFraction;
  final String? chapterName;
  final int updatedAt;

  Map<String, Object?> toJson() => {
    'novel': novel.toJson(),
    'chapterIndex': chapterIndex,
    'scrollFraction': scrollFraction,
    if (chapterName != null) 'chapterName': chapterName,
    't': updatedAt,
  };

  static NovelProgress? tryParse(Object? j) {
    if (j is! Map) return null;
    final novel = Novel.fromJson(j['novel']);
    if (novel == null) return null;
    return NovelProgress(
      novel: novel,
      chapterIndex: (j['chapterIndex'] as num?)?.toInt() ?? 0,
      scrollFraction: ((j['scrollFraction'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0),
      chapterName: j['chapterName'] as String?,
      updatedAt: (j['t'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Recent Light Novel reading progress (synced across devices).
abstract final class NovelHistory {
  static const _key = 'novel.history';
  static final revision = ValueNotifier(0);
  static Map<String, Map<String, dynamic>>? _rowsCache;

  static Future<Map<String, Map<String, dynamic>>> _rows() async {
    if (_rowsCache != null) return _rowsCache!;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return _rowsCache = {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return _rowsCache = {};
      _rowsCache = {
        for (final e in decoded.entries)
          if (e.value is Map) '${e.key}': Map<String, dynamic>.from(e.value as Map),
      };
    } catch (_) {
      _rowsCache = {};
    }
    return _rowsCache!;
  }

  static void reload() {
    _rowsCache = null;
    revision.value++;
  }

  static Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(_rowsCache ?? const {}));
  }

  static Future<List<NovelProgress>> load() async {
    final rows = await _rows();
    final entries = rows.entries.toList()
      ..sort((a, b) => ((b.value['t'] as num?) ?? 0).compareTo((a.value['t'] as num?) ?? 0));
    return [for (final e in entries) ?NovelProgress.tryParse(e.value)];
  }

  static Future<NovelProgress?> forNovel(Novel n) async {
    final rows = await _rows();
    return NovelProgress.tryParse(rows[n.id]);
  }

  static Future<void> save(
    Novel n,
    int chapterIndex,
    double scrollFraction,
    List<NovelChapter> chapters,
  ) async {
    final rows = await _rows();
    final chapterName = chapterIndex >= 0 && chapterIndex < chapters.length ? chapters[chapterIndex].name : null;
    rows[n.id] = NovelProgress(
      novel: n,
      chapterIndex: chapterIndex,
      scrollFraction: scrollFraction.clamp(0.0, 1.0),
      chapterName: chapterName,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    ).toJson().map((k, v) => MapEntry(k, v as dynamic));
    await _save();
    revision.value++;
  }

  static Future<void> remove(Novel n) async {
    (await _rows()).remove(n.id);
    await _save();
    revision.value++;
  }

  // ── account sync ──

  static Future<Map<String, Map<String, dynamic>>> syncSnapshot() async => {
    ...(await _rows()),
  };

  static Future<void> syncApply(String id, Map<String, dynamic>? data) async {
    final rows = await _rows();
    if (data == null) {
      rows.remove(id);
    } else {
      rows[id] = data;
    }
    await _save();
    revision.value++;
  }
}

/// Pinned Light Novel sources & selected language filter (`novel.pinned`, `novel.lang`).
abstract final class NovelSourcesPrefs {
  static const _pinnedKey = 'novel.pinned';
  static const _langKey = 'novel.lang';

  static final pinned = ValueNotifier<Set<String>>(const {});
  static final selectedLang = ValueNotifier<String>('All');
  static final Listenable changes = Listenable.merge([pinned, selectedLang]);
  static bool _loaded = false;

  static Future<void> ensureLoaded() async {
    if (!_loaded) await reload();
  }

  static Future<Map<String, Map<String, dynamic>>> syncSnapshot() async {
    await ensureLoaded();
    return {
      'prefs': {
        'pinned': pinned.value.toList()..sort(),
        'lang': selectedLang.value,
      },
    };
  }

  static Future<void> syncApply(String k, Map<String, dynamic>? data) async {
    if (k != 'prefs' || data == null) return;
    _loaded = true;
    final prefs = await SharedPreferences.getInstance();
    final rawPinned = data['pinned'];
    if (rawPinned is List) {
      final next = rawPinned.map((e) => '$e').where((e) => e.isNotEmpty).toSet();
      pinned.value = next;
      await prefs.setStringList(_pinnedKey, next.toList());
    }
    final rawLang = data['lang'];
    if (rawLang is String && rawLang.isNotEmpty) {
      selectedLang.value = rawLang;
      await prefs.setString(_langKey, rawLang);
    }
  }

  static Future<void> reload() async {
    _loaded = true;
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_pinnedKey) ?? const [];
    pinned.value = list.toSet();
    selectedLang.value = prefs.getString(_langKey) ?? 'All';
  }

  static bool isPinned(String sourceKey) => pinned.value.contains(sourceKey);

  static Future<void> togglePin(String sourceKey) async {
    _loaded = true;
    final next = {...pinned.value};
    if (!next.add(sourceKey)) next.remove(sourceKey);
    pinned.value = next;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_pinnedKey, next.toList());
  }

  static Future<void> setLang(String lang) async {
    _loaded = true;
    selectedLang.value = lang;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_langKey, lang);
  }
}

enum NovelReaderTheme { midnight, obsidian, sepia, paper }

/// Typography and color theme preferences for the Light Novel prose reader.
@immutable
class NovelReaderSettings {
  const NovelReaderSettings({
    this.fontSize = 18.0,
    this.lineHeight = 1.68,
    this.horizontalPadding = 22.0,
    this.theme = NovelReaderTheme.midnight,
    this.justifyText = false,
    this.volumeKeyTurn = false,
  });

  final double fontSize;
  final double lineHeight;
  final double horizontalPadding;
  final NovelReaderTheme theme;
  final bool justifyText;
  final bool volumeKeyTurn;

  Color get backgroundColor => switch (theme) {
    NovelReaderTheme.midnight => const Color(0xFF0A0E17),
    NovelReaderTheme.obsidian => const Color(0xFF000000),
    NovelReaderTheme.sepia => const Color(0xFFF4ECD8),
    NovelReaderTheme.paper => const Color(0xFFFAFAFA),
  };

  Color get textColor => switch (theme) {
    NovelReaderTheme.midnight => const Color(0xFFE6EAF2),
    NovelReaderTheme.obsidian => const Color(0xFFD9DCE2),
    NovelReaderTheme.sepia => const Color(0xFF3E3022),
    NovelReaderTheme.paper => const Color(0xFF1F2329),
  };

  Color get mutedColor => switch (theme) {
    NovelReaderTheme.midnight => const Color(0xFF8B95A7),
    NovelReaderTheme.obsidian => const Color(0xFF7D8596),
    NovelReaderTheme.sepia => const Color(0xFF7A6A56),
    NovelReaderTheme.paper => const Color(0xFF6B7280),
  };

  NovelReaderSettings copyWith({
    double? fontSize,
    double? lineHeight,
    double? horizontalPadding,
    NovelReaderTheme? theme,
    bool? justifyText,
    bool? volumeKeyTurn,
  }) => NovelReaderSettings(
    fontSize: (fontSize ?? this.fontSize).clamp(13.0, 30.0),
    lineHeight: (lineHeight ?? this.lineHeight).clamp(1.25, 2.25),
    horizontalPadding: (horizontalPadding ?? this.horizontalPadding).clamp(12.0, 64.0),
    theme: theme ?? this.theme,
    justifyText: justifyText ?? this.justifyText,
    volumeKeyTurn: volumeKeyTurn ?? this.volumeKeyTurn,
  );

  Map<String, Object?> toJson() => {
    'fontSize': fontSize,
    'lineHeight': lineHeight,
    'horizontalPadding': horizontalPadding,
    'theme': theme.name,
    'justifyText': justifyText,
    'volumeKeyTurn': volumeKeyTurn,
  };

  static NovelReaderSettings fromJson(Object? j) {
    if (j is! Map) return const NovelReaderSettings();
    final themeName = '${j['theme'] ?? ''}';
    final theme = NovelReaderTheme.values.where((t) => t.name == themeName).firstOrNull ?? NovelReaderTheme.midnight;
    return NovelReaderSettings(
      fontSize: ((j['fontSize'] as num?)?.toDouble() ?? 18.0).clamp(13.0, 30.0),
      lineHeight: ((j['lineHeight'] as num?)?.toDouble() ?? 1.68).clamp(1.25, 2.25),
      horizontalPadding: ((j['horizontalPadding'] as num?)?.toDouble() ?? 22.0).clamp(12.0, 64.0),
      theme: theme,
      justifyText: j['justifyText'] == true,
      volumeKeyTurn: j['volumeKeyTurn'] == true,
    );
  }

  static const _key = 'novel.reader.settings';
  static final current = ValueNotifier(const NovelReaderSettings());

  static Future<void> reload() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) {
      current.value = const NovelReaderSettings();
      return;
    }
    try {
      current.value = fromJson(jsonDecode(raw));
    } catch (_) {
      current.value = const NovelReaderSettings();
    }
  }

  static Future<void> save(NovelReaderSettings next) async {
    current.value = next;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(next.toJson()));
  }
}
