import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/live_tv/iptv_playback.dart';
import '../../data/live_tv/live_tv.dart';
import '../../data/live_tv/portal_names.dart';
import '../../data/live_tv/match_finder.dart';
import '../../data/live_tv/sports_schedule.dart';
import '../../models/iptv/iptv_models.dart';
import '../../models/iptv/m3u_models.dart';
import '../../services/iptv/hardcoded_channels.dart';
import '../../services/iptv/m3u_parser.dart';
import '../../widgets/common.dart';
import 'live_tv_widgets.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import 'match_widgets.dart';
import 'iptv_video.dart';
import 'live_tv_player_page.dart';
import '../../widgets/ambient.dart';
import '../../core/look.dart';

/// Shared scaffold: glow, header, a toolbar row, then the page's slivers.
class _LivePage extends StatelessWidget {
  const _LivePage({required this.scroll, required this.title, required this.subtitle, required this.slivers});
  final ScrollController scroll;
  final String title;
  final String subtitle;
  final List<Widget> slivers;

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 30);
    return ColoredBox(
      color: Ambient.base(context),
      child: Stack(children: [
        const PositionedDirectional(top: -220, end: -160, child: PageGlow()),
        PageScrollbar(
          controller: scroll,
          child: CustomScrollView(controller: scroll, slivers: [
            SliverPadding(
              padding: EdgeInsetsDirectional.fromSTEB(Layout.inset(context), top, pageRight(context), 18),
              sliver: SliverToBoxAdapter(child: SectionHeader(title: title, subtitle: subtitle)),
            ),
            ...slivers,
            SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
          ]),
        ),
      ]),
    );
  }
}

SliverPadding _pad(BuildContext context, Widget child, {double bottom = 14}) => SliverPadding(
      padding: EdgeInsetsDirectional.fromSTEB(Layout.inset(context), 0, pageRight(context), bottom),
      sliver: SliverToBoxAdapter(child: child),
    );

double _tileW(BuildContext context) => Layout.isPhone(context) ? 120.0 : 160.0;

/// Tiny search box for filtering a grid in place.
class _Filter extends StatelessWidget {
  const _Filter({super.key, required this.controller, required this.hint});
  final TextEditingController controller;
  final String hint;

  @override
  Widget build(BuildContext context) => Align(
        alignment: AlignmentDirectional.centerStart,
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: VyseSearchField(controller: controller, hint: hint)),
      );
}

// ───────────────────────── Featured channel: search portals for it ─────────────────────────

class LiveChannelPage extends StatefulWidget {
  const LiveChannelPage({super.key, required this.channel, this.match});
  final HardcodedChannel channel;

  /// Opened from a fixture: check each feed's TV guide and point at the one showing it.
  final Match? match;

  @override
  State<LiveChannelPage> createState() => _LiveChannelPageState();
}

class _LiveChannelPageState extends State<LiveChannelPage> {
  final _scroll = ScrollController();
  String? _num;
  String? _lang;
  String? _quality;
  late final MatchFinder? _finder = widget.match == null ? null : MatchFinder(widget.match!, widget.channel);

  /// How fast each copy of the channel is: the fastest plays first.
  final _speed = SpeedCheck();

  void _feed() {
    if (iptv.activeHardcoded?.id == ch.id) _finder?.update(iptv.channelResults);
  }

  bool _matches(HitTags t) =>
      (_num == null || t.number == _num) && (_lang == null || t.lang == _lang) && (_quality == null || t.quality == _quality);

  /// One chip row per tag that actually varies across the results (e.g. beIN 1 / 2 / 3, AR / FR / EN).
  List<Widget> _filters(BuildContext context, Iterable<HitTags> tags) {
    List<String> values(String? Function(HitTags) f) {
      final v = {for (final t in tags) ?f(t)}.toList();
      v.sort((a, b) {
        final x = int.tryParse(a), y = int.tryParse(b);
        return x != null && y != null ? x.compareTo(y) : a.compareTo(b);
      });
      return v;
    }

    Widget row(String label, List<String> vals, String? sel, ValueChanged<String?> pick) => Row(children: [
          SizedBox(
            width: 84,
            child: ownText(label.toUpperCase(),
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: tracking(1), color: VyseColors.textFaint)),
          ),
          Expanded(
            child: SizedBox(
              height: 34,
              child: ListView(scrollDirection: Axis.horizontal, children: [
                FilterChipPill(label: tr('All'), selected: sel == null, onTap: () => pick(null)),
                for (final v in vals)
                  Padding(padding: const EdgeInsetsDirectional.only(start: 4), child: FilterChipPill(label: v, selected: sel == v, onTap: () => pick(v))),
              ]),
            ),
          ),
        ]);

