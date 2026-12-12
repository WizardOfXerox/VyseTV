// Made-up novels and radio stations for the pages that came with WizardOfXerox's fork: three
// novel sources (answered in place of their plugins: NovelPlugins.debugAsk), a favorite and a
// novel being read, and SomaFM's and Radio Browser's answers (as fake network replies).
//
// Never opens lib/services or lib/models: novels, chapters and stations are made by the data
// layer's own parsers.
import 'package:flutter/foundation.dart';
import 'package:vyse_tv/data/novel/novel_library.dart';
import 'package:vyse_tv/data/novel/novel_plugins.dart';
import 'package:vyse_tv/data/radio/radio_player.dart';
import 'package:vyse_tv/data/radio/radio_service.dart';

import 'fake_net.dart';

const _repo = 'https://plugins.test/novels/plugins.min.json';

final fakeNovelSources = const [
  NovelSource(repoUrl: _repo, pluginId: 'novelfire', name: 'Novel Fire', lang: 'English', site: 'https://novelfire.test', version: '1.2.0'),
  NovelSource(repoUrl: _repo, pluginId: 'royalroad', name: 'Royal Road', lang: 'English', site: 'https://royalroad.test', version: '2.0.1'),
  NovelSource(repoUrl: _repo, pluginId: 'syosetu', name: 'Syosetu', lang: 'Japanese', site: 'https://syosetu.test', version: '1.0.0'),
];

const _titles = [
  'Shadow Slave',
  'Lord of the Mysteries',
  'The Beginning After the End',
  'Reverend Insanity',
  'Omniscient Reader',
  'Mother of Learning',
  'Release That Witch',
  'A Practical Guide to Evil',
  'Super Supportive',
  'The Wandering Inn',
  'Beware of Chicken',
  'He Who Fights With Monsters, a Very Long Title That Has to Be Cut Short',
];

Map<String, Object?> _item(NovelSource s, int i) => {
  'name': _titles[i % _titles.length],
  'path': '/book/${s.pluginId}/$i',
  'cover': 'https://covers.test/${s.pluginId}/$i.jpg',
};

/// What a fake plugin answers to [call].
Future<Object?> _answer(NovelSource s, String call, Map<String, Object?> args) async {
  switch (call) {
    case '__novelPopular':
      final page = (args['page'] as int?) ?? 1;
      if (page > 3) return {'items': const []};
      return {'items': [for (var i = 0; i < 12; i++) _item(s, (page - 1) * 12 + i)]};
    case '__novelSearch':
      final q = '${args['query']}'.toLowerCase();
      return {
        'items': [
          for (var i = 0; i < _titles.length; i++)
            if (_titles[i].toLowerCase().contains(q)) _item(s, i),
        ],
      };
    case '__novelInfo':
      return {
        'filters': {
          'sort': {
            'type': 'Picker',
            'label': 'Sort by',
            'value': 'popular',
            'options': [
              {'label': 'Popular', 'value': 'popular'},
              {'label': 'Rating', 'value': 'rating'},
              {'label': 'New', 'value': 'new'},
            ],
          },
          'genres': {
            'type': 'Checkbox',
            'label': 'Genres',
            'value': <String>[],
            'options': [
              for (final g in const ['Action', 'Fantasy', 'Romance', 'Mystery', 'Comedy', 'Horror', 'Slice of life']) {'label': g, 'value': g.toLowerCase()},
            ],
          },
          'completed': {'type': 'Switch', 'label': 'Completed only', 'value': false},
        },
      };
    case '__novelDetails':
      return _details();
    case '__novelPage':
      return {
        'chapters': [
          for (var c = 49; c <= 60; c++) {'name': 'Chapter $c: Later', 'path': '/ch/$c'},
        ],
      };
    case '__novelChapter':
      final p = StringBuffer('<h2>${args['path']}</h2>');
      for (var i = 0; i < 30; i++) {
        p.write('<p>Paragraph ${i + 1}. The wind howled over the broken stones of the Forgotten Shore as Sunny climbed, '
            'one hand after another, toward the light that never seemed to come any closer than it was the night before.</p>');
      }
      return {'html': '$p'};
  }
  return null;
}

