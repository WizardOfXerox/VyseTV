import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/lang.dart';
import '../app_settings.dart';
import '../net.dart';
import '../server_config.dart';
import 'local_accounts.dart';

// The account server's address is this build's own and is not in the repository:
// see server_config.example.dart.
export '../server_config.dart' show accountServer;

class AccountUser {
  const AccountUser({
    required this.id,
    required this.email,
    required this.username,
    required this.name,
    required this.verified,
    this.bio = '',
    this.bannerUrl = '',
    this.private = false,
    this.dmsOff = false,
    this.hideActivity = false,
    this.onlineListHidden = false,
    this.statusMode = 'online',
    this.customStatus = '',
    this.termsAt,
    this.created,
    this.partyBanned = false,
    this.isLocal = false,
    this.hasPin = false,
    this.requirePinOnKnownDevices = false,
  });
  final String id;
  final String email;
  final String username;
  final String name;
  final bool verified;

  // Party profile
  final String bio;
  final String bannerUrl;
  final bool private; // nobody else can add me; only friends see bio, banner, status line and activity
  final bool dmsOff; // nobody can message (otherwise friends can)
  final bool hideActivity; // don't show what I'm watching
  final bool onlineListHidden; // left out of Party's online list (private or not)
  final String statusMode; // online, idle, dnd, invisible
  final String customStatus;
  final DateTime? termsAt; // Party rules accepted
  final DateTime? created;
  final bool partyBanned; // removed from Party by an admin
  /// True for a household/LAN Bubble account created with no cloud server.
  final bool isLocal;

  /// Whether this local account has a personal 4-digit PIN set (synced over Bubble LAN).
  final bool hasPin;

  /// Whether previously signed-in devices must also enter the account PIN.
  final bool requirePinOnKnownDevices;
}

/// Sign-up, sign-in and sign-out. Supports a hybrid model:
/// - When [accountServer] is configured, uses PocketBase cloud accounts (+ Party & AccountSync).
/// - When [accountServer] is empty (or offline fallback), uses [LocalAccounts] replicated over
///   Bubble LAN Sync with salted iterated password hashes.
class Account {
  static late final PocketBase pb;
  static final user = ValueNotifier<AccountUser?>(null);
  static const _key = 'vyse.auth';
  static const _localKey = 'vyse.local_auth';
  static const _localSvKey = 'vyse.local_auth_sv';
  static bool _pulling = false;
  static bool _watchingLocalChanges = false;
  static Timer? _pushTimer;

  /// Set when a synced password change revokes this device's active local session.
  static final remoteSignedOut = ValueNotifier<String?>(null);

  static bool get cloudConfigured => accountServer.trim().isNotEmpty;
  static bool get isCloudSignedIn => user.value != null && !user.value!.isLocal;

  static Future<void> initialize() async {
    final prefs = await SharedPreferences.getInstance();
    await LocalAccounts.ensureLoaded(prefs);
    pb = PocketBase(
      accountServer,
      // gets through even where the local DNS won't answer for the server's name
      httpClientFactory: resilientClient,
      authStore: AsyncAuthStore(
        save: (data) => prefs.setString(_key, data),
        initial: prefs.getString(_key),
        clear: () => prefs.remove(_key),
      ),
    );
    _fromStore(prefs);
    pb.authStore.onChange.listen((_) => _fromStore(prefs));
    if (!_watchingLocalChanges) {
      _watchingLocalChanges = true;
      LocalAccounts.changes.addListener(_onLocalAccountsChanged);
    }
    for (final s in [AppSettings.displayName, AppSettings.avatarUrl, AppSettings.avatarLabel]) {
      s.addListener(_schedulePush);
    }
    // Refresh the saved cloud session; only a real "no longer valid" signs out, not being offline.
    if (cloudConfigured && pb.authStore.isValid) {
      unawaited(
        pb.collection('users').authRefresh().then((_) {}, onError: (Object e) {
          if (e is ClientException && (e.statusCode == 401 || e.statusCode == 403 || e.statusCode == 404)) pb.authStore.clear();
        }),
      );
    }
  }

