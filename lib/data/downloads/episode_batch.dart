import '../app_settings.dart';
import '../catalog/tmdb.dart';
import '../playback/stream_proxy.dart';
import '../sources/addons.dart';
import '../sources/debrid/debrid.dart';
import '../sources/film_sources/film_sources.dart';
import '../sources/film_sources/source_settings.dart';
import '../sources/torrents.dart';
import '../subtitles/subtitles.dart' show SubtitleTrack;
import 'downloads.dart';

/// Preferred audio track when resolving episode downloads.
enum AudioTrackPref { sub, dub, any }

/// A resolved stream option that can be chosen explicitly in the episode download picker.
class EpisodeCandidate {
  const EpisodeCandidate({
    required this.sourceName,
    required this.label,
    required this.audioTag,
    required this.quality,
    required this.subtitleCount,
    required this.request,
  });

  final String sourceName;
  final String label;

  /// `'sub'`, `'dub'`, `'dual'`, or `'unknown'`.
  final String audioTag;
  final String quality;
  final int subtitleCount;
  final DownloadRequest request;

  String get displayAudio => switch (audioTag) {
    'sub' => 'Sub',
    'dub' => 'Dub',
    'dual' => 'Dual',
    _ => '',
  };
}

/// Classifies a stream/source as `'sub'`, `'dub'`, `'dual'`, or `'unknown'` using explicit audio
/// metadata and release/label text.
String classifyStreamAudio(String text, {String? explicitAudio}) {
  final lower = text.toLowerCase();
  final hasDual = RegExp(r'\b(dual[\s._-]?audio|multi[\s._-]?audio)\b').hasMatch(lower);
  if (hasDual) return 'dual';

  final exp = (explicitAudio ?? '').trim().toLowerCase();
  if (exp.isNotEmpty) {
    if (exp.contains('jpn') || exp.contains('japan') || exp == 'ja' || exp.contains('sub')) {
      return 'sub';
    }
    return 'dub';
  }

  final hasDub = RegExp(r'\b(dub|dubbed|eng(?:lish)?[\s._-]?dub|hindi[\s._-]?dub)\b').hasMatch(lower);
  final hasSub = RegExp(r'\b(sub|subbed|eng(?:lish)?[\s._-]?sub|jpn|japanese|raw)\b').hasMatch(lower);
  if (hasDub && hasSub) return 'dual';
  if (hasDub) return 'dub';
  if (hasSub) return 'sub';
  return 'unknown';
}

bool _matchesAudioPref(String audioTag, AudioTrackPref pref) {
  if (pref == AudioTrackPref.any) return true;
  if (audioTag == 'dual') return true;
  if (pref == AudioTrackPref.sub) return audioTag == 'sub';
  return audioTag == 'dub';
}

List<Map<String, Object?>> _serializeSubs(List<SubtitleTrack> subs) => [
  for (final t in subs)
    if (t.url.startsWith('http'))
      {
        'id': t.id,
        'provider': t.provider,
        'lang': t.lang,
        'language': t.language,
        'release': t.release,
        'url': t.url,
        'format': t.format,
        if (t.headers.isNotEmpty) 'headers': t.headers,
      },
];

/// Default audio preference for [show] (honours `AppSettings.animeAudio` for anime).
AudioTrackPref defaultAudioPrefFor(Media show) {
  if (show.anime) {
    return AppSettings.animeAudio.value.trim().isNotEmpty ? AudioTrackPref.dub : AudioTrackPref.sub;
  }
  return AudioTrackPref.any;
}

/// Parses a resolution label such as `'2160p'`, `'4K'`, `'1080p'`, `'720p'`, or `'480p'` to pixels.
int? parseQualityHeight(String raw) {
  final s = raw.toLowerCase();
  if (s.contains('2160') || s.contains('4k') || s.contains('uhd')) return 2160;
  final m = RegExp(r'\b(1440|1080|720|540|480|360|240)p?\b').firstMatch(s);
  return m == null ? null : int.tryParse(m.group(1)!);
}

/// Lower score = better match for requested [maxHeight] (`null` prefers highest available).
int rankQualityMatch(String rawQuality, int? maxHeight) {
  final h = parseQualityHeight(rawQuality);
  if (maxHeight == null) {
    return h == null ? 1 : -h;
  }
  if (h == null) return 10000;
  if (h == maxHeight) return -10000;
  if (h < maxHeight) return maxHeight - h;
  return 20000 + (h - maxHeight);
}

