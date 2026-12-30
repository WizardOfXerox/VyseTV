import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/downloads/downloads.dart';
import '../../data/manga/manga_downloads.dart';
import '../../data/manga/manga_library.dart';
import '../../models/manga/manga.dart';
import '../../models/manga/manga_chapter.dart';
import '../../widgets/common.dart';
import '../../widgets/media_rows.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import '../../widgets/ambient.dart';

/// Download a series: all its chapters, or the ones you pick. Each chapter is a download of its
/// own in Downloads (pages saved as pictures), read in the reader with or without the internet.
/// Chapters already saved, or on their way, are marked and left out.
class MangaDownloadPage extends StatefulWidget {
  const MangaDownloadPage({super.key, required this.manga, required this.chapters, this.startIndex = 0});
  final Manga manga;

  /// In reading order, oldest first.
  final List<MangaChapter> chapters;
  final int startIndex;

  @override
  State<MangaDownloadPage> createState() => _MangaDownloadPageState();
}

class _MangaDownloadPageState extends State<MangaDownloadPage> {
  final _scroll = ScrollController();
  final _picked = <String>{};
  bool _newestFirst = true;

  @override
  void initState() {
    super.initState();
    Downloads.instance.initialize();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Chapter id -> its download, for the chapters already in Downloads.
  Map<String, DownloadItem> get _there => {
        for (final d in Downloads.instance.items)
          if (d.kind == DownloadKind.manga) d.url: d,
      };

  Future<void> _download(List<MangaChapter> chapters) async {
    if (chapters.isEmpty) {
      showToast(context, Text(tr('Pick the chapters to download first')), icon: Icons.touch_app_rounded);
      return;
    }
    final added = await downloadChapters(widget.manga, chapters);
    if (!mounted) return;
    showToast(
      context,
      ownText(added == 0 ? tr('Those chapters are already in Downloads') : trn(added, 'Downloading {n} chapter. They are in Downloads.', 'Downloading {n} chapters. They are in Downloads.')),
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

  List<MangaChapter> _nextMissing(List<MangaChapter> order, List<MangaChapter> missing, int? count) {
    final missingIds = {for (final c in missing) c.id};
    final from = widget.startIndex.clamp(0, order.length);
    final unread = [for (var i = from; i < order.length; i++) if (missingIds.contains(order[i].id)) order[i]];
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
          final order = widget.chapters;
          final missing = [for (final c in order) if (!there.containsKey(c.id) || there[c.id]!.state == DownloadState.failed) c];
          final savedItems = [for (final c in order) if (there[c.id] case final d? when d.state == DownloadState.done) d];
          final picked = [for (final c in order) if (_picked.contains(c.id) && missing.contains(c)) c];
          final saved = order.length - missing.length;
          int indexAt(int i) => _newestFirst ? order.length - 1 - i : i;
          return PageScrollbar(
            controller: _scroll,
            child: CustomScrollView(controller: _scroll, slivers: [
              SliverPadding(
                padding: EdgeInsetsDirectional.fromSTEB(inset, top, right, 18),
                sliver: SliverToBoxAdapter(
                  child: SectionHeader(
                    title: tr('Download'),
                    subtitle: [widget.manga.title, trn(order.length, '{n} chapters', '{n} chapters'), if (saved > 0) trn(saved, '{n} already in Downloads', '{n} already in Downloads')].join(' · '),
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
                      label: missing.isEmpty ? tr('All downloaded') : (saved == 0 ? trn(missing.length, 'All {n} chapters', 'All {n} chapters') : trn(missing.length, 'The other {n}', 'The other {n}')),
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
                    FilterChipPill(label: tr('Next 1'), selected: false, onTap: () => _download(_nextMissing(order, missing, 1))),
                    FilterChipPill(label: tr('Next 5'), selected: false, onTap: () => _download(_nextMissing(order, missing, 5))),
                    FilterChipPill(label: tr('Next 10'), selected: false, onTap: () => _download(_nextMissing(order, missing, 10))),
                    FilterChipPill(label: tr('Next 25'), selected: false, onTap: () => _download(_nextMissing(order, missing, 25))),
                    FilterChipPill(label: tr('Unread'), selected: false, onTap: () => _download(_nextMissing(order, missing, null))),
                  ]),
                ),
              ),
              SliverPadding(
                padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 14),
                sliver: SliverToBoxAdapter(
                  child: Wrap(spacing: 6, runSpacing: 6, children: [
                    FilterChipPill(label: tr('Pick all'), selected: missing.isNotEmpty && picked.length == missing.length, onTap: () => setState(() => _picked.addAll([for (final c in missing) c.id]))),
                    FilterChipPill(label: tr('Pick none'), selected: false, onTap: () => setState(_picked.clear)),
                    const SizedBox(width: 10),
                    FilterChipPill(label: tr('Newest first'), selected: _newestFirst, onTap: () => setState(() => _newestFirst = true)),
                    FilterChipPill(label: tr('Oldest first'), selected: !_newestFirst, onTap: () => setState(() => _newestFirst = false)),
                  ]),
                ),
              ),
              SliverPadding(
                padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 0),
                sliver: SliverGrid.builder(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 240, mainAxisExtent: 60, mainAxisSpacing: 10, crossAxisSpacing: 10),
                  itemCount: order.length,
                  itemBuilder: (context, i) {
                    final c = order[indexAt(i)];
                    final d = there[c.id];
                    return _PickTile(
                      chapter: c,
                      picked: _picked.contains(c.id),
                      saved: d == null || d.state == DownloadState.failed ? null : d,
                      onTap: () => setState(() => _picked.contains(c.id) ? _picked.remove(c.id) : _picked.add(c.id)),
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

class _PickTile extends StatelessWidget {
  const _PickTile({required this.chapter, required this.picked, required this.saved, required this.onTap});
  final MangaChapter chapter;
  final bool picked;

  /// Its download, when it is in Downloads already (it can't be picked then).
  final DownloadItem? saved;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = saved;
    final note = d == null
        ? chapter.subtitle
        : switch (d.state) {
            DownloadState.done => tr('Downloaded'),
            DownloadState.paused => tr('Paused in Downloads'),
            _ => tr('Downloading'),
          };
    return OutlineCard(
      label: d != null ? '${chapter.shown}, $note' : picked ? tr('{chapter}, picked', {'chapter': chapter.shown}) : chapter.shown,
      radius: 10,
      onTap: d == null ? onTap : () {},
      builder: (hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        color: picked && d == null ? VyseColors.accent.withValues(alpha: .16) : (hovered ? VyseColors.surfaceHi : VyseColors.bg),
        padding: const EdgeInsetsDirectional.only(start: 13, end: 12),
        child: Row(children: [
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              ownText(chapter.shown, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: d != null ? VyseColors.textFaint : VyseColors.text)),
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
