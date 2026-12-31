import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../data/audiobooks/audiobook_favorites.dart';
import '../../data/audiobooks/audiobook_player.dart';
import '../../models/audiobook/audiobook_model.dart';
import '../../widgets/audiobook_widgets.dart';
import '../../widgets/common.dart';
import '../../widgets/cover_deck.dart';
import '../../widgets/media_rows.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import 'audiobook_details_page.dart';
import '../../widgets/ambient.dart';

Future<void> openAudiobook(BuildContext context, Audiobook b) =>
    Navigator.of(context).push(ShellRoute(child: AudiobookDetailsPage(book: b)));

/// Audiobooks are search-driven: a big search bar, Continue listening, and a few ideas to start from.
class AudiobooksPage extends StatefulWidget {
  const AudiobooksPage({super.key});

  /// A test's own search.
  @visibleForTesting
  static Future<List<Audiobook>> Function(String query)? debugSearch;

  @override
  State<AudiobooksPage> createState() => _AudiobooksPageState();
}

class _AudiobooksPageState extends State<AudiobooksPage> {
  /// Shelves on the landing page, each filled by a search. Cached for the session so the tab
  /// opens instantly the second time.
  static const _shelves = [
    ('Popular right now', 'bestseller'),
    ('Fantasy', 'fantasy'),
    ('Mystery & thriller', 'mystery thriller'),
    ('Science fiction', 'science fiction'),
    ('Self-improvement', 'self help'),
    ('Biography & memoir', 'biography'),
    ('Classics', 'classic novel'),
  ];
  /// Searches to start from, a press each.
  static const _ideas = ['Fantasy', 'Thriller', 'Romance', 'Horror', 'History', 'Business', 'Philosophy', 'Detective', 'Young adult', 'Poetry', 'Psychology', 'Adventure', 'Comedy'];

  static final _shelfCache = <String, Future<List<Audiobook>>>{};

  static Future<List<Audiobook>> _shelf(String q) =>
      _shelfCache[q] ??= (AudiobooksPage.debugSearch?.call(q) ?? audiobookService.search(q)).catchError((Object e) {
        _shelfCache.remove(q);
        throw e;
      });

  final _scroll = ScrollController();
  final _text = TextEditingController();
  Timer? _debounce;
  String _query = '';
  Future<List<Audiobook>>? _results;

  @override
  void initState() {
    super.initState();
    unawaited(AudiobookFavorites.load());
    _text.addListener(() {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 500), () => _search(_text.text));
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _scroll.dispose();
    _text.dispose();
    super.dispose();
  }

  void _search(String q) {
    q = q.trim();
    if (q == _query) return;
    setState(() {
      _query = q;
      _results = q.isEmpty ? null : audiobookService.search(q);
    });
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 34);

