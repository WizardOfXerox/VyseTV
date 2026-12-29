import '../app_settings.dart';
import '../sources/regions.dart';
import '../subtitles/subtitles.dart' as sub;

/// The languages the person understands (Settings > Playback > Subtitles), and what follows from
/// them: subtitles start by themselves when what is heard is in none of them. With what is heard
/// understood, only the video's own subtitles for its foreign parts are put on.
abstract final class Understood {
  /// By name, as the lists of languages have them. Empty: not used, subtitles start whatever is
  /// heard.
  static List<String> get languages => [
    for (final l in AppSettings.understood.value.split(','))
      if (l.trim().isNotEmpty) l.trim(),
  ];

  static bool get used => AppSettings.subtitlesEnabled && languages.isNotEmpty;

  static void toggle(String language) {
    final now = languages;
    now.contains(language) ? now.remove(language) : now.add(language);
    AppSettings.understood.set(now.join(','));
  }

  /// Whether [heard] (a name, or a code as a file or TMDB writes it) is one of them; null when it
  /// says nothing.
  static bool? knows(String? heard) {
    final h = heard?.trim() ?? '';
    if (h.isEmpty || const {'und', 'mul', 'zxx', 'mis', 'unknown'}.contains(h.toLowerCase())) return null;
    return languages.any((l) => _same(l, h));
  }

  static bool _same(String a, String b) {
    // ('Portuguese (Brazil)' and 'pt', 'jpn' and 'Japanese': the sound is the same language)
    String name(String s) => languageOf(s) ?? languageOf(sub.languageName(s)) ?? sub.languageName(s).split('(').first.trim().toLowerCase();
    return name(a) == name(b);
  }

  /// A subtitle for a part of the video only: what is said in another language, or its signs.
  static bool partial(sub.SubtitleTrack t) => RegExp(r'\bforced\b|\bforeign\b|\bsigns?\b', caseSensitive: false).hasMatch(t.release);
}
