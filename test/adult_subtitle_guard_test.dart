import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/catalog/meta_addons.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart';

void main() {
  test('MetaAddons.isAdultOrigin detects hentai/nsfw plugin IDs without matching normal titles', () {
    const hentai = Media(
      id: 0,
      title: 'Euphoria',
      isTv: true,
      addonId: 'vp:hentaigasm:series::euphoria',
      addonType: 'series',
    );
    const normal = Media(
      id: 0,
      title: 'Euphoria',
      isTv: true,
      addonId: 'tt8772296',
      addonType: 'series',
    );

    expect(MetaAddons.isAdultOrigin(hentai), isTrue);
    expect(MetaAddons.isAdultOrigin(normal), isFalse);
  });

  test('MetaAddons.twin skips TMDB lookup for adult plugin items', () async {
    const hentai = Media(
      id: 0,
      title: 'Euphoria',
      isTv: true,
      addonId: 'vp:hentaigasm:series::euphoria',
      addonType: 'series',
    );

    expect(await MetaAddons.twin(hentai), isNull);
  });
}
