// A plugin repository's 18+ plugins start off, and Android's downloaded updates don't pile up.
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/sources/addons.dart';
import 'package:vyse_tv/data/sources/plugins/js_plugins.dart';
import 'package:vyse_tv/data/updates/updater.dart';

const _list = [PluginCatalog(id: 'hot', name: 'Hot', type: 'movie')];
const _clean = PluginEntry(id: 'drama', name: 'Drama', url: 'https://example.com/drama.js', catalogs: _list);
const _adult = PluginEntry(id: 'late', name: 'Late', url: 'https://example.com/late.js', adult: true, catalogs: _list);
const _comic = PluginEntry(id: 'pages', name: 'Pages', url: 'https://example.com/pages.js', comic: true, catalogs: _list);
const _adultComic = PluginEntry(id: 'latepages', name: 'Late pages', url: 'https://example.com/lp.js', comic: true, adult: true, catalogs: _list);
const _pack = PluginRepoInfo(url: 'https://example.com/pack.json', name: 'Everything', plugins: [_clean, _adult, _comic, _adultComic]);

List<String> _shown(Addon a) => [for (final c in a.catalogs) c.id];

void main() {
  test('a pack just added: its 18+ plugins are off, the others on', () {
    final a = Addon.ofPlugins(_pack);
    expect(_comic.comic && _adultComic.comic, isTrue);
    expect(_shown(a), ['drama/hot']);
    expect([for (final p in _pack.plugins) a.pluginOn(p)], [true, false, true, false]);
  });

  test('a pack added before this: what it had turned on by itself goes off too', () {
    final a = Addon.ofPlugins(_pack, browse: ['drama', 'late']);
    expect(_shown(a), ['drama/hot']);
    expect(a.pluginOn(_adult), isFalse);
    expect(a.pluginOn(_adultComic), isFalse);
  });

  test('one turned on by hand stays on, also once saved and read again', () {
    final a = Addon.ofPlugins(_pack, browse: ['drama', 'late'], adultOn: ['late', 'latepages']);
    expect(_shown(a), ['drama/hot', 'late/hot']);
    final again = Addon.fromJson(a.toJson())!.copyWith(enabled: true);
    expect(again.adultOn, ['late', 'latepages']);
    expect([for (final p in _pack.plugins) again.pluginOn(p)], [true, true, true, true]);
  });

  test('18+ rows on Home are off until turned on', () {
    expect(AppSettings.showAdultHomeCatalogs.fallback, isFalse);
  });

  test('Android: an update goes once it is installed, and an unused one after half an hour', () {
    bool gone(String name, Duration age, {bool android = true}) => Updater.downloadIsStale(name, age, current: '1.1.9', android: android);
    const now = Duration(seconds: 5);
    expect(gone('VyseTV-1.1.9.apk', now), isTrue);
    expect(gone('VyseTV-1.1.8.apk', now), isTrue);
    expect(gone('VyseTV-1.1.10.apk', now), isFalse, reason: 'Android may be asking about it');
    expect(gone('VyseTV-1.1.10.apk.part', now), isFalse);
    expect(gone('VyseTV-1.1.10.apk', const Duration(minutes: 31)), isTrue);
    expect(gone('VyseTV-1.1.10.apk.part', const Duration(minutes: 31)), isTrue);
    // a computer keeps its two days
    expect(gone('VyseTV-1.1.9.exe', const Duration(hours: 5), android: false), isFalse);
    expect(gone('VyseTV-1.1.9.exe', const Duration(days: 3), android: false), isTrue);
  });
}
