import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../core/lang.dart';
import '../../models/iptv/iptv_models.dart';
import '../../models/iptv/m3u_models.dart';
import '../../services/iptv/iptv_controller.dart';
import '../../services/iptv/m3u_parser.dart';
import 'live_favorites.dart';
import 'portal_names.dart';

IptvController get iptv => IptvController.instance;

bool _iptvStarted = false;

/// Starts the IPTV controller once per app run.
void ensureIptvStarted() {
  if (_iptvStarted) return;
  _iptvStarted = true;
  iptv.init();
}

/// Anything the Live TV player can play: a portal channel, a movie, an episode, an M3U entry.
class LiveItem {
  const LiveItem({
    required this.title,
    required this.url,
    this.subtitle,
    this.logo,
    this.live = true,
    this.epg,
    this.favoriteKey,
  });

  final String title;
  final String url;
  final String? subtitle;
  final String? logo;

  /// What makes it a favorite ([LiveFavorites]), for what can be one: a live channel, from a
  /// portal or from a playlist. The player shows its star for these.
  final String? favoriteKey;

  /// Live streams get a LIVE badge and EPG; VOD gets a seek bar.
  final bool live;
  final Future<List<EpgEntry>> Function()? epg;

  factory LiveItem.hit(ChannelHit h, {String? channelName}) => LiveItem(
        title: displayChannelName(channelName ?? h.stream.name),
        subtitle: [portalLabel(h.portal), if (channelName != null) displayChannelName(h.stream.name)].join('  ·  '),
        logo: h.stream.icon,
        url: h.streamUrl,
        epg: () => iptv.epgForHit(h),
        favoriteKey: LiveFavorites.keyOf(h.portal, h.stream),
      );

  factory LiveItem.m3u(M3uChannel c, {String? playlist}) => LiveItem(
        title: displayChannelName(c.name),
        subtitle: [?playlist, if (c.group.isNotEmpty) c.group].join('  ·  '),
        logo: c.logo,
        url: c.url,
        favoriteKey: LiveFavorites.keyOfM3u(c.url),
      );

  /// A favorite, from Live TV > Favorites: played by its saved address.
  factory LiveItem.favorite(FavoriteChannel c) => LiveItem(title: displayChannelName(c.title), subtitle: c.from, logo: c.logo, url: c.url, favoriteKey: c.key);

  factory LiveItem.stream(VerifiedPortal p, IptvStream s, IptvSection section) => LiveItem(
        title: displayChannelName(s.name),
        subtitle: portalLabel(p),
        logo: s.icon,
        url: xtreamUrl(p, s, section),
        live: section == IptvSection.live,
        epg: section == IptvSection.live ? () => iptv.epgFor(s) : null,
        favoriteKey: section == IptvSection.live ? LiveFavorites.keyOf(p, s) : null,
      );

  factory LiveItem.episode(VerifiedPortal p, IptvStream series, IptvEpisode e) => LiveItem(
        title: e.title.isNotEmpty ? e.title : tr('Episode {episode}', {'episode': e.episode}),
        subtitle: '${displayChannelName(series.name)}  ·  S${e.season} E${e.episode}',
        logo: e.image.isNotEmpty ? e.image : series.icon,
        url: '${_base(p)}/series/${p.portal.username}/${p.portal.password}/${e.id}.${e.containerExt.isEmpty ? 'mp4' : e.containerExt}',
        live: false,
      );
}

String _base(VerifiedPortal p) {
  final u = iptv.normalizeUrl(p.portal.url);
  return u.endsWith('/') ? u.substring(0, u.length - 1) : u;
}

/// Standard Xtream Codes stream paths.
String xtreamUrl(VerifiedPortal p, IptvStream s, IptvSection section) {
  final user = p.portal.username, pass = p.portal.password;
  return switch (section) {
    IptvSection.live => '${_base(p)}/live/$user/$pass/${s.streamId}.${s.containerExt.isEmpty ? 'ts' : s.containerExt}',
    IptvSection.vod => '${_base(p)}/movie/$user/$pass/${s.streamId}.${s.containerExt.isEmpty ? 'mp4' : s.containerExt}',
    IptvSection.series => '${_base(p)}/series/$user/$pass/${s.streamId}.${s.containerExt.isEmpty ? 'mp4' : s.containerExt}',
  };
}

