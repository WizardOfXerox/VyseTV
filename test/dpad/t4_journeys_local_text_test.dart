// Plots, episode names, actors' stories and logos in the interface's language (local_text.dart):
// TMDB's own first, Google's for the rest, the English when neither can be had. The English stays
// what the sources go by, and nothing more is asked for while the interface is in English.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/lang.dart';
import 'package:vyse_tv/data/catalog/local_text.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart';
import 'package:vyse_tv/screens/details/details_page.dart';
import 'package:vyse_tv/screens/details/person_page.dart';
import 'package:vyse_tv/screens/player/player_episodes.dart';
import 'package:vyse_tv/widgets/in_language.dart';
import 'package:vyse_tv/widgets/story.dart';

import 'harness.dart';

void main() {
  setUpAll(() => Bed.boot(as: TargetPlatform.windows));
  final asked = <Uri>[], translated = <String>[];
  final google = LocalText.google;
  late FakeRoute route;

  /// What TMDB has in the language, by path; what is missing is as TMDB leaves it (empty).
  var local = <String, Object?>{};
  var logos = <Map<String, Object?>>[];
  var down = false;

  setUp(() {
    asked.clear();
    translated.clear();
    local = {};
    logos = [];
    down = false;
    LocalText.debugReset();
    LocalText.google = (text, to) async {
      translated.add('$to|$text');
      if (down) throw TimeoutException('no');
      return '[$to] $text';
    };
    route = Bed.http.route;
    Bed.http.route = (method, uri) {
      if (uri.host != 'api.themoviedb.org') return route(method, uri);
      final path = uri.path.replaceFirst('/3', ''), lang = uri.queryParameters['language'];
      asked.add(uri);
      if (path.endsWith('/images') && logos.isNotEmpty) {
        final want = uri.queryParameters['include_image_language']!.split(',');
        return FakeReply.json({'logos': [for (final l in logos) if (want.contains(l['iso_639_1'])) l]});
      }
      if (lang == null || lang == 'en-US') return route(method, uri);
      return FakeReply(200, utf8.encode(jsonEncode(local[path] ?? {'overview': '', 'biography': ''})), type: 'application/json');
    };
  });
  tearDown(() {
    Lang.put('en', const {});
    LocalText.google = google;
    Bed.http.route = route;
  });

  List<Uri> foreign() => [for (final u in asked) if (!{null, 'en-US'}.contains(u.queryParameters['language'])) u];
  // (each its own numbers: the feed keeps what it was told)
  Media film(int id) => Media(id: id, title: 'Film $id', isTv: false, overview: 'An English plot of $id.');
  Media show(int id) => Media(id: id, title: 'Show $id', isTv: true, overview: 'An English plot of $id.');

  testWidgets('in English nothing more is asked for, and nothing changes', (t) async {
    await t.runAsync(() async {
      await HomeFeed.instance.details(film(910001));
      await HomeFeed.instance.person(910001);
      expect(await LocalText.say('A plot.', about: film(910001)), 'A plot.');
    });
    expect(foreign(), isEmpty);
    expect(translated, isEmpty);
  });

  testWidgets("a title: TMDB's own plot; its name and everything else stay English", (t) async {
    await t.runAsync(() async {
      final before = await Tmdb.details(film(910002));
      Lang.put('pt_BR', const {});
      local['/movie/910002'] = {'title': 'O Filme', 'overview': 'Uma história.', 'tagline': 'Uma frase.'};
      final d = await HomeFeed.instance.details(film(910002));
      expect(foreign().single.queryParameters['language'], 'pt-BR');
      expect((d.media.title, d.media.overview, '${d.genres}'), (before.media.title, before.media.overview, '${before.genres}'), reason: 'what the sources go by');
      expect(LocalText.of(d.media.overview), 'Uma história.');
      expect(LocalText.of('An English plot of 910002.'), 'Uma história.', reason: 'the text its card had, too');
      if (d.tagline != null) expect(LocalText.name(d.tagline!), 'Uma frase.');
      expect(await LocalText.say(d.media.overview, about: d.media), 'Uma história.');
      expect(translated, isEmpty, reason: 'nothing for Google to do');
      // another language: the last one's texts are gone
      Lang.put('fr', const {});
      expect(LocalText.of(d.media.overview), isNull);
    });
  });

  testWidgets("an actor's story TMDB has only in English goes to Google, once", (t) async {
    await t.runAsync(() async {
      Lang.put('ro', const {});
      await HomeFeed.instance.person(910003);
      final two = await Future.wait([LocalText.say('Born in 1956.'), LocalText.say('Born in 1956.')]);
      expect(two, ['[ro] Born in 1956.', '[ro] Born in 1956.']);
      expect(await LocalText.say('Born in 1956.'), '[ro] Born in 1956.');
      expect(translated, ['ro|Born in 1956.']);
    });
  });

  testWidgets('Google out of reach: the English, and it is left alone after three', (t) async {
    await t.runAsync(() async {
      Lang.put('de', const {});
      down = true;
      for (var i = 0; i < 6; i++) {
        expect(await LocalText.say('Text $i'), 'Text $i');
      }
      expect(translated, hasLength(3));
    });
  });

  testWidgets('episodes: names and plots, a bare "Episodul 2" never takes the place of a name', (t) async {
    await t.runAsync(() async {
      final english = await EpisodeStore(show(910004)).season(1);
      Lang.put('ro', const {});
      local['/tv/910004/season/1'] = {
        'episodes': [
          {'episode_number': 1, 'name': 'Pilotul', 'overview': 'Începutul.'},
          {'episode_number': 2, 'name': 'Episodul 2', 'overview': ''},
        ],
      };
      LocalText.debugReset();
      // (names of their own: the stand-in's may all be numbers)
      final eps = await LocalText.episodes(show(910004), 1, Future.value(const [(1, 'Pilot', 'The start.'), (2, 'The Bag', 'It goes on.')]), (e) => (number: e.$1, name: e.$2, overview: e.$3));
      expect([for (final e in eps) LocalText.name(e.$2)], ['Pilotul', 'The Bag']);
      expect(LocalText.of('The start.'), 'Începutul.');
      expect(LocalText.of('It goes on.'), isNull, reason: 'left for Google');
      final again = await EpisodeStore(show(910004)).season(1);
      expect([for (final e in again) e.name], [for (final e in english) e.name], reason: 'the names themselves stay');
    });
  });

  testWidgets("the logo in the language (the country's own first), else the English one", (t) async {
    Map<String, Object?> logo(String? l, String? c, String path) => {'iso_639_1': l, 'iso_3166_1': c, 'file_path': path};
    logos = [logo('en', 'US', '/en.png'), logo('pt', 'PT', '/pt.png'), logo('pt', 'BR', '/br.png'), logo('ar', 'SA', '/ar.png')];
    await t.runAsync(() async {
      final f = film(910005);
      expect(await HomeFeed.instance.logo(f), endsWith('/en.png'));
      for (final (code, path) in [('pt_BR', '/br.png'), ('ar', '/ar.png'), ('ro', '/en.png'), ('en', '/en.png')]) {
        Lang.put(code, const {});
        expect(await HomeFeed.instance.logo(f), endsWith(path), reason: code);
      }
    });
  });

  testWidgets('the text on screen: its room kept while it is looked for, the English when that takes long', (t) async {
    Lang.put('es', const {});
    final late = Completer<String>();
    LocalText.google = (text, to) => late.future;
    await t.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: Story(text: 'Slow words', builder: (_, s) => Text(s))));
    expect(tester(t), isFalse, reason: 'not the English for a moment first');
    await t.pump(const Duration(milliseconds: 1600));
    expect(tester(t), isTrue);
    late.complete('Palabras');
    await t.pump();
    await t.pump();
    expect(find.text('Palabras'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  Map<String, Object?> named(int id, String title, {String? first, String from = 'en', String poster = '/en.jpg', String overview = ''}) =>
      {'id': id, 'title': title, 'original_title': first ?? title, 'original_language': from, 'poster_path': poster, 'overview': overview, 'release_date': '2020-01-01'};

  testWidgets('a list: titles and posters in the language, never those of a third one', (t) async {
    final before = Bed.http.route;
    Bed.http.route = (method, uri) {
      final path = uri.path.replaceFirst('/3', '');
      if (path == '/movie/930001/images' || path == '/movie/930002/images') {
        asked.add(uri);
        return FakeReply.json({'posters': [if (path.contains('930002')) {'file_path': '/ro2.jpg', 'iso_639_1': 'ro'}]});
      }
      if (path != '/movie/top_rated') return before(method, uri);
      final ro = uri.queryParameters['language'] == 'ro';
      return FakeReply.json({'results': ro
          ? [
              named(930000, 'Începutul', first: 'Inception', poster: '/ro0.jpg', overview: 'Un hoț.'),
              named(930001, '千と千尋', first: '千と千尋', from: 'ja', poster: '/ja1.jpg'),
              named(930002, 'Parazitul', first: '기생충', from: 'ko', poster: '/ko2.jpg'),
            ]
          : [
              named(930000, 'Inception', overview: 'A thief.'),
              named(930001, 'Spirited Away', first: '千と千尋', from: 'ja'),
              named(930002, 'Parasite', first: '기생충', from: 'ko'),
            ]});
    };
    await t.runAsync(() async {
      Lang.put('ro', const {});
      final l = await Tmdb.list('/movie/top_rated', tv: false);
      expect([for (final m in l) m.title], ['Inception', 'Spirited Away', 'Parasite'], reason: 'what the sources go by');
      expect([for (final m in l) m.shown], ['Începutul', 'Spirited Away', 'Parazitul']);
      expect([for (final m in l) m.poster()!.split('/').last], ['ro0.jpg', 'en.jpg', 'ro2.jpg']);
      expect(LocalText.of('A thief.'), 'Un hoț.');
      Lang.put('en', const {});
      expect([for (final m in l) (m.shown, m.poster()!.split('/').last)], [('Inception', 'en.jpg'), ('Spirited Away', 'en.jpg'), ('Parasite', 'en.jpg')]);
    });
  });

  testWidgets('an addon with posters of its own keeps them; an anime is AniList\'s', (t) async {
    await t.runAsync(() async {
      Lang.put('ro', const {});
      local['/movie/930010'] = named(930010, 'Titlul', first: 'The Title', poster: '/ro.jpg');
      Media of(String poster) => Media(id: 930010, title: 'The Title', isTv: false, posterPath: poster, addonId: 'tt930010', addonType: 'movie');
      LocalText.want(of('https://ratings.test/p.jpg'));
      for (var i = 0; i < 40 && of('').shown == 'The Title'; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      expect(of('').shown, 'Titlul');
      expect(of('https://ratings.test/p.jpg').poster(), 'https://ratings.test/p.jpg');
      expect(of('https://images.metahub.space/poster/small/tt930010/img').poster(), endsWith('/ro.jpg'));
      const anime = Media(id: 930010, title: 'Anime', isTv: true, anime: true);
      LocalText.want(anime);
      expect(anime.shown, 'Anime');
    });
  });

  testWidgets('a saved title: its card changes when what it is called comes, asked for once', (t) async {
    Lang.put('ro', const {});
    local['/movie/930020'] = named(930020, 'Salvatul', first: 'Saved', poster: '/ro.jpg');
    const m = Media(id: 930020, title: 'Saved', isTv: false, posterPath: '/en.jpg');
    Widget card() => InLanguage(media: m, builder: (_) => Text('${m.shown} ${m.poster()!.split('/').last}'));
    await t.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: Column(children: [card(), card()])));
    expect(find.text('Saved en.jpg'), findsNWidgets(2));
    for (var i = 0; i < 20 && find.text('Salvatul ro.jpg').evaluate().isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump(const Duration(milliseconds: 130));
    }
    expect(find.text('Salvatul ro.jpg'), findsNWidgets(2));
    expect(foreign(), hasLength(1));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the pages show it: a film, and a person', (t) async {
    Lang.put('es', const {});
    local['/movie/910006'] = named(910006, 'La película', first: 'Film', overview: 'Una historia en español.');
    local['/person/910006'] = {'biography': 'Nació en 1956.'};
    await Bed.pumpShell(t);
    Future<void> see(Widget page, String text) async {
      await Bed.push(t, page);
      for (var i = 0; i < 40 && find.text(text).evaluate().isEmpty; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await Bed.settle(t, rounds: 1);
      }
      expect(find.text(text), findsWidgets);
    }

    await see(DetailsPage(media: film(910006)), 'Una historia en español.');
    expect(find.text('La película'), findsWidgets);
    await see(const PersonPage(id: 910006, name: 'Ann', profilePath: null), 'Nació en 1956.');
  });
}

/// Whether the English is there to be seen (not only its room).
bool tester(WidgetTester t) {
  final v = find.byType(Visibility);
  return v.evaluate().isEmpty || t.widget<Visibility>(v.first).visible;
}
