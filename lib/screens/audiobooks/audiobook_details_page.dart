import 'dart:ui';

import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../core/lean.dart';
import '../../data/audiobooks/audiobook_favorites.dart';
import '../../core/nav.dart' show ShellRoute;
import '../../data/audiobooks/audiobook_downloads.dart';
import '../../data/audiobooks/audiobook_player.dart';
import '../../data/downloads/downloads.dart';
import '../../data/music/music_player.dart' show fmtClock;
import '../../models/audiobook/audiobook_model.dart';
import '../../widgets/audiobook_widgets.dart';
import '../../widgets/common.dart';
import '../../widgets/music_widgets.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import '../../core/nav_sections.dart' show NavLayout;
import '../downloads/downloads_page.dart' show DownloadsPage;
import 'audiobook_player_page.dart';
import '../../widgets/ambient.dart';
import '../../core/look.dart';

/// A book: cover, author, Listen / Resume, and its chapter list.
class AudiobookDetailsPage extends StatefulWidget {
  const AudiobookDetailsPage({super.key, required this.book});
  final Audiobook book;

  @override
  State<AudiobookDetailsPage> createState() => _AudiobookDetailsPageState();
}

class _AudiobookDetailsPageState extends State<AudiobookDetailsPage> {
  final _scroll = ScrollController();
  final _p = AudiobookPlayer.instance;
  late Future<List<AudiobookChapter>> _chapters = audiobookService.getChapters(widget.book);

  /// Whether this device has Downloads.
  static bool get _keeps => NavLayout.downloadsHere;

  @override
  void initState() {
    super.initState();
    Downloads.instance.initialize();
  }

  Audiobook get b => widget.book;
  bool get _isLoaded => _p.book?.uuid == b.uuid;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _play(List<AudiobookChapter> chapters, {int? index}) async {
    if (_isLoaded && (index == null || index == _p.chapter)) {
      if (!_p.playing) await _p.toggle();
    } else {
      await _p.play(b, chapters, chapterIndex: index);
    }
    if (mounted) openAudiobookPlayer(context);
  }

