// Novels in Downloads: a light novel's chapters queued for offline reading as clean HTML files
// under Novels/(title)/(0001 - chapter).html. Mirrors manga_downloads.dart and music_downloads.dart.

import '../../models/novel/novel.dart';
import '../downloads/downloads.dart';
import 'novel_plugins.dart';

/// Offline chapter downloads for Light Novels.
abstract final class NovelDownloads {
  static bool _wired = false;

  /// Registers [Downloads.resolveNovelHtml] once so queued/resumed novel downloads always resolve.
  static void ensureWired() {
    if (_wired) return;
    _wired = true;
    Downloads.resolveNovelHtml = _resolveForDownload;
  }

  /// Stable key deduplicating a novel chapter across queues and lookups.
  static String chapterKey(Novel novel, NovelChapter chapter) => '${novel.id}|${chapter.path}';

  static Future<String> _resolveForDownload(DownloadItem d) async {
    final src = sourceOf(d);
    final ch = chapterOf(d);
    return NovelPlugins.chapterHtml(src, ch, refresh: false);
  }

  /// Queues [chapters] of [novel] (using [source]) into Downloads. Chapters already saved or in
  /// progress are skipped. Returns how many were newly queued.
  static Future<int> downloadChapters(
    Novel novel,
    NovelSource source,
    List<NovelChapter> chapters, {
    Map<String, int>? indices,
  }) {
    ensureWired();
    return Downloads.instance.addAll([
      for (final (i, c) in chapters.indexed)
        DownloadRequest(
          title: novel.title,
          detail: c.name,
          poster: novel.cover.isNotEmpty ? novel.cover : null,
          kind: DownloadKind.novel,
          url: chapterKey(novel, c),
          meta: {
            'novel': novel.toJson(),
            'source': {
              'repoUrl': source.repoUrl,
              'pluginId': source.pluginId,
              'name': source.name,
              'lang': source.lang,
              'site': source.site,
              'iconUrl': source.iconUrl,
              'version': source.version,
            },
            'chapter': c.toJson(),
            'index': indices?[c.path] ?? i,
          },
        ),
    ]);
  }

  /// All novel chapters in Downloads, grouped by novel id, sorted in reading order.
  static Map<String, List<DownloadItem>> savedNovels() {
    final out = <String, List<DownloadItem>>{};
    for (final d in Downloads.instance.items) {
      if (d.kind != DownloadKind.novel) continue;
      final n = d.meta['novel'];
      out.putIfAbsent(n is Map ? '${n['id']}' : d.title, () => []).add(d);
    }
    for (final list in out.values) {
      list.sort((a, b) => ((a.meta['index'] as num?)?.toInt() ?? 0).compareTo((b.meta['index'] as num?)?.toInt() ?? 0));
    }
    return out;
  }

  /// The [Novel] reconstructed from a download item.
  static Novel novelOf(DownloadItem d) {
    final parsed = Novel.fromJson(d.meta['novel']);
    if (parsed != null) return parsed;
    return Novel(
      id: d.url.split('|').first,
      title: d.title,
      path: '',
      sourceRepo: '',
      sourcePluginId: '',
      sourceName: '',
      cover: d.poster ?? '',
    );
  }

  /// The [NovelSource] reconstructed from a download item.
  static NovelSource sourceOf(DownloadItem d) {
    final s = d.meta['source'] is Map ? d.meta['source'] as Map : const {};
    return NovelSource(
      repoUrl: '${s['repoUrl'] ?? ''}',
      pluginId: '${s['pluginId'] ?? ''}',
      name: '${s['name'] ?? ''}',
      lang: '${s['lang'] ?? ''}',
      site: '${s['site'] ?? ''}',
      iconUrl: '${s['iconUrl'] ?? ''}',
      version: '${s['version'] ?? ''}',
    );
  }

  /// The [NovelChapter] reconstructed from a download item.
  static NovelChapter chapterOf(DownloadItem d) {
    final c = d.meta['chapter'];
    if (c is Map) {
      return NovelChapter(
        name: '${c['name'] ?? d.detail}',
        path: '${c['path'] ?? ''}',
        releaseTime: '${c['releaseTime'] ?? ''}',
        chapterNumber: (c['chapterNumber'] as num?)?.toDouble(),
        page: c['page'] as String?,
      );
    }
    final sep = d.url.indexOf('|');
    return NovelChapter(name: d.detail, path: sep >= 0 ? d.url.substring(sep + 1) : d.url);
  }

  /// Whether [chapter] of [novel] is finished on disk.
  static bool isDownloaded(Novel novel, NovelChapter chapter) =>
      Downloads.instance.savedNovelChapter(chapterKey(novel, chapter)) != null;

  /// Active or finished [DownloadItem] for [chapter] of [novel], if any.
  static DownloadItem? itemFor(Novel novel, NovelChapter chapter) {
    final key = chapterKey(novel, chapter);
    return Downloads.instance.items.where((d) => d.kind == DownloadKind.novel && d.url == key).firstOrNull;
  }

  /// Offline HTML saved on disk for [chapter] of [novel], or null if missing.
  static Future<String?> localHtmlFor(Novel novel, NovelChapter chapter) {
    ensureWired();
    return Downloads.instance.novelChapterHtml(chapterKey(novel, chapter));
  }
}
