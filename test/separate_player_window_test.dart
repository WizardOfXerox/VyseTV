import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/playback/separate_player_window.dart';

void main() {
  test('SeparatePlayerWindow.argPath extracts payload path cleanly', () {
    expect(SeparatePlayerWindow.argPath([]), isNull);
    expect(SeparatePlayerWindow.argPath(['--other', 'foo']), isNull);
    expect(SeparatePlayerWindow.argPath(['--player-window']), isNull);
    expect(SeparatePlayerWindow.argPath(['--player-window', 'C:\\tmp\\p.json']), 'C:\\tmp\\p.json');
  });

  test('PlayerWindowPayload round-trips media, episode, and direct stream metadata', () {
    const p = PlayerWindowPayload(
      mediaJson: {'id': 603, 'title': 'The Matrix', 'tv': false, 'date': '1999'},
      season: 1,
      episode: 2,
      episodeName: 'Reloaded',
      streamUrl: 'https://example.com/video.m3u8',
      streamHeaders: {'Referer': 'https://example.com/'},
      streamHls: true,
      streamTitle: 'Matrix Stream',
      startAtMs: 42000,
    );
    final back = PlayerWindowPayload.fromJson(p.toJson());
    expect(back, isNotNull);
    expect(back!.media.id, 603);
    expect(back.media.title, 'The Matrix');
    expect(back.playerEpisode?.number, 2);
    expect(back.directPlayback?.url, 'https://example.com/video.m3u8');
    expect(back.directPlayback?.hls, isTrue);
    expect(back.startAtMs, 42000);
    expect(back.windowTitle, contains('The Matrix'));
  });
}
