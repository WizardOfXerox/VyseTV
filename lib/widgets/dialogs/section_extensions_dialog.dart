import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../data/catalog/meta_addons.dart';
import '../../data/manga/plugin_comics.dart';
import '../../data/novel/novel_plugins.dart';
import '../../data/sources/addons.dart';
import '../../data/sources/site_cookies.dart';
import '../../data/sources/plugins/js_plugins.dart';
import '../../data/sources/plugins/plugin_catalogs.dart';
import '../../screens/manga/manga_page.dart';
import '../../screens/novel/novels_page.dart';
import '../../screens/profile/plugin_index_page.dart';
import '../common.dart';
import '../section_chrome.dart' show FilterChipPill;

/// Media section for installing and toggling extensions directly from that tab.
enum SectionExtensionKind {
  movies('Movies'),
  tv('TV Shows'),
  anime('Anime'),
  shorts('Shorts'),
  manga('Manga'),
  novels('Novels');

  const SectionExtensionKind(this.label);
  final String label;
}

/// Opens a section-scoped dialog to install a repository/addon URL, browse the community plugin
/// index, open an extension directly, or enable/disable individual extensions and bundle plugins
/// for [kind].
Future<void> showSectionExtensionsDialog(
  BuildContext context, {
  required SectionExtensionKind kind,
  void Function(CatalogRef ref)? onOpenCatalog,
}) => showDialog<void>(
  context: context,
  builder: (ctx) => _SectionExtensionsDialog(kind: kind, onOpenCatalog: onOpenCatalog),
);

class _SectionExtensionsDialog extends StatefulWidget {
  const _SectionExtensionsDialog({required this.kind, this.onOpenCatalog});
  final SectionExtensionKind kind;
  final void Function(CatalogRef ref)? onOpenCatalog;

  @override
  State<_SectionExtensionsDialog> createState() => _SectionExtensionsDialogState();
}

class _SectionExtensionsDialogState extends State<_SectionExtensionsDialog> {
  final _url = TextEditingController();
  bool _busy = false;
  bool _failed = false;
  bool _onlyMatching = true;
  String? _message;
  Future<Map<String, PluginRepoInfo>>? _reposFuture;
  String _reposSig = '';

  @override
  void initState() {
    super.initState();
    Addons.list.addListener(_onAddonsChanged);
    _refreshRepos();
  }

  @override
  void dispose() {
    Addons.list.removeListener(_onAddonsChanged);
    _url.dispose();
    super.dispose();
  }

  void _onAddonsChanged() {
    if (!mounted) return;
    _refreshRepos();
    setState(() {});
  }

  void _refreshRepos() {
    final pluginAddons = [for (final a in Addons.list.value) if (a.plugins) a];
    final sig = [for (final a in pluginAddons) '${a.manifestUrl}:${a.pluginsOff.join(',')}'].join('|');
    if (sig == _reposSig && _reposFuture != null) return;
    _reposSig = sig;
    _reposFuture = _loadRepos(pluginAddons);
  }

  static Future<Map<String, PluginRepoInfo>> _loadRepos(List<Addon> pluginAddons) async {
    final out = <String, PluginRepoInfo>{};
    await Future.wait([
      for (final a in pluginAddons)
        () async {
          try {
            final info = await PluginRepos.local(a.manifestUrl);
            if (info != null) out[a.manifestUrl] = info;
          } catch (_) {}
        }(),
    ]);
    return out;
  }

