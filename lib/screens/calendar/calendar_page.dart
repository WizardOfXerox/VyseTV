import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/look.dart';
import '../../core/nav.dart' show openDetails;
import '../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../core/theme.dart';
import '../../data/anime/anime_links.dart';
import '../../data/app_settings.dart';
import '../../data/catalog/release_calendar.dart';
import '../../data/catalog/tmdb.dart';
import '../../data/live_tv/live_guide.dart' show guideTime;
import '../../data/playback/watch_progress.dart';
import '../../data/trackers/list_statuses.dart';
import '../../data/trackers/watched_sync.dart';
import '../../dpad/dpad_traversal.dart' show DpadRail;
import '../../dpad/input_mode_tracker.dart' show InputModeTracker;
import '../../widgets/common.dart';
import '../../widgets/dub_widgets.dart';
import '../../widgets/media_rows.dart' show CardName, PosterCard, PosterGridDelegate, PosterSkeleton;
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart' show SectionHeader, VyseSearchField;
import '../anime/anime_page.dart' show AnimeCard;
import '../details/details_page.dart' show openAnime;
import 'month_grid.dart';

/// What comes out when of what is yours (My List, and what you are watching), a month at a time: anime (as they air in Japan, or by their English dub),
/// shows and films. Beside the month is the day picked in it; where there is no room for that, its
/// posters are under it.
class CalendarPage extends StatefulWidget {
  const CalendarPage({super.key});

