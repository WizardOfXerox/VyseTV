import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/audiobook/audiobook_model.dart';

/// Saved "My List" audiobooks, persisted locally per profile via SharedPreferences.
class AudiobookFavorites {
  static const _prefsKey = 'audiobooks.mylist.v1';
  static final items = ValueNotifier<List<Audiobook>>(const []);
  static bool _loaded = false;

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return;
      final list = json.decode(raw);
      if (list is List) {
        items.value = [
          for (final item in list)
            if (item is Map) Audiobook.fromJson(Map<String, dynamic>.from(item)),
        ];
      }
    } catch (_) {}
  }

  static Future<void> reload() async {
    _loaded = false;
    items.value = const [];
    await load();
  }

  static bool has(Audiobook book) => items.value.any((b) => b.uuid == book.uuid);

  static Future<bool> toggle(Audiobook book) async {
    await load();
    final next = [...items.value];
    final idx = next.indexWhere((b) => b.uuid == book.uuid);
    final added = idx < 0;
    if (added) {
      next.insert(0, book);
    } else {
      next.removeAt(idx);
    }
    items.value = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, json.encode([for (final b in next) b.toJson()]));
    } catch (_) {}
    return added;
  }
}
