// CloudStream repositories: the links people paste for them, and what a repository says it has.
//
// A repository is a JSON file ({name, pluginLists: [links]}); each plugin list is a JSON list of
// extensions ({name, internalName, url, version, status, tvTypes, language, fileHash, …}). Nothing
// of a repository is downloaded but these lists: an extension comes down when it is first used, and
// only one you picked.

import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart' show sha256;
import 'package:http/http.dart' as http;

import '../../../core/lang.dart';
import '../../net.dart';
import '../plugins/js_plugins.dart';

/// Extensions one repository may list.
const _maxExtensions = 2000;

/// The largest extension VyseTV downloads (the largest known is some 13 MB).
const csMaxFile = 64 * 1024 * 1024;

/// Whether [j] (a JSON file just read) is a CloudStream repository's.
bool isCsRepo(Object? j) => j is Map && j['pluginLists'] is List;

/// A link as people share CloudStream repositories, made a plain https one: `cloudstreamrepo://…`,
/// `https://cs.repo/?…`. Null when [input] is neither (it may be a short code: [csShortCode]).
String? csRepoLink(String input) {
  final t = input.trim();
  for (final p in const ['cloudstreamrepo://', 'https://cs.repo/?', 'http://cs.repo/?', 'cs.repo/?']) {
    if (!t.toLowerCase().startsWith(p)) continue;
    var rest = t.substring(p.length).trim();
    if (rest.isEmpty) return null;
    if (rest.startsWith(RegExp('https?%3a', caseSensitive: false))) rest = Uri.decodeComponent(rest);
    return rest.startsWith(RegExp('https?://', caseSensitive: false)) ? rest : 'https://$rest';
  }
  return null;
}

/// The address a short code redirects from, when [input] is one ("abc", "!abc").
Uri? csShortCode(String input) {
  final t = input.trim();
  if (!RegExp(r'^!?[A-Za-z0-9_-]{2,64}$').hasMatch(t)) return null;
  return t.startsWith('!') ? Uri.parse('https://py.md/${t.substring(1)}') : Uri.parse('https://cutt.ly/$t');
}

/// The link [input] stands for: a short code is looked up (only where it redirects is read, its
/// page is never opened). Null when it is no CloudStream link nor a code that leads anywhere.
Future<String?> csResolve(String input, {http.Client? client}) async {
  if (csRepoLink(input) case final link?) return link;
  final code = csShortCode(input);
  if (code == null) return null;
  final c = client ?? netClient;
  try {
    final r = await c.send(http.Request('GET', code)..followRedirects = false).timeout(const Duration(seconds: 15));
    unawaited(r.stream.listen((_) {}, onError: (Object _) {}).cancel());
    final to = r.headers['location'];
    if (to == null || r.statusCode < 300 || r.statusCode >= 400) return null;
    if (csRepoLink(to) case final link?) return link;
    final u = code.resolve(to);
    // (a code nobody made leads back to the shortener's own page)
    if (u.scheme != 'https' && u.scheme != 'http' || u.host == code.host || u.path == '/404') return null;
    return csRepoLink('$u') ?? '$u';
  } catch (_) {
    return null;
  }
}

/// The repository whose file is [j], read from [url]: its name, and the extensions its lists hold.
/// A list that can't be read is left out; when none can, it throws a message fit to show.
Future<({String name, List<PluginEntry> plugins})> readCsRepo(Map<Object?, Object?> j, String url, Future<String> Function(String url) fetch) async {
  final base = Uri.parse(url);
  final lists = [
    for (final l in j['pluginLists'] as List)
      if (l is String && l.trim().isNotEmpty) base.resolve(l.trim()),
  ].where((u) => u.scheme == 'https' || u.scheme == 'http').take(20).toList();
  if (lists.isEmpty) throw FormatException(tr('That repository lists no plugins.'));
  final read = await Future.wait([
    for (final u in lists)
      fetch('$u').then<Object?>((t) => jsonDecode(t), onError: (Object _) => null),
  ]);
  if (read.every((l) => l is! List)) throw FormatException(tr("The repository's list of extensions could not be read."));
  final out = <PluginEntry>[];
  final seen = <String>{};
  for (final (i, l) in read.indexed) {
    if (l is! List) continue;
    for (final p in l) {
      final e = p is Map ? csEntry(p, lists[i]) : null;
      if (e == null || !seen.add(e.id)) continue;
      out.add(e);
      if (out.length >= _maxExtensions) break;
    }
  }
  return (name: '${j['name'] ?? ''}'.trim(), plugins: out);
}

