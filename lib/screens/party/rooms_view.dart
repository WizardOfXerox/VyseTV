import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/lang.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../data/account/account.dart';
import '../../data/party/friends.dart';
import '../../data/party/rooms.dart';
import '../../widgets/common.dart';
import 'party_widgets.dart';
import 'room_page.dart';
import '../../widgets/liquid.dart';
import '../../core/look.dart';

/// Opens your room in the current tab (or goes back to it when it's open there already). Being in
/// a room means being in its voice call, so the page connects it. [theater]: the watch party
/// fills the window.
Future<void> openRoom(NavigatorState nav, {bool theater = false}) async {
  if (theater) RoomPage.theater.value = true;
  if (RoomPage.isOpenIn(nav)) {
    nav.popUntil((r) => r.settings.name == 'room');
    return;
  }
  await nav.push(
    ShellRoute(
      settings: const RouteSettings(name: 'room'),
      child: const RoomPage(),
    ),
  );
}

void _error(BuildContext context, Object e) => showToast(
  context,
  ownText(Account.describe(e), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
  icon: Icons.error_outline_rounded,
);

/// The rooms, Discord-style: one line per room (its name, who's in it underneath), yours on top.
/// A panel beside the page on wide screens ([panel]), a plain list in the page otherwise.
class PartyRoomsPanel extends StatelessWidget {
  const PartyRoomsPanel({super.key, this.panel = false, this.topPadding = 0, this.above});
  final bool panel;
  final double topPadding;

  /// Beside the page ([panel]): what comes above the rooms in the same scroll (the lounges).
  final Widget? above;

  static Color get _bg => VyseColors.bg;

  Future<void> _join(BuildContext context, PartyRoom r) async {
    final nav = Navigator.of(context);
    if (r.imIn) return openRoom(nav);
    try {
      if (await Rooms.join(r.id) != null) await openRoom(nav);
    } catch (e) {
      if (context.mounted) _error(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([Rooms.mine, Rooms.public, Friends.lists]),
    builder: (context, _) {
      final mine = Rooms.mine.value;
      final blocked = Friends.lists.value.blockedIds;
      final rooms = [
        ?mine,
        ...Rooms.public.value.where((r) => r.id != mine?.id && !blocked.contains(r.owner)),
      ];
      final header = Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(8, 4, 0, 6),
        child: Row(
          children: [
            Expanded(
              child: Text(
                tr('Rooms  {n}', {'n': rooms.length}),
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: tracking(.7), color: VyseColors.textDim),
              ),
            ),
            IconButton(
              tooltip: tr('Join with an invite code'),
              visualDensity: VisualDensity.compact,
              onPressed: () => showJoinCodeDialog(context),
              icon: Icon(Icons.vpn_key_outlined, size: 18, color: VyseColors.textDim),
            ),
            IconButton(
              tooltip: tr('Create a room'),
              visualDensity: VisualDensity.compact,
              onPressed: () => showCreateRoomDialog(context),
              icon: Icon(Icons.add_rounded, size: 22, color: VyseColors.text),
            ),
          ],
        ),
      );
      final rows = [
        for (final r in rooms) _RoomRow(room: r, onTap: () => _join(context, r)),
        if (rooms.isEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(8, 4, 8, 8),
            child: Text(
              tr('No rooms right now. Make one with + and your friends can hop in: voice, chat and watching together.'),
              style: TextStyle(fontSize: 12.5, height: 1.4, color: VyseColors.textFaint),
            ),
          ),
      ];
      if (!panel) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [header, ...rows]);
      }
      return Container(
        color: _bg,
        child: ListView(
          padding: EdgeInsets.fromLTRB(10, topPadding + 10, 10, 30),
          children: [if (above != null) ...[above!, const SizedBox(height: 14)], header, ...rows],
        ),
      );
    },
  );
}

