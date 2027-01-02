import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/platform/app_wakelock.dart';
import '../../core/scroll_auto_advance.dart';
import '../../core/theme.dart';
import '../../data/app_settings.dart';
import '../../data/downloads/downloads.dart' show Downloads;
import '../../data/novel/novel_downloads.dart';
import '../../data/novel/novel_library.dart';
import '../../data/novel/novel_plugins.dart';
import '../../data/novel/novel_transforms.dart';
import '../../data/translation/translation_service.dart';
import '../../data/translation/translation_settings.dart';
import '../../dpad/dpad_navigator.dart' show DpadKeyExtension;
import '../../dpad/dpad_picture.dart';
import '../../dpad/dpad_root.dart' show backBindings;
import '../../dpad/dpad_traversal.dart';
import '../../models/novel/novel.dart';
import '../../models/translation/translation_models.dart';
import '../../widgets/common.dart';
import '../../widgets/section_chrome.dart' show FilterChipPill, NetImage, VyseSearchField;
import '../profile/profile_page.dart';
import '../shell/shell.dart' show WindowBar;
import '../../core/look.dart';
import '../../widgets/liquid.dart';

/// The chapter reader: a chapter's text as clean prose in the theme and type you pick, a bar
/// at the top (chapters, translation, settings) and one at the foot (where you are, the chapter
/// before and after, auto-scroll), where you were kept as you read.
///
/// With a D-pad it has the manga reader's two states (DpadPicture). Reading: focus rests on
/// the page, Up and Down scroll a screenful, Left and Right go a chapter back and on. OK brings
/// the bars up and puts focus on them; Back there hides them and returns to the page; Back
/// again leaves.
class NovelReaderPage extends StatefulWidget {
  const NovelReaderPage({
    super.key,
    required this.novel,
    required this.source,
    required this.chapters,
    this.initialChapterIndex = 0,
    this.initialScrollFraction = 0.0,
    this.initialScrollOffset,
  });

  final Novel novel;
  final NovelSource source;
  final List<NovelChapter> chapters;
  final int initialChapterIndex;
  final double initialScrollFraction;
  final double? initialScrollOffset;

  @override
  State<NovelReaderPage> createState() => _NovelReaderPageState();
}

class _NovelReaderPageState extends State<NovelReaderPage> {
  final _scroll = ScrollController();
  AppLifecycleListener? _lifecycle;
  late int _chapterIndex = widget.initialChapterIndex.clamp(0, widget.chapters.isEmpty ? 0 : widget.chapters.length - 1);
  bool _loading = true;
  String? _error;
  List<NovelBlockItem> _blocks = const [];
  List<String>? _translatedBlocks;
  NovelTranslationViewMode _viewMode = AiTranslationSettings.novelViewMode.value;
  bool _translating = false;
  int _transDone = 0;
  int _transTotal = 0;
  String? _transError;
  int _transGen = 0;
  bool _showHud = true;
  Timer? _saveDebounce;
  double _pendingRestore = 0.0;
  double? _pendingOffset;
  bool _restoringScroll = false;
  bool _autoScrolling = false;
  bool _awake = false;
  Timer? _autoTimer;
  double _lastFraction = 0.0;
  double _lastOffset = 0.0;
  double _downScrollAccum = 0.0;
  int _loadGen = 0;
  String? _translatedTitle;

  // Readest-inspired JumpReturn pill (15s auto-dismiss) after jumping chapters via TOC/sheet.
  ({int index, double offset, String name})? _jumpReturn;
  Timer? _jumpTimer;

  // Readest-inspired quick `/` in-chapter find bar.
  bool _showFind = false;
  final _findController = TextEditingController();
  final _findFocus = FocusNode(debugLabel: 'novel find');
  String _findQuery = '';
  int _findCursor = 0;
  List<NovelSearchHit> _findHits = const [];

  // WebNovel-style horizontal Page Flip controller & quick day/night theme memory.
  final _pageCtrl = PageController();
  int _pageIndex = 0;
  List<(int, int)> _pageRanges = const [(0, 0)];
  NovelReaderTheme _lastDarkTheme = NovelReaderTheme.midnight;
  NovelReaderTheme _lastLightTheme = NovelReaderTheme.sepia;

  // D-pad: the page (reading) or the bars' buttons. See the class's comment.
  late final _picture = DpadPicture(
    debugLabel: 'novel reader',
    ownsKey: (key) =>
        key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight,
    onChanged: () {
      if (mounted) setState(() {});
    },
  );

  /// Where focus goes when the bars come up for a D-pad: Chapters (Back, the first button,
  /// would leave the reader on a second OK).
  final _chaptersButton = FocusNode(debugLabel: 'chapters');

  NovelChapter get _chapter => widget.chapters[_chapterIndex];
  bool get _hasPrev => _chapterIndex > 0;
  bool get _hasNext => _chapterIndex + 1 < widget.chapters.length;

  final _prefetchedHtml = <int, Future<String>>{};
  double _overscrollAccum = 0.0;
  bool _autoAdvancing = false;

  void _prefetchNextNovelChapter(int index) {
    final nextIdx = index + 1;
    if (nextIdx >= widget.chapters.length || _prefetchedHtml.containsKey(nextIdx)) return;
    if (_prefetchedHtml.length >= 2) {
      _prefetchedHtml.remove(_prefetchedHtml.keys.first);
    }
    final nextCh = widget.chapters[nextIdx];
    final Future<String> fut = NovelDownloads.localHtmlFor(widget.novel, nextCh).then(
      (local) async => local != null && local.isNotEmpty ? local : await NovelPlugins.chapterHtml(widget.source, nextCh),
    );
    _prefetchedHtml[nextIdx] = fut;
    fut.catchError((Object _) {
      _prefetchedHtml.remove(nextIdx);
      return '';
    });
  }

  void _seamlessNextChapter() {
    if (_autoAdvancing || !_hasNext || _loading) return;
    _autoAdvancing = true;
    _overscrollAccum = 0.0;
    final nextIdx = _chapterIndex + 1;
    _stopAutoScroll();
    _loadChapter(nextIdx, seamless: true);
    if (mounted) {
      showToast(context, ownText(widget.chapters[nextIdx].name), icon: Icons.skip_next_rounded);
    }
  }

  void _syncWakelock(bool on) {
    if (on == _awake) return;
    _awake = on;
    AppWakelock.set('novel:$identityHashCode(this)', on);
  }

  void _onSettingsChanged() => _syncWakelock(NovelReaderSettings.current.value.keepScreenAwake);

