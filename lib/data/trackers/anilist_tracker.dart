import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/lang.dart';
import '../net.dart';
import 'anime_rules.dart';
import 'media_ref.dart';
import 'rate_gate.dart';
import 'remote_library.dart';
import 'token_store.dart';
import 'tracker.dart';

/// AniList (anilist.co): your anime list, kept up as you watch. Signing in uses the implicit
/// grant (no secret in the app); the token lasts a year and can't be refreshed, so near the end
/// it asks you to sign in again. Every call shares the app-wide AniList pace ([aniListGate]).
class AniListTracker {
  static const _url = 'https://graphql.anilist.co';

  /// Where to send the browser. The token comes back to the app's registered Redirect URL.
  static Uri authorizeUrl(String clientId) =>
      Uri.parse('https://anilist.co/api/v2/oauth/authorize?client_id=${Uri.encodeQueryComponent(clientId)}&response_type=token');

  /// Checks a token AniList gave us and turns it into a stored sign-in.
  static Future<TrackerToken> finishSignIn(String accessToken, String clientId) async {
    final token = accessToken.trim();
    final d = await _gql(token, 'query { Viewer { id name } }');
    final v = d['Viewer'];
    if (v is! Map) throw TrackerAuthException(tr("AniList didn't accept that sign-in"));
    return TrackerToken(
      access: token,
      userId: '${v['id']}',
      userName: '${v['name'] ?? ''}',
      clientId: clientId,
      createdAt: DateTime.now(),
      expiresAt: _expiry(token),
    );
  }

  /// Records that episode [episode] of AniList anime [mediaId] was watched to the end.
  static Future<void> applyEpisode(TrackerToken t, {required int mediaId, required int episode, bool countRewatches = false}) =>
      _apply(t, mediaId: mediaId, n: episode, manga: false, countRewatches: countRewatches);

  /// Records that chapter [chapter] of AniList manga [mediaId] was read to the end. The same
  /// rules as an anime's episodes ([planUpdate]): progress only goes up, the first chapter read
  /// starts it, the last one of a finished series completes it. Reading again is never counted.
  static Future<void> applyChapter(TrackerToken t, {required int mediaId, required int chapter}) =>
      _apply(t, mediaId: mediaId, n: chapter, manga: true, countRewatches: false);

  /// Backward-compatible alias for fork callers/tests.
  static Future<void> applyMangaChapter(TrackerToken t, {required int mediaId, required int chapter, bool countRewatches = false}) =>
      _apply(t, mediaId: mediaId, n: chapter, manga: true, countRewatches: countRewatches);

  /// Backward-compatible alias for [findManga].
  static Future<int?> findMangaId(TrackerToken t, String title) => findManga(t, title);

  /// The AniList manga that [title] is, or null when nothing there is plainly it
  /// ([pickManga]). Light novels are left out: VyseTV's Manga is comics.
  static Future<int?> findManga(TrackerToken t, String title) async {
    final q = mangaSearchName(title);
    if (q.isEmpty) return null;
    final d = await _gql(
      t.access,
      r'query ($q: String) { Page(perPage: 10) { media(search: $q, type: MANGA, format_not: NOVEL, sort: SEARCH_MATCH) '
      r'{ id title { romaji english native } synonyms } } }',
      {'q': q},
    );
    final found = (d['Page'] as Map?)?['media'];
    return pickManga(title, [
      for (final m in (found is List ? found : const []).whereType<Map>())
        if (asInt(m['id']) case final id?)
          (
            id: id,
            names: [
              ...((m['title'] as Map?)?.values ?? const []).whereType<String>(),
              ...((m['synonyms'] as List?) ?? const []).whereType<String>(),
            ],
          ),
    ]);
  }

  static Future<void> _apply(TrackerToken t, {required int mediaId, required int n, required bool manga, required bool countRewatches}) async {
    final episode = n;
    final d = await _gql(
      t.access,
      'query (\$id: Int) { Media(id: \$id, type: ${manga ? 'MANGA' : 'ANIME'}) { id episodes chapters '
      'mediaListEntry { id status progress repeat startedAt { year } } } }',
      {'id': mediaId},
    );
    final media = d['Media'];
    if (media is! Map) throw TrackerSkipException(tr('Not on AniList'), unmatched: true);
    final e = media['mediaListEntry'];
    final remote = e is Map
        ? RemoteEntry(
            status: statusOf(e['status'] as String?),
            progress: (e['progress'] as num?)?.toInt() ?? 0,
            repeat: (e['repeat'] as num?)?.toInt() ?? 0,
            started: (e['startedAt'] as Map?)?['year'] != null,
          )
        : null;
    for (final w in planUpdate(remote, episode, (media[manga ? 'chapters' : 'episodes'] as num?)?.toInt(), countRewatches: countRewatches)) {
      await _gql(
        t.access,
        r'mutation ($mediaId: Int, $status: MediaListStatus, $progress: Int, $repeat: Int, '
        r'$startedAt: FuzzyDateInput, $completedAt: FuzzyDateInput) { '
        r'SaveMediaListEntry(mediaId: $mediaId, status: $status, progress: $progress, repeat: $repeat, '
        r'startedAt: $startedAt, completedAt: $completedAt) { id status progress } }',
        {
          'mediaId': mediaId,
          if (w.status != null) 'status': _statusName(w.status!),
          'progress': ?w.progress,
          'repeat': ?w.repeat,
          if (w.setStarted) 'startedAt': _today(),
          if (w.setCompleted) 'completedAt': _today(),
        },
      );
    }
  }

