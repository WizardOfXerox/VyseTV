import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/export.dart' as pc;

import '../../subtitles/subtitles.dart' show SubtitleTrack, loklokReleaseName, streamSubtitle;
import 'common.dart';

/// More film and TV sources, ported from a providers engine's own scrapers (the one behind the
/// downloads on the user's Oscar server). Each keeps its site's requests, headers and decoding;
/// what VyseTV does differently is said where it's done. Every one here found a stream for a
/// real title in a live check before it was added.

const _chrome137 = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/137.0.0.0 Safari/537.36';

// ---------------------------------------------------------------------------------------------
// shared helpers

/// The first of [jobs] to give something, or null when none did within [wait] (the engine's
/// "first success" race).
Future<T?> _firstOf<T>(Iterable<Future<T?> Function()> jobs, Duration wait) {
  final done = Completer<T?>();
  var left = 0;
  for (final job in jobs) {
    left++;
    job().then((v) {
      if (v != null && !done.isCompleted) done.complete(v);
    }, onError: (_) {}).whenComplete(() {
      if (--left == 0 && !done.isCompleted) done.complete(null);
    });
  }
  if (left == 0) return Future.value(null);
  final giveUp = Timer(wait, () {
    if (!done.isCompleted) done.complete(null);
  });
  // (an answer in time: the clock stops with it)
  return done.future.whenComplete(giveUp.cancel);
}

/// Every answer of [jobs], waiting [grace] after the first one that gave something for the rest
/// (the engine's settle-with-grace).
Future<List<T>> _settle<T>(List<Future<T?> Function()> jobs, Duration grace) {
  final out = <T>[];
  final done = Completer<List<T>>();
  if (jobs.isEmpty) return Future.value(out);
  var left = jobs.length;
  Timer? timer;
  for (final job in jobs) {
    job().then((v) {
      if (v != null) {
        out.add(v);
        timer ??= Timer(grace, () {
          if (!done.isCompleted) done.complete(List.of(out));
        });
      }
    }, onError: (_) {}).whenComplete(() {
      if (--left == 0 && !done.isCompleted) {
        timer?.cancel();
        done.complete(List.of(out));
      }
    });
  }
  return done.future;
}

/// Dean Edwards' packer (`eval(function(p,a,c,k,e,d)…)`), unpacked. Null when there's none.
String? unpackJs(String html) {
  final m = RegExp(r"\}\('((?:\\'|[^'])*)',\s*(\d+),\s*(\d+),\s*'((?:\\'|[^'])*)'\.split\('\|'\)").firstMatch(html);
  if (m == null) return null;
  final payload = m[1]!;
  final radix = int.parse(m[2]!);
  var count = int.parse(m[3]!);
  final words = m[4]!.split('|');
  String enc(int n) {
    final r = n % radix;
    return (n < radix ? '' : enc(n ~/ radix)) + (r > 35 ? String.fromCharCode(r + 29) : r.toRadixString(36));
  }

  final dict = <String, String>{};
  while (count-- > 0) {
    final k = enc(count);
    dict[k] = count < words.length && words[count].isNotEmpty ? words[count] : k;
  }
  return payload.replaceAll(r"\'", "'").replaceAllMapped(RegExp(r'\b\w+\b'), (w) => dict[w[0]] ?? w[0]!);
}

/// A VOE page's stream: its JSON in a script tag, rot13'd, with junk markers, base64, shifted
/// by three, reversed and base64 again. Or a bare .m3u8 in the page.
String? voeStream(String html) {
  final m = RegExp(r'<script type="application/json">\["(.*?)"\]</script>').firstMatch(html);
  if (m == null) return RegExp(r'''https?://[^\s"'`]+\.m3u8[^\s"'`]*''').firstMatch(html)?[0];
  var s = m[1]!.replaceAllMapped(RegExp('[a-zA-Z]'), (c) {
    final ch = c[0]!.codeUnitAt(0);
    final top = ch <= 90 ? 90 : 122;
    final z = ch + 13;
    return String.fromCharCode(top >= z ? z : z - 26);
  });
  for (final junk in const ['@\$', '^^', '~@', '%?', '*~', '!!', '#&']) {
    s = s.split(junk).join();
  }
  try {
    final once = utf8.decode(base64.decode(base64.normalize(s)), allowMalformed: true);
    final shifted = String.fromCharCodes(once.codeUnits.map((c) => c - 3));
    final reversed = shifted.split('').reversed.join();
    final data = json.decode(utf8.decode(base64.decode(base64.normalize(reversed)), allowMalformed: true));
    final file = dig(data, ['file']) ?? dig(data, ['source']);
    return file is String ? file : null;
  } catch (_) {
    return null;
  }
}

/// A VOE link's stream: the page, or the page it sends you to.
Future<String?> _voe(String url, Map<String, String> headers) async {
  final page = await fetchText(url, headers: headers, timeout: const Duration(seconds: 8));
  var html = page;
  final next = RegExp(r'''window\.location\.href\s*=\s*['"](https?://[^'"]+)['"]''').firstMatch(page)?[1];
  if (next != null) {
    try {
      html = await fetchText(next, headers: headers, timeout: const Duration(seconds: 8));
    } catch (_) {}
  }
  return voeStream(html);
}

/// A language as a source writes it ('eng', 'German', 'рус'), in English words for the Audio
/// menu and the Sources tag. Null when it says nothing useful.
String? _languageName(String? raw) {
  final s = (raw ?? '').trim().toLowerCase();
  if (s.isEmpty || RegExp(r'multi|dual|und|unknown|original|default').hasMatch(s)) return null;
  const names = {
    'en': 'English', 'eng': 'English', 'english': 'English', 'hi': 'Hindi', 'hin': 'Hindi', 'hindi': 'Hindi', //
    'de': 'German', 'ger': 'German', 'deu': 'German', 'german': 'German', 'deutsch': 'German',
    'ru': 'Russian', 'rus': 'Russian', 'рус': 'Russian', 'russian': 'Russian', 'uk': 'Ukrainian', 'ukr': 'Ukrainian', 'укр': 'Ukrainian',
    'it': 'Italian', 'ita': 'Italian', 'italian': 'Italian', 'italiano': 'Italian', 'hu': 'Hungarian', 'hungarian': 'Hungarian',
    'fr': 'French', 'fre': 'French', 'french': 'French', 'es': 'Spanish', 'spa': 'Spanish', 'spanish': 'Spanish',
    'ja': 'Japanese', 'jpn': 'Japanese', 'japanese': 'Japanese', 'ta': 'Tamil', 'tamil': 'Tamil', 'te': 'Telugu', 'telugu': 'Telugu',
    'ko': 'Korean', 'korean': 'Korean', 'pt': 'Portuguese', 'portuguese': 'Portuguese', 'ar': 'Arabic', 'arabic': 'Arabic',
    'tr': 'Turkish', 'turkish': 'Turkish', 'pl': 'Polish', 'polish': 'Polish', 'zh': 'Chinese', 'chinese': 'Chinese',
  };
  for (final e in names.entries) {
    if (s == e.key || s.startsWith('${e.key} ') || s.startsWith('${e.key}-') || s.startsWith('${e.key}(')) return e.value;
  }
  return raw!.trim();
}

/// What a quality label says in VyseTV's words ('4K' → '2160p'). Null for a cam copy.
String? _fileQuality(String raw) {
  final s = raw.trim().toLowerCase().replaceAll(RegExp(r'p$'), '');
  if (s == '4k' || s == 'uhd' || s.contains('2160')) return '2160p';
  if (s == '1440' || s.contains('1080')) return '1080p';
  for (final q in const ['720', '480', '360']) {
    if (s.contains(q)) return '${q}p';
  }
  if (s == 'cam') return null;
  return 'Auto';
}

int? _bytes(String? size) {
  final m = RegExp(r'([\d.]+)\s*([kmgt])i?b', caseSensitive: false).firstMatch(size ?? '');
  if (m == null) return null;
  const unit = {'k': 1e3, 'm': 1e6, 'g': 1e9, 't': 1e12};
  return ((double.tryParse(m[1]!) ?? 0) * unit[m[2]!.toLowerCase()]!).round();
}

/// A file a source lists, before it's grouped into links.
class _DlFile {
  const _DlFile({required this.url, required this.quality, this.size, this.group = '', this.languages = const []});
  final String url, quality, group;
  final String? size;
  final List<String> languages;
}

const _fileOrder = ['2160p', '1080p', '720p', '480p', '360p', 'Auto'];

/// Files grouped into links the way the engine's file sources do: one link per [_DlFile.group]
/// and language, and per size the smaller file, leaving out what streams at over 40 Mbit/s for [minutes] of film. The link starts on 1080p when it has
/// it (a 4K remux is tens of gigabytes); the Quality menu has the rest.
List<FoundStream> _fileLinks(List<_DlFile> files, {required String source, required int minutes, Map<String, String> headers = const {}}) {
  final seconds = minutes * 60;
  final groups = <String, Map<String, _DlFile>>{};
  final langsOf = <String, List<String>>{};
  for (final f in files) {
    if (!f.url.startsWith('http')) continue;
    final q = _fileQuality(f.quality);
    if (q == null) continue;
    final b = _bytes(f.size);
    if (b != null && seconds > 0 && b * 8 / seconds > 40e6) continue;
    final key = '${f.group}|${f.languages.join('+')}';
    langsOf[key] = f.languages;
    final g = groups.putIfAbsent(key, () => {});
    final had = g[q];
    if (had == null || (_bytes(f.size) ?? 1 << 62) < (_bytes(had.size) ?? 1 << 62)) g[q] = f;
  }
  final out = <FoundStream>[];
  for (final e in groups.entries) {
    final sizes = [for (final q in _fileOrder) if (e.value[q] != null) (label: q, file: e.value[q]!)];
    if (sizes.isEmpty) continue;
    final start = sizes.where((s) => s.label == '1080p').firstOrNull ?? sizes.first;
    final group = e.key.split('|').first;
    final langs = langsOf[e.key]!;
    final name = group.isEmpty ? source : '$source $group';
    out.add(FoundStream(
      url: start.file.url,
      server: name,
      label: [name, if (start.file.size != null) start.file.size!].join(' · '),
      quality: start.label,
      type: 'mp4',
      headers: headers,
      audio: langs.length == 1 ? _languageName(langs.first) : null,
      qualities: sizes.length > 1 ? [for (final s in sizes) (label: s.label, url: s.file.url)] : const [],
    ));
  }
  return out;
}

Future<int> _minutes(FilmQuery q) async => (await getTmdbMetadata(q.id, q.isTv)).runtime;

// ---------------------------------------------------------------------------------------------
// sources

