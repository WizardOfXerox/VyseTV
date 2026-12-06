import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../data/novel/novel_library.dart';
import '../../data/novel/novel_plugins.dart';
import '../../data/translation/translation_service.dart';
import '../../data/translation/translation_settings.dart';
import '../../models/novel/novel.dart';
import '../../models/translation/translation_models.dart';
import '../../widgets/section_chrome.dart' show NetImage;
import '../profile/profile_page.dart';

/// Clean HTML-to-prose Light Novel reader with typography settings, chapter drawer,
/// scroll-position persistence, and next-chapter preloading.
class NovelReaderPage extends StatefulWidget {
  const NovelReaderPage({
    super.key,
    required this.novel,
    required this.source,
    required this.chapters,
    this.initialChapterIndex = 0,
    this.initialScrollFraction = 0.0,
  });

  final Novel novel;
  final NovelSource source;
  final List<NovelChapter> chapters;
  final int initialChapterIndex;
  final double initialScrollFraction;

  @override
  State<NovelReaderPage> createState() => _NovelReaderPageState();
}

class _NovelReaderPageState extends State<NovelReaderPage> {
  final _scroll = ScrollController();
  final _focus = FocusNode();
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
  int _loadGen = 0;

  NovelChapter get _chapter => widget.chapters[_chapterIndex];

  String? _translatedTitle;

  @override
  void initState() {
    super.initState();
    _pendingRestore = widget.initialScrollFraction.clamp(0.0, 1.0);
    _scroll.addListener(_onScroll);
    unawaited(AiTranslationSettings.reloadIfNeeded().then((_) {
      if (mounted) setState(() => _viewMode = AiTranslationSettings.novelViewMode.value);
    }));
    _loadChapter(_chapterIndex, restoreFraction: _pendingRestore);
  }

