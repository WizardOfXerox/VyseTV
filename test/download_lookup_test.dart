import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart';
import 'package:vyse_tv/data/downloads/downloads.dart';
import 'package:vyse_tv/data/downloads/episode_batch.dart';

DownloadItem _item({
  required String id,
  required String title,
  String detail = '',
  String kind = 'file',
  String state = 'done',
  Map<String, Object?> meta = const {},
}) => DownloadItem.fromJson({
  'id': id,
  'title': title,
  'detail': detail,
  'kind': kind,
  'url': 'https://cdn.example.com/$id.mp4',
  'path': '/tmp/$id.mp4',
  'added': DateTime(2026, 6, 1).toIso8601String(),
  'state': state,
  if (meta.isNotEmpty) 'meta': meta,
})!;

void main() {
  test('findDownloadedMovie matches by TMDB lookup id before title/year', () {
    final movie = const Media(id: 550, title: 'Fight Club', isTv: false, year: '1999');
    final wrongYear = _item(
      id: 'm1',
      title: 'Fight Club',
      detail: '2024',
      meta: {'lookup': {'tmdb': 9999, 'tv': false}},
    );
    final byTmdb = _item(
      id: 'm2',
      title: 'Fight Club (Director Cut)',
      detail: '',
      meta: {'lookup': {'tmdb': 550, 'tv': false}},
    );
    final found = findDownloadedMovie(movie, items: [wrongYear, byTmdb]);
    expect(found?.id, 'm2');
  });

  test('findDownloadedMovie falls back to title + year and ignores episodes/manga', () {
    final movie = const Media(id: 1, title: 'Dune', isTv: false, year: '2021');
    final items = [
      _item(id: 'ep', title: 'Dune', detail: 'S01E01 · Pilot'),
      _item(id: 'mg', title: 'Dune', detail: '2021', kind: 'manga'),
      _item(id: 'old', title: 'Dune', detail: '1984'),
      _item(id: 'ok', title: 'Dune', detail: '2021 · 1080p'),
    ];
    expect(findDownloadedMovie(movie, items: items)?.id, 'ok');
  });

  test('findDownloadedEpisode matches by TMDB lookup or SxxExx code', () {
    final show = const Media(id: 1399, title: 'Game of Thrones', isTv: true);
    final items = [
      _item(id: 'e1', title: 'Game of Thrones', detail: 'S01E01 · Winter Is Coming'),
      _item(
        id: 'e2',
        title: 'GoT Alt Title',
        detail: '1x02',
        meta: {'lookup': {'tmdb': 1399, 'tv': true, 'season': 1, 'episode': 2}},
      ),
      _item(id: 'e3', title: 'Game of Thrones', detail: 'S01E03 · Lord Snow', state: 'paused'),
    ];
    expect(findDownloadedEpisode(show, 1, 1, items: items)?.id, 'e1');
    expect(findDownloadedEpisode(show, 1, 2, items: items)?.id, 'e2');
    expect(findDownloadedEpisode(show, 1, 3, items: items), isNull);
  });
}
