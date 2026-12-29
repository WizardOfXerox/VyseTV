part of 'profile_page.dart';

// Settings > Appearance > Liquid Glass: everything the glass is made of, each on a slider, with a
// piece of it over moving pictures that stays in view while they are moved. What is set is read
// in core/liquid.dart, so all the glass in the app follows at once.

/// A look to start from: what differs from the glass as it comes.
typedef _GlassLook = ({String name, Map<Setting<int>, int> set});

final _glassLooks = <_GlassLook>[
  (name: 'VyseTV', set: const {}),
  (
    name: 'Clear',
    set: {AppSettings.glassBlur: 50, AppSettings.glassPanelBlur: 75, AppSettings.glassTint: 80, AppSettings.glassLight: 120, AppSettings.glassVideo: 85},
  ),
  (
    name: 'Frosted',
    set: {AppSettings.glassBlur: 260, AppSettings.glassPanelBlur: 160, AppSettings.glassBend: 40, AppSettings.glassSplit: 0, AppSettings.glassTint: 115},
  ),
  (
    name: 'Extra liquid',
    set: {
      AppSettings.glassBlur: 50, AppSettings.glassPanelBlur: 45, AppSettings.glassBend: 75, AppSettings.glassEdge: 230, AppSettings.glassSplit: 240, //
      AppSettings.glassTint: 70, AppSettings.glassZoom: 200, AppSettings.glassLight: 130, AppSettings.glassBounce: 150,
    },
  ),
];

bool _glassIs(_GlassLook look) => AppSettings.glassLook.every((s) => s.value == (look.set[s] ?? s.fallback));

void _setGlass(_GlassLook look) {
  for (final s in AppSettings.glassLook) {
    s.set(look.set[s] ?? s.fallback);
  }
}

class _GlassSettings extends StatelessWidget {
  const _GlassSettings();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: Liquid.choice,
    builder: (context, on, _) {
      final toggle = _Section(
        title: tr('Liquid Glass'),
        children: [
          _Row(
            title: tr('Liquid Glass'),
            subtitle: on ? tr('Move a slider and all the glass in the app follows') : tr('Turn it on to choose how it looks and moves'),
            trailing: _Toggle(Liquid.choice),
          ),
        ],
      );
      if (!on) return toggle;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [toggle, const _GlassBench(child: _GlassDials())],
      );
    },
  );
}

class _GlassDials extends StatelessWidget {
  const _GlassDials();

