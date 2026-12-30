// The trailer in a title page's frame (lib/widgets/trailer_frame.dart): on a computer's new page
// it plays by itself, with no sound; on the old page, with the setting off, it waits to be pressed;
// it is gone when another page covers it, and when the player wants the one video there is.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/trailers/yt_trailer.dart';
import 'package:vyse_tv/mpv/mpv.dart';
import 'package:vyse_tv/screens/details/details_page.dart';
import 'package:vyse_tv/screens/player/player_page.dart';
import 'package:vyse_tv/widgets/trailer_frame.dart';

import 'harness.dart';

const _video = 'https://video.example/trailer.mp4';
final _playing = find.descendant(of: find.byType(TrailerFrame), matching: find.byType(VyseVideo));

Future<void> _open(WidgetTester t) async {
  YtTrailer.debugReset();
  YtTrailer.debugHttp = (method, url, headers, body) async => method == 'GET'
      ? (200, '"INNERTUBE_API_KEY":"K","VISITOR_DATA":"V"')
      : (200, '{"playabilityStatus":{"status":"OK"},"streamingData":{"formats":[{"url":"$_video","height":720}]}}');
  addTearDown(() => YtTrailer.debugHttp = null);
  Bed.videoCalls.clear();
  await Bed.pumpShell(t);
  await Bed.push(t, DetailsPage(media: Bed.catalogue[0]));
  await Bed.settle(t, rounds: 4);
  await t.pump(const Duration(seconds: 2));
  await Bed.settle(t, rounds: 4);
}

bool get _loaded => Bed.videoCalls.any((c) => c.contains(_video));

Future<void> _leave(WidgetTester t) async {
  await Bed.back(t);
  await Bed.settle(t, rounds: 4);
}

void main() {
  setUpAll(() => Bed.boot(as: TargetPlatform.windows));

  testWidgets('plays by itself, silent, and makes way', (t) async {
    await _open(t);
    expect(_playing, findsOneWidget);
    expect(_loaded, isTrue, reason: '${Bed.videoCalls}');
    final quiet = Bed.videoCalls.indexWhere((c) => c.contains('volume') && RegExp(r'\b0(\.0)?\b').hasMatch(c));
    expect(quiet, inInclusiveRange(0, Bed.videoCalls.indexWhere((c) => c.contains(_video))), reason: 'silent before it starts: ${Bed.videoCalls}');
    // another player: the frame's is let go of
    final other = Player();
    await Bed.settle(t, rounds: 3);
    expect(_playing, findsNothing);
    other.dispose().ignore();
    await t.pump(const Duration(seconds: 1));
    await _leave(t);
  }, variant: OnScreens([Screens.desktop]));

  // (a black box with the sound playing, 2026-12-23: the page was laid out while the trailer's
  // address was still being found, and the place it gave went to a core that wasn't made yet)
  testWidgets('a video laid out before there is a core is placed once there is', (t) async {
    await Bed.pumpShell(t);
    Bed.videoCalls.clear();
    final player = Player();
    await Bed.push(t, Center(child: SizedBox(width: 320, height: 180, child: VyseVideo(player: player))));
    await Bed.settle(t, rounds: 4);
    final told = Bed.videoCalls.where((c) => c.startsWith('setVideoRect')).toList();
    expect(told, isNotEmpty, reason: '${Bed.videoCalls}');
    expect(Bed.videoCalls.where((c) => c.startsWith('initialize')), isEmpty);
    unawaited(player.setVolume(0));
    await Bed.settle(t, rounds: 4);
    final made = Bed.videoCalls.indexWhere((c) => c.startsWith('initialize'));
    expect(Bed.videoCalls.skip(made + 1).where((c) => c.startsWith('setVideoRect')), [told.last], reason: '${Bed.videoCalls}');
    player.dispose().ignore();
    await _leave(t);
  }, variant: OnScreens([Screens.desktop]));

  testWidgets('covered, it is gone', (t) async {
    await _open(t);
    expect(_playing, findsOneWidget);
    await Bed.push(t, const SizedBox());
    await Bed.settle(t, rounds: 3);
    expect(find.byType(VyseVideo, skipOffstage: false), findsNothing);
    await _leave(t);
    await _leave(t);
  }, variant: OnScreens([Screens.desktop]));

  testWidgets('the setting off, or the old page: only when pressed, and then in the player', (t) async {
    AppSettings.trailerAuto.set(false);
    addTearDown(() => AppSettings.trailerAuto.set(true));
    await _open(t);
    expect(_playing, findsNothing);
    expect(_loaded, isFalse);
    await _leave(t);

    AppSettings.trailerAuto.set(true);
    AppSettings.detailsPage.set('old');
    addTearDown(() => AppSettings.detailsPage.set('new'));
    await _open(t);
    expect(find.byType(TrailerFrame), findsNothing);
    expect(_loaded, isFalse);
    await t.tap(find.text('Trailers'));
    await Bed.settle(t, rounds: 4);
    await t.tap(find.text('Official Trailer').first);
    await Bed.settle(t, rounds: 6);
    await t.pump(const Duration(seconds: 1));
    await Bed.settle(t, rounds: 6);
    expect(find.byType(PlayerPage), findsOneWidget);
    expect(_loaded, isTrue, reason: '${Bed.videoCalls}');
    await Bed.closePlayer(t);
    await _leave(t);
  }, variant: OnScreens([Screens.desktop]));
}
