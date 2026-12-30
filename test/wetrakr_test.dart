// WeTrakr (lib/data/trackers/wetrakr_tracker.dart) against a made-up WeTrakr
// (dpad/bed/fake_wetrakr.dart): signing in, renewing, scrobbling, marks and lists both ways,
// and what happens when it's offline, slow, refusing, or never told that a film was stopped.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart';
import 'package:vyse_tv/data/playback/watch_progress.dart';
import 'package:vyse_tv/data/profiles/profiles.dart';
import 'package:vyse_tv/data/trackers/library_import.dart';
import 'package:vyse_tv/data/trackers/media_ref.dart';
import 'package:vyse_tv/data/trackers/outbox.dart';
import 'package:vyse_tv/data/trackers/rate_gate.dart';
import 'package:vyse_tv/data/trackers/token_store.dart';
import 'package:vyse_tv/data/trackers/tracker.dart';
import 'package:vyse_tv/data/trackers/tracker_hub.dart';
import 'package:vyse_tv/data/trackers/watched_sync.dart';
import 'package:vyse_tv/data/trackers/wetrakr_tracker.dart';

import 'dpad/bed/fake_net.dart';
import 'dpad/bed/fake_wetrakr.dart';

const id = TrackerId.wetrakr;
const length = Duration(minutes: 40);

TrackerState get state => TrackerHub.states.value[id]!;
OutboxItem? waiting(String kind, MediaRef ref) => Outbox.find(id, kind, ref.itemKey);

/// The answers of everything else the app asks: TMDB's title pages, and ani.zip's episodes.
FakeReply? elsewhere(String method, Uri u) {
  final title = RegExp(r'/(movie|tv)/(\d+)$').firstMatch(u.path);
  if (title != null && u.host != 'api.ani.zip') {
    final n = int.parse(title[2]!);
    return FakeReply.json({'id': n, 'title': 'Film $n', 'name': 'Show $n', 'runtime': 100, 'episode_run_time': [50], 'genres': <Object>[]});
  }
  if (u.host == 'api.ani.zip') {
    if (u.queryParameters['anilist_id'] != '777') return FakeReply.json({'episodes': <String, Object>{}, 'mappings': <String, Object>{}});
    return FakeReply.json({
      'mappings': {'thetvdb_id': 5000, 'themoviedb_id': '6000'},
      'episodes': {
        for (var n = 1; n <= 3; n++) '$n': {'tvdbId': 9000 + n, 'seasonNumber': 2, 'episodeNumber': n, 'absoluteEpisodeNumber': 25 + n},
      },
    });
  }
  return null;
}

