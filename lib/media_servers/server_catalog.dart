// Your own servers and the catalog, joined (a request of 2027-01-01): what is on your Plex,
// Jellyfin or Emby server shows on Home and opens VyseTV's own title page, and a title page
// says when one of your servers has the title and plays it from there.
//
// The two are matched by the numbers the server keeps for a title (TMDB's, IMDb's, TheTVDB's),
// never by its name alone. Nothing about your library leaves the device but those numbers, to
// TMDB, as for any title page. What you watch from a server still counts on the server only.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/catalog/tmdb.dart';
import '../data/sources/addons.dart' show Addons;
import 'media/media_item.dart';
import 'media/media_kind.dart';
import 'media/media_server_client.dart';
import 'media_servers.dart';
import 'utils/external_ids.dart';

/// A title on one of your servers.
typedef OnServer = ({MediaServer server, MediaServerClient client, MediaItem item});

abstract final class ServerCatalog {
  static const _patience = Duration(seconds: 12);

  static bool _video(MediaItem m) => const {MediaKind.movie, MediaKind.show, MediaKind.season, MediaKind.episode}.contains(m.kind);

  /// What you are in the middle of on [s].
  static Future<List<OnServer>> resume(MediaServer s) async {
    final c = await MediaServers.instance.client(s);
    final items = await c.fetchContinueWatching(count: 24).timeout(_patience);
    return [for (final m in items) if (_video(m)) (server: s, client: c, item: m)];
  }

  /// What was added to [s] last, films and shows together, each title once.
  static Future<List<OnServer>> recent(MediaServer s) async {
    final c = await MediaServers.instance.client(s);
    final hubs = await c.fetchGlobalHubs(includePlaybackHubs: false).timeout(_patience);
    final lists = [
      for (final h in hubs)
        if ('${h.identifier ?? ''} ${h.id} ${h.title}'.toLowerCase().replaceAll(RegExp('[^a-z]'), '').contains('recentlyadded')) h.items.where(_video).toList(),
    ];
    // (the server has no such lists, or words of its own for them: what it does offer)
    if (lists.isEmpty) lists.addAll([for (final h in hubs) h.items.where(_video).toList()]);
    final out = <OnServer>[], seen = <String>{};
    for (var i = 0; lists.any((l) => i < l.length) && out.length < 30; i++) {
      for (final l in lists) {
        if (i < l.length && seen.add(_titleId(l[i]))) out.add((server: s, client: c, item: l[i]));
      }
    }
    return out;
  }

  /// The film or show [m] is (an episode's or a season's show).
  static String _titleId(MediaItem m) => switch (m.kind) {
    MediaKind.episode => m.grandparentId ?? m.id,
    MediaKind.season => m.parentId ?? m.id,
    _ => m.id,
  };

  // ── from a server to the catalog ──

  static final _media = <String, Future<Media?>>{};

  /// The catalog's title for what [on] is, or null: the server has no number for it that TMDB
  /// knows, TMDB is off or out of reach.
  static Future<Media?> mediaOf(OnServer on) {
    final key = '${on.server.key}/${_titleId(on.item)}';
    return _media[key] ??= _mediaOf(on).then((m) {
      if (m == null) _media.remove(key);
      return m;
    });
  }

  static Future<Media?> _mediaOf(OnServer on) async {
    if (!Addons.tmdbOn) return null;
    try {
      final ids = await on.client.fetchExternalIds(_titleId(on.item)).timeout(const Duration(seconds: 6));
      final tv = on.item.kind != MediaKind.movie;
      final id = ids.tmdb ?? await _tmdbBy(ids, tv);
      if (id == null) return null;
      final j = await Tmdb.get('/${tv ? 'tv' : 'movie'}/$id', const {}).timeout(const Duration(seconds: 6));
      final genres = [for (final g in (j['genres'] is List ? j['genres'] as List : const [])) if (g is Map && g['id'] is int) g['id'] as int];
      return j['id'] == id ? Media.fromJson({...j, 'genre_ids': genres}, tv: tv) : null;
    } catch (_) {
      return null;
    }
  }

  static Future<int?> _tmdbBy(ExternalIds ids, bool tv) async {
    for (final (id, source) in [(ids.imdb, 'imdb_id'), (ids.tvdb?.toString(), 'tvdb_id')]) {
      if (id == null) continue;
      final hits = (await Tmdb.get('/find/$id', {'external_source': source}))[tv ? 'tv_results' : 'movie_results'];
      if (hits is List && hits.isNotEmpty && hits.first is Map && (hits.first as Map)['id'] is int) return (hits.first as Map)['id'] as int;
    }
    return null;
  }

  // ── from the catalog to your servers ──

  static final _found = <String, (DateTime, Future<List<OnServer>>)>{};

  /// [m] on your servers, one each. Asked again after ten minutes, or when your servers change.
  static Future<List<OnServer>> find(Media m, {String? originalTitle}) async {
    if (m.anime || m.isAddon || m.id <= 0) return const [];
    await MediaServers.instance.load();
    final servers = MediaServers.instance.servers;
    if (servers.isEmpty) return const [];
    final key = '${m.key}|${servers.map((s) => s.key).join('|')}';
    final had = _found[key];
    if (had != null && DateTime.now().difference(had.$1) < const Duration(minutes: 10)) return had.$2;
    final ask = Future.wait([for (final s in servers) _on(s, m, originalTitle)]).then((l) => [for (final x in l) ?x]);
    _found[key] = (DateTime.now(), ask);
    return ask;
  }

  static Future<OnServer?> _on(MediaServer s, Media m, String? originalTitle) async {
    try {
      final c = await MediaServers.instance.client(s).timeout(const Duration(seconds: 30));
      final hits = await c
          .findByExternalIds(
            ExternalIds(tmdb: m.id),
            kind: m.isTv ? MediaKind.show : MediaKind.movie,
            titles: {m.title, ?originalTitle}.toList(),
            year: int.tryParse(m.year ?? ''),
          )
          .timeout(_patience);
      final item = hits?.firstOrNull;
      return item == null ? null : (server: s, client: c, item: item);
    } catch (_) {
      return null;
    }
  }

  /// For tests: nothing remembered.
  @visibleForTesting
  static void debugForget() {
    _media.clear();
    _found.clear();
  }
}
