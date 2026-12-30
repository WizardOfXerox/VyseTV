import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../data/manga/plugin_comics.dart';
import '../../data/manga/sites/manga_site.dart';
import '../../data/manga/sites/site_list.dart';
import '../../data/sources/addons.dart';
import '../../widgets/common.dart';
import '../../widgets/dialogs/section_extensions_dialog.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import 'manga_page.dart';
import '../../widgets/ambient.dart';

/// A language code's name: en English, pt-BR Portuguese...
String languageName(String code) => switch (code.split('-').first) {
      'en' => tr('English'),
      'es' => tr('Spanish'),
      'pt' => tr('Portuguese'),
      'fr' => tr('French'),
      'tr' => tr('Turkish'),
      'id' => tr('Indonesian'),
      'ar' => tr('Arabic'),
      'th' => tr('Thai'),
      'it' => tr('Italian'),
      'vi' => tr('Vietnamese'),
      'ru' => tr('Russian'),
      'ja' => tr('Japanese'),
      'de' => tr('German'),
      'pl' => tr('Polish'),
      'he' => tr('Hebrew'),
      'ko' => tr('Korean'),
      'zh' => tr('Chinese'),
      'el' => tr('Greek'),
      _ => code,
    };

/// Every manga site VyseTV reads (each one a slider on the Manga page): find one by name or
/// language, open it, pin it to put its slider first, or show the 18+ ones.
class MangaSourcesPage extends StatefulWidget {
  const MangaSourcesPage({super.key, this.comicsOnly = false});
  final bool comicsOnly;

  @override
  State<MangaSourcesPage> createState() => _MangaSourcesPageState();
}

class _MangaSourcesPageState extends State<MangaSourcesPage> {
  final _scroll = ScrollController();
  final _text = TextEditingController();
  String _find = '';
  String? _lang;
  late bool _comicsOnly = widget.comicsOnly;

  @override
  void initState() {
    super.initState();
    MangaSites.load();
    _text.addListener(() {
      final t = _text.text.trim().toLowerCase();
      if (t != _find) setState(() => _find = t);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _text.dispose();
    super.dispose();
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
        ValueListenableBuilder<bool>(
          valueListenable: MangaSites.adult,
          builder: (context, adult, _) => ValueListenableBuilder<List<String>>(
            valueListenable: MangaSites.pinned,
            builder: (context, pinned, _) {
              final activeSites = MangaSites.active;
              final shown = [
                for (final s in activeSites)
                  if ((adult || !s.nsfw) &&
                      (!_comicsOnly || s.comic) &&
                      (_lang == null || s.lang.split('-').first == _lang) &&
                      (_find.isEmpty || s.name.toLowerCase().contains(_find) || s.id.contains(_find)))
                    s,
              ];
              // (pinned first, in pin order; the rest as listed: List.sort keeps no order of its own)
              final at = {for (final (i, s) in shown.indexed) s.id: i};
              int rank(MangaSite s) => pinned.contains(s.id) ? pinned.indexOf(s.id) : (1 << 20) + at[s.id]!;
              shown.sort((a, b) => rank(a) - rank(b));
              final langs = <String>[];
              for (final l in activeSites.map((s) => s.lang)) {
                final short = l.split('-').first;
                if (!langs.contains(short) && activeSites.any((s) => s.lang.split('-').first == short && (adult || !s.nsfw))) langs.add(short);
              }
              return PageScrollbar(
                controller: _scroll,
                child: CustomScrollView(controller: _scroll, slivers: [
                  SliverPadding(
                    padding: EdgeInsetsDirectional.fromSTEB(inset, top, right, 18),
                    sliver: SliverToBoxAdapter(
                      child: SectionHeader(
                        title: tr('Sources'),
                        subtitle: trn(activeSites.where((s) => adult || !s.nsfw).length, '{n} manga sites, each a slider on the Manga page. Pin one to put it first.', '{n} manga sites, each a slider on the Manga page. Pin one to put it first.'),
                        trailing: PillButton(
                          label: tr('Extensions'),
                          icon: Icons.extension_outlined,
                          onTap: () => showSectionExtensionsDialog(context, kind: SectionExtensionKind.manga),
                        ),
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 14),
                    sliver: SliverToBoxAdapter(
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 620),
                          child: VyseSearchField(controller: _text, hint: tr('Find a site')),
                        ),
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: 34,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: EdgeInsetsDirectional.only(start: inset, end: right),
                        children: [
                          FilterChipPill(
                            label: 'Comics',
                            icon: Icons.auto_stories_outlined,
                            selected: _comicsOnly,
                            onTap: () => setState(() => _comicsOnly = !_comicsOnly),
                          ),
                          const SizedBox(width: 8),
                          for (final (i, l) in [null, ...langs].indexed) ...[
                            if (i > 0) const SizedBox(width: 8),
                            FilterChipPill(label: l == null ? tr('All languages') : languageName(l), selected: _lang == l, onTap: () => setState(() => _lang = l)),
                          ],
                          const SizedBox(width: 16),
                          FilterChipPill(label: '18+', icon: adult ? Icons.check_rounded : null, selected: adult, onTap: () => MangaSites.setAdult(!adult)),
                        ],
                      ),
                    ),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 18)),
                  SliverToBoxAdapter(
                    child: ListenableBuilder(
                      listenable: Addons.list,
                      builder: (context, _) => FutureBuilder<List<ComicSource>>(
                        future: PluginComics.sources(),
                        builder: (context, snap) {
                          final plugins = [
                            for (final s in snap.data ?? const <ComicSource>[])
                              if ((adult || (!s.plugin.isAdult && !s.addon.isAdult)) &&
                                  (_find.isEmpty || s.name.toLowerCase().contains(_find) || s.addon.name.toLowerCase().contains(_find)))
                                s,
                          ];
                          if (plugins.isEmpty) return const SizedBox.shrink();
                          return Padding(
                            padding: EdgeInsets.fromLTRB(inset, 0, right, 14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (final (i, s) in plugins.indexed) ...[
                                  if (i > 0) const SizedBox(height: 6),
                                  _PluginComicRow(source: s),
                                ],
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  if (shown.isEmpty)
                    SliverToBoxAdapter(child: EmptyState(icon: Icons.search_off_rounded, title: tr('No site by that name'), body: tr('Try another name or language.')))
                  else
                    SliverPadding(
                      padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 0),
                      sliver: SliverList.separated(
                        itemCount: shown.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 6),
                        itemBuilder: (context, i) => _SiteRow(site: shown[i], pinned: pinned.contains(shown[i].id)),
                      ),
                    ),
                  SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
                ]),
              );
            },
          ),
        ),
      ]),
    );
  }
}

