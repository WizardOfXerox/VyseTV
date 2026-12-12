// The line every subtitle opens with (lib/data/subtitles/opening_line.dart): it is in the first
// ten seconds of the file the player is handed, in place of what started there, and every other
// line of the file is where it was, to the millisecond and to the letter. Checked two ways: by
// the app's own reader of subtitle files, and, where ffprobe is on this computer, by FFmpeg's
// (the reader mpv draws subtitles with).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/subtitles/opening_line.dart';
import 'package:vyse_tv/mpv/support/subtitle_cues.dart';

const _line = OpeningLine.text;

/// (start, end, text) of every line, as the app's reader reads the file.
List<(double, double, String)> _read(String content) => [for (final c in SubtitleCues.parse(content).cues) (c.start, c.end, c.text)];

/// What must hold for any file: the opening line from 0 to 10, nothing else before 10 s, and
/// every line that started at 10 s or later exactly as it was.
void _holds(String before, String after) {
  final was = _read(before), now = _read(after);
  expect(now.first, (0.0, 10.0, _line), reason: 'the opening line, 0:00 to 0:10');
  expect(now.skip(1).where((c) => c.$1 < 10), isEmpty, reason: 'nothing else starts in the first ten seconds');
  expect(now.skip(1).toList(), was.where((c) => c.$1 >= 10).toList(), reason: 'every later line as it was: same start, same end, same words');
}

const _srt = '''1
00:00:02,500 --> 00:00:04,000
[dramatic music]

2
00:00:06,000 --> 00:00:09,200
Hello there.

3
00:00:09,900 --> 00:00:12,000
<i>It starts before ten.</i>

4
00:00:12,480 --> 00:00:15,031
This one is after ten,
on two rows.

5
01:02:03,456 --> 01:02:05,999
- The last line.
''';

