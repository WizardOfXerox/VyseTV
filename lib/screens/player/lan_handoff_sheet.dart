import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../data/lan_sync/lan_bubble_sync.dart';
import '../../data/lan_sync/lan_handoff.dart';
import '../../data/lan_sync/lan_sync_models.dart';
import '../../widgets/common.dart';

/// Opens the Switch Device / Companion Remote modal dialog inside a LAN bubble (D-pad, touch, mouse).
Future<void> showLanSwitchDeviceDialog(
  BuildContext context, {
  LanBubbleNode? node,
  LanHandoffService? handoff,
  required Future<HandoffPayload?> Function() capturePayload,
}) => showDialog<void>(
  context: context,
  barrierColor: Colors.black.withValues(alpha: .72),
  builder: (_) => Dialog(
    backgroundColor: VyseColors.surface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
      side: BorderSide(color: VyseColors.stroke),
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 460),
      child: LanSwitchDeviceView(
        node: node ?? LanBubbleSync.instance,
        handoff: handoff ?? LanHandoffService.instance,
        capturePayload: capturePayload,
      ),
    ),
  ),
);

/// Device switcher + live LAN remote control card for handing playback across household devices.
class LanSwitchDeviceView extends StatefulWidget {
  const LanSwitchDeviceView({
    super.key,
    required this.node,
    required this.handoff,
    required this.capturePayload,
  });

  final LanBubbleNode node;
  final LanHandoffService handoff;
  final Future<HandoffPayload?> Function() capturePayload;

  @override
  State<LanSwitchDeviceView> createState() => _LanSwitchDeviceViewState();
}

class _LanSwitchDeviceViewState extends State<LanSwitchDeviceView> {
  String? _statusNote;
  bool _sending = false;
  LanPeerInfo? _remotePeer;
  bool _remotePlaying = true;

  Future<void> _pushTo(LanPeerInfo peer) async {
    setState(() {
      _sending = true;
      _statusNote = 'Sending to ${peer.deviceName}…';
    });
    try {
      final payload = await widget.capturePayload();
      if (payload == null) {
        if (mounted) setState(() => _statusNote = 'Nothing active to hand off right now.');
        return;
      }
      final ok = await widget.handoff.pushToPeer(peer, payload);
      if (!mounted) return;
      setState(() {
        _statusNote = ok
            ? 'Playing on ${peer.deviceName}. Use controls below or close this dialog.'
            : '${peer.deviceName} did not accept the handoff.';
        if (ok) {
          _remotePeer = peer;
          _remotePlaying = true;
        }
      });
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _sendCmd(LanRemoteCommand cmd) async {
    final peer = _remotePeer;
    if (peer == null) return;
    final pres = await widget.handoff.sendRemoteCommand(peer, cmd);
    if (!mounted) return;
    if (cmd.type == LanRemoteCommandType.stop || pres == null) {
      setState(() {
        _remotePeer = null;
        _statusNote = 'Stopped playback on ${peer.deviceName}.';
      });
      return;
    }
    setState(() => _remotePlaying = pres.playing);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(22),
      child: ListenableBuilder(
        listenable: Listenable.merge([widget.node.peers, widget.node.config]),
        builder: (context, _) {
          final cfg = widget.node.config.value;
          final now = DateTime.now().millisecondsSinceEpoch;
          final onlinePeers = [
            for (final p in widget.node.peers.value)
              if (p.isOnline(now, ttl: const Duration(minutes: 2)) || p.manual) p,
          ];
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.cast_connected_rounded, size: 22),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text('Switch Device (LAN Bubble)', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                  ),
                  Pressable(
                    tooltip: 'Close',
                    onTap: () => Navigator.of(context).pop(),
                    builder: (_, hovered, _) => Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: hovered ? VyseColors.ink.withValues(alpha: .16) : Colors.transparent,
                      ),
                      child: const Icon(Icons.close_rounded, size: 20),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                cfg.paired
                    ? 'Move playback seamlessly to any awake VyseTV device in your household LAN.'
                    : 'Pair your devices first in Settings > LAN Sync to hand off playback over Wi-Fi.',
                style: TextStyle(fontSize: 13, color: VyseColors.textDim),
              ),
              const SizedBox(height: 16),
              if (_remotePeer != null) ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: VyseColors.bg.withValues(alpha: .6),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: VyseColors.stroke),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Controlling ${_remotePeer!.deviceName}', style: const TextStyle(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          PillButton(
                            label: _remotePlaying ? 'Pause' : 'Play',
                            icon: _remotePlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            primary: true,
                            onTap: () => unawaited(_sendCmd(const LanRemoteCommand(type: LanRemoteCommandType.togglePause))),
                          ),
                          PillButton(
                            label: '-10s',
                            icon: Icons.replay_10_rounded,
                            onTap: () => unawaited(_sendCmd(const LanRemoteCommand(type: LanRemoteCommandType.seekByMs, numValue: -10000))),
                          ),
                          PillButton(
                            label: '+10s',
                            icon: Icons.forward_10_rounded,
                            onTap: () => unawaited(_sendCmd(const LanRemoteCommand(type: LanRemoteCommandType.seekByMs, numValue: 10000))),
                          ),
                          PillButton(
                            label: 'Stop',
                            icon: Icons.stop_rounded,
                            onTap: () => unawaited(_sendCmd(const LanRemoteCommand(type: LanRemoteCommandType.stop))),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
              ],
              if (onlinePeers.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: VyseColors.bg.withValues(alpha: .4),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: VyseColors.stroke),
                  ),
                  child: Text(
                    'No other paired devices are awake in your LAN bubble right now.',
                    style: TextStyle(fontSize: 13, color: VyseColors.textDim),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240),
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        for (final p in onlinePeers)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Pressable(
                              onTap: _sending ? null : () => unawaited(_pushTo(p)),
                              builder: (_, hovered, _) => Container(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(12),
                                  color: hovered ? VyseColors.surfaceHi : VyseColors.bg.withValues(alpha: .45),
                                  border: Border.all(color: hovered ? VyseColors.accent : VyseColors.stroke),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      p.platform.toLowerCase().contains('android') || p.platform.toLowerCase().contains('tv')
                                          ? Icons.tv_rounded
                                          : Icons.devices_rounded,
                                      size: 22,
                                      color: VyseColors.accent,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(p.deviceName, style: const TextStyle(fontWeight: FontWeight.w700)),
                                          Text('${p.platform} · ${p.endpoint}', style: TextStyle(fontSize: 12, color: VyseColors.textDim)),
                                        ],
                                      ),
                                    ),
                                    const Icon(Icons.arrow_forward_rounded, size: 18),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              if (_statusNote != null) ...[
                const SizedBox(height: 12),
                Text(_statusNote!, style: TextStyle(fontSize: 12.5, color: VyseColors.textSoft)),
              ],
            ],
          );
        },
      ),
    );
  }
}
