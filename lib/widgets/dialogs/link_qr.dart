import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/lang.dart';
import '../../core/theme.dart';
import '../liquid.dart';

/// A link a TV cannot open well itself (a web page: an LG or a Samsung TV's browser, where
/// there is one, opens and closes again), shown as a QR code to open on a phone instead.
Future<void> showLinkQr(BuildContext context, String link, {String? title}) {
  final host = Uri.tryParse(link)?.host ?? '';
  return showVyseDialog<void>(
    context: context,
    builder: (ctx) => VyseAlertDialog(
      backgroundColor: VyseColors.surfaceHi,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
      title: ownText(title ?? tr('Open it on your phone'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 180,
            height: 180,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
            child: QrImageView(
              data: link,
              errorCorrectionLevel: QrErrorCorrectLevel.M,
              padding: EdgeInsets.zero,
              backgroundColor: Colors.white,
              semanticsLabel: tr('QR code for the link'),
            ),
          ),
          if (host.isNotEmpty) ...[
            const SizedBox(height: 12),
            ownText(host, style: TextStyle(color: VyseColors.textDim, fontSize: 13)),
          ],
        ],
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Done')))],
    ),
  );
}
