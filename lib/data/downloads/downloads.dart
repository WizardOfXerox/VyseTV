// Downloads: what you saved from the player, to watch later without the internet.
//
// Three kinds, each fetched the way it streams:
//  * a file (an MP4 or MKV link, a debrid link): read over HTTP with the headers its host wants,
//    carrying on from where it stopped when the host allows;
//  * an HLS stream: its playlists and every piece, fetched through the relay exactly as the
//    player's requests are (stream_proxy.dart), and kept as a folder the player opens like a
//    stream;
//  * a torrent: the same file the player was reading, read in full from the torrent engine,
//    which fetches it peer to peer as it's read;
//  * a manga chapter: its pages, fetched as the reader fetches them (with their site's
//    headers; pages a site serves cut up are put back first), kept as a folder of pictures the
//    reader opens instead of the site's;
//  * an audiobook's chapter: its sound file, numbered, in a folder of the book's own.
//
// Everything lands in one folder (Downloads/VyseTV on a computer, the app's own folder on a
// phone). The list of them is a small JSON file next to the app's other data.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/lang.dart';
import '../../core/platform/platform_detector.dart';
import '../../models/manga/manga_chapter.dart';
import '../manga/plugin_comics.dart' show pagesOf, pictureHeaders;
import '../manga/sites/fixed_picture.dart' show SitePictures, untangledPng;
import '../manga/sites/manga_site.dart' show siteUA;
import '../app_settings.dart';
import '../net.dart';
import '../playback/stream_proxy.dart';
import '../playback/watch_next.dart';
import '../subtitles/subtitles.dart'
    show SubtitleTrack, exactLanguage, fetchSubtitleContent, fetchSubtitlesFor, inLanguage, preferredLang;
import '../sources/torrents.dart';
import 'download_engine.dart';
import 'download_folder.dart';

export 'download_engine.dart'
    show
        DownloadNetworkPolicy,
        DownloadNetworkStatus,
        DownloadNotifier,
        DownloadRateLimiter,
        DownloadSpeedTracker,
        MultiConnDownloader,
        NovelThrottle,
        formatNovelChapter,
        openInExternalDownloader,
        packChapterAsCbz,
        splitTallImageIfNeeded;

enum DownloadKind { file, hls, torrent, manga, novel, music, audiobook }

/// Swaps `/Downloads/` <-> `/Download/` in [path] (used on Android to heal upstream #21/#20).
@visibleForTesting
String? alternateDownloadFolderPath(String path) {
  final m = RegExp(r'([/\\])(Downloads?)([/\\])').firstMatch(path);
  if (m == null) return null;
  final sep1 = m.group(1)!, name = m.group(2)!, sep2 = m.group(3)!;
  final swapped = name == 'Downloads' ? 'Download' : 'Downloads';
  return path.replaceRange(m.start, m.end, '$sep1$swapped$sep2');
}

enum DownloadState { queued, running, paused, done, failed }

/// What the player hands over to start a download.
class DownloadRequest {
  const DownloadRequest({
    required this.title,
    required this.kind,
    required this.url,
    this.detail = '',
    this.poster,
    this.headers = const {},
    this.exactHeaders = false,
    this.torrentHash,
    this.torrentFile,
    this.trackers = const [],
    this.torrentTitle,
    this.audioLanguage,
    this.subtitleLanguage,
    this.extension,
    this.meta = const {},
  });

  final String title;

  /// A second line: "S01E02 · The name", or the year.
  final String detail;
  final String? poster;
  final DownloadKind kind;

  /// The address that was playing: a file, or the playlist of the quality on screen.
  final String url;
  final Map<String, String> headers;

  /// The relay sends this host only [headers] (a link you pasted), nothing of its own.
  final bool exactHeaders;

  final String? torrentHash;

  /// The engine's own number for the file.
  final int? torrentFile;
  final List<String> trackers;
  final String? torrentTitle;

  /// HLS with its languages in playlists of their own: which sound to take along with the
  /// stream's default ("eng", "English"), and which subtitles. Null: the default only.
  final String? audioLanguage;
  final String? subtitleLanguage;

  /// The file's ending when the address doesn't say ("mkv").
  final String? extension;

  /// What else its kind keeps (a manga chapter: its series and its own name and number).
  final Map<String, Object?> meta;
}

class DownloadItem {
  DownloadItem._({
    required this.id,
    required this.title,
    required this.detail,
    required this.poster,
    required this.kind,
    required this.url,
    required this.headers,
    required this.exactHeaders,
    required this.torrentHash,
    required this.torrentFile,
    required this.trackers,
    required this.torrentTitle,
    required this.audioLanguage,
    required this.subtitleLanguage,
    required this.path,
    required this.added,
    this.meta = const {},
    this.state = DownloadState.queued,
    this.received = 0,
    this.total = 0,
    this.parts = 0,
    this.partsDone = 0,
    this.error,
    this.positionMs = 0,
    this.durationMs = 0,
  });

  final String id;
  final String title;
  final String detail;
  final String? poster;

  /// A link filed as a file that turns out to be an HLS playlist becomes [DownloadKind.hls].
  DownloadKind kind;
  final String url;
  final Map<String, String> headers;
  final bool exactHeaders;
  final String? torrentHash;
  final int? torrentFile;
  final List<String> trackers;
  final String? torrentTitle;
  final String? audioLanguage;
  final String? subtitleLanguage;

  /// The finished file, or for an HLS stream or a manga chapter its folder.
  String path;
  final DateTime added;

  /// What else its kind keeps (a manga chapter: `series` (id, title, url, cover, type),
  /// `chapter` (id, name, url, number, title)).
  final Map<String, Object?> meta;

  /// Subtitle files saved beside it (the one on when it was downloaded, or ones added later):
  /// `path`, `lang` ("en"), `language` ("English").
  List<Map<String, String>> subtitles = [];

  /// The TMDB title, season and episode it is, for looking up more subtitles when it plays:
  /// `tmdb`, `tv`, `season`, `episode` (none for a link that was pasted).
  Map<String, Object?>? get subtitleLookup => meta['lookup'] is Map ? Map<String, Object?>.from(meta['lookup'] as Map) : null;

  /// The audiobook it is a chapter of, and which (counted from 0); null for anything else. (By what
  /// was kept with it, not by its kind: a chapter that comes as a stream is saved as one.)
  String? get bookId => meta['book'] is Map ? '${(meta['book'] as Map)['uuid']}' : null;
  int? get bookChapter => (meta['chapter'] is num) ? (meta['chapter'] as num).toInt() : null;

  DownloadState state;

  /// Bytes on disk so far, and the size when it's known (0: not yet).
  int received;
  int total;

  /// An HLS stream's pieces.
  int parts;
  int partsDone;
  String? error;

  /// Where you stopped watching it.
  int positionMs;
  int durationMs;

  /// Bytes a second, while it runs (not saved).
  double speed = 0;

  /// Lightweight items (manga, novels, songs, audiobooks) get their own parallel slots so a batch
  /// of chapters never starves a video download and vice versa.
  bool get isLight => kind == DownloadKind.manga || kind == DownloadKind.novel || kind == DownloadKind.music || kind == DownloadKind.audiobook;

  bool get isFolder => kind == DownloadKind.hls || kind == DownloadKind.manga;

  /// Pages or pieces, not bytes, say how far it is.
  bool get _counted => kind == DownloadKind.hls || kind == DownloadKind.manga;

  /// 0 to 1, or null while there's nothing to measure against.
  double? get progress {
    if (state == DownloadState.done) return 1;
    if (_counted) return parts > 0 ? partsDone / parts : null;
    return total > 0 ? (received / total).clamp(0, 1) : null;
  }

  /// The size it will be: known for a file, guessed from the pieces so far for a stream.
  int get expected {
    if (!_counted) return total;
    return partsDone > 0 && parts > 0 ? (received / partsDone * parts).round() : 0;
  }

  /// Seconds left at this speed, when that can be told.
  int? get secondsLeft {
    final left = expected - received;
    if (state != DownloadState.running || speed < 1024 || left <= 0) return null;
    return (left / speed).round();
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'detail': detail,
    'poster': ?poster,
    'kind': kind.name,
    'url': url,
    'headers': headers,
    'exact': exactHeaders,
    'hash': ?torrentHash,
    'file': ?torrentFile,
    'trackers': trackers,
    'torrentTitle': ?torrentTitle,
    'audio': ?audioLanguage,
    'subs': ?subtitleLanguage,
    'path': path,
    'added': added.toIso8601String(),
    'state': state.name,
    'received': received,
    'total': total,
    'parts': parts,
    'partsDone': partsDone,
    'error': ?error,
    'pos': positionMs,
    'dur': durationMs,
    if (meta.isNotEmpty) 'meta': meta,
    if (subtitles.isNotEmpty) 'subFiles': subtitles,
  };

  static DownloadItem? fromJson(Map<String, dynamic> j) {
    try {
      final kind = DownloadKind.values.byName(j['kind'] as String);
      var state = DownloadState.values.byName(j['state'] as String);
      // nothing runs across a restart: what was running or waiting is yours to carry on
      if (state == DownloadState.running || state == DownloadState.queued) state = DownloadState.paused;
      return DownloadItem._(
        id: j['id'] as String,
        title: j['title'] as String,
        detail: (j['detail'] ?? '') as String,
        poster: j['poster'] as String?,
        kind: kind,
        url: j['url'] as String,
        headers: {for (final e in ((j['headers'] ?? const {}) as Map).entries) '${e.key}': '${e.value}'},
        exactHeaders: j['exact'] == true,
        torrentHash: j['hash'] as String?,
        torrentFile: (j['file'] as num?)?.toInt(),
        trackers: [for (final t in (j['trackers'] ?? const []) as List) '$t'],
        torrentTitle: j['torrentTitle'] as String?,
        audioLanguage: j['audio'] as String?,
        subtitleLanguage: j['subs'] as String?,
        path: j['path'] as String,
        added: DateTime.tryParse('${j['added']}') ?? DateTime.now(),
        state: state,
        received: (j['received'] as num?)?.toInt() ?? 0,
        total: (j['total'] as num?)?.toInt() ?? 0,
        parts: (j['parts'] as num?)?.toInt() ?? 0,
        partsDone: (j['partsDone'] as num?)?.toInt() ?? 0,
        error: j['error'] as String?,
        positionMs: (j['pos'] as num?)?.toInt() ?? 0,
        durationMs: (j['dur'] as num?)?.toInt() ?? 0,
        meta: j['meta'] is Map ? Map<String, Object?>.from(j['meta'] as Map) : const {},
      )..subtitles = [
          for (final f in (j['subFiles'] as List? ?? const []))
            if (f is Map) {for (final e in f.entries) '${e.key}': '${e.value}'},
        ];
    } catch (_) {
      return null;
    }
  }
}