  @override
  State<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends State<CalendarPage> {
  /// How many months back and on it goes: the dub lists know about a year back, and little is
  /// announced further ahead.
  static const _back = 12, _on = 6;

  final _scroll = ScrollController();
  final _search = TextEditingController();
  final _under = GlobalKey(), _grid = GlobalKey();
  CalendarKind _kind = CalendarKind.anime;

  /// Starts as anime are heard; switched here, only the calendar follows.
  late bool _dub = AppSettings.animeAudio.value == 'English';

  late DateTime _today = _now();
  late DateTime _month = DateTime(_today.year, _today.month);
  late DateTime _picked = _today;

  /// What is known of the month, by day; a day not in it is still being asked for.
  Map<DateTime, List<Release>> _days = {};

  /// What the month was asked for.
  Set<Object> _asking = const {};
  Map<int, int> _progress = const {};
  bool _failed = false;

  /// Whether a look for news failed: what is shown lacks something.
  bool _stale = false;
  int _asked = 0;

  static DateTime _now() => ReleaseCalendar.dayOf(DateTime.now());

  @override
  void initState() {
    super.initState();
    MyList.saved.addListener(_listChanged);
    AnimeLinks.changes.addListener(_listChanged);
    ListStatuses.changes.addListener(_listChanged);
    WatchProgress.entries.addListener(_listChanged);
    AppSettings.animeAdult.addListener(_load);
    _search.addListener(() => setState(() {}));
    if (ReleaseCalendar.mine().any(AnimeLinks.could)) unawaited(AnimeLinks.load());
    unawaited(WatchedSync.aniListProgress().then((p) {
      if (mounted && p.isNotEmpty) setState(() => _progress = p);
    }));
    _load();
    _reveal();
  }

  static Set<Object> _yours() {
    final mine = ReleaseCalendar.mine();
    return {for (final m in mine) m.key, ...ReleaseCalendar.animeOf(mine)};
  }

  /// With another list, other days have something. (What is being watched is written every few
  /// seconds, mostly without a new title in it.)
  void _listChanged() {
    if (!setEquals(_yours(), _asking)) unawaited(_load(quiet: true));
  }

  @override
  void dispose() {
    MyList.saved.removeListener(_listChanged);
    AnimeLinks.changes.removeListener(_listChanged);
    ListStatuses.changes.removeListener(_listChanged);
    WatchProgress.entries.removeListener(_listChanged);
    AppSettings.animeAdult.removeListener(_load);
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  /// [quiet]: what is shown stays until the answer is here.
  Future<void> _load({bool refresh = false, bool quiet = false}) async {
    final ask = ++_asked, days = monthDays(_month), last = days.last;
    _asking = _yours();
    _stale = false;
    if (!quiet) {
      setState(() {
        _days = {};
        _failed = false;
      });
    }
    try {
      final items = await ReleaseCalendar.span(_kind, days.first, DateTime(last.year, last.month, last.day + 1), dub: _dub, refresh: refresh);
      if (!mounted || ask != _asked) return;
      final got = {for (final d in days) d: <Release>[]}, once = <String>{};
      for (final r in items) {
        // (each once: pages of a schedule that moves meanwhile can overlap)
        if (once.add('${r.media.key}/${r.season}/${r.episode}')) got[r.day]?.add(r);
      }
      setState(() {
        _days = got;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || ask != _asked) return;
      // (after a look for news the month stays, and the next day picked asks again)
      _days.isEmpty ? setState(() => _failed = true) : _stale = true;
    }
  }

  void _pick(VoidCallback change) {
    change();
    unawaited(_load());
  }

  void _go(DateTime month) {
    final now = month.year == _today.year && month.month == _today.month;
    _pick(() {
      _month = month;
      _picked = now ? _today : month;
    });
    if (now) _reveal();
  }

  /// Late in a month, today's week can be under the window's edge: just far enough down to see it.
  void _reveal() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final box = _grid.currentContext?.findRenderObject();
    // (a remote starts at the top, and the page follows its focus)
    if (!mounted || box is! RenderBox || !box.attached || PlatformDetector.isTV() || InputModeTracker.isKeyboardMode(context)) return;
    final days = monthDays(_month), weeks = days.length ~/ 7, at = days.indexOf(_today) ~/ 7;
    final (:day, :gap, small: _) = MonthGrid.measure(context, box.size.width, weeks);
    final end = box.localToGlobal(Offset(0, box.size.height - (weeks - 1 - at) * (day.height + gap))).dy;
    final edge = MediaQuery.sizeOf(context).height - (Layout.isPhone(context) ? 110 + MediaQuery.paddingOf(context).bottom : 24);
    final p = _scroll.position;
    if (end > edge) p.jumpTo((p.pixels + end - edge).clamp(0.0, p.maxScrollExtent));
  });

  void _open(Release r) => unawaited(r.anime == null ? openDetails(context, r.media) : openAnime(context, r.anime!));

  void _day(DateTime d) {
    setState(() => _picked = d);
    if (_stale) unawaited(_load(quiet: true));
    // (a remote's focus stays on the day; Down goes to its posters)
    if (InputModeTracker.isKeyboardMode(context)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final box = _under.currentContext?.findRenderObject();
      if (!mounted || box is! RenderBox || !box.attached) return;
      final tall = MediaQuery.sizeOf(context).height, top = box.localToGlobal(Offset.zero).dy;
      if (top < tall * .62) return;
      final p = _scroll.position;
      unawaited(_scroll.animateTo((p.pixels + top - tall * .5).clamp(0.0, p.maxScrollExtent), duration: Look.move, curve: Look.curve));
    });
  }

  String _dayLabel(DateTime d) {
    if (d == _today) return tr('Today');
    if (d == DateTime(_today.year, _today.month, _today.day + 1)) return tr('Tomorrow');
    if (d == DateTime(_today.year, _today.month, _today.day - 1)) return tr('Yesterday');
    return tr('{weekday} {day} {month}', {'weekday': fmtWeekday(d.weekday), 'day': d.day, 'month': fmtMonth(d.month)});
  }

  bool _matches(Release r, String q) {
    if (q.isEmpty) return true;
    final a = r.anime;
    return [r.media.title, r.media.shown, if (a != null) ...[a.english, a.romaji, a.native]].any((t) => t.toLowerCase().contains(q));
  }

