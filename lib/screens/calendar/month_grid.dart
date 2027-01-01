import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/lang.dart';
import '../../core/look.dart';
import '../../core/theme.dart';
import '../../data/catalog/release_calendar.dart';
import '../../data/live_tv/live_guide.dart' show guideTime;
import '../../widgets/common.dart';
import '../../widgets/section_chrome.dart' show NetImage;
import '../details/details_page.dart' show animeColor;

/// December 2026
String monthName(DateTime d) => switch (d.month) {
  1 => tr('January {year}', {'year': d.year}),
  2 => tr('February {year}', {'year': d.year}),
  3 => tr('March {year}', {'year': d.year}),
  4 => tr('April {year}', {'year': d.year}),
  5 => tr('May {year}', {'year': d.year}),
  6 => tr('June {year}', {'year': d.year}),
  7 => tr('July {year}', {'year': d.year}),
  8 => tr('August {year}', {'year': d.year}),
  9 => tr('September {year}', {'year': d.year}),
  10 => tr('October {year}', {'year': d.year}),
  11 => tr('November {year}', {'year': d.year}),
  _ => tr('December {year}', {'year': d.year}),
};

/// The days a month's page has: whole weeks, from the Monday on or before its first day.
List<DateTime> monthDays(DateTime month) {
  final first = DateTime(month.year, month.month);
  final lead = first.weekday - 1, length = DateTime(month.year, month.month + 1, 0).day;
  return [for (var i = 0; i < ((lead + length) / 7).ceil() * 7; i++) DateTime(month.year, month.month, 1 - lead + i)];
}

/// A month: a tile a day, with the covers of what comes out on it fanned out like a hand of cards,
/// in the colour of the first of them. The day's own list is beside the month (DayAgenda), or
/// under it.
class MonthGrid extends StatelessWidget {
  const MonthGrid({
    super.key,
    required this.month,
    required this.today,
    required this.picked,
    required this.of,
    required this.loading,
    required this.seen,
    required this.onDay,
  });

  final DateTime month;
  final DateTime today;
  final DateTime picked;
  final List<Release> Function(DateTime day) of;

  /// Whether a day is still being asked for.
  final bool Function(DateTime day) loading;
  final bool Function(Release) seen;
  final ValueChanged<DateTime> onDay;

  static const _names = 22.0, _namesSmall = 18.0;

  /// The size of a day, and the room between two, in a month [width] wide.
  static ({Size day, double gap, bool small}) measure(BuildContext context, double width, int weeks) {
    // (a phone, and a TV's few points: no room for a name)
    final small = width < 760, gap = small ? 4.0 : 8.0;
    final w = (width - gap * 6) / 7;
    // (a window's height holds the whole month, with what is above it)
    final fits = (MediaQuery.sizeOf(context).height - 318) / weeks - gap;
    return (day: Size(w, small ? (w * 1.25).clamp(54.0, 92.0) : (w * .82).clamp(96.0, fits.clamp(96.0, 176.0))), gap: gap, small: small);
  }

  /// How tall a month [width] wide is.
  static double heightOf(BuildContext context, double width, DateTime month) {
    final weeks = monthDays(month).length ~/ 7, m = measure(context, width, weeks);
    return (m.small ? _namesSmall : _names) + weeks * (m.day.height + m.gap);
  }

  @override
  Widget build(BuildContext context) {
    final days = monthDays(month);
    return LayoutBuilder(builder: (context, c) {
      final (:day, :gap, :small) = measure(context, c.maxWidth, days.length ~/ 7);
      return Column(children: [
        SizedBox(
          height: small ? _namesSmall : _names,
          child: Row(children: [
            for (var i = 0; i < 7; i++) ...[
              if (i > 0) SizedBox(width: gap),
              Expanded(
                child: Padding(
                  padding: EdgeInsetsDirectional.only(start: small ? 4 : 11),
                  child: ownText(
                    fmtWeekday(i + 1),
                    maxLines: 1,
                    style: TextStyle(fontSize: small ? 11 : 12.5, fontWeight: FontWeight.w700, color: i + 1 == today.weekday ? VyseColors.accent : VyseColors.textFaint),
                  ),
                ),
              ),
            ],
          ]),
        ),
        for (var w = 0; w < days.length; w += 7) ...[
          SizedBox(height: gap),
          SizedBox(
            height: day.height,
            child: Row(children: [
              for (var i = w; i < w + 7; i++) ...[
                if (i > w) SizedBox(width: gap),
                Expanded(
                  child: _Day(
                    key: ValueKey(ReleaseCalendar.ymd(days[i])),
                    day: days[i],
                    inside: days[i].month == month.month,
                    today: days[i] == today,
                    past: days[i].isBefore(today),
                    picked: days[i] == picked,
                    releases: of(days[i]),
                    loading: loading(days[i]),
                    seen: seen,
                    small: small,
                    size: day,
                    onTap: () => onDay(days[i]),
                  ),
                ),
              ],
            ]),
          ),
        ],
      ]);
    });
  }
}

