// Downloads kept apart by what they are (lib/data/downloads/download_shelves.dart).
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/downloads/download_shelves.dart';
import 'package:vyse_tv/data/downloads/downloads.dart';

var _n = 0;
DownloadItem _item(String kind, String title, String detail, {String state = 'done', Map<String, Object?> meta = const {}, int pos = 0, int dur = 0, int total = 100, int received = 100}) => DownloadItem.fromJson({
  'id': 'i${++_n}', 'title': title, 'detail': detail, 'kind': kind, 'url': 'u$_n', 'path': 'p$_n', 'state': state, 'meta': meta, 'pos': pos, 'dur': dur, 'total': total, 'received': received, //
  'added': DateTime(2026).subtract(Duration(minutes: _n)).toIso8601String(),
})!;

void main() {
  test('each goes on its own shelf, by what was kept with it or by how its line reads', () {
    expect(shelfOf(_item('file', 'A film', '2024')), Shelf.films);
    expect(shelfOf(_item('torrent', 'A pasted link', '')), Shelf.films);
    expect(shelfOf(_item('hls', 'A show', 'S01E02 · The name')), Shelf.shows);
    expect(shelfOf(_item('hls', 'A show', 'something', meta: {'lookup': {'tmdb': 1, 'tv': true, 'season': 1, 'episode': 3}})), Shelf.shows);
    expect(shelfOf(_item('file', 'A film', '2024', meta: {'lookup': {'tmdb': 1, 'tv': false}})), Shelf.films);
    expect(shelfOf(_item('hls', 'An anime', 'E05', meta: {'anime': true})), Shelf.anime);
    expect(shelfOf(_item('music', 'A song', 'S01E02')), Shelf.music);
    expect(shelfOf(_item('manga', 'A manga', 'Chapter 3')), Shelf.manga);
    expect(shelfOf(_item('hls', 'A book', 'One', meta: {'book': {'uuid': 'b'}, 'chapter': 0})), Shelf.audiobooks);
  });

  test('a show is one thing, its episodes in order whatever order they came in', () {
    final sets = savedSets([_item('file', 'Show', 'S02E01'), _item('file', 'Show', 'S01E10 · Ten'), _item('file', 'show ', 'S01E02'), _item('file', 'Other', 'S01E01')]);
    expect(sets, hasLength(2));
    expect([for (final d in sets.first.items) d.detail], ['S01E02', 'S01E10 · Ten', 'S02E01']);
    expect(episodeOf(sets.first.items[1]), (season: 1, number: 10, name: 'Ten'));
    expect(sets.first.single, isFalse);
  });

  test('what to play next: where you stopped, else after the last you finished, else the first', () {
    SavedSet show(List<int> pos) => savedSets([for (final (i, p) in pos.indexed) _item('file', 'Show', 'S01E0${i + 1}', dur: 1000000, pos: p)]).single;
    expect(show([0, 0, 0]).next!.detail, 'S01E01');
    expect(show([1000000, 400000, 0]).next!.detail, 'S01E02');
    expect(show([1000000, 990000, 0]).next!.detail, 'S01E03');
    expect(show([1000000, 1000000, 1000000]).next!.detail, 'S01E01');
  });

  test('what is coming: a show as one line, songs together, what stopped last', () {
    final sets = savedSets([
      _item('file', 'Film', '2024', state: 'failed'),
      _item('file', 'Show', 'S01E01'),
      _item('file', 'Show', 'S01E02', state: 'paused'),
      _item('file', 'Show', 'S01E03', state: 'paused'),
      _item('music', 'One', 'x', state: 'paused'),
      _item('music', 'Two', 'x', state: 'paused'),
    ]);
    final coming = comingOf(sets);
    expect({for (final c in coming) c.set?.title ?? c.key: c.items.length}, {'Film': 1, 'Show': 2, 'songs': 2});
    expect(coming.firstWhere((c) => c.set?.title == 'Show').set!.progress, closeTo(1, .01));
  });
}
