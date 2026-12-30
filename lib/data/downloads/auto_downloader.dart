// Seanime-inspired rule-based anime auto-downloader parser, fuzzy matcher, scorer, and rule store
// (mirrors internal/library/autodownloader: habari-style parsing + similarity threshold + scoring).

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

import '../app_settings.dart';
import '../sources/stream_trust.dart';

@immutable
class ParsedAnimeRelease {
  const ParsedAnimeRelease({
    required this.raw,
    required this.title,
    this.episode,
    this.season,
    this.resolution = '',
    this.group = '',
    this.codec = '',
    this.audio = 'unknown',
    this.batch = false,
  });

  final String raw;
  final String title;
  final int? episode;
  final int? season;
  final String resolution; // '2160p', '1080p', '720p', '480p', ''
  final String group;
  final String codec; // 'av1', 'hevc', 'x264', ''
  final String audio; // 'dual', 'dub', 'sub', 'unknown'
  final bool batch;
}

@immutable
class AutoDownloadRule {
  const AutoDownloadRule({
    required this.id,
    required this.title,
    this.enabled = true,
    this.minResolution = 720,
    this.preferredGroup = '',
    this.audioPref = 'sub', // 'sub' | 'dub' | 'any'
    this.excludeBatch = true,
    this.minEpisode = 1,
  });

  final String id;
  final String title;
  final bool enabled;
  final int minResolution;
  final String preferredGroup;
  final String audioPref;
  final bool excludeBatch;
  final int minEpisode;

  AutoDownloadRule copyWith({
    String? title,
    bool? enabled,
    int? minResolution,
    String? preferredGroup,
    String? audioPref,
    bool? excludeBatch,
    int? minEpisode,
  }) => AutoDownloadRule(
    id: id,
    title: title ?? this.title,
    enabled: enabled ?? this.enabled,
    minResolution: minResolution ?? this.minResolution,
    preferredGroup: preferredGroup ?? this.preferredGroup,
    audioPref: audioPref ?? this.audioPref,
    excludeBatch: excludeBatch ?? this.excludeBatch,
    minEpisode: minEpisode ?? this.minEpisode,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'enabled': enabled,
    'minResolution': minResolution,
    'preferredGroup': preferredGroup,
    'audioPref': audioPref,
    'excludeBatch': excludeBatch,
    'minEpisode': minEpisode,
  };

  static AutoDownloadRule? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = '${j['id'] ?? ''}'.trim();
    final title = '${j['title'] ?? ''}'.trim();
    if (id.isEmpty || title.isEmpty) return null;
    return AutoDownloadRule(
      id: id,
      title: title,
      enabled: j['enabled'] != false,
      minResolution: (j['minResolution'] as num?)?.toInt() ?? 720,
      preferredGroup: '${j['preferredGroup'] ?? ''}'.trim(),
      audioPref: '${j['audioPref'] ?? 'sub'}'.trim(),
      excludeBatch: j['excludeBatch'] != false,
      minEpisode: (j['minEpisode'] as num?)?.toInt() ?? 1,
    );
  }
}

/// Parses an anime release filename (e.g. `[SubsPlease] Frieren - 12 (1080p) [HEVC].mkv`).
ParsedAnimeRelease parseAnimeRelease(String raw) {
  final group = RegExp(r'^\[([^\]]+)\]').firstMatch(raw.trim())?.group(1)?.trim() ?? '';
  final lower = raw.toLowerCase();

  final resMatch = RegExp(r'\b(2160p|4k|1080p|720p|480p)\b', caseSensitive: false).firstMatch(raw);
  final resolution = switch (resMatch?.group(1)?.toLowerCase()) {
    '4k' || '2160p' => '2160p',
    '1080p' => '1080p',
    '720p' => '720p',
    '480p' => '480p',
    _ => '',
  };

  final codec = RegExp(r'\b(av1)\b', caseSensitive: false).hasMatch(raw)
      ? 'av1'
      : RegExp(r'\b(hevc|x265|h\.?265)\b', caseSensitive: false).hasMatch(raw)
      ? 'hevc'
      : RegExp(r'\b(x264|h\.?264|avc)\b', caseSensitive: false).hasMatch(raw)
      ? 'x264'
      : '';

  final audio = RegExp(r'\b(dual[\s._-]?audio|multi[\s._-]?audio)\b', caseSensitive: false).hasMatch(raw)
      ? 'dual'
      : RegExp(r'\b(dub|dubbed)\b', caseSensitive: false).hasMatch(raw)
      ? 'dub'
      : RegExp(r'\b(sub|subbed|eng[\s._-]?sub)\b', caseSensitive: false).hasMatch(raw)
      ? 'sub'
      : 'unknown';

  final batch = RegExp(r'\b(batch|complete|season\s+\d+|0?\d+\s*[-~]\s*\d+)\b', caseSensitive: false).hasMatch(raw) ||
      lower.contains('complete series');

  final se = RegExp(r'\bS(\d{1,2})[\s._-]*E(\d{1,4})\b', caseSensitive: false).firstMatch(raw);
  int? season;
  int? episode;
  if (se != null) {
    season = int.tryParse(se.group(1)!);
    episode = int.tryParse(se.group(2)!);
  } else {
    final epMatch = RegExp(r'(?:-\s*|EP?\s*)(\d{1,4})(?:\s*v\d)?(?=\s*[\[\(\.]|$)', caseSensitive: false).firstMatch(raw);
    episode = epMatch == null ? null : int.tryParse(epMatch.group(1)!);
  }

  var title = raw
      .replaceFirst(RegExp(r'^\[[^\]]+\]\s*'), '')
      .replaceAll(RegExp(r'\.(mkv|mp4|avi|webm)$', caseSensitive: false), '')
      .replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), ' ')
      .replaceAll(RegExp(r'[._]+'), ' ');
  final cut = RegExp(r'\s+(?:-\s*)?(?:S\d{1,2}E\d{1,4}|\d{1,4}(?:v\d)?)\b', caseSensitive: false).firstMatch(title);
  if (cut != null) title = title.substring(0, cut.start);
  title = title.replaceAll(RegExp(r'\s+'), ' ').trim();

  return ParsedAnimeRelease(
    raw: raw,
    title: title,
    episode: episode,
    season: season,
    resolution: resolution,
    group: group,
    codec: codec,
    audio: audio,
    batch: batch,
  );
}