/// Resolves up to [maxResults] downloadable stream candidates for one episode, sorted so streams
/// matching [audioPref] and [maxHeight] come first.
Future<List<EpisodeCandidate>> resolveEpisodeCandidates(
  Media show,
  int season,
  int episode,
  String episodeName, {
  AudioTrackPref? audioPref,
  int? maxHeight,
  int maxResults = 8,
}) async {
  final pref = audioPref ?? defaultAudioPrefFor(show);
  final detail = 'S${season.toString().padLeft(2, '0')}E${episode.toString().padLeft(2, '0')}'
      '${episodeName.trim().isEmpty ? '' : ' · $episodeName'}';
  final wantAudio = pref == AudioTrackPref.dub
      ? (AppSettings.animeAudio.value.trim().isNotEmpty ? AppSettings.animeAudio.value.trim() : 'English')
      : (pref == AudioTrackPref.sub
          ? 'Japanese'
          : (AppSettings.audioLanguage.value.trim().isEmpty ? null : AppSettings.audioLanguage.value.trim()));
  final wantSub = AppSettings.subtitlesEnabled ? AppSettings.subtitleLanguage.value : null;

  final baseMeta = <String, Object?>{
    if (show.anime) 'anime': true,
    if (show.tmdbKnown) 'lookup': {'tmdb': show.id, 'tv': true, 'season': season, 'episode': episode},
  };

  final results = <EpisodeCandidate>[];
  final preferAddons = !AppSettings.streamingMode.value || Addons.streamAddons.isNotEmpty;
  if (preferAddons) {
    final target = await Addons.target(show, season: season, episode: episode);
    final allowP2p = AppSettings.p2pStreaming.value && Torrents.supported;
    final candidates = await Addons.best(
      target,
      where: (s) => s.playable && !s.usenet && (!s.torrent || Debrid.active || allowP2p),
    );
    for (final s in candidates) {
      if (results.length >= maxResults * 2) break;
      final hint = [s.name, s.description, s.filename ?? '', s.text].join(' ');
      final audioTag = classifyStreamAudio(hint);
      final quality = RegExp(r'\b(2160p|4k|1080p|720p|480p)\b', caseSensitive: false).firstMatch(hint)?.group(0) ?? '';
      final srcName = s.addon.name.isNotEmpty ? s.addon.name : 'Addon';
      final subsMeta = _serializeSubs(s.subtitles);
      final meta = <String, Object?>{
        ...baseMeta,
        'source': srcName,
        'audioTag': audioTag,
        if (subsMeta.isNotEmpty) 'streamSubs': subsMeta,
      };
      if (s.torrent && Debrid.active) {
        try {
          final file = await Debrid.resolve(s, season: season, episode: episode, episodeTitle: episodeName);
          if (file.downloadUrl.startsWith('http')) {
            results.add(EpisodeCandidate(
              sourceName: srcName,
              label: s.name.isNotEmpty ? s.name : (s.filename ?? srcName),
              audioTag: audioTag,
              quality: quality,
              subtitleCount: subsMeta.length,
              request: DownloadRequest(
                title: show.title,
                detail: detail,
                poster: show.poster(),
                kind: file.downloadUrl.toLowerCase().contains('.m3u8') ? DownloadKind.hls : DownloadKind.file,
                url: file.downloadUrl,
                audioLanguage: wantAudio,
                subtitleLanguage: wantSub,
                meta: meta,
              ),
            ));
          }
        } catch (_) {}
      } else if (s.torrent && allowP2p && (s.infoHash?.isNotEmpty ?? false)) {
        results.add(EpisodeCandidate(
          sourceName: srcName,
          label: s.name.isNotEmpty ? s.name : (s.release ?? s.filename ?? srcName),
          audioTag: audioTag,
          quality: quality,
          subtitleCount: subsMeta.length,
          request: DownloadRequest(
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
            subtitleLanguage: wantSub,
            meta: meta,
          ),
        ));
      } else if (!s.torrent && s.url.startsWith('http')) {
        final hls = s.hls ?? s.url.toLowerCase().contains('.m3u8');
        if (!hls && RegExp(r'\.mpd($|\?)', caseSensitive: false).hasMatch(s.url)) continue;
        results.add(EpisodeCandidate(
          sourceName: srcName,
          label: s.name.isNotEmpty ? s.name : srcName,
          audioTag: audioTag,
          quality: quality,
          subtitleCount: subsMeta.length,
          request: DownloadRequest(
            title: show.title,
            detail: detail,
            poster: show.poster(),
            kind: hls ? DownloadKind.hls : DownloadKind.file,
            url: s.url,
            headers: s.headers,
            exactHeaders: s.exactHeaders,
            audioLanguage: wantAudio,
            subtitleLanguage: wantSub,
            meta: meta,
          ),
        ));
      }
    }
  }

  if (show.tmdbKnown && results.length < maxResults) {
    final session = FilmSession(
      tmdbId: show.id,
      isTv: true,
      season: season,
      episode: episode,
      order: activeFilmSources(),
      dash: false,
    )..warmUp();
    FilmLink? cursor;
    for (var attempt = 0; attempt < 6 && results.length < maxResults * 2; attempt++) {
      final hit = await session.firstHit(after: cursor, stop: () => false);
      if (hit == null) break;
      cursor = hit;
      final src = hit.stream;
      if (src == null || !src.url.startsWith('http')) continue;
      final uri = Uri.tryParse(src.url);
      final host = uri?.host ?? '';
      if (host == '127.0.0.1' || host == 'localhost' || host == '::1') continue;
      final hint = '${hit.source.name} ${hit.name} ${src.server} ${hit.audio ?? ''} ${src.audio ?? ''}';
      final audioTag = classifyStreamAudio(hint, explicitAudio: src.audio ?? hit.audio);
      final subsMeta = _serializeSubs(src.subtitles);
      final srcName = src.server.isNotEmpty ? src.server : hit.source.name;
      if (src.hls && src.headers.isNotEmpty) {
        StreamProxy.instance.useHeaders(src.url, src.headers);
      }
      results.add(EpisodeCandidate(
        sourceName: srcName,
        label: '${hit.source.name} · ${hit.name}',
        audioTag: audioTag,
        quality: hit.quality,
        subtitleCount: subsMeta.length,
        request: DownloadRequest(
          title: show.title,
          detail: detail,
          poster: show.poster(),
          kind: src.hls ? DownloadKind.hls : DownloadKind.file,
          url: src.url,
          headers: src.headers,
          audioLanguage: wantAudio,
          subtitleLanguage: wantSub,
          meta: {
            ...baseMeta,
            'source': srcName,
            'audioTag': audioTag,
            if (subsMeta.isNotEmpty) 'streamSubs': subsMeta,
          },
        ),
      ));
    }
  }

  // Sort: exact audioPref matches first, then unknown, then mismatched fallback.
  int rank(EpisodeCandidate c) {
    if (_matchesAudioPref(c.audioTag, pref)) return 0;
    if (c.audioTag == 'unknown') return 1;
    return 2;
  }

  final indexed = [for (final (i, c) in results.indexed) (i, c)];
  indexed.sort((a, b) {
    final ra = rank(a.$2), rb = rank(b.$2);
    if (ra != rb) return ra.compareTo(rb);
    final qa = rankQualityMatch(a.$2.quality, maxHeight);
    final qb = rankQualityMatch(b.$2.quality, maxHeight);
    if (qa != qb) return qa.compareTo(qb);
    // Prefer candidates that include subtitles when searching for Sub.
    if (pref == AudioTrackPref.sub && (a.$2.subtitleCount > 0) != (b.$2.subtitleCount > 0)) {
      return a.$2.subtitleCount > 0 ? -1 : 1;
    }
    return a.$1.compareTo(b.$1);
  });
  return [for (final e in indexed.take(maxResults)) e.$2];
}

