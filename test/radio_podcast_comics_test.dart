import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/core/nav_sections.dart';
import 'package:vyse_tv/core/platform/desktop_window_layout.dart';
import 'package:vyse_tv/data/anime/anilist.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/audiobooks/audiobook_player.dart';
import 'package:vyse_tv/data/catalog/meta_addons.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart';
import 'package:vyse_tv/data/manga/sites/custom_sites.dart';
import 'package:vyse_tv/data/manga/sites/site_list.dart';
import 'package:vyse_tv/data/music/music_player.dart';
import 'package:vyse_tv/data/music/yt_music.dart';
import 'package:vyse_tv/data/radio/radio_player.dart';
import 'package:vyse_tv/data/sources/addons.dart';
import 'package:vyse_tv/data/sources/film_sources/common.dart';
import 'package:vyse_tv/data/sources/film_sources/film_sources.dart';
import 'package:vyse_tv/models/radio/radio_station.dart';
import 'package:vyse_tv/screens/discover/discover_page.dart';
import 'package:vyse_tv/screens/player/player_menus.dart';
import 'package:vyse_tv/screens/radio/radio_page.dart';

class _TestXoxoComic extends XoxoComic {
  _TestXoxoComic(this.pagesMap);
  final Map<String, String> pagesMap;
  final List<String> requested = [];

