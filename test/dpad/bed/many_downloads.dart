import 'package:vyse_tv/data/downloads/downloads.dart';

import '../harness.dart';

/// Downloads as someone who uses them has it: films, a show and an anime with episodes watched and
/// still coming, a manga series, a book, and more songs than anyone wants in one list.
List<DownloadItem> manyDownloads({int songs = 300}) {
  final now = DateTime(2026, 12, 29, 20);
  var n = 0;
  DownloadItem item(String kind, String title, String detail, {String? art, String state = 'done', int mb = 0, int gotMb = 0, int pos = 0, int dur = 0, Map<String, Object?> meta = const {}, String? url, String? error}) {
    n++;
    return DownloadItem.fromJson({
      'id': 'd$n', 'title': title, 'detail': detail, 'poster': art, 'kind': kind, 'url': url ?? 'https://files.test/$n.mkv', 'path': '/none/$n.mkv', //
      'added': now.subtract(Duration(minutes: n)).toIso8601String(), 'state': state, 'total': mb << 20, 'received': (state == 'done' ? mb : gotMb) << 20, 'pos': pos, 'dur': dur, 'meta': meta, 'error': error,
    })!;
  }

  final art = [for (final m in Bed.catalogue) m.poster()];
  const min = 60000;
  final all = <DownloadItem>[
    item('file', 'Ember Road', '2025', art: art[0], state: 'queued', mb: 4200, gotMb: 1730)..speed = 0,
    for (var e = 1; e <= 12; e++)
      item('file', 'Harbour Lights', 'S0${e > 8 ? 2 : 1}E${(e > 8 ? e - 8 : e).toString().padLeft(2, '0')} · ${['Pilot', 'Low Water', 'The Pier', 'Salt', 'Two Boats', 'Fog', 'The Bell', 'Ashore', 'Return', 'Deep Channel', 'Night Watch', 'Anchor'][e - 1]}',
          art: art[1], mb: 780 + e * 11, state: e < 10 ? 'done' : 'paused', gotMb: e == 10 ? 300 : 0, dur: 48 * min, pos: e < 4 ? 48 * min : (e == 4 ? 21 * min : 0)),
    item('file', 'Tin Moon', '2024', art: art[2], state: 'failed', mb: 3100, gotMb: 90, error: "The link has run out. Pick another source and try again."),
    for (final (i, t) in const ['Paper Lanterns', 'The Long Quiet', 'Winterline', 'Glass Orchard', 'North of Here', 'Second Wind', 'A Kinder Sea', 'Signal Fires', 'The Cartographer'].indexed)
      item('file', t, '${2016 + i}', art: art[(i + 3) % art.length], mb: 1900 + i * 420, dur: 110 * min, pos: i == 1 ? 47 * min : 0),
    for (var e = 1; e <= 5; e++) item('hls', 'Kite School', 'E0$e · Lesson $e', art: art[5 % art.length], mb: 410, meta: const {'anime': true}),
    for (var c = 1; c <= 14; c++)
      item('manga', 'Iron Sparrow', 'Chapter $c', art: art[6 % art.length], mb: 38, url: 'ch$c', meta: {
        'series': {'id': 'iron', 'title': 'Iron Sparrow', 'cover': art[6 % art.length]},
        'chapter': {'id': 'ch$c', 'name': 'Chapter $c', 'number': c},
      }),
    for (var i = 0; i < songs; i++)
      item('music', ['Slow Tide', 'Neon Harbour', 'Paper Planes at Dusk', 'Hollow Bones', 'Afterglow', 'The Long Way Round', 'Static Bloom', 'Goodnight, Orion'][i % 8] + (i < 8 ? '' : ' ${i ~/ 8 + 1}'), ['The Lamplighters', 'Mara Voss', 'Kite Season', 'Old Pines'][i % 4],
          art: art[i % art.length], mb: 4 + i % 5, state: i < 3 ? 'queued' : 'done', url: 'song$i'),
  ];
  Downloads.instance.debugSet(all);
  return all;
}
