import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/anime/anime_filler.dart';
import 'package:vyse_tv/data/anime/anime_insight.dart';
import 'package:vyse_tv/data/anime/anime_stream_cache.dart';
import 'package:vyse_tv/data/catalog/release_badges.dart';
import 'package:vyse_tv/data/downloads/auto_downloader.dart';
import 'package:vyse_tv/data/servers/network_shares.dart';

void main() {
  test('animeStreamCacheKey and AnimeStreamCache isolate Sub and Dub strictly', () {
    expect(animeStreamCacheKey(mediaId: 21, provider: 'MegaPlay', dubbed: false), '21\$megaplay\$false');
    expect(animeStreamCacheKey(mediaId: 21, provider: 'MegaPlay', dubbed: true), '21\$megaplay\$true');
    expect(animeStreamCacheKey(mediaId: 21, provider: 'MegaPlay', dubbed: false, episode: 5), '21\$megaplay\$false\$5');

    final cache = AnimeStreamCache<String>(maxEntries: 2, ttl: const Duration(minutes: 10));
    final t0 = DateTime(2026, 12, 30, 12, 0);
    cache.put(mediaId: 21, provider: 'MegaPlay', dubbed: false, episode: 1, value: 'sub-url', now: t0);
    cache.put(mediaId: 21, provider: 'MegaPlay', dubbed: true, episode: 1, value: 'dub-url', now: t0);

    expect(cache.get(mediaId: 21, provider: 'MegaPlay', dubbed: false, episode: 1, now: t0), 'sub-url');
    expect(cache.get(mediaId: 21, provider: 'MegaPlay', dubbed: true, episode: 1, now: t0), 'dub-url');

    // Expiry check.
    final later = t0.add(const Duration(minutes: 11));
    expect(cache.get(mediaId: 21, provider: 'MegaPlay', dubbed: false, episode: 1, now: later), isNull);
    expect(cache.get(mediaId: 21, provider: 'MegaPlay', dubbed: true, episode: 1, now: later), isNull);

    // LRU/insertion cap check.
    cache.put(mediaId: 1, provider: 'A', dubbed: false, value: 'one', now: t0);
    cache.put(mediaId: 2, provider: 'A', dubbed: false, value: 'two', now: t0);
    cache.put(mediaId: 3, provider: 'A', dubbed: false, value: 'three', now: t0);
    expect(cache.length, 2);
    expect(cache.get(mediaId: 1, provider: 'A', dubbed: false, now: t0), isNull);
    expect(cache.get(mediaId: 3, provider: 'A', dubbed: false, now: t0), 'three');
  });

  test('AnimeFiller.parseJikanPage extracts filler and recap flags and pagination', () {
    final body = json.encode({
      'pagination': {'has_next_page': true},
      'data': [
        {'mal_id': 1, 'filler': false, 'recap': false},
        {'mal_id': 2, 'filler': true, 'recap': false},
        {'mal_id': 3, 'filler': false, 'recap': true},
        {'mal_id': 4, 'filler': true, 'recap': true},
      ],
    });
    final parsed = AnimeFiller.parseJikanPage(body);
    expect(parsed.hasNextPage, isTrue);
    expect(parsed.flags.containsKey(1), isFalse);
    expect(parsed.flags[2]!.filler, isTrue);
    expect(parsed.flags[2]!.recap, isFalse);
    expect(parsed.flags[3]!.filler, isFalse);
    expect(parsed.flags[3]!.recap, isTrue);
    expect(parsed.flags[4]!.filler, isTrue);
    expect(parsed.flags[4]!.recap, isTrue);
  });

  test('AnimeInSight parses ASS/SRT cues and ranks speaking/mentioned characters', () {
    const ass = '''
[Events]
Dialogue: 0,0:01:00.00,0:01:04.00,Default,Frieren,0,0,0,,Himmel would have helped them.
Dialogue: 0,0:01:05.00,0:01:08.00,Default,Fern,0,0,0,,Miss Frieren, let's keep moving.
''';
    final cues = AnimeInSight.parseCues(ass);
    expect(cues.length, 2);
    const chars = [
      InSightCharacter(id: 1, name: 'Frieren', role: 'MAIN'),
      InSightCharacter(id: 2, name: 'Himmel', role: 'SUPPORTING'),
      InSightCharacter(id: 3, name: 'Stark', role: 'MAIN'),
    ];
    final active = AnimeInSight.activeAt(characters: chars, cues: cues, positionMs: 62000, windowMs: 10000);
    expect(active.map((m) => m.character.name).toList(), ['Frieren', 'Himmel']);
    expect(active.first.reason, 'speaker');
    expect(active.last.reason, 'mention');
  });

  test('AutoDownloader parses releases, matches fuzzily, and scores rules accurately', () {
    final rel = parseAnimeRelease('[SubsPlease] Frieren - 12 (1080p) [HEVC].mkv');
    expect(rel.group, 'SubsPlease');
    expect(rel.title, 'Frieren');
    expect(rel.episode, 12);
    expect(rel.resolution, '1080p');
    expect(rel.codec, 'hevc');
    expect(rel.batch, isFalse);

    const rule = AutoDownloadRule(
      id: 'r1',
      title: 'Frieren',
      minResolution: 1080,
      preferredGroup: 'SubsPlease',
      audioPref: 'sub',
    );
    expect(scoreRelease(rule, rel), greaterThan(180));

    final dubRel = parseAnimeRelease('[Judas] Frieren - 12 (1080p) [Dub].mkv');
    expect(scoreRelease(rule, dubRel), isNull);

    final batchRel = parseAnimeRelease('[SubsPlease] Frieren (01-28) (1080p) [Batch].mkv');
    expect(scoreRelease(rule, batchRel), isNull);
  });

  test('AutoDownloaderRunner parses RSS items and deduplicates highest-scoring match', () {
    const rss = '''
<rss version="2.0"><channel>
  <item><title>[Judas] Frieren - 12 (720p).mkv</title><link>https://example.com/1</link></item>
  <item><title>[SubsPlease] Frieren - 12 (1080p) [HEVC].mkv</title><link>https://example.com/2</link></item>
  <item><title>[SubsPlease] Frieren - 13 (1080p).mkv</title><link>https://example.com/3</link></item>
</channel></rss>
''';
    final items = AutoDownloaderRunner.parseRssItems(rss);
    expect(items.length, 3);
    const rules = [
      AutoDownloadRule(id: 'r1', title: 'Frieren', minResolution: 720, preferredGroup: 'SubsPlease'),
    ];
    final matches = AutoDownloaderRunner.matchFeed(
      rules,
      items,
      seenKeys: {'frieren::s1e13'},
    );
    expect(matches.length, 1);
    expect(matches.first.release.group, 'SubsPlease');
    expect(matches.first.release.episode, 12);
    expect(matches.first.link, 'https://example.com/2');
  });

  test('ReleaseBadges classifies observed streams honestly without guessing', () {
    expect(ReleaseBadges.classify(const []), isNull);
    expect(ReleaseBadges.classify(const [(isCam: true, height: 1080)]), 'CAM');
    expect(ReleaseBadges.classify(const [(isCam: true, height: 720), (isCam: false, height: 1080)]), 'HD');
    expect(ReleaseBadges.classify(const [(isCam: false, height: 2160)]), '4K');
    expect(ReleaseBadges.classify(const [(isCam: false, height: 480)]), isNull);
  });

  test('NetworkShareStore.normalizeSmbLocation converts smb:// to UNC on Windows only', () {
    expect(
      NetworkShareStore.normalizeSmbLocation('smb://192.168.1.5/Movies/Anime', isWindows: true),
      r'\\192.168.1.5\Movies\Anime',
    );
    expect(
      NetworkShareStore.normalizeSmbLocation('smb://192.168.1.5/Movies/Anime', isWindows: false),
      'smb://192.168.1.5/Movies/Anime',
    );
  });
}
