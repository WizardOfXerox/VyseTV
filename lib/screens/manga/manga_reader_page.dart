import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/scroll_auto_advance.dart';
import '../../core/theme.dart';
import '../../data/discord/discord_status.dart';
import '../../data/app_settings.dart';
import '../../data/downloads/downloads.dart' show Downloads;
import '../../data/manga/manga_downloads.dart' show downloadChapters;
import '../../data/manga/manga_library.dart';
import '../../data/manga/manga_quality_probe.dart';
import '../../data/manga/plugin_comics.dart';
import '../../data/merge/cross_source_merge.dart';
import '../../data/trackers/tracker_hub.dart';
import '../../data/translation/translation_service.dart';
import '../../data/translation/translation_settings.dart';
import '../../models/manga/manga.dart';
import '../../models/manga/manga_chapter.dart';
import '../../models/translation/translation_models.dart';
import '../../dpad/dpad_navigator.dart' show DpadKeyExtension;
import '../../dpad/dpad_picture.dart';
import '../../dpad/dpad_traversal.dart';
import '../../core/platform/gpu_texture_cap.dart';
import '../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../widgets/common.dart';
import '../../widgets/section_chrome.dart';
import '../profile/profile_page.dart';
import '../shell/shell.dart' show WindowBar;
import '../../widgets/liquid.dart';

enum ReaderMode { scroll, paged }

/// How a page sits on the screen. OK (Enter), or the bar's button, goes on to the next one.
enum ReaderFit {
  page('Fit page', Icons.fit_screen_rounded),
  width('Fit width', Icons.width_full_rounded),
  stretch('Stretch', Icons.aspect_ratio_rounded);

  const ReaderFit(this._label, this.icon);
  final String _label;
  String get label => tr(_label);
  final IconData icon;
}

/// Opens the reader full screen, over the rail.
Future<void> openReader(
  BuildContext context, {
  required Manga manga,
  required List<MangaChapter> chapters,
  required int index,
  int startPage = 0,
}) =>
    Navigator.of(context, rootNavigator: true).push(ShellRoute(
      child: MangaReaderPage(manga: manga, chapters: chapters, index: index, startPage: startPage),
    ));

/// Continue reading: straight into the saved chapter, at the saved page.
Future<void> resumeReading(BuildContext context, MangaProgress p) async {
  showToast(context, Text(tr('Opening {chapter}…', {'chapter': p.chapterLabel != null ? shownChapter(p.chapterLabel!) : tr('Chapter {n}', {'n': p.chapterIndex + 1})})), icon: Icons.auto_stories_rounded);
  try {
    final order = readingOrder(await chaptersOf(p.manga));
    if (!context.mounted || order.isEmpty) return;
    await openReader(context, manga: p.manga, chapters: order, index: p.indexIn(order).clamp(0, order.length - 1), startPage: p.page);
  } catch (_) {
    if (context.mounted) showToast(context, Text(tr("Couldn't load this series")), icon: Icons.error_outline_rounded);
  }
}

/// Full-screen reader with two modes: one long vertical strip, or one page at a time that you
/// flip. Tap to show / hide the bar (in page mode the left and right thirds flip).
/// Keys: ← → the page before / after (past the last page, the next chapter; before the first,
/// the chapter before at its last page), Space next, Enter changes the fit, M switches mode, Esc
/// closes.
///
/// Pages always run left to right, as the keys, the thirds and a swipe turn them: the next page
/// is the one on the right, whatever way round the app's text runs.
///
/// Only the pages near the screen are fetched and kept, each decoded at the size it is shown.
/// (It used to lay out every page of a chapter at once, at full size: on a TV box that ran
/// out of memory within a minute.)
class MangaReaderPage extends StatefulWidget {
  const MangaReaderPage({super.key, required this.manga, required this.chapters, required this.index, this.startPage = 0});
  final Manga manga;

  /// In reading order, oldest first.
  final List<MangaChapter> chapters;
  final int index;
  final int startPage;

  /// Tests hand the reader a chapter's pages (their bed has no manga source).
  @visibleForTesting
  static Future<List<String>> Function(MangaChapter chapter)? debugPages;

  @override
  State<MangaReaderPage> createState() => _MangaReaderPageState();
}

class _MangaReaderPageState extends State<MangaReaderPage> {
  static const _modeKey = 'manga.readerMode';
  static String _fitKey(ReaderMode m) => 'manga.readerFit.${m.name}';
  static ReaderMode _lastMode = ReaderMode.scroll;
  static ReaderFit? _lastScrollFit;
  static ReaderFit? _lastPagedFit;

  /// What OK goes round, in each mode. (A strip can't be stretched: its pages share a width.)
  static const _fits = {
    ReaderMode.paged: [ReaderFit.page, ReaderFit.width, ReaderFit.stretch],
    ReaderMode.scroll: [ReaderFit.width, ReaderFit.page],
  };

  /// The hint about OK is shown once a run, the first time the reader opens with a D-pad.
  static bool _hinted = false;

  final _scroll = ScrollController();

  // D-pad. The reader has the players' two states (see DpadPicture). Reading: focus rests on
  // the page and the keys read: Left and Right go a page back and on, Up and Down scroll (in
  // page mode, down a page that is wider than the screen is tall). OK changes the fit. Holding
  // OK, the Menu key, or Up at the very top brings the bar up and puts focus on its buttons;
  // Back there hides the bar and returns to the page; Back again leaves.
  late final _picture = DpadPicture(
    debugLabel: 'reader',
    ownsKey: (key) =>
        key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight ||
        ((_mode == ReaderMode.scroll || _fitPaged == ReaderFit.width) && (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown)),
    onChanged: () {
      if (mounted) setState(() {});
    },
  );

  void _enterControls() {
    if (!_chrome) setState(() => _chrome = true);
    _picture.toControls(shown: () => mounted && _chrome);
  }

  void _backKey() {
    if (_chrome && _picture.backToPicture()) {
      setState(() => _chrome = false);
      return;
    }
    _close();
  }

  PageController? _pager;

  /// Page mode, Fit width: each page scrolls down on its own.
  final _pageScrolls = <int, ScrollController>{};
  ScrollController _pageScroll(int i) => _pageScrolls.putIfAbsent(i, ScrollController.new);

  late ReaderMode _mode = _lastMode;
  late ReaderFit _fitScroll = _lastScrollFit ?? (PlatformDetector.isTV() ? ReaderFit.page : ReaderFit.width);
  late ReaderFit _fitPaged = _lastPagedFit ?? ReaderFit.page;
  ReaderFit get _fit => _mode == ReaderMode.paged ? _fitPaged : _fitScroll;
  late int _index = widget.index;
  late int _start = widget.startPage;
  late Future<List<String>> _pages = _load();
  int _count = 0;
  int _page = 0;
  bool _chrome = true;
  double _scrollFraction = 0;
  List<String> _currentUrls = const [];
  final Map<int, List<MangaTranslatedRegion>> _pageTranslations = {};
  final Set<int> _translatingPages = {};
  bool _overlayVisible = AiTranslationSettings.showMangaOverlay.value;
  double _zoom = 1.0;
  bool _crisp = false;
  final _stripZoomCtrl = TransformationController();
  bool _stripZoomed = false;
  int _activePointers = 0;
  double _stripOverscroll = 0.0;
  bool _autoAdvancing = false;
  final _prefetchedPages = <int, Future<List<String>>>{};

  static const _crispMatrix = <double>[
    1.14, 0, 0, 0, -16,
    0, 1.14, 0, 0, -16,
    0, 0, 1.14, 0, -16,
    0, 0, 0, 1, 0,
  ];

  void _prefetchNextChapter() {
    if (!_hasNext || MangaReaderPage.debugPages != null) return;
    final nextIdx = _index + 1;
    if (_prefetchedPages.containsKey(nextIdx)) return;
    if (_prefetchedPages.length >= 2) {
      _prefetchedPages.remove(_prefetchedPages.keys.first);
    }
    final fut = pagesOf(widget.chapters[nextIdx]);
    _prefetchedPages[nextIdx] = fut;
    fut.catchError((Object _) {
      _prefetchedPages.remove(nextIdx);
      return const <String>[];
    });
    // Tadami-style auto-download next N chapters while reading.
    final autoN = AppSettings.autoDownloadWhileReading.value;
    if (autoN > 0) {
      final end = math.min(widget.chapters.length, nextIdx + autoN);
      if (end > nextIdx) {
        unawaited(downloadChapters(widget.manga, widget.chapters.sublist(nextIdx, end)));
      }
    }
    // Tadami-style auto-delete chapters already read behind current position.
    if (AppSettings.autoDeleteAfterRead.value) {
      final keep = AppSettings.autoDeleteKeepSlots.value.clamp(0, 5);
      final cutoff = _index - keep;
      for (var i = 0; i < cutoff; i++) {
        final d = Downloads.instance.savedChapter(widget.chapters[i].id);
        if (d != null) unawaited(Downloads.instance.remove(d));
      }
    }
  }