  @override
  Future<String> text(String url, {String method = 'GET', Map<String, String> headers = const {}, Object? body}) async {
    requested.add(url);
    return pagesMap[url] ?? '';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.initialize();
    YtMusic.debugHttp = null;
    YtMusic.instance.debugForget();
  });

  tearDown(() async {
    YtMusic.debugHttp = null;
    YtMusic.instance.debugForget();
    RadioPlayer.instance.buffering = false;
    RadioPlayer.instance.playing = false;
    RadioPlayer.instance.loading = false;
  });

  group('Audio play button loading/buffering state', () {
    test('RadioPlayer.busy stays false when actively playing despite stale buffering flag', () {
      final p = RadioPlayer.instance;
      p.debugShow(const RadioStation(id: 'r1', name: 'Test FM', streamUrl: 'https://radio.test/live.mp3'));
      p.buffering = true;
      expect(p.playing, isTrue);
      expect(p.busy, isFalse);

      p.playing = false;
      expect(p.busy, isTrue);

      p.buffering = false;
      p.loading = true;
      expect(p.busy, isTrue);
    });

    test('MusicPlayer.busy and AudiobookPlayer.busy do not spin while playing', () {
      final m = MusicPlayer.instance;
      m.resolving = false;
      m.playing = true;
      m.buffering = true;
      expect(m.busy, isFalse);
      m.playing = false;
      expect(m.busy, isTrue);
      m.buffering = false;

      final a = AudiobookPlayer.instance;
      a.loading = false;
      a.playing = true;
      a.buffering = true;
      expect(a.busy, isFalse);
      a.playing = false;
      expect(a.busy, isTrue);
      a.buffering = false;
    });

    testWidgets('RadioPage shows Pause icon and LIVE badge even if buffering flag lingers while playing', (tester) async {
      final p = RadioPlayer.instance;
      p.debugShow(const RadioStation(id: 'r2', name: 'Chill FM', streamUrl: 'https://radio.test/chill.mp3'));
      p.buffering = true;

      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: RadioPage())));
      await tester.pump();

      expect(find.text('LIVE'), findsOneWidget);
      expect(find.text('TUNING'), findsNothing);
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
    });
  });

  group('YouTube client Podcasts (InnerTube WEB_REMIX)', () {
    test('searchOnly parses Podcast shows and Episodes with verified filter params', () async {
      final calls = <String>[];
      YtMusic.debugHttp = (url, body) async {
        final decoded = json.decode(body) as Map<String, dynamic>;
        calls.add('${decoded['params']}');
        if (decoded['params'] == 'EgWKAQJQAWoMEA4QChADEAQQCRAF') {
          return (
            200,
            json.encode({
              'contents': {
                'tabbedSearchResultsRenderer': {
                  'tabs': [
                    {
                      'tabRenderer': {
                        'content': {
                          'sectionListRenderer': {
                            'contents': [
                              {
                                'musicShelfRenderer': {
                                  'title': {'runs': [{'text': 'Podcasts'}]},
                                  'contents': [
                                    {
                                      'musicResponsiveListItemRenderer': {
                                        'thumbnail': {
                                          'musicThumbnailRenderer': {
                                            'thumbnail': {'thumbnails': [{'url': 'https://img.test/show.jpg'}]},
                                          },
                                        },
                                        'flexColumns': [
                                          {'musicResponsiveListItemFlexColumnRenderer': {'text': {'runs': [{'text': 'Lex Fridman Podcast'}]}}},
                                          {
                                            'musicResponsiveListItemFlexColumnRenderer': {
                                              'text': {
                                                'runs': [
                                                  {
                                                    'text': 'Lex Fridman',
                                                    'navigationEndpoint': {
                                                      'browseEndpoint': {'browseId': 'UCHost123'},
                                                    },
                                                  },
                                                ],
                                              },
                                            },
                                          },
                                        ],
                                        'navigationEndpoint': {
                                          'browseEndpoint': {
                                            'browseId': 'MPSPPL123',
                                            'browseEndpointContextSupportedConfigs': {
                                              'browseEndpointContextMusicConfig': {'pageType': 'MUSIC_PAGE_TYPE_PODCAST_SHOW_DETAIL_PAGE'},
                                            },
                                          },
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
                  ],
                },
              },
            }),
          );
        }
        return (
          200,
          json.encode({
            'contents': {
              'tabbedSearchResultsRenderer': {
                'tabs': [
                  {
                    'tabRenderer': {
                      'content': {
                        'sectionListRenderer': {
                          'contents': [
                            {
                              'musicShelfRenderer': {
                                'title': {'runs': [{'text': 'Episodes'}]},
                                'contents': [
                                  {
                                    'musicResponsiveListItemRenderer': {
                                      'playlistItemData': {'videoId': 'epVid01'},
                                      'overlay': {
                                        'musicItemThumbnailOverlayRenderer': {
                                          'content': {
                                            'musicPlayButtonRenderer': {
                                              'playNavigationEndpoint': {
                                                'watchEndpoint': {
                                                  'videoId': 'epVid01',
                                                  'watchEndpointMusicSupportedConfigs': {
                                                    'watchEndpointMusicConfig': {'musicVideoType': 'MUSIC_VIDEO_TYPE_PODCAST_EPISODE'},
                                                  },
                                                },
                                              },
                                            },
                                          },
                                        },
                                      },
                                      'flexColumns': [
                                        {
                                          'musicResponsiveListItemFlexColumnRenderer': {
                                            'text': {
                                              'runs': [
                                                {
                                                  'text': 'Episode #506',
                                                  'navigationEndpoint': {'browseEndpoint': {'browseId': 'MPEDepVid01'}},
                                                },
                                              ],
                                            },
                                          },
                                        },
                                        {
                                          'musicResponsiveListItemFlexColumnRenderer': {
                                            'text': {
                                              'runs': [
                                                {'text': 'Dec 1'},
                                                {'text': ' • '},
                                                {'text': 'Lex Fridman Podcast'},
                                              ],
                                            },
                                          },
                                        },
                                      ],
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
                ],
              },
            },
          }),
        );
      };

      final shows = await YtMusic.instance.searchOnly('lex', YtKind.podcast);
      expect(shows, hasLength(1));
      expect(shows.first.kind, YtKind.podcast);
      expect(shows.first.id, 'MPSPPL123');
      expect(shows.first.artists.first.id, 'UCHost123');

      final episodes = await YtMusic.instance.searchOnly('lex', YtKind.episode);
      expect(episodes, hasLength(1));
      expect(episodes.first.kind, YtKind.episode);
      expect(episodes.first.playable, isTrue);
      expect(episodes.first.videoId, 'epVid01');

      expect(calls, ['EgWKAQJQAWoMEA4QChADEAQQCRAF', 'EgWKAQJIAWoMEA4QChADEAQQCRAF']);
    });

    test('podcast() parses multi-row episodes, duration strings, and shelf continuations', () async {
      YtMusic.debugHttp = (url, body) async {
        if (url.queryParameters['ctoken'] == 'nextPodTok') {
          return (
            200,
            json.encode({
              'continuationContents': {
                'musicShelfContinuation': {
                  'contents': [
                    {
                      'musicMultiRowListItemRenderer': {
                        'title': {'runs': [{'text': 'Episode 2'}]},
                        'subtitle': {'runs': [{'text': '50K views • Nov 1'}]},
                        'playbackProgress': {
                          'musicPlaybackProgressRenderer': {
                            'durationText': {'runs': [{'text': ' • 45 min'}]},
                          },
                        },
                        'onTap': {'watchEndpoint': {'videoId': 'vidEp2'}},
                      },
                    },
                  ],
                },
              },
            }),
          );
        }
        return (
          200,
          json.encode({
            'contents': {
              'twoColumnBrowseResultsRenderer': {
                'tabs': [
                  {
                    'tabRenderer': {
                      'content': {
                        'sectionListRenderer': {
                          'contents': [
                            {
                              'musicResponsiveHeaderRenderer': {
                                'title': {'runs': [{'text': 'Test Show'}]},
                                'straplineTextOne': {'runs': [{'text': 'Host Name'}]},
                                'thumbnail': {
                                  'musicThumbnailRenderer': {
                                    'thumbnail': {'thumbnails': [{'url': 'https://img.test/pod.jpg'}]},
                                  },
                                },
                              },
                            },
                          ],
                        },
                      },
                    },
                  },
                ],
                'secondaryContents': {
                  'sectionListRenderer': {
                    'contents': [
                      {
                        'musicShelfRenderer': {
                          'contents': [
                            {
                              'musicMultiRowListItemRenderer': {
                                'title': {'runs': [{'text': 'Episode 1'}]},
                                'subtitle': {'runs': [{'text': '108K views • Nov 23'}]},
                                'playbackProgress': {
                                  'musicPlaybackProgressRenderer': {
                                    'durationText': {'runs': [{'text': ' • 1 hr 34 min'}]},
                                  },
                                },
                                'onTap': {'watchEndpoint': {'videoId': 'vidEp1'}},
                              },
                            },
                          ],
                          'continuations': [
                            {'nextContinuationData': {'continuation': 'nextPodTok'}},
                          ],
                        },
                      },
                    ],
                  },
                },
              },
            },
          }),
        );
      };

      final pod = await YtMusic.instance.podcast('MPSPshow1');
      expect(pod.title, 'Test Show');
      expect(pod.hosts.first.name, 'Host Name');
      expect(pod.episodes, hasLength(2));
      expect(pod.episodes[0].videoId, 'vidEp1');
      expect(pod.episodes[0].seconds, 5640);
      expect(pod.episodes[1].videoId, 'vidEp2');
      expect(pod.episodes[1].seconds, 2700);
    });
  });

  group('Comics sources & navigation', () {
    test('MangaSites registers XoxoComic and MangaDex Comics, and NavLayout keeps comics inside Manga', () {
      final xoxo = MangaSites.byId('xoxocomic.com');
      expect(xoxo, isNotNull);
      expect(xoxo!.comic, isTrue);

      final mdComics = MangaSites.byId('mangadex.org/comics');
      expect(mdComics, isNotNull);
      expect(mdComics!.comic, isTrue);

      final mdManga = MangaSites.byId('mangadex.org');
      expect(mdManga, isNotNull);
      expect(mdManga!.comic, isFalse);

      final ids = NavLayout.all.map((n) => n.id).toList();
      expect(ids, contains('manga'));
      expect(ids, isNot(contains('comics')));
    });

    test('XoxoComic parses list cards, series chapters, and /all pages cleanly', () async {
      final site = _TestXoxoComic({
        'https://xoxocomic.com/popular-comic?page=1': '''
          <div class="center-side"><div class="items">
            <div class="item">
              <a href="https://xoxocomic.com/comic/batman-2016" title="Batman (2016)">
                <img src="https://xoxocomic.com/images/series/5317.jpg" alt="Batman" />
              </a>
            </div>
          </div></div>''',
        'https://xoxocomic.com/comic/batman-2016': '''
          <h1 class="title-detail">Batman (2016)</h1>
          <div class="detail-info">
            <div class="col-image"><img src="https://xoxocomic.com/images/series/5317.jpg" /></div>
            <li class="author"><p class="col-xs-8">Tom King</p></li>
          </div>
          <div id="nt_listchapter" class="list-chapter"><ul>
            <li><div class="chapter"><a href="https://xoxocomic.com/comic/batman-2016/issue-1">Batman (2016) Issue #1</a></div></li>
          </ul>
          <ul class="pagination"><li><a href="https://xoxocomic.com/comic/batman-2016?page=2">2</a></li></ul>
          </div>''',
        'https://xoxocomic.com/comic/batman-2016?page=2': '''
          <div id="nt_listchapter" class="list-chapter"><ul>
            <li><div class="chapter"><a href="https://xoxocomic.com/comic/batman-2016/issue-0">Batman (2016) Issue #0</a></div></li>
          </ul></div>''',
        'https://xoxocomic.com/comic/batman-2016/issue-1/all': '''
          <div class="reading-detail box_doc">
            <div class="page-chapter"><img src="data:image/png;base64,R0l" data-original="https://xoxocomic.com/comic/batman-2016/issue-1/1.jpg" /></div>
            <div class="page-chapter"><img src="data:image/png;base64,R0l" data-original="https://xoxocomic.com/comic/batman-2016/issue-1/2.jpg" /></div>
          </div>''',
      });

      final items = await site.list('Popular', 1);
      expect(items, hasLength(1));
      expect(items.first.title, 'Batman (2016)');

      final details = await site.series(items.first);
      expect(details.manga.author, 'Tom King');
      expect(details.chapters.map((c) => c.number).toList(), [1.0, 0.0]);

      final pages = await site.pages(details.chapters.first.url);
      expect(pages, [
        'https://xoxocomic.com/comic/batman-2016/issue-1/1.jpg',
        'https://xoxocomic.com/comic/batman-2016/issue-1/2.jpg',
      ]);
      expect(site.requested, contains('https://xoxocomic.com/comic/batman-2016/issue-1/all'));
    });
  });

  group('Multi-screen & Game Mode window scaling', () {
    test('isGameModeEnvironment detects Steam Gamescope and Big Picture flags', () {
      expect(DesktopWindowLayout.isGameModeEnvironment(const {}), isFalse);
      expect(DesktopWindowLayout.isGameModeEnvironment(const {'GAMESCOPE_WAYLAND_DISPLAY': 'gamescope-0'}), isTrue);
      expect(DesktopWindowLayout.isGameModeEnvironment(const {'SteamGamepadUI': '1'}), isTrue);
      expect(DesktopWindowLayout.isGameModeEnvironment(const {'SteamTenfoot': '1'}), isTrue);
    });

    test('defaultWindowSizeForDisplay scales proportionally across 720p, 1080p, 1440p, and 4K', () {
      final s768 = DesktopWindowLayout.defaultWindowSizeForDisplay(const Size(1366, 768));
      expect(s768.width, lessThanOrEqualTo(1366));
      expect(s768.height, lessThanOrEqualTo(768));

      final s1440 = DesktopWindowLayout.defaultWindowSizeForDisplay(const Size(2560, 1440));
      expect(s1440.width, greaterThan(1900));
      expect(s1440.height, greaterThan(1100));

      final s4k = DesktopWindowLayout.defaultWindowSizeForDisplay(const Size(3840, 2160));
      expect(s4k.width, lessThanOrEqualTo(2320));
      expect(s4k.height, lessThanOrEqualTo(1360));
    });

    test('resolveBoundsForDisplays clamps disconnected secondary monitor bounds onto active screen', () {
      const primary = Rect.fromLTWH(0, 0, 1920, 1080);
      const secondary = Rect.fromLTWH(1920, 0, 2560, 1440);

      // Saved on secondary 1440p monitor while both connected -> stays there cleanly.
      final onSecond = DesktopWindowLayout.resolveBoundsForDisplays(
        saved: const Rect.fromLTWH(2100, 100, 2000, 1180),
        displays: const [primary, secondary],
      );
      expect(secondary.contains(onSecond.center), isTrue);
      expect(onSecond.width, 2000);

      // Secondary monitor disconnected -> clamps neatly inside primary 1080p monitor.
      final rescued = DesktopWindowLayout.resolveBoundsForDisplays(
        saved: const Rect.fromLTWH(2100, 100, 2000, 1180),
        displays: const [primary],
      );
      expect(primary.overlaps(rescued), isTrue);
      expect(rescued.right, lessThanOrEqualTo(primary.right));
      expect(rescued.bottom, lessThanOrEqualTo(primary.bottom));
    });
  });

  group('YouTube Music All search itemSectionRenderer parsing', () {
    tearDown(() {
      YtMusic.debugHttp = null;
      YtMusic.instance.debugForget();
    });

    test('search() unwraps itemSectionRenderer rows into Songs, Videos, Artists, and Playlists shelves', () async {
      YtMusic.instance.debugForget();
      YtMusic.debugHttp = (_, _) async => (
        200,
        json.encode({
          'contents': {
            'tabbedSearchResultsRenderer': {
              'tabs': [
                {
                  'tabRenderer': {
                    'content': {
                      'sectionListRenderer': {
                        'contents': [
                          {
                            'musicCardShelfRenderer': {
                              'title': {
                                'runs': [
                                  {
                                    'text': 'Blinding Lights',
                                    'navigationEndpoint': {'watchEndpoint': {'videoId': 'topVid1'}},
                                  },
                                ],
                              },
                              'subtitle': {'runs': [{'text': 'Song'}, {'text': ' • '}, {'text': 'The Weeknd'}]},
                            },
                          },
                          {
                            'itemSectionRenderer': {
                              'contents': [
                                {
                                  'musicResponsiveListItemRenderer': {
                                    'navigationEndpoint': {
                                      'browseEndpoint': {
                                        'browseId': 'UCweeknd',
                                        'browseEndpointContextSupportedConfigs': {
                                          'browseEndpointContextMusicConfig': {'pageType': 'MUSIC_PAGE_TYPE_ARTIST'},
                                        },
                                      },
                                    },
                                    'flexColumns': [
                                      {'musicResponsiveListItemFlexColumnRenderer': {'text': {'runs': [{'text': 'The Weeknd'}]}}},
                                      {'musicResponsiveListItemFlexColumnRenderer': {'text': {'runs': [{'text': 'Artist'}]}}},
                                    ],
                                  },
                                },
                              ],
                            },
                          },
                          {
                            'itemSectionRenderer': {
                              'contents': [
                                {
                                  'musicResponsiveListItemRenderer': {
                                    'playlistItemData': {'videoId': 'songVid1'},
                                    'flexColumns': [
                                      {'musicResponsiveListItemFlexColumnRenderer': {'text': {'runs': [{'text': 'Starboy'}]}}},
                                      {'musicResponsiveListItemFlexColumnRenderer': {'text': {'runs': [{'text': 'Song'}, {'text': ' • '}, {'text': 'The Weeknd'}]}}},
                                    ],
                                  },
                                },
                              ],
                            },
                          },
                          {
                            'itemSectionRenderer': {
                              'contents': [
                                {
                                  'musicResponsiveListItemRenderer': {
                                    'playlistItemData': {'videoId': 'vidClip1'},
                                    'flexColumns': [
                                      {'musicResponsiveListItemFlexColumnRenderer': {'text': {'runs': [{'text': 'Live Performance'}]}}},
                                      {'musicResponsiveListItemFlexColumnRenderer': {'text': {'runs': [{'text': 'Video'}, {'text': ' • '}, {'text': 'The Weeknd'}]}}},
                                    ],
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
              ],
            },
          },
        }),
      );

      final res = await YtMusic.instance.search('blinding lights');
      expect(res.top?.title, 'Blinding Lights');
      expect(res.shelves.map((s) => s.title).toList(), containsAll(['Songs', 'Videos', 'Artists']));
      expect(res.shelves.firstWhere((s) => s.title == 'Songs').items.first.id, 'songVid1');
      expect(res.shelves.firstWhere((s) => s.title == 'Artists').items.first.id, 'UCweeknd');
      expect(res.shelves.firstWhere((s) => s.title == 'Videos').items.first.id, 'vidClip1');
    });
  });

  group('Server speed / ping badge and FilmSession latency tracking', () {
    test('ServerPingBadge formats latency and picks color/icon thresholds', () {
      expect(ServerPingBadge.formatPing(420), '420ms');
      expect(ServerPingBadge.formatPing(1200), '1.2s');
      expect(ServerPingBadge.formatPing(3000), '3.0s');

      expect(ServerPingBadge.colorFor(420), const Color(0xFF34D399));
      expect(ServerPingBadge.colorFor(1200), const Color(0xFFFBBF24));
      expect(ServerPingBadge.colorFor(3000), const Color(0xFFF87171));

      expect(ServerPingBadge.iconFor(420), Icons.signal_cellular_alt_rounded);
      expect(ServerPingBadge.iconFor(1200), Icons.signal_cellular_alt_2_bar_rounded);
      expect(ServerPingBadge.iconFor(3000), Icons.signal_cellular_alt_1_bar_rounded);
    });

    testWidgets('SourcesPane renders ping badge only for ready sources', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SourcesPane(
              sources: [
                MenuSource(name: 'AniZone', note: 'Subbed', pingMs: 420, state: SourceState.ready, current: true),
                MenuSource(name: 'WatchOut', note: 'Checking', pingMs: 900, state: SourceState.loading),
                MenuSource(name: 'DeadSrv', note: 'Failed', pingMs: 1500, state: SourceState.dead),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(ServerPingBadge), findsOneWidget);
      expect(find.text('420ms'), findsOneWidget);
      expect(find.text('900ms'), findsNothing);
      expect(find.text('1.5s'), findsNothing);
    });

    testWidgets('FilmSourcesPane shows ping badges on ready sources and links', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FilmSourcesPane(
              sources: [
                MenuFilmSource(
                  id: 'cinejoy',
                  name: 'Cinejoy',
                  note: 'Fast CDN',
                  state: SourceState.ready,
                  pingMs: 650,
                  links: [
                    MenuLink(name: 'Link 1', quality: '1080p', format: 'HLS', pingMs: 1200, state: SourceState.ready, current: true),
                    MenuLink(name: 'Link 2', quality: '720p', format: 'MP4', pingMs: 3000, state: SourceState.ready),
                    MenuLink(name: 'Link 3', pingMs: 500, state: SourceState.dead),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('650ms'), findsOneWidget);

      await tester.tap(find.text('Cinejoy'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('1.2s'), findsOneWidget);
      expect(find.text('3.0s'), findsOneWidget);
      expect(find.text('500ms'), findsNothing);
    });

    test('FilmSession.scrape records pingMs on hit and keeps null on dead scrape', () async {
      final fast = FilmSource(
        id: 'fast',
        name: 'Fast',
        note: 'Synthetic hit',
        scraper: (_) async => const [FoundStream(url: 'https://example.com/master.m3u8', type: 'hls')],
      );
      final dead = FilmSource(
        id: 'dead',
        name: 'Dead',
        note: 'Synthetic miss',
        scraper: (_) async => const [],
      );
      final session = FilmSession(tmdbId: 550, isTv: false, order: [fast, dead]);

      await session.scrape(session.sources[0]);
      await session.scrape(session.sources[1]);

      expect(session.sources[0].state, FilmState.ready);
      expect(session.sources[0].pingMs, isNotNull);
      expect(session.sources[0].pingMs!, greaterThanOrEqualTo(1));

      expect(session.sources[1].state, FilmState.dead);
      expect(session.sources[1].pingMs, isNull);
    });
  });

  group('Bundled extension labels & anime targets', () {
    test('AddonStream.sourceName and toSource().server prefer plugin name over bundle name', () {
      const bundle = Addon(
        manifestUrl: 'https://example.com/repo.json',
        id: 'plugins.vysetv',
        name: 'VyseTV Extension (All Scrapers)',
        streams: true,
        plugins: true,
      );
      final pluginStream = AddonStream(
        addon: bundle,
        url: 'https://cdn.example/video.m3u8',
        text: 'KissAsian\n1080p',
        name: 'KissAsian',
      );
      expect(pluginStream.sourceName, 'KissAsian');
      expect(pluginStream.toSource().server, 'KissAsian');

      const stremio = Addon(
        manifestUrl: 'https://torrentio.example/manifest.json',
        id: 'com.torrentio',
        name: 'Torrentio',
        streams: true,
      );
      final addonStream = AddonStream(
        addon: stremio,
        url: 'https://cdn.example/video.mp4',
        text: '1080p',
        name: 'Torrentio 1080p',
      );
      expect(addonStream.sourceName, 'Torrentio');
      expect(addonStream.toSource().server, 'Torrentio');
    });

    test('DiscoverCatalogGroup omits long bundle repo note on plugin pills', () {
      const bundleA = Addon(
        manifestUrl: 'https://example.com/repoA.json',
        id: 'plugins.a',
        name: 'VyseTV Extension (All Scrapers)',
        plugins: true,
        catalogs: [
          AddonCatalog(type: 'series', id: 'kissasian/popular', name: 'KissAsian · Popular'),
        ],
      );
      const bundleB = Addon(
        manifestUrl: 'https://example.com/repoB.json',
        id: 'plugins.b',
        name: 'Another Giant Bundle Name',
        plugins: true,
        catalogs: [
          AddonCatalog(type: 'movie', id: 'kisskh/latest', name: 'KissKH · Latest'),
        ],
      );
      final groups = DiscoverCatalogGroup.group([
        CatalogRef(bundleA, bundleA.catalogs.single),
        CatalogRef(bundleB, bundleB.catalogs.single),
      ]);
      expect(groups, hasLength(2));
      expect(groups[0].label, 'KissAsian');
      expect(groups[0].note, isNull);
      expect(groups[1].label, 'KissKH');
      expect(groups[1].note, isNull);
    });

    test('Addons.target keeps title, season, episode, and year for AniList anime', () async {
      const anime = Anime(id: 999999, romaji: 'Sousou no Frieren', year: 2023, format: 'TV');
      const media = Media(id: 999999, title: 'Sousou no Frieren', isTv: true, anime: true, year: '2023');
      final target = await Addons.target(media, anime: anime, episode: 5);
      expect(target.anime, isTrue);
      expect(target.type, 'series');
      expect(target.season, 1);
      expect(target.episode, 5);
      expect(target.title, 'Sousou no Frieren');
      expect(target.year, 2023);
    });
  });
}
