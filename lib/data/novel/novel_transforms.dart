// Pure text transforms for NovelReaderPage inspired by Readest:
// 1. Web-novel cleanup (excessive blank lines, stray whitespace, broken ellipses).
// 2. Spoken dialogue span detection (“”, 「」, 『』, «», "", dash-led lines) with apostrophe safety.
// 3. Per-book & global proofread find/replace rules (plain text or regex).
// 4. Soft-hyphen-aware in-chapter search.

/// One user-defined substitution rule applied at render time without mutating cached chapters.
class ProofreadRule {
  const ProofreadRule({
    required this.find,
    required this.replace,
    this.isRegex = false,
    this.caseSensitive = true,
    this.wholeWord = false,
    this.onlyForTts = false,
    this.bookId,
    this.enabled = true,
  });

  final String find;
  final String replace;
  final bool isRegex;
  final bool caseSensitive;
  final bool wholeWord;
  final bool onlyForTts;

  /// Null means global across every novel; otherwise applies only to the matching novel id.
  final String? bookId;
  final bool enabled;

  bool appliesTo({String? novelId, bool forTts = false}) {
    if (!enabled || find.isEmpty) return false;
    if (onlyForTts && !forTts) return false;
    if (bookId != null && bookId!.isNotEmpty && bookId != novelId) return false;
    return true;
  }

  RegExp? compile() {
    if (find.isEmpty) return null;
    try {
      final raw = isRegex ? find : RegExp.escape(find);
      final pattern = wholeWord ? r'\b(?:' + raw + r')\b' : raw;
      return RegExp(pattern, caseSensitive: caseSensitive);
    } catch (_) {
      return null;
    }
  }

  ProofreadRule copyWith({
    String? find,
    String? replace,
    bool? isRegex,
    bool? caseSensitive,
    bool? wholeWord,
    bool? onlyForTts,
    String? bookId,
    bool clearBookId = false,
    bool? enabled,
  }) => ProofreadRule(
    find: find ?? this.find,
    replace: replace ?? this.replace,
    isRegex: isRegex ?? this.isRegex,
    caseSensitive: caseSensitive ?? this.caseSensitive,
    wholeWord: wholeWord ?? this.wholeWord,
    onlyForTts: onlyForTts ?? this.onlyForTts,
    bookId: clearBookId ? null : (bookId ?? this.bookId),
    enabled: enabled ?? this.enabled,
  );

  Map<String, Object?> toJson() => {
    'find': find,
    'replace': replace,
    'isRegex': isRegex,
    'caseSensitive': caseSensitive,
    'wholeWord': wholeWord,
    'onlyForTts': onlyForTts,
    if (bookId != null && bookId!.isNotEmpty) 'bookId': bookId,
    'enabled': enabled,
  };

  static ProofreadRule? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final find = '${raw['find'] ?? ''}';
    if (find.isEmpty) return null;
    final bookId = raw['bookId'] as String?;
    return ProofreadRule(
      find: find,
      replace: '${raw['replace'] ?? ''}',
      isRegex: raw['isRegex'] == true,
      caseSensitive: raw['caseSensitive'] != false,
      wholeWord: raw['wholeWord'] == true,
      onlyForTts: raw['onlyForTts'] == true,
      bookId: bookId != null && bookId.isNotEmpty ? bookId : null,
      enabled: raw['enabled'] != false,
    );
  }
}

/// Applies all matching [rules] in order to [text]. Invalid regex rules are skipped safely.
String applyProofreadRules(
  String text,
  List<ProofreadRule> rules, {
  String? novelId,
  bool forTts = false,
}) {
  if (text.isEmpty || rules.isEmpty) return text;
  var out = text;
  for (final rule in rules) {
    if (!rule.appliesTo(novelId: novelId, forTts: forTts)) continue;
    final re = rule.compile();
    if (re == null) continue;
    if (rule.isRegex) {
      out = out.replaceAllMapped(re, (m) {
        return rule.replace.replaceAllMapped(RegExp(r'\$(\d+)'), (g) {
          final idx = int.tryParse(g.group(1)!) ?? -1;
          return idx >= 0 && idx <= m.groupCount ? (m.group(idx) ?? '') : g.group(0)!;
        });
      });
    } else {
      out = out.replaceAll(re, rule.replace);
    }
  }
  return out;
}