/// Why a download can't be made, in words for the person.
class DownloadRefused implements Exception {
  const DownloadRefused(this.message);
  final String message;
  @override
  String toString() => message;
}

class _Job {
  bool stopped = false;
  HttpClient? client;
  final subs = <StreamSubscription<Object?>>[];
  final done = Completer<void>();

  void finish() {
    if (!done.isCompleted) done.complete();
  }

  void stop() {
    stopped = true;
    try {
      client?.close(force: true);
    } catch (_) {}
    for (final s in [...subs]) {
      unawaited(s.cancel().catchError((Object _) {}));
    }
    subs.clear();
  }
}

/// The downloads and what's being fetched. Listeners hear every change (progress included, a
/// couple of times a second).
class Downloads extends ChangeNotifier {
  Downloads._();
  static final instance = Downloads._();

  /// Hook supplied by `MusicDownloads` to resolve a playable audio stream URL for offline saving.
  static Future<({String url, Map<String, String> headers})?> Function(DownloadItem item)? resolveMusic;

  /// Hook supplied by `NovelDownloads` to fetch offline HTML for a queued novel chapter.
  static Future<String> Function(DownloadItem item)? resolveNovelHtml;

  /// Optional hook to translate novel HTML when `AppSettings.novelDownloadTranslated` is enabled.
  static Future<String> Function(String html)? translateNovelHtml;

  /// Live bandwidth limiter, speed sparkline tracker, and novel anti-ban throttle.
  final rateLimiter = DownloadRateLimiter(kbpsProvider: () => AppSettings.downloadSpeedLimitKbps.value);
  final speedTracker = DownloadSpeedTracker(maxSamples: 30);
  final novelThrottle = NovelThrottle();

  /// Whether network policy currently holds queued downloads back (`noWifi` / `offline`).
  bool get waitingForNetwork => !DownloadNetworkPolicy.instance.allowsStart(wifiOnly: AppSettings.downloadOnlyWifi.value);

  DownloadNetworkStatus get networkStatus => DownloadNetworkPolicy.instance.status;

  double get totalSpeed => _items
      .where((d) => d.state == DownloadState.running)
      .fold<double>(0, (sum, d) => sum + d.speed);

  bool _policyWired = false;
  void _wireNetworkPolicy() {
    if (_policyWired) return;
    _policyWired = true;
    DownloadNetworkPolicy.instance.start();
    DownloadNetworkPolicy.instance.addListener(_onNetworkOrLimitChanged);
    AppSettings.downloadOnlyWifi.addListener(_onNetworkOrLimitChanged);
    AppSettings.downloadHeavySlots.addListener(_pump);
    AppSettings.downloadLightSlots.addListener(_pump);
  }

  void _onNetworkOrLimitChanged() {
    notifyListeners();
    _pump();
  }

  /// Parallel slots configured by settings (clamped to safe bounds).
  int get _atOnceHeavy => AppSettings.downloadHeavySlots.value.clamp(1, 4);
  int get _atOnceLight => AppSettings.downloadLightSlots.value.clamp(1, 8);

  final List<DownloadItem> _items = [];
  final _jobs = <String, _Job>{};
  final _finishing = <String, Future<void>>{};
  Directory? _root;
  File? _index;
  bool _loaded = false;
  Future<void>? _initFuture;
  Timer? _tick;
  DateTime _saved = DateTime.fromMillisecondsSinceEpoch(0);

  /// Newest first.
  List<DownloadItem> get items => List.unmodifiable(_items);

  int get running => _items.where((d) => d.state == DownloadState.running || d.state == DownloadState.queued).length;

  String? _rootFor; // the folder setting [_root] was found for
  bool _pinned = false; // a test's folder

  /// The folder new downloads go in: the one picked in Settings > Playback > Downloads while it
  /// can be written to (a USB drive that was taken out can't), else the usual one. What was
  /// downloaded before stays where it went.
  ///
  /// [ask]: a download is starting, so an older Android may ask for leave to write there.
  Future<Directory> root({bool ask = false}) async {
    final want = AppSettings.downloadFolder.value;
    if (_root != null && (_pinned || _rootFor == want)) return _root!;
    final shared = want.isEmpty ? await DownloadFolder.shared(ask: ask) : null;
    final d = _root = await _findRoot(want, shared);
    // (a picked folder out of reach, a drive taken out, is looked for again next time; so is a
    // phone's Download folder until it may be written to)
    final settled = want.isEmpty ? !DownloadFolder.drives || PlatformDetector.isTV() || d.path == shared : d.path == want;
    _rootFor = settled ? want : null;
    return d;
  }

  /// Whether the folder picked in Settings can be written to now ('' the usual one: yes).
  static Future<bool> reachable(String folder) async => folder.isEmpty || await _writable(Directory(folder)) != null;

  static Future<Directory?> _writable(Directory d) async {
    try {
      await d.create(recursive: true);
      final probe = File('${d.path}${Platform.pathSeparator}vyse-write-test.tmp');
      await probe.writeAsString('ok');
      await probe.delete();
      return d;
    } catch (_) {
      return null;
    }
  }

