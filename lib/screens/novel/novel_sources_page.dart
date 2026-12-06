import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../data/novel/novel_library.dart';
import '../../data/novel/novel_plugins.dart';
import '../../data/sources/plugins/js_plugins.dart' show PluginRepos;
import '../../widgets/common.dart';
import '../../widgets/section_chrome.dart';
import 'novels_page.dart';

/// Installed Light Novel JS sources + direct LNReader / repo.json installer.
class NovelSourcesPage extends StatefulWidget {
  const NovelSourcesPage({super.key});

  @override
  State<NovelSourcesPage> createState() => _NovelSourcesPageState();
}

class _NovelSourcesPageState extends State<NovelSourcesPage> {
  final _searchCtrl = TextEditingController();
  final _repoCtrl = TextEditingController();
  List<NovelSource> _sources = const [];
  bool _loading = true;
  bool _installing = false;
  String? _repoError;
  String _lang = 'All';
  String _filter = '';

  @override
  void initState() {
    super.initState();
    _lang = NovelSourcesPrefs.selectedLang.value;
    _searchCtrl.addListener(() {
      if (mounted) setState(() => _filter = _searchCtrl.text.trim().toLowerCase());
    });
    _refresh();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _repoCtrl.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    final list = await NovelPlugins.sources();
    if (!mounted) return;
    setState(() {
      _sources = list;
      _loading = false;
    });
  }

  Future<void> _installRepo(String rawUrl) async {
    final url = rawUrl.trim();
    if (url.isEmpty || _installing) return;
    setState(() {
      _installing = true;
      _repoError = null;
    });
    try {
      await NovelPlugins.addRepo(url);
      _repoCtrl.clear();
      await _refresh();
    } catch (e) {
      if (mounted) setState(() => _repoError = '$e');
    } finally {
      if (mounted) setState(() => _installing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final top = Layout.topChrome(context) + 18;
    final langs = <String>{
      'All',
      for (final s in _sources)
        if (s.lang.trim().isNotEmpty) s.lang.trim(),
    }.toList();
    if (!langs.contains(_lang)) _lang = 'All';

    return ValueListenableBuilder<Set<String>>(
      valueListenable: NovelSourcesPrefs.pinned,
      builder: (context, pinned, _) {
        final visible = _sources.where((s) {
          if (_lang != 'All' && s.lang.trim() != _lang) return false;
          if (_filter.isNotEmpty) {
            final hay = '${s.name} ${s.lang} ${s.site} ${s.pluginId}'.toLowerCase();
            if (!hay.contains(_filter)) return false;
          }
          return true;
        }).toList()
          ..sort((a, b) {
            final ap = pinned.contains(a.key);
            final bp = pinned.contains(b.key);
            if (ap != bp) return ap ? -1 : 1;
            return a.name.toLowerCase().compareTo(b.name.toLowerCase());
          });

        return Scaffold(
          backgroundColor: VyseColors.bg,
          body: Stack(children: [
            const Positioned(top: -220, right: -160, child: PageGlow()),
            CustomScrollView(slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(inset, top, right, 16),
                sliver: SliverToBoxAdapter(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    BackLink(onTap: () => Navigator.of(context).pop()),
                    const SizedBox(height: 12),
                    SectionHeader(
                      title: 'Light Novel Sources',
                      subtitle: '${_sources.length} JS plugins ready · Star sources to feature them on Novels home',
                      trailing: _sources.isEmpty
                          ? null
                          : PillButton(
                              label: 'Refresh',
                              icon: Icons.refresh_rounded,
                              onTap: _loading ? null : _refresh,
                            ),
                    ),
                    const SizedBox(height: 16),
                    _RepoInstallerCard(
                      controller: _repoCtrl,
                      installing: _installing,
                      error: _repoError,
                      onInstall: () => _installRepo(_repoCtrl.text),
                      onInstallDefault: () => _installRepo(NovelPlugins.defaultLnReaderRepo),
                    ),
                    const SizedBox(height: 18),
                    VyseSearchField(
                      controller: _searchCtrl,
                      hint: 'Filter sources by name, language, or site…',
                    ),
                    if (langs.length > 1) ...[
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 38,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: langs.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 8),
                          itemBuilder: (_, i) => FilterChipPill(
                            label: langs[i],
                            selected: langs[i] == _lang,
                            onTap: () {
                              setState(() => _lang = langs[i]);
                              unawaited(NovelSourcesPrefs.setLang(langs[i]));
                            },
                          ),
                        ),
                      ),
                    ],
                  ]),
                ),
              ),
              if (_loading)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                )
              else if (visible.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        _sources.isEmpty
                            ? 'No Light Novel plugins installed yet. Tap "Install LNReader Plugins" above or paste a repo JSON link.'
                            : 'No sources match "$_filter" in $_lang.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: VyseColors.textDim, fontSize: 14),
                      ),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(inset, 4, right, 48),
                  sliver: SliverList.separated(
                    itemCount: visible.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, i) {
                      final s = visible[i];
                      final isPinned = pinned.contains(s.key);
                      return _NovelSourceRow(
                        source: s,
                        pinned: isPinned,
                        onOpen: () => Navigator.of(context).push(ShellRoute(child: NovelsPage(source: s))),
                        onPin: () => NovelSourcesPrefs.togglePin(s.key),
                      );
                    },
                  ),
                ),
            ]),
          ]),
        );
      },
    );
  }
}

