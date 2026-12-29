import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/lang.dart';
import '../app_settings.dart';
import '../catalog/tmdb_key.dart';
import '../lan_sync/lan_bubble_sync.dart';
import '../lan_sync/lan_sync_models.dart';
import '../profiles/profiles.dart';
import '../sources/debrid/debrid.dart';
import '../sources/film_sources/febbox_account.dart';
import '../translation/translation_settings.dart';
import '../usenet/usenet_sources.dart';
import 'account_sync.dart' show SyncSource;

@immutable
class VyseBackupScopeDescriptor {
  const VyseBackupScopeDescriptor({
    required this.id,
    required String title,
    required String subtitle,
    this.isCredential = false,
  }) : _title = title, _subtitle = subtitle;

  final String id;
  final String _title;
  String get title => tr(_title);
  final String _subtitle;
  String get subtitle => tr(_subtitle);
  final bool isCredential;
}

abstract final class VyseBackupScopes {
  static const aiTranslation = 'ai_translation';
  static const lanPrefs = 'lan_prefs';
  static const profileIdentity = 'profile_identity';
  static const credentials = 'credentials';

  static const extra = <VyseBackupScopeDescriptor>[
    VyseBackupScopeDescriptor(
      id: aiTranslation,
      title: 'AI Translation Config',
      subtitle: 'Provider, languages, style, custom prompt, model names, custom URLs & glossary (keys separate).',
    ),
    VyseBackupScopeDescriptor(
      id: lanPrefs,
      title: 'LAN Sync Preferences',
      subtitle: 'Category toggles, discovery preference, port & manual TV IPs (never clones device ID or bubble secret).',
    ),
    VyseBackupScopeDescriptor(
      id: profileIdentity,
      title: 'Profile Name & Avatar',
      subtitle: 'Display name, avatar image & badge label for the active profile.',
    ),
    VyseBackupScopeDescriptor(
      id: credentials,
      title: 'API Keys & Usenet Credentials',
      subtitle: 'Debrid keys, FebBox token, custom TMDB key, AI Translation keys, and Usenet providers/indexers. Keep private.',
      isCredential: true,
    ),
  ];

  static final List<VyseBackupScopeDescriptor> all = [
    for (final c in LanSyncCategories.all)
      VyseBackupScopeDescriptor(id: c.id, title: c.title, subtitle: _what(c.english)),
    ...extra,
  ];

  /// A LAN Sync category's words for a backup: what it holds ("Syncs favorites, …" is
  /// "Favorites, …"), as a backup copies and does not sync.
  static String _what(String s) => s.startsWith('Syncs ') && s.length > 7 ? '${s[6].toUpperCase()}${s.substring(7)}' : s;

  static String titleFor(String id) {
    for (final s in all) {
      if (s.id == id) return s.title;
    }
    return id;
  }

  static final Set<String> settingsOnlyPreset = {
    LanSyncCategories.settings,
    aiTranslation,
    lanPrefs,
  };

  static final Set<String> fullNoCredentialsPreset = {
    for (final c in LanSyncCategories.all) c.id,
    aiTranslation,
    lanPrefs,
    profileIdentity,
  };

  static final Set<String> completeWithCredentialsPreset = {
    ...fullNoCredentialsPreset,
    credentials,
  };
}

@immutable
class VyseBackupPreview {
  const VyseBackupPreview({
    required this.exportedAtMs,
    required this.deviceName,
    required this.platform,
    required this.profileName,
    required this.availableScopes,
    required this.scopeCounts,
    required this.containsCredentials,
  });

  final int exportedAtMs;
  final String deviceName;
  final String platform;
  final String profileName;
  final Set<String> availableScopes;
  final Map<String, int> scopeCounts;
  final bool containsCredentials;

  DateTime get exportedAt => DateTime.fromMillisecondsSinceEpoch(exportedAtMs);

  int get totalItems => scopeCounts.values.fold(0, (a, b) => a + b);
}

class VyseBackupDocument {
  const VyseBackupDocument({
    required this.exportedAtMs,
    required this.deviceName,
    required this.platform,
    required this.profileName,
    required this.profileId,
    required this.includedScopes,
    required this.categories,
    this.aiTranslation,
    this.lanPrefs,
    this.profileIdentity,
    this.credentials,
  });

  static const formatId = 'vysetv.backup';
  static const currentVersion = 1;

