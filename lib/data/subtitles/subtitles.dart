import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;

import '../app_settings.dart';
import '../books/local_ebook.dart' show ZipArchive;
import 'codepages.dart';
import '../net.dart';
import '../catalog/tmdb.dart';
import '../catalog/tmdb_key.dart';
import '../tracker_secrets.dart' as secrets;

const _ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

class SubtitleTrack {
  const SubtitleTrack({
    required this.id,
    required this.provider,
    required this.lang,
    required this.language,
    required this.release,
    required this.url,
    this.format = 'srt',
    this.translated = false,
    this.headers = const {},
  });
  final String id;
  final String provider;
  final String lang;
  final String language;

  /// The file's release name, when the provider gives one.
  final String release;
  final String url;
  final String format;

  /// Machine translated on demand (SubtitleCat), not a real file in this language.
  final bool translated;

  /// What the file's host wants asked with it (a Cinejoy server's captions: its Referer and
  /// Origin; without them they answer 404). Empty for most.
  final Map<String, String> headers;

  bool get hearingImpaired => RegExp(r'\b(sdh|hi|cc|hearing)\b', caseSensitive: false).hasMatch(release);
}

/// The subtitle language picked in Settings, as a code ("en", "es"…).
/// Falls back to 'en' when set to 'Off' / 'None' so lists still have a default sort order.
String preferredLang() {
  final raw = AppSettings.subtitleLanguage.value.trim();
  if (raw.isEmpty || raw.toLowerCase() == 'off' || raw.toLowerCase() == 'none') return 'en';
  return exactLanguage(raw) ?? 'en';
}

/// Builds a [SubtitleTrack] from a local `.srt`, `.vtt`, `.ass`, `.ssa`, or `.sub` path.
SubtitleTrack localSubtitleTrack(String filePath) {
  final fileName = filePath.split(RegExp(r'[\\/]')).last;
  final dot = fileName.lastIndexOf('.');
  final ext = dot > 0 ? fileName.substring(dot + 1).toLowerCase() : 'srt';
  final stem = dot > 0 ? fileName.substring(0, dot) : fileName;
  String code = 'und';
  String language = 'Local file';
  for (final token in stem.split(RegExp(r'[\s._\-()\[\]]+')).reversed) {
    final hit = exactLanguage(token);
    if (hit != null) {
      code = hit;
      language = languageName(hit);
      break;
    }
  }
  return SubtitleTrack(
    id: 'local:${filePath.hashCode.toUnsigned(32)}',
    provider: 'Local file',
    lang: code,
    language: language,
    release: fileName,
    url: Uri.file(filePath).toString(),
    format: ext,
  );
}

/// [tracks] in [lang], exact matches first ("pt" also takes "pt-br").
List<SubtitleTrack> inLanguage(Iterable<SubtitleTrack> tracks, String lang) {
  final base = lang.split('-').first;
  return [
    ...tracks.where((t) => t.lang == lang),
    ...tracks.where((t) => t.lang != lang && t.lang.split('-').first == base),
  ];
}

/// Every provider at once, deduplicated, the Settings language first, then by language.
Future<List<SubtitleTrack>> fetchSubtitles(Media media, {int? season, int? episode}) =>
    fetchSubtitlesFor(media.id, tv: media.isTv, season: season, episode: episode);

/// The same, for a TMDB title known by its id alone (an anime episode found on TMDB,
/// data/anime/anime_tmdb.dart). When [tmdbId] <= 0 (unmapped anime), anime-native and
/// title-based providers still run using [anilistId] and [titles]. [anime]: that episode as
/// AniList counts it, for The Subtitle DB.
Future<List<SubtitleTrack>> fetchSubtitlesFor(
  int tmdbId, {
  required bool tv,
  int? season,
  int? episode,
  String? imdbId,
  int? anilistId,
  List<String> titles = const [],
  ({int id, int episode})? anime,
}) async {
  final effectiveAnime = anime ?? (anilistId != null && episode != null ? (id: anilistId, episode: episode) : null);
  final q = _Query(tmdbId, tv, season, episode, imdbId: imdbId, anilistId: anilistId, titles: titles);
  final batches = await Future.wait([
    if (tmdbId > 0) ...[
      _vdrk(q),
      _movy(q),
      _cineSrc(q),
      _cinejoy(q),
      _wyzie(q),
      _subdl(q),
    ],
    if (tmdbId > 0 || q.titles.isNotEmpty) _loklok(q),
    _openSubtitles(q),
    _openSubtitlesRest(q),
    if (!tv && tmdbId > 0) _yifySubtitles(q),
    _subtitleCat(q),
    if (anilistId != null || q.titles.isNotEmpty) ...[
      _kitsunekko(q),
      _jimaku(q),
    ],
    // (last: of two files in a language the first is the one put on by itself, and here a file
    // can be under the wrong title)
    if (tmdbId > 0 || effectiveAnime != null) _subtitleDb(q, effectiveAnime),
  ].map((f) => f.catchError((Object _) => <SubtitleTrack>[])));
  return _merged(batches, season: season, episode: episode);
}

/// An anime episode that isn't found on TMDB: what the site that goes by AniList's own numbers has.
Future<List<SubtitleTrack>> fetchAnimeSubtitles(int anilistId, int episode) async =>
    _merged([await _subtitleDbAnime((id: anilistId, episode: episode)).catchError((Object _) => <SubtitleTrack>[])], episode: episode);

List<SubtitleTrack> _merged(List<List<SubtitleTrack>> batches, {int? season, int? episode}) {
  final seen = <String>{};
  final all = [
    for (final b in batches)
      for (final t in b)
        if (seen.add(t.url)) t,
  ];
  final mine = preferredLang().split('-').first;
  bool ours(SubtitleTrack t) => t.lang.split('-').first == mine;
  bool epFit(SubtitleTrack t) {
    if (episode == null || t.release.isEmpty) return false;
    if (season != null && _matchesEpisode(t.release, season, episode)) return true;
    return _matchesLooseEpisode(t.release, episode);
  }

  final place = {for (final (i, t) in all.indexed) t: i}; // (sort() may swap equals)
  all.sort((a, b) {
    if (ours(a) != ours(b)) return ours(a) ? -1 : 1;
    if (a.translated != b.translated) return a.translated ? 1 : -1;
    final ae = epFit(a), be = epFit(b);
    if (ae != be) return ae ? -1 : 1;
    final c = a.language.compareTo(b.language);
    if (c != 0) return c;
    return place[a]!.compareTo(place[b]!);
  });
  return all;
}

({String url, String? translateTo, int? episode}) _splitSubFragments(String rawUrl) {
  final hash = rawUrl.indexOf('#');
  if (hash < 0) return (url: rawUrl, translateTo: null, episode: null);
  final base = rawUrl.substring(0, hash);
  final frag = rawUrl.substring(hash + 1);
  String? tl;
  int? ep;
  for (final part in frag.split('&')) {
    if (part.startsWith('tl=')) {
      tl = Uri.decodeComponent(part.substring(3));
    } else if (part.startsWith('ep=')) {
      ep = int.tryParse(part.substring(3));
    }
  }
  return (url: base, translateTo: tl, episode: ep);
}

/// Extracts the best matching subtitle file bytes when a provider returns a `.zip` archive.
@visibleForTesting
List<int> extractSubtitleFromArchive(List<int> bytes, {int? episode}) {
  if (bytes.length < 4 || bytes[0] != 0x50 || bytes[1] != 0x4B) return bytes;
  try {
    final arc = ZipArchive.parse(bytes is Uint8List ? bytes : Uint8List.fromList(bytes));
    final names = <String>[];
    for (final name in arc.names) {
      final lower = name.toLowerCase();
      if (lower.startsWith('__macosx/') || lower.split('/').last.startsWith('._')) continue;
      if (lower.endsWith('.srt') || lower.endsWith('.vtt') || lower.endsWith('.ass') || lower.endsWith('.ssa') || lower.endsWith('.sub')) {
        names.add(name);
      }
    }
    if (names.isEmpty) return bytes;
    int score(String fullName) {
      final name = fullName.split('/').last;
      final lower = name.toLowerCase();
      var s = 0;
      if (episode != null && _matchesLooseEpisode(name, episode)) s += 100;
      if (lower.endsWith('.srt')) {
        s += 30;
      } else if (lower.endsWith('.ass') || lower.endsWith('.ssa')) {
        s += 25;
      } else if (lower.endsWith('.vtt')) {
        s += 20;
      }
      return s;
    }

    names.sort((a, b) => score(b).compareTo(score(a)));
    return arc.readBytes(names.first) ?? bytes;
  } catch (_) {
    return bytes;
  }
}

/// The subtitle text, translated first when the track is a machine translation, without the
/// sites' advertising lines ([withoutAds]). Supports zipped subtitle packs and OpenSubtitles REST file IDs.
Future<String> fetchSubtitleContent(SubtitleTrack track) async {
  final parts = _splitSubFragments(track.url);
  var fetchUrl = parts.url;
  if (fetchUrl.startsWith('osrest:')) {
    final fileId = int.tryParse(fetchUrl.substring('osrest:'.length));
    final key = AppSettings.openSubtitlesApiKey.value.trim();
    if (fileId == null || key.isEmpty) {
      throw const FormatException('OpenSubtitles API key required');
    }
    final res = await netClient
        .post(
          Uri.parse('https://api.opensubtitles.com/api/v1/download'),
          headers: {
            'Api-Key': key,
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            'User-Agent': 'VyseTV v1.1.2',
          },
          body: json.encode({'file_id': fileId}),
        )
        .timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) throw http.ClientException('HTTP ${res.statusCode}', Uri.parse('https://api.opensubtitles.com/api/v1/download'));
    final decoded = json.decode(res.body);
    final link = decoded is Map ? '${decoded['link'] ?? ''}'.trim() : '';
    if (link.isEmpty) throw const FormatException('Missing OpenSubtitles download link');
    fetchUrl = link;
  }
  final rawBytes = await _download(fetchUrl, track.headers);
  final bytes = extractSubtitleFromArchive(rawBytes, episode: parts.episode);
  final text = withoutAds(_decode(bytes, track.lang));
  if (parts.translateTo == null || parts.translateTo!.isEmpty) return text;
  return _translateSrt(text, parts.translateTo!);
}

