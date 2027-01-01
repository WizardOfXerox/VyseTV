import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';

import '../../core/interface_scale.dart' show InterfaceScale;
import '../../core/lang.dart';
import '../../core/platform/tizen_tv.dart';
import '../../core/nav_sections.dart';
import '../../mpv/mpv.dart' show Upscaler;
import '../app_settings.dart';
import '../catalog/unreleased.dart' show UnreleasedMode;
import '../catalog/tmdb_key.dart' show TmdbKey;
import '../music/music_player.dart' show musicEqPresets;
import '../net.dart' show EncryptedDns;
import '../../core/lean.dart';
import '../../screens/home/home_look.dart' show HomeCardSize, HomeCards;
import '../playback/intro_db.dart' show SegmentKind;
import '../playback/player_buffer.dart';
import '../playback/player_engine.dart';
import '../sources/addons.dart';
import '../sources/debrid/debrid.dart';
import '../sources/film_sources/febbox_account.dart';
import '../sources/film_sources/film_sources.dart' show FilmSource;
import '../sources/film_sources/source_settings.dart';
import '../sources/torrents.dart';
import '../subtitles/subtitle_style.dart';
import '../trackers/wetrakr_tracker.dart';
import '../usenet/newznab.dart' show Newznab;
import '../usenet/nntp.dart' show NntpResult, NntpTarget, nntpResultText, testProvider;
import '../usenet/usenet_profile_json.dart';
import '../usenet/usenet_sources.dart';

/// Everything Edit on your phone can change, in the order and words of Settings. The phone page
/// draws whatever this describes (it knows controls, not settings), so a setting added here shows
/// up there with no change to the page. Every change that comes back is checked against what is
/// described here before anything is set: a change the TV doesn't offer is dropped.

/// A line the phone shows under something after the TV acted on it.
class PhoneNote {
  const PhoneNote(this.text, {this.bad = false});
  final String text;
  final bool bad;
  Map<String, Object?> toJson() => {'text': text, if (bad) 'bad': true};
}

/// What a change from the phone did: [what] for the TV's own screen ("Text size: 32"), [note]
/// for the phone, next to what changed.
class PhoneTook {
  const PhoneTook(this.what, [this.note]);
  final String? what;
  final PhoneNote? note;
}

abstract class PhoneItem {
  PhoneItem(this.id, this.title, [this.sub]);
  final String id;
  final String title;
  final String? sub;
  String get kind;
  Map<String, Object?> get fields => const {};

  /// What changes what this shows, so the TV sends its settings again.
  List<Listenable> get watched => const [];

  Map<String, Object?> toJson() => {'id': id, 'kind': kind, 'title': title, 'sub': ?sub, ...fields};

  /// Takes a change from the phone. Null: it made no sense here, and nothing changed.
  Future<PhoneTook?> take(Map<String, Object?> change);
}

class PhoneSection {
  const PhoneSection(this.id, this.title, this.blurb, this.items);
  final String id;
  final String title;
  final String blurb;
  final List<PhoneItem> items;
  Map<String, Object?> toJson() => {'id': id, 'title': title, 'blurb': blurb, 'items': [for (final i in items) i.toJson()]};
}

/// A heading inside a section.
class _Group extends PhoneItem {
  _Group(String title) : super('group.$title', title);
  @override
  String get kind => 'group';
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async => null;
}

class _Toggle extends PhoneItem {
  _Toggle(this.setting, String title, [String? sub]) : super(setting.key, title, sub);
  final Setting<bool> setting;
  @override
  String get kind => 'toggle';
  @override
  Map<String, Object?> get fields => {'value': setting.value};
  @override
  List<Listenable> get watched => [setting];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final v = change['v'];
    if (v is! bool) return null;
    setting.set(v);
    return PhoneTook(v ? tr('{title}: on', {'title': title}) : tr('{title}: off', {'title': title}));
  }
}

/// One of a few values: pills, colour dots, or a list for long ones ([kind] `select`).
class _Choice<T> extends PhoneItem {
  _Choice(this.setting, String title, this.options, {String? sub, this.kind = 'choice', this.colors = const {}, this.shown}) : super(setting.key, title, sub);
  final Setting<T> setting;
  final List<(T, String)> options;
  final Map<T, int> colors;

  /// The option to show as picked for a saved value, when that value is not one of [options].
  final T Function(T)? shown;
  @override
  final String kind;
  @override
  Map<String, Object?> get fields => {
    'value': shown?.call(setting.value) ?? setting.value,
    'options': [
      for (final (v, l) in options) {'v': v, 'l': l, if (colors[v] case final c?) 'c': cssColor(c)},
    ],
  };
  @override
  List<Listenable> get watched => [setting];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final v = change['v'];
    for (final (o, l) in options) {
      if (o == v || (o is int && v is num && v == o)) {
        setting.set(o);
        return PhoneTook(l.isEmpty ? title : '$title: $l');
      }
    }
    return null;
  }
}

/// A number stepped through with − and +. [fmt] says how the phone writes it: `tenths` (25 is
/// 2.5), `percent`, `delay` (milliseconds as ±s), or `plain`; [zero] is what 0 is called.
class _Stepper extends PhoneItem {
  _Stepper(this.setting, String title, {required this.min, required this.max, required this.step, this.fmt = 'plain', this.zero, String? sub})
    : super(setting.key, title, sub);
  final Setting<int> setting;
  final int min, max, step;
  final String fmt;
  final String? zero;
  @override
  String get kind => 'stepper';
  @override
  Map<String, Object?> get fields => {'value': setting.value, 'min': min, 'max': max, 'step': step, 'fmt': fmt, 'zero': ?zero};
  @override
  List<Listenable> get watched => [setting];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final v = change['v'];
    if (v is! num || v != v.roundToDouble()) return null;
    final n = v.toInt();
    if (n < min || n > max || (n - min) % step != 0) return null;
    setting.set(n);
    return PhoneTook('$title: ${_label(n)}');
  }

  String _label(int n) {
    if (n == 0 && zero != null) return zero!;
    return switch (fmt) {
      'tenths' => (n / 10).toStringAsFixed(n % 10 == 0 ? 0 : 1),
      'percent' => '$n%',
      'delay' => '${n > 0 ? '+' : '−'}${(n.abs() / 1000).toStringAsFixed(2)} s',
      _ => '$n',
    };
  }
}

class _Text extends PhoneItem {
  _Text(this.setting, String title, {required this.max, this.placeholder, String? sub}) : super(setting.key, title, sub);
  final Setting<String> setting;
  final int max;
  final String? placeholder;
  @override
  String get kind => 'text';
  @override
  Map<String, Object?> get fields => {'value': setting.value, 'max': max, 'placeholder': ?placeholder};
  @override
  List<Listenable> get watched => [setting];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final v = change['v'];
    if (v is! String) return null;
    final t = v.trim();
    if (t.isEmpty || t.length > max) return null;
    setting.set(t);
    return PhoneTook('$title: $t');
  }
}

String _size(int mb) => mb >= 1024 ? '${mb ~/ 1024} GB' : '$mb MB';

/// Your trackers, typed on the phone: addresses split by spaces, commas or lines. Empty clears them.
class _Trackers extends PhoneItem {
  _Trackers() : super(AppSettings.torrentTrackers.key, tr('Your trackers'), tr('Added to every torrent. Separate them with spaces'));
  @override
  String get kind => 'text';
  @override
  Map<String, Object?> get fields => {'value': Torrents.yourTrackers.join(' '), 'max': 4000, 'placeholder': 'udp://tracker.example.org:1337/announce'};
  @override
  List<Listenable> get watched => [AppSettings.torrentTrackers];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final v = change['v'];
    if (v is! String || v.length > 4000) return null;
    final list = Torrents.trackersIn(v);
    AppSettings.torrentTrackers.set(list.join('\n'));
    return PhoneTook(tr('Your trackers: {n}', {'n': list.length}));
  }
}

/// One of the player's skip buttons, on or off (AppSettings.skipButtonsOff lists the ones off).
class _SkipButton extends PhoneItem {
  _SkipButton(this.segment, String title) : super('play.skip.${segment.name}', title);
  final SegmentKind segment;
  static Set<String> get _off => AppSettings.skipButtonsOff.value.split(',').where((s) => s.isNotEmpty).toSet();
  @override
  String get kind => 'toggle';
  @override
  Map<String, Object?> get fields => {'value': !_off.contains(segment.name)};
  @override
  List<Listenable> get watched => [AppSettings.skipButtonsOff];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final v = change['v'];
    if (v is! bool) return null;
    final off = _off;
    v ? off.remove(segment.name) : off.add(segment.name);
    AppSettings.skipButtonsOff.set([for (final k in SegmentKind.values) if (off.contains(k.name)) k.name].join(','));
    return PhoneTook(v ? tr('{title}: on', {'title': segment.action}) : tr('{title}: off', {'title': segment.action}));
  }
}