/// Episodes for a series stream, straight from the portal's player API.
Future<List<IptvEpisode>> fetchSeriesEpisodes(VerifiedPortal p, IptvStream series) async {
  final uri = Uri.parse('${_base(p)}/player_api.php').replace(queryParameters: {
    'username': p.portal.username,
    'password': p.portal.password,
    'action': 'get_series_info',
    'series_id': series.streamId,
  });
  final res = await http.get(uri).timeout(const Duration(seconds: 20));
  if (res.statusCode != 200) throw http.ClientException('HTTP ${res.statusCode}', uri);
  final body = jsonDecode(res.body);
  final seasons = body is Map ? body['episodes'] : null;
  final out = <IptvEpisode>[];
  void add(Object? raw, int fallbackSeason) {
    if (raw is! Map) return;
    final info = raw['info'] is Map ? raw['info'] as Map : const {};
    out.add(IptvEpisode(
      id: '${raw['id']}',
      episode: int.tryParse('${raw['episode_num']}') ?? 0,
      season: int.tryParse('${raw['season']}') ?? fallbackSeason,
      title: '${raw['title'] ?? ''}',
      containerExt: '${raw['container_extension'] ?? 'mp4'}',
      image: '${info['movie_image'] ?? ''}',
      plot: '${info['plot'] ?? ''}',
    ));
  }

  if (seasons is Map) {
    seasons.forEach((k, v) {
      if (v is List) {
        for (final e in v) {
          add(e, int.tryParse('$k') ?? 1);
        }
      }
    });
  } else if (seasons is List) {
    for (final s in seasons) {
      if (s is List) {
        for (final e in s) {
          add(e, 1);
        }
      }
    }
  }
  out.sort((a, b) => a.season != b.season ? a.season.compareTo(b.season) : a.episode.compareTo(b.episode));
  return out;
}

/// Checks which streams answer, a handful at a time. Only ever given the channels on screen
/// (one category), never the whole portal.
class AliveChecker extends ChangeNotifier {
  final results = <String, bool>{};
  int done = 0;
  int total = 0;
  bool running = false;
  int _generation = 0;
  bool _disposed = false;

  int get working => results.values.where((v) => v).length;

  Future<void> check(List<(String id, String url)> items) async {
    final gen = ++_generation;
    running = true;
    done = 0;
    total = items.length;
    _notify();
    var next = 0;
    Future<void> worker() async {
      while (gen == _generation && next < items.length) {
        final (id, url) = items[next++];
        final ok = await _probe(url);
        if (gen != _generation) return;
        results[id] = ok;
        done++;
        _notify();
      }
    }

    await Future.wait(List.generate(8, (_) => worker()));
    if (gen == _generation) {
      running = false;
      _notify();
    }
  }

  void stop() {
    _generation++;
    running = false;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _generation++;
    _disposed = true;
    super.dispose();
  }

  /// A stream "works" if the server starts answering it with a 2xx/3xx within a few seconds.
  static Future<bool> _probe(String url) async {
    final client = http.Client();
    try {
      final res = await client.send(http.Request('GET', Uri.parse(url))).timeout(const Duration(seconds: 8));
      return res.statusCode >= 200 && res.statusCode < 400;
    } catch (_) {
      return false;
    } finally {
      client.close();
    }
  }
}

/// How well a stream keeps up. [fast]: well ahead of real time; [ok]: keeps up; [slow]: likely
/// to buffer; [dead]: didn't answer.
enum StreamSpeed { fast, ok, slow, dead }

/// A measured stream: its [speed], a [score] to rank by (HLS: how many times real time a piece
/// arrives; a plain stream: Mbps / 2), and a short [label] ("3.2× real time", "6.1 Mbps").
typedef SpeedResult = ({StreamSpeed speed, double score, String label});

/// Times the copies of one channel (never a whole portal), so the fastest can play first. HLS:
/// one recent piece is fetched and its download time set against its length; a plain stream:
/// bytes over a few seconds.
///
/// A portal account allows one connection at a time ("Max clients reached" otherwise), and
/// many copies come from the same account: so one copy per account is timed, the others share
/// its result, at most four accounts at once and [limit] in all, and [stop] (before playing)
/// closes whatever is being timed so the player has the account to itself.
class SpeedCheck extends ChangeNotifier {
  SpeedCheck({this.limit = 12});
  final int limit;
  final _byAccount = <String, SpeedResult>{};
  final _asked = <String>{}; // accounts
  final _queue = <(String, String)>[]; // (account, url)
  final _open = <String, http.Client>{}; // account -> the connection timing it
  bool _paused = false;
  bool _disposed = false;

