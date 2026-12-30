import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/lang.dart';
import '../../core/nav.dart' show rootNavigatorKey;
import '../../core/theme.dart';
import '../../core/tv_theme.dart' show tvLook;
import '../../data/app_settings.dart';
import '../../data/catalog/tmdb_key.dart';
import '../../data/catalog/tmdb_reach.dart';
import '../../data/net.dart' show EncryptedDns;
import '../../dpad/dpad_traversal.dart' show DpadStart;
import '../../screens/profile/phone_edit_dialog.dart' show showPhoneEditDialog;
import '../common.dart' show showToast;
import '../liquid.dart';

/// Where a TMDB key is had, free, once signed in.
const tmdbKeyPage = 'https://www.themoviedb.org/settings/api';

/// The interface's part of "Couldn't reach TMDB" (data/catalog/tmdb_reach.dart): the toast that
/// says VyseTV turned Encrypted DNS on, and the box that offers a TMDB key of your own. Called by
/// the pages that ask TMDB (Home, Search, Discover) as they start; once is enough.
void installTmdbHelp() => TmdbReach.handler ??= _onTrouble;

/// Until when the toast saying Encrypted DNS went on is up: the box waits for it to go.
DateTime? _toastUp;

Future<void> _onTrouble(TmdbTrouble trouble) async {
  final nav = rootNavigatorKey.currentState;
  if (nav == null || !nav.mounted) return;
  switch (trouble) {
    case TmdbTrouble.dnsOn:
      _toastUp = DateTime.now().add(const Duration(milliseconds: 4700));
      _toast(
        Text(tr("Couldn't reach TMDB, so VyseTV now looks names up with Cloudflare 1.1.1.1 (Settings > Playback > Network)")),
        icon: Icons.dns_rounded,
        onTap: () {
          final nav = rootNavigatorKey.currentState;
          if (nav != null && nav.mounted) unawaited(_showDnsOn(nav.context));
        },
      );
    case TmdbTrouble.unreachable:
      // (TMDB is asked with a key of your own already: another one wouldn't get through either)
      if (TmdbKey.own.value && !TmdbKey.stale.value) return;
      await _afterToast();
      final nav = rootNavigatorKey.currentState;
      if (nav == null || !nav.mounted) return;
      await showTmdbKeyHelp(nav.context);
    case TmdbTrouble.keyRefused:
      await _afterToast();
      final nav = rootNavigatorKey.currentState;
      if (nav == null || !nav.mounted) return;
      await showTmdbKeyHelp(nav.context, refused: true);
  }
}

/// The box comes up once the toast has gone, not over it (both say "TMDB").
Future<void> _afterToast() async {
  final left = _toastUp?.difference(DateTime.now());
  if (left != null && left > Duration.zero) await Future<void>.delayed(left);
}

/// A toast with no page of its own to come from: shown from a moment's entry in the app's own
/// overlay, so it goes over whatever is up (the player too), as a toast from a dialog does.
void _toast(Widget message, {required IconData icon, VoidCallback? onTap}) {
  final overlay = rootNavigatorKey.currentState?.overlay;
  if (overlay == null) return;
  late final OverlayEntry probe;
  var done = false;
  probe = OverlayEntry(
    builder: (context) {
      if (!done) {
        done = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) showToast(context, message, icon: icon, onTap: onTap);
          probe.remove();
        });
      }
      return const SizedBox.shrink();
    },
  );
  overlay.insert(probe);
}