  @override
  void initState() {
    super.initState();
    _picture.attach();
    FocusManager.instance.addEarlyKeyEventHandler(_earlyKey);
    _pendingRestore = widget.initialScrollFraction.clamp(0.0, 1.0);
    _pendingOffset = widget.initialScrollOffset;
    _lastFraction = _pendingRestore;
    _lastOffset = _pendingOffset ?? 0.0;
    _scroll.addListener(_onScroll);
    NovelReaderSettings.current.addListener(_onSettingsChanged);
    _syncWakelock(NovelReaderSettings.current.value.keepScreenAwake);
    _lifecycle = AppLifecycleListener(
      onPause: () => unawaited(_persistProgressNow()),
      onHide: () => unawaited(_persistProgressNow()),
      onDetach: () => unawaited(_persistProgressNow()),
    );
    unawaited(AiTranslationSettings.reloadIfNeeded().then((_) {
      if (mounted) setState(() => _viewMode = AiTranslationSettings.novelViewMode.value);
    }));
    _loadChapter(_chapterIndex, restoreFraction: _pendingRestore, restoreOffset: _pendingOffset);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_earlyKey);
    _saveDebounce?.cancel();
    _autoTimer?.cancel();
    _jumpTimer?.cancel();
    NovelReaderSettings.current.removeListener(_onSettingsChanged);
    _syncWakelock(false);
    _lifecycle?.dispose();
    unawaited(_persistProgressNow());
    _scroll.dispose();
    _pageCtrl.dispose();
    _chaptersButton.dispose();
    _findController.dispose();
    _findFocus.dispose();
    _picture.dispose();
    super.dispose();
  }

  // ───────── the bars ─────────

  /// Shows or hides the bars. Hidden, their buttons are gone: focus is the page's again.
  void _setHud(bool show) {
    if (show == _showHud) return;
    if (!show) _picture.toPicture();
    setState(() {
      _showHud = show;
      _downScrollAccum = 0.0;
    });
  }

  /// OK on the page: with a D-pad the bars come up with focus on Chapters; with a mouse in
  /// charge (Enter on a keyboard) they come and go.
  void _enterControls() {
    if (!DpadPicture.dpad) return _setHud(!_showHud);
    _setHud(true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _showHud && _picture.onPicture) _chaptersButton.requestFocus();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// OK (or the Menu key) on the page. The kit hears OK before any page's shortcuts (it is
  /// what presses a focused control), so the page listens for it first, as the manga reader
  /// does; the rest of that press (its repeats and its release) stays the page's too, wherever
  /// focus has gone by then.
  bool _okDown = false;

  KeyEventResult _earlyKey(KeyEvent e) {
    if (!mounted) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (!k.isSelectKey && !k.isContextMenuKey) return KeyEventResult.ignored;
    if (_okDown && e is! KeyDownEvent) {
      if (e is KeyUpEvent) _okDown = false;
      return KeyEventResult.handled;
    }
    if (e is! KeyDownEvent || !_picture.onPicture || !(ModalRoute.of(context)?.isCurrent ?? false)) return KeyEventResult.ignored;
    _okDown = true;
    _enterControls();
    return KeyEventResult.handled;
  }

  void _backKey() {
    if (_showHud && _picture.backToPicture()) {
      _setHud(false);
      return;
    }
    Navigator.of(context).maybePop();
  }

  // ───────── auto-scroll ─────────

  void _stopAutoScroll() {
    _autoTimer?.cancel();
    _autoTimer = null;
    if (_autoScrolling && mounted) setState(() => _autoScrolling = false);
  }

  void _toggleNightTheme(NovelReaderSettings s) {
    if (s.theme.isDark) {
      _lastDarkTheme = s.theme;
      unawaited(NovelReaderSettings.save(s.copyWith(theme: _lastLightTheme)));
    } else {
      _lastLightTheme = s.theme;
      unawaited(NovelReaderSettings.save(s.copyWith(theme: _lastDarkTheme)));
    }
  }

  void _toggleAutoScroll() {
    if (_loading || _error != null) return;
    final settings = NovelReaderSettings.current.value;
    if (settings.readingMode == NovelReadingMode.paged) {
      unawaited(NovelReaderSettings.save(settings.copyWith(readingMode: NovelReadingMode.scroll)));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_autoScrolling) _toggleAutoScroll();
      });
      return;
    }
    if (!_scroll.hasClients) return;
    if (_autoScrolling) {
      _stopAutoScroll();
      unawaited(_persistProgressNow());
      return;
    }
    setState(() => _autoScrolling = true);
    _autoTimer?.cancel();
    _autoTimer = Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!mounted || !_scroll.hasClients || _loading || _error != null) {
        _stopAutoScroll();
        return;
      }
      final pos = _scroll.position;
      if (!pos.hasContentDimensions) return;
      final next = pos.pixels + NovelReaderSettings.current.value.autoScrollSpeed * 0.016;
      if (next >= pos.maxScrollExtent) {
        _scroll.jumpTo(pos.maxScrollExtent);
        if (_hasNext) {
          _seamlessNextChapter();
        } else {
          _stopAutoScroll();
          unawaited(_persistProgressNow());
        }
        return;
      }
      _scroll.jumpTo(next);
    });
  }

  // ───────── where you are ─────────

  void _onScroll() {
    if (_loading || _restoringScroll || !_scroll.hasClients) return;
    final offset = _scroll.offset;
    final delta = offset - _lastOffset;
    if (delta > 0) {
      _downScrollAccum += delta;
    } else if (delta < -4) {
      _downScrollAccum = 0.0;
    }
    // reading on tucks the bars away, as a finger does (not while focus is on them)
    var hudHidden = false;
    if (!_autoScrolling && _showHud && !_picture.onControls && _downScrollAccum >= 24 && offset > 24) {
      _showHud = false;
      _downScrollAccum = 0.0;
      hudHidden = true;
    }
    final next = _currentFraction();
    final changedPct = (next - _lastFraction).abs() >= 0.005;
    _lastFraction = next;
    _lastOffset = offset;
    if (_scroll.hasClients && shouldResetEndScroll(pixels: offset, maxScrollExtent: _scroll.position.maxScrollExtent)) {
      _overscrollAccum = 0.0;
    }
    if (next >= 0.70) _prefetchNextNovelChapter(_chapterIndex);
    if ((hudHidden || changedPct) && mounted) setState(() {});
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 250), _persistProgressNow);
  }

  double _currentFraction() {
    if (!_scroll.hasClients) return _lastFraction;
    final pos = _scroll.position;
    if (!pos.hasContentDimensions) return _lastFraction;
    final max = pos.maxScrollExtent;
    if (max <= 0) return 0.0;
    return (_scroll.offset / max).clamp(0.0, 1.0);
  }

  Future<void> _persistProgressNow() async {
    if (widget.chapters.isEmpty || _loading || _error != null || _blocks.isEmpty) return;
    final hasLive = _scroll.hasClients && _scroll.position.hasContentDimensions;
    final fraction = hasLive ? _currentFraction() : _lastFraction;
    final offset = hasLive ? _scroll.offset : _lastOffset;
    _lastFraction = fraction;
    _lastOffset = offset;
    await NovelHistory.save(widget.novel, _chapterIndex, fraction, widget.chapters, scrollOffset: offset);
  }

  void _restoreScrollPosition(int gen, double fraction, double? offset) {
    if (fraction <= 0 && (offset == null || offset <= 0)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || gen != _loadGen || !_scroll.hasClients) return;
      final pos = _scroll.position;
      if (!pos.hasContentDimensions) return;
      final max = pos.maxScrollExtent;
      if (max <= 0) return;
      final target = (offset != null && offset > 0 && offset <= max && (fraction <= 0 || ((offset / max) - fraction).abs() < 0.08))
          ? offset
          : (max * fraction).clamp(0.0, max);
      _restoringScroll = true;
      _scroll.jumpTo(target);
      _lastOffset = target;
      _lastFraction = (target / max).clamp(0.0, 1.0);
      _restoringScroll = false;
    });
  }

  void _recordJumpReturn() {
    _jumpTimer?.cancel();
    _jumpReturn = (index: _chapterIndex, offset: _lastOffset, name: _chapter.name);
    _jumpTimer = Timer(const Duration(seconds: 15), () {
      if (mounted) setState(() => _jumpReturn = null);
    });
  }

  void _returnToJump() {
    final target = _jumpReturn;
    if (target == null) return;
    _jumpTimer?.cancel();
    setState(() => _jumpReturn = null);
    _stopAutoScroll();
    _loadChapter(target.index, restoreOffset: target.offset);
  }

  void _toggleFind() {
    setState(() {
      _showFind = !_showFind;
      if (!_showFind) {
        _findQuery = '';
        _findHits = const [];
        _findCursor = 0;
        _findController.clear();
        _picture.toPicture();
      }
    });
    if (_showFind) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _findFocus.requestFocus();
      });
    }
  }

  void _updateFindQuery(String raw) {
    final q = raw.trim();
    final texts = [for (final b in _blocks) b.text];
    final hits = q.isEmpty ? const <NovelSearchHit>[] : searchNovelBlocks(texts, q);
    setState(() {
      _findQuery = q;
      _findHits = hits;
      _findCursor = 0;
    });
    if (hits.isNotEmpty) _scrollToFindHit(0);
  }

  void _stepFind(int delta) {
    if (_findHits.isEmpty) return;
    final next = (_findCursor + delta) % _findHits.length;
    final idx = next < 0 ? next + _findHits.length : next;
    setState(() => _findCursor = idx);
    _scrollToFindHit(idx);
  }

  void _scrollToFindHit(int idx) {
    if (!_scroll.hasClients || _blocks.isEmpty || idx < 0 || idx >= _findHits.length) return;
    final hit = _findHits[idx];
    final fraction = (hit.blockIndex / _blocks.length).clamp(0.0, 1.0);
    final target = (_scroll.position.maxScrollExtent * fraction).clamp(0.0, _scroll.position.maxScrollExtent);
    _scroll.animateTo(target, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
  }

  void _goChapter(int index, {bool rememberReturn = false}) {
    if (index < 0 || index >= widget.chapters.length) return;
    if (rememberReturn || (index - _chapterIndex).abs() > 1) _recordJumpReturn();
    _stopAutoScroll();
    _loadChapter(index);
  }

  Future<void> _loadChapter(int index, {double restoreFraction = 0.0, double? restoreOffset, bool refresh = false, bool seamless = false}) async {
    if (index < 0 || index >= widget.chapters.length) return;
    _saveDebounce?.cancel();
    final gen = ++_loadGen;
    _transGen++;
    final cachedFut = refresh ? null : _prefetchedHtml.remove(index);
    setState(() {
      _chapterIndex = index;
      _loading = true;
      _error = null;
      _blocks = const [];
      _translatedBlocks = null;
      _translatedTitle = null;
      _translating = false;
      _transDone = 0;
      _transTotal = 0;
      _transError = null;
      _pendingRestore = restoreFraction;
      _pendingOffset = restoreOffset;
      _lastFraction = restoreFraction;
      _lastOffset = restoreOffset ?? 0.0;
      _downScrollAccum = 0.0;
      _overscrollAccum = 0.0;
      _pageIndex = 0;
      _pageRanges = const [(0, 0)];
      if (seamless) _showHud = false;
    });
    if (_pageCtrl.hasClients) _pageCtrl.jumpToPage(0);
    if (_scroll.hasClients) {
      _restoringScroll = true;
      _scroll.jumpTo(0);
      _restoringScroll = false;
    }

    try {
      String html;
      final ch = widget.chapters[index];
      final local = refresh ? null : await NovelDownloads.localHtmlFor(widget.novel, ch);
      if (local != null && local.isNotEmpty) {
        html = local;
      } else if (cachedFut != null) {
        final got = await cachedFut;
        html = got.isNotEmpty ? got : await NovelPlugins.chapterHtml(widget.source, ch, refresh: refresh);
      } else {
        html = await NovelPlugins.chapterHtml(widget.source, ch, refresh: refresh);
      }
      if (!mounted || gen != _loadGen) return;
      final parsedBlocks = AiTranslationService.extractChapterBlocks(html, baseSite: widget.source.site);
      setState(() {
        _blocks = parsedBlocks;
        _loading = false;
        _autoAdvancing = false;
      });
      await NovelHistory.save(widget.novel, index, restoreFraction, widget.chapters, scrollOffset: restoreOffset);

      _restoreScrollPosition(gen, restoreFraction, restoreOffset);

      // the next chapter, fetched ahead so turning to it never waits
      _prefetchNextNovelChapter(index);
      // Tadami-style auto-download next N chapters while reading.
      final autoN = AppSettings.autoDownloadWhileReading.value;
      if (autoN > 0 && index + 1 < widget.chapters.length) {
        final end = math.min(widget.chapters.length, index + 1 + autoN);
        final list = widget.chapters.sublist(index + 1, end);
        unawaited(NovelDownloads.downloadChapters(
          widget.novel,
          widget.source,
          list,
          indices: {for (var i = index + 1; i < end; i++) widget.chapters[i].path: i},
        ));
      }
      // Tadami-style auto-delete chapters already read behind current position.
      if (AppSettings.autoDeleteAfterRead.value) {
        final keep = AppSettings.autoDeleteKeepSlots.value.clamp(0, 5);
        final cutoff = index - keep;
        for (var i = 0; i < cutoff; i++) {
          final d = Downloads.instance.savedNovelChapter(NovelDownloads.chapterKey(widget.novel, widget.chapters[i]));
          if (d != null) unawaited(Downloads.instance.remove(d));
        }
      }

      unawaited(_maybeRestoreOrAutoTranslate(gen, index, parsedBlocks));
    } catch (e) {
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _error = '$e'.replaceFirst('Exception: ', '').replaceFirst('Bad state: ', '');
        _loading = false;
        _autoAdvancing = false;
      });
    }
  }

  // ───────── translation ─────────

  Future<void> _maybeRestoreOrAutoTranslate(int loadGen, int chapterIdx, List<NovelBlockItem> blocks) async {
    await AiTranslationSettings.reloadIfNeeded();
    if (!mounted || loadGen != _loadGen) return;
    final chUrl = '${widget.source.site}:${widget.chapters[chapterIdx].path}';
    final translatableCount = blocks.where((b) => b.isTranslatable).length;
    if (translatableCount == 0) return;

    final cached = await TranslationCache.getNovelChapter(
      chUrl,
      targetLang: AiTranslationSettings.targetLanguage.value,
      provider: AiTranslationSettings.provider.value,
    );
    if (!mounted || loadGen != _loadGen) return;
    if (cached != null && cached.length == translatableCount) {
      setState(() => _translatedBlocks = cached);
      _restoreScrollPosition(loadGen, _lastFraction, null);
      return;
    }
    if (AiTranslationSettings.autoTranslateNovels.value && _viewMode != NovelTranslationViewMode.original) {
      await _translateChapter();
    }
  }

  Future<void> _translateChapter({bool forceRefresh = false}) async {
    final blocks = _blocks;
    final translatableTotal = blocks.where((b) => b.isTranslatable).length;
    if (translatableTotal == 0) return;

    final gen = ++_transGen;
    setState(() {
      _translating = true;
      _transDone = 0;
      _transTotal = translatableTotal;
      _transError = null;
    });

    try {
      final results = await AiTranslationService.instance.translateNovelBlocks(
        blocks,
        chapterUrl: '${widget.source.site}:${_chapter.path}',
        forceRefresh: forceRefresh,
        onProgress: (done, total) {
          if (!mounted || gen != _transGen) return;
          setState(() {
            _transDone = done;
            _transTotal = total;
          });
        },
      );
      String? titleOut;
      try {
        titleOut = await AiTranslationService.instance.translateQuick(_chapter.name);
      } catch (_) {}
      if (!mounted || gen != _transGen) return;
      setState(() {
        _translatedBlocks = results;
        _translatedTitle = titleOut;
        if (_viewMode == NovelTranslationViewMode.original) _viewMode = NovelTranslationViewMode.translated;
        _translating = false;
      });
    } catch (e) {
      if (!mounted || gen != _transGen) return;
      final msg = '$e'.replaceFirst('Exception: ', '').replaceFirst('Bad state: ', '');
      setState(() {
        _translating = false;
        _transError = msg;
      });
      showToast(
        context,
        ownText(msg.contains('API key') ? tr('{msg} Tap to open AI Translation settings.', {'msg': msg}) : msg),
        icon: Icons.translate_rounded,
        onTap: msg.contains('API key') ? _openAiSettings : null,
      );
    }
  }

  void _openAiSettings() => Navigator.of(context).push(ShellRoute(child: const ProfilePage(translation: true)));

  /// A paragraph held down: it translated on its own, with a way to pin a term to the glossary.
  Future<void> _quickTranslate(String text) async {
    final clean = text.trim();
    if (clean.isEmpty) return;
    await showVyseSheet<void>(
      context: context,
      backgroundColor: VyseColors.surfaceHi,
      isScrollControlled: true,
      builder: (_) => _QuickTranslateSheet(text: clean),
    );
  }

  // ───────── the sheets ─────────

  Future<void> _openTranslationSheet() => showVyseSheet<void>(
    context: context,
    backgroundColor: VyseColors.surfaceHi,
    isScrollControlled: true,
    builder: (_) => _TranslationSheet(
      viewMode: _viewMode,
      translating: _translating,
      translated: _translatedBlocks != null,
      progress: (_transDone, _transTotal),
      error: _transError,
      onViewMode: (m) {
        setState(() => _viewMode = m);
        unawaited(AiTranslationSettings.setNovelViewMode(m));
      },
      onTranslate: () => _translateChapter(forceRefresh: _translatedBlocks != null),
      onSettings: _openAiSettings,
    ),
  );

  Future<void> _openChapterSheet() async {
    final picked = await showVyseSheet<int>(
      context: context,
      backgroundColor: VyseColors.surfaceHi,
      isScrollControlled: true,
      builder: (_) => _ChapterSheet(chapters: widget.chapters, current: _chapterIndex),
    );
    if (picked != null && mounted && picked != _chapterIndex) _goChapter(picked, rememberReturn: true);
  }

  Future<void> _openSettingsSheet() => showVyseSheet<void>(
    context: context,
    backgroundColor: VyseColors.surfaceHi,
    isScrollControlled: true,
    builder: (_) => _ReaderSettingsSheet(novelId: widget.novel.id),
  );

  // ───────── keys ─────────

  void _stepPage(double dir) {
    final settings = NovelReaderSettings.current.value;
    if (settings.readingMode == NovelReadingMode.paged) {
      final target = _pageIndex + (dir > 0 ? 1 : -1);
      if (target >= _pageRanges.length) {
        if (_hasNext) _goChapter(_chapterIndex + 1);
        return;
      }
      if (target < 0) {
        if (_hasPrev) _goChapter(_chapterIndex - 1);
        return;
      }
      if (_pageCtrl.hasClients) {
        if (settings.pageTurnAnimation) {
          _pageCtrl.animateToPage(target, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
        } else {
          _pageCtrl.jumpToPage(target);
        }
      }
      return;
    }
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    if (dir > 0 && _hasNext && !_loading && p.pixels >= p.maxScrollExtent - 4.0) {
      _seamlessNextChapter();
      return;
    }
    final next = (p.pixels + dir * p.viewportDimension * 0.85).clamp(0.0, p.maxScrollExtent);
    if (settings.pageTurnAnimation) {
      _scroll.animateTo(next, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
    } else {
      _scroll.jumpTo(next);
    }
  }

  void _handleTapZone(TapUpDetails d, BoxConstraints constraints, NovelReaderSettings settings) {
    if (!_loading && _error == null && constraints.maxWidth > 0 && settings.tapMode != NovelTapMode.menuOnly) {
      final x = d.localPosition.dx / constraints.maxWidth;
      final y = constraints.maxHeight > 0 ? d.localPosition.dy / constraints.maxHeight : 0.5;
      if (settings.tapMode == NovelTapMode.oneHand) {
        final inCenter = x >= 0.32 && x <= 0.68 && y >= 0.28 && y <= 0.72;
        if (!inCenter) return _stepPage(1);
      } else {
        if (x < 0.26) return _stepPage(-1);
        if (x > 0.74) return _stepPage(1);
      }
    }
    _setHud(!_showHud);
  }

  void _onPointerSignal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent || !_hasNext || _loading || _restoringScroll || !_scroll.hasClients) return;
    final pos = _scroll.position;
    if (!pos.hasContentDimensions) return;
    _overscrollAccum = nextEndScrollAccum(
      current: _overscrollAccum,
      pixels: pos.pixels,
      maxScrollExtent: pos.maxScrollExtent,
      delta: e.scrollDelta.dy,
    );
    if (_overscrollAccum >= endScrollAdvanceThreshold) {
      _seamlessNextChapter();
    }
  }

  void _fontStep(double by) {
    final s = NovelReaderSettings.current.value;
    NovelReaderSettings.save(s.copyWith(fontSize: s.fontSize + by));
  }

  Map<ShortcutActivator, VoidCallback> _bindings(NovelReaderSettings s) => {
    // Back: Escape, a remote's Back, a controller's B. Held, it is still one Back.
    ...backBindings(_backKey),
    const SingleActivator(LogicalKeyboardKey.pageDown): () => _stepPage(1),
    const SingleActivator(LogicalKeyboardKey.pageUp): () => _stepPage(-1),
    // With focus on the page the arrows read; on the bars they move between the buttons.
    if (_picture.onPicture) ...{
      const SingleActivator(LogicalKeyboardKey.arrowDown): () => _stepPage(1),
      const SingleActivator(LogicalKeyboardKey.arrowUp): () => _stepPage(-1),
      const SingleActivator(LogicalKeyboardKey.space): () => _stepPage(1),
      // (a held key never runs through chapter after chapter)
      SingleActivator(onwardKey, includeRepeats: false): () => _goChapter(_chapterIndex + 1),
      SingleActivator(backwardKey, includeRepeats: false): () => _goChapter(_chapterIndex - 1),
      // (OK: _earlyKey)
      const SingleActivator(LogicalKeyboardKey.keyA, includeRepeats: false): _toggleAutoScroll,
      const SingleActivator(LogicalKeyboardKey.slash, includeRepeats: false): _toggleFind,
      const SingleActivator(LogicalKeyboardKey.bracketLeft): () => _fontStep(-1),
      const SingleActivator(LogicalKeyboardKey.bracketRight): () => _fontStep(1),
      if (s.volumeKeyTurn) ...{
        const SingleActivator(LogicalKeyboardKey.audioVolumeDown): () => _stepPage(1),
        const SingleActivator(LogicalKeyboardKey.audioVolumeUp): () => _stepPage(-1),
      },
    },
  };

  // ───────── build ─────────

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<NovelReaderSettings>(
    valueListenable: NovelReaderSettings.current,
    builder: (context, settings, _) => PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) unawaited(_persistProgressNow());
      },
      child: CallbackShortcuts(
        bindings: _bindings(settings),
        child: Focus(
          focusNode: _picture.node,
          autofocus: true,
          child: Scaffold(
            backgroundColor: settings.backgroundColor,
            body: _body(settings),
          ),
        ),
      ),
    ),
  );

  Widget _body(NovelReaderSettings settings) {
    final top = Layout.windowChrome(context);
    final bottom = MediaQuery.paddingOf(context).bottom;
    return LayoutBuilder(
      builder: (context, constraints) => GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTapUp: (d) => _handleTapZone(d, constraints, settings),
        child: Stack(children: [
          if (_loading)
            Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                SizedBox.square(dimension: 26, child: CircularProgressIndicator(strokeWidth: 2.4, color: VyseColors.accent)),
                const SizedBox(height: 14),
                Text(tr('Loading {name}…', {'name': _chapter.name}), textAlign: TextAlign.center, style: TextStyle(color: settings.mutedColor, fontSize: 13)),
              ]),
            )
          else if (_error != null)
            _failed(settings)
          else if (settings.readingMode == NovelReadingMode.paged)
            _pagedReader(settings, constraints, top, bottom)
          else
            Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: settings.maxWidth),
                child: Listener(
                  onPointerSignal: _onPointerSignal,
                  child: NotificationListener<ScrollNotification>(
                    onNotification: (n) {
                      if (n.depth == 0 && n is OverscrollNotification && n.overscroll > 0 && _hasNext && !_loading && !_restoringScroll) {
                        _overscrollAccum = nextEndScrollAccum(
                          current: _overscrollAccum,
                          pixels: n.metrics.pixels,
                          maxScrollExtent: n.metrics.maxScrollExtent,
                          delta: n.overscroll,
                        );
                        if (_overscrollAccum >= endScrollAdvanceThreshold) {
                          _seamlessNextChapter();
                        }
                      }
                      return false;
                    },
                    child: SingleChildScrollView(
                      controller: _scroll,
                      padding: EdgeInsets.fromLTRB(settings.horizontalPadding, top + 78, settings.horizontalPadding, bottom + 132),
                      // (the keys read the page; the buttons at its end are for a pointer)
                      child: ExcludeFocus(child: _chapterText(settings)),
                    ),
                  ),
                ),
              ),
            ),
          if (_showHud) Positioned(top: 0, left: 0, right: 0, child: _topBar(settings, top))
          else if (settings.showProgressBar && !_loading && _error == null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: LinearProgressIndicator(
                value: _lastFraction.clamp(0.0, 1.0),
                minHeight: 2,
                backgroundColor: Colors.transparent,
                valueColor: AlwaysStoppedAnimation(VyseColors.accent.withValues(alpha: .7)),
              ),
            ),
          if (settings.readingRuler && !_loading && _error == null)
            Positioned.fill(
              child: IgnorePointer(
                child: Align(
                  alignment: const Alignment(0, -0.16),
                  child: Container(
                    height: settings.fontSize * settings.lineHeight * 1.45,
                    decoration: BoxDecoration(
                      color: VyseColors.accent.withValues(alpha: 0.08),
                      border: Border.symmetric(
                        horizontal: BorderSide(color: VyseColors.accent.withValues(alpha: 0.28), width: 1),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (_jumpReturn case final jr?)
            Positioned(
              left: 16,
              right: 16,
              bottom: _showHud ? bottom + 108 : bottom + 18,
              child: Center(
                child: Material(
                  color: VyseColors.surfaceHi.withValues(alpha: .96),
                  borderRadius: BorderRadius.circular(999),
                  elevation: 6,
                  child: Pressable(
                    onTap: _returnToJump,
                    focusRadius: 999,
                    builder: (_, _, _) => Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.history_rounded, size: 16, color: VyseColors.accent),
                        const SizedBox(width: 6),
                        Flexible(
                          child: ownText(
                            tr('Back to {name}', {'name': jr.name}),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: settings.textColor, fontSize: 12.5, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          if (_showFind && !_loading && _error == null)
            Positioned(
              left: 12,
              right: 12,
              bottom: _showHud ? bottom + 96 : bottom + 12,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: Material(
                    color: VyseColors.surfaceHi.withValues(alpha: .98),
                    borderRadius: BorderRadius.circular(18),
                    elevation: 8,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      child: Row(children: [
                        Icon(Icons.search_rounded, size: 18, color: settings.mutedColor),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _findController,
                            focusNode: _findFocus,
                            style: TextStyle(color: settings.textColor, fontSize: 14),
                            decoration: InputDecoration(
                              isDense: true,
                              border: InputBorder.none,
                              hintText: tr('Find in chapter…'),
                              hintStyle: TextStyle(color: settings.mutedColor),
                            ),
                            onChanged: _updateFindQuery,
                            onSubmitted: (_) => _stepFind(1),
                          ),
                        ),
                        if (_findQuery.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: ownText(
                              _findHits.isEmpty ? '0/0' : '${_findCursor + 1}/${_findHits.length}',
                              style: TextStyle(color: settings.mutedColor, fontSize: 12, fontWeight: FontWeight.w700),
                            ),
                          ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: tr('Previous match'),
                          onPressed: _findHits.isEmpty ? null : () => _stepFind(-1),
                          icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 20),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: tr('Next match'),
                          onPressed: _findHits.isEmpty ? null : () => _stepFind(1),
                          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: tr('Close'),
                          onPressed: _toggleFind,
                          icon: const Icon(Icons.close_rounded, size: 18),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          if (_showHud) Positioned(left: 0, right: 0, bottom: 0, child: _bottomBar(settings, bottom)),
          if (settings.brightness < 0.99)
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(color: Colors.black.withValues(alpha: (1.0 - settings.brightness).clamp(0.0, 0.65))),
              ),
            ),
          if (isDesktopNative) Positioned(top: 0, left: 0, right: 0, child: DpadRegion(node: _picture.windowBar, child: const WindowBar())),
        ]),
      ),
    );
  }

  Widget _failed(NovelReaderSettings settings) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.wifi_off_rounded, size: 32, color: settings.mutedColor),
          const SizedBox(height: 12),
          Text(tr("Couldn't load this chapter"), style: TextStyle(color: settings.textColor, fontWeight: FontWeight.w800, fontSize: 17)),
          const SizedBox(height: 6),
          ownText(_error!, textAlign: TextAlign.center, maxLines: 4, overflow: TextOverflow.ellipsis, style: TextStyle(color: settings.mutedColor, fontSize: 13)),
          const SizedBox(height: 18),
          PillButton(label: tr('Try again'), icon: Icons.refresh_rounded, primary: true, onTap: () => _loadChapter(_chapterIndex, refresh: true)),
        ]),
      ),
    ),
  );

  Widget _pagedReader(NovelReaderSettings settings, BoxConstraints constraints, double top, double bottom) {
    final allWidgets = _NovelBlockRenderer.buildWidgets(
      _blocks,
      translated: _translatedBlocks,
      viewMode: _viewMode,
      settings: settings,
      novelId: widget.novel.id,
      findQuery: _findQuery,
      onLongPressBlock: _quickTranslate,
    );
    final usableW = (constraints.maxWidth.clamp(0.0, settings.maxWidth) - settings.horizontalPadding * 2).clamp(160.0, settings.maxWidth);
    final usableH = (constraints.maxHeight - (top + 66) - (bottom + 46)).clamp(160.0, 4000.0);
    final heights = <double>[
      for (final b in _blocks)
        if (!(settings.cleanFormatting && b.kind == NovelBlockKind.paragraph && isBlankNovelParagraph(b.text)))
          estimateNovelBlockHeight(
            text: b.text,
            contentWidth: usableW,
            fontSize: settings.fontSize,
            lineHeight: settings.lineHeight,
            paragraphSpacing: settings.paragraphSpacing,
            isHeading: b.kind == NovelBlockKind.heading1 || b.kind == NovelBlockKind.heading2 || b.kind == NovelBlockKind.heading3,
            isImage: b.kind == NovelBlockKind.image,
          ),
    ];
    final len = allWidgets.length;
    final aligned = heights.length == len ? heights : List<double>.filled(len, 90.0);
    final ranges = paginateNovelItemHeights(aligned, usableH - 48);
    _pageRanges = ranges;
    final maxPage = ranges.length - 1;
    if (_pageIndex > maxPage) _pageIndex = maxPage;

    final title = _translatedBlocks != null && _viewMode != NovelTranslationViewMode.original && (_translatedTitle?.isNotEmpty ?? false)
        ? _translatedTitle!
        : _chapter.name;

    return PageView.builder(
      controller: _pageCtrl,
      itemCount: ranges.length,
      onPageChanged: (idx) {
        final frac = ranges.length <= 1 ? 1.0 : (idx / (ranges.length - 1)).clamp(0.0, 1.0);
        setState(() {
          _pageIndex = idx;
          _lastFraction = frac;
        });
        unawaited(_persistProgressNow());
      },
      itemBuilder: (context, pIdx) {
        final (start, end) = ranges[pIdx];
        return Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: settings.maxWidth),
            child: Padding(
              padding: EdgeInsets.fromLTRB(settings.horizontalPadding, top + 28, settings.horizontalPadding, bottom + 36),
              child: ExcludeFocus(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(children: [
                      Expanded(
                        child: ownText(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: settings.mutedColor, fontSize: 11.5, fontWeight: FontWeight.w600)),
                      ),
                      ownText('${pIdx + 1} / ${ranges.length}', style: TextStyle(color: settings.mutedColor, fontSize: 11.5, fontWeight: FontWeight.w600)),
                    ]),
                    const SizedBox(height: 12),
                    Expanded(
                      child: SingleChildScrollView(
                        physics: const ClampingScrollPhysics(),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (pIdx == 0) ...[
                              ownText(title, style: TextStyle(color: settings.textColor, fontSize: settings.fontSize + 4, fontWeight: FontWeight.w800, height: 1.25)),
                              const SizedBox(height: 14),
                              Divider(color: settings.mutedColor.withValues(alpha: .25), height: 1),
                              const SizedBox(height: 16),
                            ],
                            ...allWidgets.sublist(start.clamp(0, len), end.clamp(0, len)),
                            if (pIdx == ranges.length - 1) ...[
                              const SizedBox(height: 20),
                              Divider(color: settings.mutedColor.withValues(alpha: .25), height: 1),
                              const SizedBox(height: 16),
                              LeftToRight(child: Wrap(alignment: WrapAlignment.center, spacing: 10, runSpacing: 10, children: [
                                if (_hasPrev) PillButton(label: tr('Previous chapter'), icon: Icons.chevron_left_rounded, onTap: () => _goChapter(_chapterIndex - 1)),
                                if (_hasNext) PillButton(label: tr('Next chapter'), icon: Icons.chevron_right_rounded, primary: true, onTap: () => _goChapter(_chapterIndex + 1)),
                              ])),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _chapterText(NovelReaderSettings settings) {
    final title = _translatedBlocks != null && _viewMode != NovelTranslationViewMode.original && (_translatedTitle?.isNotEmpty ?? false)
        ? _translatedTitle!
        : _chapter.name;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ownText(widget.novel.title, style: TextStyle(color: settings.mutedColor, fontSize: 12.5, fontWeight: FontWeight.w600)),
      const SizedBox(height: 4),
      ownText(title, style: TextStyle(color: settings.textColor, fontSize: settings.fontSize + 5, fontWeight: FontWeight.w800, height: 1.25)),
      if (_translating) ...[
        const SizedBox(height: 10),
        LinearProgressIndicator(
          value: _transTotal > 0 ? (_transDone / _transTotal).clamp(0.0, 1.0) : null,
          minHeight: 3,
          color: VyseColors.accent,
          backgroundColor: settings.mutedColor.withValues(alpha: .2),
          borderRadius: BorderRadius.circular(999),
        ),
        const SizedBox(height: 4),
        Text(
          trn(_transTotal, 'Translating {transDone} of {n} passages ({label})…', 'Translating {transDone} of {n} passages ({label})…', {'transDone': _transDone, 'label': AiTranslationSettings.provider.value.label}),
          style: TextStyle(color: settings.mutedColor, fontSize: 11.5),
        ),
      ],
      const SizedBox(height: 18),
      Divider(color: settings.mutedColor.withValues(alpha: .25), height: 1),
      const SizedBox(height: 20),
      ..._NovelBlockRenderer.buildWidgets(
        _blocks,
        translated: _translatedBlocks,
        viewMode: _viewMode,
        settings: settings,
        novelId: widget.novel.id,
        findQuery: _findQuery,
        onLongPressBlock: _quickTranslate,
      ),
      const SizedBox(height: 32),
      Divider(color: settings.mutedColor.withValues(alpha: .25), height: 1),
      const SizedBox(height: 22),
      LeftToRight(child: Wrap(alignment: WrapAlignment.center, spacing: 10, runSpacing: 10, children: [
        if (_hasPrev) PillButton(label: tr('Previous chapter'), icon: Icons.chevron_left_rounded, onTap: () => _goChapter(_chapterIndex - 1)),
        if (_hasNext)
          PillButton(label: tr('Next chapter'), icon: Icons.chevron_right_rounded, primary: true, onTap: () => _goChapter(_chapterIndex + 1))
        else
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(tr("You're all caught up."), style: TextStyle(color: settings.mutedColor, fontSize: 13.5, fontWeight: FontWeight.w600)),
          ),
      ])),
    ]);
  }

  Widget _topBar(NovelReaderSettings s, double top) => Container(
    padding: EdgeInsets.fromLTRB(10, top + 6, 10, 6),
    decoration: BoxDecoration(
      color: s.backgroundColor.withValues(alpha: .96),
    ),
    child: DpadRail(
      onEdge: _picture.toWindowBar,
      child: Row(children: [
        _HudButton(icon: Icons.arrow_back_rounded, label: tr('Back'), color: s.textColor, onTap: () => Navigator.of(context).maybePop()),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            ownText(_chapter.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: s.textColor, fontWeight: FontWeight.w700, fontSize: 14)),
            Text(
              tr('{title} · {n} of {n2}', {'title': widget.novel.title, 'n': _chapterIndex + 1, 'n2': widget.chapters.length}),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: s.mutedColor, fontSize: 11.5),
            ),
          ]),
        ),
        const SizedBox(width: 8),
        _HudButton(icon: Icons.search_rounded, label: tr('Find in chapter'), color: s.textColor, lit: _showFind, onTap: _toggleFind),
        _HudButton(
          icon: Icons.translate_rounded,
          label: tr('AI translation'),
          color: s.textColor,
          lit: _translatedBlocks != null && _viewMode != NovelTranslationViewMode.original,
          busy: _translating,
          onTap: _openTranslationSheet,
        ),
        _HudButton(icon: Icons.refresh_rounded, label: tr('Load the chapter again'), color: s.textColor, onTap: () => _loadChapter(_chapterIndex, refresh: true)),
        _HudButton(icon: Icons.format_list_bulleted_rounded, label: tr('Chapters'), color: s.textColor, focusNode: _chaptersButton, onTap: _openChapterSheet),
        _HudButton(icon: Icons.text_fields_rounded, label: tr('Reader settings'), color: s.textColor, onTap: _openSettingsSheet),
      ]),
    ),
  );

  Widget _bottomBar(NovelReaderSettings s, double bottom) {
    final paged = s.readingMode == NovelReadingMode.paged;
    final sliderLabel = paged && _pageRanges.isNotEmpty
        ? '${_pageIndex + 1}/${_pageRanges.length}'
        : '${(_lastFraction * 100).round()}%';
    return Container(
    padding: EdgeInsets.fromLTRB(10, 4, 10, bottom + 8),
    decoration: BoxDecoration(
      color: s.backgroundColor.withValues(alpha: .96),
    ),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      if (!_loading && _error == null)
        Row(children: [
          _HudButton(icon: Icons.chevron_left_rounded, label: tr('Previous chapter'), color: s.textColor, onTap: _hasPrev ? () => _goChapter(_chapterIndex - 1) : null),
          SizedBox(
            width: 44,
            child: ownText(sliderLabel, textAlign: TextAlign.center, style: TextStyle(color: s.mutedColor, fontSize: 11.5, fontWeight: FontWeight.w700)),
          ),
          Expanded(
            // (for a pointer: a D-pad scrolls with Up and Down)
            child: ExcludeFocus(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  activeTrackColor: VyseColors.accent,
                  inactiveTrackColor: s.mutedColor.withValues(alpha: .25),
                  thumbColor: VyseColors.accent,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                ),
                child: VyseSlider(
                  value: _lastFraction.clamp(0.0, 1.0),
                  onChanged: (v) {
                    if (paged && _pageCtrl.hasClients && _pageRanges.length > 1) {
                      final idx = (v * (_pageRanges.length - 1)).round().clamp(0, _pageRanges.length - 1);
                      _pageCtrl.jumpToPage(idx);
                      setState(() {
                        _pageIndex = idx;
                        _lastFraction = v;
                      });
                      return;
                    }
                    if (!_scroll.hasClients) return;
                    final max = _scroll.position.maxScrollExtent;
                    if (max <= 0) return;
                    final target = (max * v).clamp(0.0, max);
                    _restoringScroll = true;
                    _scroll.jumpTo(target);
                    _restoringScroll = false;
                    setState(() {
                      _lastFraction = v;
                      _lastOffset = target;
                    });
                  },
                  onChangeEnd: (_) => unawaited(_persistProgressNow()),
                ),
              ),
            ),
          ),
          _HudButton(icon: Icons.chevron_right_rounded, label: tr('Next chapter'), color: s.textColor, onTap: _hasNext ? () => _goChapter(_chapterIndex + 1) : null),
        ]),
      DpadRail(
        child: LeftToRight(child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _HudButton(icon: Icons.format_list_bulleted_rounded, label: tr('Chapters'), color: s.textColor, onTap: _openChapterSheet),
            if (_autoScrolling) ...[
              _HudButton(
                icon: Icons.remove_rounded,
                label: tr('Slower'),
                color: s.textColor,
                onTap: () => NovelReaderSettings.save(s.copyWith(autoScrollSpeed: s.autoScrollSpeed - 8)),
              ),
              SizedBox(
                width: 34,
                child: ownText('${s.autoScrollSpeed.round()}', textAlign: TextAlign.center, style: TextStyle(color: VyseColors.accent, fontSize: 12, fontWeight: FontWeight.w700)),
              ),
              _HudButton(
                icon: Icons.add_rounded,
                label: tr('Faster'),
                color: s.textColor,
                onTap: () => NovelReaderSettings.save(s.copyWith(autoScrollSpeed: s.autoScrollSpeed + 8)),
              ),
            ],
            _HudButton(
              icon: _autoScrolling ? Icons.pause_rounded : Icons.play_arrow_rounded,
              label: _autoScrolling ? tr('Stop scrolling') : tr('Scroll by itself (A)'),
              color: s.textColor,
              lit: _autoScrolling,
              onTap: _toggleAutoScroll,
            ),
            _HudButton(
              icon: s.theme.isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
              label: s.theme.isDark ? tr('Light theme') : tr('Dark theme'),
              color: s.textColor,
              onTap: () => _toggleNightTheme(s),
            ),
            _HudButton(
              icon: Icons.text_fields_rounded,
              label: tr('Reader settings'),
              color: s.textColor,
              onTap: _openSettingsSheet,
            ),
          ],
        )),
      ),
    ]),
  );
  }
}