/// A list in an order of your own, each one on or off: the navbar, the film sources.
class _Order<T> extends PhoneItem {
  _Order(
    String id,
    String title, {
    String? sub,
    required this.list,
    required this.idOf,
    required this.labelOf,
    required this.isOn,
    required this.setOrder,
    required this.setOn,
    required this.reset,
    required this.watched,
    this.minOn = 1,
  }) : super(id, title, sub);
  final List<T> Function() list;
  final String Function(T) idOf;
  final String Function(T) labelOf;
  final bool Function(T) isOn;
  final void Function(List<T>) setOrder;
  final void Function(T, bool) setOn;
  final void Function() reset;
  final int minOn;
  @override
  final List<Listenable> watched;
  @override
  String get kind => 'order';
  @override
  Map<String, Object?> get fields => {
    'items': [for (final x in list()) {'id': idOf(x), 'l': labelOf(x), 'on': isOn(x)}],
    'minOn': minOn,
    'reset': tr('Default order'),
  };
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    if (change['reset'] == true) {
      reset();
      return PhoneTook(tr('{title}: default order', {'title': title}));
    }
    final order = change['order'];
    final off = change['off'];
    if (order is! List || off is! List) return null;
    final now = list();
    final byId = {for (final x in now) idOf(x): x};
    final ids = order.whereType<String>().toList();
    // the same ones, each once: nothing added, nothing lost
    if (ids.length != now.length || ids.toSet().length != ids.length || !ids.every(byId.containsKey)) return null;
    final offIds = off.whereType<String>().toSet();
    if (now.length - offIds.where(byId.containsKey).length < minOn) return null;
    setOrder([for (final id in ids) byId[id] as T]);
    // switched on before any goes off, so the last one showing is never the one asked to go
    for (final x in now) {
      if (!offIds.contains(idOf(x))) setOn(x, true);
    }
    for (final x in now) {
      if (offIds.contains(idOf(x))) setOn(x, false);
    }
    return PhoneTook(tr('{title}: changed', {'title': title}));
  }
}

/// Stremio addons: the list, Remove, and Install from a link pasted on the phone. Their links
/// can hold keys, so only names go to the phone; an addon is known there by a hash of its link.
class _Addons extends PhoneItem {
  _Addons() : super('addons', tr('Your addons'), tr('Paste a Stremio addon link to install it on the TV.'));
  @override
  String get kind => 'addons';
  static String _idOf(Addon a) => sha256.convert(utf8.encode(a.manifestUrl)).toString().substring(0, 16);
  @override
  Map<String, Object?> get fields => {
    'placeholder': 'https://…/manifest.json  or  stremio://…',
    'items': [
      for (final a in Addons.list.value)
        {
          'id': _idOf(a),
          'l': a.name,
          'sub': [a.streams && a.subtitles ? tr('Sources and subtitles') : (a.streams ? tr('Sources') : tr('Subtitles')), if (a.builtIn) tr('built in'), if (!a.enabled) tr('off')].join(' · '),
          'removable': !a.builtIn,
        },
    ],
  };
  @override
  List<Listenable> get watched => [Addons.list];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final add = change['add'];
    if (add is String && add.trim().isNotEmpty && add.length <= 2000) {
      try {
        final a = await Addons.install(add.trim());
        final what = a.streams && a.subtitles ? tr('sources and subtitles') : (a.streams ? tr('sources') : tr('subtitles'));
        return PhoneTook(tr('Installed {name}', {'name': a.name}), PhoneNote(tr('{name} is installed ({what}).', {'name': a.name, 'what': what})));
      } catch (e) {
        return PhoneTook(null, PhoneNote('$e', bad: true));
      }
    }
    final remove = change['remove'];
    if (remove is String) {
      final a = Addons.list.value.where((x) => _idOf(x) == remove && !x.builtIn).firstOrNull;
      if (a == null) return null;
      Addons.remove(a);
      return PhoneTook(tr('Removed {name}', {'name': a.name}), PhoneNote(tr('{name} is removed.', {'name': a.name})));
    }
    return null;
  }
}

/// The debrid key, typed (or pasted) on the phone: checked with the service, then kept in the
/// TV's keychain like one typed on the TV. It never comes back to the phone.
class _DebridKey extends PhoneItem {
  _DebridKey() : super('debrid.key', Debrid.provider == null ? tr('Key') : tr('{label} key', {'label': Debrid.provider!.label}), tr("Kept in this TV's keychain. It never goes to your VyseTV account."));
  @override
  String get kind => 'secret';
  @override
  Map<String, Object?> get fields {
    final p = Debrid.provider;
    if (p == null) return {'value': '', 'placeholder': tr('Pick a service first')};
    return {
      'value': Debrid.keyed.value.contains(p) ? 'saved' : '',
      'placeholder': tr('Paste your {label} API key', {'label': p.label}),
      'href': p.keyPage,
      'hrefLabel': tr('Where to find your {label} key', {'label': p.label}),
      'button': tr('Save'),
    };
  }

  @override
  List<Listenable> get watched => [AppSettings.debridProvider, Debrid.keyed];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final key = change['v'];
    final p = Debrid.provider;
    if (key is! String || key.trim().isEmpty || key.length > 500) return null;
    if (p == null) return PhoneTook(null, PhoneNote(tr('Pick a service first.'), bad: true));
    final user = await Debrid.verify(p, key.trim());
    if (user == null) return PhoneTook(null, PhoneNote(tr("{label} didn't accept that key. Check you copied all of it.", {'label': p.label}), bad: true));
    await Debrid.saveKey(p, key.trim());
    return PhoneTook(tr('Connected to {label}', {'label': p.label}), PhoneNote(tr('Connected to {label}. {Debrid}', {'label': p.label, 'Debrid': Debrid.describe(user)}).trim()));
  }
}

/// The FebBox token, pasted on the phone: checked with FebBox, then kept in the TV's keychain
/// like one typed on the TV (and FebBox is switched on and asked first). It never comes back to
/// the phone.
class _FebBoxToken extends PhoneItem {
  _FebBoxToken() : super('febbox.token', tr('FebBox UI token'), tr("For films and shows from your own FebBox account. Kept in this TV's keychain; it never goes to your VyseTV account."));
  @override
  String get kind => 'secret';
  @override
  Map<String, Object?> get fields => {
    'value': FebBox.signedIn.value ? 'saved' : '',
    'placeholder': tr('Paste your FebBox UI token'),
    'button': tr('Save'),
  };

  @override
  List<Listenable> get watched => [FebBox.signedIn];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final token = change['v'];
    if (token is! String || token.trim().isEmpty || token.length > 2000) return null;
    try {
      final u = await FebBox.signIn(token);
      if (u == null) return PhoneTook(null, PhoneNote(tr("FebBox didn't accept that token. Check you copied all of it."), bad: true));
      return PhoneTook(tr('FebBox is on and asked first'), PhoneNote(tr('Signed in to FebBox ({describe}). It is on and asked first.', {'describe': u.describe})));
    } catch (_) {
      return PhoneTook(null, PhoneNote(tr("Couldn't reach FebBox. Try again in a moment."), bad: true));
    }
  }
}

/// Your own TMDB key, pasted on the phone: checked with TMDB, then kept in the TV's keychain like
/// one typed on the TV, and used instead of VyseTV's. It never comes back to the phone.
class _TmdbKey extends PhoneItem {
  _TmdbKey() : super('tmdb.key', tr('TMDB key'), tr("Your own key from themoviedb.org, used instead of VyseTV's. Kept in this TV's keychain; it never goes to your VyseTV account."));
  @override
  String get kind => 'secret';
  @override
  Map<String, Object?> get fields => {
    'value': TmdbKey.own.value ? 'saved' : '',
    'placeholder': tr('Paste your API key or API Read Access Token'),
    'href': 'https://www.themoviedb.org/settings/api',
    'hrefLabel': tr('Where to find your TMDB key'),
    'button': tr('Save'),
  };

  @override
  List<Listenable> get watched => [TmdbKey.own];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final key = change['v'];
    if (key is! String || key.trim().isEmpty || key.length > 2000) return null;
    try {
      if (!await TmdbKey.save(key)) return PhoneTook(null, PhoneNote(tr("TMDB didn't accept that key. Check you copied all of it."), bad: true));
      return PhoneTook(tr('Your TMDB key is used now'), PhoneNote(tr('Saved. TMDB is asked with your key now.')));
    } catch (_) {
      return PhoneTook(null, PhoneNote(tr("Couldn't reach TMDB. Try again in a moment."), bad: true));
    }
  }
}

