// Seanime-inspired InSight character-timing matcher (mirrors internal/videocore/insight.go):
// parses ASS Dialogue actor/text lines and SRT/VTT cues, then ranks AniList characters active
// or mentioned within a playback timestamp window.

import 'package:flutter/foundation.dart';

@immutable
class InSightCharacter {
  const InSightCharacter({
    required this.id,
    required this.name,
    this.role = '',
    this.image = '',
    this.aliases = const [],
  });

  final int id;
  final String name;
  final String role;
  final String image;
  final List<String> aliases;

  /// Normalized distinct tokens (`len >= 3`) used for actor/dialogue matching.
  List<String> get tokens {
    final seen = <String>{};
    for (final raw in [name, ...aliases]) {
      final clean = raw.toLowerCase().trim();
      if (clean.length >= 3) seen.add(clean);
      for (final part in clean.split(RegExp(r'[\s,.-]+'))) {
        if (part.length >= 3) seen.add(part);
      }
    }
    return seen.toList();
  }
}

@immutable
class InSightCue {
  const InSightCue({
    required this.startMs,
    required this.endMs,
    required this.text,
    this.actor = '',
  });

  final int startMs;
  final int endMs;
  final String text;
  final String actor;
}

@immutable
class InSightMatch {
  const InSightMatch({
    required this.character,
    required this.score,
    required this.reason,
  });

  final InSightCharacter character;
  final int score;
  final String reason; // 'speaker' | 'mention'
}

abstract final class AnimeInSight {
  static final _assTime = RegExp(r'^(\d+):(\d{2}):(\d{2})\.(\d{2,3})$');
  static final _srtRange = RegExp(r'(\d{1,2}:\d{2}:\d{2}|\d{2}:\d{2})[,.](\d{1,3})\s*-->\s*(\d{1,2}:\d{2}:\d{2}|\d{2}:\d{2})[,.](\d{1,3})');

  static int? _parseAssMs(String raw) {
    final m = _assTime.firstMatch(raw.trim());
    if (m == null) return null;
    final h = int.parse(m[1]!);
    final min = int.parse(m[2]!);
    final s = int.parse(m[3]!);
    final fracStr = m[4]!;
    final frac = fracStr.length == 2 ? int.parse(fracStr) * 10 : int.parse(fracStr);
    return ((h * 60 + min) * 60 + s) * 1000 + frac;
  }

  static int _parseClockMs(String hms, String msStr) {
    final parts = hms.split(':').map(int.parse).toList();
    final (h, m, s) = parts.length == 3 ? (parts[0], parts[1], parts[2]) : (0, parts[0], parts[1]);
    final ms = msStr.length == 1 ? int.parse(msStr) * 100 : (msStr.length == 2 ? int.parse(msStr) * 10 : int.parse(msStr));
    return ((h * 60 + m) * 60 + s) * 1000 + ms;
  }

  /// Parses ASS, SRT, or WebVTT subtitle text into timestamped [InSightCue] entries.
  static List<InSightCue> parseCues(String subtitleText) {
    final lines = subtitleText.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
    final cues = <InSightCue>[];

    if (subtitleText.contains('[Events]') || lines.any((l) => l.startsWith('Dialogue:'))) {
      for (final raw in lines) {
        if (!raw.startsWith('Dialogue:')) continue;
        final parts = raw.substring(9).split(',');
        if (parts.length < 10) continue;
        final start = _parseAssMs(parts[1]);
        final end = _parseAssMs(parts[2]);
        if (start == null || end == null) continue;
        final actor = parts[4].trim();
        final body = parts.sublist(9).join(',').replaceAll(RegExp(r'\{[^}]*\}'), '').replaceAll(r'\N', ' ').trim();
        if (body.isNotEmpty || actor.isNotEmpty) {
          cues.add(InSightCue(startMs: start, endMs: end, text: body, actor: actor));
        }
      }
      return cues;
    }

    for (var i = 0; i < lines.length; i++) {
      final m = _srtRange.firstMatch(lines[i]);
      if (m == null) continue;
      final start = _parseClockMs(m[1]!, m[2]!);
      final end = _parseClockMs(m[3]!, m[4]!);
      final buf = <String>[];
      var j = i + 1;
      while (j < lines.length && lines[j].trim().isNotEmpty) {
        buf.add(lines[j].replaceAll(RegExp(r'<[^>]+>'), '').trim());
        j++;
      }
      final body = buf.join(' ').trim();
      if (body.isNotEmpty) {
        cues.add(InSightCue(startMs: start, endMs: end, text: body));
      }
      i = j;
    }
    return cues;
  }

  /// Returns characters speaking or mentioned within `[positionMs - windowMs, positionMs + windowMs]`.
  static List<InSightMatch> activeAt({
    required List<InSightCharacter> characters,
    required List<InSightCue> cues,
    required int positionMs,
    int windowMs = 15000,
    int limit = 6,
  }) {
    final lo = positionMs - windowMs;
    final hi = positionMs + windowMs;
    final near = [for (final c in cues) if (c.endMs >= lo && c.startMs <= hi) c];
    if (near.isEmpty || characters.isEmpty) return const [];

    final matches = <InSightMatch>[];
    for (final ch in characters) {
      final toks = ch.tokens;
      if (toks.isEmpty) continue;
      var score = 0;
      var spoke = false;
      for (final cue in near) {
        final actorLower = cue.actor.toLowerCase();
        final textLower = cue.text.toLowerCase();
        for (final tok in toks) {
          if (actorLower.isNotEmpty && actorLower.contains(tok)) {
            score += 4;
            spoke = true;
            break;
          }
          if (RegExp('\\b${RegExp.escape(tok)}\\b').hasMatch(textLower)) {
            score += 2;
            break;
          }
        }
      }
      if (score > 0) {
        matches.add(InSightMatch(
          character: ch,
          score: score,
          reason: spoke ? 'speaker' : 'mention',
        ));
      }
    }
    matches.sort((a, b) => b.score.compareTo(a.score));
    return matches.take(limit).toList();
  }
}