/// A round button of the reader's bars, in the reading theme's colours. Without [onTap] it is
/// dimmed and a D-pad passes over it.
class _HudButton extends StatelessWidget {
  const _HudButton({required this.icon, required this.label, required this.color, required this.onTap, this.lit = false, this.busy = false, this.focusNode});
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;
  final bool lit;
  final bool busy;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: label,
    onTap: onTap,
    focusNode: focusNode,
    builder: (context, hovered, pressed) => AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: 42,
      height: 42,
      decoration: BoxDecoration(shape: BoxShape.circle, color: color.withValues(alpha: hovered ? .16 : (lit ? .08 : 0))),
      child: Center(
        child: busy
            ? SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: VyseColors.accent))
            : Icon(icon, size: 21, color: onTap == null ? color.withValues(alpha: .3) : (lit ? VyseColors.accent : color)),
      ),
    ),
  );
}

/// The top of a sheet: its title, and what goes beside it.
class _SheetHead extends StatelessWidget {
  const _SheetHead({required this.title, this.trailing});
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(_sheetPad(context), 18, _sheetPad(context), 12),
    child: Row(children: [
      Expanded(child: ownText(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
      ?trailing,
    ]),
  );
}

double _sheetPad(BuildContext context) => Layout.isPhone(context) ? 18 : 26;

/// A sheet's own words over a group of its settings.
Widget _label(String text) => Padding(
  padding: const EdgeInsets.only(bottom: 8),
  child: ownText(text, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: VyseColors.textSoft)),
);

