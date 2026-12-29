import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../core/lang.dart';
import '../net.dart';
import '../playback/watch_progress.dart' show WatchProgress;
import 'media_ref.dart';
import 'rate_gate.dart';
import 'remote_library.dart';
import 'token_store.dart';
import 'tracker.dart';
import 'tracker_keys.dart';

/// Simkl turned a request down; [error] is its own code for why ("max_items", "id_err"…).
class SimklRefusedException extends TrackerSkipException {
  const SimklRefusedException(super.message, this.error);
  final String error;
}

/// Simkl (simkl.com): what you watch, scrobbled live, and My List as its "plan to watch".
///
/// AUTH V2: the device flow (no secret, no redirect), 7-day access tokens and 180-day refresh
/// tokens that stay the same. Every request carries client_id, app-name and app-version in the
/// URL, as Simkl requires. Each user has a daily allowance (500 on a free account) shared by all
/// their Simkl apps, and an app that keeps going over it is cut off for everyone, so VyseTV only
/// calls Simkl when you do something, plus one "anything new?" check at app start (at most
/// every six hours) once you've imported: never on a timer.
class SimklTracker {
  static const _api = 'https://api.simkl.com';
  static String get _ua => 'VyseTV/${TrackerKeys.appVersion} (${Platform.operatingSystem})';

  /// What's left of the user's daily allowance, from the last response (null: not known yet).
  static int? remaining;

  static Uri _u(String path, [Map<String, String> query = const {}]) => Uri.parse('$_api$path').replace(
    queryParameters: {
      ...query,
      'client_id': TrackerKeys.simklClientId,
      'app-name': TrackerKeys.appName,
      'app-version': TrackerKeys.appVersion,
    },
  );

  // ── signing in ──

  static Future<DeviceCode> deviceCode() async {
    final r = await _form('/oauth2/device', {'client_id': TrackerKeys.simklClientId, 'scope': 'media:read media:write'});
    final j = _json(r);
    if (r.statusCode != 200 || j is! Map || j['device_code'] is! String) throw TrackerRetryException(_error(j, tr("Simkl didn't give a code")));
    final code = '${j['user_code']}';
    final complete = '${j['verification_uri_complete'] ?? ''}';
    return DeviceCode(
      deviceCode: j['device_code'] as String,
      userCode: code,
      url: Uri.parse(complete.isNotEmpty ? complete : 'https://simkl.com/pin?user_code=${Uri.encodeQueryComponent(code)}'),
      expiresAt: DateTime.now().add(Duration(seconds: (j['expires_in'] as num?)?.toInt() ?? 900)),
      interval: Duration(seconds: (j['interval'] as num?)?.toInt() ?? 5),
    );
  }

  /// Waits for the code to be approved. Simkl never says "denied" (it just stays pending), so
  /// this stops at the code's expiry, or when [cancelled] says so.
  static Future<TrackerToken> waitForApproval(DeviceCode c, {required bool Function() cancelled}) async {
    var interval = c.interval;
    while (true) {
      await Future<void>.delayed(interval);
      if (cancelled()) throw const TrackerSkipException('cancelled');
      if (DateTime.now().isAfter(c.expiresAt)) throw TrackerRetryException(tr('The code expired. Try again.'));
      final http.Response r;
      try {
        r = await _form('/oauth2/token', {
          'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
          'client_id': TrackerKeys.simklClientId,
          'device_code': c.deviceCode,
        });
      } catch (_) {
        continue; // a blip: ask again next time round
      }
      final j = _json(r);
      final error = j is Map ? '${j['error'] ?? ''}' : '';
      if (r.statusCode == 200 && j is Map && j['access_token'] is String) {
        // without media:write Simkl silently hands out a read-only token
        if (!'${j['scope'] ?? ''}'.split(' ').contains('media:write')) {
          throw TrackerAuthException(tr("Simkl only allowed reading. Connect again and allow VyseTV to update your lists."));
        }
        final t = _token(j);
        final name = await _userName(t).catchError((Object _) => '');
        final signedIn = TrackerToken(
          access: t.access,
          refresh: t.refresh,
          expiresAt: t.expiresAt,
          userId: '',
          userName: name,
          clientId: TrackerKeys.simklClientId,
          createdAt: DateTime.now(),
        );
        await TokenStore.write(TrackerId.simkl, signedIn);
        return signedIn;
      }
      switch (error) {
        case 'authorization_pending':
          continue;
        case 'slow_down':
          interval += const Duration(seconds: 5);
          continue;
        case 'expired_token':
          throw TrackerRetryException(tr('The code expired. Try again.'));
        default:
          if (r.statusCode >= 500) continue;
          throw TrackerAuthException(_error(j, tr("Simkl didn't accept the sign-in")));
      }
    }
  }

