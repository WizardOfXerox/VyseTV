// T4: the shell with a remote in a language written from right to left (Arabic): the rail is on
// the right, so Right goes back to it and Left goes on. And a language picked while the app is
// open: every page on screen follows at once, and back.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/lang.dart';
import 'package:vyse_tv/screens/shell/shell.dart';

import 'harness.dart';

Future<void> _speak(WidgetTester t, String code) async {
  // ignore: invalid_use_of_visible_for_testing_member
  Lang.put(code, Lang.parse(File('assets/lang/$code.json').readAsStringSync()));
  await Bed.settle(t, rounds: 4);
}

void main() {
  setUpAll(() => Bed.boot(as: TargetPlatform.windows));
  // ignore: invalid_use_of_visible_for_testing_member
  tearDown(() => Lang.put('en', Lang.parse(File('assets/lang/en.json').readAsStringSync())));
  final screen = OnScreens([Screens.laptop]);

  testWidgets('the rail is on the right: Right reaches it, Left goes back into the page and along a row', (t) async {
    await Bed.pumpShell(t);
    final width = t.view.physicalSize.width / t.view.devicePixelRatio;
    expect(t.getCenter(find.byType(SideRail)).dx, lessThan(width / 2));
    await _speak(t, 'ar');
    expect(t.getCenter(find.byType(SideRail)).dx, greaterThan(width / 2));

    await Bed.down(t, times: 3);
    final first = Bed.focused();
    expect(first, contains(tr('Hot right now')));
    await Bed.left(t);
    final second = Bed.focused();
    expect(second, isNot(first));
    expect(second, contains(tr('Hot right now')), reason: 'Left goes on along the row');
    await Bed.right(t);
    expect(Bed.focused(), first);
    await Bed.right(t);
    expect(Bed.focused(), contains("_RailItem in SideRail 'الواجهة'"), reason: 'Right from the first card: the rail');
    await Bed.left(t);
    expect(Bed.focused(), isNot(contains('SideRail')));
  }, variant: screen);

  testWidgets('a language picked while the app is open changes the page and the navbar, and back', (t) async {
    await Bed.pumpShell(t);
    expect(find.text('Continue watching'), findsWidgets);
    await _speak(t, 'ar');
    expect(find.text('Continue watching'), findsNothing);
    expect(find.text(tr('Continue watching')), findsWidgets);
    await _speak(t, 'en');
    expect(find.text('Continue watching'), findsWidgets);
    expect(Directionality.of(t.element(find.byType(SideRail))), TextDirection.ltr);
  }, variant: screen);
}
