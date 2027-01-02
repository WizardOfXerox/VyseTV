import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/sources/plugins/plugin_index.dart';

void main() {
  test('falls back to communityPluginIndexUrl when accountServer is empty', () {
    expect(PluginIndex.resolveUrl(''), communityPluginIndexUrl);
    expect(PluginIndex.resolveUrl('   '), communityPluginIndexUrl);
    expect(
      PluginIndex.resolveUrl('https://accounts.example.com'),
      'https://accounts.example.com/plugins/index.json',
    );
  });

  test('parses community index schema and deduplicates canonical URLs', () {
    final data = PluginIndexData.parse('''
    {
      "v": 1,
      "updated": "2027-01-02T04:00:00Z",
      "repos": [
        {
          "url": "https://raw.githubusercontent.com/D3adlyRocket/All-in-One-Nuvio/main/manifest.json",
          "kind": "scrapers",
          "name": "D3adlyRocket",
          "author": "D3adlyRocket",
          "description": "Multi language premium provider.",
          "plugins": 66,
          "names": ["AllAnime", "4KHDHub"],
          "languages": ["en", "hi"],
          "types": ["movie", "tv"],
          "featured": true,
          "adult": false
        },
        {
          "url": "https://raw.githubusercontent.com/D3adlyRocket/All-in-One-Nuvio/refs/heads/main/manifest.json",
          "kind": "scrapers",
          "name": "D3adlyRocket dup",
          "plugins": 10,
          "featured": false
        }
      ]
    }
    ''');
    expect(data.built, DateTime.utc(2027, 1, 2, 4, 0, 0));
    expect(data.repos, hasLength(1));
    expect(data.repos.first.name, 'D3adlyRocket');
    expect(data.repos.first.featured, isTrue);
    expect(data.repos.first.plugins, 66);
  });
}
