// On a computer (Windows): Search's better spelling ("Showing results for", "Did you mean") and
// names under posters in the grids (Discover's Movies, Anime, My List), pictured with nothing
// overflowing. Out of the box a computer's grids are as they were (the name shows under the
// mouse); with Settings > Appearance > Home > Names under posters on, every card has its name.
// The phone and TV side, and the journeys with a remote: t4_journeys_spelling_names_test.dart.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/catalog/spelling.dart';
import 'package:vyse_tv/dpad/focus_chrome.dart' show FocusRingTarget;
import 'package:vyse_tv/screens/anime/anime_page.dart';
import 'package:vyse_tv/screens/discover/discover_page.dart';
import 'package:vyse_tv/screens/library/my_list_page.dart';
import 'package:vyse_tv/screens/search/search_page.dart';
import 'package:vyse_tv/widgets/common.dart';
import 'package:vyse_tv/widgets/media_rows.dart';

import 'harness.dart';

// (each screen its own words: what one test asks TMDB for is kept for the run, and an answer
// first asked for in one test never arrives in the next)
const _typos = {'intersteller': 'interstellar', 'oppenhimer': 'oppenheimer'};
String get _typo => OnScreens.current == Screens.desktop ? 'intersteller' : 'oppenhimer';

void main() {
  late FakeRoute route;
  setUpAll(() async {
    // (the pause for the typing to stop is a test's whole search here: none)
    SearchPage.spellingPause = Duration.zero;
    await Bed.boot(as: TargetPlatform.windows);
    await Bed.withContent();
    route = Bed.http.route;
    Bed.http.route = (method, uri) {
      if (uri.host == 'suggestqueries.google.com') {
        final q = uri.queryParameters['q'] ?? '';
        final fixed = _typos[q];
        return FakeReply.json([q, if (fixed != null) [fixed, '$fixed cast'] else <String>[]]);
      }
      if (uri.host == 'en.wikipedia.org') return FakeReply.json({'query': {'searchinfo': <String, Object>{}, 'search': <Object>[]}});
      if (uri.host == 'api.themoviedb.org' && uri.path.startsWith('/3/search/') && _typos.containsKey(uri.queryParameters['query'])) {
        return FakeReply.json({'results': <Object>[], 'page': 1, 'total_pages': 1, 'total_results': 0});
      }
      return route(method, uri);
    };
  });
  tearDownAll(() => Bed.http.route = route);
  tearDown(() {
    AppSettings.homeNames.value = false;
    Spelling.debugReset();
  });
  final screens = OnScreens(Screens.windows);

  testWidgets('a misspelling: the better spelling\'s results, pictured', (t) async {
    await Bed.pumpShell(t);
    final problems = await Bed.overflows(() async {
      await Bed.openSection(t, 'search');
      final box = find.descendant(of: find.byType(SearchPage), matching: find.byType(EditableText)).first;
      t.widget<EditableText>(box).focusNode.requestFocus();
      await Bed.settle(t, rounds: 2);
      t.testTextInput.enterText(_typo);
      await Bed.settle(t, rounds: 10);
      expect(find.byWidgetPredicate((w) => w is Text && (w.textSpan?.toPlainText() ?? '') == 'Showing results for ${_typos[_typo]}'), findsOneWidget);
      await Bed.picture(t, 'spelling/showing_results_for');
    });
    expect(problems, isEmpty);
  }, variant: screens);

  testWidgets('out of the box a computer\'s grids have no names under them', (t) async {
    await Bed.pumpShell(t);
    await Bed.openSection(t, 'movies');
    await Bed.settle(t, rounds: 4);
    expect(find.descendant(of: find.byType(DiscoverPage), matching: find.byType(CardName)), findsNothing);
  }, variant: screens);

  for (final (section, name, page) in const [('movies', 'movies', DiscoverPage), ('anime', 'anime', AnimePage), ('list', 'my_list', MyListPage)]) {
    testWidgets('names under posters on: $name, pictured, every card one height, the ring round the poster', (t) async {
      AppSettings.homeNames.value = true;
      await Bed.pumpShell(t);
      final problems = await Bed.overflows(() async {
        await Bed.openSection(t, section);
        await Bed.settle(t, rounds: 6);
        final names = find.descendant(of: find.byType(page), matching: find.byType(CardName));
        expect(names, findsWidgets);
        final cards = [for (final e in names.evaluate()) e.findAncestorStateOfType<State<Pressable>>()!];
        for (final card in cards) {
          expect(card.context.size!.height, cards.first.context.size!.height);
          final target = find.descendant(of: find.byWidget(card.widget), matching: find.byType(FocusRingTarget));
          if (target.evaluate().isNotEmpty) {
            expect(card.context.size!.height - t.getSize(target.first).height, CardName.height);
          } else {
            expect(card.widget.focusInset.resolve(TextDirection.ltr).bottom, CardName.height);
          }
        }
        await Bed.picture(t, 'names/$name');
        await Bed.dpadMode(t);
        await Bed.focus(t, find.byWidget(cards.first.widget));
        await Bed.picture(t, 'names/${name}_focus');
      });
      expect(problems, isEmpty);
    }, variant: screens);
  }
}