/// StreamRip (streamrip.fun): the same film in many big files (often 4K remuxes, several audio
/// languages in one MKV), on Google's servers behind each link.
Future<List<FoundStream>> streamrip(FilmQuery q) async {
  const base = 'https://streamrip.fun';
  final html = await fetchText('$base${q.hasEpisode ? '/tv/${q.id}/${q.season}/${q.episode}' : '/movie/${q.id}'}',
      headers: const {'User-Agent': sdkUA}, timeout: const Duration(seconds: 12));
  final files = <_DlFile>[];
  for (final m in RegExp(r'<a[^>]+href="(/get\?t=[\w-]+)"[^>]*>([\s\S]*?)</a>').allMatches(html)) {
    final inner = m[2]!;
    // its cards: the size class, the server's name, the languages, the size
    final spans = [for (final s in RegExp(r'<span[^>]*>([^<]+)</span>').allMatches(inner)) s[1]!.trim()];
    String cls(String c) => RegExp('$c[^"]*">([^<]+)<').firstMatch(inner)?[1]?.trim() ?? '';
    final langs = cls('line-clamp-2').split('+').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
    final size = RegExp(r'\d+(?:\.\d+)?\s*[GM]B', caseSensitive: false).firstMatch(inner.replaceAll(RegExp('<[^>]+>'), ' '))?[0];
    final quality = cls('font-extrabold');
    final group = spans.length > 1 ? spans[1] : '';
    files.add(_DlFile(url: '$base${m[1]}', quality: quality, size: size, group: group, languages: langs));
  }
  // Not in the engine: where each link leads. Most of its servers hand out Google download links
  // (video-downloads.googleusercontent.com), which answer every request with the whole file from
  // its start: no seeking, no carrying on after a stall (checked 2 Dec 2026 on a 12 GB file).
  // Those sizes are left out; Beacon's files (on Cloudflare's R2) seek.
  final links = _fileLinks(files, source: 'StreamRip', minutes: await _minutes(q));
  final urls = {for (final f in links) ...[f.url, for (final s in f.qualities) s.url]};
  final hosts = {
    for (final (u, h) in await Future.wait([
      for (final u in urls)
        fetchRaw(u, headers: const {'User-Agent': sdkUA}, followRedirects: false, timeout: const Duration(seconds: 8))
            .then((r) => (u, Uri.tryParse(r.headers['location'] ?? '')?.host ?? ''), onError: (_) => (u, '')),
    ]))
      u: h,
  };
  bool seeks(String u) => hosts[u] != null && hosts[u]!.isNotEmpty && !hosts[u]!.endsWith('googleusercontent.com');
  final out = <FoundStream>[];
  for (final f in links) {
    final sizes = [for (final s in (f.qualities.isEmpty ? [(label: f.quality, url: f.url)] : f.qualities)) if (seeks(s.url)) s];
    if (sizes.isEmpty) continue;
    final start = sizes.where((s) => s.label == '1080p').firstOrNull ?? sizes.first;
    out.add(FoundStream(
        url: start.url, server: f.server, label: f.server, quality: start.label, type: 'mp4', headers: f.headers, audio: f.audio, qualities: sizes.length > 1 ? sizes : const []));
  }
  return out;
}

/// Rivo (rivo.st): four servers asked at once, every HLS stream they give, and their subtitles.
Future<List<FoundStream>> rivo(FilmQuery q) async {
  const api = 'https://f.rivo.st/api/source';
  const headers = {'Referer': 'https://f.rivo.st/', 'Origin': 'https://f.rivo.st'};
  final base = q.hasEpisode ? '$api/tv/${q.id}?s=${q.season}&e=${q.episode}&' : '$api/movie/${q.id}?';
  final answers = await _settle<dynamic>([
    for (final server in const [1, 2, 3, 4])
      () async {
        final j = await fetchJson('${base}server=$server', headers: {...headers, 'User-Agent': sdkUA}, timeout: const Duration(seconds: 10));
        final s = dig(j, ['sources']);
        return s is List && s.isNotEmpty ? j : null;
      },
  ], const Duration(milliseconds: 1500));
  final subs = <SubtitleTrack>[];
  final seenSubs = <String>{};
  for (final a in answers) {
    for (final s in (dig(a, ['subtitles']) as List?) ?? const []) {
      final url = dig(s, ['url']);
      if (url is! String || !seenSubs.add(url)) continue;
      final lang = '${dig(s, ['label']) ?? dig(s, ['lang']) ?? ''}';
      subs.add(streamSubtitle(subs.length + 1, 'Rivo', lang, url, format: RegExp(r'\.vtt(\?|$)|format=vtt', caseSensitive: false).hasMatch(url) ? 'vtt' : 'srt'));
    }
  }
  final out = <FoundStream>[];
  final seen = <String>{};
  for (final a in answers) {
    for (final s in (dig(a, ['sources']) as List?) ?? const []) {
      final url = dig(s, ['url']);
      if (url is! String || dig(s, ['kind']) != 'hls' || !seen.add(url)) continue;
      // "1080p (Hindi)": its sound; "(English sub)": subtitles burnt in, the sound is the original
      final label = '${dig(s, ['quality']) ?? ''}';
      final tag = RegExp(r'\(([^)]+)\)\s*$').firstMatch(label)?[1]?.trim();
      final audio = tag == null || RegExp(r'\ssub$', caseSensitive: false).hasMatch(tag) ? null : _languageName(tag);
      out.add(FoundStream(url: url, server: 'Rivo', label: label.isEmpty ? null : label, type: 'hls', headers: headers, audio: audio, subtitles: subs));
    }
  }
  return out;
}

/// VidRock (vidrock.net): each server's link sealed with AES-GCM under a fixed key.
Future<List<FoundStream>> vidrock(FilmQuery q) async {
  const base = 'https://vidrock.net';
  const key = '7f3e9c2a8b5d1f4e6a9c3b7d2e5f8a1c4b6d9e2f5a8c1b4d7e9f2a5c8b1d4e7f';
  final path = q.hasEpisode ? 'tv/${q.id}/${q.season}/${q.episode}' : 'movie/${q.id}';
  final data = await fetchJson('$base/api/$path',
      headers: const {'User-Agent': _chrome137, 'Accept': 'application/json,*/*', 'Referer': '$base/', 'Origin': base}, timeout: const Duration(seconds: 8));
  if (data is! Map || data.isEmpty) return const [];
  String? open(String sealed) {
    if (sealed.startsWith('http')) return sealed;
    try {
      final raw = base64.decode(base64.normalize(sealed.replaceAll('-', '+').replaceAll('_', '/')));
      if (raw.length < 28) return null;
      final k = Uint8List.fromList([for (var i = 0; i < key.length; i += 2) int.parse(key.substring(i, i + 2), radix: 16)]);
      final gcm = pc.GCMBlockCipher(pc.AESEngine())..init(false, pc.AEADParameters(pc.KeyParameter(k), 128, Uint8List.fromList(raw.sublist(0, 12)), Uint8List(0)));
      return utf8.decode(gcm.process(Uint8List.fromList(raw.sublist(12))));
    } catch (_) {
      return null;
    }
  }

  const headers = {'Referer': '$base/', 'Origin': base};
  final hls = <FoundStream>[], files = <FoundStream>[];
  for (final e in data.entries) {
    final v = e.value;
    final sealed = dig(v, ['url']);
    if (sealed is! String || sealed.trim().isEmpty) continue;
    final url = open(sealed.trim());
    if (url == null || !url.startsWith('http')) continue;
    final isHls = '${dig(v, ['type']) ?? ''}'.toLowerCase() == 'hls' || url.contains('.m3u8') || RegExp(r'/(master|index|playlist)\b', caseSensitive: false).hasMatch(url);
    final f = FoundStream(url: url, server: 'VidRock ${e.key}', label: '${e.key}', type: isHls ? 'hls' : 'mp4', headers: headers, audio: _languageName(str(dig(v, ['language']))));
    (isHls ? hls : files).add(f);
  }
  return [...hls, ...files];
}

/// MoveNerds (movenerds.space): its API's sources, English ones first.
Future<List<FoundStream>> movenerds(FilmQuery q) async {
  const api = 'https://api.movenerds.space/api';
  const site = 'https://movenerds.space';
  final meta = await getTmdbMetadata(q.id, q.isTv);
  if (meta.title.isEmpty) return const [];
  final params = {
    'tmdbId': q.id,
    'type': q.isTv ? 'tv' : 'movie',
    'title': meta.title,
    'language': 'en',
    if (meta.year != null) 'year': '${meta.year}',
    if (q.hasEpisode) 'season': '${q.season}',
    if (q.hasEpisode) 'episode': '${q.episode}',
  };
  final data = await fetchJson('$api/stream?${Uri(queryParameters: params).query}',
      headers: const {'User-Agent': _chrome137, 'Accept': 'application/json', 'Referer': '$site/', 'Origin': site}, timeout: const Duration(seconds: 12));
  final sources = (dig(data, ['primarySources']) as List?) ?? const [];
  final english = <FoundStream>[], others = <FoundStream>[];
  for (final s in sources) {
    var url = dig(s, ['url']);
    if (url is! String || !RegExp(r'^https?://').hasMatch(url)) continue;
    if (RegExp('kkphim', caseSensitive: false).hasMatch('${dig(s, ['id'])} ${dig(s, ['providerName'])}')) continue;
    var headers = <String, String>{
      'User-Agent': '${dig(s, ['headers', 'User-Agent']) ?? _chrome137}',
      'Referer': '${dig(s, ['headers', 'Referer']) ?? '$site/'}',
      'Origin': '${dig(s, ['headers', 'Origin']) ?? site}',
    };
    // a proxy's address with the real one in ?url= (and its headers in ?headers=): the real one
    final u = Uri.tryParse(url);
    final inner = u?.queryParameters['url'];
    if (inner != null && RegExp(r'^https?://').hasMatch(inner)) {
      url = inner;
      try {
        final extra = json.decode(u!.queryParameters['headers'] ?? '');
        if (extra is Map) headers = {...headers, for (final e in extra.entries) '${e.key}': '${e.value}'};
      } catch (_) {}
    }
    final lang = _languageName(str(dig(s, ['language'])));
    final f = FoundStream(url: url, server: 'MoveNerds', label: str(dig(s, ['providerName'])), type: 'hls', headers: headers, audio: lang == 'English' ? null : lang);
    (lang == null || lang == 'English' ? english : others).add(f);
  }
  return [...english, ...others];
}

/// IQSmart (iqsmartgames.com): its catalogue's copies of the title, each opened through its
/// helper and played from the MinoChinos player.
Future<List<FoundStream>> iqsmart(FilmQuery q) async {
  const streams = 'https://streams.iqsmartgames.com';
  const pro = 'https://pro.iqsmartgames.com';
  const key = 'e11a7debaaa4f5d25b671706ffe4d2acb56efbd4';
  final path = q.hasEpisode ? 'myseriesapi?tmdbid=${q.id}&season=${q.season}&epname=${q.episode}' : 'mymovieapi?tmdbid=${q.id}';
  final cat = await fetchJson('$streams/$path&key=$key', headers: const {'User-Agent': sdkUA, 'Referer': '$streams/'}, timeout: const Duration(seconds: 8));
  if (dig(cat, ['success']) is! bool) return const [];
  final slugs = [for (final d in (dig(cat, ['data']) as List?) ?? const []) if (truthy(dig(d, ['fileslug']))) '${d['fileslug']}'].take(3).toList();
  if (slugs.isEmpty) return const [];
  final hit = await _firstOf<FoundStream>([
    for (final slug in slugs)
      () async {
        final r = await fetchJson('$pro/embedhelper2.php',
            method: 'POST',
            headers: const {'User-Agent': sdkUA, 'Referer': '$pro/', 'Content-Type': 'application/x-www-form-urlencoded'},
            body: Uri(queryParameters: {'sid': slug, 'UserFavSite': '', 'currentDomain': json.encode(['streams.iqsmartgames.com'])}).query,
            timeout: const Duration(seconds: 8));
        final sealed = dig(r, ['mresult']);
        if (sealed is! String) return null;
        final id = dig(json.decode(utf8.decode(base64.decode(base64.normalize(sealed)))), ['flls']);
        if (id == null) return null;
        return _minochinos('https://minochinos.com/embed/$id', '$pro/', 'IQSmart');
      },
  ], const Duration(milliseconds: 6500));
  return [?hit];
}

