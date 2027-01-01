import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/lang.dart';
import '../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../core/platform/tizen_tv.dart';
import '../../core/theme.dart';
import '../../data/trackers/loopback_auth.dart';
import '../../data/trackers/tracker.dart';
import '../../data/trackers/tracker_hub.dart';
import '../../data/trackers/tracker_keys.dart';
import '../common.dart';
import '../service_logos.dart';
import 'import_dialog.dart';
import '../liquid.dart';

// (An LG TV says it is Linux, and has no browser that comes back to the app: it signs in as a phone does.)
bool get _desktop => !kIsWeb && !LinuxTv.isTv && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

/// Whether the browser can hand the sign-in to the app: a computer, or an Android phone or tablet,
/// where the app goes on listening behind the browser (an iPhone stops it there).
bool get _comesBack => _desktop || (!kIsWeb && Platform.isAndroid && !PlatformDetector.isTV());

/// Connects AniList. Through the browser it comes back by itself ([_comesBack]); a pasted token is
/// the other way, and elsewhere the only one.
Future<void> connectTracker(BuildContext context, TrackerId id) async {
  if (id != TrackerId.anilist) return _connectByCode(context, id);
  final browser = _comesBack && TrackerKeys.anilistClientId.isNotEmpty;
  final paste = id == TrackerId.anilist && TrackerKeys.anilistClientId.isNotEmpty;
  if (!browser && !paste) {
    showToast(
      context,
      Text(tr('Connect {label} from VyseTV on a computer for now', {'label': id.label}), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      icon: Icons.computer_rounded,
    );
    return;
  }
  final name = await showVyseDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _SignIn(id: id, browser: browser, paste: paste),
  );
  if (name == null || !context.mounted) return;
  _connected(context, id, name);
}

