import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/app_settings.dart';
import '../../data/downloads/auto_downloader.dart';
import '../../widgets/ambient.dart';
import '../../widgets/common.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';

/// Seanime-inspired rule manager for anime auto-downloads: define title, minimum resolution,
/// Sub/Dub preference, preferred release group, and test rules against sample release names.
class AutoRulesPage extends StatefulWidget {
  const AutoRulesPage({super.key});

  @override
  State<AutoRulesPage> createState() => _AutoRulesPageState();
}

class _AutoRulesPageState extends State<AutoRulesPage> {
  final _scroll = ScrollController();
  final _sample = TextEditingController(text: '[SubsPlease] Frieren - 12 (1080p) [HEVC].mkv');
  String _sampleResult = '';
  bool _scanning = false;
  String _scanSummary = '';
  List<AutoDownloadMatch> _scanMatches = const [];

  Future<void> _editFeeds() async {
    final existing = await AutoDownloaderRunner.loadFeedUrls();
    if (!mounted) return;
    final ctrl = TextEditingController(text: existing.join('\n'));
    final ok = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        backgroundColor: VyseColors.surfaceHi,
        title: Text(tr('RSS / Torznab feeds')),
        content: TextField(
          controller: ctrl,
          maxLines: 6,
          decoration: InputDecoration(
            hintText: tr('One feed URL per line (http:// or https://)'),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dctx).pop(false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.of(dctx).pop(true), child: Text(tr('Save'))),
        ],
      ),
    );
    final urls = ctrl.text.split(RegExp(r'\r?\n')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    ctrl.dispose();
    if (ok == true) await AutoDownloaderRunner.saveFeedUrls(urls);
  }

  Future<void> _runScan() async {
    setState(() {
      _scanning = true;
      _scanSummary = '';
    });
    final res = await AutoDownloaderRunner.scanFeeds();
    if (!mounted) return;
    setState(() {
      _scanning = false;
      _scanMatches = res.matches;
      final parts = <String>[
        tr('Scanned {count} items', {'count': res.scanned}),
        tr('{count} matches', {'count': res.matches.length}),
        if (res.errors.isNotEmpty) tr('{count} errors', {'count': res.errors.length}),
      ];
      _scanSummary = parts.join(' · ');
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _sample.dispose();
    super.dispose();
  }

  Future<void> _addOrEdit([AutoDownloadRule? existing]) async {
    final titleCtrl = TextEditingController(text: existing?.title ?? '');
    final groupCtrl = TextEditingController(text: existing?.preferredGroup ?? '');
    var minRes = existing?.minResolution ?? 1080;
    var audio = existing?.audioPref ?? 'sub';
    var excludeBatch = existing?.excludeBatch ?? true;

    final saved = await showDialog<AutoDownloadRule>(
      context: context,
      builder: (dctx) => StatefulBuilder(
        builder: (dctx, setLocal) => AlertDialog(
          backgroundColor: VyseColors.surfaceHi,
          title: Text(existing == null ? tr('New auto rule') : tr('Edit auto rule')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: titleCtrl,
                  decoration: InputDecoration(labelText: tr('Anime title')),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: groupCtrl,
                  decoration: InputDecoration(labelText: tr('Preferred release group')),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final r in const [480, 720, 1080, 2160])
                      ChoiceChip(label: Text('${r}p'), selected: minRes == r, onSelected: (_) => setLocal(() => minRes = r)),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ChoiceChip(label: Text(tr('Sub')), selected: audio == 'sub', onSelected: (_) => setLocal(() => audio = 'sub')),
                    ChoiceChip(label: Text(tr('Dub')), selected: audio == 'dub', onSelected: (_) => setLocal(() => audio = 'dub')),
                    ChoiceChip(label: Text(tr('Any audio')), selected: audio == 'any', onSelected: (_) => setLocal(() => audio = 'any')),
                  ],
                ),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Exclude batches')),
                  value: excludeBatch,
                  onChanged: (v) => setLocal(() => excludeBatch = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(dctx).pop(), child: Text(tr('Cancel'))),
            FilledButton(
              onPressed: () {
                final t = titleCtrl.text.trim();
                if (t.isEmpty) return;
                Navigator.of(dctx).pop(AutoDownloadRule(
                  id: existing?.id ?? '${DateTime.now().microsecondsSinceEpoch}',
                  title: t,
                  enabled: existing?.enabled ?? true,
                  minResolution: minRes,
                  preferredGroup: groupCtrl.text.trim(),
                  audioPref: audio,
                  excludeBatch: excludeBatch,
                ));
              },
              child: Text(tr('Save')),
            ),
          ],
        ),
      ),
    );
    titleCtrl.dispose();
    groupCtrl.dispose();
    if (saved != null) AutoDownloadRuleStore.upsert(saved);
  }

  void _testSample(List<AutoDownloadRule> rules) {
    final parsed = parseAnimeRelease(_sample.text.trim());
    final best = <(AutoDownloadRule, int)>[];
    for (final r in rules) {
      final s = scoreRelease(r, parsed);
      if (s != null) best.add((r, s));
    }
    best.sort((a, b) => b.$2.compareTo(a.$2));
    setState(() {
      if (best.isEmpty) {
        _sampleResult = tr('No rule matched "{title}"', {'title': parsed.title});
      } else {
        final top = best.first;
        _sampleResult = tr('Matched {rule} · score {score}', {'rule': top.$1.title, 'score': top.$2});
      }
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
      child: ListenableBuilder(
        listenable: AppSettings.autoDownloadRulesJson,
        builder: (context, _) {
          final rules = AutoDownloadRuleStore.load();
          return PageScrollbar(
            controller: _scroll,
            child: CustomScrollView(
              controller: _scroll,
              slivers: [
                SliverPadding(
                  padding: EdgeInsetsDirectional.fromSTEB(inset, top, right, 18),
                  sliver: SliverToBoxAdapter(
                    child: SectionHeader(
                      title: tr('Auto rules'),
                      subtitle: tr('Match and score anime releases automatically'),
                      trailing: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          PillButton(
                            icon: Icons.rss_feed_rounded,
                            label: tr('Feeds'),
                            onTap: _editFeeds,
                          ),
                          PillButton(
                            icon: _scanning ? Icons.hourglass_top_rounded : Icons.sync_rounded,
                            label: _scanning ? tr('Scanning…') : tr('Scan feeds'),
                            onTap: _scanning ? null : _runScan,
                          ),
                          PillButton(
                            primary: true,
                            icon: Icons.add_rounded,
                            label: tr('Add rule'),
                            onTap: _addOrEdit,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 16),
                  sliver: SliverToBoxAdapter(
                    child: Row(
                      children: [
                        Expanded(
                          child: VyseSearchField(
                            controller: _sample,
                            hint: tr('Paste a release name to test'),
                            height: 40,
                          ),
                        ),
                        const SizedBox(width: 8),
                        PillButton(
                          icon: Icons.science_outlined,
                          label: tr('Test'),
                          onTap: () => _testSample(rules),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_sampleResult.isNotEmpty)
                  SliverPadding(
                    padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 14),
                    sliver: SliverToBoxAdapter(
                      child: ownText(_sampleResult, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: VyseColors.accent)),
                    ),
                  ),
                if (_scanSummary.isNotEmpty)
                  SliverPadding(
                    padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 14),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: ownText(
                                  _scanSummary,
                                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: VyseColors.text),
                                ),
                              ),
                              if (_scanMatches.isNotEmpty)
                                TextButton(
                                  onPressed: () async {
                                    await AutoDownloaderRunner.markSeen(_scanMatches.map((m) => m.dedupeKey));
                                    if (!mounted) return;
                                    setState(() {
                                      _scanMatches = const [];
                                      _scanSummary = tr('Marked matches as seen');
                                    });
                                  },
                                  child: Text(tr('Mark seen')),
                                ),
                            ],
                          ),
                          for (final m in _scanMatches.take(12))
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: ownText(
                                '[${m.score}] ${m.release.raw}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, color: VyseColors.textDim),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                if (rules.isEmpty)
                  SliverToBoxAdapter(
                    child: EmptyState(
                      icon: Icons.auto_awesome_outlined,
                      title: tr('No auto rules yet'),
                      body: tr('Add a rule to filter and score airing anime releases.'),
                    ),
                  )
                else
                  SliverPadding(
                    padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 0),
                    sliver: SliverList.builder(
                      itemCount: rules.length,
                      itemBuilder: (_, i) {
                        final r = rules[i];
                        return ListTile(
                          title: ownText(r.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                          subtitle: ownText(
                            [
                              '${r.minResolution}p+',
                              r.audioPref.toUpperCase(),
                              if (r.preferredGroup.isNotEmpty) r.preferredGroup,
                              if (r.excludeBatch) tr('No batch'),
                            ].join(' · '),
                            style: TextStyle(fontSize: 12, color: VyseColors.textDim),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Switch(
                                value: r.enabled,
                                onChanged: (v) => AutoDownloadRuleStore.upsert(r.copyWith(enabled: v)),
                              ),
                              IconButton(
                                tooltip: tr('Delete'),
                                icon: const Icon(Icons.delete_outline_rounded),
                                onPressed: () => AutoDownloadRuleStore.remove(r.id),
                              ),
                            ],
                          ),
                          onTap: () => _addOrEdit(r),
                        );
                      },
                    ),
                  ),
                SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
              ],
            ),
          );
        },
      ),
    );
  }
}
