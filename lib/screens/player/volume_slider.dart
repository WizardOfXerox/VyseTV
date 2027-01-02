import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../mpv/mpv.dart' show Player;
import '../../widgets/liquid.dart';
import '../../core/liquid.dart';

/// The video players' volume, with its boost: 100% is the sound as it is, and where mpv plays it
/// goes on to 130% (mpv's `volume-max`), louder than the film's own sound. The slider marks 100%,
/// and the part above it is drawn in the accent.

/// The sound as it is.
const double fullVolume = 100;

/// The top of [player]'s volume: its [Player.maxVolume] (130 on mpv, 100 on an engine that
/// can't go louder), and 100 on a TV, whose remote sets the volume ([playersHaveVolume]).
double volumeTopOf(Player player) => playersHaveVolume ? player.maxVolume : fullVolume;

/// Whether [volume] is a boost: above 100%, as the number reads.
bool volumeBoosted(double volume) => volume.round() > fullVolume;

/// A slider or a swipe let go close to 100% rests on it, so the sound as it is stays easy to
/// find again. Only where the volume goes above 100 ([top]).
double snapToFullVolume(double volume, double top) {
  if (top <= fullVolume) return volume;
  return (volume - fullVolume).abs() < 3 ? fullVolume : volume;
}

/// Computes the next volume from a desktop mouse-wheel event (negative [scrollDeltaY] raises
/// volume, positive lowers it), clamped to `0..maxVolume` and snapped cleanly near 100%.
double wheelVolumeNext(double current, double scrollDeltaY, double maxVolume, {double step = 5}) {
  if (scrollDeltaY == 0) return current;
  final delta = scrollDeltaY < 0 ? step : -step;
  final raw = (current + delta).clamp(0.0, maxVolume);
  return snapToFullVolume(raw, maxVolume);
}

/// The volume slider of a video player: 0 to [max], marked at 100% when [max] is above it, the
/// boost drawn in the accent. Takes its look (track height, colours, thumb) from the
/// [SliderTheme] around it, as the plain [Slider] it stands in for did.
class VolumeSlider extends StatelessWidget {
  const VolumeSlider({super.key, required this.volume, required this.max, required this.onChanged});
  final double volume;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = SliderTheme.of(context);
    final boost = max > fullVolume;
    return SliderTheme(
      data: theme.copyWith(
        trackShape: VolumeTrackShape(mark: boost ? fullVolume / max : null),
        thumbShape: Liquid.on ? const LiquidThumb() : null,
        thumbColor: boost && volumeBoosted(volume) ? VyseColors.accent : theme.thumbColor,
      ),
      child: Slider(
        value: volume.clamp(0.0, max),
        max: max,
        semanticFormatterCallback: (v) => tr('Volume {v}%', {'v': v.round()}),
        onChanged: (v) => onChanged(snapToFullVolume(v, max)),
      ),
    );
  }
}

/// The slider's track, with the boost: a mark across it at 100% ([mark], how far along the track
/// 100% sits), and the active part past it in the accent.
class VolumeTrackShape extends RoundedRectSliderTrackShape {
  const VolumeTrackShape({this.mark, this.boost});

  /// Where 100% sits along the track (0 to 1); null with nothing above 100 to mark.
  final double? mark;
  /// The boost's colour: the accent unless given.
  final Color? boost;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    super.paint(
      context,
      offset,
      parentBox: parentBox,
      sliderTheme: sliderTheme,
      enableAnimation: enableAnimation,
      textDirection: textDirection,
      thumbCenter: thumbCenter,
      secondaryOffset: secondaryOffset,
      isDiscrete: isDiscrete,
      isEnabled: isEnabled,
      additionalActiveTrackHeight: additionalActiveTrackHeight,
    );
    final mark = this.mark;
    final height = sliderTheme.trackHeight ?? 0;
    if (mark == null || height <= 0) return;
    final track = getPreferredRect(parentBox: parentBox, offset: offset, sliderTheme: sliderTheme, isEnabled: isEnabled, isDiscrete: isDiscrete);
    final ltr = textDirection == TextDirection.ltr;
    final x = ltr ? track.left + track.width * mark : track.right - track.width * mark;
    final past = ltr ? thumbCenter.dx > x : thumbCenter.dx < x;
    final canvas = context.canvas;
    if (past) {
      // the boost: the active track from 100% to the thumb
      final top = track.top - additionalActiveTrackHeight / 2;
      final bottom = track.bottom + additionalActiveTrackHeight / 2;
      canvas.drawRRect(
        RRect.fromLTRBR(math.min(x, thumbCenter.dx), top, math.max(x, thumbCenter.dx), bottom, Radius.circular((bottom - top) / 2)),
        Paint()..color = boost ?? VyseColors.accent,
      );
    }
    // 100%: a short upright line through the track (under the thumb when it rests there)
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(x, track.center.dy), width: 2, height: height + 8), const Radius.circular(1)),
      Paint()..color = Colors.white.withValues(alpha: past ? 1 : .8),
    );
  }
}

/// A level as a thin bar (the swipe's volume and brightness): white up to [value] (0 to 1), and
/// with a [mark] (where 100% sits, 0 to 1) a line there and the part past it in the accent.
class LevelBar extends StatelessWidget {
  const LevelBar({super.key, required this.value, this.mark});
  final double value;
  final double? mark;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 12,
    width: double.infinity,
    child: CustomPaint(painter: _LevelBarPainter(value.clamp(0.0, 1.0), mark)),
  );
}

class _LevelBarPainter extends CustomPainter {
  const _LevelBarPainter(this.value, this.mark);
  final double value;
  final double? mark;

  static const _height = 4.0;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    final bar = Rect.fromLTWH(0, cy - _height / 2, size.width, _height);
    const radius = Radius.circular(_height / 2);
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(bar, radius));
    canvas.drawRect(bar, Paint()..color = Colors.white.withValues(alpha: .22));
    final end = size.width * value;
    final mark = this.mark;
    final at = mark == null ? null : size.width * mark;
    canvas.drawRect(Rect.fromLTRB(0, bar.top, at == null ? end : math.min(end, at), bar.bottom), Paint()..color = Colors.white);
    if (at != null && end > at) canvas.drawRect(Rect.fromLTRB(at, bar.top, end, bar.bottom), Paint()..color = VyseColors.accent);
    canvas.restore();
    if (at != null) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(at, cy), width: 2, height: _height + 8), const Radius.circular(1)),
        Paint()..color = Colors.white.withValues(alpha: end > at ? 1 : .8),
      );
    }
  }

  @override
  bool shouldRepaint(_LevelBarPainter old) => old.value != value || old.mark != mark;
}
