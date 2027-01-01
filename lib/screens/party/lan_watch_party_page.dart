import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/lan_sync/lan_bubble_sync.dart';
import '../../data/party/lan_watch_party.dart';
import '../../widgets/ambient.dart';
import '../../widgets/common.dart';
import '../../widgets/section_chrome.dart';
import '../player/player_page.dart' show PlayerEpisode, openPlayer;
import '../profile/profile_page.dart';

/// Server-free LAN Watch Party home shown in the Party tab when no PocketBase cloud server
/// is configured. Uses paired Bubble LAN Sync devices (Wi-Fi, Tailscale, or ZeroTier).
class LanWatchPartyHome extends StatefulWidget {
  const LanWatchPartyHome({super.key});

  @override
  State<LanWatchPartyHome> createState() => _LanWatchPartyHomeState();
}

class _LanWatchPartyHomeState extends State<LanWatchPartyHome> {
  final _nameCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  bool _everyoneControls = true;
  bool _busy = false;

  late final _listenable = Listenable.merge([
    LanWatchParty.instance.current,
    LanWatchParty.instance.rooms,
    LanBubbleSync.instance.peers,
    LanBubbleSync.instance.config,
  ]);

  @override
  void initState() {
    super.initState();
    LanWatchParty.instance.start();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await LanWatchParty.instance.createRoom(
        name: _nameCtrl.text.trim(),
        everyoneControls: _everyoneControls,
      );
      _nameCtrl.clear();
    } catch (e) {
      if (mounted) {
        showToast(context, ownText('$e', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _join(LanPartyRoom room) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await LanWatchParty.instance.joinRoom(room);
    } catch (e) {
      if (mounted) {
        showToast(context, ownText('$e', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _joinCode() async {
    final code = _codeCtrl.text.trim().toUpperCase();
    if (code.isEmpty) return;
    final room = LanWatchParty.instance.rooms.value.where((r) => r.code == code).firstOrNull;
    if (room == null) {
      showToast(context, Text(tr('No room with that code was found on your LAN yet'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.info_outline_rounded);
      return;
    }
    await _join(room);
    _codeCtrl.clear();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _listenable,
    builder: (context, _) {
      final active = LanWatchParty.instance.current.value;
      if (active != null) return LanPartyRoomView(room: active);

      final paired = LanBubbleSync.instance.config.value.paired;
      final peers = LanBubbleSync.instance.peers.value;
      final rooms = LanWatchParty.instance.rooms.value;
      final phone = Layout.isPhone(context);
      final inset = phone ? 16.0 : Layout.inset(context);
      final top = Layout.windowChrome(context) + (phone ? 12 : 28);

      return Material(
        color: Ambient.base(context),
        child: SingleChildScrollView(
          padding: EdgeInsetsDirectional.fromSTEB(inset, top, pageRight(context), pageBottom(context)),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 880),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: VyseColors.accent.withValues(alpha: .16),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(Icons.groups_rounded, color: VyseColors.accent, size: 26),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(tr('LAN Watch Party'), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 2),
                            Text(
                              paired
                                  ? tr('No cloud server needed · {n} paired device(s) online on your LAN', {'n': '${peers.length}'})
                                  : tr('Pair your devices in LAN Sync first (works on Wi-Fi, Tailscale, or ZeroTier)'),
                              style: TextStyle(fontSize: 13, color: VyseColors.textDim),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (!paired) ...[
                    const SizedBox(height: 18),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: VyseColors.surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: VyseColors.accent.withValues(alpha: .35)),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.devices_rounded, color: VyseColors.accent),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              tr('LAN Watch Party uses your authenticated Bubble LAN Sync pairing to sync playback and room chat directly between your PC, phone, and tablet.'),
                              style: TextStyle(fontSize: 13, color: VyseColors.textDim, height: 1.4),
                            ),
                          ),
                          const SizedBox(width: 10),
                          FilledButton(
                            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ProfilePage())),
                            child: Text(tr('Open Settings')),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 22),
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: VyseColors.surface,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: Colors.white.withValues(alpha: .08)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tr('Start a room'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _nameCtrl,
                                textInputAction: TextInputAction.done,
                                onSubmitted: (_) => _create(),
                                decoration: InputDecoration(
                                  hintText: tr('Room name (e.g. Living Room Movie Night)'),
                                  filled: true,
                                  fillColor: Colors.black.withValues(alpha: .25),
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            FilledButton.icon(
                              onPressed: _busy ? null : _create,
                              icon: const Icon(Icons.add_rounded, size: 18),
                              label: Text(tr('Create')),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        SwitchListTile(
                          value: _everyoneControls,
                          onChanged: (v) => setState(() => _everyoneControls = v),
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: Text(tr('Anyone in the room can play, pause, and seek'), style: const TextStyle(fontSize: 13.5)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: VyseColors.surface,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: Colors.white.withValues(alpha: .08)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tr('Join by code'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _codeCtrl,
                                textCapitalization: TextCapitalization.characters,
                                onSubmitted: (_) => _joinCode(),
                                decoration: InputDecoration(
                                  hintText: tr('6-character code'),
                                  filled: true,
                                  fillColor: Colors.black.withValues(alpha: .25),
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            OutlinedButton(
                              onPressed: _busy ? null : _joinCode,
                              child: Text(tr('Join')),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  Text(tr('Rooms on your LAN'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 10),
                  if (rooms.isEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: VyseColors.surface.withValues(alpha: .6),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.white.withValues(alpha: .06)),
                      ),
                      child: Text(
                        tr('No active rooms yet. Start one above or open any title and tap Watch Party.'),
                        style: TextStyle(fontSize: 13, color: VyseColors.textDim),
                      ),
                    )
                  else
                    for (final r in rooms)
                      Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: VyseColors.surface,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: Colors.white.withValues(alpha: .08)),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(r.name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                                  const SizedBox(height: 3),
                                  Text(
                                    '${r.hostDeviceName} · ${r.members.length} in room · ${r.code}${r.watch == null ? '' : ' · ${r.watch!.media.shown}'}',
                                    style: TextStyle(fontSize: 12.5, color: VyseColors.textDim),
                                  ),
                                ],
                              ),
                            ),
                            FilledButton(
                              onPressed: _busy ? null : () => _join(r),
                              child: Text(tr('Join')),
                            ),
                          ],
                        ),
                      ),
                  const SizedBox(height: 14),
                  Text(
                    tr('Note: Cloud Party features (friends, DMs, internet rooms, and LiveKit voice chat) require a PocketBase account server in server_config.dart.'),
                    style: TextStyle(fontSize: 12, color: VyseColors.textDim),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class LanPartyRoomView extends StatefulWidget {
  const LanPartyRoomView({super.key, required this.room});
  final LanPartyRoom room;

  @override
  State<LanPartyRoomView> createState() => _LanPartyRoomViewState();
}

class _LanPartyRoomViewState extends State<LanPartyRoomView> {
  final _chatCtrl = TextEditingController();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _chatCtrl.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _chatCtrl.text.trim();
    if (text.isEmpty) return;
    _chatCtrl.clear();
    await LanWatchParty.instance.sendChat(text);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  void _openSyncedTitle(LanWatchState w) {
    final ep = w.episode == null
        ? null
        : PlayerEpisode(season: w.season ?? 1, number: w.episode!, name: w.episodeName);
    unawaited(openPlayer(context, w.media, episode: ep));
  }

  String _fmt(double sec) {
    final total = sec.round().clamp(0, 864000);
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    return h > 0
        ? '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}'
        : '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.room;
    final w = r.watch;
    final canCtrl = LanWatchParty.instance.canControl;
    final phone = Layout.isPhone(context);
    final inset = phone ? 16.0 : Layout.inset(context);
    final top = Layout.windowChrome(context) + (phone ? 12 : 24);

    return Material(
      color: Ambient.base(context),
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(inset, top, pageRight(context), pageBottom(context)),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 920),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(r.name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              _Pill(icon: Icons.tag_rounded, label: r.code),
                              _Pill(
                                icon: Icons.people_rounded,
                                label: r.members.map((m) => m.displayName.isEmpty ? m.deviceName : m.displayName).join(', '),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: LanWatchParty.instance.leaveRoom,
                      icon: const Icon(Icons.logout_rounded, size: 17),
                      label: Text(r.isHost(LanWatchParty.instance.myDeviceId) ? tr('Close') : tr('Leave')),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: VyseColors.surface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: Colors.white.withValues(alpha: .08)),
                  ),
                  child: w == null
                      ? Text(
                          tr('Nothing playing yet. Open any movie or episode and tap Watch Party to sync it with everyone in this room.'),
                          style: TextStyle(fontSize: 13.5, color: VyseColors.textDim),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(w.playing ? Icons.play_circle_fill_rounded : Icons.pause_circle_filled_rounded, color: VyseColors.accent, size: 30),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(w.media.shown, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                                      Text(
                                        '${w.playing ? tr('Playing') : tr('Paused')} · ${_fmt(w.expectedPositionSeconds())}${w.episode == null ? '' : ' · S${w.season ?? 1} E${w.episode}'}',
                                        style: TextStyle(fontSize: 12.5, color: VyseColors.textDim),
                                      ),
                                    ],
                                  ),
                                ),
                                FilledButton.icon(
                                  onPressed: () => _openSyncedTitle(w),
                                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                                  label: Text(tr('Open video')),
                                ),
                              ],
                            ),
                            if (canCtrl) ...[
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  OutlinedButton.icon(
                                    onPressed: () => LanWatchParty.instance.broadcastWatch(
                                      w.copyWith(positionSec: (w.expectedPositionSeconds() - 10).clamp(0, 864000)),
                                    ),
                                    icon: const Icon(Icons.replay_10_rounded, size: 17),
                                    label: const Text('-10s'),
                                  ),
                                  FilledButton.tonalIcon(
                                    onPressed: () => LanWatchParty.instance.broadcastWatch(
                                      w.copyWith(positionSec: w.expectedPositionSeconds(), playing: !w.playing),
                                    ),
                                    icon: Icon(w.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 18),
                                    label: Text(w.playing ? tr('Pause all') : tr('Play all')),
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: () => LanWatchParty.instance.broadcastWatch(
                                      w.copyWith(positionSec: w.expectedPositionSeconds() + 10),
                                    ),
                                    icon: const Icon(Icons.forward_10_rounded, size: 17),
                                    label: const Text('+10s'),
                                  ),
                                  TextButton.icon(
                                    onPressed: LanWatchParty.instance.stopWatching,
                                    icon: const Icon(Icons.stop_rounded, size: 17),
                                    label: Text(tr('Clear')),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                ),
                const SizedBox(height: 14),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: VyseColors.surface,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: Colors.white.withValues(alpha: .08)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tr('Room chat'), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 10),
                        Expanded(
                          child: ValueListenableBuilder<List<LanPartyChatMessage>>(
                            valueListenable: LanWatchParty.instance.chat,
                            builder: (context, msgs, _) {
                              if (msgs.isEmpty) {
                                return Center(
                                  child: Text(tr('Say hi to everyone in the room'), style: TextStyle(fontSize: 13, color: VyseColors.textDim)),
                                );
                              }
                              return ListView.builder(
                                controller: _scroll,
                                itemCount: msgs.length,
                                itemBuilder: (_, i) {
                                  final m = msgs[i];
                                  final mine = m.senderId == LanWatchParty.instance.myDeviceId;
                                  return Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: Align(
                                      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                        decoration: BoxDecoration(
                                          color: mine ? VyseColors.accent.withValues(alpha: .2) : Colors.white.withValues(alpha: .07),
                                          borderRadius: BorderRadius.circular(12),
                                        ),
                                        child: Column(
                                          crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                                          children: [
                                            Text(m.senderName, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: VyseColors.textDim)),
                                            const SizedBox(height: 2),
                                            Text(m.body, style: const TextStyle(fontSize: 13.5)),
                                          ],
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _chatCtrl,
                                onSubmitted: (_) => _send(),
                                decoration: InputDecoration(
                                  hintText: tr('Message room…'),
                                  filled: true,
                                  fillColor: Colors.black.withValues(alpha: .25),
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            IconButton.filled(
                              onPressed: _send,
                              icon: const Icon(Icons.send_rounded, size: 18),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: .08),
      borderRadius: BorderRadius.circular(999),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: VyseColors.textDim),
        const SizedBox(width: 5),
        Text(label, style: TextStyle(fontSize: 11.5, color: VyseColors.textDim, fontWeight: FontWeight.w600)),
      ],
    ),
  );
}