  final int exportedAtMs;
  final String deviceName;
  final String platform;
  final String profileName;
  final String profileId;
  final Set<String> includedScopes;
  final Map<String, Map<String, Map<String, Map<String, dynamic>>>> categories;
  final Map<String, dynamic>? aiTranslation;
  final Map<String, dynamic>? lanPrefs;
  final Map<String, String>? profileIdentity;
  final Map<String, dynamic>? credentials;

  bool get containsCredentials => credentials != null && credentials!.isNotEmpty;

  Map<String, Object?> toJson() => {
    'format': formatId,
    'version': currentVersion,
    'exportedAtMs': exportedAtMs,
    'deviceName': deviceName,
    'platform': platform,
    'profileName': profileName,
    'profileId': profileId,
    'includedScopes': (includedScopes.toList()..sort()),
    'categories': {
      for (final cat in categories.entries)
        cat.key: {
          for (final kind in cat.value.entries) kind.key: kind.value,
        },
    },
    if (aiTranslation != null) 'aiTranslation': aiTranslation,
    if (lanPrefs != null) 'lanPrefs': lanPrefs,
    if (profileIdentity != null) 'profileIdentity': profileIdentity,
    if (credentials != null) 'credentials': credentials,
  };

  String encode({bool pretty = true}) =>
      pretty ? const JsonEncoder.withIndent('  ').convert(toJson()) : jsonEncode(toJson());

  static VyseBackupDocument parseJsonOrThrow(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      throw FormatException(tr('Backup content is empty.'));
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (e) {
      throw FormatException(tr('Invalid JSON backup: {e}', {'e': e}));
    }
    if (decoded is! Map) {
      throw FormatException(tr('Backup root must be a JSON object.'));
    }
    if (decoded['format'] != formatId) {
      throw FormatException(tr('This file is not a VyseTV settings backup.'));
    }
    final version = (decoded['version'] as num?)?.toInt();
    if (version == null || version < 1 || version > currentVersion) {
      throw FormatException(tr('Unsupported VyseTV backup version ({version}).', {'version': version}));
    }

    final categories = <String, Map<String, Map<String, Map<String, dynamic>>>>{};
    final rawCats = decoded['categories'];
    if (rawCats is Map) {
      for (final catEntry in rawCats.entries) {
        final catId = '${catEntry.key}'.trim();
        if (catId.isEmpty || catEntry.value is! Map) continue;
        final kinds = <String, Map<String, Map<String, dynamic>>>{};
        for (final kindEntry in (catEntry.value as Map).entries) {
          final kind = '${kindEntry.key}'.trim();
          if (kind.isEmpty || kindEntry.value is! Map) continue;
          final items = <String, Map<String, dynamic>>{};
          for (final itemEntry in (kindEntry.value as Map).entries) {
            final itemKey = '${itemEntry.key}';
            if (itemEntry.value is Map) {
              items[itemKey] = Map<String, dynamic>.from(itemEntry.value as Map);
            }
          }
          kinds[kind] = items;
        }
        categories[catId] = kinds;
      }
    }

    final rawScopes = decoded['includedScopes'];
    final included = <String>{
      if (rawScopes is List)
        for (final s in rawScopes)
          if ('$s'.trim().isNotEmpty) '$s'.trim(),
    };

    Map<String, dynamic>? optMap(Object? v) => v is Map ? Map<String, dynamic>.from(v) : null;
    Map<String, String>? optStringMap(Object? v) {
      if (v is! Map) return null;
      return {for (final e in v.entries) '${e.key}': '${e.value ?? ''}'};
    }

    final ai = optMap(decoded['aiTranslation']);
    final lan = optMap(decoded['lanPrefs']);
    final identity = optStringMap(decoded['profileIdentity']);
    final creds = optMap(decoded['credentials']);

    if (included.isEmpty) {
      included.addAll(categories.keys);
      if (ai != null) included.add(VyseBackupScopes.aiTranslation);
      if (lan != null) included.add(VyseBackupScopes.lanPrefs);
      if (identity != null) included.add(VyseBackupScopes.profileIdentity);
      if (creds != null && creds.isNotEmpty) included.add(VyseBackupScopes.credentials);
    }

    return VyseBackupDocument(
      exportedAtMs: (decoded['exportedAtMs'] as num?)?.toInt() ?? 0,
      deviceName: '${decoded['deviceName'] ?? 'VyseTV Device'}',
      platform: '${decoded['platform'] ?? 'unknown'}',
      profileName: '${decoded['profileName'] ?? 'Default'}',
      profileId: '${decoded['profileId'] ?? 'default'}',
      includedScopes: included,
      categories: categories,
      aiTranslation: ai,
      lanPrefs: lan,
      profileIdentity: identity,
      credentials: creds,
    );
  }

