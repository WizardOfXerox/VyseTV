import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../../core/theme.dart';
import '../../core/tv_theme.dart';
import '../../data/lan_sync/lan_bubble_sync.dart';
import '../../data/lan_sync/lan_sync_models.dart';
import '../../widgets/common.dart';
import '../../widgets/m3.dart';

/// Reusable settings panel for household LAN Bubble Sync (desktop, phone, and TV D-pad ready).
class LanSyncSettingsView extends StatefulWidget {
  const LanSyncSettingsView({super.key, this.node});

  final LanBubbleNode? node;

  @override
  State<LanSyncSettingsView> createState() => _LanSyncSettingsViewState();
}

class _LanSyncSettingsViewState extends State<LanSyncSettingsView> {
  late final LanBubbleNode _sync = widget.node ?? LanBubbleSync.instance;
  final _nameCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();
  final _manualCtrl = TextEditingController();
  String? _localIp;
  String? _feedback;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl.text = _sync.identity.value.deviceName;
    unawaited(_refreshLocalIp());
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _tokenCtrl.dispose();
    _manualCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshLocalIp() async {
    final ip = await LanBubbleNode.firstLocalIPv4();
    if (mounted) setState(() => _localIp = ip);
  }

  Future<void> _createBubble() async {
    setState(() {
      _busy = true;
      _feedback = null;
    });
    try {
      final token = await _sync.createBubble();
      await Clipboard.setData(ClipboardData(text: token.encode()));
      if (!mounted) return;
      setState(() => _feedback = 'Created household bubble & copied pairing link to clipboard.');
    } catch (e) {
      if (mounted) setState(() => _feedback = 'Could not create bubble: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyInvite() async {
    final token = await _sync.buildInviteToken();
    if (token == null) return;
    await Clipboard.setData(ClipboardData(text: token.encode()));
    if (mounted) setState(() => _feedback = 'Pairing link copied to clipboard.');
  }

  Future<void> _joinWithToken() async {
    final parsed = LanPairingToken.parse(_tokenCtrl.text);
    if (parsed == null) {
      setState(() => _feedback = 'Invalid pairing link. Paste a vysetv://bubble?... invite.');
      return;
    }
    setState(() {
      _busy = true;
      _feedback = null;
    });
    try {
      await _sync.joinBubble(parsed);
      _tokenCtrl.clear();
      if (mounted) setState(() => _feedback = 'Joined bubble ${parsed.bubbleId}.');
    } catch (e) {
      if (mounted) setState(() => _feedback = 'Could not join bubble: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addManualPeer() async {
    try {
      await _sync.addManualPeer(_manualCtrl.text);
      _manualCtrl.clear();
      if (mounted) setState(() => _feedback = 'Saved manual peer endpoint.');
    } catch (e) {
      if (mounted) setState(() => _feedback = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        _sync.config,
        _sync.identity,
        _sync.peers,
        _sync.status,
        _sync.lastSyncMs,
      ]),
      builder: (context, _) {
        final cfg = _sync.config.value;
        final id = _sync.identity.value;
        final peers = _sync.peers.value;
        final now = DateTime.now().millisecondsSinceEpoch;
        final listenPort = _sync.httpPort > 0 ? _sync.httpPort : cfg.preferredPort;
        final localEndpoint = _localIp != null ? '$_localIp:$listenPort' : 'Port $listenPort';

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _LanSection(
              title: 'LAN Bubble Sync',
              subtitle:
                  'Sync watch progress, libraries, and settings across your home network with no 24/7 PC server. Devices leaving the LAN keep working offline and merge back on return.',
              children: [
                _LanRow(
                  title: 'Enable LAN Bubble Sync',
                  subtitle: _sync.status.value,
                  trailing: _LanSwitch(value: cfg.enabled, onChanged: (v) => unawaited(_sync.setEnabled(v))),
                ),
                _LanRow(
                  title: 'Auto-discover devices on Wi-Fi',
                  subtitle:
                      'Broadcasts anonymized bubble heartbeats on UDP ${LanBubbleNode.defaultDiscoveryPort}. Off still supports manual IP peers for isolated TVs.',
                  trailing: _LanSwitch(value: cfg.autoDiscovery, onChanged: (v) => unawaited(_sync.setAutoDiscovery(v))),
                ),
                _LanRow(
                  title: 'This device',
                  subtitle: '${id.deviceName} · ${id.platform} · $localEndpoint (Clock #${_sync.lamport})',
                  below: Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: 240,
                        child: TextField(
                          controller: _nameCtrl,
                          decoration: const InputDecoration(labelText: 'Device name', isDense: true),
                        ),
                      ),
                      PillButton(
                        label: 'Save Name',
                        icon: Icons.check_rounded,
                        onTap: () => unawaited(_sync.setDeviceName(_nameCtrl.text)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            _LanSection(
              title: cfg.paired ? 'Household Bubble (${cfg.bubbleId})' : 'Pair a Household Bubble',
              subtitle: cfg.paired
                  ? 'All paired devices share one encrypted LAN key and merge deltas automatically by profile.'
                  : 'Create a bubble on your first device, then paste its vysetv://bubble link on your other phones, PCs, and TVs.',
              children: [
                if (!cfg.paired)
                  _LanRow(
                    title: 'Start a new bubble',
                    subtitle: 'Generates a fresh LAN secret key on this device and starts listening for household peers.',
                    below: PillButton(
                      label: 'Create Bubble',
                      icon: Icons.add_link_rounded,
                      primary: true,
                      onTap: _busy ? null : _createBubble,
                    ),
                  )
                else
                  _LanRow(
                    title: 'Invite another device',
                    subtitle: 'Share or paste the pairing link on another VyseTV device in your LAN.',
                    below: Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        PillButton(
                          label: 'Copy Pair Link',
                          icon: Icons.copy_rounded,
                          primary: true,
                          onTap: _copyInvite,
                        ),
                        PillButton(
                          label: 'Sync All Now',
                          icon: Icons.sync_rounded,
                          onTap: () => unawaited(_sync.syncAllPeers()),
                        ),
                        PillButton(
                          label: 'Leave Bubble',
                          icon: Icons.link_off_rounded,
                          onTap: () => unawaited(_sync.leaveBubble()),
                        ),
                      ],
                    ),
                  ),
                _LanRow(
                  title: cfg.paired ? 'Switch to another bubble' : 'Join an existing bubble',
                  below: Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: 240,
                        child: TextField(
                          controller: _tokenCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Paste vysetv://bubble?... invite',
                            isDense: true,
                          ),
                        ),
                      ),
                      PillButton(
                        label: 'Join Bubble',
                        icon: Icons.login_rounded,
                        onTap: _busy ? null : _joinWithToken,
                      ),
                    ],
                  ),
                ),
                if (_feedback != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Text(_feedback!, style: TextStyle(color: VyseColors.textSoft, fontSize: 12.5)),
                  ),
              ],
            ),
            _LanSection(
              title: 'Bubble Peers (${peers.length})',
              subtitle: 'Add a manual IP:port if your Smart TV or router blocks UDP multicast.',
              children: [
                if (peers.isEmpty)
                  const _LanRow(
                    title: 'No household peers discovered yet',
                    subtitle: 'Open VyseTV on another paired device on the same Wi-Fi/LAN or add its IP:port below.',
                  )
                else
                  for (final p in peers)
                    _LanRow(
                      title: '${p.deviceName} (${p.platform})',
                      subtitle: '${p.endpoint} · ${p.isOnline(now) ? 'In bubble' : 'Outside bubble'} · Clock #${p.lamport}',
                      below: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          PillButton(
                            label: 'Sync',
                            icon: Icons.sync_rounded,
                            onTap: () => unawaited(_sync.syncWithPeer(p)),
                          ),
                          if (p.manual)
                            PillButton(
                              label: 'Remove',
                              icon: Icons.close_rounded,
                              onTap: () => unawaited(_sync.removeManualPeer(p.endpoint)),
                            ),
                        ],
                      ),
                    ),
                _LanRow(
                  title: 'Add manual TV / LAN IP',
                  below: Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: 240,
                        child: TextField(
                          controller: _manualCtrl,
                          decoration: const InputDecoration(
                            labelText: 'host:port (e.g. 192.168.1.50:47832)',
                            isDense: true,
                          ),
                        ),
                      ),
                      PillButton(
                        label: 'Add & Sync',
                        icon: Icons.add_rounded,
                        onTap: _addManualPeer,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _LanSection extends StatelessWidget {
  const _LanSection({required this.title, required this.children, this.subtitle});
  final String title;
  final String? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 34),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: tvLook
              ? Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600)
              : const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: -.4),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 5),
          Text(subtitle!, style: TextStyle(fontSize: 13, color: VyseColors.textDim)),
        ],
        const SizedBox(height: 14),
        Container(
          decoration: BoxDecoration(
            color: VyseColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: VyseColors.stroke),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) Divider(height: 1, thickness: 1, color: VyseColors.stroke),
                children[i],
              ],
            ],
          ),
        ),
      ],
    ),
  );
}

class _LanRow extends StatelessWidget {
  const _LanRow({required this.title, this.subtitle, this.trailing, this.below});
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget? below;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  if (subtitle != null) ...[
                    const SizedBox(height: 4),
                    Text(subtitle!, style: TextStyle(fontSize: 13, color: VyseColors.textDim, height: 1.35)),
                  ],
                ],
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 14), trailing!],
          ],
        ),
        if (below != null) ...[const SizedBox(height: 12), below!],
      ],
    ),
  );
}

class _LanSwitch extends StatelessWidget {
  const _LanSwitch({required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => classicLook
      ? Pressable(
          onTap: () => onChanged(!value),
          builder: (context, hovered, _) => AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: 48,
            height: 28,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              color: value ? VyseColors.accent : VyseColors.ink.withValues(alpha: hovered ? .22 : .14),
            ),
            child: AnimatedAlign(
              duration: const Duration(milliseconds: 200),
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(
                width: 22,
                height: 22,
                decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
              ),
            ),
          ),
        )
      : M3Switch(value: value, onChanged: onChanged);
}