Future<void> until(bool Function() done, {String? what}) async {
  for (var i = 0; i < 400; i++) {
    if (done()) return;
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
  fail('never happened: ${what ?? 'condition'}');
}

/// Lets whatever is on its way arrive.
Future<void> quiet() => Future<void>.delayed(const Duration(milliseconds: 120));

var _film = 5000;
MediaRef film() => MediaRef(kind: MediaKind.movie, key: 'movie/${++_film}', title: 'Film $_film', year: 2008, tmdb: _film);
Media filmMedia() => Media.fromJson({'id': ++_film, 'title': 'Film $_film', 'release_date': '2008-07-16'}, tv: false);
Media showMedia() => Media.fromJson({'id': ++_film, 'name': 'Show $_film', 'first_air_date': '2011-04-17'}, tv: true);

void play(Object owner, MediaRef ref, double from, double to) {
  for (var p = length * from; ; p += const Duration(seconds: 20)) {
    if (p > length * to) p = length * to;
    TrackerHub.playback(owner, ref, playing: true, position: p, duration: length);
    if (p >= length * to) return;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeWeTrakr server;
  late Directory dir;

  TrackerToken token({Duration left = const Duration(days: 7)}) {
    final t = server.tokens();
    return TrackerToken(
      access: t['access_token'] as String,
      refresh: t['refresh_token'] as String,
      expiresAt: DateTime.now().add(left),
      userId: '42',
      userName: 'Zoë',
      clientId: FakeWeTrakr.key,
      createdAt: DateTime.now(),
    );
  }

  /// Signed in already, as at an ordinary start.
  Future<void> signedIn({Duration left = const Duration(days: 7)}) async {
    await TokenStore.write(id, token(left: left));
    await TrackerHub.reload();
  }

  setUpAll(() => HttpOverrides.global = FakeHttp(elsewhere));

  setUp(() async {
    server = FakeWeTrakr();
    WeTrakrTracker.debugClientId = FakeWeTrakr.key;
    WeTrakrTracker.debugClient = server.client;
    WeTrakrTracker.gate = RateGate(serial: true);
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    WatchProgress.entries.value = const [];
    MyList.items.value = const [];
    AppSettings.wetrakrScrobble.value = true;
    AppSettings.wetrakrList.value = true;
    AppSettings.wetrakrHistory.value = false;
    dir = await Directory.systemTemp.createTemp('vyse_wetrakr');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    await TrackerHub.reload();
  });

  tearDown(() async {
    Outbox.removeService(id);
    await quiet();
    WeTrakrTracker.debugClient = null;
    WeTrakrTracker.debugClientId = null;
    try {
      await dir.delete(recursive: true);
    } on FileSystemException {
      // (the outbox was still writing: the system clears its temp folder)
    }
  });

  group('without a key', () {
    test('nothing is set up, and nothing is ever asked', () async {
      WeTrakrTracker.debugClientId = '';
      await TrackerHub.reload();
      expect(state.configured, isFalse);
      final ref = film(), owner = Object();
      play(owner, ref, 0, .9);
      TrackerHub.playerClosed(owner);
      TrackerHub.myListToggle(filmMedia());
      await WatchedSync.pull(on: (x) => x == id && state.connected, force: true);
      await quiet();
      expect(server.calls, isEmpty);
      expect(Outbox.count(id), 0);
    });
  });

  group('signing in', () {
    test('a code to enter, then connected under the account\'s name, with no secret sent', () async {
      server.pendingPolls = 2;
      DeviceCode? shown;
      final name = await TrackerHub.connectWeTrakr(onCode: (c) => shown = c, cancelled: () => false);
      expect(shown!.userCode, 'K7PX4M');
      expect(shown!.site, 'wetrakr.com/activate');
      expect(name, 'Zoë');
      expect(state.connected, isTrue);
      expect((await TokenStore.read(id))!.refresh, server.refresh);
      expect(server.calledWith('POST /oauth/device/token').length, 3);
      for (final h in server.headers) {
        expect(h['wetrakr-api-version'], '1');
        expect(h['wetrakr-api-key'], FakeWeTrakr.key);
        expect(h['user-agent'], startsWith('VyseTV/'));
      }
      expect(jsonEncode(server.bodies), isNot(contains('secret')));
    });

    test('declined, or the code ran out: said so, and not signed in', () async {
      for (final (status, says) in [(418, 'declined'), (410, 'expired')]) {
        server
          ..pendingPolls = 0
          ..verdict = FakeWeTrakr.reply({'error': 'x'}, status);
        await expectLater(
          TrackerHub.connectWeTrakr(onCode: (_) {}, cancelled: () => false),
          throwsA(predicate((e) => '$e'.contains(says), says)),
        );
      }
      expect(state.connected, isFalse);
      expect(await TokenStore.read(id), isNull);
    });

    test('a key WeTrakr does not know: said so at once', () async {
      server.meddle = (_) => FakeWeTrakr.reply({'error': 'invalid_client', 'message': 'Unknown client_id.'}, 401);
      await expectLater(TrackerHub.connectWeTrakr(onCode: (_) {}, cancelled: () => false), throwsA(isA<TrackerAuthException>()));
    });

    test('closing the box stops the asking', () async {
      server.pendingPolls = 1000;
      var closed = false;
      final done = expectLater(TrackerHub.connectWeTrakr(onCode: (_) {}, cancelled: () => closed), throwsA(isA<TrackerSkipException>()));
      await until(() => server.calledWith('POST /oauth/device/token').length > 1);
      closed = true;
      await done;
      final asked = server.calls.length;
      await quiet();
      expect(server.calls.length, asked);
    });

    test('a connection that drops while waiting does not end it', () async {
      server.pendingPolls = 0;
      var drops = 2;
      server.meddle = (r) => r.url.path == '/oauth/device/token' && drops-- > 0 ? throw const SocketException('gone') : null;
      expect(await TrackerHub.connectWeTrakr(onCode: (_) {}, cancelled: () => false), 'Zoë');
    });

    test('disconnecting ends it there too, and forgets it here', () async {
      await signedIn();
      await TrackerHub.disconnect(id);
      await until(() => server.calls.contains('POST /oauth/logout'));
      expect(server.bodyOf('POST /oauth/logout'), {'refresh_token': server.refresh});
      expect(await TokenStore.read(id), isNull);
      expect(state.connected, isFalse);
      expect(state.configured, isTrue);
    });
  });

  group('renewing the sign-in', () {
    test('run out: two calls at once renew it once, and the new pair is kept', () async {
      await signedIn(left: const Duration(seconds: -1));
      await Future.wait([WeTrakrTracker.scrobble('start', film(), 5), WeTrakrTracker.scrobble('start', film(), 6)]);
      expect(server.refreshes, 1);
      expect((await TokenStore.read(id))!.refresh, server.refresh);
      expect((await TokenStore.read(id))!.userName, 'Zoë');
    });

    test('turned down early (revoked, or a clock that is off): renewed and sent again', () async {
      await signedIn();
      server.access.clear();
      await WeTrakrTracker.scrobble('start', film(), 5);
      expect(server.refreshes, 1);
      expect(server.playing, 'start 5');
    });

    test('a day before the end it is renewed ahead; when that fails, the old one is still used', () async {
      await signedIn(left: const Duration(hours: 5));
      server.meddle = (r) => r.url.path == '/oauth/token/refresh' ? http.Response('down', 503) : null;
      await WeTrakrTracker.scrobble('start', film(), 5);
      expect(server.playing, 'start 5');
      expect((await TokenStore.read(id))!.access, server.access.single);
    });

    test('no longer good: updates wait, Reconnect shows, and signing in again sends them', () async {
      await signedIn(left: const Duration(seconds: -1));
      server.refresh = 'another';
      final m = filmMedia();
      TrackerHub.markFilm(m, watched: true);
      await until(() => state.reconnect, what: 'reconnect');
      expect(state.pending, 1);
      expect(server.calledWith('POST /sync/tracking'), isEmpty);
      server.pendingPolls = 0;
      await TrackerHub.connectWeTrakr(onCode: (_) {}, cancelled: () => false);
      await until(() => server.calls.contains('POST /sync/tracking'));
      await until(() => state.pending == 0);
      expect(state.reconnect, isFalse);
    });

    test('WeTrakr down while renewing: still signed in, tried again later', () async {
      await signedIn(left: const Duration(seconds: -1));
      server.meddle = (r) => http.Response('<html>', 503);
      TrackerHub.markFilm(filmMedia(), watched: true);
      await until(() => state.note != null);
      expect(state.reconnect, isFalse);
      expect(state.pending, 1);
    });

    test('disconnected while it was being renewed: not signed in again by it', () async {
      await signedIn(left: const Duration(seconds: -1));
      final held = Completer<void>();
      WeTrakrTracker.debugClient = _Slow(server.client, '/oauth/token/refresh', held);
      final call = WeTrakrTracker.scrobble('start', film(), 5).catchError((Object _) {});
      await until(() => (WeTrakrTracker.debugClient! as _Slow).reached);
      await TokenStore.delete(id);
      held.complete();
      await call;
      expect(await TokenStore.read(id), isNull);
    });
  });

  group('while watching', () {
    test('started, then watched past 80%: one play there, nothing left waiting', () async {
      await signedIn();
      final ref = film(), owner = Object();
      play(owner, ref, 0, .3);
      await until(() => server.playing != null, what: 'a start');
      final sent = server.bodyOf('POST /scrobble/start');
      expect(sent['movie'], {'title': ref.title, 'year': 2008, 'ids': {'tmdb': ref.tmdb}});
      expect(sent.containsKey('show'), isFalse);
      expect(waiting('close', ref), isNotNull, reason: 'the stop it is owed');
      expect(state.pending, 0, reason: "and that isn't shown as an update waiting");
      play(owner, ref, .3, .85);
      expect(waiting('watched', ref), isNotNull);
      TrackerHub.playerClosed(owner);
      await until(() => server.plays.isNotEmpty, what: 'the play');
      await quiet();
      expect(server.plays, hasLength(1));
      expect(waiting('watched', ref), isNull);
      expect(waiting('close', ref), isNull);
      expect(server.calledWith('POST /sync/tracking'), isEmpty, reason: 'not sent a second time');
    });

    test('closed part-way: stays paused there, never counted', () async {
      await signedIn();
      final ref = film(), owner = Object();
      play(owner, ref, 0, .5);
      await until(() => server.playing != null);
      TrackerHub.playerClosed(owner);
      await until(() => server.playing == 'pause 50');
      expect(server.plays, isEmpty);
      expect(waiting('close', ref), isNull);
    });

    test('jumped to the end to see how it finishes: under the watched point', () async {
      await signedIn();
      final ref = film(), owner = Object();
      play(owner, ref, 0, .1);
      await until(() => server.playing != null);
      play(owner, ref, .9, .93);
      TrackerHub.playerClosed(owner);
      await until(() => server.playing == 'pause 79.9');
      expect(server.plays, isEmpty);
    });

    test('opened and closed again: the start is taken back', () async {
      await signedIn();
      final ref = film(), owner = Object();
      play(owner, ref, 0, .005);
      await until(() => server.playing != null);
      TrackerHub.playerClosed(owner);
      await until(() => server.calls.contains('DELETE /scrobble/playing'));
      await until(() => waiting('close', ref) == null);
      expect(server.playing, isNull);
      expect(server.calledWith('POST /scrobble/stop'), isEmpty);
    });

    test('VyseTV killed while it played: the stop goes at the next start', () async {
      await signedIn();
      final ref = film(), owner = Object();
      play(owner, ref, 0, .4);
      await until(() => server.playing != null);
      await quiet(); // (the file is written)
      await TrackerHub.reload(); // the app starts again, and nothing is playing
      await until(() => server.playing == 'pause 40', what: 'the stop owed');
      await until(() => waiting('close', ref) == null);
      expect(server.plays, isEmpty);
      TrackerHub.playerClosed(owner);
    });

    test('a stop that did not get there is tried again', () async {
      await signedIn();
      final ref = film(), owner = Object();
      play(owner, ref, 0, .4);
      await until(() => server.playing != null);
      server.meddle = (r) => throw const SocketException('offline');
      play(owner, ref, .4, .6);
      TrackerHub.playerClosed(owner);
      await until(() => state.problem != null);
      final owed = waiting('close', ref)!;
      expect(owed.data['pct'], 60);
      expect(owed.nextAt.difference(DateTime.now()), lessThan(const Duration(minutes: 1)));
      server.meddle = null;
      await quiet();
      await TrackerHub.reload();
      await until(() => server.playing == 'pause 60');
      await until(() => waiting('close', ref) == null);
    });

    test('too late for that (WeTrakr has counted it by itself): nothing is sent', () async {
      await signedIn();
      final ref = film();
      Outbox.put(OutboxItem(service: id, kind: 'close', key: ref.itemKey, data: {
        'ref': ref.toJson(),
        'pct': 40.0,
        'until': DateTime.now().subtract(const Duration(minutes: 1)).millisecondsSinceEpoch,
      }));
      await quiet();
      await TrackerHub.reload();
      await until(() => waiting('close', ref) == null);
      expect(server.calls, isEmpty);
    });

    test('a watch whose stop fails goes into the history instead, as another play', () async {
      await signedIn();
      server.meddle = (r) => r.url.path == '/scrobble/stop' ? http.Response('oops', 500) : null;
      final ref = film(), owner = Object();
      play(owner, ref, 0, .9);
      TrackerHub.playerClosed(owner);
      await until(() => server.calls.contains('POST /sync/tracking'));
      final sent = server.bodyOf('POST /sync/tracking');
      expect(sent['allow_rewatch'], isTrue);
      expect(sent['movies'][0]['status'], 'watched');
      expect(sent['movies'][0]['tracked_at'], matches(RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:00Z$')));
      await until(() => waiting('watched', ref) == null);
      expect(waiting('close', ref), isNull);
    });

    test('a title WeTrakr does not have: left at that', () async {
      await signedIn();
      server.meddle = (r) => r.url.path.startsWith('/scrobble') ? FakeWeTrakr.reply({'error': 'NOT_FOUND'}, 404) : null;
      final ref = film(), owner = Object();
      play(owner, ref, 0, .9);
      TrackerHub.playerClosed(owner);
      await until(() => state.unmatched == 1);
      await quiet();
      expect(Outbox.items.where((i) => i.service == id), isEmpty);
      expect(state.problem, isNull);
    });

    test('a jump is told, as a start from the new spot', () async {
      await signedIn();
      final ref = film(), owner = Object();
      play(owner, ref, 0, .1);
      await until(() => server.playing == 'start 10');
      TrackerHub.playback(owner, ref, playing: true, position: length * .5, duration: length);
      await until(() => server.playing == 'start 50');
      TrackerHub.playerClosed(owner);
    });

    test('switched off: not a word', () async {
      await signedIn();
      AppSettings.wetrakrScrobble.value = false;
      final ref = film(), owner = Object();
      play(owner, ref, 0, .9);
      TrackerHub.playerClosed(owner);
      TrackerHub.markFilm(filmMedia(), watched: true);
      await quiet();
      expect(server.calls, isEmpty);
    });
  });

  group('anime', () {
    const season2 = MediaRef(kind: MediaKind.anime, key: 'anime/777', title: 'A', anilist: 777, episode: 2);

    test('an episode goes by its MyAnimeList id alone, counted from 1', () async {
      await signedIn();
      await WeTrakrTracker.scrobble('start', const MediaRef(kind: MediaKind.anime, key: 'anime/1', title: 'A', anilist: 1, mal: 25777, episode: 3), 5);
      expect(server.bodies.last['show'], {'ids': {'myanimelist': 25777}});
      expect(server.bodies.last['episode'], {'season': 1, 'number': 3});
    });

    test("without one, by its place on TheTVDB; marks go by the episodes' own ids", () async {
      await signedIn();
      await WeTrakrTracker.scrobble('start', season2, 5);
      expect(server.bodies.last['show'], {'ids': {'tvdb': 5000}});
      expect(server.bodies.last['episode'], {'season': 2, 'number': 2});
      await WeTrakrTracker.removeHistory([season2]);
      expect(server.bodies.last, {'episodes': [{'ids': {'tvdb': 9002}, 'status': 'watched'}]});
    });

    test('taken out of History: only its own season goes, not the whole show', () async {
      await signedIn();
      await WeTrakrTracker.historyRemove(const MediaRef(kind: MediaKind.anime, key: 'anime/777', title: 'A', anilist: 777));
      expect(server.bodies.last.keys, ['episodes']);
      expect(server.bodies.last['episodes'], hasLength(3));
    });

    test('a film is a film, also when it is only marked', () async {
      await signedIn();
      final m = Media(id: 55, title: 'Anime film', isTv: false, anime: true, year: '2016');
      final ref = MediaRef.fromJson(MediaRef.playing(m)!.toJson())!;
      await WeTrakrTracker.addHistory([ref], DateTime.utc(2026, 12, 1), rewatch: false);
      expect(server.bodies.last['movies'][0]['ids'], {'anilist': 55});
    });

    test('nothing to find it by: skipped, not guessed', () async {
      await signedIn();
      await expectLater(
        WeTrakrTracker.scrobble('start', const MediaRef(kind: MediaKind.anime, key: 'anime/2', title: 'A', anilist: 2, episode: 1), 5),
        throwsA(isA<TrackerSkipException>().having((e) => e.unmatched, 'unmatched', isTrue)),
      );
      expect(server.calls, isEmpty);
    });
  });

  group('marks and My List, from here to there', () {
    EpisodeMark ep(int s, int n) => (season: s, number: n, name: null, runtime: 50);

    test('a season marked watched: one request, by season, adding no play to what is watched there', () async {
      await signedIn();
      final m = showMedia();
      TrackerHub.markEpisodes(m, [ep(1, 1), ep(1, 2), ep(2, 1)], watched: true);
      await until(() => state.pending == 0 && server.calls.isNotEmpty);
      expect(server.calls, ['POST /sync/tracking']);
      final sent = server.bodies.single;
      expect(sent['allow_rewatch'], isFalse);
      final show = sent['shows'][0] as Map;
      expect(show['ids'], {'tmdb': m.id});
      expect(show.containsKey('status'), isFalse, reason: 'a status on the show itself is not asked for');
      expect([for (final s in show['seasons']) (s['number'], [for (final e in s['episodes']) e['number']].join(','))], [(1, '1,2'), (2, '1')]);
      expect(show['seasons'][0]['episodes'][0]['status'], 'watched');
    });

    test('marked unwatched: every play of it goes', () async {
      await signedIn();
      final m = filmMedia();
      TrackerHub.markFilm(m, watched: true);
      await until(() => server.calls.isNotEmpty && state.pending == 0);
      TrackerHub.markFilm(m, watched: false);
      await until(() => server.calls.contains('POST /sync/tracking/remove/all'));
      expect(server.bodies.last['movies'][0], containsPair('status', 'watched'));
    });

    test('watched there already is as good as done; refused is said; not known is counted', () async {
      await signedIn();
      server.wrote = {'added': {'total': 0}, 'errored': {'movies': [{'error': 'Already watched!'}]}};
      TrackerHub.markFilm(filmMedia(), watched: true);
      await until(() => server.calls.length == 1 && state.pending == 0);
      expect((state.problem, state.unmatched), (null, 0));
      server.wrote = {'added': {'total': 0}, 'errored': {'movies': [{'error': 'status is required'}]}};
      TrackerHub.markFilm(filmMedia(), watched: true);
      await until(() => state.problem != null);
      expect(state.problem, contains('status is required'));
      server.wrote = {'added': {'total': 0}, 'notFound': {'movies': [{'ids': {'tmdb': 1}}]}};
      TrackerHub.markFilm(filmMedia(), watched: true);
      await until(() => state.unmatched == 1);
      expect(state.pending, 0);
    });

    test('added to My List: planned there, unless it is on a list there already', () async {
      await signedIn();
      final m = filmMedia();
      TrackerHub.myListToggle(m);
      await until(() => server.calls.contains('POST /sync/tracking'));
      expect(server.bodies.last['movies'][0], allOf(containsPair('status', 'planning'), containsPair('ids', {'tmdb': m.id})));
      await until(() => state.pending == 0);
      server.calls.clear();
      server.bodies.clear();
      server.listed = 'watching';
      TrackerHub.myListToggle(showMedia());
      await until(() => server.calls.contains('GET /shows/126') && state.pending == 0);
      expect(server.calls, isNot(contains('POST /sync/tracking')), reason: 'it would have come off Watching');
    });

    test('taken off My List: off planning, and nothing else', () async {
      await signedIn();
      final m = filmMedia();
      MyList.items.value = [SavedTitle(m, DateTime.now())];
      TrackerHub.myListRemove({m.key});
      await until(() => server.calls.contains('POST /sync/tracking/remove'));
      expect(server.bodies.last['movies'][0]['status'], 'planning');
    });

    test('removed from History: kept there, unless that switch is on', () async {
      await signedIn();
      final m = filmMedia();
      TrackerHub.historyRemoved(m);
      await quiet();
      expect(server.calls, isEmpty);
      AppSettings.wetrakrHistory.value = true;
      TrackerHub.historyRemoved(m);
      await until(() => server.calls.contains('POST /sync/tracking/remove/all'));
    });
  });

  group('when it cannot go', () {
    test('offline: waits, and survives a restart', () async {
      await signedIn();
      server.meddle = (_) => throw const SocketException('offline');
      final m = filmMedia();
      TrackerHub.markFilm(m, watched: true);
      await until(() => state.note == 'Offline');
      expect(state.pending, 1);
      await quiet();
      server.meddle = null;
      await TrackerHub.reload();
      final item = Outbox.items.singleWhere((i) => i.service == id);
      expect((item.kind, item.attempts), ('watched', 1));
      Outbox.now(item);
      await TrackerHub.reload();
      await quiet();
      await TrackerHub.reload();
      await until(() => server.calls.contains('POST /sync/tracking') && state.pending == 0);
    });

    test("the day's requests used up: left alone until then, not asked again and again", () async {
      await signedIn();
      server.meddle = (_) => FakeWeTrakr.reply({'error': 'APP_QUOTA_EXCEEDED', 'message': 'x'}, 429, {'x-quota-reset': '7200'});
      TrackerHub.markFilm(filmMedia(), watched: true);
      TrackerHub.markFilm(filmMedia(), watched: true);
      await until(() => state.note != null && Outbox.items.every((i) => i.nextAt.isAfter(DateTime.now())));
      expect(server.calls, hasLength(1));
      expect(state.pending, 2);
      expect(state.note, contains('Daily limit'));
      for (final i in Outbox.items) {
        expect(i.nextAt.difference(DateTime.now()).inMinutes, inInclusiveRange(118, 121));
      }
    });

    test('two writes at once: a moment, and nothing else held up', () async {
      await signedIn();
      server.meddle = (_) => FakeWeTrakr.reply({'error': 'CONCURRENCY_LIMIT'}, 429, {'retry-after': '1'});
      await expectLater(
        WeTrakrTracker.scrobble('start', film(), 1),
        throwsA(isA<TrackerRetryException>().having((e) => e.after, 'after', const Duration(seconds: 1))),
      );
      expect(WeTrakrTracker.gate.blocked, isFalse);
    });

    test("VyseTV's own key refused later on: nobody is asked to sign in again for it", () async {
      await signedIn();
      server.meddle = (_) => FakeWeTrakr.reply({'message': 'Client not valid'}, 401);
      TrackerHub.markFilm(filmMedia(), watched: true);
      await until(() => state.note != null);
      expect(state.reconnect, isFalse);
      expect(server.refreshes, 0);
      expect(state.pending, 1);
    });
  });

  group('from there to here', () {
    Map<String, dynamic> playOf(int show, int s, int n, String at) => {
      'type': 'episode', 'id': 1, 'ids': {'tvdb': 5}, 'show_id': show, 'show_ids': {'tmdb': show}, 'season_number': s, 'number': n, 'play_id': 'p$n', 'watched_at': at, 'last_watched_at': at, 'plays': 1, //
    };
    Map<String, dynamic> filmOf(int n, String at) => {'type': 'movie', 'id': 9, 'ids': {'tmdb': n, 'imdb': 'tt1'}, 'watched_at': at, 'last_watched_at': at, 'plays': 2};
    final at = DateTime.now().toUtc().subtract(const Duration(hours: 3)).toIso8601String();

    test('what was watched there is ticked here, and not sent back; nothing new costs one call', () async {
      await signedIn();
      server.activities = {'movies': {'last_tracking_watched_at': at}, 'episodes': {'last_tracking_watched_at': at}};
      server.lists['watched/history/movies'] = [filmOf(601, at)];
      server.lists['watched/history/episodes'] = [playOf(602, 1, 1, at), playOf(602, 1, 2, at)];
      expect(await WatchedSync.pull(on: (x) => x == id, force: true), 2);
      final show = Media.fromJson({'id': 602, 'name': 'Show 602'}, tv: true), m = Media.fromJson({'id': 601, 'title': 'Film 601'}, tv: false);
      expect(WatchProgress.isSeen(m), isTrue);
      expect(WatchProgress.isSeen(show, season: 1, episode: 2), isTrue);
      expect(WatchProgress.isSeen(show, season: 1, episode: 3), isFalse);
      await quiet();
      expect(server.calls.where((c) => !c.startsWith('GET')), isEmpty);
      expect(Outbox.count(id), 0);

      server.calls.clear();
      expect(await WatchedSync.pull(on: (x) => x == id, force: true), 0);
      expect(server.calls, ['GET /sync/last_activities']);

      // an episode more: only episodes are asked for, only from there on
      final later = DateTime.now().toUtc().toIso8601String();
      server.activities['episodes'] = {'last_tracking_watched_at': later};
      server.lists['watched/history/episodes'] = [playOf(602, 1, 3, later)];
      Uri? asked;
      server
        ..calls.clear()
        ..meddle = (r) {
          if (r.url.path.contains('history')) asked = r.url;
          return null;
        };
      await WatchedSync.pull(on: (x) => x == id, force: true);
      expect(server.calls, ['GET /sync/last_activities', 'GET /sync/tracking/watched/history/episodes']);
      expect(DateTime.parse(asked!.queryParameters['from_date']!).isBefore(DateTime.parse(at)), isTrue);
      expect(WatchProgress.isSeen(show, season: 1, episode: 3), isTrue);
    });

    test('a look that fails starts again from the same place', () async {
      await signedIn();
      server.activities = {'movies': {'last_tracking_watched_at': at}};
      server.lists['watched/history/movies'] = [filmOf(611, at)];
      server.meddle = (r) => r.url.path.contains('history') ? http.Response('x', 502) : null;
      expect(await WatchedSync.pull(on: (x) => x == id, force: true), 0);
      server.meddle = null;
      expect(await WatchedSync.pull(on: (x) => x == id, force: true), 1);
    });

    test('import: the planning list, every watch, and where you were, page after page', () async {
      await signedIn();
      server.pageSize = 2;
      server.lists.addAll({
        'planning/movies': [for (var n = 701; n <= 705; n++) {'type': 'movie', 'id': n, 'ids': {'tmdb': n}, 'status': 'planning', 'tracked_at': at}],
        'planning/shows': [{'type': 'show', 'id': 1, 'ids': {'tmdb': 710}, 'status': 'planning', 'tracked_at': at}],
        'watched/movies': [filmOf(720, at)],
        'watched/episodes': [for (var n = 1; n <= 5; n++) playOf(730, 1, n, at)],
        'playing/movies': [
          {'type': 'movie', 'ids': {'tmdb': 740}, 'playback': {'status': 'paused', 'progress_percent': 40, 'runtime_seconds': 6000, 'tracked_at': at}},
        ],
        'playing/episodes': [
          {
            'type': 'episode', 'ids': {'tvdb': 1}, 'season_number': 2, 'number': 4, 'show': {'id': 3, 'title': 'S', 'ids': {'tmdb': 750}}, //
            'playback': {'status': 'paused', 'progress_percent': 25.5, 'runtime_seconds': 3000, 'tracked_at': at},
          },
        ],
      });
      final plan = await LibraryImport.plan(id);
      expect((plan.list.length, plan.watched.length, plan.resume.length), (6, 2, 2));
      await LibraryImport.apply(plan, list: true, watched: true);
      expect(MyList.saved.value, containsAll(['movie/701', 'movie/705', 'tv/710']));
      final show = Media.fromJson({'id': 730, 'name': 'Show'}, tv: true);
      for (var n = 1; n <= 5; n++) {
        expect(WatchProgress.isSeen(show, season: 1, episode: n), isTrue, reason: 'E$n');
      }
      final half = WatchProgress.entries.value.singleWhere((e) => e.media.key == 'movie/740');
      expect(half.position, const Duration(minutes: 40));
      final episode = WatchProgress.entries.value.singleWhere((e) => e.media.key == 'tv/750');
      expect((episode.season, episode.episode), (2, 4));
      expect(server.calls.every((c) => c.startsWith('GET')), isTrue, reason: 'an import changes nothing there');
      expect((await LibraryImport.plan(id)).watched, isEmpty, reason: 'and the second time there is nothing new');
    });
  });

  test("each profile has its own: the sign-in, the settings and where it got to", () {
    for (final k in ['trackers.wetrakr', 'trackers.wetrakr.list', 'trackers.wetrakr.watched.movies']) {
      expect(Profiles.mine(k), isTrue, reason: k);
    }
    expect(AppSettings.keys, containsAll(['trackers.wetrakr', 'trackers.wetrakr.list', 'trackers.wetrakr.history']));
  });
}

/// Holds the answer to [path] until [held] is done.
class _Slow extends http.BaseClient {
  _Slow(this.inner, this.path, this.held);
  final http.Client inner;
  final String path;
  final Completer<void> held;
  bool reached = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.path == path) {
      reached = true;
      await held.future;
    }
    return inner.send(request);
  }
}