  static Future<Map<String, dynamic>> _gql(String token, String query, [Map<String, dynamic> variables = const {}]) =>
      aniListGate.run(() async {
        final r = await netClient
            .post(
              Uri.parse(_url),
              headers: {
                'Authorization': 'Bearer $token',
                'Content-Type': 'application/json',
                'Accept': 'application/json',
              },
              body: json.encode({'query': query, 'variables': variables}),
            )
            .timeout(const Duration(seconds: 20), onTimeout: () => throw TrackerRetryException(tr('AniList timed out')));
        observeAniListHeaders(r.headers);
        if (r.statusCode == 429) {
          final wait = retryAfter(r.headers);
          aniListGate.blockFor(wait);
          throw TrackerRetryException(tr('AniList asked to slow down'), after: wait);
        }
        if (r.statusCode >= 500) throw TrackerRetryException(tr('AniList is having trouble'));
        Object? body;
        try {
          body = json.decode(r.body);
        } catch (_) {}
        final errors = body is Map ? body['errors'] : null;
        final message = errors is List && errors.isNotEmpty && errors.first is Map ? '${(errors.first as Map)['message']}' : '';
        if (r.statusCode == 401 || message.contains('Invalid token') || message.contains('Unauthorized')) {
          throw TrackerAuthException(tr('AniList sign-in expired'));
        }
        if (r.statusCode == 403) {
          // the whole API switched off for a while (AniList does this under heavy load)
          aniListGate.blockFor(const Duration(minutes: 30));
          throw TrackerRetryException(tr('AniList is unavailable'), after: const Duration(minutes: 30));
        }
        if (r.statusCode != 200 || message.isNotEmpty || body is! Map || body['data'] is! Map) {
          throw TrackerSkipException(message.isEmpty ? tr('AniList refused it (HTTP {statusCode})', {'statusCode': r.statusCode}) : message);
        }
        return body['data'] as Map<String, dynamic>;
      });

  /// The lists whose titles belong in My List: all but what you dropped. My List has a heading each
  /// for what is in progress, not started, paused and finished. Only Planning used to come in, so a
  /// season you were in the middle of was nowhere to be found.
  static const listed = {'PLANNING', 'CURRENT', 'REPEATING', 'PAUSED', 'COMPLETED'};

  /// Your whole anime list, 500 entries a request: what is on one of [listed] as the watchlist,
  /// anything with episodes watched (or a finished film) as history. Many are both.
  static Future<RemoteLibrary> library() async {
    final t = await TokenStore.read(TrackerId.anilist);
    final user = int.tryParse(t?.userId ?? '');
    if (t == null || user == null) throw TrackerAuthException(tr('Not signed in to AniList'));
    final watchlist = <RemoteTitle>[], history = <RemoteTitle>[], all = <RemoteTitle>[];
    for (var chunk = 1; chunk <= 40; chunk++) {
      final d = await _gql(
        t.access,
        r'query ($user: Int, $chunk: Int) { MediaListCollection(userId: $user, type: ANIME, chunk: $chunk, perChunk: 500) {'
        ' hasNextChunk lists { entries { status progress createdAt updatedAt media { id idMal format } } } } }',
        {'user': user, 'chunk': chunk},
      );
      final c = d['MediaListCollection'];
      // (not a shorter list: titles missing from it would look taken off)
      if (c is! Map) throw TrackerRetryException(tr('AniList is having trouble'));
      for (final l in ((c['lists'] as List?) ?? const []).whereType<Map>()) {
        for (final e in ((l['entries'] as List?) ?? const []).whereType<Map>()) {
          final r = entry(e);
          if (r == null) continue;
          all.add(r.title);
          if (r.saved case final t?) watchlist.add(t);
          if (r.watched) history.add(r.title);
        }
      }
      if (c['hasNextChunk'] != true) break;
    }
    return RemoteLibrary(watchlist: watchlist, history: history, listed: all);
  }