/// A room's line: speaker (or lock), name, how full; what's on; then the people in it.
class _RoomRow extends StatelessWidget {
  const _RoomRow({required this.room, required this.onTap});
  final PartyRoom room;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final r = room;
    final mine = r.imIn;
    final full = r.full && !mine;
    final media = r.watch?['media'];
    final watching = media is Map ? media['title'] as String? : null;
    final music = media is Map && media['music'] == true;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Pressable(
        onTap: full ? null : onTap,
        tooltip: full ? tr('This room is full') : (mine ? tr('Open your room') : tr('Join: voice and chat')),
        builder: (context, hovered, _) => AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.fromLTRB(8, 7, 8, 7),
          decoration: Look.box(
            color: mine ? VyseColors.accent.withValues(alpha: hovered ? .2 : .14) : VyseColors.ink.withValues(alpha: hovered ? .06 : 0),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Opacity(
            opacity: full ? .5 : 1,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(r.private ? Icons.lock_rounded : Icons.volume_up_rounded, size: 17, color: mine ? VyseColors.accent : VyseColors.textDim),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ownText(
                        r.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ownText(
                      '${r.size}/${r.limit}',
                      style: TextStyle(fontSize: 11.5, color: VyseColors.textFaint, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
                if (watching != null)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: 25, top: 3),
                    child: Row(
                      children: [
                        Icon(music ? Icons.music_note_rounded : Icons.live_tv_rounded, size: 12, color: const Color(0xFF3DDC97)),
                        const SizedBox(width: 5),
                        Expanded(
                          child: ownText(
                            watching,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, color: Color(0xFF3DDC97), fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
                for (final m in r.members)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: 25, top: 5),
                    child: Row(
                      children: [
                        PartyAvatar(url: m.avatarUrl, name: m.name, size: 20),
                        const SizedBox(width: 7),
                        Flexible(
                          child: ownText(
                            m.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, color: VyseColors.textDim, fontWeight: FontWeight.w600),
                          ),
                        ),
                        if (m.owner) ...[const SizedBox(width: 4), const Icon(Icons.workspace_premium_rounded, size: 12, color: VyseColors.star)],
                        if (m.silenced) ...[const SizedBox(width: 4), const Icon(Icons.mic_off_rounded, size: 12, color: Color(0xFFFF8A8C))],
                      ],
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

// ───────────────────────── Create / join ─────────────────────────

Future<void> showCreateRoomDialog(BuildContext context) async {
  final nav = Navigator.of(context);
  final created = await showVyseDialog<bool>(context: context, barrierColor: Colors.black.withValues(alpha: .6), builder: (_) => const _CreateRoom());
  if (created == true) await openRoom(nav);
}

class _CreateRoom extends StatefulWidget {
  const _CreateRoom();

  @override
  State<_CreateRoom> createState() => _CreateRoomState();
}

class _CreateRoomState extends State<_CreateRoom> {
  final _name = TextEditingController();
  final _topic = TextEditingController();
  bool _private = false;
  int _limit = 6;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _name.dispose();
    _topic.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (_name.text.trim().isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await Rooms.create(name: _name.text.trim(), topic: _topic.text.trim(), private: _private, limit: _limit);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = Account.describe(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PartySheet(
    title: tr('Create a room'),
    subtitle: Rooms.mine.value != null ? tr("You'll leave {name}.", {'name': Rooms.mine.value!.name}) : tr('You can change all of this later.'),
    error: _error,
    action: tr('Create room'),
    busy: _busy,
    enabled: _name.text.trim().isNotEmpty,
    onAction: _create,
    children: [
      PartyField(controller: _name, label: tr('Name'), hint: tr('Movie night'), maxLength: 40, autofocus: true, onSubmit: _create),
      const SizedBox(height: 12),
      PartyField(controller: _topic, label: tr('Topic (optional)'), hint: tr('Dune, then Dune Part Two'), maxLength: 120, onSubmit: _create),
      const SizedBox(height: 16),
      Row(
        children: [
          for (final (priv, icon, title, body) in [
            (false, Icons.public_rounded, tr('Public'), tr('Listed for everyone')),
            (true, Icons.lock_rounded, tr('Private'), tr('Join with an invite code')),
          ]) ...[
            Expanded(
              child: Pressable(
                onTap: () => setState(() => _private = priv),
                builder: (context, hovered, _) => AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  padding: const EdgeInsets.all(12),
                  decoration: Look.box(
                    borderRadius: BorderRadius.circular(16),
                    color: VyseColors.ink.withValues(alpha: _private == priv ? .1 : (hovered ? .05 : .03)),
                  ),
                  child: Row(
                    children: [
                      Icon(icon, size: 20, color: _private == priv ? VyseColors.accent : VyseColors.textDim),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ownText(title, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
                            ownText(body, style: TextStyle(fontSize: 11.5, color: VyseColors.textDim)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (!priv) const SizedBox(width: 10),
          ],
        ],
      ),
      const SizedBox(height: 16),
      RoomSizeStepper(value: _limit, onChanged: (n) => setState(() => _limit = n)),
    ],
  );
}

/// How many people a room takes: 2 to 10.
class RoomSizeStepper extends StatelessWidget {
  const RoomSizeStepper({super.key, required this.value, required this.onChanged, this.least = 2});
  final int value;
  final ValueChanged<int> onChanged;
  final int least; // who's already in it

  @override
  Widget build(BuildContext context) {
    final low = least.clamp(2, PartyRoom.capacity);
    Widget step(IconData icon, int to, bool ok) => IconButton(
      onPressed: ok ? () => onChanged(to) : null,
      icon: Icon(icon, size: 20),
      color: VyseColors.text,
      disabledColor: VyseColors.textDim.withValues(alpha: .4),
    );
    return Row(
      children: [
        Expanded(child: Text(tr('People'), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800))),
        step(Icons.remove_rounded, value - 1, value > low),
        SizedBox(width: 64, child: Text(trn(value, 'Up to {n}', 'Up to {n}'), textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700))),
        step(Icons.add_rounded, value + 1, value < PartyRoom.capacity),
      ],
    );
  }
}

/// The owner changes how many people their room takes. Null: cancelled.
Future<int?> showRoomSizeDialog(BuildContext context, PartyRoom room) {
  var n = room.limit;
  return showVyseDialog<int>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => VyseAlertDialog(
        backgroundColor: VyseColors.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        title: Text(tr('Room size'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        content: SizedBox(width: 340, child: RoomSizeStepper(value: n, least: room.size, onChanged: (v) => set(() => n = v))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: VyseColors.accent, foregroundColor: VyseColors.onAccent),
            onPressed: () => Navigator.pop(ctx, n),
            child: Text(tr('Save'), style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    ),
  );
}

Future<void> showJoinCodeDialog(BuildContext context) async {
  final nav = Navigator.of(context);
  final joined = await showVyseDialog<bool>(context: context, barrierColor: Colors.black.withValues(alpha: .6), builder: (_) => const _JoinCode());
  if (joined == true) await openRoom(nav);
}

class _JoinCode extends StatefulWidget {
  const _JoinCode();

  @override
  State<_JoinCode> createState() => _JoinCodeState();
}

class _JoinCodeState extends State<_JoinCode> {
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _code.addListener(() => setState(() => _error = null));
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    if (_code.text.trim().length < 8 || _busy) return;
    setState(() => _busy = true);
    try {
      await Rooms.joinCode(_code.text);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = Account.describe(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PartySheet(
    title: tr('Join with a code'),
    subtitle: tr('Private rooms share an 8-character invite code.'),
    error: _error,
    action: tr('Join room'),
    busy: _busy,
    enabled: _code.text.trim().length >= 8,
    onAction: _join,
    children: [
      PartyField(
        controller: _code,
        label: tr('Invite code'),
        hint: 'ABCD2345',
        maxLength: 8,
        autofocus: true,
        onSubmit: _join,
        formatters: [FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9]')), _Upper()],
        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: 4),
      ),
    ],
  );
}

class _Upper extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) => newValue.copyWith(text: newValue.text.toUpperCase());
}

/// A small dialog: title, fields, error, and one main button.
/// A Party dialog: title, what it's about, its fields, Cancel and the action.
class PartySheet extends StatelessWidget {
  const PartySheet({
    super.key,
    required this.title,
    required this.subtitle,
    required this.children,
    required this.action,
    required this.onAction,
    required this.busy,
    required this.enabled,
    this.error,
  });
  final String title;
  final String subtitle;
  final List<Widget> children;
  final String action;
  final VoidCallback onAction;
  final bool busy;
  final bool enabled;
  final String? error;

  @override
  Widget build(BuildContext context) => VyseDialog(
    backgroundColor: VyseColors.surfaceHi,
    insetPadding: const EdgeInsets.all(20),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(26),
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 460),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 22, 24, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            ownText(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
            const SizedBox(height: 4),
            ownText(subtitle, style: TextStyle(fontSize: 13, color: VyseColors.textDim)),
            const SizedBox(height: 18),
            ...children,
            if (error != null) ...[
              const SizedBox(height: 12),
              ownText(
                error!,
                style: const TextStyle(fontSize: 13, color: Color(0xFFFF8A8C), fontWeight: FontWeight.w600),
              ),
            ],
            const SizedBox(height: 18),
            Row(
              children: [
                const Spacer(),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(tr('Cancel'), style: TextStyle(color: VyseColors.textDim)),
                ),
                const SizedBox(width: 6),
                FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
                  onPressed: enabled && !busy ? onAction : null,
                  child: busy
                      ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                      : ownText(action, style: const TextStyle(fontWeight: FontWeight.w800)),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

/// A labelled text box in a Party dialog.
class PartyField extends StatelessWidget {
  const PartyField({
    super.key,
    required this.controller,
    required this.label,
    required this.hint,
    required this.maxLength,
    required this.onSubmit,
    this.autofocus = false,
    this.formatters,
    this.style,
  });
  final TextEditingController controller;
  final String label;
  final String hint;
  final int maxLength;
  final VoidCallback onSubmit;
  final bool autofocus;
  final List<TextInputFormatter>? formatters;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsetsDirectional.only(start: 4, bottom: 6),
        child: ownText(
          label,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: VyseColors.textDim),
        ),
      ),
      TextField(
        onTapOutside: dismissKeyboard,
        controller: controller,
        autofocus: autofocus,
        maxLength: maxLength,
        inputFormatters: formatters,
        onSubmitted: (_) => onSubmit(),
        style: style ?? const TextStyle(fontSize: 14.5),
        cursorColor: VyseColors.accent,
        decoration: InputDecoration(
          counterText: '',
          hintText: hint,
          hintStyle: TextStyle(color: VyseColors.textFaint),
          filled: true,
          fillColor: VyseColors.ink.withValues(alpha: .05),
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(18),
            borderSide: BorderSide(color: VyseColors.ink.withValues(alpha: .06)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(18),
            borderSide: BorderSide(color: VyseColors.accent.withValues(alpha: .7), width: 1.5),
          ),
        ),
      ),
    ],
  );
}
