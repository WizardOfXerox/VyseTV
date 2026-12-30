import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../net.dart';
import '../regions.dart';
import '../sources.dart';
import '../../playback/stream_proxy.dart';
import '../../subtitles/mkv_subtitle_index.dart';
import 'common.dart';
import 'scrapers.dart';

/// Where films and shows play from (Settings → Sources): Movy, and the ported sources
/// that passed VyseTV's checks (a real title found, played through the relay, and a
/// seek far into it). They're asked in the order Settings gives; the first to answer plays.
///
/// Each goes by the site's own name.
class FilmSource {
  const FilmSource({required this.id, required this.name, required this.note, this.scraper, this.filmsOnly = false, this.showsOnly = false, this.ready});

  /// Stable key, kept in the saved order ('movy', or the SDK's key for the source).
  final String id;
  final String name;

  /// One line about it for Settings.
  final String note;

  /// Null for Movy, which has servers of its own.
  final Scraper? scraper;

  /// Only asked for films: it has nothing for episodes, or failed the checks with them.
  final bool filmsOnly;

  /// Only asked for episodes, the same way round.
  final bool showsOnly;

  /// Whether it can be asked at all. Null: always. FebBox: once your account's token is on
  /// this device; until then it counts as off, whatever its switch says.
  final bool Function()? ready;
}

const movySource = FilmSource(id: 'movy', name: 'Movy', note: '18 servers, some in other languages');

/// Every source, in the default order: Movy first.
final List<FilmSource> filmSources = [movySource, ...portedSources];

enum FilmState { untried, trying, ready, dead }

/// One way to play the title: one of Movy's servers (asked when it's tried), or one of the
/// streams a ported source found.
class FilmLink {
  // ignore: prefer_initializing_formals
  FilmLink._(this.source, this.name, {this.audio, MovyServer? movy, FoundStream? found}) : _movy = movy, _found = found;
  final FilmSource source;

  /// Movy: the server ('Miami'). The others: 'Link 2'.
  final String name;

  /// The language of its sound, when the server or source says: a Movy server dubbed into it,
  /// or another source's link in it ('Hindi', 'English sub').
  final String? audio;
  final MovyServer? _movy;
  final FoundStream? _found;

  FilmState state = FilmState.untried;

  /// Response time in milliseconds when this link answered ([FilmSession.open]).
  int? pingMs;

  /// What plays, once it answered.
  StreamSource? stream;

  /// Its sound tracks (language as the stream has it, and name), read from its playlist or file
  /// by [FilmSession.readAudio]: null until then, empty when it says none or can't be read.
  List<({String lang, String name})>? tracks;
  bool _reading = false;

  /// What a party shares: Movy's server, or the source (its links differ from device to device).
  String get partyKey => _movy != null ? 'movy/${_movy.key}' : source.id;

  /// '4K', '1080p'… when it's known; empty when the stream decides.
  String get quality => switch (stream?.quality) {
    final q? when q.isNotEmpty => q,
    _ => _found == null ? '' : _label(_found.quality),
  };

  /// The tallest picture its master playlist offers, read as the link was checked ([FilmSession
  /// .open]); 0 when it is not such a playlist, or the playlist gives no sizes.
  int _topLines = 0;

  /// How tall its picture can be, as far as anything says: what the source or the stream calls
  /// it ('4K', '1080p'), the best of the sizes its server lists, or the tallest in its playlist.
  /// 0: nothing says. For picking the best of several links ([FilmSession.bestHitAll]).
  int get lines {
    var best = linesOf(quality);
    for (final q in [...?_found?.qualities, ...?stream?.qualities]) {
      final l = linesOf(_label(q.label));
      if (l > best) best = l;
    }
    return best > _topLines ? best : _topLines;
  }