  static Future<Directory> _findRoot(String chosen, String? shared) async {
    for (final folder in [chosen, ?shared]) {
      if (folder.isEmpty) continue;
      final d = await _writable(Directory(folder));
      if (d != null) return d;
    }
    Future<Directory?> make(Future<Directory?> Function() base, {String? sub}) async {
      try {
        final b = await base();
        if (b == null) return null;
        final d = Directory(sub == null ? b.path : '${b.path}${Platform.pathSeparator}$sub');
        await d.create(recursive: true);
        // can it be written to? (a sandboxed Mac without the entitlement can't)
        final probe = File('${d.path}${Platform.pathSeparator}vyse-write-test.tmp');
        await probe.writeAsString('ok');
        await probe.delete();
        return d;
      } catch (_) {
        return null;
      }
    }

    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      final d = await make(getDownloadsDirectory, sub: 'VyseTV');
      if (d != null) return d;
    }
    if (Platform.isAndroid) {
      // Upstream #21/#20: reuse whichever of Download/Downloads already exists inside external files
      // before creating a new directory, so relaunches never split downloads across both names.
      try {
        final base = await getExternalStorageDirectory();
        if (base != null) {
          for (final name in const ['Downloads', 'Download']) {
            final existing = Directory('${base.path}${Platform.pathSeparator}$name');
            if (await existing.exists()) {
              final ok = await _writable(existing);
              if (ok != null) return ok;
            }
          }
        }
      } catch (_) {}
      final d = await make(getExternalStorageDirectory, sub: 'Downloads');
      if (d != null) return d;
    }
    return await make(getApplicationDocumentsDirectory, sub: 'Downloads') ?? await make(getApplicationSupportDirectory, sub: 'Downloads') ?? Directory.systemTemp;
  }

  /// For tests: everything is kept in [dir], and nothing is asked of the system.
  @visibleForTesting
  void useFolder(Directory dir) {
    _root = dir;
    _pinned = true;
    _index = File('${dir.path}${Platform.pathSeparator}downloads.json');
    _loaded = true;
    _initFuture = Future<void>.value();
  }

  /// For tests: these are what there is, and nothing of them is looked for or fetched.
  @visibleForTesting
  void debugSet(List<DownloadItem> items) {
    _loaded = true;
    _initFuture = Future<void>.value();
    _items
      ..clear()
      ..addAll(items);
    notifyListeners();
  }

  /// Reads the saved list. Safe to call more than once concurrently.
  Future<void> initialize() {
    if (_loaded) return Future<void>.value();
    return _initFuture ??= _doInitialize();
  }

  Future<void> _doInitialize() async {
    try {
      final dir = await getApplicationSupportDirectory();
      _index = File('${dir.path}${Platform.pathSeparator}downloads.json');
    } catch (_) {}
    await _read();
  }

  /// For tests: the app closed and opened again.
  @visibleForTesting
  Future<void> debugRestart() async {
    _items.clear();
    _away.clear();
    await _read();
  }

  /// For tests: the list written now.
  @visibleForTesting
  Future<void> debugSaveNow() => _save(force: true);

  /// Finished ones whose folder can't be reached now (a USB drive taken out): not shown, and
  /// kept in the saved list for when it is back.
  final _away = <DownloadItem>[];

  /// The file that says [d] is whole: an HLS stream's playlist, a chapter's list of pages.
  static File _proof(DownloadItem d) => switch (d.kind) {
    DownloadKind.hls => File('${d.path}${Platform.pathSeparator}index.m3u8'),
    DownloadKind.manga => File('${d.path}${Platform.pathSeparator}pages.json'),
    _ => File(d.path),
  };

  Future<void> _read() async {
    try {
      if (await _index!.exists()) {
        final list = json.decode(await _index!.readAsString()) as List;
        for (final j in list) {
          final d = DownloadItem.fromJson((j as Map).cast<String, dynamic>());
          if (d != null) _items.add(d);
        }
      }
    } catch (_) {}
    if (Platform.isIOS) {
      try {
        final now = (await getApplicationDocumentsDirectory()).path;
        for (final d in _items) {
          d.path = inHomeNow(d.path, now);
          d.subtitles = [for (final s in d.subtitles) {...s, 'path': inHomeNow(s['path'] ?? '', now)}];
        }
      } catch (_) {}
    }
    // a finished one whose file was deleted outside the app is no longer there to play.
    // On Android, also check the alternate Download/Downloads folder name (upstream #21/#20).
    var healedPaths = false;
    for (final d in _items.where((d) => d.state == DownloadState.done).toList()) {
      Future<bool> checkExists(String path) => switch (d.kind) {
        DownloadKind.hls => File('$path${Platform.pathSeparator}index.m3u8').exists(),
        DownloadKind.manga => () async {
          if (await File('$path${Platform.pathSeparator}pages.json').exists()) return true;
          return Directory(path).exists();
        }(),
        _ => File(path).exists(),
      };
      var there = await checkExists(d.path);
      if (!there) {
        final alt = alternateDownloadFolderPath(d.path);
        if (alt != null && await checkExists(alt)) {
          d.path = alt;
          there = true;
          healedPaths = true;
        }
      }
      if (!there && await _proof(d).exists()) {
        there = true;
      }
      if (!there) {
        _items.remove(d);
        if (!await File(d.path).parent.exists()) _away.add(d);
      }
    }
    if (healedPaths) unawaited(_save(force: true));
    // Reset stale byte counts if an incomplete .part file disappeared outside the app.
    for (final d in _items) {
      if (d.state != DownloadState.done && !d.isFolder && !await File('${d.path}.part').exists()) {
        d.received = 0;
      }
    }
    _loaded = true;
    _wireNetworkPolicy();
    WatchNext.syncAllDownloads(_items);
    notifyListeners();
    try {
      await _findChapters();
    } catch (_) {}
  }

  /// An iPhone gives the app's folder a new name at every update, so a path saved before one
  /// leads nowhere after it: [path] in the folder as it is [now] (".../Documents").
  @visibleForTesting
  static String inHomeNow(String path, String now) {
    final m = RegExp(r'^.*/Containers/Data/Application/[^/]+/Documents(?=/)').firstMatch(path);
    return m == null ? path : '$now${path.substring(m.end)}';
  }

  static const _foundChapter = 'saved:';

  /// Manga chapters that are on the device but not in the list. Until 1.2.0 every start dropped
  /// them from it (it looked for a stream's playlist in them) and left their pages where they
  /// were. One saved since has its own record beside its pages; an older one is listed by its
  /// folders' names, the series' and the chapter's.
  Future<void> _findChapters() async {
    final sep = Platform.pathSeparator;
    final known = {for (final d in [..._items, ..._away]) d.path};
    final found = <DownloadItem>[];
    for (final place in await _places()) {
      final manga = Directory('${place.path}${sep}Manga');
      if (!await manga.exists()) continue;
      await for (final series in manga.list(followLinks: false)) {
        if (series is! Directory) continue;
        await for (final dir in series.list(followLinks: false)) {
          if (dir is! Directory || known.contains(dir.path)) continue;
          final proof = File('${dir.path}${sep}pages.json');
          if (!await proof.exists()) continue;
          final record = File('${dir.path}$sep$_record');
          if (await record.exists()) {
            try {
              final j = (json.decode(await record.readAsString()) as Map).cast<String, dynamic>();
              final d = DownloadItem.fromJson({...j, 'path': dir.path, 'state': DownloadState.done.name});
              if (d != null && !_items.any((x) => x.url == d.url)) found.add(d);
              continue;
            } catch (_) {}
          }
          final pages = (() {
            try {
              return json.decode(proof.readAsStringSync());
            } catch (_) {
              return null;
            }
          })();
          if (pages is! List || pages.isEmpty) continue;
          final title = series.path.split(sep).last, chapter = dir.path.split(sep).last;
          var size = 0;
          await for (final f in dir.list(followLinks: false)) {
            if (f is File) size += await f.length();
          }
          found.add(DownloadItem._(
            id: '$_foundChapter${dir.path.hashCode.toUnsigned(32)}',
            title: title,
            detail: chapter,
            poster: null,
            kind: DownloadKind.manga,
            url: '$_foundChapter${dir.path}',
            headers: const {},
            exactHeaders: false,
            torrentHash: null,
            torrentFile: null,
            trackers: const [],
            torrentTitle: null,
            audioLanguage: null,
            subtitleLanguage: null,
            path: dir.path,
            added: (await proof.stat()).modified,
            state: DownloadState.done,
            received: size,
            total: size,
            parts: pages.length,
            partsDone: pages.length,
            meta: {
              'series': {'id': '$_foundChapter${series.path}', 'title': title, 'url': ''},
              'chapter': {
                'id': '$_foundChapter${dir.path}',
                'name': chapter,
                'url': '',
                'number': ?double.tryParse(RegExp(r'\d+(\.\d+)?').firstMatch(chapter)?[0] ?? ''),
              },
            },
          ));
        }
      }
    }
    if (found.isEmpty) return;
    _items
      ..addAll(found)
      ..sort((a, b) => b.added.compareTo(a.added));
    _changed(save: true);
  }

  static const _record = 'chapter.json';

  /// Where downloads may be: the folder in use, any Download/Downloads spelling variant, and the app's own one from before.
  Future<List<Directory>> _places() async {
    final current = await root();
    final out = [current];
    if (Platform.isAndroid) {
      final alt = alternateDownloadFolderPath(current.path);
      if (alt != null) out.add(Directory(alt));
      if (!_pinned) {
        try {
          final own = await getExternalStorageDirectory();
          if (own != null) {
            final ownDir = '${own.path}${Platform.pathSeparator}Downloads';
            out.add(Directory(ownDir));
            final ownAlt = alternateDownloadFolderPath(ownDir);
            if (ownAlt != null) out.add(Directory(ownAlt));
          }
        } catch (_) {}
      }
    }
    final seen = <String>{};
    return [for (final d in out) if (seen.add(d.path)) d];
  }

  bool _saving = false;
  bool _saveAgain = false;

  Future<void> _save({bool force = false}) async {
    final now = DateTime.now();
    if (!force && now.difference(_saved) < const Duration(seconds: 5)) return;
    _saved = now;
    if (_saving) {
      if (force) _saveAgain = true;
      return;
    }
    _saving = true;
    try {
      do {
        _saveAgain = false;
        final f = _index;
        if (f == null) return;
        try {
          final encoded = json.encode([for (final d in [..._items, ..._away]) d.toJson()]);
          final tmp = File('${f.path}.tmp');
          await tmp.writeAsString(encoded, flush: true);
          try {
            await tmp.rename(f.path);
          } catch (_) {
            // Windows / locked target fallback: write directly to the index file and drop the temp file.
            await f.writeAsString(encoded, flush: true);
            await tmp.delete().catchError((Object _) => tmp);
          }
        } catch (_) {}
      } while (_saveAgain);
    } finally {
      _saving = false;
    }
  }

  void _changed({bool save = false}) {
    notifyListeners();
    if (save) unawaited(_save(force: true));
  }

  // ── starting, pausing, removing ──

  /// Queues a download and starts it when there's room. Throws [DownloadRefused] with the
  /// reason when it can't be downloaded.
  Future<DownloadItem> add(DownloadRequest r) async {
    await initialize();
    final uri = Uri.tryParse(r.url.split('#').first);
    if (r.kind == DownloadKind.manga) return _addChapter(r);
    if (r.kind == DownloadKind.novel) return _addNovelChapter(r);
    if (r.kind == DownloadKind.music) return _addMusic(r);
    if (r.kind == DownloadKind.audiobook) return _addBookChapter(r);
    if (r.kind != DownloadKind.torrent && (uri == null || (uri.scheme != 'http' && uri.scheme != 'https'))) {
      throw DownloadRefused(tr("This source can't be downloaded. Pick another one from Sources and try again."));
    }
    if (r.kind == DownloadKind.file && RegExp(r'\.mpd($|\?)', caseSensitive: false).hasMatch(r.url)) {
      throw DownloadRefused(tr("This source can't be downloaded. Pick another one from Sources and try again."));
    }
    if (r.kind == DownloadKind.torrent && (r.torrentHash == null || r.torrentFile == null)) {
      throw DownloadRefused(tr("This torrent can't be downloaded from here."));
    }
    final same = _items.where((d) => d.title == r.title && d.detail == r.detail && d.state != DownloadState.failed).firstOrNull;
    if (same != null) {
      throw DownloadRefused(same.state == DownloadState.done ? tr("It's already in Downloads.") : tr("It's already downloading."));
    }
    final dir = await root(ask: true);
    final name = _safeName([r.title, if (r.detail.isNotEmpty) r.detail.split(' · ').first].join(' '));
    final String path;
    if (r.kind == DownloadKind.hls) {
      path = await _free(dir, name, null);
    } else {
      final ext = (r.extension ?? RegExp(r'\.([A-Za-z0-9]{2,4})$').firstMatch(uri?.path ?? '')?[1] ?? 'mp4').toLowerCase();
      path = await _free(dir, name, const {'mp4', 'mkv', 'webm', 'avi', 'mov', 'm4v', 'ts', 'wmv', 'flv', 'mp3', 'm4a', 'flac'}.contains(ext) ? ext : 'mp4');
    }
    final d = DownloadItem._(
      id: '${DateTime.now().microsecondsSinceEpoch}',
      title: r.title,
      detail: r.detail,
      poster: r.poster,
      kind: r.kind,
      url: r.url,
      headers: r.headers,
      exactHeaders: r.exactHeaders,
      torrentHash: r.torrentHash?.toLowerCase(),
      torrentFile: r.torrentFile,
      trackers: r.trackers,
      torrentTitle: r.torrentTitle,
      audioLanguage: r.audioLanguage,
      subtitleLanguage: r.subtitleLanguage,
      path: path,
      added: DateTime.now(),
      meta: r.meta,
    );
    _items.insert(0, d);
    _changed(save: true);
    _pump();
    return d;
  }

  /// A manga chapter, in Manga/(series)/(chapter) (one already here or coming is left as it is).
  Future<DownloadItem> _addChapter(DownloadRequest r) async {
    final same = _items.where((d) => d.kind == DownloadKind.manga && d.url == r.url).firstOrNull;
    if (same != null) {
      if (same.state == DownloadState.failed || same.state == DownloadState.paused) resume(same);
      return same;
    }
    final series = r.meta['series'] is Map ? r.meta['series'] as Map : const {};
    final dir = Directory('${(await root(ask: true)).path}${Platform.pathSeparator}Manga${Platform.pathSeparator}${_safeName('${series['title'] ?? r.title}')}');
    final name = _safeName(r.detail.isEmpty ? r.title : r.detail.split(' · ').first);
    // one found on the device without its record is this chapter: it gets one, and its pages stay
    final found = _items.where((d) => d.url.startsWith(_foundChapter) && d.path == '${dir.path}${Platform.pathSeparator}$name').firstOrNull;
    if (found != null) {
      final d = DownloadItem.fromJson({...found.toJson(), 'url': r.url, 'detail': r.detail, 'poster': r.poster, 'meta': r.meta})!;
      _items[_items.indexOf(found)] = d;
      await _writeRecord(d);
      _changed(save: true);
      return d;
    }
    final d = DownloadItem._(
      id: '${DateTime.now().microsecondsSinceEpoch}${_items.length}',
      title: r.title,
      detail: r.detail,
      poster: r.poster,
      kind: DownloadKind.manga,
      url: r.url,
      headers: const {},
      exactHeaders: false,
      torrentHash: null,
      torrentFile: null,
      trackers: const [],
      torrentTitle: null,
      audioLanguage: null,
      subtitleLanguage: null,
      path: await _free(dir, name, null),
      added: DateTime.now(),
      meta: r.meta,
    );
    _items.insert(0, d);
    _changed(save: true);
    _pump();
    return d;
  }

  /// A novel chapter saved as clean HTML under Novels/(series)/(0001 - chapter).html.
  Future<DownloadItem> _addNovelChapter(DownloadRequest r) async {
    final same = _items.where((d) => d.kind == DownloadKind.novel && d.url == r.url).firstOrNull;
    if (same != null) {
      if (same.state == DownloadState.failed || same.state == DownloadState.paused) resume(same);
      return same;
    }
    final novel = r.meta['novel'] is Map ? r.meta['novel'] as Map : const {};
    final sep = Platform.pathSeparator;
    final dir = Directory('${(await root()).path}${sep}Novels$sep${_safeName('${novel['title'] ?? r.title}')}');
    final idx = (r.meta['index'] as num?)?.toInt();
    final stem = idx != null ? '${'${idx + 1}'.padLeft(4, '0')} - ${r.detail.isEmpty ? r.title : r.detail}' : (r.detail.isEmpty ? r.title : r.detail);
    final ext = AppSettings.novelDownloadFormat.value == 'txt'
        ? 'txt'
        : AppSettings.novelDownloadFormat.value == 'md'
        ? 'md'
        : 'html';
    final d = DownloadItem._(
      id: '${DateTime.now().microsecondsSinceEpoch}${_items.length}',
      title: r.title,
      detail: r.detail,
      poster: r.poster,
      kind: DownloadKind.novel,
      url: r.url,
      headers: const {},
      exactHeaders: false,
      torrentHash: null,
      torrentFile: null,
      trackers: const [],
      torrentTitle: null,
      audioLanguage: null,
      subtitleLanguage: null,
      path: await _free(dir, _safeName(stem), ext),
      added: DateTime.now(),
      meta: r.meta,
    );
    _items.insert(0, d);
    _changed(save: true);
    _pump();
    return d;
  }

  /// A music track stored in Music/(title · artist).(ext); deduplicated by track id in [r.url].
  Future<DownloadItem> _addMusic(DownloadRequest r) async {
    final same = _items.where((d) => d.kind == DownloadKind.music && d.url == r.url).firstOrNull;
    if (same != null) {
      if (same.state == DownloadState.failed || same.state == DownloadState.paused) resume(same);
      return same;
    }
    final dir = Directory('${(await root(ask: true)).path}${Platform.pathSeparator}Music');
    final name = _safeName([r.title, if (r.detail.isNotEmpty) r.detail].join(' - '));
    final ext = const {'m4a', 'webm', 'mp3', 'opus', 'aac', 'flac', 'mp4'}.contains((r.extension ?? '').toLowerCase())
        ? r.extension!.toLowerCase()
        : 'm4a';
    final d = DownloadItem._(
      id: '${DateTime.now().microsecondsSinceEpoch}${_items.length}',
      title: r.title,
      detail: r.detail,
      poster: r.poster,
      kind: DownloadKind.music,
      url: r.url,
      headers: r.headers,
      exactHeaders: false,
      torrentHash: null,
      torrentFile: null,
      trackers: const [],
      torrentTitle: null,
      audioLanguage: null,
      subtitleLanguage: null,
      path: await _free(dir, name, ext),
      added: DateTime.now(),
      meta: r.meta,
    );
    _items.insert(0, d);
    _changed(save: true);
    _pump();
    return d;
  }

  DownloadItem? _book(String? id, int? chapter) => id == null ? null : _items.where((d) => d.bookChapter == chapter && d.bookId == id).firstOrNull;

  /// Chapter [chapter] of audiobook [id] on this device, when it is all here.
  DownloadItem? savedBookChapter(String id, int chapter) => switch (_book(id, chapter)) {
    final d? when d.state == DownloadState.done => d,
    _ => null,
  };

  /// An audiobook's chapter, in Audiobooks/(book)/(01 - chapter).(ext).
  Future<DownloadItem> _addBookChapter(DownloadRequest r) async {
    final id = '${(r.meta['book'] as Map)['uuid']}', n = (r.meta['chapter'] as num).toInt();
    final same = _book(id, n);
    if (same != null) {
      if (same.state == DownloadState.failed || same.state == DownloadState.paused) resume(same);
      return same;
    }
    final sep = Platform.pathSeparator;
    // (a book goes on in the folder it has)
    final before = _items.where((d) => d.bookId == id).firstOrNull;
    final dir = before != null ? File(before.path).parent : Directory('${(await root(ask: true)).path}${sep}Audiobooks$sep${_safeName(r.title)}');
    final many = '${(r.meta['chapters'] as num?)?.toInt() ?? 0}'.length;
    final ext = RegExp(r'\.([A-Za-z0-9]{2,4})$').firstMatch(Uri.tryParse(r.url)?.path ?? '')?[1]?.toLowerCase();
    final d = DownloadItem._(
      id: '${DateTime.now().microsecondsSinceEpoch}${_items.length}',
      title: r.title,
      detail: r.detail,
      poster: r.poster,
      kind: DownloadKind.audiobook,
      url: r.url,
      headers: r.headers,
      exactHeaders: false,
      torrentHash: null,
      torrentFile: null,
      trackers: const [],
      torrentTitle: null,
      audioLanguage: null,
      subtitleLanguage: null,
      // (numbered, so any player puts them in order)
      path: await _free(dir, '${'${n + 1}'.padLeft(many < 2 ? 2 : many, '0')} - ${_safeName(r.detail)}', const {'mp3', 'm4a', 'm4b', 'aac', 'ogg', 'opus', 'flac', 'wav', 'mp4'}.contains(ext) ? ext : 'mp3'),
      added: DateTime.now(),
      meta: r.meta,
    );
    _items.insert(0, d);
    _changed(save: true);
    _pump();
    return d;
  }

  /// Many chapters, novel chapters, or music tracks at once: each one not here yet joins the queue.
  Future<int> addAll(List<DownloadRequest> requests) async {
    await initialize();
    var added = 0;
    for (final r in requests) {
      if (r.kind == DownloadKind.music) {
        if (_items.any((d) => d.kind == DownloadKind.music && d.url == r.url && d.state != DownloadState.failed)) continue;
        await _addMusic(r);
        added++;
        continue;
      }
      if (r.kind == DownloadKind.novel) {
        if (_items.any((d) => d.kind == DownloadKind.novel && d.url == r.url && d.state != DownloadState.failed)) continue;
        await _addNovelChapter(r);
        added++;
        continue;
      }
      if (r.kind == DownloadKind.audiobook) {
        final there = _book('${(r.meta['book'] as Map)['uuid']}', (r.meta['chapter'] as num).toInt());
        await _addBookChapter(r);
        if (there == null) added++;
        continue;
      }
      if (_items.any((d) => d.kind == DownloadKind.manga && d.url == r.url && d.state != DownloadState.failed)) continue;
      await _addChapter(r);
      added++;
    }
    return added;
  }

  /// Finished download of novel chapter [chapterKey], if present on disk.
  DownloadItem? savedNovelChapter(String chapterKey) =>
      _items.where((d) => d.kind == DownloadKind.novel && d.url == chapterKey && d.state == DownloadState.done).firstOrNull;

  /// Saved offline HTML of novel chapter [chapterKey], or null if missing.
  Future<String?> novelChapterHtml(String chapterKey) async {
    await initialize();
    final d = savedNovelChapter(chapterKey);
    if (d == null) return null;
    try {
      final f = File(d.path);
      if (!await f.exists()) return null;
      final text = await f.readAsString();
      return text.trim().isEmpty ? null : text;
    } catch (_) {
      return null;
    }
  }

  /// Re-queues all failed downloads (Tadami-style retry failed). Returns how many were queued.
  int retryFailed() {
    var count = 0;
    for (final d in _items.reversed) {
      if (d.state == DownloadState.failed) {
        d
          ..state = DownloadState.queued
          ..error = null;
        count++;
      }
    }
    if (count > 0) {
      _changed(save: true);
      _pump();
    }
    return count;
  }

  /// Finished download of music track [trackId], if present on disk.
  DownloadItem? savedMusic(String trackId) =>
      _items.where((d) => d.kind == DownloadKind.music && d.url == trackId && d.state == DownloadState.done).firstOrNull;

  /// The finished download of manga chapter [chapterId], if there is one.
  DownloadItem? savedChapter(String chapterId) =>
      _items.where((d) => d.kind == DownloadKind.manga && d.url == chapterId && d.state == DownloadState.done).firstOrNull;

  /// The pages on this device of manga chapter [chapterId], in order, or null when it isn't here.
  Future<List<String>?> chapterPages(String chapterId) async {
    await initialize();
    final d = savedChapter(chapterId);
    if (d == null) return null;
    try {
      final list = json.decode(await File('${d.path}${Platform.pathSeparator}pages.json').readAsString()) as List;
      final pages = [for (final n in list) '${d.path}${Platform.pathSeparator}$n'];
      return pages.isEmpty ? null : pages;
    } catch (_) {
      return null;
    }
  }

  static String _safeName(String s) {
    var n = s.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    n = n.replaceAll(RegExp(r'[. ]+$'), '');
    if (n.length > 90) n = n.substring(0, 90).trim();
    return n.isEmpty ? 'Download' : n;
  }

  /// A name in [dir] nothing else has: "Name.mkv", "Name (2).mkv"… ([ext] null: a folder).
  Future<String> _free(Directory dir, String name, String? ext) async {
    for (var i = 1; ; i++) {
      final base = i == 1 ? name : '$name ($i)';
      final p = '${dir.path}${Platform.pathSeparator}$base${ext == null ? '' : '.$ext'}';
      final taken = _items.any((d) => d.path == p) || await FileSystemEntity.type(p) != FileSystemEntityType.notFound || (ext != null && await File('$p.part').exists());
      if (!taken && (ext == null || i > 50 || await _canMake(p))) return p;
    }
  }

  /// Whether a file can be made at [p]. In a phone's Download folder one left by an earlier
  /// install of VyseTV is not ours any more: it can't be seen, and can't be written over.
  static Future<bool> _canMake(String p) async {
    if (!Platform.isAndroid) return true;
    try {
      final f = File(p);
      await f.parent.create(recursive: true);
      await f.create(exclusive: true);
      await f.delete();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Keeps a folder of pieces or pages out of the phone's gallery.
  static Future<void> _noGallery(Directory d) async {
    if (!Platform.isAndroid) return;
    try {
      await File('${d.path}${Platform.pathSeparator}.nomedia').create();
    } catch (_) {}
  }

  void pause(DownloadItem d) {
    if (d.state != DownloadState.running && d.state != DownloadState.queued) return;
    final prev = _jobs.remove(d.id);
    if (prev != null) {
      _finishing[d.id] = prev.done.future;
      prev.stop();
    }
    d
      ..state = DownloadState.paused
      ..speed = 0;
    _release(d);
    _changed(save: true);
    _pump();
  }

  void resume(DownloadItem d) {
    if (d.state != DownloadState.paused && d.state != DownloadState.failed) return;
    d
      ..state = DownloadState.queued
      ..error = null;
    _changed(save: true);
    _pump();
  }

  /// Takes it off the list and deletes what was fetched.
  /// Saves [content] (SubRip, WebVTT or ASS) as a subtitle of [d], beside it: "Film 2020.en.srt"
  /// by a file, "subtitle.en.srt" in a stream's folder. One in the same language is replaced.
  Future<void> saveSubtitle(DownloadItem d, String content, {required String lang, required String language}) async {
    if (d.kind == DownloadKind.manga || d.kind == DownloadKind.novel || content.trim().isEmpty) return;
    final ext = content.trimLeft().startsWith('WEBVTT') ? 'vtt' : (content.contains('[Script Info]') ? 'ass' : 'srt');
    final code = lang.split('-').first.toLowerCase().replaceAll(RegExp('[^a-z]'), '');
    final tag = code.isEmpty ? 'sub' : code;
    final sep = Platform.pathSeparator;
    final String path;
    if (d.isFolder) {
      await Directory(d.path).create(recursive: true);
      path = '${d.path}${sep}subtitle.$tag.$ext';
    } else {
      final dot = d.path.lastIndexOf('.');
      final base = dot > d.path.lastIndexOf(sep) ? d.path.substring(0, dot) : d.path;
      path = '$base.$tag.$ext';
    }
    try {
      await File(path).writeAsString(content);
    } catch (_) {
      return;
    }
    for (final s in d.subtitles) {
      if (s['lang'] == tag && s['path'] != null && s['path'] != path) {
        try {
          final stale = File(s['path']!);
          if (await stale.exists()) await stale.delete();
        } catch (_) {}
      }
    }
    d.subtitles = [
      for (final s in d.subtitles)
        if (s['lang'] != tag && s['path'] != path) s,
      {'path': path, 'lang': tag, 'language': language},
    ];
    _changed(save: true);
  }

  Future<void> remove(DownloadItem d) async {
    final prev = _jobs.remove(d.id);
    final waitFor = prev?.done.future ?? _finishing[d.id];
    prev?.stop();
    _items.remove(d);
    WatchNext.removeDownload(d.id);
    _release(d);
    _changed(save: true);
    _pump();
    if (waitFor != null) {
      await waitFor.timeout(const Duration(seconds: 3), onTimeout: () {});
    } else {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    try {
      if (d.isFolder) {
        final dir = Directory(d.path);
        if (await dir.exists()) await dir.delete(recursive: true);
      } else {
        for (final p in [d.path, '${d.path}.part', for (final s in d.subtitles) ?s['path']]) {
          final f = File(p);
          if (await f.exists()) await f.delete();
        }
      }
    } catch (_) {}
  }

  /// Where you stopped watching a finished one.
  void remember(DownloadItem d, Duration position, Duration duration) {
    d
      ..positionMs = position.inMilliseconds
      ..durationMs = duration.inMilliseconds;
    WatchNext.syncDownload(d);
    unawaited(_save());
  }

  void _release(DownloadItem d) {
    final h = d.torrentHash;
    if (h != null && !_items.any((o) => !identical(o, d) && o.torrentHash == h && o.state == DownloadState.running)) {
      unawaited(Torrents.downloadDone(h));
    }
  }

  void _pump() {
    _wireNetworkPolicy();
    if (!_pinned && waitingForNetwork) {
      if (_jobs.isEmpty) {
        _tick?.cancel();
        _tick = null;
        unawaited(DownloadNotifier.instance.clearProgress());
      }
      return;
    }
    var heavyRunning = 0, lightRunning = 0;
    for (final id in _jobs.keys) {
      final item = _items.where((d) => d.id == id).firstOrNull;
      if (item != null && item.isLight) {
        lightRunning++;
      } else {
        heavyRunning++;
      }
    }
    var heavyRoom = _atOnceHeavy - heavyRunning;
    var lightRoom = _atOnceLight - lightRunning;
    // oldest first among the ones waiting; heavy and light pools run independently
    for (final d in _items.reversed.where((d) => d.state == DownloadState.queued).toList()) {
      if (heavyRoom <= 0 && lightRoom <= 0) break;
      if (d.isLight) {
        if (lightRoom <= 0) continue;
        lightRoom--;
      } else {
        if (heavyRoom <= 0) continue;
        heavyRoom--;
      }
      unawaited(_start(d));
    }
    if (_jobs.isEmpty) {
      _tick?.cancel();
      _tick = null;
      unawaited(DownloadNotifier.instance.clearProgress());
    } else {
      _tick ??= Timer.periodic(const Duration(milliseconds: 600), (_) => _measure());
    }
  }

  final _last = <String, int>{};

  void _measure() {
    var aggregate = 0.0;
    var active = 0;
    var pctSum = 0.0;
    String activeTitle = tr('Downloads');
    for (final d in _items.where((d) => d.state == DownloadState.running)) {
      final before = _last[d.id] ?? d.received;
      final now = (d.received - before) / .6;
      d.speed = d.speed == 0 ? now : d.speed * .7 + now * .3; // smoothed
      _last[d.id] = d.received;
      aggregate += d.speed;
      active++;
      pctSum += d.progress ?? 0;
      activeTitle = d.title;
    }
    speedTracker.record(aggregate);
    if (active > 0 && !_pinned) {
      unawaited(DownloadNotifier.instance.showProgress(
        enabled: AppSettings.downloadNotifications.value,
        activeCount: active,
        percent: (pctSum / active * 100).round(),
        title: activeTitle,
      ));
    }
    notifyListeners();
    unawaited(_save());
  }

  Future<void> _start(DownloadItem d) async {
    final prev = _finishing[d.id];
    if (prev != null) {
      await prev.timeout(const Duration(seconds: 3), onTimeout: () {});
      if (d.state != DownloadState.queued) return;
    }
    final job = _Job();
    _jobs[d.id] = job;
    d
      ..state = DownloadState.running
      ..error = null
      ..speed = 0;
    _last[d.id] = d.received;
    _changed(save: true);
    try {
      for (var attempt = 1; ; attempt++) {
        try {
          if (d.kind == DownloadKind.hls) {
            await _hls(d, job);
          } else if (d.kind == DownloadKind.manga) {
            await _chapter(d, job);
          } else if (d.kind == DownloadKind.novel) {
            await _novel(d, job);
          } else if (d.kind == DownloadKind.music) {
            await _music(d, job);
          } else {
            await _file(d, job);
          }
          break;
        } on DownloadRefused {
          rethrow;
        } catch (e) {
          // a dropped connection carries on from where it stopped, a few times
          if (job.stopped || attempt >= 5) rethrow;
          await Future<void>.delayed(Duration(seconds: 2 * attempt));
          if (job.stopped) rethrow;
        }
      }
      if (job.stopped) return;
      // Release the queue slot before optional sidecar subtitle fetch so slow providers don't block other downloads.
      if (identical(_jobs[d.id], job)) _jobs.remove(d.id);
      _pump();
      await _maybeSaveSidecarSubtitle(d, job);
      if (job.stopped) return;
      d
        ..state = DownloadState.done
        ..speed = 0;
      if (!_pinned) {
        unawaited(DownloadNotifier.instance.showComplete(
          enabled: AppSettings.downloadNotifications.value,
          title: d.detail.isEmpty ? d.title : '${d.title} · ${d.detail}',
          failed: false,
        ));
      }
    } catch (e) {
      if (job.stopped) return; // paused or removed: already dealt with
      d
        ..state = DownloadState.failed
        ..speed = 0
        ..error = _reason(e);
      if (!_pinned) {
        unawaited(DownloadNotifier.instance.showComplete(
          enabled: AppSettings.downloadNotifications.value,
          title: d.detail.isEmpty ? d.title : '${d.title} · ${d.detail}',
          failed: true,
        ));
      }
    } finally {
      if (identical(_jobs[d.id], job)) _jobs.remove(d.id);
      job.finish();
      _finishing.remove(d.id);
      _last.remove(d.id);
      if (!job.stopped) {
        _release(d);
        _changed(save: true);
        _pump();
      }
    }
  }

  static Future<List<SubtitleTrack>> Function(int tmdbId, {required bool tv, int? season, int? episode})?
      subtitleLookupHook;

  static Future<String> Function(SubtitleTrack track)? subtitleContentHook;

  Future<void> _maybeSaveSidecarSubtitle(DownloadItem d, _Job job) async {
    if (d.kind == DownloadKind.manga || d.kind == DownloadKind.novel || d.kind == DownloadKind.music) return;
    if (d.subtitles.isNotEmpty) return;
    final rawWant = (d.subtitleLanguage ?? '').trim();
    final lowerWant = rawWant.toLowerCase();
    if (lowerWant == 'off' || lowerWant == 'none') return;
    final hasExplicit = rawWant.isNotEmpty;
    if (!hasExplicit && !AppSettings.subtitlesEnabled) return;
    final wantCode = hasExplicit ? (exactLanguage(rawWant) ?? lowerWant) : preferredLang();

    // 1. Prefer subtitles shipped directly with the downloaded stream (anime/addon/scraper links).
    final rawStreamSubs = d.meta['streamSubs'];
    if (rawStreamSubs is List && rawStreamSubs.isNotEmpty) {
      final streamTracks = <SubtitleTrack>[];
      for (final e in rawStreamSubs) {
        if (e is! Map) continue;
        final url = '${e['url'] ?? ''}'.trim();
        if (!url.startsWith('http')) continue;
        streamTracks.add(SubtitleTrack(
          id: '${e['id'] ?? url}',
          provider: '${e['provider'] ?? 'Stream'}',
          lang: '${e['lang'] ?? 'en'}',
          language: '${e['language'] ?? 'English'}',
          release: '${e['release'] ?? ''}',
          url: url,
          format: '${e['format'] ?? 'vtt'}',
          headers: e['headers'] is Map
              ? {for (final h in (e['headers'] as Map).entries) '${h.key}': '${h.value}'}
              : const {},
        ));
      }
      final preferred = inLanguage(streamTracks, wantCode);
      final pick = preferred.firstOrNull ?? streamTracks.firstOrNull;
      if (pick != null) {
        try {
          final content = await (subtitleContentHook ?? fetchSubtitleContent)(pick)
              .timeout(const Duration(seconds: 6), onTimeout: () => '');
          if (!job.stopped && content.trim().isNotEmpty && d.subtitles.isEmpty) {
            await saveSubtitle(d, content, lang: pick.lang, language: pick.language);
            return;
          }
        } catch (_) {}
      }
    }

    // 2. Fallback: look up matching subtitle by TMDB id.
    final lk = d.subtitleLookup;
    if (lk == null) return;
    final tmdbId = (lk['tmdb'] as num?)?.toInt();
    if (tmdbId == null) return;
    try {
      final pool = await (subtitleLookupHook ?? fetchSubtitlesFor)(
        tmdbId,
        tv: lk['tv'] == true,
        season: (lk['season'] as num?)?.toInt(),
        episode: (lk['episode'] as num?)?.toInt(),
      ).timeout(const Duration(seconds: 4), onTimeout: () => const []);
      if (job.stopped || pool.isEmpty || d.subtitles.isNotEmpty) return;
      final mine = inLanguage(pool, wantCode).where((t) => t.provider != 'Built in').toList();
      final pick = mine.where((t) => !t.translated).firstOrNull ?? mine.firstOrNull;
      if (pick == null) return;
      final content = await (subtitleContentHook ?? fetchSubtitleContent)(pick)
          .timeout(const Duration(seconds: 4), onTimeout: () => '');
      if (job.stopped || content.trim().isEmpty || d.subtitles.isNotEmpty) return;
      await saveSubtitle(d, content, lang: pick.lang, language: pick.language);
    } catch (_) {}
  }

  static String _reason(Object e) => switch (e) {
    DownloadRefused(:final message) => message,
    FileSystemException(:final osError) when osError?.errorCode == 28 || osError?.errorCode == 112 => tr("There's no room left on this device."),
    FileSystemException() => tr("Couldn't write the file to this device."),
    TimeoutException() => tr('It stopped answering. Try again.'),
    SocketException() || HandshakeException() || HttpException() => tr("Couldn't reach it. The link may have run out: download it again from the player."),
    StateError(:final message) => message,
    _ => tr("It couldn't be downloaded. Try again, or pick another source."),
  };

  // ── a file, or a torrent's file read through the engine ──

  Future<void> _novel(DownloadItem d, _Job job) async {
    final resolver = resolveNovelHtml;
    if (resolver == null) throw DownloadRefused(tr('Novel downloads are not initialized yet.'));
    await novelThrottle.waitTurn(
      delayMs: AppSettings.novelDownloadDelayMs.value,
      jitterMs: AppSettings.novelDownloadJitterMs.value,
      cancelled: () => job.stopped,
    );
    if (job.stopped) return;
    final timeoutMs = AppSettings.novelDownloadTimeoutMs.value.clamp(5000, 120000);
    String html;
    try {
      html = await resolver(d).timeout(Duration(milliseconds: timeoutMs));
    } catch (e) {
      novelThrottle.noteFailure(AppSettings.novelDownloadCooldownMs.value);
      rethrow;
    }
    if (job.stopped) return;
    if (html.trim().isEmpty) {
      throw DownloadRefused(tr('This chapter returned no text to save.'));
    }
    if (AppSettings.novelDownloadTranslated.value && translateNovelHtml != null) {
      try {
        final trHtml = await translateNovelHtml!(html);
        if (trHtml.trim().isNotEmpty) html = trHtml;
      } catch (_) {}
    }
    if (job.stopped) return;
    final fmt = AppSettings.novelDownloadFormat.value;
    final body = formatNovelChapter(html, fmt);
    final file = File(d.path);
    await file.parent.create(recursive: true);
    final bytes = utf8.encode(body);
    final tmp = File('${d.path}.part');
    await tmp.writeAsBytes(bytes, flush: true);
    if (job.stopped) {
      await tmp.delete().catchError((Object _) => tmp);
      return;
    }
    await tmp.rename(d.path);
    d
      ..received = bytes.length
      ..total = bytes.length;
  }

  Future<void> _music(DownloadItem d, _Job job) async {
    final resolver = resolveMusic;
    if (resolver == null) throw DownloadRefused(tr('Music downloads are not initialized yet.'));
    final resolved = await resolver(d);
    if (job.stopped) return;
    if (resolved == null || resolved.url.isEmpty) {
      throw DownloadRefused(tr("Couldn't find a downloadable audio stream for this song."));
    }
    await _file(d, job, overrideUrl: resolved.url, overrideHeaders: resolved.headers);
  }

  Future<void> _file(DownloadItem d, _Job job, {String? overrideUrl, Map<String, String>? overrideHeaders}) async {
    final conns = AppSettings.downloadVideoConnections.value.clamp(1, 8);
    if (d.kind == DownloadKind.file && conns > 1 && AppSettings.downloadResumableVideo.value) {
      final url = overrideUrl ?? d.url;
      final used = await MultiConnDownloader.tryDownload(
        url: url,
        headers: overrideHeaders ?? d.headers,
        destPath: d.path,
        connections: conns,
        stopped: () => job.stopped,
        onProgress: (got, total) {
          d
            ..received = got
            ..total = total;
        },
        limiter: rateLimiter,
        clientFactory: resilientHttpClient,
      );
      if (used) return;
    }
    try {
      await _fileOnce(d, job, overrideUrl: overrideUrl, overrideHeaders: overrideHeaders);
    } on _IsPlaylist {
      if (job.stopped) return;
      await _becomeHls(d, File('${d.path}.part'));
      await _hls(d, job);
    }
  }

  Future<void> _fileOnce(DownloadItem d, _Job job, {String? overrideUrl, Map<String, String>? overrideHeaders}) async {
    final torrent = d.kind == DownloadKind.torrent;
    final url = overrideUrl ??
        (torrent ? await Torrents.holdForDownload(d.torrentHash!, d.torrentFile!, trackers: d.trackers, title: d.torrentTitle) : d.url);
    final reqHeaders = overrideHeaders ?? d.headers;
    if (job.stopped) return;
    final part = File('${d.path}.part');
    await part.parent.create(recursive: true);
    var have = await part.exists() ? await part.length() : 0;
    // the engine is on this device; everything else goes out the way the app's other requests do
    final client = torrent ? HttpClient() : resilientHttpClient();
    client.connectionTimeout = const Duration(seconds: 20);
    job.client = client;
    try {
      final rq = await client.getUrl(Uri.parse(url));
      reqHeaders.forEach(rq.headers.set);
      if (!torrent && !reqHeaders.keys.any((k) => k.toLowerCase() == 'user-agent')) {
        rq.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36');
      }
      rq.headers.removeAll(HttpHeaders.acceptEncodingHeader); // the bytes as they are, so they can be counted
      final allowResume = AppSettings.downloadResumableVideo.value;
      if (allowResume && have > 0) {
        rq.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');
      } else {
        have = 0;
      }
      var res = await rq.close().timeout(Duration(seconds: torrent ? 120 : 30));
      if (res.statusCode == HttpStatus.requestedRangeNotSatisfiable && have > 0) {
        // what's on disk is no use to this host: start over
        await res.drain<void>();
        await part.delete();
        have = 0;
        final again = await client.getUrl(Uri.parse(url));
        reqHeaders.forEach(again.headers.set);
        if (!torrent && !reqHeaders.keys.any((k) => k.toLowerCase() == 'user-agent')) {
          again.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36');
        }
        again.headers.removeAll(HttpHeaders.acceptEncodingHeader);
        res = await again.close().timeout(Duration(seconds: torrent ? 120 : 30));
      }
      if (res.statusCode == HttpStatus.ok) {
        have = 0; // the whole file is coming, whatever was asked for
      } else if (res.statusCode != HttpStatus.partialContent) {
        await res.drain<void>().catchError((Object _) {});
        throw HttpException('HTTP ${res.statusCode}');
      }
      final type = (res.headers.contentType?.mimeType ?? '').toLowerCase();
      // a stream's playlist at an address that doesn't say so (some addons' hardsub links):
      // known by its type, or by what it starts with
      final body = StreamIterator<List<int>>(res.timeout(Duration(minutes: torrent ? 10 : 2)));
      var playlist = type.contains('mpegurl');
      List<int>? first;
      if (!playlist && !torrent && have == 0 && await body.moveNext()) {
        first = body.current;
        playlist = _startsAsPlaylist(first);
      }
      if (playlist) {
        await body.cancel();
        throw const _IsPlaylist();
      }
      // (looked into first: some hosts call a playlist or a video a web page)
      if (type == 'text/html' && !_startsAsVideo(first ?? const [])) {
        await body.cancel();
        throw DownloadRefused(d.kind == DownloadKind.audiobook ? tr("This chapter's file isn't there any more. Try another result for this book.") : tr("This link isn't a video file. Pick another source and try again."));
      }
      final whole = RegExp(r'/(\d+)$').firstMatch(res.headers.value(HttpHeaders.contentRangeHeader) ?? '')?[1];
      d
        ..received = have
        ..total = whole != null ? int.parse(whole) : (res.contentLength >= 0 ? have + res.contentLength : 0);
      final sink = part.openWrite(mode: have > 0 ? FileMode.append : FileMode.write);
      var unflushed = 0;
      try {
        // a slow swarm can leave a torrent's file waiting on pieces for a long while
        while (first != null || await body.moveNext()) {
          final chunk = first ?? body.current;
          first = null;
          if (job.stopped) break;
          await rateLimiter.consume(chunk.length, cancelled: () => job.stopped);
          if (job.stopped) break;
          sink.add(chunk);
          d.received += chunk.length;
          unflushed += chunk.length;
          if (unflushed >= 4 << 20) {
            await sink.flush(); // the disk keeps up before more is taken
            unflushed = 0;
          }
        }
      } finally {
        await sink.flush().catchError((Object _) {});
        await sink.close().catchError((Object _) {});
      }
      if (job.stopped) return;
      if (d.total > 0 && d.received < d.total) throw const HttpException('ended early');
      await part.rename(d.path);
      if (d.total == 0) d.total = d.received;
    } finally {
      client.close(force: true);
      job.client = null;
    }
  }

  /// An MP4's, a Matroska's or a transport stream's first bytes.
  static bool _startsAsVideo(List<int> b) =>
      b.length > 12 &&
      ((b[4] == 0x66 && b[5] == 0x74 && b[6] == 0x79 && b[7] == 0x70) ||
          (b[0] == 0x1A && b[1] == 0x45 && b[2] == 0xDF && b[3] == 0xA3) ||
          (b[0] == 0x47 && b.length > 188 && b[188] == 0x47));

  static bool _startsAsPlaylist(List<int> head) {
    var i = 0;
    if (head.length >= 3 && head[0] == 0xEF && head[1] == 0xBB && head[2] == 0xBF) i = 3; // a byte-order mark
    while (i < head.length && (head[i] == 0x20 || head[i] == 0x09 || head[i] == 0x0D || head[i] == 0x0A)) {
      i++;
    }
    const tag = '#EXTM3U';
    if (head.length - i < tag.length) return false;
    return String.fromCharCodes(head.sublist(i, i + tag.length)) == tag;
  }

  /// [d], filed as a file, is an HLS stream: it gets a folder of its own and is saved as one.
  Future<void> _becomeHls(DownloadItem d, File part) async {
    if (await part.exists()) await part.delete().catchError((Object _) => part);
    final file = File(d.path);
    final name = d.path.split(Platform.pathSeparator).last.replaceFirst(RegExp(r'\.[A-Za-z0-9]{2,4}$'), '');
    d
      ..kind = DownloadKind.hls
      ..path = await _free(file.parent, name, null)
      ..received = 0
      ..total = 0;
    _changed(save: true);
  }

  // ── an HLS stream ──

  /// A manga chapter: its pages, three at a time, each saved as it reads (001.jpg, 002.png...),
  /// then pages.json, the list in order, which says the chapter is whole. A chapter carried on
  /// after a pause or a failure keeps the pages it already has.
  Future<void> _chapter(DownloadItem d, _Job job) async {
    final sep = Platform.pathSeparator;
    final dir = Directory(d.path);
    await dir.create(recursive: true);
    await _noGallery(dir.parent.parent);
    final pages = await pagesOf(MangaChapter(id: d.url, rawName: d.detail, url: ''));
    if (pages.isEmpty) throw DownloadRefused(tr('This chapter has no pages to download (it may be locked on its site).'));
    d
      ..parts = pages.length
      ..partsDone = 0
      ..received = 0;
    final have = <String, String>{};
    await for (final f in dir.list()) {
      if (f is! File) continue;
      final name = f.uri.pathSegments.last;
      if (name != 'pages.json' && name != _record && name != '.nomedia' && !name.endsWith('.part')) have[name.split('.').first] = name;
    }
    final names = List<String?>.filled(pages.length, null);
    var next = 0, got = 0;
    Future<void> worker() async {
      while (next < pages.length && !job.stopped) {
        final i = next++;
        final base = (i + 1).toString().padLeft(3, '0');
        final kept = have[base];
        if (kept != null) {
          names[i] = kept;
          d
            ..received += await File('${d.path}$sep$kept').length()
            ..partsDone = ++got;
          continue;
        }
        final url = pages[i];
        Uint8List? rawBytes;
        for (var pTry = 1; ; pTry++) {
          try {
            final r = await netClient.get(Uri.parse(url), headers: {'User-Agent': siteUA, ...?pictureHeaders(url)}).timeout(const Duration(seconds: 45));
            if (job.stopped) return;
            if (r.statusCode != 200 || r.bodyBytes.length < 64) {
              throw HttpException('page ${i + 1} answered ${r.statusCode}');
            }
            rawBytes = r.bodyBytes;
            break;
          } catch (_) {
            if (job.stopped || pTry >= 3) rethrow;
            await Future<void>.delayed(Duration(milliseconds: 500 * pTry));
          }
        }
        var bytes = rawBytes;
        var ext = _pictureEnding(bytes);
        final fix = SitePictures.fixFor(url);
        if (fix != null) {
          bytes = await untangledPng(bytes, fix);
          ext = 'png';
        }
        if (job.stopped) return;
        final parts = AppSettings.splitTallMangaImages.value
            ? await splitTallImageIfNeeded(bytes)
            : <Uint8List>[bytes];
        if (parts.length == 1) {
          final name = '$base.$ext';
          await File('${d.path}$sep$name').writeAsBytes(parts.first, flush: true);
          names[i] = name;
          d.received += parts.first.length;
        } else {
          final subNames = <String>[];
          for (var si = 0; si < parts.length; si++) {
            final name = '${base}_${(si + 1).toString().padLeft(2, '0')}.png';
            await File('${d.path}$sep$name').writeAsBytes(parts[si], flush: true);
            subNames.add(name);
            d.received += parts[si].length;
          }
          names[i] = subNames.join('|');
        }
        d.partsDone = ++got;
      }
    }

    final pageWorkers = AppSettings.downloadPageConcurrency.value.clamp(1, 8);
    await Future.wait([for (var w = 0; w < pageWorkers; w++) worker()]);
    if (job.stopped) return;
    final flatNames = [
      for (final n in names)
        if (n != null) ...n.split('|'),
    ];
    await File('${d.path}${sep}pages.json').writeAsString(json.encode(flatNames));
    if (AppSettings.saveMangaAsCbz.value) {
      await packChapterAsCbz(
        dir: dir,
        pageFileNames: flatNames,
        seriesTitle: d.title,
        chapterTitle: d.detail,
      );
    }
    d.total = d.received;
    await _writeRecord(d);
  }

  /// What [d] is, kept beside its pages: it can be listed again from them alone.
  static Future<void> _writeRecord(DownloadItem d) async {
    try {
      await File('${d.path}${Platform.pathSeparator}$_record').writeAsString(json.encode(d.toJson()));
    } catch (_) {}
  }

  static String _pictureEnding(List<int> b) {
    if (b.length > 12) {
      if (b[0] == 0x89 && b[1] == 0x50) return 'png';
      if (b[0] == 0x47 && b[1] == 0x49) return 'gif';
      if (b[0] == 0x52 && b[1] == 0x49 && b[8] == 0x57 && b[9] == 0x45) return 'webp';
      if (b[4] == 0x66 && b[5] == 0x74 && b[6] == 0x79 && b[7] == 0x70) return 'avif';
    }
    return 'jpg';
  }

  Future<void> _hls(DownloadItem d, _Job job) async {
    final proxy = StreamProxy.instance;
    final source = d.url.split('#').first;
    if (d.exactHeaders || d.headers.isNotEmpty) proxy.useHeaders(source, d.headers, exact: d.exactHeaders);
    final dir = Directory(d.path);
    await dir.create(recursive: true);
    await _noGallery(dir);
    final planFile = File('${dir.path}${Platform.pathSeparator}plan.json');
    Future<List<List<String>>> loadPlan({bool rebuild = false}) async {
      if (!rebuild && await planFile.exists()) {
        return [for (final p in json.decode(await planFile.readAsString()) as List) [for (final s in p as List) '$s']];
      }
      final b = _HlsPlan(proxy, dir, audio: d.audioLanguage, subtitles: d.subtitleLanguage);
      await b.build(d.url);
      await planFile.writeAsString(json.encode(b.pieces));
      return b.pieces;
    }

    var usedCachedPlan = await planFile.exists();
    var plan = await loadPlan();
    for (var rebuilt = false; ; rebuilt = true) {
      if (job.stopped) return;
      d
        ..parts = plan.length
        ..partsDone = 0
        ..received = 0;
      final waiting = <List<String>>[];
      for (final p in plan) {
        final f = File('${dir.path}${Platform.pathSeparator}${p[1].replaceAll('/', Platform.pathSeparator)}');
        if (await f.exists()) {
          d
            ..partsDone += 1
            ..received += await f.length();
        } else {
          waiting.add(p);
        }
      }
      notifyListeners();
      var next = 0;
      Object? failure;
      Future<void> worker() async {
        while (!job.stopped && failure == null) {
          if (next >= waiting.length) return;
          final p = waiting[next++];
          try {
            await _piece(proxy, dir, p[0], p[1], d, job);
            d.partsDone += 1;
          } catch (e) {
            failure ??= e;
          }
        }
      }

      final hlsWorkers = AppSettings.downloadHlsConcurrency.value.clamp(1, 8);
      await Future.wait([for (var i = 0; i < hlsWorkers; i++) worker()]);
      if (job.stopped) return;
      if (failure == null) break;
      // Cached signed CDN URLs in plan.json can expire between pause and resume; rebuild once from master URL.
      if (!rebuilt && usedCachedPlan && failure is HttpException) {
        usedCachedPlan = false;
        await planFile.delete().catchError((Object _) => planFile);
        plan = await loadPlan(rebuild: true);
        continue;
      }
      throw failure!;
    }
    d.total = d.received;
  }

  Future<void> _piece(StreamProxy proxy, Directory dir, String url, String rel, DownloadItem d, _Job job) async {
    final file = File('${dir.path}${Platform.pathSeparator}${rel.replaceAll('/', Platform.pathSeparator)}');
    final part = File('${file.path}.part');
    for (var attempt = 1; ; attempt++) {
      var got = 0;
      StreamSubscription<List<int>>? sub;
      try {
        final res = await proxy.fetch(url);
        if (job.stopped) {
          await res.drain<void>().catchError((Object _) {});
          return;
        }
        if (res.statusCode != HttpStatus.ok && res.statusCode != HttpStatus.partialContent) {
          await res.drain<void>().catchError((Object _) {});
          throw HttpException('HTTP ${res.statusCode}');
        }
        final gz = (res.headers.value(HttpHeaders.contentEncodingHeader) ?? '').contains('gzip');
        final sink = part.openWrite();
        try {
          final done = Completer<void>();
          final stream = (gz ? res.cast<List<int>>().transform(gzip.decoder) : res).timeout(const Duration(seconds: 45));
          sub = stream.listen(
            (chunk) {
              if (job.stopped) {
                if (!done.isCompleted) done.complete();
                return;
              }
              sink.add(chunk);
              got += chunk.length;
              d.received += chunk.length;
              if (AppSettings.downloadSpeedLimitKbps.value > 0) {
                sub?.pause();
                unawaited(rateLimiter.consume(chunk.length, cancelled: () => job.stopped).then((_) {
                  if (!job.stopped) sub?.resume();
                }));
              }
            },
            onError: (Object e, StackTrace st) {
              if (!done.isCompleted) done.completeError(e, st);
            },
            onDone: () {
              if (!done.isCompleted) done.complete();
            },
            cancelOnError: true,
          );
          job.subs.add(sub);
          await done.future;
        } finally {
          if (sub != null) {
            job.subs.remove(sub);
            await sub.cancel().catchError((Object _) {});
          }
          await sink.flush().catchError((Object _) {});
          await sink.close().catchError((Object _) {});
        }
        if (job.stopped) {
          d.received -= got;
          await part.delete().catchError((Object _) => part);
          return;
        }
        await part.rename(file.path);
        return;
      } catch (e) {
        d.received -= got;
        await part.delete().catchError((Object _) => part);
        if (job.stopped || attempt >= 4) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 700 * attempt));
      }
    }
  }
}