    final nums = values((t) => t.number), langs = values((t) => t.lang), qs = values((t) => t.quality);
    return [
      if (nums.length > 1) _pad(context, row(tr('Channel'), nums, _num, (v) => setState(() => _num = v)), bottom: 6),
      if (langs.length > 1) _pad(context, row(tr('Language'), langs, _lang, (v) => setState(() => _lang = v)), bottom: 6),
      if (qs.length > 1) _pad(context, row(tr('Quality'), qs, _quality, (v) => setState(() => _quality = v)), bottom: 6),
      if (nums.length > 1 || langs.length > 1 || qs.length > 1) const SliverToBoxAdapter(child: SizedBox(height: 12)),
    ];
  }

  HardcodedChannel get ch => widget.channel;

  @override
  void initState() {
    super.initState();
    iptv.openHardcodedChannel(ch);
    if (_finder != null) iptv.addListener(_feed);
  }

  @override
  void dispose() {
    if (iptv.channelIsRunning) iptv.stopChannelSearch();
    iptv.removeListener(_feed);
    _finder?.dispose();
    _speed.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([iptv, ?_finder, _speed]),
        builder: (context, _) {
          final all = iptv.activeHardcoded?.id == ch.id ? iptv.channelResults : const <ChannelHit>[];
          final tags = {for (final h in all) h: HitTags.of(h.stream.name)};
          final f = _finder;
          // Feeds showing the match go first, so Watch plays the right one.
          final shown = [for (final h in all) if (_matches(tags[h]!)) h]
            ..sort((a, b) => (f?.entryFor(b) != null ? 1 : 0) - (f?.entryFor(a) != null ? 1 : 0));
          // the fastest copies first, so Watch plays one that won't buffer (feeds showing the match
          // keep their place ahead of the rest)
          _speed.measure([for (final h in shown) h.streamUrl]);
          final showing = [for (final h in shown) if (f?.entryFor(h) != null) h];
          final hits = [
            ..._speed.sorted(showing, (h) => h.streamUrl),
            ..._speed.sorted([for (final h in shown) if (f?.entryFor(h) == null) h], (h) => h.streamUrl),
          ];
          final running = iptv.channelIsRunning;
          final items = [for (final h in hits) LiveItem.hit(h, channelName: ch.name)];
          return _LivePage(
            scroll: _scroll,
            title: ch.name,
            subtitle: '${tr(ch.category)}  ·  ${hits.isEmpty ? tr('Search your portals for this channel') : trn(all.length, '{n} sources found', '{n} sources found')}',
            slivers: [
              _pad(
                context,
                Wrap(spacing: 8, runSpacing: 8, children: [
                  if (hits.isNotEmpty)
                    PillButton(primary: true, icon: Icons.play_arrow_rounded, label: tr('Watch'), onTap: () => _play(items, 0)),
                  ToolButton(icon: Icons.search_rounded, label: tr('Search portals'), onTap: running ? null : () => iptv.runChannelScan(ch)),
                  ToolButton(
                    icon: Icons.travel_explore_rounded,
                    label: tr('Search deeper'),
                    onTap: running ? null : () => iptv.runChannelScan(ch, scrapeMore: true),
                  ),
                  if (hits.isNotEmpty)
                    ToolButton(icon: Icons.clear_all_rounded, label: tr('Clear'), danger: true, onTap: () => iptv.removeAllChannelHits(ch.id)),
                ]),
                bottom: 16,
              ),
              if (f != null) _pad(context, _MatchGuide(finder: f, sources: all.length, onPick: _pickGroup), bottom: 18),
              ..._filters(context, tags.values),
              if (running || iptv.channelStatus.isNotEmpty)
                _pad(context, StatusLine(text: iptv.channelStatus.isEmpty ? tr('Searching…') : iptv.channelStatus, busy: running, onStop: running ? iptv.stopChannelSearch : null)),
              if (hits.isEmpty && !running)
                SliverToBoxAdapter(
                  child: EmptyState(
                    icon: Icons.live_tv_rounded,
                    title: all.isEmpty ? tr('No sources yet') : tr('Nothing matches these filters'),
                    body: iptv.verified.isEmpty ? tr('Add a portal in the Portals tab, then search again.') : tr('Search your portals to find a stream for {name}.', {'name': ch.name}),
                  ),
                )
              else
                SliverPadding(
                  padding: EdgeInsetsDirectional.fromSTEB(Layout.inset(context), 0, pageRight(context), 0),
                  sliver: SliverList.builder(
                    itemCount: hits.length,
                    itemBuilder: (context, i) => FadeSlideIn(
                      delay: Duration(milliseconds: 20 * (i % 14)),
                      offset: 6,
                      child: _HitRow(
                        channelId: ch.id,
                        hit: hits[i],
                        guide: f?.entryFor(hits[i]),
                        speed: _speed.resultFor(hits[i].streamUrl),
                        onTap: () => _play(items, i),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      );

  /// Plays [items] from [i], with no copy being timed meanwhile: a portal account takes one
  /// connection, and a test still open on it would be refused the player ("Max clients").
  Future<void> _play(List<LiveItem> items, int i) async {
    _speed.stop();
    await openLivePlayer(context, items, i);
    _speed.resume();
    if (mounted) setState(() {});
  }

  void _pickGroup(String key) {
    final [n, lang] = key.split('|');
    setState(() {
      _num = n.isEmpty ? null : n;
      _lang = lang.isEmpty ? null : lang;
    });
  }
}

/// "On beIN Sports 2 · AR" panel above the sources, filled in as the TV guides come back.
class _MatchGuide extends StatelessWidget {
  const _MatchGuide({required this.finder, required this.sources, required this.onPick});
  final MatchFinder finder;
  final int sources;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final m = finder.match;
    final found = finder.hits;
    final busy = finder.busy || (sources == 0 && iptv.channelIsRunning);
    final String status;
    if (found.isNotEmpty) {
      status = tr('Showing this match');
    } else if (busy) {
      status = finder.total == 0 ? tr('Finding feeds…') : tr('Reading TV guides  {checked}/{total}', {'checked': finder.checked, 'total': finder.total});
    } else if (sources == 0) {
      status = tr('Search your portals to find feeds for this match');
    } else {
      status = tr("Couldn't spot it in the TV guides. It's usually on one of the feeds below.");
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(color: VyseColors.bg, borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          if (m.leagueLogo != null) ...[TeamBadge(url: m.leagueLogo, size: 18), const SizedBox(width: 8)],
          Expanded(
            child: ownText(m.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
          ),
          if (m.state == MatchState.live)
            LivePill(tr(m.status))
          else
            Text(hhmm(m.start), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: VyseColors.textDim)),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          if (busy && found.isEmpty) ...[
            SizedBox.square(dimension: 12, child: CircularProgressIndicator(strokeWidth: 1.6, color: VyseColors.textDim)),
            const SizedBox(width: 8),
          ] else if (found.isNotEmpty) ...[
            Icon(Icons.check_circle_rounded, size: 14, color: VyseColors.accent),
            const SizedBox(width: 6),
          ],
          Expanded(child: ownText(status, style: TextStyle(fontSize: 12, color: VyseColors.textDim))),
        ]),
        if (found.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final (key, label, entry) in found)
              Tooltip(
                message: '${entry.title}  ·  ${hhmm(entry.start)}–${hhmm(entry.stop)}',
                child: FilterChipPill(label: label, icon: Icons.live_tv_rounded, selected: true, onTap: () => onPick(key)),
              ),
          ]),
        ],
      ]),
    );
  }
}