  /// '4K' is 2160, '1080p' is 1080, '720p60' is 720; anything else that says no size, 0.
  static int linesOf(String quality) {
    final q = quality.trim().toUpperCase();
    if (q == '4K' || q == '2160' || q.startsWith('2160P')) return 2160;
    final m = RegExp(r'^(\d{3,4})(?:P|$)').firstMatch(q);
    return m == null ? 0 : (int.tryParse(m[1]!) ?? 0);
  }

  /// 'HLS', 'MP4', 'MKV'… once it's known.
  String? get format {
    final f = _found;
    if (f == null) return stream == null ? null : (stream!.hls ? 'HLS' : null);
    if (f.type == 'hls') return 'HLS';
    if (f.type == 'dash') return 'DASH';
    final ext = RegExp(r'\.(mkv|mp4|webm|avi|mov|m4v)$', caseSensitive: false).firstMatch(Uri.tryParse(f.url)?.path ?? '')?[1];
    return (ext ?? 'mp4').toUpperCase();
  }
}

/// What one source has for this title.
class FilmSourceState {
  FilmSourceState._(this.source);
  final FilmSource source;

  /// Its own lookup. Movy's servers are known from the start, so it's ready at once.
  FilmState state = FilmState.untried;
  int? pingMs;
  List<FilmLink> links = const [];

  bool get isMovy => source.scraper == null;
}

/// One title's lookups, source by source. Movy's details and seed are fetched once and shared.
class FilmSession {
  FilmSession({required int tmdbId, required bool isTv, int? season, int? episode, required List<FilmSource> order, this.onChange, this.dash = true})
    : movy = MovySession(tmdbId: tmdbId, isTv: isTv, season: season, episode: episode),
      _query = FilmQuery(tmdbId: tmdbId, isTv: isTv, season: isTv ? (season ?? 1) : null, episode: isTv ? (episode ?? 1) : null),
      sources = [
        for (final s in order)
          if (!(isTv && s.filmsOnly) && !(!isTv && s.showsOnly)) FilmSourceState._(s),
      ] {
    for (final s in sources.where((s) => s.isMovy)) {
      s.links = [for (final m in movyServers) FilmLink._(s.source, m.name, audio: m.audio, movy: m)];
      s.state = FilmState.ready;
    }
  }

  final MovySession movy;
  final FilmQuery _query;

  /// In the order they're asked: yours, or the party host's.
  final List<FilmSourceState> sources;

  /// Something's state changed: a lookup started or ended.
  final void Function()? onChange;

  /// The player plays DASH manifests (Media3 does; the Linux build's mpv has no DASH). When it
  /// doesn't, a DASH link counts as one that doesn't play, and the next one is tried.
  final bool dash;

  final _scraping = <FilmSourceState, Future<void>>{};
  final _opening = <FilmLink, Future<StreamSource?>>{};

  Iterable<FilmLink> get links => sources.expand((s) => s.links);

  void warmUp() => movy.warmUp();

  /// Looks up what [s] has: once, or again after it found nothing.
  ///
  /// [rush]: every source is being asked at the same time ([firstHitAll], [bestHitAll]), and
  /// this says when to stop. A source that comes back with nothing in that rush is asked once
  /// more, by itself, once the rush is over.
  Future<void> scrape(FilmSourceState s, {bool Function()? rush}) {
    final scraper = s.source.scraper;
    if (scraper == null || s.state == FilmState.ready) return Future.value();
    return _scraping[s] ??= () async {
      s.state = FilmState.trying;
      s.pingMs = null;
      _changed();
      List<FilmLink> links;
      if (rush == null) {
        links = await _lookUp(s, scraper, const Duration(seconds: 30));
      } else {
        _rushing++;
        try {
          links = await _lookUp(s, scraper, _rushLimit);
        } finally {
          if (--_rushing == 0) _rushOver();
        }
        if (links.isEmpty && !rush()) {
          await _afterRush();
          if (!rush()) {
            await _againTurn();
            try {
              links = await _lookUp(s, scraper, const Duration(seconds: 30));
            } finally {
              _againDone();
            }
          }
        }
      }
      s.links = links;
      s.state = links.isEmpty ? FilmState.dead : FilmState.ready;
      _scraping.remove(s);
      _changed();
    }();
  }

