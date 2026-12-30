import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/downloads/downloads.dart';
import '../../data/novel/novel_downloads.dart';
import '../../data/novel/novel_plugins.dart';
import '../../models/novel/novel.dart';
import '../../widgets/ambient.dart';
import '../../widgets/common.dart';
import '../../widgets/media_rows.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';

/// Tadami-style batch downloader for Light Novels: all remaining, next 1/5/10/25 unread chapters,
/// custom selection, search filter, and delete downloaded.
class NovelDownloadPage extends StatefulWidget {
  const NovelDownloadPage({
    super.key,
    required this.novel,
    required this.source,
    required this.chapters,
    this.startIndex = 0,
  });

  final Novel novel;
  final NovelSource source;
  final List<NovelChapter> chapters;
  final int startIndex;

  @override
  State<NovelDownloadPage> createState() => _NovelDownloadPageState();
}

class _NovelDownloadPageState extends State<NovelDownloadPage> {
  final _scroll = ScrollController();
  final _search = TextEditingController();
  final _picked = <String>{};
  bool _newestFirst = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    Downloads.instance.initialize();
    _search.addListener(() {
      final q = _search.text.trim().toLowerCase();
      if (q != _query && mounted) setState(() => _query = q);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  Map<String, DownloadItem> get _there {
    final prefix = '${widget.novel.id}|';
    return {
      for (final d in Downloads.instance.items)
        if (d.kind == DownloadKind.novel && d.url.startsWith(prefix)) d.url: d,
    };
  }

  Future<void> _download(List<(int index, NovelChapter chapter)> entries) async {
    if (entries.isEmpty) {
      showToast(context, Text(tr('Pick the chapters to download first')), icon: Icons.touch_app_rounded);
      return;
    }
    final added = await NovelDownloads.downloadChapters(
      widget.novel,
      widget.source,
      [for (final e in entries) e.$2],
      indices: {for (final e in entries) e.$2.path: e.$1},
    );
    if (!mounted) return;
    showToast(
      context,
      ownText(added == 0
          ? tr('Those chapters are already in Downloads')
          : trn(added, 'Downloading {n} chapter. They are in Downloads.', 'Downloading {n} chapters. They are in Downloads.')),
      icon: Icons.download_rounded,
    );
    Navigator.of(context).maybePop();
  }

  Future<void> _deleteSaved(List<DownloadItem> savedItems) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        backgroundColor: VyseColors.surfaceHi,
        title: Text(tr('Delete downloaded chapters?')),
        content: Text(trn(savedItems.length, 'Remove {n} downloaded chapter from this device?', 'Remove {n} downloaded chapters from this device?')),
        actions: [
          TextButton(onPressed: () => Navigator.of(dctx).pop(false), child: Text(tr('Cancel'))),
          TextButton(onPressed: () => Navigator.of(dctx).pop(true), child: Text(tr('Delete'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    for (final d in savedItems) {
      await Downloads.instance.remove(d);
    }
    if (!mounted) return;
    showToast(context, Text(trn(savedItems.length, 'Deleted {n} chapter', 'Deleted {n} chapters')), icon: Icons.delete_outline_rounded);
  }

  List<(int, NovelChapter)> _nextMissing(List<(int, NovelChapter)> missing, int? count) {
    final from = widget.startIndex.clamp(0, widget.chapters.length);
    final unread = [for (final e in missing) if (e.$1 >= from) e];
    if (count == null) return unread;
    return unread.take(count).toList();
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 34);
    return ColoredBox(
      color: Ambient.base(context),
      child: ListenableBuilder(
        listenable: Downloads.instance,
        builder: (context, _) {
          final there = _there;
          final all = [for (var i = 0; i < widget.chapters.length; i++) (i, widget.chapters[i])];
          final missing = [
            for (final e in all)
              if (there[NovelDownloads.chapterKey(widget.novel, e.$2)] case final d? when d.state != DownloadState.failed)
                ...const <(int, NovelChapter)>[]
              else
                e,
          ];
          final savedItems = [for (final d in there.values) if (d.state == DownloadState.done) d];
          final picked = [
            for (final e in missing)
              if (_picked.contains(NovelDownloads.chapterKey(widget.novel, e.$2))) e,
          ];
          final saved = all.length - missing.length;
          final ordered = _newestFirst ? all.reversed.toList() : all;
          final shown = _query.isEmpty
              ? ordered
              : [for (final e in ordered) if (e.$2.name.toLowerCase().contains(_query) || '${e.$1 + 1}'.contains(_query)) e];

          return PageScrollbar(
            controller: _scroll,
            child: CustomScrollView(controller: _scroll, slivers: [
              SliverPadding(
                padding: EdgeInsetsDirectional.fromSTEB(inset, top, right, 18),
                sliver: SliverToBoxAdapter(
                  child: SectionHeader(
                    title: tr('Download'),
                    subtitle: [
                      widget.novel.title,
                      trn(all.length, '{n} chapter', '{n} chapters'),
                      if (saved > 0) trn(saved, '{n} already in Downloads', '{n} already in Downloads'),
                    ].join(' · '),
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 16),
                sliver: SliverToBoxAdapter(
                  child: Wrap(spacing: 10, runSpacing: 10, children: [
                    PillButton(
                      primary: true,
                      icon: Icons.download_rounded,
                      label: missing.isEmpty
                          ? tr('All downloaded')
                          : (saved == 0 ? trn(missing.length, 'All {n} chapter', 'All {n} chapters') : trn(missing.length, 'The other {n}', 'The other {n}')),
                      onTap: () => _download(missing),
                    ),
                    PillButton(
                      icon: Icons.checklist_rounded,
                      label: picked.isEmpty ? tr('Download picked') : trn(picked.length, 'Download {n} picked', 'Download {n} picked'),
                      onTap: () => _download(picked),
                    ),
                    if (savedItems.isNotEmpty)
                      PillButton(
                        icon: Icons.delete_outline_rounded,
                        label: trn(savedItems.length, 'Delete {n} saved', 'Delete {n} saved'),
                        onTap: () => _deleteSaved(savedItems),
                      ),
                  ]),
                ),
              ),
              SliverPadding(
                padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 12),
                sliver: SliverToBoxAdapter(
                  child: Wrap(spacing: 6, runSpacing: 6, children: [
                    FilterChipPill(
                      label: tr('Next 1'),
                      selected: false,
                      onTap: () => _download(_nextMissing(missing, 1)),
                    ),
                    FilterChipPill(
                      label: tr('Next 5'),
                      selected: false,
                      onTap: () => _download(_nextMissing(missing, 5)),
                    ),
                    FilterChipPill(
                      label: tr('Next 10'),
                      selected: false,
                      onTap: () => _download(_nextMissing(missing, 10)),
                    ),
                    FilterChipPill(
                      label: tr('Next 25'),
                      selected: false,
                      onTap: () => _download(_nextMissing(missing, 25)),
                    ),
                    FilterChipPill(
                      label: tr('Unread'),
                      selected: false,
                      onTap: () => _download(_nextMissing(missing, null)),
                    ),
                  ]),
                ),
              ),
              SliverPadding(
                padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 14),
                sliver: SliverToBoxAdapter(
                  child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    FilterChipPill(
                      label: tr('Pick all'),
                      selected: missing.isNotEmpty && picked.length == missing.length,
                      onTap: () => setState(() => _picked.addAll([for (final e in missing) NovelDownloads.chapterKey(widget.novel, e.$2)])),
                    ),
                    FilterChipPill(label: tr('Pick none'), selected: false, onTap: () => setState(_picked.clear)),
                    FilterChipPill(label: tr('Newest first'), selected: _newestFirst, onTap: () => setState(() => _newestFirst = true)),
                    FilterChipPill(label: tr('Oldest first'), selected: !_newestFirst, onTap: () => setState(() => _newestFirst = false)),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 280),
                      child: VyseSearchField(controller: _search, hint: tr('Find a chapter'), height: 38),
                    ),
                  ]),
                ),
              ),
              SliverPadding(
                padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 0),
                sliver: SliverGrid.builder(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 260, mainAxisExtent: 60, mainAxisSpacing: 10, crossAxisSpacing: 10),
                  itemCount: shown.length,
                  itemBuilder: (context, i) {
                    final (_, c) = shown[i];
                    final key = NovelDownloads.chapterKey(widget.novel, c);
                    final d = there[key];
                    final locked = d != null && d.state != DownloadState.failed;
                    return _NovelPickTile(
                      chapter: c,
                      picked: _picked.contains(key),
                      saved: locked ? d : null,
                      onTap: () => setState(() => _picked.contains(key) ? _picked.remove(key) : _picked.add(key)),
                    );
                  },
                ),
              ),
              SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
            ]),
          );
        },
      ),
    );
  }
}