/// Every chapter, the one you are on lit and in view; one picked is handed back.
const int novelChapterPageSize = 100;

/// Whether chapter [c] at zero-based list index [index] matches a user search [query]
/// (by title substring, 1-based index, or chapter number).
bool novelChapterMatches(NovelChapter c, int index, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  if (c.name.toLowerCase().contains(q)) return true;
  if ('${index + 1}'.contains(q)) return true;
  final numStr = c.chapterNumber == null ? '' : '${c.chapterNumber}'.replaceFirst(RegExp(r'\.0$'), '');
  return numStr.isNotEmpty && numStr.contains(q);
}

/// Compact pagination bar (`< Prev`, windowed page numbers, `Next >`, and `All`).
class ChapterPageBar extends StatelessWidget {
  const ChapterPageBar({
    super.key,
    required this.page,
    required this.pageCount,
    required this.showAll,
    required this.onPickPage,
    required this.onToggleAll,
    this.hasMoreRemote = false,
    this.loadingRemote = false,
    this.onLoadNextRemote,
  });

  final int page;
  final int pageCount;
  final bool showAll;
  final ValueChanged<int> onPickPage;
  final VoidCallback onToggleAll;
  final bool hasMoreRemote;
  final bool loadingRemote;
  final VoidCallback? onLoadNextRemote;

