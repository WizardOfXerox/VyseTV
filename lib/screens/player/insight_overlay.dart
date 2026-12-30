import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/theme.dart';
import '../../data/anime/anilist.dart' show AnimeCharacter;
import '../../data/anime/anime_insight.dart';
import '../../widgets/common.dart';

/// Compact Seanime-style InSight panel inside the player: shows AniList characters
/// speaking or mentioned near the current playback position when subtitle cues are loaded,
/// or the main cast as an honest fallback when no external subtitle file is parsed yet.
class InSightOverlay extends StatelessWidget {
  const InSightOverlay({
    super.key,
    required this.characters,
    required this.cues,
    required this.position,
    required this.onClose,
  });

  final List<AnimeCharacter> characters;
  final List<InSightCue> cues;
  final ValueListenable<Duration> position;
  final VoidCallback onClose;

  List<InSightCharacter> _asInsight() => [
    for (var i = 0; i < characters.length; i++)
      InSightCharacter(
        id: i + 1,
        name: characters[i].name,
        role: characters[i].role,
        image: characters[i].image ?? '',
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final mapped = _asInsight();
    return Container(
      width: 280,
      constraints: const BoxConstraints(maxHeight: 360),
      decoration: BoxDecoration(
        color: const Color(0xD912141A),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0x26FFFFFF)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 8),
            child: Row(
              children: [
                Icon(Icons.groups_rounded, size: 17, color: VyseColors.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr('InSight'),
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: Colors.white),
                  ),
                ),
                Pressable(
                  tooltip: tr('Close'),
                  onTap: onClose,
                  builder: (_, hovered, _) => Padding(
                    padding: const EdgeInsets.all(6),
                    child: Icon(Icons.close_rounded, size: 18, color: hovered ? Colors.white : const Color(0xB3FFFFFF)),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0x1FFFFFFF)),
          Flexible(
            child: ValueListenableBuilder<Duration>(
              valueListenable: position,
              builder: (context, pos, _) {
                final matches = cues.isEmpty
                    ? const <InSightMatch>[]
                    : AnimeInSight.activeAt(
                        characters: mapped,
                        cues: cues,
                        positionMs: pos.inMilliseconds,
                      );
                final showingFallback = matches.isEmpty;
                final rows = showingFallback
                    ? mapped.take(6).map((c) => (ch: c, reason: '')).toList()
                    : matches.map((m) => (ch: m.character, reason: m.reason)).toList();

                return ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                  children: [
                    if (cues.isEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                        child: Text(
                          tr('No subtitle file loaded yet — showing main cast'),
                          style: const TextStyle(fontSize: 11, color: Color(0x99FFFFFF)),
                        ),
                      )
                    else if (showingFallback)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                        child: Text(
                          tr('No character mentions right now — showing cast'),
                          style: const TextStyle(fontSize: 11, color: Color(0x99FFFFFF)),
                        ),
                      ),
                    for (final row in rows)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(18),
                              child: row.ch.image.isNotEmpty
                                  ? CachedNetworkImage(
                                      imageUrl: row.ch.image,
                                      width: 34,
                                      height: 34,
                                      fit: BoxFit.cover,
                                      errorWidget: (_, _, _) => _fallbackAvatar(),
                                    )
                                  : _fallbackAvatar(),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  ownText(
                                    row.ch.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white),
                                  ),
                                  ownText(
                                    [
                                      if (row.reason == 'speaker')
                                        tr('Speaking')
                                      else if (row.reason == 'mention')
                                        tr('Mentioned'),
                                      if (row.ch.role.isNotEmpty) row.ch.role,
                                    ].join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: row.reason == 'speaker' ? VyseColors.accent : const Color(0x99FFFFFF),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _fallbackAvatar() => const ColoredBox(
    color: Color(0x26FFFFFF),
    child: SizedBox(
      width: 34,
      height: 34,
      child: Icon(Icons.person_rounded, size: 18, color: Color(0xB3FFFFFF)),
    ),
  );
}
