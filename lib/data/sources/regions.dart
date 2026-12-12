// The country tags beside a film source (a tester's ask, 2026-12-10: "[US] [IN] [AR] [KR] [JP]
// [CN] [TR] [FR]"): what its links are actually in, each language as the country it is known
// by: English US, Hindi and India's other languages IN, Arabic AR, Korean KR, Japanese JP,
// Chinese CN, Turkish TR, French FR... A link that doesn't say is in the title's own language.
// Subtitles ("English sub") are not the sound: such a link is in the title's own language too.

/// The language [language] is: a name as sources write it ('Hindi', 'Latino', 'Hindi Dubbed',
/// 'English sub') or TMDB's code ('hi', 'ko'), as one name ('Hindi'). Null when it says nothing
/// about the sound (subtitles, "Original", "Multi") or isn't one this knows.
String? languageOf(String? language) {
  final raw = (language ?? '').trim().toLowerCase();
  if (raw.isEmpty) return null;
  if (_codes[raw] case final name?) return name;
  // subtitles in a language say nothing about the sound
  if (RegExp(r'\bsub(s|bed|titles?)?\b|vose|legendado').hasMatch(raw) && !RegExp(r'\bdub').hasMatch(raw)) return null;
  for (final (pattern, name, _) in _languages) {
    if (RegExp(pattern).hasMatch(raw)) return name;
  }
  return null;
}

/// The country tag for [language] (see [languageOf]): 'Hindi' IN, 'ko' KR.
String? regionOf(String? language) {
  final name = languageOf(language);
  return name == null ? null : _languages.firstWhere((l) => l.$2 == name).$3;
}

/// The tags of a source's links, in the order first met, from their [languages] (null: the
/// link doesn't say, so it is in [original], TMDB's code for the title's own language).
List<String> regionsOf(Iterable<String?> languages, {String? original}) {
  final own = regionOf(original);
  final out = <String>[];
  for (final l in languages) {
    final tag = regionOf(l) ?? (l == null || _saysNothing(l) ? own : null);
    if (tag != null && !out.contains(tag)) out.add(tag);
  }
  return out;
}

/// Whether two languages are the same one as far as the sound goes ('Hindi Dubbed' and 'hi').
bool sameLanguage(String? a, String? b) {
  final x = languageOf(a);
  return x != null && x == languageOf(b);
}

/// A link's language that says nothing of its own: subtitles, "Original", "Multi". (One this
/// doesn't know, 'Swahili', is no tag at all rather than the title's.)
bool _saysNothing(String l) {
  final s = l.trim().toLowerCase();
  return s.isEmpty || RegExp(r'original|\borg\b|multi|dual|default|auto|\bsub|vose|legendado').hasMatch(s);
}

/// Tags as the source list shows them: "[US] [IN]", at most [most] and "+2" for the rest.
String regionsLabel(List<String> tags, {int most = 4}) =>
    [for (final t in tags.take(most)) '[$t]', if (tags.length > most) '+${tags.length - most}'].join(' ');

/// TMDB's language codes, as names.
const _codes = {
  'en': 'English', 'hi': 'Hindi', 'ta': 'Tamil', 'te': 'Telugu', 'ml': 'Malayalam', 'kn': 'Kannada', 'bn': 'Bengali',
  'mr': 'Marathi', 'pa': 'Punjabi', 'gu': 'Gujarati', 'ur': 'Urdu', 'ar': 'Arabic', 'ko': 'Korean', 'ja': 'Japanese',
  'zh': 'Chinese', 'cn': 'Chinese', 'tr': 'Turkish', 'fr': 'French', 'es': 'Spanish', 'de': 'German', 'it': 'Italian',
  'pt': 'Portuguese', 'ru': 'Russian', 'uk': 'Ukrainian', 'pl': 'Polish', 'nl': 'Dutch', 'id': 'Indonesian', 'ms': 'Malay',
  'tl': 'Filipino', 'th': 'Thai', 'vi': 'Vietnamese', 'fa': 'Persian', 'he': 'Hebrew', 'el': 'Greek', 'sv': 'Swedish',
  'da': 'Danish', 'no': 'Norwegian', 'fi': 'Finnish', 'cs': 'Czech', 'hu': 'Hungarian', 'ro': 'Romanian', 'bg': 'Bulgarian',
};

/// Each language: how sources write it, its name, its country tag.
const _languages = [
  (r'english|\beng\b', 'English', 'US'),
  (r'hindi', 'Hindi', 'IN'),
  (r'tamil', 'Tamil', 'IN'),
  (r'telugu', 'Telugu', 'IN'),
  (r'malayalam', 'Malayalam', 'IN'),
  (r'kannada', 'Kannada', 'IN'),
  (r'bengali|bangla', 'Bengali', 'IN'),
  (r'marathi', 'Marathi', 'IN'),
  (r'punjabi', 'Punjabi', 'IN'),
  (r'gujarati', 'Gujarati', 'IN'),
  (r'urdu', 'Urdu', 'PK'),
  (r'arabic|\barab', 'Arabic', 'AR'),
  (r'korean', 'Korean', 'KR'),
  (r'japanese', 'Japanese', 'JP'),
  (r'chinese|mandarin|cantonese', 'Chinese', 'CN'),
  (r'turkish|türkçe|turkce', 'Turkish', 'TR'),
  (r'french|français|francais|\bvf\b', 'French', 'FR'),
  (r'latino|latin american|mexican', 'Latino', 'MX'),
  (r'spanish|español|espanol|castellano|castilian', 'Spanish', 'ES'),
  (r'german|deutsch', 'German', 'DE'),
  (r'italian|italiano', 'Italian', 'IT'),
  (r'brazil|portuguese|português|portugues', 'Portuguese', 'BR'),
  (r'russian', 'Russian', 'RU'),
  (r'ukrainian', 'Ukrainian', 'UA'),
  (r'polish', 'Polish', 'PL'),
  (r'dutch', 'Dutch', 'NL'),
  (r'indonesian', 'Indonesian', 'ID'),
  (r'malay', 'Malay', 'MY'),
  (r'filipino|tagalog', 'Filipino', 'PH'),
  (r'thai', 'Thai', 'TH'),
  (r'vietnamese', 'Vietnamese', 'VN'),
  (r'persian|farsi', 'Persian', 'IR'),
  (r'hebrew', 'Hebrew', 'IL'),
  (r'greek', 'Greek', 'GR'),
  (r'swedish', 'Swedish', 'SE'),
  (r'danish', 'Danish', 'DK'),
  (r'norwegian', 'Norwegian', 'NO'),
  (r'finnish', 'Finnish', 'FI'),
  (r'czech', 'Czech', 'CZ'),
  (r'hungarian', 'Hungarian', 'HU'),
  (r'romanian', 'Romanian', 'RO'),
  (r'bulgarian', 'Bulgarian', 'BG'),
];