class _HitRow extends StatelessWidget {
  const _HitRow({required this.channelId, required this.hit, required this.onTap, this.guide, this.speed});
  final String channelId;
  final ChannelHit hit;
  final EpgEntry? guide;

  /// How fast it is, once measured.
  final SpeedResult? speed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fav = iptv.isFavoriteHit(channelId, hit);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Pressable(
        onTap: onTap,
        builder: (context, hovered, _) => AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 6, 10),
          decoration: Look.box(
            borderRadius: BorderRadius.circular(16),
            color: VyseColors.ink.withValues(alpha: hovered ? .06 : 0),
          ),
          child: Row(children: [
            Container(
              width: 56,
              height: 38,
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(color: VyseColors.surfaceHi, borderRadius: BorderRadius.circular(11)),
              // (decoded as small as it is shown: a channel's page lists a logo for every source
              // found, and a provider's logo can be thousands of pixels wide)
              child: NetImage(url: hit.stream.icon, fit: BoxFit.contain, fallback: Icons.live_tv_rounded, decodeWidth: NetImage.decodeWidthFor(context, 48)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                ownText(displayChannelName(hit.stream.name), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                ownText(
                  [portalLabel(hit.portal), if (speed case final s?) '${switch (s.speed) { StreamSpeed.fast => tr('Fast'), StreamSpeed.ok => tr('OK'), StreamSpeed.slow => tr('Slow'), StreamSpeed.dead => tr('Not answering') }}${s.speed == StreamSpeed.dead ? '' : ' · ${s.label}'}'].join('  ·  '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: switch (speed?.speed) { StreamSpeed.slow || StreamSpeed.dead => VyseColors.textFaint, _ => VyseColors.textDim },
                  ),
                ),
                if (guide != null) ...[
                  const SizedBox(height: 3),
                  Text(tr('Showing  {title}  ·  {hhmm}', {'title': guide!.title, 'hhmm': hhmm(guide!.start)}),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: VyseColors.accent)),
                ],
              ]),
            ),
            IconButton(
              tooltip: fav ? tr('Unfavorite source') : tr('Favorite source'),
              onPressed: () => iptv.toggleFavoriteHit(hit),
              icon: Icon(fav ? Icons.star_rounded : Icons.star_border_rounded, color: fav ? VyseColors.star : VyseColors.textFaint),
            ),
            Icon(Icons.play_circle_outline_rounded, color: hovered ? VyseColors.accent : VyseColors.textFaint),
            const SizedBox(width: 8),
          ]),
        ),
      ),
    );
  }
}

