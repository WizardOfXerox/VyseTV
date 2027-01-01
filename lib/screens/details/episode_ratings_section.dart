import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/theme.dart';
import '../../data/catalog/tmdb.dart' show Media, Season;
import '../player/player_episodes.dart' show EpisodeInfo, EpisodeStore;
import '../player/player_page.dart' show openPlayer;

/// Color-coded episode ratings heatmap grid for TV show details pages.
/// Inspired by NuvioTV's `EpisodeRatingsSection.kt`.
class EpisodeRatingsSection extends StatefulWidget {
  const EpisodeRatingsSection({
    super.key,
    required this.show,
    required this.seasons,
  });

  final Media show;
  final List<Season> seasons;

  @override
  State<EpisodeRatingsSection> createState() => _EpisodeRatingsSectionState();
}

class _EpisodeRatingsSectionState extends State<EpisodeRatingsSection> {
  late final EpisodeStore _store = EpisodeStore(widget.show);
  late final List<Season> _realSeasons = widget.seasons.where((s) => s.number > 0 && s.episodes > 0).toList();
  late int _selected = _realSeasons.isNotEmpty ? _realSeasons.first.number : 1;

  static Color _colorFor(double r) {
    if (r <= 0) return const Color(0xFF23252C);
    if (r >= 9.0) return const Color(0xFF10B981); // emerald
    if (r >= 8.0) return const Color(0xFF22C55E); // green
    if (r >= 7.0) return const Color(0xFF84CC16); // lime
    if (r >= 6.0) return const Color(0xFFEAB308); // amber
    if (r >= 5.0) return const Color(0xFFF97316); // orange
    return const Color(0xFFEF4444); // red
  }

  static Color _fgFor(double r) => r >= 7.0 ? Colors.black : Colors.white;

  @override
  Widget build(BuildContext context) {
    if (_realSeasons.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text(tr('No episode ratings available yet.'), style: TextStyle(color: VyseColors.textDim)),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final s in _realSeasons)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: ChoiceChip(
                    label: Text(s.name.isNotEmpty ? s.name : tr('Season {n}', {'n': s.number})),
                    selected: s.number == _selected,
                    onSelected: (_) => setState(() => _selected = s.number),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        FutureBuilder<List<EpisodeInfo>>(
          future: _store.season(_selected),
          builder: (context, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            final eps = snap.data ?? const <EpisodeInfo>[];
            if (eps.isEmpty) {
              return Text(tr('No episodes found for this season.'), style: TextStyle(color: VyseColors.textDim));
            }
            final rated = eps.where((e) => e.voteAverage > 0).toList();
            final avg = rated.isEmpty ? 0.0 : rated.fold<double>(0, (a, e) => a + e.voteAverage) / rated.length;
            final best = rated.isEmpty ? null : rated.reduce((a, b) => a.voteAverage >= b.voteAverage ? a : b);

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (avg > 0)
                      _StatPill(
                        label: tr('Season avg'),
                        value: avg.toStringAsFixed(1),
                        color: _colorFor(avg),
                        fg: _fgFor(avg),
                      ),
                    if (best != null)
                      _StatPill(
                        label: tr('Best: E{n}', {'n': best.number}),
                        value: best.voteAverage.toStringAsFixed(1),
                        color: _colorFor(best.voteAverage),
                        fg: _fgFor(best.voteAverage),
                      ),
                    Text(
                      tr('Tap an episode to play'),
                      style: TextStyle(fontSize: 12, color: VyseColors.textDim),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final e in eps)
                      Tooltip(
                        message: 'E${e.number} · ${e.name}${e.voteAverage > 0 ? ' (${e.voteAverage.toStringAsFixed(1)}/10)' : ''}',
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: e.upcoming ? null : () => openPlayer(context, widget.show, episode: e.toPlayer()),
                          child: Container(
                            width: 64,
                            height: 54,
                            decoration: BoxDecoration(
                              color: e.upcoming ? const Color(0xFF1A1B20) : _colorFor(e.voteAverage),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.white.withValues(alpha: e.upcoming ? .06 : .12)),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  'E${e.number}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: (e.upcoming ? Colors.white54 : _fgFor(e.voteAverage)).withValues(alpha: .78),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  e.voteAverage > 0 ? e.voteAverage.toStringAsFixed(1) : (e.upcoming ? '—' : 'N/A'),
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: e.upcoming ? Colors.white38 : _fgFor(e.voteAverage),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 12,
                  runSpacing: 6,
                  children: [
                    _LegendDot(color: const Color(0xFF10B981), label: '9.0+ Awesome'),
                    _LegendDot(color: const Color(0xFF22C55E), label: '8.0–8.9 Great'),
                    _LegendDot(color: const Color(0xFF84CC16), label: '7.0–7.9 Good'),
                    _LegendDot(color: const Color(0xFFEAB308), label: '6.0–6.9 Mixed'),
                    _LegendDot(color: const Color(0xFFEF4444), label: '< 6.0 Weak'),
                  ],
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _StatPill extends StatelessWidget {
  const _StatPill({required this.label, required this.value, required this.color, required this.fg});
  final String label;
  final String value;
  final Color color;
  final Color fg;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(999)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: fg.withValues(alpha: .85))),
        const SizedBox(width: 6),
        Text(value, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: fg)),
      ],
    ),
  );
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(width: 10, height: 10, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
      const SizedBox(width: 5),
      Text(label, style: TextStyle(fontSize: 11.5, color: VyseColors.textDim)),
    ],
  );
}