  List<int> _visiblePages() {
    if (pageCount <= 7) return [for (var i = 0; i < pageCount; i++) i];
    final set = <int>{0, pageCount - 1, page};
    if (page > 0) set.add(page - 1);
    if (page + 1 < pageCount) set.add(page + 1);
    final sorted = set.toList()..sort();
    return sorted;
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visiblePages();
    final canPrev = !showAll && page > 0;
    final canNextLocal = !showAll && page + 1 < pageCount;
    final canNextRemote = !showAll && page + 1 >= pageCount && hasMoreRemote && !loadingRemote && onLoadNextRemote != null;

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DpadRail(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FilterChipPill(
              label: tr('Prev'),
              icon: Icons.chevron_left_rounded,
              selected: false,
              onTap: canPrev ? () => onPickPage(page - 1) : () {},
            ),
            const SizedBox(width: 6),
            for (var idx = 0; idx < visible.length; idx++) ...[
              if (idx > 0 && visible[idx] - visible[idx - 1] > 1)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text('…', style: TextStyle(color: VyseColors.textFaint, fontWeight: FontWeight.w700)),
                ),
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: FilterChipPill(
                  label: '${visible[idx] + 1}',
                  selected: !showAll && visible[idx] == page,
                  onTap: () => onPickPage(visible[idx]),
                ),
              ),
            ],
            FilterChipPill(
              label: loadingRemote ? tr('Loading…') : (canNextRemote ? tr('More') : tr('Next')),
              icon: Icons.chevron_right_rounded,
              selected: false,
              onTap: canNextLocal
                  ? () => onPickPage(page + 1)
                  : (canNextRemote ? onLoadNextRemote! : () {}),
            ),
            const SizedBox(width: 6),
            FilterChipPill(
              label: tr('All'),
              selected: showAll,
              onTap: onToggleAll,
            ),
          ],
        ),
      ),
    );
  }
}

class _ChapterSheet extends StatefulWidget {
  const _ChapterSheet({required this.chapters, required this.current});
  final List<NovelChapter> chapters;
  final int current;

  @override
  State<_ChapterSheet> createState() => _ChapterSheetState();
}

class _ChapterSheetState extends State<_ChapterSheet> {
  static const _rowH = 54.0;
  final _filter = TextEditingController();
  late int? _uiPage = widget.chapters.length > novelChapterPageSize
      ? (widget.current ~/ novelChapterPageSize).clamp(0, (widget.chapters.length - 1) ~/ novelChapterPageSize)
      : null;
  bool _newestFirst = false;
  String _query = '';
  late final ScrollController _list;

