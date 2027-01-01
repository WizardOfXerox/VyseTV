import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform, Process, ProcessStartMode;
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/lang.dart';
import '../../core/logs/app_logger.dart';
import '../anime/anilist.dart' show Anime;
import '../app_settings.dart';
import '../catalog/tmdb.dart' show Media, MyList;
import '../playback/watch_progress.dart';
import 'anilist_tracker.dart';
import 'library_import.dart';
import 'loopback_auth.dart';
import 'media_ref.dart';
import 'outbox.dart';
import 'simkl_tracker.dart';
import 'token_store.dart';
import 'trakt_tracker.dart';
import 'tracker.dart';
import 'tracker_keys.dart';
import 'watched_sync.dart';
import 'wetrakr_tracker.dart';

/// One player's live session with the scrobbling services.
class _Session {
  _Session(this.ref, this.startPct, this.length, {required this.already}) : furthest = startPct, pct = startPct;
  final MediaRef ref;
  final double startPct; // where it opened (a resume near the end isn't a new watch)
  final bool already; // carrying on with a watch the services were already told of
  Duration length;
  double pct;
  double furthest;
  Duration played = Duration.zero; // actually played in this session (not jumped over)
  bool told = false; // a start has gone out
  bool playingThere = false; // the services think it's playing
  bool finishedQueued = false;
  Timer? timer;
  // for noticing a seek: where it was at the last update, and when
  Duration lastPos = Duration.zero;
  DateTime? lastAt;
  bool lastPlaying = false;

  /// Something the services hear about at all: not the rest of a watch already counted, and
  /// not a look at the end of something finished.
  bool get watch => !already && startPct < TrackerHub.finishedPct;

  /// Where this session counts as a watch: the services' watched point, or, opened past it
  /// (watched that far on another device, say), VyseTV's own end.
  double get goal => startPct < TrackerHub.watchedPct ? TrackerHub.watchedPct : TrackerHub.finishedPct;

  /// Counts as watched on the services: got to [goal], and at least half the way there was
  /// played rather than jumped over (a jump to the end to see how it finishes isn't a watch).
  bool get counted {
    if (!watch || furthest < goal || length <= Duration.zero) return false;
    final playedPct = played.inMilliseconds / length.inMilliseconds * 100;
    return playedPct >= (goal - startPct) / 2;
  }
}

/// Keeps your lists on other sites up to date with what you watch in VyseTV.
///
/// Only what you do on this device reaches a service: what the player plays, and the My List and
/// History changes you make here. Changes arriving from your other devices (through Vyse Sync)
/// never go out again from here, and nothing read from one service is ever sent to another.
/// Each service's sign-in stays on this device. Updates wait in an [Outbox] while offline or
/// signed out, and go when they can.
class TrackerHub {
  static final states = ValueNotifier<Map<TrackerId, TrackerState>>({
    for (final id in TrackerId.values) id: TrackerState(configured: _clientId(id).isNotEmpty),
  });

  /// Where a film or an episode played here counts as watched on Simkl and Trakt: their own
  /// point (both mark a stop at 80% or more watched). VyseTV's own "finished" (95%) left out
  /// everything closed in the credits: those reached the services only as a pause at 79.9%,
  /// never as a watch.
  static const watchedPct = 80.0;

  /// VyseTV's own "finished": where a session that opened past [watchedPct] counts.
  static const finishedPct = WatchProgress.finishedAt * 100;

  /// Films and episodes counted on the services lately (item key → when, ms), so carrying on
  /// with one afterwards (counted at 85% tonight, the last minutes watched tomorrow) doesn't
  /// count it again. Kept on this device for 30 days; a mark as unwatched here clears it.
  static final _told = <String, int>{};
  static const _toldKey = 'trackers.counted';
  static const _toldFor = Duration(days: 30);
  static const _writeAheadDelay = Duration(hours: 3);
  static final _finished = <String>{}; // "anilistId:episode" already queued this session
  static final _sessions = <Object, _Session>{};
  static Timer? _timer;
  static bool _pumping = false;

  static String _clientId(TrackerId id) => switch (id) {
    TrackerId.anilist => TrackerKeys.anilistClientId.isNotEmpty ? TrackerKeys.anilistClientId : TrackerKeys.anilistPinClientId,
    TrackerId.simkl => TrackerKeys.simklClientId,
    TrackerId.trakt => TrackerKeys.traktClientId,
    TrackerId.wetrakr => WeTrakrTracker.clientId,
  };

  static Future<void> initialize() async {
    await _readAll();
    // imported watchlists, and what was watched there: what changed since (once the app has
    // settled), and again whenever the app comes back (each service only when it's due)
    unawaited(Future<void>.delayed(const Duration(seconds: 20), () async {
      await LibraryImport.follow();
      await WatchedSync.pull(on: _watchedOn);
    }));
    _lifecycle ??= AppLifecycleListener(onResume: () async {
      await LibraryImport.follow();
      await WatchedSync.pull(on: _watchedOn);
    });
  }