/// A MinoChinos player page: packed JS with its links (hls3, hls4, hls2) and captions.
Future<FoundStream?> _minochinos(String url, String referer, String server) async {
  final origin = Uri.parse(url).origin;
  final page = await fetchText(url, headers: {'User-Agent': sdkUA, 'Referer': referer}, timeout: const Duration(seconds: 8));
  final js = unpackJs(page);
  if (js == null) return null;
  final links = RegExp(r'var links=(\{.*?\});').firstMatch(js)?[1];
  if (links == null) return null;
  final map = json.decode(links);
  final pick = firstTruthy([dig(map, ['hls3']), dig(map, ['hls4']), dig(map, ['hls2'])]);
  if (pick is! String) return null;
  final playlist = pick.startsWith('/') ? '$origin$pick' : pick;
  final headers = {'Origin': origin, 'Referer': '$origin/'};
  final subs = <SubtitleTrack>[];
  for (final m in RegExp(r'\{file:"([^"]+\.(?:vtt|srt))"[^}]*label:"([^"]+)"[^}]*kind:"captions"').allMatches(js)) {
    subs.add(streamSubtitle(subs.length + 1, server, m[2]!, m[1]!, format: m[1]!.endsWith('.srt') ? 'srt' : 'vtt'));
  }
  return FoundStream(url: playlist, server: server, type: 'hls', headers: headers, subtitles: subs);
}

/// Fireflix (fireflixplayer.pages.dev): its player's sources asked in turn, the first that
/// answers kept.
Future<List<FoundStream>> fireflix(FilmQuery q) async {
  const base = 'https://fireflixplayer.pages.dev';
  for (final id in const ['sf-castle', 'sf-playbox', 'sf-meowtv', 'sf-stycanine', 'sf-hexa', 'sf-yamie', 'sf-vegamovies']) {
    final params = {'sourceId': id, 'tmdbId': q.id, 'type': q.isTv ? 'tv' : 'movie', if (q.hasEpisode) 'season': '${q.season}', if (q.hasEpisode) 'episode': '${q.episode}'};
    try {
      final r = await fetchJson('$base/api/stream?${Uri(queryParameters: params).query}', headers: const {'User-Agent': _chrome137, 'Referer': '$base/'}, timeout: const Duration(seconds: 8));
      final url = dig(r, ['url']);
      if (dig(r, ['success']) != true || url is! String || url.isEmpty) continue;
      final full = url.startsWith('/') ? '$base$url' : url;
      // its own proxy (or one on a .hf.space) in front of the real address: the real one
      var real = full;
      for (var i = 0; i < 3; i++) {
        final u = Uri.tryParse(real);
        final inner = u?.queryParameters['url'] ?? u?.queryParameters['u'];
        final proxy = u != null && ((u.origin == base && u.path == '/api/proxy') || (u.host.endsWith('.hf.space') && u.path.startsWith('/proxy')));
        if (!proxy || inner == null || !RegExp(r'^https?://').hasMatch(inner)) break;
        real = inner;
      }
      final subs = <SubtitleTrack>[];
      for (final s in (dig(r, ['subtitles']) as List?) ?? const []) {
        final su = dig(s, ['url']);
        if (su is! String || su.isEmpty) continue;
        subs.add(streamSubtitle(subs.length + 1, 'Fireflix', '${dig(s, ['lang']) ?? ''}', su, format: su.endsWith('.vtt') ? 'vtt' : 'srt'));
      }
      return [FoundStream(url: real, server: 'Fireflix', label: id.substring(3), type: 'hls', headers: real == full ? const {} : const {'User-Agent': _chrome137}, subtitles: subs)];
    } catch (_) {}
  }
  return const [];
}

/// NetMirror (net79.cc / net27.cc): MP4 files in each size, from whichever mirror answers first.
Future<List<FoundStream>> netmirror(FilmQuery q) async {
  const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/147.0.0.0 Safari/537.36';
  final ask = q.hasEpisode ? 'type=tv&se=${q.season}&ep=${q.episode}' : 'type=movie';
  final got = await _firstOf<(dynamic, String)>([
    for (final host in const ['https://net79.cc', 'https://net27.cc'])
      () async {
        final j = await fetchJson('$host/api/embed-tmdb/${q.id}?$ask', headers: {'User-Agent': ua, 'Referer': '$host/', 'Accept': 'application/json'}, timeout: const Duration(seconds: 10));
        return dig(j, ['ok']) == true ? (j, host) : null;
      },
  ], const Duration(seconds: 12));
  if (got == null) return const [];
  final (data, host) = got;
  if (q.hasEpisode) {
    final s = dig(data, ['currentSeason']), e = dig(data, ['currentEpisode']);
    if (s != null && int.tryParse('$s') != q.season) return const [];
    if (e != null && int.tryParse('$e') != q.episode) return const [];
  }
  final bySize = <String, String>{};
  for (final s in (dig(data, ['streams']) as List?) ?? const []) {
    final url = dig(s, ['url']);
    if (url is! String || !url.contains('.mp4')) continue;
    final h = int.tryParse('${dig(s, ['resolution']) ?? ''}') ?? 0;
    final label = h >= 2160 ? '2160p' : h >= 1080 ? '1080p' : h >= 720 ? '720p' : h >= 480 ? '480p' : h >= 360 ? '360p' : 'Auto';
    bySize.putIfAbsent(label, () => url);
  }
  final mp4 = dig(data, ['mp4']);
  if (bySize.isEmpty && mp4 is String && mp4.contains('.mp4')) bySize['Auto'] = mp4;
  if (bySize.isEmpty) return const [];
  const headers = {'Referer': 'https://videodownloader.site/', 'User-Agent': ua};
  final subs = <SubtitleTrack>[];
  final seen = <String>{};
  for (final c in (dig(data, ['captions']) as List?) ?? const []) {
    final u = dig(c, ['url']);
    if (u is! String || u.isEmpty) continue;
    final url = u.startsWith('/') ? '$host$u' : u;
    if (!seen.add(url)) continue;
    subs.add(streamSubtitle(subs.length + 1, 'NetMirror', '${dig(c, ['name']) ?? dig(c, ['lang']) ?? ''}', url,
        format: url.toLowerCase().contains('.vtt') ? 'vtt' : 'srt', headers: const {'Referer': 'https://videodownloader.site/'}));
  }
  final sizes = [for (final q in _fileOrder) if (bySize[q] != null) (label: q, url: bySize[q]!)];
  final start = sizes.where((s) => s.label == '1080p').firstOrNull ?? sizes.first;
  return [
    FoundStream(url: start.url, server: 'NetMirror', quality: start.label, type: 'mp4', headers: headers, subtitles: subs, qualities: sizes.length > 1 ? sizes : const []),
  ];
}

/// MoFlix (moflix-stream.xyz, German): the title's free mirrors, opened through Vidara, its own
/// player, or VOE.
Future<List<FoundStream>> moflix(FilmQuery q) async {
  const base = 'https://moflix-stream.xyz';
  const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';
  const headers = {'User-Agent': ua, 'Referer': '$base/'};
  dynamic boot(String html) {
    final at = html.indexOf('window.bootstrapData');
    if (at < 0) return null;
    final brace = html.indexOf('{', at);
    if (brace < 0) return null;
    final end = html.indexOf('</script>', at);
    final body = (end >= 0 ? html.substring(brace, end) : html.substring(brace)).trim().replaceAll(RegExp(r';\s*$'), '');
    try {
      return json.decode(body);
    } catch (_) {
      return null;
    }
  }

  final meta = await getTmdbMetadata(q.id, q.isTv);
  final title = meta.title;
  if (title.isEmpty) return const [];
  final search = boot(await fetchText('$base/search/${Uri.encodeComponent(title)}', headers: headers, timeout: const Duration(seconds: 10)));
  final results = [for (final r in (dig(search, ['loaders', 'searchPage', 'results']) as List?) ?? const []) if (dig(r, ['model_type']) != 'person') r];
  if (results.isEmpty) return const [];
  final tv = q.isTv;
  String norm(dynamic s) => '${s ?? ''}'.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
  final want = norm(title);
  bool series(dynamic r) => truthy(dig(r, ['is_series'])) == tv;
  final pick = results.where((r) => '${dig(r, ['tmdb_id']) ?? ''}' == q.id && series(r)).firstOrNull ??
      results.where((r) => series(r) && norm(dig(r, ['name'])) == want && (dig(r, ['year']) == null || dig(r, ['year']) == meta.year)).firstOrNull ??
      results.where((r) => series(r) && norm(dig(r, ['name'])).contains(want)).firstOrNull;
  // (the engine went on to take any result of the right kind: no, a different title is no answer)
  if (pick == null) return const [];
  var page = '$base/titles/${pick['id']}/${Uri.encodeComponent('${pick['name']}')}';
  if (q.hasEpisode) page += '/season/${q.season}/episode/${q.episode}';
  final data = boot(await fetchText(page, headers: headers, timeout: const Duration(seconds: 10)));
  final videos = ((q.hasEpisode ? (dig(data, ['loaders', 'episodePage', 'episode', 'videos']) ?? dig(data, ['loaders', 'titlePage', 'title', 'videos'])) : dig(data, ['loaders', 'titlePage', 'title', 'videos'])) as List?) ??
      const [];
  final free = [for (final v in videos) if (dig(v, ['src']) is String && !'${dig(v, ['name']) ?? ''}'.toLowerCase().contains('premium')) v].take(8).toList();
  if (free.isEmpty) return const [];

  Future<String?> vidara(String src) async {
    final m = RegExp(r'^https?://(?:www\.)?vidara\.[a-z]+/e/([A-Za-z0-9]+)').firstMatch(src);
    if (m == null) return null;
    final origin = Uri.parse(src).origin;
    final r = await fetchJson('$origin/api/stream',
        method: 'POST',
        headers: {...headers, 'Referer': src, 'Origin': origin, 'Content-Type': 'application/json'},
        body: json.encode({'filecode': m[1], 'device': 'web', 'codecs': <String>[]}),
        timeout: const Duration(seconds: 8));
    final u = dig(r, ['streaming_url']);
    return u is String && RegExp(r'^https?://').hasMatch(u) ? u : null;
  }

  Future<String?> own(String src) async {
    if (!RegExp(r'moflix-stream\.click/embed/').hasMatch(src)) return null;
    final js = unpackJs(await fetchText(src, headers: headers, timeout: const Duration(seconds: 8)));
    return js == null ? null : RegExp(r'''https?://[^"'\s]+\.m3u8[^"'\s]*''').firstMatch(js)?[0];
  }

  Future<String?> voe(String src) async => RegExp(r'voe\.(sx|pw)|teresapoliticallearn', caseSensitive: false).hasMatch(src) ? _voe(src, headers) : null;

  Future<(dynamic, String)?> firstWith(Future<String?> Function(String) open) async {
    for (final v in free) {
      try {
        final p = await open(v['src'] as String);
        if (p != null) return (v, p);
      } catch (_) {}
    }
    return null;
  }

  var hits = [...await Future.wait([firstWith(vidara), firstWith(own)])].whereType<(dynamic, String)>().toList();
  if (hits.isEmpty) hits = [?await firstWith(voe)];
  return [
    for (final (video, playlist) in hits)
      () {
        final origin = Uri.parse(video['src'] as String).origin;
        return FoundStream(
            url: playlist, server: 'MoFlix', label: str(dig(video, ['name'])), type: 'hls', headers: {'Referer': '$origin/', 'Origin': origin, 'User-Agent': ua}, audio: _languageName(str(dig(video, ['language']))) ?? 'German');
      }(),
  ];
}

