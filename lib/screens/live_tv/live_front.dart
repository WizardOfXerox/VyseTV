import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/look.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../data/live_tv/channel_catalog.dart';
import '../../data/live_tv/live_favorites.dart';
import '../../data/live_tv/live_tv.dart' show LiveItem;
import '../../data/live_tv/sports_schedule.dart';
import '../../services/iptv/hardcoded_channels.dart';
import '../../widgets/ambient.dart';
import '../../widgets/common.dart';
import '../../widgets/media_rows.dart';
import 'live_tv_pages.dart';
import 'live_tv_player_page.dart' show openLivePlayer;
import 'live_tv_widgets.dart';
import 'match_widgets.dart';
import 'matches_view.dart' show MatchPage;
import '../../widgets/liquid.dart';

/// Live TV's front page: the channels you starred; the match to watch, large; the rest of
/// today's; then the channels by what they show. Every other view is a word above it.
class LiveFront extends StatefulWidget {
  const LiveFront({super.key, required this.inset, required this.right, required this.onMatches, required this.onFavorites, required this.onChannels, required this.onPortals, required this.hasSources});
  final double inset, right;
  final VoidCallback onMatches, onFavorites, onPortals;

  /// Opens Channels, at a kind of channel.
  final ValueChanged<String> onChannels;

  /// There is a portal or a playlist to find channels in.
  final bool hasSources;

  @override
  State<LiveFront> createState() => _LiveFrontState();
}

class _LiveFrontState extends State<LiveFront> {
  late final Future<List<Match>> _today = SportsSchedule.day(DateTime.now());

  void _open(Match m) => Navigator.of(context).push(ShellRoute(child: MatchPage(match: m)));

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final size = MediaQuery.sizeOf(context);
    final cardW = phone ? 260.0 : (size.width * .2).clamp(270.0, 360.0);
    final byKind = <String, List<HardcodedChannel>>{};
    for (final c in liveChannels) {
      byKind.putIfAbsent(c.category, () => []).add(c);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!widget.hasSources)
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(widget.inset, 0, widget.right, 28),
            child: _Connect(onTap: widget.onPortals),
          ),
        // (first of all: the quick way back to them)
        ValueListenableBuilder<List<FavoriteChannel>>(
          valueListenable: LiveFavorites.recent,
          builder: (context, recent, _) {
            if (recent.isEmpty) return const SizedBox(width: double.infinity);
            final items = [for (final c in recent) LiveItem.favorite(c)];
            final w = phone ? 132.0 : 190.0;
            return Shelf<FavoriteChannel>(
              key: ValueKey('recent/${recent.length}/${recent.first.key}'),
              title: tr('Continue watching'),
              load: () async => recent,
              itemWidth: w,
              itemHeight: w * .62 + 26,
              itemBuilder: (context, c, i) => StreamCard(name: c.title, image: c.logo, onTap: () => openLivePlayer(context, items, i)),
            );
          },
        ),
        ValueListenableBuilder<List<FavoriteChannel>>(
          valueListenable: LiveFavorites.saved,
          builder: (context, saved, _) {
            if (saved.isEmpty) return const SizedBox(width: double.infinity);
            final items = [for (final c in saved) LiveItem.favorite(c)];
            final w = phone ? 132.0 : 190.0;
            return Shelf<FavoriteChannel>(
              key: ValueKey('yours/${saved.length}/${saved.first.key}'),
              title: tr('Your channels'),
              load: () async => saved,
              itemWidth: w,
              itemHeight: w * .62 + 26,
              onAll: widget.onFavorites,
              itemBuilder: (context, c, i) => StreamCard(name: c.title, image: c.logo, onTap: () => openLivePlayer(context, items, i)),
            );
          },
        ),
        FutureBuilder<List<Match>>(
          future: _today,
          builder: (context, snap) {
            final all = snap.data ?? const <Match>[];
            // what is on now first, then what is next; what is over is in Matches
            final live = [for (final m in all) if (m.state == MatchState.live) m];
            final next = [for (final m in all) if (m.state == MatchState.upcoming) m];
            final list = [...live, ...next];
            if (list.isEmpty) return const SizedBox(width: double.infinity);
            final first = list.where((m) => m.hasTeams).firstOrNull ?? list.first;
            final rest = [for (final m in list) if (!identical(m, first)) m];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(widget.inset, 0, widget.right, phone ? 30 : 42),
                  child: FadeSlideIn(offset: 14, child: _Scoreboard(match: first, onTap: () => _open(first))),
                ),
                if (rest.isNotEmpty)
                  Shelf<Match>(
                    title: live.isEmpty ? tr('Later today') : tr('More today'),
                    load: () async => rest,
                    itemWidth: cardW,
                    itemHeight: cardW * .58,
                    onAll: widget.onMatches,
                    itemBuilder: (context, m, _) => MatchCard(match: m, onTap: () => _open(m)),
                  ),
              ],
            );
          },
        ),
        for (final e in byKind.entries)
          Shelf<HardcodedChannel>(
            title: tr(e.key),
            load: () async => e.value,
            itemWidth: cardW,
            itemHeight: cardW * 9 / 16,
            onAll: () => widget.onChannels(e.key),
            itemBuilder: (context, c, _) => ChannelTile(
              channel: c,
              onTap: () => Navigator.of(context).push(ShellRoute(child: LiveChannelPage(channel: c))),
            ),
          ),
      ],
    );
  }
}

