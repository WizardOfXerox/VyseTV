import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/playback/playback_heuristics.dart';

void main() {
  test('indicatesH264Hi10p detects 10-bit H.264 without false-matching HEVC', () {
    expect(indicatesH264Hi10p(['[Subs] Show - 01 [1080p Hi10P x264].mkv']), isTrue);
    expect(indicatesH264Hi10p(['Movie.2024.10bit.H.264.BluRay.mkv']), isTrue);
    expect(indicatesH264Hi10p(['Movie.2024.10bit.x265.HEVC.mkv']), isFalse);
    expect(indicatesH264Hi10p(['Movie.2024.8bit.x264.mkv']), isFalse);
    expect(indicatesH264Hi10p([null, '']), isFalse);
  });

  test('percent-only resume detects tracker rows and clamps safely', () {
    expect(
      isPercentOnlyResume(exactPosition: Duration.zero, progressPercent: 50, providerId: 'simkl'),
      isTrue,
    );
    expect(
      isPercentOnlyResume(exactPosition: const Duration(minutes: 10), progressPercent: 50, providerId: 'simkl'),
      isFalse,
    );
    expect(
      isPercentOnlyResume(exactPosition: Duration.zero, progressPercent: 50, providerId: 'local'),
      isFalse,
    );
    expect(safeResumeFromPercent(50, const Duration(seconds: 100)), const Duration(seconds: 50));
    expect(safeResumeFromPercent(99, const Duration(seconds: 100)), const Duration(seconds: 95));
  });

  test('nextAudioFallbackStep walks safeAudio -> forcePcm -> disableAudio -> null', () {
    expect(nextAudioFallbackStep(safeAudioActive: false, pcmForced: false, audioDisabled: false), AudioFallbackStep.safeAudio);
    expect(nextAudioFallbackStep(safeAudioActive: true, pcmForced: false, audioDisabled: false), AudioFallbackStep.forcePcm);
    expect(nextAudioFallbackStep(safeAudioActive: true, pcmForced: true, audioDisabled: false), AudioFallbackStep.disableAudio);
    expect(nextAudioFallbackStep(safeAudioActive: true, pcmForced: true, audioDisabled: true), isNull);
  });

  test('isPointerTremble filters tiny mouse jitter but allows deliberate movement', () {
    expect(isPointerTremble(lastX: 500, lastY: 300, nextX: 501, nextY: 300.5), isTrue);
    expect(isPointerTremble(lastX: 500, lastY: 300, nextX: 504, nextY: 300), isFalse);
    expect(isPointerTremble(lastX: double.nan, lastY: 300, nextX: 500, nextY: 300), isFalse);
  });
}
