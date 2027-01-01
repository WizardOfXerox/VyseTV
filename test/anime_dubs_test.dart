// Which anime are dubbed in English and how far: the two public lists as they are read, the
// device's copy, and when an episode counts as waiting for its dub.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/anime/anilist.dart';
import 'package:vyse_tv/data/anime/anime_dubs.dart';
import 'package:vyse_tv/data/anime/anime_links.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart' show Media;

final _now = DateTime.utc(2026, 12, 31, 12).toLocal();
int _unix(DateTime at) => at.millisecondsSinceEpoch ~/ 1000;

const _list = '{"dubbed":[10,20,30]}';
const _ids = '{"mal_id":10,"anilist_id":1}\n\nnot a line\n{"mal_id":20,"anilist_id":2}\n{"mal_id":99,"anilist_id":9}\n';

Map<String, Object?> _aired(int id, int episode, DateTime at, {int? mal}) => {
  'id': id,
  'idMal': mal,
  'episode': {'aired': episode, 'airedAt': at.toUtc().toIso8601String()},
};

String _feed(DateTime now) => json.encode([
  // (newest first, as the feed is)
  _aired(1, 7, now.subtract(const Duration(days: 1)), mal: 10),
  _aired(1, 6, now.subtract(const Duration(days: 8))),
  _aired(5, 3, now.subtract(const Duration(days: 3)), mal: 50),
  _aired(6, 12, now.subtract(const Duration(days: 200))),
  _aired(7, 1, now.subtract(const Duration(days: 500))),
  _aired(1, 8, now.add(const Duration(days: 6))),
]);

String _schedule(DateTime now) => json.encode([
  {
    'id': 1,
    'airingSchedule': {
      'nodes': [
        {'episode': 9, 'airingAt': _unix(now.add(const Duration(days: 13)))},
        {'episode': 8, 'airingAt': _unix(now.add(const Duration(days: 6)))},
      ],
    },
  },
]);

DubData _known() {
  final l = DubData.parseList(_list, _ids), d = DubData.parseDates(_feed(_now), _schedule(_now), _now);
  return DubData(mal: {...l.mal, ...d.mal}, anilist: l.anilist, out: d.out, coming: d.coming, recent: d.recent);
}

