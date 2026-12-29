import '../../core/lang.dart';
import '../app_settings.dart';
import 'tmdb.dart';

/// Where titles that are not out yet show (Settings > Appearance > Unreleased titles, read from
/// [AppSettings.unreleased]).
enum UnreleasedMode {
  /// Kept off Home's hero and rows, Discover and catalog rows; Search still finds them.
  browse('Hidden while browsing', "Not on Home, Discover or catalog rows. Search still finds them, and Coming soon lists them"),

  /// Kept out of Search's results too.
  everywhere('Hidden everywhere', 'Not on Home, Discover, catalog rows or in Search. Coming soon still lists them'),

  /// Everything, as it comes.
  show('Shown', 'Every title shows wherever it comes up, out or not');

  const UnreleasedMode(this._label, this._blurb);
  final String _label;
  String get label => tr(_label);
  final String _blurb;
  String get blurb => tr(_blurb);
}

/// Titles that are not out yet: a TMDB film or show with no date, or any title dated after
/// today. A title from an addon or AniList with no date is taken as out (their lists often
/// give none), so only a date to come keeps it back.
abstract final class Unreleased {
  static UnreleasedMode get mode =>
      UnreleasedMode.values.firstWhere((m) => m.name == AppSettings.unreleased.value, orElse: () => UnreleasedMode.browse);

  /// Whether [m] is not out yet on [now] (today when null).
  static bool notOut(Media m, {DateTime? now}) {
    final date = m.date.trim();
    if (date.isEmpty) return !m.anime && !m.isAddon;
    final t = now ?? DateTime.now();
    // a year alone (an addon's), else the day it comes out
    if (date.length < 10) {
      final year = int.tryParse(date.length >= 4 ? date.substring(0, 4) : date);
      return year != null && year > t.year;
    }
    final today = '${t.year.toString().padLeft(4, '0')}-${_two(t.month)}-${_two(t.day)}';
    return date.substring(0, 10).compareTo(today) > 0;
  }

  /// [l] as browsing shows it: Home, Discover and catalog rows.
  static List<Media> browsing(List<Media> l, {UnreleasedMode? mode, DateTime? now}) =>
      (mode ?? Unreleased.mode) == UnreleasedMode.show ? l : [for (final m in l) if (!notOut(m, now: now)) m];

  /// [l] as Search shows it.
  static List<Media> searching(List<Media> l, {UnreleasedMode? mode, DateTime? now}) =>
      (mode ?? Unreleased.mode) == UnreleasedMode.everywhere ? [for (final m in l) if (!notOut(m, now: now)) m] : l;
}

String _two(int n) => n.toString().padLeft(2, '0');