class _RepoInstallerCard extends StatelessWidget {
  const _RepoInstallerCard({
    required this.controller,
    required this.installing,
    required this.error,
    required this.onInstall,
    required this.onInstallDefault,
  });

  final TextEditingController controller;
  final bool installing;
  final String? error;
  final VoidCallback onInstall;
  final VoidCallback onInstallDefault;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: VyseColors.surface.withValues(alpha: .72),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: VyseColors.stroke),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.extension_rounded, size: 18),
          const SizedBox(width: 8),
          const Expanded(
            child: Text('Add LNReader v3 / Novel JS Repository', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
          ),
          PillButton(
            label: installing ? 'Installing…' : 'Install LNReader Plugins',
            icon: Icons.download_rounded,
            primary: true,
            onTap: installing ? null : onInstallDefault,
          ),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: TextField(
              controller: controller,
              enabled: !installing,
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                hintText: 'https://.../plugins.min.json or repo.json',
                hintStyle: TextStyle(color: VyseColors.textFaint, fontSize: 12.5),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                filled: true,
                fillColor: VyseColors.bg.withValues(alpha: .6),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: VyseColors.stroke),
                ),
              ),
              onSubmitted: (_) => onInstall(),
            ),
          ),
          const SizedBox(width: 8),
          PillButton(
            label: 'Add',
            icon: Icons.add_rounded,
            onTap: installing ? null : onInstall,
          ),
        ]),
        if (installing)
          ValueListenableBuilder(
            valueListenable: PluginRepos.installing,
            builder: (_, prog, _) => Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                prog == null || prog.total == 0
                    ? 'Fetching repository index…'
                    : 'Downloading scripts (${prog.done}/${prog.total})…',
                style: TextStyle(fontSize: 12, color: VyseColors.textDim),
              ),
            ),
          ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(error!, style: const TextStyle(fontSize: 12, color: Color(0xFFFF7A7A))),
          ),
      ]),
    );
  }
}

class _NovelSourceRow extends StatelessWidget {
  const _NovelSourceRow({
    required this.source,
    required this.pinned,
    required this.onOpen,
    required this.onPin,
  });

  final NovelSource source;
  final bool pinned;
  final VoidCallback onOpen;
  final VoidCallback onPin;

  @override
  Widget build(BuildContext context) {
    final host = Uri.tryParse(source.site)?.host ?? source.site;
    final sub = [
      if (source.lang.isNotEmpty) source.lang,
      if (host.isNotEmpty) host,
      if (source.version.isNotEmpty) 'v${source.version}',
    ].join(' · ');

    return Pressable(
      onTap: onOpen,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: VyseColors.surface.withValues(alpha: hovered ? .92 : .64),
          border: Border.all(color: hovered ? VyseColors.accent.withValues(alpha: .5) : VyseColors.stroke),
        ),
        child: Row(children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 38,
              height: 38,
              child: source.iconUrl.isNotEmpty
                  ? NetImage(url: source.iconUrl, fallback: Icons.auto_stories_rounded)
                  : Container(
                      color: VyseColors.bg,
                      child: const Icon(Icons.auto_stories_rounded, size: 20),
                    ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(source.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              if (sub.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: VyseColors.textDim)),
                ),
            ]),
          ),
          IconButton(
            tooltip: pinned ? 'Unpin from Novels home' : 'Pin to Novels home',
            onPressed: onPin,
            icon: Icon(
              pinned ? Icons.star_rounded : Icons.star_outline_rounded,
              color: pinned ? VyseColors.accent : VyseColors.textFaint,
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: VyseColors.textFaint),
        ]),
      ),
    );
  }
}
