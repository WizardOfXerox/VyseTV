import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/cast/roku_ecp.dart';
import 'package:vyse_tv/data/live_tv/live_dvr.dart';
import 'package:vyse_tv/data/music/song_id.dart';
import 'package:vyse_tv/data/sources/addons.dart';
import 'package:vyse_tv/data/sources/plugins/js_plugins.dart';
import 'package:vyse_tv/data/sources/stream_trust.dart';

void main() {
  test('stream_trust flags stubs, size floors, trusted groups, and corpus outliers', () {
    expect(parseHumanSizeBytes('1.5 GB'), greaterThan(1500 * 1024 * 1024));
    expect(parseHumanSizeBytes('3.2 MiB'), lessThan(tinyStubFloorBytes));
    expect(extractReleaseGroup('[SubsPlease] Frieren - 12 (1080p).mkv'), 'SubsPlease');
    expect(extractReleaseGroup('Dune.Part.Two.2024.2160p.WEB-DL-FLUX.mkv'), 'FLUX');

    final stub = evaluateStreamTrust(
      kind: StreamTrustKind.movie,
      sizeBytes: 2 * 1024 * 1024,
      height: 1080,
    );
    expect(stub.level, StreamTrustLevel.stub);
    expect(stub.isBad, isTrue);

    final smallMovie = evaluateStreamTrust(
      kind: StreamTrustKind.movie,
      sizeBytes: 250 * 1024 * 1024,
      height: 1080,
    );
    expect(smallMovie.level, StreamTrustLevel.suspicious);

    // Same 250 MB is completely legitimate for a 1080p TV/anime episode.
    final animeOk = evaluateStreamTrust(
      kind: StreamTrustKind.animeEpisode,
      sizeBytes: 250 * 1024 * 1024,
      height: 1080,
      releaseGroup: 'SubsPlease',
    );
    expect(animeOk.level, StreamTrustLevel.trusted);
    expect(animeOk.isBad, isFalse);

    final outlier = evaluateStreamTrust(
      kind: StreamTrustKind.movie,
      sizeBytes: 600 * 1024 * 1024,
      height: 1080,
      siblingSizes: [
        4 * 1024 * 1024 * 1024,
        5 * 1024 * 1024 * 1024,
        6 * 1024 * 1024 * 1024,
      ],
    );
    expect(outlier.level, StreamTrustLevel.suspicious);
  });

  test('live_dvr sanitizes filenames and parses HLS media playlists', () {
    expect(sanitizeDvrFilename('ESPN HD: Live / Match?'), 'ESPN_HD_Live_Match');
    expect(sanitizeDvrFilename('***'), 'recording');

    const m3u8 = '''
#EXTM3U
#EXT-X-VERSION:3
#EXTINF:6.0,
seg_001.ts
#EXTINF:6.0,
https://cdn.example.com/seg_002.ts
''';
    final segs = parseHlsMediaSegments(m3u8, Uri.parse('https://live.example.com/ch1/index.m3u8'));
    expect(segs.length, 2);
    expect(segs[0].toString(), 'https://live.example.com/ch1/seg_001.ts');
    expect(segs[1].toString(), 'https://cdn.example.com/seg_002.ts');
  });

  test('SongIdService parses fenced JSON responses cleanly', () {
    const fenced = '''```json
{"title":"Idol","artist":"YOASOBI","album":"THE BOOK 3","confidence":"high"}
```''';
    final res = SongIdService.parseResponseText(fenced, modelUsed: 'gemini-2.5-flash');
    expect(res, isNotNull);
    expect(res!.display, 'YOASOBI — Idol');
    expect(res.modelUsed, 'gemini-2.5-flash');
    expect(SongIdService.parseResponseText('{"title":"","artist":""}'), isNull);
    expect(Uint8List(0).isEmpty, isTrue);
  });

  test('RokuEcp parses device-info XML', () {
    const xml = '''
<device-info>
  <friendly-device-name>Living Room Roku</friendly-device-name>
  <model-name>Roku Ultra</model-name>
</device-info>
''';
    final dev = RokuEcp.parseDeviceInfo(xml, 'http://192.168.1.50:8060');
    expect(dev, isNotNull);
    expect(dev!.name, 'Living Room Roku');
    expect(dev.model, 'Roku Ultra');
  });

  test('isAdultMetadataText detects underscore/digit adult tags without false positives', () {
    expect(isAdultMetadataText('hentai_hd'), isTrue);
    expect(isAdultMetadataText('Hentaimama'), isTrue);
    expect(isAdultMetadataText('hanime1'), isTrue);
    expect(isAdultMetadataText('jav_sub_1080p'), isTrue);
    expect(isAdultMetadataText('Anime 18+'), isTrue);
    expect(isAdultMetadataText('Classic Classroom Adventure'), isFalse);
    expect(isAdultMetadataText('JavaScript Programming'), isFalse);
    expect(Addons.isAnimeIdentifier('Hentaimama'), isTrue);
    expect(Addons.isAnimeIdentifier('hanime1'), isTrue);
  });

  test('Addons.canonicalRepoUrl and deduplicate collapse duplicate plugin repos', () {
    expect(
      Addons.canonicalRepoUrl('https://raw.githubusercontent.com/WizardOfXerox/VyseTV-Extensions/refs/heads/main/manifest.json/'),
      'https://raw.githubusercontent.com/wizardofxerox/vysetv-extensions/main/manifest.json',
    );
    const a1 = Addon(
      manifestUrl: 'https://raw.githubusercontent.com/WizardOfXerox/VyseTV-Extensions/main/manifest.json',
      id: 'plugins.vysetv',
      name: 'VyseTV Extensions',
      plugins: true,
    );
    const a2 = Addon(
      manifestUrl: 'https://raw.githubusercontent.com/wizardofxerox/VyseTV-Extensions/refs/heads/main/manifest.json/',
      id: 'plugins.vysetv',
      name: 'VyseTV Extensions',
      plugins: true,
    );
    const a3 = Addon(
      manifestUrl: 'https://example.com/other/repo.json',
      id: 'plugins.other',
      name: 'Other',
      plugins: true,
    );
    final deduped = Addons.deduplicate([a1, a2, a3]);
    expect(deduped.length, 2);
    expect(deduped.map((a) => a.id).toList(), ['plugins.vysetv', 'plugins.other']);
  });
}
