import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;

import '../../core/lang.dart';
import '../anime/anilist.dart' show AnimeExtras;
import '../net.dart';
import '../playback/watch_progress.dart' show WatchProgress;
import 'media_ref.dart';
import 'rate_gate.dart';
import 'remote_library.dart';
import 'token_store.dart';
import 'tracker.dart';
import 'tracker_keys.dart';

/// WeTrakr (wetrakr.com): what you watch, scrobbled live, and My List as your WeTrakr planning
/// list. Written from its API reference (api.wetrakr.com, changelog 1.0.12 of 2026-12-16).
///
/// Signing in is the device flow (no secret, no redirect): a code entered at
/// wetrakr.com/activate. Access tokens last 7 days; every refresh hands out a new refresh token
/// and retires the old one a minute later, so only one refresh ever runs and the new pair is
/// saved before it's used.
///
/// A session WeTrakr was told started, and never told stopped, counts as watched there once the
/// title's length has gone by. So a stop always has to arrive: see TrackerHub's `close` items.
class WeTrakrTracker {
  static const _api = 'https://api.wetrakr.com';

  /// Stand-ins for a test: the app's key, the connection and the pace.
  @visibleForTesting
  static String? debugClientId;
  @visibleForTesting
  static http.Client? debugClient;
  @visibleForTesting
  static RateGate gate = wetrakrGate;

  /// VyseTV's key (empty: WeTrakr isn't set up, and stays out of sight).
  static String get clientId => debugClientId ?? TrackerKeys.wetrakrClientId;
  static http.Client get _client => debugClient ?? netClient;

  static Map<String, String> _headers([String? token]) => {
    'Content-Type': 'application/json',
    'Accept': 'application/json',
    'wetrakr-api-key': clientId,
    'wetrakr-api-version': '1',
    'User-Agent': 'VyseTV/${TrackerKeys.appVersion}', // its edge turns libraries' own names away
    if (token != null) 'Authorization': 'Bearer $token',
  };

  // ── signing in ──

