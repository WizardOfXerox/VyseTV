import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'anilist_tracker.dart';
import 'anime_rules.dart' show ListStatus;
import 'remote_library.dart';

/// What each anime on your AniList list is marked as there, as last read: My List shows a title
/// you paused or finished there as that, though it was never played here.
abstract final class ListStatuses {
  static const _key = 'trackers.anilist.status';

  static Map<String, ({ListStatus status, DateTime at})> _of = const {};

  /// Goes up each time the statuses change.
  static final changes = ValueNotifier<int>(0);

  /// The status of the title with this key (`anime/1`), when it is on the list, and when its entry
  /// there last changed: what was played here since is newer than it.
  static ({ListStatus status, DateTime at})? of(String key) => _of[key];

  /// Reads the device's copy (at start, and when another profile's is in place).
  static Future<void> reload() async {
    _of = const {};
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      if (raw != null) {
        final names = ListStatus.values.asNameMap();
        _of = {
          for (final MapEntry(:key, :value) in (json.decode(raw) as Map).entries)
            if (value case [final String name, final int at] when names[name] != null) '$key': (status: names[name]!, at: DateTime.fromMillisecondsSinceEpoch(at)),
        };
      }
    } catch (_) {
      // unreadable: the next look at the list writes it anew
    }
    changes.value++;
  }

  /// Keeps the statuses of [titles], the whole list as just read.
  static Future<void> keep(List<RemoteTitle> titles) async {
    _of = {
      for (final t in titles)
        if ((t.key, t.status) case (final k?, final s?)) k: (status: AniListTracker.statusOf(s), at: t.at),
    };
    changes.value++;
    await (await SharedPreferences.getInstance()).setString(
      _key,
      json.encode({for (final MapEntry(:key, :value) in _of.entries) key: [value.status.name, value.at.millisecondsSinceEpoch]}),
    );
  }

  static Future<void> forget() async {
    _of = const {};
    changes.value++;
    await (await SharedPreferences.getInstance()).remove(_key);
  }
}