/// FilmPalast (filmpalast.to, German): its page for the title, played from VidSonic, VOE or
/// FireStream.
Future<List<FoundStream>> filmpalast(FilmQuery q) async {
  const base = 'https://filmpalast.to';
  const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';
  const headers = {'User-Agent': ua, 'Referer': '$base/'};
  final meta = await getTmdbMetadata(q.id, q.isTv);
  final title = meta.title;
  if (title.isEmpty) return const [];
  String norm(String s) => s.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
  final want = norm(title);
  final epTail = RegExp(r'-s(\d+)e(\d+)$', caseSensitive: false);
  String two(int? n) => '${n ?? 1}'.padLeft(2, '0');
  final suffix = '-s${two(q.season)}e${two(q.episode)}';
  String? slug;
  try {
    final r = await fetchJson('$base/autocomplete.php',
        method: 'POST',
        headers: {...headers, 'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8', 'X-Requested-With': 'XMLHttpRequest'},
        body: 'term=${Uri.encodeComponent(title)}',
        timeout: const Duration(seconds: 8));
    final list = (dig(r, [q.isTv ? 'series' : 'movies']) as List?) ?? const [];
    // (the engine fell back to its first suggestion, whatever it was: not here)
    final hit = list.where((i) => norm('${dig(i, ['title']) ?? ''}') == want).firstOrNull ?? list.where((i) => norm('${dig(i, ['title']) ?? ''}').contains(want)).firstOrNull;
    final url = dig(hit, ['url']);
    if (url is String && url.isNotEmpty) {
      final s = url.replaceFirst(RegExp(r'^/stream/'), '');
      slug = q.isTv ? '${s.replaceFirst(epTail, '')}$suffix' : s;
    }
  } catch (_) {}
  if (slug == null) {
    try {
      final html = await fetchText('$base/search/title/${Uri.encodeComponent(title)}', headers: headers, timeout: const Duration(seconds: 8));
      final slugs = {for (final m in RegExp(r'href="(?:https?:)?//filmpalast\.to/stream/([^"/?#]+)"', caseSensitive: false).allMatches(html)) m[1]!};
      if (q.isTv) {
        final shows = {for (final s in slugs.where(epTail.hasMatch)) s.replaceFirst(epTail, '')};
        final show = shows.where((s) => norm(s) == want).firstOrNull;
        if (show != null) slug = '$show$suffix';
      } else {
        slug = slugs.where((s) => !epTail.hasMatch(s) && norm(s) == want).firstOrNull;
      }
    } catch (_) {}
  }
  if (slug == null) return const [];
  final page = await fetchText('$base/stream/$slug', headers: headers, timeout: const Duration(seconds: 10));
  Iterable<String> both(RegExp plain, RegExp attr) => {...plain.allMatches(page).map((m) => m[0]!), ...attr.allMatches(page).map((m) => m[1]!)};
  final fire = both(RegExp(r'https?://firestream\.(?:to|site)/e/[a-zA-Z0-9_-]+'), RegExp(r'data-player-url="([^"]*firestream[^"]*)"', caseSensitive: false)).take(2);
  final voes = both(RegExp(r'https?://(?:voe\.sx|v0e\.pw|teresapoliticallearn\.com)/[a-zA-Z0-9_/-]+'), RegExp(r'data-player-url="([^"]*voe[^"]*)"', caseSensitive: false)).take(3);
  final sonic = {for (final m in RegExp(r'https?://vidsonic\.net/e/[a-z0-9]+', caseSensitive: false).allMatches(page)) m[0]!}.take(2);

  FoundStream found(String url, Map<String, String> h) => FoundStream(url: url, server: 'FilmPalast', type: 'hls', headers: h, audio: 'German');
  for (final s in sonic) {
    try {
      final html = await fetchText(s, headers: headers, timeout: const Duration(seconds: 8));
      // its address as hex pairs, split by |, written backwards
      final hex = RegExp(r"const _0x1 = '([0-9a-f|]+)'").firstMatch(html)?[1]?.split('|').join();
      if (hex == null) continue;
      final text = String.fromCharCodes([for (var i = 0; i + 1 < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)]).split('').reversed.join();
      if (text.startsWith('http')) return [found(text, const {})];
    } catch (_) {}
  }
  for (final v in voes) {
    try {
      final url = await _voe(v, headers);
      if (url != null) return [found(url, const {'Referer': 'https://voe.sx/', 'User-Agent': ua})];
    } catch (_) {}
  }
  for (final f in fire) {
    try {
      final id = f.split('/e/')[1].split(RegExp('[?#]')).first;
      final html = await fetchText('https://firestream.to/e/$id?parent_ref=', headers: {'User-Agent': ua, 'Referer': '$base/'}, timeout: const Duration(seconds: 8));
      final blob = RegExp(r'id="token-blob"[^>]*>(.*?)</', dotAll: true).firstMatch(html)?[1]?.trim() ?? '';
      if (blob.isEmpty) continue;
      final r = await fetchJson('https://firestream.to/api/videos/${Uri.encodeComponent(id)}/resolve',
          method: 'POST', headers: {'User-Agent': ua, 'Content-Type': 'application/json', 'Referer': 'https://firestream.to/e/$id?parent_ref='}, body: json.encode({'blob': blob}), timeout: const Duration(seconds: 8));
      final url = dig(r, ['signedVideoUrl']);
      if (url is String && url.startsWith('http')) return [found(url, const {})];
    } catch (_) {}
  }
  return const [];
}

/// InsertUnit (insertunit.ws, Russian): its player for the title's IMDb id, with the episode
/// picked from its season list, and its subtitles.
Future<List<FoundStream>> insertunit(FilmQuery q) async {
  const base = 'https://api.insertunit.ws';
  const headers = {'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:134.0) Gecko/20100101 Firefox/134.0', 'Referer': '$base/', 'Origin': base};
  final imdb = (await getTmdbMetadata(q.id, q.isTv)).imdbId;
  if (imdb == null || imdb.isEmpty) return const [];
  final r = await fetchRaw('$base/embed/imdb/$imdb', headers: {'User-Agent': headers['User-Agent']!, 'Referer': '$base/'}, timeout: const Duration(seconds: 10));
  if (r.statusCode >= 400) return const [];
  final page = utf8.decode(r.bodyBytes, allowMalformed: true);

  // the JSON array or object right after [key] (balanced brackets, strings skipped)
  dynamic jsonAfter(RegExp key, int from) {
    final m = key.firstMatch(page.substring(from));
    if (m == null) return null;
    var i = from + m.end;
    while (i < page.length && page[i].trim().isEmpty) {
      i++;
    }
    if (i >= page.length || (page[i] != '[' && page[i] != '{')) return null;
    final start = i;
    var depth = 0;
    var inString = false;
    for (; i < page.length; i++) {
      final c = page[i];
      if (inString) {
        if (c == r'\') {
          i++;
        } else if (c == '"') {
          inString = false;
        }
      } else if (c == '"') {
        inString = true;
      } else if (c == '[' || c == '{') {
        depth++;
      } else if (c == ']' || c == '}') {
        if (--depth == 0) {
          try {
            return json.decode(page.substring(start, i + 1));
          } catch (_) {
            return null;
          }
        }
      }
    }
    return null;
  }

  String? field(String name, int from) => RegExp('\\b$name:\\s*"([^"]+)"').firstMatch(page.substring(from))?[1];

  List<SubtitleTrack> subsOf(dynamic cc) {
    final out = <SubtitleTrack>[];
    for (final c in cc is List ? cc : const []) {
      final url = dig(c, ['url']);
      final lang = _languageName(str(dig(c, ['name'])));
      if (url is! String || lang == null) continue;
      out.add(streamSubtitle(out.length + 1, 'InsertUnit', lang, url, format: url.toLowerCase().contains('.srt') ? 'srt' : 'vtt'));
    }
    return out;
  }

  List<FoundStream> streams(String? hls, String? dash, dynamic cc) => [
        if (hls != null) FoundStream(url: hls, server: 'InsertUnit', type: 'hls', headers: headers, audio: 'Russian', subtitles: subsOf(cc))
        else if (dash != null) FoundStream(url: dash, server: 'InsertUnit', type: 'dash', headers: headers, audio: 'Russian', subtitles: subsOf(cc)),
      ];

  final player = page.indexOf(RegExp(r'makePlayer\(\{'));
  if (!q.hasEpisode) {
    if (player < 0) return const [];
    final at = page.indexOf('source:', player);
    if (at < 0) return const [];
    return streams(field('hls', at), field('dash', at), jsonAfter(RegExp(r'\bcc:'), at));
  }
  final seasons = jsonAfter(RegExp(r'\bseasons:'), player < 0 ? 0 : player);
  if (seasons is! List) return const [];
  final season = seasons.where((s) => dig(s, ['blocked']) != true && dig(s, ['season']) == q.season).firstOrNull;
  final episodes = (dig(season, ['episodes']) as List?) ?? const [];
  bool covers(dynamic e) {
    final parts = '${dig(e, ['episode']) ?? ''}'.split('-').map((p) => int.tryParse(p.trim())).toList();
    if (parts.length == 1) return parts.first == q.episode;
    return parts.length == 2 && parts[0] != null && parts[1] != null && parts[0]! <= q.episode! && q.episode! <= parts[1]!;
  }

  final ep = episodes.where((e) => '${dig(e, ['episode']) ?? ''}'.trim() == '${q.episode}').firstOrNull ?? episodes.where(covers).firstOrNull;
  if (ep == null) return const [];
  return streams(str(dig(ep, ['hls'])), str(dig(ep, ['dash'])), dig(ep, ['cc']));
}

// ---------------------------------------------------------------------------------------------
// loklok — ported from Tadami-Extensions (`Loklok.kt`, ga-mobile-api.loklok.tv)

const _loklokApi = 'https://ga-mobile-api.loklok.tv/cms/app';
const _loklokUa = 'Dalvik/2.1.0 (Linux; U; Android 12)';
const _loklokProfiles = [
  ('android_tem5', '37'),
  ('android_tem4', '37'),
  ('android_tem5', '36'),
  ('android_tem4', '36'),
];
var _loklokProfileAt = 0;

Map<String, String> _loklokHeaders((String, String) profile) => {
  'Accept': 'application/json',
  'lang': 'en',
  'clienttype': profile.$1,
  'versioncode': profile.$2,
  'deviceid': '60A3305FDAAC489AAF4C7DD33B1483B4',
  'X-Forwarded-For': '120.28.0.1',
  'X-Real-IP': '120.28.0.1',
  'clientip': '120.28.0.1',
  'User-Agent': _loklokUa,
};

Future<Map<String, dynamic>?> _loklokCall(String path, {String method = 'GET', String? body}) async {
  final start = _loklokProfileAt;
  for (var attempt = 0; attempt < _loklokProfiles.length; attempt++) {
    final idx = (start + attempt) % _loklokProfiles.length;
    final hdrs = {
      ..._loklokHeaders(_loklokProfiles[idx]),
      if (body != null) 'Content-Type': 'application/json; charset=utf-8',
    };
    try {
      final res = await fetchRaw('$_loklokApi$path', method: method, headers: hdrs, body: body, timeout: const Duration(seconds: 10));
      if (res.statusCode == 429 || res.statusCode >= 500 || res.statusCode == 403) return null;
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final trimmed = res.body.trimLeft();
      if (trimmed.isEmpty || trimmed.startsWith('<')) return null;
      final decoded = json.decode(trimmed);
      if (decoded is! Map<String, dynamic>) return null;
      final code = '${decoded['code'] ?? ''}';
      if (code == 'A0001' || code == 'A0800') continue;
      _loklokProfileAt = idx;
      return decoded;
    } catch (_) {
      return null;
    }
  }
  return null;
}

