import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/iptv/iptv_models.dart';
import 'portal_names.dart';

/// A favorite channel, with what it takes to play it again from Live TV > Favorites without
/// opening its portal or its playlist first: its name, its picture and its address.
class FavoriteChannel {
  const FavoriteChannel({required this.key, required this.title, required this.url, this.logo, this.from, this.group = 'General'});

  /// What makes it this channel: [LiveFavorites.keyOf] for a portal's, [LiveFavorites.keyOfM3u]
  /// for a playlist's.
  final String key;
  final String title;
  final String url;
  final String? logo;

  /// Where it is from, as the list says under its name: the portal's or the playlist's name.
  final String? from;

  /// User category/group for organizing favorites (General, Sports, News, Movies, Kids, or custom).
  final String group;

  FavoriteChannel copyWith({String? group}) => FavoriteChannel(
    key: key,
    title: title,
    url: url,
    logo: logo,
    from: from,
    group: group ?? this.group,
  );

  Map<String, Object?> toJson() => {
    'k': key,
    't': title,
    'u': url,
    if (logo != null && logo!.isNotEmpty) 'l': logo,
    if (from != null && from!.isNotEmpty) 'f': from,
    if (group != 'General' && group.isNotEmpty) 'g': group,
  };

  static FavoriteChannel? fromJson(Object? j) {
    if (j is! Map) return null;
    final key = j['k'], title = j['t'], url = j['u'];
    if (key is! String || title is! String || url is! String || url.isEmpty) return null;
    final rawGroup = (j['g'] as String?)?.trim() ?? '';
    return FavoriteChannel(
      key: key,
      title: title,
      url: url,
      logo: j['l'] as String?,
      from: j['f'] as String?,
      group: rawGroup.isEmpty ? 'General' : rawGroup,
    );
  }
}

/// Favorite live channels, kept on this device. A portal's channel is a favorite by its portal
/// and its id (the same channel on two portals is two favorites), a playlist's by its address.
class LiveFavorites {
  static const _prefsKey = 'live_tv_favorite_channels';
  static const _savedKey = 'live_tv_favorite_list';
  static const _recentKey = 'live_tv_recent_list';
  static const _recentCap = 20;

  /// The keys of every favorite. Replaced (never changed in place) on every toggle, so
  /// listeners can compare by identity.
  static final ids = ValueNotifier<Set<String>>(const {});

  /// The favorites themselves, for the one place that lists them all, newest first.
  static final saved = ValueNotifier<List<FavoriteChannel>>(const []);

  /// Recently watched live channels (newest first, capped at [_recentCap]).
  static final recent = ValueNotifier<List<FavoriteChannel>>(const []);
  static final Listenable changes = Listenable.merge([ids, saved, recent]);
  static bool _loaded = false;

  static Future<Map<String, Map<String, dynamic>>> syncSnapshot() async {
    await load();
    final out = <String, Map<String, dynamic>>{};
    for (final c in saved.value) {
      out[c.key] = Map<String, dynamic>.from(c.toJson());
    }
    for (final k in ids.value) {
      out.putIfAbsent(k, () => {'k': k});
    }
    return out;
  }

  static Future<void> syncApply(String key, Map<String, dynamic>? data) async {
    await load();
    final keys = {...ids.value};
    final list = [...saved.value]..removeWhere((c) => c.key == key);
    if (data == null) {
      keys.remove(key);
    } else {
      keys.add(key);
      final parsed = FavoriteChannel.fromJson({...data, 'k': data['k'] ?? key});
      if (parsed != null) {
        list.insert(0, parsed);
      }
    }
    ids.value = keys;
    saved.value = list;
    await _save();
  }

  static String keyOf(VerifiedPortal p, IptvStream s) => '${p.key}|${s.streamId}';
  static String keyOfM3u(String url) => 'm3u|$url';

  static bool has(VerifiedPortal p, IptvStream s) => ids.value.contains(keyOf(p, s));

