import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/core/nav_sections.dart';
import 'package:vyse_tv/data/profiles/profiles.dart';
import 'package:vyse_tv/data/reels/reel_sources.dart';
import 'package:vyse_tv/data/reels/reels_library.dart';
import 'package:vyse_tv/data/sources/addons.dart';
import 'package:vyse_tv/data/sources/plugins/js_plugins.dart';
import 'package:vyse_tv/models/reels/reel_item.dart';
import 'package:vyse_tv/screens/reels/reels_page.dart';
import 'package:vyse_tv/widgets/common.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Coub, Sakugabooru, and PeerTube parsers produce valid ReelFeedPages', () {
    final coub = CoubReelSource.parseCoubJson({
      'total_pages': 10,
      'coubs': [
        {
          'permalink': 'abc123',
          'title': 'Anime Cut',
          'duration': 7.5,
          'likes_count': 42,
          'views_count': 900,
          'channel': {'permalink': 'creator1', 'title': 'Creator One'},
          'first_frame_versions': {'template': 'https://cdn.example.com/%{version}.jpg'},
          'file_versions': {
            'share': {'default': 'https://cdn.example.com/share.mp4'},
            'html5': {
              'video': {
                'high': {'url': 'https://cdn.example.com/hd.mp4'},
                'med': {'url': 'https://cdn.example.com/sd.mp4'},
              },
            },
          },
          'tags': [
            {'title': 'anime'},
          ],
        },
      ],
    }, 1);
    expect(coub.hasNextPage, isTrue);
    expect(coub.items, hasLength(1));
    expect(coub.items.first.videoUrl, 'https://cdn.example.com/share.mp4');
    expect(coub.items.first.posterUrl, 'https://cdn.example.com/big.jpg');
    expect(coub.items.first.author, 'creator1');
    expect(coub.items.first.authorDisplay, 'Creator One');

    final sakuga = SakugabooruReelSource.parseSakugaJson([
      {
        'id': 101,
        'file_ext': 'mp4',
        'file_url': 'https://www.sakugabooru.com/data/101.mp4',
        'preview_url': 'https://www.sakugabooru.com/data/preview/101.jpg',
        'tags': 'fighting effects smear',
        'author': 'sakuga_fan',
        'score': 9,
      },
      {
        'id': 102,
        'file_ext': 'gif',
        'file_url': 'https://www.sakugabooru.com/data/102.gif',
      },
    ], 1);
    expect(sakuga.items, hasLength(1));
    expect(sakuga.items.first.id, 'sakugabooru:101');
    expect(sakuga.items.first.hasAudio, isFalse);

    final pt = PeerTubeReelSource.parsePeerTubeJson({
      'data': [
        {
          'uuid': 'u-1',
          'name': 'Short Clip',
          'duration': 35,
          'url': 'https://peertube.example.org/videos/watch/u-1',
          'thumbnailUrl': 'https://sepiasearch.org/thumb.jpg',
          'channel': {'name': 'ch1', 'displayName': 'Channel 1'},
        },
      ],
    }, 1, 16);
    expect(pt.items, hasLength(1));
    expect(pt.items.first.resolveRef, 'https://peertube.example.org/api/v1/videos/u-1');

    final yt = YoutubeShortsReelSource.parseYoutubeSearchJson({
      'contents': {
        'twoColumnSearchResultsRenderer': {
          'primaryContents': {
            'sectionListRenderer': {
              'contents': [
                {
                  'itemSectionRenderer': {
                    'contents': [
                      {
                        'shortsLockupViewModel': {
                          'onTap': {
                            'innertubeCommand': {
                              'reelWatchEndpoint': {'videoId': 'ZcksxFYV0o0'},
                            },
                          },
                          'overlayMetadata': {
                            'primaryText': {'content': 'Anime Short Test'},
                          },
                        },
                      },
                    ],
                  },
                },
              ],
            },
          },
        },
      },
    }, 1);
    expect(yt.items, hasLength(1));
    expect(yt.items.first.ownId, 'ZcksxFYV0o0');
    expect(yt.items.first.title, 'Anime Short Test');
  });

  test('repo.json isolates reels plugins from movie/tv streams and catalogs', () {
    final repoJson = jsonEncode({
      'name': 'Reels Repo',
      'plugins': [
        {
          'id': 'custom-reels',
          'name': 'Custom Reels',
          'url': 'https://example.com/custom_reels.js',
          'types': ['reels'],
        },
      ],
    });
    final parsed = parseRepoFile(repoJson, 'https://example.com/repo.json');
    expect(parsed.plugins, hasLength(1));
    expect(parsed.plugins.first.reel, isTrue);

    final addon = Addon.ofPlugins(
      PluginRepoInfo(url: 'https://example.com/repo.json', name: 'Reels Repo', plugins: parsed.plugins),
    );
    expect(addon.streams, isFalse);
    expect(addon.catalogs, isEmpty);
  });

  test('ReelsFavorites, ReelsFollows, ReelsHidden, ReelsSettings persist and sync cleanly', () async {
    SharedPreferences.setMockInitialValues({});
    await ReelsFavorites.reload();
    await ReelsFollows.reload();
    await ReelsHidden.reload();
    await ReelsSettings.reload();

    const item = ReelItem(
      id: 'coub:abc',
      ownId: 'abc',
      sourceId: 'coub',
      sourceName: 'Coub Shorts',
      videoUrl: 'https://cdn.example.com/abc.mp4',
      posterUrl: 'https://cdn.example.com/abc.jpg',
      title: 'Test Clip',
      author: 'creator',
      authorDisplay: 'Creator',
    );
    await ReelsFavorites.toggle(item);
    expect(ReelsFavorites.contains(item), isTrue);

    final favSnap = await ReelsFavorites.syncSnapshot();
    expect(favSnap.keys, contains(item.id));
    await ReelsFavorites.syncApply(item.id, null);
    expect(ReelsFavorites.contains(item), isFalse);

    const follow = ReelFollow(sourceId: 'coub', creatorId: 'creator', displayName: 'Creator');
    await ReelsFollows.toggle(follow);
    expect(ReelsFollows.isFollowing('coub', 'creator'), isTrue);

    await ReelsHidden.hide(item.id);
    expect(ReelsHidden.ids.value, contains(item.id));

    await ReelsSettings.save(const ReelsSettings(muted: true, fillScreen: true, playbackRate: 1.5));
    await ReelsSettings.reload();
    expect(ReelsSettings.current.value.muted, isTrue);
    expect(ReelsSettings.current.value.fillScreen, isTrue);
    expect(ReelsSettings.current.value.playbackRate, 1.5);

    expect(Profiles.mine('reels.favorites'), isTrue);
    expect(Profiles.mine('reels.follows'), isTrue);
    expect(Profiles.mine('reels.settings'), isTrue);
  });

  testWidgets('ReelsPage renders cleanly at phone (390x844) and TV (960x540) with D-pad Pressable HUD controls', (t) async {
    SharedPreferences.setMockInitialValues({});
    await ReelsFavorites.reload();
    await ReelsFollows.reload();
    await ReelsHidden.reload();
    await ReelsSettings.reload();
    final errors = <FlutterErrorDetails>[];
    final prevOnError = FlutterError.onError;
    FlutterError.onError = errors.add;
    try {
      for (final size in const [Size(390, 844), Size(960, 540)]) {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1.0;
        addTearDown(t.view.reset);
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: const Scaffold(body: ReelsPage())));
        await t.pump(const Duration(milliseconds: 50));
        expect(find.byType(ReelsPage), findsOneWidget);
        expect(find.byType(Pressable), findsWidgets);
      }
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(seconds: 9));
      expect(errors, isEmpty);
    } finally {
      FlutterError.onError = prevOnError;
    }
  });

  test('YoutubeShortsReelSource prefers direct progressive format for fast start and preserves HLS as HD tier', () {
    const unresolved = ReelItem(
      id: 'yt_shorts:abc123def45',
      ownId: 'abc123def45',
      sourceId: 'yt_shorts',
      sourceName: 'YouTube Shorts',
      videoUrl: '',
      posterUrl: 'https://img.test/p.jpg',
      title: 'Fast Short',
      resolveRef: 'abc123def45',
    );
    final resolved = YoutubeShortsReelSource.parsePlayerResponse(
      {
        'videoDetails': {'title': 'Fast Short', 'author': 'ClipLab'},
        'streamingData': {
          'hlsManifestUrl': 'https://manifest.test/master.m3u8',
          'formats': [
            {'url': 'https://progressive.test/360.mp4'},
          ],
        },
      },
      unresolved,
      userAgent: 'TestUA',
    )!;
    expect(resolved.videoUrl, 'https://progressive.test/360.mp4');
    expect(resolved.videoUrlHd, 'https://manifest.test/master.m3u8');
    expect(resolved.preferredPlayUrl(preferHd: false), 'https://progressive.test/360.mp4');
    expect(resolved.preferredPlayUrl(preferHd: true), 'https://manifest.test/master.m3u8');
  });

  test('Reels navigation section is disabled while NavLayout.reelsEnabled is false', () async {
    SharedPreferences.setMockInitialValues({'nav.order': 'home,reels,movies'});
    expect(NavLayout.reelsEnabled, isFalse);
    expect(NavLayout.shows('reels'), isFalse);
    expect(NavLayout.all.any((s) => s.id == 'reels'), isFalse);
  });

  test(
    'Live YouTube Shorts, Coub Anime, Sakugabooru, and PeerTube HTTP sources return playable clips',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final ytSource = YoutubeShortsReelSource();
        final ytPage = await ytSource.getFeed(page: 1, category: 'Anime');
        expect(ytPage.items, isNotEmpty);
        final ytResolved = await ytSource.resolvePlayable(ytPage.items.first);
        expect(ytResolved.videoUrl, startsWith('http'));

        final coubPage = await CoubReelSource().getFeed(page: 1, category: 'Anime');
        expect(coubPage.items, isNotEmpty);
        expect(coubPage.items.first.videoUrl, startsWith('http'));

        final sakugaPage = await SakugabooruReelSource().getFeed(page: 1, category: 'Latest');
        expect(sakugaPage.items, isNotEmpty);
        expect(sakugaPage.items.first.videoUrl, startsWith('http'));

        final ptPage = await PeerTubeReelSource().getFeed(page: 1, category: 'Trending');
        expect(ptPage.items, isNotEmpty);
        final resolved = await PeerTubeReelSource().resolvePlayable(ptPage.items.first);
        expect(resolved.videoUrl, startsWith('http'));
      }, _LiveHttpOverrides());
    },
    skip: Platform.environment['VYSETV_LIVE_REELS'] != '1' ? 'Set VYSETV_LIVE_REELS=1 for live network check' : false,
  );
}

class _LiveHttpOverrides extends HttpOverrides {}
