// Public-domain Books browser (Project Gutenberg via Gutendex + Open Library),
// implementing Caye's `caye.books` experience inside VyseTV.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../data/books/open_library_gutenberg.dart';
import '../../widgets/ambient.dart';
import '../../widgets/common.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';

void openPublicBooks(BuildContext context) =>
    Navigator.of(context).push(ShellRoute(child: const OpenBooksPage()));

class OpenBooksPage extends StatefulWidget {
  const OpenBooksPage({super.key});

  @override
  State<OpenBooksPage> createState() => _OpenBooksPageState();
}

class _OpenBooksPageState extends State<OpenBooksPage> {
  final _client = OpenBooksClient();
  final _scroll = ScrollController();
  final _search = TextEditingController();
  bool _openLibrary = false;
  bool _loading = true;
  String? _error;
  List<CatalogBook> _books = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _client.close();
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load([String? q]) async {
    final query = (q ?? _search.text).trim();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = _openLibrary
          ? (query.isEmpty
              ? await _client.searchOpenLibrary('classic literature')
              : await _client.searchOpenLibrary(query))
          : await _client.searchGutenberg(query);
      if (!mounted) return;
      setState(() {
        _books = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  void _openBook(CatalogBook book) {
    final textUrl = book.textUrl;
    if (textUrl != null && textUrl.isNotEmpty) {
      Navigator.of(context).push(ShellRoute(child: _PlainTextBookReader(book: book, url: textUrl)));
      return;
    }
    showToast(context, ownText('${book.title} — ${book.authorLine}'), icon: Icons.menu_book_rounded);
  }

  @override
  Widget build(BuildContext context) {
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final phone = Layout.isPhone(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 34);

    return ColoredBox(
      color: Ambient.base(context),
      child: Stack(children: [
        const PositionedDirectional(top: -220, end: -160, child: PageGlow()),
        PageScrollbar(
          controller: _scroll,
          child: CustomScrollView(
            controller: _scroll,
            slivers: [
              SliverPadding(
                padding: EdgeInsetsDirectional.fromSTEB(inset, top, right, 16),
                sliver: SliverToBoxAdapter(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      GlassIconButton(
                        icon: Icons.arrow_back_rounded,
                        label: tr('Back'),
                        size: 40,
                        onTap: () => Navigator.of(context).maybePop(),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ownText(
                          'Open Library & Gutenberg',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: phone ? 22 : 28, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 14),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 620),
                      child: VyseSearchField(
                        controller: _search,
                        hint: tr('Search'),
                        onSubmit: _load,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      FilterChipPill(
                        label: 'Project Gutenberg',
                        icon: Icons.auto_stories_rounded,
                        selected: !_openLibrary,
                        onTap: () {
                          if (!_openLibrary) return;
                          setState(() => _openLibrary = false);
                          _load();
                        },
                      ),
                      FilterChipPill(
                        label: 'Open Library',
                        icon: Icons.local_library_rounded,
                        selected: _openLibrary,
                        onTap: () {
                          if (_openLibrary) return;
                          setState(() => _openLibrary = true);
                          _load();
                        },
                      ),
                    ]),
                  ]),
                ),
              ),
              if (_loading)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: EmptyState(
                    icon: Icons.cloud_off_rounded,
                    title: tr('Retry'),
                    body: _error!,
                    action: (tr('Retry'), () => _load()),
                  ),
                )
              else if (_books.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: EmptyState(
                    icon: Icons.menu_book_rounded,
                    title: tr('Nothing here yet'),
                    body: 'Project Gutenberg / Open Library',
                  ),
                )
              else
                SliverPadding(
                  padding: EdgeInsetsDirectional.fromSTEB(inset, 4, right, pageBottom(context)),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: phone ? 180 : 210,
                      mainAxisSpacing: 14,
                      crossAxisSpacing: 14,
                      childAspectRatio: 0.62,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, i) {
                        final b = _books[i];
                        return Pressable(
                          focusRadius: 12,
                          onTap: () => _openBook(b),
                          builder: (context, hovered, _) => Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(12),
                                  child: Stack(fit: StackFit.expand, children: [
                                    NetImage(url: b.coverUrl, fallback: Icons.menu_book_rounded),
                                    if (b.isReadable)
                                      Positioned(
                                        right: 6,
                                        bottom: 6,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: VyseColors.accent,
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                          child: ownText(
                                            'TXT',
                                            style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: VyseColors.onAccent),
                                          ),
                                        ),
                                      ),
                                  ]),
                                ),
                              ),
                              const SizedBox(height: 6),
                              ownText(
                                b.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                              ),
                              ownText(
                                b.authorLine,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11.5, color: VyseColors.textDim),
                              ),
                            ],
                          ),
                        );
                      },
                      childCount: _books.length,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ]),
    );
  }
}

class _PlainTextBookReader extends StatefulWidget {
  const _PlainTextBookReader({required this.book, required this.url});
  final CatalogBook book;
  final String url;

  @override
  State<_PlainTextBookReader> createState() => _PlainTextBookReaderState();
}

class _PlainTextBookReaderState extends State<_PlainTextBookReader> {
  final _scroll = ScrollController();
  double _fontSize = 17;
  late Future<String> _content = _fetch();

  Future<String> _fetch() async {
    final res = await http.get(Uri.parse(widget.url)).timeout(const Duration(seconds: 20));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError('HTTP ${res.statusCode}');
    }
    return utf8.decode(res.bodyBytes, allowMalformed: true);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pad = Layout.isPhone(context) ? 18.0 : 40.0;
    return Scaffold(
      backgroundColor: Ambient.base(context),
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(children: [
              GlassIconButton(
                icon: Icons.arrow_back_rounded,
                label: tr('Back'),
                size: 40,
                onTap: () => Navigator.of(context).maybePop(),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  ownText(widget.book.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  ownText(widget.book.authorLine, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: VyseColors.textDim)),
                ]),
              ),
              GlassIconButton(icon: Icons.text_decrease_rounded, label: 'A-', size: 38, onTap: () => setState(() => _fontSize = (_fontSize - 1.5).clamp(12, 30))),
              const SizedBox(width: 4),
              GlassIconButton(icon: Icons.text_increase_rounded, label: 'A+', size: 38, onTap: () => setState(() => _fontSize = (_fontSize + 1.5).clamp(12, 30))),
            ]),
          ),
          Divider(height: 1, color: VyseColors.stroke),
          Expanded(
            child: FutureBuilder<String>(
              future: _content,
              builder: (context, snap) {
                if (snap.hasError) {
                  return EmptyState(
                    icon: Icons.broken_image_outlined,
                    title: tr('Retry'),
                    body: '${snap.error}',
                    action: (tr('Retry'), () => setState(() => _content = _fetch())),
                  );
                }
                if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                return PageScrollbar(
                  controller: _scroll,
                  child: SingleChildScrollView(
                    controller: _scroll,
                    padding: EdgeInsets.symmetric(horizontal: pad, vertical: 20),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 740),
                        child: SelectableText(
                          snap.data!,
                          style: TextStyle(fontSize: _fontSize, height: 1.65, color: VyseColors.text),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ]),
      ),
    );
  }
}