  @override
  void initState() {
    super.initState();
    final localIdx = _uiPage == null ? widget.current : widget.current - (_uiPage! * novelChapterPageSize);
    _list = ScrollController(initialScrollOffset: (localIdx - 2).clamp(0, novelChapterPageSize) * _rowH);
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

  @override
  Widget build(BuildContext context) {
    final total = widget.chapters.length;
    final order = [for (var i = 0; i < total; i++) _newestFirst ? total - 1 - i : i];
    final filtered = _query.isEmpty ? order : [for (final i in order) if (novelChapterMatches(widget.chapters[i], i, _query)) i];
    final paged = _query.isEmpty && filtered.length > novelChapterPageSize;
    final pageCount = paged ? (filtered.length + novelChapterPageSize - 1) ~/ novelChapterPageSize : 1;
    final safePage = paged && _uiPage != null ? _uiPage!.clamp(0, pageCount - 1) : 0;
    final shown = paged && _uiPage != null
        ? filtered.sublist(safePage * novelChapterPageSize, (safePage + 1) * novelChapterPageSize > filtered.length ? filtered.length : (safePage + 1) * novelChapterPageSize)
        : filtered;
    final pad = _sheetPad(context);

    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .76,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _SheetHead(title: tr('Chapters · {n}', {'n': total})),
          if (total > 5)
            Padding(
              padding: EdgeInsets.fromLTRB(pad, 0, pad, 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Expanded(
                    child: VyseSearchField(
                      controller: _filter,
                      hint: tr('Find a chapter'),
                      height: 38,
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilterChipPill(
                    label: _newestFirst ? tr('Newest') : tr('Oldest'),
                    icon: Icons.swap_vert_rounded,
                    selected: _newestFirst,
                    onTap: () => setState(() {
                      _newestFirst = !_newestFirst;
                      if (_uiPage != null) _uiPage = 0;
                    }),
                  ),
                ]),
                if (paged) ...[
                  const SizedBox(height: 8),
                  ChapterPageBar(
                    page: safePage,
                    pageCount: pageCount,
                    showAll: _uiPage == null,
                    onPickPage: (p) {
                      setState(() => _uiPage = p);
                      if (_list.hasClients) _list.jumpTo(0);
                    },
                    onToggleAll: () {
                      setState(() => _uiPage = _uiPage == null ? 0 : null);
                      if (_list.hasClients) _list.jumpTo(0);
                    },
                  ),
                ],
              ]),
            ),
          Divider(height: 1, color: VyseColors.stroke),
          Expanded(
            child: shown.isEmpty
                ? Center(
                    child: Text(
                      'No chapter matching "$_query"',
                      style: TextStyle(fontSize: 13, color: VyseColors.textDim),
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
                            // with a D-pad the list opens on the chapter you are on
                            autofocus: here,
                            focusRadius: 10,
                            onTap: () => Navigator.of(context).pop(i),
                            builder: (context, hovered, _) => AnimatedContainer(
                              duration: const Duration(milliseconds: 140),
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(10),
                                color: here ? VyseColors.accent.withValues(alpha: .14) : VyseColors.ink.withValues(alpha: hovered ? .08 : 0),
                              ),
                              child: Row(children: [
                                SizedBox(
                                  width: 44,
                                  child: Text('${i + 1}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: here ? VyseColors.accent : VyseColors.textFaint)),
                                ),
                                Expanded(
                                  child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                                    Text(
                                      c.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 13.5, fontWeight: here ? FontWeight.w800 : FontWeight.w600, color: here ? VyseColors.accent : VyseColors.text),
                                    ),
                                    if (c.releaseTime.isNotEmpty)
                                      Text(c.releaseTime, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: VyseColors.textFaint)),
                                  ]),
                                ),
                                if (here) Icon(Icons.auto_stories_rounded, size: 16, color: VyseColors.accent),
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

/// The reader's look (theme, type, spacing) and its controls, each a stepper, chip or switch
/// a remote can work.
class _ReaderSettingsSheet extends StatefulWidget {
  const _ReaderSettingsSheet({required this.novelId});
  final String novelId;

  @override
  State<_ReaderSettingsSheet> createState() => _ReaderSettingsSheetState();
}

class _ReaderSettingsSheetState extends State<_ReaderSettingsSheet> {
  bool _controls = false;

  void _save(NovelReaderSettings s) => unawaited(NovelReaderSettings.save(s));

  @override
  Widget build(BuildContext context) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .85),
      child: ValueListenableBuilder<NovelReaderSettings>(
        valueListenable: NovelReaderSettings.current,
        builder: (context, s, _) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _SheetHead(
            title: tr('Reader settings'),
            trailing: PillButton(label: tr('Reset'), icon: Icons.restart_alt_rounded, onTap: () => unawaited(NovelReaderSettings.reset())),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(_sheetPad(context), 0, _sheetPad(context), 12),
            child: DpadRail(
              child: Row(children: [
                FilterChipPill(label: tr('Look'), icon: Icons.text_fields_rounded, selected: !_controls, tab: true, onTap: () => setState(() => _controls = false)),
                const SizedBox(width: 8),
                FilterChipPill(label: tr('Controls'), icon: Icons.tune_rounded, selected: _controls, tab: true, onTap: () => setState(() => _controls = true)),
              ]),
            ),
          ),
          Divider(height: 1, color: VyseColors.stroke),
          Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(_sheetPad(context), 16, _sheetPad(context), 24),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _controls ? _controlsPart(s) : _lookPart(s)),
            ),
          ),
        ]),
      ),
    ),
  );

  List<Widget> _lookPart(NovelReaderSettings s) => [
    _label(tr('Brightness')),
    Row(children: [
      Icon(Icons.brightness_low_rounded, size: 18, color: VyseColors.textDim),
      Expanded(
        child: VyseSlider(
          value: ((s.brightness - 0.35) / 0.65).clamp(0.0, 1.0),
          onChanged: (v) => _save(s.copyWith(brightness: 0.35 + v * 0.65)),
        ),
      ),
      Icon(Icons.brightness_high_rounded, size: 18, color: VyseColors.textDim),
      const SizedBox(width: 6),
      SizedBox(
        width: 40,
        child: ownText('${(s.brightness * 100).round()}%', textAlign: TextAlign.end, style: TextStyle(color: VyseColors.textDim, fontSize: 12, fontWeight: FontWeight.w700)),
      ),
    ]),
    const SizedBox(height: 12),
    _label(tr('Reading mode')),
    Wrap(spacing: 8, runSpacing: 8, children: [
      FilterChipPill(
        label: tr('Scroll'),
        icon: Icons.swap_vert_rounded,
        selected: s.readingMode == NovelReadingMode.scroll,
        onTap: () => _save(s.copyWith(readingMode: NovelReadingMode.scroll)),
      ),
      FilterChipPill(
        label: tr('Page flip'),
        icon: Icons.swap_horiz_rounded,
        selected: s.readingMode == NovelReadingMode.paged,
        onTap: () => _save(s.copyWith(readingMode: NovelReadingMode.paged)),
      ),
    ]),
    const SizedBox(height: 16),
    _label(tr('Theme')),
    Wrap(spacing: 8, runSpacing: 8, children: [
      for (final t in NovelReaderTheme.values) _ThemeSwatch(settings: s.copyWith(theme: t), label: t.label, selected: s.theme == t, onTap: () => _save(s.copyWith(theme: t))),
    ]),
    const SizedBox(height: 18),
    _label(trAs('Type (letters)', 'Type')),
    Wrap(spacing: 8, runSpacing: 8, children: [
      for (final f in NovelFontFamily.values) FilterChipPill(label: f.label, selected: s.fontFamily == f, onTap: () => _save(s.copyWith(fontFamily: f))),
    ]),
    const SizedBox(height: 10),
    _Stepper(label: tr('Text size'), value: '${s.fontSize.round()}', onLess: () => _save(s.copyWith(fontSize: s.fontSize - 1)), onMore: () => _save(s.copyWith(fontSize: s.fontSize + 1))),
    _Stepper(
      label: tr('Line spacing'),
      value: s.lineHeight.toStringAsFixed(2),
      onLess: () => _save(s.copyWith(lineHeight: s.lineHeight - .05)),
      onMore: () => _save(s.copyWith(lineHeight: s.lineHeight + .05)),
    ),
    _Stepper(
      label: tr('Space between paragraphs'),
      value: '${s.paragraphSpacing.round()}',
      onLess: () => _save(s.copyWith(paragraphSpacing: s.paragraphSpacing - 2)),
      onMore: () => _save(s.copyWith(paragraphSpacing: s.paragraphSpacing + 2)),
    ),
    _Stepper(
      label: tr('Side margins'),
      value: '${s.horizontalPadding.round()}',
      onLess: () => _save(s.copyWith(horizontalPadding: s.horizontalPadding - 4)),
      onMore: () => _save(s.copyWith(horizontalPadding: s.horizontalPadding + 4)),
    ),
    _Stepper(
      label: tr('Column width'),
      value: '${s.maxWidth.round()}',
      onLess: () => _save(s.copyWith(maxWidth: s.maxWidth - 40)),
      onMore: () => _save(s.copyWith(maxWidth: s.maxWidth + 40)),
    ),
    _Stepper(
      label: tr('Brightness'),
      value: '${(s.brightness * 100).round()}%',
      onLess: () => _save(s.copyWith(brightness: s.brightness - .05)),
      onMore: () => _save(s.copyWith(brightness: s.brightness + .05)),
    ),
    _SwitchRow(title: tr('Justify paragraphs'), subtitle: tr('Both edges of each line even'), value: s.justifyText, onChanged: (v) => _save(s.copyWith(justifyText: v))),
  ];

  List<Widget> _controlsPart(NovelReaderSettings s) => [
    _label(tr('Tap zones')),
    Wrap(spacing: 8, runSpacing: 8, children: [
      for (final mode in NovelTapMode.values)
        FilterChipPill(
          label: mode.label,
          selected: s.tapMode == mode,
          onTap: () => _save(s.copyWith(tapMode: mode, tapToScroll: mode != NovelTapMode.menuOnly)),
        ),
    ]),
    const SizedBox(height: 12),
    _SwitchRow(title: tr('Smooth scrolling'), subtitle: tr('A screenful glides instead of jumping'), value: s.pageTurnAnimation, onChanged: (v) => _save(s.copyWith(pageTurnAnimation: v))),
    _SwitchRow(
      title: tr('Volume keys scroll'),
      subtitle: tr('Volume up and down move a screenful'),
      value: s.volumeKeyTurn,
      onChanged: (v) => _save(s.copyWith(volumeKeyTurn: v)),
    ),
    _SwitchRow(title: tr('Keep the screen on'), subtitle: tr('While a chapter is open'), value: s.keepScreenAwake, onChanged: (v) => _save(s.copyWith(keepScreenAwake: v))),
    _SwitchRow(
      title: tr('Progress line'),
      subtitle: tr('A thin line at the foot of the screen while the bars are hidden'),
      value: s.showProgressBar,
      onChanged: (v) => _save(s.copyWith(showProgressBar: v)),
    ),
    _Stepper(
      label: tr('Auto-scroll speed'),
      value: '${s.autoScrollSpeed.round()}',
      onLess: () => _save(s.copyWith(autoScrollSpeed: s.autoScrollSpeed - 8)),
      onMore: () => _save(s.copyWith(autoScrollSpeed: s.autoScrollSpeed + 8)),
    ),
    const SizedBox(height: 8),
    _SwitchRow(
      title: tr('Highlight dialogue'),
      subtitle: tr('Tint spoken lines in quotes and dashes'),
      value: s.highlightDialogue,
      onChanged: (v) => _save(s.copyWith(highlightDialogue: v)),
    ),
    _SwitchRow(
      title: tr('Clean web-novel formatting'),
      subtitle: tr('Tidy stray spaces, blank paragraphs and broken ellipses'),
      value: s.cleanFormatting,
      onChanged: (v) => _save(s.copyWith(cleanFormatting: v)),
    ),
    _SwitchRow(
      title: tr('Reading ruler'),
      subtitle: tr('Show a subtle horizontal focus band across the page'),
      value: s.readingRuler,
      onChanged: (v) => _save(s.copyWith(readingRuler: v)),
    ),
    const SizedBox(height: 10),
    Align(
      alignment: AlignmentDirectional.centerStart,
      child: PillButton(
        label: s.proofreadRules.isEmpty
            ? tr('Proofread rules')
            : tr('Proofread rules ({n})', {'n': s.proofreadRules.length}),
        icon: Icons.find_replace_rounded,
        onTap: () => showVyseSheet<void>(
          context: context,
          backgroundColor: VyseColors.surfaceHi,
          isScrollControlled: true,
          builder: (_) => _ProofreadRulesSheet(novelId: widget.novelId),
        ),
      ),
    ),
  ];
}

