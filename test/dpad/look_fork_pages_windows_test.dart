// The pages that came with WizardOfXerox's fork as a computer draws them (pictures in
// docs/dpad/pictures/fork): Novels (the tab, a source, its filters, Sources, a novel, the
// reader and its sheets), Radio, and Settings > LAN Sync, Backup & Restore and AI Translation.
// Nothing may overflow, and a pushed page has one Back, never two.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'bed/fake_fork.dart';
import 'bed/fork_pages.dart';
import 'harness.dart';

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.windows, route: fakeRadio);
    await installFakeNovels();
  });

  for (final MapEntry(key: name, value: open) in forkLooks.entries) {
    testWidgets('$name: nothing overflows, one Back at most', (t) async {
      final bad = await Bed.overflows(() async {
        await Bed.pumpShell(t);
        await open(t);
        await Bed.picture(t, 'fork/$name');
      });
      expect(bad, isEmpty, reason: 'overflows on $name');
      expect(find.text('Back').evaluate().length, lessThanOrEqualTo(1), reason: '$name shows Back twice');
      if (name == 'radio_playing') await stopRadio(t);
    }, variant: OnScreens([Screens.desktop]));
  }
}