/// Resolves the best downloadable [DownloadRequest] for one TV/anime episode respecting [audioPref]
/// and optional preferred [maxHeight] (e.g. 2160, 1080, 720, 480).
Future<DownloadRequest?> resolveEpisodeDownload(
  Media show,
  int season,
  int episode,
  String episodeName, {
  AudioTrackPref? audioPref,
  int? maxHeight,
}) async {
  final pref = audioPref ?? defaultAudioPrefFor(show);
  final candidates = await resolveEpisodeCandidates(
    show,
    season,
    episode,
    episodeName,
    audioPref: pref,
    maxHeight: maxHeight,
    maxResults: 6,
  );
  if (candidates.isEmpty) return null;
  // When Sub or Dub is explicitly requested, avoid silently picking the opposite audio track.
  final top = candidates.first;
  if (pref == AudioTrackPref.sub && top.audioTag == 'dub') return null;
  if (pref == AudioTrackPref.dub && top.audioTag == 'sub') return null;
  return top.request;
}

/// Queues a batch of selected episodes, skipping items already downloaded or in progress.
Future<({int queued, int skipped, int failed})> queueEpisodeDownloads(
  Media show,
  int season,
  List<({int number, String name, int? runtime})> episodes, {
  AudioTrackPref? audioPref,
  int? maxHeight,
  Future<DownloadRequest?> Function(int episode, String name)? resolver,
  void Function(int current, int total, String code, String state, String? sourceInfo)? onProgress,
}) async {
  await Downloads.instance.initialize();
  var queued = 0, skipped = 0, failed = 0;
  final total = episodes.length;
  for (var i = 0; i < total; i++) {
    final ep = episodes[i];
    final code = 'S${season.toString().padLeft(2, '0')}E${ep.number.toString().padLeft(2, '0')}';
    final already = Downloads.instance.items.any(
      (d) =>
          d.title == show.title &&
          d.state != DownloadState.failed &&
          (d.detail == code || d.detail.startsWith('$code · ')),
    );
    if (already) {
      skipped++;
      onProgress?.call(i + 1, total, code, 'skipped', null);
      continue;
    }
    onProgress?.call(i + 1, total, code, 'finding', null);
    try {
      final req = resolver != null
          ? await resolver(ep.number, ep.name)
          : await resolveEpisodeDownload(show, season, ep.number, ep.name, audioPref: audioPref, maxHeight: maxHeight);
      if (req == null) {
        failed++;
        onProgress?.call(i + 1, total, code, 'failed', null);
        continue;
      }
      await Downloads.instance.add(req);
      queued++;
      final src = '${req.meta['source'] ?? ''}'.trim();
      final aud = '${req.meta['audioTag'] ?? ''}'.trim();
      final info = [
        if (aud == 'sub') 'Sub' else if (aud == 'dub') 'Dub' else if (aud == 'dual') 'Dual',
        if (src.isNotEmpty) src,
      ].join(' · ');
      onProgress?.call(i + 1, total, code, 'queued', info.isEmpty ? null : info);
    } on DownloadRefused {
      skipped++;
      onProgress?.call(i + 1, total, code, 'skipped', null);
    } catch (_) {
      failed++;
      onProgress?.call(i + 1, total, code, 'failed', null);
    }
  }
  return (queued: queued, skipped: skipped, failed: failed);
}

