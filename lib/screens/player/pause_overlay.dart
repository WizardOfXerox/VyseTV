import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/theme.dart';

/// Netflix/Prime-style overlay shown gently after pausing playback for a few seconds.
/// Inspired by NuvioTV's `PauseOverlay.kt`.
class PauseOverlay extends StatelessWidget {
  const PauseOverlay({
    super.key,
    required this.title,
    this.subtitle,
    this.overview,
    required this.position,
    required this.duration,
    required this.onResume,
  });

  final String title;
  final String? subtitle;
  final String? overview;
  final Duration position;
  final Duration duration;
  final VoidCallback onResume;

  static String _fmtClock(DateTime d) {
    final h12 = d.hour % 12 == 0 ? 12 : d.hour % 12;
    final m = d.minute.toString().padLeft(2, '0');
    final ap = d.hour >= 12 ? 'PM' : 'AM';
    return '$h12:$m $ap';
  }

  static String _fmtRemaining(Duration rem) {
    final totalMin = (rem.inSeconds / 60).ceil().clamp(0, 9999);
    final h = totalMin ~/ 60;
    final m = totalMin % 60;
    if (h > 0) return m == 0 ? '${h}h left' : '${h}h ${m}m left';
    return '${m}m left';
  }

  @override
  Widget build(BuildContext context) {
    final rem = duration > position ? duration - position : Duration.zero;
    final endsAt = rem > Duration.zero ? DateTime.now().add(rem) : null;
    final cleanOverview = (overview ?? '').trim();

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onResume,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [Color(0xD9000000), Color(0x88000000), Color(0x33000000)],
            stops: [0.0, 0.52, 1.0],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(48, 48, 48, 96),
          child: Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: VyseColors.accent.withValues(alpha: .2),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: VyseColors.accent.withValues(alpha: .45)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.pause_rounded, size: 14, color: VyseColors.accent),
                        const SizedBox(width: 4),
                        Text(
                          tr('Paused'),
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: VyseColors.accent, letterSpacing: .6),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w800, color: Colors.white, height: 1.1),
                  ),
                  if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      subtitle!.trim(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: .82)),
                    ),
                  ],
                  if (cleanOverview.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      cleanOverview,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, height: 1.48, color: Colors.white.withValues(alpha: .72)),
                    ),
                  ],
                  if (rem > Duration.zero && endsAt != null) ...[
                    const SizedBox(height: 18),
                    Text(
                      '${_fmtRemaining(rem)}  ·  ${tr('Ends at {t}', {'t': _fmtClock(endsAt)})}',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: .65)),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Text(
                    tr('Tap anywhere to resume'),
                    style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: .46)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
