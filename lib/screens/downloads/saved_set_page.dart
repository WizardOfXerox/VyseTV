part of 'downloads_page.dart';

/// A show, a manga series or an audiobook in Downloads: its cover, what to do with all of it, and
/// its episodes or chapters. Pressing one plays (or reads) it, or pauses or carries on one that
/// isn't finished; holding OK, a right click or the three dots delete it.
class SavedSetPage extends StatefulWidget {
  const SavedSetPage({super.key, required this.setKey});
  final String setKey;

  @override
  State<SavedSetPage> createState() => _SavedSetPageState();
}

class _SavedSetPageState extends State<SavedSetPage> {
  final _scroll = ScrollController();
  String? _title, _art; // (kept for when the last of it is deleted)

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _start(SavedSet s, List<DownloadItem> parts, DownloadItem d) {
    switch (s.shelf) {
      case Shelf.audiobooks:
        unawaited(_listen(context, parts, chapter: d.bookChapter));
      case Shelf.manga:
        final ready = [for (final c in parts) if (c.state == DownloadState.done) c];
        openReader(context, manga: seriesOf(d), chapters: [for (final c in ready) chapterOf(c)], index: ready.indexOf(d));
      case Shelf.novels:
        final ready = [for (final c in parts) if (c.state == DownloadState.done) c];
        final idx = ready.indexOf(d);
        Navigator.of(context).push(
          ShellRoute(
            child: NovelReaderPage(
              novel: NovelDownloads.novelOf(d),
              source: NovelDownloads.sourceOf(d),
              chapters: [for (final c in ready) NovelDownloads.chapterOf(c)],
              initialChapterIndex: idx < 0 ? 0 : idx,
            ),
          ),
        );
      default:
        unawaited(_play(context, d));
    }
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final side = phone ? 16.0 : Layout.inset(context);
    final right = pageRight(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 34);
    return ColoredBox(
      color: Ambient.base(context),
      child: ListenableBuilder(
        listenable: Downloads.instance,
        builder: (context, _) {
          final s = savedSets(Downloads.instance.items.where((d) => setKeyOf(d) == widget.setKey)).firstOrNull;
          _title = s?.title ?? _title;
          _art = s?.cover ?? _art;
          // (a series' chapters in reading order)
          final parts = s == null ? const <DownloadItem>[] : (s.shelf == Shelf.manga ? savedSeries().values.where((l) => setKeyOf(l.first) == s.key).firstOrNull ?? s.items : s.items);
          final rows = _rows(s, parts);
          return LitBy(
            art: _art,
            child: PageScrollbar(
              controller: _scroll,
              child: CustomScrollView(
                controller: _scroll,
                slivers: [
                  SliverPadding(
                    padding: EdgeInsetsDirectional.fromSTEB(side, top, right, phone ? 18 : 28),
                    sliver: SliverToBoxAdapter(child: s == null ? SectionHeader(title: _title ?? tr('Downloads'), subtitle: tr('None of it is here now')) : _header(context, s, parts, phone)),
                  ),
                  SliverPadding(
                    padding: EdgeInsetsDirectional.fromSTEB(side, 0, right, 0),
                    sliver: SliverList.builder(
                      itemCount: rows.length,
                      itemBuilder: (context, i) => switch (rows[i]) {
                        final String season => Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 22, bottom: 10), child: ownText(season, style: Look.headingSmall)),
                        final DownloadItem d => _PartRow(
                          key: ValueKey(d.id),
                          set: s!,
                          item: d,
                          onPlay: () => _start(s, parts, d),
                          onMenu: (row, at) async {
                            final done = d.state == DownloadState.done;
                            final mobile = Platform.isAndroid || Platform.isIOS;
                            final what = await _menu(row, at, [
                              if (done) ('play', s.shelf == Shelf.manga || s.shelf == Shelf.novels ? Icons.auto_stories_rounded : Icons.play_arrow_rounded, s.shelf == Shelf.manga || s.shelf == Shelf.novels ? tr('Read') : tr('Play')),
                              if (done) ('where', mobile ? Icons.info_outline_rounded : Icons.folder_open_rounded, mobile ? tr('Where it is') : tr('Open folder')),
                              ('delete', Icons.delete_outline_rounded, done ? tr('Delete') : tr('Remove')),
                            ]);
                            if (!context.mounted) return;
                            if (what == 'play') _start(s, parts, d);
                            if (what == 'where') await _reveal(context, d.path, folder: d.isFolder);
                            if (what == 'delete') await Downloads.instance.remove(d);
                          },
                        ),
                        _ => const SizedBox.shrink(),
                      },
                    ),
                  ),
                  SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// The parts, with a heading over each season when there are several.
  List<Object> _rows(SavedSet? s, List<DownloadItem> parts) {
    if (s == null || (s.shelf != Shelf.shows && s.shelf != Shelf.anime)) return parts;
    final seasons = {for (final d in parts) episodeOf(d)?.season ?? 0};
    if (seasons.length < 2) return parts;
    final out = <Object>[];
    int? now;
    for (final d in parts) {
      final season = episodeOf(d)?.season ?? 0;
      if (season != now) out.add(season == 0 ? tr('Specials') : tr('Season {n}', {'n': season}));
      now = season;
      out.add(d);
    }
    return out;
  }

  Widget _header(BuildContext context, SavedSet s, List<DownloadItem> parts, bool phone) {
    final ready = s.ready.length, pending = s.pending;
    final chapters = s.shelf == Shelf.manga || s.shelf == Shelf.novels || s.shelf == Shelf.audiobooks;
    final author = s.shelf == Shelf.audiobooks ? (bookOf(s.first).author ?? '') : '';
    final facts = [
      if (author.isNotEmpty) author,
      chapters ? trn(s.items.length, '{n} chapter', '{n} chapters') : trn(s.items.length, '{n} episode', '{n} episodes'),
      if (bytesLabel(s.size).isNotEmpty) bytesLabel(s.size),
      if (pending.isNotEmpty) tr('{done} of {total} ready', {'done': ready, 'total': s.items.length}),
    ].join('  ·  ');
    final next = s.next;
    final code = next == null ? null : episodeOf(next);
    final seen = [for (final d in s.ready) if (SavedSet.isWatched(d)) d];
    final buttons = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (next != null)
          _Button(
            icon: s.shelf == Shelf.manga || s.shelf == Shelf.novels ? Icons.auto_stories_rounded : Icons.play_arrow_rounded,
            label: s.shelf == Shelf.manga || s.shelf == Shelf.novels
                ? tr('Read')
                : code == null
                ? tr('Play')
                : SavedSet.isHalfway(next)
                ? tr('Resume {episode}', {'episode': episodeLabel(code.season == 0 ? null : code.season, code.number)})
                : tr('Play {episode}', {'episode': episodeLabel(code.season == 0 ? null : code.season, code.number)}),
            primary: true,
            start: true,
            onTap: () => s.shelf == Shelf.audiobooks
                ? unawaited(_listen(context, parts))
                : _start(s, parts, s.shelf == Shelf.manga || s.shelf == Shelf.novels ? parts.firstWhere((d) => d.state == DownloadState.done) : next),
          ),
        if (pending.isNotEmpty)
          () {
            final (_, word, act) = _next(pending);
            final stopped = !s.moving;
            return _Button(icon: stopped ? Icons.download_rounded : Icons.pause_rounded, label: stopped ? tr('Finish downloading') : word, start: next == null, onTap: act);
          }(),
        if (seen.isNotEmpty && seen.length < s.items.length) _Button(icon: Icons.done_all_rounded, label: trn(seen.length, 'Delete {n} watched', 'Delete {n} watched'), onTap: () => _delete(context, seen, title: s.title)),
        _Round(
          icon: Icons.delete_outline_rounded,
          tooltip: s.items.length == 1 ? tr('Delete') : tr('Delete all'),
          danger: true,
          onTap: () async {
            if (await _delete(context, s.items, title: s.title) && context.mounted) unawaited(Navigator.of(context).maybePop());
          },
        ),
      ],
    );
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        ownText(s.title, maxLines: phone ? 3 : 2, overflow: TextOverflow.ellipsis, style: Look.display(phone ? 26 : 42)),
        const SizedBox(height: 10),
        ownText(facts, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: phone ? 13 : 14, height: 1.35, color: VyseColors.textDim, fontWeight: FontWeight.w500)),
        if (!phone) ...[const SizedBox(height: 22), buttons],
      ],
    );
    final art = _Art(url: s.cover, shelf: s.shelf, width: phone ? 104 : 168, height: phone ? 156 : 252, radius: Look.card);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Transform.translate(offset: Offset(-8 * onward, 0), child: BackLink(onTap: () => Navigator.of(context).maybePop())),
        SizedBox(height: phone ? 12 : 18),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [art, SizedBox(width: phone ? 16 : 30), Expanded(child: words)]),
        if (phone) ...[const SizedBox(height: 18), buttons],
      ],
    );
  }
}

