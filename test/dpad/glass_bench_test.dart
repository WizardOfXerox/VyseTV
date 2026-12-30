// Liquid Glass beside what it is modelled on: the same scenes, drawn with VyseTV's own lens. Its
// pictures are for looking at (docs/dpad/pictures/bench); the checks are about the bend itself.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/dpad/input_mode_tracker.dart';
import 'package:vyse_tv/core/nav_sections.dart';
import 'package:vyse_tv/screens/shell/shell.dart';
import 'package:vyse_tv/widgets/liquid.dart';
import 'package:vyse_tv/widgets/liquid_lens.dart';

import 'harness.dart';

final _renderer = ui.ImageFilter.isShaderFilterSupported ? 'impeller' : 'skia';

Future<ui.Image> _shoot(WidgetTester t, String name, Size size, Widget scene, [Map<String, Object> tuned = const {}]) async {
  t.view
    ..devicePixelRatio = 2
    ..physicalSize = size * 2;
  addTearDown(t.view.reset);
  AppSettings.liquidGlass.set(true);
  addTearDown(() => AppSettings.liquidGlass.set(false));
  await t.runAsync(LiquidLens.load);
  expect(LiquidLens.painted, isFalse, reason: 'live glass on this renderer');
  final key = _page = GlobalKey();
  for (final s in AppSettings.glassLook) {
    s.value = tuned[s.key.split('.').last] ?? s.fallback;
    addTearDown(() => s.value = s.fallback);
  }
  await t.pumpWidget(RepaintBoundary(key: key, child: MaterialApp(debugShowCheckedModeBanner: false, theme: ThemeData.dark(), home: scene)));
  await t.pump();
  await t.pump(const Duration(seconds: 2));
  return (await t.runAsync(() async {
    final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('docs/dpad/pictures/bench/${name}_$_renderer.png')..createSync(recursive: true);
    file.writeAsBytesSync(bytes!.buffer.asUint8List());
    return image;
  }))!;
}

late GlobalKey _page;

/// Another picture of the same scene, as it is now.
Future<void> _again(WidgetTester t, String name) => t.runAsync(() async {
  final image = await (_page.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  File('docs/dpad/pictures/bench/${name}_$_renderer.png').writeAsBytesSync(bytes!.buffer.asUint8List());
});

class _Scene extends CustomPainter {
  _Scene(this.draw);
  final void Function(Canvas, Size) draw;
  @override
  void paint(Canvas canvas, Size size) => draw(canvas, size);
  @override
  bool shouldRepaint(_Scene oldDelegate) => false;
}

void _grid(Canvas c, Size s) {
  c.drawRect(Offset.zero & s, Paint()..shader = const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFE8E9EC), Color(0xFFC4C5C8), Color(0xFF7C8492), Color(0xFF23262B)], stops: [0, .4, .68, 1]).createShader(Offset.zero & s));
  final line = Paint()
    ..color = const Color(0xB0202226)
    ..strokeWidth = .7;
  for (final x in const [55.0, 252.5, 450.0, 647.5, 845.0]) {
    c.drawLine(Offset(x, 0), Offset(x, s.height), line);
  }
  for (final y in const [54.0, 251.0, 448.5]) {
    c.drawLine(Offset(0, y), Offset(s.width, y), line);
  }
}

void _waves(Canvas c, Size s) {
  c.drawRect(Offset.zero & s, Paint()..color = const Color(0xFF141414));
  final rnd = [(.06, .30, .52), (.48, .16, .34), (.98, .50, .30), (.62, .95, .40)];
  for (final (x, y, r) in rnd) {
    final at = Offset(x * s.width, y * s.height), far = r * s.width;
    c.drawCircle(at, far, Paint()..shader = ui.Gradient.radial(at, far, const [Color(0xFF1B1B1B), Color(0xFF3A3A3A), Color(0xFFF4F4F4)], const [0, .7, 1]));
  }
}