  /// One lookup of [s]: its links, none when it fails or takes longer than [limit].
  Future<List<FilmLink>> _lookUp(FilmSourceState s, Scraper scraper, Duration limit) async {
    final sw = Stopwatch()..start();
    try {
      final found = await scraper(_query).timeout(limit);
      sw.stop();
      final seen = <String>{};
      final unique = [for (final f in found) if (f.url.startsWith('http') && seen.add(f.url)) f];
      final links = [for (var i = 0; i < unique.length; i++) FilmLink._(s.source, 'Link ${i + 1}', audio: unique[i].audio, found: unique[i])];
      if (links.isNotEmpty) {
        final ms = sw.elapsedMilliseconds;
        s.pingMs = ms < 1 ? 1 : ms;
      }
      return links;
    } catch (_) {
      sw.stop();
      return const [];
    }
  }

  // ── a second ask after the rush (scrape's rush) ──

  /// How long a lookup in the rush may take: longer than one by itself (nothing waits on any one
  /// source then, and a slow site is slower still in the crowd).
  static const _rushLimit = Duration(seconds: 40);

  /// A source that found nothing waits for the rush to be over before it is asked again, but
  /// no longer than this (a site that never answers keeps the rush going until [_rushLimit]).
  static const _rushWait = Duration(seconds: 10);

  /// Second asks out at once, so they are not a rush of their own.
  static const _againAtOnce = 4;

  int _rushing = 0;
  Completer<void>? _rushEnd;
  int _againOut = 0;
  final _againQueue = <Completer<void>>[];

  void _rushOver() {
    final end = _rushEnd;
    _rushEnd = null;
    if (end != null && !end.isCompleted) end.complete();
  }

  Future<void> _afterRush() {
    if (_rushing == 0) return Future.value();
    final waited = Completer<void>();
    final clock = Timer(_rushWait, () {
      if (!waited.isCompleted) waited.complete();
    });
    (_rushEnd ??= Completer<void>()).future.then((_) {
      clock.cancel();
      if (!waited.isCompleted) waited.complete();
    });
    return waited.future;
  }

  Future<void> _againTurn() {
    if (_againOut < _againAtOnce) {
      _againOut++;
      return Future.value();
    }
    final turn = Completer<void>();
    _againQueue.add(turn);
    return turn.future;
  }

  void _againDone() {
    if (_againQueue.isNotEmpty) {
      _againQueue.removeAt(0).complete(); // (the turn passes on: as many out as before)
    } else {
      _againOut--;
    }
  }

  /// Gets [l] ready to play: asks Movy's server, or checks the stream really serves video
  /// (its playlist and first piece, or a file's first bytes). Null when it doesn't.
  Future<StreamSource?> open(FilmLink l) {
    if (l.stream != null) return Future.value(l.stream);
    return _opening[l] ??= () async {
      l.state = FilmState.trying;
      l.pingMs = null;
      _changed();
      final sw = Stopwatch()..start();
      StreamSource? got;
      try {
        final m = l._movy, f = l._found;
        if (m != null) {
          got = await movy.fetch(m);
        } else if (f != null) {
          final h = _withAgent(f.headers);
          if (f.type == 'dash' && !dash) {
            // (nothing to check: it can't be played here)
          } else if (f.type == 'hls'
              ? await _hlsAnswers(f.url, h, top: (lines) => l._topLines = lines)
              : f.type == 'dash'
              ? await _dashAnswers(f.url, h)
              : await _answers(f.url, h)) {
            got = _toSource(f, l.source.name);
          }
        }
      } catch (_) {}
      sw.stop();
      if (got != null) {
        final ms = sw.elapsedMilliseconds;
        l.pingMs = ms < 1 ? 1 : ms;
        for (final s in sources) {
          if (s.source == l.source && s.isMovy && (s.pingMs == null || l.pingMs! < s.pingMs!)) {
            s.pingMs = l.pingMs;
          }
        }
      }
      l.stream = got;
      l.state = got == null ? FilmState.dead : FilmState.ready;
      _opening.remove(l);
      _changed();
      return got;
    }();
  }