  bool get busy => _open.isNotEmpty || _queue.isNotEmpty;

  /// [url]'s speed, or its account's, once timed.
  SpeedResult? resultFor(String url) => _byAccount[accountOf(url)];

  /// The portal account a stream belongs to: host and port, with the user and password an
  /// Xtream address carries (/live/user/pass/1.ts or /user/pass/1).
  static String accountOf(String url) {
    final u = Uri.tryParse(url);
    if (u == null) return url;
    final s = u.pathSegments;
    final at = '${u.host}:${u.port}';
    if (s.length >= 4 && const {'live', 'movie', 'series', 'timeshift'}.contains(s[0])) return '$at/${s[1]}/${s[2]}';
    if (s.length >= 3) return '$at/${s[0]}/${s[1]}';
    return at;
  }

  /// Times those of [urls] whose account isn't timed yet, in order, up to [limit] accounts.
  /// Never notifies synchronously, so it's safe to call while building.
  void measure(Iterable<String> urls) {
    if (_paused) return;
    for (final u in urls) {
      if (_asked.length >= limit) break;
      final a = accountOf(u);
      if (_asked.add(a)) _queue.add((a, u));
    }
    _pump();
  }

  /// Stops timing and closes its connections (they would take the account's one slot from the
  /// player). Untimed accounts are timed again after [resume].
  void stop() {
    _paused = true;
    for (final (a, _) in _queue) {
      _asked.remove(a);
    }
    _queue.clear();
    for (final MapEntry(key: a, value: c) in _open.entries) {
      _asked.remove(a);
      c.close();
    }
    _open.clear();
  }

  void resume() => _paused = false;

  void _pump() {
    while (!_paused && _open.length < 4 && _queue.isNotEmpty) {
      final (a, u) = _queue.removeAt(0);
      final c = http.Client();
      _open[a] = c;
      measureOne(u, client: c).then((r) {
        if (identical(_open[a], c)) _byAccount[a] = r;
      }).whenComplete(() {
        if (identical(_open[a], c)) _open.remove(a);
        c.close();
        if (_disposed) return;
        notifyListeners();
        _pump();
      });
    }
  }

  /// [url]'s speed, in about 10 s at most.
  static Future<SpeedResult> measureOne(String url, {http.Client? client}) async {
    final dead = (speed: StreamSpeed.dead, score: 0.0, label: tr('No answer'));
    final c = client ?? http.Client();
    try {
      final res = await c.send(http.Request('GET', Uri.parse(url))).timeout(const Duration(seconds: 6));
      if (res.statusCode < 200 || res.statusCode >= 400) return dead;
      final type = (res.headers['content-type'] ?? '').toLowerCase();
      final it = StreamIterator<List<int>>(res.stream.timeout(const Duration(seconds: 6)));
      if (!await it.moveNext()) return dead;
      final first = it.current;
      final playlist = type.contains('mpegurl') || utf8.decode(first.take(16).toList(), allowMalformed: true).trimLeft().startsWith('#EXTM3U');
      if (playlist) {
        final text = StringBuffer(utf8.decode(first, allowMalformed: true));
        while (await it.moveNext()) {
          text.write(utf8.decode(it.current, allowMalformed: true));
          if (text.length > 256 << 10) break;
        }
        return await _hls(c, Uri.parse(url), text.toString());
      }
      // a plain (MPEG-TS) stream: what arrives over three seconds once it starts
      var bytes = first.length;
      final watch = Stopwatch()..start();
      while (watch.elapsedMilliseconds < 3000 && await it.moveNext()) {
        bytes += it.current.length;
      }
      await it.cancel();
      final secs = watch.elapsedMilliseconds / 1000;
      if (secs <= 0) return dead;
      final mbps = bytes * 8 / secs / 1e6;
      final speed = mbps >= 4 ? StreamSpeed.fast : (mbps >= 1.5 ? StreamSpeed.ok : StreamSpeed.slow);
      return (speed: speed, score: mbps / 2, label: tr('{mbps} Mbps', {'mbps': mbps.toStringAsFixed(1)}));
    } catch (_) {
      return dead;
    } finally {
      if (client == null) c.close();
    }
  }