/// Encrypted DNS (EncryptedDns, data/net.dart): off, a preset, or Custom, which needs its
/// server's address first ([_DnsAddress]).
class _Dns extends PhoneItem {
  _Dns()
    : super(
        AppSettings.dns.key,
        tr('Encrypted DNS'),
        tr("Look up the sites VyseTV uses over HTTPS with the service you pick, instead of your network's DNS. " '{EncryptedDns}', {'EncryptedDns': EncryptedDns.coverage(media3: PlayerEngine.isMedia3, tvPlayer: LinuxTv.isTv)}),
      );
  @override
  String get kind => 'select';
  @override
  Map<String, Object?> get fields => {
    'value': EncryptedDns.choice,
    'options': [for (final c in EncryptedDns.choices) {'v': c, 'l': EncryptedDns.label(c)}],
  };
  @override
  List<Listenable> get watched => [AppSettings.dns, AppSettings.dnsUrl];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final v = change['v'];
    if (v is! String || !EncryptedDns.choices.contains(v)) return null;
    if (v == EncryptedDns.custom && EncryptedDns.parseAddress(AppSettings.dnsUrl.value) == null) {
      return PhoneTook(null, PhoneNote(tr('Type your server\'s address in "Custom DNS server" below first.'), bad: true));
    }
    AppSettings.dns.set(v);
    return PhoneTook(tr('Encrypted DNS: {EncryptedDns}', {'EncryptedDns': EncryptedDns.label(v)}));
  }
}

/// The Custom DNS-over-HTTPS server, typed on the phone: asked for a name first, then saved and
/// used, as Check and save does on the TV.
class _DnsAddress extends PhoneItem {
  _DnsAddress() : super(AppSettings.dnsUrl.key, tr('Custom DNS server'), tr('Its DNS-over-HTTPS address. Checked, then used. An IP address alone becomes https://<that address>/dns-query.'));
  @override
  String get kind => 'text';
  @override
  Map<String, Object?> get fields => {'value': AppSettings.dnsUrl.value, 'max': 500, 'placeholder': 'https://dns.example.com/dns-query'};
  @override
  List<Listenable> get watched => [AppSettings.dnsUrl];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final v = change['v'];
    if (v is! String || v.trim().isEmpty || v.length > 500) return null;
    final problem = await EncryptedDns.chooseCustom(v);
    if (problem != null) return PhoneTook(null, PhoneNote('$problem.', bad: true));
    return PhoneTook(tr('Encrypted DNS: your server'), PhoneNote(tr('Saved. Names are looked up with {server} now.', {'server': EncryptedDns.server})));
  }
}

/// The lean way of drawing (core/lean.dart), on or off: on unless the TV's owner says otherwise.
class _Lean extends PhoneItem {
  _Lean()
    : super(
        'device.lean',
        tr('Lighter interface'),
        tr('Fewer animations and effects, so VyseTV stays quick on this TV. Switch it off for the full look if your TV keeps up'),
      );
  @override
  String get kind => 'toggle';
  @override
  Map<String, Object?> get fields => {'value': Lean.on};
  @override
  List<Listenable> get watched => [Lean.changes];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final v = change['v'];
    if (v is! bool) return null;
    Lean.choose(v);
    return PhoneTook(v ? tr('{title}: on', {'title': title}) : tr('{title}: off', {'title': title}));
  }
}

/// Android TV: the video engine. Changing it changes what else is on the page: what only mpv
/// can do is left out while Media3 is the engine.
class _Engine extends PhoneItem {
  _Engine()
    : super(
        'device.engine',
        tr('Player engine'),
        tr("Media3 is Android's own player. "
            'Upscaling, ambient lighting, the 5.1 limit and some subtitle styling need mpv. Applies from the next video'),
      );
  @override
  String get kind => 'choice';
  @override
  Map<String, Object?> get fields => {
    'value': PlayerEngine.current,
    'options': [
      {'v': PlayerEngine.media3, 'l': tr('Media3')},
      const {'v': PlayerEngine.mpv, 'l': 'mpv'},
    ],
  };
  @override
  List<Listenable> get watched => [PlayerEngine.changes];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final v = change['v'];
    if (v != PlayerEngine.media3 && v != PlayerEngine.mpv) return null;
    PlayerEngine.choose(v as String);
    return PhoneTook('${tr('Player engine')}: ${v == PlayerEngine.media3 ? 'Media3' : 'mpv'}');
  }
}

class _Action extends PhoneItem {
  _Action(String id, String title, {String? sub, required this.button, required this.confirm, required this.run}) : super(id, title, sub);
  final String button;
  final String confirm;
  final void Function() run;
  @override
  String get kind => 'action';
  @override
  Map<String, Object?> get fields => {'button': button, 'confirm': confirm};
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    run();
    return PhoneTook(tr('{title}: reset', {'title': title}));
  }
}

// ── Usenet: a provider and an indexer filled in on the phone, box by box ──
//
// The phone page knows boxes, switches and lists, not forms, so the provider (or indexer) being
// filled in is kept here on the TV, each box sent as it is done, and saved with Save provider
// (Save indexer) the way Settings saves one. A saved password or API key never goes to the
// phone: left blank, the saved one is kept, but only for the same server. Turning a source on
// or off, moving it, deleting it and Tune connections stay on the TV.

String get _usenetSecretNeeded => tr('Enter the password or API key again: a saved one is only used for the server it was saved for.');

/// The provider and the indexer being filled in, and which saved ones they are.
class _UsenetDraft {
  _UsenetDraft._();

  static final changes = ValueNotifier<int>(0);

  /// The saved provider being changed; null: a new one.
  static String? providerId;
  static UsenetProvider provider = UsenetProvider();
  static String? indexerId;
  static UsenetIndexer indexer = UsenetIndexer(apiPath: '/api');
  static DateTime _touched = DateTime.now();

  static void changed() {
    _touched = DateTime.now();
    changes.value++;
  }

  /// A form left for a quarter of an hour starts over, so a password typed into it doesn't stay
  /// on the TV for long; so does one whose saved source was deleted on the TV.
  static void check(UsenetSources s) {
    final stale = DateTime.now().difference(_touched) > const Duration(minutes: 15);
    if (stale || (providerId != null && !s.providers.any((p) => p.id == providerId))) {
      providerId = null;
      provider = UsenetProvider();
    }
    if (stale || (indexerId != null && !s.indexers.any((i) => i.id == indexerId))) {
      indexerId = null;
      indexer = UsenetIndexer(apiPath: '/api');
    }
    if (stale) _touched = DateTime.now();
  }

  /// Starts on saved provider [id] ('' or unknown: a new one), its password left blank.
  static void pickProvider(String id) {
    final saved = UsenetSourcesStore.current.value.providers.where((p) => p.id == id).firstOrNull;
    providerId = saved?.id;
    provider = saved == null ? UsenetProvider() : saved.copyWith(password: '');
    changed();
  }

  static void pickIndexer(String id) {
    final saved = UsenetSourcesStore.current.value.indexers.where((i) => i.id == id).firstOrNull;
    indexerId = saved?.id;
    indexer = saved == null ? UsenetIndexer(apiPath: '/api') : saved.copyWith(apiKey: '');
    changed();
  }

  static UsenetProvider? get savedProvider => providerId == null ? null : UsenetSourcesStore.current.value.providers.where((p) => p.id == providerId).firstOrNull;
  static UsenetIndexer? get savedIndexer => indexerId == null ? null : UsenetSourcesStore.current.value.indexers.where((i) => i.id == indexerId).firstOrNull;

  /// The provider as it would be saved (its saved password kept for the same server, its on or
  /// off kept as the TV has it), or why it can't be.
  static ({UsenetProvider? provider, String? problem}) resolvedProvider() {
    final saved = savedProvider;
    var p = saved == null ? provider : provider.copyWith(enabled: saved.enabled);
    if (provider.password.isEmpty && saved != null && saved.password.isNotEmpty) {
      if (provider.identity != saved.identity) return (provider: null, problem: _usenetSecretNeeded);
      p = p.copyWith(password: saved.password);
    }
    final bad = p.problem;
    return bad == null ? (provider: p, problem: null) : (provider: null, problem: bad);
  }

  static ({UsenetIndexer? indexer, String? problem}) resolvedIndexer() {
    final saved = savedIndexer;
    var x = saved == null ? indexer : indexer.copyWith(enabled: saved.enabled);
    if (indexer.apiKey.isEmpty && saved != null && saved.apiKey.isNotEmpty) {
      if (indexer.identity != saved.identity) return (indexer: null, problem: _usenetSecretNeeded);
      x = x.copyWith(apiKey: saved.apiKey);
    }
    final bad = x.problem;
    return bad == null ? (indexer: x, problem: null) : (indexer: null, problem: bad);
  }
}

/// An address without what follows "?" (where indexer keys can be).
String _withoutQuery(String url) {
  final q = url.indexOf('?');
  return q < 0 ? url : url.substring(0, q);
}

