// Pure website/CMS analyzer, MacCMS `player_aaaa` extractor, TVBox MacCMS config parser, and
// privacy-scrubbed diagnostic report builder inspired by StreamLah 1.4-1.5 (`Websites.kt`,
// `WebsiteKeeper.kt`) and Hikari's `UniversalScraper` (`mediaTypeHint`).

import 'dart:convert';

enum WebsiteKind { all, anime, series, films, manga, novels }

class MacCmsStream {
  const MacCmsStream({
    required this.url,
    this.from = '',
    this.server = '',
    this.encrypt = 0,
    this.isHls = false,
  });

  final String url;
  final String from;
  final String server;
  final int encrypt;
  final bool isHls;
}

class TvBoxSite {
  const TvBoxSite({
    required this.key,
    required this.name,
    required this.api,
    this.searchable = true,
    this.quickSearch = false,
  });

  final String key;
  final String name;
  final String api;
  final bool searchable;
  final bool quickSearch;
}

/// Extracts and decodes MacCMS `var player_aaaa = {...}` playback payloads supporting
/// encrypt modes `0` (raw), `1` (URI-component encoded), and `2` (base64 + URI-component encoded).
MacCmsStream? parseMacCmsPlayerAaaa(String html) {
  if (html.isEmpty) return null;
  final match = RegExp(
    r'player_aaaa\s*=\s*(\{[^;]*?\})\s*(?:;|</script>|\n)',
    dotAll: true,
    caseSensitive: false,
  ).firstMatch(html);
  if (match == null) return null;

  try {
    final obj = jsonDecode(match.group(1)!);
    if (obj is! Map) return null;
    final encrypt = (obj['encrypt'] is num)
        ? (obj['encrypt'] as num).toInt()
        : int.tryParse('${obj['encrypt'] ?? '0'}') ?? 0;
    var url = '${obj['url'] ?? ''}'.trim();
    if (url.isEmpty) return null;

    if (encrypt == 1) {
      url = Uri.decodeComponent(url);
    } else if (encrypt == 2) {
      final decoded = utf8.decode(base64Decode(base64.normalize(url.replaceAll(RegExp(r'\s+'), ''))), allowMalformed: true);
      url = Uri.decodeComponent(decoded);
    }

    // Ignore clearly non-HTTP strings after decoding.
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) return null;
    final lower = uri.path.toLowerCase();
    return MacCmsStream(
      url: url,
      from: '${obj['from'] ?? ''}',
      server: '${obj['server'] ?? ''}',
      encrypt: encrypt,
      isHls: lower.contains('.m3u8'),
    );
  } catch (_) {
    return null;
  }
}

final _nsfwMarker = RegExp(r'\b(18\+|nsfw|adult|porn|hentai|xxx|av|福利|伦理|里番|成人)\b', caseSensitive: false);

/// Parses a TVBox configuration JSON and extracts MacCMS-compatible HTTP API sites (`type == 1`
/// or `provide/vod` endpoints), skipping binary `csp_*` jar providers and NSFW entries.
List<TvBoxSite> parseTvBoxMacCmsSites(String rawJson) {
  if (rawJson.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map) return const [];
    final sites = decoded['sites'];
    if (sites is! List) return const [];

    final out = <TvBoxSite>[];
    final seen = <String>{};
    for (final raw in sites) {
      if (raw is! Map) continue;
      final api = '${raw['api'] ?? ''}'.trim();
      final name = '${raw['name'] ?? ''}'.trim();
      final key = '${raw['key'] ?? api}'.trim();
      final type = (raw['type'] is num) ? (raw['type'] as num).toInt() : int.tryParse('${raw['type'] ?? ''}');
      if (api.isEmpty || api.startsWith('csp_') || api.endsWith('.jar')) continue;
      final uri = Uri.tryParse(api);
      if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) continue;
      final looksMacCms = type == 1 || api.contains('/provide/vod') || api.contains('api.php');
      if (!looksMacCms) continue;
      if (_nsfwMarker.hasMatch(name) || _nsfwMarker.hasMatch(key)) continue;
      if (!seen.add(api)) continue;

      out.add(TvBoxSite(
        key: key.isEmpty ? api : key,
        name: name.isEmpty ? uri.host : name,
        api: api,
        searchable: raw['searchable'] != 0 && raw['searchable'] != false,
        quickSearch: raw['quickSearch'] == 1 || raw['quickSearch'] == true,
      ));
    }
    return out;
  } catch (_) {
    return const [];
  }
}

/// Detects likely CMS markers and content kind from an HTML snippet without sending network requests.
WebsiteKind detectWebsiteKind(String url, String html) {
  final lowerUrl = url.toLowerCase();
  final lowerHtml = html.toLowerCase();
  if (lowerUrl.contains('webtoon') ||
      lowerUrl.contains('manga') ||
      lowerUrl.contains('manhwa') ||
      lowerUrl.contains('comic') ||
      lowerHtml.contains('ts_reader') ||
      lowerHtml.contains('wp-manga')) {
    return WebsiteKind.manga;
  }
  if (lowerUrl.contains('novel') ||
      lowerUrl.contains('readlight') ||
      lowerHtml.contains('chapter-content') ||
      lowerHtml.contains('novel-info')) {
    return WebsiteKind.novels;
  }
  if (lowerUrl.contains('anime') || lowerHtml.contains('episodes-list')) {
    return WebsiteKind.anime;
  }
  return WebsiteKind.all;
}

/// Builds a privacy-scrubbed diagnostic report for a failing website source: records only host,
/// path shapes, form field names, detected CMS markers, and step statuses — NEVER cookies,
/// headers, query values, tokens, page bodies, or playable stream URLs.
Map<String, Object?> buildWebsiteDiagnosticReport({
  required String siteUrl,
  required List<({String step, String url, int? statusCode, String? note})> steps,
  String? htmlSample,
}) {
  final root = Uri.tryParse(siteUrl);
  String shapeOf(String raw) {
    final u = Uri.tryParse(raw);
    if (u == null) return '<invalid>';
    final keys = u.queryParameters.keys.toList()..sort();
    final qs = keys.isEmpty ? '' : '?${keys.map((k) => '$k=<redacted>').join('&')}';
    return '${u.path.isEmpty ? '/' : u.path}$qs';
  }

  final cms = <String>[];
  final html = (htmlSample ?? '').toLowerCase();
  if (html.contains('player_aaaa')) cms.add('maccms');
  if (html.contains('ts_reader')) cms.add('themesia');
  if (html.contains('wp-manga')) cms.add('madara');
  if (html.contains('__next_data__')) cms.add('nextjs');
  if (html.contains('cf-mitigated') || html.contains('just a moment')) cms.add('cloudflare');

  return {
    'host': root?.host ?? '<invalid>',
    'detectedKind': detectWebsiteKind(siteUrl, htmlSample ?? '').name,
    'cmsMarkers': cms,
    'steps': [
      for (final s in steps)
        {
          'step': s.step,
          'routeShape': shapeOf(s.url),
          if (s.statusCode != null) 'status': s.statusCode,
          if (s.note != null && s.note!.isNotEmpty) 'note': s.note,
        },
    ],
  };
}