  /// It was picked for you and never got going. [wholeSource]: and the rest of its source's
  /// links are not tried either (a server that kept saying it is busy limits a client, not a
  /// link: 111477's other links are refused the same way).
  void giveUp(FilmLink l, {bool wholeSource = false}) {
    l.state = FilmState.dead;
    if (wholeSource) {
      for (final s in sources.where((s) => s.source == l.source)) {
        for (final other in s.links) {
          if (other.state != FilmState.ready || other.stream == null) other.state = FilmState.dead;
        }
      }
    }
    _changed();
  }

  /// The first link that plays, one source at a time in order: a source is only looked up when
  /// it's reached, and at most three of its links are tried. Stops at the first that answers.
  /// [first] (a party host's [FilmLink.partyKey]) is tried before the rest; [after] carries on
  /// from a link that didn't work out. Movy's dubbed servers wait until they're picked; another
  /// source's links are tried in its own order, whatever language each says it's in.
  static const int _concurrentScrapers = 12;

  void _runPool(bool Function() shouldStop, Future<void> Function(FilmSourceState s) lane, void Function() onDone) {
    final todo = [for (final s in sources) if (s.state != FilmState.dead) s];
    if (todo.isEmpty) {
      onDone();
      return;
    }
    var next = 0;
    Future<void> worker() async {
      while (!shouldStop() && next < todo.length) {
        await lane(todo[next++]);
      }
    }

    final count = todo.length < _concurrentScrapers ? todo.length : _concurrentScrapers;
    final workers = [for (var i = 0; i < count; i++) worker()];
    unawaited(Future.wait(workers).then((_) => onDone(), onError: (Object _) => onDone()));
  }

  Future<FilmLink?> firstHit({String? first, FilmLink? after, required bool Function() stop}) async {
    if (first != null && after == null) {
      final hit = await _tryKey(first, stop);
      if (hit != null || stop()) return hit;
    }
    Future<FilmLink?> tryLinks(FilmSourceState s, {FilmLink? startAfter}) async {
      await scrape(s);
      if (stop()) return null;
      var started = startAfter == null;
      var tried = 0;
      for (final l in s.links) {
        if (!started) {
          started = l == startAfter;
          continue;
        }
        if ((s.isMovy && l.audio != null) || l.state == FilmState.dead) continue;
        if (!s.isMovy && tried++ >= 3) break;
        final got = await open(l);
        if (stop()) return null;
        if (got != null) return l;
      }
      return null;
    }

    if (after == null) {
      for (final s in sources) {
        if (s.state == FilmState.dead) continue;
        final hit = await tryLinks(s);
        if (hit != null || stop()) return hit;
      }
      return null;
    }

    final at = sources.indexWhere((s) => s.source == after.source);
    if (at < 0) {
      for (final s in sources) {
        if (s.state == FilmState.dead) continue;
        final hit = await tryLinks(s);
        if (hit != null || stop()) return hit;
      }
      return null;
    }

    if (sources[at].state != FilmState.dead) {
      final hit = await tryLinks(sources[at], startAfter: after);
      if (hit != null || stop()) return hit;
    }
    // Wrap around so top priority sources before the failed one are still tried.
    for (final s in [...sources.skip(at + 1), ...sources.take(at)]) {
      if (s.state == FilmState.dead) continue;
      final hit = await tryLinks(s);
      if (hit != null || stop()) return hit;
    }
    return null;
  }

