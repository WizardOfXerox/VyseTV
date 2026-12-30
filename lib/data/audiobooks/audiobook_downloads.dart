// Audiobooks in Downloads: a book's chapters queued for download, one sound file each in a folder
// of the book's own (Audiobooks/<book>/01 - <chapter>.mp3), which can be copied to a phone or a
// player as it is. The player reads a chapter from this device when it is here, and a saved book
// opens from Downloads with no internet.

import '../../models/audiobook/audiobook_model.dart';
import '../downloads/downloads.dart';
import 'audiobook_player.dart';

/// Queues the chapters of [book] at [which] (all of them, by default), in order. Gives how many
/// were new to Downloads.
Future<int> downloadBook(Audiobook book, List<AudiobookChapter> chapters, {Iterable<int>? which}) => Downloads.instance.addAll([
  for (final i in which ?? Iterable<int>.generate(chapters.length))
    DownloadRequest(
      title: book.title,
      kind: DownloadKind.audiobook,
      url: chapters[i].url,
      headers: chapters[i].httpHeaders ?? const {},
      detail: chapters[i].title,
      poster: book.coverImage,
      meta: {'book': AudiobookPlayer.bookJson(book), 'chapter': i, 'chapters': chapters.length},
    ),
]);

/// The audiobook chapters in Downloads, by book, each book's in order.
Map<String, List<DownloadItem>> savedBooks() {
  final out = <String, List<DownloadItem>>{};
  for (final d in Downloads.instance.items) {
    if (d.bookId case final String id) out.putIfAbsent(id, () => []).add(d);
  }
  for (final list in out.values) {
    list.sort((a, b) => (a.bookChapter ?? 0).compareTo(b.bookChapter ?? 0));
  }
  return out;
}

/// The book a saved chapter is from.
Audiobook bookOf(DownloadItem d) => AudiobookPlayer.bookFrom(Map<String, dynamic>.from(d.meta['book'] as Map));

/// A saved book's chapters, as many as the book has: one that isn't here has no address (the
/// player looks it up when it comes to it).
List<AudiobookChapter> chaptersOf(List<DownloadItem> saved) {
  final there = {for (final d in saved) d.bookChapter: d};
  final last = saved.map((d) => d.bookChapter ?? 0).fold(0, (a, b) => a > b ? a : b);
  final count = (saved.first.meta['chapters'] as num?)?.toInt() ?? 0;
  return [
    for (var i = 0; i < (count > last ? count : last + 1); i++)
      AudiobookChapter(title: there[i]?.detail ?? 'Chapter ${i + 1}', url: there[i]?.url ?? '', httpHeaders: there[i]?.headers),
  ];
}
