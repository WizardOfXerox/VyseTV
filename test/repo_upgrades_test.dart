import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/layout.dart';
import 'package:vyse_tv/core/nav_sections.dart';
import 'package:vyse_tv/core/platform/gpu_texture_cap.dart';
import 'package:vyse_tv/data/catalog/search_aliases.dart';
import 'package:vyse_tv/data/manga/panel_detector.dart';
import 'package:vyse_tv/data/novel/novel_library.dart';
import 'package:vyse_tv/data/novel/novel_transforms.dart';
import 'package:vyse_tv/data/playback/ts_demask.dart';
import 'package:vyse_tv/data/sources/server_health.dart';
import 'package:vyse_tv/data/sources/website_source.dart';
import 'package:vyse_tv/utils/search/relevance_scorer.dart';

void main() {
  group('novel_transforms (Readest)', () {
    test('cleanNovelText tidies whitespace, NBSP, blank lines, and ellipses', () {
      const raw = '  Hello\u00A0\u00A0world . . .   How are you  ?\r\n\r\n\r\n\r\nFine....\u200B  ';
      expect(cleanNovelText(raw), 'Hello world... How are you?\n\nFine...');
      expect(isBlankNovelParagraph('  \u00A0\u200B  '), isTrue);
      expect(isBlankNovelParagraph('chapter 1'), isFalse);
    });

    test('findDialogueRanges detects quotes and dashes without tripping on contractions', () {
      const p1 = "I don't think it's wise, “wait for me,” she said.";
      final r1 = findDialogueRanges(p1);
      expect(r1.length, 1);
      expect(p1.substring(r1.first.start, r1.first.end), '“wait for me,”');

      const p2 = 'He looked up. 「Are you sure?」 Not at all.';
      final r2 = findDialogueRanges(p2);
      expect(r2.length, 1);
      expect(p2.substring(r2.first.start, r2.first.end), '「Are you sure?」');

      const p3 = '— Hold the line!';
      final r3 = findDialogueRanges(p3);
      expect(r3.length, 1);
      expect(p3.substring(r3.first.start, r3.first.end), '— Hold the line!');

      const p4 = 'I "won\'t" go back.';
      final r4 = findDialogueRanges(p4);
      expect(r4.length, 1);
      expect(p4.substring(r4.first.start, r4.first.end), '"won\'t"');
    });

    test('ProofreadRule handles scoping, regex capture groups, TTS flag, and invalid regex', () {
      const rules = [
        ProofreadRule(find: 'Heavens', replace: 'Sky', bookId: 'b1'),
        ProofreadRule(find: 'mr\\. (\\w+)', replace: 'Mister \$1', isRegex: true, caseSensitive: false),
        ProofreadRule(find: 'TTS_ONLY', replace: 'spoken', onlyForTts: true),
        ProofreadRule(find: '[unclosed', replace: 'safe', isRegex: true),
      ];
      expect(applyProofreadRules('The Heavens above, Mr. Lin TTS_ONLY', rules, novelId: 'b1'), 'The Sky above, Mister Lin TTS_ONLY');
      expect(applyProofreadRules('The Heavens above, Mr. Lin TTS_ONLY', rules, novelId: 'b2', forTts: true), 'The Heavens above, Mister Lin spoken');
    });

    test('searchNovelBlocks strips soft hyphens and maps offsets back', () {
      final hits = searchNovelBlocks(['First line', 'A won\u00ADder\u00ADful world of wonder'], 'wonder');
      expect(hits.length, 2);
      expect(hits[0].blockIndex, 1);
      expect('A won\u00ADder\u00ADful world of wonder'.substring(hits[0].start, hits[0].end), 'won\u00ADder');
      expect('A won\u00ADder\u00ADful world of wonder'.substring(hits[1].start, hits[1].end), 'wonder');
    });

    test('NovelReaderSettings persists new reader flags, WebNovel modes, and proofreadRules', () {
      const original = NovelReaderSettings(
        readingMode: NovelReadingMode.paged,
        tapMode: NovelTapMode.oneHand,
        highlightDialogue: true,
        cleanFormatting: false,
        readingRuler: true,
        proofreadRules: [ProofreadRule(find: 'foo', replace: 'bar', bookId: 'n1')],
      );
      final restored = NovelReaderSettings.fromJson(jsonDecode(jsonEncode(original.toJson())));
      expect(restored.readingMode, NovelReadingMode.paged);
      expect(restored.tapMode, NovelTapMode.oneHand);
      expect(restored.highlightDialogue, isTrue);
      expect(restored.cleanFormatting, isFalse);
      expect(restored.readingRuler, isTrue);
      expect(restored.proofreadRules.length, 1);
      expect(restored.proofreadRules.first.find, 'foo');
      expect(restored.proofreadRules.first.replace, 'bar');
      expect(restored.proofreadRules.first.bookId, 'n1');
      expect(NovelReaderTheme.midnight.isDark, isTrue);
      expect(NovelReaderTheme.sepia.isDark, isFalse);
    });

    test('paginateNovelItemHeights packs whole blocks cleanly without clipping', () {
      final pages = paginateNovelItemHeights([120, 140, 110, 150, 90], 300);
      expect(pages, [(0, 2), (2, 4), (4, 5)]);
      expect(estimateNovelBlockHeight(text: 'Hello world', contentWidth: 320, fontSize: 18, lineHeight: 1.6, paragraphSpacing: 14), greaterThan(30));
    });

    test('navItems places Manga and Novels right after Shorts', () {
      final ids = [for (final n in navItems) n.id];
      final shorts = ids.indexOf('shorts');
      expect(ids[shorts + 1], 'manga');
      expect(ids[shorts + 2], 'novels');
    });
  });

  group('ts_demask (Yorumi / Hikari)', () {
    Uint8List fakeTsPayload() {
      final ts = Uint8List(188 * 3 + 16);
      ts[0] = 0x47;
      ts[188] = 0x47;
      ts[376] = 0x47;
      return ts;
    }

    test('clean TS returns offset 0', () {
      final ts = fakeTsPayload();
      expect(findDisguisedMediaOffset(ts), 0);
      expect(identical(demaskMediaSegment(ts), ts), isTrue);
    });

    test('PNG-disguised TS strips header right after IEND', () {
      final png = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x49, 0x45, 0x4E, 0x44, 0, 0, 0, 0];
      final combined = Uint8List.fromList([...png, ...fakeTsPayload()]);
      final off = findDisguisedMediaOffset(combined);
      expect(off, png.length);
      final view = demaskMediaSegment(combined);
      expect(view[0], 0x47);
      expect(view[188], 0x47);
      expect(view[376], 0x47);
    });

    test('JPEG-disguised TS strips fake JPEG prefix', () {
      final jpg = <int>[0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4, 5, 6];
      final combined = Uint8List.fromList([...jpg, ...fakeTsPayload()]);
      expect(findDisguisedMediaOffset(combined), jpg.length);
    });

    test('GIF-disguised fMP4 detects ftyp box', () {
      final gif = <int>[0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 1, 0, 1, 0];
      final ftyp = <int>[0, 0, 0, 16, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D, 0, 0, 0, 0];
      final combined = Uint8List.fromList([...gif, ...ftyp]);
      expect(findDisguisedMediaOffset(combined), gif.length);
    });

    test('plain image without media payload stays untouched', () {
      final img = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0, 0x10, ...List.filled(64, 0x11)]);
      expect(findDisguisedMediaOffset(img), 0);
    });
  });

  group('server_health & HostMirrors (Hikari / StreamLah)', () {
    test('ServerHealth tracks cooldown backoff and ranks healthy hosts first', () {
      final h = ServerHealth.instance..reset();
      h.recordSuccess('fast.example', latencyMs: 120);
      h.recordFailure('dead.example', nowMs: 1000);
      expect(h.isCoolingDown('dead.example', nowMs: 1000), isFalse);
      h.recordFailure('dead.example', nowMs: 1000);
      expect(h.isCoolingDown('dead.example', nowMs: 2000), isTrue);
      expect(h.isCoolingDown('dead.example', nowMs: 7000), isFalse);
      final ranked = h.rank(['https://dead.example/a', 'https://fast.example/b'], (u) => u, nowMs: 2000);
      expect(ranked.first, 'https://fast.example/b');
      h.reset();
    });

    test('HostMirrors rewrites URLs including subdomains and restores response body', () {
      final m = HostMirrors.instance;
      m.setMemoryOverride('oldsite.su', 'newsite.cc');
      expect(m.rewriteUrl('https://oldsite.su/watch/123'), 'https://newsite.cc/watch/123');
      expect(m.rewriteUrl('https://cdn.oldsite.su/a.m3u8'), 'https://cdn.newsite.cc/a.m3u8');
      expect(m.restoreResponseBody('<a href="https://newsite.cc/ep/1">1</a>'), '<a href="https://oldsite.su/ep/1">1</a>');
      m.setMemoryOverride('oldsite.su', '');
    });
  });

  group('search_aliases & RelevanceScorer (Yorumi)', () {
    test('expands fandom abbreviations and scores alias + typo matches high', () {
      expect(SearchAliases.matchesTitle('aot', 'Attack on Titan'), isTrue);
      expect(SearchAliases.matchesTitle('lotm', 'Lord of the Mysteries'), isTrue);
      expect(RelevanceScorer.score(title: 'Attack on Titan', query: 'aot'), greaterThan(5000));
      expect(RelevanceScorer.score(title: 'Interstellar', query: 'intersteller'), greaterThan(1000));
      expect(RelevanceScorer.score(title: 'Naruto', query: 'narto'), greaterThan(1000));
    });
  });

  group('website_source (StreamLah / Hikari)', () {
    test('parseMacCmsPlayerAaaa supports encrypt modes 0, 1, and 2', () {
      const url = 'https://cdn.example.com/stream/index.m3u8';
      expect(parseMacCmsPlayerAaaa('var player_aaaa={"encrypt":0,"url":"$url","from":"m3u8"};')?.url, url);
      expect(parseMacCmsPlayerAaaa('var player_aaaa={"encrypt":1,"url":"${Uri.encodeComponent(url)}","from":"m3u8"};')?.isHls, isTrue);
      final b64 = base64Encode(utf8.encode(Uri.encodeComponent(url)));
      expect(parseMacCmsPlayerAaaa('var player_aaaa={"encrypt":2,"url":"$b64","from":"m3u8"};')?.url, url);
    });

    test('parseTvBoxMacCmsSites filters csp/jar/NSFW and keeps MacCMS HTTP APIs', () {
      final raw = jsonEncode({
        'sites': [
          {'key': 'ok', 'name': 'Clean Vod', 'type': 1, 'api': 'https://vod.example/api.php/provide/vod/'},
          {'key': 'jar', 'name': 'CSP Site', 'type': 3, 'api': 'csp_Douban'},
          {'key': 'bad', 'name': '18+ Adult', 'type': 1, 'api': 'https://nsfw.example/api.php/provide/vod/'},
        ],
      });
      final sites = parseTvBoxMacCmsSites(raw);
      expect(sites.length, 1);
      expect(sites.first.name, 'Clean Vod');
    });

    test('buildWebsiteDiagnosticReport redacts query values and omits secrets', () {
      final report = buildWebsiteDiagnosticReport(
        siteUrl: 'https://example.org/?token=SUPERSECRET',
        steps: [(step: 'search', url: 'https://example.org/search?q=naruto&key=abc', statusCode: 403, note: 'blocked')],
        htmlSample: '<title>Just a moment...</title>',
      );
      final encoded = jsonEncode(report);
      expect(encoded.contains('SUPERSECRET'), isFalse);
      expect(encoded.contains('naruto'), isFalse);
      expect(encoded.contains('abc'), isFalse);
      expect(encoded.contains('cloudflare'), isTrue);
    });
  });

  group('panel_detector (Readest)', () {
    test('detects 2x2 comic grid in LTR and RTL reading order', () {
      const w = 100, h = 100;
      final bytes = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 255); // white gutters
      void fillBlack(int x0, int y0, int x1, int y1) {
        for (var y = y0; y < y1; y++) {
          for (var x = x0; x < x1; x++) {
            final i = (y * w + x) * 4;
            bytes[i] = 20;
            bytes[i + 1] = 20;
            bytes[i + 2] = 20;
          }
        }
      }

      fillBlack(5, 5, 45, 45);
      fillBlack(55, 5, 95, 45);
      fillBlack(5, 55, 45, 95);
      fillBlack(55, 55, 95, 95);

      final ltr = detectComicPanels(rgbaBytes: bytes, width: w, height: h, rightToLeft: false);
      final rtl = detectComicPanels(rgbaBytes: bytes, width: w, height: h, rightToLeft: true);
      expect(ltr.length, 4);
      expect(rtl.length, 4);
      expect(ltr[0].left, lessThan(ltr[1].left));
      expect(rtl[0].left, greaterThan(rtl[1].left));
      expect(ltr.first, isNot(const Rect.fromLTWH(0, 0, 1, 1)));
    });
  });

  group('Layout responsive helpers', () {
    Future<void> check(WidgetTester tester, Size size, void Function(BuildContext ctx) verify) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      late BuildContext captured;
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        captured = c;
        return const SizedBox.shrink();
      })));
      verify(captured);
    }

    testWidgets('portrait phone, landscape phone, tablet, and ultrawide classify properly', (tester) async {
      await check(tester, const Size(360, 780), (c) {
        expect(Layout.of(c), FormFactor.phone);
        expect(Layout.isLandscapePhone(c), isFalse);
        expect(Layout.isShort(c), isFalse);
        expect(Layout.phoneBarClearance(c), 88);
      });
      await check(tester, const Size(844, 390), (c) {
        expect(Layout.isShort(c), isTrue);
        expect(Layout.isLandscape(c), isTrue);
        expect(Layout.phoneBarClearance(c), 58);
      });
      await check(tester, const Size(1920, 1080), (c) {
        expect(Layout.of(c), FormFactor.desktop);
        expect(Layout.isLargeDesktop(c), isTrue);
      });
    });
  });

  group('GpuTextureCap dynamic first-boot profiling', () {
    test('MT6835 Mali Impeller gets safe balanced cap instead of uncapped Vulkan allocation', () {
      expect(isRiskyVulkanDriver(hardware: 'mt6835', socModel: 'MT6835', renderer: 'Impeller (Vulkan)'), isTrue);
      expect(isRiskyVulkanDriver(hardware: 'mt6835', socModel: 'MT6835', renderer: 'Skia'), isFalse);
      final p = computeBaselineGpuProfile(
        isDesktop: false,
        isTv: false,
        is64Bit: true,
        isLowRam: false,
        totalMemBytes: 4096 << 20,
        hardware: 'mt6835',
        socModel: 'MT6835',
        renderer: 'Impeller (Vulkan)',
        fingerprint: 'test-fp',
      );
      expect(p.tier, GpuCapTier.balanced);
      expect(p.maxTextureHeight, lessThanOrEqualTo(2560));
      expect(p.scrollCacheExtentFactor, lessThan(1.0));
    });

    test('crash sentinel locks device to conservative tier permanently', () {
      final p = computeBaselineGpuProfile(
        isDesktop: false,
        isTv: false,
        is64Bit: true,
        isLowRam: false,
        totalMemBytes: 12288 << 20,
        hardware: 'qcom',
        socModel: 'SM8650',
        renderer: 'Impeller (Vulkan)',
        fingerprint: 'crash-fp',
        crashedLastProbe: true,
      );
      expect(p.tier, GpuCapTier.conservative);
      expect(p.maxTextureHeight, 2048);
      expect(p.crashedLastProbe, isTrue);
    });

    test('profile JSON round-trips cleanly and desktop gets ultra tier', () {
      final desk = computeBaselineGpuProfile(
        isDesktop: true,
        isTv: false,
        is64Bit: true,
        isLowRam: false,
        fingerprint: 'desk-fp',
      );
      expect(desk.tier, GpuCapTier.ultra);
      final restored = GpuTextureProfile.fromJson(jsonDecode(jsonEncode(desk.toJson())));
      expect(restored?.tier, GpuCapTier.ultra);
      expect(restored?.maxTextureHeight, desk.maxTextureHeight);
      expect(restored?.fingerprint, 'desk-fp');
    });
  });
}