    return ColoredBox(
      color: Ambient.base(context),
      child: Stack(children: [
        const PositionedDirectional(top: -220, end: -160, child: PageGlow()),
        PageScrollbar(
          controller: _scroll,
          child: CustomScrollView(controller: _scroll, slivers: [
            SliverPadding(
              padding: EdgeInsetsDirectional.fromSTEB(inset, top, right, 18),
              sliver: SliverToBoxAdapter(
                child: SectionHeader(title: tr('Audiobooks'), subtitle: tr('Thousands of books, read aloud')),
              ),
            ),
            // on a TV, the book playing (no bar floats over the pages there)
            SliverPadding(padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 0), sliver: const SliverToBoxAdapter(child: TvNowPlaying(books: true))),
            SliverPadding(
              padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 26),
              sliver: SliverToBoxAdapter(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 620),
                    child: FadeSlideIn(
                      delay: const Duration(milliseconds: 90),
                      offset: 10,
                      child: FutureBuilder<List<Audiobook>>(
                        future: _results,
                        builder: (context, snap) => VyseSearchField(
                          controller: _text,
                          hint: tr('Titles and authors'),
                          autofocus: false,
                          busy: _results != null && snap.connectionState == ConnectionState.waiting,
                          onSubmit: _search,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            SliverToBoxAdapter(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 340),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  layoutBuilder: (current, previous) => Stack(alignment: Alignment.topCenter, children: [...previous, ?current]),
                  child: _query.isEmpty
                      ? _idle()
                      : Padding(
                          key: ValueKey('q/$_query'),
                          padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 0),
                          child: _ResultList(query: _query, future: _results!),
                        ),
                ),
            ),
            SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
          ]),
        ),
      ]),
    );
  }

  Widget _idle() {
    final w = Layout.isPhone(context) ? 128.0 : (MediaQuery.sizeOf(context).width * .1).clamp(150.0, 190.0);
    final inset = Layout.inset(context), right = pageRight(context);
    final named = PosterNames.on;
    final h = w + (named ? CardName.heightOf(context) : 0);
    return Column(key: const ValueKey('idle'), crossAxisAlignment: CrossAxisAlignment.start, children: [
      // what you are listening to, then what is popular
      ValueListenableBuilder<List<BookProgress>>(
        valueListenable: AudiobookPlayer.instance.recents,
        builder: (context, recents, _) => FutureBuilder<List<Audiobook>>(
          future: _shelf(_shelves.first.$2),
          builder: (context, snap) {
            final seen = <String>{};
            final items = [
              for (final r in recents.take(3))
                if (seen.add(r.book.uuid))
                  DeckItem(
                    id: r.book.uuid,
                    title: r.book.title,
                    cover: r.book.coverImage,
                    kicker: tr('Continue listening'),
                    meta: r.chapterTitle ?? tr('Chapter {n}', {'n': r.chapter + 1}),
                    action: tr('Listen on'),
                    fallback: Icons.headphones_rounded,
                    onOpen: () => openAudiobook(context, r.book),
                  ),
              for (final b in snap.data ?? const <Audiobook>[])
                if (seen.add(b.uuid))
                  DeckItem(
                    id: b.uuid,
                    title: b.title,
                    cover: b.coverImage,
                    kicker: tr('Popular right now'),
                    meta: b.author,
                    action: tr('Listen'),
                    icon: Icons.headphones_rounded,
                    fallback: Icons.headphones_rounded,
                    onOpen: () => openAudiobook(context, b),
                  ),
            ].take(CoverDeck.most).toList();
            final waiting = snap.connectionState == ConnectionState.waiting;
            if (items.length < 2 && !waiting) return const SizedBox(width: double.infinity);
            return Padding(
              padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, Layout.isPhone(context) ? 26 : 36),
              child: CoverDeck(items: items, aspect: 1),
            );
          },
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: 30),
        child: QuickPicks(
          padding: EdgeInsetsDirectional.only(start: inset, end: right),
          options: _ideas,
          isOn: (_) => false,
          onPick: (o) {
            _text.value = TextEditingValue(text: o, selection: TextSelection.collapsed(offset: o.length));
            _debounce?.cancel();
            _search(o);
          },
        ),
      ),
      ValueListenableBuilder<List<BookProgress>>(
        valueListenable: AudiobookPlayer.instance.recents,
        builder: (context, recents, _) => recents.isEmpty
            ? const SizedBox(width: double.infinity)
            : Shelf<BookProgress>(
                key: ValueKey('recents/${recents.length}/${recents.first.book.uuid}'),
                title: tr('Continue listening'),
                // there in the first frame: a book removed with the remote hands the ring to the
                // one beside it, not to whatever was there while the row was being built again
                load: () => SynchronousFuture(recents),
                itemWidth: w,
                itemHeight: h,
                itemBuilder: (context, r, _) => BookCard(
                  book: r.book,
                  progress: r,
                  onTap: () => openAudiobook(context, r.book),
                  onRemove: () => AudiobookPlayer.instance.forget(r.book),
                ),
              ),
      ),
      ValueListenableBuilder<List<Audiobook>>(
        valueListenable: AudiobookFavorites.items,
        builder: (context, list, _) => list.isEmpty
            ? const SizedBox.shrink()
            : Shelf<Audiobook>(
                key: ValueKey('mylist/${list.length}/${list.first.uuid}'),
                title: 'My List',
                load: () => SynchronousFuture(list),
                itemWidth: w,
                itemHeight: w,
                itemBuilder: (context, b, _) => BookCard(
                  book: b,
                  progress: AudiobookPlayer.instance.progressFor(b),
                  onTap: () => openAudiobook(context, b),
                ),
              ),
      ),
      for (final (title, q) in _shelves)
        Shelf<Audiobook>(
          title: tr(title),
          load: () => _shelf(q),
          itemWidth: w,
          itemHeight: h,
          itemBuilder: (context, b, _) => BookCard(book: b, onTap: () => openAudiobook(context, b)),
        ),
    ]);
  }
}

/// Covers in a grid sized like Discover's posters; columns follow the width.
class _BookGrid extends StatelessWidget {
  const _BookGrid({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        const gap = 12.0;
        final maxW = Layout.isPhone(context) ? 128.0 : 190.0;
        final cols = ((c.maxWidth + gap) / (maxW + gap)).ceil().clamp(1, 99);
        final w = (c.maxWidth - gap * (cols - 1)) / cols;
        final h = w + (PosterNames.on ? CardName.heightOf(context) : 0);
        return Wrap(spacing: gap, runSpacing: 14, children: [for (final ch in children) SizedBox(width: w, height: h, child: ch)]);
      });
}

class _ResultList extends StatelessWidget {
  const _ResultList({required this.query, required this.future});
  final String query;
  final Future<List<Audiobook>> future;

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Audiobook>>(
        future: future,
        builder: (context, snap) {
          if (snap.hasError) {
            return EmptyState(icon: Icons.wifi_off_rounded, title: tr("Couldn't search right now"), body: tr('Check your connection and try again.'));
          }
          final books = snap.data;
          if (books == null) {
            return Shimmer(
              child: _BookGrid(children: [for (var i = 0; i < 6; i++) const SkeletonBox(width: double.infinity, height: double.infinity, radius: 7)]),
            );
          }
          if (books.isEmpty) {
            return EmptyState(icon: Icons.search_off_rounded, title: tr('No audiobooks for "{query}"', {'query': query}), body: tr('Try the author, or fewer words.'));
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ShelfHeaderText(trn(books.length, '{n} results', '{n} results')),
            _BookGrid(children: [
              for (final (i, b) in books.indexed)
                FadeSlideIn(
                  delay: Duration(milliseconds: 25 * (i % 14)),
                  offset: 8,
                  child: BookCard(book: b, progress: AudiobookPlayer.instance.progressFor(b), onTap: () => openAudiobook(context, b)),
                ),
            ]),
          ]);
        },
      );
}

class ShelfHeaderText extends StatelessWidget {
  const ShelfHeaderText(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: ownText(text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, letterSpacing: -.2)),
      );
}
