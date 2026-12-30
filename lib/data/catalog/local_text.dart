import 'dart:async';
import 'dart:collection' show Queue;

import 'package:flutter/foundation.dart';

import '../../core/lang.dart';
import '../translation/translation_service.dart';
import 'meta_addons.dart';
import 'tmdb.dart';

/// What titles are called, their posters, and what they and people say about themselves (a plot, a
/// tagline, an episode's name, an actor's story), in the interface's language.
///
/// VyseTV asks for everything in English, and keeps it so: the sources, downloads, trackers and
/// parties find a title by its English name. This only finds what to show in its place: TMDB's own
/// text in the language where it has one (written by people), else Google's translation of the
/// English. Nothing is asked for while the interface is in English.
abstract final class LocalText {
  static bool get on => Lang.code.value.split('_').first != 'en';

  /// The language as TMDB takes it: `ar`, `pt-BR`.
  static String get tag => on ? Lang.code.value.replaceAll('_', '-') : 'en';

  /// How long a page waits for its texts before it shows the English: what comes later is there
  /// the next time.
  static const _patience = Duration(seconds: 3);

  // ── what is known ──

  static const _most = 3000;
  static final _said = <String, String>{};
  static final _asked = <String, Future<Map<String, dynamic>>>{};
  static final _machine = <String, Future<String?>>{};
  static final _logos = <String, Future<String?>>{};
  static String _of = 'en';

  /// Forgets another language's texts.
  static void _fresh() {
    if (_of == Lang.code.value) return;
    _of = Lang.code.value;
    debugReset();
  }

  @visibleForTesting
  static void debugReset() {
    _said.clear();
    _asked.clear();
    _machine.clear();
    _logos.clear();
    _shown.clear();
    _looked.clear();
    _posters.clear();
    _failed = 0;
    _restUntil = null;
  }

  /// What the English [text] is in the language, if it is known already.
  static String? of(String text) {
    if (!on) return text;
    _fresh();
    return _said[text];
  }

  /// [text] (a name, a tagline) in the language when TMDB gave it, else as it is.
  static String name(String text) => of(text) ?? text;

  static void _pair(String? english, Object? local) {
    final en = english ?? '', to = local is String ? local.trim() : '';
    if (en.isEmpty || to.isEmpty) return;
    _said.remove(en);
    _said[en] = to;
    while (_said.length > _most) {
      _said.remove(_said.keys.first);
    }
  }

  // ── TMDB's own ──

  /// TMDB's answer at [path] in the language: empty when it can't be had (asked again next time).
  static Future<Map<String, dynamic>> _ask(String path, {String? append}) {
    _fresh();
    final key = '$path|${append ?? ''}';
    return _asked[key] ??= Tmdb.get(path, {'language': tag, 'append_to_response': ?append}).catchError((Object _) {
      _asked.remove(key);
      return const <String, dynamic>{};
    });
  }

  static Future<Map<String, dynamic>> _soon(Future<Map<String, dynamic>> f) => f.timeout(_patience, onTimeout: () => const {});

  /// [m] as TMDB counts it: an addon's title once it is matched. Null for anime (AniList's), and
  /// for what TMDB doesn't know.
  static Future<Media?> _known(Media m) async {
    if (m.anime) return null;
    if (m.tmdbKnown) return m;
    try {
      return await MetaAddons.twin(m);
    } catch (_) {
      return null;
    }
  }

  static String _path(Media m) => '/${m.isTv ? 'tv' : 'movie'}/${m.id}';

  /// [english] details, once the texts that go with them are here too.
  static Future<MediaDetails> details(Media m, Future<MediaDetails> english) {
    if (!on || m.anime) return english;
    return _details(m, english);
  }

  static Future<MediaDetails> _details(Media m, Future<MediaDetails> english) async {
    // (asked for beside the English, not after it)
    const more = 'recommendations,similar';
    final early = m.tmdbKnown ? _ask(_path(m), append: more) : null;
    final d = await english;
    final j = await _soon(early ?? (d.media.tmdbKnown ? _ask(_path(d.media), append: more) : Future.value(const {})));
    if (j.isNotEmpty) await _within(Future.wait([_learn(j, tv: d.media.isTv, as: {m.key, d.media.key}), _learnAll(j)]));
    for (final en in {d.media.overview, m.overview}) {
      _pair(en, j['overview']);
    }
    _pair(d.tagline, j['tagline']);
    final names = {
      for (final s in _maps(j['seasons'])) s['season_number']: s['name'],
    };
    for (final s in d.seasons) {
      if (!_numbered(s.name)) _pair(s.name, _named(names[s.number]));
    }
    return d;
  }

  /// [english] details of a person, once their story is here too.
  static Future<PersonDetails> person(int id, Future<PersonDetails> english) {
    if (!on) return english;
    final asked = _ask('/person/$id', append: 'combined_credits');
    return english.then((d) async {
      final j = await _soon(asked);
      _pair(d.biography, j['biography']);
      await _within(_learnAll(j));
      return d;
    });
  }

