import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../../core/theme.dart';
import '../../data/novel/novel_library.dart';
import '../../data/novel/novel_plugins.dart';
import '../../models/novel/novel.dart';
import '../../widgets/section_chrome.dart' show NetImage;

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
  List<_NovelBlockItem> _blocks = const [];
  bool _showHud = true;
  Timer? _saveDebounce;
  double _pendingRestore = 0.0;
  int _loadGen = 0;

  NovelChapter get _chapter => widget.chapters[_chapterIndex];

  @override
  void initState() {
    super.initState();
    _pendingRestore = widget.initialScrollFraction.clamp(0.0, 1.0);
    _scroll.addListener(_onScroll);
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
    setState(() {
      _chapterIndex = index;
      _loading = true;
      _error = null;
      _blocks = const [];
      _pendingRestore = restoreFraction;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);

    try {
      final html = await NovelPlugins.chapterHtml(widget.source, widget.chapters[index], refresh: refresh);
      if (!mounted || gen != _loadGen) return;
      final parsedBlocks = _extractChapterBlocks(html, baseSite: widget.source.site);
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
    } catch (e) {
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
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
                          _chapter.name,
                          style: TextStyle(
                            color: settings.textColor,
                            fontSize: settings.fontSize + 5,
                            fontWeight: FontWeight.w800,
                            height: 1.25,
                          ),
                        ),
                        const SizedBox(height: 18),
                        Divider(color: settings.mutedColor.withValues(alpha: .25), height: 1),
                        const SizedBox(height: 20),
                        ..._NovelBlockRenderer.buildWidgets(
                          _blocks,
                          settings: settings,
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

enum _NovelBlockKind { heading1, heading2, heading3, paragraph, quote, code, listItem, image, divider }

class _NovelBlockItem {
  const _NovelBlockItem({required this.kind, this.text = '', this.imageUrl});
  final _NovelBlockKind kind;
  final String text;
  final String? imageUrl;
}

List<_NovelBlockItem> _extractChapterBlocks(String html, {String baseSite = ''}) {
  final clean = html.trim();
  if (clean.isEmpty) return const [];
  final doc = html_parser.parse(clean);
  final root = doc.body;
  if (root == null) return const [];

  final blocks = <_NovelBlockItem>[];
  final inlineBuf = StringBuffer();

  void flushInline() {
    final txt = inlineBuf.toString().replaceAll(RegExp(r'[ \t]+\n|\n[ \t]+'), '\n').trim();
    inlineBuf.clear();
    if (txt.isNotEmpty) {
      blocks.add(_NovelBlockItem(kind: _NovelBlockKind.paragraph, text: txt));
    }
  }

  String extractInlineText(dom.Node node) {
    if (node is dom.Text) return node.text.replaceAll(RegExp(r'\s+'), ' ');
    if (node is! dom.Element) return '';
    final tag = node.localName?.toLowerCase() ?? '';
    if (tag == 'script' || tag == 'style' || tag == 'noscript') return '';
    if (tag == 'br') return '\n';
    return [for (final c in node.nodes) extractInlineText(c)].join();
  }

  void visit(dom.Node node) {
    if (node is dom.Text) {
      final t = node.text.replaceAll(RegExp(r'\s+'), ' ');
      if (t.trim().isNotEmpty || inlineBuf.isNotEmpty) {
        inlineBuf.write(t);
      }
      return;
    }
    if (node is! dom.Element) return;
    final tag = node.localName?.toLowerCase() ?? '';
    if (tag == 'script' || tag == 'style' || tag == 'noscript') return;

    if (tag == 'img') {
      flushInline();
      final rawSrc = (node.attributes['src'] ?? node.attributes['data-src'] ?? '').trim();
      if (rawSrc.isNotEmpty) {
        final resolved = baseSite.isNotEmpty ? (Uri.tryParse(baseSite)?.resolve(rawSrc).toString() ?? rawSrc) : rawSrc;
        blocks.add(_NovelBlockItem(kind: _NovelBlockKind.image, imageUrl: resolved));
      }
      return;
    }

    if (tag == 'hr') {
      flushInline();
      blocks.add(const _NovelBlockItem(kind: _NovelBlockKind.divider));
      return;
    }

    if (tag == 'h1' || tag == 'h2' || tag == 'h3' || tag == 'h4' || tag == 'h5' || tag == 'h6') {
      flushInline();
      final t = extractInlineText(node).trim();
      if (t.isNotEmpty) {
        final kind = tag == 'h1' ? _NovelBlockKind.heading1 : (tag == 'h2' ? _NovelBlockKind.heading2 : _NovelBlockKind.heading3);
        blocks.add(_NovelBlockItem(kind: kind, text: t));
      }
      return;
    }

    if (tag == 'blockquote') {
      flushInline();
      final q = extractInlineText(node).trim();
      if (q.isNotEmpty) blocks.add(_NovelBlockItem(kind: _NovelBlockKind.quote, text: q));
      return;
    }

    if (tag == 'pre') {
      flushInline();
      final code = node.text.trimRight();
      if (code.isNotEmpty) blocks.add(_NovelBlockItem(kind: _NovelBlockKind.code, text: code));
      return;
    }

    if (tag == 'ul' || tag == 'ol') {
      flushInline();
      var num = 1;
      for (final li in node.children.where((c) => c.localName?.toLowerCase() == 'li')) {
        final txt = extractInlineText(li).trim();
        if (txt.isEmpty) continue;
        final prefix = tag == 'ol' ? '${num++}. ' : '• ';
        blocks.add(_NovelBlockItem(kind: _NovelBlockKind.listItem, text: '$prefix$txt'));
      }
      return;
    }

    if (tag == 'p' || tag == 'div' || tag == 'section' || tag == 'article') {
      const containerTags = {'p', 'div', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'blockquote', 'pre', 'ul', 'ol', 'hr', 'img'};
      final hasNested = node.children.any((c) => containerTags.contains(c.localName?.toLowerCase()));
      if (hasNested) {
        flushInline();
        for (final child in node.nodes) {
          visit(child);
        }
        flushInline();
      } else {
        flushInline();
        final txt = extractInlineText(node).trim();
        if (txt.isNotEmpty) blocks.add(_NovelBlockItem(kind: _NovelBlockKind.paragraph, text: txt));
      }
      return;
    }

    inlineBuf.write(extractInlineText(node));
  }

  for (final child in root.nodes) {
    visit(child);
  }
  flushInline();

  if (blocks.isEmpty && clean.isNotEmpty) {
    final fallback = clean.replaceAll(RegExp(r'<[^>]+>'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (fallback.isNotEmpty) blocks.add(_NovelBlockItem(kind: _NovelBlockKind.paragraph, text: fallback));
  }
  return blocks;
}

/// Renders parsed [_NovelBlockItem]s cleanly with typography and theme colors.
abstract final class _NovelBlockRenderer {
  static List<Widget> buildWidgets(
    List<_NovelBlockItem> blocks, {
    required NovelReaderSettings settings,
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

    for (final b in blocks) {
      if (b.kind == _NovelBlockKind.image) {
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

      if (b.kind == _NovelBlockKind.divider) {
        out.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Divider(color: settings.mutedColor.withValues(alpha: .35), thickness: 1),
        ));
        continue;
      }

      if (b.kind == _NovelBlockKind.code) {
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

      out.add(switch (b.kind) {
        _NovelBlockKind.heading1 || _NovelBlockKind.heading2 || _NovelBlockKind.heading3 => Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 12),
            child: Text(
              b.text,
              style: baseStyle.copyWith(
                fontSize: (baseStyle.fontSize ?? settings.fontSize) + (b.kind == _NovelBlockKind.heading1 ? 5 : 3),
                fontWeight: FontWeight.w800,
                height: 1.3,
              ),
            ),
          ),
        _NovelBlockKind.quote => Container(
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: VyseColors.accent, width: 3)),
              color: settings.mutedColor.withValues(alpha: .08),
            ),
            child: Text(b.text, style: baseStyle.copyWith(fontStyle: FontStyle.italic)),
          ),
        _NovelBlockKind.listItem => Padding(
            padding: const EdgeInsets.only(left: 12, bottom: 8),
            child: Text(b.text, style: baseStyle),
          ),
        _ => Padding(
            padding: EdgeInsets.only(bottom: settings.fontSize * 0.72),
            child: Text(
              b.text,
              textAlign: settings.justifyText ? TextAlign.justify : TextAlign.start,
              style: baseStyle,
            ),
          ),
      });
    }
    return out;
  }
}
