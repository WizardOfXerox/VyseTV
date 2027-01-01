import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/lang.dart';
import '../../data/catalog/tmdb.dart' show Media, Tmdb;
import '../../widgets/section_chrome.dart' show NetImage;

/// Fullscreen Ken Burns backdrop slideshow screensaver inspired by NuvioTV's
/// `AmbientModeHost.kt` and `AmbientSlideshow.kt`.
class AmbientScreensaverPage extends StatefulWidget {
  const AmbientScreensaverPage({super.key});

  @override
  State<AmbientScreensaverPage> createState() => _AmbientScreensaverPageState();
}

class _AmbientScreensaverPageState extends State<AmbientScreensaverPage> with SingleTickerProviderStateMixin {
  List<Media> _slides = const [];
  int _idx = 0;
  Timer? _advance;
  Timer? _clock;
  DateTime _now = DateTime.now();
  late final AnimationController _zoom = AnimationController(vsync: this, duration: const Duration(seconds: 12))..forward();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _clock = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _advance?.cancel();
    _clock?.cancel();
    _zoom.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final res = await Tmdb.get('/trending/all/day');
      final raw = (res['results'] as List?)?.whereType<Map>() ?? const [];
      final items = <Media>[];
      for (final j in raw) {
        final type = '${j['media_type'] ?? ''}';
        if (type != 'movie' && type != 'tv') continue;
        final m = Media.fromJson(Map<String, dynamic>.from(j), tv: type == 'tv');
        if (m.backdropPath != null && m.backdropPath!.isNotEmpty) items.add(m);
      }
      if (!mounted || items.isEmpty) return;
      setState(() => _slides = items);
      _advance = Timer.periodic(const Duration(seconds: 12), (_) {
        if (!mounted || _slides.isEmpty) return;
        setState(() => _idx = (_idx + 1) % _slides.length);
        _zoom.forward(from: 0);
      });
    } catch (_) {}
  }

  String _fmtClock(DateTime d) {
    final h = d.hour.toString().padLeft(2, '0');
    final m = d.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  @override
  Widget build(BuildContext context) {
    final cur = _slides.isEmpty ? null : _slides[_idx];
    final backdrop = cur?.backdrop('original') ?? cur?.backdrop('w1280');

    return Focus(
      autofocus: true,
      onKeyEvent: (_, e) {
        if (e is KeyDownEvent) {
          Navigator.of(context).maybePop();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: () => Navigator.of(context).maybePop(),
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            fit: StackFit.expand,
            children: [
              if (backdrop != null)
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 1200),
                  child: ScaleTransition(
                    key: ValueKey(cur!.key),
                    scale: Tween<double>(begin: 1.0, end: 1.08).animate(CurvedAnimation(parent: _zoom, curve: Curves.linear)),
                    child: SizedBox.expand(child: NetImage(url: backdrop, fit: BoxFit.cover)),
                  ),
                ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [Color(0xD9000000), Color(0x26000000), Color(0x66000000)],
                    stops: [0.0, 0.5, 1.0],
                  ),
                ),
              ),
              Positioned(
                top: 32,
                right: 40,
                child: Text(
                  _fmtClock(_now),
                  style: const TextStyle(
                    fontSize: 44,
                    fontWeight: FontWeight.w300,
                    color: Colors.white,
                    letterSpacing: 1.5,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              Positioned(
                left: 44,
                right: 44,
                bottom: 44,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (cur != null) ...[
                      Text(
                        cur.title,
                        style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w800, color: Colors.white),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        [
                          if (cur.year != null && cur.year!.isNotEmpty) cur.year!,
                          if (cur.rating > 0) '★ ${cur.rating.toStringAsFixed(1)}',
                          cur.isTv ? tr('Series') : tr('Film'),
                        ].join('  ·  '),
                        style: TextStyle(fontSize: 15, color: Colors.white.withValues(alpha: .78)),
                      ),
                      const SizedBox(height: 14),
                    ],
                    Text(
                      tr('Tap or press any key to return'),
                      style: TextStyle(fontSize: 12.5, color: Colors.white.withValues(alpha: .52)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
