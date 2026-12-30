import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../core/lean.dart';
import '../core/theme.dart';
import '../data/app_settings.dart';
import '../data/net.dart' show learnedHotlinkHeaders;

/// The light behind a page: black, or the artwork the page is about, blurred, dimmed and a
/// little richer in colour.
///
/// It costs one stretched picture. The artwork is decoded 64 pixels wide, then blurred, dimmed
/// and melted into the page's colour once, into a picture of [_w] by [_h] that is kept
/// ([AmbientBake]). No blur, gradient or see-through layer is left for a frame to pay for, so a
/// TV can have it too; there it changes at once instead of fading over.
///
/// The page says what it is about with [Ambient.show]. A card under the pointer may lend the
/// page its light for as long as it is there, with [Ambient.lend].
class Ambient extends StatefulWidget {
  const Ambient({super.key, required this.child, this.art, this.dark = false});
  final Widget child;

  /// The artwork to begin with.
  final String? art;

  /// On black whatever the app's mode (the pages around the player).
  final bool dark;

  Color get _base => dark ? const Color(0xFF000000) : VyseColors.bg;

  /// The page around [context] is about [url] from now on (null: plain black).
  static void show(BuildContext context, String? url) => _of(context)?._show(url);

  /// [url] lights the page while something is pointed at; null gives the page its own light back.
  /// Both wait a moment, so passing over a row of cards does not flicker.
  static void lend(BuildContext context, String? url) => _of(context)?._lend(url);

  /// What a page fills itself with: nothing inside an [Ambient], whose light is behind it; the
  /// page's colour anywhere else (over the whole window, over a video).
  static Color base(BuildContext context) => _of(context) == null ? VyseColors.bg : const Color(0x00000000);

  static _AmbientState? _of(BuildContext context) => context.getInheritedWidgetOfExactType<_Scope>()?.state;

  @override
  State<Ambient> createState() => _AmbientState();
}

class _Scope extends InheritedWidget {
  const _Scope({required this.state, required super.child});
  final _AmbientState state;

  @override
  bool updateShouldNotify(_Scope old) => false;
}

/// How the light looks (Settings > Appearance > Ambient light).
class AmbientLook {
  const AmbientLook({this.power = 1, this.reach = 1, this.rich = 1, this.soft = 1, this.colour, this.second, this.amount = 0});

  /// How bright it is, how far down it comes, how rich and how soft: 1 as VyseTV draws it.
  final double power, reach, rich, soft;

  /// A colour in it, another in the far corner, and how much of them there is over the artwork's
  /// (1: nothing else).
  final Color? colour, second;
  final double amount;

  static AmbientLook get now {
    final colour = lightColour(AppSettings.ambientColour.value);
    return AmbientLook(
      power: AppSettings.ambientPower.value / 100,
      reach: AppSettings.ambientReach.value / 100,
      rich: AppSettings.ambientRich.value / 100,
      soft: AppSettings.ambientSoft.value / 100,
      colour: colour,
      second: colour == null ? null : lightColour(AppSettings.ambientColour2.value),
      amount: colour == null ? 0 : AppSettings.ambientColourAmount.value / 100,
    );
  }

  static final Listenable changes = Listenable.merge([...AppSettings.ambientLook, AppSettings.pageBack, AppSettings.themeId]);

  /// The same for two looks that make the same picture.
  String get key => '$power/$reach/$rich/$soft/${colour?.toARGB32()}/${second?.toARGB32()}/$amount';
}

/// A colour as Settings keeps it: '' none, 'accent', or six hex digits.
Color? lightColour(String v) => switch (v) {
  '' => null,
  'accent' => VyseColors.accent,
  _ => Color(0xFF000000 | (int.tryParse(v, radix: 16) ?? 0)),
};

class _AmbientState extends State<Ambient> with TickerProviderStateMixin {
  late final _fade = AnimationController(vsync: this, duration: const Duration(milliseconds: 900), value: 1);
  // (still unless Settings has it move, and always on a TV and where less motion is asked for)
  late final _drift = AnimationController(vsync: this, duration: const Duration(seconds: 48));
  String? _own, _lent, _shown;
  String _look = '';
  ui.Image? _from, _to;
  Timer? _wait;