/// Works out an HLS stream's files: which playlists and pieces to fetch, and the playlists as
/// they'll sit on disk (the same ones, pointing at the saved pieces by name).
class _HlsPlan {
  _HlsPlan(this._proxy, this._dir, {String? audio, String? subtitles}) : _audio = _lang(audio), _subs = _lang(subtitles);
  final StreamProxy _proxy;
  final Directory _dir;
  final String? _audio;
  final String? _subs;

  /// [address, the file it becomes] for every piece.
  final pieces = <List<String>>[];

  static String? _lang(String? s) => s == null || s.trim().isEmpty ? null : (exactLanguage(s.trim()) ?? s.trim().toLowerCase());

  static final _uri = RegExp(r'''URI=["']([^"']+)["']''');
  static String? _attr(String line, String name) => RegExp('$name=(?:"([^"]*)"|([^,]*))').firstMatch(line)?.let((m) => m[1] ?? m[2]);

  Future<void> build(String url) async {
    final only = url.contains('#only=') ? Uri.decodeComponent(url.substring(url.indexOf('#only=') + 6)) : null;
    final source = url.split('#').first;
    final text = await _proxy.fetchText(source);
    if (!text.contains('#EXTM3U')) throw DownloadRefused(tr("This source can't be downloaded. Pick another one from Sources and try again."));
    if (!text.contains('#EXT-X-STREAM-INF')) {
      await _media(source, text, '', 'index.m3u8');
      return;
    }
    final base = Uri.parse(source);
    final lines = const LineSplitter().convert(text).map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
    // the quality that was on screen, or the best there is
    ({String inf, String url, int height, int rate})? pick;
    for (var i = 0; i < lines.length - 1; i++) {
      if (!lines[i].startsWith('#EXT-X-STREAM-INF')) continue;
      final next = lines.skip(i + 1).firstWhere((l) => !l.startsWith('#'), orElse: () => '');
      if (next.isEmpty) continue;
      final v = (
        inf: lines[i],
        url: base.resolve(next).toString(),
        height: int.tryParse(RegExp(r'RESOLUTION=\d+x(\d+)').firstMatch(lines[i])?[1] ?? '') ?? 0,
        rate: int.tryParse(RegExp(r'[^-]BANDWIDTH=(\d+)').firstMatch(lines[i])?[1] ?? '') ?? 0,
      );
      if (only != null) {
        if (v.url == only) pick = v;
      } else if (pick == null || v.height > pick.height || (v.height == pick.height && v.rate > pick.rate)) {
        pick = v;
      }
    }
    if (pick == null) throw DownloadRefused(tr("This source can't be downloaded. Pick another one from Sources and try again."));
    final audioGroup = _attr(pick.inf, 'AUDIO'), subGroup = _attr(pick.inf, 'SUBTITLES');
    final media = [for (final l in lines) if (l.startsWith('#EXT-X-MEDIA:')) l];
    List<String> ofGroup(String type, String? group) =>
        [for (final l in media) if (_attr(l, 'TYPE') == type && (group == null || _attr(l, 'GROUP-ID') == group)) l];
    bool speaks(String line, String? want) {
      if (want == null) return false;
      final lang = _attr(line, 'LANGUAGE'), name = (_attr(line, 'NAME') ?? '').replaceFirst(RegExp(r'^\d+\.\s*'), '');
      return (lang != null && (exactLanguage(lang) ?? lang.toLowerCase()) == want) || (exactLanguage(name) ?? name.toLowerCase()) == want;
    }

    // sound: the stream's default, and the language you were listening to
    final sounds = ofGroup('AUDIO', audioGroup);
    final keepSound = <String>{
      ...sounds.where((l) => _attr(l, 'DEFAULT') == 'YES').take(1),
      ...sounds.where((l) => speaks(l, _audio)).take(1),
    };
    if (keepSound.isEmpty && sounds.isNotEmpty) keepSound.add(sounds.first);
    // subtitles: your language only (each one is hundreds of small files)
    final keepSubs = ofGroup('SUBTITLES', subGroup).where((l) => speaks(l, _subs)).take(1).toSet();

    final out = StringBuffer('#EXTM3U\n');
    for (final l in lines) {
      if (l.startsWith('#EXT-X-VERSION') || l.startsWith('#EXT-X-INDEPENDENT-SEGMENTS')) out.writeln(l);
    }
    var a = 0, s = 0;
    for (final l in media) {
      final audio = keepSound.contains(l), subs = keepSubs.contains(l);
      if (!audio && !subs) continue;
      final u = _uri.firstMatch(l)?[1];
      if (u == null) {
        out.writeln(l); // sound that's inside the video's own pieces
        continue;
      }
      final folder = audio ? 'a${a++}' : 's${s++}';
      final remote = base.resolve(u).toString();
      await _media(remote, await _proxy.fetchText(remote), '$folder/', '$folder/index.m3u8');
      // one of them has to be the one that plays by itself
      var line = l.replaceFirst(_uri, 'URI="$folder/index.m3u8"');
      if (audio && keepSound.length == 1 && !line.contains('DEFAULT=YES')) {
        line = line.contains('DEFAULT=') ? line.replaceFirst(RegExp('DEFAULT=(NO|"NO")'), 'DEFAULT=YES') : '$line,DEFAULT=YES';
      }
      out.writeln(line);
    }
    var inf = pick.inf;
    if (keepSubs.isEmpty) {
      inf = inf.replaceFirst(RegExp(r',SUBTITLES="[^"]*"|SUBTITLES="[^"]*",?'), '');
    }
    out
      ..writeln(inf)
      ..writeln('v/index.m3u8');
    await _media(pick.url, await _proxy.fetchText(pick.url), 'v/', 'v/index.m3u8');
    await File('${_dir.path}${Platform.pathSeparator}index.m3u8').writeAsString(out.toString());
  }

