import '../../core/lang.dart';
import '../../data/catalog/tmdb.dart';
import '../../data/playback/watch_progress.dart';
import '../../data/trackers/list_statuses.dart';
import '../../data/trackers/anime_rules.dart' show ListStatus;
import '../home/continue_watching.dart' show ContinueKind;
import '../home/up_next.dart';

/// How far you are with a title of My List.
enum ListStage {
  watching('In progress'),
  fresh('Not started'),
  paused('Paused'),
  finished('Finished');

  const ListStage(this._label);
  final String _label;
  String get label => tr(_label);

  /// Where [m] is, from what was played here ([e]) and from its status on AniList. What was
  /// played here since its entry there last changed counts more.
  static ListStage of(Media m, WatchEntry? e) {
    final entry = m.anime ? ListStatuses.of(m.key) : null;
    final there = entry?.status;
    final newer = e != null && entry != null && e.updated.isAfter(entry.at);
    if (!newer) {
      if (there == ListStatus.paused || there == ListStatus.dropped) return paused;
      if (there == ListStatus.completed) return finished;
    }
    if (e != null) {
      if (e.inContinue) return watching;
      if (e.finished) return !m.isTv || UpNext.over(e) ? finished : watching;
    }
    if (there == ListStatus.current || there == ListStatus.repeating) return watching;
    // (a film ticked elsewhere, or so long ago that History no longer has it)
    return !m.isTv && WatchProgress.isSeen(m) ? finished : fresh;
  }
}

/// One heading of My List and what is under it.
typedef ListSection = ({String label, List<SavedTitle> items});

/// [shown] under headings, each in the order it came: by how far you are with each, or with
/// [byKind] films, series and anime apart. A list all of one kind is always told apart by the
/// first. Every title is under exactly one heading; empty ones are left out.
List<ListSection> listSections(List<SavedTitle> shown, {required bool byKind, required ListStage Function(Media) stage}) {
  List<ListSection> of<T>(List<T> parts, String Function(T) label, bool Function(T, Media) has) => [
    for (final p in parts)
      if ([for (final s in shown) if (has(p, s.media)) s] case final items when items.isNotEmpty) (label: label(p), items: items),
  ];
  final kinds = of(ContinueKind.values, (k) => k.label, (k, m) => k.has(m));
  return byKind && kinds.length > 1 ? kinds : of(ListStage.values, (s) => s.label, (s, m) => stage(m) == s);
}