/// A box of the Usenet forms. [write] takes what was typed, and answers what is wrong with it.
/// A [secret] (a password, a key) never goes back to the phone.
class _UsenetField extends PhoneItem {
  _UsenetField(String id, String title, {String? sub, required this.read, required this.write, this.placeholder, this.max = 500, this.secret = false, this.saved, this.done})
    : super(id, title, sub);
  final String Function() read;
  final Future<String?> Function(String) write;

  /// What the phone is told when [write] took it (nothing: the box shows it).
  final String? done;
  final String? placeholder;
  final int max;
  final bool secret;

  /// For a secret: whether one is kept already.
  final bool Function()? saved;

  @override
  String get kind => secret ? 'secret' : 'text';

  @override
  Map<String, Object?> get fields {
    if (!secret) return {'value': read(), 'max': max, 'placeholder': ?placeholder, 'button': 'OK'};
    final kept = saved?.call() ?? false;
    return {'value': kept ? 'saved' : '', 'placeholder': kept ? tr('Saved. Leave blank to keep it.') : (placeholder ?? ''), 'button': 'OK'};
  }

  @override
  List<Listenable> get watched => [_UsenetDraft.changes, UsenetSourcesStore.current];

  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final v = change['v'];
    if (v is! String || v.length > max) return null;
    final bad = await write(v);
    _UsenetDraft.changed();
    if (bad != null) return PhoneTook(null, PhoneNote(bad, bad: true));
    final t = v.trim();
    return PhoneTook(secret ? tr('{title}: typed', {'title': title}) : (t.length > 60 ? tr('{title}: changed', {'title': title}) : '$title: $t'), done == null ? null : PhoneNote(done!));
  }
}

class _UsenetSwitch extends PhoneItem {
  _UsenetSwitch(String id, String title, {String? sub, required this.read, required this.write}) : super(id, title, sub);
  final bool Function() read;
  final void Function(bool) write;

  @override
  String get kind => 'toggle';
  @override
  Map<String, Object?> get fields => {'value': read()};
  @override
  List<Listenable> get watched => [_UsenetDraft.changes];

  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final v = change['v'];
    if (v is! bool) return null;
    write(v);
    _UsenetDraft.changed();
    return PhoneTook(v ? tr('{title}: on', {'title': title}) : tr('{title}: off', {'title': title}));
  }
}

/// One of a few: pills, or a list ([kind] `select`). [write] answers a note for the phone.
class _UsenetPick<T> extends PhoneItem {
  _UsenetPick(String id, String title, {String? sub, required this.options, required this.read, required this.write, this.kind = 'choice'}) : super(id, title, sub);
  final List<(T, String)> options;
  final T Function() read;
  final Future<PhoneNote?> Function(T) write;
  @override
  final String kind;

  @override
  Map<String, Object?> get fields => {
    'value': read(),
    'options': [for (final (v, l) in options) {'v': v, 'l': l}],
  };

  @override
  List<Listenable> get watched => [_UsenetDraft.changes, UsenetSourcesStore.current];

  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final v = change['v'];
    for (final (o, l) in options) {
      if (o == v || (o is int && v is num && v == o)) {
        final note = await write(o);
        _UsenetDraft.changed();
        return PhoneTook(note != null && note.bad ? null : '$title: $l', note);
      }
    }
    return null;
  }
}

class _UsenetAction extends PhoneItem {
  _UsenetAction(String id, String title, {String? sub, required this.button, required this.run}) : super(id, title, sub);
  final String button;
  final Future<PhoneTook> Function() run;

  @override
  String get kind => 'action';
  @override
  Map<String, Object?> get fields => {'button': button, 'confirm': ''};

  @override
  Future<PhoneTook?> take(Map<String, Object?> change) => run();
}

Future<String?> _usenetNumber(String v, int lo, int hi, String what, void Function(int) set) async {
  final n = int.tryParse(v.trim());
  if (n == null || n < lo || n > hi) return tr('Use a {what} from {lo} to {hi}.', {'what': what, 'lo': lo, 'hi': hi});
  set(n);
  return null;
}

/// Saves what [change] makes of the TV's Usenet sources as they are now: a note for the phone
/// either way. (Read from the keychain first: saving before that would write over it.)
Future<PhoneNote> _usenetSave(UsenetSources Function(UsenetSources) change, String done) async {
  await UsenetSourcesStore.load();
  final problem = await UsenetSourcesStore.save(change(UsenetSourcesStore.current.value));
  return problem == null ? PhoneNote(done) : PhoneNote(problem, bad: true);
}

final _usenetPriorityOptions = [for (var n = 1; n <= 5; n++) (n, n == 1 ? '1 (highest)' : (n == 5 ? '5 (lowest)' : '$n'))];