/// Cleans scraped web-novel prose without altering meaning: normalizes NBSP/zero-width junk,
/// collapses runs of spaces/tabs, tightens repeated ellipsis/punctuation gaps, and trims edges.
String cleanNovelText(String input) {
  if (input.isEmpty) return input;
  var s = input
      .replaceAll('\u00A0', ' ')
      .replaceAll('\u200B', '')
      .replaceAll('\uFEFF', '')
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n');
  s = s.replaceAll(RegExp(r'[ \t]{2,}'), ' ');
  s = s.replaceAll(RegExp(r' *\n *'), '\n');
  s = s.replaceAll(RegExp(r'\n{3,}'), '\n\n');
  s = s.replaceAll(RegExp(r'\.\s+\.\s+\.'), '...');
  s = s.replaceAll(RegExp(r'\.{4,}'), '...');
  s = s.replaceAllMapped(RegExp(r' +([,.;:!?])'), (m) => m.group(1)!);
  return s.trim();
}

/// Drops empty/whitespace-only paragraph duplicates commonly emitted by web-novel scrapers.
bool isBlankNovelParagraph(String text) {
  final stripped = text.replaceAll(RegExp(r'[\s\u00A0\u200B\uFEFF]+'), '');
  return stripped.isEmpty;
}

/// One contiguous range inside a paragraph (`start` inclusive, `end` exclusive).
class TextSpanRange {
  const TextSpanRange(this.start, this.end);
  final int start;
  final int end;

  @override
  bool operator ==(Object other) => other is TextSpanRange && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);
}

const _pairedQuotes = <String, String>{
  '“': '”',
  '「': '」',
  '『': '』',
  '«': '»',
  '„': '“',
  '‹': '›',
};

const _dashLeaders = {'—', '–', '―', '－'};

bool _isWordChar(int codeUnit) =>
    (codeUnit >= 0x30 && codeUnit <= 0x39) ||
    (codeUnit >= 0x41 && codeUnit <= 0x5A) ||
    (codeUnit >= 0x61 && codeUnit <= 0x7A) ||
    codeUnit >= 0xC0;

/// Detects spoken dialogue ranges inside a single paragraph [text].
///
/// Handles curved double quotes, CJK corner quotes (`「」`, `『』`), guillemets, straight ASCII `"..."`,
/// single-quoted dialogue that is not an apostrophe inside a word (`don't`, `it's`, `I'm`), and
/// European/LN dash-led dialogue lines (`— Wait for me.`).
List<TextSpanRange> findDialogueRanges(String text) {
  if (text.isEmpty) return const [];
  final trimmed = text.trimLeft();
  if (trimmed.isNotEmpty && _dashLeaders.contains(trimmed[0])) {
    final start = text.length - trimmed.length;
    return [TextSpanRange(start, text.length)];
  }

  final ranges = <TextSpanRange>[];
  var i = 0;
  final n = text.length;
  while (i < n) {
    final ch = text[i];

    final close = _pairedQuotes[ch];
    if (close != null) {
      final start = i;
      i++;
      while (i < n && text[i] != close) {
        i++;
      }
      final end = i < n ? i + 1 : n;
      if (end - start >= 2) ranges.add(TextSpanRange(start, end));
      i = end;
      continue;
    }

    if (ch == '"') {
      final start = i;
      i++;
      while (i < n && text[i] != '"') {
        i++;
      }
      final end = i < n ? i + 1 : n;
      if (end - start >= 2) ranges.add(TextSpanRange(start, end));
      i = end;
      continue;
    }

    if (ch == "'" || ch == '‘') {
      final prevIsWord = i > 0 && _isWordChar(text.codeUnitAt(i - 1));
      final nextIsWord = i + 1 < n && _isWordChar(text.codeUnitAt(i + 1));
      // Skip contractions and possessives (don't, king's, 'tis).
      if (prevIsWord && nextIsWord) {
        i++;
        continue;
      }
      if (ch == "'" && prevIsWord) {
        i++;
        continue;
      }
      final expected = ch == '‘' ? '’' : "'";
      final start = i;
      var j = i + 1;
      var foundClose = false;
      while (j < n) {
        final cj = text[j];
        if (cj == expected) {
          final pWord = j > 0 && _isWordChar(text.codeUnitAt(j - 1));
          final nWord = j + 1 < n && _isWordChar(text.codeUnitAt(j + 1));
          if (cj == "'" && pWord && nWord) {
            j++;
            continue;
          }
          foundClose = true;
          j++;
          break;
        }
        j++;
      }
      if (foundClose && j - start >= 3) {
        ranges.add(TextSpanRange(start, j));
        i = j;
        continue;
      }
    }

    i++;
  }
  return ranges;
}