  /// One quality's (or one language's) playlist: its pieces go on the list, and it's written
  /// to [file] with each piece named as it will be on disk, beside it in [folder].
  Future<void> _media(String url, String text, String folder, String file) async {
    if (!text.contains('#EXTM3U')) throw DownloadRefused(tr("This source can't be downloaded. Pick another one from Sources and try again."));
    if (!text.contains('#EXT-X-ENDLIST')) throw DownloadRefused(tr("Live streams can't be downloaded."));
    final base = Uri.parse(url);
    final fragmented = text.contains('#EXT-X-MAP');
    final names = <String, String>{}; // address → name on disk, so a piece listed twice is fetched once
    var seg = 0, init = 0, key = 0;
    String local(String u, String Function() make) {
      final remote = base.resolve(u).toString();
      return names.putIfAbsent(remote, () {
        final name = make();
        pieces.add([remote, '$folder$name']);
        return name;
      });
    }

    String ending(String u) {
      final e = RegExp(r'\.([A-Za-z0-9]{2,5})$').firstMatch(Uri.tryParse(u)?.path ?? '')?[1]?.toLowerCase();
      return const {'ts', 'm4s', 'mp4', 'm4a', 'm4v', 'aac', 'mp3', 'ac3', 'ec3', 'vtt', 'webvtt'}.contains(e) ? e! : (fragmented ? 'm4s' : 'ts');
    }

    final out = StringBuffer();
    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXT-X-MAP:')) {
        final u = _uri.firstMatch(line)?[1];
        out.writeln(u == null ? line : line.replaceFirst(_uri, 'URI="${local(u, () => 'init${init++}.mp4')}"'));
      } else if (line.startsWith('#EXT-X-KEY:') || line.startsWith('#EXT-X-SESSION-KEY:')) {
        final u = _uri.firstMatch(line)?[1];
        out.writeln(u == null || u.startsWith('data:') ? line : line.replaceFirst(_uri, 'URI="${local(u, () => 'key${key++}.key')}"'));
      } else if (line.startsWith('#')) {
        out.writeln(line);
      } else {
        out.writeln(local(line, () => 'seg${(seg++).toString().padLeft(5, '0')}.${ending(line)}'));
      }
    }
    final f = File('${_dir.path}${Platform.pathSeparator}${file.replaceAll('/', Platform.pathSeparator)}');
    await f.parent.create(recursive: true);
    await f.writeAsString(out.toString());
  }
}

extension _Let<T extends Object> on T {
  R let<R>(R Function(T) f) => f(this);
}

/// A link filed as a file answered with an HLS playlist.
class _IsPlaylist implements Exception {
  const _IsPlaylist();
}