String _loklokNorm(String s) {
  final stripped = s.replaceAll(RegExp(r'\b(season|series|part)\s*\d+\b.*$', caseSensitive: false), '');
  return cleanTitle(stripped.isNotEmpty ? stripped : s);
}

String _loklokQualityLabel(String code, String desc) {
  final s = '$code $desc'.toUpperCase();
  if (s.contains('1080') || code == 'GROOT_HD') return '1080p';
  if (s.contains('720') || code == 'GROOT_SD') return '720p';
  if (s.contains('540') || code == 'GROOT_LD') return '540p';
  if (s.contains('480')) return '480p';
  if (s.contains('360') || code == 'GROOT_FD') return '360p';
  return 'Auto';
}

int _loklokQualityRank(String label) => switch (label) { '1080p' => 4, '720p' => 3, '540p' => 2, '480p' => 2, '360p' => 1, _ => 0 };

/// Loklok mobile API (`ga-mobile-api.loklok.tv`): searches by TMDB title, resolves seasons via
/// `refList` for TV shows/anime, pulls `subtitlingList` SRT tracks and `media/previewInfo` HLS
/// URLs using clean Dalvik headers so Akamai edge nodes serve segments without 403.
Future<List<FoundStream>> loklok(FilmQuery q) async {
  final meta = await getTmdbMetadata(q.id, q.isTv);
  if (meta.title.isEmpty) return const [];

  final searchRes = await _loklokCall(
    '/search/v1/searchWithKeyWord',
    method: 'POST',
    body: json.encode({'searchKeyWord': meta.title, 'size': 15, 'sort': '', 'searchType': '', 'page': 0}),
  );
  final rawList = dig(searchRes, ['data', 'searchResults']);
  if (rawList is! List || rawList.isEmpty) return const [];

  final targets = [for (final t in meta.titles) cleanTitle(t)].where((t) => t.isNotEmpty).toSet();
  if (targets.isEmpty) targets.add(cleanTitle(meta.title));

  Map<String, dynamic>? bestItem;
  var bestScore = -1;
  for (final raw in rawList) {
    if (raw is! Map) continue;
    final name = '${raw['name'] ?? raw['title'] ?? ''}'.trim();
    if (name.isEmpty) continue;
    final cleanFull = cleanTitle(name);
    final cleanBase = _loklokNorm(name);
    var score = 0;
    if (targets.contains(cleanFull)) {
      score += 120;
    } else if (targets.contains(cleanBase)) {
      score += 95;
    } else if (q.hasEpisode && targets.any((t) => t.length >= 4 && cleanFull.startsWith(t))) {
      score += 55;
    } else {
      continue;
    }
    final cat = str(raw['category'] ?? raw['domainType']) ?? '';
    if (q.hasEpisode) {
      if (cat == '1') score += 30;
      if (RegExp('\\bseason\\s*${q.season}\\b', caseSensitive: false).hasMatch(name)) score += 45;
    } else {
      if (cat == '0') score += 30;
      final yr = int.tryParse('${raw['releaseTime'] ?? ''}'.split('-').first);
      if (meta.year != null && yr != null) {
        score += (yr - meta.year!).abs() <= 1 ? 25 : -40;
      }
    }
    if (score > bestScore) {
      bestScore = score;
      bestItem = Map<String, dynamic>.from(raw);
    }
  }
  if (bestItem == null || bestScore < 50) return const [];

  var contentId = '${bestItem['id'] ?? ''}'.trim();
  if (contentId.isEmpty) return const [];
  var category = str(bestItem['category'] ?? bestItem['domainType']) ?? (q.hasEpisode ? '1' : '0');

  Future<(Map<String, dynamic>?, String)> loadDetail(String id, String cat) async {
    var d = await _loklokCall('/movieDrama/get?id=$id&category=$cat');
    if (d == null || dig(d, ['data']) is! Map || '${d['code'] ?? ''}' == 'B0300') {
      final alt = cat == '0' ? '1' : '0';
      final retry = await _loklokCall('/movieDrama/get?id=$id&category=$alt');
      if (retry != null && dig(retry, ['data']) is Map && '${retry['code'] ?? ''}' == '00000') {
        return (Map<String, dynamic>.from(dig(retry, ['data']) as Map), alt);
      }
      return (null, cat);
    }
    return (Map<String, dynamic>.from(dig(d, ['data']) as Map), cat);
  }

  var (detail, resolvedCat) = await loadDetail(contentId, category);
  if (detail == null) return const [];
  category = resolvedCat;

  if (q.hasEpisode && q.season != null) {
    final curSeason = int.tryParse('${detail['seriesNo'] ?? ''}');
    if (curSeason != null && curSeason != q.season) {
      final refs = detail['refList'];
      Map? matchRef;
      if (refs is List) {
        for (final r in refs) {
          if (r is! Map) continue;
          final rSeason = int.tryParse('${r['seriesNo'] ?? ''}');
          if (rSeason == q.season || RegExp('\\bseason\\s*${q.season}\\b', caseSensitive: false).hasMatch('${r['seriesName'] ?? r['name'] ?? ''}')) {
            matchRef = r;
            break;
          }
        }
      }
      if (matchRef == null) return const [];
      contentId = '${matchRef['id'] ?? ''}'.trim();
      final refCat = str(matchRef['category']) ?? category;
      final next = await loadDetail(contentId, refCat);
      if (next.$1 == null) return const [];
      detail = next.$1!;
      category = next.$2;
    }
  }

  final rawEp = detail['episodeVo'];
  final episodes = rawEp is List ? rawEp.whereType<Map>().toList() : (rawEp is Map ? [rawEp] : const <Map>[]);
  if (episodes.isEmpty) return const [];

  Map? picked;
  if (!q.hasEpisode) {
    picked = episodes.first;
  } else {
    picked = episodes.where((e) => int.tryParse('${e['seriesNo'] ?? ''}') == q.episode).firstOrNull;
    if (picked == null && q.episode! >= 1 && q.episode! <= episodes.length) {
      picked = episodes[q.episode! - 1];
    }
  }
  if (picked == null) return const [];

  final episodeId = '${picked['id'] ?? ''}'.trim();
  if (episodeId.isEmpty) return const [];

  final subs = <SubtitleTrack>[];
  final rawSubs = picked['subtitlingList'];
  if (rawSubs is List) {
    for (final s in rawSubs) {
      if (s is! Map) continue;
      final subUrl = '${s['subtitlingUrl'] ?? ''}'.trim();
      if (!subUrl.startsWith('http')) continue;
      final langName = '${s['language'] ?? 'Unknown'}'.trim();
      final abbr = '${s['languageAbbr'] ?? ''}'.trim().split('_').first;
      subs.add(streamSubtitle(subs.length + 1, 'LokLok', abbr.isNotEmpty ? abbr : langName, subUrl, format: subUrl.toLowerCase().contains('.vtt') ? 'vtt' : 'srt', release: loklokReleaseName(subUrl, langName), headers: const {'User-Agent': _loklokUa}));
    }
  }

  final defs = <({String code, String label})>[];
  final rawDefs = picked['definitionList'];
  if (rawDefs is List) {
    for (final d in rawDefs) {
      if (d is! Map) continue;
      final code = '${d['code'] ?? ''}'.trim();
      if (code.isEmpty) continue;
      final desc = '${d['description'] ?? d['fullDescription'] ?? ''}'.trim();
      defs.add((code: code, label: _loklokQualityLabel(code, desc)));
    }
  }
  if (defs.isEmpty) {
    defs.addAll(const [(code: 'GROOT_HD', label: '1080p'), (code: 'GROOT_SD', label: '720p')]);
  } else {
    defs.sort((a, b) => _loklokQualityRank(b.label) - _loklokQualityRank(a.label));
  }

  final urls = <({String label, String url})>[];
  for (var i = 0; i < defs.length; i++) {
    if (urls.length >= 2) break;
    if (i > 0) await Future<void>.delayed(const Duration(milliseconds: 350));
    final prev = await _loklokCall('/media/previewInfo?category=$category&contentId=$contentId&episodeId=$episodeId&definition=${defs[i].code}');
    final mediaUrl = '${dig(prev, ['data', 'mediaUrl']) ?? ''}'.trim();
    if (!mediaUrl.startsWith('http')) {
      if (urls.isNotEmpty) break;
      continue;
    }
    if (urls.every((u) => u.label != defs[i].label)) {
      urls.add((label: defs[i].label, url: mediaUrl));
    }
  }
  if (urls.isEmpty) return const [];

  final top = urls.first;
  return [
    FoundStream(
      url: top.url,
      server: 'LokLok',
      quality: top.label,
      type: top.url.contains('.m3u8') ? 'hls' : 'mp4',
      // Clean Dalvik UA without Referer/Origin avoids Akamai 403 on chunk requests.
      headers: const {'User-Agent': _loklokUa},
      qualities: urls.length > 1 ? urls : const [],
      subtitles: subs,
    ),
  ];
}

// More sites (29 Dec 2026). Each was asked live for real titles, and its links answered with
// video, before it was added. Left out: sites behind a captcha or a browser check, sites that
// only hand on streams the app already has, and dead ones.

final _rnd = Random.secure();

