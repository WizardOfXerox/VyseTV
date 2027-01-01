import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/downloads/episode_batch.dart';

void main() {
  test('parseQualityHeight handles common labels', () {
    expect(parseQualityHeight('4K UHD'), 2160);
    expect(parseQualityHeight('2160p WEB-DL'), 2160);
    expect(parseQualityHeight('1080p'), 1080);
    expect(parseQualityHeight('720'), 720);
    expect(parseQualityHeight('480p x264'), 480);
    expect(parseQualityHeight('unknown'), isNull);
  });

  test('rankQualityMatch prefers exact, then highest <= maxHeight, then above', () {
    final labels = ['2160p', '480p', 'unknown', '1080p', '720p'];
    labels.sort((a, b) => rankQualityMatch(a, 1080).compareTo(rankQualityMatch(b, 1080)));
    expect(labels, ['1080p', '720p', '480p', 'unknown', '2160p']);

    final bestOrder = ['480p', 'unknown', '2160p', '1080p', '720p'];
    bestOrder.sort((a, b) => rankQualityMatch(a, null).compareTo(rankQualityMatch(b, null)));
    expect(bestOrder, ['2160p', '1080p', '720p', '480p', 'unknown']);
  });

  test('AppSettings.shouldSyncKey respects selective UI and subtitle appearance toggles', () {
    AppSettings.syncUiLayout.value = true;
    AppSettings.syncSubtitleLook.value = true;
    expect(AppSettings.shouldSyncKey('profile.name'), isFalse);
    expect(AppSettings.shouldSyncKey('device.syncUiLayout'), isFalse);
    expect(AppSettings.shouldSyncKey('look.theme'), isTrue);
    expect(AppSettings.shouldSyncKey('subs.size'), isTrue);
    expect(AppSettings.shouldSyncKey('subs.lang'), isTrue);
    expect(AppSettings.shouldSyncKey('play.autoNext'), isTrue);

    AppSettings.syncUiLayout.value = false;
    AppSettings.syncSubtitleLook.value = false;
    expect(AppSettings.shouldSyncKey('look.theme'), isFalse);
    expect(AppSettings.shouldSyncKey('look.navOrder'), isFalse);
    expect(AppSettings.shouldSyncKey('subs.size'), isFalse);
    expect(AppSettings.shouldSyncKey('subs.font'), isFalse);
    expect(AppSettings.shouldSyncKey('subs.lang'), isTrue);
    expect(AppSettings.shouldSyncKey('play.autoNext'), isTrue);
    expect(AppSettings.shouldSyncKey('sources.userOnly'), isTrue);

    // Restore defaults.
    AppSettings.syncUiLayout.value = true;
    AppSettings.syncSubtitleLook.value = true;
  });
}