  /// A season's [english] episodes, once their names and plots are here too ([of] reads one).
  static Future<List<T>> episodes<T>(
    Media show,
    int season,
    Future<List<T>> english,
    ({int number, String name, String overview}) Function(T episode) of,
  ) {
    if (!on || show.anime) return english;
    final asked = _known(show).then<Map<String, dynamic>>((k) => k == null ? const <String, dynamic>{} : _ask('/tv/${k.id}/season/$season'));
    return english.then((list) async {
      final local = {for (final e in _maps((await _soon(asked))['episodes'])) e['episode_number']: e};
      for (final x in list) {
        final e = of(x), l = local[e.number];
        if (l == null) continue;
        _pair(e.overview, l['overview']);
        if (!_numbered(e.name)) _pair(e.name, _named(l['name']));
      }
      return list;
    });
  }

  static List<Map<String, dynamic>> _maps(Object? v) => [
    if (v is List)
      for (final x in v)
        if (x is Map<String, dynamic>) x,
  ];

  /// Whether a name is only a word and a number ("Episode 5", "الحلقة 5"): what TMDB says when
  /// it has no name in a language.
  static bool _numbered(String name) => RegExp(r'^\D{0,16}\d+\D{0,3}$').hasMatch(name.trim());
  static Object? _named(Object? name) => name is String && !_numbered(name) ? name : null;

  // ── titles and posters ──

  /// What a title is called and its poster, in the language: null where TMDB has none of its own
  /// (it then answers in the title's first language, Japanese say, and the English is better).
  static final _shown = <String, ({String? title, String? poster})>{};
  static final _looked = <String>{};
  static final _posters = <String, Future<String?>>{};
  static final _titles = _Turns(6), _pictures = _Turns(8);

  /// Fires when titles or posters came that a card may be showing in English.
  static final changed = _Changes();

  /// What to call [m] on screen.
  static String title(Media m) => _called(m)?.title ?? m.title;

  /// The path of the poster to show for [m]. (An addon with posters of its own keeps them.)
  static String? poster(Media m) {
    final own = m.posterPath;
    if (m.isAddon && own != null && own.startsWith('http') && !own.contains('metahub.space') && !own.contains('image.tmdb.org')) return own;
    return _called(m)?.poster ?? own;
  }

  static ({String? title, String? poster})? _called(Media m) {
    if (!on || m.anime) return null;
    _fresh();
    return _shown[m.key];
  }

  /// Looks up what [m] is called, for a title no list just brought (My List, an addon's).
  static void want(Media m) {
    if (!on || m.anime) return;
    _fresh();
    if (_looked.contains(m.key)) return;
    _looked.add(m.key);
    final code = Lang.code.value;
    unawaited(_titles.run(() async {
      if (code != Lang.code.value) return;
      final k = await _known(m);
      if (k == null) return;
      final j = await _ask(_path(k));
      if (code != Lang.code.value) return;
      if (j.isEmpty) {
        _looked.remove(m.key); // (asked again when it is next shown)
        return;
      }
      _pair(m.overview, j['overview']);
      await _learn(j, tv: k.isTv, as: {m.key, k.key});
    }).catchError((Object _) {}));
  }

  /// [english], a page of titles asked for at [path], once what they are called is here too.
  static Future<Map<String, dynamic>> list(String path, Map<String, String> query, Future<Map<String, dynamic>> english) {
    if (!on) return english;
    _fresh();
    final asked = Tmdb.get(path, {...query, 'language': tag}).catchError((Object _) => const <String, dynamic>{});
    return english.then((e) async {
      await _within(_learnAll(await _soon(asked), english: e));
      return e;
    });
  }

  /// (a poster that takes longer to look into is swapped in later: [changed])
  static Future<void> _within(Future<Object?> f) async {
    try {
      await f.timeout(const Duration(milliseconds: 600));
    } catch (_) {} // (never fails the page it goes with)
  }

  /// Every title in [j]: a page of results, a collection, a person's credits, what goes with a title.
  static Future<void> _learnAll(Map<String, dynamic> j, {Map<String, dynamic>? english}) async {
    final code = Lang.code.value;
    final plots = {
      for (final x in [..._maps(english?['results']), ..._maps(english?['parts'])]) x['id']: x['overview'],
    };
    final waits = <Future<void>>[];
    void all(Object? list, {bool? tv}) {
      for (final x in _maps(list)) {
        if (x['id'] is! int || x['media_type'] == 'person' || (x['title'] ?? x['name']) is! String) continue;
        final en = plots[x['id']];
        if (en is String) _pair(en, x['overview']);
        waits.add(_learn(x, tv: tv ?? (x['media_type'] == 'tv' || x.containsKey('first_air_date')), check: waits.length < 60));
      }
    }

    if (code != _of) return;
    final credits = j['combined_credits'], tv = j.containsKey('first_air_date');
    all(j['results']);
    all(j['parts'], tv: false);
    for (final k in const ['recommendations', 'similar']) {
      if (j[k] case final Map<String, dynamic> r) all(r['results'], tv: tv);
    }
    if (credits is Map<String, dynamic>) {
      all(credits['cast']);
      all(credits['crew']);
    }
    await Future.wait(waits);
  }