// The portal browser lives in portal_browser_page.dart.

// ───────────────────────── Series episodes ─────────────────────────

class SeriesPage extends StatefulWidget {
  const SeriesPage({super.key, required this.portal, required this.series});
  final VerifiedPortal portal;
  final IptvStream series;

  @override
  State<SeriesPage> createState() => _SeriesPageState();
}

class _SeriesPageState extends State<SeriesPage> {
  final _scroll = ScrollController();
  late Future<List<IptvEpisode>> _future = fetchSeriesEpisodes(widget.portal, widget.series);
  int? _season;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<IptvEpisode>>(
        future: _future,
        builder: (context, snap) {
          final all = snap.data ?? const <IptvEpisode>[];
          final seasons = {for (final e in all) e.season}.toList()..sort();
          final season = _season ?? seasons.firstOrNull;
          final eps = all.where((e) => e.season == season).toList();
          // An episode opens in the film player (audio and subtitle menus, the episode list,
          // Next), which is handed every episode of the series, not just this season's.
          void play(IptvEpisode e) => openIptvVideo(
            context,
            IptvPlayback.series(
              show: displayChannelName(widget.series.name),
              all: [for (final x in all) iptvEpisode(widget.portal, widget.series, x)],
              start: iptvEpisode(widget.portal, widget.series, e),
              portal: portalLabel(widget.portal),
              poster: widget.series.icon,
            ),
          );
          return _LivePage(
            scroll: _scroll,
            title: displayChannelName(widget.series.name),
            subtitle: all.isEmpty ? widget.portal.name : '${trn(seasons.length, '{n} seasons', '{n} seasons')}  ·  ${trn(all.length, '{n} episodes', '{n} episodes')}',
            slivers: [
              if (seasons.length > 1)
                _pad(
                  context,
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final s in seasons) FilterChipPill(label: tr('Season {s}', {'s': s}), selected: s == season, onTap: () => setState(() => _season = s)),
                  ]),
                ),
              if (snap.hasError)
                SliverToBoxAdapter(
                  child: EmptyState(
                    icon: Icons.wifi_off_rounded,
                    title: tr("Couldn't load episodes"),
                    body: tr('The portal didn\'t answer. Try again.'),
                    action: (tr('Retry'), () => setState(() { _future = fetchSeriesEpisodes(widget.portal, widget.series); })),
                  ),
                )
              else if (!snap.hasData)
                _pad(context, Shimmer(child: Column(children: [for (var i = 0; i < 6; i++) const Padding(padding: EdgeInsets.only(bottom: 8), child: SkeletonBox(width: double.infinity, height: 84))])))
              else if (eps.isEmpty)
                SliverToBoxAdapter(child: EmptyState(icon: Icons.video_library_outlined, title: tr('No episodes'), body: tr('This series has no episodes on this portal.')))
              else
                SliverPadding(
                  padding: EdgeInsetsDirectional.fromSTEB(Layout.inset(context), 0, pageRight(context), 0),
                  sliver: SliverList.builder(
                    itemCount: eps.length,
                    itemBuilder: (context, i) => _EpisodeRow(episode: eps[i], fallbackImage: widget.series.icon, onTap: () => play(eps[i])),
                  ),
                ),
            ],
          );
        },
      );
}

