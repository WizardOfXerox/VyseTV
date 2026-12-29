import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/theme.dart';
import '../../data/catalog/content_warning.dart';

/// The content warning over the top left of the picture for a few seconds when a film or an
/// episode starts: the age rating, then what is in it and how much ("VIOLENCE  moderate").
/// It takes no clicks and no focus. Settings > Appearance > Player turns it off.
class ContentWarningOverlay extends StatelessWidget {
  const ContentWarningOverlay({super.key, required this.warning, this.scale = 1});
  final ContentWarning warning;

  /// Larger on a TV, read from across the room.
  final double scale;

  static const _shadow = [Shadow(color: Color(0xCC000000), blurRadius: 10), Shadow(color: Color(0x99000000), blurRadius: 2)];

  static Color _tone(WarningLevel l) => switch (l) {
    WarningLevel.mild => const Color(0xFFB9C4D6),
    WarningLevel.moderate => const Color(0xFFFFC56B),
    WarningLevel.severe => const Color(0xFFFF7A6B),
  };

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final rating = warning.rating;
    return IgnorePointer(
      child: ExcludeFocus(
        child: IntrinsicHeight(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(width: 3 * s, decoration: BoxDecoration(color: VyseColors.accent, borderRadius: BorderRadius.circular(2))),
              SizedBox(width: 12 * s),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (rating != null)
                    ownText(
                      rating,
                      style: TextStyle(fontSize: 22 * s, height: leading(1.1), fontWeight: FontWeight.w800, letterSpacing: tracking(.5), color: Colors.white, shadows: _shadow),
                    ),
                  for (final (kind, level) in warning.items.take(4))
                    Padding(
                      padding: EdgeInsets.only(top: 4 * s),
                      child: Text.rich(
                        TextSpan(children: [
                          TextSpan(text: kind.label, style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: tracking(1.1), color: Colors.white)),
                          TextSpan(text: '   ${level.label}', style: TextStyle(fontWeight: FontWeight.w600, color: _tone(level))),
                        ]),
                        style: TextStyle(fontSize: 12.5 * s, height: 1.25, shadows: _shadow),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