  static Future<String> _userName(TrackerToken t) async {
    final r = await _send('GET', '/users/settings', token: t);
    final j = _json(r);
    if (j is! Map) return '';
    final user = j['user'];
    return user is Map ? '${user['name'] ?? ''}' : '';
  }

  /// Ends this device's sign-in on Simkl too (always answers 200).
  static Future<void> revoke(TrackerToken t) async {
    try {
      await _form('/oauth2/revoke', {'client_id': t.clientId, 'token': t.refresh ?? t.access});
    } catch (_) {}
  }

  // ── what VyseTV sends ──

  /// start / pause / stop. A 409 (already recorded within the hour) counts as done.
  static Future<void> scrobble(String action, MediaRef ref, double progress) async {
    final body = {..._scrobbleBody(ref), 'progress': double.parse(progress.clamp(0, 100).toStringAsFixed(2))};
    // the watched point (only in the URL, and the same on every call, as Simkl asks): TrackerHub
    // sends a stop at or past it only for a watch that counts, and holds everything else below
    await _send('POST', '/scrobble/$action', body: body, query: const {'min_progress': '80'});
  }

  /// Marks an episode or film watched at [at] (when the live stop didn't get through).
  static Future<void> addHistory(List<MediaRef> refs, DateTime at) async {
    final when = '${at.toUtc().toIso8601String().split('.').first}Z';
    final r = await _send('POST', '/sync/history', body: _historyBody(refs, when));
    if (_notFound(_json(r))) throw TrackerSkipException(tr('Not on Simkl'), unmatched: true);
  }

  /// Marked unwatched in VyseTV: those episodes leave your Simkl history (a film leaves your
  /// Simkl list altogether, which is how Simkl unwatches a film).
  static Future<void> removeHistory(List<MediaRef> refs) async {
    await _send('POST', '/sync/history/remove', body: _historyBody(refs, null));
  }

  /// Episodes of one title (or a film) for /sync/history (with [when], their watched_at) and
  /// its removal, in one request.
  static Map<String, dynamic> _historyBody(List<MediaRef> refs, String? when) {
    final at = {'watched_at': ?when};
    final ref = refs.first;
    final seasons = <int?, List<Map<String, dynamic>>>{};
    for (final r in refs) {
      (seasons[r.season] ??= []).add({'number': r.episode, ...at});
    }
    return switch (ref.kind) {
      MediaKind.movie => {
        'movies': [{..._item(ref), ...at}],
      },
      MediaKind.show => {
        'shows': [
          {
            ..._item(ref),
            'seasons': [
              for (final MapEntry(key: n, value: eps) in seasons.entries) {'number': n, 'episodes': eps},
            ],
          },
        ],
      },
      MediaKind.anime => {
        'anime': [
          {
            ..._item(ref),
            'episodes': [for (final r in refs) {'number': r.episode ?? 1, ...at}],
          },
        ],
      },
    };
  }

  /// My List add: "plan to watch", but only when the title isn't in the Simkl library at all
  /// (adding would otherwise move a Watching or Completed title back to plan to watch).
  static Future<void> listAdd(MediaRef ref) async {
    final status = await _libraryStatus(ref);
    if (status == null || status.isNotEmpty) return; // unknown to Simkl, or already in the library
    final r = await _send('POST', '/sync/add-to-list', body: {
      _plural(ref.kind): [{..._item(ref), 'to': 'plantowatch'}],
    });
    if (_notFound(_json(r))) throw TrackerSkipException(tr('Not on Simkl'), unmatched: true);
  }

