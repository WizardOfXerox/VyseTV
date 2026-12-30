// The languages you understand, Live TV's clock, and the lights Settings can change.
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/live_tv/live_guide.dart';
import 'package:vyse_tv/data/playback/understood.dart';
import 'package:vyse_tv/data/subtitles/subtitles.dart';
import 'package:vyse_tv/mpv/extras/picture_effects.dart';
import 'package:vyse_tv/widgets/ambient.dart';

void main() {
  tearDown(() {
    AppSettings.understood.value = '';
    AppSettings.clock12.value = false;
    AppSettings.autoSubtitles.value = true;
  });

  test('what is heard is known by its name, its code or the way a file writes it', () {
    AppSettings.understood.value = 'English,Arabic,Portuguese (Brazil)';
    for (final yes in ['en', 'eng', 'English', 'ar', 'ara', 'pt', 'por', 'en-US']) {
      expect(Understood.knows(yes), isTrue, reason: yes);
    }
    for (final no in ['ja', 'jpn', 'Japanese', 'ru', 'rus', 'Hindi', 'ko', 'sw']) {
      expect(Understood.knows(no), isFalse, reason: no);
    }
    for (final nothing in [null, '', 'und', 'mul']) {
      expect(Understood.knows(nothing), isNull, reason: '$nothing');
    }
  });

  test('none picked, or subtitles off: not used', () {
    expect(Understood.used, isFalse);
    Understood.toggle('English');
    Understood.toggle('French');
    expect(Understood.languages, ['English', 'French']);
    expect(Understood.used, isTrue);
    AppSettings.autoSubtitles.value = false;
    expect(Understood.used, isFalse);
    Understood.toggle('English');
    expect(Understood.languages, ['French']);
  });

  test('a subtitle for foreign parts or signs is told from a whole one', () {
    SubtitleTrack t(String release) => subtitleTrack('a', 'Built in', 'en', 'mpv-sid:1', release: release);
    for (final part in ['Forced', 'English · Forced', 'Signs & Songs', 'Foreign parts only', 'SIGNS']) {
      expect(Understood.partial(t(part)), isTrue, reason: part);
    }
    for (final whole in ['', 'Full subtitles', 'SDH', 'Dialogue', 'Reinforced', 'Designs']) {
      expect(Understood.partial(t(whole)), isFalse, reason: whole);
    }
  });

  test('the 12-hour clock: midnight and noon are 12', () {
    expect(guideTime(DateTime(2026, 1, 1, 17, 5)), '17:05');
    AppSettings.clock12.value = true;
    expect([for (final h in [0, 9, 12, 17]) guideTime(DateTime(2026, 1, 1, h, 5))], ['12:05 AM', '9:05 AM', '12:05 PM', '5:05 PM']);
  });

  test('the light: brighter, further down, or none, and as it was when left alone', () {
    final as_ = AmbientBake.dimFor(.5);
    expect(AmbientBake.dimFor(.5, power: 1, reach: 1), as_);
    final bright = AmbientBake.dimFor(.5, power: 2);
    for (var i = 0; i < 3; i++) {
      expect(1 - bright[i], closeTo((1 - as_[i]) * 2, 1e-9));
    }
    expect(AmbientBake.dimFor(.5, power: 0), everyElement(1));
    final all = AmbientBake.dimFor(.5, reach: 2);
    expect(all[2], closeTo(all[0], 1e-9), reason: 'as bright at the foot as at the top');
    expect(AmbientBake.dimFor(.5, reach: 0)[2], 1);
    for (final d in AmbientBake.dimFor(0, power: 3, reach: 2)) {
      expect(d, inInclusiveRange(0, 1));
    }
  });

  test("the bars' glow: as it came when left alone, and each part of it only when asked for", () {
    final plain = PictureEffects.ambientShader(const BarGlow());
    expect(plain, contains('glow.rgb * 0.300'));
    expect(plain, isNot(contains('seen')));
    expect(plain, isNot(contains('out_by')));
    expect(plain, contains('vec2( 12.00,'));
    final all = PictureEffects.ambientShader(const BarGlow(power: 3, rich: 1.5, soft: .5, fade: .4, colour: (1, 0, .5), amount: .6));
    expect(all, contains('glow.rgb * 0.900'));
    expect(all, contains('vec2( 6.00,'));
    expect(all, contains('vec3(1.0000, 0.0000, 0.5000)'));
    expect(all, contains('1.0 - 0.400 * clamp'));
    expect('{'.allMatches(all).length, '}'.allMatches(all).length);
    expect(const BarGlow(power: 2).key, isNot(const BarGlow().key));
  });
}
