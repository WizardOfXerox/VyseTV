// Harbor-inspired Live TV DVR recorder (mirrors src-tauri/src/dvr.rs):
// streams live HTTP/TS or HLS media playlists to local `.ts` files with live byte/duration
// ticking, filename sanitization, max-duration cap, and clean cancellation.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

enum DvrState { recording, completed, stopped, failed }

@immutable
class DvrSession {
  const DvrSession({
    required this.id,
    required this.channelName,
    required this.url,
    required this.filePath,
    required this.startedAt,
    required this.state,
    this.bytesWritten = 0,
    this.elapsed = Duration.zero,
    this.error = '',
  });

  final String id;
  final String channelName;
  final String url;
  final String filePath;
  final DateTime startedAt;
  final DvrState state;
  final int bytesWritten;
  final Duration elapsed;
  final String error;

  DvrSession copyWith({
    DvrState? state,
    int? bytesWritten,
    Duration? elapsed,
    String? error,
  }) => DvrSession(
    id: id,
    channelName: channelName,
    url: url,
    filePath: filePath,
    startedAt: startedAt,
    state: state ?? this.state,
    bytesWritten: bytesWritten ?? this.bytesWritten,
    elapsed: elapsed ?? this.elapsed,
    error: error ?? this.error,
  );
}

/// Sanitizes a channel/program name into a safe cross-platform filename stem.
String sanitizeDvrFilename(String name) {
  final cleaned = name
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]+'), '_')
      .replaceAll(RegExp(r'\s+'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^_|_$'), '');
  if (cleaned.isEmpty) return 'recording';
  return cleaned.length > 64 ? cleaned.substring(0, 64) : cleaned;
}

/// Extracts media segment URLs from an HLS `.m3u8` playlist (ignores comments/directives).
List<Uri> parseHlsMediaSegments(String playlist, Uri baseUri) {
  final out = <Uri>[];
  for (final raw in playlist.split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final resolved = baseUri.resolve(line);
    if (resolved.isScheme('http') || resolved.isScheme('https')) {
      out.add(resolved);
    }
  }
  return out;
}

class LiveDvrManager {
  LiveDvrManager._();
  static final instance = LiveDvrManager._();

  final sessions = ValueNotifier<List<DvrSession>>(const []);
  final Map<String, _ActiveJob> _jobs = {};

  bool isRecording(String url) =>
      sessions.value.any((s) => s.url == url && s.state == DvrState.recording);

  DvrSession? activeFor(String url) {
    for (final s in sessions.value) {
      if (s.url == url && s.state == DvrState.recording) return s;
    }
    return null;
  }

  Future<Directory> recordingsDir() async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'VyseTV_DVR'));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  Future<DvrSession> startRecording({
    required String channelName,
    required String url,
    Map<String, String> headers = const {},
    Duration maxDuration = const Duration(hours: 2),
  }) async {
    final existing = activeFor(url);
    if (existing != null) return existing;

    final now = DateTime.now();
    final stamp = '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_'
        '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}';
    final dir = await recordingsDir();
    final filePath = p.join(dir.path, '${sanitizeDvrFilename(channelName)}_$stamp.ts');
    final id = 'dvr_${now.microsecondsSinceEpoch}';
    final session = DvrSession(
      id: id,
      channelName: channelName,
      url: url,
      filePath: filePath,
      startedAt: now,
      state: DvrState.recording,
    );
    _upsert(session);
    final job = _ActiveJob(client: http.Client());
    _jobs[id] = job;
    unawaited(_runJob(session, job, headers, maxDuration));
    return session;
  }

  void stopRecording(String id) {
    final job = _jobs[id];
    if (job != null) {
      job.stopped = true;
      job.client.close();
    }
  }

  void stopAll() {
    for (final job in _jobs.values) {
      job.stopped = true;
      job.client.close();
    }
  }

  void _upsert(DvrSession s) {
    final cur = sessions.value.toList();
    final i = cur.indexWhere((x) => x.id == s.id);
    if (i >= 0) {
      cur[i] = s;
    } else {
      cur.insert(0, s);
    }
    sessions.value = cur;
  }

  Future<void> _runJob(
    DvrSession initial,
    _ActiveJob job,
    Map<String, String> headers,
    Duration maxDuration,
  ) async {
    final started = DateTime.now();
    var bytes = 0;
    IOSink? sink;
    try {
      final file = File(initial.filePath);
      sink = file.openWrite(mode: FileMode.writeOnly);
      final uri = Uri.parse(initial.url);
      final isHls = uri.path.toLowerCase().contains('.m3u8');

      if (isHls) {
        final seenSegs = <String>{};
        while (!job.stopped && DateTime.now().difference(started) < maxDuration) {
          final resp = await job.client.get(uri, headers: headers).timeout(const Duration(seconds: 10));
          if (resp.statusCode >= 400) throw HttpException('Playlist HTTP ${resp.statusCode}', uri: uri);
          final segs = parseHlsMediaSegments(resp.body, uri);
          var targetUri = uri;
          if (resp.body.contains('#EXT-X-STREAM-INF') && segs.isNotEmpty) {
            targetUri = segs.last;
          }
          final mediaResp = targetUri == uri
              ? resp
              : await job.client.get(targetUri, headers: headers).timeout(const Duration(seconds: 10));
          final mediaSegs = parseHlsMediaSegments(mediaResp.body, targetUri);
          for (final seg in mediaSegs) {
            if (job.stopped || DateTime.now().difference(started) >= maxDuration) break;
            if (!seenSegs.add(seg.toString())) continue;
            final segResp = await job.client.get(seg, headers: headers).timeout(const Duration(seconds: 12));
            if (segResp.statusCode < 400 && segResp.bodyBytes.isNotEmpty) {
              sink.add(segResp.bodyBytes);
              bytes += segResp.bodyBytes.length;
              _upsert(initial.copyWith(bytesWritten: bytes, elapsed: DateTime.now().difference(started)));
            }
          }
          if (seenSegs.length > 400) seenSegs.remove(seenSegs.first);
          await Future<void>.delayed(const Duration(seconds: 3));
        }
      } else {
        final req = http.Request('GET', uri)..headers.addAll(headers);
        final streamed = await job.client.send(req).timeout(const Duration(seconds: 15));
        if (streamed.statusCode >= 400) throw HttpException('Stream HTTP ${streamed.statusCode}', uri: uri);
        var lastTick = DateTime.now();
        await for (final chunk in streamed.stream) {
          if (job.stopped || DateTime.now().difference(started) >= maxDuration) break;
          sink.add(chunk);
          bytes += chunk.length;
          final now = DateTime.now();
          if (now.difference(lastTick) >= const Duration(seconds: 1)) {
            lastTick = now;
            _upsert(initial.copyWith(bytesWritten: bytes, elapsed: now.difference(started)));
          }
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;
      _upsert(initial.copyWith(
        state: job.stopped ? DvrState.stopped : DvrState.completed,
        bytesWritten: bytes,
        elapsed: DateTime.now().difference(started),
      ));
    } catch (e) {
      await sink?.close();
      _upsert(initial.copyWith(
        state: job.stopped ? DvrState.stopped : DvrState.failed,
        bytesWritten: bytes,
        elapsed: DateTime.now().difference(started),
        error: job.stopped ? '' : '$e',
      ));
    } finally {
      _jobs.remove(initial.id);
      job.client.close();
    }
  }
}

class _ActiveJob {
  _ActiveJob({required this.client});
  final http.Client client;
  bool stopped = false;
}