Map<String, Object?> _details() => {
        'author': 'Guiltythree',
        'status': 'Ongoing',
        'summary': 'Growing up in poverty, Sunny never expected anything good from life. However, even he did not anticipate being chosen by the Nightmare Spell '
            'and becoming one of the Awakened, an elite group of people gifted with supernatural powers. Transported into a ruined magical world, he '
            'found himself facing against terrible monsters, and other Awakened, in a deadly battle of survival.',
        'genres': ['Action', 'Adventure', 'Fantasy', 'Mystery'],
        'totalPages': 2,
        'chapters': [
          for (var c = 1; c <= 48; c++) {'name': 'Chapter $c: ${c.isEven ? 'Nightmare Begins' : 'The First Trial of a Very Long Road Ahead'}', 'path': '/ch/$c', 'releaseTime': '2024-0${1 + c % 9}-1${c % 9}'},
        ],
      };

/// Puts the made-up novel sources in place, a novel in Favorites and one being read.
Future<void> installFakeNovels() async {
  NovelPlugins.debugSources = fakeNovelSources;
  NovelPlugins.debugAsk = _answer;
  await NovelSourcesPrefs.reload();
  await NovelFavorites.reload();
  NovelHistory.reload();
  final fire = fakeNovelSources.first;
  final list = NovelPlugins.parseNovelList({'items': [_item(fire, 1), _item(fire, 4)]}, fire);
  for (final n in list) {
    if (!NovelFavorites.contains(n)) await NovelFavorites.toggle(n);
  }
  final details = NovelPlugins.parseNovelDetails(_details(), fire, list.first);
  await NovelHistory.save(list.first, 6, .4, details.chapters);
}

/// A made-up novel of Novel Fire's, as its card carries it: [index] 1 is the one being read
/// (chapter 7) and in Favorites. (Dynamic: the novel's type lives in lib/models, which the
/// tests keep out of.)
dynamic fakeNovel({int index = 0}) {
  final s = fakeNovelSources.first;
  return NovelPlugins.parseNovelList({'items': [_item(s, index)]}, s).first;
}

/// The made-up novel's chapters, as its details page lists them.
dynamic fakeChapters() {
  final s = fakeNovelSources.first;
  return NovelPlugins.parseNovelDetails(_details(), s, fakeNovel()).chapters;
}

/// SomaFM's channels and Radio Browser's stations, for [Bed.boot]'s `route`.
FakeReply? fakeRadio(String method, Uri uri) {
  if (uri.host == 'api.somafm.com') {
    return FakeReply.json({
      'channels': [
        for (final (i, name) in const ['Groove Salad', 'Drone Zone', 'DEF CON Radio', 'Space Station Soma', 'Secret Agent', 'Lush'].indexed)
          {
            'id': name.toLowerCase().replaceAll(' ', ''),
            'title': name,
            'description': 'A nicely chilled plate of ambient beats and grooves, number ${i + 1}.',
            'genre': i.isEven ? 'ambient|electronica' : 'lounge',
            'image': 'https://somafm.test/img/$i.png',
            'lastPlaying': 'Artist $i - Song title $i',
            'playlists': [
              {'url': 'https://somafm.com/$i.pls', 'format': 'mp3', 'quality': 'highest'},
            ],
          },
      ],
    });
  }
  if (uri.host.endsWith('api.radio-browser.info')) {
    return FakeReply.json([
      for (var i = 0; i < 14; i++)
        {
          'stationuuid': 'uuid-$i',
          'name': i == 3 ? 'Radio with a Very Long Name That Will Not Fit in Its Tile at All' : 'Station $i FM',
          'url_resolved': 'https://streams.test/$i.mp3',
          'url': 'https://streams.test/$i.mp3',
          'favicon': 'https://favicons.test/$i.png',
          'tags': 'jazz,lofi,chill',
          'country': i.isEven ? 'Japan' : 'Germany',
          'countrycode': i.isEven ? 'JP' : 'DE',
          'codec': 'MP3',
          'bitrate': 128,
          'votes': 1000 - i,
          'lastcheckok': 1,
        },
    ]);
  }
  return null;
}

/// A station on show as playing (nothing is sent to the audio engine).
void showFakeStation() {
  final stations = RadioService.parseRadioBrowserJson('[{"stationuuid":"uuid-0","name":"Station 0 FM","url_resolved":"https://streams.test/0.mp3","favicon":"https://favicons.test/0.png","tags":"jazz,lofi","country":"Japan","countrycode":"JP","lastcheckok":1}]');
  RadioPlayer.instance.debugShow(stations.first);
}

/// Takes the made-up novels away again.
void removeFakeNovels() {
  NovelPlugins.debugSources = null;
  NovelPlugins.debugAsk = null;
  debugPrint('fake novels removed');
}
