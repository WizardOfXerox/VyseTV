import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart' show SemanticsBinding;

import '../data/app_settings.dart';
import 'platform/device_channel.dart';
import 'platform/device_performance.dart';
import 'platform/platform_detector.dart' show PlatformDetector;

/// Settings > Appearance > Interface > Show frame timing, on a TV: Flutter's own frame graphs
/// over every page, and under them one line of what the app runs with.
///
/// The top graph is the time each frame took to draw (the graphics side), the lower one the
/// time to build it (the app's side); each bar is a frame, and one that crosses the line took
/// longer than a frame has at 60 Hz. The line says which renderer draws the app (an Android TV),
/// how much of the picture cache is filled and how many pictures the pages built now hold, and
/// the size the app is drawn at. A tester's photo of it tells how a TV copes, where "it lags"
/// can't be measured. It never takes focus or a press.
class FrameTimingReadout extends StatelessWidget {
  const FrameTimingReadout({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!PlatformDetector.isTV()) return child;
    // (always the same Stack round the app, so switching it never builds the app again)
    return ValueListenableBuilder<bool>(
      valueListenable: AppSettings.frameTiming,
      builder: (context, on, app) => Stack(
        fit: StackFit.expand,
        alignment: AlignmentDirectional.topStart,
        children: [app!, if (on) const Positioned(top: 8, right: 8, width: 440, child: IgnorePointer(child: _Readout()))],
      ),
      child: child,
    );
  }
}

class _Readout extends StatefulWidget {
  const _Readout();

  @override
  State<_Readout> createState() => _ReadoutState();
}

class _ReadoutState extends State<_Readout> {
  Timer? _tick;
  String _line = '';

  @override
  void initState() {
    super.initState();
    _line = frameTimingLine();
    // (again each second, and drawn only when it says something new: a page at rest stays at
    // rest with the readout up)
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      final line = frameTimingLine();
      if (mounted && line != _line) setState(() => _line = line);
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      PerformanceOverlay.allEnabled(),
      DecoratedBox(
        decoration: const BoxDecoration(color: Color(0xCC000000)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          child: Text(
            _line,
            // (the app's own letters: this sits above the pages, where no page's text style reaches)
            style: (Theme.of(context).textTheme.bodySmall ?? const TextStyle()).copyWith(
              color: const Color(0xFFFFFFFF),
              fontSize: 11,
              height: 1.3,
              decoration: TextDecoration.none,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    ],
  );
}

/// The readout's line: renderer · pictures · screen.
@visibleForTesting
String frameTimingLine() {
  final parts = <String>[];
  final renderer = DevicePerformance.renderer, automatic = DevicePerformance.rendererAutomatic;
  if (renderer != null) parts.add(automatic == null || automatic == renderer ? renderer : '$renderer (picked; automatic: $automatic)');
  final cache = PaintingBinding.instance.imageCache;
  String mb(int bytes) => (bytes / (1 << 20)).toStringAsFixed(bytes < 10 << 20 ? 1 : 0);
  parts.add('pictures ${mb(cache.currentSizeBytes)} of ${mb(cache.maximumSizeBytes)} MB cached, ${cache.liveImageCount} in use');
  final view = WidgetsBinding.instance.platformDispatcher.implicitView;
  if (view != null) {
    final px = view.physicalSize, dpr = view.devicePixelRatio;
    parts.add('${px.width.round()}x${px.height.round()} px, ${(px.width / dpr).round()}x${(px.height / dpr).round()} @ ${dpr.toStringAsFixed(dpr == dpr.roundToDouble() ? 0 : 2)}x');
  }
  // (an accessibility service makes every frame update the screen reader's tree as well)
  if (SemanticsBinding.instance.semanticsEnabled) parts.add('accessibility on');
  return parts.join('  ·  ');
}

/// An Android TV: tells the activity this start drew its first frames, so a renderer picked in
/// Settings stays picked (RendererChoice in FlutterRendererPolicy.kt drops one that never got
/// this far twice). Called once, as the app starts.
void confirmRendererOnceDrawn() {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android || !PlatformDetector.isTV()) return;
  late final TimingsCallback once;
  once = (_) {
    SchedulerBinding.instance.removeTimingsCallback(once);
    deviceChannel.invokeMethod<void>('rendererStarted').ignore();
  };
  SchedulerBinding.instance.addTimingsCallback(once);
}
