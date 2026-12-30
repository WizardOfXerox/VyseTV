// Harbor-inspired stream trust, fake/stub size-floor filtering, and trusted release-group
// scoring (mirrors harbor-core/src/trust.rs and harbor-core/src/scoring.rs).

import 'package:flutter/foundation.dart';

enum StreamTrustKind { movie, episode, animeEpisode }

enum StreamTrustLevel { trusted, normal, suspicious, stub }

@immutable
class StreamTrustVerdict {
  const StreamTrustVerdict({
    required this.level,
    required this.scoreDelta,
    this.reasons = const [],
  });

  final StreamTrustLevel level;
  final int scoreDelta;
  final List<String> reasons;

  bool get isBad => level == StreamTrustLevel.stub || level == StreamTrustLevel.suspicious;
}

/// Curated subset of high-reputation movie/TV/anime release groups from harbor-core/src/scoring.rs.
const Set<String> trustedReleaseGroups = {
  'subsplease',
  'erai-raws',
  'erai',
  'judas',
  'ember',
  'asw',
  'dkb',
  'commie',
  'coalgirls',
  'gjm',
  'mtbb',
  'scryous',
  'flux',
  'ntb',
  'framestor',
  'epsil0n',
  'epsilon',
  'tigole',
  'qxr',
  'rarbg',
  'ctrlhd',
  'don',
  'tayto',
  'cmrg',
  'cinephiles',
  'hdt',
  'successfulcrab',
};

/// Groups known for ultra-aggressive/lossy re-encodes that should rank below trusted encodes.
const Set<String> lossyReleaseGroups = {
  'yify',
  'yts',
  'yts.mx',
  'yts.am',
  'yts.lt',
  'etrg',
  'etvhd',
};

const int tinyStubFloorBytes = 5 * 1024 * 1024; // 5 MiB

/// Minimum plausible byte size for a legitimate non-CAM release by resolution and media type.
int minimumPlausibleBytes({
  required StreamTrustKind kind,
  required int height,
  bool inTheaterWindow = false,
}) {
  final scale = switch (kind) {
    StreamTrustKind.movie => inTheaterWindow ? 0.55 : 1.0,
    StreamTrustKind.episode => 0.30,
    StreamTrustKind.animeEpisode => 0.16,
  };
  final baseMb = switch (height) {
    >= 2160 => 1800,
    >= 1440 => 900,
    >= 1080 => 450,
    >= 720 => 220,
    >= 480 => 100,
    _ => 80,
  };
  final floor = (baseMb * scale * 1024 * 1024).round();
  return floor < tinyStubFloorBytes ? tinyStubFloorBytes : floor;
}

/// Evaluates whether a candidate stream size / release group looks trustworthy, suspicious, or a stub.
/// [siblingSizes] optionally passes byte sizes of other non-CAM streams at the same resolution
/// to flag extreme corpus outliers (less than 20% of the median size).
StreamTrustVerdict evaluateStreamTrust({
  required StreamTrustKind kind,
  int? sizeBytes,
  int height = 0,
  String releaseGroup = '',
  bool isCam = false,
  bool inTheaterWindow = false,
  List<int> siblingSizes = const [],
}) {
  final reasons = <String>[];
  var score = 0;
  final group = releaseGroup.trim().toLowerCase();

  if (group.isNotEmpty) {
    if (trustedReleaseGroups.contains(group)) {
      score += 20;
      reasons.add('trusted group');
    } else if (lossyReleaseGroups.contains(group)) {
      score -= 10;
      reasons.add('lossy group');
    }
  }

  if (sizeBytes != null && sizeBytes > 0) {
    if (sizeBytes < tinyStubFloorBytes) {
      reasons.add('under 5 MB stub floor');
      return StreamTrustVerdict(
        level: StreamTrustLevel.stub,
        scoreDelta: score - 100,
        reasons: reasons,
      );
    }

    final floor = minimumPlausibleBytes(
      kind: kind,
      height: height,
      inTheaterWindow: inTheaterWindow,
    );
    if (!isCam && sizeBytes < floor) {
      reasons.add('below ${(floor / (1024 * 1024)).round()} MB floor');
      return StreamTrustVerdict(
        level: StreamTrustLevel.suspicious,
        scoreDelta: score - 45,
        reasons: reasons,
      );
    }

    // Corpus outlier check against sibling streams of the same resolution.
    final valid = [for (final s in siblingSizes) if (s >= tinyStubFloorBytes) s]..sort();
    if (!isCam && valid.length >= 3) {
      final median = valid[valid.length ~/ 2];
      if (median > 0 && sizeBytes < (median * 0.20)) {
        reasons.add('size outlier vs peers');
        return StreamTrustVerdict(
          level: StreamTrustLevel.suspicious,
          scoreDelta: score - 35,
          reasons: reasons,
        );
      }
    }
  }

  if (score >= 15) {
    return StreamTrustVerdict(level: StreamTrustLevel.trusted, scoreDelta: score, reasons: reasons);
  }
  return StreamTrustVerdict(level: StreamTrustLevel.normal, scoreDelta: score, reasons: reasons);
}

/// Parses a human size string (e.g. `1.4 GB`, `420 MB`, `12.5 MiB`) into bytes.
int? parseHumanSizeBytes(String text) {
  final m = RegExp(r'(\d+(?:\.\d+)?)\s*(tb|tib|gb|gib|mb|mib|kb|kib)\b', caseSensitive: false).firstMatch(text);
  if (m == null) return null;
  final n = double.tryParse(m.group(1)!);
  if (n == null || n <= 0) return null;
  final unit = m.group(2)!.toLowerCase();
  final mult = switch (unit) {
    'tb' || 'tib' => 1024.0 * 1024 * 1024 * 1024,
    'gb' || 'gib' => 1024.0 * 1024 * 1024,
    'mb' || 'mib' => 1024.0 * 1024,
    _ => 1024.0,
  };
  return (n * mult).round();
}

/// Extracts a release group tag from bracketed anime names (`[SubsPlease] ...`) or trailing `-GROUP`.
String extractReleaseGroup(String releaseName) {
  final lead = RegExp(r'^\[([^\]]+)\]').firstMatch(releaseName.trim())?.group(1)?.trim();
  if (lead != null && lead.isNotEmpty) return lead;
  final cleaned = releaseName.replaceAll(RegExp(r'\.(mkv|mp4|avi|webm)$', caseSensitive: false), '').trim();
  final tail = RegExp(r'-([A-Za-z0-9.]{2,20})$').firstMatch(cleaned)?.group(1)?.trim();
  return tail ?? '';
}
