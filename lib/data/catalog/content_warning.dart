// The content warning the player shows for a few seconds when a film or an episode starts (the
// user's ask, 2026-12-04: "like the netflix style thing that shows on the top left"): the age
// rating, and what is in it (violence, language, nudity, drugs, fear) with how much.
//
// What is in it comes from IMDb's parents guide: how people voted, per category, between none,
// mild, moderate and severe (the user, 2026-12-21: the warning was "showing wrong everywhere", and
// they chose this). IMDb doesn't serve it to apps itself; a public server does, by IMDb id
// ([imdbGuide]). The level with the most votes is the one shown, and nothing at all for a
// category where more people voted "none".
//
// When that server has nothing for a title (or can't be reached), what the ratings boards
// themselves say, as before (2026-12-10: testers found most warnings wrong when they were guessed
// from TMDB's keywords, which are about the story, not what's on screen):
// - the rating (the United States' first), and
// - the content descriptors boards publish with it, which TMDB carries per country: Germany's
//   "Violence, Threat, Language", the Netherlands' "Fear, Violence", Brazil's "Extreme
//   Violence, Drugs", South Africa's letters (V, L, N, S, D, H), Turkey's "Violence / Horror"...
// - and the Horror genre, which is frightening by definition.
// How much comes from the rating (a PG-13 is at most moderate unless a board says "strong") and
// the board's own words ("Extreme", "Strong"). A title no board described shows its rating alone.

import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../net.dart' show netClient;
import 'title_facts.dart';
import 'tmdb.dart';

enum WarningLevel {
  mild,
  moderate,
  severe;

  String get label => name;
}

enum WarningKind {
  violence('VIOLENCE'),
  profanity('PROFANITY'),
  nudity('NUDITY'),
  drugs('ALCOHOL/DRUGS'),
  fear('FRIGHTENING');

  const WarningKind(this.label);
  final String label;
}

/// A title's rating and what is in it, strongest first.
class ContentWarning {
  const ContentWarning({this.rating, this.items = const []});
  final String? rating;
  final List<(WarningKind, WarningLevel)> items;

  bool get isEmpty => (rating == null || rating!.isEmpty) && items.isEmpty;

  static final _cache = <String, Future<ContentWarning?>>{};

  /// [m]'s warning: a TMDB film or show, or an addon's title with an IMDb id; null for anything
  /// else, or when nothing is known.
  static Future<ContentWarning?> of(Media m) {
    final tmdb = TitleFacts.asks(m);
    final addonImdb = m.isAddon && m.addonId!.startsWith('tt') ? m.addonId!.split(':').first : null;
    if (m.anime || (!tmdb && addonImdb == null)) return Future.value();
    final key = tmdb ? '${m.isTv ? 'tv' : 'movie'}/${m.id}' : addonImdb!;
    return _cache.putIfAbsent(key, () async {
      try {
        Map<String, dynamic> j = const {};
        if (tmdb) j = await TitleFacts.of(m);
        final imdb = addonImdb ?? imdbIdOf(j);
        final guide = imdb == null ? null : await imdbGuide(imdb);
        final boards = fromTmdb(j, tv: m.isTv);
        final w = guide == null ? boards : ContentWarning(rating: boards.rating, items: guide);
        return w.isEmpty ? null : w;
      } catch (_) {
        _cache.remove(key); // (try again next time)
        return null;
      }
    });
  }

  /// The IMDb id in a TMDB details answer (a film has it at the top, a show in external_ids).
  static String? imdbIdOf(Map<String, dynamic> j) {
    final id = j['imdb_id'] ?? (j['external_ids'] as Map?)?['imdb_id'];
    return id is String && id.startsWith('tt') ? id : null;
  }

  // ── IMDb's parents guide ──

  static const _guideServer = 'https://api.tiffara.com';

  /// Tests: stands in for the server.
  @visibleForTesting
  static Future<String?> Function(String imdbId)? debugGuide;

  static final _guides = <String, Future<List<(WarningKind, WarningLevel)>?>>{};

