import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/format.dart';
import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/look.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../data/live_tv/channel_catalog.dart';
import '../../data/live_tv/live_tv.dart';
import '../../data/live_tv/live_favorites.dart';
import '../../data/live_tv/live_smart_channels.dart';
import '../../data/live_tv/portal_names.dart';
import '../../models/iptv/iptv_models.dart';
import '../../models/iptv/m3u_models.dart';
import '../../services/iptv/hardcoded_channels.dart';
import '../../services/iptv/m3u_parser.dart';
import '../../services/iptv/iptv_network.dart' show CatalogSource;
import '../../widgets/common.dart';
import 'live_front.dart';
import '../../widgets/cover_deck.dart';
import '../../core/tv_theme.dart' show tvLook;
import 'live_tv_widgets.dart';
import '../../widgets/media_rows.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import 'live_tv_pages.dart';
import 'live_tv_player_page.dart' show openLivePlayer;
import 'matches_view.dart';
import 'portal_browser_page.dart';
import '../../widgets/ambient.dart';
import '../../widgets/liquid.dart';

/// Live TV: featured channels found across portals, the portal manager, and M3U playlists.
class LiveTvPage extends StatefulWidget {
  const LiveTvPage({super.key});

  @override
  State<LiveTvPage> createState() => _LiveTvPageState();
}

class _LiveTvPageState extends State<LiveTvPage> {
  // The tab you were on, for this run of the app. Before you have picked one: the front page
  // (live_front.dart), which has the channels you starred and today's matches on it.
  static int? _lastTab;
  final _scroll = ScrollController();
  final _searchFieldKey = GlobalKey();
  final _portalSearchFieldKey = GlobalKey();
  final _m3uSearchFieldKey = GlobalKey();
  int _tab = _lastTab ?? 5;

  /// Channels: one kind of them only.
  String? _kind;
  String? _favGroup;
  final _search = TextEditingController();
  final _portalSearch = TextEditingController();
  final _m3uSearch = TextEditingController();
  Timer? _searchDebounce;
  String? _smartRuleId;
  bool _cricketOnly = false;

