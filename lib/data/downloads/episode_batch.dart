import '../app_settings.dart';
import '../catalog/tmdb.dart';
import '../playback/stream_proxy.dart';
import '../sources/addons.dart';
import '../sources/debrid/debrid.dart';
import '../sources/film_sources/film_sources.dart';
import '../sources/film_sources/source_settings.dart';
import '../sources/torrents.dart';
import 'downloads.dart';

/// Resolves a downloadable [DownloadRequest] for one TV episode using user addons/debrid
/// first (when enabled or streaming mode is off), then built-in film scrapers.
Future<DownloadRequest?> resolveEpisodeDownload(
  Media show,
  int season,
  int episode,
  String episodeName,
) async {
  final detail = 'S${season.toString().padLeft(2, '0')}E${episode.toString().padLeft(2, '0')}'
      '${episodeName.trim().isEmpty ? '' : ' · $episodeName'}';
  final meta = <String, Object?>{
    if (show.tmdbKnown) 'lookup': {'tmdb': show.id, 'tv': true, 'season': season, 'episode': episode},
  };

  final wantAudio = AppSettings.audioLanguage.value.trim().isEmpty ? null : AppSettings.audioLanguage.value.trim();
  final preferAddons = !AppSettings.streamingMode.value || Addons.streamAddons.isNotEmpty;
  if (preferAddons) {
    final target = await Addons.target(show, season: season, episode: episode);
    final allowP2p = AppSettings.p2pStreaming.value && Torrents.supported;
    final candidates = await Addons.best(
      target,
      where: (s) => s.playable && !s.usenet && (!s.torrent || Debrid.active || allowP2p),
    );
    for (final s in candidates) {
      if (s.torrent && Debrid.active) {
        try {
          final file = await Debrid.resolve(s, season: season, episode: episode, episodeTitle: episodeName);
          if (file.downloadUrl.startsWith('http')) {
            return DownloadRequest(
              title: show.title,
              detail: detail,
              poster: show.poster(),
              kind: file.downloadUrl.toLowerCase().contains('.m3u8') ? DownloadKind.hls : DownloadKind.file,
              url: file.downloadUrl,
              audioLanguage: wantAudio,
              subtitleLanguage: AppSettings.subtitlesEnabled ? AppSettings.subtitleLanguage.value : null,
              meta: meta,
            );
          }
        } catch (_) {
          continue;
        }
      } else if (s.torrent && allowP2p && (s.infoHash?.isNotEmpty ?? false)) {
        return DownloadRequest(
          title: show.title,
          detail: detail,
          poster: show.poster(),
          kind: DownloadKind.torrent,
          url: Torrents.magnet(s.infoHash!, trackers: s.trackers, title: s.release ?? s.filename),
          torrentHash: s.infoHash,
          torrentFile: s.fileIdx ?? 0,
          trackers: s.trackers,
          torrentTitle: s.release ?? s.filename,
          audioLanguage: wantAudio,
          subtitleLanguage: AppSettings.subtitlesEnabled ? AppSettings.subtitleLanguage.value : null,
          meta: meta,
        );
      } else if (!s.torrent && s.url.startsWith('http')) {
        final hls = s.hls ?? s.url.toLowerCase().contains('.m3u8');
        if (!hls && RegExp(r'\.mpd($|\?)', caseSensitive: false).hasMatch(s.url)) continue;
        return DownloadRequest(
          title: show.title,
          detail: detail,
          poster: show.poster(),
          kind: hls ? DownloadKind.hls : DownloadKind.file,
          url: s.url,
          headers: s.headers,
          audioLanguage: wantAudio,
          subtitleLanguage: AppSettings.subtitlesEnabled ? AppSettings.subtitleLanguage.value : null,
          meta: meta,
        );
      }
    }
  }

  if (!AppSettings.streamingMode.value && !show.tmdbKnown) return null;
  if (show.tmdbKnown) {
    final session = FilmSession(
      tmdbId: show.id,
      isTv: true,
      season: season,
      episode: episode,
      order: activeFilmSources(),
      dash: false,
    )..warmUp();
    FilmLink? cursor;
    for (var attempt = 0; attempt < 4; attempt++) {
      final hit = await session.firstHit(after: cursor, stop: () => false);
      if (hit == null) break;
      cursor = hit;
      final src = hit.stream;
      if (src == null || !src.url.startsWith('http')) continue;
      final uri = Uri.tryParse(src.url);
      final host = uri?.host ?? '';
      if (host == '127.0.0.1' || host == 'localhost' || host == '::1') continue;
      final targetUrl = src.url;
      if (src.hls && src.headers.isNotEmpty) {
        StreamProxy.instance.useHeaders(src.url, src.headers);
      }
      return DownloadRequest(
        title: show.title,
        detail: detail,
        poster: show.poster(),
        kind: src.hls ? DownloadKind.hls : DownloadKind.file,
        url: targetUrl,
        headers: src.headers,
        audioLanguage: AppSettings.audioLanguage.value.isEmpty ? null : AppSettings.audioLanguage.value,
        subtitleLanguage: AppSettings.subtitlesEnabled ? AppSettings.subtitleLanguage.value : null,
        meta: meta,
      );
    }
  }
  return null;
}

/// Queues a batch of selected episodes, skipping items already downloaded or in progress.
Future<({int queued, int skipped, int failed})> queueEpisodeDownloads(
  Media show,
  int season,
  List<({int number, String name, int? runtime})> episodes, {
  Future<DownloadRequest?> Function(int episode, String name)? resolver,
}) async {
  await Downloads.instance.initialize();
  var queued = 0, skipped = 0, failed = 0;
  for (final ep in episodes) {
    final code = 'S${season.toString().padLeft(2, '0')}E${ep.number.toString().padLeft(2, '0')}';
    final already = Downloads.instance.items.any(
      (d) =>
          d.title == show.title &&
          d.state != DownloadState.failed &&
          (d.detail == code || d.detail.startsWith('$code · ')),
    );
    if (already) {
      skipped++;
      continue;
    }
    try {
      final req = resolver != null
          ? await resolver(ep.number, ep.name)
          : await resolveEpisodeDownload(show, season, ep.number, ep.name);
      if (req == null) {
        failed++;
        continue;
      }
      await Downloads.instance.add(req);
      queued++;
    } on DownloadRefused {
      skipped++;
    } catch (_) {
      failed++;
    }
  }
  return (queued: queued, skipped: skipped, failed: failed);
}