  /// Keeps what [j], TMDB's answer in the language, calls a title. A poster of a title made in a
  /// third language is only taken once TMDB says it is in this one ([check]).
  static Future<void> _learn(Map<String, dynamic> j, {required bool tv, Set<String> as = const {}, bool check = true}) async {
    final id = j['id'];
    if (id is! int) return;
    final keys = {'${tv ? 'tv' : 'movie'}/$id', ...as}, code = _of, base = code.split('_').first;
    final name = j['title'] ?? j['name'], first = j['original_title'] ?? j['original_name'], from = j['original_language'] ?? 'en';
    final path = j['poster_path'];
    final title = name is String && name.trim().isNotEmpty && (from == base || name != first) ? name.trim() : null;
    final sure = from == 'en' || from == base;
    void keep(String? poster) {
      final now = (title: title, poster: poster);
      var news = false;
      for (final k in keys) {
        _looked.add(k);
        if (_shown.remove(k) != now) news = true;
        _shown[k] = now;
      }
      while (_shown.length > _most) {
        final old = _shown.keys.first;
        _shown.remove(old);
        _looked.remove(old);
      }
      if (news) changed.soon();
    }

    final known = _shown[keys.first]?.poster;
    keep(sure && path is String ? path : known);
    if (sure || path is! String || known != null || !check) return;
    final own = await (_posters[keys.first] ??= _pictures.run(() async {
      final p = _maps((await Tmdb.get('/${keys.first}/images', {'include_image_language': base}))['posters']);
      final mine = p.firstWhere((x) => x['file_path'] == path, orElse: () => p.firstOrNull ?? const {});
      return mine['file_path'] as String?;
    }).catchError((Object _) {
      _posters.remove(keys.first);
      return null;
    }));
    if (own != null && code == _of) keep(own);
  }

  // ── one text ──

  /// The English [text] in the language: TMDB's plot when it is that of [about], else Google's
  /// translation, else (neither can be had) as it is.
  static Future<String> say(String text, {Media? about}) async {
    if (!on) return text;
    final has = of(text);
    if (has != null) return has;
    if (about != null) {
      final m = await _known(about);
      if (m != null) {
        final plot = (await _soon(_ask(_path(m))))['overview'];
        if (plot is String && plot.trim().isNotEmpty) {
          _pair(text, plot);
          return plot.trim();
        }
      }
    }
    if (text.trim().isEmpty) return text;
    _fresh();
    final machine = await (_machine[text] ??= _translate(text));
    return machine ?? text;
  }

  /// Translates (a test does it without Google).
  @visibleForTesting
  static Future<String> Function(String text, String to) google = AiTranslationService.instance.google;

  // Google's public translator is shared by everyone: few at a time, and left alone for a while
  // when it has had enough.
  static final _turns = _Turns(4);
  static int _failed = 0;
  static DateTime? _restUntil;

  static Future<String?> _translate(String text) {
    final code = Lang.code.value;
    final base = code.split('_').first;
    final to = base == 'zh' ? tag : base;
    return _turns.run(() async {
      final rest = _restUntil;
      if (code != Lang.code.value || (rest != null && DateTime.now().isBefore(rest))) {
        _machine.remove(text)?.ignore();
        return null;
      }
      try {
        final said = (await google(text, to)).trim();
        _failed = 0;
        if (code == Lang.code.value) _pair(text, said);
        return said.isEmpty ? null : said;
      } catch (_) {
        if (++_failed >= 3) {
          _failed = 0;
          _restUntil = DateTime.now().add(const Duration(minutes: 5));
        }
        _machine.remove(text)?.ignore();
        return null;
      }
    });
  }

  // ── logos ──

  /// [m]'s logo drawn in the language, null when TMDB has none.
  static Future<String?> logo(Media m) {
    if (!on || m.anime) return Future.value();
    _fresh();
    return _logos[m.key] ??= _logo(m).catchError((Object _) {
      _logos.remove(m.key);
      return null;
    });
  }

  static Future<String?> _logo(Media m) async {
    final k = await _known(m);
    if (k == null) return null;
    final parts = Lang.code.value.split('_');
    return Tmdb.logo(k, language: parts.first, country: parts.length > 1 ? parts.last : null);
  }
}

/// At most so many at a time; the rest wait their turn.
class _Turns {
  _Turns(this.most);
  final int most;
  int _running = 0;
  final _waiting = Queue<Completer<void>>();

  Future<T> run<T>(Future<T> Function() job) async {
    if (_running >= most) {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    } else {
      _running++;
    }
    try {
      return await job();
    } finally {
      if (_waiting.isEmpty) {
        _running--;
      } else {
        _waiting.removeFirst().complete();
      }
    }
  }
}

/// Tells its listeners once for all that came within a moment.
class _Changes extends ChangeNotifier {
  Timer? _soon;
  void soon() {
    if (!hasListeners) return;
    _soon ??= Timer(const Duration(milliseconds: 120), () {
      _soon = null;
      notifyListeners();
    });
  }
}