  /// Reads them again (another profile's are in place).
  static Future<void> reload() async {
    _loaded = false;
    ids.value = const {};
    saved.value = const [];
    await load();
  }

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      // anything starred before the load finished stays
      ids.value = {...?prefs.getStringList(_prefsKey), ...ids.value};
      final raw = prefs.getString(_savedKey);
      if (raw != null) {
        final list = [for (final j in json.decode(raw) as List) ?FavoriteChannel.fromJson(j)];
        final have = {for (final c in saved.value) c.key};
        saved.value = [...saved.value, for (final c in list) if (!have.contains(c.key)) c];
      }
      final rawRecent = prefs.getString(_recentKey);
      if (rawRecent != null) {
        final list = [for (final j in json.decode(rawRecent) as List) ?FavoriteChannel.fromJson(j)];
        final have = {for (final c in recent.value) c.key};
        recent.value = [...recent.value, for (final c in list) if (!have.contains(c.key)) c].take(_recentCap).toList();
      }
    } catch (_) {
      // unreadable: what was starred this run is kept
    }
  }

  /// Stars [channel], or takes its star away.
  static void toggleChannel(FavoriteChannel channel) {
    final keys = {...ids.value};
    final list = [...saved.value]..removeWhere((c) => c.key == channel.key);
    if (!keys.remove(channel.key)) {
      keys.add(channel.key);
      list.insert(0, channel);
    }
    ids.value = keys;
    saved.value = list;
    _save();
  }

  static const defaultGroups = ['General', 'Sports', 'News', 'Movies', 'Kids'];

  /// Distinct category names present in [saved], with [defaultGroups] available as presets.
  static List<String> get groups {
    final seen = <String>{};
    final out = <String>[];
    for (final c in saved.value) {
      if (seen.add(c.group)) out.add(c.group);
    }
    return out;
  }

  /// Moves favorite [key] to [group].
  static void setGroup(String key, String group) {
    final trimmed = group.trim();
    final target = trimmed.isEmpty ? 'General' : trimmed;
    var changed = false;
    final next = [
      for (final c in saved.value)
        if (c.key == key && c.group != target) ...[
          () {
            changed = true;
            return c.copyWith(group: target);
          }(),
        ] else
          c,
    ];
    if (!changed) return;
    saved.value = next;
    _save();
  }

  /// A portal's channel: [url] is its stream's address.
  static void toggle(VerifiedPortal p, IptvStream s, {required String url}) =>
      toggleChannel(FavoriteChannel(key: keyOf(p, s), title: s.name, url: url, logo: s.icon, from: portalLabel(p)));

  /// Favorites starred before there was a list of them are only a key. Given their portal's
  /// channels (the portal is open), they get their name, picture and address, and join the list.
  static void adopt(VerifiedPortal p, Iterable<IptvStream> streams, String Function(IptvStream) urlOf) {
    final prefix = '${p.key}|';
    final have = {for (final c in saved.value) c.key};
    final bare = {
      for (final k in ids.value)
        if (k.startsWith(prefix) && !have.contains(k)) k,
    };
    if (bare.isEmpty) return;
    final found = [
      for (final s in streams)
        if (bare.contains(keyOf(p, s))) FavoriteChannel(key: keyOf(p, s), title: s.name, url: urlOf(s), logo: s.icon, from: portalLabel(p)),
    ];
    if (found.isEmpty) return;
    saved.value = [...saved.value, ...found];
    _save();
  }

  /// Records a recently played live channel so it appears under Recently watched.
  static void recordRecent(FavoriteChannel channel) {
    if (channel.url.isEmpty) return;
    final list = [channel, ...recent.value.where((c) => c.key != channel.key && c.url != channel.url)].take(_recentCap).toList();
    recent.value = list;
    unawaited(_saveRecent());
  }

  static Future<void> _saveRecent() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_recentKey, json.encode([for (final c in recent.value) c.toJson()]));
    } catch (_) {}
  }

  static Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_prefsKey, ids.value.toList());
      await prefs.setString(_savedKey, json.encode([for (final c in saved.value) c.toJson()]));
    } catch (_) {
      // kept in memory; saved with the next change
    }
  }

  /// Tests: as on a device where nothing was ever starred.
  @visibleForTesting
  static void debugReset() {
    _loaded = false;
    ids.value = const {};
    saved.value = const [];
    recent.value = const [];
  }
}