/// What subtitle sites and rippers put in a file besides the film's lines: "Subtitles by…",
/// "Support us and become VIP member", "Watch free movies at…", a Telegram channel.
final _adWords = RegExp(
  r'\b(?:opensubtitles|subscene|yify|yts|addic7ed|subtitles?\s+(?:by|ripped|synced|downloaded|provided)|'
  r'sync(?:ed)?\s+(?:and|&)\s+correct(?:ed|ions)?|advertise\s+your|become\s+(?:a\s+)?vip|support\s+us\s+and|livestream|'
  r'watch\s+(?:all\s+(?:sports|movies|matches)|free|online|full\s+(?:movies?|episodes?))|for\s+free\s+at|'
  r'download\s+(?:the\s+)?app|telegram\s+channel|join\s+(?:our|us\s+on)\s+telegram)\b',
  caseSensitive: false,
);
final _webAddress = RegExp(r'(?:https?://|www\.)|\b[\w-]+\.(?:com|org|net|tv|to|io|me|cc|xyz|site)\b', caseSensitive: false);

/// [text] (SubRip or WebVTT) without the cues that are advertising. A cue goes when it says one
/// of [_adWords] and either names a web address or is among the file's first or last three:
/// that is where the credits and the ads sit, and a film's own line that happens to say
/// "livestream" mid-film stays.
String withoutAds(String text) {
  final normalized = text.replaceAll('\r\n', '\n');
  if (!_adWords.hasMatch(normalized)) return text;
  final blocks = normalized.split(RegExp(r'\n{2,}'));
  final cues = [
    for (var i = 0; i < blocks.length; i++)
      if (blocks[i].contains('-->')) i,
  ];
  if (cues.isEmpty) return text;
  final drop = <int>{};
  for (var k = 0; k < cues.length; k++) {
    final lines = blocks[cues[k]].split('\n');
    final at = lines.indexWhere((l) => l.contains('-->'));
    final said = lines.skip(at + 1).join(' ');
    if (!_adWords.hasMatch(said)) continue;
    if (_webAddress.hasMatch(said) || k < 3 || k >= cues.length - 3) drop.add(cues[k]);
  }
  if (drop.isEmpty) return text;
  return [
    for (var i = 0; i < blocks.length; i++)
      if (!drop.contains(i)) blocks[i],
  ].join('\n\n');
}

/// A subtitle file's bytes. Cinejoy's relay asks for names with a "+" in them unescaped, which
/// the file's host reads as a space (One Piece's are like that): when the relay can't get a
/// file, it's fetched from its host directly.
Future<List<int>> _download(String url, [Map<String, String> headers = const {}]) async {
  // a file on this device (a download's own subtitle)
  if (url.startsWith('file:')) return File(Uri.parse(url).toFilePath()).readAsBytes();
  if (url.startsWith('$_tsdb/')) return _subtitleDbFile(Uri.parse(url));
  try {
    return await _get(url, headers);
  } catch (_) {
    final origin = cinejoyOrigin(url);
    if (origin == null) rethrow;
    return _get(origin, headers);
  }
}

Future<List<int>> _get(String url, [Map<String, String> headers = const {}]) async {
  final r = await netClient.get(Uri.parse(url), headers: {'User-Agent': _ua, ...headers}).timeout(const Duration(seconds: 10));
  if (r.statusCode != 200) throw http.ClientException('HTTP ${r.statusCode}', Uri.parse(url));
  return r.bodyBytes;
}

/// Where a Cinejoy relay link's file really is (the relay's link carries it in base64), its name
/// escaped the way that host expects; null for any other link.
String? cinejoyOrigin(String url) {
  const relay = 'https://subs.wing.st/sub/';
  if (!url.startsWith(relay)) return null;
  try {
    final code = url.substring(relay.length).split(RegExp('[?#]')).first;
    final src = Uri.parse(utf8.decode(base64Url.decode(base64Url.normalize(code))));
    if (!src.isScheme('https') && !src.isScheme('http')) return null;
    final path = src.pathSegments.map(Uri.encodeComponent).join('/');
    return '${src.scheme}://${src.authority}/$path${src.hasQuery ? '?${src.query}' : ''}';
  } catch (_) {
    return null;
  }
}

/// UTF-8 when it is; otherwise the Windows code page old SRTs in that language were saved in.
String _decode(List<int> bytes, String lang) {
  try {
    return utf8.decode(bytes).replaceFirst('﻿', '');
  } on FormatException {
    final cp = switch (lang.split('-').first) {
      'ar' || 'fa' || 'ur' => 1256,
      'ru' || 'uk' || 'bg' || 'sr' || 'mk' || 'be' => 1251,
      'el' => 1253,
      'tr' || 'az' => 1254,
      'he' || 'yi' => 1255,
      'cs' || 'sk' || 'pl' || 'hu' || 'hr' || 'ro' || 'sl' || 'bs' || 'sq' => 1250,
      'lt' || 'lv' || 'et' => 1257,
      'th' => 874,
      _ => 1252,
    };
    return decodeWindows(bytes, cp);
  }
}

// ──────────────────── Shared lookups ────────────────────

class _Query {
  _Query(
    this.id,
    this.isTv,
    this.season,
    this.episode, {
    this.imdbId,
    this.anilistId,
    List<String> titles = const [],
  }) : titles = [
          for (final t in titles)
            if (t.trim().isNotEmpty) t.trim(),
        ];
  final int id;
  final bool isTv;
  final int? season;
  final int? episode;
  final String? imdbId;
  final int? anilistId;
  final List<String> titles;
  bool get isEpisode => isTv && season != null && episode != null;

  late final Future<({String title, String year, String imdb})?> details = () async {
    final fallbackTitle = titles.isNotEmpty ? titles.first : '';
    if (id <= 0) {
      return (fallbackTitle.isNotEmpty || (imdbId?.isNotEmpty ?? false)) ? (title: fallbackTitle, year: '', imdb: imdbId ?? '') : null;
    }
    try {
      final type = isTv ? 'tv' : 'movie';
      final r = await TmdbKey.get('/$type/$id', query: {'append_to_response': 'external_ids'}, timeout: const Duration(seconds: 5));
      if (r.statusCode != 200) {
        return (fallbackTitle.isNotEmpty || (imdbId?.isNotEmpty ?? false)) ? (title: fallbackTitle, year: '', imdb: imdbId ?? '') : null;
      }
      final d = json.decode(r.body) as Map<String, dynamic>;
      final resolvedImdb = ((d['imdb_id'] ?? (d['external_ids'] as Map?)?['imdb_id']) ?? '') as String;
      final t = ((d['title'] ?? d['name']) ?? '') as String;
      return (
        title: t.isNotEmpty ? t : fallbackTitle,
        year: ((d['release_date'] ?? d['first_air_date'] ?? '') as String).split('-').first,
        imdb: resolvedImdb.isNotEmpty ? resolvedImdb : (imdbId ?? ''),
      );
    } catch (_) {
      return (fallbackTitle.isNotEmpty || (imdbId?.isNotEmpty ?? false)) ? (title: fallbackTitle, year: '', imdb: imdbId ?? '') : null;
    }
  }();
}

Future<dynamic> _json(String url, {Map<String, String>? headers, int seconds = 6}) async {
  final r = await netClient.get(Uri.parse(url), headers: {'User-Agent': _ua, 'Accept': 'application/json', ...?headers}).timeout(Duration(seconds: seconds));
  if (r.statusCode != 200) throw http.ClientException('HTTP ${r.statusCode}', Uri.parse(url));
  return json.decode(r.body);
}

// ──────────────────── Providers ────────────────────

const _osMirrors = ['https://opensubtitles-v3.strem.io', 'https://opensubtitles.stremio.homes', 'https://opensubtitles.strem.io'];

Future<List<SubtitleTrack>> _openSubtitles(_Query q) async {
  final imdb = (await q.details)?.imdb ?? '';
  if (imdb.isEmpty) return [];
  final clean = imdb.startsWith('tt') ? imdb : 'tt$imdb';
  final target = q.isEpisode ? '$clean:${q.season}:${q.episode}' : clean;
  final type = q.isTv ? 'series' : 'movie';
  for (final base in _osMirrors) {
    try {
      final list = ((await _json('$base/subtitles/$type/$target.json')) as Map)['subtitles'] as List? ?? const [];
      if (list.isEmpty) continue;
      return [
        for (final (i, item) in list.cast<Map>().indexed)
          if (item['url'] is String)
            _track('os-${item['id'] ?? i}', 'OpenSubtitles', item['lang'] as String? ?? 'en', item['url'] as String,
                release: (item['movieReleaseName'] ?? item['subtitleFileName'] ?? '') as String, format: '${item['SubFormat'] ?? 'srt'}'),
      ];
    } catch (_) {}
  }
  return [];
}

const _vdrkBases = ['https://sub.vdrk.site/v1', 'https://sub.vdrk.site/v2'];

Future<List<SubtitleTrack>> _vdrk(_Query q) async {
  final path = q.isEpisode ? '/tv/${q.id}/${q.season}/${q.episode}' : '/movie/${q.id}';
  final lists = await Future.wait(
    _vdrkBases.map(
      (b) => _json('$b$path', seconds: 7).then((v) => v is List ? v : const <Object?>[], onError: (Object _) => const <Object?>[]),
    ),
  );
  return [
    for (final (v, list) in lists.indexed)
      for (final (i, item) in list.whereType<Map>().indexed)
        if ((item['file'] ?? item['url']) is String)
          () {
            final raw = '${item['label'] ?? 'Unknown'}'.trim();
            var lang = raw.replaceAll(RegExp(r'\s*-\s*.*$'), '').replaceAll(RegExp(r'\s*\d+$'), '').replaceAll(RegExp(r'\s*Hi\d*$', caseSensitive: false), '').trim();
            if (lang.contains('(')) lang = lang.split('(').first.trim();
            return _track('vdrk-v${v + 1}-${i + 1}', 'Vdrk', lang, (item['file'] ?? item['url']) as String, release: raw, format: 'vtt');
          }(),
  ];
}

/// Wyzie subtitles (sub.wyzie.ru), enabled when the user provides a Wyzie API key.
@visibleForTesting
List<SubtitleTrack> parseWyzieResponse(dynamic data) {
  final list = data is List ? data : (data is Map && data['subtitles'] is List ? data['subtitles'] as List : const []);
  return [
    for (final (i, item) in list.whereType<Map>().indexed)
      if ((item['url'] ?? item['file']) is String)
        () {
          final file = (item['url'] ?? item['file']) as String;
          final fmt = '${item['format'] ?? ''}'.trim().toLowerCase();
          final format = fmt.isNotEmpty ? (fmt == 'ssa' ? 'ass' : fmt) : (file.toLowerCase().contains('.vtt') ? 'vtt' : 'srt');
          final rel = [
            '${item['release'] ?? item['fileName'] ?? item['display'] ?? ''}'.trim(),
            if (item['isHearingImpaired'] == true) 'SDH',
          ].where((x) => x.isNotEmpty).join(' ');
          return _track(
            'wyzie-${item['id'] ?? i + 1}',
            'Wyzie',
            '${item['language'] ?? item['lang'] ?? item['display'] ?? 'en'}',
            file,
            release: rel,
            format: format,
          );
        }(),
  ];
}

