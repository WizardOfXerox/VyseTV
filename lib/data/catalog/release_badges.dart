import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'tmdb.dart';

/// Persisted cache of real stream quality observations (`4K`, `HD`, `CAM`) seen when
/// resolving sources for a title. Never guesses or fabricates badges for unchecked titles.
abstract final class ReleaseBadges {
  static const _prefsKey = 'catalog.release_badges.v1';
  static const _maxEntries = 300;

  static final ValueNotifier<int> version = ValueNotifier<int>(0);
  static final Map<String, String> _badges = <String, String>{};
  static bool _loaded = false;

  static String keyOf(Media media) {
    final kind = media.anime ? 'anime' : (media.isTv ? 'tv' : 'movie');
    return '$kind:${media.id}';
  }

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = json.decode(raw);
      if (decoded is! Map) return;
      for (final e in decoded.entries) {
        final v = '${e.value}'.toUpperCase();
        if (v == '4K' || v == 'HD' || v == 'CAM') {
          _badges['${e.key}'] = v;
        }
      }
      version.value++;
    } catch (_) {}
  }

  /// Returns `'4K'`, `'HD'`, or `'CAM'` only when previously observed from real streams.
  static String? of(Media media) {
    if (!_loaded) {
      unawaited(load());
      return null;
    }
    return _badges[keyOf(media)];
  }

  /// Classifies a list of resolved streams into `'4K'`, `'HD'`, `'CAM'`, or `null`.
  /// Expects `(isCam, resolutionHint)` tuples from actual resolved stream metadata.
  static String? classify(Iterable<({bool isCam, int height})> streams) {
    var sawAny = false;
    var sawCam = false;
    var bestDigitalHeight = 0;
    for (final s in streams) {
      sawAny = true;
      if (s.isCam) {
        sawCam = true;
      } else if (s.height > bestDigitalHeight) {
        bestDigitalHeight = s.height;
      } else if (bestDigitalHeight == 0) {
        bestDigitalHeight = 1; // non-CAM stream of unknown height
      }
    }
    if (!sawAny) return null;
    if (bestDigitalHeight >= 2160) return '4K';
    if (bestDigitalHeight >= 720) return 'HD';
    if (bestDigitalHeight == 0 && sawCam) return 'CAM';
    return null;
  }

  /// Records a real resolved badge for [media] if non-null and changed.
  static Future<void> record(Media media, String? badge) async {
    if (badge == null) return;
    final clean = badge.toUpperCase();
    if (clean != '4K' && clean != 'HD' && clean != 'CAM') return;
    await load();
    final k = keyOf(media);
    if (_badges[k] == clean) return;
    _badges.remove(k);
    _badges[k] = clean;
    while (_badges.length > _maxEntries) {
      _badges.remove(_badges.keys.first);
    }
    version.value++;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, json.encode(_badges));
    } catch (_) {}
  }

  @visibleForTesting
  static void resetForTest() {
    _badges.clear();
    _loaded = true;
    version.value++;
  }
}
