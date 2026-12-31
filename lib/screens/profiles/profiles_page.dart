import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../core/tv_theme.dart';
import '../../data/account/local_accounts.dart';
import '../../data/app_settings.dart';
import '../../data/lan_sync/lan_bubble_sync.dart';
import '../../data/profiles/profiles.dart';
import '../../dpad/dpad_root.dart' show backBindings;
import '../../dpad/dpad_traversal.dart';
import '../../dpad/input_mode_tracker.dart' show InputMode, InputModeTracker;
import '../../widgets/common.dart';
import '../shell/floating.dart' show FloatingLayer;
import '../shell/shell.dart' show AppShell;
import 'profile_switch.dart';
import '../../core/look.dart';
import '../../widgets/liquid.dart';

/// "Who's watching?": the profiles, up to five, as a row of pictures. OK on one watches as it:
/// another profile than the one in use is put in place while the app runs, and Home opens for
/// it. Manage profiles (or holding OK on one) names them, colours them and removes them.
///
/// [atStart]: shown as VyseTV opens; picking the profile in use (or Back) goes on to [then].
class WhoIsWatchingPage extends StatefulWidget {
  const WhoIsWatchingPage({super.key, this.atStart = false, this.then});
  final bool atStart;
  final Widget Function()? then;

  @override
  State<WhoIsWatchingPage> createState() => _WhoIsWatchingPageState();
}

class _WhoIsWatchingPageState extends State<WhoIsWatchingPage> {
  bool _manage = false;

  /// The profile being put in place, while it is.
  String? _switching;
  final _first = FocusNode(debugLabel: "Who's watching: the profile in use");

  @override
  void initState() {
    super.initState();
    unawaited(LocalAccounts.ensureLoaded());
    _focusFirst();
  }

  @override
  void dispose() {
    _first.dispose();
    super.dispose();
  }