  /// My List removal: taken off Simkl only while it's still just "plan to watch" there (the
  /// removal also clears its history and rating, so never for anything watched).
  static Future<void> listRemove(MediaRef ref) async {
    if (await _libraryStatus(ref) != 'plantowatch') return;
    await _send('POST', '/sync/history/remove', body: {
      _plural(ref.kind): [_item(ref)],
    });
  }

  /// Removed from History in VyseTV (only with that switch on): its watch history on Simkl goes
  /// too.
  static Future<void> historyRemove(MediaRef ref) async {
    final status = await _libraryStatus(ref);
    if (status == null || status.isEmpty) return; // nothing there
    await _send('POST', '/sync/history/remove', body: {
      _plural(ref.kind): [_item(ref)],
    });
  }

  /// The title's status in the user's Simkl library: '' when not in it, null when Simkl doesn't
  /// know the title.
  static Future<String?> _libraryStatus(MediaRef ref) async {
    // the user's other Simkl apps share the daily allowance: keep the last of it for scrobbles
    final left = remaining;
    if (left != null && left < 50) throw TrackerRetryException(tr('Simkl daily limit nearly used'), after: const Duration(hours: 3));
    final r = await _send('POST', '/sync/watched', body: [
      {..._ids(ref), 'type': ref.kind == MediaKind.show ? 'show' : ref.kind.name},
    ]);
    final j = _json(r);
    final first = j is List && j.isNotEmpty && j.first is Map ? j.first as Map : null;
    if (first == null || first['result'] == 'not_found') return null;
    final list = first['list'];
    return list is String ? list : '';
  }

  // ── bodies ──

  static Map<String, dynamic> _ids(MediaRef ref) => {
    'ids': {
      if (ref.kind == MediaKind.anime) ...{'anilist': ?ref.anilist, 'mal': ?ref.mal} else ...{'tmdb': ?ref.tmdb, 'imdb': ?ref.imdb},
    },
  };

  static Map<String, dynamic> _item(MediaRef ref) => {
    if (ref.title.isNotEmpty) 'title': ref.title,
    'year': ?ref.year,
    ..._ids(ref),
  };

  static String _plural(MediaKind k) => switch (k) {
    MediaKind.movie => 'movies',
    MediaKind.show => 'shows',
    MediaKind.anime => 'anime',
  };

  /// One of movie / show + episode / anime + episode (anime: AniList and MAL ids with the
  /// episode counted straight through, no season — what Simkl recommends for anime apps).
  static Map<String, dynamic> _scrobbleBody(MediaRef ref) => switch (ref.kind) {
    MediaKind.movie => {'movie': _item(ref)},
    MediaKind.show => {
      'show': _item(ref),
      'episode': {'season': ref.season, 'number': ref.episode},
    },
    MediaKind.anime => {
      'anime': _item(ref),
      'episode': {'number': ref.episode ?? 1},
    },
  };

  static bool _notFound(Object? j) {
    if (j is! Map) return false;
    final nf = j['not_found'];
    if (nf is! Map) return false;
    final added = j['added'];
    final anyAdded = added is Map && added.values.any((v) => (v is num && v > 0) || (v is List && v.isNotEmpty));
    return !anyAdded && nf.values.any((v) => v is List && v.isNotEmpty);
  }

  // ── reading your lists ──

  /// The lists whose titles an import puts in My List: still to watch, being watched, or on
  /// hold (the shows you track there). Completed and dropped ones come in as History only.
  static const listed = {'plantowatch', 'watching', 'hold'};