void _posters(Canvas c, Size s) {
  c.drawRect(Offset.zero & s, Paint()..color = Colors.black);
  const all = [[Color(0xFF3C5F86), Color(0xFFC79A4B), Color(0xFF15120E)], [Color(0xFF5A0A12), Color(0xFFE33A2E), Color(0xFF1F6A35)], [Color(0xFF2A1D0A), Color(0xFF7A5220), Color(0xFFB9772A)], [Color(0xFF9C7A4D), Color(0xFF5A3D22), Color(0xFF24160B)]];
  for (final (i, colours) in all.indexed) {
    final r = Rect.fromLTWH(20 + i * 115, -30, 103, 150);
    c
      ..save()
      ..clipRRect(RRect.fromRectAndRadius(r, const Radius.circular(12)))
      ..drawRect(r, Paint()..shader = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colours).createShader(r))
      ..drawCircle(r.center + const Offset(8, 4), 20, Paint()..color = const Color(0xFFD9B08C))
      ..drawRect(Rect.fromCenter(center: r.center + const Offset(6, 48), width: 46, height: 50), Paint()..color = const Color(0xFF26323A));
    (TextPainter(text: TextSpan(text: const ['BEAST', 'HAIL MARY', 'RESIDENT', 'WINGS'][i], style: const TextStyle(fontFamily: 'Inter', fontSize: 15, fontWeight: FontWeight.w800, color: Colors.white)), textDirection: TextDirection.ltr)..layout()).paint(c, r.bottomLeft + const Offset(8, -32));
    c.restore();
  }
}

void _leaves(Canvas c, Size s) {
  c.drawRect(Offset.zero & s, Paint()..shader = const LinearGradient(colors: [Color(0xFF9FB0A8), Color(0xFF2E5A12), Color(0xFF12300A)]).createShader(Offset.zero & s));
  final rnd = math.Random(4);
  for (var i = 0; i < 900; i++) {
    final x = rnd.nextDouble() * s.width, y = rnd.nextDouble() * s.height, a = -1.2 + rnd.nextDouble() * .9, l = 14 + rnd.nextDouble() * 34;
    c.drawLine(Offset(x, y), Offset(x + math.cos(a) * l, y + math.sin(a) * l), Paint()
      ..strokeWidth = 1.5 + rnd.nextDouble() * 4
      ..strokeCap = StrokeCap.round
      ..color = HSLColor.fromAHSL(.9, 82 + rnd.nextDouble() * 20, .65, .16 + rnd.nextDouble() * .36).toColor());
  }
}