List<PhoneItem> _usenetItems() {
  unawaited(UsenetSourcesStore.load());
  final s = UsenetSourcesStore.current.value;
  _UsenetDraft.check(s);
  final builtIn = s.preset != UsenetPreset.original && s.preset != UsenetPreset.custom;
  final custom = s.customProfile;
  String presetName(UsenetPreset p) => p == UsenetPreset.custom ? UsenetProfileJson.nameOf(custom) : p.label;
  return [
    _Group(tr('NNTP provider')),
    _UsenetPick<String>(
      'usenet.provider',
      tr('Provider'),
      sub: tr('Pick one of yours to change, or add a new one. Nothing changes on the TV until you press Save provider.'),
      kind: 'select',
      options: [('', tr('Add a new provider')), for (final p in s.providers) (p.id, '${p.name} (${p.host})')],
      read: () => _UsenetDraft.providerId ?? '',
      write: (id) async {
        _UsenetDraft.pickProvider(id);
        return null;
      },
    ),
    _UsenetField('usenet.provider.name', tr('Name'), placeholder: tr('My provider'), max: 80, read: () => _UsenetDraft.provider.name, write: (v) async {
      _UsenetDraft.provider = _UsenetDraft.provider.copyWith(name: v.trim());
      return null;
    }),
    _UsenetField('usenet.provider.host', tr('Server host'), placeholder: 'news.example.com', max: 253, read: () => _UsenetDraft.provider.host, write: (v) async {
      _UsenetDraft.provider = _UsenetDraft.provider.copyWith(host: v.trim());
      return null;
    }),
    _UsenetField('usenet.provider.port', tr('Port'), placeholder: '563', max: 5, read: () => '${_UsenetDraft.provider.port}',
        write: (v) => _usenetNumber(v, 1, 65535, 'port', (n) => _UsenetDraft.provider = _UsenetDraft.provider.copyWith(port: n))),
    _UsenetSwitch('usenet.provider.tls', tr('Use TLS'), sub: tr('A secure connection: usually port 563, or 119 without'), read: () => _UsenetDraft.provider.tls, write: (on) {
      final port = _UsenetDraft.provider.port;
      _UsenetDraft.provider = _UsenetDraft.provider.copyWith(tls: on, port: port == 119 || port == 563 ? (on ? 563 : 119) : port);
    }),
    _UsenetField('usenet.provider.username', tr('Username'), max: 500, read: () => _UsenetDraft.provider.username, write: (v) async {
      _UsenetDraft.provider = _UsenetDraft.provider.copyWith(username: v);
      return null;
    }),
    _UsenetField(
      'usenet.provider.password',
      tr('Password'),
      secret: true,
      placeholder: tr('Password'),
      read: () => '',
      saved: () => _UsenetDraft.provider.password.isNotEmpty || (_UsenetDraft.savedProvider?.password.isNotEmpty ?? false),
      write: (v) async {
        _UsenetDraft.provider = _UsenetDraft.provider.copyWith(password: v);
        return null;
      },
    ),
    _UsenetField('usenet.provider.connections', tr('Connection allowance'), sub: tr('How many connections your account allows at once (1 to 4096)'), placeholder: '20', max: 4,
        read: () => '${_UsenetDraft.provider.connections}',
        write: (v) => _usenetNumber(v, 1, 4096, 'number', (n) => _UsenetDraft.provider = _UsenetDraft.provider.copyWith(connections: n))),
    _UsenetPick<int>(
      'usenet.provider.priority',
      tr('Priority'),
      sub: tr('Providers of the same priority share the work. Lower priorities are only asked for articles the higher ones are missing.'),
      options: _usenetPriorityOptions,
      read: () => _UsenetDraft.provider.priority,
      write: (n) async {
        _UsenetDraft.provider = _UsenetDraft.provider.copyWith(priority: n);
        return null;
      },
    ),
    _UsenetAction('usenet.provider.test', tr('Test provider'), sub: tr('Signs in with what is filled in above, before anything is saved.'), button: tr('Test'), run: () async {
      final r = _UsenetDraft.resolvedProvider();
      final p = r.provider;
      if (p == null) return PhoneTook(null, PhoneNote(r.problem!, bad: true));
      final target = NntpTarget(host: p.host, port: p.port, tls: p.tls, username: p.username, password: p.password);
      final result = await testProvider(target, allowPrivate: AppSettings.usenetAllowPrivate.value);
      return PhoneTook(tr('Tested {name}', {'name': p.name}), PhoneNote(nntpResultText(result, anonymous: target.anonymous), bad: result != NntpResult.success));
    }),
    _UsenetAction('usenet.provider.save', tr('Save provider'), sub: tr('On the TV, in its keychain. Turning it off, moving it and deleting it are done on the TV.'), button: tr('Save'), run: () async {
      final r = _UsenetDraft.resolvedProvider();
      final p = r.provider;
      if (p == null) return PhoneTook(null, PhoneNote(r.problem!, bad: true));
      final note = await _usenetSave((now) {
        final list = [...now.providers];
        final i = list.indexWhere((x) => x.id == p.id);
        if (i >= 0) {
          list[i] = p;
        } else {
          list.add(p);
        }
        return now.copyWith(providers: list);
      }, tr('Saved on the TV.'));
      if (note.bad) return PhoneTook(null, note);
      _UsenetDraft.providerId = p.id;
      _UsenetDraft.provider = p.copyWith(password: '');
      _UsenetDraft.changed();
      return PhoneTook(tr('Usenet provider saved: {name}', {'name': p.name}), note);
    }),
    _Group(tr('Newznab indexer')),
    _UsenetPick<String>(
      'usenet.indexer',
      tr('Indexer'),
      sub: tr("Pick one of yours to change, or add a new one. Enter the indexer's address; the API path (usually /api) is added to it. Newznab, Prowlarr and NZBHydra work."),
      kind: 'select',
      options: [('', tr('Add a new indexer')), for (final x in s.indexers) (x.id, '${x.name} (${x.shownEndpoint})')],
      read: () => _UsenetDraft.indexerId ?? '',
      write: (id) async {
        _UsenetDraft.pickIndexer(id);
        return null;
      },
    ),
    _UsenetField('usenet.indexer.name', tr('Name'), placeholder: tr('My indexer'), max: 80, read: () => _UsenetDraft.indexer.name, write: (v) async {
      _UsenetDraft.indexer = _UsenetDraft.indexer.copyWith(name: v.trim());
      return null;
    }),
    // (its query, which can hold a key, is never shown: sent back as it was, the saved one stays)
    _UsenetField('usenet.indexer.url', 'URL', placeholder: 'https://indexer.example', max: 2000, read: () => _withoutQuery(_UsenetDraft.indexer.apiUrl), write: (v) async {
      final t = v.trim();
      if (t != _withoutQuery(_UsenetDraft.indexer.apiUrl)) _UsenetDraft.indexer = _UsenetDraft.indexer.copyWith(apiUrl: t);
      return null;
    }),
    _UsenetField('usenet.indexer.path', 'API path', placeholder: '/api', max: 200, read: () => _UsenetDraft.indexer.apiPath, write: (v) async {
      _UsenetDraft.indexer = _UsenetDraft.indexer.copyWith(apiPath: v.trim());
      return null;
    }),
    _UsenetField(
      'usenet.indexer.key',
      'API key',
      secret: true,
      placeholder: 'API key',
      read: () => '',
      saved: () => _UsenetDraft.indexer.apiKey.isNotEmpty || (_UsenetDraft.savedIndexer?.apiKey.isNotEmpty ?? false),
      write: (v) async {
        _UsenetDraft.indexer = _UsenetDraft.indexer.copyWith(apiKey: v.trim());
        return null;
      },
    ),
    _UsenetPick<int>(
      'usenet.indexer.fetch',
      tr('Fetch limit'),
      sub: tr('Results read per search from this indexer before the filters. Unlimited reads every page there is, which can take longer and uses more API hits.'),
      kind: 'select',
      options: [(-1, tr('Use global setting')), (0, tr('Unlimited')), (100, '100'), (200, '200'), (500, '500'), (1000, '1000')],
      read: () => _UsenetDraft.indexer.fetchLimit ?? -1,
      write: (n) async {
        _UsenetDraft.indexer = _UsenetDraft.indexer.copyWith(fetchLimit: () => n < 0 ? null : n);
        return null;
      },
    ),
    _UsenetPick<int>(
      'usenet.indexer.priority',
      tr('Priority'),
      sub: tr('It decides which copy of a repeated release is kept, and which indexers are searched first when lower ones are only a fallback.'),
      options: _usenetPriorityOptions,
      read: () => _UsenetDraft.indexer.priority,
      write: (n) async {
        _UsenetDraft.indexer = _UsenetDraft.indexer.copyWith(priority: n);
        return null;
      },
    ),
    _UsenetAction('usenet.indexer.test', tr('Test indexer'), sub: tr('Asks it for its capabilities and one result with what is filled in above (one API hit).'), button: tr('Test'), run: () async {
      final r = _UsenetDraft.resolvedIndexer();
      final x = r.indexer;
      if (x == null) return PhoneTook(null, PhoneNote(r.problem!, bad: true));
      final result = await Newznab.instance.test(x);
      return PhoneTook(tr('Tested {name}', {'name': x.name}), PhoneNote(result.message, bad: !result.ok));
    }),
    _UsenetAction('usenet.indexer.save', tr('Save indexer'), sub: tr('On the TV, in its keychain. Turning it off, moving it and deleting it are done on the TV.'), button: tr('Save'), run: () async {
      final r = _UsenetDraft.resolvedIndexer();
      final x = r.indexer;
      if (x == null) return PhoneTook(null, PhoneNote(r.problem!, bad: true));
      final note = await _usenetSave((now) {
        final list = [...now.indexers];
        final i = list.indexWhere((y) => y.id == x.id);
        if (i >= 0) {
          list[i] = x;
        } else {
          list.add(x);
        }
        return now.copyWith(indexers: list);
      }, tr('Saved on the TV.'));
      if (note.bad) return PhoneTook(null, note);
      _UsenetDraft.indexerId = x.id;
      _UsenetDraft.indexer = x.copyWith(apiKey: '');
      _UsenetDraft.changed();
      return PhoneTook(tr('Usenet indexer saved: {name}', {'name': x.name}), note);
    }),
    _Group(tr('Sorting')),
    _UsenetPick<String>(
      'usenet.preset',
      tr('Sorting profile'),
      sub: UsenetProfileJson.presetDescription(s.preset),
      kind: 'select',
      options: [for (final p in UsenetPreset.values) if (p != UsenetPreset.custom || custom != null) (p.name, presetName(p))],
      read: () => UsenetSourcesStore.current.value.preset.name,
      write: (name) async {
        final p = UsenetPreset.values.firstWhere((x) => x.name == name);
        return _usenetSave((now) => now.copyWith(preset: p), tr('Saved on the TV.'));
      },
    ),
    if (builtIn)
      _UsenetPick<String>(
        'usenet.language',
        tr('Preferred language'),
        sub: tr('Releases labelled with this audio language come before quality and size. Other and unlabelled releases stay available.'),
        kind: 'select',
        options: [('', UsenetProfileJson.languageLabel('')), for (final c in UsenetSources.languages) (c, UsenetProfileJson.languageLabel(c))],
        read: () => UsenetSourcesStore.current.value.preferredLanguage,
        write: (code) => _usenetSave((now) => now.copyWith(preferredLanguage: code), tr('Saved on the TV.')),
      ),
    _UsenetField(
      'usenet.profile',
      tr('Your own sorting profile'),
      sub: custom == null
          ? tr('Paste a profile copied from VyseTV (Settings > Sources > Usenet > Your own sorting profile > Copy) to use it on the TV.')
          : tr('The one saved now is in the box, to copy. Paste another over it to use that one instead.'),
      placeholder: tr('Paste a sorting profile here'),
      max: 11000,
      done: tr('Saved on the TV. It is the sorting profile now.'),
      read: () {
        final p = UsenetSourcesStore.current.value.customProfile;
        return p == null ? '' : jsonEncode(p);
      },
      write: (v) async {
        if (v.trim().isEmpty) return tr('Paste a sorting profile first.');
        final r = UsenetProfileJson.parse(v);
        if (r.profile == null) return r.problem;
        final note = await _usenetSave((now) => now.copyWith(customProfile: () => r.profile, preset: UsenetPreset.custom), '');
        return note.bad ? note.text : null;
      },
    ),
  ];
}

String cssColor(int argb) {
  String hex(int v) => v.toRadixString(16).padLeft(2, '0');
  final a = (argb >> 24) & 0xFF;
  final rgb = '#${hex((argb >> 16) & 0xFF)}${hex((argb >> 8) & 0xFF)}${hex(argb & 0xFF)}';
  return a == 0xFF ? rgb : '$rgb${hex(a)}';
}