/// A title's own colour, for what stands behind its cover: AniList says one, TMDB doesn't.
Color _tint(Release r) => (r.anime == null ? null : animeColor(r.anime!)) ?? VyseColors.ink.withValues(alpha: .34);

String? _cover(Release r) => switch (r.anime) {
  final a? => a.coverSmall ?? a.cover,
  null => r.media.poster('w185'),
};

class _Day extends StatelessWidget {
  const _Day({
    super.key,
    required this.day,
    required this.inside,
    required this.today,
    required this.past,
    required this.picked,
    required this.releases,
    required this.loading,
    required this.seen,
    required this.small,
    required this.size,
    required this.onTap,
  });

  final DateTime day;
  final bool inside, today, past, picked, loading, small;
  final List<Release> releases;
  final bool Function(Release) seen;
  final Size size;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(small ? 12 : Look.card);
    // what is still to be watched is on top
    final left = [for (final r in releases) if (!seen(r)) r];
    final hand = [...left, for (final r in releases) if (seen(r)) r];
    final done = releases.isNotEmpty && left.isEmpty;
    final face = hand.firstOrNull;
    final tint = face == null ? null : _tint(face);
    return Opacity(
      opacity: inside ? 1 : .36,
      child: Pressable(
        onTap: onTap,
        focusRadius: small ? 12 : Look.card,
        builder: (context, hovered, _) => AnimatedContainer(
          duration: Look.quick,
          clipBehavior: Clip.antiAlias,
          foregroundDecoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(color: picked ? VyseColors.accent : Colors.transparent, width: small ? 1.5 : 2),
          ),
          decoration: BoxDecoration(
            borderRadius: radius,
            color: tint != null ? null : VyseColors.ink.withValues(alpha: hovered || loading ? .07 : .03),
            gradient: tint == null
                ? null
                : LinearGradient(
                    begin: AlignmentDirectional.topEnd,
                    end: AlignmentDirectional.bottomStart,
                    colors: [tint.withValues(alpha: tint.a * ((done ? .16 : .42) + (hovered ? .1 : 0))), VyseColors.ink.withValues(alpha: hovered ? .09 : .05)],
                  ),
          ),
          child: Stack(children: [
            if (hand.isNotEmpty) _hand(hand, hovered || picked),
            PositionedDirectional(top: small ? 5 : 9, start: small ? 5 : 11, child: _number(face != null)),
            if (face != null)
              PositionedDirectional(
                start: small ? 6 : 11,
                end: small ? null : 10,
                bottom: small ? 5 : 8,
                child: small ? _count(left.length, done) : _name(face, hand.length, done),
              ),
          ]),
        ),
      ),
    );
  }

  /// The covers, at the far side: up to three, the first in front. They spread when pointed at.
  Widget _hand(List<Release> hand, bool open) {
    final n = hand.length.clamp(1, size.width < 60 ? 2 : 3);
    final h = small ? size.height * .6 : size.height - 46, w = h / 1.45;
    final step = (small ? 5.0 : 13.0) + (open && n > 1 ? (small ? 1.5 : 6) : 0);
    return PositionedDirectional(
      top: small ? null : 9,
      bottom: small ? 6 : null,
      end: small ? 5 : 11,
      width: w + (n - 1) * 20,
      height: h,
      child: Stack(clipBehavior: Clip.none, children: [
        for (var i = n - 1; i >= 0; i--)
          AnimatedPositionedDirectional(
            duration: Look.move,
            curve: Look.curve,
            key: ValueKey('${hand[i].media.key}/${hand[i].season}/${hand[i].episode}'),
            top: i * (small ? 2.0 : 4.0),
            end: i * step,
            width: w,
            height: h - i * (small ? 4 : 8),
            child: AnimatedRotation(
              duration: Look.move,
              curve: Look.curve,
              turns: open ? -i * .012 : -i * .006,
              child: Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(small ? 5 : 8),
                  color: VyseColors.surface,
                  boxShadow: const [BoxShadow(color: Color(0x73000000), blurRadius: 7, offset: Offset(-1, 2))],
                ),
                foregroundDecoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(small ? 5 : 8),
                  color: Colors.black.withValues(alpha: seen(hand[i]) ? .58 : i * .22),
                ),
                child: _cover(hand[i]) == null ? null : NetImage(url: _cover(hand[i]), fallback: Icons.movie_outlined),
              ),
            ),
          ),
        if (seen(hand.first))
          PositionedDirectional(
            end: 0,
            width: w,
            top: 0,
            height: h,
            child: Center(child: Icon(Icons.check_rounded, size: small ? 15 : 24, color: Colors.white)),
          ),
      ]),
    );
  }

  Widget _number(bool taken) {
    final box = small ? 19.0 : 28.0;
    return Container(
      width: today ? box : null,
      height: box,
      alignment: today ? Alignment.center : AlignmentDirectional.centerStart,
      decoration: today ? BoxDecoration(shape: BoxShape.circle, color: VyseColors.accent) : null,
      child: ownText(
        '${day.day}',
        style: TextStyle(
          fontSize: small ? 12 : (today ? 14.5 : 19),
          fontWeight: FontWeight.w800,
          color: today ? Colors.black : (taken && !past ? VyseColors.ink : VyseColors.textDim),
        ),
      ),
    );
  }

  /// How many are still to be watched.
  Widget _count(int left, bool done) => done || left < 2
      ? const SizedBox.shrink()
      : ownText('$left', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: VyseColors.ink.withValues(alpha: .9)));

  /// The one in front, and how many are behind it.
  Widget _name(Release r, int n, bool done) {
    final color = done ? VyseColors.textDim : VyseColors.ink;
    return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
      if (r.last && !done) ...[const Padding(padding: EdgeInsets.only(bottom: 1), child: Icon(Icons.flag_rounded, size: 13, color: Color(0xFF8FC2FF))), const SizedBox(width: 4)],
      Expanded(
        child: ownText(
          r.anime?.title ?? r.media.shown,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, height: 1.25, fontWeight: done ? FontWeight.w600 : FontWeight.w700, color: color),
        ),
      ),
      if (n > 1) ...[
        const SizedBox(width: 6),
        ownText('+${n - 1}', style: TextStyle(fontSize: 11.5, height: 1.25, fontWeight: FontWeight.w700, color: VyseColors.textDim)),
      ],
    ]);
  }
}