void main() {
  test('SubRip: the lines that started in the first ten seconds give way; the rest is byte for byte what it was', () {
    final out = OpeningLine.into(_srt);
    _holds(_srt, out);
    expect(out, startsWith('0\n00:00:00,000 --> 00:00:10,000\n$_line\n\n4\n00:00:12,480 --> 00:00:15,031\n'));
    final tail = _srt.substring(_srt.indexOf('4\n00:00:12,480'));
    expect(out.endsWith(tail), isTrue, reason: 'from the first line after ten seconds on, the file is untouched');
    expect(out, isNot(contains('Hello there.')));
  });

  test('SubRip: nothing in the first ten seconds: the line is added and nothing is taken away', () {
    const late = '1\n00:00:31,000 --> 00:00:33,000\nFirst words.\n\n2\n00:00:40,000 --> 00:00:42,500\nMore words.\n';
    final out = OpeningLine.into(late);
    _holds(late, out);
    expect(out, '0\n00:00:00,000 --> 00:00:10,000\n$_line\n\n$late', reason: 'the file as it was, with one block put before it');
    expect(_read(out), hasLength(3));
  });

  test('SubRip: a line starting at ten seconds exactly stays; Windows line ends and a byte order mark are kept', () {
    const at10 = '﻿1\r\n00:00:10,000 --> 00:00:11,000\r\nRight at ten.\r\n\r\n2\r\n00:00:20,000 --> 00:00:21,000\r\nLater.\r\n';
    final out = OpeningLine.into(at10);
    _holds(at10, out);
    expect(out, startsWith('﻿0\r\n00:00:00,000 --> 00:00:10,000\r\n$_line\r\n\r\n1\r\n00:00:10,000'));
    expect(out.replaceAll('\r\n', ''), isNot(contains('\n')), reason: 'no line end of another kind crept in');
    expect(out, contains('Right at ten.'));
  });

  test('SubRip without numbers, and with no empty rows between its blocks', () {
    const bare = '00:00:01,000 --> 00:00:02,000\nEarly.\n\n00:00:15,000 --> 00:00:16,000\nKept.\n';
    final out = OpeningLine.into(bare);
    _holds(bare, out);
    expect(out, startsWith('00:00:00,000 --> 00:00:10,000\n$_line\n\n00:00:15,000'), reason: 'no number where the file has none');

    const tight = '1\n00:00:01,000 --> 00:00:02,000\nEarly.\n2\n00:00:15,000 --> 00:00:16,000\nKept.\n3\n00:00:17,000 --> 00:00:18,000\nKept too.\n';
    final packed = OpeningLine.into(tight);
    _holds(tight, packed);
    expect(packed, contains('2\n00:00:15,000 --> 00:00:16,000\nKept.\n3\n00:00:17,000'));
  });

  test('WebVTT: after the heading and its style block, names and settings of the other lines kept', () {
    const vtt = 'WEBVTT - made for a test\n\nSTYLE\n::cue { color: yellow }\n\nNOTE a comment\n\nintro\n00:03.000 --> 00:05.000 line:10%\nEarly, named.\n\n'
        '00:00:08.000 --> 00:00:12.000\nStarts before ten.\n\nfirst-kept\n00:00:14.000 --> 00:00:16.500 align:start position:10%\n<v Ann>Kept, <i>with markup</i>.\n\n'
        '01:00:00.000 --> 01:00:02.000\nAn hour in.\n';
    final out = OpeningLine.into(vtt);
    _holds(vtt, out);
    expect(out, startsWith('WEBVTT - made for a test\n\nSTYLE\n::cue { color: yellow }\n\nNOTE a comment\n\n00:00:00.000 --> 00:00:10.000\n$_line\n\nfirst-kept\n00:00:14.000 --> 00:00:16.500 align:start position:10%\n'));
    expect(out.endsWith(vtt.substring(vtt.indexOf('first-kept'))), isTrue);
    expect(out, isNot(contains('intro')));
  });

  test('Advanced SubStation: early Dialogue rows go, the line comes in the dialogue style, everything else stays', () {
    const ass = '[Script Info]\nTitle: test\nScriptType: v4.00+\n\n[V4+ Styles]\n'
        'Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding\n'
        'Style: Main,Arial,48,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,2,1,2,20,20,30,1\n'
        'Style: Sign,Arial,36,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,2,1,8,20,20,30,1\n\n[Events]\n'
        'Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n'
        'Comment: 0,0:00:01.00,0:00:02.00,Main,,0,0,0,,a note of the translator\n'
        'Dialogue: 0,0:00:01.00,0:00:30.00,Sign,,0,0,0,,{\\an8\\pos(640,60)}A sign from the first second\n'
        'Dialogue: 0,0:00:03.20,0:00:05.00,Main,,0,0,0,,Early words, with a comma\n'
        'Dialogue: 0,0:00:11.00,0:00:13.50,Main,Ann,0,0,0,,Kept, with a comma\\Nand a second row\n'
        'Dialogue: 1,0:00:20.00,0:00:22.00,Main,,0,0,0,,{\\i1}Kept too{\\i0}\n';
    final out = OpeningLine.into(ass);
    _holds(ass, out);
    expect(out, contains('Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\nDialogue: 0,0:00:00.00,0:00:10.00,Main,,0,0,0,,$_line\n'));
    expect(out, contains('Comment: 0,0:00:01.00,0:00:02.00,Main,,0,0,0,,a note of the translator'));
    expect(out, isNot(contains('A sign from the first second')));
    expect(out.endsWith(ass.substring(ass.indexOf('Dialogue: 0,0:00:11.00'))), isTrue);
    expect(out.startsWith(ass.substring(0, ass.indexOf('Comment:'))), isTrue, reason: 'the heading and the styles are untouched');
  });

  test('the older SubStation layout (Marked=0) gets a row laid out its own way', () {
    const ssa = '[Script Info]\nScriptType: v4.00\n\n[Events]\nFormat: Marked, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n'
        'Dialogue: Marked=0,0:00:02.00,0:00:04.00,Default,,0000,0000,0000,,Early.\nDialogue: Marked=0,0:00:12.00,0:00:14.00,Default,,0000,0000,0000,,Kept.\n';
    final out = OpeningLine.into(ssa);
    _holds(ssa, out);
    expect(out, contains('Dialogue: Marked=0,0:00:00.00,0:00:10.00,Default,,0,0,0,,$_line\n'));
  });

  test('a file that is no subtitle, or has no lines, is handed on as it came', () {
    for (final odd in ['', '   \n', 'just some words\nand more', '{1}{20}a frame-counted line', 'WEBVTT\n\nNOTE nothing here\n', '[Script Info]\nTitle: empty\n\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n']) {
      expect(OpeningLine.into(odd), odd);
    }
  });

  test('done twice, it is there once', () {
    final once = OpeningLine.into(_srt);
    expect(OpeningLine.into(once), once);
  });

  // FFmpeg reads the file the way mpv does: every line it finds from ten seconds on must be at
  // the same time, for as long, as in the file before, and the opening line must be the first.
  test('FFmpeg reads the same times before and after (SubRip, WebVTT, SubStation)', () async {
    final ffprobe = await Process.run(Platform.isWindows ? 'where' : 'which', ['ffprobe']);
    if (ffprobe.exitCode != 0) {
      markTestSkipped('ffprobe is not on this computer');
      return;
    }
    final dir = Directory.systemTemp.createTempSync('vyse_opening_');
    addTearDown(() => dir.deleteSync(recursive: true));
    Future<List<(String, String)>> packets(String name, String content) async {
      final f = File('${dir.path}${Platform.pathSeparator}$name')..writeAsStringSync(content);
      final r = await Process.run('ffprobe', ['-v', 'error', '-show_entries', 'packet=pts_time,duration_time', '-of', 'csv=p=0', f.path], stdoutEncoding: utf8);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      return [
        for (final row in const LineSplitter().convert('${r.stdout}'))
          if (row.trim().isNotEmpty) (row.split(',')[0], row.split(',')[1]),
      ];
    }

    const vtt = 'WEBVTT\n\n00:00:03.000 --> 00:00:05.000\nEarly.\n\n00:00:14.000 --> 00:00:16.500\nKept.\n\n01:00:00.000 --> 01:00:02.000\nAn hour in.\n';
    const ass = '[Script Info]\nScriptType: v4.00+\n\n[V4+ Styles]\nFormat: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding\n'
        'Style: Default,Arial,48,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,2,1,2,20,20,30,1\n\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n'
        'Dialogue: 0,0:00:03.20,0:00:05.00,Default,,0,0,0,,Early.\nDialogue: 0,0:00:11.00,0:00:13.50,Default,,0,0,0,,Kept.\nDialogue: 0,0:20:00.00,0:20:02.00,Default,,0,0,0,,Kept too.\n';
    for (final (name, content) in [('a.srt', _srt), ('a.vtt', vtt), ('a.ass', ass)]) {
      final before = await packets('before_$name', content);
      final after = await packets('after_$name', OpeningLine.into(content));
      expect(double.parse(after.first.$1), 0.0, reason: '$name: the opening line starts at 0');
      expect(double.parse(after.first.$2), 10.0, reason: '$name: and lasts ten seconds');
      expect(after.skip(1).toList(), before.where((p) => double.parse(p.$1) >= 10).toList(), reason: '$name: every later line at the same time, for as long');
      expect(after.skip(1).where((p) => double.parse(p.$1) < 10), isEmpty, reason: name);
    }
  });
}