  /// One entry of the list: the title as last watched, whether anything of it was, and the same
  /// title as My List keeps it (dated when it was put on the list) when it is on one of [listed].
  @visibleForTesting
  static ({RemoteTitle title, RemoteTitle? saved, bool watched})? entry(Map e) {
    final m = e['media'];
    final id = m is Map ? asInt(m['id']) : null;
    if (id == null) return null;
    final status = e['status'] as String?;
    final film = (m as Map)['format'] == 'MOVIE';
    final progress = asInt(e['progress']) ?? 0;
    final created = asInt(e['createdAt']) ?? 0, updated = asInt(e['updatedAt']) ?? 0;
    RemoteTitle at(int seconds) => RemoteTitle(
      kind: MediaKind.anime,
      at: DateTime.fromMillisecondsSinceEpoch(seconds * 1000),
      anilist: id,
      mal: asInt(m['idMal']),
      season: film ? null : 0,
      episode: film ? null : progress,
      episodes: film ? const {} : animeEpisodes(progress),
      status: status,
    );
    return (
      title: at(status == 'PLANNING' && created > 0 ? created : updated),
      saved: listed.contains(status) ? at(created > 0 ? created : updated) : null,
      watched: status != 'PLANNING' && (progress > 0 || (film && status == 'COMPLETED')),
    );
  }

  /// Your AniList manga list (excluding light novels and dropped entries), 500 entries per chunk.
  static Future<List<({int anilistId, int? malId, String title, String status, int progress, DateTime updatedAt})>> mangaLibrary() async {
    final t = await TokenStore.read(TrackerId.anilist);
    final user = int.tryParse(t?.userId ?? '');
    if (t == null || user == null) throw TrackerAuthException(tr('Not signed in to AniList'));
    final out = <({int anilistId, int? malId, String title, String status, int progress, DateTime updatedAt})>[];
    for (var chunk = 1; chunk <= 40; chunk++) {
      final d = await _gql(
        t.access,
        r'query ($user: Int, $chunk: Int) { MediaListCollection(userId: $user, type: MANGA, chunk: $chunk, perChunk: 500) {'
        ' hasNextChunk lists { entries { status progress updatedAt media { id idMal format title { english romaji } } } } } }',
        {'user': user, 'chunk': chunk},
      );
      final c = d['MediaListCollection'];
      if (c is! Map) throw TrackerRetryException(tr('AniList is having trouble'));
      for (final l in ((c['lists'] as List?) ?? const []).whereType<Map>()) {
        for (final e in ((l['entries'] as List?) ?? const []).whereType<Map>()) {
          final parsed = parseMangaEntry(e);
          if (parsed != null) out.add(parsed);
        }
      }
      if (c['hasNextChunk'] != true) break;
    }
    return out;
  }

  /// Parses one AniList manga entry; skips novels and dropped titles (matching [listed]).
  @visibleForTesting
  static ({int anilistId, int? malId, String title, String status, int progress, DateTime updatedAt})? parseMangaEntry(Map e) {
    final m = e['media'];
    if (m is! Map) return null;
    final status = (e['status'] as String?) ?? '';
    if (!listed.contains(status)) return null;
    if (m['format'] == 'NOVEL') return null;
    final id = asInt(m['id']);
    if (id == null) return null;
    final titles = m['title'] is Map ? m['title'] as Map : const {};
    final eng = (titles['english'] as String?)?.trim() ?? '';
    final rom = (titles['romaji'] as String?)?.trim() ?? '';
    final title = eng.isNotEmpty ? eng : rom;
    if (title.isEmpty) return null;
    final updated = asInt(e['updatedAt']) ?? 0;
    return (
      anilistId: id,
      malId: asInt(m['idMal']),
      title: title,
      status: status,
      progress: asInt(e['progress']) ?? 0,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(updated * 1000),
    );
  }

  /// AniList's own word for a status.
  static ListStatus statusOf(String? s) => switch (s) {
    'PLANNING' => ListStatus.planning,
    'COMPLETED' => ListStatus.completed,
    'DROPPED' => ListStatus.dropped,
    'PAUSED' => ListStatus.paused,
    'REPEATING' => ListStatus.repeating,
    _ => ListStatus.current,
  };

  static String _statusName(ListStatus s) => switch (s) {
    ListStatus.current => 'CURRENT',
    ListStatus.planning => 'PLANNING',
    ListStatus.completed => 'COMPLETED',
    ListStatus.dropped => 'DROPPED',
    ListStatus.paused => 'PAUSED',
    ListStatus.repeating => 'REPEATING',
  };

  static Map<String, int> _today() {
    final n = DateTime.now();
    return {'year': n.year, 'month': n.month, 'day': n.day};
  }

  /// AniList tokens are JWTs: the expiry is in the middle part.
  static DateTime? _expiry(String token) {
    try {
      final parts = token.split('.');
      if (parts.length != 3) return null;
      final payload = json.decode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1])))) as Map;
      final exp = (payload['exp'] as num?)?.toInt();
      return exp == null ? null : DateTime.fromMillisecondsSinceEpoch(exp * 1000);
    } catch (_) {
      return null;
    }
  }
}
