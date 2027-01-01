import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/catalog/airing_calendar.dart';
import '../../widgets/ambient.dart';
import '../../widgets/section_chrome.dart' show NetImage, pageBottom, pageRight;
import '../details/details_page.dart';
import '../player/player_page.dart' show PlayerEpisode, openPlayer;

/// Upcoming episodes calendar for tracked TV shows in My List and Continue Watching.
/// Ported from NuvioTV's `CalendarScreen.kt`.
class AiringCalendarPage extends StatefulWidget {
  const AiringCalendarPage({super.key});

  @override
  State<AiringCalendarPage> createState() => _AiringCalendarPageState();
}

class _AiringCalendarPageState extends State<AiringCalendarPage> {
  late Future<List<CalendarDayBucket>> _future = loadAiringCalendar();
  bool _monthView = false;
  late int _year = DateTime.now().year;
  late int _month = DateTime.now().month;
  DateTime? _selectedDay;

  static const _months = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];
  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  String _fmtDate(DateTime d) {
    final today = dateOnly(DateTime.now());
    final dd = dateOnly(d);
    if (dd == today) return tr('Today');
    if (dd == today.add(const Duration(days: 1))) return tr('Tomorrow');
    if (dd == today.subtract(const Duration(days: 1))) return tr('Yesterday');
    return '${_months[d.month - 1]} ${d.day}, ${d.year}';
  }

  void _shiftMonth(int delta) {
    var m = _month + delta;
    var y = _year;
    while (m < 1) { m += 12; y--; }
    while (m > 12) { m -= 12; y++; }
    setState(() { _year = y; _month = m; _selectedDay = null; });
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final inset = phone ? 16.0 : Layout.inset(context);
    final top = Layout.windowChrome(context) + (phone ? 12 : 24);

    return Scaffold(
      backgroundColor: Ambient.base(context),
      body: FutureBuilder<List<CalendarDayBucket>>(
        future: _future,
        builder: (context, snap) {
          final buckets = snap.data ?? const <CalendarDayBucket>[];
          final byDate = {for (final b in buckets) dateOnly(b.date): b};

          return ListView(
            padding: EdgeInsetsDirectional.fromSTEB(inset, top, pageRight(context), pageBottom(context)),
            children: [
              Row(
                children: [
                  if (Navigator.of(context).canPop()) ...[
                    IconButton(
                      icon: const Icon(Icons.arrow_back_rounded),
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tr('Upcoming Episodes'), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
                        Text(tr('Airing schedule for shows in My List and Continue Watching'), style: TextStyle(fontSize: 12.5, color: VyseColors.textDim)),
                      ],
                    ),
                  ),
                  SegmentedButton<bool>(
                    segments: [
                      ButtonSegment(value: false, icon: const Icon(Icons.view_agenda_rounded, size: 17), label: Text(tr('Agenda'))),
                      ButtonSegment(value: true, icon: const Icon(Icons.calendar_month_rounded, size: 17), label: Text(tr('Month'))),
                    ],
                    selected: {_monthView},
                    onSelectionChanged: (s) => setState(() => _monthView = s.first),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    tooltip: tr('Refresh'),
                    icon: const Icon(Icons.refresh_rounded),
                    onPressed: () => setState(() => _future = loadAiringCalendar()),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              if (snap.connectionState == ConnectionState.waiting)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 64),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (buckets.isEmpty)
                Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: VyseColors.surface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: Colors.white.withValues(alpha: .07)),
                  ),
                  child: Text(
                    tr('No upcoming or recent episodes found for your saved TV shows.'),
                    style: TextStyle(color: VyseColors.textDim, fontSize: 14),
                  ),
                )
              else if (!_monthView)
                for (final b in buckets) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 8),
                    child: Text(
                      _fmtDate(b.date),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: dateOnly(b.date) == dateOnly(DateTime.now()) ? VyseColors.accent : VyseColors.text,
                      ),
                    ),
                  ),
                  for (final item in b.items) _EpisodeRow(item: item),
                ]
              else ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(onPressed: () => _shiftMonth(-1), icon: const Icon(Icons.chevron_left_rounded)),
                    Text('${_months[_month - 1]} $_year', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    IconButton(onPressed: () => _shiftMonth(1), icon: const Icon(Icons.chevron_right_rounded)),
                  ],
                ),
                const SizedBox(height: 8),
                GridView.count(
                  crossAxisCount: 7,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  childAspectRatio: phone ? 0.9 : 1.3,
                  mainAxisSpacing: 6,
                  crossAxisSpacing: 6,
                  children: [
                    for (final wd in _weekdays)
                      Center(child: Text(wd, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: VyseColors.textDim))),
                    for (final cell in buildMonthGrid(year: _year, month: _month, today: DateTime.now(), daysByDate: byDate))
                      InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: cell.bucket == null ? null : () => setState(() => _selectedDay = cell.date),
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: _selectedDay == cell.date
                                ? VyseColors.accent.withValues(alpha: .22)
                                : cell.bucket != null
                                    ? VyseColors.surface
                                    : Colors.white.withValues(alpha: .02),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: cell.isToday ? VyseColors.accent : Colors.white.withValues(alpha: cell.inMonth ? .08 : .03),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${cell.date.day}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: cell.isToday ? FontWeight.w900 : FontWeight.w600,
                                  color: cell.inMonth ? VyseColors.text : VyseColors.textDim.withValues(alpha: .4),
                                ),
                              ),
                              if (cell.bucket != null) ...[
                                const Spacer(),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                  decoration: BoxDecoration(color: VyseColors.accent, borderRadius: BorderRadius.circular(6)),
                                  child: Text(
                                    '${cell.bucket!.items.length}',
                                    style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Colors.black),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
                if (_selectedDay != null && byDate[_selectedDay!] != null) ...[
                  const SizedBox(height: 16),
                  Text(_fmtDate(_selectedDay!), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  for (final item in byDate[_selectedDay!]!.items) _EpisodeRow(item: item),
                ],
              ],
            ],
          );
        },
      ),
    );
  }
}

class _EpisodeRow extends StatelessWidget {
  const _EpisodeRow({required this.item});
  final CalendarEpisodeItem item;

  @override
  Widget build(BuildContext context) {
    final aired = !dateOnly(item.airDate).isAfter(dateOnly(DateTime.now()));
    final poster = item.show.poster('w185');
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: VyseColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: .07)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DetailsPage(media: item.show))),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 46,
                  height: 68,
                  child: poster == null ? const ColoredBox(color: Color(0xFF22242A)) : NetImage(url: poster, fit: BoxFit.cover),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.show.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text('S${item.season} E${item.episode} · ${item.title}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: VyseColors.textDim)),
                  ],
                ),
              ),
              if (aired)
                FilledButton.tonalIcon(
                  onPressed: () => openPlayer(context, item.show, episode: PlayerEpisode(season: item.season, number: item.episode, name: item.title)),
                  icon: const Icon(Icons.play_arrow_rounded, size: 17),
                  label: Text(tr('Play')),
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: .07), borderRadius: BorderRadius.circular(999)),
                  child: Text(tr('Upcoming'), style: TextStyle(fontSize: 11.5, color: VyseColors.textDim, fontWeight: FontWeight.w600)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