/// One episode or chapter.
class _PartRow extends StatelessWidget {
  const _PartRow({super.key, required this.set, required this.item, required this.onPlay, required this.onMenu});
  final SavedSet set;
  final DownloadItem item;
  final VoidCallback onPlay;
  final _OnMenu onMenu;

  @override
  Widget build(BuildContext context) {
    final d = item, done = d.state == DownloadState.done, failed = d.state == DownloadState.failed;
    final ep = episodeOf(d);
    final title = switch (set.shelf) {
      Shelf.audiobooks => '${(d.bookChapter ?? 0) + 1}. ${d.detail}',
      Shelf.manga => [chapterOf(d).shown, ?chapterOf(d).subtitle].join(' · '),
      Shelf.novels => NovelDownloads.chapterOf(d).name,
      _ => ep == null ? (d.detail.isEmpty ? d.title : d.detail) : (ep.name.isEmpty ? tr('Episode {n}', {'n': ep.number}) : '${ep.number}. ${ep.name}'),
    };
    final isReading = set.shelf == Shelf.manga || set.shelf == Shelf.novels;
    final (icon, word, act) = done ? (isReading ? Icons.auto_stories_rounded : Icons.play_arrow_rounded, isReading ? tr('Read') : tr('Play'), onPlay) : _next([d]);
    final status = _status(d);
    final seen = done && SavedSet.isWatched(d);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: _pressed(
        context,
        onTap: act,
        onMenu: onMenu,
        builder: (context, hovered, pressed) => AnimatedContainer(
          duration: Look.quick,
          padding: const EdgeInsetsDirectional.fromSTEB(10, 10, 8, 10),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(Look.control), color: hovered ? Look.fill : Colors.transparent),
          child: Row(
            children: [
              Semantics(label: word, child: _Sign(icon, lit: hovered, strong: done)),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ownText(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14.5, height: 1.25, fontWeight: FontWeight.w600, color: seen ? VyseColors.textDim : VyseColors.text)),
                    if (status.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      ownText(status, maxLines: failed ? 2 : 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, height: 1.3, color: failed ? _redInk : VyseColors.textFaint, fontFeatures: const [FontFeature.tabularFigures()])),
                    ],
                    if (!done && !failed) ...[
                      const SizedBox(height: 7),
                      _Line(d.state == DownloadState.running && d.progress == null ? null : (d.progress ?? 0), color: SavedSet.isMoving(d) ? null : VyseColors.textFaint, height: 3),
                    ] else if (SavedSet.isHalfway(d) && d.durationMs > 0) ...[
                      const SizedBox(height: 7),
                      ConstrainedBox(constraints: const BoxConstraints(maxWidth: 220), child: _Line(d.positionMs / d.durationMs, height: 3)),
                    ],
                  ],
                ),
              ),
              if (seen) ...[const SizedBox(width: 10), Icon(Icons.check_rounded, size: 18, color: VyseColors.textFaint)],
              if (!PlatformDetector.isTV()) ...[const SizedBox(width: 6), _Dots(onTap: (at) => onMenu(context, at))],
            ],
          ),
        ),
      ),
    );
  }
}