/// Compact editor for Readest-style per-book and global proofread / text-replace rules.
class _ProofreadRulesSheet extends StatefulWidget {
  const _ProofreadRulesSheet({required this.novelId});
  final String novelId;

  @override
  State<_ProofreadRulesSheet> createState() => _ProofreadRulesSheetState();
}

class _ProofreadRulesSheetState extends State<_ProofreadRulesSheet> {
  final _find = TextEditingController();
  final _replace = TextEditingController();
  bool _regex = false;
  bool _bookOnly = true;

  @override
  void dispose() {
    _find.dispose();
    _replace.dispose();
    super.dispose();
  }

  void _add(NovelReaderSettings s) {
    final f = _find.text;
    if (f.isEmpty) return;
    final next = ProofreadRule(
      find: f,
      replace: _replace.text,
      isRegex: _regex,
      bookId: _bookOnly ? widget.novelId : null,
    );
    unawaited(NovelReaderSettings.save(s.copyWith(proofreadRules: [...s.proofreadRules, next])));
    _find.clear();
    _replace.clear();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .82),
      child: ValueListenableBuilder<NovelReaderSettings>(
        valueListenable: NovelReaderSettings.current,
        builder: (context, s, _) => Padding(
          padding: EdgeInsets.fromLTRB(_sheetPad(context), 16, _sheetPad(context), 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _SheetHead(title: tr('Proofread rules')),
            TextField(controller: _find, decoration: InputDecoration(labelText: tr('Find text'))),
            const SizedBox(height: 8),
            TextField(controller: _replace, decoration: InputDecoration(labelText: tr('Replace with'))),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              FilterChipPill(label: tr('This novel only'), selected: _bookOnly, onTap: () => setState(() => _bookOnly = !_bookOnly)),
              FilterChipPill(label: tr('Regex'), selected: _regex, onTap: () => setState(() => _regex = !_regex)),
              PillButton(label: tr('Add rule'), icon: Icons.add_rounded, primary: true, onTap: () => _add(s)),
            ]),
            const SizedBox(height: 12),
            if (s.proofreadRules.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(tr('No proofread rules yet.'), style: TextStyle(color: VyseColors.textDim, fontSize: 13)),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: s.proofreadRules.length,
                  separatorBuilder: (_, _) => Divider(height: 1, color: VyseColors.stroke),
                  itemBuilder: (_, i) {
                    final r = s.proofreadRules[i];
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: ownText('${r.find} → ${r.replace}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                      subtitle: Text(
                        [if (r.bookId != null) tr('This novel') else tr('All novels'), if (r.isRegex) tr('Regex')].join(' · '),
                        style: TextStyle(color: VyseColors.textDim, fontSize: 11.5),
                      ),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        Switch(
                          value: r.enabled,
                          onChanged: (v) {
                            final copy = [...s.proofreadRules];
                            copy[i] = r.copyWith(enabled: v);
                            unawaited(NovelReaderSettings.save(s.copyWith(proofreadRules: copy)));
                          },
                        ),
                        IconButton(
                          tooltip: tr('Delete'),
                          icon: const Icon(Icons.delete_outline_rounded, size: 18),
                          onPressed: () {
                            final copy = [...s.proofreadRules]..removeAt(i);
                            unawaited(NovelReaderSettings.save(s.copyWith(proofreadRules: copy)));
                          },
                        ),
                      ]),
                    );
                  },
                ),
              ),
          ]),
        ),
      ),
    ),
  );
}

/// A reading theme: its page colour with a line of its text on it.
class _ThemeSwatch extends StatelessWidget {
  const _ThemeSwatch({required this.settings, required this.label, required this.selected, required this.onTap});
  final NovelReaderSettings settings;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    focusRadius: 12,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: 96,
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        color: settings.backgroundColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: selected ? VyseColors.accent : Colors.transparent, width: 2),
      ),
      child: Column(children: [
        Text('Aa', style: TextStyle(color: settings.textColor, fontSize: 17, fontWeight: FontWeight.w700)),
        const SizedBox(height: 2),
        ownText(label, style: TextStyle(color: settings.mutedColor, fontSize: 11.5, fontWeight: FontWeight.w600)),
      ]),
    ),
  );
}

/// A number setting: its name, then − value +.
class _Stepper extends StatelessWidget {
  const _Stepper({required this.label, required this.value, required this.onLess, required this.onMore});
  final String label;
  final String value;
  final VoidCallback onLess;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(children: [
      Expanded(child: ownText(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600))),
      DpadRail(
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          _RoundStep(icon: Icons.remove_rounded, label: tr('Less'), onTap: onLess),
          SizedBox(
            width: 64,
            child: ownText(value, textAlign: TextAlign.center, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])),
          ),
          _RoundStep(icon: Icons.add_rounded, label: tr('More'), onTap: onMore),
        ]),
      ),
    ]),
  );
}

class _RoundStep extends StatelessWidget {
  const _RoundStep({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: label,
    onTap: onTap,
    builder: (context, hovered, pressed) => AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      width: 38,
      height: 38,
      decoration: Look.box(shape: BoxShape.circle, color: VyseColors.ink.withValues(alpha: hovered ? .18 : .08)),
      child: Icon(icon, size: 18, color: VyseColors.text),
    ),
  );
}

/// A switch setting: the whole row is what is pressed.
class _SwitchRow extends StatelessWidget {
  const _SwitchRow({required this.title, required this.subtitle, required this.value, required this.onChanged});
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Pressable(
      onTap: () => onChanged(!value),
      focusRadius: 10,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: Look.box(borderRadius: BorderRadius.circular(14), color: VyseColors.ink.withValues(alpha: hovered ? .06 : 0)),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ownText(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              ownText(subtitle, style: TextStyle(fontSize: 12, color: VyseColors.textDim, height: 1.3)),
            ]),
          ),
          const SizedBox(width: 14),
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: 46,
            height: 26,
            padding: const EdgeInsets.all(3),
            alignment: value ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
            decoration: Look.box(borderRadius: BorderRadius.circular(17), color: value ? VyseColors.accent : VyseColors.ink.withValues(alpha: .14)),
            child: Container(width: 20, height: 20, decoration: BoxDecoration(shape: BoxShape.circle, color: value ? VyseColors.onAccent : Colors.white)),
          ),
        ]),
      ),
    ),
  );
}

/// AI translation of the chapter: which engine, into what, how it is shown, and Translate.
class _TranslationSheet extends StatefulWidget {
  const _TranslationSheet({
    required this.viewMode,
    required this.translating,
    required this.translated,
    required this.progress,
    required this.error,
    required this.onViewMode,
    required this.onTranslate,
    required this.onSettings,
  });

  final NovelTranslationViewMode viewMode;
  final bool translating;
  final bool translated;
  final (int, int) progress;
  final String? error;
  final ValueChanged<NovelTranslationViewMode> onViewMode;
  final VoidCallback onTranslate;
  final VoidCallback onSettings;

  @override
  State<_TranslationSheet> createState() => _TranslationSheetState();
}

class _TranslationSheetState extends State<_TranslationSheet> {
  late var _mode = widget.viewMode;

  Future<void> _pickLanguage(BuildContext anchor) async {
    final box = anchor.findRenderObject() as RenderBox?;
    final overlay = Overlay.of(anchor).context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;
    final at = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
    final code = await showVyseMenu<String>(
      context: anchor,
      color: VyseColors.surfaceHi,
      position: RelativeRect.fromRect(at, Offset.zero & overlay.size),
      initialValue: AiTranslationSettings.targetLanguage.value,
      items: [for (final l in kTranslationLanguages) PopupMenuItem(value: l.code, height: 40, child: ownText(l.name))],
    );
    if (code != null) await AiTranslationSettings.setTargetLanguage(code);
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .85),
      child: ListenableBuilder(
        listenable: Listenable.merge([AiTranslationSettings.provider, AiTranslationSettings.targetLanguage, AiTranslationSettings.configRevision]),
        builder: (context, _) {
          final provider = AiTranslationSettings.provider.value;
          final lang = AiTranslationSettings.targetLanguage.value;
          final (done, total) = widget.progress;
          return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _SheetHead(
              title: tr('AI translation'),
              trailing: PillButton(
                label: tr('AI settings'),
                icon: Icons.settings_outlined,
                onTap: () {
                  Navigator.of(context).pop();
                  widget.onSettings();
                },
              ),
            ),
            Divider(height: 1, color: VyseColors.stroke),
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(_sheetPad(context), 16, _sheetPad(context), 22),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _label(tr('Engine')),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final p in TranslationProvider.values)
                      // (a long name made smaller on a narrow screen, not run past its edge)
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: AlignmentDirectional.centerStart,
                        child: FilterChipPill(label: p.label, selected: p == provider, onTap: () => unawaited(AiTranslationSettings.setProvider(p))),
                      ),
                  ]),
                  const SizedBox(height: 18),
                  _label(tr('Into')),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Builder(
                      builder: (anchor) => Pressable(
                        onTap: () => _pickLanguage(anchor),
                        builder: (context, hovered, _) => AnimatedContainer(
                          duration: const Duration(milliseconds: 150),
                          padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 10, 10),
                          decoration: Look.box(color: VyseColors.ink.withValues(alpha: hovered ? .14 : .07), borderRadius: BorderRadius.circular(14)),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Text(tr(languageNameForCode(lang)), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                            const SizedBox(width: 6),
                            Icon(Icons.expand_more_rounded, size: 18, color: VyseColors.textDim),
                          ]),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  _label(tr('Show')),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final m in NovelTranslationViewMode.values)
                      FilterChipPill(
                        label: m.label,
                        selected: m == _mode,
                        onTap: () {
                          setState(() => _mode = m);
                          widget.onViewMode(m);
                        },
                      ),
                  ]),
                  if (widget.error != null) ...[
                    const SizedBox(height: 14),
                    ownText(widget.error!, style: TextStyle(color: VyseColors.alert, fontSize: 12.5)),
                  ],
                  const SizedBox(height: 20),
                  PillButton(
                    label: widget.translating
                        ? tr('Translating ({done} of {total})…', {'done': done, 'total': total})
                        : widget.translated
                        ? tr('Translate this chapter again')
                        : tr('Translate this chapter'),
                    icon: widget.translated ? Icons.refresh_rounded : Icons.auto_awesome_rounded,
                    primary: true,
                    expand: true,
                    onTap: widget.translating
                        ? () {}
                        : () {
                            Navigator.of(context).pop();
                            widget.onTranslate();
                          },
                  ),
                ]),
              ),
            ),
          ]);
        },
      ),
    ),
  );
}