  static VyseBackupDocument? tryParseJson(String raw) {
    try {
      return parseJsonOrThrow(raw);
    } catch (_) {
      return null;
    }
  }

  VyseBackupPreview preview() {
    final counts = <String, int>{};
    final available = <String>{};

    for (final cat in categories.entries) {
      var sum = 0;
      for (final kind in cat.value.values) {
        sum += kind.length;
      }
      if (sum > 0 || includedScopes.contains(cat.key)) {
        available.add(cat.key);
        counts[cat.key] = sum;
      }
    }

    if (aiTranslation != null && aiTranslation!.isNotEmpty) {
      available.add(VyseBackupScopes.aiTranslation);
      counts[VyseBackupScopes.aiTranslation] = 1;
    }
    if (lanPrefs != null && lanPrefs!.isNotEmpty) {
      available.add(VyseBackupScopes.lanPrefs);
      counts[VyseBackupScopes.lanPrefs] = 1;
    }
    if (profileIdentity != null && profileIdentity!.isNotEmpty) {
      available.add(VyseBackupScopes.profileIdentity);
      counts[VyseBackupScopes.profileIdentity] = 1;
    }
    if (credentials != null && credentials!.isNotEmpty) {
      var credCount = 0;
      if (credentials!['debrid'] is Map) credCount += (credentials!['debrid'] as Map).length;
      if (credentials!['febbox'] is String && (credentials!['febbox'] as String).isNotEmpty) credCount++;
      if (credentials!['tmdb'] is String && (credentials!['tmdb'] as String).isNotEmpty) credCount++;
      if (credentials!['aiTranslationKeys'] is Map) {
        credCount += (credentials!['aiTranslationKeys'] as Map).length;
      }
      final usenet = credentials!['usenet'];
      if (usenet is Map) {
        if (usenet['providers'] is List) credCount += (usenet['providers'] as List).length;
        if (usenet['indexers'] is List) credCount += (usenet['indexers'] as List).length;
      }
      if (credCount > 0) {
        available.add(VyseBackupScopes.credentials);
        counts[VyseBackupScopes.credentials] = credCount;
      }
    }

    return VyseBackupPreview(
      exportedAtMs: exportedAtMs,
      deviceName: deviceName,
      platform: platform,
      profileName: profileName,
      availableScopes: available,
      scopeCounts: counts,
      containsCredentials: (counts[VyseBackupScopes.credentials] ?? 0) > 0,
    );
  }
}

@immutable
class VyseBackupApplyResult {
  const VyseBackupApplyResult({
    required this.appliedItems,
    required this.removedItems,
    required this.appliedScopes,
    required this.warnings,
    this.safetyBackupPath,
  });

  final int appliedItems;
  final int removedItems;
  final Set<String> appliedScopes;
  final List<String> warnings;
  final String? safetyBackupPath;
}

@immutable
class VyseBackupFileInfo {
  const VyseBackupFileInfo({
    required this.file,
    required this.fileName,
    required this.sizeBytes,
    required this.modifiedAt,
    required this.preview,
    required this.isSafetySnapshot,
  });

  final File file;
  final String fileName;
  final int sizeBytes;
  final DateTime modifiedAt;
  final VyseBackupPreview preview;
  final bool isSafetySnapshot;
}

class BackupWebBridgeSession {
  const BackupWebBridgeSession({
    required this.url,
    required this.port,
    required this.token,
  });

  final String url;
  final int port;
  final String token;
}

class BackupWebBridge {
  BackupWebBridge({
    required VyseBackupDocument Function() buildDocument,
    required Future<void> Function(VyseBackupDocument doc) onUploaded,
  }) : _buildDocument = buildDocument,
       _onUploaded = onUploaded;

  final VyseBackupDocument Function() _buildDocument;
  final Future<void> Function(VyseBackupDocument doc) _onUploaded;
  HttpServer? _server;
  String _token = '';

  static const _maxUploadBytes = 32 << 20;

  Future<BackupWebBridgeSession> start({InternetAddress? bindAddress, String? overrideHost}) async {
    await stop();
    _token = _randomToken(14);
    final server = await HttpServer.bind(bindAddress ?? InternetAddress.anyIPv4, 0, shared: true);
    _server = server;
    server.listen(_handleRequest, onError: (_) {});
    final host = overrideHost ?? await LanBubbleNode.firstLocalIPv4() ?? '127.0.0.1';
    return BackupWebBridgeSession(
      url: 'http://$host:${server.port}/?t=$_token',
      port: server.port,
      token: _token,
    );
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    await s?.close(force: true);
  }