  /// A playlist: a master's first variant, then a recent piece of the media playlist, timed.
  static Future<SpeedResult> _hls(http.Client c, Uri base, String text, {int depth = 0}) async {
    final dead = (speed: StreamSpeed.dead, score: 0.0, label: tr('No answer'));
    final lines = const LineSplitter().convert(text).map((l) => l.trim()).toList();
    if (lines.any((l) => l.startsWith('#EXT-X-STREAM-INF')) && depth == 0) {
      final i = lines.indexWhere((l) => l.startsWith('#EXT-X-STREAM-INF'));
      final next = lines.skip(i + 1).firstWhere((l) => l.isNotEmpty && !l.startsWith('#'), orElse: () => '');
      if (next.isEmpty) return dead;
      final u = base.resolve(next);
      final r = await c.get(u).timeout(const Duration(seconds: 6));
      if (r.statusCode != 200) return dead;
      return _hls(c, u, utf8.decode(r.bodyBytes, allowMalformed: true), depth: 1);
    }
    double? length;
    String? piece;
    for (var i = 0; i < lines.length; i++) {
      if (!lines[i].startsWith('#EXTINF:')) continue;
      final d = double.tryParse(lines[i].substring(8).split(',').first.trim());
      final next = lines.skip(i + 1).firstWhere((l) => l.isNotEmpty && !l.startsWith('#'), orElse: () => '');
      if (d != null && d > 0 && next.isNotEmpty) (length, piece) = (d, next); // the newest piece wins
    }
    if (length == null || piece == null) return dead;
    final watch = Stopwatch()..start();
    final r = await c.get(base.resolve(piece)).timeout(const Duration(seconds: 10));
    final secs = watch.elapsedMilliseconds / 1000;
    if (r.statusCode != 200 || r.bodyBytes.isEmpty) return dead;
    final times = length / (secs <= 0 ? .001 : secs);
    final speed = times >= 2 ? StreamSpeed.fast : (times >= 1.1 ? StreamSpeed.ok : StreamSpeed.slow);
    return (speed: speed, score: times, label: tr('{times}× real time', {'times': times.toStringAsFixed(1)}));
  }

  /// [items] with the fastest first: fast, ok, not measured yet, slow, then dead (each by score;
  /// otherwise in the order given).
  List<T> sorted<T>(List<T> items, String Function(T) url) {
    int rank(SpeedResult? r) => switch (r?.speed) { StreamSpeed.fast => 0, StreamSpeed.ok => 1, null => 2, StreamSpeed.slow => 3, StreamSpeed.dead => 4 };
    final indexed = [for (final (i, x) in items.indexed) (i, x, resultFor(url(x)))];
    indexed.sort((a, b) {
      final r = rank(a.$3).compareTo(rank(b.$3));
      if (r != 0) return r;
      final s = (b.$3?.score ?? 0).compareTo(a.$3?.score ?? 0);
      return s != 0 ? s : a.$1.compareTo(b.$1);
    });
    return [for (final (_, x, _) in indexed) x];
  }

  @override
  void dispose() {
    _disposed = true;
    stop();
    super.dispose();
  }
}

/// What a portal stream's name says about it: "AR: beIN SPORTS 1 HD" → 1 / AR / HD.
class HitTags {
  const HitTags(this.number, this.lang, this.quality);
  final String? number;
  final String? lang;
  final String? quality;

  static const _langs = {
    'AR', 'EN', 'FR', 'TR', 'ES', 'DE', 'IT', 'PT', 'NL', 'PL', 'RU', 'UK', 'US', 'CA', 'MENA', 'FA', 'UR', 'HI', 'IN',
    'BR', 'MX', 'GR', 'RO', 'AL', 'SE', 'NO', 'DK', 'FI', 'KU', 'HE', 'ID', 'MY', 'PH', 'AF', 'BE', 'CH', 'AT', 'KR', 'JP',
  };

  factory HitTags.of(String name) {
    final tokens = name.toUpperCase().split(RegExp(r'[^A-Z0-9+]+')).where((t) => t.isNotEmpty).toList();
    final number = tokens.where((t) => RegExp(r'^\d{1,2}$').hasMatch(t)).firstOrNull;
    final lang = tokens.where(_langs.contains).firstOrNull;
    String? quality;
    if (tokens.any((t) => t == '4K' || t == 'UHD')) {
      quality = '4K';
    } else if (tokens.any((t) => t == 'FHD' || t == '1080' || t == '1080P')) {
      quality = 'FHD';
    } else if (tokens.contains('HD')) {
      quality = 'HD';
    } else if (tokens.contains('SD')) {
      quality = 'SD';
    }
    return HitTags(number, lang, quality);
  }
}
