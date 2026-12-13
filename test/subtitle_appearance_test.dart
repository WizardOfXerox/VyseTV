import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/playback/player_engine.dart';
import 'package:vyse_tv/data/subtitles/subtitle_style.dart';
import 'package:vyse_tv/mpv/mpv.dart' as pz;
import 'package:vyse_tv/screens/player/player_menus.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await AppSettings.initialize();
  });

  setUp(() {
    SubtitleStyle.resetCaption();
    PlayerEngine.debugOffered = null;
    pz.Player.debugExoOnAnyPlatform = false;
  });

  tearDown(() {
    SubtitleStyle.resetCaption();
    PlayerEngine.debugOffered = null;
    pz.Player.debugExoOnAnyPlatform = false;
  });

  test('PlayerAndroid queues pre-init setSubtitleStyle and replays on initialize; blur clears with box', () async {
    final calls = <(String, Object?)>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('vyse/exo_player'),
      (call) async {
        calls.add((call.method, call.arguments));
        return switch (call.method) {
          'initialize' => true,
          'setAudioNormalization' || 'setAudioDownmix' => true,
          _ => null,
        };
      },
    );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('vyse/exo_player'), null),
    );

    pz.Player.debugExoOnAnyPlatform = true;
    final player = pz.Player(useExoPlayer: true);

    AppSettings.subtitleBackground.set(75);
    AppSettings.subtitleBlur.set(20);
    AppSettings.subtitleTop.set(true);
    AppSettings.subtitleLift.set(10);

    // Pre-init call before open() must not be dropped.
    await SubtitleStyle.apply(player);
    expect(calls.where((c) => c.$1 == 'setSubtitleStyle'), isEmpty);
    final blurArg = calls.lastWhere((c) => c.$1 == 'setMpvProperty' && (c.$2 as Map)['name'] == 'sub-blur').$2 as Map;
    expect(blurArg['value'], '0');
    final posArg = calls.lastWhere((c) => c.$1 == 'setMpvProperty' && (c.$2 as Map)['name'] == 'sub-pos').$2 as Map;
    expect(posArg['value'], '10');

    await player.open(pz.Media('https://example.com/video.mp4'));
    final styleCalls = calls.where((c) => c.$1 == 'setSubtitleStyle').toList();
    expect(styleCalls, hasLength(1));
    final styleArgs = styleCalls.single.$2 as Map;
    expect(styleArgs['bgOpacity'], 75);
    expect(styleArgs['subtitlePosition'], 10);

    await player.dispose();
  });

  testWidgets('In-player Appearance preview and controls track box/outline colours, placement, and ASS toggle', (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 420,
            height: 620,
            child: SubtitlesPane(
              fit: const PanelFit(right: 12, bottom: 12, maxBody: 560, narrow: true),
              offset: 0,
              tracks: const [],
              loading: false,
              active: null,
              onTrack: (_) {},
              onSync: () {},
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();

    await t.tap(find.text('Appearance'));
    await t.pumpAndSettle();

    // Box is on (75%) by default, so Box colour shows and preview uses subtitleBackColor.
    expect(find.text('Box colour'), findsOneWidget);
    expect(find.text('Keep on the picture'), findsOneWidget);
    expect(find.text('Styled subtitles'), findsOneWidget);

    AppSettings.subtitleBackColor.set(captionBoxColors[2]);
    await t.pumpAndSettle();
    final boxContainer = t.widget<AnimatedContainer>(
      find.ancestor(of: find.text('Subtitle preview').last, matching: find.byType(AnimatedContainer)).first,
    );
    final boxColor = ((boxContainer.decoration! as BoxDecoration).color!).toARGB32();
    expect(boxColor & 0x00FFFFFF, captionBoxColors[2] & 0x00FFFFFF);

    // Turning box off reveals Outline and Outline colour, and draws stroked preview outline.
    AppSettings.subtitleBackground.set(0);
    AppSettings.subtitleOutlineColor.set(captionOutlineColors[2]);
    await t.pumpAndSettle();
    expect(find.text('Outline'), findsOneWidget);
    expect(find.text('Outline colour'), findsOneWidget);
    expect(find.text('Shadow'), findsOneWidget);
    expect(find.text('Subtitle preview'), findsNWidgets(2));
    final stroke = t.widget<Text>(find.text('Subtitle preview').first).style!.foreground!;
    expect(stroke.color.toARGB32(), captionOutlineColors[2]);

    // Switching Place at to Top moves preview alignment to topCenter.
    AppSettings.subtitleTop.set(true);
    await t.pumpAndSettle();
    final align = t.widget<AnimatedAlign>(
      find.ancestor(of: find.text('Subtitle preview').last, matching: find.byType(AnimatedAlign)).first,
    );
    expect(align.alignment, Alignment.topCenter);
  });
}