  /// Your whole library, on every list, with every episode watched and when, and your resume
  /// points: five calls (more only for a library too big for one answer).
  /// [RemoteLibrary.watchlist] is what's on plan to watch, watching or on hold, dated when it
  /// was listed; [RemoteLibrary.history] is everything with anything watched, each with
  /// [RemoteTitle.watched]. [RemoteLibrary.cursor] is Simkl's activity time from before the
  /// read, for asking later what changed since.
  static Future<RemoteLibrary> library() async {
    final cursor = await _activity();
    final watchlist = <RemoteTitle>[], history = <RemoteTitle>[], resume = <RemoteTitle>[];
    for (final type in const ['movies', 'shows', 'anime']) {
      // one type at a time, as Simkl asks
      final j = await _allItems('/sync/all-items/$type', const {});
      for (final i in _items(j, type)) {
        final t = entry(type, i);
        if (t == null) continue;
        if (t.watched.isNotEmpty) history.add(t);
        if (listed.contains(t.status)) watchlist.add(entry(type, i, listed: true) ?? t);
      }
    }
    final p = _json(await _send('GET', '/sync/playback'));
    for (final i in (p is List ? p : const []).whereType<Map>()) {
      final at = asTime(i['paused_at']);
      final progress = (i['progress'] as num?)?.toDouble();
      final m = i['movie'] ?? i['show'];
      if (at == null || progress == null || m is! Map) continue;
      final ids = m['ids'] is Map ? m['ids'] as Map : const {};
      final e = i['episode'] is Map ? i['episode'] as Map : null;
      if (i['type'] == 'episode' && e == null) continue;
      resume.add(RemoteTitle(
        kind: i['type'] == 'movie' ? MediaKind.movie : MediaKind.show,
        at: at,
        tmdb: asInt(ids['tmdb']),
        imdb: ids['imdb']?.toString(),
        tvdb: asInt(ids['tvdb']),
        title: '${m['title'] ?? ''}',
        season: asInt(e?['season']),
        episode: asInt(e?['number']),
        progress: progress,
      ));
    }
    return RemoteLibrary(watchlist: watchlist, history: history, resume: resume, cursor: cursor);
  }

  /// What moved onto plan to watch since [since]: one call when nothing changed, two when
  /// something did. Also says which titles left it (moved to another list), and the new cursor.
  /// (Only plan to watch: a show started here goes on Simkl's watching list by the scrobble,
  /// and following that would put everything watched here into My List.)
  static Future<({String? cursor, List<RemoteTitle> planned, List<RemoteTitle> moved})> changes(String since) async {
    final now = await _activity();
    if (now == null || now == since) return (cursor: now ?? since, planned: <RemoteTitle>[], moved: <RemoteTitle>[]);
    final j = await _read(await _send('GET', '/sync/all-items', query: {'date_from': since}));
    final planned = <RemoteTitle>[], moved = <RemoteTitle>[];
    for (final type in const ['movies', 'shows', 'anime']) {
      for (final i in _items(j, type)) {
        final t = entry(type, i, listed: true);
        if (t != null) (t.status == 'plantowatch' ? planned : moved).add(t);
      }
    }
    return (cursor: now, planned: planned, moved: moved);
  }

  /// Films and episodes watched on Simkl, one per film or episode, for every title changed
  /// since [cursor] (Simkl's activity time from the last look; null: the last 30 days), with
  /// the new cursor. One call when nothing changed, two when something did. A title completed
  /// in one go there (no episode of it recorded on its own) comes with all its episodes.
  static Future<({String? cursor, List<RemoteTitle> watched})> watchedSince(String? cursor, {String? from}) async {
    final now = await _activity();
    final watched = <RemoteTitle>[];
    if (now == null || now == cursor) return (cursor: now ?? cursor, watched: watched);
    final since = cursor ?? from ?? DateTime.now().toUtc().subtract(const Duration(days: 30)).toIso8601String();
    final j = await _allItems('/sync/all-items', {'date_from': since});
    for (final type in const ['movies', 'shows', 'anime']) {
      for (final i in _items(j, type)) {
        final t = entry(type, i);
        if (t != null) watched.addAll(perItem(t));
      }
    }
    return (cursor: now, watched: watched);
  }

