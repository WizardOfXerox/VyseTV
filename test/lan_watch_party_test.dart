import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart' show Media;
import 'package:vyse_tv/data/party/lan_watch_party.dart';

void main() {
  test('LanWatchParty.generateCode returns 6 uppercase unambiguous characters', () {
    final codes = {for (var i = 0; i < 40; i++) LanWatchParty.generateCode()};
    expect(codes.length, greaterThan(30));
    for (final c in codes) {
      expect(c, matches(RegExp(r'^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{6}$')));
    }
  });

  test('LanWatchState round-trips JSON and projects elapsed position while playing', () {
    const media = Media(id: 603, title: 'The Matrix', isTv: false, year: '1999');
    final state = LanWatchState(
      mediaJson: LanWatchState.mediaToJson(media),
      positionSec: 120,
      playing: true,
      rate: 1.5,
      seq: 7,
      atMs: 100000,
      updatedBy: 'Host',
    );
    final decoded = LanWatchState.fromJson(state.toJson());
    expect(decoded, isNotNull);
    expect(decoded!.media.id, 603);
    expect(decoded.media.title, 'The Matrix');
    expect(decoded.seq, 7);
    expect(decoded.expectedPositionSeconds(nowMs: 110000), closeTo(135.0, 0.01));

    final paused = decoded.copyWith(playing: false);
    expect(paused.expectedPositionSeconds(nowMs: 150000), closeTo(120.0, 0.01));
  });

  test('LanPartyRoom and LanPartyChatMessage round-trip JSON cleanly', () {
    const room = LanPartyRoom(
      id: 'lan-abc',
      code: 'K7M9P2',
      name: 'Movie Night',
      hostDeviceId: 'dev-1',
      hostDeviceName: 'PC',
      everyoneControls: false,
      members: [
        LanPartyMember(deviceId: 'dev-1', deviceName: 'PC', displayName: 'Alex', isHost: true),
        LanPartyMember(deviceId: 'dev-2', deviceName: 'Phone', displayName: 'Sam'),
      ],
      updatedAtMs: 5000,
    );
    final back = LanPartyRoom.fromJson(room.toJson());
    expect(back, isNotNull);
    expect(back!.code, 'K7M9P2');
    expect(back.members.length, 2);
    expect(back.canControl('dev-1'), isTrue);
    expect(back.canControl('dev-2'), isFalse);

    const msg = LanPartyChatMessage(id: 'm-1', senderId: 'dev-2', senderName: 'Sam', body: 'Ready!', atMs: 5100);
    final msgBack = LanPartyChatMessage.fromJson(msg.toJson());
    expect(msgBack, isNotNull);
    expect(msgBack!.body, 'Ready!');
  });
}