void main() {
  tearDown(() {
    AnimeDubs.debugReset();
    AnimeDubs.debugGet = null;
    AnimeDubs.debugDir = null;
    AppSettings.animeAudio.value = '';
  });

  test('a title is dubbed by either of its ids, or by having had a dubbed episode', () {
    final d = _known();
    expect(d.has(2), isTrue);
    expect(d.has(77, idMal: 30), isTrue, reason: 'only its MyAnimeList id is known');
    expect(d.has(5), isTrue, reason: 'too new for the list, but an episode is out');
    expect(d.has(9, idMal: 99), isFalse);
  });

  test('an episode waits for its dub only where the dates say so', () {
    final d = _known();
    expect(d.waitFor(1, 7, _now), isNull);
    expect(d.waitFor(1, 8, _now)!.due!.isAfter(_now), isTrue);
    expect(d.waitFor(1, 8, _now.add(const Duration(days: 7))), isNull, reason: 'its day has come');
    expect(d.waitFor(1, 10, _now)!.due, isNull, reason: 'after the last one with a date');
    expect(d.waitFor(5, 4, _now)!.due, isNull, reason: 'a dub still going, between dates');
    expect(d.waitFor(6, 13, _now), isNull, reason: 'a dub that stopped long ago holds nothing back');
    expect(d.waitFor(2, 5, _now), isNull, reason: 'dubbed, no dates: all of it is out');
    expect(d.waitFor(9, 5, _now), isNull, reason: 'never dubbed');
  });

  test('put off with no new date; a schedule long past holds nothing back', () {
    final schedule = json.encode([
      {
        'id': 4,
        'airingSchedule': {
          'nodes': [
            {'episode': 5, 'delayedIndefinitely': true},
          ],
        },
      },
    ]);
    final d = DubData.parseDates(_feed(_now), schedule, _now);
    final put = DubData(out: d.out, coming: d.coming);
    expect(put.waitFor(4, 5, _now)!.due, isNull);
    expect(put.waitFor(4, 4, _now), isNull);
    expect(_known().waitFor(1, 10, _now.add(const Duration(days: 60))), isNull);
  });

  test("TMDB's copy of an anime: the AniList title and episode of each of its seasons", () {
    final l = AnimeLinks.parse(json.encode([
      {'type': 'ONA', 'anilist_id': 12, 'themoviedb_id': {'tv': 500}, 'season': {'tmdb': 1}},
      {'type': 'TV', 'anilist_id': 1, 'themoviedb_id': {'tv': 500}, 'season': {'tmdb': 1}},
      {'type': 'TV', 'anilist_id': 2, 'themoviedb_id': {'tv': 500}, 'season': {'tmdb': 2}},
      {'type': 'TV', 'anilist_id': 3, 'themoviedb_id': {'tv': 500}, 'season': {'tmdb': 2}, 'episode_offset': {'tmdb': 12}},
      {'type': 'SPECIAL', 'anilist_id': 4, 'themoviedb_id': {'tv': 500}, 'season': {'tmdb': 0}},
      {'type': 'MOVIE', 'anilist_id': 5, 'themoviedb_id': {'movie': [600]}},
      {'type': 'TV', 'anilist_id': 6},
    ]));
    AnimeLinks.debugReset(shows: l.shows, films: l.films);
    addTearDown(AnimeLinks.debugReset);
    const show = Media(id: 500, title: 'A', isTv: true, genreIds: [16]);
    const film = Media(id: 600, title: 'B', isTv: false, genreIds: [16]);
    const other = Media(id: 700, title: 'C', isTv: true, genreIds: [16]);
    expect(AnimeLinks.of(show, season: 1, episode: 3), (id: 1, episode: 3), reason: 'the series, not the short beside it');
    expect(AnimeLinks.of(show, season: 2, episode: 12), (id: 2, episode: 12));
    expect(AnimeLinks.of(show, season: 2, episode: 13), (id: 3, episode: 1));
    expect(AnimeLinks.of(show, season: 3, episode: 1), isNull);
    expect(AnimeLinks.of(film)?.id, 5);
    expect([for (final m in [show, film, other]) AnimeLinks.isAnime(m)], [true, true, false]);

    AppSettings.animeAudio.value = 'English';
    AnimeDubs.debugReset(DubData(out: {3: (episode: 1, at: DateTime.now())}));
    expect(AnimeDubs.waitForMedia(show, season: 2, episode: 13), isNull);
    expect(AnimeDubs.waitForMedia(show, season: 2, episode: 14), isNotNull);
    expect(AnimeDubs.waitForMedia(other, season: 2, episode: 14), isNull);
  });

  test('the last year is kept for the calendar', () {
    expect([for (final r in _known().recent) (r.id, r.episode.episode)], [(1, 7), (1, 6), (5, 3), (6, 12)]);
  });

  test('nothing waits unless anime are to be heard in English', () {
    AnimeDubs.debugReset(DubData(out: {1: (episode: 2, at: DateTime.now())}));
    expect(AnimeDubs.waitFor(1, 3), isNull);
    AppSettings.animeAudio.value = 'English';
    expect(AnimeDubs.waitFor(1, 3), isNotNull);
  });

  test('read once, kept on the device, and used again with no connection', () async {
    final dir = await Directory.systemTemp.createTemp('vyse_dubs');
    addTearDown(() => dir.delete(recursive: true));
    final asked = <String>[];
    Future<String> answer(String url) async {
      asked.add(url);
      final now = DateTime.now();
      if (url.endsWith('dubbed_english.json')) return _list;
      if (url.endsWith('mappings_anilist.jsonl')) return _ids;
      return url.endsWith('dub-schedule.json') ? _schedule(now) : _feed(now);
    }

    AnimeDubs.debugReset();
    AnimeDubs.debugDir = dir;
    AnimeDubs.debugGet = answer;
    await Future.wait([AnimeDubs.load(), AnimeDubs.load()]);
    expect(asked, hasLength(4));
    await AnimeDubs.load();
    expect(asked, hasLength(4), reason: 'still fresh');

    AnimeDubs.debugReset();
    AnimeDubs.debugGet = (_) => throw const SocketException('offline');
    final d = await AnimeDubs.load();
    expect(d.has(2), isTrue);
    expect(d.out[1]!.episode, 7);
    expect(d.coming[1]!.map((e) => e.episode), [8, 9]);
    expect(d.recent, hasLength(4));
  });

  test('one list down leaves the other', () async {
    AnimeDubs.debugReset();
    AnimeDubs.debugDir = await Directory.systemTemp.createTemp('vyse_dubs');
    addTearDown(() => AnimeDubs.debugDir?.delete(recursive: true));
    AnimeDubs.debugGet = (url) async => url.endsWith('dubbed_english.json') ? _list : (url.endsWith('mappings_anilist.jsonl') ? _ids : throw const HttpException('503'));
    final d = await AnimeDubs.load();
    expect(d.has(1), isTrue);
    expect(d.out, isEmpty);
  });

  test('the Anime tab counts Dub or Sub as a filter', () {
    const q = AnimeQuery(dubbed: true);
    expect(q.activeFilters, 1);
    expect(const AnimeQuery().activeFilters, 0);
    expect(q.copyWith(dubbed: null).dubbed, isNull);
    expect(q.copyWith(sort: AnimeSort.popular).dubbed, isTrue, reason: 'another choice leaves it alone');
  });
}