int _resolutionHeight(String res) => switch (res) {
  '2160p' => 2160,
  '1080p' => 1080,
  '720p' => 720,
  '480p' => 480,
  _ => 0,
};

/// Normalized token Jaccard similarity in `[0, 1]` between two titles.
double titleSimilarity(String a, String b) {
  Set<String> tokens(String s) => {
    for (final w in s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\s]'), ' ').split(RegExp(r'\s+')))
      if (w.isNotEmpty) w,
  };
  final ta = tokens(a);
  final tb = tokens(b);
  if (ta.isEmpty || tb.isEmpty) return 0;
  final inter = ta.intersection(tb).length;
  final union = math.max(1, ta.union(tb).length);
  return inter / union;
}

/// Scores a parsed release against [rule]. Returns `null` if rejected by rule constraints.
int? scoreRelease(AutoDownloadRule rule, ParsedAnimeRelease release, {double threshold = 0.78}) {
  if (!rule.enabled) return null;
  if (rule.excludeBatch && release.batch) return null;
  if (release.episode != null && release.episode! < rule.minEpisode) return null;

  final sim = titleSimilarity(rule.title, release.title);
  if (sim < threshold) return null;

  final resH = _resolutionHeight(release.resolution);
  if (resH > 0 && resH < rule.minResolution) return null;

  if (rule.audioPref == 'sub' && release.audio == 'dub') return null;
  if (rule.audioPref == 'dub' && release.audio == 'sub') return null;

  var score = (sim * 100).round();
  if (resH >= 2160) {
    score += 40;
  } else if (resH >= 1080) {
    score += 30;
  } else if (resH >= 720) {
    score += 15;
  }
  if (rule.preferredGroup.isNotEmpty &&
      release.group.toLowerCase() == rule.preferredGroup.trim().toLowerCase()) {
    score += 50;
  } else if (release.group.isNotEmpty) {
    final g = release.group.toLowerCase();
    if (trustedReleaseGroups.contains(g)) {
      score += 20;
    } else if (lossyReleaseGroups.contains(g)) {
      score -= 10;
    }
  }
  if (release.audio == 'dual') score += 10;
  if (release.codec == 'hevc' || release.codec == 'av1') score += 5;
  return score;
}

/// Persistent store for Seanime-style auto-download rules backed by `AppSettings.autoDownloadRulesJson`.
abstract final class AutoDownloadRuleStore {
  static List<AutoDownloadRule> load() {
    final raw = AppSettings.autoDownloadRulesJson.value;
    try {
      final decoded = json.decode(raw);
      if (decoded is! List) return const [];
      return [for (final e in decoded) ?AutoDownloadRule.fromJson(e)];
    } catch (_) {
      return const [];
    }
  }

  static void save(List<AutoDownloadRule> rules) {
    AppSettings.autoDownloadRulesJson.set(json.encode([for (final r in rules) r.toJson()]));
  }

  static void upsert(AutoDownloadRule rule) {
    final cur = load().toList();
    final idx = cur.indexWhere((r) => r.id == rule.id);
    if (idx >= 0) {
      cur[idx] = rule;
    } else {
      cur.insert(0, rule);
    }
    save(cur);
  }

  static void remove(String id) {
    final cur = load().where((r) => r.id != id).toList();
    save(cur);
  }
}

@immutable
class AutoDownloadMatch {
  const AutoDownloadMatch({
    required this.rule,
    required this.release,
    required this.score,
    this.link = '',
  });

  final AutoDownloadRule rule;
  final ParsedAnimeRelease release;
  final int score;
  final String link;

  String get dedupeKey =>
      '${release.title.toLowerCase().trim()}::s${release.season ?? 1}e${release.episode ?? 0}';
}

@immutable
class AutoFeedItem {
  const AutoFeedItem({required this.title, this.link = ''});
  final String title;
  final String link;
}