  static const _colours = ['', 'accent', '5AC8FA', '4C7DFF', 'A97BFF', 'FF6FA8', 'FF9F45', '5BD68A'];
  static const _names = ['None', 'Your accent', 'Sky', 'Blue', 'Violet', 'Pink', 'Orange', 'Green'];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: LiquidLens.changes,
    builder: (context, _) {
      final painted = LiquidLens.painted;
      final look = _glassLooks.where(_glassIs).firstOrNull?.name ?? 'Yours'; // (names: shown through tr)
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Section(
            title: tr('Start from'),
            children: [
              _Row(
                title: tr('Look'),
                subtitle: look == 'Yours' ? tr('Your own mix. Picking one of these replaces it') : tr('Pick one, then change anything below'),
                below: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: _Choice<String>(
                    value: look,
                    options: [for (final l in _glassLooks) l.name],
                    label: (l) => tr(l),
                    onChanged: (l) => _setGlass(_glassLooks.firstWhere((x) => x.name == l)),
                  ),
                ),
              ),
            ],
          ),
          _Section(
            title: tr('Glass'),
            subtitle: painted ? tr('This device is drawing painted glass, so blur and bending do not show. Choose a quality under Performance to turn them on.') : null,
            children: [
              _Dial(AppSettings.glassBlur, tr('Blur'), tr('How soft the page looks through the bars'), max: 300),
              _Dial(AppSettings.glassPanelBlur, tr('Blur in menus and pop-ups'), tr('Lower is clearer, but what is behind gets in the way of the words'), max: 300),
              _Dial(AppSettings.glassBend, tr('Bending'), tr('How far the edge pulls in what is behind it'), max: 250),
              _Dial(AppSettings.glassEdge, tr('Edge thickness'), tr('How much of the glass is curved'), min: 20, max: 300),
              _Dial(AppSettings.glassSplit, tr('Colour split'), tr('The thin rainbow where the edge bends'), max: 400),
              _Dial(AppSettings.glassZoom, tr('Magnify'), tr('How much larger things look through it'), max: 600),
            ],
          ),
          _Section(
            title: tr('Light'),
            children: [
              _Dial(AppSettings.glassLight, tr('Edge light'), tr('How bright the light on the edge is'), max: 250),
              _Dial(AppSettings.glassSecond, tr('Second light'), tr('The one across from the first. 0 leaves one'), max: 200),
              _Dial(AppSettings.glassRound, tr('Light all the way round'), tr('The faint line between the two lights'), max: 500),
              _Dial(AppSettings.glassBleed, tr('How far it bleeds'), tr('From a hairline to a glow reaching into the glass'), max: 600),
              _Dial(AppSettings.glassReact, tr('Answers to what is around it'), tr('The edge brightens beside something bright, dims in the dark and takes a little of the colour'), max: 200),
              _Dial(AppSettings.glassAngle, tr('Where the light comes from'), tr('From the top, clockwise'), max: 350, unit: '°'),
            ],
          ),
          _Section(
            title: tr('Open tab'),
            subtitle: tr("The tab you are on in a phone's navbar."),
            children: [
              _Dial(AppSettings.glassTabSize, tr('Size'), tr('How much of the bar it fills'), min: 50, max: 150),
              _Dial(AppSettings.glassTabRound, tr('Roundness'), tr('100 is fully round'), max: 100),
              _Dial(AppSettings.glassTabDark, tr('Darkness'), tr('How much it stands out from the bar'), max: 190),
              _Dial(AppSettings.glassTabBlur, tr('Blur'), tr('On top of the bar\'s own'), max: 300),
            ],
          ),
          _Section(
            title: tr('Top of the page'),
            children: [
              _Dial(AppSettings.glassTop, tr('Blur under the status bar'), tr('Pages melt away as they scroll up behind the clock. 0 turns it off'), max: 250),
            ],
          ),
          _Section(
            title: tr('Colour'),
            children: [
              _Dial(AppSettings.glassTint, tr('Tint'), tr('How much it evens out what is behind, so words can be read. 0 is bare glass'), max: 180),
              _Dial(AppSettings.glassBright, tr('Brightness'), tr('The glass itself, darker or lighter'), min: 50, max: 160),
              _Dial(AppSettings.glassRich, tr('Richness'), tr('How strong the colours behind it look'), max: 200),
              _Row(
                title: tr('Colour in the glass'),
                subtitle: tr(_names[math.max(0, _colours.indexOf(AppSettings.glassColour.value))]),
                below: Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [for (final (i, c) in _colours.indexed) _Swatch(c, tr(_names[i]))],
                ),
              ),
              if (AppSettings.glassColour.value.isNotEmpty) _Dial(AppSettings.glassColourAmount, tr('How much colour'), tr('From a hint to stained glass'), max: 100),
              _Dial(AppSettings.glassVideo, tr('Glass over a video'), tr("The player's menus. Lower lets more of the picture through"), min: 30, max: 115),
            ],
          ),
          _Section(
            title: tr('Movement'),
            subtitle: Liquid.still(context) ? tr('This device asks for less motion, so nothing springs.') : null,
            children: [
              _Dial(AppSettings.glassSpeed, tr('Speed'), tr('Menus, pop-ups, notifications and the drop in the navbar'), min: 50, max: 200),
              _Dial(AppSettings.glassBounce, tr('Bounce'), tr('0 stops dead, 200 wobbles'), max: 200),
            ],
          ),
          _Section(
            title: tr('Performance'),
            subtitle: tr('For this device only. Everything above follows your account.'),
            children: [
              _Row(
                title: tr('Quality'),
                subtitle: switch (Liquid.quality.value) {
                  'painted' => tr('Painted: no blur or bending. The lightest there is'),
                  'standard' => tr('Standard: live glass, even on a device VyseTV would have painted it on'),
                  'high' => tr('High: smoother blur and edges, for a strong device'),
                  'ultra' => tr('Ultra: the finest it can be drawn. Pick a lighter one if this device stutters'),
                  _ => tr('Automatic: live glass, or painted where the device is not up to it'),
                },
                below: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: _Segmented<String>(
                    setting: Liquid.quality,
                    options: const ['auto', 'painted', 'standard', 'high', 'ultra'],
                    label: (q) => switch (q) {
                      'painted' => tr('Painted'),
                      'standard' => tr('Standard'),
                      'high' => tr('High'),
                      'ultra' => tr('Ultra'),
                      _ => tr('Automatic'),
                    },
                  ),
                ),
              ),
              // (a computer is not watched)
              if (Liquid.modest)
                _Row(
                  title: tr('Never switch to painted glass'),
                  subtitle: tr('VyseTV drops to painted glass when the screen keeps stuttering. On, it keeps going whatever happens'),
                  trailing: _Toggle(AppSettings.glassKeep),
                ),
            ],
          ),
        ],
      );
    },
  );
}