class _EpisodeRow extends StatelessWidget {
  const _EpisodeRow({required this.episode, required this.fallbackImage, required this.onTap});
  final IptvEpisode episode;
  final String fallbackImage;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Pressable(
          onTap: onTap,
          builder: (context, hovered, _) => AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.all(10),
            decoration: Look.box(
              borderRadius: BorderRadius.circular(16),
              color: VyseColors.ink.withValues(alpha: hovered ? .06 : 0),
            ),
            child: Row(children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: 112,
                  height: 64,
                  child: Stack(fit: StackFit.expand, children: [
                    NetImage(url: episode.image.isNotEmpty ? episode.image : fallbackImage, fallback: Icons.movie_outlined, decodeWidth: NetImage.decodeWidthFor(context, 112)),
                    if (hovered) const ColoredBox(color: Color(0x66000000), child: Icon(Icons.play_arrow_rounded, size: 30)),
                  ]),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  ownText('E${episode.episode}  ${episode.title}',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                  if (episode.plot.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    ownText(episode.plot, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: VyseColors.textDim, height: 1.4)),
                  ],
                ]),
              ),
            ]),
          ),
        ),
      );
}

// ───────────────────────── M3U playlist ─────────────────────────

class M3uPlaylistPage extends StatefulWidget {
  const M3uPlaylistPage({super.key, required this.playlist});
  final M3uPlaylist playlist;

  @override
  State<M3uPlaylistPage> createState() => _M3uPlaylistPageState();
}

class _M3uPlaylistPageState extends State<M3uPlaylistPage> {
  final _scroll = ScrollController();
  final _text = TextEditingController();
  final _filterKey = GlobalKey();
  Timer? _debounce;
  String? _group;

  void _onTyped() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 180), () {
      if (mounted) setState(() {});
    });
  }

  @override
  void initState() {
    super.initState();
    _text.addListener(_onTyped);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _text.removeListener(_onTyped);
    _scroll.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pl = widget.playlist;
    final groups = <String>{for (final c in pl.channels) if (c.group.isNotEmpty) c.group}.toList()..sort();
    final q = _text.text.trim().toLowerCase();
    final list = [
      for (final c in pl.channels)
        if ((_group == null || c.group == _group) && (q.isEmpty || c.name.toLowerCase().contains(q) || c.group.toLowerCase().contains(q))) c,
    ];
    final items = [for (final c in list) LiveItem.m3u(c, playlist: pl.name)];
    return _LivePage(
      scroll: _scroll,
      title: pl.name,
      subtitle: [
              trn(pl.channels.length, '{n} channels', '{n} channels'),
              if (groups.isNotEmpty) trn(groups.length, '{n} groups', '{n} groups'),
            ].join('  ·  '),
      slivers: [
        _pad(context, _Filter(key: _filterKey, controller: _text, hint: tr('Filter channels or groups'))),
        if (groups.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              // The row starts at the page's edge and is cut there. It used to run the width of
              // the window with room left before the first chip, so chips scrolled on under the
              // side rail and their names showed between its icons.
              padding: EdgeInsetsDirectional.only(start: Layout.inset(context), bottom: 14),
              child: SizedBox(
                height: 34,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: EdgeInsetsDirectional.only(end: pageRight(context)),
                  itemCount: groups.length + 1,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, i) => i == 0
                      ? FilterChipPill(label: tr('All'), selected: _group == null, onTap: () => setState(() => _group = null))
                      : FilterChipPill(label: groups[i - 1], selected: _group == groups[i - 1], onTap: () => setState(() => _group = groups[i - 1])),
                ),
              ),
            ),
          ),
        if (list.isEmpty)
          SliverToBoxAdapter(child: EmptyState(icon: Icons.search_off_rounded, title: tr('No matches'), body: tr('Try another group or filter.')))
        else
          SliverPadding(
            padding: EdgeInsetsDirectional.fromSTEB(Layout.inset(context), 0, pageRight(context), 0),
            sliver: captionedGrid(
              maxWidth: _tileW(context),
              aspect: .62,
              caption: 26,
              itemCount: list.length,
              itemBuilder: (context, i) => StreamCard(name: list[i].name, image: list[i].logo, onTap: () => openLivePlayer(context, items, i)),
            ),
          ),
      ],
    );
  }
}