/// Finds a finished downloaded movie matching [movie] (prefers TMDB id lookup, falls back to title + year).
DownloadItem? findDownloadedMovie(Media movie, {Iterable<DownloadItem>? items}) {
  final source = items ?? Downloads.instance.items;
  final detail = (movie.year ?? '').trim();
  final titleLower = movie.title.trim().toLowerCase();
  if (movie.tmdbKnown) {
    final byId = source.where((d) {
      if (d.state != DownloadState.done) return false;
      final lookup = d.subtitleLookup;
      return lookup != null && lookup['tv'] != true && (lookup['tmdb'] as num?)?.toInt() == movie.id;
    }).firstOrNull;
    if (byId != null) return byId;
  }
  return source.where((d) {
    if (d.state != DownloadState.done) return false;
    if (d.kind == DownloadKind.manga || d.kind == DownloadKind.novel || d.kind == DownloadKind.music || d.bookId != null) {
      return false;
    }
    if (d.title.trim().toLowerCase() != titleLower) return false;
    if (detail.isEmpty) return !RegExp(r'^(?:S\d+)?E\d+').hasMatch(d.detail.trim());
    return d.detail.trim() == detail || d.detail.trim().startsWith('$detail · ');
  }).firstOrNull;
}

/// Finds a finished downloaded episode matching [show], [season], and [episode] (prefers TMDB id lookup).
DownloadItem? findDownloadedEpisode(Media show, int season, int episode, {Iterable<DownloadItem>? items}) {
  final source = items ?? Downloads.instance.items;
  final code = 'S${season.toString().padLeft(2, '0')}E${episode.toString().padLeft(2, '0')}';
  final titleLower = show.title.trim().toLowerCase();
  if (show.tmdbKnown) {
    final byId = source.where((d) {
      if (d.state != DownloadState.done) return false;
      final lookup = d.subtitleLookup;
      return lookup != null &&
          lookup['tv'] == true &&
          (lookup['tmdb'] as num?)?.toInt() == show.id &&
          (lookup['season'] as num?)?.toInt() == season &&
          (lookup['episode'] as num?)?.toInt() == episode;
    }).firstOrNull;
    if (byId != null) return byId;
  }
  return source.where((d) {
    if (d.state != DownloadState.done) return false;
    if (d.title.trim().toLowerCase() != titleLower) return false;
    final det = d.detail.trim();
    return det == code || det.startsWith('$code · ');
  }).firstOrNull;
}

