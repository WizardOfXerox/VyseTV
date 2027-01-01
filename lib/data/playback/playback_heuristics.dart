/// Pure playback recovery & safety heuristics ported from NuvioTV and NuvioDesktop.
library;

/// Detects 10-bit H.264 (Hi10P) streams (common in older anime fansubs), which break
/// hardware video decoders on many Android/Windows GPUs and should prefer software decode.
/// Ported from NuvioTV's `MpvHi10pFallback.kt`.
bool indicatesH264Hi10p(Iterable<String?> hints) {
  for (final raw in hints) {
    if (raw == null || raw.isEmpty) continue;
    final v = raw.toLowerCase();
    final tenBit = v.contains('10bit') || v.contains('10-bit') || v.contains('10 bit');
    final h264 = v.contains('x264') || v.contains('h264') || v.contains('h.264') || v.contains('avc');
    final hevc = v.contains('x265') || v.contains('h265') || v.contains('h.265') || v.contains('hevc');
    if (v.contains('hi10') || (tenBit && h264 && !hevc)) return true;
  }
  return false;
}

/// Providers that store only a completion percentage instead of exact stream timestamps.
/// Ported from NuvioTV's `PlayerPercentResume.kt`.
const Set<String> percentOnlyResumeProviders = {'mdblist', 'simkl', 'trakt_playback'};

/// True when a saved resume only carries a percentage against a provider runtime rather than
/// the actual stream's duration.
bool isPercentOnlyResume({
  required Duration exactPosition,
  required double progressPercent,
  required String providerId,
}) =>
    exactPosition <= Duration.zero &&
    progressPercent > 0 &&
    percentOnlyResumeProviders.contains(providerId.toLowerCase());

/// Scales a percent-only resume against the real [streamDuration] once known, clamped safely
/// away from the very end so switching to a shorter release never finishes immediately.
Duration safeResumeFromPercent(double progressPercent, Duration streamDuration) {
  if (streamDuration <= Duration.zero || progressPercent <= 0) return Duration.zero;
  final clampedPct = progressPercent.clamp(0.0, 95.0);
  final ms = (streamDuration.inMilliseconds * (clampedPct / 100.0)).round();
  final maxMs = streamDuration.inMilliseconds > 5000
      ? streamDuration.inMilliseconds - 5000
      : streamDuration.inMilliseconds;
  return Duration(milliseconds: ms.clamp(0, maxMs));
}

/// 3-step recovery ladder for audio output failures on the same stream.
/// Ported from NuvioTV's `PlayerAudioFallbackPolicy.kt`.
enum AudioFallbackStep { safeAudio, forcePcm, disableAudio }

AudioFallbackStep? nextAudioFallbackStep({
  required bool safeAudioActive,
  required bool pcmForced,
  required bool audioDisabled,
}) {
  if (!safeAudioActive) return AudioFallbackStep.safeAudio;
  if (!pcmForced) return AudioFallbackStep.forcePcm;
  if (!audioDisabled) return AudioFallbackStep.disableAudio;
  return null;
}

/// Filters resting-mouse micro-jitter (`< 3px`) so player controls auto-hide reliably while
/// deliberate slow mouse movement still wakes them. Ported from NuvioDesktop commit `9174807`.
bool isPointerTremble({
  required double lastX,
  required double lastY,
  required double nextX,
  required double nextY,
  double thresholdPx = 3.0,
}) {
  if (!lastX.isFinite || !lastY.isFinite) return false;
  return (nextX - lastX).abs() < thresholdPx && (nextY - lastY).abs() < thresholdPx;
}

/// FFmpeg/mpv audio filter chain for Night Mode (dialogue boost + dynamic range compression
/// + peak limiter so whispers are clear and explosions stay tame).
const String nightModeAudioFilter =
    'highpass=f=100,'
    'acompressor=threshold=-28dB:ratio=6:knee=6dB:attack=15:release=220:makeup=12dB:link=maximum,'
    'alimiter=limit=-2dB:attack=1:release=40:level=false';
