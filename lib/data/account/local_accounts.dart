import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/lang.dart';
import '../lan_sync/lan_sync_models.dart' show LanSyncCrypto;
import 'account_sync.dart' show SyncSource;

/// A household/local account replicated over Bubble LAN Sync (never sent to cloud servers).
/// Passwords are stored strictly as salted iterated HMAC-SHA256 hashes.
@immutable
class LocalAccountRecord {
  const LocalAccountRecord({
    required this.id,
    required this.username,
    required this.name,
    required this.saltHex,
    required this.passwordHash,
    required this.updatedMs,
    this.email = '',
    this.avatarUrl = '',
    this.avatarLabel = '',
    this.createdMs = 0,
    this.sessionVersion = 0,
    this.pinSalt = '',
    this.pinHash = '',
    this.requirePinOnKnownDevices = true,
  });

  final String id;
  final String username;
  final String name;
  final String email;
  final String avatarUrl;
  final String avatarLabel;
  final String saltHex;
  final String passwordHash;
  final int createdMs;
  final int updatedMs;

  /// Incremented on password change when the user chooses to log out other devices.
  final int sessionVersion;

  /// Optional salted SHA-256 4-digit personal account PIN synced across Bubble LAN devices.
  final String pinSalt;
  final String pinHash;

  /// When true, previously signed-in devices must also enter the account PIN on entry/switch.
  final bool requirePinOnKnownDevices;

  bool get hasPin => pinHash.isNotEmpty && pinSalt.isNotEmpty;

  static String hashPin(String pin, String saltHex) =>
      sha256.convert(utf8.encode('vyse.acct_pin:$saltHex:${pin.trim()}')).toString();

  bool checkPin(String pin) {
    if (!hasPin) return true;
    return LanSyncCrypto.constantTimeEquals(hashPin(pin, pinSalt), pinHash);
  }

  LocalAccountRecord copyWith({
    String? name,
    String? email,
    String? avatarUrl,
    String? avatarLabel,
    String? saltHex,
    String? passwordHash,
    int? updatedMs,
    int? sessionVersion,
    String? pinSalt,
    String? pinHash,
    bool? requirePinOnKnownDevices,
  }) => LocalAccountRecord(
    id: id,
    username: username,
    name: name ?? this.name,
    email: email ?? this.email,
    avatarUrl: avatarUrl ?? this.avatarUrl,
    avatarLabel: avatarLabel ?? this.avatarLabel,
    saltHex: saltHex ?? this.saltHex,
    passwordHash: passwordHash ?? this.passwordHash,
    createdMs: createdMs,
    updatedMs: updatedMs ?? this.updatedMs,
    sessionVersion: sessionVersion ?? this.sessionVersion,
    pinSalt: pinSalt ?? this.pinSalt,
    pinHash: pinHash ?? this.pinHash,
    requirePinOnKnownDevices: requirePinOnKnownDevices ?? this.requirePinOnKnownDevices,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'username': username,
    'name': name,
    if (email.isNotEmpty) 'email': email,
    if (avatarUrl.isNotEmpty) 'avatarUrl': avatarUrl,
    if (avatarLabel.isNotEmpty) 'avatarLabel': avatarLabel,
    'salt': saltHex,
    'hash': passwordHash,
    'c': createdMs,
    'u': updatedMs,
    if (sessionVersion > 0) 'sv': sessionVersion,
    if (hasPin) 'pinSalt': pinSalt,
    if (hasPin) 'pinHash': pinHash,
    if (hasPin) 'requirePinKnown': requirePinOnKnownDevices,
  };

  static LocalAccountRecord? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = '${raw['id'] ?? ''}'.trim();
    final username = '${raw['username'] ?? ''}'.trim().toLowerCase();
    final salt = '${raw['salt'] ?? ''}'.trim();
    final hash = '${raw['hash'] ?? ''}'.trim();
    if (id.isEmpty || username.isEmpty || salt.isEmpty || hash.isEmpty) return null;
    return LocalAccountRecord(
      id: id,
      username: username,
      name: '${raw['name'] ?? username}'.trim(),
      email: '${raw['email'] ?? ''}'.trim().toLowerCase(),
      avatarUrl: '${raw['avatarUrl'] ?? ''}'.trim(),
      avatarLabel: '${raw['avatarLabel'] ?? ''}'.trim(),
      saltHex: salt,
      passwordHash: hash,
      createdMs: (raw['c'] as num?)?.toInt() ?? 0,
      updatedMs: (raw['u'] as num?)?.toInt() ?? 0,
      sessionVersion: (raw['sv'] as num?)?.toInt() ?? 0,
      pinSalt: '${raw['pinSalt'] ?? ''}',
      pinHash: '${raw['pinHash'] ?? ''}',
      requirePinOnKnownDevices: raw['requirePinKnown'] is bool ? raw['requirePinKnown'] as bool : true,
    );
  }
}

