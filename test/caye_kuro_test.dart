import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/books/koreader_sync.dart';
import 'package:vyse_tv/data/books/open_library_gutenberg.dart';
import 'package:vyse_tv/data/catalog/metadata_overrides.dart';
import 'package:vyse_tv/data/manga/manga_quality_probe.dart';
import 'package:vyse_tv/data/servers/opensubsonic_client.dart';
import 'package:vyse_tv/data/translation/ai_quota_guard.dart';

void main() {
  group('KuroKomik manga_quality_probe', () {
    test('samplePanelIndices picks at most two indices', () {
      expect(samplePanelIndices(0), isEmpty);
      expect(samplePanelIndices(1), [0]);
      expect(samplePanelIndices(2), [1]);
      expect(samplePanelIndices(20), [1, 10]);
    });

    test('medianReportedWidth requires at least half reported', () {
      expect(medianReportedWidth([800, null, null, null], 4), isNull);
      expect(medianReportedWidth([800, 1200, 1000, null], 4), 1000);
    });

    test('shouldUpgradeSource enforces 1.2x threshold', () {
      expect(shouldUpgradeSource(800, 959), isFalse);
      expect(shouldUpgradeSource(800, 960), isTrue);
      expect(shouldUpgradeSource(0, 1200), isFalse);
    });

    test('parseImageWidthFromHeader reads PNG, GIF, JPEG SOF0, and WebP VP8X', () {
      // PNG 1080x1920
      final png = Uint8List.fromList([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x04, 0x38, // 1080
        0x00, 0x00, 0x07, 0x80, // 1920
      ]);
      expect(parseImageWidthFromHeader(png), 1080);

      // GIF89a 720x1280
      final gif = Uint8List.fromList([
        0x47, 0x49, 0x46, 0x38, 0x39, 0x61,
        0xD0, 0x02, // 720 LE
        0x00, 0x05, // 1280 LE
      ]);
      expect(parseImageWidthFromHeader(gif), 720);

      // JPEG with SOF0 1440x2560
      final jpg = Uint8List.fromList([
        0xFF, 0xD8,
        0xFF, 0xC0, 0x00, 0x11, 0x08,
        0x0A, 0x00, // height 2560
        0x05, 0xA0, // width 1440
        0x03,
      ]);
      expect(parseImageWidthFromHeader(jpg), 1440);

      // WebP VP8X 1280x2048
      final webp = Uint8List(30);
      webp.setRange(0, 4, [0x52, 0x49, 0x46, 0x46]);
      webp.setRange(8, 12, [0x57, 0x45, 0x42, 0x50]);
      webp.setRange(12, 16, [0x56, 0x50, 0x38, 0x58]);
      // width - 1 = 1279 = 0x04FF
      webp[24] = 0xFF;
      webp[25] = 0x04;
      webp[26] = 0x00;
      expect(parseImageWidthFromHeader(webp), 1280);
    });
  });

  group('Caye open_library_gutenberg', () {
    test('parseGutendexBooks extracts cover, epub, text, and authors', () {
      final raw = jsonEncode({
        'results': [
          {
            'id': 1342,
            'title': 'Pride and Prejudice',
            'authors': [
              {'name': 'Austen, Jane'}
            ],
            'languages': ['en'],
            'subjects': ['England -- Fiction'],
            'download_count': 50000,
            'formats': {
              'image/jpeg': 'https://www.gutenberg.org/cache/epub/1342/pg1342.cover.medium.jpg',
              'application/epub+zip': 'https://www.gutenberg.org/ebooks/1342.epub.images',
              'text/plain; charset=utf-8': 'https://www.gutenberg.org/ebooks/1342.txt.utf-8',
            },
          }
        ]
      });
      final books = parseGutendexBooks(raw);
      expect(books, hasLength(1));
      expect(books.first.id, 'gutenberg:1342');
      expect(books.first.authorLine, 'Austen, Jane');
      expect(books.first.isReadable, isTrue);
      expect(books.first.epubUrl, contains('1342.epub.images'));
    });

    test('parseOpenLibrarySearch builds cover and links gutenberg id', () {
      final raw = jsonEncode({
        'docs': [
          {
            'key': '/works/OL66554W',
            'title': 'Pride and Prejudice',
            'author_name': ['Jane Austen'],
            'first_publish_year': 1813,
            'cover_i': 12345,
            'ia': ['prideprejudice00aust'],
            'id_project_gutenberg': ['1342'],
            'language': ['eng'],
          }
        ]
      });
      final books = parseOpenLibrarySearch(raw);
      expect(books, hasLength(1));
      expect(books.first.coverUrl, 'https://covers.openlibrary.org/b/id/12345-M.jpg');
      expect(books.first.archiveId, 'prideprejudice00aust');
      expect(books.first.isReadable, isTrue);
    });
  });

  group('Caye metadata_overrides', () {
    test('applyMetadataOverrides preserves locked fields across refreshes', () {
      const fresh = MetadataSnapshot(
        title: 'Provider Title',
        synopsis: 'Fresh synopsis',
        year: 2024,
        genres: ['Action'],
        rating: 8.1,
      );
      const locks = MediaMetadataOverrides(
        revision: 2,
        fields: {
          MetadataField.title: LockedMetadataField(value: 'Manual Title', source: 'manual', lockedAtMs: 100),
          MetadataField.rating: LockedMetadataField(value: 9.2, source: 'anilist', lockedAtMs: 101),
        },
      );
      final merged = applyMetadataOverrides(fresh, locks);
      expect(merged.title, 'Manual Title');
      expect(merged.synopsis, 'Fresh synopsis');
      expect(merged.rating, 9.2);
      expect(detectMetadataConflict(1, locks.revision), isTrue);
      expect(detectMetadataConflict(2, locks.revision), isFalse);
    });
  });

  group('Caye ai_quota_guard', () {
    test('evaluateAiQuota enforces approval and monthly budget', () {
      final deniedApproval = evaluateAiQuota(
        feature: AiFeature.mangaTranslate,
        estimatedTokens: 100,
        usedThisMonth: 0,
        monthlyBudget: 0,
        featureApproved: false,
      );
      expect(deniedApproval.allowed, isFalse);

      final deniedBudget = evaluateAiQuota(
        feature: AiFeature.novelTranslate,
        estimatedTokens: 500,
        usedThisMonth: 800,
        monthlyBudget: 1000,
        featureApproved: true,
      );
      expect(deniedBudget.allowed, isFalse);
      expect(deniedBudget.remaining, 200);

      final ok = evaluateAiQuota(
        feature: AiFeature.quickTranslate,
        estimatedTokens: 50,
        usedThisMonth: 800,
        monthlyBudget: 1000,
        featureApproved: true,
      );
      expect(ok.allowed, isTrue);
      expect(estimateAiTokens('123456789'), 3);
    });
  });

  group('Caye opensubsonic_client & koreader_sync', () {
    test('buildSubsonicAuth produces deterministic MD5 token and parses albums', () {
      final auth = buildSubsonicAuth('sesame', salt: 'c19b2d');
      expect(auth.salt, 'c19b2d');
      expect(auth.token, '26719a1196d2a940705a59634eb18eab');

      final raw = jsonEncode({
        'subsonic-response': {
          'status': 'ok',
          'albumList2': {
            'album': [
              {'id': 'a1', 'name': 'Discovery', 'artist': 'Daft Punk', 'year': 2001, 'songCount': 14}
            ]
          }
        }
      });
      final albums = parseSubsonicAlbums(raw);
      expect(albums, hasLength(1));
      expect(albums.first.name, 'Discovery');
      expect(albums.first.songCount, 14);
    });

    test('koreader progress JSON round-trips and hashes credentials', () {
      expect(koreaderPasswordHash('secret'), hasLength(32));
      expect(koreaderDocumentDigest([1, 2, 3]), hasLength(32));
      final p = KoReaderProgress.fromJson(
        jsonEncode({
          'document': 'abc123',
          'progress': '/body/DocFragment[2]/body/p[14]',
          'percentage': 0.42,
          'device': 'Kobo Libra',
          'timestamp': 1700000000,
        }),
        fallbackDocument: 'fallback',
      );
      expect(p, isNotNull);
      expect(p!.document, 'abc123');
      expect(p.percentage, closeTo(0.42, 0.0001));
    });
  });
}