  Future<void> _download(List<AudiobookChapter> chapters, {int? only}) async {
    final n = await downloadBook(b, chapters, which: only == null ? null : [only]);
    if (!mounted) return;
    showToast(
      context,
      ownText(
        only != null ? tr('Downloading {title}', {'title': chapters[only].title}) : (n == 0 ? tr('Every chapter is in Downloads') : trn(n, 'Downloading {n} chapter', 'Downloading {n} chapters')),
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      icon: Icons.download_rounded,
      onTap: _downloads,
    );
  }

  void _downloads() {
    if (mounted) Navigator.of(context).push(ShellRoute(child: const DownloadsPage()));
  }

  /// "Download", then how far it is; pressed again, Downloads.
  Widget _keep(List<AudiobookChapter> chapters) => ListenableBuilder(
    listenable: Downloads.instance,
    builder: (context, _) {
      final mine = savedBooks()[b.uuid] ?? const <DownloadItem>[];
      final done = mine.where((d) => d.state == DownloadState.done).length;
      final going = mine.any((d) => d.state == DownloadState.running || d.state == DownloadState.queued);
      final all = done >= chapters.length;
      return PillButton(
        icon: all ? Icons.download_done_rounded : (going ? Icons.downloading_rounded : Icons.download_rounded),
        label: all ? tr('Downloaded') : (going ? trn(mine.length, '{done} of {n} downloaded', '{done} of {n} downloaded', {'done': done}) : (mine.isEmpty ? tr('Download') : tr('Download the rest'))),
        onTap: all || going ? _downloads : () => _download(chapters),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 30);

    return ColoredBox(
      color: Ambient.base(context),
      child: Stack(children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: phone ? 380 : 480,
          // (cut at its foot: a blur reaches past the mask that fades it)
          child: ClipRect(child: IgnorePointer(
            // Lean (a TV): the same wash without the three off-screen buffers. Over a page of
            // one colour, a picture faded and masked away is that picture under veils of the
            // page's colour, and those are plain draws (ArtWash, Scrim).
            child: Lean.on
                ? Stack(fit: StackFit.expand, children: [
                    ArtWash(url: b.coverImage, sigma: 44, filter: ArtWash.veil(VyseColors.bg.withValues(alpha: .55))),
                    Scrim.bottom(alphas: [1, 0], stops: [0, 1]),
                  ])
                : ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (r) => const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.white, Colors.transparent],
              ).createShader(r),
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 44, sigmaY: 44),
                child: Opacity(opacity: .45, child: NetImage(url: b.coverImage)),
              ),
            ),
          )),
        ),
        PageScrollbar(
          controller: _scroll,
          child: CustomScrollView(controller: _scroll, slivers: [
            SliverPadding(
              padding: EdgeInsetsDirectional.fromSTEB(inset - 8, top, right, 12),
              sliver: SliverToBoxAdapter(
                child: Align(alignment: AlignmentDirectional.centerStart, child: BackLink(onTap: () => Navigator.of(context).maybePop())),
              ),
            ),
            SliverPadding(
              padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 30),
              sliver: SliverToBoxAdapter(
                child: Flex(
                  direction: phone ? Axis.vertical : Axis.horizontal,
                  crossAxisAlignment: phone ? CrossAxisAlignment.center : CrossAxisAlignment.end,
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Hero(tag: 'book/${b.uuid}', child: Artwork(url: b.coverImage, size: phone ? 200 : 236, radius: 12)),
                    ),
                    SizedBox(width: 30, height: phone ? 20 : 0),
                    _beside(
                      phone,
                      FadeSlideIn(
                        offset: 12,
                        child: Column(crossAxisAlignment: phone ? CrossAxisAlignment.center : CrossAxisAlignment.start, children: [
                          SourceBadge(b.source),
                          const SizedBox(height: 10),
                          ownText(b.title,
                              textAlign: phone ? TextAlign.center : TextAlign.start,
                              style: TextStyle(fontSize: phone ? 26 : 38, fontWeight: FontWeight.w800, letterSpacing: tracking(-1.1), height: leading(1.08))),
                          if (b.author != null && b.author!.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            ownText(b.author!, style: TextStyle(color: VyseColors.accent, fontWeight: FontWeight.w600, fontSize: 14)),
                          ],
                          const SizedBox(height: 20),
                          _actions(),
                        ]),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SliverPadding(padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 0), sliver: SliverToBoxAdapter(child: _chapterList())),
            SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
          ]),
        ),
      ]),
    );
  }

  /// The words: what is left of the row beside the cover; under it, as tall as they are.
  static Widget _beside(bool phone, Widget words) => phone ? words : Expanded(child: words);

  Widget _actions() => FutureBuilder<List<AudiobookChapter>>(
        future: _chapters,
        builder: (context, snap) => ListenableBuilder(
          listenable: Listenable.merge([_p, AudiobookFavorites.items]),
          builder: (context, _) {
            final chapters = snap.data ?? const <AudiobookChapter>[];
            final saved = _p.progressFor(b);
            final inList = AudiobookFavorites.has(b);
            final label = chapters.isEmpty
                ? (snap.hasError ? tr('Unavailable') : tr('Loading…'))
                : _isLoaded && _p.playing
                    ? tr('Now playing')
                    : saved != null
                        ? tr('Resume')
                        : tr('Listen');
            return Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
              PillButton(
                primary: true,
                icon: _isLoaded && _p.playing ? Icons.graphic_eq_rounded : Icons.play_arrow_rounded,
                label: label,
                onTap: chapters.isEmpty ? () {} : () => _play(chapters),
              ),
              PillButton(
                icon: inList ? Icons.bookmark_added_rounded : Icons.bookmark_add_outlined,
                label: tr(inList ? 'In My List' : 'My List'),
                onTap: () => AudiobookFavorites.toggle(b),
              ),
              if (_keeps && chapters.isNotEmpty) _keep(chapters),
              if (saved != null && chapters.isNotEmpty)
                ownText(
                  '${saved.chapterTitle ?? tr('Chapter {n}', {'n': saved.chapter + 1})} · ${fmtClock(saved.position)}',
                  style: TextStyle(fontSize: 12.5, color: VyseColors.textDim),
                ),
            ]);
          },
        ),
      );

  Widget _chapterList() => FutureBuilder<List<AudiobookChapter>>(
        future: _chapters,
        builder: (context, snap) {
          if (snap.hasError) {
            return EmptyState(
              icon: Icons.wifi_off_rounded,
              title: tr("Couldn't load chapters"),
              body: tr('This source may be down. Try again, or pick another result.'),
              action: (tr('Retry'), () => setState(() { _chapters = audiobookService.getChapters(b); })),
            );
          }
          final chapters = snap.data;
          if (chapters == null) {
            return Shimmer(
              child: Column(children: [
                for (var i = 0; i < 8; i++)
                  const Padding(padding: EdgeInsets.only(bottom: 6), child: SkeletonBox(width: double.infinity, height: 50, radius: 12)),
              ]),
            );
          }
          if (chapters.isEmpty) {
            return EmptyState(icon: Icons.headphones_rounded, title: tr('No chapters found'), body: tr('Try another result for this book.'));
          }
          return ListenableBuilder(
            listenable: Listenable.merge([_p, if (_keeps) Downloads.instance]),
            builder: (context, _) {
              final here = {for (final d in _keeps ? savedBooks()[b.uuid] ?? const <DownloadItem>[] : const <DownloadItem>[]) d.bookChapter: d};
              final current = _isLoaded ? _p.chapter : _p.progressFor(b)?.chapter;
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(trn(chapters.length, '{n} chapters', '{n} chapters'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                const SizedBox(height: 12),
                for (var i = 0; i < chapters.length; i++)
                  _ChapterTile(
                    number: i + 1,
                    title: chapters[i].title,
                    current: i == current,
                    playing: i == current && _isLoaded && _p.playing,
                    onTap: () => _play(chapters, index: i),
                    saved: here[i],
                    onDownload: _keeps ? () => _download(chapters, only: i) : null,
                  ),
              ]);
            },
          );
        },
      );
}

