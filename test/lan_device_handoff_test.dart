import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart' show Media;
import 'package:vyse_tv/data/lan_sync/lan_bubble_sync.dart';
import 'package:vyse_tv/data/lan_sync/lan_handoff.dart';
import 'package:vyse_tv/data/lan_sync/lan_sync_models.dart';
import 'package:vyse_tv/data/party/watch_party.dart';
import 'package:vyse_tv/data/sources/addons.dart';
import 'package:vyse_tv/screens/player/lan_handoff_sheet.dart';
import 'package:vyse_tv/screens/profile/lan_sync_settings.dart';
import 'package:vyse_tv/widgets/common.dart';

class _TestHttpOverrides extends HttpOverrides {}

HandoffPayload _sampleVideoPayload(String fromId, String fromName) => HandoffPayload(
  id: 'movie/550',
  kind: 'video',
  profileId: 'default',
  fromDeviceId: fromId,
  fromDeviceName: fromName,
  title: 'Fight Club',
  subtitle: '1999',
  mediaJson: const {
    'id': 550,
    'title': 'Fight Club',
    'tv': false,
    'overview': '',
    'date': '1999-10-15',
  },
  positionMs: 345000,
  durationMs: 8340000,
  rate: 1.25,
  playing: true,
  subDelay: -0.4,
  subtitleTrack: const {'id': 'sub1', 'lang': 'en', 'format': 'srt', 'url': 'https://subs.test/fc.srt'},
  source: const {'kind': 'addon', 'url': 'https://addon.test/manifest.json'},
  directStreamUrl: HandoffPayload.sanitizeDirectUrl('http://127.0.0.1:49999/proxy/stream'),
  sentAtMs: 1700000000000,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('HandoffPayload URL sanitization & serialization', () {
    test('strips sender loopback proxy URLs while preserving remote HTTP/HTTPS URLs', () {
      expect(HandoffPayload.sanitizeDirectUrl('http://127.0.0.1:50123/hls.m3u8'), isNull);
      expect(HandoffPayload.sanitizeDirectUrl('http://localhost:8080/video.mp4'), isNull);
      expect(HandoffPayload.sanitizeDirectUrl('http://[::1]:8080/video.mp4'), isNull);
      expect(HandoffPayload.sanitizeDirectUrl('https://cdn.example.com/movie.mp4'), 'https://cdn.example.com/movie.mp4');
    });

    test('preserves server, outside flag, direct headers, and addon manifestUrl across handoff', () {
      const payload = HandoffPayload(
        id: 'movie/550',
        kind: 'video',
        profileId: 'default',
        fromDeviceId: 'pc1',
        fromDeviceName: 'Desktop',
        title: 'Fight Club',
        server: 'VidSrc·1080p',
        outside: true,
        directStreamUrl: 'https://cdn.example.com/master.m3u8',
        directStreamHeaders: {'Referer': 'https://player.example.com/'},
        directStreamHls: true,
      );
      final round = HandoffPayload.fromJson(payload.toJson())!;
      expect(round.server, 'VidSrc·1080p');
      expect(round.outside, isTrue);
      expect(round.directStreamUrl, 'https://cdn.example.com/master.m3u8');
      expect(round.directStreamHeaders, {'Referer': 'https://player.example.com/'});
      expect(round.directStreamHls, isTrue);

      for (final kind in const ['live_tv', 'music', 'audiobook', 'radio']) {
        final p = HandoffPayload(
          id: '$kind:1',
          kind: kind,
          profileId: 'default',
          fromDeviceId: 'pc1',
          fromDeviceName: 'Desktop',
          title: 'Item $kind',
          subtitle: 'Sub $kind',
          source: {'kind': kind},
        );
        final dec = HandoffPayload.fromJson(p.toJson())!;
        expect(dec.kind, kind);
        expect(dec.source?['kind'], kind);
      }

      const addon = Addon(
        manifestUrl: 'https://custom-addon.example.com/manifest.json',
        id: 'custom.addon',
        name: 'Custom Addon',
        streams: true,
      );
      const target = AddonTarget(type: 'movie', imdb: 'tt0137523', tmdb: 550);
      final jsonSource = WatchParty.sourceJson(
        AddonPick(
          AddonStream(addon: addon, url: 'https://cdn.example.com/video.mp4', text: '1080p'),
          target,
        ),
      );
      final restored = WatchParty.sourcePick(
        WatchState(media: const Media(id: 550, title: 'Fight Club', isTv: false), source: jsonSource),
      );
      expect(restored, isNotNull);
      expect(restored!.stream.addon.manifestUrl, 'https://custom-addon.example.com/manifest.json');
      expect(restored.stream.url, 'https://cdn.example.com/video.mp4');
    });
  });

  group('LanHandoffService push, pull takeover, remote control & LAN byte-range file stream', () {
    test('pushes playback from phone to TV, pauses phone, and runs companion remote commands', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        SharedPreferences.setMockInitialValues({});
        final prefsA = await SharedPreferences.getInstance();
        final nodeA = LanBubbleNode(
          prefs: prefsA,
          enableUdp: false,
          bindAddress: InternetAddress.loopbackIPv4,
          initialIdentity: const LanDeviceIdentity(deviceId: 'phone1', deviceName: 'Pixel Phone', platform: 'android'),
        );
        await nodeA.initialize(const [], overridePort: 0);

        SharedPreferences.setMockInitialValues({});
        final prefsB = await SharedPreferences.getInstance();
        final nodeB = LanBubbleNode(
          prefs: prefsB,
          enableUdp: false,
          bindAddress: InternetAddress.loopbackIPv4,
          initialIdentity: const LanDeviceIdentity(deviceId: 'tv1', deviceName: 'Living Room TV', platform: 'android'),
        );
        await nodeB.initialize(const [], overridePort: 0);

        final handoffA = LanHandoffService(nodeA);
        final handoffB = LanHandoffService(nodeB);

        var phoneYielded = false;
        HandoffPayload? tvReceived;
        var tvPlaying = false;
        var tvPosMs = 0;
        var tvSubDelay = 0.0;

        handoffA.start(onIncomingHandoff: (_) async => false);
        handoffA.attachActivePlayer(
          HandoffPlayerDelegate(
            capturePayload: () async => _sampleVideoPayload('phone1', 'Pixel Phone'),
            pauseOrYield: () async {
              phoneYielded = true;
            },
            applyCommand: (_) async => null,
          ),
        );

        handoffB.start(
          onIncomingHandoff: (payload) async {
            tvReceived = payload;
            tvPlaying = true;
            tvPosMs = payload.positionMs;
            tvSubDelay = payload.subDelay;
            return true;
          },
        );
        handoffB.attachActivePlayer(
          HandoffPlayerDelegate(
            capturePayload: () async => _sampleVideoPayload('tv1', 'Living Room TV').copyWith(positionMs: tvPosMs),
            pauseOrYield: () async {
              tvPlaying = false;
            },
            applyCommand: (cmd) async {
              switch (cmd.type) {
                case LanRemoteCommandType.togglePause:
                  tvPlaying = !tvPlaying;
                case LanRemoteCommandType.seekByMs:
                  tvPosMs += (cmd.numValue ?? 0).round();
                case LanRemoteCommandType.setSubDelay:
                  tvSubDelay = cmd.numValue ?? 0;
                case LanRemoteCommandType.stop:
                  tvPlaying = false;
                  return null;
                default:
                  break;
              }
              return LanPlaybackPresence(
                peer: nodeB.peers.value.first,
                title: 'Fight Club',
                subtitle: '1999',
                positionMs: tvPosMs,
                durationMs: 8340000,
                playing: tvPlaying,
                updatedMs: DateTime.now().millisecondsSinceEpoch,
              );
            },
          ),
        );

        try {
          final invite = await nodeA.createBubble();
          await nodeB.joinBubble(invite);
          await nodeB.syncAllPeers();

          final tvPeer = nodeA.peers.value.firstWhere((p) => p.deviceId == 'tv1');
          final pushed = await handoffA.pushToPeer(tvPeer, _sampleVideoPayload('phone1', 'Pixel Phone'));
          expect(pushed, isTrue);
          expect(phoneYielded, isTrue);
          expect(tvReceived?.title, 'Fight Club');
          expect(tvReceived?.positionMs, 345000);
          expect(tvReceived?.directStreamUrl, isNull, reason: 'sender loopback proxy URL must not leak to receiver');
          expect(tvReceived?.source?['url'], 'https://addon.test/manifest.json');

          // Phone acts as companion remote for TV
          final pausedPres = await handoffA.sendRemoteCommand(tvPeer, const LanRemoteCommand(type: LanRemoteCommandType.togglePause));
          expect(pausedPres?.playing, isFalse);

          final seekedPres = await handoffA.sendRemoteCommand(
            tvPeer,
            const LanRemoteCommand(type: LanRemoteCommandType.seekByMs, numValue: 15000),
          );
          expect(seekedPres?.positionMs, 360000);

          await handoffA.sendRemoteCommand(
            tvPeer,
            const LanRemoteCommand(type: LanRemoteCommandType.setSubDelay, numValue: 0.5),
          );
          expect(tvSubDelay, 0.5);

          // Pull / Takeover from TV back onto Phone!
          HandoffPayload? pulledPayload;
          handoffA.start(
            onIncomingHandoff: (p) async {
              pulledPayload = p;
              return true;
            },
          );
          final taken = await handoffA.pullFromPeer(tvPeer);
          expect(taken?.positionMs, 360000);
          expect(pulledPayload?.positionMs, 360000);
          expect(tvPlaying, isFalse);
        } finally {
          handoffA.dispose();
          handoffB.dispose();
          await nodeA.dispose();
          await nodeB.dispose();
        }
      }, _TestHttpOverrides());
    });

    test('serves authenticated partial byte-range HTTP 206 streams for handed-off offline downloads', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final dir = Directory.systemTemp.createTempSync('vyse_handoff_file_');
        final sampleFile = File('${dir.path}${Platform.pathSeparator}sample.mp4')..writeAsStringSync('0123456789ABCDEF');

        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final node = LanBubbleNode(
          prefs: prefs,
          enableUdp: false,
          bindAddress: InternetAddress.loopbackIPv4,
          initialIdentity: const LanDeviceIdentity(deviceId: 'pc1', deviceName: 'Desktop', platform: 'windows'),
        );
        await node.initialize(const [], overridePort: 0);
        final handoff = LanHandoffService(node);
        handoff.start(onIncomingHandoff: (_) async => false);

        final client = HttpClient();
        try {
          await node.createBubble();
          final streamPath = handoff.registerLocalFileStream(sampleFile);
          final uri = Uri.parse('http://127.0.0.1:${node.httpPort}$streamPath');

          // Unauthenticated caller must get 401
          final unauthReq = await client.getUrl(uri);
          final unauthRes = await unauthReq.close();
          expect(unauthRes.statusCode, HttpStatus.unauthorized);
          await unauthRes.drain<void>();

          // Authenticated byte-range request gets HTTP 206 + exact slice
          final req = await client.getUrl(uri);
          final hdrs = node.buildSignedHeaders('GET', streamPath);
          hdrs.forEach(req.headers.set);
          req.headers.set(HttpHeaders.rangeHeader, 'bytes=4-9');
          final res = await req.close();
          expect(res.statusCode, HttpStatus.partialContent);
          expect(res.headers.value(HttpHeaders.contentRangeHeader), 'bytes 4-9/16');
          final body = await utf8.decoder.bind(res).join();
          expect(body, '456789');
        } finally {
          client.close(force: true);
          handoff.dispose();
          await node.dispose();
          try {
            dir.deleteSync(recursive: true);
          } catch (_) {}
        }
      }, _TestHttpOverrides());
    });
  });

  group('LanSwitchDeviceView UI viewport smoke test', () {
    testWidgets('renders cleanly at phone (390x844) and TV (960x540) viewports', (t) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final node = LanBubbleNode(prefs: prefs, enableUdp: false, bindAddress: InternetAddress.loopbackIPv4);
      await t.runAsync(() => node.initialize(const [], overridePort: 0));
      final handoff = LanHandoffService(node);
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
                body: Center(
                  child: LanSwitchDeviceView(
                    node: node,
                    handoff: handoff,
                    capturePayload: () async => _sampleVideoPayload('self', 'Device'),
                  ),
                ),
              ),
            ),
          );
          await t.pump(const Duration(milliseconds: 50));
          expect(find.text('Cast & Devices'), findsOneWidget);
          expect(find.byType(Pressable), findsWidgets);
        }
        expect(errors, isEmpty);
      } finally {
        FlutterError.onError = prev;
        handoff.dispose();
        await t.runAsync(node.dispose);
      }
    });
  });

  group('Standby audio delegate & TV QR scanner hiding', () {
    test('standby audio delegate answers takeover when no primary video delegate is attached', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        SharedPreferences.setMockInitialValues({});
        final prefsA = await SharedPreferences.getInstance();
        final nodeA = LanBubbleNode(
          prefs: prefsA,
          enableUdp: false,
          bindAddress: InternetAddress.loopbackIPv4,
          initialIdentity: const LanDeviceIdentity(deviceId: 'phone_audio', deviceName: 'Phone', platform: 'android'),
        );
        await nodeA.initialize(const [], overridePort: 0);
        SharedPreferences.setMockInitialValues({});
        final prefsB = await SharedPreferences.getInstance();
        final nodeB = LanBubbleNode(
          prefs: prefsB,
          enableUdp: false,
          bindAddress: InternetAddress.loopbackIPv4,
          initialIdentity: const LanDeviceIdentity(deviceId: 'tv_audio', deviceName: 'TV', platform: 'android'),
        );
        await nodeB.initialize(const [], overridePort: 0);
        final hA = LanHandoffService(nodeA);
        final hB = LanHandoffService(nodeB);
        var audioPaused = false;
        hA.start(onIncomingHandoff: (_) async => true);
        hB.start(onIncomingHandoff: (_) async => true);
        hA.attachStandbyAudioDelegate(HandoffPlayerDelegate(
          capturePayload: () async => const HandoffPayload(
            id: 'music:track1',
            kind: 'music',
            profileId: 'default',
            fromDeviceId: 'a',
            fromDeviceName: 'Phone',
            title: 'Nightcall',
          ),
          pauseOrYield: () async => audioPaused = true,
          applyCommand: (_) async => null,
        ));
        try {
          final invite = await nodeA.createBubble();
          await nodeB.joinBubble(invite);
          await nodeB.syncAllPeers();
          final peerAOnB = nodeB.peers.value.first;
          final taken = await hB.pullFromPeer(peerAOnB);
          expect(taken?.kind, 'music');
          expect(taken?.title, 'Nightcall');
          expect(audioPaused, isTrue);
        } finally {
          hA.dispose();
          hB.dispose();
          await nodeA.dispose();
          await nodeB.dispose();
        }
      }, _TestHttpOverrides());
    });

    testWidgets('hides Scan QR button on non-camera TV targets when canScanQrOverride is false', (t) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final node = LanBubbleNode(prefs: prefs, enableUdp: false, bindAddress: InternetAddress.loopbackIPv4);
      await t.runAsync(() => node.initialize(const [], overridePort: 0));
      try {
        await t.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: SingleChildScrollView(
                child: LanSyncSettingsView(node: node, canScanQrOverride: false),
              ),
            ),
          ),
        );
        await t.pump(const Duration(milliseconds: 50));
        expect(find.text('Scan QR'), findsNothing);
        expect(find.text('Phone QR'), findsOneWidget);
      } finally {
        await t.runAsync(node.dispose);
      }
    });
  });
}