  /// [t] as one title per film or episode watched, each dated when it was.
  static List<RemoteTitle> perItem(RemoteTitle t) {
    final out = <RemoteTitle>[];
    for (final MapEntry(key: k, value: at) in t.watched.entries) {
      final se = k == WatchProgress.film ? null : parseEpisode(k);
      if (se == null && k != WatchProgress.film) continue;
      out.add(RemoteTitle(
        kind: t.kind,
        at: at,
        tmdb: t.tmdb,
        imdb: t.imdb,
        tvdb: t.tvdb,
        anilist: t.anilist,
        mal: t.mal,
        title: t.title,
        year: t.year,
        season: se?.$1,
        episode: se?.$2,
        status: t.status,
      ));
    }
    return out;
  }

  /// A /sync/all-items read with every episode watched and when, on every list. A library too
  /// big for that in one answer (Simkl's 400 max_items) is read again with only the episodes
  /// recorded one by one, and failing that, without the episodes of completed and dropped titles
  /// (each of those then comes with its last episode watched).
  static Future<Object?> _allItems(String path, Map<String, String> query) async {
    const tries = <String?>['yes', 'original', null];
    for (var n = 0; ; n++) {
      final all = tries[n];
      try {
        return await _read(
          await _send('GET', path, query: {...query, 'extended': 'full', 'episode_watched_at': 'yes', 'include_all_episodes': ?all}),
        );
      } on SimklRefusedException catch (e) {
        if (e.error != 'max_items' || n == tries.length - 1) rethrow;
      }
    }
  }

  /// A big answer's JSON, read as UTF-8 (Simkl doesn't always name its charset) and, when it's
  /// big, away from the interface.
  static Future<Object?> _read(http.Response r) async {
    try {
      return await decodeJsonBytes(r.bodyBytes);
    } catch (_) {
      return null;
    }
  }

  static Future<String?> _activity() async {
    final j = _json(await _send('GET', '/sync/activities'));
    return j is Map && j['all'] != null ? '${j['all']}' : null;
  }

  static Iterable<Map> _items(Object? j, String type) => j is Map && j[type] is List ? (j[type] as List).whereType<Map>() : const [];

  /// One row of /sync/all-items as VyseTV takes it: its ids (Simkl sends them as strings, and
  /// often without TMDB's), the list it's on, and everything of it watched and when
  /// ([RemoteTitle.watched]): a completed film; each episode recorded (anime counted straight
  /// through, as season 0); or, for a title with only a count, its episodes 1 to that count
  /// (anime) or the last one watched (shows). Dated when last watched, or ([listed]) when it was
  /// put on its list. Null without a title or a date.
  @visibleForTesting
  static RemoteTitle? entry(String type, Map i, {bool listed = false}) {
    final m = i['movie'] ?? i['show'] ?? i['anime'];
    if (m is! Map) return null;
    final ids = m['ids'] is Map ? m['ids'] as Map : const {};
    final status = i['status'] is String ? i['status'] as String : null;
    final kind = switch (type) {
      'movies' => MediaKind.movie,
      'shows' => MediaKind.show,
      _ => MediaKind.anime,
    };
    final anime = kind == MediaKind.anime;
    final film = kind == MediaKind.movie || (anime && '${i['anime_type'] ?? ''}' == 'movie');
    final lastAt = asTime(i['last_watched_at']), addedAt = asTime(i['added_to_watchlist_at']);
    final fallback = lastAt ?? addedAt;
    final watched = <String, DateTime>{};
    if (film) {
      if (status == 'completed' && fallback != null) watched[WatchProgress.film] = fallback;
    } else {
      void add(int? season, Object? episodes) {
        for (final e in (episodes is List ? episodes : const []).whereType<Map>()) {
          final n = asInt(e['number']), at = asTime(e['watched_at']) ?? fallback;
          if (n == null || n < 1 || at == null) continue;
          if (anime) {
            watched['S0E$n'] = at;
          } else if (season != null) {
            watched[WatchProgress.itemKey(season: season, episode: n)] = at;
          }
        }
      }

      for (final s in (i['seasons'] is List ? i['seasons'] as List : const []).whereType<Map>()) {
        final n = asInt(s['number']);
        // (an anime's specials would land on its episodes counted straight through)
        if (n != null && (!anime || n > 0)) add(n, s['episodes']);
      }
      if (anime) add(null, i['episodes']);
      final count = asInt(i['watched_episodes_count']) ?? 0;
      if (watched.isEmpty && count > 0 && fallback != null) {
        if (anime) {
          for (final k in animeEpisodes(count)) {
            watched[k] = fallback;
          }
        } else if (parseEpisode(i['last_watched']) case (final s, final e)) {
          watched[WatchProgress.itemKey(season: s, episode: e)] = fallback;
        }
      }
    }
    // the episode last watched: the newest, and of ones watched at the same time the furthest
    (int, int)? last;
    DateTime? lastTime;
    for (final MapEntry(key: k, value: at) in watched.entries) {
      final se = parseEpisode(k);
      if (se == null) continue;
      final later = lastTime == null || at.isAfter(lastTime);
      final further = at == lastTime && last != null && (se.$1 > last.$1 || (se.$1 == last.$1 && se.$2 > last.$2));
      if (later || further) (last, lastTime) = (se, at);
    }
    last ??= film ? null : parseEpisode(i['last_watched']);
    final at = listed
        ? addedAt ?? fallback
        : watched.isEmpty
        ? fallback
        : watched.values.reduce((a, b) => a.isAfter(b) ? a : b);
    if (at == null) return null;
    return RemoteTitle(
      kind: kind,
      at: at,
      tmdb: asInt(ids['tmdb']),
      imdb: ids['imdb'] == null ? null : '${ids['imdb']}',
      tvdb: asInt(ids['tvdb']),
      anilist: asInt(ids['anilist']),
      mal: asInt(ids['mal']),
      title: '${m['title'] ?? ''}',
      year: asInt(m['year']),
      season: last?.$1,
      episode: last?.$2,
      episodes: {for (final k in watched.keys) if (k != WatchProgress.film) k},
      watched: watched,
      status: status,
    );
  }

