// WeTrakr's rows in Settings > Account with a remote on a TV: out of sight without a key of
// VyseTV's; with one, connected by a code, its switches reached and flipped, and disconnected.
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/platform/platform_detector.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/trackers/rate_gate.dart';
import 'package:vyse_tv/data/trackers/tracker.dart';
import 'package:vyse_tv/data/trackers/tracker_hub.dart';
import 'package:vyse_tv/data/trackers/wetrakr_tracker.dart';
import 'package:vyse_tv/widgets/common.dart';

import 'bed/fake_wetrakr.dart';
import 'bed/phase8_pages.dart' show openSettings;
import 'harness.dart';

void main() {
  late FakeWeTrakr server;
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.android);
    await TvDetectionService.getInstance(forceTv: true);
  });
  setUp(() {
    server = FakeWeTrakr()..interval = 1;
    FlutterSecureStorage.setMockInitialValues({});
    WeTrakrTracker.debugClient = server.client;
    WeTrakrTracker.gate = RateGate();
  });
  tearDown(() {
    WeTrakrTracker.debugClient = null;
    WeTrakrTracker.debugClientId = null;
  });
  final tv = OnScreens([Screens.tv]);

  /// The button or switch on the row called [title].
  Finder on(String title) => find.descendant(of: find.ancestor(of: find.text(title), matching: find.byType(Row)).first, matching: find.byType(Pressable));

  Future<void> down(WidgetTester t, bool Function() there, String what) async {
    for (var i = 0; i < 40 && !there(); i++) {
      await Bed.down(t);
    }
    expect(there(), isTrue, reason: '$what, reached with Down alone; on: ${Bed.focused()}');
    expect(Bed.focusInView(), isTrue, reason: what);
  }

  bool ringOn(Finder f) => f.evaluate().any((e) {
    final n = FocusManager.instance.primaryFocus?.context;
    if (n == null) return false;
    if (n == e) return true;
    var inside = false;
    n.visitAncestorElements((a) {
      inside = a == e;
      return !inside;
    });
    return inside;
  });

  testWidgets('without a key of its own, WeTrakr is nowhere to be seen', (t) async {
    WeTrakrTracker.debugClientId = '';
    await t.runAsync(TrackerHub.reload); // (it reads a file)
    await openSettings(t, 'Account');
    expect(find.text('Trakt', skipOffstage: false), findsOneWidget);
    expect(find.text('WeTrakr', skipOffstage: false), findsNothing);
  }, variant: tv);

  testWidgets('connected, set and disconnected with the remote', (t) async {
    WeTrakrTracker.debugClientId = FakeWeTrakr.key;
    await t.runAsync(TrackerHub.reload); // (it reads a file)
    server.pendingPolls = 2;
    await openSettings(t, 'Account');
    await Bed.dpadMode(t);
    await Bed.right(t);
    await down(t, () => ringOn(on('WeTrakr')), 'Connect');
    await Bed.picture(t, 'wetrakr/row_tv');
    await Bed.ok(t);
    await Bed.settle(t, rounds: 1);
    expect(find.text('Connect WeTrakr'), findsOneWidget);
    expect(find.text('K7PX4M'), findsOneWidget, reason: 'the code to enter');
    expect(find.textContaining('wetrakr.com/activate'), findsWidgets);
    expect(Bed.focusInView(), isTrue, reason: 'the ring is in the box: ${Bed.focused()}');
    await Bed.picture(t, 'wetrakr/code_tv');
    for (var i = 0; i < 20 && !TrackerHub.states.value[TrackerId.wetrakr]!.connected; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
    await Bed.settle(t, rounds: 4);
    expect(find.text('K7PX4M'), findsNothing, reason: 'the box closes by itself once approved');
    // what's there can be brought in now: Back says no
    await Bed.back(t);
    await Bed.settle(t, rounds: 3);
    expect(find.textContaining('Connected as Zoë'), findsOneWidget);

    await down(t, () => ringOn(on('History removals reach WeTrakr')), 'its last switch');
    expect(AppSettings.wetrakrHistory.value, isFalse);
    await Bed.ok(t);
    expect(AppSettings.wetrakrHistory.value, isTrue);
    await Bed.ok(t);
    expect(AppSettings.wetrakrHistory.value, isFalse);
    await Bed.picture(t, 'wetrakr/connected_tv');

    for (var i = 0; i < 10 && !ringOn(on('WeTrakr')); i++) {
      await Bed.up(t);
    }
    expect(ringOn(on('WeTrakr')), isTrue, reason: 'Up goes back to its row: ${Bed.focused()}');
    await Bed.ok(t);
    await Bed.settle(t, rounds: 3);
    expect(find.text('History removals reach WeTrakr', skipOffstage: false), findsNothing);
    expect(server.calls, contains('POST /oauth/logout'));
    expect(Bed.focusInView(), isTrue, reason: 'the ring is not lost: ${Bed.focused()}');
  }, variant: tv);

  testWidgets('Back closes the code box and stops the asking', (t) async {
    WeTrakrTracker.debugClientId = FakeWeTrakr.key;
    await t.runAsync(TrackerHub.reload); // (it reads a file)
    server.pendingPolls = 1000;
    await openSettings(t, 'Account');
    await Bed.dpadMode(t);
    await Bed.focus(t, on('WeTrakr').first);
    await Bed.ok(t);
    await Bed.settle(t, rounds: 1);
    expect(find.text('K7PX4M'), findsOneWidget);
    await Bed.back(t);
    await Bed.settle(t, rounds: 6);
    expect(find.text('K7PX4M'), findsNothing);
    final asked = server.calls.length;
    await t.pump(const Duration(seconds: 5));
    expect(server.calls.length, asked);
    expect(TrackerHub.states.value[TrackerId.wetrakr]!.connected, isFalse);
  }, variant: tv);
}