  void _onStripZoomChanged() {
    final zoomed = _stripZoomCtrl.value.getMaxScaleOnAxis() > 1.02;
    if (zoomed != _stripZoomed && mounted) {
      setState(() => _stripZoomed = zoomed);
    }
  }

  void _resetStripZoom() {
    if (!_stripZoomed && _stripZoomCtrl.value.isIdentity()) return;
    _stripZoomCtrl.value = Matrix4.identity();
    if (_stripZoomed && mounted) {
      setState(() => _stripZoomed = false);
    }
  }

  void _seamlessNextChapter() {
    if (_autoAdvancing || !_hasNext || _stripZoomed) return;
    _autoAdvancing = true;
    _stripOverscroll = 0.0;
    final nextIdx = _index + 1;
    _go(nextIdx, seamless: true);
    if (mounted) {
      showToast(context, ownText(widget.chapters[nextIdx].shown), icon: Icons.skip_next_rounded);
    }
  }

  void _setZoom(double z) {
    final next = z.clamp(0.7, 2.0);
    if ((next - _zoom).abs() < 0.01) return;
    setState(() => _zoom = (next * 20).roundToDouble() / 20);
  }

  /// The colour under the progress line at the foot of the screen.
  static const _track = Color(0x8C000000);
  Timer? _saveTimer;

  // ───────── scroll mode's strip ─────────
  //
  // Every page has a height before its picture comes (its width times [_guessRatio]); once the
  // picture is in, its own. In Fit page each page is as wide as lets all of it fit the screen's
  // height, so pages of other shapes get other widths. So the strip can open on any page, and only the pages near the
  // screen are built and fetched. When a page above the one being read changes height, the
  // strip moves by as much, so the page being read stays put.

  static const _guessRatio = 1.45; // a manga page's height to its width
  static const _endH = 260.0; // the card after the last page
  final _ratio = <int, double>{}; // pages whose picture is in: height to width
  final _broken = <int>{};
  final _retryTokens = <int, int>{};
  double _stripW = 0; // the strip at its widest (set by build)
  double _viewH = 0;
  double _padTop = 0;

  /// Whether the strip is where it opens (the saved page). Until it is, its pictures wait: the
  /// pages it lays out first are not fetched for nothing.
  bool _placed = false;

  double _w(int i) => _fitScroll == ReaderFit.page ? math.min(_stripW, _viewH / (_ratio[i] ?? _guessRatio)) : _stripW;
  double _h(int i) => i >= _count ? _endH : _w(i) * (_broken.contains(i) ? .6 : (_ratio[i] ?? _guessRatio));

  double _startOf(int i) {
    var y = _padTop;
    for (var j = 0; j < i && j < _count; j++) {
      y += _h(j);
    }
    return y;
  }

  /// The page at the reading line, a third of the way down the screen.
  int _pageAt(double pixels, double viewport) {
    final line = pixels + viewport * .35;
    var y = _padTop;
    for (var i = 0; i < _count; i++) {
      y += _h(i);
      if (y > line) return i;
    }
    return math.max(0, _count - 1);
  }

  /// Where the strip stands to show page [i] from its top ([_count]: the end card): under the
  /// bar while it shows, at the top of the screen when it doesn't.
  double _offsetFor(int i) => i <= 0 ? 0 : math.max(0.0, _startOf(i) - (_chrome ? _padTop : 0));

  // ───────── keys ─────────

  /// The key being handled is a held key's repeat: it reads on, but never changes chapter or
  /// opens the bar (a held Right used to run through chapter after chapter).
  bool _repeat = false;

  /// A held key moves in steps, not glides: each repeat would start a glide over from where
  /// the last had got to, and the page barely moved. Pages go by about six a second.
  DateTime _lastHeldStep = DateTime.fromMillisecondsSinceEpoch(0);
  bool _heldStepDue() {
    final now = clock.now();
    if (now.difference(_lastHeldStep) < const Duration(milliseconds: 160)) return false;
    _lastHeldStep = now;
    return true;
  }

  /// OK: a short press changes the fit, a long one brings the bar up.
  bool _okDown = false;
  bool _okHeld = false;
  Timer? _okHold;

  KeyEventResult _earlyKey(KeyEvent e) {
    if (!mounted) return KeyEventResult.ignored;
    _repeat = e is KeyRepeatEvent;
    final ok = e.logicalKey.isSelectKey;
    if (ok && _okDown) {
      // the rest of a press that began on the page stays the page's, wherever focus went
      if (e is KeyUpEvent) {
        _okDown = false;
        _okHold?.cancel();
        if (!_okHeld) _cycleFit();
      }
      return KeyEventResult.handled;
    }
    if (!ok || e is! KeyDownEvent || !_picture.onPicture || !(ModalRoute.of(context)?.isCurrent ?? false)) return KeyEventResult.ignored;
    _okDown = true;
    _okHeld = false;
    _okHold?.cancel();
    _okHold = Timer(const Duration(milliseconds: 450), () {
      if (!mounted || !_okDown) return;
      _okHeld = true;
      _enterControls();
    });
    return KeyEventResult.handled;
  }

  /// Arrows that scroll (on a TV): down tucks the bar away, as a finger does, and up brings it
  /// back.
  void _barForKeys(bool show) {
    if (DpadPicture.dpad && show != _chrome) setState(() => _chrome = show);
  }