Future<List<SubtitleTrack>> _wyzie(_Query q) async {
  final key = AppSettings.wyzieApiKey.value.trim();
  if (key.isEmpty || q.id <= 0) return const [];
  final uri = Uri.parse('https://sub.wyzie.ru/search').replace(queryParameters: {
    'id': '${q.id}',
    if (q.isEpisode) 'season': '${q.season}',
    if (q.isEpisode) 'episode': '${q.episode}',
    'key': key,
  });
  return parseWyzieResponse(await _json(uri.toString(), seconds: 7));
}

/// Official OpenSubtitles REST API v1, activated when the user supplies an API key.
@visibleForTesting
List<SubtitleTrack> parseOpenSubtitlesRestResponse(dynamic data) {
  if (data is! Map || data['data'] is! List) return const [];
  final out = <SubtitleTrack>[];
  for (final item in (data['data'] as List).whereType<Map>()) {
    final attrs = item['attributes'];
    if (attrs is! Map) continue;
    final files = attrs['files'];
    if (files is! List || files.isEmpty) continue;
    final first = files.first;
    if (first is! Map || first['file_id'] == null) continue;
    final fileId = first['file_id'];
    final rel = [
      '${attrs['release'] ?? first['file_name'] ?? ''}'.trim(),
      if (attrs['hearing_impaired'] == true) 'SDH',
    ].where((x) => x.isNotEmpty).join(' ');
    final fileName = '${first['file_name'] ?? ''}'.toLowerCase();
    final fmt = fileName.endsWith('.vtt') ? 'vtt' : (fileName.endsWith('.ass') || fileName.endsWith('.ssa') ? 'ass' : 'srt');
    out.add(_track(
      'osrest-$fileId',
      'OpenSubtitles API',
      '${attrs['language'] ?? 'en'}',
      'osrest:$fileId',
      release: rel,
      format: fmt,
    ));
  }
  return out;
}

Future<List<SubtitleTrack>> _openSubtitlesRest(_Query q) async {
  final key = AppSettings.openSubtitlesApiKey.value.trim();
  if (key.isEmpty) return const [];
  final details = await q.details;
  final rawImdb = details?.imdb ?? q.imdbId ?? '';
  final digits = rawImdb.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.isEmpty && q.id <= 0) return const [];
  final uri = Uri.parse('https://api.opensubtitles.com/api/v1/subtitles').replace(queryParameters: {
    if (digits.isNotEmpty) 'imdb_id': digits else 'tmdb_id': '${q.id}',
    if (q.isTv && q.season != null) 'season_number': '${q.season}',
    if (q.isTv && q.episode != null) 'episode_number': '${q.episode}',
    'type': q.isTv ? 'episode' : 'movie',
  });
  return parseOpenSubtitlesRestResponse(
    await _json(uri.toString(), headers: {'Api-Key': key, 'User-Agent': 'VyseTV v1.1.2'}, seconds: 8),
  );
}

/// SubDL API v1, activated when the user supplies a SubDL API key.
@visibleForTesting
List<SubtitleTrack> parseSubdlResponse(dynamic data, {int? episode}) {
  if (data is! Map || data['status'] == false || data['subtitles'] is! List) return const [];
  final out = <SubtitleTrack>[];
  for (final (i, item) in (data['subtitles'] as List).whereType<Map>().indexed) {
    final rawUrl = '${item['url'] ?? ''}'.trim();
    if (rawUrl.isEmpty) continue;
    final url = rawUrl.startsWith('http') ? rawUrl : 'https://dl.subdl.com${rawUrl.startsWith('/') ? rawUrl : '/$rawUrl'}';
    final rel = [
      '${item['release_name'] ?? item['name'] ?? ''}'.trim(),
      if (item['hi'] == true) 'SDH',
    ].where((x) => x.isNotEmpty).join(' ');
    out.add(_track(
      'subdl-${i + 1}',
      'SubDL',
      '${item['lang'] ?? item['language'] ?? 'en'}',
      episode == null ? url : '$url#ep=$episode',
      release: rel,
      format: 'srt',
    ));
  }
  return out;
}

Future<List<SubtitleTrack>> _subdl(_Query q) async {
  final key = AppSettings.subdlApiKey.value.trim();
  if (key.isEmpty || q.id <= 0) return const [];
  final uri = Uri.parse('https://api.subdl.com/api/v1/subtitles').replace(queryParameters: {
    'api_key': key,
    'tmdb_id': '${q.id}',
    'type': q.isTv ? 'tv' : 'movie',
    if (q.isTv && q.season != null) 'season_number': '${q.season}',
    if (q.isTv && q.episode != null) 'episode_number': '${q.episode}',
    'subs_per_page': '30',
  });
  return parseSubdlResponse(await _json(uri.toString(), seconds: 8), episode: q.episode);
}

/// YIFYSubtitles (yifysubtitles.ch) keyless HTML lookup for films by IMDb id.
@visibleForTesting
List<SubtitleTrack> parseYifySubtitlesHtml(String html) {
  final out = <SubtitleTrack>[];
  final rowRe = RegExp(
    r'<tr[^>]*data-id="(\d+)"[^>]*>[\s\S]*?<span class="sub-lang">([^<]+)</span>[\s\S]*?<a[^>]+href="(/subtitles/([^"]+))"[^>]*>([\s\S]*?)</a>',
    caseSensitive: false,
  );
  for (final m in rowRe.allMatches(html)) {
    final id = m[1]!;
    final lang = m[2]!.trim();
    final slug = m[4]!.trim();
    if (slug.isEmpty) continue;
    final rawDesc = m[5]!.replaceAll(RegExp(r'<[^>]+>'), ' ').replaceAll(RegExp(r'\s+'), ' ').replaceFirst(RegExp(r'^subtitle\s*', caseSensitive: false), '').trim();
    out.add(_track(
      'yify-$id',
      'YIFYSubtitles',
      lang,
      'https://yifysubtitles.ch/subtitle/$slug.zip',
      release: rawDesc,
      format: 'srt',
    ));
  }
  return out;
}

Future<List<SubtitleTrack>> _yifySubtitles(_Query q) async {
  final imdb = (await q.details)?.imdb ?? '';
  if (imdb.isEmpty) return const [];
  final clean = imdb.startsWith('tt') ? imdb : 'tt$imdb';
  final html = await _html('https://yifysubtitles.ch/movie-imdb/$clean', seconds: 8);
  if (html == null || html.isEmpty) return const [];
  return parseYifySubtitlesHtml(html);
}

Future<List<SubtitleTrack>> _movy(_Query q) async {
  final url = 'https://subtitles.vidy.st/search?id=${q.id}${q.isEpisode ? '&season=${q.season}&episode=${q.episode}' : ''}';
  final list = await _json(url) as List;
  return [
    for (final (i, item) in list.cast<Map>().indexed)
      if (item['url'] is String)
        _track('movy-${item['id'] ?? i}', 'Movy', (item['language'] ?? item['display'] ?? 'en') as String, item['url'] as String,
            release: (item['release'] ?? item['fileName'] ?? '') as String, format: '${item['format'] ?? 'srt'}'),
  ];
}

/// CineSrc's subtitle search (subs.bright67.online), by TMDB id: SubRip, WebVTT and SubStation
/// files (it serves OpenSubtitles' among others, converted on request).
Future<List<SubtitleTrack>> _cineSrc(_Query q) async {
  final url = 'https://subs.bright67.online/search?id=${q.id}${q.isEpisode ? '&season=${q.season}&episode=${q.episode}' : ''}';
  final list = await _json(url, headers: const {'Referer': 'https://cinesrc.st/'}, seconds: 5);
  if (list is! List) return const [];
  return [
    for (final (i, item) in list.whereType<Map>().indexed)
      if ((item['url'] ?? item['r2Url']) is String)
        if (const {'', 'srt', 'vtt', 'ass', 'ssa'}.contains('${item['format'] ?? ''}'.toLowerCase()))
          () {
            final file = (item['url'] ?? item['r2Url']) as String;
            final said = '${item['format'] ?? ''}'.toLowerCase();
            final format = said == 'ssa' ? 'ass' : (said.isNotEmpty ? said : (file.toLowerCase().contains('.vtt') ? 'vtt' : 'srt'));
            // (the release it was made for; SDH and machine-translated said in it, as the menu reads them)
            final release = [
              '${item['release'] ?? item['fileName'] ?? item['media'] ?? ''}'.trim(),
              if (item['isHearingImpaired'] == true) 'SDH',
              if (item['isMachineTranslated'] == true) '(machine translated)',
            ].where((x) => x.isNotEmpty).join(' ');
            return _track('cinesrc-${item['id'] ?? i + 1}', 'CineSrc', (item['language'] ?? item['display'] ?? 'en') as String, file,
                release: release, format: format);
          }(),
  ];
}

Future<List<SubtitleTrack>> _cinejoy(_Query q) async {
  final uri = Uri.parse('https://subs.wing.st/subtitles').replace(queryParameters: {
    'type': q.isTv ? 'tv' : 'movie',
    'tmdb': '${q.id}',
    if (q.isTv && q.season != null) 'season': '${q.season}',
    if (q.isTv && q.episode != null) 'episode': '${q.episode}',
  });
  final data = await _json(uri.toString(), headers: {'Origin': 'https://cinejoy.pk', 'Referer': 'https://cinejoy.pk/watch'});
  final list = data is List ? data : ((data as Map)['subtitles'] as List? ?? const []);
  return [
    for (final (i, item) in list.cast<Map>().indexed)
      if (item['url'] is String)
        _track('cinejoy-${i + 1}', 'Cinejoy', (item['language'] ?? 'en') as String, item['url'] as String,
            release: (item['display'] ?? item['name'] ?? '') as String, format: '${item['type'] ?? 'srt'}'),
  ];
}

// ──────────────────── LokLok ────────────────────

const _loklokSubApi = 'https://ga-mobile-api.loklok.tv/cms/app';
const _loklokSubUa = 'Dalvik/2.1.0 (Linux; U; Android 12)';
const _loklokSubProfiles = [
  ('android_tem5', '37'),
  ('android_tem4', '37'),
  ('android_tem5', '36'),
  ('android_tem4', '36'),
];