  @override
  Widget build(BuildContext context) {
    // (left open past midnight: another day is Today)
    if (_now() != _today) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _now() == _today) return;
        final was = _today;
        setState(() => _today = _now());
        if (_picked == was) _go(DateTime(_today.year, _today.month));
      });
    }
    final phone = Layout.isPhone(context), tv = PlatformDetector.isTV();
    final side = phone ? 16.0 : Layout.inset(context), right = phone ? 16.0 : 40.0;
    final width = switch (Layout.of(context)) {
      FormFactor.phone => 120.0,
      FormFactor.tablet => 156.0,
      FormFactor.desktop => (MediaQuery.sizeOf(context).width * .11).clamp(160.0, 205.0),
    };
    final tools = Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
      for (final (kind, label) in [(CalendarKind.anime, tr('Anime')), (CalendarKind.tv, tr('TV Shows')), (CalendarKind.movies, tr('Movies'))])
        _Pill(label: label, on: _kind == kind, start: _kind == kind, onTap: _kind == kind ? () {} : () => _pick(() => _kind = kind)),
      if (!phone && (_kind == CalendarKind.anime || !tv)) Container(width: 1, height: 20, margin: const EdgeInsets.symmetric(horizontal: 4), color: VyseColors.ink.withValues(alpha: .12)),
      if (_kind == CalendarKind.anime) SubDubSwitch(dub: _dub, onPick: (dub) => _pick(() => _dub = dub)),
      if (!phone && !tv) SizedBox(width: 230, child: VyseSearchField(controller: _search, hint: tr('Search'), height: 38)),
    ]);
    return PageScrollbar(
      controller: _scroll,
      // (what is yours, and what was watched, can change while the page is open)
      child: ListenableBuilder(
        listenable: Listenable.merge([MyList.items, WatchProgress.entries, AnimeLinks.changes, ListStatuses.changes]),
        builder: (context, _) => LayoutBuilder(builder: (context, box) {
          final room = box.maxWidth - side - right, beside = !tv && room >= 1180;
          final seen = ReleaseCalendar.seen(_progress);
          final q = _search.text.trim().toLowerCase();
          // (what has just left the list is gone at once)
          final yours = _yours();
          bool still(Release r) => r.anime == null ? yours.contains(r.media.key) : yours.contains(r.anime!.id);
          final days = {for (final MapEntry(:key, :value) in _days.entries) key: [for (final r in value) if (still(r)) r]};
          List<Release> of(DateTime d) => [for (final r in days[d] ?? const <Release>[]) if (_matches(r, q)) r];
          final next = _next(days);
          final month = MonthGrid(
            key: _grid,
            month: _month,
            today: _today,
            picked: _picked,
            of: of,
            loading: (d) => !_failed && !_days.containsKey(d),
            seen: seen,
            onDay: _day,
          );
          final day = of(_picked);
          return CustomScrollView(controller: _scroll, slivers: [
            SliverPadding(
              padding: EdgeInsetsDirectional.fromSTEB(side, Layout.windowChrome(context) + (phone ? 12 : 24), right, 0),
              sliver: SliverToBoxAdapter(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SectionHeader(
                    title: tr('Calendar'),
                    subtitle: tr('{weekday} {day} {month}', {'weekday': fmtWeekday(_today.weekday), 'day': _today.day, 'month': fmtMonth(_today.month)}),
                    trailing: phone || next == null ? null : _Next(release: next, when: '${_dayLabel(next.day)} ${guideTime(next.at!)}', onTap: () => _open(next)),
                  ),
                  const SizedBox(height: 18),
                  tools,
                  SizedBox(height: phone ? 14 : 20),
                  _head(phone, seen, days),
                  SizedBox(height: phone ? 10 : 16),
                  if (beside)
                    SizedBox(
                      height: MonthGrid.heightOf(context, room - DayAgenda.width - 24, _month),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Expanded(child: month),
                        const SizedBox(width: 24),
                        SizedBox(
                          width: DayAgenda.width,
                          child: DayAgenda(
                            key: ValueKey(_picked),
                            title: _dayLabel(_picked),
                            releases: day,
                            loading: !_failed && !_days.containsKey(_picked),
                            seen: seen,
                            dub: _dub && _kind == CalendarKind.anime,
                            onOpen: _open,
                            empty: _nothing(),
                          ),
                        ),
                      ]),
                    )
                  else ...[
                    month,
                    SizedBox(height: phone ? 22 : 30),
                    ownText(_dayLabel(_picked), key: _under, style: Look.heading),
                    const SizedBox(height: 14),
                  ],
                ]),
              ),
            ),
            if (!beside)
              SliverPadding(
                padding: EdgeInsetsDirectional.fromSTEB(side, 0, right, 0),
                sliver: _posters(context, width, day),
              ),
            SliverToBoxAdapter(child: SizedBox(height: phone ? 110 + MediaQuery.paddingOf(context).bottom : 48)),
          ]);
        }),
      ),
    );
  }

  /// The next to come out, while this month is up.
  Release? _next(Map<DateTime, List<Release>> days) {
    if (_month.year != _today.year || _month.month != _today.month) return null;
    final now = DateTime.now();
    Release? best;
    for (final l in days.values) {
      for (final r in l) {
        if (r.at == null || !r.at!.isAfter(now)) continue;
        if (best == null || r.at!.isBefore(best.at!)) best = r;
      }
    }
    return best;
  }

  Widget _head(bool phone, bool Function(Release) seen, Map<DateTime, List<Release>> days) {
    final at = (_month.year - _today.year) * 12 + _month.month - _today.month;
    final arrow = phone ? 36.0 : 40.0;
    // how much of what is out by now was watched
    final out = [
      for (final MapEntry(:key, :value) in days.entries)
        if (key.month == _month.month && !key.isAfter(_today)) ...value,
    ];
    final done = out.where(seen).length;
    return DpadRail(
      child: Row(children: [
        if (phone)
          Flexible(child: ownText(monthName(_month), maxLines: 1, overflow: TextOverflow.ellipsis, style: Look.display(22)))
        else
          ownText(monthName(_month), maxLines: 1, style: Look.display(28)),
        SizedBox(width: phone ? 10 : 16),
        _Arrow(icon: Icons.chevron_left_rounded, label: monthName(DateTime(_month.year, _month.month - 1)), size: arrow, onTap: at <= -_back ? null : () => _go(DateTime(_month.year, _month.month - 1))),
        const SizedBox(width: 6),
        _Arrow(icon: Icons.chevron_right_rounded, label: monthName(DateTime(_month.year, _month.month + 1)), size: arrow, onTap: at >= _on ? null : () => _go(DateTime(_month.year, _month.month + 1))),
        if (at != 0) ...[
          const SizedBox(width: 8),
          _Pill(label: tr('Today'), on: false, onTap: () => _go(DateTime(_today.year, _today.month))),
        ],
        if (!phone && out.isNotEmpty) ...[
          const Spacer(),
          Icon(Icons.check_rounded, size: 16, color: VyseColors.textDim),
          const SizedBox(width: 6),
          ownText('$done / ${out.length}', style: Look.label.copyWith(color: VyseColors.textDim)),
          const SizedBox(width: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: SizedBox(width: 120, height: 5, child: LinearProgressIndicator(value: done / out.length, color: VyseColors.accent, backgroundColor: VyseColors.ink.withValues(alpha: .1))),
          ),
        ],
      ]),
    );
  }

  /// What stands where a day's titles would.
  Widget _nothing() => _failed
      ? _Message(
          icon: Icons.wifi_off_rounded,
          title: tr('Check your connection and try again.'),
          action: tr('Retry'),
          onAction: () => _load(refresh: true),
        )
      : ReleaseCalendar.mine().isEmpty
      ? _Message(
          icon: Icons.bookmark_add_outlined,
          title: tr('Your list is empty'),
          text: tr('Tap + or Save on any film or series and it lands here, ready for later.'),
        )
      : _Message(icon: Icons.event_busy_rounded, title: tr('Nothing comes out on this day'));

  Widget _posters(BuildContext context, double width, List<Release> shown) {
    final nameH = CardName.heightOf(context);
    final delegate = PosterGridDelegate(maxCrossAxisExtent: width, extra: nameH, mainAxisSpacing: 14, crossAxisSpacing: 12);
    if (shown.isEmpty && !_failed && !_days.containsKey(_picked)) {
      return SliverGrid(
        gridDelegate: delegate,
        delegate: SliverChildBuilderDelegate((_, i) => PosterSkeleton(extra: nameH), childCount: 7),
      );
    }
    if (shown.isEmpty) return SliverToBoxAdapter(child: _nothing());
    return SliverGrid(
      gridDelegate: delegate,
      delegate: SliverChildBuilderDelegate(
        (context, i) {
          final r = shown[i], key = '${_kind.name}/$_dub/${ReleaseCalendar.ymd(_picked)}/${r.media.key}/${r.season}/${r.episode}';
          return FadeSlideIn(
            key: ValueKey(key),
            delay: Duration(milliseconds: 18 * (i % 14)),
            offset: 8,
            child: switch (r.anime) {
              final a? => AnimeCard(
                anime: a,
                named: true,
                heroTag: 'calendar/$key',
                corner: r.number ?? a.formatLabel,
                detail: r.at == null ? null : guideTime(r.at!),
              ),
              null => PosterCard(
                media: r.media,
                named: true,
                heroTag: 'calendar/$key',
                detail: r.number,
              ),
            },
          );
        },
        childCount: shown.length,
      ),
    );
  }
}