  @override
  void initState() {
    super.initState();
    _picture.attach();
    FocusManager.instance.addEarlyKeyEventHandler(_earlyKey);
    _restoreMode();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _hinted || !DpadPicture.dpad) return;
      _hinted = true;
      showToast(context, Text(tr('OK changes the fit. Hold OK for the menu.')), icon: Icons.settings_remote_rounded);
    });
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_earlyKey);
    _okHold?.cancel();
    _saveTimer?.cancel();
    _save();
    DiscordStatus.reading.hide(this);
    _scroll.dispose();
    _stripZoomCtrl.dispose();
    _pager?.dispose();
    for (final c in _pageScrolls.values) {
      c.dispose();
    }
    _picture.dispose();
    super.dispose();
  }

  Future<void> _restoreMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = ReaderMode.values.asNameMap()[prefs.getString(_modeKey)];
      final fits = ReaderFit.values.asNameMap();
      final scroll = fits[prefs.getString(_fitKey(ReaderMode.scroll))];
      final paged = fits[prefs.getString(_fitKey(ReaderMode.paged))];
      if (!mounted) return;
      if (saved != null && saved != _mode) _switchMode(saved, persist: false);
      if (scroll != null && _fits[ReaderMode.scroll]!.contains(scroll)) _setFit(ReaderMode.scroll, scroll, persist: false);
      if (paged != null && _fits[ReaderMode.paged]!.contains(paged)) _setFit(ReaderMode.paged, paged, persist: false);
    } catch (_) {}
  }

  /// Which load is the latest: one overtaken (the chapter changed again while it came) leaves
  /// the count, the page and the pager to the latest.
  int _loads = 0;

  Future<List<String>> _load() async {
    final load = ++_loads;
    _ratio.clear();
    _broken.clear();
    _retryTokens.clear();
    _placed = false;
    _pageTranslations.clear();
    _translatingPages.clear();
    List<String> pages;
    try {
      final prefetched = MangaReaderPage.debugPages == null ? _prefetchedPages.remove(_index) : null;
      final fetched = await (prefetched ?? MangaReaderPage.debugPages?.call(_chapter) ?? pagesOf(_chapter));
      pages = pageOrder(fetched);
      if (pages.isEmpty && MangaReaderPage.debugPages == null) {
        final failover = await _tryMirrorFailover(_chapter);
        if (failover != null) pages = pageOrder(failover);
      }
    } catch (_) {
      if (MangaReaderPage.debugPages != null) rethrow;
      final failover = await _tryMirrorFailover(_chapter);
      if (failover == null || failover.isEmpty) rethrow;
      pages = pageOrder(failover);
    }
    if (!mounted || load != _loads) return pages;
    // (the bar's count is the reader's own: built again, it says the page)
    setState(() {
      _currentUrls = pages;
      _count = pages.length;
      _autoAdvancing = false;
      _stripOverscroll = 0.0;
      // (below 0: the chapter was turned back into, and opens at its last page)
      _page = _start < 0 ? math.max(0, pages.length - 1) : _start.clamp(0, math.max(0, pages.length - 1));
      _pager?.dispose();
      _pager = PageController(initialPage: _page);
    });
    _save();
    if (MangaReaderPage.debugPages == null && pages.isNotEmpty) {
      unawaited(_checkSharperCopy(load, _chapter, pages));
    }
    return pages;
  }

  /// KuroKomik-style mirror failover: when the active chapter returns empty or fails,
  /// checks linked alternate sources (or exact-title candidates) for the same chapter number.
  Future<List<String>?> _tryMirrorFailover(MangaChapter target) async {
    try {
      if (!MergedMangaLinks.isReady) await MergedMangaLinks.reload();
      var candidates = MergedMangaLinks.linksFor(widget.manga.id);
      if (candidates.isEmpty) {
        final found = await MergedMangaLinks.searchCandidates(widget.manga).timeout(const Duration(seconds: 7));
        final wantNorm = normalizeTitleKey(widget.manga.title);
        candidates = [
          for (final m in found)
            if (normalizeTitleKey(m.title) == wantNorm) m,
        ];
      }
      final wantNum = target.number;
      for (final alt in candidates.take(4)) {
        try {
          final altChapters = await chaptersOf(alt).timeout(const Duration(seconds: 6));
          MangaChapter? match;
          for (final c in altChapters) {
            if (wantNum != null && c.number == wantNum) {
              match = c;
              break;
            }
            if (c.shown.toLowerCase() == target.shown.toLowerCase()) {
              match = c;
              break;
            }
          }
          if (match == null) continue;
          final altPages = await pagesOf(match).timeout(const Duration(seconds: 8));
          if (altPages.isEmpty) continue;
          if (mounted) {
            showToast(context, ownText('${mangaSourceName(alt)}: ${target.shown}'), icon: Icons.swap_horiz_rounded);
          }
          return altPages;
        } catch (_) {}
      }
    } catch (_) {}
    return null;
  }

  /// KuroKomik-style `lookForSharper`: samples up to 2 panel widths on linked mirrors and
  /// remembers any `>= 1.2x` wider copy for this series.
  Future<void> _checkSharperCopy(int load, MangaChapter target, List<String> currentPages) async {
    try {
      await Future.wait([
        if (!MergedMangaLinks.isReady) MergedMangaLinks.reload(),
        BestMangaCopyStore.load(),
      ]);
      final linked = MergedMangaLinks.linksFor(widget.manga.id);
      if (linked.isEmpty || load != _loads || !mounted) return;
      final seriesKey = normalizeTitleKey(widget.manga.title);
      final currentWidth = await probeChapterPanelWidth(currentPages, headersFor: pictureHeaders);
      if (currentWidth <= 0 || load != _loads || !mounted) return;
      final wantNum = target.number;
      SharperCopyMatch? best;
      for (final alt in linked.take(3)) {
        if (load != _loads || !mounted) return;
        try {
          final altChapters = await chaptersOf(alt).timeout(const Duration(seconds: 6));
          MangaChapter? match;
          for (final c in altChapters) {
            if (wantNum != null && c.number == wantNum) {
              match = c;
              break;
            }
          }
          if (match == null) continue;
          final altPages = await pagesOf(match).timeout(const Duration(seconds: 7));
          if (altPages.isEmpty) continue;
          final altWidth = await probeChapterPanelWidth(altPages, headersFor: pictureHeaders);
          if (shouldUpgradeSource(currentWidth, altWidth) && (best == null || altWidth > best.candidateWidth)) {
            best = SharperCopyMatch(
              sourceName: mangaSourceName(alt),
              sourceKey: mangaSourceKey(alt),
              currentWidth: currentWidth,
              candidateWidth: altWidth,
              panels: altPages,
            );
          }
        } catch (_) {}
      }
      if (best != null && load == _loads && mounted) {
        await BestMangaCopyStore.remember(seriesKey, best.sourceKey);
        final nearTop = _mode == ReaderMode.paged
            ? _page == 0
            : (!_scroll.hasClients || _scroll.position.pixels < _viewH * 0.6);
        if (nearTop && best.panels.isNotEmpty) {
          final swapped = pageOrder(best.panels);
          if (mounted && load == _loads) {
            setState(() {
              _currentUrls = swapped;
              _count = swapped.length;
              _pages = Future.value(swapped);
              _ratio.clear();
              _broken.clear();
              _retryTokens.clear();
            });
            showToast(
              context,
              ownText('${best.sourceName} (${best.candidateWidth}px vs ${best.currentWidth}px)'),
              icon: Icons.hd_rounded,
            );
          }
        } else if (mounted) {
          showToast(
            context,
            ownText('${best.sourceName} (${best.candidateWidth}px vs ${best.currentWidth}px)'),
            icon: Icons.hd_rounded,
          );
        }
      }
    } catch (_) {}
  }

  Future<void> _translateCurrentPage() async {
    final idx = _page;
    if (idx < 0 || idx >= _currentUrls.length || _translatingPages.contains(idx)) return;
    final url = _currentUrls[idx];
    final existing = _pageTranslations[idx];
    if (existing != null && existing.isNotEmpty) {
      setState(() => _overlayVisible = !_overlayVisible);
      return;
    }

    setState(() => _translatingPages.add(idx));
    try {
      Uint8List? localBytes;
      Map<String, String>? headers;
      if (url.startsWith('file:')) {
        localBytes = await File.fromUri(Uri.parse(url)).readAsBytes();
      } else {
        headers = pictureHeaders(url);
      }

      final result = await AiTranslationService.instance.translateMangaPage(
        pageUrl: url,
        imageBytes: localBytes,
        headers: headers,
      );
      if (!mounted) return;
      switch (result) {
        case MangaPageTranslationSuccess(:final regions):
          setState(() {
            _pageTranslations[idx] = regions;
            _overlayVisible = true;
          });
          if (regions.isEmpty) {
            showToast(context, Text(tr('No readable speech bubbles detected on this page')), icon: Icons.translate_rounded);
          }
        case MangaPageTranslationMissingConfig():
          await showVyseDialog<void>(
            context: context,
            builder: (ctx) => VyseAlertDialog(
              backgroundColor: VyseColors.surfaceHi,
              title: Text(tr('Vision Provider Required')),
              content: Text(
                tr('Manga bubble translation requires an image-capable AI provider (Gemini, OpenAI, OpenRouter, Mistral Vision, NVIDIA NIM, or Ollama Vision). Configure an API key or endpoint in AI Translation settings.'),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(tr('Cancel'))),
                FilledButton(
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    Navigator.of(context).push(ShellRoute(child: const ProfilePage(translation: true)));
                  },
                  child: Text(tr('Open AI Settings')),
                ),
              ],
            ),
          );
        case MangaPageTranslationFailure(:final message):
          showToast(context, ownText(message), icon: Icons.error_outline_rounded);
      }
    } finally {
      if (mounted) setState(() => _translatingPages.remove(idx));
    }
  }

  MangaChapter get _chapter => widget.chapters[_index];
  bool get _hasPrev => _index > 0;
  bool get _hasNext => _index < widget.chapters.length - 1;

  // ───────── progress ─────────

  void _save() {
    MangaHistory.save(widget.manga, _index, _page, widget.chapters).catchError((Object _) {});
    if (_count > 0 && _page >= math.max(0, _count - 2)) {
      final num? ch = chapterNumber(_chapter);
      if (ch != null && ch >= 1) {
        TrackerHub.mangaChapterFinished(widget.manga.id, widget.manga.title, ch.floor());
      }
    }
    _discord();
    // on its last page, the chapter is read: your AniList manga list hears (data/trackers)
    if (_count > 0 && _page >= _count - 1) {
      TrackerHub.mangaChapterRead(mangaId: widget.manga.id, title: widget.manga.title, chapter: chapterNumber(_chapter));
    }
  }

  // ───────── Discord ─────────

  final _openedAt = DateTime.now();

  /// Your Discord status, on a computer: the series, its chapter and the page (data/discord).
  /// Never by name when it is tagged as adult.
  void _discord() {
    if (!DiscordStatus.here || !mounted) return;
    final m = widget.manga;
    final adult = m.tags.any((t) => RegExp(r'hentai|adult|smut|erotic|pornographic|18\+', caseSensitive: false).hasMatch(t));
    DiscordStatus.reading.show(
      this,
      NowReading(
        title: m.title,
        image: discordImage(m.cover),
        chapter: _chapter.label,
        page: _count > 0 ? _page + 1 : 0,
        pages: _count,
        adult: adult,
        since: _openedAt,
      ),
    );
  }

  void _saveSoon() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 1200), _save);
  }

  void _setPage(int p) {
    if (p == _page) return;
    setState(() => _page = p);
    _saveSoon();
  }

  // ───────── navigation ─────────

  /// Opens chapter [index] at its first page; [atEnd], at its last (a page turned back from the
  /// first page of the chapter after it).
  void _go(int index, {bool atEnd = false, bool seamless = false}) {
    if (index < 0 || index >= widget.chapters.length) return;
    _saveTimer?.cancel();
    _save();
    _resetStripZoom();
    final old = Map.of(_pageScrolls);
    _pageScrolls.clear();
    setState(() {
      _index = index;
      _start = atEnd ? -1 : 0;
      _page = 0;
      _count = 0;
      _scrollFraction = 0;
      _stripOverscroll = 0.0;
      if (!seamless) _chrome = true;
      _pages = _load();
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    // (once the old chapter's pages are gone)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final c in old.values) {
        c.dispose();
      }
    });
  }

  void _switchMode(ReaderMode m, {bool persist = true}) {
    if (m == _mode) return;
    _lastMode = m;
    setState(() {
      _mode = m;
      if (m == ReaderMode.paged) {
        _pager?.dispose();
        _pager = PageController(initialPage: _page);
      } else {
        _placed = false; // the strip opens on the page that was showing
      }
    });
    if (persist) {
      SharedPreferences.getInstance().then((p) => p.setString(_modeKey, m.name)).catchError((Object _) => false);
      showToast(context, ownText(m == ReaderMode.paged ? tr('Page mode') : tr('Scroll mode')),
          icon: m == ReaderMode.paged ? Icons.auto_stories_rounded : Icons.view_day_rounded);
    }
  }

  /// OK (Enter), or the bar's button: the next fit for this mode.
  void _cycleFit() {
    final list = _fits[_mode]!;
    _setFit(_mode, list[(list.indexOf(_fit) + 1) % list.length]);
  }

  void _setFit(ReaderMode mode, ReaderFit f, {bool persist = true}) {
    final was = mode == ReaderMode.paged ? _fitPaged : _fitScroll;
    if (was == f) return;
    // the strip keeps the page being read, and how far down it you were
    (int, double)? anchor;
    if (mode == ReaderMode.scroll && _mode == ReaderMode.scroll && _placed && _scroll.hasClients && _count > 0) {
      final p = _scroll.position;
      final cur = _pageAt(p.pixels, p.viewportDimension);
      anchor = (cur, ((p.pixels - _startOf(cur)) / _h(cur)).clamp(0.0, 1.0));
    }
    setState(() {
      if (mode == ReaderMode.paged) {
        _fitPaged = _lastPagedFit = f;
      } else {
        _fitScroll = _lastScrollFit = f;
      }
    });
    if (anchor != null) {
      final (cur, into) = anchor;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scroll.hasClients) return;
        final p = _scroll.position;
        p.jumpTo((cur == 0 && into == 0 ? 0.0 : _startOf(cur) + into * _h(cur)).clamp(0.0, p.maxScrollExtent));
      });
    }
    if (persist) {
      SharedPreferences.getInstance().then((p) => p.setString(_fitKey(mode), f.name)).catchError((Object _) => false);
      showToast(context, ownText(f.label), icon: f.icon);
    }
  }

  /// [key]: from a key, not a tap (a held key's repeats turn pages but never the chapter).
  void _flip(int dir, {bool key = false}) {
    final pager = _pager;
    // (nothing while a chapter comes: [_count] is 0 then, and every turn read as past its end)
    if (pager == null || !pager.hasClients || _count == 0) return;
    final held = key && _repeat;
    if (held && !_heldStepDue()) return;
    final target = (pager.page?.round() ?? _page) + dir;
    if (target < 0) {
      if (_hasPrev && !held) _go(_index - 1, atEnd: true);
      return;
    }
    if (target > _count) {
      if (_hasNext && !held) _go(_index + 1);
      return;
    }
    if (held) {
      pager.jumpToPage(target);
    } else {
      pager.animateToPage(target, duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic);
    }
  }

  /// Scrolls by [f] screens: glides, or for a held key's repeat steps (a smaller step, about
  /// three screens a second).
  void _scrollBy(double f) {
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    if (f > 0 && !_repeat && _hasNext && _placed && !_stripZoomed && p.pixels >= p.maxScrollExtent - 4.0) {
      _seamlessNextChapter();
      return;
    }
    if (_repeat) {
      _scroll.jumpTo((p.pixels + p.viewportDimension * f.sign * .15).clamp(0.0, p.maxScrollExtent));
      return;
    }
    _scroll.animateTo((p.pixels + p.viewportDimension * f).clamp(0.0, p.maxScrollExtent),
        duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic);
  }

  void _glide(double to) {
    if (!_scroll.hasClients) return;
    final at = to.clamp(0.0, _scroll.position.maxScrollExtent);
    if (_repeat) {
      _scroll.jumpTo(at);
    } else {
      _scroll.animateTo(at, duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic);
    }
  }

  /// Scroll mode, Left and Right: on to the next page's top; back to the top of this one, then
  /// to the one before. Right on the end card is the next chapter; Left at the top of the first
  /// page the chapter before, at its last page. (Turning pages tucks the bar away, either way.)
  void _stepPage(int dir) {
    if (!_scroll.hasClients || _count == 0) return;
    if (_repeat && !_heldStepDue()) return;
    final p = _scroll.position;
    final cur = _pageAt(p.pixels, p.viewportDimension);
    _barForKeys(false);
    if (dir > 0) {
      if (p.pixels >= p.maxScrollExtent - 2) {
        if (_hasNext && !_repeat) _go(_index + 1);
        return;
      }
      _glide(_offsetFor(cur + 1)); // (cur + 1 == _count: the end card)
      return;
    }
    final here = _offsetFor(cur);
    if (p.pixels > here + 4) return _glide(here);
    if (cur == 0) {
      if (_hasPrev && !_repeat) _go(_index - 1, atEnd: true);
      return;
    }
    _glide(_offsetFor(cur - 1));
  }

  /// Scroll mode, Up and Down. Up at the very top brings the bar up.
  void _scrollKey(int dir) {
    if (!_scroll.hasClients) return;
    if (dir < 0 && _scroll.position.pixels <= 0) {
      if (!_repeat) _enterControls();
      return;
    }
    _barForKeys(dir < 0);
    _scrollBy(dir * .35);
  }

  /// Page mode, Up and Down. In Fit width they go down the page (Down at its foot turns it);
  /// otherwise, and Up at the top, they bring the bar up.
  void _pagedKey(int dir) {
    if (_fitPaged == ReaderFit.width) {
      final c = _pageScrolls[_pager?.page?.round() ?? _page];
      if (c != null && c.hasClients) {
        final p = c.position;
        if (dir > 0 ? p.pixels < p.maxScrollExtent - 1 : p.pixels > 1) {
          if (_repeat) {
            c.jumpTo((p.pixels + dir * p.viewportDimension * .15).clamp(0.0, p.maxScrollExtent));
          } else {
            c.animateTo((p.pixels + dir * p.viewportDimension * .35).clamp(0.0, p.maxScrollExtent),
                duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic);
          }
          return;
        }
        if (dir > 0) {
          if (!_repeat) _flip(1, key: true);
          return;
        }
      }
    }
    if (!_repeat) _enterControls();
  }

  void _close() => Navigator.of(context).maybePop();

  // ───────── scroll mode ─────────

  /// Puts the strip on the page it opens on, once it is laid out, and lets its pictures come.
  void _place() {
    if (_placed || !mounted || _mode != ReaderMode.scroll) return;
    if (_scroll.hasClients) {
      final p = _scroll.position;
      p.jumpTo(_offsetFor(_page).clamp(0.0, p.maxScrollExtent));
    }
    setState(() => _placed = true);
  }

  /// A page's picture came ([size]) or failed (null).
  void _pageIn(int i, Size? size) {
    if (!mounted || i >= _count) return;
    final before = _h(i);
    if (size == null) {
      if (!_broken.add(i)) return;
    } else {
      if (size.width <= 0 || size.height <= 0) return;
      final r = size.height / size.width;
      final had = _ratio[i];
      if (had != null && (had - r).abs() < .0005 && !_broken.contains(i)) return;
      _ratio[i] = r;
      _broken.remove(i);
    }
    final delta = _h(i) - before;
    setState(() {});
    // a page above the one being read changed height: move with it
    if (delta != 0 && _mode == ReaderMode.scroll && _scroll.hasClients && i < _page) {
      final p = _scroll.position;
      p.jumpTo(math.max(0.0, p.pixels + delta));
    }
  }

  Future<void> _retryPage(int i, String url, {double? decodeWidth, Size? pagedBox}) async {
    if (!url.startsWith('file:')) {
      try {
        await DefaultCacheManager().removeFile(url);
      } catch (_) {}
    }
    try {
      if (decodeWidth != null) {
        await _sized(url, width: decodeWidth).evict();
      }
      if (pagedBox != null) {
        await _pagedImage(url, pagedBox).evict();
      }
      await mangaPicture(url).evict();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _broken.remove(i);
      _retryTokens[i] = (_retryTokens[i] ?? 0) + 1;
    });
  }

  Future<void> _openChapters() async {
    final picked = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: VyseColors.surfaceHi,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _MangaChaptersSheet(chapters: widget.chapters, current: _index),
    );
    if (picked != null && picked != _index && mounted) {
      _go(picked);
    }
  }

  void _onStripPointerSignal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent || !_hasNext || _stripZoomed || !_placed || !_scroll.hasClients) return;
    final pos = _scroll.position;
    if (!pos.hasContentDimensions) return;
    _stripOverscroll = nextEndScrollAccum(
      current: _stripOverscroll,
      pixels: pos.pixels,
      maxScrollExtent: pos.maxScrollExtent,
      delta: e.scrollDelta.dy,
    );
    if (_stripOverscroll >= endScrollAdvanceThreshold) {
      _seamlessNextChapter();
    }
  }

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0) return false;
    if (n is OverscrollNotification && n.overscroll > 0 && _hasNext && !_stripZoomed && _placed) {
      _stripOverscroll = nextEndScrollAccum(
        current: _stripOverscroll,
        pixels: n.metrics.pixels,
        maxScrollExtent: n.metrics.maxScrollExtent,
        delta: n.overscroll,
      );
      if (_stripOverscroll >= endScrollAdvanceThreshold) {
        _seamlessNextChapter();
      }
      return false;
    }
    if (n is ScrollUpdateNotification || n is ScrollEndNotification) {
      final m = n.metrics;
      final f = m.maxScrollExtent <= 0 ? 0.0 : (m.pixels / m.maxScrollExtent).clamp(0.0, 1.0);
      if ((f - _scrollFraction).abs() > .002) setState(() => _scrollFraction = f);
      if (shouldResetEndScroll(pixels: m.pixels, maxScrollExtent: m.maxScrollExtent)) _stripOverscroll = 0.0;
      if (f > 0.65 || (m.maxScrollExtent - m.pixels) < (_viewH * 4.0 * GpuTextureCap.scrollCacheExtentFactor)) {
        _prefetchNextChapter();
      }
      if (_placed) _setPage(_pageAt(m.pixels, m.viewportDimension));
      // Scrolling down tucks the bar away; scrolling up brings it back.
      if (n is ScrollUpdateNotification && n.dragDetails != null) {
        final down = (n.scrollDelta ?? 0) > 0;
        if (down && _chrome && m.pixels > 80) {
          setState(() => _chrome = false);
          _picture.toPicture(); // the bar's buttons are gone: focus is the page's again
        }
        if (!down && !_chrome) setState(() => _chrome = true);
      }
    }
    return false;
  }

  // ───────── build ─────────

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final size = MediaQuery.sizeOf(context);
    final widthFit = phone ? size.width : size.width.clamp(0.0, 900.0);
    final top = Layout.windowChrome(context);
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    final compactBar = phone || size.width < 760;
    _stripW = (widthFit * _zoom).clamp(240.0, size.width);
    _viewH = size.height;
    _padTop = top + (compactBar ? 74 : 70);
    final paged = _mode == ReaderMode.paged;
    final progress = paged ? (_count == 0 ? 0.0 : (_page + 1) / _count) : _scrollFraction;

    return CallbackShortcuts(
      bindings: {
        // Back: Escape, a remote's Back, a controller's B. Held, it is still one Back.
        const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false): _backKey,
        const SingleActivator(LogicalKeyboardKey.goBack, includeRepeats: false): _backKey,
        const SingleActivator(LogicalKeyboardKey.browserBack, includeRepeats: false): _backKey,
        const SingleActivator(LogicalKeyboardKey.gameButtonB, includeRepeats: false): _backKey,
        const SingleActivator(LogicalKeyboardKey.keyM): () => _switchMode(paged ? ReaderMode.scroll : ReaderMode.paged),
        const SingleActivator(LogicalKeyboardKey.equal): () => _setZoom(_zoom + 0.15),
        const SingleActivator(LogicalKeyboardKey.minus): () => _setZoom(_zoom - 0.15),
        const SingleActivator(LogicalKeyboardKey.digit0): () => _setZoom(1.0),
        const SingleActivator(LogicalKeyboardKey.space): () => paged ? _flip(1) : _scrollBy(.85),
        const SingleActivator(LogicalKeyboardKey.pageDown): () => paged ? _flip(1) : _scrollBy(.85),
        const SingleActivator(LogicalKeyboardKey.pageUp): () => paged ? _flip(-1) : _scrollBy(-.85),
        // With focus on the page the arrows read (and OK changes the fit: see _earlyKey). With
        // focus on the bar's buttons they move between the buttons.
        if (_picture.onPicture) ...{
          const SingleActivator(LogicalKeyboardKey.arrowRight): () => paged ? _flip(1, key: true) : _stepPage(1),
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () => paged ? _flip(-1, key: true) : _stepPage(-1),
          // a remote has no Space or Page Down: Up and Down scroll
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => paged ? _pagedKey(1) : _scrollKey(1),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => paged ? _pagedKey(-1) : _scrollKey(-1),
          const SingleActivator(LogicalKeyboardKey.contextMenu, includeRepeats: false): _enterControls,
          const SingleActivator(LogicalKeyboardKey.gameButtonX, includeRepeats: false): _enterControls,
        },
      },
      child: Focus(
        focusNode: _picture.node,
        autofocus: true,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(children: [
            FutureBuilder<List<String>>(
              future: _pages,
              builder: (context, snap) {
                if (snap.hasError) {
                  return EmptyState(
                    icon: Icons.broken_image_outlined,
                    title: tr("Couldn't load this chapter"),
                    body: tr('Check your connection and try again.'),
                    action: (tr('Retry'), () => setState(() {
                          _pages = _load();
                        })),
                  );
                }
                // (and not the chapter before's pages, kept by the builder, while the next comes)
                if (!snap.hasData || snap.connectionState != ConnectionState.done) {
                  return Center(
                    child: SizedBox.square(dimension: 28, child: CircularProgressIndicator(strokeWidth: 2.4, color: VyseColors.accent)),
                  );
                }
                final pages = snap.data!;
                final reader = paged ? _pagedView(pages, top) : _scrollView(pages, top);
                if (!_crisp) return reader;
                return ColorFiltered(colorFilter: const ColorFilter.matrix(_crispMatrix), child: reader);
              },
            ),
            AnimatedPositioned(
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              top: _chrome ? 0 : -(top + 96),
              left: 0,
              right: 0,
              // slid out of view, its buttons are shut to focus too
              child: ExcludeFocus(excluding: !_chrome, child: _bar(top, compact: compactBar)),
            ),
            if (compactBar)
              AnimatedPositioned(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                bottom: _chrome ? 0 : -(bottom + 96),
                left: 0,
                right: 0,
                child: ExcludeFocus(excluding: !_chrome, child: _bottomDock(bottom)),
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              // On a dark track the width of the screen: in page mode the line lies on the black
              // under the page, but a strip's pages reach the foot of the screen, and over a page
              // it hardly showed (a tester read in scroll mode and saw it only in page mode). The
              // dark part is what is left to read.
              child: Container(
                height: 3,
                color: _track,
                alignment: Alignment.centerLeft,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  height: 3,
                  width: size.width * progress,
                  decoration: BoxDecoration(
                    color: VyseColors.accent,
                  ),
                ),
              ),
            ),
            if (isDesktopNative) Positioned(top: 0, left: 0, right: 0, child: DpadRegion(node: _picture.windowBar, child: const WindowBar())),
          ]),
        ),
      ),
    );
  }

  /// A page's picture, decoded no larger than the device's dynamically probed [GpuTextureCap]
  /// limits (preventing native Mali/Vulkan texture allocation SIGSEGVs on tall webtoon strips).
  static ImageProvider _sized(String url, {required double width, double? height}) {
    final capW = GpuTextureCap.maxTextureWidth.toDouble();
    final capH = GpuTextureCap.maxTextureHeight.toDouble();
    final effW = math.min(math.max(1.0, width), capW);
    final effH = height == null ? capH : math.min(math.max(1.0, height), capH);
    return ResizeImage(
      // (a plugin's pages may need their site's headers; some sites' pages come cut up)
      mangaPicture(url),
      width: effW.round(),
      height: effH.round(),
      policy: ResizeImagePolicy.fit,
    );
  }

  Widget _scrollView(List<String> pages, double top) => Listener(
        onPointerSignal: _onStripPointerSignal,
        onPointerDown: (_) => setState(() => _activePointers++),
        onPointerUp: (_) => setState(() => _activePointers = math.max(0, _activePointers - 1)),
        onPointerCancel: (_) => setState(() => _activePointers = math.max(0, _activePointers - 1)),
        child: GestureDetector(
          onTap: () => setState(() => _chrome = !_chrome),
          onDoubleTap: _stripZoomed ? _resetStripZoom : null,
          child: InteractiveViewer(
            transformationController: _stripZoomCtrl,
            minScale: 1.0,
            maxScale: 3.5,
            panEnabled: _stripZoomed || _activePointers >= 2,
            scaleEnabled: true,
            onInteractionUpdate: (_) => _onStripZoomChanged(),
            onInteractionEnd: (_) => _onStripZoomChanged(),
            child: NotificationListener<ScrollNotification>(
              onNotification: _onScroll,
              child: Builder(builder: (context) {
                if (!_placed) SchedulerBinding.instance.addPostFrameCallback((_) => _place());
                final dpr = MediaQuery.devicePixelRatioOf(context);
                final screenful = MediaQuery.sizeOf(context).height; // (the reader fills the window)
                return ListView.builder(
                  key: ValueKey('scroll/$_index'),
                  controller: _scroll,
                  physics: _activePointers >= 2 ? const NeverScrollableScrollPhysics() : null,
                  padding: EdgeInsets.only(top: _padTop, bottom: 40),
                  // the next screenful is fetched before it is reached (a screenful in pixels: the
                  // webOS build's Flutter has no ScrollCacheExtent.viewport, see core/compat.dart)
                  // ignore: deprecated_member_use
                  cacheExtent: screenful * GpuTextureCap.scrollCacheExtentFactor,
                  itemCount: pages.length + 1,
                  itemExtentBuilder: (i, _) => i <= pages.length ? _h(i) : null,
                  itemBuilder: (context, i) => i == pages.length
                      ? Center(child: SizedBox(width: math.min(math.max(_w(0), 320), 520), child: _endCard()))
                      : Center(
                          child: SizedBox(
                            width: _w(i),
                            child: _StripPage(
                              key: ValueKey('strip/$_index/$i'),
                              url: pages[i],
                              // (the same width for every page, so none is decoded twice: in Fit page
                              // as wide as a page a little wider than usual would be)
                              decodeWidth: math.max(1, (MediaQuery.sizeOf(context).width * dpr).round()),
                              number: i + 1,
                              load: _placed,
                              retryToken: _retryTokens[i] ?? 0,
                              onRetry: () => _retryPage(
                                i,
                                pages[i],
                                decodeWidth: math.max(1, (MediaQuery.sizeOf(context).width * dpr).round()).toDouble(),
                              ),
                              onSize: (s) => _pageIn(i, s),
                              regions: _overlayVisible ? _pageTranslations[i] : null,
                            ),
                          ),
                        ),
                );
              }),
            ),
          ),
        ),
      );

  ImageProvider _pagedImage(String url, Size box) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return switch (_fitPaged) {
      ReaderFit.width => _sized(url, width: box.width * dpr),
      // (with room to zoom in twice before it softens)
      ReaderFit.page => _sized(url, width: box.width * dpr * 2, height: box.height * dpr * 2),
      ReaderFit.stretch => _sized(url, width: box.width * dpr, height: box.height * dpr),
    };
  }

  Widget _pagedPage(String url, int i, BoxConstraints c, double top) {
    final box = Size(c.maxWidth, math.max(1, c.maxHeight - top - 16));
    final placeholder = SizedBox(
      width: box.width,
      height: box.height,
      child: Center(
        child: ownText('${i + 1}', style: const TextStyle(color: VyseDark.textFaint, fontSize: 28, fontWeight: FontWeight.w800)),
      ),
    );
    Widget picture(BoxFit fit, {double? width, double? height}) {
      final img = Image(
        key: ValueKey('paged-img/$_index/$i/${_retryTokens[i] ?? 0}'),
        image: _pagedImage(url, box),
        fit: fit,
        width: width,
        height: height,
        gaplessPlayback: true,
        frameBuilder: (context, child, frame, sync) {
          if (frame == null && !sync) return placeholder;
          final regions = _overlayVisible ? _pageTranslations[i] : null;
          if (regions == null || regions.isEmpty) return child;
          return Stack(
            fit: StackFit.passthrough,
            children: [
              child,
              Positioned.fill(child: _MangaTranslationOverlay(regions: regions)),
            ],
          );
        },
        errorBuilder: (_, _, _) => SizedBox(
          width: box.width,
          height: box.height,
          child: _FailedPageRetry(
            number: i + 1,
            onRetry: () => _retryPage(i, url, pagedBox: box),
          ),
        ),
      );
      return img;
    }
    if (_fitPaged == ReaderFit.width) {
      return InteractiveViewer(
        minScale: 1,
        maxScale: 4,
        child: SingleChildScrollView(
          controller: _pageScroll(i),
          padding: EdgeInsets.only(top: top + 8, bottom: 8),
          child: picture(BoxFit.fitWidth, width: box.width),
        ),
      );
    }
    return InteractiveViewer(
      minScale: 1,
      maxScale: 4,
      child: Transform.scale(
        scale: _zoom,
        child: Padding(
          padding: EdgeInsets.only(top: top + 8, bottom: 8),
          child: picture(_fitPaged == ReaderFit.stretch ? BoxFit.fill : BoxFit.contain, width: box.width, height: box.height),
        ),
      ),
    );
  }

  Widget _pagedView(List<String> pages, double top) => LayoutBuilder(
        builder: (context, c) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) {
            final x = d.localPosition.dx / c.maxWidth;
            if (x < .3) {
              _flip(-1);
            } else if (x > .7) {
              _flip(1);
            } else {
              setState(() => _chrome = !_chrome);
            }
          },
          // Left to right always, as the thirds and the keys turn it (in a right-to-left
          // Directionality a PageView runs the other way, and a swipe went against them).
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: PageView.builder(
              key: ValueKey('paged/$_index'),
              controller: _pager,
              itemCount: pages.length + 1,
              onPageChanged: (i) {
                if (_count > 0) _setPage(math.min(i, _count - 1));
                // Warm the next couple of pages so flipping never waits.
                final box = Size(c.maxWidth, math.max(1, c.maxHeight - top - 16));
                for (final j in [i + 1, i + 2]) {
                  if (j < pages.length) precacheImage(_pagedImage(pages[j], box), context).catchError((Object _) {});
                }
              },
              itemBuilder: (context, i) => i == pages.length
                  ? Center(child: SizedBox(width: math.min(c.maxWidth, 520), child: _endCard()))
                  : _pagedPage(pages[i], i, c, top),
            ),
          ),
        ),
      );

  Widget _bar(double top, {required bool compact}) {
    final paged = _mode == ReaderMode.paged;
    final btnSize = compact ? 42.0 : 38.0;
    return Padding(
      padding: EdgeInsets.fromLTRB(12, top + 8, 12, 0),
      child: Glass(
        radius: 16,
        opacity: .76,
        padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 8, vertical: compact ? 10 : 8),
        child: DpadRail(
          onEdge: _picture.toWindowBar,
          child: Row(children: [
            GlassIconButton(icon: Icons.arrow_back_rounded, label: tr('Back (Esc)'), size: btnSize, onTap: _close),
            const SizedBox(width: 12),
            Expanded(
              child: Pressable(
                focusRadius: 10,
                onTap: _openChapters,
                builder: (context, hovered, _) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    ownText(
                      widget.manga.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: compact ? 16.5 : 15, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 1),
                    ownText(
                      [_chapter.shown, ?_chapter.subtitle, if (_count > 0) '${_page + 1} / $_count'].join('  ·  '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: compact ? 13 : 12, color: VyseDark.textDim),
                    ),
                  ]),
                ),
              ),
            ),
            if (compact) ...[
              const SizedBox(width: 8),
              GlassIconButton(icon: Icons.format_list_bulleted_rounded, label: tr('Chapters'), size: btnSize, onTap: _openChapters),
            ] else ...[
              GlassIconButton(icon: _fit.icon, label: tr('{label} (Enter changes it)', {'label': _fit.label}), size: btnSize, onTap: _cycleFit),
              const SizedBox(width: 6),
              GlassIconButton(
                icon: paged ? Icons.view_day_rounded : Icons.auto_stories_rounded,
                label: paged ? tr('Switch to scroll mode (M)') : tr('Switch to page mode (M)'),
                size: btnSize,
                onTap: () => _switchMode(paged ? ReaderMode.scroll : ReaderMode.paged),
              ),
              const SizedBox(width: 6),
              GlassIconButton(
                icon: _translatingPages.contains(_page)
                    ? Icons.hourglass_top_rounded
                    : ((_pageTranslations[_page]?.isNotEmpty ?? false)
                        ? (_overlayVisible ? Icons.subtitles_rounded : Icons.subtitles_off_rounded)
                        : Icons.translate_rounded),
                label: (_pageTranslations[_page]?.isNotEmpty ?? false)
                    ? (_overlayVisible ? tr('Hide bubble translation') : tr('Show bubble translation'))
                    : tr('AI translate this page'),
                size: btnSize,
                onTap: _translateCurrentPage,
              ),
              const SizedBox(width: 6),
              GlassIconButton(
                icon: _crisp ? Icons.hd_rounded : Icons.hd_outlined,
                label: tr('Crisp'),
                size: btnSize,
                onTap: () => setState(() => _crisp = !_crisp),
              ),
              const SizedBox(width: 6),
              GlassIconButton(icon: Icons.format_list_bulleted_rounded, label: tr('Chapters'), size: btnSize, onTap: _openChapters),
              const SizedBox(width: 6),
              LeftToRight(
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  GlassIconButton(
                    icon: Icons.skip_previous_rounded,
                    label: tr('Previous chapter'),
                    size: btnSize,
                    onTap: _hasPrev ? () => _go(_index - 1) : () {},
                  ),
                  const SizedBox(width: 6),
                  GlassIconButton(
                    icon: Icons.skip_next_rounded,
                    label: tr('Next chapter'),
                    size: btnSize,
                    onTap: _hasNext ? () => _go(_index + 1) : () {},
                  ),
                ]),
              ),
            ],
          ]),
        ),
      ),
    );
  }

  Widget _bottomDock(double bottom) {
    final paged = _mode == ReaderMode.paged;
    final translateIcon = _translatingPages.contains(_page)
        ? Icons.hourglass_top_rounded
        : ((_pageTranslations[_page]?.isNotEmpty ?? false)
            ? (_overlayVisible ? Icons.subtitles_rounded : Icons.subtitles_off_rounded)
            : Icons.translate_rounded);
    return Padding(
      padding: EdgeInsets.fromLTRB(12, 0, 12, bottom + 12),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Glass(
            radius: 18,
            opacity: .8,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: DpadRail(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  LeftToRight(
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      GlassIconButton(
                        icon: Icons.skip_previous_rounded,
                        label: tr('Previous chapter'),
                        size: 44,
                        onTap: _hasPrev ? () => _go(_index - 1) : () {},
                      ),
                      const SizedBox(width: 6),
                      GlassIconButton(
                        icon: Icons.format_list_bulleted_rounded,
                        label: tr('Chapters'),
                        size: 44,
                        onTap: _openChapters,
                      ),
                      const SizedBox(width: 6),
                      GlassIconButton(
                        icon: Icons.skip_next_rounded,
                        label: tr('Next chapter'),
                        size: 44,
                        onTap: _hasNext ? () => _go(_index + 1) : () {},
                      ),
                    ]),
                  ),
                  const SizedBox(width: 10),
                  GlassIconButton(
                    icon: paged ? Icons.view_day_rounded : Icons.auto_stories_rounded,
                    label: paged ? tr('Switch to scroll mode (M)') : tr('Switch to page mode (M)'),
                    size: 44,
                    onTap: () => _switchMode(paged ? ReaderMode.scroll : ReaderMode.paged),
                  ),
                  const SizedBox(width: 6),
                  GlassIconButton(
                    icon: _fit.icon,
                    label: tr('{label} (Enter changes it)', {'label': _fit.label}),
                    size: 44,
                    onTap: _cycleFit,
                  ),
                  const SizedBox(width: 6),
                  GlassIconButton(
                    icon: translateIcon,
                    label: (_pageTranslations[_page]?.isNotEmpty ?? false)
                        ? (_overlayVisible ? tr('Hide bubble translation') : tr('Show bubble translation'))
                        : tr('AI translate this page'),
                    size: 44,
                    onTap: _translateCurrentPage,
                  ),
                  const SizedBox(width: 6),
                  GlassIconButton(
                    icon: _crisp ? Icons.hd_rounded : Icons.hd_outlined,
                    label: tr('Crisp'),
                    size: 44,
                    onTap: () => setState(() => _crisp = !_crisp),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _endCard() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 40, 16, 40),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(tr('End of {shown}', {'shown': _chapter.shown}), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 16),
          if (_hasNext)
            PillButton(
              primary: true,
              icon: Icons.skip_next_rounded,
              label: tr('Next: {shown}', {'shown': widget.chapters[_index + 1].shown}),
              onTap: () => _go(_index + 1),
            )
          else ...[
            Text(tr("You're all caught up."), style: const TextStyle(color: VyseDark.textDim)),
            const SizedBox(height: 16),
            PillButton(icon: Icons.arrow_back_rounded, label: tr('Back to series'), onTap: _close),
          ],
        ]),
      );
}

