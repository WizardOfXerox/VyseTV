// What VyseTV keeps of Telegram on this device.
//
// The sign-in (the session's keys: as good as a password), a proxy (its secret or password)
// and a person's own app key go in the system's secure store, as every other sign-in does
// (lib/data/trackers/token_store.dart); never in the settings file, never in a log. What was
// watched and where you stopped is ordinary data and goes with the settings.
//
// All of it is the device's, shared by every profile, as debrid and media servers are.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'telegram_models.dart';

/// The signed-in account: the session (keys per data centre) and who it is.
class TgSaved {
  const TgSaved({required this.session, required this.apiId, required this.name, this.username});
  final String session;

  /// The app key it was made with: a session only works with the key that signed it in.
  final int apiId;
  final String name;
  final String? username;

  Map<String, Object?> toJson() => {'s': session, 'a': apiId, 'n': name, 'u': ?username};

  static TgSaved? fromJson(Object? j) {
    if (j is! Map || j['s'] is! String) return null;
    return TgSaved(session: j['s'] as String, apiId: (j['a'] as num?)?.toInt() ?? 0, name: '${j['n'] ?? ''}', username: j['u'] as String?);
  }
}

/// Something you started watching, to carry on with from the Telegram page.
class TgPlace {
  const TgPlace({required this.video, required this.position, required this.duration, required this.at, this.peer});
  final TgVideo video;
  final Duration position;
  final Duration duration;
  final DateTime at;

  /// How to reach the chat again without the chat list (its access number).
  final Map<String, Object?>? peer;

  double get fraction => duration.inMilliseconds <= 0 ? 0 : (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);

  /// Watched to the end (or near enough): not offered to carry on with.
  bool get finished => duration > Duration.zero && (duration - position) < const Duration(seconds: 90) && fraction > .9;

  Map<String, Object?> toJson() => {
        'c': video.chatKey,
        't': video.chatTitle,
        'm': video.messageId,
        's': video.size,
        'd': video.date.millisecondsSinceEpoch,
        'f': video.fileName,
        'cap': video.caption.length > 300 ? video.caption.substring(0, 300) : video.caption,
        'mime': video.mime,
        'len': video.duration?.inSeconds,
        'w': video.width,
        'h': video.height,
        'pos': position.inSeconds,
        'dur': duration.inSeconds,
        'at': at.millisecondsSinceEpoch,
        'p': ?peer,
      };

  static TgPlace? fromJson(Object? j) {
    if (j is! Map || j['c'] is! String || j['m'] is! num) return null;
    int n(String k) => (j[k] as num?)?.toInt() ?? 0;
    return TgPlace(
      video: TgVideo(
        chatKey: j['c'] as String,
        chatTitle: '${j['t'] ?? ''}',
        messageId: n('m'),
        size: n('s'),
        date: DateTime.fromMillisecondsSinceEpoch(n('d')),
        fileName: '${j['f'] ?? ''}',
        caption: '${j['cap'] ?? ''}',
        mime: '${j['mime'] ?? ''}',
        duration: j['len'] is num ? Duration(seconds: n('len')) : null,
        width: n('w'),
        height: n('h'),
      ),
      position: Duration(seconds: n('pos')),
      duration: Duration(seconds: n('dur')),
      at: DateTime.fromMillisecondsSinceEpoch(n('at')),
      peer: j['p'] is Map ? Map<String, Object?>.from(j['p'] as Map) : null,
    );
  }
}

abstract final class TelegramStore {
  static const _storage = FlutterSecureStorage(mOptions: MacOsOptions(usesDataProtectionKeychain: false));
  static const _sessionKey = 'telegram.session';
  static const _proxyKey = 'telegram.proxy';
  static const _appKey = 'telegram.appkey';
  static const _placesKey = 'telegram.places';

  static Future<String?> _read(String k) async {
    try {
      return await _storage.read(key: k);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _write(String k, String? v) async {
    try {
      if (v == null) {
        await _storage.delete(key: k);
      } else {
        await _storage.write(key: k, value: v);
      }
    } catch (e) {
      // (the error, never the value)
      debugPrint('Telegram: the secure store refused $k (${e.runtimeType})');
    }
  }

  static Future<TgSaved?> session() async {
    final raw = await _read(_sessionKey);
    if (raw == null) return null;
    try {
      return TgSaved.fromJson(json.decode(raw));
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveSession(TgSaved? s) => _write(_sessionKey, s == null ? null : json.encode(s.toJson()));

  static Future<TgProxy?> proxy() async {
    final raw = await _read(_proxyKey);
    return raw == null ? null : TgProxy.parse(raw);
  }

  static Future<void> saveProxy(TgProxy? p) => _write(_proxyKey, p?.link);

  /// The person's own app key, when they gave one: (api_id, api_hash).
  static Future<(int, String)?> appKey() async {
    final raw = await _read(_appKey);
    if (raw == null) return null;
    try {
      final j = json.decode(raw) as Map;
      final id = (j['id'] as num).toInt();
      final hash = j['hash'] as String;
      return id > 0 && hash.length == 32 ? (id, hash) : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveAppKey((int, String)? k) => _write(_appKey, k == null ? null : json.encode({'id': k.$1, 'hash': k.$2}));

  /// What you were watching, newest first.
  static Future<List<TgPlace>> places() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_placesKey);
      if (raw == null) return const [];
      return [for (final j in json.decode(raw) as List) ?TgPlace.fromJson(j)];
    } catch (_) {
      return const [];
    }
  }

  static Future<void> savePlaces(List<TgPlace> list) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (list.isEmpty) {
        await prefs.remove(_placesKey);
      } else {
        await prefs.setString(_placesKey, json.encode([for (final p in list.take(40)) p.toJson()]));
      }
    } catch (_) {}
  }

  /// Signing out: the session and what was watched go; a proxy and an own key stay (they are
  /// about this device's network and this person's choice, not the account).
  static Future<void> forgetAccount() async {
    await saveSession(null);
    await savePlaces(const []);
  }
}
