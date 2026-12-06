import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/account/account_sync.dart' show SyncSource;
import 'package:vyse_tv/data/lan_sync/lan_bubble_sync.dart';
import 'package:vyse_tv/data/lan_sync/lan_sync_models.dart';
import 'package:vyse_tv/data/playback/watch_progress.dart';
import 'package:vyse_tv/data/profiles/profiles.dart';
import 'package:vyse_tv/screens/profile/lan_sync_settings.dart';
import 'package:vyse_tv/widgets/common.dart';

class _TestHttpOverrides extends HttpOverrides {}

class _MemStore {
  _MemStore()
    : listRevision = ValueNotifier(0),
      progressRevision = ValueNotifier(0);

  final ValueNotifier<int> listRevision;
  final ValueNotifier<int> progressRevision;
  final Map<String, Map<String, dynamic>> mylist = {};
  final Map<String, Map<String, dynamic>> progress = {};

  List<SyncSource> sources() => [
    SyncSource(
      kind: 'mylist',
      snapshot: () async => {for (final e in mylist.entries) e.key: Map<String, dynamic>.from(e.value)},
      apply: (k, d) async {
        if (d == null) {
          mylist.remove(k);
        } else {
          mylist[k] = Map<String, dynamic>.from(d);
        }
        listRevision.value++;
      },
      changes: listRevision,
      timeOf: (d) => (d['a'] as num?)?.toInt(),
    ),
    SyncSource(
      kind: 'progress',
      snapshot: () async => {for (final e in progress.entries) e.key: Map<String, dynamic>.from(e.value)},
      apply: (k, d) async {
        if (d == null) {
          progress.remove(k);
        } else {
          progress[k] = Map<String, dynamic>.from(d);
        }
        progressRevision.value++;
      },
      changes: progressRevision,
      timeOf: (d) => (d['u'] as num?)?.toInt(),
      merge: WatchProgress.syncMerge,
    ),
  ];

  void bumpList() => listRevision.value++;
  void bumpProgress() => progressRevision.value++;
}