/// The picked day beside the month: what comes out on it down a line of the hours.
class DayAgenda extends StatelessWidget {
  const DayAgenda({
    super.key,
    required this.title,
    required this.releases,
    required this.loading,
    required this.seen,
    required this.dub,
    required this.onOpen,
    this.empty,
  });

  final String title;
  final List<Release> releases;
  final bool loading;
  final bool Function(Release) seen;

  final bool dub;
  final ValueChanged<Release> onOpen;

  /// What stands there with nothing to show.
  final Widget? empty;

  static const width = 316.0;

  @override
  Widget build(BuildContext context) => Container(
    decoration: Look.box(borderRadius: BorderRadius.circular(Look.panel), color: VyseColors.ink.withValues(alpha: .045)),
    clipBehavior: Clip.antiAlias,
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
        child: Row(children: [
          Expanded(child: ownText(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Look.heading)),
          if (releases.isNotEmpty) ownText('${releases.length}', style: Look.label.copyWith(color: VyseColors.textDim)),
        ]),
      ),
      Expanded(
        child: releases.isEmpty
            ? (loading ? const SizedBox.shrink() : Center(child: SingleChildScrollView(child: empty)))
            : ListView.builder(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
                itemCount: releases.length,
                itemBuilder: (context, i) => AgendaRow(
                  release: releases[i],
                  seen: seen(releases[i]),
                  dub: dub,
                  // (one time is said once)
                  time: releases[i].at != null && (i == 0 || releases[i - 1].at != releases[i].at),
                  onTap: () => onOpen(releases[i]),
                ),
              ),
      ),
    ]),
  );
}

class AgendaRow extends StatelessWidget {
  const AgendaRow({super.key, required this.release, required this.seen, required this.dub, required this.time, required this.onTap});
  final Release release;
  final bool seen, dub, time;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final r = release;
    final out = r.at == null || !r.at!.isAfter(DateTime.now());
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (time)
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(10, 8, 10, 4),
          child: Row(children: [
            Container(width: 7, height: 7, decoration: BoxDecoration(shape: BoxShape.circle, color: out ? VyseColors.textFaint : VyseColors.accent)),
            const SizedBox(width: 8),
            ownText(guideTime(r.at!), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: out ? VyseColors.textDim : VyseColors.accent)),
            const SizedBox(width: 10),
            Expanded(child: Container(height: 1, color: VyseColors.ink.withValues(alpha: .08))),
          ]),
        ),
      Pressable(
        onTap: onTap,
        builder: (context, hovered, _) => Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(Look.control), color: hovered ? Look.fillHover : null),
          child: Row(children: [
            Container(
              width: 48,
              height: 70,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(9), color: _tint(r).withValues(alpha: .2)),
              foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(9), color: Colors.black.withValues(alpha: seen ? .5 : 0)),
              child: _cover(r) == null ? null : NetImage(url: _cover(r), fallback: Icons.movie_outlined),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                ownText(
                  r.anime?.title ?? r.media.shown,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13.5, height: 1.25, fontWeight: FontWeight.w700, color: seen ? VyseColors.textDim : VyseColors.ink),
                ),
                const SizedBox(height: 5),
                Row(children: [
                  if (dub) ...[Icon(Icons.mic_rounded, size: 13, color: seen ? VyseColors.textFaint : VyseColors.accent), const SizedBox(width: 4)],
                  Flexible(
                    child: ownText(
                      r.number ?? r.anime?.formatLabel ?? tr('Movie'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: VyseColors.textDim),
                    ),
                  ),
                  if (r.last) ...[const SizedBox(width: 6), const Icon(Icons.flag_rounded, size: 14, color: Color(0xFF8FC2FF))],
                ]),
              ]),
            ),
            if (seen) ...[const SizedBox(width: 8), Icon(Icons.check_circle_rounded, size: 19, color: VyseColors.textDim)],
          ]),
        ),
      ),
    ]);
  }
}