/// CloudStream's kinds of title ("TvType") as VyseTV's: what an extension is asked for.
List<String> csKinds(Iterable<Object?> tvTypes) {
  const films = {'movie', 'animemovie', 'documentary', 'torrent', 'others', 'custommedia', 'video'};
  const shows = {'tvseries', 'cartoon', 'anime', 'ova', 'asiandrama', 'torrent', 'others', 'custommedia'};
  final t = {for (final x in tvTypes) '$x'.trim().toLowerCase()}..remove('nsfw');
  final out = [
    if (t.any(films.contains)) 'movie',
    if (t.any(shows.contains)) 'tv',
    if (t.isNotEmpty && t.every(const {'anime', 'animemovie', 'ova'}.contains)) 'anime',
  ];
  // (an extension of live channels or music alone isn't asked for a film; one that says nothing is)
  return out.isEmpty ? (t.isEmpty ? const ['movie', 'tv'] : const ['live']) : out;
}

/// One extension of a plugin list ([list]: where the list is); null when it can't be used: no
/// name, no link, or its maker marked it down.
PluginEntry? csEntry(Map<Object?, Object?> p, Uri list) {
  final link = p['url'];
  if (link is! String || link.trim().isEmpty) return null;
  final url = list.resolve(link.trim());
  if (url.scheme != 'https' && url.scheme != 'http') return null;
  final internal = '${p['internalName'] ?? p['name'] ?? ''}'.trim();
  // (its file is named after it)
  final id = internal.replaceAll(RegExp('[^A-Za-z0-9_-]+'), '_');
  if (id.isEmpty || id.length > 80) return null;
  final status = p['status'] is num ? (p['status'] as num).toInt() : 1;
  final types = [for (final t in p['tvTypes'] is List ? p['tvTypes'] as List : const []) '$t'];
  final name = '${p['name'] ?? ''}'.trim();
  final lang = '${p['language'] ?? ''}'.trim();
  final note = '${p['description'] ?? ''}'.trim();
  final icon = '${p['iconUrl'] ?? ''}'.trim().replaceAll('%size%', '128').replaceAll('%exact_size%', '128');
  return PluginEntry(
    id: id,
    name: name.isEmpty ? internal : name,
    url: '$url',
    version: '${p['version'] ?? ''}'.trim(),
    note: note.length > 300 ? '${note.substring(0, 300)}…' : note,
    types: csKinds(types),
    cs: CsFacts(
      down: status == 0,
      status: status,
      hash: csHash(p['fileHash']) ?? '',
      size: p['fileSize'] is num ? (p['fileSize'] as num).toInt() : 0,
      tvTypes: types,
    ),
    adult: types.any((t) => t.toLowerCase() == 'nsfw'),
    lang: lang == 'none' ? '' : lang,
    iconUrl: icon.startsWith('http') ? icon : '',
  );
}

/// `sha256-<hex>` as the bare hex; null when it isn't one.
String? csHash(Object? v) => v is String ? RegExp(r'^sha256-([0-9a-f]{64})$').firstMatch(v.trim().toLowerCase())?.group(1) : null;

/// A magnet link's torrent: its hash, trackers and name; null when it has no hash VyseTV can use.
({String hash, List<String> trackers, String? name})? csMagnet(String url) {
  final hash = RegExp(r'[?&]xt=urn:btih:([0-9a-fA-F]{40})(?:&|$)').firstMatch(url)?.group(1);
  if (hash == null) return null;
  final trackers = <String>[];
  String? name;
  for (final p in url.substring(url.indexOf('?') + 1).split('&')) {
    final at = p.indexOf('=');
    if (at <= 0) continue;
    String v;
    try {
      v = Uri.decodeQueryComponent(p.substring(at + 1));
    } catch (_) {
      continue;
    }
    final k = p.substring(0, at);
    if (k == 'tr' || k.startsWith('tr.')) trackers.add(v);
    if (k == 'dn' && v.isNotEmpty) name = v;
  }
  return (hash: hash.toLowerCase(), trackers: trackers, name: name);
}

/// Whether [bytes] are the file [hash] says (hex SHA-256). A repository that gives no hash can't
/// be checked: its file is taken as it is, as CloudStream does.
bool csHashOk(List<int> bytes, String hash) => hash.isEmpty || sha256.convert(bytes).toString() == hash;
