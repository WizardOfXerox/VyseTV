// What the player asks TMDB about a title once, when it opens: its ratings (with the content
// descriptors ratings boards publish, for the content warning), its IMDb id and its own language (for the
// sources' country tags and for finding servers in your language). One request per title,
// kept while the app runs.

import 'tmdb.dart';

class TitleFacts {
  TitleFacts._();

  static final _cache = <String, Future<Map<String, dynamic>>>{};

  /// TMDB's details of [m] with its ratings appended. Fails like [Tmdb.get]; a failure isn't
  /// kept, so the next ask tries again.
  static Future<Map<String, dynamic>> of(Media m) {
    final key = '${m.isTv ? 'tv' : 'movie'}/${m.id}';
    return _cache.putIfAbsent(key, () {
      final f = Tmdb.get('/$key', {'append_to_response': m.isTv ? 'content_ratings,external_ids' : 'release_dates,external_ids'});
      f.catchError((Object _) {
        _cache.remove(key);
        return const <String, dynamic>{};
      });
      return f;
    });
  }

  /// Whether [m] is a TMDB title these can be asked about.
  static bool asks(Media m) => !m.anime && !m.isAddon && m.id > 0;

  /// [m]'s own language, as TMDB writes it ('en', 'ko', 'hi'); null when it isn't known.
  static Future<String?> language(Media m) async {
    if (!asks(m)) return null;
    try {
      final l = (await of(m))['original_language'];
      return l is String && l.isNotEmpty ? l : null;
    } catch (_) {
      return null;
    }
  }
}