  /// Ask every source at once (Settings > Sources): every source that isn't known to have
  /// nothing looks its links up at the same time, and each tries its own (at most three; Movy
  /// all its servers but the dubbed ones), one after another. The first link that plays, from
  /// whichever source, is the one. No more links are tried after it, but the lookups still
  /// running carry on, so their links come into the Sources menu while it plays. Also carries
  /// on after a link that didn't work out: that one is given up first ([giveUp]), and links that
  /// already answered are used at once. A source that finds nothing in the rush is asked once
  /// more after it ([scrape]'s rush), so nothing is given up for having been asked in a crowd.
  Future<FilmLink?> firstHitAll({required bool Function() stop}) {
    final won = Completer<FilmLink?>();
    void finish(FilmLink? l) {
      if (!won.isCompleted) won.complete(stop() ? null : l);
    }

    Future<void> lane(FilmSourceState s) async {
      await scrape(s, rush: stop);
      if (won.isCompleted || stop()) return finish(null);
      var tried = 0;
      for (final l in s.links) {
        if ((s.isMovy && l.audio != null) || l.state == FilmState.dead) continue;
        if (!s.isMovy && tried++ >= 3) break;
        final got = await open(l);
        if (won.isCompleted || stop()) return finish(null);
        if (got != null) return finish(l);
      }
    }

    _runPool(() => won.isCompleted || stop(), lane, () => finish(null));
    return won.future;
  }

  /// Ask every source at once, and play the best of what answers rather than the first (the
  /// user, 2026-12-12: "dont play the first source we get, instead wait till we get about 20
  /// results and then play the highest quality we found ... if we dont get more than 20 links
  /// in 5 seconds then just play the highest quality we found in the servers we do have").
  ///
  /// Every source looks its links up together, as in [firstHitAll], and each checks its own: the
  /// ones that say they are the size wanted first, at most three, until one answers. Links that
  /// answer are gathered; once there are [enough] of them, or [wait] is up, the best is the
  /// one: the tallest picture ([lines] null), or the tallest at or below [lines] (none below:
  /// the smallest above). Of two the same size, the one that answered first. With nothing
  /// answered when [wait] is up, the first that does. Links that had already answered count
  /// from the start, so carrying on after a link that didn't play ([wait] zero) takes the best
  /// of those at once. A source that finds nothing in the rush is asked once more after it, as
  /// in [firstHitAll].
  Future<FilmLink?> bestHitAll({required bool Function() stop, int? lines, int enough = 20, Duration wait = const Duration(seconds: 5)}) {
    final won = Completer<FilmLink?>();
    final ready = <FilmLink>[];
    var late = wait <= Duration.zero;
    Timer? clock;
    FilmLink? best() => ready.isEmpty ? null : ready.reduce((a, b) => _score(b, lines) > _score(a, lines) ? b : a);
    void finish(FilmLink? l) {
      clock?.cancel();
      if (!won.isCompleted) won.complete(stop() ? null : l);
    }

    void answered(FilmLink l) {
      if (won.isCompleted) return;
      if (!ready.contains(l)) ready.add(l);
      if (late || ready.length >= enough) finish(best());
    }

    for (final l in links) {
      if (l.stream != null && l.state == FilmState.ready && !(l._movy != null && l.audio != null)) ready.add(l);
    }
    if (ready.isNotEmpty && (late || ready.length >= enough)) {
      finish(best());
      return won.future;
    }
    if (!late) {
      clock = Timer(wait, () {
        late = true;
        if (ready.isNotEmpty) finish(best());
      });
    }

    Future<void> lane(FilmSourceState s) async {
      await scrape(s, rush: stop);
      if (won.isCompleted || stop()) return finish(null);
      final own = [for (final l in s.links) if (!(s.isMovy && l.audio != null) && l.state != FilmState.dead) l];
      // (the size each says it is; a sort that keeps the source's own order among equals)
      if (!s.isMovy) {
        final at = {for (var i = 0; i < own.length; i++) own[i]: i};
        own.sort((a, b) {
          final d = _score(b, lines) - _score(a, lines);
          return d != 0 ? d : at[a]! - at[b]!;
        });
      }
      var tried = 0;
      for (final l in own) {
        if (l.state == FilmState.dead) continue;
        if (!s.isMovy && tried++ >= 3) break;
        final got = await open(l);
        if (won.isCompleted || stop()) return finish(null);
        if (got != null) return answered(l);
      }
    }

    _runPool(() => won.isCompleted || stop(), lane, () => finish(best()));
    return won.future;
  }