/// Says so, then offers to bring in what's already there.
void _connected(BuildContext context, TrackerId id, String name) {
  showToast(
    context,
    ownText(name.isEmpty ? tr('{label} connected', {'label': id.label}) : tr('{label} connected as {name}', {'label': id.label, 'name': name}), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
    icon: Icons.check_circle_rounded,
  );
  importFromTracker(context, id);
}

class _SignIn extends StatefulWidget {
  const _SignIn({required this.id, required this.browser, required this.paste});
  final TrackerId id;
  final bool browser; // sign in through the browser, coming back by itself
  final bool paste; // AniList: paste a token instead

  @override
  State<_SignIn> createState() => _SignInState();
}

class _SignInState extends State<_SignIn> {
  final _token = TextEditingController();
  late bool _pasting = !widget.browser;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.browser) _viaBrowser();
  }

  @override
  void dispose() {
    TrackerHub.cancelSignIn();
    _token.dispose();
    super.dispose();
  }

  Future<void> _viaBrowser() async {
    setState(() => _error = null);
    try {
      final name = await TrackerHub.connectAniList();
      if (mounted) Navigator.pop(context, name);
    } on LoopbackException catch (e) {
      if (!e.cancelled && mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _usePasted() async {
    final t = _token.text.trim();
    if (t.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final name = await TrackerHub.connectAniListToken(t);
      if (mounted) Navigator.pop(context, name);
    } catch (e) {
      if (mounted) setState(() => _error = tr("That token didn't work. Copy the whole thing and try again."));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _switchToPaste() {
    TrackerHub.cancelSignIn();
    setState(() {
      _pasting = true;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final dim = TextStyle(color: VyseColors.textDim, height: 1.5);
    return VyseAlertDialog(
      backgroundColor: VyseColors.surfaceHi,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
      title: _title(widget.id),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!_pasting) ...[
              Text(tr('Finish signing in in your browser. VyseTV picks it up by itself.'), style: dim),
              if (_error == null) ...[
                const SizedBox(height: 16),
                SizedBox(height: 3, child: LinearProgressIndicator(color: VyseColors.accent, backgroundColor: VyseColors.ink.withValues(alpha: .10))),
              ],
              if (widget.paste) ...[
                const SizedBox(height: 10),
                TextButton(onPressed: _switchToPaste, child: Text(tr('Paste token or redirect URL instead'))),
              ],
            ] else ...[
              Text(tr('Open AniList, approve VyseTV, then copy the token or redirect URL from your browser and paste it here.'), style: dim),
              const SizedBox(height: 10),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: () => TrackerHub.openAniListTokenPage().catchError((Object _) {}),
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: Text(tr('Open AniList')),
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _token,
                minLines: 1,
                maxLines: 3,
                decoration: InputDecoration(hintText: tr('Paste token or redirect URL'), isDense: true),
                onSubmitted: (_) => _usePasted(),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              ownText(_error!, style: const TextStyle(color: Color(0xFFFF8A8C), fontSize: 13, height: 1.4)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
        if (!_pasting && _error != null) TextButton(onPressed: _viaBrowser, child: Text(tr('Try again'))),
        if (_pasting)
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: VyseColors.accent, foregroundColor: VyseColors.onAccent),
            onPressed: _busy ? null : _usePasted,
            child: Text(tr('Connect'), style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
      ],
    );
  }
}

/// Simkl, Trakt and WeTrakr: a short code to enter on their site (the button opens the page).
Future<void> _connectByCode(BuildContext context, TrackerId id) async {
  final name = await showVyseDialog<String>(context: context, barrierDismissible: false, builder: (_) => _DeviceCodeDialog(id: id));
  if (name == null || !context.mounted) return;
  _connected(context, id, name);
}

class _DeviceCodeDialog extends StatefulWidget {
  const _DeviceCodeDialog({required this.id});
  final TrackerId id;

  @override
  State<_DeviceCodeDialog> createState() => _DeviceCodeDialogState();
}

class _DeviceCodeDialogState extends State<_DeviceCodeDialog> {
  DeviceCode? _code;
  String? _error;
  bool _closed = false;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _start();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _code != null) setState(() {});
    });
  }

  @override
  void dispose() {
    _closed = true;
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() {
      _code = null;
      _error = null;
    });
    try {
      final connect = switch (widget.id) {
        TrackerId.trakt => TrackerHub.connectTrakt,
        TrackerId.wetrakr => TrackerHub.connectWeTrakr,
        _ => TrackerHub.connectSimkl,
      };
      final name = await connect(
        onCode: (c) {
          if (mounted) setState(() => _code = c);
        },
        cancelled: () => _closed,
      );
      if (mounted) Navigator.pop(context, name);
    } catch (e) {
      if (!_closed && mounted) setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final dim = TextStyle(color: VyseColors.textDim, height: 1.5);
    final c = _code;
    final left = c == null ? Duration.zero : c.expiresAt.difference(DateTime.now());
    final mins = left.inMinutes, secs = left.inSeconds % 60;
    return VyseAlertDialog(
      backgroundColor: VyseColors.surfaceHi,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
      title: _title(widget.id),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_error != null)
              ownText(_error!, style: const TextStyle(color: Color(0xFFFF8A8C), fontSize: 13, height: 1.4))
            else if (c == null)
              SizedBox(height: 3, child: LinearProgressIndicator(color: VyseColors.accent, backgroundColor: VyseColors.ink.withValues(alpha: .10)))
            else ...[
              Text(tr('Go to {site} and enter this code. VyseTV connects as soon as you approve it.', {'site': c.site}), style: dim),
              const SizedBox(height: 16),
              Center(
                child: SelectableText(
                  c.userCode,
                  style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: 3, fontFamily: 'monospace'),
                ),
              ),
              const SizedBox(height: 6),
              Center(
                child: ownText(
                  left > Duration.zero ? tr('Expires in {mins}:{secs}', {'mins': mins, 'secs': secs.toString().padLeft(2, '0')}) : tr('Expired'),
                  style: TextStyle(color: VyseColors.textDim, fontSize: 12.5),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                children: [
                  TextButton.icon(
                    onPressed: () => TrackerHub.openPage(c.url).catchError((Object _) {}),
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: Text(tr('Open {site}', {'site': c.site})),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: c.userCode));
                      showToast(context, Text(tr('Code copied'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.copy_rounded);
                    },
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: Text(tr('Copy code')),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
        if (_error != null) TextButton(onPressed: _start, child: Text(tr('Try again'))),
      ],
    );
  }
}

/// "Connect Trakt" with the service's logo.
Widget _title(TrackerId id) => Row(children: [
  ServiceLogo(switch (id) {
    TrackerId.anilist => Service.anilist,
    TrackerId.simkl => Service.simkl,
    TrackerId.trakt => Service.trakt,
    TrackerId.wetrakr => Service.wetrakr,
  }, size: 34),
  const SizedBox(width: 12),
  Expanded(child: Text(tr('Connect {label}', {'label': id.label}), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
]);
