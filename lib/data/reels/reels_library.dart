import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/reels/reel_item.dart';

/// Followed creator identity from a [ReelSource].
@immutable
class ReelFollow {
  const ReelFollow({
    required this.sourceId,
    required this.creatorId,
    required this.displayName,
  });

  final String sourceId;
  final String creatorId;
  final String displayName;

  String get key => '$sourceId:$creatorId';

  Map<String, Object?> toJson() => {
    'sourceId': sourceId,
    'creatorId': creatorId,
    'displayName': displayName,
  };

  static ReelFollow? fromJson(Object? j) {
    if (j is! Map) return null;
    final src = '${j['sourceId'] ?? ''}'.trim();
    final cid = '${j['creatorId'] ?? ''}'.trim();
    if (src.isEmpty || cid.isEmpty) return null;
    return ReelFollow(
      sourceId: src,
      creatorId: cid,
      displayName: '${j['displayName'] ?? cid}'.trim(),
    );
  }

  @override
  bool operator ==(Object other) => other is ReelFollow && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// Favorited/liked short videos persisted under profile key `reels.favorites`.
abstract final class ReelsFavorites {
  static const _key = 'reels.favorites';
  static final items = ValueNotifier<List<ReelItem>>(const []);

  static Future<void> reload() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) {
      items.value = const [];
      return;
    }
    try {
      final list = jsonDecode(raw);
      if (list is! List) {
        items.value = const [];
        return;
      }
      items.value = [for (final e in list) ?ReelItem.fromJson(e)];
    } catch (_) {
      items.value = const [];
    }
  }

  static bool contains(ReelItem r) => items.value.any((e) => e.id == r.id);

  static Future<void> toggle(ReelItem r) async {
    final cur = [...items.value];
    final idx = cur.indexWhere((e) => e.id == r.id);
    if (idx >= 0) {
      cur.removeAt(idx);
    } else {
      cur.insert(0, r);
    }
    items.value = cur;
    await _save();
  }

  static Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode([for (final e in items.value) e.toJson()]));
  }

  // ── account sync ──

  static Future<Map<String, Map<String, dynamic>>> syncSnapshot() async {
    if (items.value.isEmpty) await reload();
    return {
      for (final e in items.value) e.id: e.toJson().map((k, v) => MapEntry(k, v as dynamic)),
    };
  }

  static Future<void> syncApply(String id, Map<String, dynamic>? data) async {
    final cur = [...items.value];
    if (data == null) {
      cur.removeWhere((e) => e.id == id);
    } else {
      final parsed = ReelItem.fromJson(data);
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

/// Followed Reels creators persisted under `reels.follows`.
abstract final class ReelsFollows {
  static const _key = 'reels.follows';
  static final items = ValueNotifier<List<ReelFollow>>(const []);

  static Future<void> reload() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) {
      items.value = const [];
      return;
    }
    try {
      final list = jsonDecode(raw);
      if (list is! List) {
        items.value = const [];
        return;
      }
      items.value = [for (final e in list) ?ReelFollow.fromJson(e)];
    } catch (_) {
      items.value = const [];
    }
  }

  static bool isFollowing(String sourceId, String creatorId) =>
      items.value.any((f) => f.sourceId == sourceId && f.creatorId == creatorId);

  static Future<void> toggle(ReelFollow f) async {
    final cur = [...items.value];
    final idx = cur.indexWhere((e) => e.key == f.key);
    if (idx >= 0) {
      cur.removeAt(idx);
    } else {
      cur.insert(0, f);
    }
    items.value = cur;
    await _save();
  }

  static Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode([for (final f in items.value) f.toJson()]));
  }

  // ── account sync ──

  static Future<Map<String, Map<String, dynamic>>> syncSnapshot() async {
    if (items.value.isEmpty) await reload();
    return {
      for (final f in items.value) f.key: f.toJson().map((k, v) => MapEntry(k, v as dynamic)),
    };
  }

  static Future<void> syncApply(String id, Map<String, dynamic>? data) async {
    final cur = [...items.value];
    if (data == null) {
      cur.removeWhere((f) => f.key == id);
    } else {
      final parsed = ReelFollow.fromJson(data);
      if (parsed == null) return;
      final idx = cur.indexWhere((f) => f.key == id);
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

/// Hidden reel IDs (`reels.hidden`).
abstract final class ReelsHidden {
  static const _key = 'reels.hidden';
  static final ids = ValueNotifier<Set<String>>(const {});

  static Future<void> reload() async {
    final prefs = await SharedPreferences.getInstance();
    ids.value = (prefs.getStringList(_key) ?? const []).toSet();
  }

  static Future<void> hide(String itemId) async {
    final next = {...ids.value, itemId};
    ids.value = next;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key, next.toList());
  }

  static Future<void> clearAll() async {
    ids.value = const {};
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }

  // ── account sync ──

  static Future<Map<String, Map<String, dynamic>>> syncSnapshot() async {
    if (ids.value.isEmpty) await reload();
    return {for (final id in ids.value) id: const {'h': true}};
  }

  static Future<void> syncApply(String id, Map<String, dynamic>? data) async {
    final next = {...ids.value};
    if (data == null) {
      next.remove(id);
    } else {
      next.add(id);
    }
    ids.value = next;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key, next.toList());
  }
}

