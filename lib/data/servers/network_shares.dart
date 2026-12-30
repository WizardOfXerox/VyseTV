import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

import '../net.dart';

enum NetworkShareKind { webdav, dlna, smb }

@immutable
class NetworkShare {
  const NetworkShare({
    required this.id,
    required this.name,
    required this.kind,
    required this.url,
    this.username = '',
    this.password = '',
  });

  final String id;
  final String name;
  final NetworkShareKind kind;
  final String url;
  final String username;
  final String password;

  Map<String, String> get authHeaders {
    if (username.isEmpty && password.isEmpty) return const {};
    final token = base64.encode(utf8.encode('$username:$password'));
    return {'Authorization': 'Basic $token'};
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'kind': kind.name,
    'url': url,
    if (username.isNotEmpty) 'username': username,
    if (password.isNotEmpty) 'password': password,
  };

  static NetworkShare? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = '${raw['id'] ?? ''}'.trim();
    final url = '${raw['url'] ?? ''}'.trim();
    final kind = NetworkShareKind.values.where((k) => k.name == '${raw['kind'] ?? ''}').firstOrNull;
    if (id.isEmpty || url.isEmpty || kind == null) return null;
    return NetworkShare(
      id: id,
      name: '${raw['name'] ?? url}'.trim(),
      kind: kind,
      url: url,
      username: '${raw['username'] ?? ''}',
      password: '${raw['password'] ?? ''}',
    );
  }
}

@immutable
class NetworkEntry {
  const NetworkEntry({
    required this.name,
    required this.location,
    required this.isFolder,
    this.sizeBytes = 0,
    this.headers = const {},
  });

  final String name;
  final String location;
  final bool isFolder;
  final int sizeBytes;
  final Map<String, String> headers;

  bool get isPlayableVideo {
    final lower = location.toLowerCase().split('?').first;
    return const ['.mp4', '.mkv', '.avi', '.mov', '.webm', '.m4v', '.ts', '.m3u8', '.flv', '.wmv', '.mpg', '.mpeg']
        .any(lower.endsWith);
  }
}

@immutable
class DlnaServer {
  const DlnaServer({required this.name, required this.controlUrl, required this.location});
  final String name;
  final String controlUrl;
  final String location;
}

