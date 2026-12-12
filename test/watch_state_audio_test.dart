// The room's state carries the host's sound pick to guests (and old rooms without it still read).
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart';
import 'package:vyse_tv/data/party/watch_party.dart';

void main() {
  const film = Media(id: 157336, title: 'Interstellar', isTv: false);

  test("the host's sound pick goes to guests and back", () {
    final s = WatchState(media: film, audio: 'Hindi', subDelay: 1.5);
    final back = WatchState.fromJson(s.toJson())!;
    expect(back.audio, 'Hindi');
    expect(back.subDelay, 1.5);
  });

  test('a state without one (an older app, or no pick) has none', () {
    final j = WatchState(media: film).toJson();
    expect(j.containsKey('audio'), isFalse);
    expect(WatchState.fromJson(j)!.audio, isNull);
  });
}
