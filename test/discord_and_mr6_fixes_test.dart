import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/downloads/downloads.dart';
import 'package:vyse_tv/data/live_tv/live_favorites.dart';
import 'package:vyse_tv/data/trackers/anilist_tracker.dart';
import 'package:vyse_tv/mpv/extras/external_player.dart';
import 'package:vyse_tv/screens/player/volume_slider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ExternalPlayer subtitle args', () {
    const subs = [
      ExternalSubtitle(uri: '/tmp/off.srt', name: 'Spanish', enabled: false),
      ExternalSubtitle(uri: '/tmp/en.srt', name: 'English', enabled: true),
    ];

    test('vlcArgs emits --sub-file only for enabled subtitles', () {
      final args = ExternalPlayer.vlcArgs(
        'https://example.com/v.mp4',
        const Duration(seconds: 90),
        'Test',
        const {'Referer': 'https://ref.example'},
        subs,
      );
      expect(args, contains('--start-time=90'));
      expect(args, contains('--http-referrer=https://ref.example'));
      expect(args, contains('--sub-file=/tmp/en.srt'));
      expect(args, isNot(contains('--sub-file=/tmp/off.srt')));
    });

    test('mpcArgs emits /sub for active subtitle', () {
      final args = ExternalPlayer.mpcArgs('https://example.com/v.mp4', const Duration(seconds: 5), null, const {}, subs);
      expect(args, containsAllInOrder(['/start', '5000', '/sub', '/tmp/en.srt']));
    });

    test('potArgs emits /sub= for active subtitle', () {
      final args = ExternalPlayer.potArgs('https://example.com/v.mp4', const Duration(hours: 1, minutes: 2, seconds: 3), null, const {}, subs);
      expect(args, contains('/seek=01:02:03'));
      expect(args, contains('/sub=/tmp/en.srt'));
    });
  });

  group('wheelVolumeNext', () {
    test('scroll up increases, scroll down decreases, clamps to bounds', () {
      expect(wheelVolumeNext(50, -100, 130), 55);
      expect(wheelVolumeNext(50, 100, 130), 45);
      expect(wheelVolumeNext(130, -100, 130), 130);
      expect(wheelVolumeNext(0, 100, 130), 0);
      expect(wheelVolumeNext(50, 0, 130), 50);
    });

    test('snaps near 100% when boost is available', () {
      expect(wheelVolumeNext(97, -100, 130), 100);
      expect(wheelVolumeNext(103, 100, 130), 100);
    });
  });

  group('AniListTracker.parseMangaEntry', () {
    test('accepts manga across active/completed/paused/planning and skips dropped & novels', () {
      Map entry(int id, String status, String format, {String? en, String? rom, int progress = 12}) => {
        'status': status,
        'progress': progress,
        'updatedAt': 1700000000,
        'media': {
          'id': id,
          'idMal': id + 100,
          'format': format,
          'title': {'english': en, 'romaji': rom},
        },
      };

      final ok = AniListTracker.parseMangaEntry(entry(1, 'CURRENT', 'MANGA', en: 'Vagabond', rom: 'Vagabond'));
      expect(ok, isNotNull);
      expect(ok!.anilistId, 1);
      expect(ok.title, 'Vagabond');
      expect(ok.progress, 12);

      final fallback = AniListTracker.parseMangaEntry(entry(2, 'COMPLETED', 'MANHWA', rom: 'Solo Leveling'));
      expect(fallback?.title, 'Solo Leveling');

      expect(AniListTracker.parseMangaEntry(entry(3, 'DROPPED', 'MANGA', en: 'Skip Me')), isNull);
      expect(AniListTracker.parseMangaEntry(entry(4, 'CURRENT', 'NOVEL', en: 'Novel Skip')), isNull);
    });
  });

  group('LiveFavorites.recordRecent', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      LiveFavorites.debugReset();
    });

    test('orders newest first, deduplicates, and caps at 20', () {
      for (var i = 1; i <= 25; i++) {
        LiveFavorites.recordRecent(FavoriteChannel(key: 'k$i', title: 'Ch $i', url: 'https://live.example/$i.m3u8'));
      }
      expect(LiveFavorites.recent.value.length, 20);
      expect(LiveFavorites.recent.value.first.key, 'k25');

      // Re-playing an older channel moves it back to index 0 without duplicating.
      LiveFavorites.recordRecent(const FavoriteChannel(key: 'k10', title: 'Ch 10', url: 'https://live.example/10.m3u8'));
      expect(LiveFavorites.recent.value.length, 20);
      expect(LiveFavorites.recent.value.first.key, 'k10');
    });
  });

  test('Downloads recovers valid manga chapter even if sibling chapter has corrupt pages.json', () async {
    final tmp = await Directory.systemTemp.createTemp('vyse_manga_corrupt_test_');
    final all = Downloads.instance;
    all.useFolder(tmp);
    addTearDown(() async {
      await all.debugSaveNow();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      all.debugSet(const []);
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    final sep = Platform.pathSeparator;
    final corrupt = Directory('${tmp.path}${sep}Manga${sep}BrokenSeries${sep}Chapter 1')..createSync(recursive: true);
    File('${corrupt.path}${sep}pages.json').writeAsStringSync('{not valid json');

    final good = Directory('${tmp.path}${sep}Manga${sep}GoodSeries${sep}Chapter 2')..createSync(recursive: true);
    File('${good.path}${sep}001.jpg').writeAsBytesSync(List<int>.filled(100, 1));
    File('${good.path}${sep}pages.json').writeAsStringSync(json.encode(['001.jpg']));

    await all.debugRestart();

    final manga = all.items.where((d) => d.kind == DownloadKind.manga).toList();
    expect(manga.length, 1);
    expect(manga.single.title, 'GoodSeries');
    expect(manga.single.detail, 'Chapter 2');
  });
}
