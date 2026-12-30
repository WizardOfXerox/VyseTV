import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/theme.dart';
import '../../data/cast/cast_client.dart';
import '../../data/cast/cast_discovery.dart';
import '../../data/cast/cast_models.dart';
import '../../data/lan_sync/lan_bubble_sync.dart';
import '../../data/lan_sync/lan_handoff.dart';
import '../../data/lan_sync/lan_sync_models.dart';
import '../../widgets/common.dart';

/// Opens the unified Cast (Chromecast / DLNA) + LAN Bubble Switch Device dialog.
Future<void> showLanSwitchDeviceDialog(
  BuildContext context, {
  LanBubbleNode? node,
  LanHandoffService? handoff,
  required Future<HandoffPayload?> Function() capturePayload,
  Future<CastMediaItem?> Function()? captureCastMedia,
  VoidCallback? onCastStarted,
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
      constraints: const BoxConstraints(maxWidth: 480),
      child: LanSwitchDeviceView(
        node: node ?? LanBubbleSync.instance,
        handoff: handoff ?? LanHandoffService.instance,
        capturePayload: capturePayload,
        captureCastMedia: captureCastMedia,
        onCastStarted: onCastStarted,
      ),
    ),
  ),
);

/// Opens the Cast dialog for streams without LAN Bubble handoff (e.g. Live TV).
Future<void> showCastMediaDialog(
  BuildContext context, {
  required Future<CastMediaItem?> Function() captureCastMedia,
  VoidCallback? onCastStarted,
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
      constraints: const BoxConstraints(maxWidth: 480),
      child: LanSwitchDeviceView(
        node: LanBubbleSync.instance,
        handoff: LanHandoffService.instance,
        capturePayload: () async => null,
        captureCastMedia: captureCastMedia,
        onCastStarted: onCastStarted,
        castOnly: true,
      ),
    ),
  ),
);

/// Unified Cast (Chromecast / DLNA) + VyseTV LAN Bubble device switcher dialog.
class LanSwitchDeviceView extends StatefulWidget {
  const LanSwitchDeviceView({
    super.key,
    required this.node,
    required this.handoff,
    required this.capturePayload,
    this.captureCastMedia,
    this.onCastStarted,
    this.castOnly = false,
  });

  final LanBubbleNode node;
  final LanHandoffService handoff;
  final Future<HandoffPayload?> Function() capturePayload;
  final Future<CastMediaItem?> Function()? captureCastMedia;
  final VoidCallback? onCastStarted;
  final bool castOnly;

  @override
  State<LanSwitchDeviceView> createState() => _LanSwitchDeviceViewState();
}

class _LanSwitchDeviceViewState extends State<LanSwitchDeviceView> {
  String? _statusNote;
  bool _sending = false;
  LanPeerInfo? _remotePeer;
  bool _remotePlaying = true;

  @override
  void initState() {
    super.initState();
    if (widget.captureCastMedia != null) {
      unawaited(CastDiscovery.instance.startScan());
    }
  }

  @override
  void dispose() {
    if (widget.captureCastMedia != null) {
      unawaited(CastDiscovery.instance.stopScan());
    }
    super.dispose();
  }

