import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/sources/addons.dart';
import 'package:vyse_tv/data/sources/hybrid_sources.dart';
import 'package:vyse_tv/data/sources/server_health.dart';

Addon _stremio(String id, String name) => Addon(
      id: id,
      name: name,
      manifestUrl: 'https://$id.example/manifest.json',
      streams: true,
      streamTypes: const ['movie'],
    );

AddonTarget _movieTarget() => const AddonTarget(
      type: 'movie',
      title: 'Dune',
      year: 2021,
      tmdb: 438631,
      imdb: 'tt1160419',
    );

AddonStream _stream(Addon a, String url, String text) => AddonStream(
      addon: a,
      url: url,
      text: text,
      name: a.name,
    );

void main() {
  setUp(() {
    HybridSourcesCoordinator.clearCache();
    ServerHealth.instance.reset();
  });

  test('SourceMode migrates legacy streamingMode cleanly', () {
    expect(SourceMode.fromRaw('', legacyStreamingMode: true), SourceMode.hybrid);
    expect(SourceMode.fromRaw('', legacyStreamingMode: false), SourceMode.picker);
    expect(SourceMode.fromRaw('builtIn', legacyStreamingMode: true), SourceMode.builtIn);
    expect(SourceMode.fromRaw('picker', legacyStreamingMode: true), SourceMode.picker);
  });

  test('publishes fast addon immediately without waiting on slow addon', () async {
    final fast = _stremio('fast', 'Fast');
    final slow = _stremio('slow', 'Slow');
    final sawFastBeforeDone = Completer<void>();

    final coord = HybridSourcesCoordinator(
      target: _movieTarget(),
      wantedTitles: const ['Dune'],
      isMovie: true,
      wantedYear: 2021,
      addonsOverride: [fast, slow],
      includeStremio: true,
      stremioTimeout: const Duration(milliseconds: 250),
      fetcher: (a, t, {onSome, crossPlugins = false, stop, timeout = const Duration(seconds: 8)}) async {
        if (a.id == 'fast') {
          final l = [_stream(a, 'https://cdn.example/dune-1080p.mp4', 'Dune 2021 1080p WEB-DL')];
          onSome?.call(l);
          return (streams: l, torrents: 0);
        }
        await Future<void>.delayed(const Duration(milliseconds: 120));
        return (streams: [_stream(a, 'https://cdn.example/dune-720p.mp4', 'Dune 2021 720p WEB-DL')], torrents: 0);
      },
    );
    coord.state.addListener(() {
      if (!coord.state.value.done && coord.state.value.items.isNotEmpty && !sawFastBeforeDone.isCompleted) {
        sawFastBeforeDone.complete();
      }
    });

    final result = await coord.start();
    expect(sawFastBeforeDone.isCompleted, isTrue);
    expect(result.length, 2);
    coord.cancel();
  });

  test('ServerHealth skips cooling provider unless bypassCooldown is true', () async {
    final bad = _stremio('bad', 'Bad');
    final health = ServerHealth.instance;
    health.recordFailure('bad.example');
    health.recordFailure('bad.example');
    expect(health.isCoolingDown('bad.example'), isTrue);

    var calls = 0;
    final coord1 = HybridSourcesCoordinator(
      target: _movieTarget(),
      wantedTitles: const ['Dune'],
      isMovie: true,
      addonsOverride: [bad],
      includeStremio: true,
      health: health,
      fetcher: (a, t, {onSome, crossPlugins = false, stop, timeout = const Duration(seconds: 8)}) async {
        calls++;
        return (streams: [_stream(a, 'https://bad.example/dune.mp4', 'Dune 2021 1080p')], torrents: 0);
      },
    );
    await coord1.start();
    expect(calls, 0);

    final coord2 = HybridSourcesCoordinator(
      target: _movieTarget(),
      wantedTitles: const ['Dune'],
      isMovie: true,
      addonsOverride: [bad],
      includeStremio: true,
      health: health,
      fetcher: (a, t, {onSome, crossPlugins = false, stop, timeout = const Duration(seconds: 8)}) async {
        calls++;
        return (streams: [_stream(a, 'https://bad.example/dune.mp4', 'Dune 2021 1080p')], torrents: 0);
      },
    );
    await coord2.start(bypassCooldown: true);
    expect(calls, 1);
  });

  test('TTL cache returns prior results without refetching', () async {
    final addon = _stremio('cached', 'Cached');
    var calls = 0;
    Future<({List<AddonStream> streams, int torrents})?> fetch(
      Addon a,
      AddonTarget t, {
      void Function(List<AddonStream> soFar)? onSome,
      bool crossPlugins = false,
      Future<void>? stop,
      Duration timeout = const Duration(seconds: 8),
    }) async {
      calls++;
      return (streams: [_stream(a, 'https://cached.example/dune.mp4', 'Dune 2021 1080p')], torrents: 0);
    }

    final c1 = HybridSourcesCoordinator(
      target: _movieTarget(),
      wantedTitles: const ['Dune'],
      isMovie: true,
      addonsOverride: [addon],
      includeStremio: true,
      fetcher: fetch,
    );
    await c1.start();
    final c2 = HybridSourcesCoordinator(
      target: _movieTarget(),
      wantedTitles: const ['Dune'],
      isMovie: true,
      addonsOverride: [addon],
      includeStremio: true,
      fetcher: fetch,
    );
    final hit = await c2.start();
    expect(calls, 1);
    expect(hit.length, 1);
    expect(c2.state.value.fromCache, isTrue);
  });

  test('rejects trailer/wrong-year plugin streams via StreamMatch', () async {
    final plugin = const Addon(
      id: 'plg',
      name: 'Plugin',
      manifestUrl: 'https://plg.example/repo.json',
      streams: true,
      streamTypes: ['movie'],
      plugins: true,
    );
    final coord = HybridSourcesCoordinator(
      target: _movieTarget(),
      wantedTitles: const ['Dune'],
      isMovie: true,
      wantedYear: 2021,
      addonsOverride: [plugin],
      includePlugins: true,
      fetcher: (a, t, {onSome, crossPlugins = false, stop, timeout = const Duration(seconds: 8)}) async => (
        streams: [
          _stream(a, 'https://plg.example/trailer.mp4', 'Dune 2021 Official Trailer'),
          _stream(a, 'https://plg.example/1984.mp4', 'Dune 1984 1080p BluRay'),
          _stream(a, 'https://plg.example/2021.mp4', 'Dune 2021 1080p WEB-DL'),
        ],
        torrents: 0,
      ),
    );
    final res = await coord.start();
    expect(res.length, 1);
    expect(res.first.stream.url, 'https://plg.example/2021.mp4');
    expect(coord.state.value.rejected, 2);
  });

  test('respects maxConcurrent limit and cancels cleanly', () async {
    var active = 0;
    var peak = 0;
    final addons = [for (var i = 0; i < 6; i++) _stremio('a$i', 'A$i')];
    final coord = HybridSourcesCoordinator(
      target: _movieTarget(),
      wantedTitles: const ['Dune'],
      isMovie: true,
      addonsOverride: addons,
      includeStremio: true,
      maxConcurrent: 2,
      fetcher: (a, t, {onSome, crossPlugins = false, stop, timeout = const Duration(seconds: 8)}) async {
        active++;
        if (active > peak) peak = active;
        await Future<void>.delayed(const Duration(milliseconds: 25));
        active--;
        return (streams: [_stream(a, 'https://${a.id}.example/dune.mp4', 'Dune 2021 1080p')], torrents: 0);
      },
    );
    await coord.start();
    expect(peak, lessThanOrEqualTo(2));
  });
}