Uint8List _random(int n) => Uint8List.fromList([for (var i = 0; i < n; i++) _rnd.nextInt(256)]);
String _hex(List<int> b) => [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join();
Uint8List _unhex(String s) => Uint8List.fromList([for (var i = 0; i + 1 < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)]);
String _b64u(List<int> b) => base64Url.encode(b).replaceAll('=', '');
Uint8List _unb64u(String s) => base64Url.decode(base64Url.normalize(s.trim().replaceAll('+', '-').replaceAll('/', '_')));
Uint8List _hmac(List<int> key, List<List<int>> parts) => Uint8List.fromList(crypto.Hmac(crypto.sha256, key).convert([for (final p in parts) ...p]).bytes);

/// AES-256-GCM; [data] carries its 16-byte tag at the end when opened, and gets it when sealed.
Uint8List _gcm(bool seal, Uint8List key, Uint8List iv, Uint8List data, [Uint8List? aad]) =>
    (pc.GCMBlockCipher(pc.AESEngine())..init(seal, pc.AEADParameters(pc.KeyParameter(key), 128, iv, aad ?? Uint8List(0)))).process(data);

Uint8List _ctr(Uint8List key, Uint8List iv, Uint8List data) =>
    (pc.CTRStreamCipher(pc.AESEngine())..init(true, pc.ParametersWithIV(pc.KeyParameter(key), iv))).process(data);

/// The answers of [jobs] in their order, one that fails counting as none.
Future<List<FoundStream>> _all(Iterable<Future<List<FoundStream>>> jobs) async {
  final got = await Future.wait([for (final j in jobs) j.catchError((Object _) => const <FoundStream>[])]);
  return [for (final g in got) ...g];
}

String _kind(String url) => url.contains('.mpd') ? 'dash' : (url.contains('.mp4') || url.contains('.mkv') ? 'mp4' : 'hls');
String _cap(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';
int _height(String q) => RegExp('4k', caseSensitive: false).hasMatch(q) ? 2160 : int.tryParse(RegExp(r'\d{3,4}').stringMatch(q) ?? '') ?? 0;

/// A quality in the app's words: '2160p', '1080p'… or 'Auto'.
String _quality(dynamic q) {
  final h = _height('${q ?? ''}');
  return h > 0 ? '${h}p' : 'Auto';
}

/// vidrift.js
Future<List<FoundStream>> vidrift(FilmQuery q) async {
  const ua = 'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Mobile Safari/537.36';
  final path = sePath(q, '/api/boot/tv', '/api/boot/movie');
  for (final host in const ['https://embed.vidrift.in', 'https://embed.vidrift.net']) {
    dynamic meta;
    try {
      meta = dig(await fetchJson('$host$path', headers: {
        'User-Agent': ua, 'Accept': '*/*', 'Accept-Language': 'en-US,en;q=0.9', 'Referer': '$host/embed2/play', 'x-embed-parent': 'https://vidrift.net', //
        'sec-fetch-mode': 'cors', 'sec-fetch-site': 'same-origin', 'sec-fetch-dest': 'empty',
      }, timeout: const Duration(seconds: 8)), ['meta']);
    } catch (_) {}
    if (meta is! Map) continue;
    final out = <FoundStream>[];
    bool web(dynamic u) => u is String && u.startsWith('http');
    final main = web(meta['bigbangUrl']) ? meta['bigbangUrl'] : meta['bigbangFallback'];
    for (final (name, u) in [('BigBang', main), ('Evion', meta['evionUrl']), ('Vexon', meta['vexonUrl'])]) {
      if (web(u)) out.add(FoundStream(url: u as String, server: 'ViDrift - $name', label: name, type: 'hls', headers: const {'User-Agent': ua}));
    }
    for (final item in (meta['orionStreams'] is List ? meta['orionStreams'] as List : const [])) {
      final raw = dig(item, ['url']);
      if (raw is! String || raw.isEmpty) continue;
      final u = raw.startsWith('/') ? '$host$raw' : raw;
      if (!u.startsWith('http')) continue;
      var top = 0;
      for (final r in (dig(item, ['rungs']) as List?) ?? const []) {
        final h = dig(r, ['height']);
        if (h is num && h > top) top = h.toInt();
      }
      out.add(FoundStream(url: u, server: 'ViDrift - Orion', label: str(dig(item, ['name'])), quality: _quality(top), type: dig(item, ['type']) == 'mp4' ? 'mp4' : 'hls', headers: {'Referer': '$host/', 'User-Agent': ua}));
    }
    return out;
  }
  return const [];
}

/// cinevu.js: six servers asked at once. (Its "PNG" segments, which the SDK's own proxy opens, no
/// longer come from it: the pieces were plain video in every check.)
Future<List<FoundStream>> cinevu(FilmQuery q) async {
  const api = 'https://api.cinevu.icu';
  const headers = {'User-Agent': sdkUA, 'Accept': '*/*', 'Origin': 'https://movisu.app', 'Referer': 'https://movisu.app/'};
  final path = sePath(q, '/api/tv', '/api/movie');
  Future<List<FoundStream>> server(String id) async {
    final payload = await fetchJson('$api$path?source=$id', headers: headers, timeout: const Duration(seconds: 12));
    final body = firstTruthy([dig(payload, ['data']), dig(payload, ['result']), payload]);
    if (body is! Map) return const [];
    final from = body['source'];
    if (from != null && '$from'.toLowerCase() != id) return const [];
    final listed = firstTruthy([body['sources'], body['streams'], body['providers']]);
    final entries = <dynamic>[
      if (truthy(body['url'])) body else if (listed is Map) listed[id] else if (listed is! List) body,
      if (listed is List) ...listed,
    ];
    final out = <FoundStream>[];
    for (final e in entries) {
      if (e is! Map) continue;
      final stream = e['stream'] ?? e;
      final h = {
        ...headers,
        for (final more in [body['headers'], e['headers']])
          if (more is Map) for (final x in more.entries) '${x.key}': '${x.value}',
      }..remove('Accept');
      void add(dynamic raw, dynamic quality, dynamic format) {
        if (raw is! String || raw.isEmpty) return;
        final u = '${Uri.parse(api).resolve(raw)}';
        final f = '${format ?? ''}'.toLowerCase();
        out.add(FoundStream(url: u, server: 'Cinevu - ${_cap(id)}', label: _cap(id), quality: _quality(quality), type: f == 'dash' || f == 'mp4' ? f : _kind(u), headers: h));
      }

      final format = e['format'] ?? body['format'];
      final main = stream is String ? stream : firstTruthy([for (final k in const ['url', 'stream_url', 'streamUrl', 'file', 'link']) dig(stream, [k])]);
      for (final v in (firstTruthy([e['qualities'], dig(stream, ['qualities'])]) as List?) ?? const []) {
        add(dig(v, ['url']), dig(v, ['label']), dig(v, ['format']) ?? format);
      }
      add(main, e['quality'], format);
    }
    return out;
  }

  return _all([for (final id in const ['prada', 'solis', 'gucci', 'aether', 'vale', 'celine']) server(id)]);
}

// ── radicalmovies.js ──

Future<List<dynamic>>? _radicalCatalog;
DateTime _radicalAt = DateTime(0);

Future<List<FoundStream>> radicalmovies(FilmQuery q) async {
  const api = 'https://api.radicalmovies.org', site = 'https://radicalmovies.org';
  const headers = {'User-Agent': sdkUA, 'Accept': '*/*', 'Origin': site, 'Referer': '$site/'};
  if (_radicalCatalog == null || DateTime.now().difference(_radicalAt) > const Duration(minutes: 15)) {
    _radicalAt = DateTime.now();
    _radicalCatalog = () async {
      final d = await fetchJson('$api/api/catalog', headers: headers);
      final items = d is List ? d : firstTruthy([dig(d, ['items']), dig(d, ['catalog']), dig(d, ['data'])]);
      return items is List ? items : const <dynamic>[];
    }();
  }
  final List<dynamic> catalog;
  try {
    catalog = await _radicalCatalog!;
  } catch (_) {
    _radicalCatalog = null;
    return const [];
  }
  final mine = [
    for (final it in catalog)
      if (truthy(dig(it, ['id'])) && '${dig(it, ['tmdbId'])}' == q.id)
        if (q.hasEpisode ? it['type'] == 'tv' && '${it['season']}' == '${q.season}' && '${it['episode']}' == '${q.episode}' : it['type'] == 'movie') it,
  ];
  final out = await _all([
    for (final it in mine)
      () async {
        final t = await fetchJson('$api/api/stream-token',
            method: 'POST', headers: const {...headers, 'Content-Type': 'application/json'}, body: json.encode({'jobId': it['id']}), timeout: const Duration(seconds: 10));
        final raw = dig(t, ['url']);
        if (raw is! String || raw.trim().isEmpty) return const <FoundStream>[];
        final u = '${Uri.parse('https://cdn.radicalmovies.org/').resolve(raw.trim())}';
        return [FoundStream(url: u, server: 'RadicalMovies', quality: _quality(it['quality']), type: u.contains('.m3u8') ? 'hls' : (u.contains('.mpd') ? 'dash' : 'mp4'), headers: const {'User-Agent': sdkUA, 'Referer': '$site/', 'Origin': site})];
      }(),
  ]);
  return out..sort((a, b) => _height(b.quality) - _height(a.quality));
}

// ── vidora.js ──

/// Vidora's servers that play. Left out: Lyra (MovieBox's files, which the app has as a source of
/// its own and which that host turns away here) and Aphrodite (behind a check run in WebAssembly).
Future<List<FoundStream>> vidora(FilmQuery q) async {
  const origin = 'https://vidora.ac';
  const headers = {'Accept': 'application/json, text/plain, */*', 'Origin': origin, 'Referer': '$origin/', 'User-Agent': sdkUA};
  const playback = {'Origin': origin, 'Referer': '$origin/', 'User-Agent': sdkUA};
  final meta = await getTmdbMetadata(q.id, q.isTv);
  final tv = q.hasEpisode;
  final type = tv ? 'tv' : 'movie';
  FoundStream link(String url, String server, {String quality = 'Auto', String? kind, String? audio}) =>
      FoundStream(url: url, server: 'Vidora - $server', label: server, quality: quality, type: kind ?? (url.contains('.m3u8') ? 'hls' : _kind(url)), headers: playback, audio: audio);

  // (its fixed keys: what vidora.js's deriveSilviaKey and deriveVeloraKey work out)
  final silviaKey = _unhex('cc2a1b81f7a15feda7e49787788e63ddd05e97453bcfb0ecd7ec40eb40481eb8'), veloraKey = _unhex('b3d1cdca73c53a69dd0eb9c86bfdffb7183cc557fdd6d00340b17608ecc2a89f');

  Future<List<FoundStream>> silvia() async {
    const base = 'https://it.hls.lol/resolve';
    final nonce = _random(32);
    final token = (await fetchText('$base/hello',
            method: 'POST', headers: {...headers, 'Content-Type': 'text/plain', 'X-Si-P': _hex(_hmac(silviaKey, [utf8.encode('hello'), nonce]))}, body: _hex(nonce), timeout: const Duration(seconds: 10)))
        .trim();
    if (token.isEmpty) return const [];
    final shared = _hmac(silviaKey, [nonce, _unb64u(token)]);
    Uint8List sub(String name) => _hmac(shared, [utf8.encode(name)]);
    final up = sub('u'), down = sub('d'), mac = sub('t');
    final iv = _random(16);
    final raw = json.encode({'tmdbId': q.id, 'type': type, if (tv) 'season': '${q.season}', if (tv) 'episodeId': '${q.episode}'});
    final sealed = _ctr(up, iv, Uint8List.fromList(utf8.encode(raw.padRight(((raw.length + 1) / 256).ceil() * 256))));
    final body = await fetchJson(base,
        method: 'POST',
        headers: {...headers, 'Content-Type': 'application/json', 'X-Si-S': token, 'X-Si-C': _hex(nonce)},
        body: json.encode({'p': _b64u([...iv, ...sealed]), 'h': _hex(_hmac(mac, [utf8.encode('u'), iv, sealed]))}));
    final got = _unb64u('${dig(body, ['p']) ?? ''}');
    if (got.length < 16) return const [];
    final data = json.decode(utf8.decode(_ctr(down, Uint8List.sublistView(got, 0, 16), Uint8List.sublistView(got, 16))));
    final sources = dig(data, ['sources']);
    if (!truthy(dig(data, ['found'])) || sources is! Map) return const [];
    return [
      for (final s in sources.values)
        if (dig(s, ['url']) is String && (s['url'] as String).startsWith('http')) link(s['url'] as String, 'Silvia'),
    ];
  }

  Future<List<FoundStream>> velora() async {
    const base = 'https://pal.hls.lol/fs/embed';
    if (meta.title.isEmpty) return const [];
    final token = (await fetchText('$base/n', headers: headers, timeout: const Duration(seconds: 10))).trim();
    if (token.isEmpty) return const [];
    final nonce = _unb64u(token), iv = _random(12);
    final ask = json.encode({'title': meta.title, 'type': type, if (meta.year != null) 'year': '${meta.year}', if (tv) 'season': '${q.season}', if (tv) 'episodeId': '${q.episode}'});
    final sealed = _gcm(true, _hmac(veloraKey, [utf8.encode('up'), nonce]), iv, Uint8List.fromList(utf8.encode(ask)), nonce);
    final got = _unb64u(await fetchText(base, method: 'POST', headers: {...headers, 'Content-Type': 'text/plain', 'X-Ve-N': token}, body: _b64u([...iv, ...sealed])));
    if (got.length < 28) return const [];
    dynamic data;
    for (final name in const ['dn', 'down', 'dl', 'd']) {
      try {
        data = json.decode(utf8.decode(_gcm(false, _hmac(veloraKey, [utf8.encode(name), nonce]), Uint8List.sublistView(got, 0, 12), Uint8List.sublistView(got, 12), nonce)));
        break;
      } catch (_) {}
    }
    final out = <FoundStream>[];
    for (final e in (dig(data, ['embeds']) as List?) ?? const []) {
      final u = dig(e, ['url']);
      if (u is! String || !RegExp(r'(^|\.)(vidmoly\.[a-z]+|embedsun\.cc)$').hasMatch(Uri.tryParse(u)?.host ?? '')) continue;
      try {
        final html = await fetchText(u, headers: const {'User-Agent': sdkUA}, timeout: const Duration(seconds: 12));
        final m = RegExp(r'''https://[^'"\s\\]+master\.m3u8[^'"\s\\]*''').firstMatch(html) ?? RegExp(r'''https://[^'"\s\\]+\.m3u8[^'"\s\\]*''').firstMatch(html);
        if (m != null) out.add(link(m[0]!, 'Velora', kind: 'hls'));
      } catch (_) {}
    }
    return out;
  }

  Future<List<FoundStream>> selene() async {
    final d = await fetchJson('https://dash.hls.lol/resolve?${Uri(queryParameters: {
      'type': type, 'tmdbId': q.id, if (meta.title.isNotEmpty) 'title': meta.title, if (meta.year != null) 'year': '${meta.year}', //
      if (tv) 'season': '${q.season}', if (tv) 'episode': '${q.episode}',
    }).query}', headers: headers);
    if (!truthy(dig(d, ['found']))) return const [];
    final streams = dig(d, ['streams']);
    return [
      for (final tracks in streams is List ? [for (final s in streams) dig(s, ['tracks'])] : [dig(d, ['tracks'])])
        for (final t in tracks is List ? tracks : const [])
          if (dig(t, ['url']) is String && (t['url'] as String).startsWith('http'))
            link(t['url'] as String, 'Selene', quality: _quality(t['quality']), kind: str(t['kind']), audio: t['mode'] == 'original' || '${t['lang']}'.toLowerCase() == 'original' ? null : audioOf(t['lang'])),
    ];
  }

  Future<List<FoundStream>> abigail() async {
    final d = await fetchJson('https://stream.hls.lol/vidbox?${Uri(queryParameters: {'tmdbId': q.id, 'type': type, if (tv) 'season': '${q.season}', if (tv) 'episodeId': '${q.episode}'}).query}',
        headers: headers, timeout: const Duration(seconds: 12));
    final u = dig(d, ['sources', 'vidbox', 'url']);
    return u is String && u.startsWith('http') ? [link(u, 'Abigail')] : const [];
  }

  return _all([silvia(), velora(), selene(), abigail()]);
}

