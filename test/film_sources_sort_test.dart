import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/sources/addons.dart';
import 'package:vyse_tv/screens/player/player_menus.dart';
import 'package:vyse_tv/screens/player/player_page.dart';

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

  test('hybridStreamLabel avoids repeating sourceName and keeps provider detail', () {
    const repo = Addon(
      id: 'phisher',
      name: 'Phisher Repo',
      manifestUrl: 'https://phisher.example/repo.json',
      streams: true,
      plugins: true,
      cloudstream: true,
    );
    final s1 = AddonStream(
      addon: repo,
      url: 'https://cdn.example/1.m3u8',
      name: 'StreamPlay',
      text: 'StreamPlay\n4K · HubCloud',
      description: '4K · HubCloud',
    );
    expect(hybridStreamLabel(s1), 'StreamPlay · 4K · HubCloud');

    final s2 = AddonStream(
      addon: repo,
      url: 'https://cdn.example/2.m3u8',
      name: 'StreamPlay',
      text: 'StreamPlay',
      description: '',
    );
    expect(hybridStreamLabel(s2), 'StreamPlay');

    const stremio = Addon(
      id: 'knaben',
      name: 'Knaben',
      manifestUrl: 'https://knaben.example/manifest.json',
      streams: true,
    );
    final s3 = AddonStream(
      addon: stremio,
      url: 'https://cdn.example/3.mkv',
      name: 'Knaben',
      text: 'Knaben\nDisclosure.Day.2026.2160p.WEB-DL',
    );
    expect(hybridStreamLabel(s3), 'Knaben · Disclosure.Day.2026.2160p.WEB-DL');
  });
}