/// The sections, as Settings has them. [fonts]: the subtitle fonts this device has
/// (SubtitleStyle.available()).
List<PhoneSection> phoneSections({required List<SubtitleFontChoice> fonts}) {
  // Media3 is the engine: what only mpv can do is left out (it is back with mpv)
  final m3 = PlayerEngine.isMedia3;
  // An LG or a Samsung TV plays through its own player, which takes none of the sound and
  // picture options (the TV's own settings are where its sound and picture are set), and reads
  // styled subtitles as plain text.
  final lg = LinuxTv.isTv;
  return [
    PhoneSection('playback', tr('Playback'), tr('How videos play by default.'), [
      _Toggle(AppSettings.streamingMode, tr('Streaming mode'), tr("On: videos play right away from VyseTV's servers. Off: pick a source from your addons first")),
      _Toggle(
        AppSettings.autoplayBest,
        tr('Autoplay the best source'),
        tr('With streaming mode off: the Next episode button plays the best match from your addons. Nothing starts by itself'),
      ),
      _Toggle(AppSettings.autoSourceSwap, tr('Auto-swap stalled sources'), tr('Try the next source automatically if one fails to start or stalls')),
      _Toggle(AppSettings.hideCamStreams, tr('Hide CAM / TS copies'), tr('Hide camera and telesync copies from source lists and autoplay')),
      _Toggle(AppSettings.hideSuspiciousStreams, tr('Hide suspicious / stub streams'), tr('Filter tiny or implausibly small releases using Harbor size floors')),
      _Toggle(AppSettings.preferExternalPlayer, tr('Prefer external player'), tr('Open videos directly in VLC, Infuse or your device player and pause VyseTV')),
      _Choice<String>(AppSettings.externalPlayerName, tr('External player app'), [
        ('', tr('Automatic')),
        ('VLC', 'VLC'),
        ('MPC-HC', 'MPC-HC'),
        ('MPC-BE', 'MPC-BE'),
        ('PotPlayer', 'PotPlayer'),
        ('Infuse', 'Infuse'),
        ('Another app', tr('Another app')),
      ], sub: tr('Which external player opens first when available')),
      _Toggle(AppSettings.p2pStreaming, tr('P2P streaming'), tr('Play torrent sources. You connect directly to other people, who can see your IP address')),
      _Choice<String>(AppSettings.preferredQuality, tr('Preferred quality'),
          [('auto', tr('Automatic')), ('best', tr('Best there is')), ('2160', '4K'), ('1080', '1080p'), ('720', '720p'), ('480', '480p')],
          kind: 'select', sub: tr('The quality a video starts in when its source has several, and on a phone or computer the link that plays when several answer. Automatic: where each source plays best')),
      _Choice<String>(AppSettings.audioLanguage, tr('Audio language'), [('', tr("The video's own")), for (final l in subtitleLanguages) (l, tr(l))],
          kind: 'select', sub: tr('The sound a video starts in when it has several')),
      _Toggle(AppSettings.audioServers, tr('Servers in that language first'),
          tr("With an audio language picked and a title that isn't in it already, the servers that say they're in it are tried before the rest")),
      _Toggle(AppSettings.autoNext, tr('Auto next episode'), tr('Play the next episode when one ends')),
      _Choice<int>(AppSettings.autoNextSeconds, tr('Next episode countdown'), [for (final s in const [5, 10, 15, 30, 60]) (s, '${s}s')],
          sub: tr('How long the Next episode card counts down before it plays')),
      _Toggle(AppSettings.autoSubtitles, tr('Auto-enable subtitles'), tr('Turn on captions in your language when a video starts')),
      _Toggle(AppSettings.keepAwakeIdle, tr('Keep awake while paused / idle'), tr('Prevent the screen from sleeping while playback is paused or browsing')),
      _Toggle(AppSettings.autoPip, tr('Automatic Picture-in-Picture'), tr('Keep playing in a small window when leaving the app')),
      _Toggle(AppSettings.playSideways, tr('Open player sideways'), tr('Turn a phone to landscape automatically when a video opens')),
      _Choice<int>(AppSettings.videoBrightness, tr('Brightness'), [for (final b in const [70, 85, 100, 115, 130, 160, 200]) (b, '$b%')],
          sub: tr('Picture brightness on this device')),
      _Toggle(AppSettings.gamepad, tr('Game controllers'), tr('Navigate and control the player with an Xbox, PlayStation or other controller')),
      _Choice<int>(AppSettings.seekSeconds, tr('Seek amount'), [for (final s in const [5, 10, 15, 30]) (s, '${s}s')], sub: tr('Per skip, with left and right in the player')),
      _Choice<bool>(AppSettings.clock12, tr('Live TV clock'), [(false, tr('24-hour (17:05)')), (true, tr('12-hour (5:05 PM)'))], sub: tr('How the guide, the matches and the player write the time')),
      _Group(tr('Skip buttons the player offers')),
      for (final (k, name) in [(SegmentKind.intro, tr('Intro')), (SegmentKind.recap, tr('Recap')), (SegmentKind.preview, tr('Preview')), (SegmentKind.credits, tr('Credits'))])
        _SkipButton(k, name),
      _Group(tr('Network')),
      _Dns(),
      _DnsAddress(),
    ]),
    if (Torrents.supported)
      PhoneSection('torrents', tr('Torrents'), tr('For torrent sources, with P2P streaming on.'), [
        _Choice<int>(AppSettings.torrentMemory, tr('Memory'), [for (final m in Torrents.memoryChoices) (m, _size(m))],
            sub: tr('More plays smoother; too much can close VyseTV on a TV with little memory'), shown: (_) => Torrents.memory),
        _Choice<int>(AppSettings.torrentPreload, tr('Load before playing'), [for (final m in Torrents.preloadChoices) (m, _size(m))],
            sub: tr('More takes longer to start, with fewer stops early on'), shown: (_) => Torrents.preload),
        _Choice<int>(AppSettings.torrentConnections, tr('Connections'), [for (final n in Torrents.connectionChoices) (n, '$n')],
            sub: tr('Peers per torrent at once'), shown: (_) => Torrents.connections),
        _Toggle(AppSettings.torrentUpload, tr('Upload while watching'), tr('Peers send more to those who share. Off: download only')),
        _Toggle(AppSettings.publicTrackers, tr('Public trackers'), tr('Add well-known public trackers to every torrent')),
        _Trackers(),
      ]),
    if (!lg) PhoneSection('player', tr('Sound and picture'), tr('Set for this TV only.'), [
      if (PlayerEngine.offered) _Engine(),
      if (m3) _Toggle(AppSettings.mpvHandOver, tr("Switch to mpv when Media3 can't play"), tr('mpv carries on from the same spot. Off: the video is said not to play')),
      if (!TizenTv.isTv)
        _Choice<String>(AppSettings.bufferSize, tr('Load ahead'), [for (final s in PlayerBuffer.sizes) (s, PlayerBuffer.label(s))],
            sub: tr('How much of a video loads ahead. Applies from the next video'), shown: (_) => PlayerBuffer.size),
      if (!TizenTv.isTv && !m3)
        _Choice<int>(AppSettings.bufferWait, tr('After a stop to load'), [for (final s in PlayerBuffer.waits) (s, PlayerBuffer.waitLabel(s))],
            sub: tr('How much has to be loaded before the video goes on. More means longer stops, but fewer of them'), shown: (_) => PlayerBuffer.wait),
      if (TizenTv.isTv)
        _Toggle(AppSettings.tvConverter, tr('Convert films for the TV'), tr("Sound it can't play (DTS, TrueHD) becomes Dolby Digital. Off: files go to the TV as they are")),
      if (m3)
        _Choice<String>(AppSettings.videoDecoding, tr('Video decoding'), [for (final d in PlayerEngine.decodings) (d, PlayerEngine.decodingLabel(d))],
            sub: tr("Automatic: the TV's decoders, and the app's for what they can't play, up to 1080p. Software: every video in the app, slow at 4K")),
      _Toggle(AppSettings.avoidSoftwareAv1, tr('Prefer H.264 over software AV1'), tr('Automatically skips CPU-heavy AV1 streams without hardware decoding')),
      _Choice<int>(AppSettings.defaultVolume, tr('Default volume'), [for (final v in const [50, 75, 80, 100]) (v, '$v%')],
          sub: tr('Starting playback volume level')),
      _Stepper(AppSettings.audioDelayMs, tr('Audio sync'), min: -5000, max: 5000, step: 50, fmt: 'delay', zero: tr('In sync'), sub: tr('Fixes lip-sync. + plays the sound later')),
      _Choice<String>(AppSettings.audioChannels, tr('Channels'), [('original', tr('Original')), if (!m3) const ('surround51', '5.1'), ('stereo', tr('Stereo'))], sub: tr('Stereo folds surround down for headphones and TV speakers'),
          // (Media3 has no 5.1 limit: it plays that choice as Original)
          shown: m3 ? (v) => v == 'surround51' ? 'original' : v : null),
      _Toggle(AppSettings.volumeLevelling, tr('Volume levelling'), tr('Evens out quiet talk and loud action')),
      if (!Platform.isIOS) _Toggle(AppSettings.audioPassthrough, tr('Passthrough'), tr('Sends Dolby and DTS, Atmos too, untouched to a TV or receiver that takes them. Not with levelling, stereo or other speeds')),
      if (!m3) _Choice<String>(AppSettings.upscaler, tr('Upscaling'), [for (final u in Upscaler.offered) (u.id, u.label)]),
      if (!m3) _Toggle(AppSettings.ambientLight, tr('Ambient lighting'), tr('Fills the black bars with a soft glow of the picture')),
      if (!m3) _Stepper(AppSettings.glowPower, tr('Glow brightness'), min: 20, max: 300, step: 20, fmt: 'percent', sub: tr('How bright the bars are beside the picture')),
      if (Platform.isWindows || Platform.isLinux) _Toggle(AppSettings.hdrOutput, tr('HDR'), tr('Real HDR on an HDR screen. Off maps it to SDR')),
      if (Platform.isWindows || Platform.isAndroid) _Toggle(AppSettings.matchRefreshRate, tr('Match refresh rate'), tr("Switches the screen to the video's frame rate")),
    ]),
    PhoneSection('subtitles', tr('Subtitles'), tr('Default captions for the player.'), [
      _Choice<String>(AppSettings.subtitleLanguage, tr('Default language'), [('Off', tr('None (Off)')), for (final l in subtitleLanguages) (l, tr(l))], kind: 'select', sub: tr("If a video doesn't have it, or None is picked, no subtitles are loaded.")),
      _Toggle(AppSettings.foreignParts, tr('Subtitles for foreign parts'), tr('When you understand the sound, lines spoken in another language still get subtitles, if the video has its own for them')),
      _Toggle(AppSettings.autoSyncSubtitles, tr('Sync automatically'), tr("Lines downloaded subtitles up with the video's own, or with the voices in it")),
      _Group(tr('Caption style')),
      if (!m3)
        _Choice<String>(AppSettings.subtitleFont, tr('Font'), [
          for (final f in fonts) (f.family == SubtitleStyle.defaultFamily ? '' : f.family, f.name),
        ], kind: 'select', sub: tr('Go Noto covers every language. Other fonts fall back to it for letters they lack.')),
      _Toggle(AppSettings.subtitleBold, tr('Bold')),
      _Toggle(AppSettings.subtitleItalic, tr('Italic')),
      _Stepper(AppSettings.subtitleSize, tr('Text size'), min: captionSizeMin, max: captionSizeMax, step: captionSizeStep),
      _Choice<int>(AppSettings.subtitleColor, tr('Text colour'), [for (final c in captionColors) (c, '')], kind: 'colors', colors: {for (final c in captionColors) c: c}),
      if (!m3) _Stepper(AppSettings.subtitleSpacing, tr('Letter spacing'), min: -20, max: 50, step: 5, fmt: 'tenths', zero: tr('Normal')),
      _Group(tr('Background box')),
      _Choice<int>(AppSettings.subtitleBackground, tr('Box'), [for (final v in captionBoxLevels) (v, v == 0 ? tr('None') : '$v%')], sub: m3 ? tr('A box behind the text. With no box, the outline below is used.') : tr('A box behind the text. With no box, the outline and shadow below are used.')),
      _Choice<int>(AppSettings.subtitleBackColor, tr('Box colour'), [for (final c in captionBoxColors) (c, '')], kind: 'colors', colors: {for (final c in captionBoxColors) c: c}),
      _Group(m3 ? tr('Outline') : tr('Outline and shadow')),
      _Stepper(AppSettings.subtitleOutline, tr('Outline'), min: 0, max: 80, step: 5, fmt: 'tenths', zero: tr('None'), sub: m3 ? tr('On or off: Media3 draws it at one thickness') : null),
      _Choice<int>(AppSettings.subtitleOutlineColor, tr('Outline colour'), [for (final c in captionOutlineColors) (c, '')], kind: 'colors', colors: {for (final c in captionOutlineColors) c: c}),
      if (!m3) ...[
        _Stepper(AppSettings.subtitleShadow, tr('Shadow'), min: 0, max: 60, step: 5, fmt: 'tenths', zero: tr('None')),
        _Choice<int>(AppSettings.subtitleShadowColor, tr('Shadow strength'), [(0x60000000, tr('Soft')), (0xA0000000, tr('Medium')), (0xFF000000, tr('Strong'))]),
        _Stepper(AppSettings.subtitleBlur, tr('Soft edges'), min: 0, max: 30, step: 5, fmt: 'tenths', zero: tr('Off'), sub: tr('Blurs the outline a little')),
      ],
      _Group(tr('Position')),
      _Choice<bool>(AppSettings.subtitleTop, tr('Place at'), [(false, tr('Bottom')), (true, tr('Top'))]),
      _Stepper(AppSettings.subtitleLift, tr('Distance from the edge'), min: 0, max: 45, step: 1, fmt: 'percent', zero: tr('Edge'), sub: tr("Of the screen's height. Bottom subtitles still move up while the controls show.")),
      _Toggle(AppSettings.subtitleOnPicture, tr('Keep on the picture'), tr("Never put subtitles in a film's black bars")),
      if (!m3 && !lg) ...[
        _Group(tr('Styled subtitles')),
        _Choice<String>(AppSettings.subtitleAss, tr('Show them'), [('scale', tr('Keep as made')), ('force', tr('Use my style')), ('strip', tr('Plain'))], sub: tr('Anime fansubs (ASS/SSA) often bring their own fonts, colours, signs and karaoke.')),
      ],
      _Action('subs.reset', tr('Caption style'), sub: tr('Back to how VyseTV draws subtitles out of the box'), button: tr('Reset'), confirm: tr('Reset the caption style on the TV?'), run: SubtitleStyle.resetCaption),
    ]),
    PhoneSection('appearance', tr('Appearance'), tr('The light behind every page, how Home looks, and what the navbar shows.'), [
      _Choice<String>(AppSettings.themeMode, tr('Brightness'), [('dark', tr('Dark')), ('light', tr('Light')), ('system', tr('System'))]),
      _Choice<String>(AppSettings.themeStyle, tr('Style'), [('glow', tr('VyseTV')), ('solid', tr('Solid'))],
          sub: tr("VyseTV: deep navy, your theme in the accents and glowing behind the pages. Solid: the whole app in your theme's colours")),
      _Choice<String>(AppSettings.themeId, tr('Look'), [for (final t in appThemes) (t.id, t.name)], colors: {for (final t in appThemes) t.id: t.swatch.toARGB32()}),
      _Choice<String>(AppSettings.language, tr('Interface language'), [('', tr('System default')), for (final l in Lang.languages.value) (l.code, l.name)],
        kind: 'select', sub: tr('Menus, buttons and settings. Titles, descriptions and source names stay as they come')),
      _Toggle(AppSettings.smoothMotion, tr('Smooth motion'), tr('Use the display’s highest refresh rate (90 or 120 Hz) when supported')),
      _Choice<int>(AppSettings.uiScale, tr('Interface size'), [for (final s in InterfaceScale.steps) (s, '$s%')],
          sub: tr('Everything bigger or smaller on the TV. Smaller fits more on the screen; bigger reads better from across the room')),
      _Stepper(AppSettings.ambientPower, tr('Ambient light'), min: 0, max: 300, step: 10, fmt: 'percent', sub: tr('How strong the light behind a page is. 0 is black')),
      _Group(tr('Home')),
      _Choice<String>(AppSettings.homeCards, tr('Cards'), [for (final c in HomeCards.values) (c.name, c.label)],
          sub: tr('Classic: each row in its own style. Posters or Backdrops: every card alike. Mixed: rows take turns')),
      _Choice<String>(AppSettings.homeCardSize, tr('Card size'), [for (final s in HomeCardSize.values) (s.name, s.label)]),
      _Toggle(AppSettings.homeHero, tr('Hero carousel'), tr('The big slideshow at the top. Off: Home is only rows')),
      _Toggle(AppSettings.homeCategories, tr('Genre and collection cards'), tr("Explore genres, and each addon's More from cards")),
      _Toggle(AppSettings.homeContinueKinds, tr('Continue watching by kind'), tr('A row each for films, series and anime')),
      _Toggle(AppSettings.homeAddonRows, tr('Addon rows'), tr("Your Stremio addons' catalogs as rows on Home. Off: only in Discover")),
      _Toggle(AppSettings.homePluginRows, tr('Plugin rows'), tr("Your plugin repositories' catalogs as rows on Home. Off: only in Discover")),
      _Choice<bool>(AppSettings.homeLogos, tr('On backdrop cards'), [(true, tr('Logo')), (false, tr('Name'))], sub: tr("The title's logo art, or its name in plain letters")),
      _Toggle(AppSettings.homeNames, tr('Names under posters'), tr("The title and its year under every poster: Home, Discover, Anime, My List and a title's rows")),
      _Choice<String>(AppSettings.unreleased, tr('Unreleased titles'), [for (final m in UnreleasedMode.values) (m.name, m.label)],
          sub: tr('Where films and shows not out yet show. Coming soon always lists them')),
      _Group(tr('Title pages and the player')),
      _Toggle(AppSettings.franchise, tr('Complete franchise'), tr("A film's page lists every film of its series, in release order")),
      _Toggle(AppSettings.contentWarning, tr('Content warning'), tr("The rating and what's in a film or episode, top left for a few seconds as it starts")),
      _Group(tr('Interface')),
      _Lean(),
      _Toggle(
        AppSettings.frameTiming,
        tr('Show frame timing'),
        tr('Graphs of how long each frame takes to draw, over every page, with the renderer, the picture memory in use and the screen size. For testing: a photo of it shows how this TV copes'),
      ),
      if (defaultTargetPlatform == TargetPlatform.android)
        _Choice<String>(
          AppSettings.renderer,
          tr('Renderer'),
          [('', tr('Automatic')), ('skia', 'Skia'), ('impeller', 'Impeller')],
          sub: tr('What draws VyseTV. One can be quicker than the other on a given TV: compare them with the frame timing. '
              'Automatic picks for this TV. A change applies the next time VyseTV starts'),
          shown: (v) => const ['skia', 'impeller'].contains(v) ? v : '',
        ),
      _Order<NavItem>(
        'nav',
        tr('Navigation'),
        sub: tr('The sections in the navbar, in order. Switch one off to hide it. VyseTV opens on the first one showing.'),
        list: () => NavLayout.all,
        idOf: (s) => s.id,
        labelOf: (s) => s.label,
        isOn: (s) => NavLayout.visible.contains(s),
        setOrder: NavLayout.setOrder,
        setOn: NavLayout.setOn,
        reset: NavLayout.reset,
        watched: [NavLayout.changes],
      ),
    ]),
    PhoneSection('sources', tr('Sources'), tr('Where films and shows play from, and in what order.'), [
      _Toggle(AppSettings.sourcesAllAtOnce, tr('Ask every source at once'), tr('Gathers streams in parallel before picking the best quality')),
      _FebBoxToken(),
      _Order<FilmSource>(
        'sources',
        tr('Film and TV sources'),
        sub: tr('Asked from the top down, and the first to answer plays. Switch one off to skip it.'),
        list: orderedFilmSources,
        idOf: (s) => s.id,
        labelOf: (s) => s.name,
        isOn: filmSourceOn,
        setOrder: setFilmSourceOrder,
        setOn: setFilmSourceOn,
        reset: () {
          AppSettings.sourceOrder.set('');
          AppSettings.sourcesOff.set('');
        },
        watched: [AppSettings.sourceOrder, AppSettings.sourcesOff, FebBox.signedIn],
      ),
    ]),
    PhoneSection('addons', tr('Addons'), tr('Stremio addons for sources and subtitles.'), [
      _Toggle(AppSettings.userSourcesOnly, tr('User sources only'), tr('Hides built-in scrapers so only installed plugins, addons, IPTV and local media run')),
      _Toggle(AppSettings.showAdultHomeCatalogs, tr('Show 18+ extensions & catalogs'), tr('Off hides 18+ extensions and catalogs from Home, Discover, Search, and Anime')),
      _Toggle(AppSettings.animeAdult, tr('Show 18+ anime (AniList)'), tr('Include adult AniList titles and tags in the Anime tab')),
      _Toggle(AppSettings.addonsAutoUpdate, tr('Auto-update addons on launch'), tr('Checks installed addon manifests and repos automatically')),
      _TmdbKey(),
      _Addons(),
    ]),
    PhoneSection('debrid', tr('Debrid'), tr('Stream torrents from a debrid service instead of peer to peer.'), [
      _Choice<String>(
        AppSettings.debridProvider,
        tr('Service'),
        [('', tr('None')), for (final p in DebridProvider.values) (p.id, p.label)],
        sub: tr('A debrid service downloads the torrent on its own servers and streams it to you over HTTPS.'),
      ),
      _DebridKey(),
      _Toggle(AppSettings.debridOn, tr('Play torrents through debrid'), tr('With a service and its key: torrents play from it instead of peer to peer')),
      _Toggle(AppSettings.syncDebridKeys, tr('Sync debrid keys across devices'), tr('Opt-in: share saved debrid API keys with your other signed-in devices')),
    ]),
    PhoneSection(
      'usenet',
      tr('Usenet'),
      tr("Your own Usenet providers and Newznab indexers, typed here instead of with the remote. Passwords and API keys are kept in the TV's keychain and never shown here."),
      _usenetItems(),
    ),
    PhoneSection('lists', tr('Lists and tracking'), tr('What you watch here keeps your lists there up to date, once connected on the TV.'), [
      _Toggle(AppSettings.trackAniList, tr('Update AniList progress'), tr('Anime episodes you finish here count there')),
      _Toggle(AppSettings.trackAniListManga, tr('Update AniList manga progress'), tr('Manga chapters you read to the end here count on your manga list there')),
      _Toggle(AppSettings.trackRewatches, tr('Count rewatches'), tr('Finishing episode 1 of something you completed starts a rewatch there')),
      _Group('Simkl'),
      _Toggle(AppSettings.simklScrobble, tr('Scrobble what I watch'), tr('Films, shows and anime, as you play them')),
      _Toggle(AppSettings.simklList, tr('Sync My List'), tr('Adding here puts it on your Simkl plan to watch')),
      _Toggle(AppSettings.simklHistory, tr('History removals reach Simkl'), tr('Removing a title from History here also clears its watch history on Simkl')),
      _Group('Trakt'),
      _Toggle(AppSettings.traktScrobble, tr('Scrobble what I watch'), tr('Films, shows and anime, as you play them')),
      _Toggle(AppSettings.traktList, tr('Sync My List'), tr('Adding here puts it on your Trakt watchlist')),
      _Toggle(AppSettings.traktHistory, tr('History removals reach Trakt'), tr('Removing a title from History here also removes the plays VyseTV sent to Trakt')),
      if (WeTrakrTracker.clientId.isNotEmpty) ...[
        _Group('WeTrakr'),
        _Toggle(AppSettings.wetrakrScrobble, tr('Scrobble what I watch'), tr('Films, shows and anime, as you play them')),
        _Toggle(AppSettings.wetrakrList, tr('Sync My List'), tr('Adding here puts it on your WeTrakr planning list')),
        _Toggle(AppSettings.wetrakrHistory, tr('History removals reach WeTrakr'), tr('Removing a title from History here also clears its watch history on WeTrakr')),
      ],
    ]),
    PhoneSection('profile', tr('Profile and more'), tr('Your name here, Party and music, privacy and updates.'), [
      _Text(AppSettings.displayName, tr('Display name'), max: 24, placeholder: tr('Your name')),
      _Toggle(AppSettings.hideSpoilers, tr('Hide spoilers (Spoiler Guard)'), tr('Hides episode descriptions, overviews and ratings')),
      _Toggle(AppSettings.hideCopyAndDownload, tr('Hide Copy Link & Download buttons'), tr('Hides link copying and download actions in player & sources')),
      _Toggle(AppSettings.disableTorrentDebrid, tr('Disable Torrent & Debrid sources'), tr('Direct HTTPS/server streams only')),
      _Toggle(AppSettings.disableLiveTvSources, tr('Hide Live TV tab & sources'), tr('Removes Live TV from navigation')),
      _Toggle(AppSettings.partyLibrary, tr('Show my library'), tr('Your Party profile shows your My List, liked songs, public playlists and the artists you follow')),
      _Toggle(AppSettings.musicAutoplay, tr('Music autoplay'), tr('When your queue runs out, keep playing songs like the last one.')),
      _Choice<String>(AppSettings.musicEqPreset, tr('Music equalizer'), [for (final (id, label, _) in musicEqPresets) (id, label)],
          sub: tr('Built-in mpv audio equalizer preset for music playback')),
      _Toggle(AppSettings.partySounds, tr('Party sounds'), tr('For people coming and going, and for messages')),
      _Toggle(AppSettings.updateAuto, tr('Check for updates automatically'), tr('Looks for a new version when VyseTV starts, and tells you')),
    ]),
  ];
}
