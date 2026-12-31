// Profiles (2026-12-04, the user: "netflix style who's watching? and you can make up to 5
// profiles ... each profile has its own continue watching, settings, trakt sync, simkl ect ect,
// its own data"; and then: "can we make it not restart and smooth").
//
// A profile's data is what belongs to a person: the settings, Continue watching and Up next,
// My List, the music library, manga favourites, history and pins, audiobooks in progress, Live TV
// favourites, the VyseTV account it is signed in with, its Trakt, Simkl and AniList sign-ins and
// what they know, and the tracker updates still waiting to go out. Only one profile's data is in
// place at a time; the others' wait in files of their own (profiles/<id>.json).
//
// Changing profile happens while VyseTV runs ([swapTo], then the app reloads each of those parts:
// screens/profiles/profile_switch.dart). Everything else is the device's and shared by every
// profile: Downloads, this device's own settings (device.*), debrid, Usenet, FebBox, media
// servers, IPTV playlists, caches and the update checks.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/lang.dart';
import '../app_settings.dart';
import '../trackers/token_store.dart';
import '../trackers/tracker.dart';

class Profile {
  const Profile({
    required this.id,
    required this.name,
    this.color = 0,
    this.pinSalt = '',
    this.pinHash = '',
    this.localAccountId = '',
  });
  final String id;
  final String name;

  /// Which of [Profiles.colors] its picture is.
  final int color;

  /// Optional salted SHA-256 4-digit PIN lock (never stored in plaintext).
  final String pinSalt;
  final String pinHash;

  /// Optional Bubble LAN local account ID bound to this profile (avoids duplicates in LAN discovery).
  final String localAccountId;

  bool get hasPin => pinHash.isNotEmpty && pinSalt.isNotEmpty;

  static String hashPin(String pin, String salt) {
    final digest = sha256.convert(utf8.encode('vyse.pin:$salt:${pin.trim()}'));
    return digest.toString();
  }

  bool checkPin(String pin) {
    if (!hasPin) return true;
    final a = utf8.encode(hashPin(pin, pinSalt));
    final b = utf8.encode(pinHash);
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'color': color,
    if (hasPin) 'pinSalt': pinSalt,
    if (hasPin) 'pinHash': pinHash,
    if (localAccountId.isNotEmpty) 'localAccountId': localAccountId,
  };
  static Profile? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String) return null;
    return Profile(
      id: j['id'] as String,
      name: '${j['name'] ?? tr('Profile')}',
      color: (j['color'] as num?)?.toInt() ?? 0,
      pinSalt: '${j['pinSalt'] ?? ''}',
      pinHash: '${j['pinHash'] ?? ''}',
      localAccountId: '${j['localAccountId'] ?? ''}',
    );
  }

  Profile copyWith({String? name, int? color, String? pinSalt, String? pinHash, String? localAccountId}) => Profile(
    id: id,
    name: name ?? this.name,
    color: color ?? this.color,
    pinSalt: pinSalt ?? this.pinSalt,
    pinHash: pinHash ?? this.pinHash,
    localAccountId: localAccountId ?? this.localAccountId,
  );
}

abstract final class Profiles {
  /// The colours a profile's picture can be.
  static const colors = [0xFF4F7CFF, 0xFFE5484D, 0xFF2EB67D, 0xFFF5A524, 0xFFA855F7, 0xFF14B8C4, 0xFFEC4899, 0xFF8B9BB4];

  // (kept apart from every profile's data: never swapped)
  static const _listKey = 'vyse.profiles.list';
  static const _activeKey = 'vyse.profiles.active';
  static const _nextKey = 'vyse.profiles.next'; // (1.0.8 switched on the next start)
  static const _askKey = 'vyse.profiles.ask';
  static const _pickedKey = 'vyse.profiles.picked';

  /// Every profile, in order. Empty until a second one is made: until then there is only "you".
  static final list = ValueNotifier<List<Profile>>(const []);

  /// The profile whose data is in place.
  static final active = ValueNotifier<String?>(null);

  /// Ask "Who's watching?" each time VyseTV opens (with two profiles or more).
  static final ask = ValueNotifier<bool>(true);

  static Profile? get current => list.value.where((p) => p.id == active.value).firstOrNull;

  /// Whether "Who's watching?" opens as the app starts (with multiple local profiles).
  static bool get askNow => list.value.length > 1 && ask.value;

  /// Whether "Who's watching?" should open at startup, including when Bubble LAN accounts
  /// are discovered on the local network even before a second local profile exists.
  static bool shouldAskAtStart({bool hasLanAccounts = false}) => ask.value && (list.value.length > 1 || hasLanAccounts);