/// One page of the strip. It fetches its picture only once [load] is true (the strip is in
/// place), decoded [decodeWidth] pixels wide at most, says how big the picture is once it has
/// come (the strip then gives the page that height), and fills whatever height it is given.
class _StripPage extends StatefulWidget {
  const _StripPage({
    super.key,
    required this.url,
    required this.decodeWidth,
    required this.number,
    required this.load,
    required this.retryToken,
    required this.onRetry,
    required this.onSize,
    this.regions,
  });
  final String url;
  final int decodeWidth;
  final int number;
  final bool load;
  final int retryToken;
  final VoidCallback onRetry;

  /// The picture's size in pixels once it has come; null when it could not be had.
  final ValueChanged<Size?> onSize;
  final List<MangaTranslatedRegion>? regions;

  @override
  State<_StripPage> createState() => _StripPageState();
}

class _StripPageState extends State<_StripPage> {
  ImageStream? _stream;
  ImageInfo? _info;
  bool _failed = false;
  bool _retrying = false;
  late final _listener = ImageStreamListener(_got, onError: _error);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(_StripPage old) {
    super.didUpdateWidget(old);
    final force = old.retryToken != widget.retryToken;
    if (force || old.url != widget.url || old.decodeWidth != widget.decodeWidth || old.load != widget.load) {
      if (force) {
        _failed = false;
        _retrying = true;
      }
      _resolve(force: force);
    }
  }