/// Pressed the toast: what VyseTV turned on, and a way to turn it off again.
Future<void> _showDnsOn(BuildContext context) => showVyseDialog<void>(
  context: context,
  useRootNavigator: true,
  builder: (ctx) => VyseAlertDialog(
    backgroundColor: VyseColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
    scrollable: true,
    title: Text(tr('Encrypted DNS is on'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
    content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
      child: Text(
        tr("TMDB, where VyseTV looks up films and shows, didn't answer through your network's DNS, so VyseTV "
        'turned on Encrypted DNS with Cloudflare 1.1.1.1. It finds TMDB and the other sites VyseTV uses privately, '
        "and your network's DNS still answers for its own devices.\n\n"
        'You can change it any time in Settings > Playback > Network.'),
        style: TextStyle(color: VyseColors.textDim, height: 1.5),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () {
          AppSettings.dns.set(EncryptedDns.off);
          Navigator.pop(ctx);
        },
        child: Text(tr('Turn it off')),
      ),
      DpadStart(
        child: FilledButton(
          style: FilledButton.styleFrom(backgroundColor: VyseColors.accent, foregroundColor: VyseColors.onAccent),
          onPressed: () => Navigator.pop(ctx),
          child: Text(tr('Keep it'), style: const TextStyle(fontWeight: FontWeight.w800)),
        ),
      ),
    ],
  ),
);

/// TMDB still doesn't answer (or no longer takes VyseTV's key, [refused]): says so, and takes a
/// free TMDB key of your own right here (checked with TMDB, then used for everything, as one
/// added in Settings > Addons > TMDB key). A link to where the key is had; on a TV a QR code of
/// it, and a way to paste the key on your phone instead (Edit on your phone). True: a key was
/// saved.
///
/// With a remote it starts on the box (a TV: on "Use your phone"); Back or Not now closes it.
Future<bool> showTmdbKeyHelp(BuildContext context, {bool refused = false}) async {
  final saved = await showVyseDialog<bool>(
    context: context,
    useRootNavigator: true,
    barrierColor: Colors.black.withValues(alpha: .6),
    builder: (_) => TmdbKeyHelp(refused: refused),
  );
  if (saved == true) {
    final nav = rootNavigatorKey.currentState;
    if (nav != null && nav.mounted) {
      _toast(Text(tr('Your TMDB key is used now'), style: const TextStyle(fontWeight: FontWeight.w600)), icon: Icons.check_circle_rounded);
    }
  }
  return saved == true;
}

/// The box [showTmdbKeyHelp] shows.
class TmdbKeyHelp extends StatefulWidget {
  const TmdbKeyHelp({super.key, this.refused = false});
  final bool refused;

  @override
  State<TmdbKeyHelp> createState() => _TmdbKeyHelpState();
}

class _TmdbKeyHelpState extends State<TmdbKeyHelp> {
  final _key = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // a key pasted on your phone (Edit on your phone) closes the box, done
    TmdbKey.own.addListener(_onOwn);
  }

  @override
  void dispose() {
    TmdbKey.own.removeListener(_onOwn);
    _key.dispose();
    super.dispose();
  }

  void _onOwn() {
    if (mounted && TmdbKey.own.value && !_busy) Navigator.pop(context, true);
  }

  Future<void> _check() async {
    final text = _key.text.trim();
    if (_busy || text.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    var saved = false;
    var problem = tr("TMDB didn't accept that key. Check you copied all of it");
    try {
      saved = await TmdbKey.save(text);
    } catch (_) {
      problem = tr("Couldn't reach TMDB to check the key. Try again in a moment");
    }
    if (!mounted) return;
    if (saved) return Navigator.pop(context, true);
    setState(() {
      _busy = false;
      _error = problem;
    });
  }

  Future<void> _openKeyPage() async {
    final ok = await launchUrl(Uri.parse(tmdbKeyPage), mode: LaunchMode.externalApplication).catchError((Object _) => false);
    if (!ok && mounted) setState(() => _error = tr("Couldn't open the browser. The page is themoviedb.org/settings/api"));
  }

  @override
  Widget build(BuildContext context) {
    final tv = tvLook;
    final dim = TextStyle(color: VyseColors.textDim, height: 1.45, fontSize: tv ? 15 : 14);
    final why = widget.refused
        ? tr("VyseTV finds films and shows on TMDB (themoviedb.org), and TMDB has stopped taking VyseTV's own key. A free key of your own fixes that.")
        : (TmdbReach.switchedDns || EncryptedDns.on ? tr("VyseTV finds films and shows on TMDB (themoviedb.org), and your network isn't letting it through, even with Encrypted DNS on. A free TMDB key of your own often gets through.") : tr("VyseTV finds films and shows on TMDB (themoviedb.org), and your network isn't letting it through. A free TMDB key of your own often gets through."));
    final how = tr('Sign in at themoviedb.org, open Settings > API, and copy your API key or your API Read Access Token.');

    final field = TextField(
      controller: _key,
      enabled: !_busy,
      autocorrect: false,
      enableSuggestions: false,
      onChanged: (_) => setState(() {}),
      onSubmitted: (_) => _check(),
      cursorColor: VyseColors.accent,
      style: const TextStyle(fontSize: 14),
      decoration: InputDecoration(
        hintText: tr('Paste your API key or API Read Access Token'),
        hintStyle: TextStyle(color: VyseColors.textFaint, fontSize: 14),
        errorText: _error,
        errorMaxLines: 3,
      ),
    );

    final Widget getOne;
    if (tv) {
      // a TV: the page as a QR code to open on a phone, and the key pasted there too
      getOne = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 128,
          height: 128,
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
          child: QrImageView(
            data: tmdbKeyPage,
            errorCorrectionLevel: QrErrorCorrectLevel.M,
            padding: EdgeInsets.zero,
            backgroundColor: Colors.white,
            semanticsLabel: tr('QR code for themoviedb.org/settings/api'),
          ),
        ),
        const SizedBox(width: 18),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('Scan to get your free key'), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: VyseColors.text)),
            const SizedBox(height: 4),
            Text('themoviedb.org/settings/api', style: dim.copyWith(fontSize: 13)),
            const SizedBox(height: 12),
            DpadStart(
              child: OutlinedButton.icon(
                onPressed: _busy ? null : () => showPhoneEditDialog(context),
                icon: const Icon(Icons.smartphone_rounded, size: 18),
                label: Text(tr('Paste it on your phone')),
              ),
            ),
          ]),
        ),
      ]);
    } else {
      getOne = Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          onPressed: _openKeyPage,
          icon: const Icon(Icons.open_in_new_rounded, size: 17),
          label: Text(tr('Get a free key at themoviedb.org')),
        ),
      );
    }

    return VyseAlertDialog(
      backgroundColor: VyseColors.surfaceHi,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
      // phones: narrow margins, and it scrolls when the screen is short (a keyboard up, landscape)
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      scrollable: true,
      title: Row(children: [
        Icon(widget.refused ? Icons.key_off_rounded : Icons.cloud_off_rounded, color: VyseColors.accent, size: 22),
        const SizedBox(width: 10),
        Expanded(
          child: ownText(
            widget.refused ? tr("TMDB isn't taking VyseTV's key") : tr("Still can't reach TMDB"),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
        ),
      ]),
      content: SizedBox(
        width: tv ? 520 : 430,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ownText(why, style: dim),
            const SizedBox(height: 10),
            ownText(how, style: dim),
            SizedBox(height: tv ? 16 : 8),
            getOne,
            SizedBox(height: tv ? 10 : 4),
            if (tv) field else DpadStart(child: field),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: Text(tr('Not now'))),
        TextButton(
          onPressed: _busy || _key.text.trim().isEmpty ? null : _check,
          child: ownText(_busy ? tr('Checking…') : tr('Check and save'), style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
      ],
    );
  }
}
