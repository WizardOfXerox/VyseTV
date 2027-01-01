// The anime servers added on 1 Dec 2026 (lib/data/anime/anime_sources.dart): AniZone,
// ANV, KickAssAnime, ZokoAnime and Aniflix.
//
// Finding a title on a site that names it its own way is tested here with made-up lists. With
// VYSE_LIVE_ANIME=1 each server is also asked for an episode, and its stream's playlist and a
// subtitle file are loaded with the headers the player sends:
//   $env:VYSE_LIVE_ANIME=1; flutter test test/anime_servers_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/anime/anilist.dart';
import 'package:vyse_tv/data/anime/anime_sources.dart';
import 'package:vyse_tv/data/net.dart';
import 'package:vyse_tv/data/subtitles/subtitles.dart';

// Frieren as AniList has it
const frieren = Anime(
  id: 154587,
  idMal: 52991,
  romaji: 'Sousou no Frieren',
  english: 'Frieren: Beyond Journey’s End',
  native: '葬送のフリーレン',
  format: 'TV',
  year: 2023,
);

void main() {
  group('finding the title on a site', () {
    // AniZone's search for "Frieren": the show, its second season, the mini series
    final zone = {
      'mdkytdqp': (names: ['Sousou no Frieren', 'Frieren', 'Frieren: Beyond Journey`s End', '葬送のフリーレン'], year: 2023),
      'y25twzsk': (names: ['Sousou no Frieren (2026)', 'Frieren: Beyond Journey`s End (2026)'], year: 2026),
      'mini': (names: ['Sousou no Frieren: ●● no Mahou'], year: 2023),
    };

    test('the same name, whatever its punctuation (Journey’s, Journey`s)', () {
      expect(pickAnimeTitle(frieren, zone), 'mdkytdqp');
      const english = Anime(id: 1, english: 'Frieren: Beyond Journey’s End', year: 2023);
      expect(pickAnimeTitle(english, zone), 'mdkytdqp');
    });

    test('a second season: its own entry, by a near name from its year', () {
      const second = Anime(id: 2, romaji: 'Sousou no Frieren 2nd Season', english: 'Frieren: Beyond Journey’s End Season 2', year: 2026);
      expect(pickAnimeTitle(second, zone), 'y25twzsk');
    });

    test('a remake named the same, years apart, is not it', () {
      final sites = {
        'old': (names: ['Hunter x Hunter'], year: 1999),
        'new': (names: ['Hunter x Hunter (2011)'], year: 2011),
      };
      const remake = Anime(id: 3, romaji: 'HUNTER×HUNTER (2011)', english: 'Hunter x Hunter (2011)', synonyms: ['Hunter x Hunter'], year: 2011);
      expect(pickAnimeTitle(remake, sites), 'new');
      const first = Anime(id: 4, romaji: 'HUNTER×HUNTER', english: 'Hunter x Hunter', year: 1999);
      expect(pickAnimeTitle(first, sites), 'old');
    });

    test('nothing alike: none', () {
      final sites = {'x': (names: ['Something Else Entirely'], year: 2023)};
      expect(pickAnimeTitle(frieren, sites), isNull);
    });
  });

  group('live (VYSE_LIVE_ANIME=1)', () {
    final live = Platform.environment['VYSE_LIVE_ANIME'] == '1';

    for (final name in ['AniZone', 'ANV', 'ANV Dub', 'KickAssAnime', 'ZokoAnime', 'ZokoAnime Dub', 'Aniflix', 'Aniflix Dub']) {
      test('$name plays Frieren episode 5, and its subtitles load', () async {
        final server = animeServers.firstWhere((s) => s.name == name);
        final found = await server.fetch(frieren, 5);
        expect(found, isNotNull, reason: '$name found nothing');
        final s = found!.source;
        final r = await netClient.get(Uri.parse(s.url), headers: s.headers);
        final body = utf8.decode(r.bodyBytes, allowMalformed: true);
        // ignore: avoid_print
        print('$name: ${r.statusCode} ${s.url.length > 90 ? '${s.url.substring(0, 90)}…' : s.url}\n'
            '  ${found.subtitles.length} subtitle files: ${found.subtitles.map((t) => '${t.lang}${t.release.isEmpty ? '' : ' (${t.release})'}').toSet().join(', ')}');
        expect(r.statusCode, 200, reason: name);
        expect(body, startsWith('#EXTM3U'), reason: name);
        if (found.subtitles.isNotEmpty) {
          final t = found.subtitles.firstWhere((t) => t.lang == 'en', orElse: () => found.subtitles.first);
          final text = await fetchSubtitleContent(t);
          expect(text, anyOf(contains('-->'), contains('Dialogue:')), reason: '$name subtitle ${t.url}');
        }
      }, skip: !live, timeout: const Timeout(Duration(minutes: 2)));
    }

    test('Hanimu plays an adult title episode 1', () async {
      const title = Anime(
        id: 20747, idMal: 23779, isAdult: true,
        romaji: 'Imaizumin-chi wa Douyara Gal no Tamariba ni Natteru Rashii',
        english: "Imaizumi's house seems to be a gathering place for gals",
        native: '今泉ん家はどうやらギャルの溜まり場になってるらしい',
        format: 'OVA',
      );
      final server = animeServers.firstWhere((s) => s.name == 'Hanimu');
      final found = await server.fetch(title, 1);
      // ignore: avoid_print
      print('Hanimu: ${found?.source.url}');
      expect(found, isNotNull, reason: 'Hanimu found nothing');
      final s = found!.source;
      final r = await netClient.get(Uri.parse(s.url), headers: s.headers);
      final body = utf8.decode(r.bodyBytes, allowMalformed: true);
      expect(r.statusCode, 200, reason: 'Hanimu stream');
      expect(body, startsWith('#EXTM3U'), reason: 'Hanimu HLS');
      // its sound is a track of its own: the player pairs it with each quality only when it is
      // given the master alone
      expect(s.qualities, isEmpty, reason: 'a quality of its own would be silent');
      final audio = RegExp(r'#EXT-X-MEDIA:[^\n]*TYPE=AUDIO[^\n]*URI="([^"]+)"').firstMatch(body)?.group(1);
      expect(audio, isNotNull, reason: 'Hanimu audio');
      final sound = await netClient.get(Uri.parse(s.url).resolve(audio!), headers: s.headers);
      expect(sound.statusCode, 200, reason: 'Hanimu audio');
      expect(sound.body, contains('#EXTINF'), reason: 'Hanimu audio');
      // ignore: avoid_print
      print('  segments: ${found.segments.map((s) => '${s.kind} ${s.start}-${s.end}').join(', ')}');
    }, skip: !live, timeout: const Timeout(Duration(minutes: 2)));

    test('a title found by name: Jujutsu Kaisen season 2, episode 1 (AniZone, KickAssAnime)', () async {
      const jjk2 = Anime(id: 145064, idMal: 51009, romaji: 'Jujutsu Kaisen 2nd Season', english: 'JUJUTSU KAISEN Season 2', format: 'TV', year: 2023);
      for (final name in ['AniZone', 'KickAssAnime']) {
        final found = await animeServers.firstWhere((s) => s.name == name).fetch(jjk2, 1);
        // ignore: avoid_print
        print('$name: ${found?.source.url}');
        expect(found, isNotNull, reason: name);
      }
    }, skip: !live, timeout: const Timeout(Duration(minutes: 2)));
  });
}