  void _resolve({bool force = false}) {
    if (!widget.load) return;
    final image = _MangaReaderPageState._sized(widget.url, width: widget.decodeWidth.toDouble());
    final stream = image.resolve(createLocalImageConfiguration(context));
    if (!force && stream.key == _stream?.key) return;
    _stream?.removeListener(_listener);
    _stream = stream..addListener(_listener);
  }

  /// (the strip is told after this frame: a picture already in memory comes while it is being built)
  void _tell(Size? size) {
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onSize(size);
      });
    } else {
      widget.onSize(size);
    }
  }

  void _got(ImageInfo info, bool sync) {
    if (!mounted) {
      info.dispose();
      return;
    }
    final old = _info;
    setState(() {
      _info = info;
      _failed = false;
      _retrying = false;
    });
    // (the old picture goes once the new one has been drawn)
    if (old != null) SchedulerBinding.instance.addPostFrameCallback((_) => old.dispose());
    _tell(Size(info.image.width.toDouble(), info.image.height.toDouble()));
  }

  void _error(Object error, StackTrace? stack) {
    if (!mounted || _info != null) return;
    setState(() {
      _failed = true;
      _retrying = false;
    });
    _tell(null);
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    _info?.dispose();
    GpuTextureCap.trimIfTight();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    if (info != null) {
      // as wide as the strip, from the top (for the one frame before the strip has the
      // picture's own height, it is cut short or has room under it, never squashed)
      final rawImg = RawImage(image: info.image, scale: info.scale, width: double.infinity, fit: BoxFit.fitWidth, alignment: Alignment.topCenter);
      final regions = widget.regions;
      if (regions == null || regions.isEmpty) return ClipRect(child: rawImg);
      return ClipRect(
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            rawImg,
            Positioned.fill(child: _MangaTranslationOverlay(regions: regions)),
          ],
        ),
      );
    }
    if (_failed) {
      return _FailedPageRetry(
        number: widget.number,
        onRetry: widget.onRetry,
      );
    }
    if (_retrying) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          SizedBox.square(dimension: 26, child: CircularProgressIndicator(strokeWidth: 2.4, color: VyseColors.accent)),
          const SizedBox(height: 10),
          ownText('${widget.number}', style: const TextStyle(color: VyseDark.textFaint, fontSize: 16, fontWeight: FontWeight.w700)),
        ]),
      );
    }
    return Center(
      child: ownText('${widget.number}', style: const TextStyle(color: VyseDark.textFaint, fontSize: 28, fontWeight: FontWeight.w800)),
    );
  }
}