/// Human-readable error raised by [LocalAccounts].
class LocalAccountException implements Exception {
  const LocalAccountException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Device-wide registry of local Bubble LAN accounts (`device.lan.local_accounts`).
///
/// Paired devices inside the same Bubble LAN Sync mesh replicate these records over the
/// HMAC-authenticated HTTP channel so accounts created on one device can sign in on any
/// other household device with zero cloud server required.
abstract final class LocalAccounts {
  static const _prefsKey = 'device.lan.local_accounts';
  static const int _iterations = 4096;

  static final changes = ValueNotifier<int>(0);
  static final _records = <String, LocalAccountRecord>{};
  static bool _loaded = false;
  static SharedPreferences? _prefs;

  static bool get isReady => _loaded;
  static List<LocalAccountRecord> get all => _records.values.toList(growable: false);

  /// Standard [SyncSource] attached **only** to `LanBubbleSync` (never `AccountSync`).
  static final SyncSource syncSource = SyncSource(
    kind: 'local_accounts',
    snapshot: () async {
      await ensureLoaded();
      return {for (final e in _records.entries) e.key: e.value.toJson()};
    },
    apply: (key, data) async {
      await ensureLoaded();
      if (data == null) {
        if (_records.remove(key) != null) {
          await _save();
          changes.value++;
        }
        return;
      }
      final rec = LocalAccountRecord.fromJson(data);
      if (rec == null) return;
      final prev = _records[key];
      if (prev != null && prev.updatedMs > rec.updatedMs) return;
      _records[key] = rec;
      await _save();
      changes.value++;
    },
    changes: changes,
    timeOf: (d) => (d['u'] as num?)?.toInt(),
    isReady: () => _loaded,
  );

  static Future<void> ensureLoaded([SharedPreferences? prefsOverride]) async {
    if (_loaded && prefsOverride == null) return;
    _prefs = prefsOverride ?? await SharedPreferences.getInstance();
    _records.clear();
    try {
      final raw = _prefs!.getString(_prefsKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = json.decode(raw);
        if (decoded is Map) {
          for (final e in decoded.entries) {
            final rec = LocalAccountRecord.fromJson(e.value);
            if (rec != null) _records[rec.id] = rec;
          }
        }
      }
    } catch (_) {}
    _loaded = true;
  }

  static Future<void> _save() async {
    final p = _prefs ?? await SharedPreferences.getInstance();
    _prefs = p;
    await p.setString(
      _prefsKey,
      json.encode({for (final e in _records.entries) e.key: e.value.toJson()}),
    );
  }

  @visibleForTesting
  static void debugReset() {
    _records.clear();
    _loaded = false;
    _prefs = null;
  }

  static LocalAccountRecord? byId(String id) => _records[id];

  static LocalAccountRecord? findByLogin(String identity) {
    final q = identity.trim().toLowerCase();
    if (q.isEmpty) return null;
    for (final r in _records.values) {
      if (r.username == q || (r.email.isNotEmpty && r.email == q)) return r;
    }
    return null;
  }

  static bool usernameAvailable(String username) {
    final u = username.trim().toLowerCase();
    return !_records.values.any((r) => r.username == u);
  }