  /// With a D-pad, the ring starts on the profile in use.
  void _focusFirst() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && InputModeTracker.currentMode == InputMode.keyboard && _first.canRequestFocus) _first.requestFocus();
  });

  /// The profiles to show: before a second one is made, just "you".
  List<Profile> get _profiles {
    final l = Profiles.list.value;
    if (l.isNotEmpty) return l;
    return [Profile(id: '', name: _youName, color: 0)];
  }

  String get _youName {
    final n = AppSettings.displayName.value.trim();
    return n.isEmpty || n == 'Guest' ? tr('You') : n;
  }

  static Route<void> _fade(Widget page) => PageRouteBuilder(
    transitionDuration: const Duration(milliseconds: 450),
    pageBuilder: (_, _, _) => page,
    transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: CurvedAnimation(parent: a, curve: Curves.easeOutCubic), child: child),
  );

  /// On as the profile in use: back where you were (from Settings), or the app (as it opens).
  void _goOn() {
    final next = widget.then;
    if (next == null) {
      Navigator.of(context).maybePop();
      return;
    }
    Navigator.of(context).pushReplacement(_fade(next()));
  }

  /// Home, built afresh for the profile now in place.
  void _home() {
    Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(_fade(const AppShell()), (_) => false);
    // (the floating player's layer goes with the old pages; the new ones put it back)
    WidgetsBinding.instance.addPostFrameCallback((_) => FloatingLayer.attach());
  }

  LocalAccountRecord? _accountPinRecordFor(Profile p) {
    final id = p.localAccountId.isNotEmpty
        ? p.localAccountId
        : (p.id.isEmpty || p.id == Profiles.active.value ? LanBubbleSync.instance.currentAccount?.id ?? '' : '');
    if (id.isEmpty) return null;
    final rec = LocalAccounts.byId(id);
    if (rec == null || !rec.hasPin || !rec.requirePinOnKnownDevices) return null;
    return rec;
  }

  Future<bool> _askPin(Profile p, {bool includeAccountPin = true}) async {
    if (p.hasPin) {
      final ok = await showVyseDialog<bool>(
        context: context,
        useRootNavigator: true,
        builder: (_) => _PinPromptDialog(profile: p),
      );
      if (ok != true) return false;
    }
    if (includeAccountPin) {
      final acct = _accountPinRecordFor(p);
      if (acct != null && mounted) {
        final ok = await showVyseDialog<bool>(
          context: context,
          useRootNavigator: true,
          builder: (_) => _PinPromptDialog(profile: p, accountRecord: acct),
        );
        if (ok != true) return false;
      }
    }
    return true;
  }

  Future<void> _pick(Profile p) async {
    if (_switching != null) return;
    if (_manage) return _edit(p);
    if (p.id.isEmpty || p.id == Profiles.active.value) {
      if (widget.atStart && !await _askPin(p)) return;
      if (!mounted) return;
      return _goOn();
    }
    if (!await _askPin(p) || !mounted) return;
    try {
      await _switchTo(p);
    } catch (e) {
      debugPrint('Profiles: switching: $e');
      if (!mounted) return;
      setState(() => _switching = null);
      showToast(context, Text(tr("Couldn't switch to {name}", {'name': p.name}), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
      return;
    }
    if (mounted) _home();
  }

  Future<void> _switchTo(Profile p) async {
    setState(() => _switching = p.name);
    final shown = DateTime.now();
    try {
      await switchProfile(p.id);
    } finally {
      // (long enough to read whose it is now; the swap itself takes a moment)
      final left = const Duration(milliseconds: 650) - DateTime.now().difference(shown);
      if (left > Duration.zero) await Future<void>.delayed(left);
    }
  }

  Future<void> _add() async {
    if (_switching != null) return;
    final res = await showVyseDialog<String>(context: context, useRootNavigator: true, builder: (_) => _ProfileDialog(youName: _youName));
    if (!mounted) return;
    if (res != null && res.startsWith('switch:')) {
      final targetId = res.substring(7);
      final target = Profiles.list.value.where((x) => x.id == targetId).firstOrNull;
      if (target != null) {
        await _switchTo(target);
        if (mounted) _home();
        return;
      }
    }
    setState(() {});
  }

  Future<void> _edit(Profile p) async {
    if (_switching != null) return;
    if (p.id.isEmpty) return _add(); // ("you", before there are profiles: make the first)
    if (!await _askPin(p) || !mounted) return;
    final did = await showVyseDialog<String>(context: context, useRootNavigator: true, builder: (_) => _ProfileDialog(profile: p, youName: _youName));
    if (!mounted) return;
    if (did == 'remove') await _remove(p);
    if (mounted) setState(() {});
  }

  /// Removes [p] (asked first, in its box). The one in use: another is put in place first.
  Future<void> _remove(Profile p) async {
    if (p.id != Profiles.active.value) {
      await Profiles.remove(p.id);
      return;
    }
    final other = Profiles.list.value.where((x) => x.id != p.id).firstOrNull;
    if (other == null) return;
    await _switchTo(other);
    await Profiles.remove(p.id);
    if (!mounted) return;
    setState(() {
      _switching = null;
      _manage = false;
    });
    if (widget.then == null) _home(); // (from Settings: Home for the profile now in use)
  }

  Future<void> _pickLanAccount(({String id, String username, String name, LocalAccountRecord? record, String? peerName, bool online}) acct) async {
    if (_switching != null || _manage) return;
    if (acct.record == null) {
      showToast(
        context,
        ownText(
          tr('Syncing @{username} from {device}…', {'username': acct.username, 'device': acct.peerName ?? tr('LAN peer')}),
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        icon: Icons.sync_rounded,
      );
      unawaited(LanBubbleSync.instance.syncAllPeers());
      return;
    }
    final ok = await showVyseDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (_) => _LanAccountPasswordDialog(record: acct.record!),
    );
    if (ok != true || !mounted) return;
    final keys = {for (final k in AppSettings.keys) if (!k.startsWith('profile.')) k};
    final created = await Profiles.addForLocalAccount(
      localAccountId: acct.record!.id,
      name: acct.record!.name.isNotEmpty ? acct.record!.name : acct.record!.username,
      color: Profiles.list.value.length % Profiles.colors.length,
      copySettings: true,
      settingKeys: keys,
      youName: _youName,
    );
    if (created == null || !mounted) return;
    await _switchTo(created);
    if (mounted) _home();
  }

  List<({String id, String username, String name, LocalAccountRecord? record, String? peerName, bool online})> _discoveredLanAccounts() {
    final linkedIds = {
      for (final p in Profiles.list.value)
        if (p.localAccountId.isNotEmpty) p.localAccountId,
    };
    final activeAcct = LanBubbleSync.instance.currentAccount;
    if (activeAcct != null) linkedIds.add(activeAcct.id);
    final onlineById = <String, String>{};
    final byId = <String, ({String id, String username, String name, LocalAccountRecord? record, String? peerName, bool online})>{};
    for (final p in LanBubbleSync.instance.peers.value) {
      final a = p.account;
      if (a == null || a.id.isEmpty) continue;
      onlineById[a.id] = p.deviceName;
      if (linkedIds.contains(a.id)) continue;
      byId[a.id] = (
        id: a.id,
        username: a.username,
        name: a.name.isNotEmpty ? a.name : '@${a.username}',
        record: LocalAccounts.byId(a.id),
        peerName: p.deviceName,
        online: true,
      );
    }
    for (final rec in LocalAccounts.all) {
      if (linkedIds.contains(rec.id)) continue;
      byId[rec.id] = (
        id: rec.id,
        username: rec.username,
        name: rec.name.isNotEmpty ? rec.name : '@${rec.username}',
        record: rec,
        peerName: onlineById[rec.id],
        online: onlineById.containsKey(rec.id),
      );
    }
    final out = byId.values.toList()
      ..sort((a, b) {
        if (a.online != b.online) return a.online ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final tv = tvLook;
    final size = phone ? 96.0 : (tv ? 140.0 : 128.0);
    return CallbackShortcuts(
      // Back: out of Manage profiles first; as VyseTV opens, on as the profile in use
      bindings: backBindings(() {
        if (_switching != null) return;
        if (_manage) {
          setState(() => _manage = false);
        } else {
          _goOn();
        }
      }),
      // (a Material, not a plain colour: it opens over the whole app, where nothing above it
      // gives the text its style)
      child: Material(
        color: VyseColors.bg,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // a soft light from above, in the theme's colour
            DecoratedBox(
              decoration: BoxDecoration(
              ),
            ),
            SafeArea(
              child: ListenableBuilder(
                listenable: Listenable.merge([Profiles.list, LocalAccounts.changes, LanBubbleSync.instance.peers]),
                builder: (context, _) {
                  final profiles = _profiles;
                  final lanAccounts = _discoveredLanAccounts();
                  final onlineIds = {
                    for (final p in LanBubbleSync.instance.peers.value)
                      if (p.account != null) p.account!.id,
                  };
                  final activeLocalAcct = LanBubbleSync.instance.currentAccount;
                  return Center(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.symmetric(horizontal: phone ? 18 : 48, vertical: tv ? 20 : 30),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SvgPicture.asset('assets/brand/vyse_helm.svg', width: phone ? 36 : (tv ? 42 : 46), height: phone ? 36 : (tv ? 42 : 46)),
                          SizedBox(height: phone ? 18 : (tv ? 14 : 26)),
                          ownText(
                            _manage ? tr('Manage profiles') : tr("Who's watching?"),
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: phone ? 28 : (tv ? 40 : 40), fontWeight: FontWeight.w800, letterSpacing: tracking(-1), color: VyseColors.text),
                          ),
                          const SizedBox(height: 10),
                          ownText(
                            _manage
                                ? tr('Pick a profile to rename it, change its colour or remove it')
                                : tr('Everyone gets their own Continue watching, lists, settings and connected services'),
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: tv ? 15 : 14, color: VyseColors.textDim, height: 1.35),
                          ),
                          if (!_manage && activeLocalAcct == null) ...[
                            const SizedBox(height: 6),
                            ownText(
                              tr('No account signed in — everything still syncs with your Bubble LAN devices'),
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 12.5, color: VyseColors.textFaint, height: 1.3),
                            ),
                          ],
                          SizedBox(height: phone ? 34 : (tv ? 34 : 46)),
                          DpadRail(
                            child: Wrap(
                              alignment: WrapAlignment.center,
                              spacing: phone ? 18 : (tv ? 34 : 30),
                              runSpacing: 24,
                              children: [
                                for (final p in profiles)
                                  _Tile(
                                    name: p.name,
                                    subtitle: p.localAccountId.isNotEmpty
                                        ? '@${LocalAccounts.byId(p.localAccountId)?.username ?? p.localAccountId}'
                                        : null,
                                    online: p.localAccountId.isNotEmpty && onlineIds.contains(p.localAccountId),
                                    color: Color(Profiles.colors[p.color % Profiles.colors.length]),
                                    size: size,
                                    inUse: p.id.isEmpty || p.id == Profiles.active.value,
                                    editing: _manage,
                                    locked: p.hasPin || _accountPinRecordFor(p) != null,
                                    focusNode: p.id.isEmpty || p.id == Profiles.active.value ? _first : null,
                                    onTap: () => _pick(p),
                                    onHold: () => _edit(p),
                                  ),
                                for (final (i, acct) in lanAccounts.indexed)
                                  _Tile(
                                    name: acct.name,
                                    subtitle: acct.username.isNotEmpty ? '@${acct.username}' : tr('LAN'),
                                    online: acct.online,
                                    color: Color(Profiles.colors[(profiles.length + i) % Profiles.colors.length]),
                                    size: size,
                                    onTap: () => _pickLanAccount(acct),
                                  ),
                                _Tile(name: tr('Add profile'), size: size, add: true, onTap: _add),
                              ],
                            ),
                          ),
                          SizedBox(height: phone ? 34 : (tv ? 30 : 46)),
                          DpadRail(
                            child: Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 12,
                              runSpacing: 12,
                              children: [
                                PillButton(
                                  icon: _manage ? Icons.check_rounded : Icons.edit_outlined,
                                  label: _manage ? tr('Done') : tr('Manage profiles'),
                                  onTap: () => setState(() => _manage = !_manage),
                                ),
                                if (_manage)
                                  ValueListenableBuilder<bool>(
                                    valueListenable: Profiles.ask,
                                    builder: (context, ask, _) => PillButton(
                                      icon: ask ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                                      label: tr('Ask when VyseTV opens'),
                                      onTap: () => Profiles.setAsk(!ask),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (tv && !_manage) ...[
                            const SizedBox(height: 14),
                            Text(tr('Hold OK on a profile to change it'), style: TextStyle(fontSize: 13, color: VyseColors.textFaint)),
                          ],
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            // putting a profile in place: a moment with its name, over everything
            IgnorePointer(
              ignoring: _switching == null,
              child: AnimatedOpacity(
                opacity: _switching == null ? 0 : 1,
                duration: const Duration(milliseconds: 220),
                child: ColoredBox(
                  color: VyseColors.bg.withValues(alpha: .94),
                  child: Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      SizedBox.square(dimension: tv ? 40 : 34, child: CircularProgressIndicator(strokeWidth: 3, color: VyseColors.accent)),
                      const SizedBox(height: 22),
                      ownText(
                        _switching == null ? '' : tr('Switching to {switching}', {'switching': _switching!}),
                        style: TextStyle(fontSize: tv ? 22 : 19, fontWeight: FontWeight.w700, color: VyseColors.text),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One profile's picture and name (or Add profile).
class _Tile extends StatelessWidget {
  const _Tile({
    required this.name,
    required this.size,
    required this.onTap,
    this.onHold,
    this.subtitle,
    this.online = false,
    this.color,
    this.inUse = false,
    this.editing = false,
    this.locked = false,
    this.add = false,
    this.focusNode,
  });
  final String name;
  final String? subtitle;
  final bool online;
  final Color? color;
  final double size;
  final bool inUse;
  final bool editing;
  final bool locked;
  final bool add;
  final FocusNode? focusNode;
  final VoidCallback onTap;

  /// Holding OK (a long press): change it.
  final VoidCallback? onHold;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(size * .16);
    return Pressable(
      onTap: onTap,
      onLongPress: onHold,
      focusNode: focusNode,
      tooltip: add ? tr('Add profile') : (editing ? tr('Edit {name}', {'name': name}) : name),
      focusRadius: size * .16,
      focusInset: const EdgeInsets.only(bottom: 38),
      builder: (context, hovered, pressed) => SizedBox(
        width: size,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Squish(
              scale: pressed ? .96 : (hovered ? 1.07 : 1),
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: size,
                height: size,
                // (the ring round it is the app's own focus ring; no shadow: a TV draws no blurs)
                decoration: BoxDecoration(
                  color: add ? VyseColors.ink.withValues(alpha: hovered ? .12 : .05) : null,
                  borderRadius: radius,
                  gradient: add || color == null
                      ? null
                      : LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color.lerp(color, Colors.white, .12)!, Color.lerp(color, Colors.black, .38)!]),
                ),
                alignment: Alignment.center,
                child: add
                    ? Icon(Icons.add_rounded, size: size * .4, color: hovered ? VyseColors.text : VyseColors.textDim)
                    : Stack(fit: StackFit.expand, alignment: Alignment.center, children: [
                        // (in Manage profiles the pencil takes the letter's place)
                        if (!editing) Center(child: ownText(
                          name.characters.first.toUpperCase(),
                          style: TextStyle(
                            fontSize: size * .46,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        )),
                        if (online && !editing)
                          Positioned(
                            right: 8,
                            top: 8,
                            child: Container(
                              width: 14,
                              height: 14,
                              decoration: BoxDecoration(
                                color: const Color(0xFF2EB67D),
                                shape: BoxShape.circle,
                                border: Border.all(color: VyseColors.bg, width: 2),
                              ),
                            ),
                          ),
                        if (locked && !editing)
                          Positioned(
                            right: 8,
                            bottom: 8,
                            child: Container(
                              width: 24,
                              height: 24,
                              decoration: BoxDecoration(color: Colors.black.withValues(alpha: .55), shape: BoxShape.circle),
                              child: const Icon(Icons.lock_rounded, size: 13, color: Colors.white),
                            ),
                          ),
                        if (editing)
                          Positioned.fill(
                            child: DecoratedBox(
                              decoration: BoxDecoration(color: Colors.black.withValues(alpha: .35), borderRadius: radius),
                              child: Center(
                                child: Container(
                                  width: size * .42,
                                  height: size * .42,
                                  decoration: Look.box(shape: BoxShape.circle, color: Look.fill),
                                  child: Icon(Icons.edit_rounded, size: size * .2, color: Colors.white),
                                ),
                              ),
                            ),
                          ),
                      ]),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 24,
              child: ownText(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: size >= 140 ? 16.5 : 15,
                  fontWeight: hovered || inUse ? FontWeight.w700 : FontWeight.w500,
                  color: hovered ? VyseColors.text : (inUse ? VyseColors.text.withValues(alpha: .85) : VyseColors.textDim),
                ),
              ),
            ),
            if (subtitle != null && subtitle!.isNotEmpty)
              SizedBox(
                height: 18,
                child: ownText(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: online ? const Color(0xFF2EB67D) : VyseColors.textFaint,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Make a profile, or change one ([profile]): its name and colour; a new one can start with the
/// settings and addons of the profile in use. Pops 'saved', or 'remove' once removing it was
/// agreed to (the page does it).
class _ProfileDialog extends StatefulWidget {
  const _ProfileDialog({this.profile, required this.youName});
  final Profile? profile;
  final String youName;

  @override
  State<_ProfileDialog> createState() => _ProfileDialogState();
}

class _ProfileDialogState extends State<_ProfileDialog> {
  late final _name = TextEditingController(text: widget.profile?.name ?? '');
  final _pin = TextEditingController();
  final _acctPassword = TextEditingController();
  late int _color = widget.profile?.color ?? (Profiles.list.value.length.clamp(1, Profiles.colors.length - 1));
  bool _copy = true;
  bool _clearPin = false;
  bool _busy = false;
  String? _selectedAcctId;
  String? _error;

  bool get _new => widget.profile == null;

  @override
  void dispose() {
    _name.dispose();
    _pin.dispose();
    _acctPassword.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final name = _name.text.trim();
    final pinText = _pin.text.trim();
    if (pinText.isNotEmpty && pinText.length != 4) {
      setState(() => _error = tr('PIN must be exactly 4 digits.'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    if (_new) {
      final keys = {for (final k in AppSettings.keys) if (!k.startsWith('profile.')) k};
      if (_selectedAcctId != null) {
        final rec = LocalAccounts.byId(_selectedAcctId!);
        if (rec == null || !LocalAccounts.verifyPassword(rec, _acctPassword.text)) {
          setState(() {
            _busy = false;
            _error = tr('Wrong password for @{username}.', {'username': rec?.username ?? ''});
          });
          return;
        }
        final created = await Profiles.addForLocalAccount(
          localAccountId: rec.id,
          name: name.isEmpty ? rec.name : name,
          color: _color,
          copySettings: _copy,
          settingKeys: keys,
          youName: widget.youName,
        );
        if (created != null && pinText.length == 4) {
          await Profiles.setPin(created.id, pinText);
        }
        if (mounted) Navigator.of(context).pop(created != null ? 'switch:${created.id}' : 'saved');
        return;
      }
      final created = await Profiles.add(name, color: _color, copySettings: _copy, settingKeys: keys, youName: widget.youName);
      if (created != null && pinText.length == 4) {
        await Profiles.setPin(created.id, pinText);
      }
    } else {
      await Profiles.rename(widget.profile!.id, name: name.isEmpty ? null : name, color: _color);
      if (_clearPin) {
        await Profiles.setPin(widget.profile!.id, null);
      } else if (pinText.length == 4) {
        await Profiles.setPin(widget.profile!.id, pinText);
      }
    }
    if (mounted) Navigator.of(context).pop('saved');
  }

  Future<void> _remove() async {
    final p = widget.profile!;
    final inUse = p.id == Profiles.active.value;
    final other = Profiles.list.value.where((x) => x.id != p.id).firstOrNull;
    final sure = await showVyseDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (context) => _Box(
        title: tr('Remove {name}?', {'name': p.name}),
        body: [
          ownText(
            [
              tr('Its Continue watching, lists, history, settings and sign-ins go with it. This can\'t be undone.'),
              if (inUse && other != null) tr('You\'re watching as {name} now, so VyseTV switches to {name2} first.', {'name': p.name, 'name2': other.name}),
            ].join('\n\n'),
            style: TextStyle(color: VyseColors.textDim, height: 1.4),
          ),
        ],
        actions: [
          PillButton(icon: Icons.close_rounded, label: tr('Keep it'), onTap: () => Navigator.of(context).pop(false)),
          PillButton(primary: true, icon: Icons.delete_outline_rounded, label: tr('Remove'), onTap: () => Navigator.of(context).pop(true)),
        ],
      ),
    );
    if (sure == true && mounted) Navigator.of(context).pop('remove');
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.profile;
    final from = Profiles.current?.name ?? widget.youName;
    final canRemove = p != null && Profiles.list.value.length > 1;
    return _Box(
      title: _new ? tr('Add a profile') : tr('Edit {name}', {'name': p!.name}),
      body: [
        TextField(
          controller: _name,
          maxLength: 20,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(labelText: tr('Name'), counterText: ''),
          onSubmitted: (_) => _save(),
        ),
        const SizedBox(height: 18),
        Text(tr('Colour'), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: VyseColors.textDim)),
        const SizedBox(height: 10),
        DpadRail(
          child: Wrap(spacing: 10, runSpacing: 10, children: [
            for (var i = 0; i < Profiles.colors.length; i++)
              Pressable(
                tooltip: tr('Colour {n}', {'n': i + 1}),
                focusRadius: 99,
                onTap: () => setState(() => _color = i),
                builder: (context, hovered, _) => Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: Color(Profiles.colors[i]),
                    shape: BoxShape.circle,
                  ),
                  child: i == _color ? const Icon(Icons.check_rounded, size: 18, color: Colors.white) : null,
                ),
              ),
          ]),
        ),
        const SizedBox(height: 18),
        Text(
          p?.hasPin == true ? tr('Change 4-digit PIN lock') : tr('Optional 4-digit PIN lock'),
          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: VyseColors.textDim),
        ),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _pin,
              obscureText: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
              decoration: InputDecoration(
                hintText: p?.hasPin == true ? tr('Enter new 4 digits (optional)') : tr('4 digits to lock this profile'),
                counterText: '',
              ),
              onSubmitted: (_) => _save(),
            ),
          ),
          if (p?.hasPin == true) ...[
            const SizedBox(width: 8),
            TextButton(
              onPressed: () => setState(() {
                _clearPin = !_clearPin;
                if (_clearPin) _pin.clear();
              }),
              child: Text(_clearPin ? tr('Undo') : tr('Remove PIN')),
            ),
          ],
        ]),
        if (_new && LocalAccounts.all.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text(
            tr('Or add an existing Bubble account (keeps current profile)'),
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: VyseColors.textDim),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final a in LocalAccounts.all)
                ChoiceChip(
                  label: Text('@${a.username}'),
                  selected: _selectedAcctId == a.id,
                  onSelected: (on) => setState(() {
                    _selectedAcctId = on ? a.id : null;
                    _error = null;
                    if (on && _name.text.trim().isEmpty) _name.text = a.name;
                  }),
                ),
            ],
          ),
          if (_selectedAcctId != null) ...[
            const SizedBox(height: 10),
            TextField(
              controller: _acctPassword,
              obscureText: true,
              decoration: InputDecoration(labelText: tr('Account password')),
              onSubmitted: (_) => _save(),
            ),
          ],
        ],
        if (_error != null) ...[
          const SizedBox(height: 10),
          Text(_error!, style: const TextStyle(fontSize: 12.5, color: Color(0xFFFF8A8C))),
        ],
        if (_new) ...[
          const SizedBox(height: 18),
          Pressable(
            onTap: () => setState(() => _copy = !_copy),
            focusRadius: 10,
            builder: (context, hovered, _) => Row(children: [
              Icon(_copy ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded, color: _copy ? VyseColors.accent : VyseColors.textDim),
              const SizedBox(width: 10),
              Expanded(
                child: Text(tr("Start with {from}'s settings and addons (not their history or sign-ins)", {'from': from}),
                    style: TextStyle(fontSize: 13.5, color: hovered ? VyseColors.text : VyseColors.textDim)),
              ),
            ]),
          ),
        ],
      ],
      actions: [
        if (canRemove) PillButton(icon: Icons.delete_outline_rounded, label: tr('Remove'), onTap: _remove),
        PillButton(icon: Icons.close_rounded, label: tr('Cancel'), onTap: () => Navigator.of(context).pop()),
        PillButton(primary: true, icon: Icons.check_rounded, label: _new ? tr('Add') : tr('Save'), onTap: _save),
      ],
    );
  }
}

/// A dialog in the app's look, its buttons in a row a remote moves along.
class _Box extends StatelessWidget {
  const _Box({required this.title, required this.body, required this.actions});
  final String title;
  final List<Widget> body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => VyseAlertDialog(
    backgroundColor: VyseColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    title: ownText(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
    content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: body)),
    actions: [DpadRail(child: Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.end, children: actions))],
  );
}

class _PinPromptDialog extends StatefulWidget {
  const _PinPromptDialog({required this.profile, this.accountRecord});
  final Profile profile;
  final LocalAccountRecord? accountRecord;

  @override
  State<_PinPromptDialog> createState() => _PinPromptDialogState();
}

class _PinPromptDialogState extends State<_PinPromptDialog> {
  final _pin = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  void _check() {
    final ok = widget.accountRecord != null
        ? widget.accountRecord!.checkPin(_pin.text)
        : widget.profile.checkPin(_pin.text);
    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _error = tr('Wrong PIN.'));
      _pin.clear();
    }
  }

  @override
  Widget build(BuildContext context) => _Box(
    title: widget.accountRecord != null
        ? tr('Enter account PIN for @{username}', {'username': widget.accountRecord!.username})
        : tr('Enter PIN for {name}', {'name': widget.profile.name}),
    body: [
      TextField(
        controller: _pin,
        autofocus: true,
        obscureText: true,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
        decoration: InputDecoration(hintText: '••••', counterText: ''),
        onChanged: (v) {
          if (_error != null) setState(() => _error = null);
          if (v.length == 4) _check();
        },
        onSubmitted: (_) => _check(),
      ),
      if (_error != null) ...[
        const SizedBox(height: 10),
        Text(_error!, style: const TextStyle(fontSize: 12.5, color: Color(0xFFFF8A8C))),
      ],
    ],
    actions: [
      PillButton(icon: Icons.close_rounded, label: tr('Cancel'), onTap: () => Navigator.of(context).pop(false)),
      PillButton(primary: true, icon: Icons.lock_open_rounded, label: tr('Unlock'), onTap: _check),
    ],
  );
}

class _LanAccountPasswordDialog extends StatefulWidget {
  const _LanAccountPasswordDialog({required this.record});
  final LocalAccountRecord record;

  @override
  State<_LanAccountPasswordDialog> createState() => _LanAccountPasswordDialogState();
}

class _LanAccountPasswordDialogState extends State<_LanAccountPasswordDialog> {
  final _password = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  void _unlock() {
    if (LocalAccounts.verifyPassword(widget.record, _password.text)) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _error = tr('Wrong password for @{username}.', {'username': widget.record.username}));
    }
  }

  @override
  Widget build(BuildContext context) => _Box(
    title: tr('Sign in as @{username}', {'username': widget.record.username}),
    body: [
      ownText(
        tr('Adds this Bubble LAN account as a profile on this device without removing your current profile.'),
        style: TextStyle(fontSize: 13, color: VyseColors.textDim, height: 1.4),
      ),
      const SizedBox(height: 14),
      TextField(
        controller: _password,
        autofocus: true,
        obscureText: true,
        decoration: InputDecoration(labelText: tr('Password')),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        onSubmitted: (_) => _unlock(),
      ),
      if (_error != null) ...[
        const SizedBox(height: 10),
        Text(_error!, style: const TextStyle(fontSize: 12.5, color: Color(0xFFFF8A8C))),
      ],
    ],
    actions: [
      PillButton(icon: Icons.close_rounded, label: tr('Cancel'), onTap: () => Navigator.of(context).pop(false)),
      PillButton(primary: true, icon: Icons.login_rounded, label: tr('Sign in'), onTap: _unlock),
    ],
  );
}

/// Opens Who's watching? over the app (Settings > Account > Profiles).
Future<void> openProfiles(BuildContext context) => Navigator.of(context, rootNavigator: true).push(PageRouteBuilder(
  transitionDuration: const Duration(milliseconds: 320),
  reverseTransitionDuration: const Duration(milliseconds: 220),
  pageBuilder: (_, _, _) => const WhoIsWatchingPage(),
  transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
));