Map<String, dynamic> _showProgress({
  required int s,
  required int e,
  required int posMs,
  required int updatedMs,
  required Map<String, double> episodes,
  required Map<String, int> marks,
}) => {
  'media': {
    'id': 1396,
    'title': 'Breaking Bad',
    'tv': true,
    'overview': '',
    'date': '2008-01-20',
  },
  's': s,
  'e': e,
  'p': posMs,
  'd': 2700000,
  'u': updatedMs,
  'x': episodes,
  'w': marks,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LanSyncCrypto & LanPairingToken', () {
    test('pairing tokens roundtrip URI and JSON formats cleanly', () {
      final secret = LanSyncCrypto.generateSecretHex();
      final id = LanSyncCrypto.deriveBubbleId(secret);
      final token = LanPairingToken(
        bubbleId: id,
        secretHex: secret,
        host: '192.168.1.44',
        port: 47832,
        deviceName: 'Living Room TV',
      );
      final encoded = token.encode();
      final decoded = LanPairingToken.parse(encoded)!;
      expect(decoded.bubbleId, id);
      expect(decoded.secretHex, secret);
      expect(decoded.host, '192.168.1.44');
      expect(decoded.port, 47832);
      expect(decoded.deviceName, 'Living Room TV');

      final jsonParsed = LanPairingToken.parse(json.encode({'id': id, 'k': secret, 'h': '10.0.0.5', 'p': 47832}))!;
      expect(jsonParsed.bubbleId, id);
      expect(jsonParsed.host, '10.0.0.5');
    });

    test('HMAC request verification enforces body integrity and timestamp replay window', () {
      final secret = LanSyncCrypto.generateSecretHex();
      final body = utf8.encode('{"hello":1}');
      final now = 1700000000000;
      final sig = LanSyncCrypto.signRequest(
        secretHex: secret,
        method: 'POST',
        path: '/v1/sync/exchange',
        tsMs: now,
        nonce: 'nonce123456',
        bodyBytes: body,
      );
      expect(
        LanSyncCrypto.verifyRequest(
          secretHex: secret,
          method: 'POST',
          path: '/v1/sync/exchange',
          tsMs: now,
          nonce: 'nonce123456',
          bodyBytes: body,
          signatureHex: sig,
          nowMs: now + 5000,
        ),
        isTrue,
      );
      expect(
        LanSyncCrypto.verifyRequest(
          secretHex: secret,
          method: 'POST',
          path: '/v1/sync/exchange',
          tsMs: now,
          nonce: 'nonce123456',
          bodyBytes: utf8.encode('{"hello":2}'),
          signatureHex: sig,
          nowMs: now + 5000,
        ),
        isFalse,
      );
      expect(
        LanSyncCrypto.verifyRequest(
          secretHex: secret,
          method: 'POST',
          path: '/v1/sync/exchange',
          tsMs: now - 900000,
          nonce: 'nonce123456',
          bodyBytes: body,
          signatureHex: sig,
          nowMs: now,
        ),
        isFalse,
      );
    });
  });

  group('LanBubbleNode leave/rejoin bubble & concurrent merges', () {
    test('converges offline small-bubble deletions, additions, and concurrent episode watches without server', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
      SharedPreferences.setMockInitialValues({});
      final prefsA = await SharedPreferences.getInstance();
      final storeA = _MemStore();
      final storeB = _MemStore();

      final nodeA = LanBubbleNode(
        prefs: prefsA,
        enableUdp: false,
        bindAddress: InternetAddress.loopbackIPv4,
        activeProfileProvider: () => 'default',
        initialIdentity: const LanDeviceIdentity(deviceId: 'devA', deviceName: 'Desktop', platform: 'windows'),
      );
      await nodeA.initialize(storeA.sources(), overridePort: 0);

      SharedPreferences.setMockInitialValues({});
      final prefsB = await SharedPreferences.getInstance();
      final isolatedB = LanBubbleNode(
        prefs: prefsB,
        enableUdp: false,
        bindAddress: InternetAddress.loopbackIPv4,
        activeProfileProvider: () => 'default',
        initialIdentity: const LanDeviceIdentity(deviceId: 'devB', deviceName: 'Phone', platform: 'android'),
      );
      await isolatedB.initialize(storeB.sources(), overridePort: 0);

      try {
        // Seed initial shared list item on A
        storeA.mylist['movie_keep'] = {'a': 1000, 'm': {'id': 10, 'title': 'Keep Me'}};
        storeA.mylist['movie_drop'] = {'a': 1000, 'm': {'id': 11, 'title': 'Drop Later'}};
        final token = await nodeA.createBubble();
        await isolatedB.joinBubble(token);
        await isolatedB.syncAllPeers();

        expect(storeB.mylist.keys, containsAll(['movie_keep', 'movie_drop']));

        // Step outside the bubble cleanly: pause sync / offline edits on both
        await isolatedB.setEnabled(false);

        // Inside bubble (Device A): delete 'movie_drop' + watch S1E2 of show 1396
        storeA.mylist.remove('movie_drop');
        storeA.bumpList();
        storeA.progress['tv/1396'] = _showProgress(
          s: 1,
          e: 2,
          posMs: 1200000,
          updatedMs: 2000,
          episodes: {'S1E1': 1.0, 'S1E2': 1.0},
          marks: {'S1E2': 2000},
        );
        storeA.bumpProgress();
        await Future<void>.delayed(const Duration(milliseconds: 450));

        // Outside bubble (Device B, phone on the train): add 'movie_road' + watch S1E3 of show 1396
        storeB.mylist['movie_road'] = {'a': 2500, 'm': {'id': 12, 'title': 'Watched Offline'}};
        storeB.progress['tv/1396'] = _showProgress(
          s: 1,
          e: 3,
          posMs: 900000,
          updatedMs: 3000,
          episodes: {'S1E1': 1.0, 'S1E3': 1.0},
          marks: {'S1E3': 3000},
        );

        // Step back into the LAN bubble on Device B
        await isolatedB.setEnabled(true);
        await isolatedB.syncAllPeers();
        await nodeA.syncAllPeers();

        // Tombstone prevents zombie resurrection of 'movie_drop' on BOTH devices
        expect(storeA.mylist.containsKey('movie_drop'), isFalse);
        expect(storeB.mylist.containsKey('movie_drop'), isFalse);
        expect(storeA.mylist.containsKey('movie_road'), isTrue);
        expect(storeB.mylist.containsKey('movie_keep'), isTrue);

        // Episode-level CRDT merge kept BOTH S1E2 (from TV/PC) and S1E3 (from Phone)!
        final epsA = Map<String, dynamic>.from(storeA.progress['tv/1396']!['x'] as Map);
        final epsB = Map<String, dynamic>.from(storeB.progress['tv/1396']!['x'] as Map);
        expect(epsA.keys, containsAll(['S1E1', 'S1E2', 'S1E3']));
        expect(epsB.keys, containsAll(['S1E1', 'S1E2', 'S1E3']));
        expect(nodeA.deviceCursorsFor('tv/1396').keys, contains('devB'));
      } finally {
        await nodeA.dispose();
        await isolatedB.dispose();
      }
      }, _TestHttpOverrides());
    });

    test('keeps concurrent profiles isolated and rejects unauthenticated requests with 401', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
      SharedPreferences.setMockInitialValues({});
      final prefsA = await SharedPreferences.getInstance();
      final storeA = _MemStore();
      var profileA = 'p1';
      final nodeA = LanBubbleNode(
        prefs: prefsA,
        enableUdp: false,
        bindAddress: InternetAddress.loopbackIPv4,
        activeProfileProvider: () => profileA,
        initialIdentity: const LanDeviceIdentity(deviceId: 'devA', deviceName: 'TV', platform: 'android'),
      );
      await nodeA.initialize(storeA.sources(), overridePort: 0);

      SharedPreferences.setMockInitialValues({});
      final prefsB = await SharedPreferences.getInstance();
      final storeB = _MemStore();
      final nodeB = LanBubbleNode(
        prefs: prefsB,
        enableUdp: false,
        bindAddress: InternetAddress.loopbackIPv4,
        activeProfileProvider: () => 'p2',
        initialIdentity: const LanDeviceIdentity(deviceId: 'devB', deviceName: 'Phone', platform: 'ios'),
      );
      await nodeB.initialize(storeB.sources(), overridePort: 0);

      final rawHttp = HttpClient();
      try {
        final token = await nodeA.createBubble();
        storeA.mylist['p1_only'] = {'a': 1000, 'm': {'id': 1, 'title': 'User 1'}};
        storeB.mylist['p2_only'] = {'a': 1500, 'm': {'id': 2, 'title': 'User 2'}};

        // Unauthenticated peer request gets 401
        final badReq = await rawHttp.postUrl(Uri.parse('http://127.0.0.1:${nodeA.httpPort}/v1/sync/exchange'));
        badReq.write('{}');
        final badRes = await badReq.close();
        expect(badRes.statusCode, HttpStatus.unauthorized);
        await badRes.drain<void>();

        await nodeB.joinBubble(token);
        await nodeB.syncAllPeers();

        // Profile 1 stays clean on Device A while Profile 2 was staged until switch
        expect(storeA.mylist.containsKey('p2_only'), isFalse);
        expect(storeA.mylist.containsKey('p1_only'), isTrue);

        // Simulate profile switch to p2 on Device A -> p2 item hydrates immediately!
        nodeA.pause();
        storeA.mylist.clear();
        profileA = 'p2';
        await nodeA.resume();
        expect(storeA.mylist.containsKey('p2_only'), isTrue);
      } finally {
        rawHttp.close(force: true);
        await nodeA.dispose();
        await nodeB.dispose();
      }
      }, _TestHttpOverrides());
    });

    test('Profiles.mine preserves device.lan.* keys across profile swaps', () {
      expect(Profiles.mine('device.lan.identity'), isFalse);
      expect(Profiles.mine('device.lan.bubble'), isFalse);
      expect(Profiles.mine('device.lan.ledger'), isFalse);
    });
  });

  group('LAN Sync Settings UI viewport smoke test', () {
    testWidgets('LanSyncSettingsView renders cleanly at phone (390x844) and TV (960x540) with Pressable controls', (t) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final node = LanBubbleNode(
        prefs: prefs,
        enableUdp: false,
        bindAddress: InternetAddress.loopbackIPv4,
      );
      await node.initialize(const [], overridePort: 0);
      final errors = <FlutterErrorDetails>[];
      final prev = FlutterError.onError;
      FlutterError.onError = errors.add;
      try {
        for (final size in const [Size(390, 844), Size(960, 540)]) {
          t.view.physicalSize = size;
          t.view.devicePixelRatio = 1.0;
          addTearDown(t.view.reset);
          await t.pumpWidget(const SizedBox.shrink());
          await t.pumpWidget(
            MaterialApp(
              theme: ThemeData.dark(),
              home: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: LanSyncSettingsView(node: node),
                ),
              ),
            ),
          );
          await t.pump(const Duration(milliseconds: 50));
          expect(find.text('LAN Bubble Sync'), findsOneWidget);
          expect(find.byType(Pressable), findsWidgets);
        }
        expect(errors, isEmpty);
      } finally {
        FlutterError.onError = prev;
        await node.dispose();
      }
    });

    test('zero-typing TV pairing works via 6-digit PIN (with brute-force lockout), 1-tap offer, and QR web bridge', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        SharedPreferences.setMockInitialValues({});
        final prefsA = await SharedPreferences.getInstance();
        final storeA = _MemStore();
        final nodeA = LanBubbleNode(
          prefs: prefsA,
          enableUdp: false,
          bindAddress: InternetAddress.loopbackIPv4,
          initialIdentity: const LanDeviceIdentity(deviceId: 'dev_pc', deviceName: 'Desktop PC', platform: 'windows'),
        );

        SharedPreferences.setMockInitialValues({});
        final prefsB = await SharedPreferences.getInstance();
        final storeB = _MemStore();
        final nodeB = LanBubbleNode(
          prefs: prefsB,
          enableUdp: false,
          bindAddress: InternetAddress.loopbackIPv4,
          initialIdentity: const LanDeviceIdentity(deviceId: 'dev_tv', deviceName: 'Living Room TV', platform: 'android'),
        );

        try {
          await nodeA.initialize(storeA.sources(), overridePort: 0);
          await nodeB.initialize(storeB.sources(), overridePort: 0);
          await nodeB.setEnabled(true);
          expect(nodeB.isListening, isTrue);
          expect(nodeB.httpPort, greaterThan(0));

          final tokenA = await nodeA.createBubble(preferredPort: 0);
          storeA.mylist['item1'] = {'id': 1, 'title': 'Blade Runner', 'a': 5000};
          storeA.bumpList();

          // 1) Wrong PINs trigger 5-attempt brute-force lockout, then valid 6-digit PIN succeeds.
          final pinSess = await nodeA.openPairPinWindow();
          final wrongPin = pinSess.pin == '000000' ? '111111' : '000000';
          for (var i = 0; i < 5; i++) {
            await expectLater(
              nodeB.joinWithPin(host: '127.0.0.1', port: nodeA.httpPort, pin: wrongPin),
              throwsA(isA<HttpException>()),
            );
          }
          expect(nodeA.activePairPin.value, isNull);

          final freshPin = await nodeA.openPairPinWindow();
          await nodeB.joinWithPin(host: '127.0.0.1', port: nodeA.httpPort, pin: freshPin.pin);
          await nodeB.syncAllPeers();
          expect(nodeB.config.value.bubbleId, tokenA.bubbleId);
          expect(storeB.mylist['item1']?['title'], 'Blade Runner');

          // 2) Reset nodeB and verify 1-tap offer sent from paired nodeA -> acceptPendingPairOffer on TV.
          await nodeB.leaveBubble();
          await nodeB.setEnabled(true);
          final targetDev = UnpairedLanDevice(
            deviceId: 'dev_tv',
            deviceName: 'Living Room TV',
            platform: 'android',
            host: '127.0.0.1',
            port: nodeB.httpPort,
          );
          final confirmCode = await nodeA.sendPairOfferToDevice(targetDev);
          final offer = nodeB.pendingPairOffer.value;
          expect(offer, isNotNull);
          expect(offer!.confirmCode, confirmCode);
          expect(offer.senderDeviceName, 'Desktop PC');
          expect(await nodeB.acceptPendingPairOffer(), isTrue);
          expect(nodeB.config.value.bubbleId, tokenA.bubbleId);

          // 3) Reset nodeB and verify local Phone-Camera QR web bridge (GET/POST /pair).
          await nodeB.leaveBubble();
          await nodeB.setEnabled(true);
          final webSess = await nodeB.openWebPairSession();
          final client = HttpClient();
          try {
            final getReq = await client.getUrl(Uri.parse(webSess.url));
            final getRes = await getReq.close();
            expect(getRes.statusCode, 200);
            final html = await utf8.decoder.bind(getRes).join();
            expect(html, contains('Add Living Room TV to Bubble'));

            final inviteUri = (await nodeA.buildInviteToken())!.encode();
            final postReq = await client.postUrl(Uri.parse('http://127.0.0.1:${nodeB.httpPort}/pair'));
            postReq.headers.contentType = ContentType('application', 'x-www-form-urlencoded');
            postReq.write(Uri(queryParameters: {'c': webSess.code, 'token': inviteUri}).query);
            final postRes = await postReq.close();
            expect(postRes.statusCode, 200);
            await postRes.drain<void>();
          } finally {
            client.close(force: true);
          }
          // Wait briefly for post-response joinBubble microtask to settle.
          for (var i = 0; i < 20 && !nodeB.config.value.paired; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 25));
          }
          expect(nodeB.config.value.bubbleId, tokenA.bubbleId);
        } finally {
          await nodeA.dispose();
          await nodeB.dispose();
        }
      }, _TestHttpOverrides());
    });

    testWidgets('QR & 6-digit PIN pairing dialogs fit phone (390x844) and TV (960x540) cleanly', (t) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final node = LanBubbleNode(
        prefs: prefs,
        enableUdp: false,
        bindAddress: InternetAddress.loopbackIPv4,
      );
      await node.initialize(const [], overridePort: 0);
      await node.setEnabled(true);
      final errors = <String>[];
      final prev = FlutterError.onError;
      FlutterError.onError = (d) => errors.add(d.exceptionAsString());
      try {
        for (final size in const [Size(390, 844), Size(960, 540)]) {
          t.view.physicalSize = size;
          t.view.devicePixelRatio = 1.0;
          addTearDown(t.view.reset);
          await t.pumpWidget(
            MaterialApp(
              theme: ThemeData.dark(),
              home: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: LanSyncSettingsView(node: node),
                ),
              ),
            ),
          );
          await t.pump(const Duration(milliseconds: 50));
          expect(find.text('Phone QR'), findsOneWidget);

          await t.ensureVisible(find.text('Phone QR'));
          await t.pumpAndSettle();
          await t.tap(find.text('Phone QR'));
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
          await t.pumpAndSettle();
          expect(find.text('Scan with Phone Camera'), findsOneWidget);
          await t.ensureVisible(find.text('Close'));
          await t.pumpAndSettle();
          await t.tap(find.text('Close'));
          await t.pumpAndSettle();

          await t.ensureVisible(find.text('6-Digit Code'));
          await t.pumpAndSettle();
          await t.tap(find.text('6-Digit Code'));
          await t.pumpAndSettle();
          expect(find.text('Pair with 6-Digit Code'), findsOneWidget);
          await t.ensureVisible(find.text('Cancel'));
          await t.pumpAndSettle();
          await t.tap(find.text('Cancel'));
          await t.pumpAndSettle();
        }
        await t.pumpWidget(const SizedBox.shrink());
        expect(errors, isEmpty);
      } finally {
        FlutterError.onError = prev;
        await t.runAsync(node.dispose);
      }
    });
  });
}