  // ── requests ──

  static Object? _json(http.Response r) {
    try {
      return json.decode(r.body);
    } catch (_) {
      return null;
    }
  }

  static String _error(Object? j, String fallback) =>
      j is Map ? '${j['error_description'] ?? j['message'] ?? j['error'] ?? fallback}' : fallback;

  static TrackerToken _token(Map j) {
    final secs = (j['expires_in'] as num?)?.toInt();
    return TrackerToken(
      access: j['access_token'] as String,
      refresh: j['refresh_token'] as String?,
      expiresAt: secs == null ? null : DateTime.now().add(Duration(seconds: secs)),
      userId: '',
      userName: '',
      clientId: TrackerKeys.simklClientId,
      createdAt: DateTime.now(),
    );
  }

  /// The OAuth endpoints (form-encoded).
  static Future<http.Response> _form(String path, Map<String, String> form) async {
    _notBlocked();
    return simklGate.run(
      () => netClient
          .post(_u(path), headers: {'User-Agent': _ua, 'Accept': 'application/json'}, body: form)
          .timeout(const Duration(seconds: 20), onTimeout: () => throw TrackerRetryException(tr('Simkl timed out'))),
    );
  }

  /// Why Simkl last asked VyseTV to wait.
  static String? _waitWhy;

  static void _block(Duration d, String why) {
    simklGate.blockFor(d);
    _waitWhy = why;
  }

  /// While Simkl has asked VyseTV to wait (the daily allowance used up, the app held back),
  /// calls fail at once, to be retried when it said, instead of queuing behind the wait: that
  /// held up every other service's updates as well.
  static void _notBlocked() {
    if (simklGate.blocked) throw TrackerRetryException(_waitWhy ?? tr('Simkl asked VyseTV to wait'), after: simklGate.blockedFor);
  }

  static Future<TrackerToken>? _refreshing;

