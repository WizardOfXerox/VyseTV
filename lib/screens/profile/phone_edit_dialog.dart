import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/lang.dart';
import '../../core/theme.dart';
import '../../data/phone_edit/phone_session.dart';
import '../../dpad/dpad_traversal.dart' show DpadStart;
import '../../widgets/liquid.dart';
import '../../core/look.dart';

/// Settings → Edit on your phone (on a TV): a QR code for the phone's camera, the same code to
/// type for a phone that can't scan, and how it's going. Changes from the phone apply while this
/// is open; closing it (Close, or Back) ends the session for the phone too.
Future<void> showPhoneEditDialog(BuildContext context) => showVyseDialog<void>(
  context: context,
  useRootNavigator: true,
  barrierColor: Colors.black.withValues(alpha: .6),
  builder: (_) => const _PhoneEditDialog(),
);

class _PhoneEditDialog extends StatefulWidget {
  const _PhoneEditDialog();

  @override
  State<_PhoneEditDialog> createState() => _PhoneEditDialogState();
}

class _PhoneEditDialogState extends State<_PhoneEditDialog> {
  final _session = PhoneSession.create();

  @override
  void initState() {
    super.initState();
    _session.start();
  }

  @override
  void dispose() {
    _session.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => VyseDialog(
    backgroundColor: VyseColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    insetPadding: const EdgeInsets.all(24),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 720),
      child: Padding(
        padding: const EdgeInsets.all(26),
        child: ListenableBuilder(
          listenable: Listenable.merge([_session.link, _session.lastChange]),
          builder: (context, _) {
            final link = _session.link.value;
            final showCode = link == PhoneLink.waiting || link == PhoneLink.connected || link == PhoneLink.lost;
            final ending = link == PhoneLink.ended || link == PhoneLink.unavailable;
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                _QrBox(url: showCode ? _session.pageUrl : null, busy: link == PhoneLink.opening),
                const SizedBox(width: 28),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tr('Edit on your phone'), style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: tracking(-.4))),
                      const SizedBox(height: 8),
                      Text(
                        tr("Scan the code with your phone's camera and change any setting there. "
                        "Your phone doesn't need to be on the same Wi-Fi."),
                        style: TextStyle(fontSize: 14, color: VyseColors.textDim, height: 1.45),
                      ),
                      if (showCode) ...[
                        const SizedBox(height: 18),
                        Text.rich(
                          TextSpan(children: [
                            TextSpan(text: '${tr('Or open')} '),
                            TextSpan(text: _session.pageShort, style: TextStyle(color: VyseColors.text, fontWeight: FontWeight.w700)),
                            TextSpan(text: ' ${tr('and type')}'),
                          ]),
                          style: TextStyle(fontSize: 13.5, color: VyseColors.textDim),
                        ),
                        const SizedBox(height: 6),
                        ownText(
                          _session.code.grouped,
                          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: 2.5, fontFeatures: [FontFeature.tabularFigures()]),
                        ),
                      ],
                      const SizedBox(height: 18),
                      _Status(link: link, lastChange: _session.lastChange.value),
                      const SizedBox(height: 20),
                      // The way out first, then what to do (on the right, where the remote is
                      // when a code ends: the kit puts the ring on what takes the place of the
                      // control it was on, and here that is New code).
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          DpadStart(
                            key: ValueKey('close-$ending'),
                            start: !ending,
                            child: TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Close'))),
                          ),
                          if (ending)
                            Padding(
                              key: ValueKey(link),
                              padding: const EdgeInsetsDirectional.only(start: 8),
                              child: DpadStart(
                                child: FilledButton(
                                  style: FilledButton.styleFrom(backgroundColor: VyseColors.accent, foregroundColor: VyseColors.onAccent),
                                  onPressed: _session.start,
                                  child: ownText(link == PhoneLink.ended ? tr('New code') : tr('Try again'), style: const TextStyle(fontWeight: FontWeight.w800)),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}

/// The QR code on white, the way phone cameras read best; a spinner while the code is made.
class _QrBox extends StatelessWidget {
  const _QrBox({required this.url, required this.busy});
  final String? url;
  final bool busy;

  static const _size = 210.0;

  @override
  Widget build(BuildContext context) => Container(
    width: _size,
    height: _size,
    decoration: Look.box(color: url == null ? VyseColors.ink.withValues(alpha: .06) : Colors.white, borderRadius: BorderRadius.circular(22)),
    padding: const EdgeInsets.all(12),
    child: url == null
        ? Center(
            child: busy
                ? const SizedBox.square(dimension: 26, child: CircularProgressIndicator(strokeWidth: 2.5))
                : Icon(Icons.qr_code_2_rounded, size: 64, color: VyseColors.textFaint),
          )
        : QrImageView(
            data: url!,
            errorCorrectionLevel: QrErrorCorrectLevel.M,
            padding: EdgeInsets.zero,
            backgroundColor: Colors.white,
            semanticsLabel: tr('QR code for Edit on your phone'),
          ),
  );
}

class _Status extends StatelessWidget {
  const _Status({required this.link, required this.lastChange});
  final PhoneLink link;
  final String? lastChange;

  @override
  Widget build(BuildContext context) {
    final (color, text) = switch (link) {
      PhoneLink.opening => (VyseColors.textFaint, tr('Making a code…')),
      PhoneLink.waiting => (VyseColors.star, tr('Waiting for your phone')),
      PhoneLink.connected => (const Color(0xFF4ADE80), tr('Your phone is connected. Changes show up here as you make them.')),
      PhoneLink.lost => (VyseColors.star, tr("Can't reach the VyseTV server. Trying again…")),
      PhoneLink.ended => (VyseColors.textFaint, tr('This code has ended. Make a new one to carry on.')),
      PhoneLink.unavailable => (const Color(0xFFF87171), tr("Couldn't reach the VyseTV server. Check this TV's internet connection.")),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
            ),
            const SizedBox(width: 10),
            Expanded(child: ownText(text, style: const TextStyle(fontSize: 14, height: 1.4))),
          ],
        ),
        if (lastChange != null && link == PhoneLink.connected) ...[
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 18),
            child: Text(tr('Last change: {lastChange}', {'lastChange': lastChange}), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: VyseColors.textDim)),
          ),
        ],
      ],
    );
  }
}