/// One slider, what it is at, and a way back when it was moved.
class _Dial extends StatelessWidget {
  const _Dial(this.setting, this.title, this.blurb, {this.min = 0, required this.max, this.unit = '%'});
  final Setting<int> setting;
  final String title, blurb, unit;
  final int min, max;

  static const _step = 5;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: setting,
    builder: (context, v, _) => _Row(
      title: title,
      subtitle: blurb,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (v != setting.fallback)
            Pressable(
              onTap: () => setting.set(setting.fallback),
              tooltip: tr('Put {title} back', {'title': title}),
              focusRadius: 16,
              builder: (context, hovered, _) => Padding(
                padding: const EdgeInsets.all(7),
                child: Icon(Icons.replay_rounded, size: 18, color: hovered ? VyseColors.text : VyseColors.textDim),
              ),
            ),
          SizedBox(
            width: 48,
            child: ownText(
              '$v$unit',
              textAlign: TextAlign.end,
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: VyseColors.textSoft, fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ),
        ],
      ),
      below: Semantics(
        label: title,
        child: SliderTheme(
         data: SliderTheme.of(context).copyWith(tickMarkShape: SliderTickMarkShape.noTickMark),
         child: DpadSlider(
          value: v.toDouble(),
          min: min.toDouble(),
          max: max.toDouble(),
          step: _step.toDouble(),
          onChanged: (v) => setting.set(v.round()),
          child: VyseSlider(
          value: v.clamp(min, max).toDouble(),
          min: min.toDouble(),
          max: max.toDouble(),
          divisions: (max - min) ~/ _step,
          semanticFormatterCallback: (v) => '${v.round()}$unit',
          // (saved once it is let go, not at every step on the way)
          onChanged: (v) => setting.value = v.round(),
          onChangeEnd: (v) => setting.set(v.round()),
          ),
         ),
        ),
      ),
    ),
  );
}

class _Swatch extends StatelessWidget {
  _Swatch(this.colour, this.name, {Setting<String>? setting}) : setting = setting ?? AppSettings.glassColour;
  final String colour, name;
  final Setting<String> setting;

  @override
  Widget build(BuildContext context) {
    final on = setting.value == colour;
    final fill = switch (colour) { '' => null, 'accent' => VyseColors.accent, _ => Color(0xFF000000 | int.parse(colour, radix: 16)) };
    return Pressable(
      onTap: () => setting.set(colour),
      tooltip: name,
      focusRadius: 20,
      builder: (context, hovered, _) => Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(shape: BoxShape.circle, color: fill ?? VyseColors.ink.withValues(alpha: hovered ? .16 : .08)),
        child: on || fill == null
            ? Icon(on ? Icons.check_rounded : Icons.block_rounded, size: 19, color: fill == null ? VyseColors.text : (fill.computeLuminance() > .45 ? Colors.black : Colors.white))
            : null,
      ),
    );
  }
}

/// [child], with a piece of glass over moving pictures above it that stays at the top of the page
/// while [child] is scrolled: every slider is seen working.
class _GlassBench extends StatefulWidget {
  const _GlassBench({required this.child});
  final Widget child;

  @override
  State<_GlassBench> createState() => _GlassBenchState();
}