  Future<void> _install() async {
    final raw = _url.text.trim();
    if (raw.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _failed = false;
      _message = null;
    });
    try {
      final added = await Addons.install(raw);
      _url.clear();
      _refreshRepos();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _failed = false;
        _message = 'Installed ${added.name}.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _failed = true;
        _message = '$e';
      });
    }
  }

  static bool _catalogMatchesKind(Addon a, AddonCatalog c, SectionExtensionKind kind) {
    final t = c.type.toLowerCase();
    final isAnime = Addons.isAnimeCatalog(a, c);
    final isShorts = t == 'shorts' || t == 'short' || c.name.toLowerCase().contains('short');
    return switch (kind) {
      SectionExtensionKind.anime => isAnime,
      SectionExtensionKind.shorts => isShorts,
      SectionExtensionKind.movies => t == 'movie' && !isAnime && !isShorts,
      SectionExtensionKind.tv => t != 'movie' && !isAnime && !isShorts,
      SectionExtensionKind.manga => t == 'manga' || t == 'comic',
      SectionExtensionKind.novels => t == 'novel',
    };
  }

  static bool _pluginMatchesKind(PluginEntry p, Addon a, SectionExtensionKind kind) {
    final isAnime =
        !p.comic &&
        !p.novel &&
        (p.types.contains('anime') ||
            p.catalogs.any((c) => Addons.isAnimeCatalog(a, PluginCatalogs.addonCatalog(p, c))) ||
            Addons.isAnimeIdentifier('${p.id} ${p.name} ${p.note}'));
    final isShorts =
        !p.comic &&
        !p.novel &&
        (p.isShorts || p.catalogs.any((c) => c.type.toLowerCase() == 'shorts' || c.type.toLowerCase() == 'short'));
    return switch (kind) {
      SectionExtensionKind.anime => isAnime,
      SectionExtensionKind.shorts => isShorts,
      SectionExtensionKind.manga => p.comic,
      SectionExtensionKind.novels => p.novel,
      SectionExtensionKind.movies =>
        !p.comic &&
            !p.novel &&
            !p.isShortsOnly &&
            !isAnime &&
            (p.types.contains('movie') || p.catalogs.any((c) => c.type.toLowerCase() == 'movie')),
      SectionExtensionKind.tv =>
        !p.comic &&
            !p.novel &&
            !p.isShortsOnly &&
            !isAnime &&
            (p.types.contains('tv') ||
                p.types.contains('series') ||
                p.catalogs.any((c) {
                  final t = c.type.toLowerCase();
                  return t == 'tv' || t == 'series';
                })),
    };
  }

  static bool _addonMatchesKind(Addon a, SectionExtensionKind kind) {
    final labels = {for (final t in a.categoryTags) t.label};
    return switch (kind) {
      SectionExtensionKind.movies => labels.contains('Movies') || a.streamTypes.contains('movie'),
      SectionExtensionKind.tv => labels.contains('Series') || labels.contains('Asian Drama') || a.streamTypes.contains('series'),
      SectionExtensionKind.anime => labels.contains('Anime') || a.catalogs.any((c) => Addons.isAnimeCatalog(a, c)),
      SectionExtensionKind.shorts => labels.contains('Shorts'),
      SectionExtensionKind.manga => labels.contains('Manga'),
      SectionExtensionKind.novels => labels.contains('Novels'),
    };
  }

  static CatalogRef? _preferredPluginCatalog(Addon a, PluginEntry p, SectionExtensionKind kind) {
    if (p.comic || p.novel) return null;
    final browsable = <AddonCatalog>[
      for (final pc in p.catalogs)
        if (PluginCatalogs.addonCatalog(p, pc) case final c when c.browsable) c,
    ];
    if (browsable.isEmpty) return null;
    final matched = browsable.where((c) => _catalogMatchesKind(a, c, kind)).firstOrNull ?? browsable.first;
    final matchingAddonCat = a.catalogs.where((c) => c.id == matched.id && c.type == matched.type).firstOrNull;
    return CatalogRef(a, matchingAddonCat ?? matched);
  }

  static CatalogRef? _preferredAddonCatalog(Addon a, SectionExtensionKind kind) {
    final browsable = [for (final c in a.catalogs) if (c.browsable) c];
    if (browsable.isEmpty) return null;
    final chosen = browsable.where((c) => _catalogMatchesKind(a, c, kind)).firstOrNull ?? browsable.first;
    return CatalogRef(a, chosen);
  }

  void _openCatalog(CatalogRef ref) {
    final nav = Navigator.of(context);
    final rootContext = nav.context;
    nav.pop();
    if (widget.onOpenCatalog != null) {
      widget.onOpenCatalog!(ref);
    } else {
      unawaited(openCatalog(rootContext, ref));
    }
  }

  void _openComicPlugin(Addon a, PluginEntry p) {
    final nav = Navigator.of(context);
    final rootContext = nav.context;
    nav.pop();
    Navigator.of(rootContext).push(ShellRoute<void>(child: MangaPage(source: ComicSource(a, p))));
  }

  void _openNovelPlugin(Addon a, PluginEntry p) {
    final nav = Navigator.of(context);
    final rootContext = nav.context;
    nav.pop();
    Navigator.of(rootContext).push(
      ShellRoute<void>(
        child: NovelsPage(
          source: NovelSource(
            repoUrl: a.manifestUrl,
            pluginId: p.id,
            name: p.name,
            lang: p.lang,
            site: p.site,
            iconUrl: p.iconUrl,
            version: p.version,
          ),
        ),
      ),
    );
  }

  static String _describePlugin(PluginEntry p, Addon parent) {
    final isAnime =
        !p.comic &&
        !p.novel &&
        (p.types.contains('anime') ||
            Addons.isAnimeIdentifier('${p.id} ${p.name} ${p.note}') ||
            p.catalogs.any((c) => Addons.isAnimeCatalog(parent, PluginCatalogs.addonCatalog(p, c))));
    final String cat;
    if (p.comic) {
      cat = 'Manga';
    } else if (p.novel) {
      cat = 'Novels';
    } else {
      final hasTv = p.types.contains('tv') || p.types.contains('series') || p.catalogs.any((c) {
        final t = c.type.toLowerCase();
        return t == 'tv' || t == 'series';
      });
      final hasMovie = p.types.contains('movie') || p.catalogs.any((c) => c.type.toLowerCase() == 'movie');
      final cats = <String>[
        if (p.isShorts) 'Shorts',
        if (!p.isShortsOnly) ...[
          if (hasTv) 'TV Shows',
          if (hasMovie) 'Movies',
          if (isAnime) 'Anime',
        ],
      ];
      cat = cats.isEmpty ? 'Movies · TV' : cats.join(' · ');
    }
    final parts = <String>[
      cat,
      if (p.isAdult) '18+',
      if (p.version.isNotEmpty) 'v${p.version}',
    ];
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final kind = widget.kind;
    final sz = MediaQuery.sizeOf(context);
    return AlertDialog(
      backgroundColor: VyseColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(tr('{label} extensions', {'label': tr(kind.label)}), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
      content: SizedBox(
        width: math.min(560.0, math.max(240.0, sz.width - 64.0)),
        height: math.min(460.0, math.max(220.0, sz.height * 0.68)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('Install a repository or addon link (repo.json, manifest.json, vyse://…), or switch installed {label} plugins on or off.', {'label': tr(kind.label)}),
              style: TextStyle(fontSize: 13, color: VyseColors.textDim, height: 1.35),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _url,
                    enabled: !_busy,
                    style: const TextStyle(fontSize: 13.5),
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _install(),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'https://…/manifest.json or repo.json',
                      hintStyle: TextStyle(color: VyseColors.textFaint),
                      prefixIcon: Icon(Icons.link_rounded, size: 18, color: VyseColors.textDim),
                      filled: true,
                      fillColor: Colors.white.withValues(alpha: .06),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: VyseColors.stroke)),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: VyseColors.stroke)),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: VyseColors.accent.withValues(alpha: .7)),
                      ),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _busy
                    ? const SizedBox(width: 44, height: 36, child: Center(child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))))
                    : PillButton(label: tr('Install'), icon: Icons.add_rounded, primary: true, onTap: _install),
              ],
            ),
            if (_busy)
              ValueListenableBuilder(
                valueListenable: PluginRepos.installing,
                builder: (context, i, _) => i == null || i.total == 0
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(tr('Downloading plugins: {done} of {total}', {'done': i.done, 'total': i.total}), style: TextStyle(fontSize: 12.5, color: VyseColors.textDim)),
                      ),
              ),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _message!,
                  style: TextStyle(fontSize: 12.5, color: _failed ? const Color(0xFFFF6B6B) : const Color(0xFF3DDC97)),
                ),
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilterChipPill(label: tr('{label} only', {'label': tr(kind.label)}), selected: _onlyMatching, onTap: () => setState(() => _onlyMatching = true)),
                FilterChipPill(label: tr('All installed'), selected: !_onlyMatching, onTap: () => setState(() => _onlyMatching = false)),
                FilterChipPill(
                  label: tr('Browse index'),
                  icon: Icons.travel_explore_rounded,
                  selected: false,
                  onTap: () {
                    final nav = Navigator.of(context);
                    nav.pop();
                    nav.push(ShellRoute<void>(child: PluginIndexPage(shortsOnly: kind == SectionExtensionKind.shorts)));
                  },
                ),
              ],
            ),
            const SizedBox(height: 10),
            Expanded(
              child: ListenableBuilder(
                listenable: Addons.list,
                builder: (context, _) => FutureBuilder<Map<String, PluginRepoInfo>>(
                  future: _reposFuture,
                  builder: (context, snap) {
                    final addons = [for (final a in Addons.list.value) if (!a.builtIn) a];
                    final repos = snap.data ?? const <String, PluginRepoInfo>{};
                    final rows = <_ExtensionItem>[];
                    final seenKeys = <String, int>{};
                    void addDeduped(String dedupeKey, _ExtensionItem item) {
                      final prevIdx = seenKeys[dedupeKey];
                      if (prevIdx == null) {
                        seenKeys[dedupeKey] = rows.length;
                        rows.add(item);
                        return;
                      }
                      final prev = rows[prevIdx];
                      // Prefer enabled entries and entries that provide an Open button (catalog).
                      final better = (item.enabled && !prev.enabled) ||
                          (item.enabled == prev.enabled && item.onOpen != null && prev.onOpen == null);
                      if (better) rows[prevIdx] = item;
                    }
                    for (final a in addons) {
                      if (a.plugins) {
                        final info = repos[a.manifestUrl];
                        if (info != null) {
                          for (final p in info.plugins) {
                            final matches = _pluginMatchesKind(p, a, kind);
                            if (_onlyMatching && !matches) continue;
                            final enabled = a.enabled && !a.pluginsOff.contains(p.id);
                            void enableAndToggle([bool onlyEnable = false]) {
                              if (onlyEnable && enabled) return;
                              final off = a.pluginsOff.toSet();
                              if (enabled && !onlyEnable) {
                                off.add(p.id);
                              } else {
                                off.remove(p.id);
                                if (!a.enabled) Addons.setEnabled(a, true);
                              }
                              unawaited(Addons.setPluginsOff(a, [...off]));
                            }

                            final catRef = _preferredPluginCatalog(a, p, kind);
                            final plain = PluginCatalogs.plainName(p.name);
                            addDeduped(
                              'plugin:${plain.trim().toLowerCase()}|${p.comic ? 'c' : p.novel ? 'n' : 'v'}',
                              _ExtensionItem(
                                title: plain,
                                subtitle: _describePlugin(p, a),
                                enabled: enabled,
                                matches: matches,
                                onToggle: () => enableAndToggle(false),
                                onOpen: p.comic
                                    ? () {
                                        enableAndToggle(true);
                                        _openComicPlugin(a, p);
                                      }
                                    : p.novel
                                        ? () {
                                            enableAndToggle(true);
                                            _openNovelPlugin(a, p);
                                          }
                                        : catRef == null
                                            ? null
                                            : () {
                                                enableAndToggle(true);
                                                _openCatalog(catRef);
                                              },
                              ),
                            );
                          }
                          continue;
                        }
                      }
                      final matches = _addonMatchesKind(a, kind);
                      if (_onlyMatching && !matches) continue;
                      final catRef = _preferredAddonCatalog(a, kind);
                      addDeduped(
                        'addon:${a.name.trim().toLowerCase()}',
                        _ExtensionItem(
                          title: a.name,
                          subtitle: a.description.isNotEmpty ? a.description : a.manifestUrl,
                          enabled: a.enabled,
                          matches: matches,
                          onToggle: () => Addons.setEnabled(a, !a.enabled),
                          onOpen: catRef == null
                              ? null
                              : () {
                                  if (!a.enabled) Addons.setEnabled(a, true);
                                  _openCatalog(catRef);
                                },
                        ),
                      );
                    }
                    if (!_onlyMatching && rows.length > 1) {
                      final indexed = [...rows.indexed]..sort((a, b) {
                          final m = (b.$2.matches ? 1 : 0) - (a.$2.matches ? 1 : 0);
                          if (m != 0) return m;
                          final o = (b.$2.onOpen != null ? 1 : 0) - (a.$2.onOpen != null ? 1 : 0);
                          return o != 0 ? o : a.$1.compareTo(b.$1);
                        });
                      rows
                        ..clear()
                        ..addAll([for (final e in indexed) e.$2]);
                    }
                    if (snap.connectionState == ConnectionState.waiting && addons.any((a) => a.plugins) && rows.isEmpty) {
                      return const Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2)));
                    }
                    if (rows.isEmpty) {
                      return Center(
                        child: Text(
                          _onlyMatching
                              ? 'No ${kind.label} extensions installed yet. Paste a repository link above or switch to "All installed".'
                              : 'No extensions installed yet. Paste a repository or addon link above.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 13, color: VyseColors.textDim, height: 1.4),
                        ),
                      );
                    }
                    return ListView.separated(
                      itemCount: rows.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (context, i) {
                        final r = rows[i];
                        return Pressable(
                          onTap: r.onToggle,
                          builder: (context, hovered, _) => AnimatedContainer(
                            duration: const Duration(milliseconds: 140),
                            padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(10),
                              color: Colors.white.withValues(alpha: hovered ? .08 : .04),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                                      const SizedBox(height: 2),
                                      Text(r.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: VyseColors.textDim)),
                                    ],
                                  ),
                                ),
                                if (r.onOpen != null) ...[
                                  const SizedBox(width: 8),
                                  Pressable(
                                    onTap: r.onOpen,
                                    builder: (context, openHovered, _) => Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(8),
                                        color: Colors.white.withValues(alpha: openHovered ? .18 : .1),
                                        border: Border.all(color: VyseColors.stroke),
                                      ),
                                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                                        Icon(Icons.open_in_new_rounded, size: 13, color: VyseColors.text),
                                        const SizedBox(width: 4),
                                        Text('Open', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: VyseColors.text)),
                                      ]),
                                    ),
                                  ),
                                ],
                                const SizedBox(width: 10),
                                Icon(
                                  r.enabled ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                                  size: 20,
                                  color: r.enabled ? VyseColors.accent : VyseColors.textFaint,
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        ValueListenableBuilder<Set<String>>(
          valueListenable: SiteCookies.blockedHosts,
          builder: (_, blocked, _) => PillButton(
            label: blocked.isEmpty ? 'Site cookies' : 'Verify (${blocked.length})',
            icon: Icons.verified_user_outlined,
            onTap: () => showSiteCookiesDialog(context),
          ),
        ),
        PillButton(label: 'Done', icon: Icons.check_rounded, primary: true, onTap: () => Navigator.of(context).pop()),
      ],
    );
  }
}

class _ExtensionItem {
  const _ExtensionItem({
    required this.title,
    required this.subtitle,
    required this.enabled,
    required this.matches,
    required this.onToggle,
    this.onOpen,
  });
  final String title;
  final String subtitle;
  final bool enabled;
  final bool matches;
  final VoidCallback onToggle;
  final VoidCallback? onOpen;
}
