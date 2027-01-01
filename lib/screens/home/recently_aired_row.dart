import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/catalog/airing_calendar.dart';
import '../../data/catalog/tmdb.dart' show MyList;
import '../../data/playback/watch_progress.dart' show WatchProgress;
import '../../widgets/section_chrome.dart' show NetImage, pageRight;
import '../player/player_page.dart' show PlayerEpisode, openPlayer;

/// Horizontal Home row showing episodes from tracked shows that aired in the past 14 days.
/// Inspired by NuvioTV's `HomeLibraryPremieres.kt`, reusing `loadAiringCalendar`.
class RecentlyAiredRow extends StatefulWidget {
  const RecentlyAiredRow({super.key});

  @override
  State<RecentlyAiredRow> createState() => _RecentlyAiredRowState();
}

class _RecentlyAiredRowState extends State<RecentlyAiredRow> {
  Future<List<CalendarEpisodeItem>>? _future;
  int _sig = -1;

  int _signature() => Object.hash(MyList.items.value.length, WatchProgress.entries.value.length);

  void _ensureLoaded() {
    final s = _signature();
    if (_future != null && s == _sig) return;
    _sig = s;
    _future = _fetch();
  }

  Future<List<CalendarEpisodeItem>> _fetch() async {
    final buckets = await loadAiringCalendar(pastDays: 14, futureDays: 0, maxShows: 16);
    final items = <CalendarEpisodeItem>[
      for (final b in buckets.reversed) ...b.items,
    ];
    return items.take(20).toList();
  }

  static String _ago(DateTime d) {
    final now = dateOnly(DateTime.now());
    final diff = now.difference(dateOnly(d)).inDays;
    if (diff <= 0) return tr('Today');
    if (diff == 1) return tr('Yesterday');
    return tr('{n}d ago', {'n': diff});
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([MyList.items, WatchProgress.entries]),
      builder: (context, _) {
        _ensureLoaded();
        return FutureBuilder<List<CalendarEpisodeItem>>(
          future: _future,
          builder: (context, snap) {
            final items = snap.data ?? const <CalendarEpisodeItem>[];
            if (items.isEmpty) return const SizedBox.shrink();
            final inset = Layout.inset(context);
            final right = pageRight(context);
            final phone = Layout.isPhone(context);
            final w = phone ? 220.0 : 260.0;
            final h = w * 9 / 16;

            return Padding(
              padding: const EdgeInsets.only(top: 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 10),
                    child: Row(
                      children: [
                        Icon(Icons.new_releases_outlined, size: 18, color: VyseColors.accent),
                        const SizedBox(width: 8),
                        Text(
                          tr('Recently aired'),
                          style: TextStyle(fontSize: phone ? 17 : 20, fontWeight: FontWeight.w800, color: VyseColors.text),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    height: h + 54,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 0),
                      itemCount: items.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 12),
                      itemBuilder: (context, i) {
                        final it = items[i];
                        final img = (it.stillPath != null && it.stillPath!.isNotEmpty)
                            ? 'https://image.tmdb.org/t/p/w500${it.stillPath}'
                            : (it.show.backdrop('w500') ?? it.show.poster('w342'));
                        return InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => openPlayer(
                            context,
                            it.show,
                            episode: PlayerEpisode(season: it.season, number: it.episode, name: it.title),
                          ),
                          child: SizedBox(
                            width: w,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(14),
                                  child: SizedBox(
                                    width: w,
                                    height: h,
                                    child: Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        if (img != null)
                                          NetImage(url: img, fit: BoxFit.cover)
                                        else
                                          ColoredBox(color: VyseColors.surface),
                                        Positioned(
                                          top: 8,
                                          right: 8,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                            decoration: BoxDecoration(
                                              color: const Color(0xCC000000),
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              _ago(it.airDate),
                                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  it.show.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                                ),
                                Text(
                                  'S${it.season}:E${it.episode} · ${it.title}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 12, color: VyseColors.textDim),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