class _GlassBenchState extends State<_GlassBench> with SingleTickerProviderStateMixin {
  late final _drift = AnimationController(vsync: this, duration: const Duration(seconds: 16));
  final _down = ValueNotifier<double>(0);
  final _whole = GlobalKey(), _menu = GlobalKey();
  ScrollPosition? _scroll;
  int _at = 0;

  static const _gap = 24.0, _above = 8.0;
  double _tall = 200;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final now = Scrollable.maybeOf(context)?.position;
    if (now != _scroll) {
      _scroll?.removeListener(_place);
      _scroll = now?..addListener(_place);
    }
    Liquid.still(context) ? _drift.stop() : _drift.repeat(reverse: true);
  }

  @override
  void dispose() {
    _scroll?.removeListener(_place);
    _drift.dispose();
    _down.dispose();
    super.dispose();
  }

  void _place() {
    final box = _whole.currentContext?.findRenderObject(), at = _scroll;
    if (!mounted || at == null || !at.hasPixels || box is! RenderBox || !box.hasSize) return;
    // (a low window has no room for it and the sliders both)
    if (!at.hasViewportDimension || at.viewportDimension < _tall * 2.2) {
      _down.value = 0;
      return;
    }
    final view = RenderAbstractViewport.of(box);
    final top = view.getOffsetToReveal(box, 0).offset;
    // (clear of a phone's notch, where the page runs up under it)
    final notch = math.max(0.0, MediaQuery.viewPaddingOf(context).top - (view as RenderBox).localToGlobal(Offset.zero).dy);
    _down.value = (at.pixels - top + notch + _above).clamp(0.0, math.max(0.0, box.size.height - _tall));
  }

  @override
  Widget build(BuildContext context) {
    _tall = Layout.isPhone(context) ? 176 : 220;
    WidgetsBinding.instance.addPostFrameCallback((_) => _place());
    return Stack(
      key: _whole,
      children: [
        Padding(padding: EdgeInsets.only(top: _tall + _gap), child: widget.child),
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: _tall,
          child: ValueListenableBuilder(
            valueListenable: _down,
            builder: (context, down, child) => Transform.translate(
              offset: Offset(0, down),
              // (what scrolls away goes under it, not past it)
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  if (down > 0) Positioned(left: -2, right: -2, top: -80, bottom: Look.panel, child: ColoredBox(color: Theme.of(context).scaffoldBackgroundColor)),
                  // (held at the top it is only to look at for the arrow keys: Up would land on it
                  // and pass over every setting that has gone under it)
                  Positioned.fill(child: ExcludeFocus(excluding: down > 0, child: child!)),
                ],
              ),
            ),
            child: _bench(context),
          ),
        ),
      ],
    );
  }

  Widget _bench(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(Look.panel),
    child: Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(child: CustomPaint(painter: _BenchPictures(_drift, VyseColors.light))),
        Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LiquidPane(
                radius: 32,
                tint: .06,
                light: .55,
                loose: true,
                padding: const EdgeInsets.symmetric(horizontal: 9),
                child: LiquidTrack(
                  selected: _at,
                  inset: const EdgeInsets.symmetric(horizontal: -5, vertical: 4),
                  onPick: (id) => setState(() => _at = id! as int),
                  lit: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [for (final (icon, name) in _tabs) _face(icon, tr(name), true)],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (i, (icon, name)) in _tabs.indexed)
                        LiquidSpot(
                          id: i,
                          child: Pressable(
                            onTap: () => setState(() => _at = i),
                            focusRadius: 27,
                            builder: (context, _, _) => ValueListenableBuilder(
                              valueListenable: LiquidTrack.moving(context) ?? _never,
                              builder: (context, on, _) => _face(icon, name, i == _at && !on),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _try(_menu, tr('Try a menu'), () {
                    final box = _menu.currentContext!.findRenderObject()! as RenderBox;
                    final from = box.localToGlobal(Offset.zero) & box.size;
                    showVyseMenu<int>(
                      context: context,
                      position: RelativeRect.fromLTRB(from.left, from.bottom + 8, from.left, 0),
                      items: [
                        for (final (i, t) in [tr('Play'), tr('Add to My List'), tr('Mark as watched'), tr('Share')].indexed) PopupMenuItem(value: i, height: 42, child: ownText(t)),
                      ],
                    );
                  }),
                  const SizedBox(width: 10),
                  _try(null, tr('Try a notification'), () => showToast(context, Text(tr('This is how a notification looks')))),
                ],
              ),
            ],
          ),
        ),
      ],
    ),
  );

  static final _never = ValueNotifier(false);
  static const _tabs = [(Icons.home_rounded, 'Home'), (Icons.explore_rounded, 'Discover'), (Icons.search_rounded, 'Search'), (Icons.movie_rounded, 'Movies')];

  Widget _face(IconData icon, String name, bool lit) {
    final color = lit ? VyseColors.accent : VyseColors.text;
    return SizedBox(
      width: 70,
      height: 62,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 24, color: color),
          const SizedBox(height: 2),
          ownText(name, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: color)),
        ],
      ),
    );
  }

  Widget _try(Key? key, String label, VoidCallback onTap) => Pressable(
    key: key,
    onTap: onTap,
    focusRadius: 18,
    builder: (context, hovered, _) => LiquidPane(
      radius: 18,
      tint: .3,
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
      child: ownText(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: hovered ? VyseColors.text : VyseColors.textSoft)),
    ),
  );
}

