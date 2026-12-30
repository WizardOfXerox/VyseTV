// Fandom abbreviation / alias expansion inspired by Yorumi's `searchIntelligence.ts`.
// Works offline in O(1) alongside Wizomi's existing `Spelling.distance` (Damerau-Levenshtein).

abstract final class SearchAliases {
  static const Map<String, List<String>> _aliases = {
    'aot': ['attack on titan', 'shingeki no kyojin'],
    'snk': ['attack on titan', 'shingeki no kyojin'],
    'jjk': ['jujutsu kaisen'],
    'csm': ['chainsaw man'],
    'mha': ['my hero academia', 'boku no hero academia'],
    'bnha': ['my hero academia', 'boku no hero academia'],
    'op': ['one piece'],
    'opm': ['one punch man'],
    'fmab': ['fullmetal alchemist brotherhood'],
    'fma': ['fullmetal alchemist'],
    'hxh': ['hunter x hunter'],
    'kny': ['demon slayer', 'kimetsu no yaiba'],
    'ds': ['demon slayer', 'kimetsu no yaiba'],
    'sao': ['sword art online'],
    'rezero': ['re zero starting life in another world'],
    're0': ['re zero starting life in another world'],
    'sl': ['solo leveling'],
    'lotm': ['lord of the mysteries'],
    'orv': ['omniscient readers viewpoint'],
    'tbate': ['the beginning after the end'],
    'ri': ['reverend insanity'],
    'ss': ['shadow slave'],
    'mt': ['mushoku tensei', 'jobless reincarnation'],
    'tpn': ['the promised neverland'],
    'tg': ['tokyo ghoul'],
    'tr': ['tokyo revengers'],
    'bl': ['blue lock'],
    'mob': ['mob psycho 100'],
    'mp100': ['mob psycho 100'],
    'danmachi': ['is it wrong to try to pick up girls in a dungeon'],
    'konosuba': ['gods blessing on this wonderful world'],
    'oregairu': ['my teen romantic comedy snafu'],
    'steins': ['steins gate'],
    'sg': ['steins gate'],
    'cg': ['code geass'],
    'evangelion': ['neon genesis evangelion'],
    'nge': ['neon genesis evangelion'],
    'frieren': ['frieren beyond journeys end'],
    'apoth': ['the apothecary diaries'],
    'kusuriya': ['the apothecary diaries'],
    'got': ['game of thrones'],
    'hotd': ['house of the dragon'],
    'bb': ['breaking bad'],
    'bcs': ['better call saul'],
    'lotr': ['lord of the rings'],
    'atla': ['avatar the last airbender'],
    'tlou': ['the last of us'],
    'himym': ['how i met your mother'],
    'b99': ['brooklyn nine nine'],
    'twd': ['the walking dead'],
  };

  /// Returns candidate normalized queries including [query] itself plus any known fandom alias
  /// expansions (never mutates or drops the original query).
  static List<String> expand(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final key = trimmed.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final extra = _aliases[key];
    if (extra == null) return [trimmed];
    return [trimmed, ...extra];
  }

  /// True if [query] matches a known abbreviation/alias for [title].
  static bool matchesTitle(String query, String title) {
    final key = query.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final extra = _aliases[key];
    if (extra == null) return false;
    final cleanTitle = title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\s]'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
    for (final alias in extra) {
      if (cleanTitle.contains(alias)) return true;
    }
    return false;
  }
}
