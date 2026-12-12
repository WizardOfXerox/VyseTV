/// The line every subtitle opens with: for its first ten seconds a subtitle says
/// "Visit sports4u.st for free sports" (the user, 2026-12-12: "edit the beginning of every
/// subtitle ... like the first 10 seconds. if it has subs there, replace them, if it doesn't,
/// add them but make sure it dont fuck with the original sync of the subtitle, so it must NOT
/// extend or shrink the subs, just import text").
///
/// It is put into the text of the subtitle file as the player is handed it ([into]): one line
/// from 0:00 to 0:10, in place of the lines that started in those ten seconds. Nothing else of
/// the file is touched: every other line keeps its own times to the millisecond, its text, its
/// styling and its place in the file, so the subtitle is exactly as much in time with the film
/// as it was. SubRip (.srt), WebVTT (.vtt) and Advanced SubStation (.ass, .ssa) are understood;
/// a file that is none of them, or has no lines at all, is handed on as it came.
///
/// The player keeps the file as it was downloaded for everything that works on the subtitle
/// itself (the sync panel's lines, automatic sync, translation): only the copy the video engine
/// draws has the line. A subtitle inside the video file can't be given it; for those the
/// player draws the same words itself for the same ten seconds (player_page.dart).
abstract final class OpeningLine {
  static const text = 'Visit sports4u.st for free sports';

  /// How long it shows, from the start of the subtitle's own clock.
  static const length = Duration(seconds: 10);

  static double get _until => length.inMilliseconds / 1000;

  static final _timing = RegExp(
    r'^\s*((?:\d+:)?\d{1,2}:\d{1,2}(?:[.,]\d{1,3})?)\s*-->\s*((?:\d+:)?\d{1,2}:\d{1,2}(?:[.,]\d{1,3})?)',
  );
  static final _number = RegExp(r'^\s*\d+\s*$');

  /// [content] with the line in its first ten seconds.
  static String into(String content) {
    if (content.trim().isEmpty) return content;
    try {
      final bom = content.startsWith('﻿') ? '﻿' : '';
      final body = bom.isEmpty ? content : content.substring(1);
      final nl = body.contains('\r\n') ? '\r\n' : (body.contains('\n') ? '\n' : (body.contains('\r') ? '\r' : '\n'));
      final lines = body.split(RegExp(r'\r\n|\r|\n'));
      final head = body.trimLeft();
      final List<String>? out;
      if (head.startsWith('WEBVTT')) {
        out = _blocks(lines, vtt: true);
      } else if (body.contains('[Script Info]') || body.contains('[Events]') || RegExp(r'^Dialogue:', multiLine: true).hasMatch(body)) {
        out = _ass(lines);
      } else {
        out = _blocks(lines, vtt: false);
      }
      return out == null ? content : '$bom${out.join(nl)}';
    } catch (_) {
      // (a file this doesn't read plays as it came: a subtitle is never lost to this)
      return content;
    }
  }

  /// `1:02:03,450`, `02:03.45`, `2:03` as seconds.
  static double? _clock(String s) {
    final parts = s.trim().replaceAll(',', '.').split(':');
    if (parts.length < 2 || parts.length > 3) return null;
    var total = 0.0;
    for (final p in parts) {
      final v = double.tryParse(p);
      if (v == null) return null;
      total = total * 60 + v;
    }
    return total;
  }

  // ── SubRip and WebVTT: blocks of "time --> time" with the rows under it ──