/// Playback settings for the vertical Reels player (`reels.settings`).
@immutable
class ReelsSettings {
  const ReelsSettings({
    this.muted = false,
    this.preferHd = true,
    this.loopClip = true,
    this.fillScreen = false,
    this.playbackRate = 1.0,
    this.lastSourceId = 'yt_shorts',
  });

  final bool muted;
  final bool preferHd;
  final bool loopClip;
  final bool fillScreen;
  final double playbackRate;
  final String lastSourceId;

  ReelsSettings copyWith({
    bool? muted,
    bool? preferHd,
    bool? loopClip,
    bool? fillScreen,
    double? playbackRate,
    String? lastSourceId,
  }) => ReelsSettings(
    muted: muted ?? this.muted,
    preferHd: preferHd ?? this.preferHd,
    loopClip: loopClip ?? this.loopClip,
    fillScreen: fillScreen ?? this.fillScreen,
    playbackRate: playbackRate ?? this.playbackRate,
    lastSourceId: lastSourceId ?? this.lastSourceId,
  );

  Map<String, Object?> toJson() => {
    'muted': muted,
    'preferHd': preferHd,
    'loopClip': loopClip,
    'fillScreen': fillScreen,
    'playbackRate': playbackRate,
    'lastSourceId': lastSourceId,
  };

  static ReelsSettings fromJson(Object? j) {
    if (j is! Map) return const ReelsSettings();
    return ReelsSettings(
      muted: j['muted'] == true,
      preferHd: j['preferHd'] != false,
      loopClip: j['loopClip'] != false,
      fillScreen: j['fillScreen'] == true,
      playbackRate: ((j['playbackRate'] as num?)?.toDouble() ?? 1.0).clamp(0.5, 2.0),
      lastSourceId: '${j['lastSourceId'] ?? 'yt_shorts'}',
    );
  }

  static const _key = 'reels.settings';
  static final current = ValueNotifier(const ReelsSettings());

  static Future<void> reload() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) {
      current.value = const ReelsSettings();
      return;
    }
    try {
      current.value = fromJson(jsonDecode(raw));
    } catch (_) {
      current.value = const ReelsSettings();
    }
  }

  static Future<void> save(ReelsSettings next) async {
    current.value = next;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(next.toJson()));
  }

  // ── account sync ──

  static Future<Map<String, Map<String, dynamic>>> syncSnapshot() async => {
    'prefs': current.value.toJson().map((k, v) => MapEntry(k, v as dynamic)),
  };

  static Future<void> syncApply(String key, Map<String, dynamic>? data) async {
    if (key != 'prefs') return;
    if (data == null) {
      await save(const ReelsSettings());
      return;
    }
    await save(fromJson(data));
  }
}