  @override
  void initState() {
    super.initState();
    _own = widget.art;
    if (_own != null || AppSettings.ambientColour.value.isNotEmpty) unawaited(_change());
    AmbientLook.changes.addListener(_picked);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _moves();
  }

  void _moves() {
    final on = AppSettings.ambientDrift.value > 0 && !Lean.on && !MediaQuery.disableAnimationsOf(context);
    if (on == _drift.isAnimating) return;
    on ? unawaited(_drift.repeat()) : _drift.stop();
  }

  @override
  void didUpdateWidget(Ambient old) {
    super.didUpdateWidget(old);
    if (widget.art != old.art) _show(widget.art);
  }

  void _show(String? url) {
    if (url == _own) return;
    _own = url;
    if (_lent == null) unawaited(_change());
  }

  void _lend(String? url) {
    // (a TV's focus moves for every press: the light stays the page's own there)
    if (Lean.on) return;
    _wait?.cancel();
    if (url == _lent) return;
    _wait = Timer(Duration(milliseconds: url == null ? 700 : 260), () {
      _lent = url;
      unawaited(_change());
    });
  }

  /// Another background, or another light, in Settings: once the app has its colours.
  void _picked() => WidgetsBinding.instance
    ..addPostFrameCallback((_) {
      if (!mounted) return;
      _moves();
      setState(() {}); // (how much it moves)
      unawaited(_change());
    })
    ..ensureVisualUpdate();

  Future<void> _change() async {
    // (a colour of your own is all there is behind a page; the player's surroundings keep theirs)
    final look = AmbientLook.now;
    var url = pageColour != null && !widget.dark ? null : _lent ?? _own;
    // (a light of your own colours needs no artwork: '' is none)
    if (look.colour != null && (pageColour == null || widget.dark) && (url == null || look.amount >= 1)) url = '';
    if (url == _shown && look.key == _look) return;
    // (while a slider is moved the light keeps up with it, with no fade)
    final adjusted = url == _shown;
    _shown = url;
    _look = look.key;
    // (one already made is there at once, in the page's first frame)
    final next = url == null ? null : AmbientBake.held(url, widget._base, look) ?? await AmbientBake.of(url, widget._base, look);
    if (!mounted || _shown != url || _look != look.key) return;
    if (url != null && next == null) return; // (couldn't be fetched: the light stays as it is)
    void put() {
      if (!mounted || _shown != url || _look != look.key) return;
      setState(() {
        _from = adjusted ? next : _to;
        _to = next;
      });
      if (Lean.on || adjusted) {
        _fade.value = 1;
      } else {
        unawaited(_fade.forward(from: 0));
      }
    }

    // A page says what it is about as it is built, when nothing may be built again: a light that is
    // already made would come right then, so it waits for the frame to be done.
    final busy = SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks;
    busy ? WidgetsBinding.instance.addPostFrameCallback((_) => put()) : put();
  }

  @override
  void dispose() {
    AmbientLook.changes.removeListener(_picked);
    _wait?.cancel();
    _drift.dispose();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _Scope(
    state: this,
    child: Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: CustomPaint(
            isComplex: true,
            painter: _AmbientPainter(from: _from, to: _to, fade: _fade, base: widget._base, drift: _drift, much: _drift.isAnimating ? AppSettings.ambientDrift.value / 100 : 0),
          ),
        ),
        widget.child,
      ],
    ),
  );
}

/// [child], on a page lit by [art] ([Ambient.show]).
class LitBy extends StatefulWidget {
  const LitBy({super.key, required this.art, required this.child, this.andBack = false});
  final String? art;

  /// The light goes with it, for one part of a page that stays.
  final bool andBack;
  final Widget child;

  @override
  State<LitBy> createState() => _LitByState();
}