  /// The updates waiting, what was counted, and each service's sign-in.
  static Future<void> _readAll() async {
    await Outbox.load();
    // nothing is playing yet: what WeTrakr still thinks is (VyseTV was closed on it) ends now
    for (final i in Outbox.items.where((i) => i.kind == 'close').toList()) {
      Outbox.now(i);
    }
    await _loadTold();
    final next = <TrackerId, TrackerState>{};
    for (final id in TrackerId.values) {
      final t = await TokenStore.read(id);
      final expired = t != null && t.refresh == null && t.expiresWithin(Duration.zero);
      final held = Outbox.items.any((i) => i.service == id && i.waitingAuth);
      next[id] = TrackerState(
        configured: _clientId(id).isNotEmpty,
        connected: t != null,
        userName: t?.userName ?? '',
        reconnect: t != null && (expired || held),
        pending: Outbox.count(id),
        expiresSoon: id == TrackerId.anilist && t != null && t.expiresWithin(const Duration(days: 14)),
      );
    }
    states.value = next;
    unawaited(_pump());
  }

  static AppLifecycleListener? _lifecycle;

  /// Reads the sign-ins, what was counted and the updates waiting again (another profile's
  /// are in place).
  static Future<void> reload() async {
    await Outbox.reload();
    await _readAll();
  }

  /// Whether what is watched goes both ways with [id]: signed in, "Scrobble what I watch" on (for
  /// AniList, "Update AniList progress").
  static bool _watchedOn(TrackerId id) => (_scrobblers.contains(id) || id == TrackerId.anilist) && _live(id) && _enabled(id);

  static void _set(TrackerId id, TrackerState Function(TrackerState s) change) {
    final all = {...states.value};
    all[id] = change(all[id] ?? const TrackerState());
    states.value = all;
  }

  static bool _live(TrackerId id) {
    final s = states.value[id];
    return s != null && s.connected;
  }

  static bool _enabled(TrackerId id) => switch (id) {
    TrackerId.anilist => AppSettings.trackAniList.value,
    TrackerId.simkl => AppSettings.simklScrobble.value,
    TrackerId.trakt => AppSettings.traktScrobble.value,
    TrackerId.wetrakr => AppSettings.wetrakrScrobble.value,
  };

  static bool _listEnabled(TrackerId id) => switch (id) {
    TrackerId.simkl => AppSettings.simklList.value,
    TrackerId.trakt => AppSettings.traktList.value,
    TrackerId.wetrakr => AppSettings.wetrakrList.value,
    _ => false,
  };

  static bool _historyEnabled(TrackerId id) => switch (id) {
    TrackerId.simkl => AppSettings.simklHistory.value,
    TrackerId.trakt => AppSettings.traktHistory.value,
    TrackerId.wetrakr => AppSettings.wetrakrHistory.value,
    _ => false,
  };

  /// The services that follow playback live.
  static const _scrobblers = [TrackerId.simkl, TrackerId.trakt, TrackerId.wetrakr];
  static List<TrackerId> get _scrobbling => [for (final id in _scrobblers) if (_live(id) && _enabled(id)) id];

  static void _queue(TrackerId id, String kind, String key, Map<String, dynamic> data, {DateTime? at}) {
    Outbox.put(OutboxItem(service: id, kind: kind, key: key, data: data, nextAt: at, waitingAuth: states.value[id]?.reconnect ?? false));
  }

  // ── what the player tells us ──

  /// The player watched [episode] of [anime] to the end (VyseTV's own "finished" point). Queued
  /// for AniList when it's connected, at most once per episode per session.
  static void animeEpisodeFinished(Anime anime, int episode) {
    if (episode <= 0 || !_finished.add('${anime.id}:$episode')) return;
    if (!_live(TrackerId.anilist) || !_enabled(TrackerId.anilist)) return;
    _queue(TrackerId.anilist, 'anime', '${anime.id}', {'a': anime.id, 'e': episode, 't': anime.title});
    _counts();
    unawaited(_pump());
  }

  /// The reader finished a manga chapter: queued for AniList when connected.
  static void mangaChapterFinished(String mangaKey, String title, int chapter) =>
      mangaChapterRead(mangaId: mangaKey, title: title, chapter: chapter.toDouble());

  /// The reader reached the last page of chapter [chapter] of the manga a source calls [mangaId]
  /// and [title] (a chapter "10.5" counts as 10; one with no number is not counted). Queued for
  /// AniList when it's connected and "Update AniList manga progress" is on, at most once per
  /// chapter per session. Which AniList manga it is, is looked up by name when it is sent
  /// ([_aniListManga]).
  static void mangaChapterRead({required String mangaId, required String title, required double? chapter}) {
    final n = chapter == null || !chapter.isFinite ? 0 : chapter.floor();
    if (n <= 0 || mangaId.isEmpty || !_finished.add('manga:$mangaId:$n')) return;
    if (!_live(TrackerId.anilist) || !AppSettings.trackAniListManga.value) return;
    _queue(TrackerId.anilist, 'manga', 'manga:$mangaId', {'m': mangaId, 'c': n, 't': title});
    _counts();
    unawaited(_pump());
  }

