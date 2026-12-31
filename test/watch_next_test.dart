import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart';
import 'package:vyse_tv/data/downloads/downloads.dart';
import 'package:vyse_tv/data/playback/watch_next.dart';
import 'package:vyse_tv/data/playback/watch_progress.dart';
import 'package:vyse_tv/screens/home/up_next.dart';
import 'package:vyse_tv/screens/player/player_page.dart' show PlayerEpisode;

const _channel = MethodChannel('vyse/watch_next');

Media _movie(int id, {String title = 'Test Movie'}) => Media(
  id: id,
  title: title,
  isTv: false,
  overview: 'A sample movie overview.',
  posterPath: '/poster_$id.jpg',
  backdropPath: '/backdrop_$id.jpg',
);

Media _show(int id, {String title = 'Test Show'}) => Media(
  id: id,
  title: title,
  isTv: true,
  overview: 'A sample series overview.',
  posterPath: '/show_poster_$id.jpg',
  backdropPath: '/show_backdrop_$id.jpg',
);

Media _anime(int id, {String title = 'Test Anime'}) => Media(
  id: id,
  title: title,
  isTv: true,
  anime: true,
  overview: 'A sample anime overview.',
  posterPath: 'https://cdn.example.com/anime_$id.jpg',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final calls = <MethodCall>[];
  var nativeSupported = true;
  var remoteIds = <String>[];

  Future<void> flushMicrotasks() async {
    for (var i = 0; i < 6; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  setUp(() async {
    calls.clear();
    nativeSupported = true;
    remoteIds = <String>[];
    SharedPreferences.setMockInitialValues({});
    WatchNext.debugReset();
    UpNext.debugReset();
    await AppSettings.initialize();
    await WatchProgress.initialize();
    WatchProgress.clear();
    AppSettings.androidTvWatchNext.set(true);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'isSupported':
          return nativeSupported;
        case 'listWatchNextIds':
          return List<String>.from(remoteIds);
        case 'upsertWatchNext':
          final id = (call.arguments as Map)['internalProviderId'] as String;
          if (!remoteIds.contains(id)) remoteIds.add(id);
          return true;
        case 'removeWatchNext':
          remoteIds.remove(call.arguments as String);
          return true;
        case 'clearAllWatchNext':
          remoteIds.clear();
          return true;
        default:
          return null;
      }
    });
  });

  tearDown(() {
    WatchNext.debugReset();
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  group('URI building and parsing', () {
    test('round-trips movie, episode, anime, addon, and download play URIs', () {
      final movieUri = WatchNext.buildPlayUri(key: 'movie/550');
      final movie = WatchNext.parsePlayUri(movieUri);
      expect(movie, isNotNull);
      expect(movie!.key, 'movie/550');
      expect(movie.season, isNull);
      expect(movie.episode, isNull);
      expect(movie.isDownload, isFalse);

      final epUri = WatchNext.buildPlayUri(key: 'tv/1399', season: 2, episode: 5);
      final ep = WatchNext.parsePlayUri(epUri);
      expect(ep, isNotNull);
      expect(ep!.key, 'tv/1399');
      expect(ep.season, 2);
      expect(ep.episode, 5);

      final animeUri = WatchNext.buildPlayUri(key: 'anime/21', season: 0, episode: 12);
      final anime = WatchNext.parsePlayUri(animeUri);
      expect(anime, isNotNull);
      expect(anime!.key, 'anime/21');
      expect(anime.season, 0);
      expect(anime.episode, 12);

      final addonUri = WatchNext.buildPlayUri(key: 'meta/tt0944947', season: 1, episode: 3);
      final addon = WatchNext.parsePlayUri(addonUri);
      expect(addon, isNotNull);
      expect(addon!.key, 'meta/tt0944947');
      expect(addon.season, 1);
      expect(addon.episode, 3);

      final dlUri = WatchNext.buildDownloadPlayUri('dl-42');
      final dl = WatchNext.parsePlayUri(dlUri);
      expect(dl, isNotNull);
      expect(dl!.isDownload, isTrue);
      expect(dl.downloadId, 'dl-42');
    });

    test('ignores non-play deep links such as LAN bubble invites', () {
      expect(WatchNext.parsePlayUri('vysetv://bubble?id=abc'), isNull);
      expect(WatchNext.parsePlayUri('https://example.com/play?key=movie/1'), isNull);
      expect(WatchNext.parsePlayUri('vysetv://play'), isNull);
      expect(WatchNext.parsePlayUri(''), isNull);
      expect(WatchNext.parsePlayUri(null), isNull);
    });
  });

  group('Platform gating and safe no-op', () {
    test('no-ops completely on non-Android platforms without invoking channel', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      await WatchNext.start();
      expect(WatchNext.supported, isFalse);
      expect(WatchNext.offered, isFalse);
      expect(calls, isEmpty);
    });

    test('no-ops cleanly on Android phones/tablets when TvProvider is unavailable', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      nativeSupported = false;
      await WatchNext.start();
      expect(WatchNext.supported, isFalse);
      expect(WatchNext.offered, isFalse);
      expect(calls.map((c) => c.method), ['isSupported']);

      WatchProgress.record(
        _movie(550),
        position: const Duration(minutes: 10),
        duration: const Duration(hours: 2),
      );
      WatchNext.flush();
      await flushMicrotasks();
      expect(calls.map((c) => c.method), ['isSupported']);
    });
  });

  group('Watch Next publishing lifecycle on Android TV', () {
    test('publishes meaningful progress (>30s or >=2%), updates without duplicates, and removes at >=95%', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      var now = DateTime(2026, 6, 1, 12, 0, 0);
      WatchNext.debugNow = () => now;

      await WatchNext.start();
      await flushMicrotasks();
      expect(WatchNext.supported, isTrue);
      calls.clear();

      // 10s of a 2h movie (<30s and <2%): ignored.
      WatchProgress.record(
        _movie(550, title: 'Fight Club'),
        position: const Duration(seconds: 10),
        duration: const Duration(hours: 2),
      );
      WatchNext.flush();
      await flushMicrotasks();
      expect(calls.where((c) => c.method == 'upsertWatchNext'), isEmpty);

      // 45s of a 2h movie (>=30s): published as WATCH_NEXT_TYPE_CONTINUE.
      WatchProgress.record(
        _movie(550, title: 'Fight Club'),
        position: const Duration(seconds: 45),
        duration: const Duration(hours: 2),
      );
      WatchNext.flush();
      await flushMicrotasks();
      final upserts1 = calls.where((c) => c.method == 'upsertWatchNext').toList();
      expect(upserts1, hasLength(1));
      final p1 = (upserts1.single.arguments as Map).cast<String, Object?>();
      expect(p1['internalProviderId'], 'movie/550');
      expect(p1['type'], 'movie');
      expect(p1['watchNextType'], 'continue');
      expect(p1['title'], 'Fight Club');
      expect(p1['posterArtUri'], 'https://image.tmdb.org/t/p/w780/backdrop_550.jpg');
      expect(p1['posterArtAspectRatio'], '16_9');
      expect(p1['durationMillis'], const Duration(hours: 2).inMilliseconds);
      expect(p1['lastPlaybackPositionMillis'], const Duration(seconds: 45).inMilliseconds);
      expect(p1['intentUri'], 'vysetv://play?key=movie%2F550');

      // Small periodic tick (+5s) before 30s throttle window: not re-sent until flushed.
      calls.clear();
      now = now.add(const Duration(seconds: 5));
      WatchProgress.record(
        _movie(550, title: 'Fight Club'),
        position: const Duration(seconds: 50),
        duration: const Duration(hours: 2),
      );
      await flushMicrotasks();
      expect(calls.where((c) => c.method == 'upsertWatchNext'), isEmpty);

      // Pause/exit flush immediately updates the exact position for the same internalProviderId.
      WatchNext.flush();
      await flushMicrotasks();
      final upserts2 = calls.where((c) => c.method == 'upsertWatchNext').toList();
      expect(upserts2, hasLength(1));
      expect((upserts2.single.arguments as Map)['lastPlaybackPositionMillis'], 50000);
      expect(remoteIds, ['movie/550']);

      // Finishing (>=95%) removes the card cleanly.
      calls.clear();
      WatchProgress.record(
        _movie(550, title: 'Fight Club'),
        position: const Duration(minutes: 115),
        duration: const Duration(hours: 2),
      );
      WatchNext.flush();
      await flushMicrotasks();
      final removes = calls.where((c) => c.method == 'removeWatchNext').toList();
      expect(removes, hasLength(1));
      expect(removes.single.arguments, 'movie/550');
      expect(remoteIds, isEmpty);
    });

    test('publishes TV episodes with season/episode metadata and handles Up Next payloads', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await WatchNext.start();
      await flushMicrotasks();
      calls.clear();

      final show = _show(1399, title: 'Game of Thrones');
      WatchProgress.record(
        show,
        position: const Duration(minutes: 12),
        duration: const Duration(minutes: 55),
        season: 1,
        episode: 2,
        episodeName: 'The Kingsroad',
      );
      WatchNext.flush();
      await flushMicrotasks();

      final upsert = calls.where((c) => c.method == 'upsertWatchNext').single.arguments as Map;
      expect(upsert['internalProviderId'], 'tv/1399');
      expect(upsert['type'], 'tv_episode');
      expect(upsert['watchNextType'], 'continue');
      expect(upsert['title'], 'Game of Thrones');
      expect(upsert['episodeTitle'], 'The Kingsroad');
      expect(upsert['seasonNumber'], 1);
      expect(upsert['episodeNumber'], 2);
      expect(upsert['intentUri'], 'vysetv://play?key=tv%2F1399&s=1&e=2');

      // When finished with a known next episode, buildEntryPayload produces WATCH_NEXT_TYPE_NEXT
      // with no playback position bar and deep-link to the next episode.
      final finishedEntry = WatchEntry(
        media: show,
        season: 1,
        episode: 2,
        episodeName: 'The Kingsroad',
        position: const Duration(minutes: 54),
        duration: const Duration(minutes: 55),
        updated: DateTime(2026, 6, 1),
      );
      final nextPayload = WatchNext.buildEntryPayload(
        finishedEntry,
        nextEpisode: const PlayerEpisode(season: 1, number: 3, name: 'Lord Snow', runtime: 58),
      );
      expect(nextPayload, isNotNull);
      expect(nextPayload!['internalProviderId'], 'tv/1399');
      expect(nextPayload['watchNextType'], 'next');
      expect(nextPayload['seasonNumber'], 1);
      expect(nextPayload['episodeNumber'], 3);
      expect(nextPayload['episodeTitle'], 'Lord Snow');
      expect(nextPayload['durationMillis'], 58 * 60 * 1000);
      expect(nextPayload.containsKey('lastPlaybackPositionMillis'), isFalse);
      expect(nextPayload['intentUri'], 'vysetv://play?key=tv%2F1399&s=1&e=3');
    });

    test('anime episode omits seasonNumber 0 and falls back to 2_3 poster art', () {
      final entry = WatchEntry(
        media: _anime(21, title: 'One Piece'),
        season: 0,
        episode: 12,
        position: const Duration(minutes: 10),
        duration: const Duration(minutes: 24),
        updated: DateTime(2026, 6, 1),
      );
      final payload = WatchNext.buildEntryPayload(entry);
      expect(payload, isNotNull);
      expect(payload!['internalProviderId'], 'anime/21');
      expect(payload['type'], 'tv_episode');
      expect(payload.containsKey('seasonNumber'), isFalse);
      expect(payload['episodeNumber'], 12);
      expect(payload['episodeTitle'], 'E12');
      expect(payload['posterArtUri'], 'https://cdn.example.com/anime_21.jpg');
      expect(payload['posterArtAspectRatio'], '2_3');
    });

    test('removes dismissed/deleted history items and clears all on history clear or setting off', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await WatchNext.start();
      await flushMicrotasks();

      final m1 = _movie(1, title: 'First');
      final m2 = _movie(2, title: 'Second');
      WatchProgress.record(m1, position: const Duration(minutes: 5), duration: const Duration(hours: 1));
      WatchProgress.record(m2, position: const Duration(minutes: 5), duration: const Duration(hours: 1));
      WatchNext.flush();
      await flushMicrotasks();
      expect(remoteIds.toSet(), {'movie/1', 'movie/2'});

      // Dismissing one item removes only that card.
      calls.clear();
      WatchProgress.dismiss(m1);
      await flushMicrotasks();
      expect(calls.where((c) => c.method == 'removeWatchNext').map((c) => c.arguments), ['movie/1']);
      expect(remoteIds, ['movie/2']);

      // Turning the settings toggle OFF clears all entries.
      calls.clear();
      AppSettings.androidTvWatchNext.set(false);
      await flushMicrotasks();
      expect(calls.where((c) => c.method == 'clearAllWatchNext'), hasLength(1));
      expect(remoteIds, isEmpty);

      // While OFF, new progress does not publish anything.
      calls.clear();
      WatchProgress.record(_movie(3, title: 'Third'), position: const Duration(minutes: 10), duration: const Duration(hours: 1));
      WatchNext.flush();
      await flushMicrotasks();
      expect(calls.where((c) => c.method == 'upsertWatchNext'), isEmpty);

      // Turning the toggle back ON republishes eligible titles.
      calls.clear();
      AppSettings.androidTvWatchNext.set(true);
      await flushMicrotasks();
      expect(remoteIds.toSet(), {'movie/2', 'movie/3'});

      // Clearing history invokes clearAllWatchNext.
      calls.clear();
      WatchProgress.clear();
      await flushMicrotasks();
      expect(calls.where((c) => c.method == 'clearAllWatchNext'), hasLength(1));
      expect(remoteIds, isEmpty);
    });

    test('reconciles stale remote Watch Next entries on startup', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      remoteIds = ['movie/999'];
      await WatchNext.start();
      await flushMicrotasks();
      expect(calls.where((c) => c.method == 'removeWatchNext').map((c) => c.arguments), ['movie/999']);
      expect(remoteIds, isEmpty);
    });

    test('publishes and removes downloaded local video cards', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await WatchNext.start();
      await flushMicrotasks();
      calls.clear();

      final download = DownloadItem.fromJson({
        'id': 'local-1',
        'title': 'Sample Local Clip',
        'detail': '2026',
        'poster': 'https://cdn.example.com/clip.jpg',
        'kind': 'file',
        'url': 'https://cdn.example.com/clip.mp4',
        'path': '/storage/emulated/0/Movies/clip.mp4',
        'added': DateTime(2026, 6, 1).toIso8601String(),
        'state': 'done',
        'pos': 45000,
        'dur': 600000,
      })!;

      WatchNext.syncDownload(download);
      WatchNext.flush();
      await flushMicrotasks();
      final upsert = calls.where((c) => c.method == 'upsertWatchNext').single.arguments as Map;
      expect(upsert['internalProviderId'], 'download/local-1');
      expect(upsert['type'], 'clip');
      expect(upsert['watchNextType'], 'continue');
      expect(upsert['intentUri'], 'vysetv://play?download=local-1');

      calls.clear();
      WatchNext.removeDownload('local-1');
      await flushMicrotasks();
      expect(calls.where((c) => c.method == 'removeWatchNext').map((c) => c.arguments), ['download/local-1']);
      expect(remoteIds, isEmpty);
    });

    test('skips adult-tagged downloads when animeAdult is off', () {
      AppSettings.animeAdult.set(false);
      final adultDl = DownloadItem.fromJson({
        'id': 'adult-1',
        'title': 'Adult Clip',
        'detail': '2026',
        'kind': 'file',
        'url': 'https://cdn.example.com/a.mp4',
        'path': '/tmp/a.mp4',
        'added': DateTime(2026, 6, 1).toIso8601String(),
        'state': 'done',
        'pos': 60000,
        'dur': 600000,
        'meta': {'adult': true},
      })!;
      expect(WatchNext.buildDownloadPayload(adultDl), isNull);
      AppSettings.animeAdult.set(true);
      expect(WatchNext.buildDownloadPayload(adultDl), isNotNull);
    });
  });
}