class _NovelPickTile extends StatelessWidget {
  const _NovelPickTile({required this.chapter, required this.picked, required this.saved, required this.onTap});
  final NovelChapter chapter;
  final bool picked;
  final DownloadItem? saved;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = saved;
    final note = d == null
        ? (chapter.releaseTime.isEmpty ? null : chapter.releaseTime)
        : switch (d.state) {
            DownloadState.done => tr('Downloaded'),
            DownloadState.paused => tr('Paused in Downloads'),
            _ => tr('Downloading'),
          };
    return OutlineCard(
      label: d != null ? '${chapter.name}, $note' : picked ? tr('{chapter}, picked', {'chapter': chapter.name}) : chapter.name,
      radius: 10,
      onTap: d == null ? onTap : () {},
      builder: (hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        color: picked && d == null ? VyseColors.accent.withValues(alpha: .16) : (hovered ? VyseColors.surfaceHi : VyseColors.bg),
        padding: const EdgeInsetsDirectional.only(start: 13, end: 12),
        child: Row(children: [
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              ownText(
                chapter.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: d != null ? VyseColors.textFaint : VyseColors.text),
              ),
              if (note != null) ...[
                const SizedBox(height: 2),
                ownText(note, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: d != null ? VyseColors.accent : VyseColors.textFaint)),
              ],
            ]),
          ),
          Icon(
            d != null
                ? (d.state == DownloadState.done ? Icons.download_done_rounded : Icons.downloading_rounded)
                : picked
                ? Icons.check_circle_rounded
                : Icons.radio_button_unchecked_rounded,
            size: 20,
            color: d != null || picked ? VyseColors.accent : VyseColors.textFaint,
          ),
        ]),
      ),
    );
  }
}
