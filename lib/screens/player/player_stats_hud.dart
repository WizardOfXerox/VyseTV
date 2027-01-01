import 'dart:async';

import 'package:flutter/material.dart';

import '../../mpv/mpv.dart' as pz;

/// Live translucent playback diagnostics overlay ("Stats for nerds"), inspired by
/// NuvioTV's `PlayerDebugStatsOverlay.kt`. Samples `player.getStats()` once per second
/// only while visible.
class PlayerStatsHud extends StatefulWidget {
  const PlayerStatsHud({
    super.key,
    required this.player,
    required this.position,
    required this.duration,
    required this.isHi10p,
    required this.nightMode,
    required this.onClose,
  });

  final pz.Player player;
  final ValueNotifier<Duration> position;
  final ValueNotifier<Duration> duration;
  final bool isHi10p;
  final bool nightMode;
  final VoidCallback onClose;

  @override
  State<PlayerStatsHud> createState() => _PlayerStatsHudState();
}

class _PlayerStatsHudState extends State<PlayerStatsHud> {
  Timer? _timer;
  Map<String, dynamic> _stats = const {};

  @override
  void initState() {
    super.initState();
    unawaited(_sample());
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => unawaited(_sample()));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _sample() async {
    try {
      final s = await widget.player.getStats();
      if (mounted) setState(() => _stats = s);
    } catch (_) {}
  }

  String _pick(List<String> keys, [String fallback = '—']) {
    for (final k in keys) {
      final v = _stats[k];
      if (v != null && '$v'.trim().isNotEmpty) return '$v'.trim();
    }
    return fallback;
  }

  String _fmt(Duration d) {
    final s = d.inSeconds < 0 ? 0 : d.inSeconds;
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    final sec = s % 60;
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}' : '$m:${sec.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final vCodec = _pick(['video-codec', 'videoCodec', 'videoFormat']);
    final vW = _pick(['video-out-params/dw', 'videoWidth', 'width'], '');
    final vH = _pick(['video-out-params/dh', 'videoHeight', 'height'], '');
    final res = vW.isNotEmpty && vH.isNotEmpty ? '${vW}x$vH' : '—';
    final fps = _pick(['container-fps', 'videoFps', 'estimated-vf-fps']);
    final drops = _pick(['frame-drop-count', 'droppedFrames'], '0');
    final hwdec = _pick(['hwdec-current', 'videoDecoder'], 'auto');
    final aCodec = _pick(['audio-codec-name', 'audioCodec']);
    final aCh = _pick(['audio-params/channels', 'audioChannels']);
    final aRate = _pick(['audio-params/samplerate', 'audioSampleRate']);
    final vBitrate = _pick(['video-bitrate', 'videoBitrate']);

    return IgnorePointer(
      ignoring: false,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 320),
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        decoration: BoxDecoration(
          color: const Color(0xCC0B0C10),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white.withValues(alpha: .16)),
        ),
        child: DefaultTextStyle(
          style: const TextStyle(
            fontFamily: 'monospace',
            fontSize: 11,
            height: 1.45,
            color: Color(0xFFE5E7EB),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text('STATS', style: TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF38BDF8), letterSpacing: 1.1)),
                  const Spacer(),
                  InkWell(
                    onTap: widget.onClose,
                    child: const Icon(Icons.close_rounded, size: 15, color: Colors.white70),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text('Video   : $vCodec  $res'),
              Text('Decoder : $hwdec${widget.isHi10p ? '  [Hi10P]' : ''}'),
              Text('FPS/Drop: $fps  (dropped: $drops)'),
              if (vBitrate != '—') Text('Bitrate : $vBitrate'),
              Text('Audio   : $aCodec  $aCh ch  $aRate Hz${widget.nightMode ? '  [Night]' : ''}'),
              ValueListenableBuilder<Duration>(
                valueListenable: widget.position,
                builder: (_, pos, _) => Text('Time    : ${_fmt(pos)} / ${_fmt(widget.duration.value)}'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