/// Resolves the best downloadable [DownloadRequest] for a movie, honouring Wizomi's audio/subtitle
/// preferences, debrid/P2P settings, and HLS header registration.
Future<DownloadRequest?> resolveMovieDownload(Media movie, {AudioTrackPref? audioPref}) async {
  final detail = movie.year ?? '';
  final pref = audioPref ?? defaultAudioPrefFor(movie);
  final wantAudio = pref == AudioTrackPref.dub
      ? (AppSettings.animeAudio.value.trim().isNotEmpty ? AppSettings.animeAudio.value.trim() : 'English')
      : (pref == AudioTrackPref.sub
          ? 'Japanese'
          : (AppSettings.audioLanguage.value.trim().isEmpty ? null : AppSettings.audioLanguage.value.trim()));
  final wantSub = AppSettings.subtitlesEnabled ? AppSettings.subtitleLanguage.value : null;
  final baseMeta = <String, Object?>{
    if (movie.anime) 'anime': true,
    if (movie.tmdbKnown) 'lookup': {'tmdb': movie.id, 'tv': false},
  };
  final preferAddons = !AppSettings.streamingMode.value || Addons.streamAddons.isNotEmpty;
  if (preferAddons) {
    final target = await Addons.target(movie);
    final allowP2p = AppSettings.p2pStreaming.value && Torrents.supported;
    final candidates = await Addons.best(
      target,
      where: (s) => s.playable && !s.usenet && (!s.torrent || Debrid.active || allowP2p),
    );
    for (final s in candidates) {
      final hint = [s.name, s.description, s.filename ?? '', s.text].join(' ');
      final audioTag = classifyStreamAudio(hint);
      final srcName = s.addon.name.isNotEmpty ? s.addon.name : 'Addon';
      final subsMeta = _serializeSubs(s.subtitles);
      final meta = <String, Object?>{
        ...baseMeta,
        'source': srcName,
        'audioTag': audioTag,
        if (subsMeta.isNotEmpty) 'streamSubs': subsMeta,
      };
      if (s.torrent && Debrid.active) {
        try {
          final file = await Debrid.resolve(s);
          if (file.downloadUrl.startsWith('http')) {
            return DownloadRequest(
              title: movie.title,
              detail: detail,
              poster: movie.poster(),
              kind: file.downloadUrl.toLowerCase().contains('.m3u8') ? DownloadKind.hls : DownloadKind.file,
              url: file.downloadUrl,
              audioLanguage: wantAudio,
              subtitleLanguage: wantSub,
              meta: meta,
            );
          }
        } catch (_) {
          continue;
        }
      } else if (s.torrent && allowP2p && (s.infoHash?.isNotEmpty ?? false)) {
        return DownloadRequest(
          title: movie.title,
          detail: detail,
          poster: movie.poster(),
          kind: DownloadKind.torrent,
          url: Torrents.magnet(s.infoHash!, trackers: s.trackers, title: s.release ?? s.filename),
          torrentHash: s.infoHash,
          torrentFile: s.fileIdx ?? 0,
          trackers: s.trackers,
          torrentTitle: s.release ?? s.filename,
          audioLanguage: wantAudio,
          subtitleLanguage: wantSub,
          meta: meta,
        );
      } else if (!s.torrent && s.url.startsWith('http')) {
        final hls = s.hls ?? s.url.toLowerCase().contains('.m3u8');
        if (!hls && RegExp(r'\.mpd($|\?)', caseSensitive: false).hasMatch(s.url)) continue;
        if (hls && s.headers.isNotEmpty) {
          StreamProxy.instance.useHeaders(s.url, s.headers);
        }
        return DownloadRequest(
          title: movie.title,
          detail: detail,
          poster: movie.poster(),
          kind: hls ? DownloadKind.hls : DownloadKind.file,
          url: s.url,
          headers: s.headers,
          audioLanguage: wantAudio,
          subtitleLanguage: wantSub,
          meta: meta,
        );
      }
    }
  }
  if (!AppSettings.streamingMode.value && !movie.tmdbKnown) return null;
  if (movie.tmdbKnown) {
    final session = FilmSession(
      tmdbId: movie.id,
      isTv: false,
      order: activeFilmSources(),
      dash: false,
    )..warmUp();
    FilmLink? cursor;
    for (var attempt = 0; attempt < 6; attempt++) {
      final hit = await session.firstHit(after: cursor, stop: () => false);
      if (hit == null) break;
      cursor = hit;
      final src = hit.stream;
      if (src == null || !src.url.startsWith('http')) continue;
      final uri = Uri.tryParse(src.url);
      final host = uri?.host ?? '';
      if (host == '127.0.0.1' || host == 'localhost' || host == '::1') continue;
      final hint = '${hit.source.name} ${hit.name} ${src.server} ${hit.audio ?? ''} ${src.audio ?? ''}';
      final audioTag = classifyStreamAudio(hint, explicitAudio: src.audio ?? hit.audio);
      final subsMeta = _serializeSubs(src.subtitles);
      final srcName = src.server.isNotEmpty ? src.server : hit.source.name;
      if (src.hls && src.headers.isNotEmpty) {
        StreamProxy.instance.useHeaders(src.url, src.headers);
      }
      return DownloadRequest(
        title: movie.title,
        detail: detail,
        poster: movie.poster(),
        kind: src.hls ? DownloadKind.hls : DownloadKind.file,
        url: src.url,
        headers: src.headers,
        audioLanguage: wantAudio,
        subtitleLanguage: wantSub,
        meta: {
          ...baseMeta,
          'source': srcName,
          'audioTag': audioTag,
          if (subsMeta.isNotEmpty) 'streamSubs': subsMeta,
        },
      );
    }
  }
  return null;
}