/// Extracts the release filename embedded in a LokLok subtitle URL
/// (e.g. `1631936906936_Inception.2010.1080p.BluRay...-English-SRT.srt`).
/// Falls back to [fallback] when the URL carries no descriptive filename.
String loklokReleaseName(String subUrl, String fallback) {
  final raw = Uri.tryParse(subUrl)?.pathSegments.where((p) => p.isNotEmpty).lastOrNull ?? '';
  if (raw.isEmpty) return fallback;
  var name = Uri.decodeComponent(raw)
      .replaceFirst(RegExp(r'^\d{10,}_'), '')
      .replaceFirst(RegExp(r'\.(srt|vtt|ass|ssa)$', caseSensitive: false), '')
      .trim();
  if (name.length < 4) return fallback;
  return name;
}

String _loklokSubNorm(String s) {
  final stripped = s.replaceAll(RegExp(r'\b(season|series|part)\s*\d+\b.*$', caseSensitive: false), '');
  return _norm(stripped.isNotEmpty ? stripped : s);
}

Future<Map<String, dynamic>?> _loklokSubCall(String path, {String method = 'GET', String? body}) async {
  for (final profile in _loklokSubProfiles) {
    final hdrs = <String, String>{
      'Accept': 'application/json',
      'lang': 'en',
      'clienttype': profile.$1,
      'versioncode': profile.$2,
      'deviceid': '60A3305FDAAC489AAF4C7DD33B1483B4',
      'X-Forwarded-For': '120.28.0.1',
      'X-Real-IP': '120.28.0.1',
      'clientip': '120.28.0.1',
      'User-Agent': _loklokSubUa,
      if (body != null) 'Content-Type': 'application/json; charset=utf-8',
    };
    try {
      final uri = Uri.parse('$_loklokSubApi$path');
      final res = method == 'POST'
          ? await netClient.post(uri, headers: hdrs, body: body).timeout(const Duration(seconds: 7))
          : await netClient.get(uri, headers: hdrs).timeout(const Duration(seconds: 7));
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final trimmed = res.body.trimLeft();
      if (trimmed.isEmpty || trimmed.startsWith('<')) return null;
      final decoded = json.decode(trimmed);
      if (decoded is! Map<String, dynamic>) return null;
      final code = '${decoded['code'] ?? ''}';
      if (code == 'A0001' || code == 'A0800') continue;
      return decoded;
    } catch (_) {
      return null;
    }
  }
  return null;
}

/// Parses a LokLok `subtitlingList` array into [SubtitleTrack] entries with release names.
@visibleForTesting
List<SubtitleTrack> parseLoklokSubtitles(List<dynamic> rawSubs, {String idPrefix = 'loklok'}) {
  final out = <SubtitleTrack>[];
  for (final (i, s) in rawSubs.indexed) {
    if (s is! Map) continue;
    final subUrl = '${s['subtitlingUrl'] ?? ''}'.trim();
    if (!subUrl.startsWith('http')) continue;
    final langName = '${s['language'] ?? 'Unknown'}'.trim();
    final abbr = '${s['languageAbbr'] ?? ''}'.trim().split('_').first;
    final fmt = subUrl.toLowerCase().contains('.vtt') ? 'vtt' : 'srt';
    out.add(_track(
      '$idPrefix-${i + 1}',
      'LokLok',
      abbr.isNotEmpty ? abbr : langName,
      subUrl,
      release: loklokReleaseName(subUrl, langName),
      format: fmt,
      headers: const {'User-Agent': _loklokSubUa},
    ));
  }
  return out;
}

Future<List<SubtitleTrack>> _loklok(_Query q) async {
  final det = await q.details;
  final searchTitle = (det?.title.isNotEmpty ?? false)
      ? det!.title
      : (q.titles.isNotEmpty ? q.titles.first : '');
  if (searchTitle.isEmpty) return const [];
  final wantYear = int.tryParse(det?.year ?? '');

  final searchRes = await _loklokSubCall(
    '/search/v1/searchWithKeyWord',
    method: 'POST',
    body: json.encode({'searchKeyWord': searchTitle, 'size': 12, 'sort': '', 'searchType': '', 'page': 0}),
  );
  final rawList = (searchRes?['data'] as Map?)?['searchResults'];
  if (rawList is! List || rawList.isEmpty) return const [];

  final targets = <String>{
    _norm(searchTitle),
    for (final t in q.titles) _norm(t),
  }..remove('');
  if (targets.isEmpty) return const [];

  Map<String, dynamic>? best;
  var bestScore = -1;
  for (final raw in rawList) {
    if (raw is! Map) continue;
    final name = '${raw['name'] ?? raw['title'] ?? ''}'.trim();
    if (name.isEmpty) continue;
    final full = _norm(name);
    final base = _loklokSubNorm(name);
    var score = 0;
    if (targets.contains(full)) {
      score += 120;
    } else if (targets.contains(base)) {
      score += 95;
    } else if (q.isEpisode && targets.any((t) => t.length >= 4 && full.startsWith(t))) {
      score += 55;
    } else {
      continue;
    }
    final cat = '${raw['category'] ?? raw['domainType'] ?? ''}';
    if (q.isEpisode) {
      if (cat == '1') score += 30;
      if (RegExp('\\bseason\\s*${q.season}\\b', caseSensitive: false).hasMatch(name)) score += 45;
    } else {
      if (cat == '0') score += 30;
      final yr = int.tryParse('${raw['releaseTime'] ?? raw['year'] ?? ''}'.split('-').first);
      if (wantYear != null && yr != null) {
        score += (yr - wantYear).abs() <= 1 ? 25 : -15;
      }
    }
    if (score > bestScore) {
      bestScore = score;
      best = Map<String, dynamic>.from(raw);
    }
  }
  if (best == null || bestScore < 50) return const [];

  var contentId = '${best['id'] ?? ''}'.trim();
  if (contentId.isEmpty) return const [];
  var category = '${best['category'] ?? best['domainType'] ?? (q.isEpisode ? '1' : '0')}';

  Future<(Map<String, dynamic>?, String)> loadDetail(String id, String cat) async {
    final d = await _loklokSubCall('/movieDrama/get?id=$id&category=$cat');
    if (d == null || d['data'] is! Map || '${d['code'] ?? ''}' == 'B0300') {
      final alt = cat == '0' ? '1' : '0';
      final retry = await _loklokSubCall('/movieDrama/get?id=$id&category=$alt');
      if (retry != null && retry['data'] is Map && '${retry['code'] ?? ''}' == '00000') {
        return (Map<String, dynamic>.from(retry['data'] as Map), alt);
      }
      return (null, cat);
    }
    return (Map<String, dynamic>.from(d['data'] as Map), cat);
  }

  var (detail, resolvedCat) = await loadDetail(contentId, category);
  if (detail == null) return const [];
  category = resolvedCat;

  if (q.isEpisode && q.season != null) {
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
      final next = await loadDetail(contentId, '${matchRef['category'] ?? category}');
      if (next.$1 == null) return const [];
      detail = next.$1!;
    }
  }

  final rawEp = detail['episodeVo'];
  final episodes = rawEp is List ? rawEp.whereType<Map>().toList() : (rawEp is Map ? [rawEp] : const <Map>[]);
  if (episodes.isEmpty) return const [];
  Map? picked;
  if (!q.isEpisode) {
    picked = episodes.first;
  } else {
    picked = episodes.where((e) => int.tryParse('${e['seriesNo'] ?? ''}') == q.episode).firstOrNull;
    if (picked == null && q.episode! >= 1 && q.episode! <= episodes.length) picked = episodes[q.episode! - 1];
  }
  final rawSubs = picked?['subtitlingList'];
  if (rawSubs is! List || rawSubs.isEmpty) return const [];
  return parseLoklokSubtitles(rawSubs, idPrefix: 'loklok-$contentId-${picked?['id'] ?? 0}');
}

// ──────────────────── The Subtitle DB ────────────────────

const _tsdb = 'https://api.thesubtitledb.org';

/// The Subtitle DB (thesubtitledb.org): an index of the other sites' files, and its own made by
/// AI where there are none. An anime episode is asked for by AniList's numbers, and by TMDB's
/// when it has none under those.
Future<List<SubtitleTrack>> _subtitleDb(_Query q, ({int id, int episode})? anime) async {
  if (q.isTv && !q.isEpisode) return const []; // (a whole show's files, thousands)
  if (anime != null) {
    final l = await _subtitleDbAnime(anime).catchError((Object _) => <SubtitleTrack>[]);
    if (l.isNotEmpty) return l;
  }
  final path = q.isEpisode ? 'tv/${q.id}/season/${q.season}/episode/${q.episode}' : 'movie/${q.id}';
  return _subtitleDbList('/v1/by-tmdb/$path');
}

Future<List<SubtitleTrack>> _subtitleDbAnime(({int id, int episode}) a) async {
  final l = await _subtitleDbList('/v1/by-anilist/${a.id}/episode/${a.episode}');
  // (a film has no episodes there, and says so)
  return l.isNotEmpty || a.episode != 1 ? l : _subtitleDbList('/v1/by-anilist/${a.id}', film: true);
}