  Future<void> _handleRequest(HttpRequest req) async {
    final res = req.response;
    try {
      final token = req.uri.queryParameters['t'] ?? '';
      if (_token.isEmpty || token != _token) {
        res.statusCode = HttpStatus.forbidden;
        res.headers.contentType = ContentType.text;
        res.write('Forbidden: invalid or expired backup session token.');
        await res.close();
        return;
      }

      if (req.method == 'GET' && (req.uri.path == '/' || req.uri.path == '/backup')) {
        final doc = _buildDocument();
        final p = doc.preview();
        res.statusCode = HttpStatus.ok;
        res.headers.contentType = ContentType.html;
        res.write(_renderHtmlPage(doc, p, _token));
        await res.close();
        return;
      }

      if (req.method == 'GET' && req.uri.path == '/download') {
        final doc = _buildDocument();
        final stamp = _formatFileStamp(DateTime.fromMillisecondsSinceEpoch(doc.exportedAtMs));
        final fileName = 'vysetv-backup-$stamp.json';
        final bytes = utf8.encode(doc.encode(pretty: true));
        res.statusCode = HttpStatus.ok;
        res.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
        res.headers.set('Content-Disposition', 'attachment; filename="$fileName"');
        res.add(bytes);
        await res.close();
        return;
      }

      if (req.method == 'POST' && req.uri.path == '/upload') {
        final builder = BytesBuilder(copy: false);
        var total = 0;
        await for (final chunk in req) {
          total += chunk.length;
          if (total > _maxUploadBytes) {
            res.statusCode = HttpStatus.requestEntityTooLarge;
            res.headers.contentType = ContentType.json;
            res.write(jsonEncode({'ok': false, 'error': tr('Backup file exceeds 32 MB limit.')}));
            await res.close();
            return;
          }
          builder.add(chunk);
        }
        final text = utf8.decode(builder.takeBytes(), allowMalformed: false);
        final doc = VyseBackupDocument.parseJsonOrThrow(text);
        final p = doc.preview();
        await _onUploaded(doc);
        res.statusCode = HttpStatus.ok;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({'ok': true, 'items': p.totalItems, 'scopes': p.availableScopes.length}));
        await res.close();
        return;
      }

      res.statusCode = HttpStatus.notFound;
      res.write('Not found');
      await res.close();
    } catch (e) {
      try {
        res.statusCode = HttpStatus.badRequest;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({'ok': false, 'error': '$e'}));
        await res.close();
      } catch (_) {}
    }
  }

  static String _randomToken(int len) {
    const chars = 'abcdefghjkmnpqrstuvwxyz23456789';
    final rng = Random.secure();
    return List.generate(len, (_) => chars[rng.nextInt(chars.length)]).join();
  }

  static String _esc(String s) => const HtmlEscape().convert(s);

  static String _renderHtmlPage(VyseBackupDocument doc, VyseBackupPreview p, String token) {
    final safeDevice = _esc(doc.deviceName);
    final safeProfile = _esc(doc.profileName);
    final safeToken = Uri.encodeQueryComponent(token);
    return '''<!DOCTYPE html>
${Lang.htmlTag}
<head>
<meta charset="utf-8"/>
<meta name="viewport" content="width=device-width, initial-scale=1"/>
<title>VyseTV · ${tr('Backup & Restore')}</title>
<style>
  body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; background:#0b0c12; color:#eef1f8; margin:0; padding:24px 16px; }
  .card { max-width:520px; margin:0 auto; background:#151824; border:1px solid #262b3d; border-radius:16px; padding:22px; }
  h1 { font-size:20px; margin:0 0 8px; }
  p { color:#a0a8be; font-size:14px; line-height:1.45; margin:0 0 18px; }
  .btn { display:block; width:100%; box-sizing:border-box; padding:13px 16px; border-radius:10px; border:0; font-size:15px; font-weight:700; cursor:pointer; text-align:center; text-decoration:none; }
  .primary { background:#f59e0b; color:#111; margin-bottom:18px; }
  .secondary { background:#23283a; color:#eef1f8; }
  hr { border:0; border-top:1px solid #262b3d; margin:18px 0; }
  input[type=file] { width:100%; margin:8px 0 14px; color:#cbd5e1; }
  #status { margin-top:12px; font-size:13px; color:#93c5fd; min-height:18px; }
</style>
</head>
<body>
<div class="card">
  <h1>${tr('VyseTV Backup & Restore')}</h1>
  <p>${tr('Connected to {device} (profile: {profile}).', {'device': '<strong>$safeDevice</strong>', 'profile': safeProfile})} ${trn(p.totalItems, 'Selected backup holds {n} item.', 'Selected backup holds {n} items.')}${p.containsCredentials ? ' ${tr('It includes API keys.')}' : ''}</p>
  <a class="btn primary" href="/download?t=$safeToken">${tr('Download Backup (.json)')}</a>
  <hr/>
  <p style="margin-bottom:6px"><strong>${tr('Restore onto {device}', {'device': safeDevice})}</strong> — ${tr('upload a {ext} VyseTV backup file from this phone or PC. You will review it on the device before anything is applied.', {'ext': '<code>.json</code>'})}</p>
  <input id="fileInput" type="file" accept=".json,application/json"/>
  <button class="btn secondary" onclick="uploadBackup()">${tr('Send Backup File to Device')}</button>
  <div id="status"></div>
</div>
<script>
async function uploadBackup() {
  const f = document.getElementById('fileInput').files[0];
  const st = document.getElementById('status');
  if (!f) { st.textContent = ${jsonEncode(tr('Pick a .json backup file first.'))}; return; }
  st.textContent = ${jsonEncode(tr('Sending…'))} + ' ' + f.name;
  try {
    const text = await f.text();
    const res = await fetch('/upload?t=$safeToken', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: text });
    const data = await res.json();
    st.textContent = res.ok ? ${jsonEncode(tr('Sent! Review the restore prompt on {device}.', {'device': doc.deviceName}))} : (${jsonEncode(tr('Failed:'))} + ' ' + (data.error || res.status));
  } catch (e) {
    st.textContent = ${jsonEncode(tr('Upload failed:'))} + ' ' + e;
  }
}
</script>
</body>
</html>''';
  }
}

