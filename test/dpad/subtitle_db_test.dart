// The Subtitle DB (thesubtitledb.org) among the subtitle sites: films and episodes by TMDB's
// numbers, anime by AniList's; files under the wrong title left out; every page of a long list;
// and the app's key only when a person's own downloads are used up, never sent on to the file's
// own address. Here a made-up site answers; tried against the real one on 2026-12-29.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/subtitles/subtitles.dart';
import 'package:vyse_tv/data/tracker_secrets.dart' as secrets;

import 'harness.dart';

const _api = 'https://api.thesubtitledb.org';

Map<String, Object?> _file(int id, String lang, {String name = 'Film.2020.1080p', int seconds = 3400, int cues = 600, String? ai, bool sdh = false, String format = 'srt'}) => {
  'id': id,
  'language': lang,
  'format': format,
  'cues': cues,
  'duration_s': seconds,
  'release_name': name,
  'hearing_impaired': sdh,
  'ai': ai,
  'download_url': '$_api/get/f$id',
};

FakeReply _list(List<Map<String, Object?>> all, Uri uri, {String type = 'tv'}) {
  final langs = uri.queryParameters['lang']?.split(',');
  final l = [for (final x in all) if (langs == null || langs.contains(x['language'])) x];
  final at = int.parse(uri.queryParameters['offset'] ?? '0');
  return FakeReply.json({
    'title': {'media_type': type},
    'subtitles': {'total': l.length, 'items': l.skip(at).take(100).toList()},
  });
}

void main() {
  setUpAll(() => Bed.boot(as: TargetPlatform.windows));
  late FakeRoute route;
  FakeReply? Function(Uri uri)? site;
  List<Uri> asked() => [for (final s in Bed.http.seen) if (s.contains('thesubtitledb.org')) Uri.parse(s.split(' ').last)];
  setUp(() {
    Bed.http.seen.clear();
    Bed.http.sent.clear();
    route = Bed.http.route;
    Bed.http.route = (method, uri) => uri.host.endsWith('thesubtitledb.org') ? site?.call(uri) : null;
    AppSettings.subtitleLanguage.set('English');
  });
  tearDown(() => Bed.http.route = route);

  test('an episode: by its TMDB numbers; what is under the wrong title is left out; people before AI', () async {
    site = (uri) => uri.path == '/v1/by-tmdb/tv/1396/season/1/episode/2'
        ? _list([
            _file(1, 'en', ai: 'translated'),
            _file(2, 'en', cues: 1900, name: 'Signs and songs'),
            _file(3, 'en', sdh: true, name: 'Show.S01E02'),
            _file(4, 'en', seconds: 5407, name: 'The.Other.Film.2013'),
            _file(5, 'es', seconds: 1402, name: 'Other Show S01E01'),
            _file(6, 'pb'),
            _file(7, 'ea', format: 'ssa'),
            _file(8, 'zt', name: ''),
          ], uri)
        : null;
    final l = await fetchSubtitlesFor(1396, tv: true, season: 1, episode: 2);
    expect(l.map((t) => t.provider).toSet(), {'SubtitleDB'});
    expect([for (final t in l) if (t.lang == 'en') t.release], ['Show.S01E02 SDH', 'Signs and songs', 'Film.2020.1080p (machine translated)']);
    expect({for (final t in l) t.lang}, {'en', 'pt-br', 'es-la', 'zh-tw'});
    expect(l.firstWhere((t) => t.lang == 'es-la').format, 'ass');
    expect(l.every((t) => t.headers.isEmpty), isTrue);
  });

  test('a film with a long list: every page, and no language takes the menu over', () async {
    final all = [
      for (var i = 0; i < 150; i++) _file(i, 'ar'),
      for (var i = 150; i < 390; i++) _file(i, 'en'),
      for (var i = 390; i < 395; i++) _file(i, 'tr'),
    ];
    site = (uri) => uri.path == '/v1/by-tmdb/movie/27205' ? _list(all, uri, type: 'movie') : null;
    final l = await fetchSubtitlesFor(27205, tv: false);
    int of(String lang) => l.where((t) => t.lang == lang).length;
    expect((of('en'), of('ar'), of('tr')), (100, 30, 5));
    expect(l.first.lang, 'en');
    expect(asked(), hasLength(5));
  });

  test("anime: AniList's numbers first, TMDB's when it has none under those; a film has no episodes", () async {
    site = (uri) => switch (uri.path) {
      '/v1/by-anilist/21/episode/1000' => _list([_file(1, 'en', name: 'One 1000')], uri),
      '/v1/by-tmdb/tv/50/season/2/episode/3' => _list([_file(2, 'en', name: 'by TMDB')], uri),
      '/v1/by-anilist/30/episode/1' => FakeReply.json({'error': 'bad_request'}, status: 400),
      '/v1/by-anilist/30' => _list([_file(3, 'en', name: 'The film')], uri, type: 'movie'),
      '/v1/by-anilist/40' => _list([_file(4, 'en', name: 'A whole season')], uri),
      _ => null,
    };
    Future<List<String>> names(Future<List<SubtitleTrack>> f) async => [for (final t in await f) t.release];
    expect(await names(fetchSubtitlesFor(50, tv: true, season: 2, episode: 3, anime: (id: 21, episode: 1000))), ['One 1000']);
    expect(await names(fetchSubtitlesFor(50, tv: true, season: 2, episode: 3, anime: (id: 99, episode: 7))), ['by TMDB']);
    expect(await names(fetchAnimeSubtitles(21, 1000)), ['One 1000']);
    expect(await names(fetchAnimeSubtitles(30, 1)), ['The film']);
    expect(await names(fetchAnimeSubtitles(40, 1)), isEmpty, reason: "a show's season is not its first episode");
  });

  test('a file: without the key; with it once the hour is used up, and the key goes no further', () async {
    var full = false;
    const srt = '1\n00:00:01,000 --> 00:00:02,000\nHello.\n';
    site = (uri) {
      if (uri.host == 'files.thesubtitledb.org') return FakeReply(200, utf8.encode(srt), type: 'text/plain');
      final key = Bed.http.sent['GET $uri']?['authorization'];
      if (full && key != 'Bearer ${secrets.subtitleDbKey}') return const FakeReply(429, <int>[]);
      return const FakeReply(302, <int>[], location: 'https://files.thesubtitledb.org/get/x');
    };
    final t = subtitleTrack('tsdb-1', 'SubtitleDB', 'en', '$_api/get/f1');
    String? key(String address) => Bed.http.sent['GET $address']?['authorization'];
    expect(await fetchSubtitleContent(t), srt);
    expect(key('$_api/get/f1'), isNull);
    full = true;
    if (secrets.subtitleDbKey.isEmpty) return; // (a build without it)
    expect(await fetchSubtitleContent(t), srt);
    expect(key('$_api/get/f1'), 'Bearer ${secrets.subtitleDbKey}');
    expect(key('https://files.thesubtitledb.org/get/x'), isNull);
  });
}
