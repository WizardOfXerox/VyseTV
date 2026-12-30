// The 17 sources added on 11 Dec 2026 and the ones after them
// (lib/data/sources/film_sources/scrapers.dart, bottom section).
//
// With VYSE_LIVE_SOURCES=1 each source is asked for a film and an episode:
//   $env:VYSE_LIVE_SOURCES=1; flutter test test/film_sources_live_test.dart
//   $env:VYSE_LIVE_SOURCES=1; $env:VYSE_ONLY="bikiniflix,vidy"; flutter test test/film_sources_live_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/sources/film_sources/film_sources.dart';

void main() {
  group('live (VYSE_LIVE_SOURCES=1)', () {
    final live = Platform.environment['VYSE_LIVE_SOURCES'] == '1';
    const added = [
      'bikiniflix', '4movies', 'hdhub', 'cinezo', 'cyneva', 'streamlyfun',
      'reeflix', 'play4u', 'cinemaos', 'vidy', 'xpass', 'fusionmovies',
      'hicine', '4khdhub', 'vegamovies', 'subsl', 'tattooin',
      // (from 1.45.0, 29 Dec 2026)
      'vidrift', 'cinevu', 'radicalmovies', 'vidora', 'stardusty', 'yesmovies', 'spacedom', 'vidprime',
      'anixo', 'vidcloud',
    ];
    // (older ones: only when named in VYSE_ONLY)
    const older = ['braflix', 'lmscript', 'meowtv', 'thugtv', 'vidly', 'vidrock', 'cinejoy', 'cno'];
    // (anime only: asked for an anime)
    const anime = {'anixo', 'vidcloud'};
    final only = Platform.environment['VYSE_ONLY']?.split(',');
    for (final id in [...added, if (only != null) ...older].where((id) => only == null || only.contains(id))) {
      for (final (what, tmdb, tv) in anime.contains(id) ? [('Frieren S1E1', 209867, true)] : [('Interstellar', 157336, false), ('Breaking Bad S1E1', 1396, true)]) {
        test('$id plays $what', () async {
          final source = filmSources.firstWhere((s) => s.id == id, orElse: () => throw StateError('source "$id" not in filmSources'));
          final session = FilmSession(tmdbId: tmdb, isTv: tv, season: tv ? 1 : null, episode: tv ? 1 : null, order: [source]);
          final t = Stopwatch()..start();
          final hit = await session.firstHit(stop: () => false);
          final links = session.sources.single.links;
          final ms = t.elapsedMilliseconds;
          // ignore: avoid_print
          print('$id $what: ${links.length} links in ${ms}ms; '
              '${hit == null ? 'none played' : 'plays ${hit.stream!.url.length > 100 ? '${hit.stream!.url.substring(0, 100)}…' : hit.stream!.url}'}');
          expect(hit, isNotNull, reason: '$id returned no playable stream for $what in ${ms}ms');
        }, skip: live ? null : 'set VYSE_LIVE_SOURCES=1', timeout: const Timeout(Duration(seconds: 30)));
      }
    }
  });
}