/// Manages exporting, inspecting, saving, transferring, and restoring VyseTV backups.
class VyseBackupService {
  VyseBackupService._();

  static final VyseBackupService instance = VyseBackupService._();

  /// Single-object settings kinds that should never issue null-delete tombstones during Replace restore.
  static const _singletonKinds = <String>{
    'settings',
    'iptv_settings',
    'novel_prefs',
  };

  Directory? _testFolder;
  final revision = ValueNotifier<int>(0);

  @visibleForTesting
  void useFolder(Directory? dir) {
    _testFolder = dir;
  }

  /// Resolves a writable local folder for `.json` backup snapshots across desktop & mobile.
  Future<Directory> backupDirectory() async {
    if (_testFolder != null) {
      await _testFolder!.create(recursive: true);
      return _testFolder!;
    }

    Future<Directory?> make(Future<Directory?> Function() base, {String? sub}) async {
      try {
        final b = await base();
        if (b == null) return null;
        final d = Directory(sub == null ? b.path : '${b.path}${Platform.pathSeparator}$sub');
        await d.create(recursive: true);
        final probe = File('${d.path}${Platform.pathSeparator}.vyse-backup-probe');
        await probe.writeAsString('ok');
        await probe.delete();
        return d;
      } catch (_) {
        return null;
      }
    }

    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      final d = await make(getDownloadsDirectory, sub: 'VyseTV${Platform.pathSeparator}Backups');
      if (d != null) return d;
    }
    if (Platform.isAndroid) {
      final d = await make(getExternalStorageDirectory, sub: 'Downloads${Platform.pathSeparator}Backups');
      if (d != null) return d;
    }
    return await make(getApplicationDocumentsDirectory, sub: 'Backups') ??
        await make(getApplicationSupportDirectory, sub: 'Backups') ??
        Directory.systemTemp;
  }

  List<SyncSource> _resolveSources(List<SyncSource>? override, LanBubbleNode? lanNode) {
    if (override != null) return override;
    final attached = (lanNode ?? LanBubbleSync.instance).attachedSources;
    return attached;
  }

  /// Snapshots the requested [scopes] into a portable [VyseBackupDocument].
  Future<VyseBackupDocument> exportDocument({
    required Set<String> scopes,
    List<SyncSource>? sources,
    LanBubbleNode? lanNode,
  }) async {
    final node = lanNode ?? LanBubbleSync.instance;
    final resolvedSources = _resolveSources(sources, node);
    final categories = <String, Map<String, Map<String, Map<String, dynamic>>>>{};

    for (final s in resolvedSources) {
      final catId = LanSyncCategories.categoryForKind(s.kind);
      if (!scopes.contains(catId)) continue;
      final snap = await s.snapshot();
      final catMap = categories.putIfAbsent(catId, () => {});
      catMap[s.kind] = {
        for (final entry in snap.entries) entry.key: Map<String, dynamic>.from(entry.value),
      };
    }

    Map<String, dynamic>? aiTranslation;
    if (scopes.contains(VyseBackupScopes.aiTranslation)) {
      aiTranslation = await AiTranslationSettings.exportPreferences();
    }

    Map<String, dynamic>? lanPrefs;
    if (scopes.contains(VyseBackupScopes.lanPrefs)) {
      final cfg = node.config.value;
      lanPrefs = {
        'disabledCategories': (cfg.disabledCategories.toList()..sort()),
        'manualPeers': List<String>.from(cfg.manualPeers),
        'autoDiscovery': cfg.autoDiscovery,
        'preferredPort': cfg.preferredPort,
      };
    }

    Map<String, String>? profileIdentity;
    if (scopes.contains(VyseBackupScopes.profileIdentity)) {
      profileIdentity = {
        'displayName': AppSettings.displayName.value,
        'avatarUrl': AppSettings.avatarUrl.value ?? '',
        'avatarLabel': AppSettings.avatarLabel.value ?? '',
      };
    }

    Map<String, dynamic>? credentials;
    if (scopes.contains(VyseBackupScopes.credentials)) {
      credentials = await _exportCredentials();
    }

    final id = node.identity.value;
    final activeProfile = Profiles.current;
    final profileName = (activeProfile?.name.isNotEmpty ?? false)
        ? activeProfile!.name
        : AppSettings.displayName.value;

    return VyseBackupDocument(
      exportedAtMs: DateTime.now().millisecondsSinceEpoch,
      deviceName: id.deviceName.isNotEmpty ? id.deviceName : 'VyseTV Device',
      platform: id.platform != 'unknown' ? id.platform : Platform.operatingSystem,
      profileName: profileName,
      profileId: node.currentProfileId,
      includedScopes: Set<String>.from(scopes),
      categories: categories,
      aiTranslation: aiTranslation,
      lanPrefs: lanPrefs,
      profileIdentity: profileIdentity,
      credentials: credentials,
    );
  }

  Future<Map<String, dynamic>> _exportCredentials() async {
    final out = <String, dynamic>{};

    final debrid = <String, String>{};
    for (final p in DebridProvider.values) {
      try {
        final k = await Debrid.keyOf(p);
        if (k != null && k.trim().isNotEmpty) {
          debrid[p.id] = k.trim();
        }
      } catch (_) {}
    }
    if (debrid.isNotEmpty) out['debrid'] = debrid;

    final fb = await FebBox.exportTokenForBackup();
    if (fb != null && fb.isNotEmpty) out['febbox'] = fb;

    final tmdb = await TmdbKey.exportKeyForBackup();
    if (tmdb != null && tmdb.isNotEmpty) out['tmdb'] = tmdb;

    final aiKeys = await AiTranslationSettings.exportApiKeys();
    if (aiKeys.isNotEmpty) out['aiTranslationKeys'] = aiKeys;

    try {
      await UsenetSourcesStore.load();
      final usenet = UsenetSourcesStore.current.value;
      if (usenet.providers.isNotEmpty || usenet.indexers.isNotEmpty) {
        out['usenet'] = usenet.toJson();
      }
    } catch (_) {}

    return out;
  }

  /// Restores selected [scopes] from [doc], optionally creating a local safety snapshot first.
  Future<VyseBackupApplyResult> applyDocument(
    VyseBackupDocument doc, {
    required Set<String> scopes,
    bool replaceExisting = false,
    bool createSafetySnapshot = true,
    List<SyncSource>? sources,
    LanBubbleNode? lanNode,
  }) async {
    final node = lanNode ?? LanBubbleSync.instance;
    final resolvedSources = _resolveSources(sources, node);
    final byKind = {for (final s in resolvedSources) s.kind: s};

    final warnings = <String>[];
    String? safetyPath;
    if (createSafetySnapshot) {
      try {
        final safetyDoc = await exportDocument(
          scopes: VyseBackupScopes.completeWithCredentialsPreset,
          sources: resolvedSources,
          lanNode: node,
        );
        final saved = await saveToFile(safetyDoc, safetySnapshot: true);
        safetyPath = saved.path;
      } catch (e) {
        warnings.add(tr('Could not write pre-import safety backup: {e}', {'e': e}));
      }
    }

    var appliedItems = 0;
    var removedItems = 0;
    final appliedScopes = <String>{};

    for (final cat in LanSyncCategories.all) {
      if (!scopes.contains(cat.id)) continue;
      final catKinds = doc.categories[cat.id];
      if (catKinds == null) continue;
      appliedScopes.add(cat.id);

      for (final kindEntry in catKinds.entries) {
        final source = byKind[kindEntry.key];
        if (source == null) {
          warnings.add(tr('Skipped "{key}" (not active on this platform/build).', {'key': kindEntry.key}));
          continue;
        }
        final incoming = kindEntry.value;

        if (replaceExisting && !_singletonKinds.contains(source.kind)) {
          final currentSnap = await source.snapshot();
          for (final existingKey in currentSnap.keys) {
            if (!incoming.containsKey(existingKey)) {
              await source.apply(existingKey, null);
              removedItems++;
            }
          }
        }

        for (final item in incoming.entries) {
          await source.apply(item.key, Map<String, dynamic>.from(item.value));
          appliedItems++;
        }
      }
    }

    if (scopes.contains(VyseBackupScopes.aiTranslation) && doc.aiTranslation != null) {
      await AiTranslationSettings.importPreferences(doc.aiTranslation!, replaceGlossary: replaceExisting);
      appliedScopes.add(VyseBackupScopes.aiTranslation);
      appliedItems++;
    }

    if (scopes.contains(VyseBackupScopes.lanPrefs) && doc.lanPrefs != null) {
      final lp = doc.lanPrefs!;
      final disabled = lp['disabledCategories'] is List
          ? {for (final c in lp['disabledCategories'] as List) if ('$c'.trim().isNotEmpty) '$c'.trim()}
          : null;
      final manualPeers = lp['manualPeers'] is List
          ? [for (final p in lp['manualPeers'] as List) if ('$p'.trim().isNotEmpty) '$p'.trim()]
          : null;
      await node.applyBackupPreferences(
        disabledCategories: disabled,
        manualPeers: manualPeers,
        autoDiscovery: lp['autoDiscovery'] is bool ? lp['autoDiscovery'] as bool : null,
        preferredPort: (lp['preferredPort'] as num?)?.toInt(),
      );
      appliedScopes.add(VyseBackupScopes.lanPrefs);
      appliedItems++;
    }

    if (scopes.contains(VyseBackupScopes.profileIdentity) && doc.profileIdentity != null) {
      final pid = doc.profileIdentity!;
      final name = pid['displayName']?.trim() ?? '';
      if (name.isNotEmpty) AppSettings.displayName.set(name);
      if (pid.containsKey('avatarUrl')) AppSettings.avatarUrl.set(pid['avatarUrl'] ?? '');
      if (pid.containsKey('avatarLabel')) AppSettings.avatarLabel.set(pid['avatarLabel'] ?? '');
      appliedScopes.add(VyseBackupScopes.profileIdentity);
      appliedItems++;
    }

    if (scopes.contains(VyseBackupScopes.credentials) && doc.credentials != null) {
      final credsCount = await _restoreCredentials(
        doc.credentials!,
        replaceMissing: replaceExisting,
        warnings: warnings,
      );
      if (credsCount > 0) {
        appliedScopes.add(VyseBackupScopes.credentials);
        appliedItems += credsCount;
      }
    }

    revision.value++;
    return VyseBackupApplyResult(
      appliedItems: appliedItems,
      removedItems: removedItems,
      appliedScopes: appliedScopes,
      warnings: warnings,
      safetyBackupPath: safetyPath,
    );
  }

  Future<int> _restoreCredentials(
    Map<String, dynamic> creds, {
    required bool replaceMissing,
    required List<String> warnings,
  }) async {
    var count = 0;

    final rawDebrid = creds['debrid'];
    if (rawDebrid is Map) {
      for (final p in DebridProvider.values) {
        final key = rawDebrid[p.id];
        try {
          if (key is String && key.trim().isNotEmpty) {
            await Debrid.saveKey(p, key.trim());
            count++;
          } else if (replaceMissing && Debrid.keyed.value.contains(p)) {
            await Debrid.saveKey(p, '');
          }
        } catch (e) {
          warnings.add(tr('Could not restore {label} key: {e}', {'label': p.label, 'e': e}));
        }
      }
    }

    if (creds['febbox'] is String) {
      try {
        await FebBox.restoreTokenFromBackup(creds['febbox'] as String);
        count++;
      } catch (e) {
        warnings.add(tr('Could not restore FebBox token: {e}', {'e': e}));
      }
    } else if (replaceMissing) {
      try {
        await FebBox.signOut();
      } catch (_) {}
    }

    if (creds['tmdb'] is String) {
      try {
        await TmdbKey.restoreKeyFromBackup(creds['tmdb'] as String);
        count++;
      } catch (e) {
        warnings.add(tr('Could not restore custom TMDB key: {e}', {'e': e}));
      }
    } else if (replaceMissing) {
      try {
        await TmdbKey.remove();
      } catch (_) {}
    }

    if (creds['aiTranslationKeys'] is Map) {
      try {
        await AiTranslationSettings.importApiKeys(
          Map<String, dynamic>.from(creds['aiTranslationKeys'] as Map),
          replaceMissing: replaceMissing,
        );
        count += (creds['aiTranslationKeys'] as Map).length;
      } catch (e) {
        warnings.add(tr('Could not restore AI Translation keys: {e}', {'e': e}));
      }
    }

    if (creds['usenet'] is Map) {
      try {
        await UsenetSourcesStore.load();
        final parsed = UsenetSources.fromJson(creds['usenet'] as Map);
        final err = await UsenetSourcesStore.save(parsed);
        if (err != null) {
          warnings.add(tr('Usenet restore warning: {err}', {'err': err}));
        } else {
          count += parsed.providers.length + parsed.indexers.length;
        }
      } catch (e) {
        warnings.add(tr('Could not restore Usenet sources: {e}', {'e': e}));
      }
    }

    return count;
  }

  /// Writes [doc] to [customPath] or inside [backupDirectory].
  Future<File> saveToFile(
    VyseBackupDocument doc, {
    String? customPath,
    bool safetySnapshot = false,
  }) async {
    final File target;
    if (customPath != null && customPath.trim().isNotEmpty) {
      target = File(customPath.trim());
      await target.parent.create(recursive: true);
    } else {
      final dir = await backupDirectory();
      final prefix = safetySnapshot ? 'vysetv-pre-import' : 'vysetv-backup';
      final stamp = _formatFileStamp(DateTime.fromMillisecondsSinceEpoch(doc.exportedAtMs));
      var candidate = File('${dir.path}${Platform.pathSeparator}$prefix-$stamp.json');
      var suffix = 1;
      while (await candidate.exists()) {
        candidate = File('${dir.path}${Platform.pathSeparator}$prefix-$stamp-$suffix.json');
        suffix++;
      }
      target = candidate;
    }

    await target.writeAsString(doc.encode(pretty: true));
    revision.value++;
    return target;
  }

  Future<VyseBackupDocument> readBackupFile(File file) async {
    if (!await file.exists()) {
      throw FileSystemException(tr('Backup file not found'), file.path);
    }
    final len = await file.length();
    if (len > BackupWebBridge._maxUploadBytes) {
      throw FormatException(tr('Backup file exceeds 32 MB limit.'));
    }
    final raw = await file.readAsString();
    return VyseBackupDocument.parseJsonOrThrow(raw);
  }

  Future<void> deleteBackupFile(File file) async {
    if (await file.exists()) {
      await file.delete();
      revision.value++;
    }
  }

  /// Scans [backupDirectory] (and the user's Downloads folder on real devices) for `.json` backups.
  Future<List<VyseBackupFileInfo>> listLocalBackups() async {
    final dirs = <Directory>[await backupDirectory()];
    if (_testFolder == null) {
      try {
        final dl = await getDownloadsDirectory();
        if (dl != null && await dl.exists()) dirs.add(dl);
      } catch (_) {}
    }

    final seenPaths = <String>{};
    final out = <VyseBackupFileInfo>[];

    for (final dir in dirs) {
      if (!await dir.exists()) continue;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final pathLower = entity.path.toLowerCase();
        if (!pathLower.endsWith('.json')) continue;
        final norm = File(entity.path).absolute.path;
        if (!seenPaths.add(norm)) continue;
        try {
          final stat = await entity.stat();
          if (stat.size > BackupWebBridge._maxUploadBytes) continue;
          final raw = await entity.readAsString();
          final doc = VyseBackupDocument.tryParseJson(raw);
          if (doc == null) continue;
          final name = entity.uri.pathSegments.isNotEmpty ? entity.uri.pathSegments.last : entity.path;
          out.add(
            VyseBackupFileInfo(
              file: entity,
              fileName: name,
              sizeBytes: stat.size,
              modifiedAt: stat.modified,
              preview: doc.preview(),
              isSafetySnapshot: name.startsWith('vysetv-pre-import-'),
            ),
          );
        } catch (_) {}
      }
    }

    out.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
    return out;
  }
}

String _formatFileStamp(DateTime dt) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${dt.year}${two(dt.month)}${two(dt.day)}-${two(dt.hour)}${two(dt.minute)}${two(dt.second)}';
}