  /// Whether saved key [k] is a profile's own (swapped with it) rather than the device's.
  @visibleForTesting
  static bool mine(String k) {
    if (k.startsWith('vyse.profiles.') || k.startsWith('device.')) return false;
    return AppSettings.keys.contains(k) ||
        k == 'watch.progress' ||
        k == 'watch.upNext' ||
        k == 'mylist.items' ||
        k.startsWith('music.') ||
        k.startsWith('manga.') ||
        k.startsWith('novel.') ||
        k.startsWith('radio.') ||
        k.startsWith('ai_trans.') ||
        k == 'audiobooks.recents' ||
        k.startsWith('live_tv_favorite_') ||
        k == 'iptv.vod.places' ||
        k == 'vyse.auth' ||
        k == 'vyse.local_auth' ||
        k == 'vyse.local_auth_sv' ||
        k.startsWith('sync.known.') ||
        k.startsWith('trackers.');
  }

  /// First thing as VyseTV starts: reads the profiles (and finishes a switch 1.0.8 left for
  /// its next start).
  static Future<void> prepare() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _read(prefs);
      final next = prefs.getString(_nextKey);
      await prefs.remove(_pickedKey);
      if (next == null) return;
      await prefs.remove(_nextKey);
      final from = active.value;
      if (from == null || next == from || !list.value.any((p) => p.id == next)) return;
      await _swap(prefs, from: from, to: next);
      active.value = next;
      await prefs.setString(_activeKey, next);
    } catch (e) {
      debugPrint('Profiles: $e');
    }
  }

  static void _read(SharedPreferences prefs) {
    try {
      final raw = prefs.getString(_listKey);
      final l = raw == null ? const [] : (json.decode(raw) as List);
      list.value = [for (final j in l) ?Profile.fromJson(j)];
    } catch (_) {
      list.value = const [];
    }
    final a = prefs.getString(_activeKey);
    active.value = list.value.any((p) => p.id == a) ? a : list.value.firstOrNull?.id;
    ask.value = prefs.getBool(_askKey) ?? true;
  }

  static Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_listKey, json.encode([for (final p in list.value) p.toJson()]));
    if (active.value != null) await prefs.setString(_activeKey, active.value!);
    await prefs.setBool(_askKey, ask.value);
  }

  static Future<void> setAsk(bool on) async {
    ask.value = on;
    await _save();
  }

  static int _made = 0;
  static String _newId() {
    String id;
    do {
      id = 'p${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${(_made++).toRadixString(36)}';
    } while (list.value.any((p) => p.id == id));
    return id;
  }

  /// A new profile named [name]. With [copySettings], it starts with the settings and addons of
  /// the profile in use (none of its history, lists or sign-ins). The first one made also makes
  /// a profile of what is here now, named [youName].
  static Future<Profile?> add(String name, {int color = 1, bool copySettings = true, Set<String> settingKeys = const {}, String? youName}) async {
    final prefs = await SharedPreferences.getInstance();
    var l = [...list.value];
    if (l.isEmpty) {
      final me = Profile(id: _newId(), name: youName ?? tr('You'), color: 0);
      l = [me];
      active.value = me.id;
    }
    final p = Profile(id: _newId(), name: name.trim().isEmpty ? tr('Profile {n}', {'n': l.length + 1}) : name.trim(), color: color);
    // its data to start with
    final prefsOut = <String, Object?>{};
    if (copySettings) {
      for (final k in prefs.getKeys()) {
        if (!mine(k) || !settingKeys.contains(k)) continue;
        prefsOut[k] = _value(prefs.get(k));
      }
    }
    await _write(p.id, {'prefs': prefsOut, 'tokens': const {}, 'outbox': null});
    list.value = [...l, p];
    await _save();
    return p;
  }

  static Future<void> rename(String id, {String? name, int? color}) async {
    list.value = [for (final p in list.value) p.id == id ? p.copyWith(name: name, color: color) : p];
    await _save();
  }

  /// Sets or clears (`null` / empty) an optional 4-digit PIN lock on profile [id].
  static Future<void> setPin(String id, String? pin) async {
    final clean = pin?.trim() ?? '';
    if (clean.isEmpty) {
      list.value = [for (final p in list.value) p.id == id ? p.copyWith(pinSalt: '', pinHash: '') : p];
    } else {
      final rng = Random.secure();
      final salt = [for (var i = 0; i < 12; i++) rng.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
      final hash = Profile.hashPin(clean, salt);
      list.value = [for (final p in list.value) p.id == id ? p.copyWith(pinSalt: salt, pinHash: hash) : p];
    }
    await _save();
  }

  /// Creates a new local profile bound directly to an existing Bubble/local account ID so
  /// signing in on another device never overwrites or removes that device's existing profile.
  static Future<Profile?> addForLocalAccount({
    required String localAccountId,
    required String name,
    int color = 1,
    bool copySettings = true,
    Set<String> settingKeys = const {},
    String? youName,
  }) async {
    final p = await add(name, color: color, copySettings: copySettings, settingKeys: settingKeys, youName: youName);
    if (p == null) return null;
    final f = await _file(p.id);
    final Map<String, dynamic> data = await f.exists() ? (json.decode(await f.readAsString()) as Map<String, dynamic>) : {'prefs': <String, Object?>{}, 'tokens': const {}, 'outbox': null};
    final prefsMap = Map<String, Object?>.from((data['prefs'] as Map?) ?? const {});
    prefsMap['vyse.local_auth'] = localAccountId;
    data['prefs'] = prefsMap;
    await _write(p.id, data);
    final linked = p.copyWith(localAccountId: localAccountId);
    list.value = [for (final x in list.value) x.id == p.id ? linked : x];
    await _save();
    return linked;
  }

  /// Removes profile [id] and everything it kept. Not the one in use: switch away from it
  /// first ([swapTo]).
  static Future<bool> remove(String id) async {
    if (id == active.value) return false;
    list.value = [for (final p in list.value) if (p.id != id) p];
    try {
      final f = await _file(id);
      if (await f.exists()) await f.delete();
    } catch (_) {}
    // one left: no more asking, it's simply VyseTV again
    if (list.value.length == 1) list.value = const [];
    await _save();
    return true;
  }

  /// Sets the data of the profile in use aside and puts [id]'s in its place, while the app
  /// runs. The caller has every part of the app read its data again
  /// (screens/profiles/profile_switch.dart).
  static Future<void> swapTo(String id) async {
    final from = active.value;
    if (from == null || id == from || !list.value.any((p) => p.id == id)) return;
    final prefs = await SharedPreferences.getInstance();
    await _swap(prefs, from: from, to: id);
    active.value = id;
    await _save();
  }

  /// Tests: where the profiles' files go.
  @visibleForTesting
  static Directory? debugDir;

  // ── a profile's data ──

  static Future<Directory> _support() async => debugDir ?? await getApplicationSupportDirectory();

  static Future<File> _file(String id) async {
    final dir = Directory('${(await _support()).path}${Platform.pathSeparator}profiles');
    await dir.create(recursive: true);
    return File('${dir.path}${Platform.pathSeparator}$id.json');
  }

  static Future<void> _write(String id, Map<String, Object?> data) async {
    final f = await _file(id);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(json.encode(data), flush: true);
    if (await f.exists()) await f.delete();
    await tmp.rename(f.path);
  }

  static Object? _value(Object? v) => v is List ? [for (final x in v) '$x'] : v;

  static Future<File> _outbox() async => File('${(await _support()).path}${Platform.pathSeparator}tracker_outbox.json');

  static Future<void> _put(SharedPreferences prefs, String k, Object? v) async {
    if (v is bool) {
      await prefs.setBool(k, v);
    } else if (v is int) {
      await prefs.setInt(k, v);
    } else if (v is double) {
      await prefs.setDouble(k, v);
    } else if (v is String) {
      await prefs.setString(k, v);
    } else if (v is List) {
      await prefs.setStringList(k, [for (final x in v) '$x']);
    }
  }

  /// Sets [from]'s data aside and puts [to]'s in its place.
  static Future<void> _swap(SharedPreferences prefs, {required String from, required String to}) async {
    // what's here now, kept as [from]'s
    final keep = <String, Object?>{};
    for (final k in prefs.getKeys()) {
      if (mine(k)) keep[k] = _value(prefs.get(k));
    }
    final tokens = <String, Object?>{};
    for (final id in TrackerId.values) {
      final t = await TokenStore.read(id);
      if (t != null) tokens[id.name] = t.toJson();
    }
    final outbox = await _outbox();
    final pending = await outbox.exists() ? await outbox.readAsString() : null;
    await _write(from, {'prefs': keep, 'tokens': tokens, 'outbox': pending});

    // [to]'s, in place
    final f = await _file(to);
    final Map<String, dynamic> theirs = await f.exists() ? (json.decode(await f.readAsString()) as Map<String, dynamic>) : const {};
    for (final k in keep.keys) {
      await prefs.remove(k);
    }
    final p = (theirs['prefs'] as Map?) ?? const {};
    for (final e in p.entries) {
      final k = '${e.key}';
      if (k.startsWith('vyse.profiles.') || k.startsWith('device.')) continue;
      // (what is the device's comes back only where it is missing: 1.0.8 swapped everything)
      if (mine(k) || !prefs.containsKey(k)) await _put(prefs, k, e.value);
    }
    final t = (theirs['tokens'] as Map?) ?? const {};
    for (final id in TrackerId.values) {
      final j = t[id.name];
      if (j is Map) {
        await TokenStore.write(id, TrackerToken.fromJson(Map<String, dynamic>.from(j)));
      } else {
        await TokenStore.delete(id);
      }
    }
    final o = theirs['outbox'];
    if (o is String) {
      await outbox.writeAsString(o, flush: true);
    } else if (await outbox.exists()) {
      await outbox.delete();
    }
  }
}