  /// How good [l] is for a pick of the best: by how tall its picture is. With no size wanted
  /// ([want] null) the taller the better. With one, the tallest at or below it comes first, then
  /// one that says no size (it may well have it), then the smallest above it. A link that says
  /// no size counts as one between 480p and 720p when the tallest is wanted.
  static int _score(FilmLink l, int? want) {
    final lines = l.lines;
    if (want == null) return lines > 0 ? lines : 600;
    if (lines == 0) return 500000;
    return lines <= want ? 1000000 + lines : 100000 - lines;
  }

  /// After [after] didn't start or stopped to load for good: the first link of the same
  /// [quality] that plays ('1080p' for '1080p'), looked for in the other sources (the ones after
  /// it first, then the ones before), whose lookups run together; then, with none, any that
  /// plays, in order ([firstHit]). A link whose size isn't known only counts in the second round.
  Future<FilmLink?> firstHitLike({required FilmLink after, required String quality, required bool Function() stop}) async {
    if (quality.isEmpty || quality == 'Auto') return firstHit(after: after, stop: stop);
    final at = sources.indexWhere((s) => s.source == after.source);
    final order = [...sources.skip(at + 1), ...sources.take(at < 0 ? 0 : at)].where((s) => s.state != FilmState.dead).toList();
    await Future.wait([for (final s in order) scrape(s)]).timeout(const Duration(seconds: 12), onTimeout: () => const []);
    if (stop()) return null;
    for (final s in order) {
      var tried = 0;
      for (final l in s.links) {
        if (l == after || l.state == FilmState.dead || (s.isMovy && l.audio != null) || l.quality != quality) continue;
        if (tried++ >= 3) break;
        final got = await open(l);
        if (stop()) return null;
        if (got != null) return l;
      }
    }
    return firstHit(after: after, stop: stop);
  }

  /// The first link that says it's in [language] ('Hindi') and plays: Movy's dubbed servers and
  /// the other sources' links in it, every source looked up at once. Null when none says so, or
  /// none of those plays (the search then goes on the usual way: [firstHit]).
  Future<FilmLink?> firstHitIn(String language, {required bool Function() stop}) async {
    final order = sources.where((s) => s.state != FilmState.dead).toList();
    await Future.wait([for (final s in order) scrape(s)]).timeout(const Duration(seconds: 10), onTimeout: () => const []);
    if (stop()) return null;
    for (final s in order) {
      var tried = 0;
      for (final l in s.links) {
        if (l.state == FilmState.dead || !sameLanguage(l.audio, language)) continue;
        if (tried++ >= 3) break;
        final got = await open(l);
        if (stop()) return null;
        if (got != null) return l;
      }
    }
    return null;
  }

  Future<FilmLink?> _tryKey(String key, bool Function() stop) async {
    final movyName = key.startsWith('movy/') ? key.substring(5) : null;
    final s = sources.where((s) => movyName != null ? s.isMovy : s.source.id == key).firstOrNull;
    if (s == null) return null;
    await scrape(s);
    if (stop()) return null;
    var tried = 0;
    for (final l in s.links) {
      if (movyName != null ? l._movy?.key != movyName : tried++ >= 3) continue;
      final got = await open(l);
      if (stop()) return null;
      if (got != null) return l;
    }
    return null;
  }

  void _changed() => onChange?.call();

