import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/sources/film_sources/common.dart';
import 'package:vyse_tv/data/sources/film_sources/scrapers.dart';

// Scratch: real film links from 111477 (MKV files), written out for the sync test bed.
void main() {
  test('111477 links', () async {
    final out = <Map<String, dynamic>>[];
    for (final (id, tv, s, e) in [(157336, false, null, null), (27205, false, null, null), (1396, true, 1, 1), (603, false, null, null), (155, false, null, null)]) {
      try {
        final found = await s111477(FilmQuery(tmdbId: id, isTv: tv, season: s, episode: e));
        for (final f in found.take(6)) {
          out.add({'id': id, 'url': f.url, 'headers': f.headers, 'quality': f.quality, 'server': f.server});
        }
        print('$id: ${found.length}');
      } catch (err) {
        print('$id failed: $err');
      }
    }
    File('C:/Users/Ayman/AppData/Local/Temp/claude/s/424118794269/scratchpad/films/links.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(out));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