  Future<void> _castTo(CastDevice dev) async {
    final capture = widget.captureCastMedia;
    if (capture == null) return;
    setState(() {
      _sending = true;
      _statusNote = 'Connecting to ${dev.name}…';
    });
    try {
      final item = await capture();
      if (item == null || item.streamUrl.trim().isEmpty) {
        if (mounted) setState(() => _statusNote = 'Nothing active to cast right now.');
        return;
      }
      final ok = await CastController.instance.castMedia(dev, item);
      if (!mounted) return;
      if (ok) {
        widget.onCastStarted?.call();
        setState(() => _statusNote = 'Casting to ${dev.name}. Use controls below to steer playback.');
      } else {
        setState(() => _statusNote = CastController.instance.lastError.value ?? 'Could not start cast on ${dev.name}.');
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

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

  static String _clock(Duration d) {
    final sec = d.inSeconds < 0 ? 0 : d.inSeconds;
    final h = sec ~/ 3600;
    final m = ((sec % 3600) ~/ 60).toString().padLeft(h > 0 ? 2 : 1, '0');
    final s = (sec % 60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final cast = CastController.instance;
    final disc = CastDiscovery.instance;
    return Padding(
      padding: const EdgeInsets.all(22),
      child: ListenableBuilder(
        listenable: Listenable.merge([
          widget.node.peers,
          widget.node.config,
          disc.devices,
          disc.scanning,
          cast.activeDevice,
          cast.connectionState,
          cast.status,
        ]),
        builder: (context, _) {
          final cfg = widget.node.config.value;
          final now = DateTime.now().millisecondsSinceEpoch;
          final onlinePeers = widget.castOnly
              ? const <LanPeerInfo>[]
              : [
                  for (final p in widget.node.peers.value)
                    if (p.isOnline(now, ttl: const Duration(minutes: 2)) || p.manual) p,
                ];
          final castDevices = disc.devices.value;
          final activeCast = cast.activeDevice.value;
          final castConn = cast.connectionState.value;
          final castStatus = cast.status.value;

          return SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      activeCast != null ? Icons.cast_connected_rounded : Icons.cast_rounded,
                      size: 22,
                      color: activeCast != null ? VyseColors.accent : null,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        widget.castOnly ? tr('Cast to TV') : tr('Cast & Devices'),
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                      ),
                    ),
                    if (widget.captureCastMedia != null)
                      IconButton(
                        tooltip: tr('Rescan TVs'),
                        visualDensity: VisualDensity.compact,
                        onPressed: disc.scanning.value ? null : () => unawaited(disc.startScan()),
                        icon: disc.scanning.value
                            ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.refresh_rounded, size: 19),
                      ),
                    Pressable(
                      tooltip: tr('Close'),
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
                const SizedBox(height: 6),
                Text(
                  widget.castOnly
                      ? 'Send playback to Chromecast, Google TV, or DLNA receivers on the same Wi-Fi.'
                      : 'Cast to Chromecast/DLNA TVs or hand off playback to another paired VyseTV device.',
                  style: TextStyle(fontSize: 13, color: VyseColors.textDim),
                ),

                if (activeCast != null) ...[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: VyseColors.bg.withValues(alpha: .72),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: VyseColors.accent.withValues(alpha: .5)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          Icon(Icons.cast_connected_rounded, size: 18, color: VyseColors.accent),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              castConn == CastConnectionState.connecting
                                  ? 'Connecting to ${activeCast.name}…'
                                  : 'Casting to ${activeCast.name}',
                              style: const TextStyle(fontWeight: FontWeight.w800),
                            ),
                          ),
                          Text(
                            activeCast.protocol.label,
                            style: TextStyle(fontSize: 11.5, color: VyseColors.textDim, fontWeight: FontWeight.w600),
                          ),
                        ]),
                        if (castStatus.mediaTitle.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(castStatus.mediaTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: VyseColors.textDim)),
                        ],
                        if (castStatus.duration > Duration.zero) ...[
                          const SizedBox(height: 8),
                          Row(children: [
                            Text(_clock(castStatus.position), style: TextStyle(fontSize: 11.5, color: VyseColors.textDim)),
                            Expanded(
                              child: Slider(
                                value: (castStatus.position.inMilliseconds / castStatus.duration.inMilliseconds).clamp(0.0, 1.0),
                                onChanged: (v) {
                                  final target = Duration(milliseconds: (castStatus.duration.inMilliseconds * v).round());
                                  unawaited(cast.seek(target));
                                },
                              ),
                            ),
                            Text(_clock(castStatus.duration), style: TextStyle(fontSize: 11.5, color: VyseColors.textDim)),
                          ]),
                        ] else
                          const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            PillButton(
                              label: castStatus.isPlaying ? 'Pause' : 'Play',
                              icon: castStatus.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                              primary: true,
                              onTap: () => unawaited(cast.togglePlayPause()),
                            ),
                            PillButton(
                              label: '-15s',
                              icon: Icons.replay_10_rounded,
                              onTap: () => unawaited(cast.seekBy(const Duration(seconds: -15))),
                            ),
                            PillButton(
                              label: '+15s',
                              icon: Icons.forward_10_rounded,
                              onTap: () => unawaited(cast.seekBy(const Duration(seconds: 15))),
                            ),
                            PillButton(
                              label: castStatus.muted ? 'Unmute' : 'Mute',
                              icon: castStatus.muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                              onTap: () => unawaited(cast.setMuted(!castStatus.muted)),
                            ),
                            PillButton(
                              label: 'Disconnect',
                              icon: Icons.stop_rounded,
                              onTap: () => unawaited(cast.disconnect(stopMedia: true)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(children: [
                          Icon(Icons.volume_down_rounded, size: 18, color: VyseColors.textDim),
                          Expanded(
                            child: Slider(
                              value: castStatus.volume.clamp(0.0, 1.0),
                              onChanged: (v) => unawaited(cast.setVolume(v)),
                            ),
                          ),
                          Icon(Icons.volume_up_rounded, size: 18, color: VyseColors.textDim),
                        ]),
                      ],
                    ),
                  ),
                ],