class _ChapterTile extends StatelessWidget {
  const _ChapterTile({required this.number, required this.title, required this.current, required this.playing, required this.onTap, this.saved, this.onDownload});
  final int number;
  final String title;
  final bool current;
  final bool playing;
  final VoidCallback onTap;

  /// It in Downloads, there or on its way.
  final DownloadItem? saved;
  final VoidCallback? onDownload;

  Widget _mark(BuildContext context) {
    final d = saved;
    final busy = d != null && (d.state == DownloadState.running || d.state == DownloadState.queued);
    if (d?.state == DownloadState.done) {
      return Tooltip(message: tr('On this device'), child: SizedBox(width: 44, height: 46, child: Icon(Icons.download_done_rounded, size: 19, color: VyseColors.accent)));
    }
    if (busy) {
      return SizedBox(
        width: 44,
        height: 46,
        child: Center(
          child: SizedBox.square(dimension: 17, child: CircularProgressIndicator(strokeWidth: 2.2, value: d.progress ?? (d.state == DownloadState.queued ? 0 : null), color: VyseColors.accent, backgroundColor: VyseColors.ink.withValues(alpha: .12))),
        ),
      );
    }
    return Pressable(
      onTap: onDownload!,
      tooltip: d == null ? tr('Download this chapter') : tr('Go on downloading'),
      focusRadius: 14,
      builder: (context, hovered, _) => SizedBox(
        width: 44,
        height: 46,
        child: Icon(d == null ? Icons.download_rounded : Icons.refresh_rounded, size: 19, color: hovered ? VyseColors.text : VyseColors.textFaint),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => onDownload == null ? _row(context) : Row(children: [Expanded(child: _row(context)), Padding(padding: const EdgeInsetsDirectional.only(start: 4, bottom: 6), child: _mark(context))]);

  Widget _row(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Pressable(
          onTap: onTap,
          builder: (context, hovered, _) => AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            decoration: Look.box(
              borderRadius: BorderRadius.circular(16),
              color: VyseColors.ink.withValues(alpha: current ? .08 : (hovered ? .06 : 0)),
            ),
            child: Row(children: [
              SizedBox(
                width: 30,
                child: playing
                    ? const Equalizer(active: true)
                    : ownText('$number', style: TextStyle(fontSize: 12.5, color: current ? VyseColors.accent : VyseColors.textFaint)),
              ),
              Expanded(
                child: ownText(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: current ? VyseColors.text : VyseColors.textSoft)),
              ),
              Icon(hovered ? Icons.play_arrow_rounded : Icons.headphones_rounded, size: 18, color: hovered ? VyseColors.text : VyseColors.textFaint),
            ]),
          ),
        ),
      );
}