  /// Reads [l]'s sound tracks, once: an HLS master playlist's audio entries, or a Matroska
  /// file's track list (a request or two, nothing of the film). Not 111477's files: it limits
  /// how often a client may ask, and a film playing from it would pay.
  Future<void> readAudio(FilmLink l) async {
    final f = l._found;
    if (f == null || l.tracks != null || l._reading || l.state == FilmState.dead || l.source.id == '111477') return;
    l._reading = true;
    try {
      l.tracks = switch (l.format) {
        'HLS' => await fetchRaw(f.url, headers: f.headers, timeout: _probeTimeout).then((r) => r.statusCode < 300 ? hlsAudioTracks(r.body) : const []),
        'MKV' => await MkvSubtitleIndex.audioTracks(f.url, headers: f.headers) ?? const [],
        _ => const [],
      };
    } catch (_) {
      l.tracks = const [];
    } finally {
      l._reading = false;
    }
    _changed();
  }

  /// [readAudio] for the links found so far (all at once: every source's), four at a time,
  /// up to [most]; [skip] leaves some out (the one playing).
  Future<void> readAudios({int most = 30, bool Function(FilmLink l)? skip}) async {
    final todo = [
      for (final s in sources)
        for (final l in s.links)
          if (l._found != null && l.tracks == null && !l._reading && l.state != FilmState.dead && (skip == null || !skip(l))) l,
    ].take(most).toList();
    for (var i = 0; i < todo.length; i += 4) {
      await Future.wait([for (final l in todo.skip(i).take(4)) readAudio(l)]);
    }
  }
}

const _probeTimeout = Duration(seconds: 8);

/// The sound tracks an HLS master playlist offers (its EXT-X-MEDIA audio entries): language
/// and name as it gives them. None for a playlist whose sound is inside its video.
List<({String lang, String name})> hlsAudioTracks(String playlist) => [
  for (final line in const LineSplitter().convert(playlist))
    if (line.startsWith('#EXT-X-MEDIA:') && line.contains('TYPE=AUDIO'))
      (lang: RegExp(r'LANGUAGE="([^"]*)"').firstMatch(line)?[1] ?? '', name: RegExp(r'NAME="([^"]*)"').firstMatch(line)?[1] ?? ''),
];

/// The tallest picture a master playlist offers, as the sizes go by name: a 1920x800 film is
/// "1080p" (its width says so), a 3840x1600 one "4K". 0 when it gives no sizes.
int hlsTopLines(String playlist) {
  var best = 0;
  for (final m in RegExp(r'RESOLUTION=(\d+)x(\d+)').allMatches(playlist)) {
    final w = int.parse(m[1]!), h = int.parse(m[2]!);
    final byWidth = (w * 9 / 16).round();
    final lines = byWidth > h ? byWidth : h;
    if (lines > best) best = lines;
  }
  return best;
}

String? _firstUri(String playlist) =>
    const LineSplitter().convert(playlist).map((l) => l.trim()).where((l) => l.isNotEmpty && !l.startsWith('#')).firstOrNull;

/// A DASH manifest: the answer is a real MPD, not a relay's error page (which mpv can't open: it
/// would stop on "Loading…" with no audio list).
Future<bool> _dashAnswers(String url, Map<String, String> h) async {
  final r = await fetchRaw(url, headers: h, timeout: _probeTimeout);
  return r.statusCode < 300 && r.body.contains('<MPD');
}

/// [top] hears the tallest picture a master playlist offers (its RESOLUTION rows), when it
/// gives sizes: what the link can play at, known before anything of it is played.
Future<bool> _hlsAnswers(String url, Map<String, String> h, {void Function(int lines)? top}) async {
  var base = Uri.parse(url);
  var r = await fetchRaw(url, headers: h, timeout: _probeTimeout);
  if (r.statusCode >= 300 || !r.body.contains('#EXTM3U')) return false;
  if (r.body.contains('#EXT-X-STREAM-INF')) {
    final tallest = hlsTopLines(r.body);
    if (tallest > 0) top?.call(tallest);
    final variant = _firstUri(r.body);
    if (variant == null) return false;
    base = base.resolve(variant);
    r = await fetchRaw('$base', headers: h, timeout: _probeTimeout);
    if (r.statusCode >= 300 || !r.body.contains('#EXTM3U')) return false;
  }
  final piece = _firstUri(r.body);
  return piece != null && await _answers('${base.resolve(piece)}', h, atLeast: _smallestPiece);
}