                if (widget.captureCastMedia != null) ...[
                  const SizedBox(height: 16),
                  Row(children: [
                    Text(
                      'CHROMECAST & DLNA RECEIVERS',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.1, color: VyseColors.textDim),
                    ),
                    const Spacer(),
                    if (disc.scanning.value)
                      Text(tr('Scanning…'), style: TextStyle(fontSize: 11.5, color: VyseColors.accent)),
                  ]),
                  const SizedBox(height: 8),
                  if (castDevices.isEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: VyseColors.bg.withValues(alpha: .4),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: VyseColors.stroke),
                      ),
                      child: Text(
                        disc.scanning.value
                            ? 'Searching your local network for Chromecast and DLNA TVs…'
                            : 'No Chromecast or DLNA receivers found yet. Ensure both devices share the same Wi-Fi and tap Refresh.',
                        style: TextStyle(fontSize: 13, color: VyseColors.textDim),
                      ),
                    )
                  else
                    for (final d in castDevices)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Pressable(
                          onTap: _sending ? null : () => unawaited(_castTo(d)),
                          builder: (_, hovered, _) => Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              color: hovered ? VyseColors.surfaceHi : VyseColors.bg.withValues(alpha: .45),
                              border: Border.all(
                                color: activeCast?.id == d.id || hovered ? VyseColors.accent : VyseColors.stroke,
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  d.protocol == CastProtocol.chromecast ? Icons.cast_rounded : Icons.tv_rounded,
                                  size: 22,
                                  color: VyseColors.accent,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(d.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                                      Text(d.subtitle, style: TextStyle(fontSize: 12, color: VyseColors.textDim)),
                                    ],
                                  ),
                                ),
                                Icon(
                                  activeCast?.id == d.id ? Icons.check_circle_rounded : Icons.arrow_forward_rounded,
                                  size: 18,
                                  color: activeCast?.id == d.id ? VyseColors.accent : null,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                ],

                if (!widget.castOnly) ...[
                  const SizedBox(height: 14),
                  Text(
                    'VYSETV DEVICES (LAN BUBBLE)',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.1, color: VyseColors.textDim),
                  ),
                  const SizedBox(height: 8),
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
                          Text(tr('Controlling {device}', {'device': _remotePeer!.deviceName}), style: const TextStyle(fontWeight: FontWeight.w700)),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              PillButton(
                                label: _remotePlaying ? tr('Pause') : tr('Play'),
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
                    const SizedBox(height: 10),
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
                        cfg.paired
                            ? 'No other paired VyseTV devices are awake right now.'
                            : 'Pair VyseTV devices in Settings > LAN Sync for companion app handoff.',
                        style: TextStyle(fontSize: 13, color: VyseColors.textDim),
                      ),
                    )
                  else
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
                if (_statusNote != null) ...[
                  const SizedBox(height: 12),
                  Text(_statusNote!, style: TextStyle(fontSize: 12.5, color: VyseColors.textSoft)),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
