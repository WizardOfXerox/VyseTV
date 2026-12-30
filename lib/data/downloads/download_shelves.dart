import 'downloads.dart';

/// The kinds of thing Downloads keeps apart, in the order it shows them.
enum Shelf { films, shows, anime, music, manga, novels, audiobooks }

/// An episode: its season (0: numbered straight through), its number, and its name.
typedef SavedEpisode = ({int season, int number, String name});

/// One thing on a shelf: a film, a song, or a show, a series or a book with all of its parts that
/// are here, in order.
class SavedSet {
  SavedSet._(this.key, this.shelf, this.title);
  final String key;
  final Shelf shelf;
  final String title;
  final List<DownloadItem> items = [];

  /// A film or a song: one file, played where it is.
  bool get single => shelf == Shelf.films || shelf == Shelf.music || (shelf == Shelf.anime && items.length == 1 && episodeOf(first) == null);

  DownloadItem get first => items.first;
  String? get cover => items.map((d) => d.poster).whereType<String>().firstOrNull;
  int get size => items.fold(0, (n, d) => n + sizeOf(d));
  DateTime get added => items.map((d) => d.added).reduce((a, b) => a.isAfter(b) ? a : b);

  Iterable<DownloadItem> get ready => items.where((d) => d.state == DownloadState.done);
  List<DownloadItem> get pending => [for (final d in items) if (d.state != DownloadState.done) d];
  bool get moving => items.any(isMoving);

  /// How far all of it is, 0 to 1; null when nothing of what runs can be measured yet.
  double? get progress {
    if (items.length == 1) return items.single.progress;
    return items.fold<double>(0, (n, d) => n + (d.progress ?? 0)) / items.length;
  }

  double get speed => items.fold(0, (n, d) => n + (d.state == DownloadState.running ? d.speed : 0));

  /// What to play or read next: the one you stopped in, else the first after the last you
  /// finished, else the first.
  DownloadItem? get next {
    final here = ready.toList();
    if (here.isEmpty) return null;
    final stopped = here.where(isHalfway).firstOrNull;
    if (stopped != null) return stopped;
    final last = here.lastIndexWhere(isWatched);
    return last >= 0 && last + 1 < here.length ? here[last + 1] : here.first;
  }

  static bool isMoving(DownloadItem d) => d.state == DownloadState.running || d.state == DownloadState.queued;
  static bool isWatched(DownloadItem d) => d.durationMs > 0 && d.positionMs >= d.durationMs * .95;
  static bool isHalfway(DownloadItem d) => d.positionMs > 5000 && !isWatched(d);
  static int sizeOf(DownloadItem d) => d.state == DownloadState.done && d.total > d.received ? d.total : d.received;
}

final _code = RegExp(r'^(?:S(\d+))?E(\d+)(?:\s·\s(.*))?$');

/// The episode [d] is, null for anything else.
SavedEpisode? episodeOf(DownloadItem d) {
  if (d.kind == DownloadKind.music || d.kind == DownloadKind.manga || d.kind == DownloadKind.novel || d.bookId != null) return null;
  final m = _code.firstMatch(d.detail.trim());
  final kept = d.meta['ep'], lookup = d.subtitleLookup;
  int? number(Object? v) => v is num ? v.toInt() : null;
  final n = (kept is Map ? number(kept['e']) : null) ?? int.tryParse(m?[2] ?? '') ?? (lookup?['tv'] == true ? number(lookup!['episode']) : null);
  if (n == null) return null;
  return (
    season: (kept is Map ? number(kept['s']) : null) ?? int.tryParse(m?[1] ?? '') ?? (m == null ? number(lookup?['season']) : null) ?? 0,
    number: n,
    name: (kept is Map ? kept['name'] as String? : null) ?? m?[3] ?? '',
  );
}

Shelf shelfOf(DownloadItem d) {
  if (d.bookId != null) return Shelf.audiobooks;
  if (d.kind == DownloadKind.music) return Shelf.music;
  if (d.kind == DownloadKind.manga) return Shelf.manga;
  if (d.kind == DownloadKind.novel) return Shelf.novels;
  if (d.meta['anime'] == true) return Shelf.anime;
  return episodeOf(d) == null ? Shelf.films : Shelf.shows;
}

/// What [d] is a part of: the same for every episode of a show, chapter of a series or a book.
String setKeyOf(DownloadItem d) {
  if (d.bookId case final String id) return 'book/$id';
  if (d.kind == DownloadKind.manga) {
    final s = d.meta['series'];
    return 'manga/${s is Map ? s['id'] : d.title}';
  }
  if (d.kind == DownloadKind.novel) {
    final n = d.meta['novel'];
    return 'novel/${n is Map ? n['id'] : d.title}';
  }
  final shelf = shelfOf(d);
  return switch (shelf) {
    // (by the name it was saved under: an anime film and a show's episodes alike)
    Shelf.shows || Shelf.anime => '${shelf.name}/${d.title.trim().toLowerCase()}',
    _ => 'one/${d.id}',
  };
}

/// Everything in [items] as the shelves have it, newest first. A show's episodes are in order;
/// a manga series' and a book's are put in theirs by the page that lists them.
List<SavedSet> savedSets(Iterable<DownloadItem> items) {
  final out = <String, SavedSet>{};
  for (final d in items) {
    final key = setKeyOf(d);
    (out[key] ??= SavedSet._(key, shelfOf(d), d.title)).items.add(d);
  }
  for (final s in out.values) {
    if (s.items.length < 2) continue;
    if (s.shelf == Shelf.shows || s.shelf == Shelf.anime) {
      final at = {for (final d in s.items) d: episodeOf(d)};
      s.items.sort((a, b) {
        final x = at[a], y = at[b];
        if (x == null || y == null) return x == null && y == null ? 0 : (x == null ? 1 : -1);
        return x.season != y.season ? x.season.compareTo(y.season) : x.number.compareTo(y.number);
      });
    } else if (s.shelf == Shelf.novels) {
      s.items.sort((a, b) => ((a.meta['index'] as num?)?.toInt() ?? 0).compareTo((b.meta['index'] as num?)?.toInt() ?? 0));
    } else if (s.shelf == Shelf.audiobooks) {
      s.items.sort((a, b) => (a.bookChapter ?? 0).compareTo(b.bookChapter ?? 0));
    }
  }
  return out.values.toList()..sort((a, b) => b.added.compareTo(a.added));
}

/// What is still to come or has stopped, as the top of the page lists it: a show, a series or a
/// book as one line, and songs together when there are several.
List<({String key, SavedSet? set, List<DownloadItem> items})> comingOf(List<SavedSet> sets) {
  final songs = [for (final s in sets) if (s.shelf == Shelf.music) ...s.pending];
  final out = <({String key, SavedSet? set, List<DownloadItem> items})>[
    for (final s in sets)
      if (s.shelf != Shelf.music || songs.length == 1)
        if (s.pending.isNotEmpty) (key: s.key, set: s, items: s.pending),
    if (songs.length > 1) (key: 'songs', set: null, items: songs),
  ];
  // what runs first, then what waits, then what stopped
  int rank(List<DownloadItem> l) => l.any((d) => d.state == DownloadState.running) ? 0 : (l.any((d) => d.state == DownloadState.queued) ? 1 : 2);
  final at = {for (final (i, c) in out.indexed) c.key: i};
  return out..sort((a, b) => rank(a.items) != rank(b.items) ? rank(a.items).compareTo(rank(b.items)) : at[a.key]!.compareTo(at[b.key]!));
}
