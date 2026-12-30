// Field-level metadata overrides and provider version locking modeled after Caye's
// `Versions -> Use this version` workflow:
// - Users can lock individual fields (`title`, `synopsis`, `posterUrl`, `backdropUrl`,
//   `year`, `genres`, `rating`) to a manual edit or a specific provider's value.
// - Locked fields survive automatic metadata refreshes until explicitly reset.
// - Optimistic revision counter flags concurrent edits so unsaved values are not overwritten.

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Standard metadata field names supporting field-level lock/override.
enum MetadataField {
  title,
  synopsis,
  posterUrl,
  backdropUrl,
  year,
  genres,
  rating,
}

/// A single locked value along with provenance metadata.
class LockedMetadataField {
  const LockedMetadataField({
    required this.value,
    required this.source,
    required this.lockedAtMs,
  });

  final Object? value; // String, int, double, or List<String>
  final String source; // e.g. 'manual', 'tmdb', 'tvdb', 'anilist', 'fanarttv'
  final int lockedAtMs;

  Map<String, Object?> toJson() => {
        'v': value,
        's': source,
        't': lockedAtMs,
      };

  static LockedMetadataField? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final src = raw['s'];
    final ts = raw['t'];
    if (src is! String || ts is! num) return null;
    return LockedMetadataField(
      value: raw['v'],
      source: src,
      lockedAtMs: ts.toInt(),
    );
  }
}

/// Persisted override record for a single media item (`mediaKey`).
class MediaMetadataOverrides {
  const MediaMetadataOverrides({
    required this.revision,
    required this.fields,
  });

  final int revision;
  final Map<MetadataField, LockedMetadataField> fields;

  bool get isEmpty => fields.isEmpty;

  LockedMetadataField? operator [](MetadataField field) => fields[field];

  Map<String, Object?> toJson() => {
        'rev': revision,
        'f': {
          for (final e in fields.entries) e.key.name: e.value.toJson(),
        },
      };

  static MediaMetadataOverrides? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final rev = (raw['rev'] as num?)?.toInt() ?? 1;
    final fieldsRaw = raw['f'];
    if (fieldsRaw is! Map) return null;
    final parsed = <MetadataField, LockedMetadataField>{};
    for (final e in fieldsRaw.entries) {
      MetadataField? field;
      for (final f in MetadataField.values) {
        if (f.name == e.key) {
          field = f;
          break;
        }
      }
      if (field == null) continue;
      final item = LockedMetadataField.fromJson(e.value);
      if (item != null) parsed[field] = item;
    }
    return MediaMetadataOverrides(revision: rev, fields: parsed);
  }
}

/// Pure result of merging fresh provider metadata with locked user/provider overrides.
class MetadataSnapshot {
  const MetadataSnapshot({
    this.title,
    this.synopsis,
    this.posterUrl,
    this.backdropUrl,
    this.year,
    this.genres,
    this.rating,
  });

  final String? title;
  final String? synopsis;
  final String? posterUrl;
  final String? backdropUrl;
  final int? year;
  final List<String>? genres;
  final double? rating;
}

/// Applies locked field overrides on top of [fresh] without altering unlocked fields.
MetadataSnapshot applyMetadataOverrides(
  MetadataSnapshot fresh,
  MediaMetadataOverrides? overrides,
) {
  if (overrides == null || overrides.isEmpty) return fresh;
  String? str(MetadataField f, String? fallback) {
    final locked = overrides[f];
    return locked == null ? fallback : (locked.value is String ? locked.value as String : fallback);
  }

  int? intVal(MetadataField f, int? fallback) {
    final locked = overrides[f];
    return locked == null ? fallback : (locked.value is num ? (locked.value as num).toInt() : fallback);
  }

  double? doubleVal(MetadataField f, double? fallback) {
    final locked = overrides[f];
    return locked == null ? fallback : (locked.value is num ? (locked.value as num).toDouble() : fallback);
  }

  List<String>? listVal(MetadataField f, List<String>? fallback) {
    final locked = overrides[f];
    if (locked == null) return fallback;
    final raw = locked.value;
    if (raw is List) {
      return [for (final item in raw) '$item'];
    }
    return fallback;
  }

  return MetadataSnapshot(
    title: str(MetadataField.title, fresh.title),
    synopsis: str(MetadataField.synopsis, fresh.synopsis),
    posterUrl: str(MetadataField.posterUrl, fresh.posterUrl),
    backdropUrl: str(MetadataField.backdropUrl, fresh.backdropUrl),
    year: intVal(MetadataField.year, fresh.year),
    genres: listVal(MetadataField.genres, fresh.genres),
    rating: doubleVal(MetadataField.rating, fresh.rating),
  );
}

/// True when another editor or refresh changed the item since the form opened.
bool detectMetadataConflict(int expectedRevision, int currentRevision) =>
    expectedRevision != currentRevision;

/// Persistent store of field-level metadata locks.
class MetadataOverrideStore {
  MetadataOverrideStore._();

  static const _prefKey = 'catalog.metadata_overrides.v1';
  static Map<String, MediaMetadataOverrides> _records = {};
  static bool _loaded = false;

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final next = <String, MediaMetadataOverrides>{};
      for (final e in decoded.entries) {
        if (e.key is! String) continue;
        final rec = MediaMetadataOverrides.fromJson(e.value);
        if (rec != null && !rec.isEmpty) next[e.key as String] = rec;
      }
      _records = next;
    } catch (_) {}
  }

  static MediaMetadataOverrides? forItem(String mediaKey) => _records[mediaKey];

  static int revisionOf(String mediaKey) => _records[mediaKey]?.revision ?? 0;

  /// Locks [field] to [value] from [source]. Returns `false` if [expectedRevision] conflicts.
  static Future<bool> lockField(
    String mediaKey,
    MetadataField field,
    Object? value, {
    String source = 'manual',
    int? expectedRevision,
    int? nowMs,
  }) async {
    final current = _records[mediaKey];
    final currentRev = current?.revision ?? 0;
    if (expectedRevision != null && detectMetadataConflict(expectedRevision, currentRev)) {
      return false;
    }
    final fields = Map<MetadataField, LockedMetadataField>.from(current?.fields ?? const {});
    fields[field] = LockedMetadataField(
      value: value,
      source: source,
      lockedAtMs: nowMs ?? DateTime.now().millisecondsSinceEpoch,
    );
    _records[mediaKey] = MediaMetadataOverrides(revision: currentRev + 1, fields: fields);
    await _persist();
    return true;
  }

  /// Unlocks a single field so automatic refreshes can update it again.
  static Future<void> resetField(String mediaKey, MetadataField field) async {
    final current = _records[mediaKey];
    if (current == null || !current.fields.containsKey(field)) return;
    final fields = Map<MetadataField, LockedMetadataField>.from(current.fields)..remove(field);
    if (fields.isEmpty) {
      _records.remove(mediaKey);
    } else {
      _records[mediaKey] = MediaMetadataOverrides(revision: current.revision + 1, fields: fields);
    }
    await _persist();
  }

  static Future<void> resetAll(String mediaKey) async {
    if (_records.remove(mediaKey) != null) {
      await _persist();
    }
  }

  static Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefKey,
        jsonEncode({for (final e in _records.entries) e.key: e.value.toJson()}),
      );
    } catch (_) {}
  }

  static void debugReset() {
    _records = {};
    _loaded = true;
  }
}