  /// What IMDb's parents guide says is in [imdbId], strongest first; null when it has nothing
  /// for it or can't be asked (the boards then speak instead). An empty list is a real answer:
  /// people voted "none" everywhere.
  static Future<List<(WarningKind, WarningLevel)>?> imdbGuide(String imdbId) => _guides.putIfAbsent(imdbId, () async {
    try {
      final String? body;
      if (debugGuide != null) {
        body = await debugGuide!(imdbId);
      } else {
        final r = await netClient.get(Uri.parse('$_guideServer/titles/$imdbId/parentsGuide'), headers: const {'Accept': 'application/json'}).timeout(const Duration(seconds: 8));
        body = r.statusCode == 200 ? utf8.decode(r.bodyBytes) : null;
      }
      return body == null ? null : fromGuide(json.decode(body));
    } catch (_) {
      _guides.remove(imdbId); // (asked again the next time the title opens)
      return null;
    }
  });

  /// Read from the server's answer: per category, the level most people voted, unless more voted
  /// "none" than that. Null when it holds no votes at all.
  static List<(WarningKind, WarningLevel)>? fromGuide(Object? j) {
    final categories = j is Map ? j['parentsGuide'] : null;
    if (categories is! List || categories.isEmpty) return null;
    var votes = 0;
    final out = <(WarningKind, WarningLevel)>[];
    for (final c in categories.whereType<Map>()) {
      final kind = switch ('${c['category']}'.toUpperCase()) {
        'VIOLENCE' => WarningKind.violence,
        'PROFANITY' => WarningKind.profanity,
        'SEXUAL_CONTENT' || 'NUDITY' => WarningKind.nudity,
        'ALCOHOL_DRUGS' => WarningKind.drugs,
        'FRIGHTENING_INTENSE_SCENES' => WarningKind.fear,
        _ => null,
      };
      if (kind == null) continue;
      var none = 0, most = 0;
      WarningLevel? level;
      for (final s in ((c['severityBreakdowns'] as List?) ?? const []).whereType<Map>()) {
        final n = (s['voteCount'] as num?)?.toInt() ?? 0;
        votes += n;
        final l = switch ('${s['severityLevel']}'.toLowerCase()) {
          'mild' => WarningLevel.mild,
          'moderate' => WarningLevel.moderate,
          'severe' => WarningLevel.severe,
          _ => null,
        };
        if (l == null) {
          none = n;
        } else if (n > most) {
          (most, level) = (n, l);
        }
      }
      if (level != null && most > none) out.add((kind, level));
    }
    if (votes == 0) return null;
    out.sort((a, b) => b.$2.index != a.$2.index ? b.$2.index.compareTo(a.$2.index) : a.$1.index.compareTo(b.$1.index));
    return out;
  }

  /// Read from a TMDB details answer with its ratings appended.
  static ContentWarning fromTmdb(Map<String, dynamic> j, {required bool tv}) {
    String? rating;
    final descriptors = <String>[];
    if (tv) {
      final all = ((j['content_ratings'] as Map?)?['results'] as List? ?? const []).cast<Map>();
      final us = all.where((r) => r['iso_3166_1'] == 'US').firstOrNull;
      rating = (us?['rating'] as String?)?.trim();
      for (final r in all) {
        descriptors.addAll(((r['descriptors'] as List?) ?? const []).whereType<String>());
      }
    } else {
      final all = ((j['release_dates'] as Map?)?['results'] as List? ?? const []).cast<Map>();
      final us = all.where((r) => r['iso_3166_1'] == 'US').firstOrNull;
      rating = ((us?['release_dates'] as List?) ?? const [])
          .cast<Map>()
          .map((d) => ((d['certification'] as String?) ?? '').trim())
          .where((c) => c.isNotEmpty)
          .firstOrNull;
      for (final r in all) {
        for (final d in ((r['release_dates'] as List?) ?? const []).cast<Map>()) {
          descriptors.addAll(((d['descriptors'] as List?) ?? const []).whereType<String>());
        }
      }
    }
    if (rating != null && (rating.isEmpty || rating == 'NR')) rating = null;
    final horror = ((j['genres'] as List?) ?? const []).cast<Map>().any((g) => '${g['name']}'.toLowerCase() == 'horror' || g['id'] == 27);
    return ContentWarning(rating: rating, items: judge(descriptors, rating, horror: horror));
  }