  /// Takes up the session saved now (another profile's is in place): signed in as it, or
  /// signed out when it has none.
  static Future<void> reload() async {
    final prefs = await SharedPreferences.getInstance();
    await LocalAccounts.ensureLoaded(prefs);
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) {
      if (pb.authStore.isValid || pb.authStore.token.isNotEmpty) pb.authStore.clear();
      _fromStore(prefs);
      return;
    }
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final r = j['record'] ?? j['model'];
      pb.authStore.save('${j['token'] ?? ''}', r is Map ? RecordModel.fromJson(Map<String, dynamic>.from(r)) : null);
    } catch (_) {
      pb.authStore.clear();
    }
    _fromStore(prefs);
  }

  static bool get signedIn => user.value != null;

  static void _applyLocalUser(LocalAccountRecord rec) {
    user.value = AccountUser(
      id: rec.id,
      email: rec.email,
      username: rec.username,
      name: rec.name,
      verified: false,
      created: rec.createdMs > 0 ? DateTime.fromMillisecondsSinceEpoch(rec.createdMs) : null,
      isLocal: true,
      hasPin: rec.hasPin,
      requirePinOnKnownDevices: rec.requirePinOnKnownDevices,
    );
    _pulling = true;
    if (rec.name.isNotEmpty) AppSettings.displayName.set(rec.name);
    AppSettings.avatarUrl.set(rec.avatarUrl.isEmpty ? null : rec.avatarUrl);
    AppSettings.avatarLabel.set(rec.avatarLabel.isEmpty ? null : rec.avatarLabel);
    _pulling = false;
  }

  static Future<void> _onLocalAccountsChanged() async {
    final u = user.value;
    if (u == null || !u.isLocal) return;
    final rec = LocalAccounts.byId(u.id);
    if (rec == null) return;
    final prefs = await SharedPreferences.getInstance();
    final savedId = prefs.getString(_localKey);
    if (savedId != rec.id) return;
    final savedSv = prefs.getInt(_localSvKey) ?? 0;
    if (rec.sessionVersion > savedSv) {
      final uname = rec.username;
      signOut();
      remoteSignedOut.value = tr('Password for @{username} was changed on another device — please sign in again.', {'username': uname});
      return;
    }
    if (u.hasPin != rec.hasPin ||
        u.requirePinOnKnownDevices != rec.requirePinOnKnownDevices ||
        u.name != rec.name) {
      _applyLocalUser(rec);
    }
  }

  static void _fromStore([SharedPreferences? prefs]) {
    final r = cloudConfigured && pb.authStore.isValid ? pb.authStore.record : null;
    if (r == null) {
      final localId = prefs?.getString(_localKey);
      final rec = localId != null && localId.isNotEmpty ? LocalAccounts.byId(localId) : null;
      if (rec != null) {
        final savedSv = prefs?.getInt(_localSvKey) ?? 0;
        if (rec.sessionVersion > savedSv) {
          if (prefs != null) {
            unawaited(prefs.remove(_localKey));
            unawaited(prefs.remove(_localSvKey));
          }
          user.value = null;
          return;
        }
        _applyLocalUser(rec);
        return;
      }
      user.value = null;
      return;
    }
    user.value = AccountUser(
      id: r.id,
      email: r.getStringValue('email'),
      username: r.getStringValue('username'),
      name: r.getStringValue('name'),
      verified: r.getBoolValue('verified'),
      bio: r.getStringValue('bio'),
      bannerUrl: r.getStringValue('bannerUrl'),
      private: r.getStringValue('visibility') == 'private',
      dmsOff: r.getStringValue('dmPolicy') == 'nobody',
      hideActivity: r.getBoolValue('hideActivity'),
      onlineListHidden: r.getStringValue('onlineList') == 'hide',
      statusMode: r.getStringValue('statusMode').isEmpty ? 'online' : r.getStringValue('statusMode'),
      customStatus: r.getStringValue('customStatus'),
      termsAt: DateTime.tryParse(r.getStringValue('termsAt')),
      created: DateTime.tryParse(r.getStringValue('created')),
      partyBanned: r.getBoolValue('partyBanned'),
    );
    // the account's profile is the one shown in the app
    _pulling = true;
    final name = r.getStringValue('name');
    final avatar = r.getStringValue('avatarUrl');
    final label = r.getStringValue('avatarLabel');
    if (name.isNotEmpty) AppSettings.displayName.set(name);
    if (avatar.isNotEmpty) {
      AppSettings.avatarUrl.set(avatar);
      AppSettings.avatarLabel.set(label.isEmpty ? null : label);
    } else {
      AppSettings.avatarUrl.set(null);
      AppSettings.avatarLabel.set(label.isEmpty ? null : label);
    }
    _pulling = false;
  }

  static int _pushFailures = 0;

  /// Profile edits made in the app go up to the account (cloud or local Bubble record).
  static void _schedulePush() {
    if (_pulling || !signedIn) return;
    _pushTimer?.cancel();
    _pushTimer = Timer(const Duration(milliseconds: 600), () async {
      final u = user.value;
      if (u == null) return;
      if (u.isLocal) {
        final updated = await LocalAccounts.updateProfile(
          u.id,
          name: AppSettings.displayName.value,
          avatarUrl: AppSettings.avatarUrl.value ?? '',
          avatarLabel: AppSettings.avatarLabel.value ?? '',
        );
        if (updated != null) {
          user.value = AccountUser(
            id: updated.id,
            email: updated.email,
            username: updated.username,
            name: updated.name,
            verified: false,
            created: updated.createdMs > 0 ? DateTime.fromMillisecondsSinceEpoch(updated.createdMs) : null,
            isLocal: true,
          );
        }
        return;
      }
      if (!cloudConfigured) return;
      try {
        final r = await pb.collection('users').update(u.id, body: {
          'name': AppSettings.displayName.value,
          'avatarUrl': AppSettings.avatarUrl.value ?? '',
          'avatarLabel': AppSettings.avatarLabel.value ?? '',
        });
        _pushFailures = 0;
        pb.authStore.save(pb.authStore.token, r);
      } catch (_) {
        if (++_pushFailures <= 3) {
          _pushTimer = Timer(Duration(seconds: 3 * _pushFailures), _schedulePush);
        }
      }
    });
  }

  static Future<void> signIn(String identity, String password) async {
    if (!cloudConfigured) {
      final rec = await LocalAccounts.authenticate(identity, password);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_localKey, rec.id);
      await prefs.setInt(_localSvKey, rec.sessionVersion);
      _applyLocalUser(rec);
      return;
    }
    await pb.collection('users').authWithPassword(identity.trim().toLowerCase(), password);
  }

  /// Creates the account with the profile already set up on this device, then signs in.
  /// Falls back to a local Bubble LAN account when no PocketBase [accountServer] is set.
  static Future<void> register({required String email, required String username, required String name, required String password}) async {
    final local = AppSettings.displayName.value;
    final resolvedName = name.trim().isNotEmpty ? name.trim() : (local == 'Guest' ? username.trim() : local);
    if (!cloudConfigured) {
      final rec = await LocalAccounts.register(
        email: email,
        username: username,
        name: resolvedName,
        password: password,
        avatarUrl: AppSettings.avatarUrl.value ?? '',
        avatarLabel: AppSettings.avatarLabel.value ?? '',
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_localKey, rec.id);
      _applyLocalUser(rec);
      return;
    }
    await pb.collection('users').create(body: {
      'email': email.trim().toLowerCase(),
      'username': username.trim().toLowerCase(),
      'name': resolvedName,
      'password': password,
      'passwordConfirm': password,
      'emailVisibility': false,
      'avatarUrl': AppSettings.avatarUrl.value ?? '',
      'avatarLabel': AppSettings.avatarLabel.value ?? '',
    });
    await signIn(email, password);
  }

  /// Saves Party profile fields (bio, bannerUrl, visibility, dmPolicy, hideActivity, onlineList, statusMode,
  /// customStatus, avatarUrl) on the account. Throws when the server refuses, e.g. a bad image link.
  static Future<void> updateProfile(Map<String, dynamic> body) async {
    final u = user.value;
    if (u == null) return;
    if (u.isLocal) {
      final updated = await LocalAccounts.updateProfile(
        u.id,
        name: body['name'] is String ? body['name'] as String : null,
        avatarUrl: body['avatarUrl'] is String ? body['avatarUrl'] as String : null,
        avatarLabel: body['avatarLabel'] is String ? body['avatarLabel'] as String : null,
      );
      if (updated != null) _applyLocalUser(updated);
      return;
    }
    final r = await pb.collection('users').update(u.id, body: body);
    pb.authStore.save(pb.authStore.token, r);
  }

  /// Fetches the account again (after the server changed something on it).
  static Future<void> refresh() async {
    if (cloudConfigured && pb.authStore.isValid) await pb.collection('users').authRefresh();
  }

  /// Forgot password, step 1: emails a 6-digit code if the email or username has an account.
  static Future<void> requestPasswordReset(String identity) =>
      pb.send('/api/vyse/reset/request', method: 'POST', body: {'login': identity.trim().toLowerCase()});

  /// Step 2: sets the new password with the emailed code, then signs in with it.
  static Future<void> resetPassword(String identity, String code, String password) async {
    await pb.send('/api/vyse/reset/confirm', method: 'POST', body: {'login': identity.trim().toLowerCase(), 'code': code.trim(), 'password': password});
    await signIn(identity, password);
  }

  /// Changes the password. When [signOutOthers] is true (default), other devices must sign in
  /// again with the new password; when false, other devices stay signed in (local Bubble accounts).
  static Future<void> changePassword(String current, String next, {bool signOutOthers = true}) async {
    final u = user.value;
    if (u == null) return;
    if (u.isLocal) {
      final updated = await LocalAccounts.changePassword(u.id, current, next, bumpSession: signOutOthers);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_localSvKey, updated.sessionVersion);
      _applyLocalUser(updated);
      return;
    }
    await pb.collection('users').update(u.id, body: {'oldPassword': current, 'password': next, 'passwordConfirm': next});
    await signIn(u.email, next);
  }

  /// Sets, updates, or clears (`null`/empty) the signed-in local account's personal 4-digit PIN.
  static Future<void> setAccountPin(String? pin, {bool requireOnKnownDevices = true}) async {
    final u = user.value;
    if (u == null || !u.isLocal) return;
    final updated = await LocalAccounts.setPin(u.id, pin, requireOnKnownDevices: requireOnKnownDevices);
    if (updated != null) _applyLocalUser(updated);
  }

  /// Updates whether an existing personal account PIN is required on previously signed-in devices.
  static Future<void> setRequirePinOnKnownDevices(bool require) async {
    final u = user.value;
    if (u == null || !u.isLocal) return;
    final updated = await LocalAccounts.setRequirePinOnKnownDevices(u.id, require);
    if (updated != null) _applyLocalUser(updated);
  }

  /// Deletes the account for good once the password checks out. Leaves any party room first (a
  /// room's owner can't be deleted while it's theirs; it passes to the next member, or closes).
  /// Friends, messages, synced data and the party profile go with the account on the server.
  /// Null once it's gone; otherwise why not.
  static Future<String?> deleteAccount(String password) async {
    final u = user.value;
    if (u == null) return null;
    if (u.isLocal) {
      try {
        await LocalAccounts.authenticate(u.username, password);
      } catch (e) {
        return describe(e, signingIn: true);
      }
      await LocalAccounts.remove(u.id);
      signOut();
      return null;
    }
    try {
      await pb.collection('users').authWithPassword(u.email.isNotEmpty ? u.email : u.username, password);
    } catch (e) {
      return e is ClientException && e.statusCode == 400 ? tr("That password isn't right.") : describe(e);
    }
    try {
      await pb.send('/api/vyse/rooms/leave', method: 'POST');
    } catch (_) {}
    try {
      await pb.collection('users').delete(u.id);
    } catch (e) {
      return describe(e);
    }
    signOut();
    return null;
  }

  /// Back to a guest profile on this device.
  static void signOut() {
    if (cloudConfigured && pb.authStore.isValid) pb.authStore.clear();
    unawaited(SharedPreferences.getInstance().then((p) {
      p.remove(_localKey);
      p.remove(_localSvKey);
    }));
    user.value = null;
    _pulling = true;
    AppSettings.displayName.set('Guest');
    AppSettings.avatarUrl.set(null);
    AppSettings.avatarLabel.set(null);
    _pulling = false;
  }

  /// Null when the username can be taken; otherwise why not ("taken", "reserved", "invalid").
  static Future<String?> usernameProblem(String name) async {
    final n = name.trim().toLowerCase();
    if (!RegExp(r'^[a-z0-9_.]{3,20}$').hasMatch(n)) return 'invalid';
    if (!cloudConfigured) {
      await LocalAccounts.ensureLoaded();
      return LocalAccounts.usernameAvailable(n) ? null : 'taken';
    }
    try {
      final r = await netClient.get(Uri.parse('$accountServer/api/vyse/username/${Uri.encodeComponent(n)}')).timeout(const Duration(seconds: 15));
      final j = json.decode(r.body) as Map<String, dynamic>;
      return j['available'] == true ? null : (j['reason'] as String? ?? 'taken');
    } catch (_) {
      return 'unknown'; // can't check right now; the server still refuses duplicates on sign-up
    }
  }

  /// A plain-language message for a failed request.
  static String describe(Object e, {bool signingIn = false}) {
    if (e is LocalAccountException) return e.message;
    if (e is! ClientException) return tr('Something went wrong. Try again.');
    if (e.statusCode == 0) return tr("Can't reach the server. Check your connection.");
    if (e.statusCode == 429) return tr('Too many attempts. Wait a minute and try again.');
    final data = (e.response['data'] as Map?) ?? const {};
    String? code(String field) => ((data[field] as Map?)?['code']) as String?;
    switch (code('username')) {
      case 'validation_not_unique':
        return tr('That username is taken.');
      case 'validation_reserved':
        return tr("That username isn't available.");
      case null:
        break;
      default:
        return tr('Usernames are 3–20 characters: letters, numbers, _ and .');
    }
    switch (code('email')) {
      case 'validation_not_unique':
        return tr('An account already uses that email.');
      case null:
        break;
      default:
        return tr('Enter a valid email address.');
    }
    if (code('oldPassword') != null) return tr('Your current password is wrong.');
    if (code('password') != null) return tr('Passwords need at least 8 characters.');
    if (signingIn && e.statusCode == 400) return tr('Wrong email, username or password.');
    final msg = e.response['message'];
    return msg is String && msg.isNotEmpty ? msg : tr('Something went wrong. Try again.');
  }
}
