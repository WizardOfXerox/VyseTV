import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/theme.dart';
import '../../data/catalog/content_warning.dart';
import '../../data/catalog/tmdb.dart' show Media;

/// Content advisory / parental guide breakdown card shown on Details pages.
/// Reuses VyseTV's `ContentWarning.of(media)` (IMDb parents guide + board ratings fallback).
/// Inspired by NuvioTV's `ParentalGuideOverlay.kt`.
class ParentalGuideSection extends StatefulWidget {
  const ParentalGuideSection({super.key, required this.media});

  final Media media;

  @override
  State<ParentalGuideSection> createState() => _ParentalGuideSectionState();
}

class _ParentalGuideSectionState extends State<ParentalGuideSection> {
  late Future<ContentWarning?> _future = ContentWarning.of(widget.media);

  @override
  void didUpdateWidget(ParentalGuideSection old) {
    super.didUpdateWidget(old);
    if (old.media.key != widget.media.key) {
      _future = ContentWarning.of(widget.media);
    }
  }

  static Color _color(WarningLevel l) => switch (l) {
    WarningLevel.mild => const Color(0xFF7FA6C9),
    WarningLevel.moderate => const Color(0xFFFFC56B),
    WarningLevel.severe => const Color(0xFFFF6B6B),
  };

  static double _fill(WarningLevel l) => switch (l) {
    WarningLevel.mild => 0.34,
    WarningLevel.moderate => 0.67,
    WarningLevel.severe => 1.0,
  };

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<ContentWarning?>(
      future: _future,
      builder: (context, snap) {
        final w = snap.data;
        if (w == null || w.items.isEmpty) return const SizedBox.shrink();
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: VyseColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withValues(alpha: .07)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.shield_outlined, size: 17, color: VyseColors.accent),
                  const SizedBox(width: 8),
                  Text(
                    tr('Parental guide'),
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: VyseColors.text),
                  ),
                  if (w.rating != null && w.rating!.trim().isNotEmpty) ...[
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: .09),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        w.rating!,
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Colors.white),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              for (final (kind, level) in w.items) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            tr(kind.label),
                            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: .6, color: VyseColors.textSoft),
                          ),
                          const Spacer(),
                          Text(
                            tr(level.label).toUpperCase(),
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: _color(level)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: SizedBox(
                          height: 5,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              ColoredBox(color: Colors.white.withValues(alpha: .08)),
                              FractionallySizedBox(
                                alignment: Alignment.centerLeft,
                                widthFactor: _fill(level),
                                child: ColoredBox(color: _color(level)),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
