// Your own Plex, Jellyfin and Emby servers outside their section (screens/servers/
// server_rows.dart): their rows on Home, VyseTV's own title page for what is on them, and the
// button there that plays it from the server.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/platform/webos.dart';
import 'package:vyse_tv/core/platform/webos_window.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/media_servers/media/media_hub.dart';
import 'package:vyse_tv/media_servers/media/media_item.dart';
import 'package:vyse_tv/media_servers/media/media_kind.dart';
import 'package:vyse_tv/media_servers/media/media_server_client.dart';
import 'package:vyse_tv/media_servers/media_servers.dart';
import 'package:vyse_tv/media_servers/server_catalog.dart';
import 'package:vyse_tv/media_servers/utils/external_ids.dart';
import 'package:vyse_tv/screens/details/details_page.dart';
import 'package:vyse_tv/screens/servers/server_item_page.dart';
import 'package:vyse_tv/screens/servers/server_rows.dart';
import 'package:vyse_tv/screens/servers/server_widgets.dart';

import 'harness.dart';

MediaItem item(String id, MediaKind kind, String title, {String? show}) => MediaItem.jellyfin(id: id, kind: kind, title: title, grandparentId: show, grandparentTitle: show);

/// A server with a film TMDB knows, a home video it doesn't, and an episode you are in.
class FakeServer implements MediaServerClient {
  FakeServer(this.film);
  final int film; // TMDB's number
  final asked = <String>[];
  bool down = false;

  @override
  Future<List<MediaItem>> fetchContinueWatching({int? count = 20, Set<String> excludedLibraryIds = const {}}) async =>
      down ? throw StateError('off') : [item('ep', MediaKind.episode, 'Pilot', show: 'show')];

  @override
  Future<List<MediaHub>> fetchGlobalHubs({int limit = 0, bool includePlaybackHubs = true, HubFetchDiagnostics? diagnostics}) async => down
      ? throw StateError('off')
      : [
          MediaHub(id: 'x', identifier: 'home.movies.recentlyadded', title: 'Recently Added in Movies', type: 'movie', items: [item('film', MediaKind.movie, 'My film'), item('home', MediaKind.movie, 'Our holiday')], size: 2, more: false),
          MediaHub(id: 'y', identifier: 'home.top', title: 'Top rated', type: 'movie', items: [item('other', MediaKind.movie, 'Another')], size: 1, more: false),
        ];

  @override
  Future<ExternalIds> fetchExternalIds(String itemId) async {
    asked.add(itemId);
    return itemId == 'film' ? ExternalIds(tmdb: film) : const ExternalIds();
  }

  @override
  Future<List<MediaItem>?> findByExternalIds(ExternalIds ids, {required MediaKind kind, List<String> titles = const [], int? year, String? plexGuid, ExternalSeasonRef? season}) async =>
      ids.tmdb == film && kind == MediaKind.movie ? [item('film', MediaKind.movie, 'My film')] : const [];

  @override
  dynamic noSuchMethod(Invocation i) => switch (i.memberName) {
    #thumbnailUrl => '',
    _ => throw UnimplementedError('${i.memberName}'),
  };
}

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.windows);
  });
  final desktop = OnScreens([Screens.desktop]);
  late FakeServer server;
  final account = ServerAccount.fromJson({
    'id': 'acc',
    'backend': 'jellyfin',
    'createdAt': '2026-12-01T00:00:00',
    'config': {'baseUrl': 'http://jelly.test', 'serverName': 'Living room', 'serverMachineId': 'm1', 'userId': 'u1', 'userName': 'Me', 'accessToken': 't', 'deviceId': 'd'},
  })!;

  void connect(int film) {
    server = FakeServer(film);
    ServerCatalog.debugForget();
    MediaServers.instance.debugUse([account], server);
  }

  tearDown(() {
    AppSettings.serverRows.set(true);
    MediaServers.instance.debugUse(const [], FakeServer(0));
    ServerCatalog.debugForget();
  });

  Future<void> rows(WidgetTester t) async {
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: ServerRows(posterWidth: 120, wideWidth: 240)))));
    await Bed.settle(t, rounds: 4);
  }

  test("what was added last: the server's own such lists only, and a film is the catalog's by its number", () async {
    final m = Bed.freshTitle();
    connect(m.id);
    final s = MediaServers.instance.servers.single;
    final recent = await ServerCatalog.recent(s);
    expect(recent.map((o) => o.item.id), ['film', 'home']);
    final media = await ServerCatalog.mediaOf(recent.first);
    expect((media?.id, media?.isTv), (m.id, false));
    expect(media!.posterPath ?? '', isNot(contains('jelly')), reason: "TMDB's poster: the server's address carries your key");
    expect(await ServerCatalog.mediaOf(recent.last), isNull);
    expect((await ServerCatalog.find(m)).single.item.id, 'film');
    expect(await ServerCatalog.find(Bed.freshTitle()), isEmpty);
  });

  testWidgets('the rows: both with a server; none with them off, without one, or with the server down', (t) async {
    connect(1);
    await rows(t);
    expect(find.text('Continue watching · Living room'), findsOneWidget);
    expect(find.text('Recently added · Living room'), findsOneWidget);
    expect(find.byType(ServerPoster), findsNWidgets(2));
    AppSettings.serverRows.set(false);
    await Bed.settle(t, rounds: 2);
    expect(find.byType(ServerPoster), findsNothing);
    AppSettings.serverRows.set(true);
    connect(1);
    server.down = true;
    await t.pumpWidget(const SizedBox());
    await rows(t);
    expect(find.textContaining('Living room'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 31));
  }, variant: desktop);

  testWidgets("a film on the server opens VyseTV's page with the server's button; a home video the server's page", (t) async {
    final m = Bed.freshTitle();
    connect(m.id);
    await Bed.pumpShell(t);
    await Bed.settle(t, rounds: 6);
    final context = t.element(find.byType(Navigator).last);
    final s = MediaServers.instance.servers.single;
    openFromServer(context, (server: s, client: server, item: item('film', MediaKind.movie, 'My film')));
    await Bed.settle(t, rounds: 8);
    expect(find.byType(DetailsPage), findsOneWidget);
    expect(find.descendant(of: find.byType(OnYourServers), matching: find.text('Living room')), findsOneWidget);
    t.takeException();
    openFromServer(t.element(find.byType(DetailsPage)), (server: s, client: server, item: item('home', MediaKind.movie, 'Our holiday')));
    await Bed.settle(t, rounds: 8);
    expect(find.byType(ServerItemPage), findsOneWidget);
    t.takeException(); // (the stand-in server has no more to say about it)
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 31));
  }, variant: desktop);

  testWidgets('an LG TV is told to keep its screen saver off while a video plays, and no other device', (t) async {
    final said = <MethodCall>[];
    const channel = MethodChannel('vyse/webos_window');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async {
      said.add(c);
      return null;
    });
    await WebosWindow.keepAwake(true);
    expect(said, isEmpty);
    WebOS.debugIs = true;
    addTearDown(() => WebOS.debugIs = null);
    await WebosWindow.keepAwake(true);
    await WebosWindow.keepAwake(false);
    expect([for (final c in said) (c.method, (c.arguments as Map)['on'])], [('keepAwake', 1), ('keepAwake', 0)]);
  }, variant: desktop);
}