  /// A new access token (single flight: a refresh cuts off the previous token, so two at once
  /// would sign each other out).
  static Future<TrackerToken> _refresh(TrackerToken old) => _refreshing ??= () async {
    try {
      final rt = old.refresh;
      if (rt == null) throw TrackerAuthException(tr('Simkl sign-in expired'));
      final r = await _form('/oauth2/token', {'grant_type': 'refresh_token', 'client_id': old.clientId, 'refresh_token': rt});
      final j = _json(r);
      if (r.statusCode == 200 && j is Map && j['access_token'] is String) {
        final t = _token(j);
        final next = TrackerToken(
          access: t.access,
          refresh: t.refresh ?? rt, // Simkl keeps the same refresh token
          expiresAt: t.expiresAt,
          userId: old.userId,
          userName: old.userName,
          clientId: old.clientId,
          createdAt: old.createdAt,
        );
        await TokenStore.write(TrackerId.simkl, next); // saved before it's used
        return next;
      }
      if (r.statusCode >= 500 || j is! Map) throw TrackerRetryException(tr('Simkl is unavailable'));
      throw TrackerAuthException(tr('Simkl sign-in expired'));
    } finally {
      _refreshing = null;
    }
  }();

  /// No new attempt to renew until then, while the access token still works.
  static DateTime _refreshAgainAt = DateTime.fromMillisecondsSinceEpoch(0);

  static Future<TrackerToken> _current() async {
    final t = await TokenStore.read(TrackerId.simkl);
    if (t == null) throw TrackerAuthException(tr('Not signed in to Simkl'));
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

  /// One signed API call, errors sorted into retry / sign in again / give up.
  static Future<http.Response> _send(String method, String path, {Object? body, Map<String, String> query = const {}, TrackerToken? token, bool refreshed = false}) async {
    _notBlocked();
    final t = token ?? await _current();
    final r = await simklGate.run(() {
      final req = http.Request(method, _u(path, query))
        ..headers.addAll({
          'User-Agent': _ua,
          'Accept': 'application/json',
          'Authorization': 'Bearer ${t.access}',
          if (body != null) 'Content-Type': 'application/json',
        });
      if (body != null) req.body = json.encode(body);
      return netClient
          .send(req)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 20), onTimeout: () => throw TrackerRetryException(tr('Simkl timed out')));
    });
    final left = int.tryParse(r.headers['x-ratelimit-remaining'] ?? '');
    if (left != null) remaining = left;
    final code = r.statusCode;
    if ((code >= 200 && code < 300) || code == 409) return r; // 409: already recorded, which is fine
    final j = _json(r);
    final error = j is Map ? '${j['error'] ?? ''}'.toLowerCase() : '';
    if (code == 401) {
      if (refreshed || t.refresh == null) throw TrackerAuthException(tr('Simkl sign-in expired'));
      final fresh = await _refresh(t);
      return _send(method, path, body: body, query: query, token: fresh, refreshed: true);
    }
    if (code == 403 && error.contains('scope')) throw TrackerAuthException(tr('Simkl only allows reading. Connect again.'));
    if (code == 400 && error.contains('rate_limit')) {
      // another write of this user's is still running on Simkl (a 20-second lock)
      throw TrackerRetryException(tr('Simkl is busy'), after: const Duration(seconds: 5));
    }
    if (code == 429) {
      if (error.contains('user_limit')) {
        final wait = retryAfter(r.headers, fallback: const Duration(hours: 1));
        final why = tr('Daily limit reached, resumes after midnight New York time');
        _block(wait, why);
        throw TrackerRetryException(why, after: wait);
      }
      throw TrackerRetryException(tr('Simkl asked to slow down'), after: retryAfter(r.headers, fallback: const Duration(seconds: 2)));
    }
    if (code == 412) {
      // the app itself is being held back: stop for an hour
      final why = tr('Simkl is refusing VyseTV for now');
      _block(const Duration(hours: 1), why);
      throw TrackerRetryException(why, after: Duration(hours: 1));
    }
    if (code >= 500) throw TrackerRetryException(tr('Simkl is having trouble'));
    if (code == 404) throw TrackerSkipException(tr('Not on Simkl'), unmatched: true);
    throw SimklRefusedException(_error(j, tr('Simkl refused it (HTTP {code})', {'code': code})), error);
  }
}
