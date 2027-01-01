import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/theme.dart';
import '../../data/catalog/tmdb.dart' show Studio;
import '../../widgets/section_chrome.dart' show NetImage;

/// Horizontal strip of production studio and TV network logo cards on Details pages.
/// Inspired by NuvioTV's `CompanyLogosSection.kt`.
class CompanyLogosSection extends StatelessWidget {
  const CompanyLogosSection({super.key, required this.networks, required this.studios});

  final List<Studio> networks;
  final List<Studio> studios;

  @override
  Widget build(BuildContext context) {
    final all = <Studio>[...networks, ...studios];
    if (all.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr('Studios & Networks'),
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: VyseColors.textDim),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final s in all)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: s.logo != null ? const Color(0xFFEFF1F5) : VyseColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white.withValues(alpha: .1)),
                ),
                child: s.logo != null
                    ? Tooltip(
                        message: s.name,
                        child: SizedBox(
                          height: 24,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 110),
                            child: NetImage(url: s.logo!, fit: BoxFit.contain),
                          ),
                        ),
                      )
                    : Text(
                        s.name,
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: VyseColors.text),
                      ),
              ),
          ],
        ),
      ],
    );
  }
}