  // Which AniList manga each manga read here is (source's id -> AniList's), kept on the device
  // so a series is looked up once. One that isn't found is asked about again next time the app
  // starts (AniList may have it by then).
  static const _mangaKey = 'trackers.anilist.manga';
  static Map<String, int>? _mangaIds;
  static final _mangaMisses = <String>{};

  static Future<int?> _aniListManga(TrackerToken t, String mangaId, String title) async {
    var known = _mangaIds;
    if (known == null) {
      known = <String, int>{};
      try {
        final p = await SharedPreferences.getInstance();
        final j = json.decode(p.getString(_mangaKey) ?? '{}') as Map<String, dynamic>;
        for (final e in j.entries) {
          if (e.value is num) known[e.key] = (e.value as num).toInt();
        }
      } catch (_) {}
      _mangaIds = known;
    }
    final have = known[mangaId];
    if (have != null) return have;
    if (_mangaMisses.contains(mangaId)) return null;
    final found = await AniListTracker.findManga(t, title);
    if (found == null) {
      _mangaMisses.add(mangaId);
      return null;
    }
    if (known.length >= 3000) known.remove(known.keys.first);
    known[mangaId] = found;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_mangaKey, json.encode(known));
    } catch (_) {}
    return found;
  }
  /// Where a player is, as it plays (on play / pause, and every few seconds). [owner] is the
  /// player; a new episode in it ends the last one's session first.
  ///
  /// The services hear start (after 2 s of playing), pause (after 5 s paused) and stop. A jump
  /// of 30 s or more tells Trakt and WeTrakr the new spot (Simkl works that out itself). Anything
  /// shorter than 5 minutes is left out (trailers, clips), and so is the rest of a watch
  /// already counted, and a look at the end of something finished: either would count again.
  static void playback(Object owner, MediaRef? ref, {required bool playing, required Duration position, required Duration duration}) {
    final services = _scrobbling;
    if (services.isEmpty) return;
    if (ref == null || duration < const Duration(minutes: 5)) return;
    final pct = (position.inMilliseconds / duration.inMilliseconds * 100).clamp(0.0, 100.0);
    var s = _sessions[owner];
    if (s != null && s.ref.itemKey != ref.itemKey) {
      playerClosed(owner);
      s = null;
    }
    // opened part-way into something counted lately: the rest of that watch (opened at the
    // start, it's watched again)
    s ??= _sessions[owner] = _Session(ref, pct, duration, already: pct >= 10 && _toldLately(ref.itemKey));
    final now = DateTime.now();
    var seeked = false;
    final at = s.lastAt;
    if (at != null && s.lastPlaying && playing) {
      final expected = s.lastPos + now.difference(at);
      seeked = (position - expected).abs() >= const Duration(seconds: 30);
      final step = position - s.lastPos;
      if (!seeked && step > Duration.zero) s.played += step;
    }
    s
      ..lastPos = position
      ..lastAt = now
      ..lastPlaying = playing
      ..length = duration
      ..pct = pct
      ..furthest = max(s.furthest, pct);
    final session = s;
    if (!session.watch) return;
    // it counts as watched now: write that down first, so a crash or a failed stop still gets
    // it there (sent only if the live stop doesn't go through)
    if (!session.finishedQueued && session.counted) {
      session.finishedQueued = true;
      _remember(ref.itemKey, now);
      for (final id in services) {
        _queue(
          id,
          'watched',
          ref.itemKey,
          {'ref': ref.toJson(), 'at': _minute(now).toIso8601String()},
          at: now.add(_writeAheadDelay),
        );
      }
      _counts();
    }
    if (playing && session.playingThere) _owe(session, now);
    if (playing && !session.playingThere) {
      if (session.timer?.isActive ?? false) return; // a start is already on its way
      session.timer = Timer(const Duration(seconds: 2), () {
        session.playingThere = true;
        session.told = true;
        _scrobble('start', session);
      });
    } else if (!playing && session.playingThere) {
      if (session.timer?.isActive ?? false) return;
      session.timer = Timer(const Duration(seconds: 5), () {
        session.playingThere = false;
        _scrobble('pause', session);
      });
    } else if (playing && session.playingThere && seeked) {
      session.timer?.cancel();
      session.timer = Timer(const Duration(seconds: 2), () => _scrobble('start', session, only: const {TrackerId.trakt, TrackerId.wetrakr}));
    } else if (!(playing && session.playingThere)) {
      session.timer?.cancel(); // a quick pause-and-play (or play-and-pause) needs nothing
    }
  }

  /// The player closed, or moved on to another episode. A watch that counts goes as a stop at
  /// or past [watchedPct] (whether or not a start went out); one that doesn't, as a stop below
  /// it (a resume point), when the services heard it start.
  static void playerClosed(Object owner) {
    final s = _sessions.remove(owner);
    if (s == null) return;
    s.timer?.cancel();
    if (!s.watch) return; // nothing went out
    if (s.finishedQueued || s.counted) {
      // (from where it got to: a seek back before closing isn't an unwatch)
      s.pct = max(max(s.pct, s.furthest), watchedPct + .5);
      _scrobble('stop', s, finished: true);
    } else if (s.told && s.playingThere) {
      _scrobble('stop', s); // unfinished: kept as a resume point (under 1%, only WeTrakr hears)
    }
  }

  static void _scrobble(String action, _Session s, {bool finished = false, Set<TrackerId>? only}) {
    for (final id in _scrobbling) {
      if (only == null || only.contains(id)) unawaited(_scrobbleOne(id, action, s, finished));
    }
  }

  static Future<void> _scrobbleOne(TrackerId id, String action, _Session s, bool finished) async {
    var pct = s.pct;
    // both services mark a stop (Trakt a pause too) at 80% or more watched: anything that
    // doesn't count yet hears 79.9 at most, so only the stop of a counted watch marks it
    if (!finished && pct >= watchedPct) pct = watchedPct - .1;
    final wetrakr = id == TrackerId.wetrakr;
    if (!wetrakr && action != 'start' && pct < 1) return; // under 1% Trakt refuses it, and it means nothing
    if (wetrakr && action == 'start') _owe(s, DateTime.now(), first: true);
    try {
      if (id == TrackerId.trakt) {
        final play = await TraktTracker.scrobble(action, s.ref, pct);
        if (play != null) unawaited(TraktTracker.rememberPlay(s.ref.key, play));
      } else if (wetrakr) {
        if (action == 'stop' && pct < 1) {
          await WeTrakrTracker.cancel(s.ref); // opened and closed again: as if it never started
        } else {
          await WeTrakrTracker.scrobble(action, s.ref, pct);
        }
        if (action != 'start') _settled(s.ref);
      } else {
        await SimklTracker.scrobble(action, s.ref, pct);
      }
      if (finished) {
        final w = Outbox.find(id, 'watched', s.ref.itemKey);
        if (w != null) Outbox.remove(w);
        _counts();
      }
      _set(id, (st) => st.copyWith(lastSync: DateTime.now(), clearNote: true, clearProblem: true));
    } on TrackerAuthException {
      Outbox.holdForAuth(id);
      _set(id, (st) => st.copyWith(reconnect: true));
    } on TrackerSkipException catch (e) {
      if (wetrakr) _settled(s.ref); // turned down: nothing is playing there
      if (e.unmatched) {
        // not on that service: a finished one needn't go through history either
        if (!finished) return;
        final w = Outbox.find(id, 'watched', s.ref.itemKey);
        if (w != null) Outbox.remove(w);
        _set(id, (st) => st.copyWith(unmatched: st.unmatched + 1));
        _counts();
        return;
      }
      _failed(id, '${s.ref.title}: ${e.message}', what: action);
      if (finished) _viaHistory(id, s);
    } on TrackerRetryException catch (e) {
      _failed(id, e.message, what: action);
      if (finished) _viaHistory(id, s);
      if (wetrakr && action != 'start') _closeLater(s, pct, finished: finished);
    } catch (e) {
      _failed(id, tr("Couldn't reach {label}", {'label': id.label}), what: action, error: e);
      if (finished) _viaHistory(id, s);
      if (wetrakr && action != 'start') _closeLater(s, pct, finished: finished);
    }
  }

  // ── the stop WeTrakr is owed ──
  //
  // Started there and never stopped, a title counts as watched on WeTrakr once its length has
  // gone by. So from the start on, the stop waits in the outbox with where it got to: sent the
  // next time VyseTV starts if it was closed on it, and retried if it didn't get through. Once
  // WeTrakr will have counted it by itself ([until]) it's dropped: a stop then would put a
  // watched title back on its playing list.

  /// Writes down how far [s] is for WeTrakr: at a start or a seek ([first]), then once a minute.
  static void _owe(_Session s, DateTime now, {bool first = false}) {
    if (!_live(TrackerId.wetrakr) || !_enabled(TrackerId.wetrakr)) return;
    final had = Outbox.find(TrackerId.wetrakr, 'close', s.ref.itemKey);
    if (!first && (had == null || now.difference(had.created) < const Duration(minutes: 1))) return;
    final until = now.add(s.length * ((100 - s.pct) / 100));
    _queue(TrackerId.wetrakr, 'close', s.ref.itemKey, {'ref': s.ref.toJson(), 'pct': s.pct, 'until': until.millisecondsSinceEpoch}, at: until);
    if (first) _schedule();
  }

  /// WeTrakr knows it isn't playing.
  static void _settled(MediaRef ref) {
    final i = Outbox.find(TrackerId.wetrakr, 'close', ref.itemKey);
    if (i != null) Outbox.remove(i);
  }

  /// A pause or a stop didn't get there: the outbox keeps trying. A counted watch goes through
  /// history instead ([_viaHistory]), which ends the session there too.
  static void _closeLater(_Session s, double pct, {required bool finished}) {
    final had = Outbox.find(TrackerId.wetrakr, 'close', s.ref.itemKey);
    if (had == null) return;
    if (finished) return Outbox.remove(had);
    _queue(TrackerId.wetrakr, 'close', s.ref.itemKey, {...had.data, 'pct': pct}, at: DateTime.now().add(const Duration(seconds: 30)));
    _schedule();
  }

  static Future<void> _close(OutboxItem item, MediaRef ref) async {
    if (DateTime.now().millisecondsSinceEpoch >= _int(item.data['until'])) return; // counted there by now
    final pct = (item.data['pct'] as num).toDouble();
    if (pct < 1) return WeTrakrTracker.cancel(ref);
    return WeTrakrTracker.scrobble('stop', ref, min(pct, watchedPct - .1));
  }

  /// A counted watch whose stop didn't go through: sent to the service's history instead,
  /// right away (live calls aren't retried; the outbox retries this one until it's there).
  static void _viaHistory(TrackerId id, _Session s) {
    final w = Outbox.find(id, 'watched', s.ref.itemKey);
    if (w != null) {
      Outbox.now(w);
    } else {
      _queue(id, 'watched', s.ref.itemKey, {'ref': s.ref.toJson(), 'at': _minute(DateTime.now()).toIso8601String()});
    }
    _counts();
    unawaited(_pump());
  }

  /// Something didn't reach [id]: said on its row in Settings (until something does) and in
  /// the app's log, so a service that turns everything away doesn't look as if it were fine.
  static void _failed(TrackerId id, String problem, {required String what, Object? error}) {
    _set(id, (st) => st.copyWith(problem: problem));
    // (the error's kind only: its text can hold a request's address, with the app's client id)
    appLogger.w('Trackers: ${id.label} $what failed: $problem${error == null ? '' : ' (${error.runtimeType})'}');
  }

  static DateTime _minute(DateTime t) => DateTime.utc(t.toUtc().year, t.toUtc().month, t.toUtc().day, t.toUtc().hour, t.toUtc().minute);

  static bool _toldLately(String itemKey) {
    final at = _told[itemKey];
    return at != null && DateTime.now().millisecondsSinceEpoch - at < _toldFor.inMilliseconds;
  }

  static void _remember(String itemKey, DateTime at) {
    _told[itemKey] = at.millisecondsSinceEpoch;
    unawaited(_keepTold());
  }

  static void _forget(Iterable<String> itemKeys) {
    var changed = false;
    for (final k in itemKeys) {
      changed = _told.remove(k) != null || changed;
    }
    if (changed) unawaited(_keepTold());
  }

  static Future<void> _loadTold() async {
    try {
      final p = await SharedPreferences.getInstance();
      final j = json.decode(p.getString(_toldKey) ?? '{}') as Map<String, dynamic>;
      for (final e in j.entries) {
        if (e.value is num) _told.putIfAbsent(e.key, () => (e.value as num).toInt());
      }
    } catch (_) {}
  }

  static Future<void> _keepTold() async {
    final cutoff = DateTime.now().subtract(_toldFor).millisecondsSinceEpoch;
    _told.removeWhere((_, at) => at < cutoff);
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_toldKey, json.encode(_told));
    } catch (_) {}
  }

  // ── what you change here ──

  /// A film marked watched or unwatched here ([WatchProgress.markFilm]). The scrobblers hear
  /// (with "Scrobble what I watch" on). False when it already was.
  static bool markFilm(Media m, {required bool watched, int? runtime}) {
    if (!WatchProgress.markFilm(m, watched: watched, runtime: runtime)) return false;
    _marked(m, const [null], watched: watched);
    return true;
  }

  /// Episodes of a show or an anime marked watched or unwatched here
  /// ([WatchProgress.markEpisodes]). Only the ones that changed go out: the scrobblers hear
  /// (with "Scrobble what I watch" on), and AniList hears of an anime episode marked watched
  /// (its progress only ever moves on). Returns the ones that changed.
  static List<EpisodeMark> markEpisodes(Media m, List<EpisodeMark> episodes, {required bool watched}) {
    final changed = WatchProgress.markEpisodes(m, episodes, watched: watched);
    if (changed.isNotEmpty) _marked(m, changed, watched: watched);
    return changed;
  }

  /// Marks are sent as what they are, once: a film or an episode added to the service's history
  /// at the minute it was marked (so a repeat is the same play), or taken out of it. A mark that
  /// changes nothing here (already watched) sends nothing, and what came in from a service or
  /// from another device through Vyse Sync never goes out from here.
  static void _marked(Media m, List<EpisodeMark?> episodes, {required bool watched}) {
    final at = _minute(DateTime.now()).toIso8601String();
    final kind = watched ? 'watched' : 'unwatched';
    final refs = [for (final e in episodes) ?MediaRef.playing(m, season: e?.season, episode: e?.number)];
    // marked unwatched: watching it again counts again
    if (!watched) _forget([for (final r in refs) r.itemKey]);
    var queued = false;
    for (final id in _scrobbling) {
      if (refs.length == 1) {
        _queue(id, kind, refs.single.itemKey, {'ref': refs.single.toJson(), if (watched) 'at': at, if (watched) 'mark': true});
        queued = true;
        continue;
      }
      // a season or more at once: one request per 50 episodes, not one each (Simkl's daily
      // allowance is 500 calls, Trakt takes one write a second)
      for (var i = 0; i < refs.length; i += 50) {
        final chunk = refs.skip(i).take(50).toList();
        _queue(id, kind, '${chunk.first.itemKey}..${chunk.last.itemKey}', {
          'refs': [for (final r in chunk) r.toJson()],
          if (watched) 'at': at,
          if (watched) 'mark': true,
        });
        queued = true;
      }
    }
    if (watched && m.anime && _live(TrackerId.anilist) && _enabled(TrackerId.anilist)) {
      final last = episodes.fold<int>(0, (n, e) => max(n, e?.number ?? 1));
      _queue(TrackerId.anilist, 'anime', '${m.id}', {'a': m.id, 'e': last, 't': m.title});
      queued = true;
    }
    if (!queued) return;
    _counts();
    unawaited(_pump());
  }

  /// My List's + / ✓ buttons: toggles it, and tells Simkl, Trakt and WeTrakr.
  static void myListToggle(Media m) {
    MyList.toggle(m);
    _listChanged(m, MyList.has(m));
  }

  /// Taking titles off My List here.
  static void myListRemove(Set<String> keys) {
    final gone = [for (final s in MyList.items.value) if (keys.contains(s.media.key)) s.media];
    MyList.removeAll(keys);
    for (final m in gone) {
      _listChanged(m, false);
    }
  }

  static void _listChanged(Media m, bool added) {
    // (a title from a metadata addon with neither a TMDB nor an IMDb id: the services
    // wouldn't know it)
    if (!MediaRef.known(m)) return;
    var queued = false;
    for (final id in _scrobblers) {
      if (!_live(id) || !_listEnabled(id)) continue;
      _queue(id, added ? 'listAdd' : 'listRemove', m.key, {'ref': MediaRef.whole(m).toJson()});
      queued = true;
    }
    if (!queued) return;
    _counts();
    unawaited(_pump());
  }

  /// A title removed from History here (call after removing it). Only with that switch on.
  static void historyRemoved(Media m) {
    if (!MediaRef.known(m)) return;
    var queued = false;
    for (final id in _scrobblers) {
      if (!_live(id) || !_historyEnabled(id)) continue;
      _queue(id, 'historyRemove', m.key, {'ref': MediaRef.whole(m).toJson()});
      queued = true;
    }
    if (!queued) return;
    _counts();
    unawaited(_pump());
  }

  // ── sending ──

  static Future<void> _pump() async {
    if (_pumping) return;
    _pumping = true;
    try {
      while (true) {
        final now = DateTime.now();
        final due = Outbox.items.where((i) => !i.waitingAuth && !i.nextAt.isAfter(now)).toList()
          ..sort((a, b) => a.nextAt.compareTo(b.nextAt));
        if (due.isEmpty) break;
        await _deliver(due.first);
      }
    } finally {
      _pumping = false;
      _counts();
      _schedule();
    }
  }

  static void _schedule() {
    _timer?.cancel();
    final waiting = Outbox.items.where((i) => !i.waitingAuth).map((i) => i.nextAt).toList()..sort();
    if (waiting.isEmpty) return;
    var d = waiting.first.difference(DateTime.now());
    if (d < Duration.zero) d = Duration.zero;
    _timer = Timer(d, () => unawaited(_pump()));
  }

  static Future<void> _deliver(OutboxItem item) async {
    final id = item.service;
    try {
      final ref = MediaRef.fromJson(item.data['ref']);
      // episodes marked at once travel together
      final refs = [for (final r in (item.data['refs'] is List ? item.data['refs'] as List : [item.data['ref']])) ?MediaRef.fromJson(r)];
      final at = DateTime.tryParse('${item.data['at']}') ?? item.created;
      switch ((id, item.kind)) {
        case (TrackerId.anilist, 'anime'):
          final t = await TokenStore.read(id);
          if (t == null || (t.refresh == null && t.expiresWithin(Duration.zero))) throw const TrackerAuthException();
          await AniListTracker.applyEpisode(t, mediaId: _int(item.data['a']), episode: _int(item.data['e']), countRewatches: AppSettings.trackRewatches.value);
        case (TrackerId.anilist, 'manga'):
          final t = await TokenStore.read(id);
          if (t == null || (t.refresh == null && t.expiresWithin(Duration.zero))) throw const TrackerAuthException();
          final legacyId = item.data['m'] is num ? (item.data['m'] as num).toInt() : null;
          final manga = legacyId ?? await _aniListManga(t, '${item.data['m'] ?? item.key}', '${item.data['t'] ?? ''}');
          if (manga == null) throw TrackerSkipException(tr('Not on AniList'), unmatched: true);
          await AniListTracker.applyChapter(t, mediaId: manga, chapter: _int(item.data['c']));
        case (TrackerId.simkl, 'watched') when refs.isNotEmpty:
          await SimklTracker.addHistory(refs, at);
        case (TrackerId.simkl, 'unwatched') when refs.isNotEmpty:
          await SimklTracker.removeHistory(refs);
        case (TrackerId.trakt, 'unwatched') when refs.isNotEmpty:
          await TraktTracker.removeHistory(refs);
        case (TrackerId.simkl, 'listAdd') when ref != null:
          await SimklTracker.listAdd(ref);
        case (TrackerId.simkl, 'listRemove') when ref != null:
          await SimklTracker.listRemove(ref);
        case (TrackerId.simkl, 'historyRemove') when ref != null:
          await SimklTracker.historyRemove(ref);
        case (TrackerId.trakt, 'watched') when refs.isNotEmpty:
          await TraktTracker.addHistory(refs, at);
        case (TrackerId.trakt, 'listAdd') when ref != null:
          await TraktTracker.watchlist(ref, add: true);
        case (TrackerId.trakt, 'listRemove') when ref != null:
          await TraktTracker.watchlist(ref, add: false);
        case (TrackerId.trakt, 'historyRemove'):
          await TraktTracker.removePlays(item.key);
        case (TrackerId.wetrakr, 'watched') when refs.isNotEmpty:
          await WeTrakrTracker.addHistory(refs, at, rewatch: item.data['mark'] != true);
        case (TrackerId.wetrakr, 'unwatched') when refs.isNotEmpty:
          await WeTrakrTracker.removeHistory(refs);
        case (TrackerId.wetrakr, 'listAdd') when ref != null:
          await WeTrakrTracker.listAdd(ref);
        case (TrackerId.wetrakr, 'listRemove') when ref != null:
          await WeTrakrTracker.listRemove(ref);
        case (TrackerId.wetrakr, 'historyRemove') when ref != null:
          await WeTrakrTracker.historyRemove(ref);
        case (TrackerId.wetrakr, 'close') when ref != null:
          await _close(item, ref);
        case _:
          break; // nothing this build knows how to send
      }
      // (a title started again meanwhile has a new stop waiting in this one's place)
      if (item.kind != 'close' || identical(Outbox.find(id, item.kind, item.key), item)) Outbox.remove(item);
      _set(id, (s) => s.copyWith(lastSync: DateTime.now(), reconnect: false, clearNote: true, clearProblem: true));
    } on TrackerAuthException {
      Outbox.holdForAuth(id);
      _set(id, (s) => s.copyWith(reconnect: true, clearNote: true));
    } on TrackerRetryException catch (e) {
      Outbox.later(item, after: e.after);
      _set(id, (s) => s.copyWith(note: e.message));
    } on TrackerSkipException catch (e) {
      // can never go through (refused, not there): dropped, and said why unless it just isn't
      // on that service
      Outbox.remove(item);
      if (e.unmatched) {
        _set(id, (s) => s.copyWith(unmatched: s.unmatched + 1));
      } else {
        final title = MediaRef.fromJson(item.data['ref'])?.title ?? '';
        _failed(id, title.isEmpty ? e.message : '$title: ${e.message}', what: item.kind);
      }
    } catch (e) {
      // offline, or the connection dropped
      Outbox.later(item);
      _set(id, (s) => s.copyWith(note: tr('Offline')));
      appLogger.w('Trackers: ${id.label} ${item.kind} not sent yet (${e.runtimeType})');
    }
  }

  static int _int(Object? v) => (v as num).toInt();

  static void _counts() {
    final all = {...states.value};
    for (final id in TrackerId.values) {
      all[id] = (all[id] ?? const TrackerState()).copyWith(pending: Outbox.count(id));
    }
    states.value = all;
  }

  // ── connecting ──

  static Future<void> _open(Uri url) async {
    if (Platform.isLinux && Platform.environment.containsKey('APPIMAGE')) {
      final env = Map<String, String>.from(Platform.environment)
        ..remove('LD_LIBRARY_PATH')
        ..remove('LD_PRELOAD')
        ..remove('APPDIR')
        ..remove('APPIMAGE');
      try {
        await Process.start('xdg-open', [url.toString()], environment: env, mode: ProcessStartMode.detached);
        return;
      } catch (_) {
        // Fall through to url_launcher if xdg-open isn't directly available.
      }
    }
    if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
      throw LoopbackException(tr("Couldn't open your browser"));
    }
  }

  /// Opens a page in the browser (a service's code page).
  static Future<void> openPage(Uri url) => _open(url);

  static String get _anilistPasteClientId =>
      TrackerKeys.anilistPinClientId.isNotEmpty ? TrackerKeys.anilistPinClientId : TrackerKeys.anilistClientId;

  /// Pulls the `access_token` out of either a raw token or a redirected `#access_token=...` URL.
  static String extractAniListToken(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final hashIdx = trimmed.indexOf('#');
    if (hashIdx >= 0) {
      final frag = Uri.splitQueryString(trimmed.substring(hashIdx + 1));
      final t = frag['access_token']?.trim();
      if (t != null && t.isNotEmpty) return t;
    }
    final qIdx = trimmed.indexOf('?');
    if (qIdx >= 0) {
      final query = Uri.splitQueryString(trimmed.substring(qIdx + 1));
      final t = query['access_token']?.trim();
      if (t != null && t.isNotEmpty) return t;
    }
    final match = RegExp(r'access_token=([^&\s]+)').firstMatch(trimmed);
    if (match != null) return Uri.decodeComponent(match.group(1)!).trim();
    return trimmed;
  }

  /// Signs in to AniList in the browser; it comes back to the app by itself. Returns the name.
  static Future<String> connectAniList() async {
    final cid = TrackerKeys.anilistClientId;
    final q = await LoopbackAuth.start('anilist', fragment: true, openBrowser: () => _open(AniListTracker.authorizeUrl(cid)));
    final token = q['access_token'];
    if (token == null || token.isEmpty) throw LoopbackException(tr("AniList didn't send a sign-in back"));
    return _connected(TrackerId.anilist, await AniListTracker.finishSignIn(token, cid));
  }

  /// The page where AniList shows a token (or `#access_token=` redirect URL) to copy (for [connectAniListToken]).
  static Future<void> openAniListTokenPage() => _open(AniListTracker.authorizeUrl(_anilistPasteClientId));

  /// Signs in to AniList with a token or redirect URL copied from the browser.
  static Future<String> connectAniListToken(String raw) async {
    final cid = _anilistPasteClientId;
    final token = extractAniListToken(raw);
    if (token.isEmpty) throw LoopbackException(tr('Paste a valid AniList token first'));
    return _connected(TrackerId.anilist, await AniListTracker.finishSignIn(token, cid));
  }


  /// Simkl: a code to enter at simkl.com/pin ([onCode]), then waits for it to be approved.
  static Future<String> connectSimkl({required void Function(DeviceCode code) onCode, required bool Function() cancelled}) async {
    final code = await SimklTracker.deviceCode();
    onCode(code);
    final t = await SimklTracker.waitForApproval(code, cancelled: cancelled);
    return _connected(TrackerId.simkl, t);
  }

  /// Trakt: a code to enter on Trakt's activation page ([onCode]), then waits for approval.
  static Future<String> connectTrakt({required void Function(DeviceCode code) onCode, required bool Function() cancelled}) async {
    final code = await TraktTracker.deviceCode();
    onCode(code);
    final t = await TraktTracker.waitForApproval(code, cancelled: cancelled);
    return _connected(TrackerId.trakt, t);
  }

  /// WeTrakr: a code to enter at wetrakr.com/activate ([onCode]), then waits for approval.
  static Future<String> connectWeTrakr({required void Function(DeviceCode code) onCode, required bool Function() cancelled}) async {
    final code = await WeTrakrTracker.deviceCode();
    onCode(code);
    final t = await WeTrakrTracker.waitForApproval(code, cancelled: cancelled);
    return _connected(TrackerId.wetrakr, t);
  }

  static Future<String> _connected(TrackerId id, TrackerToken t) async {
    await TokenStore.write(id, t);
    Outbox.releaseAuth(id);
    _set(
      id,
      (s) => s.copyWith(
        connected: true,
        userName: t.userName,
        reconnect: false,
        clearNote: true,
        expiresSoon: id == TrackerId.anilist && t.expiresWithin(const Duration(days: 14)),
      ),
    );
    unawaited(_pump());
    // what was watched there lately comes in now, not at the next start
    unawaited(WatchedSync.pull(on: _watchedOn, only: id, force: true));
    return t.userName;
  }

  /// Stops a browser sign-in that's waiting.
  static void cancelSignIn() => LoopbackAuth.cancel();

  /// Forgets the sign-in on this device and drops its waiting updates. All but AniList's are
  /// ended on their side too; AniList has no way to do that from an app (it
  /// can be removed on their site).
  static Future<void> disconnect(TrackerId id) async {
    final t = await TokenStore.read(id);
    if (id == TrackerId.simkl && t != null) unawaited(SimklTracker.revoke(t));
    if (id == TrackerId.trakt && t != null) unawaited(TraktTracker.revoke(t));
    if (id == TrackerId.wetrakr && t != null) unawaited(WeTrakrTracker.revoke(t));
    await TokenStore.delete(id);
    await LibraryImport.forget(id);
    await WatchedSync.forget(id);
    Outbox.removeService(id);
    if (_scrobblers.contains(id) && _scrobbling.where((x) => x != id).isEmpty) {
      for (final s in _sessions.values) {
        s.timer?.cancel();
      }
      _sessions.clear();
    }
    _set(id, (s) => TrackerState(configured: s.configured));
  }
}