  void _onSearchTyped() {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 180), () {
      if (mounted) setState(() {});
    });
  }

  @override
  void initState() {
    super.initState();
    ensureIptvStarted();
    _search.addListener(_onSearchTyped);
    _portalSearch.addListener(_onSearchTyped);
    _m3uSearch.addListener(_onSearchTyped);
    PortalNames.load();
    LiveSmartChannels.load();
    LiveFavorites.load();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _search.removeListener(_onSearchTyped);
    _portalSearch.removeListener(_onSearchTyped);
    _m3uSearch.removeListener(_onSearchTyped);
    _search.dispose();
    _portalSearch.dispose();
    _m3uSearch.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _pick(int i) {
    setState(() => _tab = _lastTab = i);
    if (_scroll.hasClients) _scroll.jumpTo(0);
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
          child: ListenableBuilder(
            listenable: Listenable.merge([iptv, LiveFavorites.saved, PortalNames.changes, LiveSmartChannels.rules]),
            builder: (context, _) => CustomScrollView(controller: _scroll, slivers: [
              SliverPadding(
                padding: EdgeInsetsDirectional.fromSTEB(inset, top, right, 18),
                sliver: SliverToBoxAdapter(
                  child: SectionHeader(title: tr('Live TV'), subtitle: tr('Channels, IPTV portals and your M3U playlists')),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.only(bottom: 26),
                sliver: SliverToBoxAdapter(
                  child: FadeSlideIn(
                    delay: const Duration(milliseconds: 80),
                    offset: 8,
                    child: WordTabs<int>(
                      selected: _tab,
                      onPick: _pick,
                      padding: EdgeInsetsDirectional.only(start: inset - 9, end: right),
                      options: [
                        (5, tr('On now'), 0),
                        (4, tr('Favorites'), LiveFavorites.saved.value.length),
                        (3, tr('Matches'), 0),
                        (0, tr('Channels'), 0),
                        (1, tr('Portals'), iptv.verified.length),
                        (2, tr('Playlists'), iptv.m3uPlaylists.length),
                      ],
                    ),
                  ),
                ),
              ),
              if (iptv.error != null)
                SliverPadding(
                  padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 16),
                  sliver: SliverToBoxAdapter(child: StatusLine(text: iptv.error!, busy: false)),
                ),
              ...switch (_tab) {
                5 => [
                  SliverToBoxAdapter(
                    child: LiveFront(
                      inset: inset,
                      right: right,
                      hasSources: iptv.verified.isNotEmpty || iptv.manualVerified.isNotEmpty || iptv.m3uPlaylists.isNotEmpty,
                      onMatches: () => _pick(3),
                      onFavorites: () => _pick(4),
                      onPortals: () => _pick(1),
                      onChannels: (kind) {
                        _kind = kind;
                        _pick(0);
                      },
                    ),
                  ),
                ],
                4 => _favorites(context, inset, right),
                3 => [const SliverToBoxAdapter(child: MatchesView())],
                1 => _portals(context, inset, right),
                2 => _playlists(context, inset, right),
                _ => _channels(context, inset, right),
              },
              SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
            ]),
          ),
        ),
      ]),
    );
  }

  // ───────── Favorites ─────────

  /// Every channel you starred, from any portal or playlist, in one list. OK plays one, and
  /// Up and Down in the player then go through the rest of them.
  List<Widget> _favorites(BuildContext context, double inset, double right) {
    final all = LiveFavorites.saved.value;
    if (all.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: EmptyState(
            icon: Icons.star_border_rounded,
            title: tr('No favorites yet'),
            body: tr('Star a channel while it plays, or in a portal\'s list. Every channel you star is kept here.'),
          ),
        ),
      ];
    }
    final groups = LiveFavorites.groups;
    final activeGroup = _favGroup != null && groups.contains(_favGroup) ? _favGroup : null;
    final list = activeGroup == null ? all : [for (final c in all) if (c.group == activeGroup) c];
    final items = [for (final c in list) LiveItem.favorite(c)];
    return [
      if (groups.length > 1 || (groups.isNotEmpty && groups.first != 'General'))
        SliverPadding(
          padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 16),
          sliver: SliverToBoxAdapter(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _GroupChip(label: tr('All ({n})', {'n': all.length}), selected: activeGroup == null, onTap: () => setState(() => _favGroup = null)),
                  for (final g in groups) ...[
                    const SizedBox(width: 8),
                    _GroupChip(
                      label: '${tr(g)} (${all.where((c) => c.group == g).length})',
                      selected: activeGroup == g,
                      onTap: () => setState(() => _favGroup = g),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      SliverPadding(
        padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 0),
        // (one under another on a phone and a TV, where Up and Down go through them)
        sliver: SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: tvLook || Layout.isPhone(context) ? 4000 : 560,
            mainAxisExtent: 84,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
          ),
          itemCount: list.length,
          itemBuilder: (context, i) => _FavoriteRow(
            channel: list[i],
            onTap: () => openLivePlayer(context, items, i),
            onEditGroup: () => _pickFavoriteGroup(list[i]),
          ),
        ),
      ),
    ];
  }

  Future<void> _pickFavoriteGroup(FavoriteChannel channel) async {
    final ctl = TextEditingController(text: channel.group == 'General' ? '' : channel.group);
    final options = {...LiveFavorites.defaultGroups, ...LiveFavorites.groups}.toList();
    final picked = await showVyseDialog<String>(
      context: context,
      builder: (ctx) => VyseAlertDialog(
        backgroundColor: VyseColors.surfaceHi,
        title: Text(tr('Group for {title}', {'title': channel.title}), style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final g in options)
                    ActionChip(
                      label: Text(tr(g)),
                      onPressed: () => Navigator.pop(ctx, g),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: ctl,
                style: const TextStyle(color: Colors.white, fontSize: 14),
                decoration: InputDecoration(labelText: tr('Or type a custom category'), labelStyle: const TextStyle(color: Colors.white70)),
                onSubmitted: (v) => Navigator.pop(ctx, v),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: Text(tr('Save'))),
        ],
      ),
    );
    Future.delayed(const Duration(milliseconds: 350), ctl.dispose);
    if (picked == null || !mounted) return;
    LiveFavorites.setGroup(channel.key, picked);
  }

  // ───────── Channels ─────────

  Future<void> _addSmartKeyword(BuildContext context) async {
    final labelCtrl = TextEditingController();
    final kwCtrl = TextEditingController();
    final saved = await showVyseDialog<bool>(
      context: context,
      builder: (ctx) => VyseAlertDialog(
        backgroundColor: VyseColors.surfaceHi,
        title: Text(tr('Smart channel group'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: labelCtrl,
              decoration: InputDecoration(labelText: tr('Name (e.g. Motorsports)')),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: kwCtrl,
              decoration: InputDecoration(labelText: tr('Keywords, comma-separated (e.g. F1, MotoGP)')),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Save'))),
        ],
      ),
    );
    if (saved == true) {
      final kws = kwCtrl.text.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
      final label = labelCtrl.text.trim().isEmpty ? (kws.isNotEmpty ? kws.first : '') : labelCtrl.text.trim();
      LiveSmartChannels.addRule(label, kws);
    }
    labelCtrl.dispose();
    kwCtrl.dispose();
  }

  static const _cricketRule = SmartChannelRule(
    id: '__cricket__',
    label: 'Cricket',
    keywords: ['cricket', 'willow', 'sky sports cricket', 'fox cricket', 'ptv sports', 'star sports', 'ten cricket', 'ipl'],
  );

  List<Widget> _channels(BuildContext context, double inset, double right) {
    final rules = LiveSmartChannels.rules.value;
    final activeRule = _cricketOnly ? _cricketRule : (_smartRuleId == null ? null : rules.where((r) => r.id == _smartRuleId).firstOrNull);
    // Search matches the name, short name, category and every keyword ("bein", "f1", "sky news").
    final q = _search.text.trim().toLowerCase();
    bool hit(HardcodedChannel c) {
      if (activeRule != null && !LiveSmartChannels.matchesFeatured(activeRule, c)) return false;
      return q.isEmpty ||
          c.name.toLowerCase().contains(q) ||
          c.short.toLowerCase().contains(q) ||
          c.category.toLowerCase().contains(q) ||
          c.keywords.any((k) => k.toLowerCase().contains(q));
    }

    final smartItems = activeRule == null
        ? const <LiveItem>[]
        : LiveSmartChannels.matchingItems(activeRule, playlists: iptv.m3uPlaylists, favorites: LiveFavorites.saved.value);
    final byCategory = <String, List<HardcodedChannel>>{};
    for (final c in liveChannels) {
      if (hit(c)) byCategory.putIfAbsent(c.category, () => []).add(c);
    }
    final kinds = {for (final c in liveChannels) c.category}.toList();
    // (a search, or a group of your own, looks through all of them)
    final kind = q.isEmpty && activeRule == null && kinds.contains(_kind) ? _kind : null;
    if (kind != null) byCategory.removeWhere((k, _) => k != kind);
    final phone = Layout.isPhone(context);
    final tileW = phone ? 230.0 : (MediaQuery.sizeOf(context).width * .2).clamp(250.0, 380.0);
    return [
      SliverPadding(
        padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 12),
        sliver: SliverToBoxAdapter(
          child: Row(
            children: [
              Flexible(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: VyseSearchField(key: _searchFieldKey, controller: _search, hint: tr('Search channels')),
                ),
              ),
              const SizedBox(width: 10),
              FilterChipPill(
                label: tr('Cricket'),
                selected: _cricketOnly,
                onTap: () => setState(() {
                  _cricketOnly = !_cricketOnly;
                  if (_cricketOnly) _smartRuleId = null;
                }),
              ),
            ],
          ),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.only(bottom: 12),
        sliver: SliverToBoxAdapter(
          child: QuickPicks(
            padding: EdgeInsetsDirectional.only(start: inset, end: right),
            options: ['All channels', ...kinds],
            isOn: (o) => o == (kind ?? 'All channels'),
            onPick: (o) => setState(() => _kind = o == 'All channels' ? null : o),
          ),
        ),
      ),
      SliverPadding(
        padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 18),
        sliver: SliverToBoxAdapter(
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ToolButton(icon: Icons.auto_awesome_rounded, label: tr('New smart group'), onTap: () => _addSmartKeyword(context)),
              for (final r in rules)
                FilterChipPill(
                  label: r.label,
                  selected: !_cricketOnly && activeRule?.id == r.id,
                  onTap: () => setState(() {
                    _cricketOnly = false;
                    _smartRuleId = _smartRuleId == r.id ? null : r.id;
                  }),
                ),
              if (activeRule != null && !_cricketOnly)
                TextButton(
                  onPressed: () {
                    LiveSmartChannels.removeRule(activeRule.id);
                    setState(() => _smartRuleId = null);
                  },
                  child: Text(tr('Remove group')),
                ),
            ],
          ),
        ),
      ),
      if (smartItems.isNotEmpty) ...[
        SliverToBoxAdapter(child: ShelfHeader(title: tr('{label} · Playlists & Favorites', {'label': activeRule!.label}))),
        SliverPadding(
          padding: EdgeInsetsDirectional.fromSTEB(inset, 4, right, 18),
          sliver: SliverList.builder(
            itemCount: smartItems.length,
            itemBuilder: (context, i) => ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.live_tv_rounded, size: 20),
              title: ownText(smartItems[i].title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: smartItems[i].subtitle == null ? null : ownText(smartItems[i].subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () => openLivePlayer(context, smartItems, i),
            ),
          ),
        ),
      ],
      if (byCategory.isEmpty && smartItems.isEmpty)
        SliverToBoxAdapter(
          child: EmptyState(icon: Icons.search_off_rounded, title: tr('No channels match "{q}"', {'q': q}), body: tr('Try a shorter name, like "sky" or "espn".')),
        ),
      if (iptv.verified.isEmpty)
        SliverPadding(
          padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 20),
          sliver: SliverToBoxAdapter(
            child: StatusLine(
              busy: false,
              text: tr('Channels are found by searching your IPTV portals. Add or find portals in the Portals tab first.'),
              onStop: null,
            ),
          ),
        ),
      for (final e in byCategory.entries) ...[
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: ShelfHeader(title: tr(e.key)),
          ),
        ),
        SliverPadding(
          padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 26),
          sliver: SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: tileW,
              mainAxisSpacing: 14,
              crossAxisSpacing: 10,
              childAspectRatio: 16 / 9,
            ),
            itemCount: e.value.length,
            itemBuilder: (context, i) => FadeSlideIn(
              delay: Duration(milliseconds: 25 * (i % 12)),
              offset: 8,
              child: ChannelTile(
                channel: e.value[i],
                onTap: () => Navigator.of(context).push(ShellRoute(child: LiveChannelPage(channel: e.value[i]))),
              ),
            ),
          ),
        ),
      ],
    ];
  }

  // ───────── Portals ─────────

  List<Widget> _portals(BuildContext context, double inset, double right) {
    final pq = _portalSearch.text.trim().toLowerCase();
    final portals = <String, VerifiedPortal>{
      for (final p in [...iptv.verified, ...iptv.manualVerified]) p.key: p,
    }.values.where((p) {
      if (pq.isEmpty) return true;
      final label = portalLabel(p).toLowerCase();
      return label.contains(pq) || p.portal.url.toLowerCase().contains(pq) || p.portal.username.toLowerCase().contains(pq);
    }).toList()
      ..sort((a, b) => (iptv.isFavoritePortal(b.key) ? 1 : 0) - (iptv.isFavoritePortal(a.key) ? 1 : 0));
    final busy = iptv.isScraping || iptv.isLoading || iptv.isImporting;
    final edit = iptv.editMode;

    return [
      SliverPadding(
        padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 12),
        sliver: SliverToBoxAdapter(
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: VyseSearchField(key: _portalSearchFieldKey, controller: _portalSearch, hint: tr('Search portals')),
            ),
          ),
        ),
      ),
      SliverPadding(
        padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 14),
        sliver: SliverToBoxAdapter(
          child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            ToolButton(icon: Icons.add_rounded, label: tr('Add portal'), onTap: iptv.isAdding ? null : () => _addPortal(context)),
            _SourcePicker(),
            ToolButton(icon: Icons.travel_explore_rounded, label: tr('Find portals'), onTap: busy ? null : iptv.scrape),
            ToolButton(icon: Icons.verified_rounded, label: tr('Re-verify'), onTap: busy || portals.isEmpty ? null : iptv.runVerification),
            ToolButton(icon: Icons.file_upload_outlined, label: tr('Import JSON'), onTap: iptv.isImporting ? null : () => _import(context)),
            if (portals.isNotEmpty) ToolButton(icon: edit ? Icons.check_rounded : Icons.edit_rounded, label: edit ? tr('Done') : tr('Edit'), onTap: iptv.toggleEditMode),
          ]),
        ),
      ),
      if (edit)
        SliverPadding(
          padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 14),
          sliver: SliverToBoxAdapter(
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              ToolButton(icon: Icons.select_all_rounded, label: tr('Select all'), onTap: iptv.selectAllPortals),
              ToolButton(icon: Icons.deselect_rounded, label: tr('Select none'), onTap: iptv.deselectAllPortals),
              ToolButton(
                icon: Icons.delete_outline_rounded,
                label: trn(iptv.selected.length, 'Delete {n}', 'Delete {n}'),
                danger: true,
                onTap: iptv.selected.isEmpty ? null : () => iptv.deletePortalsByKeys({...iptv.selected}),
              ),
            ]),
          ),
        ),
      if (busy || iptv.statusText.isNotEmpty)
        SliverPadding(
          padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 14),
          sliver: SliverToBoxAdapter(child: StatusLine(text: iptv.statusText.isEmpty ? tr('Working…') : iptv.statusText, busy: busy)),
        ),
      if (iptv.addError != null)
        SliverPadding(
          padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 14),
          sliver: SliverToBoxAdapter(child: StatusLine(text: iptv.addError!, busy: false)),
        ),
      if (portals.isEmpty && !busy)
        SliverToBoxAdapter(
          child: EmptyState(
            icon: Icons.dns_outlined,
            title: tr('No portals yet'),
            body: tr('Add one with its URL and login, import a JSON list, or let VyseTV find some.'),
          ),
        )
      else
        SliverPadding(
          padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 0),
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 420,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              mainAxisExtent: 88,
            ),
            itemCount: portals.length,
            itemBuilder: (context, i) => FadeSlideIn(
              delay: Duration(milliseconds: 20 * (i % 14)),
              offset: 6,
              child: _PortalCard(portal: portals[i]),
            ),
          ),
        ),
      if (iptv.canGetMore)
        SliverPadding(
          padding: EdgeInsetsDirectional.fromSTEB(inset, 16, right, 0),
          sliver: SliverToBoxAdapter(
            child: Center(child: ToolButton(icon: Icons.expand_more_rounded, label: tr('Find more'), onTap: busy ? null : iptv.getMore)),
          ),
        ),
    ];
  }

  Future<void> _addPortal(BuildContext context) async {
    final v = await showFieldsDialog(
      context,
      title: tr('Add a portal'),
      message: tr('Xtream Codes login from your provider.'),
      confirm: tr('Add'),
      fields: [
        (tr('Server URL'), 'http://example.com:8080', multiline: false, obscure: false),
        (tr('Username'), 'username', multiline: false, obscure: false),
        (tr('Password'), 'password', multiline: false, obscure: true),
      ],
    );
    if (v == null || v[0].isEmpty) return;
    final ok = await iptv.addManual(url: v[0], username: v[1], password: v[2]);
    if (context.mounted) {
      showToast(context, ownText(ok ? tr('Portal added') : (iptv.addError ?? tr("Couldn't verify that portal"))),
          icon: ok ? Icons.check_circle_rounded : Icons.error_outline_rounded);
    }
  }

  Future<void> _import(BuildContext context) async {
    final v = await showFieldsDialog(
      context,
      title: tr('Import portals'),
      message: tr('Paste a JSON export of portals.'),
      confirm: tr('Import'),
      fields: [('JSON', '[{"url": …, "username": …, "password": …}]', multiline: true, obscure: false)],
    );
    if (v == null || v[0].isEmpty) return;
    final r = await iptv.importFromJsonString(v[0]);
    if (context.mounted) {
      showToast(
        context,
        ownText(r.error ?? tr('Added {added}, skipped {skipped}, failed {failed}', {'added': r.added, 'skipped': r.skipped, 'failed': r.failed})),
        icon: r.error == null ? Icons.check_circle_rounded : Icons.error_outline_rounded,
      );
    }
  }

  // ───────── Playlists ─────────

  List<Widget> _playlists(BuildContext context, double inset, double right) {
    final lists = iptv.m3uPlaylists;
    final mq = _m3uSearch.text.trim().toLowerCase();
    final matched = <LiveItem>[
      if (mq.isNotEmpty)
        for (final pl in lists)
          for (final ch in pl.channels)
            if (ch.name.toLowerCase().contains(mq) || ch.group.toLowerCase().contains(mq))
              LiveItem.m3u(ch, playlist: pl.name),
    ];
    return [
      SliverPadding(
        padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 14),
        sliver: SliverToBoxAdapter(
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            ToolButton(icon: Icons.link_rounded, label: tr('Add from URL'), onTap: iptv.isM3uLoading ? null : () => _addM3u(context, url: true)),
            ToolButton(icon: Icons.content_paste_rounded, label: tr('Paste M3U'), onTap: iptv.isM3uLoading ? null : () => _addM3u(context, url: false)),
            if (lists.isNotEmpty)
              ToolButton(icon: Icons.delete_sweep_outlined, label: tr('Delete all'), danger: true, onTap: () => _confirmDeleteAll(context)),
          ]),
        ),
      ),
      if (lists.isNotEmpty)
        SliverPadding(
          padding: EdgeInsets.fromLTRB(inset, 0, right, 16),
          sliver: SliverToBoxAdapter(
            child: Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: VyseSearchField(key: _m3uSearchFieldKey, controller: _m3uSearch, hint: tr('Search channels across all M3U playlists')),
              ),
            ),
          ),
        ),
      if (iptv.isM3uLoading)
        SliverPadding(
          padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 14),
          sliver: SliverToBoxAdapter(child: StatusLine(text: tr('Loading playlist…'))),
        ),
      if (mq.isNotEmpty)
        if (matched.isEmpty)
          SliverToBoxAdapter(child: EmptyState(icon: Icons.search_off_rounded, title: tr('No matching IPTV channels'), body: tr('Try another channel or group name.')))
        else
          SliverPadding(
            padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 16),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 260,
                mainAxisSpacing: 12,
                crossAxisSpacing: 10,
                childAspectRatio: 1.5,
              ),
              itemCount: matched.length > 200 ? 200 : matched.length,
              itemBuilder: (context, i) => StreamCard(
                name: matched[i].title,
                image: matched[i].logo ?? '',
                onTap: () => openLivePlayer(context, matched, i),
              ),
            ),
          )
      else if (lists.isEmpty && !iptv.isM3uLoading)
        SliverToBoxAdapter(
          child: EmptyState(
            icon: Icons.playlist_add_rounded,
            title: tr('No playlists'),
            body: tr('Add an M3U / M3U8 playlist by URL, or paste its contents.'),
          ),
        )
      else
        SliverPadding(
          padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 0),
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 420,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              mainAxisExtent: 88,
            ),
            itemCount: lists.length,
            itemBuilder: (context, i) => _PlaylistCard(playlist: lists[i]),
          ),
        ),
    ];
  }

  Future<void> _addM3u(BuildContext context, {required bool url}) async {
    final v = await showFieldsDialog(
      context,
      title: url ? tr('Add playlist') : tr('Paste playlist'),
      confirm: tr('Add'),
      fields: [
        (tr('Name'), tr('My channels'), multiline: false, obscure: false),
        url
            ? (tr('Playlist URL'), 'https://…/playlist.m3u', multiline: false, obscure: false)
            : ('M3U contents', '#EXTM3U …', multiline: true, obscure: false),
      ],
    );
    if (v == null || v[1].isEmpty) return;
    final name = v[0].isEmpty ? tr('Playlist') : v[0];
    try {
      url ? await iptv.addM3uFromUrl(name, v[1]) : await iptv.addM3uFromContent(name, v[1]);
      if (context.mounted) {
        showToast(context, Text(tr('Added "{name}"', {'name': name}), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.playlist_add_check_rounded);
      }
    } catch (e) {
      if (context.mounted) {
        showToast(context, Text(tr("Couldn't add playlist: {e}", {'e': e}), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
      }
    }
  }

  Future<void> _confirmDeleteAll(BuildContext context) async {
    final ok = await showVyseDialog<bool>(
      context: context,
      builder: (ctx) => VyseAlertDialog(
        backgroundColor: VyseColors.surfaceHi,
        title: Text(tr('Delete all playlists?')),
        content: Text(tr('This removes every saved M3U playlist from this device.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel'))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Delete'), style: const TextStyle(color: Color(0xFFFF7A7C)))),
        ],
      ),
    );
    if (ok == true) await iptv.deleteAllM3uPlaylists();
  }
}

class _SourcePicker extends StatelessWidget {
  @override
  Widget build(BuildContext context) => VyseMenuButton<CatalogSource>(
        tooltip: tr('Where to look for portals'),
        color: VyseColors.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        onSelected: iptv.setScrapeSource,
        itemBuilder: (_) => [
          for (final s in CatalogSource.values)
            PopupMenuItem(
              value: s,
              height: 38,
              child: ownText(_label(s.name), style: TextStyle(color: s == iptv.scrapeSource ? VyseColors.accent : VyseColors.text)),
            ),
        ],
        // the tool button is the menu button's face: taps and focus are the menu button's
        child: IgnorePointer(child: ExcludeFocus(child: ToolButton(icon: Icons.tune_rounded, label: tr('Source: {label}', {'label': _label(iptv.scrapeSource.name)}), onTap: () {}))),
      );

  /// camelCase enum name → "Camel case".
  static String _label(String n) {
    final s = n.replaceAllMapped(RegExp('([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}');
    return s.isEmpty ? s : s[0].toUpperCase() + s.substring(1).toLowerCase();
  }
}

class _PortalCard extends StatelessWidget {
  const _PortalCard({required this.portal});
  final VerifiedPortal portal;

  Future<void> _rename(BuildContext context) async {
    final v = await showFieldsDialog(
      context,
      title: tr('Rename portal'),
      message: tr('A name of your own for this portal, on this device. Leave it empty to go back to its own.'),
      confirm: tr('Save'),
      fields: [(tr('Name'), portalLabel(portal), multiline: false, obscure: false)],
    );
    if (v != null) PortalNames.set(portal.key, v[0]);
  }

  @override
  Widget build(BuildContext context) {
    final fav = iptv.isFavoritePortal(portal.key);
    final edit = iptv.editMode;
    final selected = iptv.selected.contains(portal.key);
    return InfoTile(
      title: portalLabel(portal),
      selected: selected,
      lines: [
        portal.portal.url,
        [
          if (portal.expiry.isNotEmpty) tr('Expires {expiry}', {'expiry': portal.expiry}),
          if (portal.maxConnections.isNotEmpty) tr('{activeConnections}/{maxConnections} connections', {'activeConnections': portal.activeConnections, 'maxConnections': portal.maxConnections}),
        ].join('  ·  '),
      ],
      onTap: () => edit ? iptv.toggleSelect(portal.key) : Navigator.of(context).push(ShellRoute(child: PortalBrowserPage(portal: portal))),
      trailing: edit
          ? Padding(
              padding: const EdgeInsets.all(10),
              child: Icon(selected ? Icons.check_circle_rounded : Icons.circle_outlined, size: 20, color: selected ? Colors.white : VyseColors.textFaint),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // a name of your own for it (its own is often just the account's user name)
                IconButton(
                  tooltip: tr('Rename'),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _rename(context),
                  icon: Icon(Icons.edit_outlined, size: 18, color: VyseColors.textFaint),
                ),
                // the login in one line, to paste into another app or send to someone
                IconButton(
                  tooltip: tr('Copy login (url:username:password)'),
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    final p = portal.portal;
                    final String url = p.url, username = p.username, password = p.password;
                    Clipboard.setData(ClipboardData(text: '$url:$username:$password'));
                    showToast(
                      context,
                      Text(tr('Portal login copied'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      icon: Icons.copy_rounded,
                    );
                  },
                  icon: Icon(Icons.copy_rounded, size: 18, color: VyseColors.textFaint),
                ),
                IconButton(
                  tooltip: fav ? tr('Unfavorite') : tr('Favorite'),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => iptv.toggleFavoritePortal(portal.key),
                  icon: Icon(fav ? Icons.star_rounded : Icons.star_border_rounded, size: 20, color: fav ? VyseColors.star : VyseColors.textFaint),
                ),
              ],
            ),
    );
  }
}

/// One favorite channel: OK plays it, folder changes its category, star removes it.
class _FavoriteRow extends StatelessWidget {
  const _FavoriteRow({required this.channel, required this.onTap, this.onEditGroup});
  final FavoriteChannel channel;
  final VoidCallback onTap;
  final VoidCallback? onEditGroup;

  @override
  Widget build(BuildContext context) => Pressable(
      onTap: onTap,
      focusRadius: Look.panel - 4,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 6, 10),
        decoration: Look.box(borderRadius: BorderRadius.circular(Look.panel - 4), color: Look.fillFor(hovered)),
        child: Row(children: [
          Container(
            width: 88,
            height: 58,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: VyseColors.surfaceHi, borderRadius: BorderRadius.circular(14)),
            child: NetImage(url: channel.logo, fit: BoxFit.contain, fallback: Icons.live_tv_rounded, decodeWidth: NetImage.decodeWidthFor(context, 76)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              ownText(displayChannelName(channel.title), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15.5, letterSpacing: -.2, fontWeight: FontWeight.w700)),
              if ((channel.from != null && channel.from!.isNotEmpty) || channel.group != 'General') ...[
                const SizedBox(height: 2),
                ownText(
                  [if (channel.group != 'General') tr(channel.group), if (channel.from != null && channel.from!.isNotEmpty) channel.from!].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: VyseColors.textDim),
                ),
              ],
            ]),
          ),
          if (onEditGroup != null)
            IconButton(
              tooltip: tr('Category ({group})', {'group': tr(channel.group)}),
              onPressed: onEditGroup,
              icon: Icon(Icons.folder_outlined, color: VyseColors.textDim, size: 20),
            ),
          IconButton(
            tooltip: tr('Remove from favorites'),
            onPressed: () => LiveFavorites.toggleChannel(channel),
            icon: const Icon(Icons.star_rounded, color: VyseColors.star),
          ),
          Icon(Icons.play_circle_outline_rounded, color: hovered ? VyseColors.accent : VyseColors.textFaint),
          const SizedBox(width: 8),
        ]),
      ),
  );
}

class _GroupChip extends StatelessWidget {
  const _GroupChip({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
      decoration: Look.box(
        borderRadius: BorderRadius.circular(24),
        color: selected ? VyseColors.accent : VyseColors.ink.withValues(alpha: hovered ? .12 : .06),
      ),
      child: ownText(
        label,
        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: selected ? Colors.black : VyseColors.text),
      ),
    ),
  );
}

class _PlaylistCard extends StatelessWidget {
  const _PlaylistCard({required this.playlist});
  final M3uPlaylist playlist;

  @override
  Widget build(BuildContext context) => InfoTile(
        title: playlist.name,
        lines: [playlist.sourceUrl ?? tr('Pasted playlist'), trn(playlist.channels.length, '{n} channels', '{n} channels', {'n': fmtThousands(playlist.channels.length)})],
        onTap: () => Navigator.of(context).push(ShellRoute(child: M3uPlaylistPage(playlist: playlist))),
        trailing: IconButton(
          tooltip: tr('Delete'),
          onPressed: () => iptv.deleteM3uPlaylist(playlist.id),
          icon: Icon(Icons.delete_outline_rounded, size: 19, color: VyseColors.textFaint),
        ),
      );
}