void main() {
  setUpAll(() => Bed.boot(as: TargetPlatform.windows));

  testWidgets('two drops running into one, over a grid', (t) async {
    const a = Rect.fromLTRB(376, 143, 754, 366);
    final b = RRect.fromRectAndRadius(const Rect.fromLTRB(141, 143, 364, 366), const Radius.circular(112));
    final body = RRect.fromRectAndRadius(a, const Radius.circular(112));
    final image = await _shoot(
      t,
      'grid',
      const Size(900, 506),
      Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(painter: _Scene(_grid)),
          ClipPath(clipper: _Whole(() => liquidOutline(body, b, 105)), child: LiquidDrop(radius: 112, body: a, other: b, merge: 105, clear: true)),
        ],
      ),
    );
    final bytes = (await t.runAsync(() => image.toByteData()))!;
    int grey(double x, double y) {
      final i = ((y * 2).round() * image.width + (x * 2).round()) * 4;
      return bytes.getUint8(i + 1);
    }

    // the flat middle shows the line where it is; the rim has turned it aside
    expect(grey(560, 251), lessThan(grey(560, 244) - 25), reason: 'straight through the middle');
    // on a scan in from the right end, below the line's height, it is met again: it runs round
    final row = [for (var x = 753.0; x > 700; x -= .5) grey(x, 215)];
    final rim = row.sublist(0, 60);
    expect(rim.reduce(math.min), lessThan(row.last - 5), reason: 'the line follows the rim');
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a card over waves; keys over leaves; a bar with its marker', (t) async {
    Widget words(String s, double size, [double a = 1]) => Text(s, style: TextStyle(decoration: TextDecoration.none, fontFamily: 'Inter', fontSize: size, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: a)));
    await _shoot(
      t,
      'card',
      const Size(1000, 750),
      Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(painter: _Scene(_waves)),
          Positioned(
            left: 124,
            top: 148,
            width: 753,
            height: 454,
            child: LiquidPane(
              radius: 34,
              tint: .1,
              child: Material(
                type: MaterialType.transparency,
                child: Padding(
                  padding: const EdgeInsets.all(44),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [words('Syndrom', 40), words('Viktor Sheen', 34, .75), const Spacer(), Center(child: words('0:48                                   2:32', 28))]),
                ),
              ),
            ),
          ),
        ],
      ),
      const {'edge': 260, 'bend': 60, 'split': 240, 'blur': 50, 'tint': 70},
    );
    await _shoot(
      t,
      'keys',
      const Size(512, 384),
      Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(painter: _Scene(_leaves)),
          for (final (i, icon) in const [Icons.lock_rounded, Icons.notifications_rounded, Icons.flashlight_on_rounded, Icons.timer_rounded, Icons.camera_alt_rounded, Icons.radio_button_checked].indexed)
            Positioned(
              left: 107 + (i < 2 ? i : i - 2) * 78,
              top: i < 2 ? 82 : 238,
              width: 64,
              height: 64,
              child: LiquidPane(radius: 32, tint: .12, child: Center(child: Icon(icon, color: Colors.white, size: 30))),
            ),
          Positioned(left: 107, top: 160, width: 142, height: 64, child: LiquidPane(radius: 32, tint: .12, child: Center(child: words('Focus', 13)))),
          Positioned(left: 263, top: 82, width: 64, height: 142, child: const LiquidPane(radius: 32, tint: .12, child: SizedBox.expand())),
          Positioned(left: 341, top: 82, width: 64, height: 142, child: const LiquidPane(radius: 32, tint: .12, child: SizedBox.expand())),
        ],
      ),
    );
    expect(t.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('the marker, the switch and the slider turn to clear drops as they move', (t) async {
    var at = 0;
    var on = false;
    late StateSetter set;
    final scene = StatefulBuilder(
      builder: (context, setState) {
        set = setState;
        return Material(
          color: const Color(0xFF15171C),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 330,
                  child: LiquidPane(
                    radius: 33,
                    loose: true,
                    child: LiquidTrack(
                      selected: at,
                      inset: const EdgeInsets.symmetric(horizontal: 1, vertical: 5),
                      child: Row(
                        children: [
                          for (final (i, (icon, name)) in const [(Icons.home_rounded, 'Home'), (Icons.grid_view_rounded, 'New'), (Icons.sensors_rounded, 'Radio'), (Icons.search_rounded, 'Search')].indexed)
                            Expanded(
                              child: LiquidSpot(
                                id: i,
                                child: SizedBox(
                                  height: 66,
                                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(icon, color: i == at ? const Color(0xFFFF375F) : Colors.white, size: 25), Text(name, style: const TextStyle(fontFamily: 'Inter', fontSize: 11, fontWeight: FontWeight.w600))]),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 50),
                LiquidSwitch(value: on, color: const Color(0xFF30D158), onChanged: (v) => setState(() => on = v)),
                const SizedBox(height: 50),
                SizedBox(
                  width: 280,
                  child: SliderTheme(
                    data: const SliderThemeData(activeTrackColor: Color(0xFF0A84FF), inactiveTrackColor: Color(0x55FFFFFF)),
                    child: VyseSlider(value: .45, onChanged: (_) {}),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    await _shoot(t, 'controls_0', const Size(420, 360), scene);
    set(() => at = 2);
    final toggle = await t.startGesture(t.getCenter(find.byType(LiquidSwitch)));
    final hold = await t.startGesture(t.getCenter(find.byType(Slider)) - const Offset(14, 0), pointer: 9);
    await t.pump(const Duration(milliseconds: 110));
    await t.pump(const Duration(milliseconds: 90));
    await _again(t, 'controls_1');
    await t.pump(const Duration(milliseconds: 70));
    await toggle.up();
    await t.pump();
    await t.pump(const Duration(milliseconds: 60));
    await _again(t, 'controls_2');
    expect(on, isTrue);
    await hold.up();
    await t.pumpAndSettle();
    await _again(t, 'controls_3');
    expect(find.byWidgetPredicate((w) => w is LiquidDrop && w.clear && w.follow == null), findsNothing, reason: 'at rest: no lens left over');
    expect(t.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  for (final kind in const ['more', 'slide']) {
    testWidgets("the phone's bar ($kind): the drop goes along with the finger and lights what is in it", (t) async {
      final was = AppSettings.phoneNav.value;
      AppSettings.phoneNav.value = kind;
      addTearDown(() => AppSettings.phoneNav.value = was);
      const items = [
        NavItem('home', 'Home', Icons.home_outlined, Icons.home_rounded),
        NavItem('list', 'My List', Icons.bookmark_border_rounded, Icons.bookmark_rounded),
        NavItem('search', 'Search', Icons.search_rounded, Icons.search_rounded),
        NavItem('films', 'Movies', Icons.movie_outlined, Icons.movie_rounded),
        NavItem('shows', 'TV Shows', Icons.tv_outlined, Icons.tv_rounded),
      ];
      var at = 'home';
      final picked = <String>[];
      late StateSetter set;
      await _shoot(
        t,
        'tabs_${kind}_rest',
        const Size(402, 142),
        InputModeTracker(
          child: Material(
            color: Colors.black,
            child: StatefulBuilder(
              builder: (context, s) {
                set = s;
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    CustomPaint(painter: _Scene(_posters)),
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: BottomBar(items: items, selected: at, onSelect: (id) => set(() => picked.add(at = id)), onProfile: () => picked.add('profile')),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );
      final drop = find.byWidgetPredicate((w) => w is LiquidDrop && w.clear);
      expect(drop, findsNothing);
      expect(find.text('Home'), findsOneWidget, reason: 'at rest each is there once');
      Offset on(String name) => t.getCenter(find.text(name).first) - const Offset(0, 16);
      final finger = await t.startGesture(on('Home'));
      final step = (on('Search').dx - on('Home').dx) / 12;
      for (var i = 0; i < 9; i++) {
        await finger.moveBy(Offset(step, 0));
        await t.pump(const Duration(milliseconds: 16));
      }
      await _again(t, 'tabs_${kind}_drag');
      expect(drop, findsOneWidget);
      expect(picked, isEmpty, reason: 'nothing opens before it is let go');
      for (var i = 0; i < 3; i++) {
        await finger.moveBy(Offset(step, 0));
        await t.pump(const Duration(milliseconds: 100));
      }
      await _again(t, 'tabs_${kind}_over');
      await finger.up();
      await t.pump();
      expect(picked, ['search']);
      await t.pumpAndSettle();
      expect(drop, findsNothing);
      expect(find.text('Search'), findsOneWidget);
      await _again(t, 'tabs_${kind}_after');
      // a tap, as ever
      await t.tapAt(on('My List'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 130));
      await _again(t, 'tabs_${kind}_tap');
      expect(picked, ['search', 'list']);
      await t.pumpAndSettle();
      // let go where it was: back home, and nobody is told
      final back = await t.startGesture(on('My List'));
      for (final by in const [30.0, 20.0, -48.0]) {
        await back.moveBy(Offset(by, 0));
        await t.pump(const Duration(milliseconds: 40));
      }
      await back.up();
      await t.pumpAndSettle();
      expect(picked, ['search', 'list']);
      expect(drop, findsNothing);
      expect(t.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }

  testWidgets("the phone's bar on black: flat, with a hair of light over it and as much under it", (t) async {
    final was = AppSettings.phoneNav.value;
    AppSettings.phoneNav.value = 'more';
    addTearDown(() => AppSettings.phoneNav.value = was);
    const items = [NavItem('home', 'Home', Icons.home_outlined, Icons.home_rounded), NavItem('list', 'My List', Icons.bookmark_border_rounded, Icons.bookmark_rounded), NavItem('search', 'Search', Icons.search_rounded, Icons.search_rounded)];
    final image = await _shoot(
      t,
      'tabs_black',
      const Size(402, 142),
      InputModeTracker(child: ColoredBox(color: Colors.black, child: Align(alignment: Alignment.bottomCenter, child: BottomBar(items: items, selected: 'home', onSelect: (_) {}, onProfile: () {})))),
    );
    final data = (await t.runAsync(image.toByteData))!;
    int at(double x, double y) => data.getUint8(((y * 2).round() * image.width + (x * 2).round()) * 4);
    final bar = t.getRect(find.byType(LiquidPane));
    expect(bar.left, 402 - bar.right, reason: 'centred');
    expect(142 - bar.bottom, bar.left, reason: 'as far from the foot of the screen as from its sides');
    final x = bar.left + bar.width * .625;
    final down = [for (var y = bar.top; y < bar.bottom; y += .5) at(x, y)];
    debugPrint('down the bar: $down');
    debugPrint('across its start: ${[for (var x = bar.left; x < bar.left + 12; x += .5) at(x, bar.center.dy)]}');
    expect((down[20] - down[down.length - 20]).abs(), lessThan(4), reason: 'no slope across it');
    expect(t.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('what goes up under the status bar melts away', (t) async {
    Widget page(double shown) => Stack(fit: StackFit.expand, children: [
      CustomPaint(painter: _Scene(_leaves)),
      const Padding(padding: EdgeInsets.only(top: 6), child: Text('Continue watching\nThe words of a page\ngo up behind the clock\nand melt away there', textAlign: TextAlign.center, style: TextStyle(fontFamily: 'Inter', fontSize: 22, fontWeight: FontWeight.w700, color: Colors.white, decoration: TextDecoration.none))),
      Positioned(left: 0, right: 0, top: 0, height: 73, child: LiquidTop(solid: 26, shown: shown)),
    ]);
    await _shoot(t, 'top_blur', const Size(402, 142), page(1));
    expect(t.takeException(), isNull);
    await _shoot(t, 'top_none', const Size(402, 142), page(0));
    expect(t.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('the switch: a press, a drag and the keyboard each turn it, once', (t) async {
    AppSettings.liquidGlass.set(true);
    addTearDown(() => AppSettings.liquidGlass.set(false));
    var on = false;
    var told = 0;
    await t.pumpWidget(
      InputModeTracker(
       child: MaterialApp(
        home: Material(
          child: Center(
            child: StatefulBuilder(
              builder: (context, set) => VyseSwitch(
                value: on,
                onChanged: (v) => set(() {
                  on = v;
                  told++;
                }),
              ),
            ),
          ),
        ),
       ),
      ),
    );
    await t.tap(find.byType(LiquidSwitch));
    await t.pumpAndSettle();
    expect((on, told), (true, 1));
    await t.drag(find.byType(LiquidSwitch), const Offset(-40, 0));
    await t.pumpAndSettle();
    expect((on, told), (false, 2));
    // (let go before the middle: it goes back, and nobody is told)
    await t.drag(find.byType(LiquidSwitch), const Offset(23, 0));
    await t.pumpAndSettle();
    expect((on, told), (false, 2));
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect((on, told), (true, 3));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}

class _Whole extends CustomClipper<Path> {
  _Whole(this.path);
  final Path Function() path;
  @override
  Path getClip(Size size) => path();
  @override
  bool shouldReclip(_Whole oldClipper) => true;
}
