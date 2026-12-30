import '../anime/anilist.dart' show Anime;
import '../catalog/tmdb.dart' show Media;

enum MediaKind { movie, show, anime }

/// A title (and episode) as the tracking services need it: its ids, name and year. Small
/// enough to wait in the outbox.
class MediaRef {
  const MediaRef({
    required this.kind,
    required this.key,
    required this.title,
    this.year,
    this.tmdb,
    this.imdb,
    this.anilist,
    this.mal,
    this.season,
    this.episode,
    this.film = false,
    this.single = false,
  });

  final MediaKind kind;
  final String key; // Vyse's own key for the title (Media.key)
  final String title;
  final int? year;
  final int? tmdb; // films and shows
  final String? imdb; // a metadata addon's title known by its IMDb id ("tt0944947")
  final int? anilist; // anime
  final int? mal;
  final int? season; // shows (TMDB numbering)
  final int? episode; // shows; anime: counted straight through (a film is 1)
  final bool film; // an anime film
  final bool single; // the same, going by the title alone (marked or listed, not played)

  /// An anime film, however it's known.
  bool get isFilm => film || single;

  /// This exact episode (or the film).
  String get itemKey => '$key/${season ?? ''}/${episode ?? ''}';

  /// An addon title's IMDb id, which Trakt and Simkl both know titles by.
  static String? _imdbOf(Media media) {
    final own = media.addonId;
    return own != null && RegExp(r'^tt\d+$').hasMatch(own) ? own : null;
  }

  /// Whether the services can tell which title [media] is: a TMDB title, an addon title matched
  /// to TMDB, or one known by its IMDb id.
  static bool known(Media media) => media.anime || media.tmdbKnown || _imdbOf(media) != null;

  /// What the player is playing: an anime from AniList when [anime] is given (or [media] is
  /// one), else a TMDB film, or a TMDB show's episode (null without one). A title from a
  /// metadata addon counts once it is matched to TMDB or goes by an IMDb id (null otherwise),
  /// and an episode of one only where its addon numbers episodes as TMDB does (IMDb's and
  /// TMDB's own ids; not Kitsu's).
  static MediaRef? playing(Media media, {Anime? anime, int? season, int? episode}) {
    if (anime == null && media.isAddon) {
      final own = media.addonId!;
      if (!known(media) || (media.isTv && !own.startsWith('tt') && !own.startsWith('tmdb:'))) return null;
    }
    if (anime != null || media.anime) {
      final n = episode ?? (anime?.isMovie ?? !media.isTv ? 1 : null);
      if (n == null) return null;
      return MediaRef(
        kind: MediaKind.anime,
        key: media.key,
        title: anime?.title ?? media.title,
        year: anime?.year ?? int.tryParse(media.year ?? ''),
        anilist: anime?.id ?? media.id,
        mal: anime?.idMal,
        episode: n,
        film: anime?.isMovie ?? false,
        single: anime == null && !media.isTv,
      );
    }
    if (media.isTv && (season == null || episode == null)) return null;
    return MediaRef(
      kind: media.isTv ? MediaKind.show : MediaKind.movie,
      key: media.key,
      title: media.title,
      year: int.tryParse(media.year ?? ''),
      tmdb: media.tmdbKnown ? media.id : null,
      imdb: _imdbOf(media),
      season: media.isTv ? season : null,
      episode: media.isTv ? episode : null,
    );
  }

  /// A whole title (My List, History).
  static MediaRef whole(Media media) => MediaRef(
    kind: media.anime ? MediaKind.anime : (media.isTv ? MediaKind.show : MediaKind.movie),
    key: media.key,
    title: media.title,
    year: int.tryParse(media.year ?? ''),
    tmdb: media.anime || !media.tmdbKnown ? null : media.id,
    imdb: media.anime ? null : _imdbOf(media),
    anilist: media.anime ? media.id : null,
    single: media.anime && !media.isTv,
  );

  Map<String, dynamic> toJson() => {
    'k': kind.name,
    'key': key,
    't': title,
    'y': ?year,
    'tmdb': ?tmdb,
    'imdb': ?imdb,
    'al': ?anilist,
    'mal': ?mal,
    's': ?season,
    'e': ?episode,
    if (film) 'f': true,
    if (single) 'o': true,
  };

  static MediaRef? fromJson(Object? j) {
    if (j is! Map) return null;
    try {
      int? i(String k) => (j[k] as num?)?.toInt();
      return MediaRef(
        kind: MediaKind.values.byName(j['k'] as String),
        key: j['key'] as String,
        title: '${j['t'] ?? ''}',
        year: i('y'),
        tmdb: i('tmdb'),
        imdb: j['imdb'] is String ? j['imdb'] as String : null,
        anilist: i('al'),
        mal: i('mal'),
        season: i('s'),
        episode: i('e'),
        film: j['f'] == true,
        single: j['o'] == true,
      );
    } catch (_) {
      return null;
    }
  }
}
