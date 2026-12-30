import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/downloads/download_shelves.dart';
import 'package:vyse_tv/data/downloads/downloads.dart';
import 'package:vyse_tv/data/downloads/episode_batch.dart' show classifyStreamAudio;
import 'package:vyse_tv/data/novel/novel_downloads.dart';
import 'package:vyse_tv/data/novel/novel_plugins.dart';
import 'package:vyse_tv/models/novel/novel.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('vyse_dl_upgrade_');
    Downloads.instance.useFolder(tmp);
    Downloads.instance.debugSet([]);
    DownloadNetworkPolicy.debugStatus = DownloadNetworkStatus.ready;
    AppSettings.novelDownloadDelayMs.set(0);
    AppSettings.novelDownloadJitterMs.set(0);
    AppSettings.novelDownloadCooldownMs.set(0);
    AppSettings.novelDownloadFormat.set('html');
    AppSettings.novelDownloadTranslated.set(false);
    AppSettings.saveMangaAsCbz.set(false);
    AppSettings.splitTallMangaImages.set(false);
    AppSettings.downloadOnlyWifi.set(false);
    AppSettings.downloadSpeedLimitKbps.set(0);
    AppSettings.downloadLightSlots.set(4);
    Downloads.instance.novelThrottle.reset();
    Downloads.instance.speedTracker.clear();
  });

  tearDown(() async {
    Downloads.resolveNovelHtml = null;
    Downloads.translateNovelHtml = null;
    Downloads.resolveMusic = null;
    DownloadNetworkPolicy.debugStatus = null;
    Downloads.instance.debugSet([]);
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  const novel = Novel(
    id: 'nl:repo:src:test-novel',
    title: 'Test Novel',
    path: '/test-novel',
    sourceRepo: 'repo',
    sourcePluginId: 'src',
    sourceName: 'TestSource',
    cover: 'https://example.com/cover.jpg',
  );
  const source = NovelSource(
    repoUrl: 'https://example.com/repo.json',
    pluginId: 'src',
    name: 'TestSource',
    site: 'https://example.com',
  );
  const ch1 = NovelChapter(name: 'Chapter 1', path: '/c1', chapterNumber: 1);
  const ch2 = NovelChapter(name: 'Chapter 2', path: '/c2', chapterNumber: 2);

  test('NovelDownloads saves chapters offline, deduplicates, and groups in reading order', () async {
    NovelDownloads.ensureWired();
    Downloads.resolveNovelHtml = (d) async => '<p>Body for ${d.detail}</p>';

    final added1 = await NovelDownloads.downloadChapters(novel, source, [ch2, ch1], indices: {'/c1': 0, '/c2': 1});
    expect(added1, 2);

    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (Downloads.instance.items.any((d) => d.state != DownloadState.done) && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }

    expect(NovelDownloads.isDownloaded(novel, ch1), isTrue);
    expect(NovelDownloads.isDownloaded(novel, ch2), isTrue);
    expect(await NovelDownloads.localHtmlFor(novel, ch1), '<p>Body for Chapter 1</p>');
    expect(await NovelDownloads.localHtmlFor(novel, ch2), '<p>Body for Chapter 2</p>');

    final added2 = await NovelDownloads.downloadChapters(novel, source, [ch1, ch2], indices: {'/c1': 0, '/c2': 1});
    expect(added2, 0);

    final sets = savedSets(Downloads.instance.items);
    expect(sets.length, 1);
    expect(sets.single.shelf, Shelf.novels);
    expect(sets.single.items.map((d) => NovelDownloads.chapterOf(d).path).toList(), ['/c1', '/c2']);
    expect(NovelDownloads.novelOf(sets.single.first).id, novel.id);
    expect(NovelDownloads.sourceOf(sets.single.first).pluginId, source.pluginId);
  });

  test('light novel queue runs up to 4 concurrent chapters and retryFailed re-queues errors', () async {
    var active = 0;
    var peak = 0;
    var failOnce = true;
    final gate = Completer<void>();

    NovelDownloads.ensureWired();
    Downloads.resolveNovelHtml = (d) async {
      active++;
      if (active > peak) peak = active;
      await gate.future;
      active--;
      if (failOnce && d.detail == 'Chapter 1') {
        failOnce = false;
        throw const DownloadRefused('temporary failure');
      }
      return '<p>${d.detail}</p>';
    };

    final chapters = [for (var i = 1; i <= 5; i++) NovelChapter(name: 'Chapter $i', path: '/c$i', chapterNumber: i.toDouble())];
    final added = await NovelDownloads.downloadChapters(novel, source, chapters);
    expect(added, 5);

    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(peak, 4);
    gate.complete();

    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (Downloads.instance.items.any((d) => d.state == DownloadState.running || d.state == DownloadState.queued) &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }

    expect(Downloads.instance.items.where((d) => d.state == DownloadState.failed).length, 1);
    expect(Downloads.instance.retryFailed(), 1);

    final deadline2 = DateTime.now().add(const Duration(seconds: 5));
    while (Downloads.instance.items.any((d) => d.state != DownloadState.done) && DateTime.now().isBefore(deadline2)) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    expect(Downloads.instance.items.every((d) => d.state == DownloadState.done), isTrue);
  });

  test('network policy classifies offline, mobile, and wifi accurately', () {
    expect(DownloadNetworkPolicy.classify([ConnectivityResult.none]), DownloadNetworkStatus.offline);
    expect(DownloadNetworkPolicy.classify([]), DownloadNetworkStatus.offline);
    expect(DownloadNetworkPolicy.classify([ConnectivityResult.mobile]), DownloadNetworkStatus.noWifi);
    expect(DownloadNetworkPolicy.classify([ConnectivityResult.wifi]), DownloadNetworkStatus.ready);
    expect(DownloadNetworkPolicy.classify([ConnectivityResult.ethernet]), DownloadNetworkStatus.ready);

    DownloadNetworkPolicy.debugStatus = DownloadNetworkStatus.noWifi;
    expect(DownloadNetworkPolicy.instance.allowsStart(wifiOnly: false), isTrue);
    expect(DownloadNetworkPolicy.instance.allowsStart(wifiOnly: true), isFalse);

    DownloadNetworkPolicy.debugStatus = DownloadNetworkStatus.offline;
    expect(DownloadNetworkPolicy.instance.allowsStart(wifiOnly: false), isFalse);
  });

  test('speed tracker keeps bounded rolling history', () {
    final trk = DownloadSpeedTracker(maxSamples: 5);
    for (var i = 1; i <= 8; i++) {
      trk.record(i * 1000);
    }
    expect(trk.samples.length, 5);
    expect(trk.current, 8000);
    expect(trk.peak, 8000);
  });

  test('novel throttle computes delay and failure cooldown accurately', () {
    final now = DateTime(2026, 12, 30, 12, 0, 0);
    expect(
      NovelThrottle.computeWait(delayMs: 1200, jitterMs: 400, randomJitterMs: 100, now: now, nextAllowed: now.add(const Duration(seconds: 2))),
      const Duration(seconds: 2),
    );
    expect(
      NovelThrottle.computeWait(
        delayMs: 500,
        jitterMs: 0,
        randomJitterMs: 0,
        now: now,
        nextAllowed: now.add(const Duration(seconds: 1)),
        cooldownUntil: now.add(const Duration(seconds: 10)),
      ),
      const Duration(seconds: 10),
    );
  });

  test('formatNovelChapter exports HTML, TXT, and Markdown cleanly', () {
    const html = '<h1>Title</h1><p>Hello <b>world</b> &amp; <i>friends</i>.</p>';
    expect(formatNovelChapter(html, 'html'), html);
    expect(formatNovelChapter(html, 'txt'), 'Title\n\nHello world & friends.');
    expect(formatNovelChapter(html, 'md'), '# Title\n\nHello **world** & *friends*.');
  });

  test('packChapterAsCbz creates valid CBZ archive with ComicInfo.xml and pages', () async {
    final chDir = Directory('${tmp.path}${Platform.pathSeparator}ch1');
    await chDir.create(recursive: true);
    await File('${chDir.path}${Platform.pathSeparator}001.png').writeAsBytes([1, 2, 3, 4]);
    await File('${chDir.path}${Platform.pathSeparator}002.png').writeAsBytes([5, 6, 7, 8]);

    final cbzPath = await packChapterAsCbz(
      dir: chDir,
      pageFileNames: const ['001.png', '002.png'],
      seriesTitle: 'My Manga',
      chapterTitle: 'Chapter 1',
    );
    expect(cbzPath, isNotNull);
    final archive = ZipDecoder().decodeBytes(await File(cbzPath!).readAsBytes());
    final names = archive.files.map((f) => f.name).toSet();
    expect(names, containsAll(['ComicInfo.xml', '001.png', '002.png']));
  });

  test('MultiConnDownloader downloads ranged HTTP payload in parallel accurately', () async {
    final payload = Uint8List.fromList(List<int>.generate(5 * 1024 * 1024, (i) => i % 251));
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var rangeHits = 0;
    server.listen((req) async {
      final range = req.headers.value(HttpHeaders.rangeHeader);
      if (range != null && range.startsWith('bytes=')) {
        rangeHits++;
        final parts = range.substring(6).split('-');
        final start = int.parse(parts[0]);
        final end = parts[1].isEmpty ? payload.length - 1 : int.parse(parts[1]);
        req.response.statusCode = HttpStatus.partialContent;
        req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/${payload.length}');
        req.response.headers.contentLength = end - start + 1;
        req.response.add(payload.sublist(start, end + 1));
      } else {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentLength = payload.length;
        req.response.add(payload);
      }
      await req.response.close();
    });

    try {
      final dest = '${tmp.path}${Platform.pathSeparator}video.bin';
      int lastGot = 0, lastTotal = 0;
      final ok = await MultiConnDownloader.tryDownload(
        url: 'http://127.0.0.1:${server.port}/video.bin',
        headers: const {},
        destPath: dest,
        connections: 4,
        stopped: () => false,
        onProgress: (g, t) {
          lastGot = g;
          lastTotal = t;
        },
        limiter: DownloadRateLimiter(),
      );
      expect(ok, isTrue);
      expect(rangeHits, greaterThanOrEqualTo(5)); // 1 probe + 4 parallel segments
      expect(lastGot, payload.length);
      expect(lastTotal, payload.length);
      expect(await File(dest).readAsBytes(), payload);
    } finally {
      await server.close(force: true);
    }
  });

  test('classifyStreamAudio detects Sub, Dub, Dual, and unknown accurately', () {
    expect(classifyStreamAudio('Torrentio 1080p English Dub'), 'dub');
    expect(classifyStreamAudio('AniMixPlay 1080p Japanese Sub'), 'sub');
    expect(classifyStreamAudio('SubsPlease 1080p Dual Audio'), 'dual');
    expect(classifyStreamAudio('MegaPlay', explicitAudio: 'English'), 'dub');
    expect(classifyStreamAudio('MegaPlay', explicitAudio: 'Japanese'), 'sub');
    expect(classifyStreamAudio('Generic 1080p WEB-DL'), 'unknown');
  });

  test('streamSubs sidecar subtitle is downloaded and saved beside direct download', () async {
    final payload = Uint8List.fromList(List<int>.generate(2048, (i) => i % 256));
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      req.response.statusCode = HttpStatus.ok;
      req.response.headers.contentLength = payload.length;
      req.response.add(payload);
      await req.response.close();
    });
    Downloads.subtitleContentHook = (t) async => 'WEBVTT\n\n00:00:01.000 --> 00:00:03.000\nHello from ${t.lang}\n';
    try {
      AppSettings.downloadVideoConnections.set(1);
      final item = await Downloads.instance.add(
        DownloadRequest(
          title: 'Subbed Anime',
          detail: 'S01E01',
          kind: DownloadKind.file,
          url: 'http://127.0.0.1:${server.port}/ep1.mp4',
          subtitleLanguage: 'English',
          meta: const {
            'anime': true,
            'source': 'TestSource',
            'audioTag': 'sub',
            'streamSubs': [
              {'id': 'es', 'lang': 'es', 'language': 'Spanish', 'url': 'https://example.com/es.vtt', 'format': 'vtt'},
              {'id': 'en', 'lang': 'en', 'language': 'English', 'url': 'https://example.com/en.vtt', 'format': 'vtt'},
            ],
          },
        ),
      );
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (item.state != DownloadState.done && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      expect(item.state, DownloadState.done);
      expect(item.subtitles.length, 1);
      expect(item.subtitles.first['lang'], 'en');
      expect(await File(item.subtitles.first['path']!).readAsString(), contains('Hello from en'));
    } finally {
      Downloads.subtitleContentHook = null;
      await server.close(force: true);
    }
  });
}