/// One in-chapter search match pointing to a block index and original character offsets.
class NovelSearchHit {
  const NovelSearchHit(this.blockIndex, this.start, this.end);
  final int blockIndex;
  final int start;
  final int end;
}

/// Searches [blocks] for [query] (case-insensitive) while stripping soft hyphens (`U+00AD`)
/// and mapping hit offsets back to each original block string.
List<NovelSearchHit> searchNovelBlocks(List<String> blocks, String query, {bool matchCase = false}) {
  final rawQ = query.replaceAll('\u00AD', '');
  if (rawQ.isEmpty) return const [];
  final needle = matchCase ? rawQ : rawQ.toLowerCase();
  final hits = <NovelSearchHit>[];

  for (var bi = 0; bi < blocks.length; bi++) {
    final original = blocks[bi];
    if (original.isEmpty) continue;
    final normBuf = StringBuffer();
    final mapToOrig = <int>[];
    for (var i = 0; i < original.length; i++) {
      final ch = original[i];
      if (ch == '\u00AD') continue;
      normBuf.write(matchCase ? ch : ch.toLowerCase());
      mapToOrig.add(i);
    }
    final hay = normBuf.toString();
    var pos = 0;
    while (pos <= hay.length - needle.length) {
      final found = hay.indexOf(needle, pos);
      if (found < 0) break;
      final endIdx = found + needle.length - 1;
      final origStart = mapToOrig[found];
      final origEnd = mapToOrig[endIdx] + 1;
      hits.add(NovelSearchHit(bi, origStart, origEnd));
      pos = found + needle.length;
    }
  }
  return hits;
}

/// Groups a chapter's rendered item heights into whole-item page index ranges `(start, end)`
/// (`start` inclusive, `end` exclusive) for WebNovel-style horizontal Page Flip mode so no
/// paragraph is clipped in half across pages.
List<(int, int)> paginateNovelItemHeights(List<double> itemHeights, double pageHeight) {
  if (itemHeights.isEmpty) return const [(0, 0)];
  final cap = pageHeight < 120.0 ? 120.0 : pageHeight;
  final pages = <(int, int)>[];
  var start = 0;
  var used = 0.0;
  for (var i = 0; i < itemHeights.length; i++) {
    final h = itemHeights[i] <= 0 ? 24.0 : itemHeights[i];
    if (i > start && used + h > cap) {
      pages.add((start, i));
      start = i;
      used = h;
    } else {
      used += h;
    }
  }
  pages.add((start, itemHeights.length));
  return pages;
}

/// Lightweight height estimate for one paragraph/block widget in WebNovel Page Flip mode.
double estimateNovelBlockHeight({
  required String text,
  required double contentWidth,
  required double fontSize,
  required double lineHeight,
  required double paragraphSpacing,
  bool isHeading = false,
  bool isImage = false,
}) {
  if (isImage) return 300.0;
  final effSize = isHeading ? fontSize + 4.0 : fontSize;
  final avgCharW = effSize * 0.54;
  final charsPerLine = (contentWidth / avgCharW).floor().clamp(12, 200);
  var lines = 0;
  for (final para in text.split('\n')) {
    final len = para.trim().length;
    lines += len == 0 ? 1 : (len / charsPerLine).ceil().clamp(1, 200);
  }
  final linePx = effSize * (isHeading ? 1.32 : lineHeight);
  return lines * linePx + (isHeading ? 20.0 : paragraphSpacing);
}
