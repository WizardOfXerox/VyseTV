import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/downloads/downloads.dart';
import 'package:vyse_tv/data/sources/addons.dart';

void main() {
  test('alternateDownloadFolderPath swaps Download <-> Downloads cleanly', () {
    expect(
      alternateDownloadFolderPath('/storage/emulated/0/Android/data/com.vyse.vyse_tv/files/Downloads/Manga/One'),
      '/storage/emulated/0/Android/data/com.vyse.vyse_tv/files/Download/Manga/One',
    );
    expect(
      alternateDownloadFolderPath('/storage/emulated/0/Android/data/com.vyse.vyse_tv/files/Download/Manga/One'),
      '/storage/emulated/0/Android/data/com.vyse.vyse_tv/files/Downloads/Manga/One',
    );
    expect(alternateDownloadFolderPath('/tmp/other/file.mp4'), isNull);
  });

  test('AddonStream.isCam catches spoofed CAM/TS/DVDSCR/PREDVD releases even alongside WEB-DL', () {
    const addon = Addon(id: 'test', name: 'Test', manifestUrl: 'https://example.com/manifest.json', streams: true);
    bool cam(String text) => AddonStream(addon: addon, url: 'https://example.com/v.mp4', text: text).isCam;

    expect(cam('Movie.2026.1080p.WEB-DL.HDCAM.mp4'), isTrue);
    expect(cam('Movie.2026.BluRay.DVDSCR.x264'), isTrue);
    expect(cam('Movie.2026.720p.PreDVD.Rip'), isTrue);
    expect(cam('Movie.2026.1080p.HDTS.Line'), isTrue);
    expect(cam('Movie.2026.1080p.HQCAM.mkv'), isTrue);
    expect(cam('Movie.2026.1080p.WEB-DL.DDP5.1.H264'), isFalse);
    expect(cam('Movie.2026.2160p.BluRay.Remux.TrueHD'), isFalse);
  });
}