class _LitByState extends State<LitBy> {
  _AmbientState? _page;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _page = Ambient._of(context);
    Ambient.show(context, widget.art);
  }

  @override
  void dispose() {
    final page = _page;
    if (widget.andBack && page != null && page.mounted) page._show(null);
    super.dispose();
  }

  @override
  void didUpdateWidget(LitBy old) {
    super.didUpdateWidget(old);
    if (old.art != widget.art) Ambient.show(context, widget.art);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _AmbientPainter extends CustomPainter {
  _AmbientPainter({required this.from, required this.to, required this.fade, required this.base, required this.drift, required this.much}) : super(repaint: Listenable.merge([fade, drift]));
  final ui.Image? from, to;
  final Animation<double> fade, drift;

  /// How far it moves, 0 (still) to 1.
  final double much;
  final Color base;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    final t = fade.value;
    // (a picture is opaque: with one fully in, nothing under it is drawn)
    if (to == null || t < 1) {
      if (from == null || to == null) canvas.drawRect(box, Paint()..color = base);
      if (t < 1 && from != null) _draw(canvas, box, from!, to == null ? 1 - t : 1);
    }
    if (to != null) _draw(canvas, box, to!, t);
  }

  /// The part of [image] on show: all of it, or a part that wanders slowly from side to side (and
  /// hardly up and down, where it is darker the lower it is).
  Rect _part(ui.Image image) {
    final w = image.width.toDouble(), h = image.height.toDouble();
    if (much <= 0) return Rect.fromLTWH(0, 0, w, h);
    final turn = drift.value * 2 * math.pi;
    final spareX = w * .42 * much, spareY = h * .07 * much;
    return Rect.fromLTWH(spareX * (.5 + .5 * math.sin(turn)), spareY * (.5 + .5 * math.sin(turn * 2)), w - spareX, h - spareY);
  }

  void _draw(Canvas canvas, Rect box, ui.Image image, double opacity) => canvas.drawImageRect(
    image,
    _part(image),
    box,
    Paint()
      ..filterQuality = FilterQuality.low
      ..color = Color.fromRGBO(0, 0, 0, opacity),
  );

  @override
  bool shouldRepaint(_AmbientPainter old) => old.from != from || old.to != to || old.base != base || old.much != much;
}

const _w = 128, _h = 96;

/// Makes and keeps the pictures [Ambient] paints: a few dozen, 48 KB each.
abstract final class AmbientBake {
  static final _kept = <(String, int, String), Future<ui.Image?>>{};
  static final _made = <(String, int, String), ui.Image>{};

  /// The picture of [url]'s light, when it is made already.
  static ui.Image? held(String url, Color base, [AmbientLook look = const AmbientLook()]) => _made[(url, base.toARGB32(), look.key)];

  /// [url] '': no artwork, [look]'s own colours alone.
  static Future<ui.Image?> of(String url, Color base, [AmbientLook look = const AmbientLook()]) {
    final key = (url, base.toARGB32(), look.key);
    final held = _kept.remove(key);
    final baked = held ?? _make(url, base, look);
    _kept[key] = baked;
    if (held == null) {
      baked.then((image) {
        image == null ? _kept.remove(key) : _made[key] = image; // (a failed one is asked for again next time)
      }).ignore();
    }
    // (dropped, not disposed: a page may still be painting it)
    while (_kept.length > 40) {
      final oldest = _kept.keys.first;
      _kept.remove(oldest);
      _made.remove(oldest);
    }
    return baked;
  }

