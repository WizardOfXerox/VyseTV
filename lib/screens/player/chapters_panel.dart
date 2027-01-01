import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/theme.dart';
import 'player_chrome.dart' show PlayerChapter, formatTime;

/// Side drawer listing embedded video chapters with timestamps and 1-tap seeking.
/// Inspired by NuvioTV's `ChaptersSidePanel.kt`.
class ChaptersSidePanel extends StatelessWidget {
  const ChaptersSidePanel({
    super.key,
    required this.chapters,
    required this.position,
    required this.onJump,
    required this.onClose,
  });

  final List<PlayerChapter> chapters;
  final Duration position;
  final ValueChanged<Duration> onJump;
  final VoidCallback onClose;

  int _activeIndex() {
    var active = 0;
    for (var i = 0; i < chapters.length; i++) {
      if (position >= chapters[i].start) active = i;
    }
    return active;
  }

  @override
  Widget build(BuildContext context) {
    final active = _activeIndex();
    return Material(
      color: const Color(0xE6101116),
      borderRadius: const BorderRadius.horizontal(left: Radius.circular(20)),
      child: Container(
        width: 320,
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: Colors.white.withValues(alpha: .1))),
        ),
        child: SafeArea(
          left: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 10, 10),
                child: Row(
                  children: [
                    Icon(Icons.bookmarks_rounded, size: 19, color: VyseColors.accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        tr('Chapters ({n})', {'n': chapters.length}),
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Colors.white),
                      ),
                    ),
                    IconButton(
                      tooltip: tr('Close'),
                      icon: const Icon(Icons.close_rounded, color: Colors.white70),
                      onPressed: onClose,
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: Colors.white12),
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.all(10),
                  itemCount: chapters.length,
                  itemBuilder: (_, i) {
                    final ch = chapters[i];
                    final isNow = i == active;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => onJump(ch.start),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                          decoration: BoxDecoration(
                            color: isNow ? VyseColors.accent.withValues(alpha: .18) : Colors.white.withValues(alpha: .04),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: isNow ? VyseColors.accent.withValues(alpha: .5) : Colors.white.withValues(alpha: .06),
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                decoration: BoxDecoration(
                                  color: isNow ? VyseColors.accent : Colors.white.withValues(alpha: .1),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  formatTime(ch.start),
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                    color: isNow ? Colors.black : Colors.white,
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  ch.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: isNow ? FontWeight.w700 : FontWeight.w500,
                                    color: isNow ? Colors.white : Colors.white.withValues(alpha: .86),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
