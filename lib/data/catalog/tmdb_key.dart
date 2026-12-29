import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../../core/lang.dart';
import '../net.dart';
import 'tmdb_reach.dart';

/// VyseTV's own TMDB key, used when you haven't added yours. Override it at build time with
/// --dart-define=TMDB_API_KEY=...
const builtInTmdbKey = String.fromEnvironment('TMDB_API_KEY', defaultValue: 'b3556f3b206e16f82df4d1f6fd4545e6');

const _host = 'api.themoviedb.org';

/// The key every TMDB request goes out with: your own from themoviedb.org when you added one on
/// this device, VyseTV's otherwise. Yours is kept in the system keychain (never in plain
/// settings, never synced to your VyseTV account).
///
/// TMDB hands out two kinds, and both work: a v3 API key (32 letters and digits) goes in the
/// address as `api_key`; a v4 API Read Access Token (a long one starting `eyJ`) goes in an
/// `Authorization: Bearer` header. When TMDB stops taking yours, VyseTV's is used instead and
/// [stale] says so, so nothing stops working.
class TmdbKey {
  static const _storage = FlutterSecureStorage(mOptions: MacOsOptions(usesDataProtectionKeychain: false));
  static const _key = 'tmdb.key';

  static String? _own;

  /// A key of your own is saved on this device.
  static final own = ValueNotifier<bool>(false);

  /// TMDB no longer takes your key (it said so this session): VyseTV's is used until you add a
  /// new one.
  static final stale = ValueNotifier<bool>(false);

  /// Reads the saved key as the app starts.
  static Future<void> initialize() async {
    try {
      final v = await _storage.read(key: _key);
      if (v != null && v.isNotEmpty) _own = v;
    } catch (_) {}
    own.value = _own != null;
  }

  /// The key requests go out with: yours, or VyseTV's when none is saved or TMDB no longer
  /// takes yours.
  static String get current => _own != null && !stale.value ? _own! : builtInTmdbKey;

  /// A key as people paste it: spaces, quotes, a "Bearer " or "api_key=" in front, gone.
  static String tidy(String raw) => raw
      .trim()
      .replaceFirst(RegExp(r'^(authorization:\s*)?bearer\s+', caseSensitive: false), '')
      .replaceFirst(RegExp(r'^api_key=', caseSensitive: false), '')
      .replaceAll(RegExp('["\'\\s]'), '');

  /// A v4 API Read Access Token (a JWT), not a v3 API key.
  static bool isToken(String key) => key.startsWith('eyJ');

  /// [uri] asked with [key] ([current] when not given): a v3 key as the first thing in the
  /// address, a v4 token in a header. The address and the headers to send it with.
  static (Uri, Map<String, String>) authorize(Uri uri, {String? key}) {
    final k = key ?? current;
    if (isToken(k)) return (uri, {'Authorization': 'Bearer $k', 'Accept': 'application/json'});
    return (uri.replace(queryParameters: {'api_key': k, ...uri.queryParameters}), const {});
  }

  /// TMDB's v3 API at [path] ('/movie/5') with [query], asked with [current]. When TMDB refuses
  /// your key, the same is asked again with VyseTV's, and [stale] is set.
  ///
  /// A request that gets no answer at all, and VyseTV's key refused, are told to [TmdbReach]
  /// (which may turn Encrypted DNS on, or offer a key of your own: tmdb_reach.dart).
  static Future<http.Response> get(String path, {Map<String, String> query = const {}, Duration timeout = const Duration(seconds: 15)}) async {
    final uri = Uri.https(_host, '/3$path', query.isEmpty ? null : query);
    final key = current;
    final started = DateTime.now();
    final http.Response res;
    try {
      res = await _send(uri, key, timeout);
    } catch (e) {
      TmdbReach.failed(e, started);
      rethrow;
    }
    TmdbReach.answered();
    if (key == _own && key != builtInTmdbKey && _refused(res)) {
      stale.value = true;
      return _send(uri, builtInTmdbKey, timeout);
    }
    if (key == builtInTmdbKey && _refused(res)) TmdbReach.keyRefused();
    return res;
  }

  static Future<http.Response> _send(Uri uri, String key, Duration timeout) {
    final (url, headers) = authorize(uri, key: key);
    return netClient.get(url, headers: headers).timeout(timeout);
  }

  /// TMDB's answer to a key it doesn't take: 401 (status_code 7, "Invalid API key"; 10 for a
  /// suspended one).
  static bool _refused(http.Response res) => res.statusCode == 401;

  /// Asks TMDB whether it takes [raw]. True: it does. False: it doesn't. Throws when TMDB can't
  /// be reached (or answers anything else).
  static Future<bool> verify(String raw) async {
    final key = tidy(raw);
    if (key.isEmpty) return false;
    final res = await _send(Uri.https(_host, '/3/authentication'), key, const Duration(seconds: 12));
    if (_refused(res)) return false;
    if (res.statusCode != 200) throw http.ClientException(tr('TMDB answered {statusCode}', {'statusCode': res.statusCode}), res.request?.url);
    final body = json.decode(utf8.decode(res.bodyBytes, allowMalformed: true));
    return body is Map && body['success'] == true;
  }

  /// Checks [raw] with TMDB and keeps it when TMDB takes it: every TMDB request uses it from
  /// then on. False when TMDB doesn't take it (nothing changes then); throws when TMDB can't be
  /// reached.
  static Future<bool> save(String raw) async {
    final key = tidy(raw);
    if (!await verify(key)) return false;
    _own = key;
    try {
      await _storage.write(key: _key, value: key);
    } catch (_) {}
    stale.value = false;
    own.value = true;
    // (what failed asks again, with it)
    TmdbReach.retry.value++;
    return true;
  }

  /// Forgets your key: VyseTV's is used again.
  static Future<void> remove() async {
    _own = null;
    try {
      await _storage.delete(key: _key);
    } catch (_) {}
    stale.value = false;
    own.value = false;
  }

  /// Returns the user's own TMDB API key (if configured) for explicit settings backup.
  static Future<String?> exportKeyForBackup() async {
    if (_own != null && _own!.trim().isNotEmpty) return _own!.trim();
    try {
      final v = await _storage.read(key: _key);
      return (v != null && v.trim().isNotEmpty) ? v.trim() : null;
    } catch (_) {
      return null;
    }
  }

  /// Restores a custom TMDB key from backup without requiring an immediate network verify.
  static Future<void> restoreKeyFromBackup(String? raw) async {
    final key = raw == null ? '' : tidy(raw);
    if (key.isEmpty) {
      await remove();
      return;
    }
    _own = key;
    try {
      await _storage.write(key: _key, value: key);
    } catch (_) {}
    stale.value = false;
    own.value = true;
  }
}