/// Queues a single movie download, skipping if already downloaded or active.
Future<({int queued, int skipped, int failed})> queueMovieDownload(Media movie) async {
  await Downloads.instance.initialize();
  final detail = (movie.year ?? '').trim();
  final titleLower = movie.title.trim().toLowerCase();
  final already = Downloads.instance.items.any((d) {
    if (d.state == DownloadState.failed) return false;
    if (movie.tmdbKnown) {
      final lookup = d.subtitleLookup;
      if (lookup != null && lookup['tv'] != true && (lookup['tmdb'] as num?)?.toInt() == movie.id) return true;
    }
    return d.title.trim().toLowerCase() == titleLower &&
        (detail.isEmpty || d.detail.trim() == detail || d.detail.trim().startsWith('$detail · '));
  });
  if (already) return (queued: 0, skipped: 1, failed: 0);
  try {
    final req = await resolveMovieDownload(movie);
    if (req == null) return (queued: 0, skipped: 0, failed: 1);
    await Downloads.instance.add(req);
    return (queued: 1, skipped: 0, failed: 0);
  } on DownloadRefused {
    return (queued: 0, skipped: 1, failed: 0);
  } catch (_) {
    return (queued: 0, skipped: 0, failed: 1);
  }
}

/// Queues a list of movies in sequence.
Future<({int queued, int skipped, int failed})> queueMovieListDownload(
  List<Media> movies, {
  void Function(int current, int total, String title)? onProgress,
}) async {
  await Downloads.instance.initialize();
  var queued = 0;
  var skipped = 0;
  var failed = 0;
  for (var i = 0; i < movies.length; i++) {
    final m = movies[i];
    onProgress?.call(i + 1, movies.length, m.title);
    final r = await queueMovieDownload(m);
    queued += r.queued;
    skipped += r.skipped;
    failed += r.failed;
  }
  return (queued: queued, skipped: skipped, failed: failed);
}