/// A paragraph translated on its own (it was held down), and pinning a term of it to the
/// glossary so every chapter translates it the same way.
class _QuickTranslateSheet extends StatefulWidget {
  const _QuickTranslateSheet({required this.text});
  final String text;

  @override
  State<_QuickTranslateSheet> createState() => _QuickTranslateSheetState();
}

class _QuickTranslateSheetState extends State<_QuickTranslateSheet> {
  late final Future<String> _out = AiTranslationService.instance.translateQuick(widget.text);

  Future<void> _pin(String? translated) async {
    final term = TextEditingController(text: widget.text.length > 48 ? '' : widget.text);
    final means = TextEditingController(text: translated ?? '');
    final ok = await showVyseDialog<bool>(
      context: context,
      builder: (d) => VyseAlertDialog(
        backgroundColor: VyseColors.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        title: Text(tr('Pin to the glossary'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: term, decoration: InputDecoration(labelText: tr('Term'))),
            const SizedBox(height: 8),
            TextField(controller: means, decoration: InputDecoration(labelText: tr('Always translated as'))),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(d).pop(false), child: Text(tr('Cancel'))),
          TextButton(onPressed: () => Navigator.of(d).pop(true), child: Text(tr('Pin'))),
        ],
      ),
    );
    if (ok == true) await AiTranslationSettings.addGlossaryEntry(term.text, means.text);
    term.dispose();
    means.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: FutureBuilder<String>(
      future: _out,
      builder: (context, snap) => Padding(
        padding: EdgeInsets.fromLTRB(_sheetPad(context), 0, _sheetPad(context), 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.only(top: 18, bottom: 10),
            child: Row(children: [
              Expanded(
                child: Text(
                  tr('Translated into {language}', {'language': tr(languageNameForCode(AiTranslationSettings.targetLanguage.value))}),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
              ),
              PillButton(label: tr('Glossary'), icon: Icons.bookmark_add_outlined, onTap: () => _pin(snap.data)),
            ]),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 110),
            child: SingleChildScrollView(child: SelectableText(widget.text, style: TextStyle(fontSize: 12.5, color: VyseColors.textDim))),
          ),
          Divider(height: 22, color: VyseColors.stroke),
          if (snap.connectionState != ConnectionState.done)
            Row(children: [
              SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: VyseColors.accent)),
              const SizedBox(width: 10),
              Text(tr('Translating…'), style: TextStyle(color: VyseColors.textDim)),
            ])
          else if (snap.hasError)
            ownText('${snap.error}'.replaceFirst('Exception: ', '').replaceFirst('Bad state: ', ''), style: TextStyle(color: VyseColors.alert, fontSize: 13))
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 180),
              child: SingleChildScrollView(child: SelectableText(snap.data ?? '', style: const TextStyle(fontSize: 14.5, height: 1.45))),
            ),
        ]),
      ),
    ),
  );
}

/// Renders parsed [NovelBlockItem]s with Original, Translated, or Bilingual layout
/// and long-press paragraph quick-translation.
abstract final class _NovelBlockRenderer {
  static List<Widget> buildWidgets(
    List<NovelBlockItem> blocks, {
    required List<String>? translated,
    required NovelTranslationViewMode viewMode,
    required NovelReaderSettings settings,
    required String novelId,
    required String findQuery,
    required ValueChanged<String> onLongPressBlock,
  }) {
    final baseStyle = TextStyle(
      color: settings.textColor,
      fontSize: settings.fontSize,
      height: settings.lineHeight,
      fontFamily: settings.fontFamily.cssName,
    );
    if (blocks.isEmpty) {
      return [
        Text(
          tr('This chapter returned empty content.'),
          style: TextStyle(color: settings.mutedColor, fontSize: settings.fontSize, height: settings.lineHeight),
        ),
      ];
    }

    String transform(String raw) {
      var text = settings.cleanFormatting ? cleanNovelText(raw) : raw;
      if (settings.proofreadRules.isNotEmpty) {
        text = applyProofreadRules(text, settings.proofreadRules, novelId: novelId);
      }
      return text;
    }

    Widget richText(String text, TextStyle style, {TextAlign? textAlign}) {
      final dialogue = settings.highlightDialogue ? findDialogueRanges(text) : const <TextSpanRange>[];
      final needle = findQuery.toLowerCase();
      final hasQuery = needle.isNotEmpty && text.toLowerCase().contains(needle);
      if (dialogue.isEmpty && !hasQuery) {
        return ownText(text, textAlign: textAlign, style: style);
      }
      final dialogueColor = Color.lerp(style.color ?? settings.textColor, VyseColors.accent, 0.48) ?? VyseColors.accent;
      final hitBg = VyseColors.accent.withValues(alpha: 0.34);
      final spans = <TextSpan>[];
      final lower = hasQuery ? text.toLowerCase() : '';
      var i = 0;
      var dIdx = 0;
      while (i < text.length) {
        while (dIdx < dialogue.length && dialogue[dIdx].end <= i) {
          dIdx++;
        }
        final inDialogue = dIdx < dialogue.length && i >= dialogue[dIdx].start && i < dialogue[dIdx].end;
        final nextDialogueBoundary = dIdx < dialogue.length
            ? (inDialogue ? dialogue[dIdx].end : dialogue[dIdx].start)
            : text.length;
        final matchPos = hasQuery ? lower.indexOf(needle, i) : -1;
        if (matchPos == i) {
          final end = (i + needle.length).clamp(i, text.length);
          spans.add(TextSpan(
            text: text.substring(i, end),
            style: style.copyWith(color: inDialogue ? dialogueColor : style.color, backgroundColor: hitBg),
          ));
          i = end;
          continue;
        }
        final nextStop = matchPos > i && matchPos < nextDialogueBoundary ? matchPos : nextDialogueBoundary;
        final end = nextStop <= i ? text.length : nextStop;
        spans.add(TextSpan(
          text: text.substring(i, end),
          style: inDialogue ? style.copyWith(color: dialogueColor) : style,
        ));
        i = end;
      }
      return Text.rich(TextSpan(children: spans, style: style), textAlign: textAlign);
    }

    final out = <Widget>[];
    var transIdx = 0;

    for (final b in blocks) {
      if (b.kind == NovelBlockKind.image) {
        final src = b.imageUrl ?? '';
        if (src.isNotEmpty) {
          out.add(Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 520),
                child: NetImage(url: src, fit: BoxFit.contain, fallback: Icons.image_not_supported_rounded),
              ),
            ),
          ));
        }
        continue;
      }

      if (b.kind == NovelBlockKind.divider) {
        out.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Divider(color: settings.mutedColor.withValues(alpha: .35), thickness: 1),
        ));
        continue;
      }

      if (b.kind == NovelBlockKind.code) {
        out.add(Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: settings.mutedColor.withValues(alpha: .12),
          ),
          child: Text(apart(b.text), style: baseStyle.copyWith(fontFamily: 'monospace', fontSize: settings.fontSize * 0.86)),
        ));
        continue;
      }

      if (settings.cleanFormatting && b.kind == NovelBlockKind.paragraph && isBlankNovelParagraph(b.text)) {
        if (b.isTranslatable) transIdx++;
        continue;
      }

      String? trans;
      if (b.isTranslatable && translated != null && transIdx < translated.length) {
        trans = translated[transIdx++];
      } else if (b.isTranslatable) {
        transIdx++;
      }

      final showOrig = viewMode == NovelTranslationViewMode.original || viewMode == NovelTranslationViewMode.bilingual || trans == null;
      final showTrans = trans != null && viewMode != NovelTranslationViewMode.original;
      final origText = transform(b.text);
      final transText = trans == null ? null : transform(trans);
      final primary = showTrans ? transText! : origText;

      Widget buildStyledText(String text, {bool secondaryOrig = false}) {
        final effStyle = secondaryOrig
            ? baseStyle.copyWith(fontSize: settings.fontSize * 0.86, color: settings.mutedColor, height: settings.lineHeight * 0.94)
            : baseStyle;
        return ItsOwnWay(text: text, child: switch (b.kind) {
          NovelBlockKind.heading1 || NovelBlockKind.heading2 || NovelBlockKind.heading3 => Padding(
              padding: EdgeInsets.only(top: secondaryOrig ? 2 : 10, bottom: secondaryOrig ? 4 : 12),
              child: richText(
                text,
                effStyle.copyWith(
                  fontSize: (effStyle.fontSize ?? settings.fontSize) + (b.kind == NovelBlockKind.heading1 ? 5 : 3),
                  fontWeight: FontWeight.w800,
                  height: 1.3,
                ),
              ),
            ),
          NovelBlockKind.quote => Container(
              margin: EdgeInsets.only(bottom: secondaryOrig ? 6 : 14),
              padding: const EdgeInsetsDirectional.fromSTEB(14, 10, 12, 10),
              decoration: BoxDecoration(
                border: BorderDirectional(start: BorderSide(color: secondaryOrig ? settings.mutedColor.withValues(alpha: .4) : VyseColors.accent, width: 3)),
                color: settings.mutedColor.withValues(alpha: .08),
              ),
              child: richText(text, effStyle.copyWith(fontStyle: FontStyle.italic)),
            ),
          NovelBlockKind.listItem => Padding(
              padding: EdgeInsetsDirectional.only(start: 12, bottom: secondaryOrig ? 4 : 8),
              child: richText(text, effStyle),
            ),
          _ => Padding(
              padding: EdgeInsets.only(bottom: secondaryOrig ? 4 : settings.paragraphSpacing),
              child: richText(
                text,
                effStyle,
                textAlign: settings.justifyText ? TextAlign.justify : TextAlign.start,
              ),
            ),
        });
      }

      out.add(
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onLongPress: () => onLongPressBlock(b.text),
          child: showOrig && showTrans
              ? Column(
                  crossAxisAlignment: Lang.rtl ? CrossAxisAlignment.stretch : CrossAxisAlignment.start,
                  children: [
                    buildStyledText(origText, secondaryOrig: true),
                    Container(
                      padding: const EdgeInsetsDirectional.only(start: 10),
                      decoration: Look.box(
                        color: Look.fill,
                      ),
                      child: buildStyledText(transText!),
                    ),
                  ],
                )
              : buildStyledText(primary),
        ),
      );
    }
    return out;
  }
}