class _SiteRow extends StatelessWidget {
  const _SiteRow({required this.site, required this.pinned});
  final MangaSite site;
  final bool pinned;

  @override
  Widget build(BuildContext context) {
    final about = [if (site.comic) tr('Comics'), languageName(site.lang), site.lists.map(tr).join(', '), if (!site.searchable) tr('no search'), if (site.nsfw) '18+'].join(' · ');
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 820),
      child: Row(children: [
        Expanded(
          child: Pressable(
            onTap: () => Navigator.of(context).push(ShellRoute(child: MangaPage(site: site))),
            focusRadius: 12,
            builder: (context, hovered, pressed) => AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: hovered ? VyseColors.surfaceHi : VyseColors.surface,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(children: [
                Icon(Icons.menu_book_rounded, size: 20, color: VyseColors.textDim),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    ownText(site.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    ownText('${site.id} · $about', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: VyseColors.textDim)),
                  ]),
                ),
                Icon(Icons.chevron_right_rounded, color: VyseColors.textFaint),
              ]),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Pressable(
          onTap: () => MangaSites.togglePin(site),
          tooltip: pinned ? tr('Unpin') : tr('Put first on the Manga page'),
          focusRadius: 22,
          builder: (context, hovered, pressed) => Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(shape: BoxShape.circle, color: hovered ? VyseColors.surfaceHi : Colors.transparent),
            child: Icon(pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined, size: 20, color: pinned ? VyseColors.accent : VyseColors.textDim),
          ),
        ),
      ]),
    );
  }
}

/// Opens the Sources page.
void openMangaSources(BuildContext context, {bool comicsOnly = false}) =>
    Navigator.of(context).push(ShellRoute(child: MangaSourcesPage(comicsOnly: comicsOnly)));

class _PluginComicRow extends StatelessWidget {
  const _PluginComicRow({required this.source});
  final ComicSource source;

  @override
  Widget build(BuildContext context) {
    final s = source;
    final about = [
      'Extension',
      '${s.shelves.length} list${s.shelves.length == 1 ? '' : 's'}',
      if (s.plugin.isAdult || s.addon.isAdult) '18+',
    ].join(' · ');
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 820),
      child: Pressable(
        onTap: () => Navigator.of(context).push(ShellRoute(child: MangaPage(source: s))),
        focusRadius: 12,
        builder: (context, hovered, pressed) => AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: hovered ? VyseColors.surfaceHi : VyseColors.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: VyseColors.stroke),
          ),
          child: Row(
            children: [
              Icon(Icons.extension_outlined, size: 20, color: VyseColors.accent),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(about, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: VyseColors.textDim)),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, size: 20, color: VyseColors.textDim),
            ],
          ),
        ),
      ),
    );
  }
}