/// stardusty.js
Future<List<FoundStream>> stardusty(FilmQuery q) async {
  const base = 'https://stardusty.net';
  const headers = {'User-Agent': _chrome137, 'Accept': '*/*', 'Referer': '$base/', 'Origin': base};
  final meta = await getTmdbMetadata(q.id, q.isTv);
  final tv = q.hasEpisode;
  final params = {
    'type': tv ? 'tv' : 'movie', 'tmdbId': q.id, 'season': '${tv ? q.season : 1}', 'episode': '${tv ? q.episode : 1}', //
    'category': tv ? (meta.isAnime ? 'anime' : 'tv') : 'movie', if (meta.imdbId != null) 'imdbId': meta.imdbId!, if (meta.title.isNotEmpty) 'title': meta.title,
  };
  Future<dynamic> ask(String path, Map<String, String> more) async {
    try {
      return await fetchJson('$base/api/$path?${Uri(queryParameters: {...params, ...more}).query}', headers: headers);
    } catch (_) {
      return null;
    }
  }

  final got = await Future.wait([
    ask('resolve-stream', const {'server': 'nitro', 'isLive': '', 'streamUrls': ''}),
    ask('dub-languages', const {}),
  ]);
  final out = <FoundStream>[];
  final seen = <String>{};
  void add(dynamic raw, String quality, {String server = 'Nitro', String? audio}) {
    if (raw is! String || raw.isEmpty) return;
    final u = Uri.parse(base).resolve(raw);
    // its own proxy's address carries the real one
    final inner = u.path.contains('/api/hls-proxy') ? u.queryParameters['url'] : null;
    final url = inner != null && inner.startsWith('http') ? inner : '$u';
    if (seen.add(url)) out.add(FoundStream(url: url, server: 'Stardusty - $server', label: server, quality: quality, type: _kind(url), headers: const {'User-Agent': _chrome137, 'Referer': '$base/', 'Origin': base}, audio: audio));
  }

  final sizes = dig(got[0], ['qualitySources']);
  if (sizes is Map) {
    for (final k in const ['2160', '1080', '720', '480', '360', 'auto']) {
      add(sizes[k], _quality(k));
    }
  }
  for (final u in (dig(got[0], ['streams']) as List?) ?? const []) {
    add(u, _quality(RegExp(r'/(2160|1080|720|480|360)/').firstMatch('$u')?[1]));
  }
  for (final d in got) {
    for (final t in (dig(d, ['dubTracks']) as List?) ?? const []) {
      add(dig(t, ['streamUrl']), _quality(RegExp(r'4k|\d{3,4}p', caseSensitive: false).stringMatch('${dig(t, ['label'])}')),
          server: '${dig(t, ['provider']) ?? 'Direct'}', audio: audioOf(firstTruthy([dig(t, ['languageName']), dig(t, ['lang'])])));
    }
  }
  return out;
}

// ── yesmovies.js ──

/// YesMovies: found by name, then its servers.
Future<List<FoundStream>> yesmovies(FilmQuery q) async {
  const site = 'https://ww2.yesmovies.ag', api = 'https://ployan.me';
  final tv = q.hasEpisode;
  final meta = await getTmdbMetadata(q.id, q.isTv);
  if (meta.title.isEmpty) return const [];
  final wanted = {for (final t in meta.titles) if (cleanTitle(t).isNotEmpty) cleanTitle(t)};
  dynamic hit;
  for (final name in {if (tv) '${meta.title} Season ${q.season}', ...meta.titles.take(3)}) {
    dynamic d;
    try {
      d = await fetchJson('$site/searching?q=${Uri.encodeComponent(name)}&limit=40&offset=0',
          headers: {'User-Agent': sdkUA, 'Accept': '*/*', 'Referer': '$site/search.html?q=${Uri.encodeComponent(name)}', 'Cookie': 'srv=1'}, timeout: const Duration(seconds: 8));
    } catch (_) {}
    // (not in the SDK: only the title itself, never one that merely starts the same)
    hit = [
      for (final it in (dig(d, ['data']) as List?) ?? const [])
        if (dig(it, ['d']) == (tv ? 's' : 'm') && truthy(dig(it, ['s'])) && (!tv || '${it['n']}' == '${q.season}'))
          if (wanted.contains(cleanTitle('${it['t']}'.replaceAll(RegExp(r'\s*-\s*Season\s*\d+$', caseSensitive: false), ''))))
            if (tv || meta.year == null || int.tryParse('${it['y']}') == null || (int.parse('${it['y']}') - meta.year!).abs() <= 1) it,
    ].firstOrNull;
    if (hit != null) break;
  }
  final id = RegExp(r'-(\d+)$').firstMatch('${dig(hit, ['s'])}')?[1];
  if (id == null) return const [];
  Uint8List key(Uint8List salt) => (pc.PBKDF2KeyDerivator(pc.HMac(pc.SHA256Digest(), 64))..init(pc.Pbkdf2Parameters(salt, 1000, 32))).process(Uint8List.fromList(utf8.encode('player')));

  Future<List<FoundStream>> server(int n) async {
    final salt = _random(8), iv = _random(12);
    final plain = '$id+${tv ? q.episode : 1}+$n+${DateTime.now().millisecondsSinceEpoch ~/ 1000}';
    final token = '${_hex(salt)}-${_hex(iv)}-${_hex(_gcm(true, key(salt), iv, Uint8List.fromList(utf8.encode(plain))))}';
    final d = await fetchJson('$api/get/$token', headers: const {'User-Agent': sdkUA, 'Accept': '*/*'}, timeout: const Duration(seconds: 8));
    if (dig(d, ['code']) != 200 || !truthy(dig(d, ['info']))) return const [];
    if (d['mode'] == 'direct') {
      return [FoundStream(url: '$api/hls/${d['info']}/master.m3u8', server: 'YesMovies - Direct $n', label: 'Direct $n', type: 'hls', headers: const {'User-Agent': sdkUA, 'Referer': '$api/', 'Origin': api})];
    }
    if (d['mode'] != 'embed' || n.isEven) return const []; // (2 and 4 embed players the app has nothing for)
    final parts = '${d['info']}'.split('-');
    if (parts.length != 3) return const [];
    final opened = utf8.decode(_gcm(false, key(_unhex(parts[0])), _unhex(parts[1]), _unhex(parts[2])));
    final cut = opened.contains('-') ? opened.substring(0, opened.lastIndexOf('-')) : opened;
    final page = Uri.tryParse(cut);
    final code = page != null && page.hasScheme ? page.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? '' : cut;
    if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(code)) return const [];
    for (final host in {'https://giobeqw.com', if (page != null && page.hasScheme) page.origin}) {
      try {
        final s = await fetchJson('$host/api/stream',
            method: 'POST',
            headers: {'User-Agent': sdkUA, 'Accept': '*/*', 'Content-Type': 'application/json', 'Origin': host, 'Referer': '$host/e/$code'},
            body: json.encode({'filecode': code, 'device': 'web', 'codecs': ['h265', 'av1']}),
            timeout: const Duration(seconds: 8));
        final u = dig(s, ['streaming_url']);
        if (u is String && u.startsWith('http')) {
          return [FoundStream(url: u, server: 'YesMovies - Server $n', label: 'Server $n', type: _kind(u), headers: {'User-Agent': sdkUA, 'Referer': '$host/', 'Origin': host})];
        }
      } catch (_) {}
    }
    return const [];
  }

  // (servers 3 and 5 usually hand out the same file, under two addresses)
  final seen = <String>{};
  return [for (final f in await _all([for (final n in const [3, 5, 1, 2, 4]) server(n)])) if (seen.add(f.url.split('?').first)) f];
}