/// The smallest a piece of video can be: one packet of a transport stream. A server that has
/// nothing (or won't say so) answers with a tiny picture in place of every piece.
const _smallestPiece = 188;

/// The first bytes of [url] come back. A server that says it is busy (429, "too many requests")
/// counts as one that answers: the file is there, and the player waits as long as it asks (on
/// Android's Media3, ServerBusyPolicy) instead of the link being called dead and the next one of
/// the same server asked straight after, inside the same limit (111477's).
///
/// The answer is read to its end, at most [_probeBytes] of it, rather than dropped unread: a
/// request cut off in the middle can leave a server that counts open downloads counting it.
/// [atLeast]: fewer bytes than this is no video.
Future<bool> _answers(String url, Map<String, String> h, {int atLeast = 0}) async {
  final rq = http.Request('GET', Uri.parse(url))..headers.addAll({...h, 'Range': 'bytes=0-1023'});
  final res = await netClient.send(rq).timeout(_probeTimeout);
  final got = await _drain(res.stream);
  if (got < atLeast && res.statusCode < 300) return false;
  return res.statusCode == 200 || res.statusCode == 206 || res.statusCode == 429;
}

/// The most of a probe's answer that is read: a host that sends the whole file for a range
/// stops being read after this.
const _probeBytes = 64 * 1024;

/// Reads [body] to its end, or until [_probeBytes] or the probe's time is up, then lets it go.
/// How many bytes came.
Future<int> _drain(Stream<List<int>> body) async {
  final done = Completer<void>();
  var got = 0;
  late final StreamSubscription<List<int>> sub;
  sub = body.listen(
    (chunk) {
      got += chunk.length;
      if (got >= _probeBytes && !done.isCompleted) {
        done.complete();
        unawaited(sub.cancel());
      }
    },
    onError: (Object _) {
      if (!done.isCompleted) done.complete();
    },
    onDone: () {
      if (!done.isCompleted) done.complete();
    },
    cancelOnError: true,
  );
  try {
    await done.future.timeout(_probeTimeout);
  } on TimeoutException {
    unawaited(sub.cancel());
    return _probeBytes; // (slow, not empty: nothing is held against it)
  }
  return got;
}

Map<String, String> _withAgent(Map<String, String> h) =>
    h.keys.any((k) => k.toLowerCase() == 'user-agent') ? h : {...h, 'User-Agent': sdkUA};

String _label(String q) {
  final s = q.toLowerCase();
  if (s.contains('4k') || s.contains('2160')) return '4K';
  for (final n in ['1440', '1080', '720', '480', '360']) {
    if (s.contains(n)) return '${n}p';
  }
  return ''; // the player reads it from the stream
}

StreamSource _toSource(FoundStream f, String name) {
  final headers = _withAgent(f.headers);
  String? pick(String key) => headers.entries.where((e) => e.key.toLowerCase() == key).firstOrNull?.value;
  final hls = f.type == 'hls';
  // the relay sends each host the headers its source gives (as tested); files go to mpv with
  // them, plus a browser's User-Agent when the source names none
  if (hls) {
    StreamProxy.instance.useHeaders(f.url, f.headers);
    for (final q in f.qualities) {
      StreamProxy.instance.useHeaders(q.url, f.headers);
    }
  }
  return StreamSource(
    url: f.url,
    server: name,
    quality: _label(f.quality),
    referrer: pick('referer') ?? '',
    userAgent: pick('user-agent') ?? sdkUA,
    headers: headers,
    hls: hls,
    qualities: f.qualities,
    playsUrlFirst: f.qualities.isNotEmpty,
    subtitles: f.subtitles,
  );
}