/// Everything it lists at [path]. It answers a hundred at a time, by language, so the person's
/// own language is asked for by itself too. [film]: only when what is there is a film.
Future<List<SubtitleTrack>> _subtitleDbList(String path, {bool film = false}) async {
  const size = 100, pages = 10, perLanguage = 30;
  Future<Map<String, dynamic>?> ask(String more) async {
    try {
      return await _json('$_tsdb$path?format=srt,ass,ssa,vtt&limit=$size$more', seconds: 5) as Map<String, dynamic>;
    } catch (_) {
      return null; // (404: it has nothing for this)
    }
  }

  List<Map> items(Map<String, dynamic>? d) => [...?((d?['subtitles'] as Map?)?['items'] as List?)?.whereType<Map>()];

  final mine = switch (preferredLang().split('-').first) {
    'pt' => 'pt,pt-BR',
    'es' => 'es,es-419',
    'zh' => 'zh,zh-TW',
    final l => l,
  };
  final (own, first) = await (film ? Future.value(null) : ask('&lang=$mine'), ask('')).wait;
  if (first == null && own == null) return const [];
  if (film && (first?['title'] as Map?)?['media_type'] != 'movie') return const [];
  final total = ((first?['subtitles'] as Map?)?['total'] as num?)?.toInt() ?? 0;
  final rest = await Future.wait([
    if (film && total > size) ask('&lang=$mine'),
    for (var at = size; at < total && at < size * pages; at += size) ask('&offset=$at'),
  ]);
  final byId = <String, Map>{
    for (final d in [own, first, ...rest])
      for (final x in items(d))
        if (x['download_url'] is String) x['download_url'] as String: x,
  };
  final all = subtitleDbFitting(byId.values.toList());

  // of a language: people's before AI's, then those with about as many lines as the others
  // (most lines of all is usually an anime's signs and songs)
  final byLang = <String, List<Map>>{};
  for (final x in all) {
    (byLang['${x['language']}'] ??= []).add(x);
  }
  final out = <SubtitleTrack>[];
  for (final MapEntry(key: lang, value: l) in byLang.entries) {
    final usual = _median([for (final x in l) (x['cues'] as num?) ?? 0]);
    num off(Map x) => (((x['cues'] as num?) ?? 0) - usual).abs();
    l.sort((a, b) {
      if ((a['ai'] == null) != (b['ai'] == null)) return a['ai'] == null ? -1 : 1;
      return off(a).compareTo(off(b));
    });
    final isMine = _normLang(lang).code.split('-').first == preferredLang().split('-').first;
    for (final x in l.take(isMine ? size : perLanguage)) {
      final name = '${x['release_name'] ?? ''}'.trim();
      final format = '${x['format'] ?? 'srt'}'.toLowerCase();
      out.add(_track(
        'tsdb-${x['id']}',
        'SubtitleDB',
        lang,
        x['download_url'] as String,
        release: [
          if (name.isNotEmpty) name,
          if (x['hearing_impaired'] == true && !RegExp(r'\b(sdh|hi|cc)\b', caseSensitive: false).hasMatch(name)) 'SDH',
          if (x['ai'] == 'translated') '(machine translated)' else if (x['ai'] != null) '(AI transcribed)',
        ].join(' '),
        format: format == 'ssa' ? 'ass' : format,
      ));
    }
  }
  return out;
}

num _median(List<num> l) => l.isEmpty ? 0 : (l..sort())[l.length ~/ 2];

/// [items] (as The Subtitle DB lists them) without the ones that run far longer or shorter than
/// the rest: another title's file listed here by mistake, half of a film, an extra. Fewer than
/// five say too little about how long the video is, so all of them stay.
List<Map> subtitleDbFitting(List<Map> items) {
  num length(Map x) => (x['duration_s'] as num?) ?? 0;
  final known = [for (final x in items) if (length(x) > 0) length(x)];
  if (known.length < 5) return items;
  final usual = _median(known);
  return [for (final x in items) if (length(x) == 0 || (length(x) > usual * 0.6 && length(x) < usual * 1.4)) x];
}

/// A file of The Subtitle DB's. Without a key each person has their own downloads an hour; the
/// app's key, whose day's downloads everyone shares, is for when those are used up. The key goes
/// to that address alone, never on to where the file is.
Future<List<int>> _subtitleDbFile(Uri url) async {
  Future<http.Response> ask([String? key]) async {
    final rq = http.Request('GET', url)
      ..followRedirects = false
      ..headers.addAll({'User-Agent': _ua, 'Authorization': ?(key == null ? null : 'Bearer $key')});
    return http.Response.fromStream(await netClient.send(rq).timeout(const Duration(seconds: 10))).timeout(const Duration(seconds: 10));
  }

  var r = await ask();
  if (r.statusCode == 429 && secrets.subtitleDbKey.isNotEmpty) r = await ask(secrets.subtitleDbKey);
  final to = r.headers['location'];
  if (to != null && r.statusCode >= 300 && r.statusCode < 400) return _get(url.resolve(to).toString());
  if (r.statusCode != 200) throw http.ClientException('HTTP ${r.statusCode}', url);
  return r.bodyBytes;
}

/// A subtitle file that came with a stream (anime sources), its language read from [rawLang]
/// ("English", "en", "Portuguese - Brazil"…).
SubtitleTrack subtitleTrack(String id, String provider, String rawLang, String url, {String release = '', String format = 'srt', Map<String, String> headers = const {}}) =>
    _track(id, provider, rawLang, url, release: release, format: format, headers: headers);

/// What the id of a subtitle file that came with the link playing starts with (a film source's
/// own captions, [streamSubtitle]): the player lists them first, and only while that link plays.
const _streamId = 'stream-';

/// A film source's own subtitle file for one of its links (a Cinejoy server's captions), asked
/// with [headers]. [rawLang] as the source gives it; when it says nothing ("und"), the language
/// is read from the file's name ("albanian.vtt").
SubtitleTrack streamSubtitle(
  int n,
  String provider,
  String rawLang,
  String url, {
  String format = 'vtt',
  String release = '',
  Map<String, String> headers = const {},
}) {
  var lang = rawLang.trim();
  if (lang.isEmpty || lang.toLowerCase() == 'und') {
    final name = Uri.tryParse(url)?.pathSegments.where((p) => p.isNotEmpty).lastOrNull ?? '';
    lang = name.contains('.') ? name.substring(0, name.lastIndexOf('.')) : name;
  }
  return _track('$_streamId$n', provider, lang, url, release: release, format: format, headers: headers);
}

/// It came with the link playing ([streamSubtitle]).
bool fromStream(SubtitleTrack t) => t.id.startsWith(_streamId);

SubtitleTrack _track(String id, String provider, String rawLang, String url, {String release = '', String format = 'srt', bool translated = false, Map<String, String> headers = const {}}) {
  final l = _normLang(rawLang);
  return SubtitleTrack(
    id: id,
    provider: provider,
    lang: l.code,
    language: l.name,
    release: release.trim(),
    url: url,
    format: format.toLowerCase(),
    translated: translated,
    headers: headers,
  );
}

// ──────────────────── SubtitleCat ────────────────────

const _catBase = 'https://www.subtitlecat.com';
const _stop = {'the', 'a', 'an', 'of', 'in', 'on', 'at', 'to', 'for', 'and', 'or'};

