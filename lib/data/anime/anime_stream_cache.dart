// Seanime-inspired strict Sub/Dub-isolated cache keys for anime episode and stream lookups
// (mirrors internal/onlinestream/repository_actions.go: "{mediaId}${provider}${dubbed}").

/// Builds a canonical cache key that keeps Sub and Dub entries strictly separate.
String animeStreamCacheKey({
  required int mediaId,
  required String provider,
  required bool dubbed,
  int? episode,
}) {
  final cleanProvider = provider.trim().toLowerCase();
  final base = '$mediaId\$$cleanProvider\$$dubbed';
  return episode == null ? base : '$base\$$episode';
}

/// Bounded in-memory TTL cache keyed by [animeStreamCacheKey] so Sub and Dub streams never collide.
class AnimeStreamCache<T> {
  AnimeStreamCache({
    this.maxEntries = 120,
    this.ttl = const Duration(minutes: 20),
  });

  final int maxEntries;
  final Duration ttl;
  final _entries = <String, ({T value, DateTime expiresAt})>{};

  T? get({
    required int mediaId,
    required String provider,
    required bool dubbed,
    int? episode,
    DateTime? now,
  }) {
    final key = animeStreamCacheKey(mediaId: mediaId, provider: provider, dubbed: dubbed, episode: episode);
    final hit = _entries[key];
    if (hit == null) return null;
    if ((now ?? DateTime.now()).isAfter(hit.expiresAt)) {
      _entries.remove(key);
      return null;
    }
    return hit.value;
  }

  void put({
    required int mediaId,
    required String provider,
    required bool dubbed,
    int? episode,
    required T value,
    DateTime? now,
  }) {
    final key = animeStreamCacheKey(mediaId: mediaId, provider: provider, dubbed: dubbed, episode: episode);
    _entries.remove(key);
    _entries[key] = (value: value, expiresAt: (now ?? DateTime.now()).add(ttl));
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  void clear() => _entries.clear();
  int get length => _entries.length;
}