  /// What the boards' [descriptors] say is in a title rated [rating] (and [horror] for a horror
  /// title), strongest first. Nothing a board didn't say.
  static List<(WarningKind, WarningLevel)> judge(List<String> descriptors, String? rating, {bool horror = false}) {
    final tier = ratingTier(rating);
    final strongest = <WarningKind, bool>{}; // kind -> said strongly
    void said(WarningKind k, bool strong) => strongest[k] = (strongest[k] ?? false) || strong;
    for (final raw in descriptors) {
      final d = raw.trim().toLowerCase();
      if (d.isEmpty) continue;
      // South Africa's Film and Publication Board writes letters
      if (d.length == 1) {
        switch (d) {
          case 'v':
            said(WarningKind.violence, false);
          case 'l':
            said(WarningKind.profanity, false);
          case 'n' || 's':
            said(WarningKind.nudity, false);
          case 'd':
            said(WarningKind.drugs, false);
          case 'h':
            said(WarningKind.fear, false);
        }
        continue;
      }
      final strong = RegExp(r'extreme|strong|graphic|explicit|intense|brutal|pervasive|severe').hasMatch(d);
      if (RegExp(r'violen|injur|gore|blood|gewalt|geweld|şiddet').hasMatch(d)) said(WarningKind.violence, strong);
      if (RegExp(r'horror|fear|threat|terror|frighten|scar|angst|medo|korku|disturbing').hasMatch(d)) said(WarningKind.fear, strong);
      if (RegExp(r'language|profan|swear|coarse|obscen|linguagem|taal|sprache|küfür').hasMatch(d)) said(WarningKind.profanity, strong);
      if (RegExp(r'sex|nud|naakt|erotic|cinsel').hasMatch(d)) said(WarningKind.nudity, strong);
      if (RegExp(r'drug|alcohol|drog|smok|substance|uyuşturucu|alkol').hasMatch(d)) said(WarningKind.drugs, strong);
    }
    if (horror) said(WarningKind.fear, false);
    final out = <(WarningKind, WarningLevel)>[
      for (final e in strongest.entries) (e.key, _level(tier, e.value)),
    ];
    out.sort((a, b) => b.$2.index != a.$2.index ? b.$2.index.compareTo(a.$2.index) : a.$1.index.compareTo(b.$1.index));
    return out;
  }

  /// How much, from the rating and whether a board said it strongly.
  static WarningLevel _level(int? tier, bool strong) => switch (tier) {
    0 || 1 => WarningLevel.mild,
    2 || 3 => strong ? WarningLevel.severe : WarningLevel.moderate,
    4 => WarningLevel.severe,
    _ => strong ? WarningLevel.moderate : WarningLevel.mild, // (no rating: not more than that)
  };

  /// How strong [rating] lets a title be: 0 all ages, 1 parental guidance, 2 teens, 3 adults,
  /// 4 adults only; null when it isn't known.
  static int? ratingTier(String? rating) {
    final c = (rating ?? '').trim().toUpperCase().replaceAll(' ', '');
    if (c.isEmpty || c == 'NR' || c == 'UNRATED') return null;
    const tiers = {
      'G': 0, 'TV-Y': 0, 'TV-G': 0, 'U': 0, '0': 0, 'AL': 0,
      'PG': 1, 'TV-Y7': 1, 'TV-Y7-FV': 1, 'TV-PG': 1, '6': 1, '7': 1,
      'PG-13': 2, 'TV-14': 2, '12': 2, '12A': 2, '13': 2, '14': 2, '13+': 2, '14+': 2,
      'R': 3, 'TV-MA': 3, '15': 3, '16': 3, '16+': 3, '18': 3, '18+': 3, 'MA15+': 3, 'M18': 3,
      'NC-17': 4, 'X': 4, 'R18+': 4,
    };
    return tiers[c];
  }
}