  static Future<ui.Image?> _make(String url, Color base, AmbientLook look) async {
    final art = url.isEmpty ? null : await _fetch(url);
    if (art == null && (url.isNotEmpty || look.colour == null)) return null;
    try {
      final light = base.computeLuminance() > .5;
      final own = look.colour, far = look.second ?? own;
      var bright = art == null ? 0.0 : await _brightness(art);
      if (own != null) {
        final mine = (_seen(own) + _seen(far!)) / 2;
        bright = art == null ? mine : bright + (mine - bright) * look.amount;
      }
      final dim = light ? _dimmed(const [.74, .82, .94], look.power, look.reach) : dimFor(bright, power: look.power, reach: look.reach);
      final box = Rect.fromLTWH(0, 0, _w * 1.0, _h * 1.0);
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder, box)..drawRect(box, Paint()..color = base);
      if (art != null) {
        final scale = (_w / art.width) > (_h / art.height) ? _w / art.width : _h / art.height;
        canvas.drawImageRect(
          art,
          Rect.fromCenter(
            center: Offset(art.width / 2, art.height / 2),
            width: _w / scale,
            height: _h / scale,
          ),
          box,
          Paint()
            ..filterQuality = FilterQuality.medium
            ..imageFilter = ui.ImageFilter.blur(sigmaX: 13 * look.soft, sigmaY: 13 * look.soft, tileMode: TileMode.clamp)
            ..colorFilter = ColorFilter.matrix(_rich(1.7 * look.rich)),
        );
      }
      if (own != null) {
        final a = art == null ? 1.0 : look.amount;
        canvas.drawRect(
          box,
          Paint()..shader = ui.Gradient.linear(const Offset(_w * .12, 0), const Offset(_w * .88, _h * .7), [own.withValues(alpha: a), far!.withValues(alpha: a)]),
        );
      }
      canvas
        // dimmed, most at the foot, where rows of text and cards sit
        .drawRect(
          box,
          Paint()
            ..shader = ui.Gradient.linear(
              Offset.zero,
              Offset(0, _h * 1.0),
              [for (final a in dim) base.withValues(alpha: a)],
              const [0, .45, 1],
            ),
        );
      final picture = recorder.endRecording();
      try {
        return await picture.toImage(_w, _h);
      } finally {
        picture.dispose();
      }
    } catch (_) {
      return null;
    } finally {
      art?.dispose();
    }
  }

  static double _seen(Color c) => .2126 * c.r + .7152 * c.g + .0722 * c.b;

  /// How dark a picture as bright as [brightness] (0 to 1) is made: at the top of the page, in its
  /// middle and at its foot. A snowfield and a night scene both come out as a low light on black,
  /// never as a grey page: what is left of a picture at the top is at most [_most] bright, times
  /// the [power] picked in Settings. [reach]: how far down the page it comes.
  @visibleForTesting
  static List<double> dimFor(double brightness, {double power = 1, double reach = 1}) {
    final top = brightness <= 0 ? .54 : (1 - _most / brightness).clamp(.54, .88);
    return _dimmed([top, top + (1 - top) * .32, top + (1 - top) * .8], power, reach);
  }

  /// [dim] with [power] times the light left, and what the middle and the foot lose against the
  /// top less ([reach] over 1, none of it at 2) or more (all of it at 0).
  static List<double> _dimmed(List<double> dim, double power, double reach) {
    if (power == 1 && reach == 1) return dim;
    final top = ((1 - dim[0]) * power).clamp(0.0, 1.0);
    return [
      for (final d in dim)
        () {
          final part = (1 - d) / (1 - dim[0]);
          return 1 - top * (reach <= 1 ? (d == dim[0] ? 1 : part * reach) : part + (1 - part) * (reach - 1).clamp(0, 1));
        }(),
    ];
  }

  static const _most = .15;

  /// The picture's brightness as it is seen, 0 to 1.
  static Future<double> _brightness(ui.Image image) async {
    final data = await image.toByteData();
    if (data == null) return .4;
    var sum = 0.0, n = 0;
    for (var i = 0; i + 3 < data.lengthInBytes; i += 16) {
      sum += .2126 * data.getUint8(i) + .7152 * data.getUint8(i + 1) + .0722 * data.getUint8(i + 2);
      n++;
    }
    return n == 0 ? .4 : sum / n / 255;
  }

  /// A colour matrix that makes colours [s] times as rich.
  static List<double> _rich(double s) {
    const r = .2126, g = .7152, b = .0722;
    final i = 1 - s;
    return [
      r * i + s, g * i, b * i, 0, 0, //
      r * i, g * i + s, b * i, 0, 0, //
      r * i, g * i, b * i + s, 0, 0, //
      0, 0, 0, 1, 0,
    ];
  }

  static Future<ui.Image?> _fetch(String url) {
    final done = Completer<ui.Image?>();
    final stream = ResizeImage(
      CachedNetworkImageProvider(url, headers: learnedHotlinkHeaders(url)),
      width: 64,
    ).resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    void finish(ui.Image? image) {
      stream.removeListener(listener);
      if (!done.isCompleted) done.complete(image);
    }

    listener = ImageStreamListener(
      (info, _) {
        final copy = info.image.clone();
        info.dispose();
        finish(copy);
      },
      onError: (_, _) => finish(null),
    );
    stream.addListener(listener);
    return done.future;
  }
}