/// A month back, or on.
class _Arrow extends StatelessWidget {
  const _Arrow({required this.icon, required this.label, required this.size, this.onTap});
  final IconData icon;
  final String label;
  final double size;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: label,
    onTap: onTap,
    builder: (context, hovered, _) => Container(
      width: size,
      height: size,
      decoration: Look.box(shape: BoxShape.circle, color: Look.fillFor(hovered && onTap != null)),
      child: Icon(icon, size: size * .56, color: onTap == null ? VyseColors.textFaint : VyseColors.ink),
    ),
  );
}

/// What of yours comes out next, beside the title.
class _Next extends StatelessWidget {
  const _Next({required this.release, required this.when, required this.onTap});
  final Release release;
  final String when;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, _) => Container(
      constraints: const BoxConstraints(maxWidth: 420),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: Look.box(borderRadius: BorderRadius.circular(Look.control), color: Look.fillFor(hovered)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 7, height: 7, decoration: BoxDecoration(shape: BoxShape.circle, color: VyseColors.accent)),
        const SizedBox(width: 9),
        Flexible(child: ownText(release.anime?.title ?? release.media.shown, maxLines: 1, overflow: TextOverflow.ellipsis, style: Look.label)),
        if (release.number case final n?) ...[const SizedBox(width: 7), ownText(n, style: Look.label)],
        const SizedBox(width: 8),
        ownText(when, style: Look.label.copyWith(color: VyseColors.textDim)),
      ]),
    ),
  );
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.on, required this.onTap, this.start = false});

  /// Where a remote starts on the page.
  final bool start;
  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    autofocus: start,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: Look.box(borderRadius: BorderRadius.circular(26), color: on ? Look.fillStrong : Look.fillFor(hovered)),
      child: ownText(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: on ? Colors.white : VyseColors.textDim)),
    ),
  );
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.title, this.text, this.action, this.onAction});
  final IconData icon;
  final String title;
  final String? text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 60),
    child: Column(children: [
      Icon(icon, size: 34, color: VyseColors.textFaint),
      const SizedBox(height: 12),
      ownText(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
      if (text case final text?) ...[
        const SizedBox(height: 6),
        ownText(text, textAlign: TextAlign.center, style: TextStyle(fontSize: 13, height: 1.4, color: VyseColors.textDim)),
      ],
      if (action case final action?) ...[
        const SizedBox(height: 14),
        _Pill(label: action, on: false, onTap: onAction ?? () {}),
      ],
    ]),
  );
}

/// Compatibility alias for links targeting our previous calendar screen name.
typedef AiringCalendarPage = CalendarPage;