/// Interactive retry placeholder for manga pages that failed to fetch or decode.
class _FailedPageRetry extends StatelessWidget {
  const _FailedPageRetry({required this.number, required this.onRetry});
  final int number;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
        child: Pressable(
          focusRadius: 16,
          onTap: onRetry,
          builder: (context, hovered, _) => AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              color: Colors.white.withValues(alpha: hovered ? .12 : .06),
              border: Border.all(color: Colors.white.withValues(alpha: hovered ? .28 : .14)),
            ),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.broken_image_outlined, color: VyseDark.textDim, size: 36),
              const SizedBox(height: 8),
              ownText('#$number', style: const TextStyle(color: VyseDark.textDim, fontSize: 14, fontWeight: FontWeight.w700)),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  color: VyseColors.accent,
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.refresh_rounded, size: 18, color: VyseColors.onAccent),
                  const SizedBox(width: 8),
                  Text(
                    tr('Retry'),
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: VyseColors.onAccent),
                  ),
                ]),
              ),
            ]),
          ),
        ),
      );
}

/// Searchable, sortable chapter picker matching the novel reader's chapter sheet.
class _MangaChaptersSheet extends StatefulWidget {
  const _MangaChaptersSheet({required this.chapters, required this.current});
  final List<MangaChapter> chapters;
  final int current;

