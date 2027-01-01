import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/screens/player/player_menus.dart';

void main() {
  test('sortFilmSourcesByResults puts playing and ready-with-links first, preserving order', () {
    final sources = [
      const MenuFilmSource(id: 'dead1', name: 'Dead 1', note: '', state: SourceState.dead),
      const MenuFilmSource(id: 'untried', name: 'Untried', note: ''),
      const MenuFilmSource(id: 'servers', name: 'Movy', note: '', servers: true, state: SourceState.ready),
      const MenuFilmSource(id: 'loading', name: 'Loading', note: '', state: SourceState.loading),
      const MenuFilmSource(
        id: 'ready1',
        name: 'Ready 1',
        note: '',
        state: SourceState.ready,
        links: [MenuLink(name: '1080p', state: SourceState.ready)],
      ),
      const MenuFilmSource(id: 'dead2', name: 'Dead 2', note: '', state: SourceState.dead),
      const MenuFilmSource(
        id: 'playing',
        name: 'Playing',
        note: '',
        state: SourceState.ready,
        links: [MenuLink(name: '1080p', state: SourceState.ready, current: true)],
      ),
      const MenuFilmSource(
        id: 'ready2',
        name: 'Ready 2',
        note: '',
        state: SourceState.ready,
        links: [MenuLink(name: '720p', state: SourceState.ready)],
      ),
      const MenuFilmSource(
        id: 'readyDeadLinks',
        name: 'All Failed Links',
        note: '',
        state: SourceState.ready,
        links: [MenuLink(name: '1080p', state: SourceState.dead)],
      ),
    ];

    final sorted = sortFilmSourcesByResults(sources).map((s) => s.id).toList();
    expect(sorted, [
      'playing',
      'ready1',
      'ready2',
      'loading',
      'servers',
      'readyDeadLinks',
      'untried',
      'dead1',
      'dead2',
    ]);
  });
}
