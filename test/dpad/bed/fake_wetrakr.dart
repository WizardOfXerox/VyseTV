// A made-up WeTrakr (api.wetrakr.com) that keeps what it is told, in the shapes its API reference
// documents (changelog 1.0.12): signing in with a code, tokens that rotate, scrobbles, the
// tracking lists and the watch history. Installed as WeTrakrTracker.debugClient.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class FakeWeTrakr {
  static const key = 'test-client-id';

  /// Every request, oldest first ("POST /scrobble/start"), and what came with it.
  final calls = <String>[];
  final bodies = <Map<String, dynamic>>[];
  final headers = <Map<String, String>>[];

  /// Answers a request in the service's place (a 500, a 429; throw for no connection).
  http.Response? Function(http.Request r)? meddle;

  // signing in
  int pendingPolls = 1;
  int interval = 0;
  http.Response? verdict; // instead of the tokens, once the polls are done
  int _issued = 0;
  final access = <String>{};
  String? refresh;
  int refreshes = 0;

  // what it holds
  String? playing; // "start 12.5", "pause 40"
  final plays = <String>[];
  final planning = <String>[];
  Map<String, dynamic> activities = {};
  final lists = <String, List<Map<String, dynamic>>>{}; // by path after /sync/tracking/
  int pageSize = 1000;
  String listed = 'none'; // the status a title's page gives
  Map<String, dynamic> wrote = {'added': {'total': 1}};

  late final client = MockClient(_answer);

  Map<String, dynamic> tokens() {
    _issued++;
    access
      ..clear()
      ..add('access-$_issued');
    refresh = 'refresh-$_issued';
    return {'access_token': 'access-$_issued', 'token_type': 'bearer', 'expires_in': 604800, 'refresh_token': refresh};
  }

  Iterable<String> calledWith(String start) => calls.where((c) => c.startsWith(start));
  Map<String, dynamic> bodyOf(String call) => bodies[calls.lastIndexOf(call)];

  static http.Response reply(Object? body, [int status = 200, Map<String, String> headers = const {}]) =>
      http.Response.bytes(utf8.encode(json.encode(body)), status, headers: {'content-type': 'application/json; charset=utf-8', ...headers});

  Future<http.Response> _answer(http.Request r) async {
    final path = r.url.path, call = '${r.method} $path';
    final body = r.body.isEmpty ? <String, dynamic>{} : json.decode(r.body) as Map<String, dynamic>;
    calls.add(call);
    bodies.add(body);
    headers.add({for (final e in r.headers.entries) e.key.toLowerCase(): e.value});
    final instead = meddle?.call(r);
    if (instead != null) return instead;
    if (r.headers['wetrakr-api-key'] != key) return reply({'message': 'Client not valid'}, 401);

    switch (call) {
      case 'POST /oauth/device/code':
        if (body['client_id'] != key) return reply({'error': 'invalid_client', 'message': 'Unknown client_id.'}, 401);
        return reply({'device_code': 'device-1', 'user_code': 'K7PX4M', 'verification_url': 'https://wetrakr.com/activate', 'expires_in': 600, 'interval': interval});
      case 'POST /oauth/device/token':
        if (body['code'] != 'device-1' || body['client_id'] != key) return reply({'error': 'invalid_code', 'message': 'Invalid device code.'}, 404);
        if (pendingPolls-- > 0) return reply({'error': 'authorization_pending', 'message': 'Waiting for the user to authorize your app.'}, 400);
        return verdict ?? reply(tokens());
      case 'POST /oauth/token/refresh':
        refreshes++;
        if (body['refresh_token'] != refresh) return reply({'error': 'INVALID_REFRESH_TOKEN', 'message': 'Invalid refresh token'}, 401);
        final t = tokens();
        return reply({...t, 'new_refresh_token': t['refresh_token']});
    }

    final token = r.headers['Authorization']?.replaceFirst('Bearer ', '');
    if (!access.contains(token)) return reply({'error': 'INVALID_TOKEN', 'message': 'Invalid token'}, 401);
    final media = body['movie'] ?? body['show'];
    switch (call) {
      case 'GET /account/settings':
        return reply({
          'id': 42,
          'plan': 'free',
          'info': {'username': 'moviebuff', 'display_name': 'Zoë'},
        });
      case 'POST /oauth/logout':
        access.clear();
        return reply({'revoked': true});
      case 'POST /scrobble/start' || 'POST /scrobble/pause' || 'POST /scrobble/stop':
        if (media == null || body['progress'] is! num) return reply({'success': false, 'error': 'Payload must contain either "movie" or "show" + "episode"'}, 400);
        final action = path.split('/').last, p = body['progress'] as num;
        if (action == 'stop' && p >= 80) {
          playing = null;
          plays.add(jsonEncode(media['ids']));
          return reply({'action': 'scrobble', 'progress': p}, 201);
        }
        final at = p == p.roundToDouble() ? '${p.round()}' : '$p';
        playing = action == 'start' ? 'start $at' : 'pause $at';
        return reply({'action': action == 'start' ? 'start' : 'pause', 'progress': p}, action == 'start' ? 201 : 200);
      case 'DELETE /scrobble/playing':
        if (playing == null) return reply({'message': 'Nothing playing'}, 404);
        playing = null;
        return reply({'success': true});
      case 'GET /sync/last_activities':
        return reply(activities);
      case 'POST /sync/tracking' || 'POST /sync/tracking/remove' || 'POST /sync/tracking/remove/all':
        return reply(wrote);
    }
    if (path.startsWith('/media/external/')) return reply({'id': 126, 'type': r.url.queryParameters['type']});
    if (path == '/movies/126' || path == '/shows/126') {
      return reply({
        'id': 126,
        'interactions': {
          'user': {
            'tracking': {
              'last': {'status': listed},
            },
          },
        },
      });
    }
    if (path.startsWith('/sync/tracking/')) {
      final rows = lists[path.substring('/sync/tracking/'.length)] ?? const [];
      if (r.url.queryParameters['compact'] != 'true') return reply(rows);
      if (r.url.queryParameters.containsKey('page')) return reply({'error': 'CURSOR_REQUIRED'}, 400);
      final from = int.parse(r.url.queryParameters['after'] ?? '0'), to = from + pageSize;
      return reply(rows.skip(from).take(pageSize).toList(), 200, {if (to < rows.length) 'x-pagination-next': '$to'});
    }
    return reply({'message': 'Not found'}, 404);
  }
}