  static String _randomHex(int bytes) {
    final rng = Random.secure();
    return [for (var i = 0; i < bytes; i++) rng.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
  }

  /// Pure salted iterated HMAC-SHA256 password hash (no plaintext ever stored).
  static String hashPassword(String password, String saltHex) {
    final key = utf8.encode(password);
    var mac = Hmac(sha256, key).convert(utf8.encode('vyse.local:$saltHex')).bytes;
    for (var i = 1; i < _iterations; i++) {
      mac = Hmac(sha256, key).convert(mac).bytes;
    }
    return [for (final b in mac) b.toRadixString(16).padLeft(2, '0')].join();
  }

  static bool verifyPassword(LocalAccountRecord record, String password) {
    final computed = hashPassword(password, record.saltHex);
    return LanSyncCrypto.constantTimeEquals(computed, record.passwordHash);
  }

  static Future<LocalAccountRecord> register({
    required String email,
    required String username,
    required String name,
    required String password,
    String avatarUrl = '',
    String avatarLabel = '',
  }) async {
    await ensureLoaded();
    final cleanUser = username.trim().toLowerCase();
    final cleanEmail = email.trim().toLowerCase();
    final cleanName = name.trim().isNotEmpty ? name.trim() : cleanUser;
    if (!RegExp(r'^[a-z0-9_.]{3,20}$').hasMatch(cleanUser)) {
      throw LocalAccountException(tr('Usernames are 3–20 characters: letters, numbers, _ and .'));
    }
    if (cleanEmail.isNotEmpty && !cleanEmail.contains('@')) {
      throw LocalAccountException(tr('Enter a valid email address.'));
    }
    if (password.length < 8) {
      throw LocalAccountException(tr('Passwords need at least 8 characters.'));
    }
    if (!usernameAvailable(cleanUser)) {
      throw LocalAccountException(tr('That username is taken.'));
    }
    if (cleanEmail.isNotEmpty && _records.values.any((r) => r.email == cleanEmail)) {
      throw LocalAccountException(tr('An account already uses that email.'));
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final salt = _randomHex(16);
    final rec = LocalAccountRecord(
      id: 'local_${_randomHex(6)}',
      username: cleanUser,
      name: cleanName,
      email: cleanEmail,
      avatarUrl: avatarUrl,
      avatarLabel: avatarLabel,
      saltHex: salt,
      passwordHash: hashPassword(password, salt),
      createdMs: now,
      updatedMs: now,
    );
    _records[rec.id] = rec;
    await _save();
    changes.value++;
    return rec;
  }

  static Future<LocalAccountRecord> authenticate(String identity, String password) async {
    await ensureLoaded();
    final rec = findByLogin(identity);
    if (rec == null || !verifyPassword(rec, password)) {
      throw LocalAccountException(tr('Wrong email, username or password.'));
    }
    return rec;
  }

  static Future<LocalAccountRecord?> updateProfile(
    String id, {
    String? name,
    String? avatarUrl,
    String? avatarLabel,
  }) async {
    await ensureLoaded();
    final prev = _records[id];
    if (prev == null) return null;
    final next = prev.copyWith(
      name: name,
      avatarUrl: avatarUrl,
      avatarLabel: avatarLabel,
      updatedMs: DateTime.now().millisecondsSinceEpoch,
    );
    _records[id] = next;
    await _save();
    changes.value++;
    return next;
  }

  static Future<LocalAccountRecord> changePassword(
    String id,
    String current,
    String next, {
    bool bumpSession = true,
  }) async {
    await ensureLoaded();
    final prev = _records[id];
    if (prev == null) throw LocalAccountException(tr('Account not found.'));
    if (!verifyPassword(prev, current)) {
      throw LocalAccountException(tr('Your current password is wrong.'));
    }
    if (next.length < 8) {
      throw LocalAccountException(tr('Passwords need at least 8 characters.'));
    }
    final salt = _randomHex(16);
    final updated = prev.copyWith(
      saltHex: salt,
      passwordHash: hashPassword(next, salt),
      sessionVersion: bumpSession ? prev.sessionVersion + 1 : prev.sessionVersion,
      updatedMs: DateTime.now().millisecondsSinceEpoch,
    );
    _records[id] = updated;
    await _save();
    changes.value++;
    return updated;
  }

  /// Sets, updates, or clears (`null`/empty) the optional 4-digit personal account PIN synced
  /// across Bubble LAN devices.
  static Future<LocalAccountRecord?> setPin(
    String id,
    String? pin, {
    bool requireOnKnownDevices = true,
  }) async {
    await ensureLoaded();
    final prev = _records[id];
    if (prev == null) return null;
    final clean = pin?.trim() ?? '';
    final LocalAccountRecord updated;
    if (clean.isEmpty) {
      updated = prev.copyWith(
        pinSalt: '',
        pinHash: '',
        requirePinOnKnownDevices: false,
        updatedMs: DateTime.now().millisecondsSinceEpoch,
      );
    } else {
      if (!RegExp(r'^\d{4}$').hasMatch(clean)) {
        throw LocalAccountException(tr('PIN must be exactly 4 digits.'));
      }
      final salt = _randomHex(12);
      updated = prev.copyWith(
        pinSalt: salt,
        pinHash: LocalAccountRecord.hashPin(clean, salt),
        requirePinOnKnownDevices: requireOnKnownDevices,
        updatedMs: DateTime.now().millisecondsSinceEpoch,
      );
    }
    _records[id] = updated;
    await _save();
    changes.value++;
    return updated;
  }

  /// Updates only whether the existing account PIN is required on previously signed-in devices.
  static Future<LocalAccountRecord?> setRequirePinOnKnownDevices(String id, bool require) async {
    await ensureLoaded();
    final prev = _records[id];
    if (prev == null || !prev.hasPin) return prev;
    final updated = prev.copyWith(
      requirePinOnKnownDevices: require,
      updatedMs: DateTime.now().millisecondsSinceEpoch,
    );
    _records[id] = updated;
    await _save();
    changes.value++;
    return updated;
  }

  static Future<void> remove(String id) async {
    await ensureLoaded();
    if (_records.remove(id) != null) {
      await _save();
      changes.value++;
    }
  }
}
