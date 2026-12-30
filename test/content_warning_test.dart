// The content warning (lib/data/catalog/content_warning.dart): IMDb's parents guide votes first;
// without them, only what the ratings boards say, how much from the rating; nothing guessed.
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/catalog/content_warning.dart';

Map<String, dynamic> _film(String us, Map<String, List<String>> descriptors, {List<String> genres = const []}) => {
  'genres': [for (final g in genres) {'name': g}],
  'release_dates': {
    'results': [
      {'iso_3166_1': 'US', 'release_dates': [{'certification': us, 'descriptors': <String>[]}]},
      for (final e in descriptors.entries) {'iso_3166_1': e.key, 'release_dates': [{'certification': 'x', 'descriptors': e.value}]},
    ],
  },
};

String _say(ContentWarning w) => [w.rating, for (final (k, l) in w.items) '${k.label} ${l.label}'].join(', ');

Map<String, dynamic> _guide(Map<String, Map<String, int>> votes) => {
  'parentsGuide': [
    for (final e in votes.entries)
      {'category': e.key, 'severityBreakdowns': [for (final v in e.value.entries) {'severityLevel': v.key, 'voteCount': v.value}]},
  ],
};

void main() {
  group("IMDb's parents guide", () {
    test('the level most people voted, strongest first (Shawshank, as IMDb had it on 2026-12-21)', () {
      final items = ContentWarning.fromGuide(_guide({
        'VIOLENCE': {'moderate': 619, 'mild': 130, 'severe': 117, 'none': 19},
        'PROFANITY': {'severe': 687, 'moderate': 342, 'mild': 61, 'none': 46},
        'ALCOHOL_DRUGS': {'mild': 602, 'moderate': 149, 'none': 43, 'severe': 23},
        'FRIGHTENING_INTENSE_SCENES': {'moderate': 504, 'mild': 151, 'severe': 147, 'none': 29},
        'SEXUAL_CONTENT': {'mild': 722, 'moderate': 616, 'none': 207, 'severe': 148},
      }))!;
      expect(_say(ContentWarning(rating: 'R', items: items)), 'R, PROFANITY severe, VIOLENCE moderate, FRIGHTENING moderate, NUDITY mild, ALCOHOL/DRUGS mild');
    });

    test('more votes for "none" than for any level: not shown', () {
      final items = ContentWarning.fromGuide(_guide({
        'VIOLENCE': {'none': 300, 'mild': 120, 'moderate': 20},
        'PROFANITY': {'mild': 80, 'none': 40},
      }))!;
      expect(items, [(WarningKind.profanity, WarningLevel.mild)]);
    });

    test('nothing voted, or nothing there: no answer, so the boards speak instead', () {
      expect(ContentWarning.fromGuide(_guide({})), isNull);
      expect(ContentWarning.fromGuide(_guide({'VIOLENCE': {'none': 0, 'mild': 0}})), isNull);
      expect(ContentWarning.fromGuide({'message': 'not found'}), isNull);
      expect(ContentWarning.fromGuide(null), isNull);
    });

    test("a film's IMDb id is at the top of TMDB's answer, a show's in its external ids", () {
      expect(ContentWarning.imdbIdOf({'imdb_id': 'tt0111161'}), 'tt0111161');
      expect(ContentWarning.imdbIdOf({'external_ids': {'imdb_id': 'tt0944947'}}), 'tt0944947');
      expect(ContentWarning.imdbIdOf({'imdb_id': ''}), isNull);
    });
  });

  test('Insidious: Out of the Further (PG-13, "strong violent content, bloody images, terror and some strong language")', () {
    final w = ContentWarning.fromTmdb(_film('PG-13', {
      'DE': ['Threat', 'Violence'],
      'NL': ['Fear', 'Violence'],
      'TR': ['Violence / Horror'],
      'ZA': ['H', 'L', 'V'],
    }, genres: ['Horror', 'Thriller']), tv: false);
    expect(_say(w), 'PG-13, VIOLENCE moderate, PROFANITY moderate, FRIGHTENING moderate');
  });

  test('a board that says "Extreme" makes it severe; "Negative examples" says nothing', () {
    final w = ContentWarning.fromTmdb(_film('R', {
      'BR': ['Drugs', 'Extreme Violence', 'Inappropriate Language'],
      'TR': ['Negative examples', 'Violence / Horror'],
    }), tv: false);
    expect(w.items.first, (WarningKind.violence, WarningLevel.severe));
    expect(_say(w), 'R, VIOLENCE severe, PROFANITY moderate, ALCOHOL/DRUGS moderate, FRIGHTENING moderate');
  });

  test('nothing a board said: the rating alone, no guesses', () {
    final w = ContentWarning.fromTmdb(_film('PG-13', {}), tv: false);
    expect(_say(w), 'PG-13');
    expect(ContentWarning.fromTmdb(_film('', {}), tv: false).isEmpty, isTrue);
  });

  test('a show: its US TV rating and the descriptors boards gave it', () {
    final w = ContentWarning.fromTmdb({
      'content_ratings': {
        'results': [
          {'iso_3166_1': 'US', 'rating': 'TV-MA', 'descriptors': <String>[]},
          {'iso_3166_1': 'DE', 'rating': '16', 'descriptors': ['Language', 'Sexuality', 'Drugs']},
        ],
      },
    }, tv: true);
    expect(_say(w), 'TV-MA, PROFANITY moderate, NUDITY moderate, ALCOHOL/DRUGS moderate');
  });
}
