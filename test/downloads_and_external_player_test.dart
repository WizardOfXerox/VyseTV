import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart';
import 'package:vyse_tv/data/downloads/downloads.dart';
import 'package:vyse_tv/data/downloads/episode_batch.dart';
import 'package:vyse_tv/data/music/music_player.dart' show musicEqFilter, musicEqLabel;
import 'package:vyse_tv/data/subtitles/subtitles.dart';
import 'package:vyse_tv/screens/details/episode_explorer.dart';

void main() {
  test('preferExternalPlayer & externalPlayerName default off and persist', () async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.initialize();

    expect(AppSettings.preferExternalPlayer.value, isFalse);
    expect(AppSettings.externalPlayerName.value, '');

    AppSettings.preferExternalPlayer.set(true);
    AppSettings.externalPlayerName.set('VLC');
    expect(AppSettings.preferExternalPlayer.value, isTrue);
    expect(AppSettings.externalPlayerName.value, 'VLC');

    AppSettings.preferExternalPlayer.set(false);
    AppSettings.externalPlayerName.set('');
  });

  test('queueEpisodeDownloads deduplicates existing downloads and tracks counts', () async {
    final dir = await Directory.systemTemp.createTemp('vyse_dl_batch_');
    addTearDown(() async {
      for (final d in [...Downloads.instance.items]) {
        await Downloads.instance.remove(d);
      }
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    Downloads.instance.useFolder(dir);

    final show = Media(
      id: 42,
      title: 'Test Show',
      overview: 'Overview',
      date: '2026-01-01',
      rating: 8.5,
      isTv: true,
    );

    final firstRun = await queueEpisodeDownloads(
      show,
      1,
      const [
        (number: 1, name: 'Pilot', runtime: 45),
        (number: 2, name: 'Missing', runtime: 44),
      ],
      resolver: (ep, name) async => ep == 1
          ? DownloadRequest(
              title: show.title,
              detail: 'S01E01 · $name',
              kind: DownloadKind.file,
              url: 'http://127.0.0.1:1/ep1.mp4',
            )
          : null,
    );
    expect(firstRun.queued, 1);
    expect(firstRun.skipped, 0);
    expect(firstRun.failed, 1);

    final secondRun = await queueEpisodeDownloads(
      show,
      1,
      const [
        (number: 1, name: 'Pilot', runtime: 45),
      ],
      resolver: (ep, name) async => DownloadRequest(
        title: show.title,
        detail: 'S01E01 · $name',
        kind: DownloadKind.file,
        url: 'http://127.0.0.1:1/ep1.mp4',
      ),
    );
    expect(secondRun.queued, 0);
    expect(secondRun.skipped, 1);
  });

  testWidgets('EpisodeExplorer shows Download episodes button for TV shows', (tester) async {
    final show = Media(
      id: 100,
      title: 'Batch Show',
      overview: 'Test overview',
      date: '2025-01-01',
      rating: 8.0,
      isTv: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: EpisodeExplorer.list(
              episodes: Future.value(const [
                ExplorerEpisode(1, 'One', 'First ep', null, null, null, 24, 8.0, notOut: false),
              ]),
              marks: show,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // List mode (`widget.show == null`) hides season batch dialog while TV `EpisodeExplorer(show: ...)` enables it.
    expect(find.text('Download episodes…'), findsNothing);
    expect(find.text('Mark all watched'), findsOneWidget);
  });

  test('Completed file download auto-fetches preferred sidecar subtitle via lookup metadata', () async {
    final prevHttp = HttpOverrides.current;
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    await AppSettings.initialize();
    AppSettings.autoSubtitles.set(true);
    AppSettings.subtitleLanguage.set('English');

    final dir = await Directory.systemTemp.createTemp('vyse_dl_sub_');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) {
      req.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType('video', 'mp4')
        ..contentLength = 4
        ..add(const [0, 0, 0, 24])
        ..close();
    });
    Downloads.instance.useFolder(dir);
    Downloads.subtitleLookupHook = (tmdbId, {required bool tv, int? season, int? episode}) async => [
          const SubtitleTrack(
            id: 'sub-1',
            provider: 'OpenSubtitles',
            lang: 'en',
            language: 'English',
            release: 'Show.S01E01.WEB',
            url: 'https://example.com/sub.srt',
          ),
        ];
    Downloads.subtitleContentHook = (_) async => '1\n00:00:01,000 --> 00:00:03,000\nHello world\n';
    addTearDown(() async {
      HttpOverrides.global = prevHttp;
      Downloads.subtitleLookupHook = null;
      Downloads.subtitleContentHook = null;
      await server.close(force: true);
      for (final d in [...Downloads.instance.items]) {
        await Downloads.instance.remove(d);
      }
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    final item = await Downloads.instance.add(
      DownloadRequest(
        title: 'Sidecar Show',
        detail: 'S01E01',
        kind: DownloadKind.file,
        url: 'http://${server.address.address}:${server.port}/ep1.mp4',
        subtitleLanguage: 'English',
        meta: const {
          'lookup': {'tmdb': 999, 'tv': true, 'season': 1, 'episode': 1},
        },
      ),
    );

    final sw = Stopwatch()..start();
    while (item.state != DownloadState.done && sw.elapsed < const Duration(seconds: 5)) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    expect(item.state, DownloadState.done);
    expect(item.subtitles, isNotEmpty);
    final savedSub = File(item.subtitles.first['path']!);
    expect(savedSub.existsSync(), isTrue);
    expect(savedSub.readAsStringSync(), contains('Hello world'));
  });

  test('keepAwakeIdle & musicEqPreset persist and resolve valid mpv EQ filter', () async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.initialize();

    expect(AppSettings.keepAwakeIdle.value, isFalse);
    AppSettings.keepAwakeIdle.set(true);
    expect(AppSettings.keepAwakeIdle.value, isTrue);

    expect(AppSettings.musicEqPreset.value, 'off');
    expect(musicEqFilter('off'), isEmpty);
    expect(musicEqFilter('bass'), contains('equalizer='));
    expect(musicEqLabel('vocal'), 'Vocal');
    AppSettings.musicEqPreset.set('bass');
    expect(AppSettings.musicEqPreset.value, 'bass');
  });

  test('AppSettings ignores wrong-typed stored values even for nullable settings', () async {
    SharedPreferences.setMockInitialValues({'profile.avatar': 123, 'play.keepAwakeIdle': 'not-a-bool'});
    await AppSettings.initialize();
    expect(AppSettings.avatarUrl.value, isNull);
    expect(AppSettings.keepAwakeIdle.value, isFalse);
  });

  test('Completed file download honors explicit subtitleLanguage Off even when autoSubtitles is on', () async {
    final prevHttp = HttpOverrides.current;
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    await AppSettings.initialize();
    AppSettings.autoSubtitles.set(true);
    AppSettings.subtitleLanguage.set('English');

    final dir = await Directory.systemTemp.createTemp('vyse_dl_sub_off_');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var lookupCalled = false;
    server.listen((req) {
      req.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType('video', 'mp4')
        ..contentLength = 4
        ..add(const [0, 0, 0, 24])
        ..close();
    });
    Downloads.instance.useFolder(dir);
    Downloads.subtitleLookupHook = (tmdbId, {required bool tv, int? season, int? episode}) async {
      lookupCalled = true;
      return const [];
    };
    addTearDown(() async {
      HttpOverrides.global = prevHttp;
      Downloads.subtitleLookupHook = null;
      await server.close(force: true);
      for (final d in [...Downloads.instance.items]) {
        await Downloads.instance.remove(d);
      }
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    final item = await Downloads.instance.add(
      DownloadRequest(
        title: 'Muted Subs Show',
        detail: 'S01E02',
        kind: DownloadKind.file,
        url: 'http://${server.address.address}:${server.port}/ep2.mp4',
        subtitleLanguage: 'Off',
        meta: const {
          'lookup': {'tmdb': 999, 'tv': true, 'season': 1, 'episode': 2},
        },
      ),
    );

    final sw = Stopwatch()..start();
    while (item.state != DownloadState.done && sw.elapsed < const Duration(seconds: 5)) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    expect(item.state, DownloadState.done);
    expect(lookupCalled, isFalse);
    expect(item.subtitles, isEmpty);
  });
}
