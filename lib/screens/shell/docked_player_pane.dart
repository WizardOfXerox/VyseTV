import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../player/player_page.dart' show DockedPlayer, DockedPlayerMode, MiniSession;

/// In-app docked video player pane (desktop/tablet split beside browsing, or phone top 16:9
/// split above browsing) with its own slim header bar.
///
/// Keeps zero `Opacity`, `BackdropFilter`, or `ShaderMask` ancestors above the video so
/// `VyseVideo`'s hole-punch compositing renders cleanly on every platform.
class DockedPlayerPane extends StatelessWidget {
  const DockedPlayerPane({
    super.key,
    required this.session,
    required this.mode,
    required this.compact,
  });

  final MiniSession session;
  final DockedPlayerMode mode;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final full = mode == DockedPlayerMode.full;
    final sub = session.subtitle;
    final barH = compact ? 38.0 : 42.0;

    return ColoredBox(
      color: const Color(0xFF0A0A0D),
      child: Column(
        children: [
          Container(
            height: barH,
            padding: EdgeInsets.only(left: compact ? 10 : 14, right: compact ? 4 : 8),
            decoration: BoxDecoration(
              color: const Color(0xFF101014),
              border: Border(bottom: BorderSide(color: Colors.white.withValues(alpha: .08))),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          session.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: .94),
                            fontSize: compact ? 12.5 : 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (sub.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            sub,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: .54),
                              fontSize: compact ? 11.5 : 12.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                _HeaderBtn(
                  icon: full
                      ? (compact ? Icons.splitscreen_rounded : Icons.view_sidebar_rounded)
                      : Icons.open_in_full_rounded,
                  tooltip: full ? tr('Split view with browsing') : tr('Expand player tab'),
                  compact: compact,
                  onTap: DockedPlayer.toggleMode,
                ),
                _HeaderBtn(
                  icon: Icons.picture_in_picture_alt_rounded,
                  tooltip: tr('Pop out to small window'),
                  compact: compact,
                  onTap: DockedPlayer.toPip,
                ),
                _HeaderBtn(
                  icon: Icons.fullscreen_rounded,
                  tooltip: tr('Full screen'),
                  compact: compact,
                  onTap: DockedPlayer.toFullscreen,
                ),
                _HeaderBtn(
                  icon: Icons.close_rounded,
                  tooltip: tr('Close player'),
                  compact: compact,
                  onTap: DockedPlayer.close,
                ),
              ],
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, c) {
                final mq = MediaQuery.of(context);
                return ClipRect(
                  child: MediaQuery(
                    data: mq.copyWith(
                      size: Size(c.maxWidth, c.maxHeight),
                      padding: EdgeInsets.zero,
                      viewPadding: EdgeInsets.zero,
                    ),
                    child: session.view(
                      mini: false,
                      embedded: true,
                      expanded: true,
                      docked: true,
                      onExpand: () {
                        if (DockedPlayer.mode.value == DockedPlayerMode.split) {
                          DockedPlayer.mode.value = DockedPlayerMode.full;
                        } else {
                          DockedPlayer.mode.value = DockedPlayerMode.split;
                        }
                      },
                      onClose: DockedPlayer.close,
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _HeaderBtn extends StatelessWidget {
  const _HeaderBtn({
    required this.icon,
    required this.tooltip,
    required this.compact,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = compact ? 30.0 : 32.0;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: SizedBox(
          width: s,
          height: s,
          child: Icon(
            icon,
            size: compact ? 16 : 18,
            color: Colors.white.withValues(alpha: .8),
          ),
        ),
      ),
    );
  }
}