String _norm(String s) => s
    .toLowerCase()
    .replaceAll(RegExp("['’`]"), '')
    .replaceAll(RegExp(r'[^a-z0-9À-ɏЀ-ӿ一-鿿]+'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

bool _matchesTitle(String candidate, String title) {
  final c = _norm(candidate), t = _norm(title);
  if (c.isEmpty || t.isEmpty) return false;
  if (c.contains(t)) return true;
  final words = t.split(' ').where((w) => w.length > 1 && !_stop.contains(w)).toList();
  if (words.isEmpty) return c.split(' ').contains(t);
  final cw = c.split(' ').toSet();
  return words.every((w) => cw.contains(w) || c.contains(w));
}

bool _matchesEpisode(String candidate, int season, int episode) {
  final text = candidate.replaceAll(RegExp('%[0-9A-Fa-f]{2}'), ' ');
  RegExpMatch? m(String p) => RegExp(p, caseSensitive: false).firstMatch(text);
  final b = r'(?:^|[\s._\-\[(])', a = r'(?:$|[\s._\-\])])';
  if (m('${b}s0*(\\d{1,2})[\\s._-]*e(?:p|pisode)?0*(\\d{1,4})$a') case final x?) {
    return int.parse(x[1]!) == season && int.parse(x[2]!) == episode;
  }
  if (m('${b}0*(\\d{1,2})x0*(\\d{1,4})$a') case final x?) return int.parse(x[1]!) == season && int.parse(x[2]!) == episode;
  if (m(r'\bseason[\s._-]*0*(\d{1,2})[\s._-]*episode[\s._-]*0*(\d{1,4})\b') case final x?) {
    return int.parse(x[1]!) == season && int.parse(x[2]!) == episode;
  }
  final s = m(r'\b(?:season[\s._-]*0*(\d{1,2})|s0*(\d{1,2}))\b');
  if ((s == null ? 1 : int.parse(s[1] ?? s[2]!)) != season) return false;
  for (final p in [r'\bepisode[\s._-]*0*(\d{1,4})\b', '${b}ep\\.?[\\s._-]*0*(\\d{1,4})$a', '${b}e0*(\\d{1,4})$a']) {
    if (m(p) case final x?) return int.parse(x[1]!) == episode;
  }
  return false;
}

bool _matchesLooseEpisode(String candidate, int episode) {
  final text = Uri.decodeFull(candidate).replaceAll(RegExp(r'\.(?:srt|vtt|ass|ssa|sub|zip)$', caseSensitive: false), '');
  if (RegExp(r'\b(?:s\d{1,2}[\s._-]*e(?:p)?|episode[\s._-]*|ep?\.?[\s._-]*)0*' '$episode' r'\b', caseSensitive: false).hasMatch(text)) {
    return true;
  }
  for (final m in RegExp(r'(?:^|[\s._\-\[(])0*(\d{1,4})(?:$|[\s._\-\])\[])').allMatches(text)) {
    final n = int.tryParse(m[1]!);
    if (n == episode) return true;
  }
  return false;
}

bool _mentionsOtherEpisode(String candidate, int episode) {
  final text = Uri.decodeFull(candidate).replaceAll(RegExp(r'\.(?:srt|vtt|ass|ssa|sub|zip)$', caseSensitive: false), '');
  final explicit = RegExp(r'(?:s\d{1,2}[\s._-]*e|episode[\s._-]*|ep\.?[\s._-]*|\s-\s*)0*(\d{1,4})(?:\b|$)', caseSensitive: false).allMatches(text).toList();
  if (explicit.isEmpty) return false;
  return explicit.every((m) => int.tryParse(m[1]!) != episode);
}

String _encPath(String p) => p.split('/').map((s) {
  if (s.isEmpty) return '';
  try {
    return Uri.encodeComponent(Uri.decodeComponent(s));
  } catch (_) {
    return Uri.encodeComponent(s);
  }
}).join('/');

Future<String?> _html(String url, {int seconds = 7}) async {
  try {
    final r = await netClient.get(Uri.parse(url), headers: {'User-Agent': _ua, 'Accept': 'text/html,*/*;q=0.8'}).timeout(Duration(seconds: seconds));
    return r.statusCode == 200 ? r.body : null;
  } catch (_) {
    return null;
  }
}

Future<List<SubtitleTrack>> _subtitleCat(_Query q) async {
  final d = await q.details;
  final baseTitles = <String>{
    if ((d?.title ?? '').trim().isNotEmpty) d!.title.replaceAll(RegExp(r'\s+'), ' ').trim(),
    for (final t in q.titles) t.replaceAll(RegExp(r'\s+'), ' ').trim(),
  }.where((t) => t.isNotEmpty).take(3).toList();
  if (baseTitles.isEmpty) return [];
  final queries = <String>[
    for (final title in baseTitles) ...[
      if (q.isEpisode) ...[
        title,
        '$title S${'${q.season}'.padLeft(2, '0')}E${'${q.episode}'.padLeft(2, '0')}',
        '$title Episode ${q.episode}',
      ] else ...[
        if ((d?.year ?? '').isNotEmpty && title == baseTitles.first) '$title ${d!.year}',
        title,
      ],
    ],
  ];

  final hits = <({String rel, String title})>[];
  final seen = <String>{};
  final hitRe = RegExp(r'<a\s+href="(subs/\d+/[^"]+\.html)"[^>]*>([^<]*)</a>', caseSensitive: false);
  for (final query in queries) {
    final html = await _html('$_catBase/index.php?search=${Uri.encodeComponent(query)}&show=1000');
    for (final h in hitRe.allMatches(html ?? '')) {
      final rel = h[1]!, name = h[2]!.trim();
      if (seen.contains(rel)) continue;
      String label;
      try {
        label = '$name ${Uri.decodeComponent(rel)}';
      } catch (_) {
        label = '$name $rel';
      }
      if (!baseTitles.any((title) => _matchesTitle(label, title))) continue;
      if (q.isEpisode) {
        if (!_matchesEpisode(label, q.season!, q.episode!)) continue;
      } else if (!q.isTv && RegExp(r'\b(?:s\d{1,2}e\d{1,3}|episode\s+\d{1,3})\b', caseSensitive: false).hasMatch(label)) {
        continue;
      }
      seen.add(rel);
      hits.add((rel: rel, title: name));
      if (hits.length >= 5) break;
    }
    if (hits.length >= 3) break;
  }
  if (hits.isEmpty) return [];

  final pages = await Future.wait(hits.map((h) => _html('$_catBase/${_encPath(h.rel)}', seconds: 6)));
  final dlRe = RegExp(r'<a\s+id="download_([A-Za-z0-9-]+)"[^>]*href="(/subs/\d+/[^"]+\.srt)"', caseSensitive: false);
  final trFolderRe = RegExp(r"translate_from_server_folder\(\s*'([^']+)'\s*,\s*'([^']+)'\s*,\s*'([^']+)'\s*\)", caseSensitive: false);
  final trServerRe = RegExp(r"translate_from_server\(\s*'([^']+)'\s*,\s*'([^']+)'\s*\)", caseSensitive: false);

  final out = <SubtitleTrack>[];
  final urls = <String>{};
  final have = <String>{};
  // Real files first.
  for (final (i, html) in pages.indexed) {
    for (final m in dlRe.allMatches(html ?? '')) {
      final url = '$_catBase${_encPath(m[2]!)}';
      if (!urls.add(url)) continue;
      final t = _track('subcat-${out.length + 1}', 'SubtitleCat', m[1]!, url, release: hits[i].title);
      have.add(t.lang);
      out.add(t);
    }
  }
  // Then machine translations, only for languages no real file covers.
  for (final (i, html) in pages.indexed) {
    if (html == null) continue;
    String? orig;
    final codes = <String>[];
    for (final m in trFolderRe.allMatches(html)) {
      final folder = m[3]!.endsWith('/') ? m[3]! : '${m[3]}/';
      orig ??= '$_catBase${_encPath('$folder${m[2]}')}';
      codes.add(m[1]!);
    }
    if (orig == null) {
      for (final m in trServerRe.allMatches(html)) {
        orig ??= '$_catBase${_encPath(m[2]!.startsWith('/') ? m[2]! : '/${m[2]}')}';
        codes.add(m[1]!);
      }
    }
    if (orig == null || codes.isEmpty) continue;
    for (final raw in codes) {
      if (!_langMap.containsKey(raw.toLowerCase().trim())) continue;
      final t = _track('subcat-${out.length + 1}', 'SubtitleCat', raw, '$orig#tl=${Uri.encodeComponent(raw)}', release: hits[i].title, translated: true);
      if (!have.add(t.lang) || !urls.add(t.url)) continue;
      out.add(t);
    }
    break;
  }
  return out;
}

// ──────────────────── Anime-native providers (Kitsunekko & Jimaku) ────────────────────

final Map<String, Future<List<({String dirUrl, String title})>>> _kitsunekkoRoots = {};

Future<List<({String dirUrl, String title})>> _kitsunekkoDirs(String root) => _kitsunekkoRoots[root] ??= () async {
      final html = await _html('https://kitsunekko.net/dirlist.php?dir=${Uri.encodeComponent('subtitles/$root/')}', seconds: 10);
      if (html == null || html.isEmpty) return <({String dirUrl, String title})>[];
      final re = RegExp(r'href="(/dirlist\.php\?dir=subtitles%2F[^"]+)"[^>]*>([\s\S]*?)</a>', caseSensitive: false);
      final out = <({String dirUrl, String title})>[];
      for (final m in re.allMatches(html)) {
        final href = m[1]!;
        final text = m[2]!.replaceAll(RegExp(r'<[^>]+>'), '').trim();
        if (text.isEmpty || text == '..' || text.toLowerCase().contains('parent')) continue;
        out.add((dirUrl: 'https://kitsunekko.net$href', title: text));
      }
      return out;
    }();

/// Parses direct `.srt`/`.ass`/`.ssa`/`.vtt`/`.zip` links inside a Kitsunekko series directory.
@visibleForTesting
List<SubtitleTrack> parseKitsunekkoFolderHtml(String html, String lang, {int? episode}) {
  final out = <SubtitleTrack>[];
  final re = RegExp(r'href="([^"]+\.(?:srt|ass|ssa|vtt|zip))"', caseSensitive: false);
  for (final m in re.allMatches(html)) {
    final raw = m[1]!;
    final lower = raw.toLowerCase();
    final isZip = lower.endsWith('.zip');
    final fileName = Uri.decodeFull(raw.split('/').last);
    if (episode != null && !isZip && _mentionsOtherEpisode(fileName, episode) && !_matchesLooseEpisode(fileName, episode)) {
      continue;
    }
    final resolved = Uri.parse('https://kitsunekko.net/').resolve(raw.startsWith('/') ? raw.substring(1) : raw).toString();
    final url = (isZip && episode != null) ? '$resolved#ep=$episode' : resolved;
    final fmt = lower.endsWith('.vtt') ? 'vtt' : ((lower.endsWith('.ass') || lower.endsWith('.ssa')) ? 'ass' : 'srt');
    out.add(_track(
      'kk-$lang-${out.length + 1}',
      'Kitsunekko',
      lang,
      url,
      release: fileName,
      format: fmt,
    ));
  }
  return out;
}

Future<List<SubtitleTrack>> _kitsunekko(_Query q) async {
  final d = await q.details;
  final titles = <String>{
    ...q.titles,
    if ((d?.title ?? '').trim().isNotEmpty) d!.title.trim(),
  }.where((t) => t.isNotEmpty).toList();
  if (titles.isEmpty) return const [];

  final out = <SubtitleTrack>[];
  for (final root in const ['english', 'japanese']) {
    final dirs = await _kitsunekkoDirs(root);
    ({String dirUrl, String title})? best;
    for (final dir in dirs) {
      if (titles.any((t) => _matchesTitle(dir.title, t))) {
        best = dir;
        break;
      }
    }
    if (best == null) continue;
    final html = await _html(best.dirUrl, seconds: 8);
    if (html == null || html.isEmpty) continue;
    final lang = root == 'japanese' ? 'ja' : 'en';
    final parsed = parseKitsunekkoFolderHtml(html, lang, episode: q.episode);
    out.addAll(parsed.take(25));
  }
  return out;
}

/// Parses Jimaku `/api/entries/{id}/files` JSON payload cleanly.
@visibleForTesting
List<SubtitleTrack> parseJimakuFiles(dynamic data, {int? episode}) {
  if (data is! List) return const [];
  final out = <SubtitleTrack>[];
  for (final (i, item) in data.whereType<Map>().indexed) {
    final url = '${item['url'] ?? ''}'.trim();
    if (url.isEmpty) continue;
    final name = '${item['name'] ?? ''}'.trim();
    final lower = name.toLowerCase();
    if (!(lower.endsWith('.srt') || lower.endsWith('.ass') || lower.endsWith('.ssa') || lower.endsWith('.vtt'))) continue;
    if (episode != null && name.isNotEmpty && _mentionsOtherEpisode(name, episode) && !_matchesLooseEpisode(name, episode)) {
      continue;
    }
    final fmt = lower.endsWith('.vtt') ? 'vtt' : ((lower.endsWith('.ass') || lower.endsWith('.ssa')) ? 'ass' : 'srt');
    out.add(_track(
      'jimaku-${i + 1}',
      'Jimaku',
      'ja',
      url,
      release: name,
      format: fmt,
    ));
  }
  return out;
}

Future<List<SubtitleTrack>> _jimaku(_Query q) async {
  final key = AppSettings.jimakuApiKey.value.trim();
  if (key.isEmpty) return const [];
  final headers = {'Authorization': key, 'Accept': 'application/json'};
  List<dynamic> entries = const [];
  if (q.anilistId != null) {
    final raw = await _json('https://jimaku.cc/api/entries/search?anilist_id=${q.anilistId}', headers: headers, seconds: 7);
    if (raw is List) entries = raw;
  }
  if (entries.isEmpty && q.titles.isNotEmpty) {
    final raw = await _json('https://jimaku.cc/api/entries/search?query=${Uri.encodeComponent(q.titles.first)}', headers: headers, seconds: 7);
    if (raw is List) entries = raw;
  }
  final first = entries.whereType<Map>().firstOrNull;
  final entryId = first?['id'];
  if (entryId == null) return const [];
  dynamic files;
  if (q.episode != null) {
    try {
      files = await _json('https://jimaku.cc/api/entries/$entryId/files?episode=${q.episode}', headers: headers, seconds: 7);
    } catch (_) {}
  }
  if (files is! List || files.isEmpty) {
    files = await _json('https://jimaku.cc/api/entries/$entryId/files', headers: headers, seconds: 7);
  }
  return parseJimakuFiles(files, episode: q.episode);
}

// ──────────────────── On-demand translation ────────────────────

final _translated = <String, Future<String>>{};

/// Optional hook wired by `main.dart` to `AiTranslationService.translateBatch` (Seanime Phase 2).
Future<List<String>> Function(List<String> lines, String targetCode)? aiSubtitleTranslator;

Future<String> _translateSrt(String srt, String target) => _translated['${srt.hashCode}|$target|${AppSettings.subtitleTranslateEngine.value}'] ??= () async {
  final lines = srt.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
  final out = List<String>.of(lines);
  final timing = RegExp(r'^(\d{1,2}:\d{2}:\d{2}|\d{2}:\d{2})[,.]\d{1,3}\s*-->');
  final batches = <List<int>>[];
  var batch = <int>[];
  var chars = 0;
  for (var i = 0; i < lines.length; i++) {
    final t = lines[i].trim();
    if (t.isEmpty || RegExp(r'^\d+$').hasMatch(t) || timing.hasMatch(t) || t.startsWith('WEBVTT')) continue;
    lines[i] = lines[i].replaceAll(RegExp('</?font[^>]*>', caseSensitive: false), '');
    if (chars + lines[i].length + 1 > 1500 && batch.isNotEmpty) {
      batches.add(batch);
      batch = [];
      chars = 0;
    }
    batch.add(i);
    chars += lines[i].length + 1;
  }
  if (batch.isNotEmpty) batches.add(batch);

  final useAi = AppSettings.subtitleTranslateEngine.value == 'ai' && aiSubtitleTranslator != null;

  Future<void> run(List<int> b) async {
    if (useAi) {
      try {
        final aiParts = await aiSubtitleTranslator!([for (final i in b) lines[i]], target);
        if (aiParts.length == b.length) {
          for (var k = 0; k < b.length; k++) {
            out[b[k]] = aiParts[k];
          }
          return;
        }
      } catch (_) {
        // Fall back to Google gtx below if AI provider errors or exceeds quota.
      }
    }
    try {
      final parts = (await _google(b.map((i) => lines[i]).join('\n'), target)).split('\n');
      if (parts.length == b.length) {
        for (var k = 0; k < b.length; k++) {
          out[b[k]] = parts[k];
        }
        return;
      }
      // line counts drifted: do this batch one line at a time so timings stay put
      await Future.wait([
        for (final i in b) _google(lines[i], target).then((s) => out[i] = s.replaceAll(RegExp(r'\n+'), ' '), onError: (Object _) => out[i] = lines[i]),
      ]);
    } catch (_) {}
  }

  for (var i = 0; i < batches.length; i += 8) {
    await Future.wait(batches.skip(i).take(8).map(run));
  }
  return out.join('\n');
}();

Future<String> _google(String text, String target) async {
  final uri = Uri.parse('https://translate.googleapis.com/translate_a/single').replace(queryParameters: {'client': 'gtx', 'sl': 'auto', 'tl': target, 'dt': 't', 'q': text});
  final r = await netClient.get(uri, headers: {'User-Agent': _ua}).timeout(const Duration(seconds: 8));
  if (r.statusCode != 200) throw http.ClientException('translate ${r.statusCode}', uri);
  final data = json.decode(r.body) as List;
  return [for (final p in (data.first as List? ?? const [])) if (p is List && p.first is String) p.first as String].join();
}

// ──────────────────── Languages ────────────────────

typedef _Lang = ({String name, String code});

const Map<String, _Lang> _langMap = {
  'aa': (name: 'Afar', code: 'aa'),
  'ab': (name: 'Abkhazian', code: 'ab'),
  'af': (name: 'Afrikaans', code: 'af'),
  'ak': (name: 'Akan', code: 'ak'),
  'am': (name: 'Amharic', code: 'am'),
  'an': (name: 'Aragonese', code: 'an'),
  'ar': (name: 'Arabic', code: 'ar'),
  'as': (name: 'Assamese', code: 'as'),
  'av': (name: 'Avaric', code: 'av'),
  'ay': (name: 'Aymara', code: 'ay'),
  'az': (name: 'Azerbaijani', code: 'az'),
  'ba': (name: 'Bashkir', code: 'ba'),
  'be': (name: 'Belarusian', code: 'be'),
  'bg': (name: 'Bulgarian', code: 'bg'),
  'bh': (name: 'Bihari', code: 'bh'),
  'bi': (name: 'Bislama', code: 'bi'),
  'bm': (name: 'Bambara', code: 'bm'),
  'bn': (name: 'Bengali', code: 'bn'),
  'bo': (name: 'Tibetan', code: 'bo'),
  'br': (name: 'Breton', code: 'br'),
  'bs': (name: 'Bosnian', code: 'bs'),
  'ca': (name: 'Catalan', code: 'ca'),
  'ce': (name: 'Chechen', code: 'ce'),
  'co': (name: 'Corsican', code: 'co'),
  'cs': (name: 'Czech', code: 'cs'),
  'cy': (name: 'Welsh', code: 'cy'),
  'da': (name: 'Danish', code: 'da'),
  'de': (name: 'German', code: 'de'),
  'dv': (name: 'Dhivehi', code: 'dv'),
  'dz': (name: 'Dzongkha', code: 'dz'),
  'ee': (name: 'Ewe', code: 'ee'),
  'el': (name: 'Greek', code: 'el'),
  'en': (name: 'English', code: 'en'),
  'eo': (name: 'Esperanto', code: 'eo'),
  'es': (name: 'Spanish', code: 'es'),
  'et': (name: 'Estonian', code: 'et'),
  'eu': (name: 'Basque', code: 'eu'),
  'fa': (name: 'Persian', code: 'fa'),
  'ff': (name: 'Fulah', code: 'ff'),
  'fi': (name: 'Finnish', code: 'fi'),
  'fj': (name: 'Fijian', code: 'fj'),
  'fo': (name: 'Faroese', code: 'fo'),
  'fr': (name: 'French', code: 'fr'),
  'fy': (name: 'Frisian', code: 'fy'),
  'ga': (name: 'Irish', code: 'ga'),
  'gd': (name: 'Scottish Gaelic', code: 'gd'),
  'gl': (name: 'Galician', code: 'gl'),
  'gn': (name: 'Guarani', code: 'gn'),
  'gu': (name: 'Gujarati', code: 'gu'),
  'gv': (name: 'Manx', code: 'gv'),
  'ha': (name: 'Hausa', code: 'ha'),
  'he': (name: 'Hebrew', code: 'he'),
  'hi': (name: 'Hindi', code: 'hi'),
  'hr': (name: 'Croatian', code: 'hr'),
  'ht': (name: 'Haitian Creole', code: 'ht'),
  'hu': (name: 'Hungarian', code: 'hu'),
  'hy': (name: 'Armenian', code: 'hy'),
  'ia': (name: 'Interlingua', code: 'ia'),
  'id': (name: 'Indonesian', code: 'id'),
  'ig': (name: 'Igbo', code: 'ig'),
  'is': (name: 'Icelandic', code: 'is'),
  'it': (name: 'Italian', code: 'it'),
  'iu': (name: 'Inuktitut', code: 'iu'),
  'ja': (name: 'Japanese', code: 'ja'),
  'jv': (name: 'Javanese', code: 'jv'),
  'ka': (name: 'Georgian', code: 'ka'),
  'kk': (name: 'Kazakh', code: 'kk'),
  'kl': (name: 'Greenlandic', code: 'kl'),
  'km': (name: 'Khmer', code: 'km'),
  'kn': (name: 'Kannada', code: 'kn'),
  'ko': (name: 'Korean', code: 'ko'),
  'ks': (name: 'Kashmiri', code: 'ks'),
  'ku': (name: 'Kurdish', code: 'ku'),
  'ky': (name: 'Kyrgyz', code: 'ky'),
  'la': (name: 'Latin', code: 'la'),
  'lb': (name: 'Luxembourgish', code: 'lb'),
  'lg': (name: 'Ganda', code: 'lg'),
  'ln': (name: 'Lingala', code: 'ln'),
  'lo': (name: 'Lao', code: 'lo'),
  'lt': (name: 'Lithuanian', code: 'lt'),
  'lv': (name: 'Latvian', code: 'lv'),
  'mg': (name: 'Malagasy', code: 'mg'),
  'mi': (name: 'Maori', code: 'mi'),
  'mk': (name: 'Macedonian', code: 'mk'),
  'ml': (name: 'Malayalam', code: 'ml'),
  'mn': (name: 'Mongolian', code: 'mn'),
  'mr': (name: 'Marathi', code: 'mr'),
  'ms': (name: 'Malay', code: 'ms'),
  'mt': (name: 'Maltese', code: 'mt'),
  'my': (name: 'Burmese', code: 'my'),
  'nb': (name: 'Norwegian', code: 'no'), // (Bokmål and Nynorsk files answer to Norwegian)
  'ne': (name: 'Nepali', code: 'ne'),
  'nl': (name: 'Dutch', code: 'nl'),
  'nn': (name: 'Norwegian', code: 'no'),
  'no': (name: 'Norwegian', code: 'no'),
  'ny': (name: 'Chichewa', code: 'ny'),
  'oc': (name: 'Occitan', code: 'oc'),
  'om': (name: 'Oromo', code: 'om'),
  'or': (name: 'Odia', code: 'or'),
  'pa': (name: 'Punjabi', code: 'pa'),
  'pl': (name: 'Polish', code: 'pl'),
  'ps': (name: 'Pashto', code: 'ps'),
  'pt': (name: 'Portuguese', code: 'pt'),
  'qu': (name: 'Quechua', code: 'qu'),
  'rm': (name: 'Romansh', code: 'rm'),
  'rn': (name: 'Kirundi', code: 'rn'),
  'ro': (name: 'Romanian', code: 'ro'),
  'ru': (name: 'Russian', code: 'ru'),
  'rw': (name: 'Kinyarwanda', code: 'rw'),
  'sa': (name: 'Sanskrit', code: 'sa'),
  'sd': (name: 'Sindhi', code: 'sd'),
  'se': (name: 'Northern Sami', code: 'se'),
  'si': (name: 'Sinhala', code: 'si'),
  'sk': (name: 'Slovak', code: 'sk'),
  'sl': (name: 'Slovenian', code: 'sl'),
  'sm': (name: 'Samoan', code: 'sm'),
  'sn': (name: 'Shona', code: 'sn'),
  'so': (name: 'Somali', code: 'so'),
  'sq': (name: 'Albanian', code: 'sq'),
  'sr': (name: 'Serbian', code: 'sr'),
  'st': (name: 'Sesotho', code: 'st'),
  'su': (name: 'Sundanese', code: 'su'),
  'sv': (name: 'Swedish', code: 'sv'),
  'sw': (name: 'Swahili', code: 'sw'),
  'ta': (name: 'Tamil', code: 'ta'),
  'te': (name: 'Telugu', code: 'te'),
  'tg': (name: 'Tajik', code: 'tg'),
  'th': (name: 'Thai', code: 'th'),
  'ti': (name: 'Tigrinya', code: 'ti'),
  'tk': (name: 'Turkmen', code: 'tk'),
  'tl': (name: 'Filipino', code: 'tl'),
  'tn': (name: 'Tswana', code: 'tn'),
  'tr': (name: 'Turkish', code: 'tr'),
  'ts': (name: 'Tsonga', code: 'ts'),
  'tt': (name: 'Tatar', code: 'tt'),
  'ug': (name: 'Uyghur', code: 'ug'),
  'uk': (name: 'Ukrainian', code: 'uk'),
  'ur': (name: 'Urdu', code: 'ur'),
  'uz': (name: 'Uzbek', code: 'uz'),
  'vi': (name: 'Vietnamese', code: 'vi'),
  'wo': (name: 'Wolof', code: 'wo'),
  'xh': (name: 'Xhosa', code: 'xh'),
  'yi': (name: 'Yiddish', code: 'yi'),
  'yo': (name: 'Yoruba', code: 'yo'),
  'zh': (name: 'Chinese', code: 'zh'),
  'zu': (name: 'Zulu', code: 'zu'),
  'eng': (name: 'English', code: 'en'),
  'spa': (name: 'Spanish', code: 'es'),
  'ara': (name: 'Arabic', code: 'ar'),
  'fra': (name: 'French', code: 'fr'),
  'fre': (name: 'French', code: 'fr'),
  'deu': (name: 'German', code: 'de'),
  'ger': (name: 'German', code: 'de'),
  'ita': (name: 'Italian', code: 'it'),
  'por': (name: 'Portuguese', code: 'pt'),
  'rus': (name: 'Russian', code: 'ru'),
  'jpn': (name: 'Japanese', code: 'ja'),
  'kor': (name: 'Korean', code: 'ko'),
  'chi': (name: 'Chinese', code: 'zh'),
  'zho': (name: 'Chinese', code: 'zh'),
  'hin': (name: 'Hindi', code: 'hi'),
  'tur': (name: 'Turkish', code: 'tr'),
  'pol': (name: 'Polish', code: 'pl'),
  'nld': (name: 'Dutch', code: 'nl'),
  'dut': (name: 'Dutch', code: 'nl'),
  'swe': (name: 'Swedish', code: 'sv'),
  'nor': (name: 'Norwegian', code: 'no'),
  'nob': (name: 'Norwegian', code: 'no'),
  'dan': (name: 'Danish', code: 'da'),
  'fin': (name: 'Finnish', code: 'fi'),
  'ell': (name: 'Greek', code: 'el'),
  'gre': (name: 'Greek', code: 'el'),
  'heb': (name: 'Hebrew', code: 'he'),
  'ces': (name: 'Czech', code: 'cs'),
  'cze': (name: 'Czech', code: 'cs'),
  'hun': (name: 'Hungarian', code: 'hu'),
  'ron': (name: 'Romanian', code: 'ro'),
  'rum': (name: 'Romanian', code: 'ro'),
  'ukr': (name: 'Ukrainian', code: 'uk'),
  'vie': (name: 'Vietnamese', code: 'vi'),
  'ind': (name: 'Indonesian', code: 'id'),
  'tha': (name: 'Thai', code: 'th'),
  'per': (name: 'Persian', code: 'fa'),
  'fas': (name: 'Persian', code: 'fa'),
  'bul': (name: 'Bulgarian', code: 'bg'),
  'sqi': (name: 'Albanian', code: 'sq'),
  'alb': (name: 'Albanian', code: 'sq'),
  'hrv': (name: 'Croatian', code: 'hr'),
  'srp': (name: 'Serbian', code: 'sr'),
  'scc': (name: 'Serbian', code: 'sr'),
  'slk': (name: 'Slovak', code: 'sk'),
  'slo': (name: 'Slovak', code: 'sk'),
  'slv': (name: 'Slovenian', code: 'sl'),
  'msa': (name: 'Malay', code: 'ms'),
  'may': (name: 'Malay', code: 'ms'),
  'tgl': (name: 'Filipino', code: 'tl'),
  'fil': (name: 'Filipino', code: 'tl'),
  'ben': (name: 'Bengali', code: 'bn'),
  'bos': (name: 'Bosnian', code: 'bs'),
  'cat': (name: 'Catalan', code: 'ca'),
  'est': (name: 'Estonian', code: 'et'),
  'eus': (name: 'Basque', code: 'eu'),
  'baq': (name: 'Basque', code: 'eu'),
  'glg': (name: 'Galician', code: 'gl'),
  'isl': (name: 'Icelandic', code: 'is'),
  'ice': (name: 'Icelandic', code: 'is'),
  'kat': (name: 'Georgian', code: 'ka'),
  'geo': (name: 'Georgian', code: 'ka'),
  'lav': (name: 'Latvian', code: 'lv'),
  'lit': (name: 'Lithuanian', code: 'lt'),
  'mkd': (name: 'Macedonian', code: 'mk'),
  'mac': (name: 'Macedonian', code: 'mk'),
  'mal': (name: 'Malayalam', code: 'ml'),
  'mar': (name: 'Marathi', code: 'mr'),
  'mon': (name: 'Mongolian', code: 'mn'),
  'nep': (name: 'Nepali', code: 'ne'),
  'pan': (name: 'Punjabi', code: 'pa'),
  'sin': (name: 'Sinhala', code: 'si'),
  'som': (name: 'Somali', code: 'so'),
  'swa': (name: 'Swahili', code: 'sw'),
  'tam': (name: 'Tamil', code: 'ta'),
  'tel': (name: 'Telugu', code: 'te'),
  'urd': (name: 'Urdu', code: 'ur'),
  'uzb': (name: 'Uzbek', code: 'uz'),
  'kaz': (name: 'Kazakh', code: 'kk'),
  'khm': (name: 'Khmer', code: 'km'),
  'lao': (name: 'Lao', code: 'lo'),
  'mya': (name: 'Burmese', code: 'my'),
  'bur': (name: 'Burmese', code: 'my'),
  'amh': (name: 'Amharic', code: 'am'),
  'aze': (name: 'Azerbaijani', code: 'az'),
  'bel': (name: 'Belarusian', code: 'be'),
  'hye': (name: 'Armenian', code: 'hy'),
  'arm': (name: 'Armenian', code: 'hy'),
  'kur': (name: 'Kurdish', code: 'ku'),
  'afr': (name: 'Afrikaans', code: 'af'),
  'cym': (name: 'Welsh', code: 'cy'),
  'wel': (name: 'Welsh', code: 'cy'),
  'gle': (name: 'Irish', code: 'ga'),
  'kan': (name: 'Kannada', code: 'kn'),
  'guj': (name: 'Gujarati', code: 'gu'),
  'ori': (name: 'Odia', code: 'or'),
  'pus': (name: 'Pashto', code: 'ps'),
  'tat': (name: 'Tatar', code: 'tt'),
  'tgk': (name: 'Tajik', code: 'tg'),
  'tuk': (name: 'Turkmen', code: 'tk'),
  'yid': (name: 'Yiddish', code: 'yi'),
  'yor': (name: 'Yoruba', code: 'yo'),
  'zul': (name: 'Zulu', code: 'zu'),
  'xho': (name: 'Xhosa', code: 'xh'),
  'ibo': (name: 'Igbo', code: 'ig'),
  'hau': (name: 'Hausa', code: 'ha'),
  'es-la': (name: 'Spanish (Latin America)', code: 'es-la'),
  'es-419': (name: 'Spanish (Latin America)', code: 'es-la'),
  'es-mx': (name: 'Spanish (Latin America)', code: 'es-la'),
  'latino': (name: 'Spanish (Latin America)', code: 'es-la'),
  'es-es': (name: 'Spanish (Spain)', code: 'es-es'),
  'pob': (name: 'Portuguese (Brazil)', code: 'pt-br'),
  'pt-br': (name: 'Portuguese (Brazil)', code: 'pt-br'),
  'pb': (name: 'Portuguese (Brazil)', code: 'pt-br'),
  'brazilian': (name: 'Portuguese (Brazil)', code: 'pt-br'),
  'portuguese (brazil)': (name: 'Portuguese (Brazil)', code: 'pt-br'),
  'brazilian portuguese': (name: 'Portuguese (Brazil)', code: 'pt-br'),
  'zh-cn': (name: 'Chinese (Simplified)', code: 'zh-cn'),
  'zh-hans': (name: 'Chinese (Simplified)', code: 'zh-cn'),
  'chs': (name: 'Chinese (Simplified)', code: 'zh-cn'),
  'zh-tw': (name: 'Chinese (Traditional)', code: 'zh-tw'),
  'zh-hant': (name: 'Chinese (Traditional)', code: 'zh-tw'),
  'cht': (name: 'Chinese (Traditional)', code: 'zh-tw'),
  'zht': (name: 'Chinese (Traditional)', code: 'zh-tw'),
  'zt': (name: 'Chinese (Traditional)', code: 'zh-tw'),
  'ea': (name: 'Spanish (Latin America)', code: 'es-la'),
  'ze': (name: 'Chinese', code: 'zh'),
  'iw': (name: 'Hebrew', code: 'he'),
  'farsi': (name: 'Persian', code: 'fa'),
  'farsi/persian': (name: 'Persian', code: 'fa'),
};

_Lang _normLang(String input) {
  final clean = input.toLowerCase().trim();
  final hit = _langMap[clean];
  if (hit != null) return hit;
  for (final v in _langMap.values) {
    final n = v.name.toLowerCase();
    if (clean.isNotEmpty && (n == clean || n.startsWith(clean))) return v;
  }
  if (clean.isEmpty) return (name: 'Unknown', code: 'und');
  final head = clean.split(RegExp(r'[\s_(,-]')).first;
  if (head != clean && _langMap[head] != null) return _langMap[head]!;
  if (clean.length <= 3) return (name: 'Other (${clean.toUpperCase()})', code: clean);
  return (name: '${clean[0].toUpperCase()}${clean.substring(1)}', code: 'und');
}

/// Full name for a language code or name (`eng`, `es-419`, `Arabic`).
String languageName(String codeOrName) => _normLang(codeOrName).name;

/// The language a single word names exactly ("en", "eng", "English"), or null: for reading a
/// language out of a subtitle file's name.
String? exactLanguage(String word) {
  final c = word.toLowerCase().trim();
  if (c.length < 2) return null;
  final hit = _langMap[c];
  if (hit != null) return hit.code;
  for (final v in _langMap.values) {
    if (v.name.toLowerCase() == c) return v.code;
  }
  return null;
}