/// Pure helpers + on-demand RSS/feed runner for [AutoDownloadRuleStore].
/// Matches feed entries, deduplicates already-seen episodes, and optionally dispatches hits
/// to a caller-supplied queue handler (since this app does not run a hidden torrent daemon).
abstract final class AutoDownloaderRunner {
  static const _seenPrefsKey = 'downloads.auto_seen.v1';
  static const _feedsPrefsKey = 'downloads.auto_feeds.v1';
  static const _maxSeen = 500;

  /// Extracts `<item><title>` + `<link>` (or Atom `<entry><title>`) from RSS/Torznab XML.
  static List<AutoFeedItem> parseRssItems(String xmlText) {
    final out = <AutoFeedItem>[];
    try {
      final doc = XmlDocument.parse(xmlText);
      for (final node in doc.findAllElements('item')) {
        final title = node.getElement('title')?.innerText.trim() ?? '';
        final link = node.getElement('link')?.innerText.trim() ??
            node.getElement('enclosure')?.getAttribute('url')?.trim() ??
            '';
        if (title.isNotEmpty) out.add(AutoFeedItem(title: title, link: link));
      }
      if (out.isEmpty) {
        for (final node in doc.findAllElements('entry')) {
          final title = node.getElement('title')?.innerText.trim() ?? '';
          final link = node.getElement('link')?.getAttribute('href')?.trim() ??
              node.getElement('link')?.innerText.trim() ??
              '';
          if (title.isNotEmpty) out.add(AutoFeedItem(title: title, link: link));
        }
      }
    } catch (_) {}
    return out;
  }

  /// Picks the highest-scoring unseen release per `(title, season, episode)`.
  static List<AutoDownloadMatch> matchFeed(
    List<AutoDownloadRule> rules,
    List<AutoFeedItem> items, {
    Set<String> seenKeys = const {},
    double threshold = 0.78,
  }) {
    final bestByKey = <String, AutoDownloadMatch>{};
    for (final item in items) {
      final parsed = parseAnimeRelease(item.title);
      AutoDownloadMatch? best;
      for (final rule in rules) {
        final s = scoreRelease(rule, parsed, threshold: threshold);
        if (s == null) continue;
        if (best == null || s > best.score) {
          best = AutoDownloadMatch(rule: rule, release: parsed, score: s, link: item.link);
        }
      }
      if (best == null) continue;
      final key = best.dedupeKey;
      if (seenKeys.contains(key)) continue;
      final prev = bestByKey[key];
      if (prev == null || best.score > prev.score) {
        bestByKey[key] = best;
      }
    }
    final list = bestByKey.values.toList()..sort((a, b) => b.score.compareTo(a.score));
    return list;
  }

  static Future<List<String>> loadFeedUrls() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getStringList(_feedsPrefsKey) ?? const [];
    } catch (_) {
      return const [];
    }
  }

  static Future<void> saveFeedUrls(List<String> urls) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        _feedsPrefsKey,
        [for (final u in urls) if (u.trim().isNotEmpty) u.trim()],
      );
    } catch (_) {}
  }

  static Future<Set<String>> loadSeenKeys() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return (prefs.getStringList(_seenPrefsKey) ?? const []).toSet();
    } catch (_) {
      return <String>{};
    }
  }

  static Future<void> markSeen(Iterable<String> keys) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = <String>[...(prefs.getStringList(_seenPrefsKey) ?? const [])];
      for (final k in keys) {
        list.remove(k);
        list.add(k);
      }
      while (list.length > _maxSeen) {
        list.removeAt(0);
      }
      await prefs.setStringList(_seenPrefsKey, list);
    } catch (_) {}
  }

  /// Fetches configured RSS/Torznab feeds, matches enabled rules, and returns unseen matches.
  static Future<({List<AutoDownloadMatch> matches, int scanned, List<String> errors})> scanFeeds({
    List<String>? feedUrls,
    Future<String> Function(Uri uri)? fetch,
    bool markMatchedSeen = false,
  }) async {
    final rules = AutoDownloadRuleStore.load().where((r) => r.enabled).toList();
    final urls = feedUrls ?? await loadFeedUrls();
    if (rules.isEmpty || urls.isEmpty) {
      return (matches: const <AutoDownloadMatch>[], scanned: 0, errors: const <String>[]);
    }
    final items = <AutoFeedItem>[];
    final errors = <String>[];
    for (final raw in urls) {
      final uri = Uri.tryParse(raw.trim());
      if (uri == null || !(uri.isScheme('http') || uri.isScheme('https'))) {
        errors.add('Invalid feed URL: $raw');
        continue;
      }
      try {
        final xml = fetch != null
            ? await fetch(uri)
            : (await http.get(uri).timeout(const Duration(seconds: 12))).body;
        items.addAll(parseRssItems(xml));
      } catch (e) {
        errors.add('${uri.host}: $e');
      }
    }
    final seen = await loadSeenKeys();
    final matches = matchFeed(rules, items, seenKeys: seen);
    if (markMatchedSeen && matches.isNotEmpty) {
      await markSeen(matches.map((m) => m.dedupeKey));
    }
    return (matches: matches, scanned: items.length, errors: errors);
  }
}