/// spacedom.js, without its Skua server: that one hands on Cinejoy's streams, which the app has.
Future<List<FoundStream>> spacedom(FilmQuery q) async {
  const site = 'https://spacedom.live', api = 'https://api.spacedom.fun';
  final meta = await getTmdbMetadata(q.id, q.isTv);
  final params = {
    if (q.hasEpisode) 'season': '${q.season}', if (q.hasEpisode) 'episode': '${q.episode}', if (meta.title.isNotEmpty) 'title': meta.title, //
    if (meta.year != null) 'year': '${meta.year}', if (meta.imdbId != null) 'imdbId': meta.imdbId!, 'originalLanguage': meta.originalLanguage,
  };
  final query = Uri(queryParameters: params).query;
  return _all([
    for (final srv in const ['spacedom', 'finch', 'swift'])
      () async {
        final d = await fetchJson('$api/api/direct/$srv/${q.hasEpisode ? 'tv' : 'movie'}/${q.id}?$query',
            headers: const {'User-Agent': sdkUA, 'Accept': 'application/json, text/plain, */*', 'Origin': site}, timeout: const Duration(seconds: 12));
        if (dig(d, ['status']) != 'ready') return const <FoundStream>[];
        final own = dig(d, ['playbackHeaders']);
        final headers = {'User-Agent': sdkUA, if (own is Map) for (final e in own.entries) '${e.key}': '${e.value}' else ...const {'Origin': site, 'Referer': '$site/'}};
        final base = Uri.parse('${firstTruthy([dig(d, ['relayOrigin'])]) ?? api}');
        final out = <FoundStream>[];
        void add(dynamic raw, dynamic quality, dynamic type) {
          if (raw is! String || raw.isEmpty) return;
          final u = '${base.resolve(raw)}';
          out.add(FoundStream(url: u, server: 'Spacedom - ${_cap(srv)}', label: _cap(srv), quality: _quality(quality), type: str(firstTruthy([type])) ?? _kind(u), headers: headers));
        }

        for (final s in (dig(d, ['sources']) as List?) ?? const []) {
          add(firstTruthy([dig(s, ['url']), dig(s, ['playlist']), dig(s, ['file'])]), dig(s, ['quality']), dig(s, ['type']) ?? d['streamType']);
        }
        add(firstTruthy([d['playlistPath'], d['playlistUrl'], d['streamUrl'], d['url']]), d['quality'], d['streamType']);
        return out;
      }(),
  ]);
}

// ── vidprime.js ──

String _primeKey = 'f3b72e73c80c9a996574379798703796a1936efa3516a7105cb0e43048b46b5a';

Future<List<FoundStream>> vidprime(FilmQuery q) async {
  const base = 'https://vidprime.top';
  final path = sePath(q, 'tv', 'movie');
  var refused = false;
  Future<List<FoundStream>> server(String id, String name) async {
    final r = await fetchRaw('$base/api/vidora/v1/$path?source=$id', headers: {'User-Agent': sdkUA, 'Accept': '*/*', 'Referer': '$base/$path', 'x-player-key': _primeKey}, timeout: const Duration(seconds: 10));
    if (r.statusCode == 401 || r.statusCode == 403) refused = true;
    if (r.statusCode >= 300) return const [];
    final d = json.decode(utf8.decode(r.bodyBytes, allowMalformed: true));
    if (!truthy(dig(d, ['result']))) return const [];
    final out = <FoundStream>[];
    void add(dynamic raw, String quality) {
      if (raw is! String || raw.isEmpty) return;
      final u = Uri.parse(base).resolve(raw);
      var url = '$u';
      var headers = <String, String>{'User-Agent': sdkUA, 'Referer': '$base/', 'Origin': base};
      // its proxy's address: the real one, and the headers it is asked with
      final inner = u.path.contains('/proxy') ? u.queryParameters['url'] : null;
      if (inner != null) {
        if (!inner.startsWith('http')) return;
        url = inner;
        try {
          for (final part in utf8.decode(base64.decode(base64.normalize(u.queryParameters['data'] ?? ''))).split('|')) {
            final eq = part.indexOf('=');
            if (eq > 0) headers = {...headers, part.substring(0, eq).trim(): part.substring(eq + 1).trim()};
          }
        } catch (_) {}
      }
      out.add(FoundStream(url: url, server: 'VidPrime - $name', label: name, quality: quality, type: _kind(url), headers: headers));
    }

    for (final s in (dig(d, ['sources']) as List?) ?? const []) {
      for (final v in (dig(s, ['qualities']) as List?) ?? const []) {
        add(dig(v, ['url']), _quality(dig(v, ['height'])));
      }
      add(dig(s, ['url']), 'Auto');
    }
    return out;
  }

  // (Orion first: the others' links are often refused)
  Future<List<FoundStream>> ask() => _all([
        for (final (id, name) in const [('w7dn', 'Orion'), ('h5kq', 'Titan'), ('p9fx', 'Prime'), ('b4tz', 'Nova'), ('c7hw', 'Atlas'), ('d2lx', 'Lyra'), ('vjej', 'Zenith'), ('x9pv', 'Helix')]) server(id, name),
      ]);
  final got = await ask();
  if (got.isNotEmpty || !refused) return got;
  // its page's key has changed: the new one is in the page's own script
  final html = await fetchText('$base/', headers: const {'User-Agent': sdkUA}, timeout: const Duration(seconds: 6));
  final script = RegExp(r'''src=["'](/assets/main-[^"']+\.js)["']''').firstMatch(html)?[1];
  if (script == null) return const [];
  final key = RegExp(r'''[`"']([0-9a-f]{64})[`"']''').firstMatch(await fetchText('$base$script', headers: const {'User-Agent': sdkUA}, timeout: const Duration(seconds: 8)))?[1];
  if (key == null || key == _primeKey) return const [];
  _primeKey = key;
  return ask();
}

// ── anime ──

/// AniList's number for the title: by name, and by the year the season asked for started, since
/// AniList counts each season as a title of its own. Null when no year fits a later season,
/// rather than the first season's episode under the wrong number.
Future<int?> _anilistId(FilmQuery q, TmdbMeta meta) async {
  final season = q.hasEpisode ? q.season! : 1;
  final aired = [for (final s in meta.seasons) if (dig(s, ['season_number']) == season) '${dig(s, ['air_date']) ?? ''}'].firstOrNull ?? '';
  final year = int.tryParse(aired.length >= 4 && q.hasEpisode ? aired.substring(0, 4) : '') ?? (season == 1 ? meta.year : null);
  int? best;
  var top = 0;
  for (final title in {meta.title, meta.originalTitle}.where((t) => t.isNotEmpty)) {
    final d = await fetchJson('https://graphql.anilist.co',
        method: 'POST',
        headers: const {'Content-Type': 'application/json', 'Accept': 'application/json'},
        body: json.encode({
          'query': r'query($s:String){Page(page:1,perPage:15){media(search:$s,type:ANIME){id title{romaji english native} startDate{year} format}}}',
          'variables': {'s': title},
        }),
        timeout: const Duration(seconds: 6));
    for (final m in (dig(d, ['data', 'Page', 'media']) as List?) ?? const []) {
      final film = m['format'] == 'MOVIE';
      if (film == q.hasEpisode || const ['MUSIC', 'SPECIAL'].contains(m['format'])) continue;
      final starts = dig(m, ['startDate', 'year']);
      if (season > 1 && (year == null || starts != year)) continue;
      final names = [for (final k in const ['romaji', 'english', 'native']) if (dig(m, ['title', k]) is String) (m['title'][k] as String).toLowerCase()];
      final want = title.toLowerCase();
      var score = names.contains(want) ? 5 : (names.any((n) => n.contains(want) || want.contains(n)) ? 3 : 0);
      if (score == 0) continue;
      if (year != null && starts == year) score += 4;
      if (m['format'] == 'TV') score += 1;
      if (score > top) {
        top = score;
        best = (m['id'] as num).toInt();
      }
    }
    if (top >= 9) break;
  }
  return best;
}

List<SubtitleTrack> _tracks(String base, String provider, dynamic list, Map<String, String> headers) => [
  if (list is List)
    for (final (i, t) in list.indexed)
      if (firstTruthy([dig(t, ['url']), dig(t, ['file'])]) is String && const [null, 'captions', 'subtitles'].contains(dig(t, ['kind'])))
        streamSubtitle(i, provider, '${firstTruthy([dig(t, ['lang']), dig(t, ['label'])]) ?? ''}', '${Uri.parse(base).resolve('${firstTruthy([t['url'], t['file']])}')}', headers: headers),
];

/// anixo.js (anime only)
Future<List<FoundStream>> anixo(FilmQuery q) async {
  const base = 'https://anixo.buzz';
  final meta = await getTmdbMetadata(q.id, q.isTv);
  if (!meta.isAnime) return const [];
  final id = await _anilistId(q, meta);
  if (id == null) return const [];
  final page = '$base/embed/ani/$id/${q.hasEpisode ? q.episode : 1}';
  final html = await fetchText(page, headers: {'User-Agent': sdkUA, 'Referer': page}, timeout: const Duration(seconds: 8));
  final mark = RegExp(r'window\.__INITIAL_STREAM__\s*=\s*').firstMatch(html);
  if (mark == null) return const [];
  // the object ends at the "}" that makes it whole
  dynamic data;
  for (var end = html.indexOf('}', mark.end); end >= 0; end = html.indexOf('}', end + 1)) {
    try {
      data = json.decode(html.substring(mark.end, end + 1));
      break;
    } catch (_) {}
  }
  final raw = dig(data, ['streamUrl']);
  if (raw is! String || raw.trim().isEmpty || dig(data, ['success']) == false) return const [];
  const headers = {'User-Agent': sdkUA, 'Referer': '$base/', 'Origin': base};
  final u = '${Uri.parse(base).resolve(raw.trim())}';
  return [
    FoundStream(url: u, server: 'Anixo', quality: _quality(data['quality'] ?? '1080p'), type: u.contains('m3u8') ? 'hls' : 'mp4', headers: headers, subtitles: _tracks(base, 'Anixo', data['subtitles'] ?? data['tracks'], headers)),
  ];
}

/// vidcloud.js (anime only)
Future<List<FoundStream>> vidcloud(FilmQuery q) async {
  const base = 'https://vidcloud.sbs';
  final meta = await getTmdbMetadata(q.id, q.isTv);
  if (!meta.isAnime) return const [];
  final id = await _anilistId(q, meta);
  if (id == null) return const [];
  final ep = q.hasEpisode ? q.episode : 1;
  const headers = {'User-Agent': sdkUA, 'Referer': '$base/', 'Origin': base};
  return _all([
    for (final sound in const ['sub', 'dub'])
      () async {
        var d = await fetchJson('$base/embed-2/v3/e-1/getSources?id=$id-$ep-1-$sound',
            headers: {'User-Agent': sdkUA, 'Referer': '$base/embed/ani/$id/$ep/$sound', 'Origin': base, 'Accept': 'application/json, */*'}, timeout: const Duration(seconds: 8));
        final sealed = d is String ? d : (truthy(dig(d, ['encrypted'])) ? dig(d, ['data']) : null);
        if (sealed is String) {
          final raw = _unb64u(sealed);
          d = json.decode(utf8.decode([for (var i = 0; i < raw.length; i++) raw[i] ^ ((77 + (i % 23)) & 255)]));
        }
        final subs = _tracks(base, 'VidCloud', dig(d, ['tracks']), headers);
        return [
          for (final s in (dig(d, ['sources']) as List?) ?? const [])
            if ('${firstTruthy([dig(s, ['file']), dig(s, ['url'])])}'.startsWith('http'))
              FoundStream(
                url: '${firstTruthy([s['file'], s['url']])}'.trim(), server: 'VidCloud - ${_cap(sound)}', label: str(s['label']), quality: _quality(s['quality'] ?? '1080p'), //
                type: '${firstTruthy([s['file'], s['url']])}'.contains('m3u8') ? 'hls' : 'mp4', headers: headers, audio: sound == 'dub' ? 'English' : null, subtitles: subs,
              ),
        ];
      }(),
  ]);
}