/// Manages saved WebDAV servers & local SMB/mounted folders, and implements WebDAV + DLNA/UPnP browsing.
class NetworkShareStore {
  static const _prefsKey = 'vyse.network_shares.v1';
  static final shares = ValueNotifier<List<NetworkShare>>(const []);
  static bool _loaded = false;

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return;
      final list = json.decode(raw);
      if (list is List) {
        shares.value = [for (final j in list) ?NetworkShare.fromJson(j)];
      }
    } catch (_) {}
  }

  static Future<void> save(NetworkShare share) async {
    await load();
    final next = [
      for (final s in shares.value)
        if (s.id != share.id) s,
      share,
    ];
    shares.value = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, json.encode([for (final s in next) s.toJson()]));
    } catch (_) {}
  }

  static Future<void> remove(String id) async {
    await load();
    final next = [for (final s in shares.value) if (s.id != id) s];
    shares.value = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, json.encode([for (final s in next) s.toJson()]));
    } catch (_) {}
  }

  /// Sends WebDAV `PROPFIND` (Depth: 1) and returns sorted subfolders and files.
  static Future<List<NetworkEntry>> listWebDav(NetworkShare share, [String? targetUrl]) async {
    final uri = Uri.parse((targetUrl ?? share.url).trim());
    final req = http.Request('PROPFIND', uri)
      ..headers.addAll({
        'Depth': '1',
        'Content-Type': 'application/xml; charset=utf-8',
        ...share.authHeaders,
      })
      ..body = '<?xml version="1.0" encoding="utf-8"?><propfind xmlns="DAV:"><allprop/></propfind>';
    final streamed = await netClient.send(req).timeout(const Duration(seconds: 12));
    final body = await streamed.stream.bytesToString();
    if (streamed.statusCode >= 400) {
      throw HttpException('WebDAV returned HTTP ${streamed.statusCode}', uri: uri);
    }
    return parseWebDavPropfind(body, baseUri: uri, headers: share.authHeaders);
  }

  @visibleForTesting
  static List<NetworkEntry> parseWebDavPropfind(
    String xmlText, {
    required Uri baseUri,
    Map<String, String> headers = const {},
  }) {
    final doc = XmlDocument.parse(xmlText);
    final normSelf = _normPath(baseUri.path);
    final out = <NetworkEntry>[];
    for (final resp in doc.findAllElements('*').where((e) => e.localName == 'response')) {
      final hrefRaw = resp.findAllElements('*').where((e) => e.localName == 'href').firstOrNull?.innerText.trim() ?? '';
      if (hrefRaw.isEmpty) continue;
      final resolved = baseUri.resolve(hrefRaw);
      final normPath = _normPath(resolved.path);
      if (normPath == normSelf) continue; // skip the queried folder itself
      final isDir = hrefRaw.endsWith('/') ||
          resp.findAllElements('*').any((e) => e.localName == 'collection');
      final segs = resolved.pathSegments.where((s) => s.isNotEmpty).toList();
      final name = _safeDecodeComponent(segs.isEmpty ? resolved.host : segs.last);
      final sizeText = resp.findAllElements('*').where((e) => e.localName == 'getcontentlength').firstOrNull?.innerText.trim() ?? '';
      out.add(NetworkEntry(
        name: name,
        location: resolved.toString(),
        isFolder: isDir,
        sizeBytes: int.tryParse(sizeText) ?? 0,
        headers: headers,
      ));
    }
    out.sort((a, b) => a.isFolder != b.isFolder ? (a.isFolder ? -1 : 1) : a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return out;
  }

  /// Normalizes `smb://host/share/sub` to Windows UNC (`\\host\share\sub`) on Windows.
  /// Returns the unchanged path when already a UNC/local path.
  @visibleForTesting
  static String normalizeSmbLocation(String raw, {bool? isWindows}) {
    final trimmed = raw.trim();
    final win = isWindows ?? Platform.isWindows;
    if (win && trimmed.toLowerCase().startsWith('smb://')) {
      final withoutScheme = trimmed.substring(6).replaceAll('/', r'\');
      return r'\\' + withoutScheme.replaceFirst(RegExp(r'^\\+'), '');
    }
    return trimmed;
  }

  /// Lists a mounted SMB/UNC path (`\\server\share` or `smb://server/share` on Windows, or a
  /// mounted folder path on Linux/macOS/Android).
  static Future<List<NetworkEntry>> listSmbOrLocalPath(String folderPath) async {
    final trimmed = folderPath.trim();
    if (!Platform.isWindows && trimmed.toLowerCase().startsWith('smb://')) {
      throw FileSystemException(
        'Direct smb:// browsing requires an OS mount on this platform (or switch to WebDAV / DLNA)',
        trimmed,
      );
    }
    final resolvedPath = normalizeSmbLocation(trimmed);
    final dir = Directory(resolvedPath);
    if (!await dir.exists()) {
      throw FileSystemException(
        Platform.isWindows
            ? 'UNC/SMB folder not reachable — verify server path and Windows credentials'
            : 'Folder not accessible directly (on mobile/Linux without a system mount, use WebDAV or DLNA)',
        resolvedPath,
      );
    }
    final out = <NetworkEntry>[];
    await for (final entity in dir.list(followLinks: false)) {
      final isDir = entity is Directory;
      final name = entity.uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? entity.path;
      final size = isDir ? 0 : await (entity as File).length().catchError((_) => 0);
      out.add(NetworkEntry(
        name: Uri.decodeComponent(name),
        location: isDir ? entity.path : Uri.file(entity.path).toString(),
        isFolder: isDir,
        sizeBytes: size,
      ));
    }
    out.sort((a, b) => a.isFolder != b.isFolder ? (a.isFolder ? -1 : 1) : a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return out;
  }

  /// Discovers DLNA / UPnP MediaServers on the LAN via SSDP UDP M-SEARCH.
  static Future<List<DlnaServer>> discoverDlnaServers({Duration timeout = const Duration(seconds: 3)}) async {
    final locations = <String>{};
    RawDatagramSocket? sock;
    try {
      sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      sock.broadcastEnabled = true;
      const msg = 'M-SEARCH * HTTP/1.1\r\n'
          'HOST: 239.255.255.250:1900\r\n'
          'MAN: "ssdp:discover"\r\n'
          'MX: 2\r\n'
          'ST: urn:schemas-upnp-org:device:MediaServer:1\r\n\r\n';
      sock.send(utf8.encode(msg), InternetAddress('239.255.255.250'), 1900);
      sock.listen((ev) {
        if (ev != RawSocketEvent.read) return;
        final dg = sock?.receive();
        if (dg == null) return;
        final text = utf8.decode(dg.data, allowMalformed: true);
        final match = RegExp(r'^LOCATION:\s*(.+)$', caseSensitive: false, multiLine: true).firstMatch(text);
        final loc = match?.group(1)?.trim();
        if (loc != null && loc.startsWith('http')) locations.add(loc);
      });
      await Future<void>.delayed(timeout);
    } catch (_) {
    } finally {
      sock?.close();
    }

    final servers = <DlnaServer>[];
    for (final loc in locations) {
      try {
        final descUri = Uri.parse(loc);
        final res = await netClient.get(descUri).timeout(const Duration(seconds: 4));
        if (res.statusCode != 200) continue;
        final doc = XmlDocument.parse(res.body);
        final name = doc.findAllElements('*').where((e) => e.localName == 'friendlyName').firstOrNull?.innerText.trim() ?? descUri.host;
        String? ctrl;
        for (final svc in doc.findAllElements('*').where((e) => e.localName == 'service')) {
          final st = svc.findAllElements('*').where((e) => e.localName == 'serviceType').firstOrNull?.innerText ?? '';
          if (st.contains('ContentDirectory')) {
            ctrl = svc.findAllElements('*').where((e) => e.localName == 'controlURL').firstOrNull?.innerText.trim();
            break;
          }
        }
        if (ctrl != null && ctrl.isNotEmpty) {
          servers.add(DlnaServer(name: name, controlUrl: descUri.resolve(ctrl).toString(), location: loc));
        }
      } catch (_) {}
    }
    return servers;
  }

  static String _normPath(String p) {
    final dec = _safeDecodeComponent(p);
    return dec.endsWith('/') ? dec : '$dec/';
  }

  static String _safeDecodeComponent(String s) {
    try {
      return Uri.decodeComponent(s);
    } catch (_) {
      return s;
    }
  }

  static String _escapeXml(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  @visibleForTesting
  static String buildDlnaBrowseSoap(String objectId) => '<?xml version="1.0" encoding="utf-8"?>'
      '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">'
      '<s:Body><u:Browse xmlns:u="urn:schemas-upnp-org:service:ContentDirectory:1">'
      '<ObjectID>${_escapeXml(objectId)}</ObjectID>'
      '<BrowseFlag>BrowseDirectChildren</BrowseFlag>'
      '<Filter>*</Filter>'
      '<StartingIndex>0</StartingIndex>'
      '<RequestedCount>200</RequestedCount>'
      '<SortCriteria></SortCriteria>'
      '</u:Browse></s:Body></s:Envelope>';

  /// Browses a DLNA UPnP ContentDirectory folder (`objectId` `'0'` for root).
  static Future<List<NetworkEntry>> browseDlna(String controlUrl, {String objectId = '0'}) async {
    final soap = buildDlnaBrowseSoap(objectId);
    final res = await netClient
        .post(
          Uri.parse(controlUrl),
          headers: const {
            'Content-Type': 'text/xml; charset="utf-8"',
            'SOAPACTION': '"urn:schemas-upnp-org:service:ContentDirectory:1#Browse"',
          },
          body: soap,
        )
        .timeout(const Duration(seconds: 10));
    if (res.statusCode >= 400) throw HttpException('DLNA returned HTTP ${res.statusCode}');
    final env = XmlDocument.parse(res.body);
    final resultRaw = env.findAllElements('*').where((e) => e.localName == 'Result').firstOrNull?.innerText ?? '';
    if (resultRaw.trim().isEmpty) return const [];
    final didl = XmlDocument.parse(resultRaw);
    final entries = <NetworkEntry>[];
    for (final c in didl.findAllElements('*').where((e) => e.localName == 'container')) {
      final id = c.getAttribute('id') ?? '';
      final title = c.findAllElements('*').where((e) => e.localName == 'title').firstOrNull?.innerText.trim() ?? 'Folder';
      if (id.isNotEmpty) entries.add(NetworkEntry(name: title, location: id, isFolder: true));
    }
    for (final item in didl.findAllElements('*').where((e) => e.localName == 'item')) {
      final title = item.findAllElements('*').where((e) => e.localName == 'title').firstOrNull?.innerText.trim() ?? 'Media';
      final url = item.findAllElements('*').where((e) => e.localName == 'res').firstOrNull?.innerText.trim() ?? '';
      if (url.startsWith('http')) entries.add(NetworkEntry(name: title, location: url, isFolder: false));
    }
    return entries;
  }
}