  @override
  State<_MangaChaptersSheet> createState() => _MangaChaptersSheetState();
}

class _MangaChaptersSheetState extends State<_MangaChaptersSheet> {
  static const _rowH = 56.0;
  final _filter = TextEditingController();
  String _query = '';
  bool _newestFirst = false;
  late final ScrollController _list = ScrollController(
    initialScrollOffset: (widget.current - 2).clamp(0, math.max(0, widget.chapters.length - 1)) * _rowH,
  );

  @override
  void initState() {
    super.initState();
    _filter.addListener(() {
      final next = _filter.text.trim().toLowerCase();
      if (next != _query && mounted) setState(() => _query = next);
    });
  }

  @override
  void dispose() {
    _filter.dispose();
    _list.dispose();
    super.dispose();
  }

  bool _matches(MangaChapter c, int idx, String q) {
    final hay = '${idx + 1} ${c.shown} ${c.subtitle ?? ''}'.toLowerCase();
    return hay.contains(q);
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.chapters.length;
    final order = [for (var i = 0; i < total; i++) _newestFirst ? total - 1 - i : i];
    final shown = _query.isEmpty ? order : [for (final i in order) if (_matches(widget.chapters[i], i, _query)) i];
    final pad = Layout.isPhone(context) ? 16.0 : 22.0;

    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .76,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: EdgeInsets.fromLTRB(pad, 16, pad - 6, 12),
            child: Row(children: [
              Expanded(
                child: Text(
                  tr('Chapters · {n}', {'n': total}),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: VyseColors.text),
                ),
              ),
              GlassIconButton(
                icon: Icons.close_rounded,
                label: tr('Close'),
                size: 38,
                onTap: () => Navigator.of(context).pop(),
              ),
            ]),
          ),
          if (total > 5)
            Padding(
              padding: EdgeInsets.fromLTRB(pad, 0, pad, 10),
              child: Row(children: [
                Expanded(
                  child: VyseSearchField(
                    controller: _filter,
                    hint: tr('Find a chapter'),
                    height: 40,
                  ),
                ),
                const SizedBox(width: 8),
                FilterChipPill(
                  label: _newestFirst ? tr('Newest') : tr('Oldest'),
                  icon: Icons.swap_vert_rounded,
                  selected: _newestFirst,
                  onTap: () => setState(() {
                    _newestFirst = !_newestFirst;
                    if (_list.hasClients) _list.jumpTo(0);
                  }),
                ),
              ]),
            ),
          Divider(height: 1, color: VyseColors.stroke),
          Expanded(
            child: shown.isEmpty
                ? Center(
                    child: ownText(
                      '"$_query"',
                      style: TextStyle(fontSize: 14, color: VyseColors.textDim),
                    ),
                  )
                : DpadRail(
                    axis: Axis.vertical,
                    child: ListView.builder(
                      controller: _list,
                      itemExtent: _rowH,
                      padding: EdgeInsets.symmetric(horizontal: pad - 8, vertical: 8),
                      itemCount: shown.length,
                      itemBuilder: (context, rowIdx) {
                        final i = shown[rowIdx];
                        final c = widget.chapters[i];
                        final here = i == widget.current;
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Pressable(
                            focusRadius: 10,
                            onTap: () => Navigator.of(context).pop(i),
                            builder: (context, hovered, _) => AnimatedContainer(
                              duration: const Duration(milliseconds: 140),
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(10),
                                color: here ? VyseColors.accent.withValues(alpha: .16) : VyseColors.ink.withValues(alpha: hovered ? .08 : 0),
                              ),
                              child: Row(children: [
                                SizedBox(
                                  width: 44,
                                  child: ownText(
                                    '${i + 1}',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: here ? VyseColors.accent : VyseColors.textFaint,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      ownText(
                                        c.shown,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 14.5,
                                          fontWeight: here ? FontWeight.w800 : FontWeight.w600,
                                          color: here ? VyseColors.accent : VyseColors.text,
                                        ),
                                      ),
                                      if (c.subtitle != null && c.subtitle!.isNotEmpty)
                                        ownText(
                                          c.subtitle!,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 12, color: VyseColors.textDim),
                                        ),
                                    ],
                                  ),
                                ),
                                if (here) Icon(Icons.menu_book_rounded, size: 18, color: VyseColors.accent),
                              ]),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ]),
      ),
    );
  }
}

/// Renders AI-translated comic speech-bubble overlays positioned by `0..1000` normalized coordinates.
class _MangaTranslationOverlay extends StatelessWidget {
  const _MangaTranslationOverlay({required this.regions});
  final List<MangaTranslatedRegion> regions;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;
        if (!w.isFinite || !h.isFinite || w <= 0 || h <= 0) return const SizedBox.shrink();

        return Stack(
          children: [
            for (final r in regions)
              Positioned(
                left: (r.xmin / 1000.0) * w,
                top: (r.ymin / 1000.0) * h,
                width: math.max(36.0, ((r.xmax - r.xmin) / 1000.0) * w),
                height: math.max(22.0, ((r.ymax - r.ymin) / 1000.0) * h),
                child: Tooltip(
                  message: r.text,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0xF5FFFFFF),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    alignment: Alignment.center,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: math.max(60.0, ((r.xmax - r.xmin) / 1000.0) * w)),
                        child: ownText(
                          r.text,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Color(0xFF101216),
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            height: 1.15,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