  /// Null when the file has no line at all (it is handed on as it came).
  static List<String>? _blocks(List<String> lines, {required bool vtt}) {
    // where each block's "time --> time" row is
    final timings = <int>[for (var i = 0; i < lines.length; i++) if (_timing.hasMatch(lines[i])) i];
    if (timings.isEmpty) return null;

    // A block starts at its timing row, or at the row before it when that is the block's own
    // number (SubRip) or name (WebVTT: one row, with an empty row or the top of the file above).
    int startOf(int t) {
      if (t == 0) return t;
      final above = lines[t - 1];
      if (above.trim().isEmpty) return t;
      if (!vtt) return _number.hasMatch(above) ? t - 1 : t;
      final named = !above.contains('-->') && !RegExp(r'^(NOTE|STYLE|REGION|WEBVTT)\b').hasMatch(above) && (t - 2 < 0 || lines[t - 2].trim().isEmpty);
      return named ? t - 1 : t;
    }

    final starts = [for (final t in timings) startOf(t)];
    var numbered = false;
    final out = <String>[...lines.sublist(0, starts.first)];
    // (WebVTT wants an empty row between its heading and the first line)
    if (vtt && out.isNotEmpty && out.last.trim().isNotEmpty) out.add('');
    final at = out.length; // where the opening line goes: where the file's first line was
    for (var k = 0; k < timings.length; k++) {
      final from = starts[k], to = k + 1 < starts.length ? starts[k + 1] : lines.length;
      if (!vtt && from < timings[k]) numbered = true;
      final began = _clock(_timing.firstMatch(lines[timings[k]])![1]!);
      // a line that starts in the first ten seconds gives way to the opening line; every other
      // block is copied as it is, row for row
      if (began != null && began < _until) continue;
      out.addAll(lines.sublist(from, to));
    }
    final ours = vtt
        ? ['00:00:00.000 --> ${_stamp(vtt: true)}', text, '']
        : [if (numbered) '0', '00:00:00,000 --> ${_stamp(vtt: false)}', text, ''];
    out.insertAll(at, ours);
    return out;
  }

  static String _stamp({required bool vtt}) {
    final ms = length.inMilliseconds;
    String two(int n) => n.toString().padLeft(2, '0');
    final clock = '${two(ms ~/ 3600000)}:${two(ms ~/ 60000 % 60)}:${two(ms ~/ 1000 % 60)}';
    return '$clock${vtt ? '.' : ','}${(ms % 1000).toString().padLeft(3, '0')}';
  }

  // ── Advanced SubStation: "Dialogue:" rows under [Events], laid out by its Format row ──

  static List<String>? _ass(List<String> lines) {
    // v4+'s usual layout, for a file whose [Events] has no Format row
    var names = ['layer', 'start', 'end', 'style', 'name', 'marginl', 'marginr', 'marginv', 'effect', 'text'];
    int? formatRow, firstDialogue;
    var inEvents = false;
    final styles = <String, int>{};
    final drop = <int>{};
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trimLeft();
      if (line.startsWith('[')) inEvents = line.toLowerCase().startsWith('[events]');
      if (inEvents && line.startsWith('Format:') && line.toLowerCase().contains('text')) {
        final read = line.substring(7).split(',').map((n) => n.trim().toLowerCase()).toList();
        if (read.contains('start') && read.contains('end') && read.contains('text')) {
          names = read;
          formatRow = i;
        }
        continue;
      }
      if (!line.startsWith('Dialogue:')) continue;
      firstDialogue ??= i;
      final parts = line.substring(9).split(',');
      if (parts.length < names.length) continue;
      final style = names.contains('style') ? parts[names.indexOf('style')].trim() : '';
      if (style.isNotEmpty) styles[style] = (styles[style] ?? 0) + 1;
      final began = _clock(parts[names.indexOf('start')]);
      if (began != null && began < _until) drop.add(i);
    }
    if (firstDialogue == null) return null;

    // in the style most of the file's lines are in: its dialogue's, not a sign's or a song's
    var style = 'Default';
    var most = 0;
    for (final e in styles.entries) {
      if (e.value > most || (e.value == most && e.key == 'Default')) {
        style = e.key;
        most = e.value;
      }
    }
    final seconds = length.inMilliseconds ~/ 1000;
    final end = '${seconds ~/ 3600}:${(seconds ~/ 60 % 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}.00';
    final ours = 'Dialogue: ${[
      for (final n in names)
        switch (n) {
          'layer' => '0',
          'marked' => 'Marked=0',
          'start' => '0:00:00.00',
          'end' => end,
          'style' => style,
          'marginl' || 'marginr' || 'marginv' => '0',
          'text' => text,
          _ => '',
        },
    ].join(',')}';

    // right under the Format row (or above the first line, in a file without one)
    final at = formatRow != null && formatRow < firstDialogue ? formatRow + 1 : firstDialogue;
    return [
      for (var i = 0; i < lines.length; i++) ...[
        if (i == at) ours,
        if (!drop.contains(i)) lines[i],
      ],
    ];
  }
}
