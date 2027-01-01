import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/catalog/tmdb.dart' show Media, MyList, Tmdb;
import '../../widgets/ambient.dart';
import '../../widgets/common.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart' show EmptyState, NetImage, SectionHeader, pageBottom, pageRight;
import '../details/details_page.dart';

class _SavedCollection {
  const _SavedCollection({required this.id, required this.name, required this.poster, required this.items});
  final int id;
  final String name;
  final String? poster;
  final List<Media> items;
}

/// Groups saved movies in My List by TMDB collection / franchise so series like Harry Potter,
/// Dune, or Avengers appear together cleanly.
class CollectionsPage extends StatefulWidget {
  const CollectionsPage({super.key});

  @override
  State<CollectionsPage> createState() => _CollectionsPageState();
}

class _CollectionsPageState extends State<CollectionsPage> {
  final _scroll = ScrollController();
  late Future<List<_SavedCollection>> _future = _load();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<List<_SavedCollection>> _load() async {
    final movies = [
      for (final s in MyList.items.value)
        if (!s.media.isTv && s.media.tmdbKnown && !s.media.anime && !s.media.isAddon) s.media,
    ].take(60).toList();
    if (movies.isEmpty) return const [];

    final byId = <int, ({String name, String? poster, List<Media> items})>{};
    const wave = 4;
    for (var i = 0; i < movies.length; i += wave) {
      final chunk = movies.skip(i).take(wave);
      await Future.wait(chunk.map((m) async {
        try {
          final d = await Tmdb.details(m);
          final c = d.collection;
          if (c == null) return;
          final slot = byId.putIfAbsent(c.id, () => (name: c.name, poster: m.poster('w342'), items: <Media>[]));
          if (!slot.items.any((x) => x.key == m.key)) slot.items.add(m);
        } catch (_) {}
      }));
    }

    final list = [
      for (final e in byId.entries)
        _SavedCollection(id: e.key, name: e.value.name, poster: e.value.poster, items: e.value.items),
    ]..sort((a, b) {
        final n = b.items.length.compareTo(a.items.length);
        return n != 0 ? n : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 34);

    return Material(
      color: Ambient.base(context),
      child: PageScrollbar(
        controller: _scroll,
        child: CustomScrollView(
          controller: _scroll,
          slivers: [
            SliverPadding(
              padding: EdgeInsetsDirectional.fromSTEB(inset, top, right, 18),
              sliver: SliverToBoxAdapter(
                child: SectionHeader(
                  title: tr('Collections'),
                  subtitle: tr('Franchises and film series grouped from your saved movies'),
                  trailing: PillButton(
                    icon: Icons.refresh_rounded,
                    label: tr('Refresh'),
                    onTap: () => setState(() => _future = _load()),
                  ),
                ),
              ),
            ),
            FutureBuilder<List<_SavedCollection>>(
              future: _future,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.all(40),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                  );
                }
                final cols = snap.data ?? const [];
                if (cols.isEmpty) {
                  return SliverToBoxAdapter(
                    child: EmptyState(
                      icon: Icons.collections_bookmark_outlined,
                      title: tr('No collections yet'),
                      body: tr('Save movies from a franchise (like Dune, Harry Potter, or Avengers) to group them here.'),
                    ),
                  );
                }
                return SliverPadding(
                  padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 0),
                  sliver: SliverList.separated(
                    itemCount: cols.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 16),
                    itemBuilder: (context, i) {
                      final col = cols[i];
                      return Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: VyseColors.surface,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: Colors.white.withValues(alpha: .07)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    col.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: VyseColors.ink.withValues(alpha: .08),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    trn(col.items.length, '{n} saved', '{n} saved'),
                                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: VyseColors.textDim),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            SizedBox(
                              height: 170,
                              child: ListView.separated(
                                scrollDirection: Axis.horizontal,
                                itemCount: col.items.length,
                                separatorBuilder: (_, _) => const SizedBox(width: 10),
                                itemBuilder: (context, j) {
                                  final m = col.items[j];
                                  final p = m.poster('w342');
                                  return InkWell(
                                    borderRadius: BorderRadius.circular(12),
                                    onTap: () => Navigator.of(context).push(
                                      MaterialPageRoute<void>(builder: (_) => DetailsPage(media: m)),
                                    ),
                                    child: SizedBox(
                                      width: 96,
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          ClipRRect(
                                            borderRadius: BorderRadius.circular(10),
                                            child: SizedBox(
                                              width: 96,
                                              height: 140,
                                              child: p != null
                                                  ? NetImage(url: p, fit: BoxFit.cover)
                                                  : ColoredBox(color: VyseColors.surfaceHi),
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            m.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                );
              },
            ),
            SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
          ],
        ),
      ),
    );
  }
}