  @override
  void dispose() {
    _saveDebounce?.cancel();
    unawaited(_persistProgressNow());
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_loading || !_scroll.hasClients) return;
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 500), _persistProgressNow);
  }

  double _currentFraction() {
    if (!_scroll.hasClients) return 0.0;
    final max = _scroll.position.maxScrollExtent;
    if (max <= 0) return 0.0;
    return (_scroll.offset / max).clamp(0.0, 1.0);
  }

  Future<void> _persistProgressNow() async {
    if (widget.chapters.isEmpty) return;
    await NovelHistory.save(widget.novel, _chapterIndex, _currentFraction(), widget.chapters);
  }

  Future<void> _loadChapter(int index, {double restoreFraction = 0.0, bool refresh = false}) async {
    if (index < 0 || index >= widget.chapters.length) return;
    final gen = ++_loadGen;
    _transGen++;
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
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);

    try {
      final html = await NovelPlugins.chapterHtml(widget.source, widget.chapters[index], refresh: refresh);
      if (!mounted || gen != _loadGen) return;
      final parsedBlocks = AiTranslationService.extractChapterBlocks(html, baseSite: widget.source.site);
      setState(() {
        _blocks = parsedBlocks;
        _loading = false;
      });
      await NovelHistory.save(widget.novel, index, restoreFraction, widget.chapters);

      if (restoreFraction > 0.01) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_scroll.hasClients) return;
          final max = _scroll.position.maxScrollExtent;
          if (max > 0) _scroll.jumpTo((max * restoreFraction).clamp(0.0, max));
        });
      }

      if (index + 1 < widget.chapters.length) {
        unawaited(
          NovelPlugins.chapterHtml(widget.source, widget.chapters[index + 1]).catchError((Object _) => ''),
        );
      }

      unawaited(_maybeRestoreOrAutoTranslate(gen, index, parsedBlocks));
    } catch (e) {
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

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
        if (_viewMode == NovelTranslationViewMode.original) {
          _viewMode = NovelTranslationViewMode.translated;
        }
        _translating = false;
      });
    } catch (e) {
      if (!mounted || gen != _transGen) return;
      final msg = '$e'.replaceFirst('Exception: ', '').replaceFirst('Bad state: ', '');
      setState(() {
        _translating = false;
        _transError = msg;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          action: msg.contains('API key')
              ? SnackBarAction(
                  label: 'Settings',
                  onPressed: () => Navigator.of(context).push(ShellRoute(child: const ProfilePage(translation: true))),
                )
              : null,
        ),
      );
    }
  }

  Future<void> _openQuickTranslateDialog(String text) async {
    final clean = text.trim();
    if (clean.isEmpty) return;
    String? translated;
    String? err;
    var loading = true;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: VyseColors.surfaceHi,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          if (loading && translated == null && err == null) {
            AiTranslationService.instance.translateQuick(clean).then((res) {
              if (ctx.mounted) {
                setSheet(() {
                  translated = res;
                  loading = false;
                });
              }
            }).catchError((Object e) {
              if (ctx.mounted) {
                setSheet(() {
                  err = '$e'.replaceFirst('Exception: ', '').replaceFirst('Bad state: ', '');
                  loading = false;
                });
              }
            });
          }
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.translate_rounded, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Quick Translate · ${languageNameForCode(AiTranslationSettings.targetLanguage.value)}',
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () async {
                          final termCtrl = TextEditingController(text: clean.length > 48 ? '' : clean);
                          final mapCtrl = TextEditingController(text: translated ?? '');
                          final ok = await showDialog<bool>(
                            context: ctx,
                            builder: (d) => AlertDialog(
                              backgroundColor: VyseColors.surfaceHi,
                              title: const Text('Pin to Glossary'),
                              content: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  TextField(controller: termCtrl, decoration: const InputDecoration(labelText: 'Source Term')),
                                  const SizedBox(height: 8),
                                  TextField(controller: mapCtrl, decoration: const InputDecoration(labelText: 'Translation')),
                                ],
                              ),
                              actions: [
                                TextButton(onPressed: () => Navigator.of(d).pop(false), child: const Text('Cancel')),
                                FilledButton(onPressed: () => Navigator.of(d).pop(true), child: const Text('Save')),
                              ],
                            ),
                          );
                          if (ok == true) {
                            await AiTranslationSettings.addGlossaryEntry(termCtrl.text, mapCtrl.text);
                          }
                          termCtrl.dispose();
                          mapCtrl.dispose();
                        },
                        icon: const Icon(Icons.bookmark_add_outlined, size: 16),
                        label: const Text('Glossary'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 110),
                    child: SingleChildScrollView(
                      child: SelectableText(clean, style: TextStyle(fontSize: 12.5, color: VyseColors.textDim)),
                    ),
                  ),
                  const Divider(height: 18),
                  if (loading)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 14),
                      child: Row(children: [SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)), SizedBox(width: 10), Text('Translating…')]),
                    )
                  else if (err != null)
                    Text(err!, style: const TextStyle(color: Color(0xFFFF7A7A), fontSize: 13))
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 160),
                      child: SingleChildScrollView(
                        child: SelectableText(translated ?? '', style: const TextStyle(fontSize: 14.5, height: 1.45)),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _openTranslationSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: VyseColors.surfaceHi,
      showDragHandle: true,
      builder: (ctx) => ListenableBuilder(
        listenable: Listenable.merge([
          AiTranslationSettings.provider,
          AiTranslationSettings.targetLanguage,
          AiTranslationSettings.configRevision,
        ]),
        builder: (ctx, _) => StatefulBuilder(
          builder: (ctx, setSheet) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.translate_rounded, size: 20),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text('AI Chapter Translation', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                      ),
                      TextButton.icon(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          Navigator.of(context).push(ShellRoute(child: const ProfilePage(translation: true)));
                        },
                        icon: const Icon(Icons.settings_outlined, size: 17),
                        label: const Text('AI Settings'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<TranslationProvider>(
                          initialValue: AiTranslationSettings.provider.value,
                          decoration: const InputDecoration(labelText: 'Engine', isDense: true),
                          dropdownColor: VyseColors.surfaceHi,
                          items: [
                            for (final p in TranslationProvider.values)
                              DropdownMenuItem(value: p, child: Text(p.label, overflow: TextOverflow.ellipsis)),
                          ],
                          onChanged: (p) async {
                            if (p != null) await AiTranslationSettings.setProvider(p);
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: AiTranslationSettings.targetLanguage.value,
                          decoration: const InputDecoration(labelText: 'Target Language', isDense: true),
                          dropdownColor: VyseColors.surfaceHi,
                          items: [
                            for (final l in kTranslationLanguages)
                              DropdownMenuItem(value: l.code, child: Text(l.name, overflow: TextOverflow.ellipsis)),
                          ],
                          onChanged: (code) async {
                            if (code != null) await AiTranslationSettings.setTargetLanguage(code);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Text('Display Mode', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  SegmentedButton<NovelTranslationViewMode>(
                    segments: [
                      for (final m in NovelTranslationViewMode.values)
                        ButtonSegment(value: m, label: Text(m.label)),
                    ],
                    selected: {_viewMode},
                    onSelectionChanged: (sel) {
                      final next = sel.first;
                      setState(() => _viewMode = next);
                      setSheet(() {});
                      AiTranslationSettings.setNovelViewMode(next);
                    },
                  ),
                  if (_transError != null) ...[
                    const SizedBox(height: 10),
                    Text(_transError!, style: const TextStyle(color: Color(0xFFFF7A7A), fontSize: 12.5)),
                  ],
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _translating
                              ? null
                              : () {
                                  Navigator.of(ctx).pop();
                                  _translateChapter(forceRefresh: _translatedBlocks != null);
                                },
                          icon: Icon(_translatedBlocks != null ? Icons.refresh_rounded : Icons.auto_awesome_rounded, size: 18),
                          label: Text(_translating
                              ? 'Translating ($_transDone/$_transTotal)…'
                              : (_translatedBlocks != null ? 'Re-translate Chapter' : 'Translate Chapter')),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _stepPage(double dir) {
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    final next = (p.pixels + dir * p.viewportDimension * 0.85).clamp(0.0, p.maxScrollExtent);
    _scroll.animateTo(next, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
  }

  KeyEventResult _handleKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final k = event.logicalKey;
    final turnByVol = NovelReaderSettings.current.value.volumeKeyTurn;
    if (k == LogicalKeyboardKey.escape || k == LogicalKeyboardKey.goBack) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.pageDown || (turnByVol && k == LogicalKeyboardKey.audioVolumeDown)) {
      _stepPage(1);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.pageUp || (turnByVol && k == LogicalKeyboardKey.audioVolumeUp)) {
      _stepPage(-1);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowRight && _chapterIndex + 1 < widget.chapters.length) {
      _loadChapter(_chapterIndex + 1);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowLeft && _chapterIndex > 0) {
      _loadChapter(_chapterIndex - 1);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.space) {
      setState(() => _showHud = !_showHud);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _openChapterSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: VyseColors.surface,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.65,
        minChildSize: 0.35,
        maxChildSize: 0.9,
        builder: (_, sc) => Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: Row(children: [
              Expanded(child: Text('Chapters (${widget.chapters.length})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
              IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close_rounded)),
            ]),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView.builder(
              controller: sc,
              itemCount: widget.chapters.length,
              itemBuilder: (_, i) {
                final active = i == _chapterIndex;
                return ListTile(
                  dense: true,
                  selected: active,
                  selectedTileColor: VyseColors.accent.withValues(alpha: .12),
                  title: Text(
                    widget.chapters[i].name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: active ? VyseColors.accent : Colors.white,
                    ),
                  ),
                  subtitle: widget.chapters[i].releaseTime.isEmpty
                      ? null
                      : Text(widget.chapters[i].releaseTime, style: TextStyle(fontSize: 11.5, color: VyseColors.textFaint)),
                  onTap: () {
                    Navigator.pop(ctx);
                    _loadChapter(i);
                  },
                );
              },
            ),
          ),
        ]),
      ),
    );
  }

  void _openSettingsSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: VyseColors.surface,
      builder: (_) => ValueListenableBuilder<NovelReaderSettings>(
        valueListenable: NovelReaderSettings.current,
        builder: (context, s, _) => Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 28),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Reader Typography & Theme', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              children: [
                for (final t in NovelReaderTheme.values)
                  ChoiceChip(
                    label: Text(t.name[0].toUpperCase() + t.name.substring(1)),
                    selected: s.theme == t,
                    onSelected: (_) => NovelReaderSettings.save(s.copyWith(theme: t)),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Row(children: [
              SizedBox(width: 90, child: Text('Font (${s.fontSize.round()})', style: const TextStyle(fontSize: 13))),
              Expanded(
                child: Slider(
                  value: s.fontSize,
                  min: 14,
                  max: 28,
                  divisions: 14,
                  onChanged: (v) => NovelReaderSettings.save(s.copyWith(fontSize: v)),
                ),
              ),
            ]),
            Row(children: [
              SizedBox(width: 90, child: Text('Spacing (${s.lineHeight.toStringAsFixed(2)})', style: const TextStyle(fontSize: 13))),
              Expanded(
                child: Slider(
                  value: s.lineHeight,
                  min: 1.3,
                  max: 2.2,
                  divisions: 18,
                  onChanged: (v) => NovelReaderSettings.save(s.copyWith(lineHeight: v)),
                ),
              ),
            ]),
            Row(children: [
              SizedBox(width: 90, child: Text('Margins (${s.horizontalPadding.round()})', style: const TextStyle(fontSize: 13))),
              Expanded(
                child: Slider(
                  value: s.horizontalPadding,
                  min: 14,
                  max: 56,
                  divisions: 21,
                  onChanged: (v) => NovelReaderSettings.save(s.copyWith(horizontalPadding: v)),
                ),
              ),
            ]),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Justify paragraphs', style: TextStyle(fontSize: 13.5)),
              value: s.justifyText,
              onChanged: (v) => NovelReaderSettings.save(s.copyWith(justifyText: v)),
            ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasPrev = _chapterIndex > 0;
    final hasNext = _chapterIndex + 1 < widget.chapters.length;

    return ValueListenableBuilder<NovelReaderSettings>(
      valueListenable: NovelReaderSettings.current,
      builder: (context, settings, _) => Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _handleKey,
        child: Scaffold(
          backgroundColor: settings.backgroundColor,
          body: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () => setState(() => _showHud = !_showHud),
            child: Stack(children: [
              if (_loading)
                Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const CircularProgressIndicator(strokeWidth: 2),
                    const SizedBox(height: 12),
                    Text('Loading ${_chapter.name}…', style: TextStyle(color: settings.mutedColor, fontSize: 13)),
                  ]),
                )
              else if (_error != null)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.error_outline_rounded, size: 36, color: Color(0xFFFF7A7A)),
                      const SizedBox(height: 12),
                      Text('Failed to load chapter', style: TextStyle(color: settings.textColor, fontWeight: FontWeight.w700, fontSize: 16)),
                      const SizedBox(height: 6),
                      Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: settings.mutedColor, fontSize: 13)),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: () => _loadChapter(_chapterIndex, refresh: true),
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Retry'),
                      ),
                    ]),
                  ),
                )
              else
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 820),
                    child: ListView(
                      controller: _scroll,
                      padding: EdgeInsets.fromLTRB(
                        settings.horizontalPadding,
                        MediaQuery.paddingOf(context).top + 74,
                        settings.horizontalPadding,
                        110,
                      ),
                      children: [
                        Text(
                          widget.novel.title,
                          style: TextStyle(color: settings.mutedColor, fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          (_translatedBlocks != null &&
                                  _viewMode != NovelTranslationViewMode.original &&
                                  (_translatedTitle?.isNotEmpty ?? false))
                              ? _translatedTitle!
                              : _chapter.name,
                          style: TextStyle(
                            color: settings.textColor,
                            fontSize: settings.fontSize + 5,
                            fontWeight: FontWeight.w800,
                            height: 1.25,
                          ),
                        ),
                        if (_translating) ...[
                          const SizedBox(height: 10),
                          LinearProgressIndicator(
                            value: _transTotal > 0 ? (_transDone / _transTotal).clamp(0.0, 1.0) : null,
                            minHeight: 3,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Translating $_transDone / $_transTotal segments (${AiTranslationSettings.provider.value.label})…',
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
                          onLongPressBlock: _openQuickTranslateDialog,
                        ),
                        const SizedBox(height: 32),
                        Divider(color: settings.mutedColor.withValues(alpha: .25), height: 1),
                        const SizedBox(height: 20),
                        Row(children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: hasPrev ? () => _loadChapter(_chapterIndex - 1) : null,
                              icon: const Icon(Icons.arrow_back_rounded),
                              label: const Text('Previous'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: hasNext ? () => _loadChapter(_chapterIndex + 1) : null,
                              icon: const Icon(Icons.arrow_forward_rounded),
                              label: Text(hasNext ? 'Next Chapter' : 'Latest Chapter'),
                            ),
                          ),
                        ]),
                      ],
                    ),
                  ),
                ),

              if (_showHud)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Container(
                    padding: EdgeInsets.fromLTRB(8, MediaQuery.paddingOf(context).top + 4, 8, 8),
                    decoration: BoxDecoration(
                      color: settings.backgroundColor.withValues(alpha: .94),
                      border: Border(bottom: BorderSide(color: settings.mutedColor.withValues(alpha: .16))),
                    ),
                    child: Row(children: [
                      IconButton(
                        icon: Icon(Icons.arrow_back_rounded, color: settings.textColor),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                          Text(
                            _chapter.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: settings.textColor, fontWeight: FontWeight.w700, fontSize: 14),
                          ),
                          Text(
                            '${widget.novel.title} · ${_chapterIndex + 1}/${widget.chapters.length}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: settings.mutedColor, fontSize: 11.5),
                          ),
                        ]),
                      ),
                      IconButton(
                        tooltip: 'AI Translation',
                        icon: _translating
                            ? SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(strokeWidth: 2, color: VyseColors.accent),
                              )
                            : Icon(
                                Icons.translate_rounded,
                                color: _translatedBlocks != null && _viewMode != NovelTranslationViewMode.original
                                    ? VyseColors.accent
                                    : settings.textColor,
                              ),
                        onPressed: _openTranslationSheet,
                      ),
                      IconButton(
                        tooltip: 'Reload chapter',
                        icon: Icon(Icons.refresh_rounded, color: settings.textColor),
                        onPressed: () => _loadChapter(_chapterIndex, refresh: true),
                      ),
                      IconButton(
                        tooltip: 'Chapters',
                        icon: Icon(Icons.format_list_bulleted_rounded, color: settings.textColor),
                        onPressed: _openChapterSheet,
                      ),
                      IconButton(
                        tooltip: 'Reader settings',
                        icon: Icon(Icons.tune_rounded, color: settings.textColor),
                        onPressed: _openSettingsSheet,
                      ),
                    ]),
                  ),
                ),

              if (_showHud)
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: Container(
                    padding: EdgeInsets.fromLTRB(14, 8, 14, MediaQuery.paddingOf(context).bottom + 10),
                    decoration: BoxDecoration(
                      color: settings.backgroundColor.withValues(alpha: .94),
                      border: Border(top: BorderSide(color: settings.mutedColor.withValues(alpha: .16))),
                    ),
                    child: Row(children: [
                      IconButton(
                        tooltip: 'Previous chapter',
                        onPressed: hasPrev ? () => _loadChapter(_chapterIndex - 1) : null,
                        icon: Icon(Icons.chevron_left_rounded, color: hasPrev ? settings.textColor : settings.mutedColor),
                      ),
                      Expanded(
                        child: Text(
                          'Chapter ${_chapterIndex + 1} of ${widget.chapters.length}',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: settings.mutedColor, fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Next chapter',
                        onPressed: hasNext ? () => _loadChapter(_chapterIndex + 1) : null,
                        icon: Icon(Icons.chevron_right_rounded, color: hasNext ? settings.textColor : settings.mutedColor),
                      ),
                    ]),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Renders parsed [NovelBlockItem]s with Original, Translated, or Bilingual layout
/// and long-press paragraph quick-translation.
abstract final class _NovelBlockRenderer {
  static List<Widget> buildWidgets(
    List<NovelBlockItem> blocks, {
    required List<String>? translated,
    required NovelTranslationViewMode viewMode,
    required NovelReaderSettings settings,
    required ValueChanged<String> onLongPressBlock,
  }) {
    final baseStyle = TextStyle(
      color: settings.textColor,
      fontSize: settings.fontSize,
      height: settings.lineHeight,
    );
    if (blocks.isEmpty) {
      return [
        Text(
          'This chapter returned empty content.',
          style: TextStyle(color: settings.mutedColor, fontSize: settings.fontSize, height: settings.lineHeight),
        ),
      ];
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
              borderRadius: BorderRadius.circular(10),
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
            borderRadius: BorderRadius.circular(8),
            color: settings.mutedColor.withValues(alpha: .12),
          ),
          child: Text(b.text, style: baseStyle.copyWith(fontFamily: 'monospace', fontSize: settings.fontSize * 0.86)),
        ));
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
      final primary = showTrans ? trans : b.text;

      Widget buildStyledText(String text, {bool secondaryOrig = false}) {
        final effStyle = secondaryOrig
            ? baseStyle.copyWith(fontSize: settings.fontSize * 0.86, color: settings.mutedColor, height: settings.lineHeight * 0.94)
            : baseStyle;
        return switch (b.kind) {
          NovelBlockKind.heading1 || NovelBlockKind.heading2 || NovelBlockKind.heading3 => Padding(
              padding: EdgeInsets.only(top: secondaryOrig ? 2 : 10, bottom: secondaryOrig ? 4 : 12),
              child: Text(
                text,
                style: effStyle.copyWith(
                  fontSize: (effStyle.fontSize ?? settings.fontSize) + (b.kind == NovelBlockKind.heading1 ? 5 : 3),
                  fontWeight: FontWeight.w800,
                  height: 1.3,
                ),
              ),
            ),
          NovelBlockKind.quote => Container(
              margin: EdgeInsets.only(bottom: secondaryOrig ? 6 : 14),
              padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
              decoration: BoxDecoration(
                border: Border(left: BorderSide(color: secondaryOrig ? settings.mutedColor.withValues(alpha: .4) : VyseColors.accent, width: 3)),
                color: settings.mutedColor.withValues(alpha: .08),
              ),
              child: Text(text, style: effStyle.copyWith(fontStyle: FontStyle.italic)),
            ),
          NovelBlockKind.listItem => Padding(
              padding: EdgeInsets.only(left: 12, bottom: secondaryOrig ? 4 : 8),
              child: Text(text, style: effStyle),
            ),
          _ => Padding(
              padding: EdgeInsets.only(bottom: secondaryOrig ? 4 : settings.fontSize * 0.72),
              child: Text(
                text,
                textAlign: settings.justifyText ? TextAlign.justify : TextAlign.start,
                style: effStyle,
              ),
            ),
        };
      }

      out.add(
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onLongPress: () => onLongPressBlock(b.text),
          child: showOrig && showTrans
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    buildStyledText(b.text, secondaryOrig: true),
                    Container(
                      padding: const EdgeInsets.only(left: 10),
                      decoration: BoxDecoration(
                        border: Border(left: BorderSide(color: VyseColors.accent.withValues(alpha: .45), width: 2)),
                      ),
                      child: buildStyledText(trans),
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
