// Harbor-inspired 4-slot Live TV Multiview grid (mirrors src-tauri/src/multiview.rs).
// Capped safely at 2 slots on mobile/tablets and 4 slots on desktop to avoid OOM/decoder exhaustion.
// Only one slot is unmuted at a time; double-tap or tap the expand button to view fullscreen.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/theme.dart';
import '../../data/live_tv/live_tv.dart';
import '../../data/playback/player_engine.dart';
import '../../mpv/mpv.dart';
import '../../widgets/common.dart';

Future<void> openMultiview(BuildContext context, List<LiveItem> items, {int initialIndex = 0}) {
  final maxSlots = (Platform.isAndroid || Platform.isIOS) ? 2 : 4;
  final rotated = [
    ...items.skip(initialIndex),
    ...items.take(initialIndex),
  ].where((e) => e.live).take(maxSlots).toList();
  return Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(builder: (_) => MultiviewPage(items: rotated)),
  );
}

class MultiviewPage extends StatefulWidget {
  const MultiviewPage({super.key, required this.items});
  final List<LiveItem> items;

  @override
  State<MultiviewPage> createState() => _MultiviewPageState();
}

class _MultiviewPageState extends State<MultiviewPage> {
  final List<Player> _players = [];
  int _activeAudio = 0;
  int? _expanded;

  @override
  void initState() {
    super.initState();
    for (var i = 0; i < widget.items.length; i++) {
      final p = Player(useExoPlayer: PlayerEngine.forFullScreen);
      _players.add(p);
      unawaited(p.setVolume(i == 0 ? 100 : 0));
      unawaited(p.open(Media(widget.items[i].url)));
    }
  }

  @override
  void dispose() {
    for (final p in _players) {
      unawaited(p.dispose());
    }
    super.dispose();
  }

  void _focusAudio(int index) {
    setState(() => _activeAudio = index);
    for (var i = 0; i < _players.length; i++) {
      unawaited(_players[i].setVolume(i == index ? 100 : 0));
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    final cols = items.length <= 1 ? 1 : 2;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            Container(
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              color: const Color(0xCC0C0E14),
              child: Row(
                children: [
                  Pressable(
                    tooltip: tr('Back'),
                    onTap: () => Navigator.of(context).maybePop(),
                    builder: (_, h, _) => Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(Icons.arrow_back_rounded, color: h ? Colors.white : const Color(0xCCFFFFFF)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      tr('Multiview'),
                      style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800),
                    ),
                  ),
                  ownText(
                    '${items.length} ${items.length == 1 ? tr('stream') : tr('streams')}',
                    style: const TextStyle(color: Color(0x99FFFFFF), fontSize: 12),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _expanded != null
                  ? _slot(_expanded!, expanded: true)
                  : GridView.builder(
                      physics: const NeverScrollableScrollPhysics(),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: cols,
                        childAspectRatio: cols == 1 ? 16 / 9 : 16 / 10,
                        crossAxisSpacing: 4,
                        mainAxisSpacing: 4,
                      ),
                      itemCount: items.length,
                      itemBuilder: (_, i) => _slot(i, expanded: false),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _slot(int i, {required bool expanded}) {
    final active = _activeAudio == i;
    return Pressable(
      onTap: () => _focusAudio(i),
      builder: (_, _, _) => Container(
        decoration: BoxDecoration(
          color: Colors.black,
          border: Border.all(
            color: active ? VyseColors.accent : const Color(0x26FFFFFF),
            width: active ? 2 : 1,
          ),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            VyseVideo(player: _players[i]),
            Positioned(
              left: 8,
              right: 8,
              top: 8,
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xB3000000),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: ownText(
                        widget.items[i].title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    active ? Icons.volume_up_rounded : Icons.volume_off_rounded,
                    size: 16,
                    color: active ? VyseColors.accent : Colors.white70,
                  ),
                  const SizedBox(width: 6),
                  Pressable(
                    tooltip: expanded ? tr('Exit zoom') : tr('Expand'),
                    onTap: () => setState(() => _expanded = expanded ? null : i),
                    builder: (_, _, _) => Icon(
                      expanded ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
                      size: 18,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