/// Posters and words going slowly by: something with edges, colours and letters to look through.
class _BenchPictures extends CustomPainter {
  _BenchPictures(this.t, this.day) : super(repaint: t);
  final Animation<double> t;
  final bool day;

  static const _hues = [
    (Color(0xFF1C7C8C), Color(0xFF0B2B33), Color(0xFFA9F0DC)),
    (Color(0xFFC96A1E), Color(0xFF3A1606), Color(0xFFFFE3A3)),
    (Color(0xFF6A4BC4), Color(0xFF1D1242), Color(0xFFFFC2DE)),
    (Color(0xFF4F8A4B), Color(0xFF122812), Color(0xFFF4F0B0)),
    (Color(0xFFB33A5B), Color(0xFF33091A), Color(0xFFFFD0B8)),
    (Color(0xFF3C6FB0), Color(0xFF0C1C36), Color(0xFFE6F2FF)),
  ];
  static const _words = ['Blue Hour', 'Harbour', 'Paper Moons', 'Low Tide', 'Ember Road', 'Winterline'];

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = day ? const Color(0xFFE9EBEF) : const Color(0xFF08090B));
    const w = 132.0, gap = 14.0;
    final h = size.height - 36, shift = -Curves.easeInOutSine.transform(t.value) * (w + gap) * 3;
    for (var i = 0; i * (w + gap) + shift < size.width; i++) {
      final box = Rect.fromLTWH(12 + i * (w + gap) + shift, 18, w, h);
      if (box.right < 0) continue;
      final (top, low, moon) = _hues[i % _hues.length];
      canvas.save();
      canvas.clipRRect(RRect.fromRectAndRadius(box, const Radius.circular(16)));
      canvas.drawRect(
        box,
        Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [top, low]).createShader(box),
      );
      canvas.drawCircle(box.topLeft + Offset(w * (.3 + .4 * (i % 2)), h * .34), 17, Paint()..color = moon);
      final hill = Path()
        ..moveTo(box.left, box.bottom)
        ..lineTo(box.left, box.top + h * .66)
        ..quadraticBezierTo(box.left + w * .35, box.top + h * .42, box.left + w * .62, box.top + h * .64)
        ..quadraticBezierTo(box.left + w * .82, box.top + h * .76, box.right, box.top + h * .58)
        ..lineTo(box.right, box.bottom)
        ..close();
      canvas.drawPath(hill, Paint()..color = low.withValues(alpha: .85));
      final word = TextPainter(
        text: TextSpan(text: _words[i % _words.length], style: const TextStyle(fontFamily: 'Inter', fontSize: 15, fontWeight: FontWeight.w700, color: Colors.white)),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: w - 20);
      word.paint(canvas, Offset(box.left + 12, box.bottom - 30));
      word.dispose();
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_BenchPictures oldDelegate) => oldDelegate.day != day;
}