  static Future<DeviceCode> deviceCode() async {
    final r = await _post('/oauth/device/code', {'client_id': clientId});
    final j = _json(r);
    if (r.statusCode == 401 || r.statusCode == 423) throw TrackerAuthException(tr("WeTrakr isn't accepting VyseTV's app right now"));
    if (r.statusCode == 429) throw TrackerRetryException(tr('Too many codes were asked for. Try again in 15 minutes.'));
    if (r.statusCode != 200 || j is! Map || j['device_code'] is! String) throw TrackerRetryException(tr("WeTrakr didn't give a code (HTTP {statusCode})", {'statusCode': r.statusCode}));
    return DeviceCode(
      deviceCode: j['device_code'] as String,
      userCode: '${j['user_code']}',
      url: Uri.parse('${j['verification_url'] ?? 'https://wetrakr.com/activate'}'),
      expiresAt: DateTime.now().add(Duration(seconds: asInt(j['expires_in']) ?? 600)),
      interval: Duration(seconds: asInt(j['interval']) ?? 5),
    );
  }

  /// Waits for the code to be approved (or declined, or expired, or [cancelled]).
  static Future<TrackerToken> waitForApproval(DeviceCode c, {required bool Function() cancelled}) async {
    var interval = c.interval;
    while (true) {
      await Future<void>.delayed(interval);
      if (cancelled()) throw const TrackerSkipException('cancelled');
      if (DateTime.now().isAfter(c.expiresAt)) throw TrackerRetryException(tr('The code expired. Try again.'));
      final http.Response r;
      try {
        r = await _post('/oauth/device/token', {'code': c.deviceCode, 'client_id': clientId});
      } catch (_) {
        continue; // a blip: ask again next time round
      }
      final j = _json(r);
      switch (r.statusCode) {
        case 200:
          if (j is! Map || j['access_token'] is! String) throw TrackerRetryException(tr("WeTrakr's answer didn't make sense. Try again."));
          final (id, name) = await _account(_token(j, null)).catchError((Object _) => ('', ''));
          final signedIn = _token(j, null, userId: id, userName: name);
          await TokenStore.write(TrackerId.wetrakr, signedIn);
          return signedIn;
        case 400 when _errorCode(j) == 'authorization_pending':
          continue; // waiting for you
        case 429:
          interval += const Duration(seconds: 1); // asking too often
          continue;
        case 404:
          throw TrackerAuthException(tr("That code isn't valid. Try again."));
        case 409:
          throw TrackerAuthException(tr('That code was already used. Try again.'));
        case 410:
          throw TrackerRetryException(tr('The code expired. Try again.'));
        case 418:
          throw TrackerAuthException(tr('WeTrakr says it was declined.'));
        default:
          if (r.statusCode >= 500) continue;
          throw TrackerAuthException(tr("WeTrakr didn't accept the sign-in (HTTP {statusCode})", {'statusCode': r.statusCode}));
      }
    }
  }

  /// The account's id and name.
  static Future<(String, String)> _account(TrackerToken t) async {
    final j = _json(await _send('GET', '/account/settings', token: t));
    final user = j is Map && j['user'] is Map ? j['user'] as Map : j;
    if (user is! Map) return ('', '');
    final info = user['info'] is Map ? user['info'] as Map : user;
    final name = '${info['display_name'] ?? ''}'.trim();
    return ('${user['id'] ?? ''}', name.isNotEmpty ? name : '${info['username'] ?? ''}');
  }

  /// Ends this device's sign-in on WeTrakr too. That takes a working access token, so one that
  /// has run out is renewed for it first (and never saved).
  static Future<void> revoke(TrackerToken t) async {
    try {
      if (t.refresh == null) return;
      final now = t.expiresWithin(Duration.zero) ? await _renew(t) : t;
      await _post('/oauth/logout', {'refresh_token': now.refresh!}, token: now.access);
    } catch (_) {}
  }

  // ── what VyseTV sends ──

  /// start / pause / stop. A stop at 80% or more counts as watched there; anything less stays
  /// paused where it was.
  static Future<void> scrobble(String action, MediaRef ref, double progress) async {
    await _send('POST', '/scrobble/$action', body: {
      ...await _playing(ref),
      'progress': double.parse(progress.clamp(0, 100).toStringAsFixed(2)),
      'app_version': TrackerKeys.appVersion,
    });
  }

  /// Takes back a start (closed again within moments): nothing is logged, and the title goes
  /// back to where it was.
  static Future<void> cancel(MediaRef ref) async {
    try {
      await _send('DELETE', '/scrobble/playing', body: await _playing(ref));
    } on TrackerSkipException catch (e) {
      if (!e.unmatched) rethrow; // (404: it isn't playing there any more, which is what we want)
    }
  }

  /// Marks episodes (of one title) or a film watched at [at]. [rewatch]: watched just now in the
  /// player, so it's another play of something watched before (WeTrakr still counts one within
  /// the hour as the same play); a mark made by hand adds nothing to what's watched there.
  static Future<void> addHistory(List<MediaRef> refs, DateTime at, {required bool rewatch}) async {
    final when = '${at.toUtc().toIso8601String().split('.').first}Z';
    final body = await _items(refs, {'status': 'watched', 'tracked_at': when});
    _check(_json(await _send('POST', '/sync/tracking', body: {...body, 'allow_rewatch': rewatch})));
  }

  /// Marked unwatched in VyseTV: every play of those episodes (or that film) leaves your
  /// history. (Nothing there to remove is as good as removed.)
  static Future<void> removeHistory(List<MediaRef> refs) async {
    await _send('POST', '/sync/tracking/remove/all', body: await _items(refs, const {'status': 'watched'}));
  }

  /// My List add: onto the planning list, but only when the title is on no list there (adding
  /// would otherwise take it off Watching, Watched or the one it's on).
  static Future<void> listAdd(MediaRef ref) async {
    final item = await _whole(ref);
    if (await _listed(ref, item)) return;
    final r = await _send('POST', '/sync/tracking', body: {
      _plural(ref): [
        {...item, 'status': 'planning'},
      ],
    });
    _check(_json(r));
  }

  /// My List removal: off the planning list. On any other list it stays as it is.
  static Future<void> listRemove(MediaRef ref) async {
    await _send('POST', '/sync/tracking/remove', body: {
      _plural(ref): [
        {...await _whole(ref), 'status': 'planning'},
      ],
    });
  }

  /// Removed from History in VyseTV (only with that switch on): its watch history goes there
  /// too. An anime here is often one season of a longer show there, so only its own episodes go.
  static Future<void> historyRemove(MediaRef ref) async {
    if (ref.kind != MediaKind.anime || ref.isFilm) {
      await _send('POST', '/sync/tracking/remove/all', body: {
        _plural(ref): [
          {...await _whole(ref), 'status': 'watched'},
        ],
      });
      return;
    }
    final episodes = [
      for (final e in (await _extras(ref)).episodes.values)
        if (e.tvdbId != null)
          {
            'ids': {'tvdb': e.tvdbId},
            'status': 'watched',
          },
    ];
    if (episodes.isEmpty) throw _unmatched;
    await _send('POST', '/sync/tracking/remove/all', body: {'episodes': episodes});
  }

  /// Whether the title is on one of the user's lists there.
  static Future<bool> _listed(MediaRef ref, Map<String, dynamic> item) async {
    final ids = item['ids'] as Map;
    final film = _plural(ref) == 'movies';
    for (final source in const ['tmdb', 'imdb', 'tvdb']) {
      if (ids[source] == null) continue;
      final found = _json(await _send('GET', '/media/external/$source/${ids[source]}?type=${film ? 'movie' : 'show'}'));
      final id = found is Map ? asInt(found['id']) : null;
      if (id == null) return false;
      Object? at = _json(await _send('GET', '/${film ? 'movies' : 'shows'}/$id'));
      for (final k in const ['interactions', 'user', 'tracking', 'last', 'status']) {
        at = at is Map ? at[k] : null;
      }
      return at is String && at.isNotEmpty && at != 'none';
    }
    return false; // (an anime film, known by anime ids only: it can't be asked about)
  }

  // ── naming titles ──

  static TrackerSkipException get _unmatched => TrackerSkipException(tr('Not matched on WeTrakr'), unmatched: true);

  static Future<AnimeExtras> _extras(MediaRef ref) async => ref.anilist == null ? const AnimeExtras() : await AnimeExtras.of(ref.anilist!);

  static Future<int?> _mal(MediaRef ref) async => ref.mal ?? (await _extras(ref)).malId;

  static Map<String, dynamic> _item(MediaRef ref) => {
    if (ref.title.isNotEmpty) 'title': ref.title,
    'year': ?ref.year,
    'ids': {'tmdb': ?ref.tmdb, 'imdb': ?ref.imdb},
  };

  static String _plural(MediaRef ref) => ref.kind == MediaKind.movie || ref.isFilm ? 'movies' : 'shows';

  static Future<Map<String, dynamic>> _animeFilm(MediaRef ref) async => {
    if (ref.title.isNotEmpty) 'title': ref.title,
    'year': ?ref.year,
    'ids': {'myanimelist': ?await _mal(ref), 'anilist': ?ref.anilist},
  };

  /// A whole film or show (an anime season: the show it's part of).
  static Future<Map<String, dynamic>> _whole(MediaRef ref) async {
    if (ref.kind != MediaKind.anime) return _item(ref);
    if (ref.isFilm) return _animeFilm(ref);
    final x = await _extras(ref);
    final ids = {'tmdb': ?x.tmdbId, 'tvdb': ?x.tvdbId, 'myanimelist': ?(ref.mal ?? x.malId)};
    if (ids.isEmpty) throw _unmatched;
    return {'ids': ids};
  }

  /// What's playing: a film, or a show and its episode. An anime episode goes by its
  /// MyAnimeList id alone, which WeTrakr reads as that one season with its episodes counted from
  /// 1, as VyseTV counts them; without one, by its place on TheTVDB; else not at all.
  static Future<Map<String, dynamic>> _playing(MediaRef ref) async {
    if (ref.kind == MediaKind.movie) return {'movie': _item(ref)};
    if (ref.kind == MediaKind.show) {
      return {
        'show': _item(ref),
        'episode': {'season': ref.season, 'number': ref.episode},
      };
    }
    if (ref.isFilm) return {'movie': await _animeFilm(ref)};
    if (await _mal(ref) case final mal?) {
      return {
        'show': {
          'ids': {'myanimelist': mal},
        },
        'episode': {'season': 1, 'number': ref.episode ?? 1},
      };
    }
    final x = await _extras(ref);
    final e = x.episodes[ref.episode ?? 1];
    if (x.tvdbId == null || e?.tvdbSeason == null || e?.tvdbEpisode == null) throw _unmatched;
    return {
      'show': {
        'ids': {'tvdb': x.tvdbId},
      },
      'episode': {'season': e!.tvdbSeason, 'number': e.tvdbEpisode},
    };
  }

  /// A film, or episodes of one title, as the list writes take them, each with [about] (its
  /// status, and when). Anime episodes go by their own TheTVDB ids.
  static Future<Map<String, dynamic>> _items(List<MediaRef> refs, Map<String, String> about) async {
    final ref = refs.first;
    if (_plural(ref) == 'movies') {
      return {
        'movies': [
          {...await _whole(ref), ...about},
        ],
      };
    }
    if (ref.kind == MediaKind.anime) {
      final x = await _extras(ref);
      final episodes = [
        for (final r in refs)
          if (x.episodes[r.episode ?? 1]?.tvdbId case final id?)
            {
              'ids': {'tvdb': id},
              ...about,
            },
      ];
      if (episodes.isEmpty) throw _unmatched;
      return {'episodes': episodes};
    }
    final seasons = <int?, List<Map<String, dynamic>>>{};
    for (final r in refs) {
      (seasons[r.season] ??= []).add({'number': r.episode, ...about});
    }
    return {
      'shows': [
        {
          ..._item(ref),
          'seasons': [
            for (final MapEntry(key: n, value: eps) in seasons.entries) {'number': n, 'episodes': eps},
          ],
        },
      ],
    };
  }

  /// A write answers 200 whatever came of it: says so when nothing of it went in. "Already
  /// added!" and "Already watched!" are what we wanted.
  static void _check(Object? j) {
    if (j is! Map) return;
    List<Object?> rows(String k) => j[k] is Map ? [for (final v in (j[k] as Map).values) if (v is List) ...v] : const [];
    final added = j['added'] is Map ? asInt((j['added'] as Map)['total']) ?? 0 : 0;
    if (added > 0) return;
    final reasons = [for (final e in rows('errored')) e is Map ? '${e['error'] ?? ''}' : ''];
    if (reasons.any((w) => w.startsWith('Already'))) return;
    if (reasons.isNotEmpty) throw TrackerSkipException(reasons.first.isEmpty ? tr('WeTrakr refused it') : tr('WeTrakr refused it: {first}', {'first': reasons.first}));
    if (rows('notFound').isNotEmpty) throw TrackerSkipException(tr('Not on WeTrakr'), unmatched: true);
  }

  // ── reading your lists ──

  /// Your planning list and, unless [watchlistOnly], every film and episode watched (when last)
  /// and your resume points.
  static Future<RemoteLibrary> library({bool watchlistOnly = false}) async {
    final watchlist = <RemoteTitle>[];
    for (final target in const ['movies', 'shows']) {
      for (final i in await _walk('/sync/tracking/planning/$target')) {
        if (asTime(i['tracked_at']) case final at?) watchlist.add(_title(target == 'movies' ? MediaKind.movie : MediaKind.show, i['ids'], at));
      }
    }
    if (watchlistOnly) return RemoteLibrary(watchlist: watchlist);

    final history = <RemoteTitle>[];
    for (final i in await _walk('/sync/tracking/watched/movies')) {
      if (asTime(i['last_watched_at']) case final at?) history.add(_title(MediaKind.movie, i['ids'], at, watched: {WatchProgress.film: at}));
    }
    final shows = <Object?, ({Object? ids, Map<String, DateTime> watched})>{};
    for (final i in await _walk('/sync/tracking/watched/episodes')) {
      final at = asTime(i['last_watched_at']);
      final s = asInt(i['season_number']), n = asInt(i['number']);
      if (at == null || s == null || n == null) continue;
      (shows[i['show_id']] ??= (ids: i['show_ids'], watched: {})).watched[WatchProgress.itemKey(season: s, episode: n)] = at;
    }
    for (final s in shows.values) {
      history.add(_title(MediaKind.show, s.ids, s.watched.values.reduce((a, b) => a.isAfter(b) ? a : b), watched: s.watched));
    }

    final resume = <RemoteTitle>[];
    for (final target in const ['movies', 'episodes']) {
      final film = target == 'movies';
      final j = _json(await _send('GET', '/sync/tracking/playing/$target?page=1&limit=100'));
      for (final i in (j is List ? j : const []).whereType<Map>()) {
        final p = i['playback'] is Map ? i['playback'] as Map : const {};
        final show = i['show'] is Map ? i['show'] as Map : const {};
        final at = asTime(p['tracked_at']), progress = p['progress_percent'], secs = asInt(p['runtime_seconds']);
        if (at == null || progress is! num) continue;
        resume.add(
          _title(
            film ? MediaKind.movie : MediaKind.show,
            film ? i['ids'] : show['ids'],
            at,
            season: film ? null : asInt(i['season_number']),
            episode: film ? null : asInt(i['number']),
            progress: progress.toDouble(),
            runtime: secs == null || secs < 60 ? null : (secs / 60).round(),
          ),
        );
      }
    }
    return RemoteLibrary(watchlist: watchlist, history: history, resume: resume);
  }

  /// What was watched since the last look, one row per play: [movies] and [episodes] are
  /// WeTrakr's own last watched times from then (its clock, not this device's). One call when
  /// nothing was. The first look (none known) goes back to [firstLook].
  static Future<({String movies, String episodes, List<RemoteTitle> plays})> watchedSince({
    String? movies,
    String? episodes,
    required DateTime firstLook,
  }) async {
    final a = _json(await _send('GET', '/sync/last_activities'));
    String last(String type) => a is Map && a[type] is Map ? '${(a[type] as Map)['last_tracking_watched_at'] ?? ''}' : '';
    final m = last('movies'), e = last('episodes');
    final plays = <RemoteTitle>[];
    Future<void> look(String target, String? before, String now) async {
      if (now.isEmpty || now == before) return;
      final since = asTime(before);
      // (a few seconds' overlap: a play seen twice changes nothing)
      final from = since == null
          ? 'watched_from=${Uri.encodeQueryComponent(firstLook.toUtc().toIso8601String())}'
          : 'from_date=${Uri.encodeQueryComponent(since.subtract(const Duration(seconds: 10)).toUtc().toIso8601String())}';
      for (final i in await _walk('/sync/tracking/watched/history/$target', query: from)) {
        final at = asTime(i['watched_at']);
        if (at == null) continue;
        if (target == 'movies') {
          plays.add(_title(MediaKind.movie, i['ids'], at));
        } else if ((asInt(i['season_number']), asInt(i['number'])) case (final s?, final n?)) {
          plays.add(_title(MediaKind.show, i['show_ids'], at, season: s, episode: n));
        }
      }
    }

    await look('movies', movies, m);
    await look('episodes', episodes, e);
    return (movies: m, episodes: e, plays: plays);
  }

  /// Every row of a list in its compact form (ids and dates), page by page, up to 50,000.
  static Future<List<Map>> _walk(String path, {String query = ''}) async {
    final out = <Map>[];
    String? after;
    for (var page = 0; page < 50; page++) {
      final at = after == null ? '' : '&after=${Uri.encodeQueryComponent(after)}';
      final r = await _send('GET', '$path?compact=true&limit=1000${query.isEmpty ? '' : '&$query'}$at');
      final j = await decodeJsonBytes(r.bodyBytes);
      if (j is List) out.addAll(j.whereType<Map>());
      final next = r.headers['x-pagination-next'];
      if (next == null || next.isEmpty || next == after) break;
      after = next;
    }
    return out;
  }

  static RemoteTitle _title(
    MediaKind kind,
    Object? rawIds,
    DateTime at, {
    int? season,
    int? episode,
    double? progress,
    int? runtime,
    Map<String, DateTime> watched = const {},
  }) {
    final ids = rawIds is Map ? rawIds : const {};
    return RemoteTitle(
      kind: kind,
      at: at,
      tmdb: asInt(ids['tmdb']),
      imdb: ids['imdb']?.toString(),
      tvdb: asInt(ids['tvdb']),
      season: season,
      episode: episode,
      progress: progress,
      runtime: runtime,
      episodes: {for (final k in watched.keys) if (k != WatchProgress.film) k},
      watched: watched,
    );
  }

  // ── tokens ──

  static TrackerToken _token(Map j, TrackerToken? old, {String userId = '', String userName = ''}) => TrackerToken(
    access: j['access_token'] as String,
    refresh: (j['refresh_token'] ?? j['new_refresh_token'] ?? old?.refresh) as String?,
    expiresAt: DateTime.now().add(Duration(seconds: asInt(j['expires_in']) ?? 604800)),
    userId: old?.userId ?? userId,
    userName: old?.userName ?? userName,
    clientId: clientId,
    createdAt: DateTime.now(),
  );

  static Future<TrackerToken> _renew(TrackerToken old) async {
    final rt = old.refresh;
    if (rt == null) throw TrackerAuthException(tr('WeTrakr sign-in expired'));
    final r = await _post('/oauth/token/refresh', {'refresh_token': rt});
    final j = _json(r);
    if (r.statusCode == 200 && j is Map && j['access_token'] is String) return _token(j, old);
    // only WeTrakr's own word ends the sign-in; a check page, a 429 or a 5xx leaves the
    // refresh token unused, so it's tried again later
    if ((r.statusCode == 400 || r.statusCode == 401) && j is Map && !_appRefused(j)) throw TrackerAuthException(tr('WeTrakr sign-in expired'));
    throw TrackerRetryException(tr("WeTrakr didn't renew the sign-in (HTTP {statusCode})", {'statusCode': r.statusCode}), after: const Duration(minutes: 5));
  }

  static Future<TrackerToken>? _refreshing;

  /// Single flight: a refresh token works once.
  static Future<TrackerToken> _refresh(TrackerToken old) => _refreshing ??= () async {
    try {
      final held = await TokenStore.read(TrackerId.wetrakr);
      // renewed already, by a call that went out with the same old token
      if (held != null && held.access != old.access && held.userId == old.userId && !held.expiresWithin(Duration.zero)) return held;
      final next = await _renew(old);
      // (disconnected, or another profile's sign-in in place, while it was on its way: not saved)
      if ((await TokenStore.read(TrackerId.wetrakr))?.refresh == old.refresh) await TokenStore.write(TrackerId.wetrakr, next);
      return next;
    } finally {
      _refreshing = null;
    }
  }();

  /// No new attempt to renew until then, while the access token still works.
  static DateTime _refreshAgainAt = DateTime.fromMillisecondsSinceEpoch(0);

  static Future<TrackerToken> _current() async {
    final t = await TokenStore.read(TrackerId.wetrakr);
    if (t == null) throw TrackerAuthException(tr('Not signed in to WeTrakr'));
    if (t.refresh == null || !t.expiresWithin(const Duration(days: 1))) return t;
    if (t.expiresWithin(Duration.zero)) return _refresh(t);
    // renewed a day ahead; if that fails the token still works until then, so it's used
    if (DateTime.now().isBefore(_refreshAgainAt)) return t;
    try {
      return await _refresh(t);
    } catch (_) {
      _refreshAgainAt = DateTime.now().add(const Duration(minutes: 10));
      return t;
    }
  }

  // ── requests ──

  static Object? _json(http.Response r) {
    try {
      return json.decode(utf8.decode(r.bodyBytes));
    } catch (_) {
      return null;
    }
  }

  /// Its errors come as `{error: "CODE"}` or `{error: {code: "CODE"}}`.
  static String _errorCode(Object? j) {
    final e = j is Map ? j['error'] : null;
    return e is Map ? '${e['code'] ?? ''}' : (e is String ? e : '');
  }

  /// A 401 about VyseTV's own key, not about who is signed in: signing in again wouldn't help.
  static bool _appRefused(Object? j) =>
      const {'MISSING_API_KEY', 'invalid_client'}.contains(_errorCode(j)) || (j is Map && j['message'] == 'Client not valid');

  /// Why WeTrakr last asked VyseTV to wait.
  static String? _waitWhy;

  static Never _wait(Duration d, String why) {
    gate.blockFor(d);
    _waitWhy = why;
    throw TrackerRetryException(why, after: d);
  }

  /// While WeTrakr has asked VyseTV to wait, calls fail at once (to be retried when it said)
  /// instead of queuing behind the wait, which would hold up every other service's updates too.
  static void _notBlocked() {
    if (gate.blocked) throw TrackerRetryException(_waitWhy ?? tr('WeTrakr asked VyseTV to wait'), after: gate.blockedFor);
  }

  /// The OAuth endpoints.
  static Future<http.Response> _post(String path, Map<String, String> body, {String? token}) async {
    _notBlocked();
    return gate.run(
      () => _client
          .post(Uri.parse('$_api$path'), headers: _headers(token), body: json.encode(body))
          .timeout(const Duration(seconds: 20), onTimeout: () => throw TrackerRetryException(tr('WeTrakr timed out'))),
    );
  }

  /// One signed API call, errors sorted into retry / sign in again / give up.
  static Future<http.Response> _send(String method, String path, {Object? body, TrackerToken? token, bool refreshed = false}) async {
    _notBlocked();
    final t = token ?? await _current();
    final r = await gate.run(() {
      final req = http.Request(method, Uri.parse('$_api$path'))..headers.addAll(_headers(t.access));
      if (body != null) req.body = json.encode(body);
      return _client
          .send(req)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 20), onTimeout: () => throw TrackerRetryException(tr('WeTrakr timed out')));
    });
    final code = r.statusCode;
    if (code >= 200 && code < 300) return r;
    final j = _json(r);
    switch (code) {
      case 401:
        if (_appRefused(j)) _wait(const Duration(hours: 1), tr("WeTrakr isn't accepting VyseTV right now"));
        if (refreshed || t.refresh == null) throw TrackerAuthException(tr('WeTrakr sign-in expired'));
        return _send(method, path, body: body, token: await _refresh(t), refreshed: true);
      case 423:
        _wait(const Duration(hours: 1), tr("WeTrakr isn't accepting VyseTV right now"));
      case 403 when j == null:
        // a check page in front of the service, for this one request
        throw TrackerRetryException(tr('WeTrakr is checking the connection'), after: const Duration(minutes: 5));
      case 404:
        throw TrackerSkipException(tr('Not on WeTrakr'), unmatched: true);
      case 409:
        throw TrackerRetryException(tr('WeTrakr is busy'), after: const Duration(seconds: 10));
      case 420 || 426:
        throw TrackerSkipException(tr('Your WeTrakr plan has reached its limit'));
      case 429:
        _tooMany(r, _errorCode(j));
      default:
        if (code >= 500) throw TrackerRetryException(tr('WeTrakr is having trouble'), after: const Duration(seconds: 30));
        throw TrackerSkipException(tr('WeTrakr refused it (HTTP {code})', {'code': code}));
    }
  }

  /// A 429: too many at once (a moment), in this minute, or in this day (until midnight UTC).
  static Never _tooMany(http.Response r, String error) {
    final said = int.tryParse(r.headers['retry-after'] ?? '');
    if (error == 'CONCURRENCY_LIMIT') throw TrackerRetryException(tr('WeTrakr is busy'), after: Duration(seconds: (said ?? 1).clamp(1, 60)));
    if (error.endsWith('QUOTA_EXCEEDED')) {
      final now = DateTime.now().toUtc();
      final midnight = DateTime.utc(now.year, now.month, now.day + 1).difference(now).inSeconds;
      final secs = said ?? int.tryParse(r.headers['x-quota-reset'] ?? '') ?? midnight;
      _wait(Duration(seconds: secs.clamp(60, 86400)), tr('Daily limit reached, resumes after midnight UTC'));
    }
    final secs = said ?? int.tryParse(r.headers['ratelimit-reset'] ?? '') ?? 60;
    _wait(Duration(seconds: secs.clamp(1, 3600)), tr('WeTrakr asked to slow down'));
  }
}
