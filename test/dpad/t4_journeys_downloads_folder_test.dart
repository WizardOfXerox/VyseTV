// The downloads folder's button on Windows: Explorer gets a folder that is there, and is left alone
// when it isn't (it would open Documents).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/downloads/downloads.dart';

import 'harness.dart';

void main() {
  setUpAll(() => Bed.boot(as: TargetPlatform.windows));

  testWidgets('opens the folder, or says where it was', (t) async {
    late Directory folder;
    await t.runAsync(() async => folder = await Downloads.instance.root());
    await Bed.pumpShell(t);
    await Bed.openSection(t, 'downloads');
    Future<void> press() async {
      Bed.explorer.clear();
      await t.tap(find.byTooltip('Open the downloads folder'));
      await Bed.realIo(t);
      await Bed.settle(t, rounds: 4);
    }

    await press();
    expect(Bed.explorer, [[folder.path]]);
    expect(find.text('Where it is'), findsNothing);
    final aside = folder.renameSync('${folder.path}-aside');
    addTearDown(() {
      if (aside.existsSync()) aside.renameSync(folder.path);
    });
    await press();
    expect(Bed.explorer, isEmpty);
    expect(find.text('Where it is'), findsOneWidget);
  }, variant: OnScreens([Screens.laptop]), skip: !Platform.isWindows);
}