/// With nothing to play from yet: what to do about it, in one press.
class _Connect extends StatelessWidget {
  const _Connect({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    focusRadius: Look.panel,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: Look.quick,
      padding: const EdgeInsetsDirectional.fromSTEB(20, 16, 16, 16),
      decoration: Look.box(borderRadius: BorderRadius.circular(Look.panel), color: Look.fillFor(hovered)),
      child: Row(
        children: [
          Icon(Icons.cable_rounded, size: 26, color: VyseColors.accent),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('Connect your TV'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, letterSpacing: -.3)),
                const SizedBox(height: 3),
                Text(tr('Channels play from an IPTV portal or an M3U playlist. Add yours, or let VyseTV look for some.'), style: TextStyle(fontSize: 13, height: 1.4, color: VyseColors.textDim)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Icon(Icons.arrow_forward_rounded, color: hovered ? VyseColors.text : VyseColors.textFaint),
        ],
      ),
    ),
  );
}

/// The match to watch, as a scoreboard: the crests large with the score between them. The home
/// side's colours light the page.
class _Scoreboard extends StatelessWidget {
  const _Scoreboard({required this.match, required this.onTap});
  final Match match;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final m = match;
    final phone = Layout.isPhone(context);
    final live = m.state == MatchState.live;
    final low = MediaQuery.sizeOf(context).height < 640;
    final crest = phone ? 76.0 : (low ? 96.0 : 148.0);
    Widget side(Team t) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TeamBadge(url: t.logo, size: crest),
        SizedBox(height: phone ? 10 : 16),
        ownText(t.name, maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: phone ? 15 : 22, height: leading(1.15), fontWeight: FontWeight.w700, letterSpacing: tracking(-.5))),
      ],
    );
    final score = m.state == MatchState.upcoming ? hhmm(m.start) : '${m.home?.score ?? '-'}–${m.away?.score ?? '-'}';
    return LitBy(
      art: m.home?.logo ?? m.leagueLogo,
      child: Pressable(
        onTap: onTap,
        focusRadius: Look.sheet,
        builder: (context, hovered, pressed) => Squish(
          scale: pressed ? .99 : 1,
          duration: Look.quick,
          child: AnimatedContainer(
            duration: Look.quick,
            width: double.infinity,
            padding: EdgeInsets.symmetric(horizontal: phone ? 18 : 40, vertical: phone ? 22 : (low ? 20 : 34)),
            decoration: Look.box(borderRadius: BorderRadius.circular(Look.sheet), color: VyseColors.ink.withValues(alpha: hovered ? .09 : .05)),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (live) ...[LivePill(m.status), const SizedBox(width: 12)],
                    Flexible(child: ownText(live ? m.league.name : tr('{name}  ·  Today', {'name': m.league.name}), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: VyseColors.textDim))),
                  ],
                ),
                SizedBox(height: phone ? 18 : 26),
                if (m.hasTeams)
                  Row(
                    children: [
                      Expanded(child: side(m.home!)),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: phone ? 110 : 320),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: ownText(score, style: Look.display(phone ? 44 : (low ? 64 : 104)).copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
                        ),
                      ),
                      Expanded(child: side(m.away!)),
                    ],
                  )
                else
                  ownText(m.name, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: Look.display(phone ? 30 : 48).copyWith(height: 1.05)),
                SizedBox(height: phone ? 18 : 24),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(live ? Icons.play_arrow_rounded : Icons.live_tv_rounded, size: 18, color: VyseColors.accent),
                    const SizedBox(width: 8),
                    Flexible(
                      child: ownText(
                        [for (final c in m.channels.take(3)) c.name].join('  ·  ').isEmpty ? tr('See where to watch') : tr('On {value}', {'value': [for (final c in m.channels.take(3)) c.name].join(', ')}),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: hovered ? VyseColors.text : VyseColors.textSoft),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
