import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/layout.dart';
import '../../core/nav.dart' show openStremioLink;
import '../../core/theme.dart';
import '../../core/platform/apple_tv.dart' show AppleTv;
import '../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../core/platform/tizen_tv.dart' show LinuxTv;
import '../../core/lean.dart';
import '../../data/anime/anilist.dart';
import '../../data/anime/anime_sources.dart' show AnimeTarget;
import '../../data/app_settings.dart';
import '../../data/sources/addons.dart';
import '../../data/sources/stream_trust.dart';
import '../../data/sources/debrid/debrid.dart' show Debrid;
import '../../data/sources/badges.dart';
import '../../data/sources/last_source.dart';
import '../../data/catalog/meta_addons.dart';
import '../../data/catalog/release_badges.dart';
import '../../data/catalog/tmdb.dart';
import '../../data/playback/watch_progress.dart';
import '../../data/sources/torrents.dart';
import '../../data/usenet/usenet_engine.dart' show UsenetEngine;
import '../../data/usenet/usenet_play.dart';
import '../../data/usenet/usenet_release.dart' show UsenetReleases;
import '../../data/usenet/usenet_search.dart';
import '../../dpad/dpad_traversal.dart';
import '../../widgets/common.dart';
import '../../widgets/dialogs/debrid_consent.dart';
import '../../widgets/dialogs/link_qr.dart';
import '../../widgets/dialogs/p2p_consent.dart';
import '../../widgets/section_chrome.dart' show NetImage, pageBottom;
import '../../data/party/rooms.dart' show Rooms;
import '../../data/party/watch_party.dart';
import '../party/rooms_view.dart' show openRoom;
import 'player_episodes.dart' show EpisodeStore;
import 'player_page.dart';
import '../profile/profile_page.dart';
import '../../core/interface_scale.dart' show InterfaceScale;
import '../../core/lang.dart';
import '../../core/look.dart';
import '../../widgets/ambient.dart';
import '../../widgets/liquid.dart';
import '../../widgets/story.dart';
import '../../data/catalog/local_text.dart';

/// Streaming mode off: before a film or an episode plays, its sources from your Stremio addons,
/// to pick one. Each source reads as its addon wrote it (the way Stremio shows them),
/// with badges from your badge template under it. Anime come through here too (by Kitsu id).
/// [notice]: a line said over it as it opens (why it opened instead of the player).
/// [again]: the source it was last played from (picking it up from Continue watching), played
/// again as soon as its addon answers with it; when it doesn't, the page says so.
Future<void> openSources(BuildContext context, Media media, {PlayerEpisode? episode, int? runtime, AnimeTarget? anime, String? notice, LastSource? again}) =>
    Navigator.of(context, rootNavigator: true).push(_fade(SourcesPage(media: media, episode: episode, runtime: runtime, anime: anime, notice: notice, again: again), name: SourcesPage.route));

PageRouteBuilder<void> _fade(Widget page, {String? name}) => PageRouteBuilder(
  settings: RouteSettings(name: name),
  transitionDuration: const Duration(milliseconds: 320),
  reverseTransitionDuration: const Duration(milliseconds: 220),
  pageBuilder: (_, _, _) => page,
  transitionsBuilder: (_, a, _, child) => FadeTransition(
    opacity: CurvedAnimation(parent: a, curve: Curves.easeOutCubic),
    child: child,
  ),
);

// ── filters ──

enum _Sort {
  addon('Addon order'),
  seeders('Most seeded'),
  largest('Largest first'),
  smallest('Smallest first'),
  quality('Highest quality');

  const _Sort(this._label);
  final String _label;
  String get label => tr(_label);
}

enum _Size {
  small('Under 2 GB', 0, 2e9),
  medium('2–10 GB', 2e9, 10e9),
  large('10–30 GB', 10e9, 30e9),
  huge('Over 30 GB', 30e9, double.infinity);

  const _Size(this._label, this.min, this.max);
  final String _label;
  String get label => tr(_label);
  final double min;
  final double max;
  bool has(AddonStream s) => s.size != null && s.size! >= min && s.size! < max;
}

enum _Kind {
  instant('Instant'),
  p2p('Peer to peer');

  const _Kind(this._label);
  final String _label;
  String get label => tr(_label);
  bool has(AddonStream s) => this == p2p ? s.torrent : !s.torrent;
}

String _bucket(AddonStream s) => s.bucket;

const _qualities = ['4K', '1080p', '720p', 'SD'];
const _sourceTypes = ['Remux', 'BluRay', 'WEB-DL', 'WEBRip', 'HDTV', 'DVD', 'Cam'];

/// One addon's answer.
class _Result {
  bool loading = true;
  bool covered = true;
  String? error;
  List<AddonStream> streams = const [];
  int torrents = 0;

  /// Why a search that found nothing failed, one line each (the built-in Usenet source's
  /// indexers): said only when the whole list is empty.
  List<String> notes = const [];
}

/// What the header says about the title.
class _Info {
  const _Info({required this.title, required this.show, this.episode, this.overview = '', this.art, this.meta = const []});
  final String title; // the film's, or the episode's name
  final String show; // the show, for episodes
  final String? episode; // "Season 2 · Episode 13"
  final String overview;
  final String? art;
  final List<String> meta;
}

class SourcesPage extends StatefulWidget {
  const SourcesPage({super.key, required this.media, this.episode, this.runtime, this.anime, this.overlay = false, this.playing, this.onPick, this.onClose, this.notice, this.again});
  final Media media;

  /// The source it was last played from: played again when its addon has it (see [openSources]).
  final LastSource? again;

  /// Said over the page as it opens (a title from a metadata addon that TMDB doesn't have:
  /// why it plays from your addons with Streaming mode on).
  final String? notice;
  final PlayerEpisode? episode;
  final int? runtime;
  final AnimeTarget? anime;

  /// Inside the player, over the video still playing ("Choose another source"): see-through, no
  /// art; a pick hands the stream to the player ([onPick]) and Back closes it ([onClose]).
  final bool overlay;

  /// The stream playing now, marked in the list.
  final AddonStream? playing;
  final ValueChanged<AddonPick>? onPick;
  final VoidCallback? onClose;

  /// Its route's name: a player minimized from a source picked here takes this page with it.
  static const route = 'sources';

  @override
  State<SourcesPage> createState() => _SourcesPageState();
}

class _SourcesPageState extends State<SourcesPage> {
  // (growable: the addon whose details carry streams of their own joins it)
  late final List<Addon> _addons = [...Addons.streamAddons];
  late final Map<String, _Result> _results = {
    for (final a in _addons)
      a.manifestUrl: _initialResult(a),
  };

  /// Completes when the page is gone: extensions still looking for this title stop.
  final _gone = Completer<void>();

  _Result _initialResult(Addon a) {
    final prelimType = widget.anime != null ? 'series' : (_m.addonType ?? (_m.isTv ? 'series' : 'movie'));
    final prelimAnime = widget.anime != null || MetaAddons.isAnimeOrigin(_m);
    final ok = AddonTarget.typeMatches(prelimType, anime: prelimAnime, streamTypes: a.streamTypes);
    return _Result()
      ..loading = ok
      ..covered = ok;
  }
  AddonTarget? _target;
  late final Future<_Info> _info = _loadInfo();
  late final Future<String?> _logo = widget.anime != null ? Future.value() : HomeFeed.instance.logo(widget.media);

  // what's shown
  String? _addon; // manifest url, or null for all
  _Sort _sort = _Sort.addon;
  String? _quality;
  String? _language;
  String? _source;
  _Size? _size;
  _Kind? _kind;

  PlayerEpisode? get _ep => widget.episode;
  Media get _m => widget.media;

  @override
  void initState() {
    super.initState();
    Badges.list.addListener(_badgesChanged);
    UsenetReleases.changed.addListener(_releasesChanged);
    _ask();
    _lookForAgain();
    final notice = widget.notice;
    if (notice != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) showToast(context, ownText(notice, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.info_outline_rounded);
      });
    }
  }

  @override
  void dispose() {
    _gone.complete();
    Badges.list.removeListener(_badgesChanged);
    UsenetReleases.changed.removeListener(_releasesChanged);
    unawaited(Torrents.forgetPrepared()); // torrents hovered here but never played
    if (!_picked) UsenetPlay.cancelPrefetch(); // a Usenet release opened ahead and never played
    super.dispose();
  }

  void _badgesChanged() {
    if (mounted) setState(() {});
  }

  /// A Usenet release played or failed (in the player, most often): the Usenet results take
  /// their places again, one gone from your providers last with UNAVAILABLE, so it is there
  /// on the way back.
  void _releasesChanged() {
    if (!mounted) return;
    setState(() {
      final r = _results[Addon.usenet.manifestUrl];
      if (r != null && r.streams.isNotEmpty) r.streams = UsenetSearch.instance.arrange(r.streams);
      _orderFor = null; // (the list is put in order afresh)
    });
  }

  /// Something was picked here (a Usenet release opened ahead is the player's then, or let go
  /// by the pick's own open).
  bool _picked = false;

  // ── the source it was played from last time ──

  bool _againDone = false;

  void _say(String text, IconData icon) => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) showToast(context, ownText(text, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: icon);
  });

  /// Its addon gone from your addons: said at once.
  void _lookForAgain() {
    final a = widget.again;
    if (a == null || _addons.any(a.from)) return;
    _againDone = true;
    _say(tr("{addonName} isn't one of your addons anymore, so pick another source", {'addonName': a.addonName}), Icons.info_outline_rounded);
  }

  /// [addon] answered ([failed]: it didn't): the source from last time plays, or the page says
  /// it isn't there.
  StreamTrustVerdict _trustOf(AddonStream s) {
    final kind = widget.anime != null
        ? StreamTrustKind.animeEpisode
        : (_ep != null ? StreamTrustKind.episode : StreamTrustKind.movie);
    final h = switch (s.quality) {
      '4K' => 2160,
      '1440p' => 1440,
      '1080p' => 1080,
      '720p' => 720,
      '480p' => 480,
      _ => 0,
    };
    return evaluateStreamTrust(
      kind: kind,
      sizeBytes: parseHumanSizeBytes(s.description),
      height: h,
      releaseGroup: extractReleaseGroup(s.release ?? ''),
      isCam: s.isCam,
    );
  }

  void _recordReleaseBadge() {
    if (_m.id <= 0 && !_m.anime) return;
    final observed = [
      for (final s in _everything)
        (
          isCam: s.isCam,
          height: switch (s.quality) {
            '4K' => 2160,
            '1440p' => 1440,
            '1080p' => 1080,
            '720p' => 720,
            '480p' => 480,
            _ => 0,
          },
        ),
    ];
    final tag = ReleaseBadges.classify(observed);
    if (tag != null) unawaited(ReleaseBadges.record(_m, tag));
  }

  void _answered(Addon addon, {bool failed = false}) {
    final a = widget.again;
    if (a == null || _againDone || _picked || !a.from(addon) || !mounted) return;
    _againDone = true;
    final r = _results[addon.manifestUrl];
    final s = failed || r == null ? null : a.find(r.streams, season: _ep?.season, episode: _ep?.number);
    if (s == null) {
      _say(failed ? tr("{addonName} didn't answer, so pick another source", {'addonName': a.addonName}) : tr("The source you watched it on ({label}) isn't there anymore. Pick another", {'label': a.label}), Icons.info_outline_rounded);
      return;
    }
    _say(tr('Playing from {label}, as last time', {'label': a.label}), Icons.play_circle_outline_rounded);
    unawaited(_play(s));
  }

  /// The season and episode a Usenet release is opened for, as the player opens it.
  int? get _usenetSeason => widget.anime != null ? null : _ep?.season;

  /// With Usenet results on the list: the engine is started, and with Prefetch results on, the
  /// first Usenet result is opened ahead, so picking it plays at once. Not inside the player
  /// (a video plays there), nor once something was picked.
  void _warmUsenet() {
    if (widget.overlay || _picked || !mounted) return;
    final top = _shown.where((s) => s.usenet && s.playable).firstOrNull;
    if (top == null) return;
    unawaited(UsenetEngine.instance.prewarm());
    UsenetPlay.prefetch(top, season: _usenetSeason, episode: _ep?.number);
  }

  Future<void> _ask() async {
    final AddonTarget t;
    try {
      // (the badge template too, a few seconds at most: rows listed before it is in jump when
      // their badges arrive)
      final badges = Badges.ready.timeout(const Duration(seconds: 3), onTimeout: () {});
      t = await Addons.target(_m, season: _ep?.season, episode: _ep?.number, anime: widget.anime?.anime);
      await badges;
    } catch (_) {
      if (!mounted) return;
      setState(() {
        for (final r in _results.values) {
          r
            ..loading = false
            ..error = tr("Couldn't look the title up");
        }
      });
      return;
    }
    if (!mounted) return;
    // Streams the title's own details carry (Stremio's `streams` on a video): listed first, as
    // that addon's own. An addon that isn't one of your stream addons joins the list for them.
    final from = t.inlineFrom;
    final owner = Addons.owningPluginAddon(t);
    final inline = from == null ? const <AddonStream>[] : [for (final s in t.inline) ?AddonStream.parse(from, s)];
    setState(() {
      _target = t;
      if (inline.isNotEmpty && !_addons.any((a) => a.manifestUrl == from!.manifestUrl)) {
        _addons.insert(0, from!);
        _results[from.manifestUrl] = _Result()
          ..loading = false
          ..streams = inline;
      }
      for (final a in _addons) {
        final r = _results[a.manifestUrl]!;
        final ok = a.manifestUrl == from?.manifestUrl ||
            (owner != null ? a.manifestUrl == owner.manifestUrl : t.typeOk(a.streamTypes));
        r.covered = ok;
        if (!ok) r.loading = false;
      }
      if (_addon != null && !(_results[_addon]?.covered ?? false)) _addon = null;
    });
    for (final a in [..._addons]) {
      final r = _results[a.manifestUrl]!;
      if (!r.covered || !a.streams) {
        r.loading = false;
        continue; // (doesn't apply to this category, or only here for its own details streams)
      }
      _askAddon(a, t, r, a.manifestUrl == from?.manifestUrl ? inline : const <AddonStream>[]);
    }
  }

  void _askAddon(Addon a, AddonTarget t, _Result r, List<AddonStream> own) => unawaited(
        Addons.streams(
          a,
          t,
          crossPlugins: Addons.owningPluginAddon(t) == null,
          stop: _gone.future,
          // a plugin repository's streams as each plugin finds them (it is still looking)
          onSome: (l) {
            if (!mounted) return;
            setState(() => r.streams = [...own, ...l]);
            if (l.any((s) => s.usenet)) _warmUsenet();
          },
        ).then(
          (got) {
            // torrents among them: start the engine now, so peers are warm by the time one is picked
            if (got != null && got.streams.any((s) => s.torrent)) Torrents.warmUp();
            if (!mounted) return;
            setState(() {
              r
                ..loading = false
                ..covered = got != null || own.isNotEmpty
                ..streams = [...own, ...?got?.streams]
                ..torrents = got?.torrents ?? 0;
            });
            if (got != null && got.streams.any((s) => s.usenet)) _warmUsenet();
            _recordReleaseBadge();
            _answered(a);
          },
          onError: (Object e) {
            if (!mounted) return;
            setState(() {
              r
                ..loading = false
                ..notes = e is SourceSearchFailed ? e.notes : const []
                ..error = e is SourceSearchFailed ? tr('found nothing') : (e is TimeoutException ? tr('took too long') : tr("didn't answer"));
            });
            _answered(a, failed: e is! SourceSearchFailed);
          },
        ),
      );

  Future<_Info> _loadInfo() async {
    final ep = _ep;
    final a = widget.anime?.anime;
    String? mins(int? m) => m == null || m <= 0 ? null : (m >= 60 ? tr('{h}h {m}m', {'h': m ~/ 60, 'm': m % 60}) : tr('{m}m', {'m': m}));
    if (a != null) {
      final x = await AnimeExtras.of(a.id).catchError((Object _) => const AnimeExtras());
      final e = ep == null ? null : x.episodes[ep.number];
      return _Info(
        title: ep == null ? a.title : (e?.title ?? ep.name ?? tr('Episode {number}', {'number': ep.number})),
        show: ep == null ? '' : a.title,
        episode: ep == null ? null : tr('Episode {number}', {'number': ep.number}),
        overview: (e?.overview.isNotEmpty ?? false) ? e!.overview : a.description,
        art: x.fanart ?? a.banner ?? e?.image ?? a.cover,
        meta: [?a.year?.toString(), ?mins(e?.runtime ?? a.duration), if (a.score != null) '${(a.score! / 10).toStringAsFixed(1)} / 10'],
      );
    }
    if (ep != null) {
      final eps = await EpisodeStore(_m).season(ep.season).catchError((Object _) => const <Never>[]);
      final e = eps.where((x) => x.number == ep.number).firstOrNull;
      return _Info(
        title: LocalText.name(e?.name ?? ep.name ?? tr('Episode {number}', {'number': ep.number})),
        show: _m.shown,
        episode: tr('Season {season} · Episode {number}', {'season': ep.season, 'number': ep.number}),
        overview: (e?.overview.isNotEmpty ?? false) ? e!.overview : _m.overview,
        art: _m.backdrop('w1280') ?? e?.stillUrl('w1280'),
        meta: [if (e?.aired != null) '${e!.aired!.year}' else ?_m.year, ?mins(e?.runtime), if (_m.rating > 0) '${_m.rating.toStringAsFixed(1)} / 10'],
      );
    }
    final d = await HomeFeed.instance.details(_m).then<MediaDetails?>((d) => d, onError: (Object _) => null);
    return _Info(
      title: _m.shown,
      show: '',
      overview: d?.media.overview.isNotEmpty == true ? d!.media.overview : _m.overview,
      art: _m.backdrop('w1280'),
      meta: [?_m.year, ?mins(d?.runtime ?? widget.runtime), if (_m.rating > 0) '${_m.rating.toStringAsFixed(1)} / 10', ...?d?.genres.take(2).map(tr)],
    );
  }

  // ── the list ──

  List<AddonStream> get _everything => [for (final a in _addons) ..._results[a.manifestUrl]!.streams];

  static const _pluginTabPrefix = 'plugin:';

  Iterable<AddonStream> get _fromAddon sync* {
    final sel = _addon;
    if (sel != null && sel.startsWith(_pluginTabPrefix)) {
      final rest = sel.substring(_pluginTabPrefix.length);
      final sep = rest.indexOf('|');
      if (sep > 0) {
        final repo = rest.substring(0, sep);
        final pluginName = rest.substring(sep + 1);
        for (final a in _addons) {
          if (a.manifestUrl == repo) {
            yield* _results[a.manifestUrl]!.streams.where((s) => s.sourceName == pluginName);
          }
        }
        return;
      }
    }
    for (final a in _addons) {
      if (sel == null || sel == a.manifestUrl) yield* _results[a.manifestUrl]!.streams;
    }
  }

  bool _passes(AddonStream s) =>
      (!AppSettings.hideCamStreams.value || !s.isCam) &&
      (!AppSettings.hideSuspiciousStreams.value || !_trustOf(s).isBad) &&
      (!AppSettings.disableTorrentDebrid.value || !s.torrent) &&
      (_quality == null || _bucket(s) == _quality) &&
      (_language == null || s.languages.contains(_language)) &&
      (_source == null || s.source == _source) &&
      (_size == null || _size!.has(s)) &&
      (_kind == null || _kind!.has(s));

  static int _best(AddonStream a, AddonStream b) => Addons.byBest(a, b);

  /// The list's order, by [_key]: a stream on the list keeps its place as more come in (addons and
  /// plugins answer one after another), so the one about to be picked never moves, nor does the
  /// row a remote's ring is on; later ones go below, in the chosen order among themselves. Another
  /// sort, filter or addon tab puts the whole list in that order afresh.
  List<String> _order = const [];
  Object? _orderFor;

  static String _key(AddonStream s) => '${s.addon.manifestUrl}|${s.infoHash ?? ''}|${s.nzbUrl ?? ''}|${s.fileIdx ?? ''}|${s.url}|${s.name}|${s.description}';

  List<AddonStream> get _shown {
    final view = (_sort, _addon, _quality, _language, _source, _size, _kind);
    if (view != _orderFor) {
      _orderFor = view;
      _order = const [];
    }
    // (two streams alike in every way are told apart by their turn)
    final seen = <String, int>{};
    final keyed = <(String, AddonStream)>[
      for (final st in _sorted)
        () {
          final k = _key(st);
          final n = seen[k] = (seen[k] ?? 0) + 1;
          return (n == 1 ? k : '$k#$n', st);
        }(),
    ];
    final byKey = {for (final (k, st) in keyed) k: st};
    final before = _order.toSet();
    _order = [
      for (final k in _order)
        if (byKey.containsKey(k)) k,
      for (final (k, _) in keyed)
        if (!before.contains(k)) k,
    ];
    return [for (final k in _order) byKey[k]!];
  }

  List<AddonStream> get _sorted {
    final l = [
      for (final s in _fromAddon)
        if (_passes(s)) s,
    ];
    switch (_sort) {
      case _Sort.addon:
        break;
      case _Sort.seeders:
        l.sort((a, b) => (b.seeders ?? -1).compareTo(a.seeders ?? -1));
      case _Sort.largest:
        l.sort((a, b) => (b.size ?? 0).compareTo(a.size ?? 0));
      case _Sort.smallest:
        l.sort((a, b) => (a.size ?? 1 << 62).compareTo(b.size ?? 1 << 62));
      case _Sort.quality:
        l.sort(_best);
    }
    // links that open elsewhere (a page, a YouTube video) come after everything that plays;
    // reported-bad streams sort to the bottom of playable results
    return [
      ...l.where((s) => s.playable && !ReportedBadStreams.isBad(s)),
      ...l.where((s) => s.playable && ReportedBadStreams.isBad(s)),
      ...l.where((s) => !s.playable),
    ];
  }

  bool get _loading => _results.values.any((r) => r.loading);
  int get _torrents => _results.values.fold(0, (n, r) => n + r.torrents);
  bool get _filtered => _quality != null || _language != null || _source != null || _size != null || _kind != null;

  void _clear() => setState(() {
    _quality = _language = _source = null;
    _size = null;
    _kind = null;
  });

  // ── playing ──

  Future<void> _play(AddonStream s) async {
    final t = _target;
    if (t == null) return;
    HapticFeedback.selectionClick();
    if (s.notice) return _showNotice(s);
    if (!s.playable) return _openLink(s.external!);
    // P2P off: ask first, and start nothing unless allowed (in your room, everyone there too)
    final party = Rooms.mine.value?.iOwn == true;
    // A Usenet release plays from your own providers, through this device's engine: nobody else
    // in a room could play it (and its link carries your indexer's key).
    if (s.usenet && party) {
      showToast(
        context,
        Text(tr("Usenet sources play from your own providers, so they can't be shared with your room. Pick another source."), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        icon: Icons.info_outline_rounded,
      );
      return;
    }
    // with debrid on, torrents come from the service: nothing peer to peer to agree to
    final p2p = s.torrent && !Debrid.active;
    if (p2p && !await allowP2p(context)) return;
    if (p2p && party && mounted && !await allowP2pTogether(context)) return;
    // your room, through your debrid account: everyone there plays your link, so say so first
    // (a source changed from inside the room's player is asked there, in the player)
    if (party && !widget.overlay && s.torrent && Debrid.active && mounted && !await allowDebridInRoom(context)) return;
    if (!mounted) return;
    _picked = true;
    // a Usenet release: the ones listed after it are where the player carries on, should it not
    // play (Settings > Usenet > Automatic Usenet fallback); anything else lets go of one opened
    // ahead
    if (s.usenet) {
      UsenetFallback.hand(_shown, s);
    } else {
      UsenetPlay.cancelPrefetch();
    }
    final shown = _shown;
    final idx = shown.indexOf(s);
    final rest = [
      for (final alt in idx >= 0 ? shown.skip(idx + 1) : const <AddonStream>[])
        if (alt.playable && (!alt.torrent || Debrid.active || AppSettings.p2pStreaming.value) && !ReportedBadStreams.isBad(alt)) alt,
    ];
    final pick = AddonPick(s, t, rest: rest);
    if (widget.overlay) return widget.onPick?.call(pick);
    if (party) {
      // your room: this exact source plays there for everyone
      final ep = _ep;
      try {
        await WatchParty.hostState(WatchState(
          media: _m,
          season: ep?.season,
          episode: ep?.number,
          episodeName: ep?.name,
          position: WatchProgress.resumeSeconds(_m, season: ep?.season, episode: ep?.number),
          playing: true,
          by: WatchParty.me,
          source: WatchParty.sourceJson(pick),
        ));
      } catch (_) {
        if (mounted) showToast(context, Text(tr("Couldn't start it in your room"), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
        return;
      }
      if (mounted) openRoom(Navigator.of(context), theater: true);
      return;
    }
    final page = PlayerPage(media: _m, episode: _ep, runtime: widget.runtime, anime: widget.anime, pick: pick);
    if (playerOpensInPopup && !widget.overlay) {
      unawaited(openPlayerPage(Navigator.of(context), page, replace: true));
      return;
    }
    Navigator.of(context).push(_fade(page));
  }

  void _toggleBad(AddonStream s) {
    final bad = ReportedBadStreams.toggle(s);
    setState(() {});
    showToast(
      context,
      ownText(
        bad ? tr('Reported bad source (moved to bottom & skipped in autoplay)') : tr('Removed bad source flag'),
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      icon: bad ? Icons.flag_rounded : Icons.flag_outlined,
    );
  }

  /// A source that is a link: a Stremio link opens its page in VyseTV, anything else (a web page,
  /// a YouTube video) where it lives. On a TV a page is a QR code to open on a phone: an LG's or
  /// a Samsung's browser opens and shuts again, an Apple TV has none, and many Android TVs have
  /// none either (YouTube still goes to its app on an Android TV).
  Future<void> _openLink(String link) async {
    if (await openStremioLink(context, link)) return;
    final tv = PlatformDetector.isTV() || LinuxTv.isTv || AppleTv.isTv;
    final youTube = link.contains('youtube.com/') || link.contains('youtu.be/');
    if (tv && (LinuxTv.isTv || AppleTv.isTv || !youTube)) {
      if (mounted) await showLinkQr(context, link);
      return;
    }
    final ok = await launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication).catchError((Object _) => false);
    if (ok || !mounted) return;
    if (tv) return showLinkQr(context, link);
    showToast(context, Text(tr("Couldn't open the link"), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
  }

  /// A message an addon lists among its sources (AddonStream.notice), in full.
  Future<void> _showNotice(AddonStream s) => showVyseDialog<void>(
    context: context,
    builder: (ctx) => VyseAlertDialog(
      backgroundColor: VyseDark.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
      title: Text(tr('{name} says', {'name': s.addon.name}), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: ownText(s.text.isEmpty ? tr('Nothing more than that.') : s.text, style: TextStyle(color: VyseDark.textDim, height: 1.5)),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
    ),
  );

  /// Back: closes the overlay (the video keeps playing), or leaves the page.
  void _close() => widget.overlay ? widget.onClose?.call() : Navigator.of(context).maybePop();

  bool _isPlaying(AddonStream s) {
    final p = widget.playing;
    if (p == null) return false;
    return p.sameAs(s);
  }

  /// VyseTV's own servers instead. A title from a metadata addon plays there as its TMDB match;
  /// one TMDB doesn't have says so and stays here.
  Future<void> _builtIn() async {
    var m = _m;
    if (m.isAddon && !m.tmdbKnown) {
      final twin = await MetaAddons.twin(m).catchError((Object _) => null);
      if (!mounted) return;
      if (twin == null || !twin.tmdbKnown) {
        showToast(
          context,
          Text(tr("{title} isn't on TMDB, so VyseTV's servers can't find it", {'title': m.shown}), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          icon: Icons.info_outline_rounded,
        );
        return;
      }
      m = twin;
    }
    final page = PlayerPage(media: m, episode: _ep, runtime: widget.runtime, anime: widget.anime);
    if (playerOpensInPopup && !widget.overlay) {
      unawaited(openPlayerPage(Navigator.of(context), page, replace: true));
      return;
    }
    unawaited(Navigator.of(context).pushReplacement(_fade(page)));
  }

  void _openAddons() => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ProfilePage(addons: true)));

  @override
  Widget build(BuildContext context) => Focus(
    autofocus: true,
    onKeyEvent: (_, e) {
      if (e is KeyDownEvent && (e.logicalKey == LogicalKeyboardKey.escape || e.logicalKey == LogicalKeyboardKey.backspace)) {
        _close();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: Material(
      // over the player: dimmed and blurred, the video still moving underneath
      color: widget.overlay ? Colors.transparent : VyseDark.bg,
      child: _lit(_Backdrop(
        on: widget.overlay,
        child: FutureBuilder<_Info>(
          future: _info,
          builder: (context, snap) {
            // until the details arrive: what's already known, the episode line included
            final ep = _ep;
            final info =
                snap.data ??
                _Info(
                  title: ep == null ? _m.shown : LocalText.name(ep.name ?? tr('Episode {number}', {'number': ep.number})),
                  show: ep == null ? '' : _m.shown,
                  episode: ep == null ? null : (widget.anime != null ? tr('Episode {number}', {'number': ep.number}) : tr('Season {season} · Episode {number}', {'season': ep.season, 'number': ep.number})),
                  art: _m.backdrop('w1280'),
                );
            return Layout.isPhone(context) ? _phone(info) : _desktop(info);
          },
        ),
      )),
    ),
  );

  /// The page on the light of the title's artwork; over the player, on the video.
  Widget _lit(Widget child) => widget.overlay ? child : Ambient(dark: true, art: _m.backdrop('w780') ?? _m.poster(), child: child);

  // ── phone: the art and title on top, then the list ──

  Widget _phone(_Info info) {
    final top = MediaQuery.paddingOf(context).top;
    final list = _shown;
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: SizedBox(
            height: 264 + top,
            child: Padding(
             padding: EdgeInsets.fromLTRB(12, top + 6, 12, 0),
             child: ClipRRect(
              borderRadius: BorderRadius.circular(30),
              child: Stack(
              fit: StackFit.expand,
              children: [
                if (!widget.overlay) _Art(url: info.art),
                if (!widget.overlay)
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x66000000), Color(0x00000000), Color(0xD9000000)],
                      stops: [0, .34, 1],
                    ),
                  ),
                ),
                PositionedDirectional(
                  top: 6,
                  start: 6,
                  child: _Back(onTap: _close),
                ),
                Positioned(
                  left: 18,
                  right: 18,
                  bottom: 18,
                  child: _Heading(info: info, logo: _logo, compact: true),
                ),
              ],
            ),
            ),
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(padding: const EdgeInsets.fromLTRB(18, 18, 18, 0), child: _controls(phone: true)),
        ),
        ..._listSlivers(list, const EdgeInsets.fromLTRB(12, 12, 12, 0), phone: true),
        SliverToBoxAdapter(child: SizedBox(height: widget.overlay ? 32 + MediaQuery.paddingOf(context).bottom : pageBottom(context))),
      ],
    );
  }

  // ── desktop: the list on the left; the artwork in its frame and the title on the right ──

  Widget _desktop(_Info info) {
    final size = MediaQuery.sizeOf(context);
    final top = Layout.windowChrome(context) + 26;
    final inset = Layout.inset(context);
    final listW = math.min(720.0, size.width * .52);
    final list = _shown;
    // "Play best" is what autoplay would pick: your autoplay order when you've set one
    final playable = [for (final s in list) if (s.playable) s];
    final best = AutoplayOrder.arrange(playable).firstOrNull ?? (playable.isEmpty ? null : ([...playable]..sort(_best)).first);
    return Stack(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(inset, top, inset, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: listW,
                child: CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              _Back(onTap: _close),
                              const SizedBox(width: 12),
                              Text(tr('Sources'), style: TextStyle(fontSize: 40, height: leading(1), fontWeight: FontWeight.w700, letterSpacing: tracking(-1.5))),
                              const SizedBox(width: 12),
                              if (_loading)
                                const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 1.8, color: VyseDark.textDim))
                              else
                                ownText(
                                  '${_everything.length}',
                                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: VyseDark.textFaint),
                                ),
                            ],
                          ),
                          const SizedBox(height: 22),
                          _controls(phone: false),
                        ],
                      ),
                    ),
                    ..._listSlivers(list, const EdgeInsets.only(top: 14), phone: false),
                    const SliverToBoxAdapter(child: SizedBox(height: 40)),
                  ],
                ),
              ),
              const SizedBox(width: 24),
              const Spacer(),
              // the artwork, and the title under it
              SizedBox(
                // (what is left beside the list: a TV's 960 points have little after its insets)
                width: math.max(0.0, math.min(math.min(560.0, size.width * .36), size.width - 2 * inset - listW - 24)),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!widget.overlay) ...[
                        ClipRRect(
                          borderRadius: BorderRadius.circular(Lean.on ? 20 : Look.sheet),
                          child: AspectRatio(aspectRatio: 16 / 9, child: _Art(url: info.art)),
                        ),
                        const SizedBox(height: 22),
                      ],
                      _Heading(info: info, logo: _logo, compact: false),
                      if (info.overview.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Story(
                          text: info.overview,
                          about: widget.anime == null && widget.episode == null ? _m : null,
                          builder: (context, plot) => ownText(
                            plot,
                            maxLines: 6,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 14, height: 1.55, color: Color(0xD9F4F5FB)),
                          ),
                        ),
                      ],
                      const SizedBox(height: 24),
                      // (two lines when the column is narrow, as on a TV)
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          if (best != null) _Primary(label: tr('Play best'), onTap: () => _play(best)),
                          if (!widget.overlay) _Secondary(label: tr('VyseTV servers'), onTap: _builtIn),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ── tabs and filters ──

  Widget _controls({required bool phone}) {
    if (_addons.isEmpty) return const SizedBox.shrink();
    final all = _everything;
    final langs = <String, int>{};
    for (final s in all) {
      for (final l in s.languages) {
        langs[l] = (langs[l] ?? 0) + 1;
      }
    }
    final langList = langs.keys.toList()..sort((a, b) => langs[b]!.compareTo(langs[a]!));
    int count(bool Function(AddonStream) f) => all.where(f).length;
    final kinds = all.any((s) => s.torrent) && all.any((s) => !s.torrent);
    final filters = <Widget>[
      _Dropdown<_Sort>(
        icon: Icons.swap_vert_rounded,
        label: _sort.label,
        active: _sort != _Sort.addon,
        value: _sort,
        options: [for (final s in _Sort.values) (s, s.label, null)],
        onPick: (s) => setState(() => _sort = s ?? _Sort.addon),
        nullable: false,
      ),
      _Dropdown<String>(
        label: _quality ?? tr('Quality'),
        active: _quality != null,
        value: _quality,
        options: [for (final q in _qualities) (q, q, count((s) => _bucket(s) == q))],
        onPick: (q) => setState(() => _quality = q),
      ),
      _Dropdown<String>(
        label: _source ?? tr('Source'),
        active: _source != null,
        value: _source,
        options: [
          for (final t in _sourceTypes)
            if (all.any((s) => s.source == t)) (t, t, count((s) => s.source == t)),
        ],
        onPick: (t) => setState(() => _source = t),
      ),
      _Dropdown<_Size>(
        label: _size?.label ?? tr('Size'),
        active: _size != null,
        value: _size,
        options: [for (final z in _Size.values) (z, z.label, count(z.has))],
        onPick: (z) => setState(() => _size = z),
      ),
      // These two come with the streams (a language named, torrents and links both): at the end, with
      // their room kept while there is nothing to pick, so the bar never grows and pushes the list
      // down as streams come in. (A phone's bar is one row that scrolls: nothing to keep there.)
      if (langList.isNotEmpty || !phone)
        _Kept(
          shown: langList.isNotEmpty,
          child: _Dropdown<String>(
            label: _language ?? tr('Language'),
            active: _language != null,
            value: _language,
            options: [for (final l in langList) (l, l, langs[l])],
            onPick: (l) => setState(() => _language = l),
          ),
        ),
      if (kinds || !phone)
        _Kept(
          shown: kinds,
          child: _Dropdown<_Kind>(
            label: _kind?.label ?? tr('Type'),
            active: _kind != null,
            value: _kind,
            options: [for (final k in _Kind.values) (k, k.label, count(k.has))],
            onPick: (k) => setState(() => _kind = k),
          ),
        ),
      if (_filtered) _ClearButton(onTap: _clear),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // which addon: the app's own underlined tabs
        SizedBox(
          height: 40,
          // the tabs: one row to a D-pad, entered on the tab that is showing
          child: DpadRail(child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              _Tab(label: tr('All'), count: all.length, loading: _loading, selected: _addon == null, onTap: () => setState(() => _addon = null)),
              ...() {
                final tabs = <(int rank, int idx, Widget tab)>[];
                var idx = 0;
                for (final a in _addons) {
                  if (!_results[a.manifestUrl]!.covered) continue;
                  final res = _results[a.manifestUrl]!;
                  if (!a.plugins) {
                    final rank = res.streams.isNotEmpty ? 0 : (res.loading ? 1 : (res.error != null ? 3 : 2));
                    tabs.add((
                      rank,
                      idx++,
                      _Tab(
                        label: a.name,
                        count: res.streams.length,
                        loading: res.loading,
                        failed: res.error != null,
                        selected: _addon == a.manifestUrl,
                        onTap: () => setState(() => _addon = a.manifestUrl),
                      ),
                    ));
                    continue;
                  }
                  final counts = <String, int>{};
                  for (final s in res.streams) {
                    counts[s.sourceName] = (counts[s.sourceName] ?? 0) + 1;
                  }
                  if (counts.isEmpty) {
                    final rank = res.loading ? 1 : (res.error != null ? 3 : 2);
                    tabs.add((
                      rank,
                      idx++,
                      _Tab(
                        label: a.name,
                        count: 0,
                        loading: res.loading,
                        failed: res.error != null,
                        selected: _addon == a.manifestUrl,
                        onTap: () => setState(() => _addon = a.manifestUrl),
                      ),
                    ));
                    continue;
                  }
                  for (final e in counts.entries) {
                    final key = '$_pluginTabPrefix${a.manifestUrl}|${e.key}';
                    tabs.add((
                      0,
                      idx++,
                      _Tab(
                        label: e.key,
                        count: e.value,
                        loading: false,
                        failed: false,
                        selected: _addon == key,
                        onTap: () => setState(() => _addon = key),
                      ),
                    ));
                  }
                }
                tabs.sort((x, y) {
                  final c = x.$1.compareTo(y.$1);
                  return c != 0 ? c : x.$2.compareTo(y.$2);
                });
                return [for (final t in tabs) t.$3];
              }(),
            ],
          )),
        ),
        const Divider(height: 1, thickness: 1, color: VyseDark.stroke),
        const SizedBox(height: 14),
        phone
            ? SizedBox(
                height: 34,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: filters.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, i) => filters[i],
                ),
              )
            : Wrap(spacing: 8, runSpacing: 8, children: filters),
      ],
    );
  }

  List<Widget> _listSlivers(List<AddonStream> list, EdgeInsets pad, {required bool phone}) {
    Widget one(Widget child) => SliverPadding(
      padding: pad,
      sliver: SliverToBoxAdapter(child: child),
    );
    final visibleAddons = [for (final a in _addons) if (_results[a.manifestUrl]!.covered) a];
    if (_addons.isEmpty || (visibleAddons.isEmpty && !_loading && list.isEmpty)) {
      final category = _target?.type ?? _m.addonType ?? (_m.isTv ? 'series' : 'movie');
      return [
        one(
          _Note(
            title: _addons.isEmpty ? tr('No source addons') : tr('No addons for {tr}', {'tr': tr(category)}),
            text: _addons.isEmpty
                ? tr('Install a Stremio addon in Settings › Sources › Addons and its sources show up here.')
                : tr('None of your enabled addons cover {tr} sources. Enable or install a {tr} extension in Settings › Sources › Addons.', {'tr': tr(category)}),
            actions: [
              _Primary(label: tr('Add addons'), onTap: _openAddons),
              if (!widget.overlay) _Secondary(label: tr('VyseTV servers'), onTap: _builtIn),
            ],
          ),
        ),
      ];
    }
    if (list.isEmpty && _loading) {
      return [
        SliverPadding(
          padding: pad,
          sliver: SliverList.list(children: [for (var i = 0; i < 5; i++) const _Skeleton()]),
        ),
      ];
    }
    if (list.isEmpty) {
      final t = _torrents;
      // (why your Usenet indexers found nothing, when the whole list is empty)
      final notes = _filtered ? const <String>[] : [for (final r in _results.values) ...r.notes];
      return [
        one(
          _Note(
            title: _filtered ? tr('Nothing matches these filters') : tr('No sources'),
            text: _filtered
                ? tr('Loosen a filter to see more.')
                : t > 0
                ? trn(t, 'Your addons found {n} torrents, but this device can only play them through a debrid service set up in the addon.', 'Your addons found {n} torrents, but this device can only play them through a debrid service set up in the addon.')
                : notes.isNotEmpty
                ? tr('Your addons have nothing for this right now.\n\n{notes}', {'notes': notes.join('\n')})
                : tr('Your addons have nothing for this right now.'),
            actions: [
              if (_filtered) _Secondary(label: tr('Clear filters'), onTap: _clear),
              if (!widget.overlay) _Secondary(label: tr('VyseTV servers'), onTap: _builtIn),
            ],
          ),
        ),
      ];
    }
    return [
      SliverPadding(
        padding: pad,
        sliver: SliverList.builder(
          itemCount: list.length + (widget.overlay ? 0 : 1),
          itemBuilder: (context, i) => i == list.length
              ? Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Center(
                    child: TextButton(
                      onPressed: _builtIn,
                      child: Text(tr('Play with VyseTV’s servers instead'), style: const TextStyle(color: VyseDark.textDim, fontSize: 13)),
                    ),
                  ),
                )
              : _SourceRow(
                  stream: list[i],
                  phone: phone,
                  playing: _isPlaying(list[i]),
                  trustKind: widget.anime != null
                      ? StreamTrustKind.animeEpisode
                      : (_ep != null ? StreamTrustKind.episode : StreamTrustKind.movie),
                  onTap: () => _play(list[i]),
                  onReportBad: () => _toggleBad(list[i]),
                ),
        ),
      ),
    ];
  }
}

// ───────────────────────── pieces ─────────────────────────

/// A filter that is there only once the streams give it something to pick: until then its room is
/// kept, blank, and nothing can land on it.
class _Kept extends StatelessWidget {
  const _Kept({required this.shown, required this.child});
  final bool shown;
  final Widget child;

  @override
  Widget build(BuildContext context) => Visibility(
    visible: shown,
    maintainSize: true,
    maintainAnimation: true,
    maintainState: true,
    child: ExcludeFocus(excluding: !shown, child: child),
  );
}

/// Over the player: the video, blurred and dimmed, behind the list.
class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.on, required this.child});
  final bool on;
  final Widget child;

  @override
  Widget build(BuildContext context) => !on
      ? child
      : Stack(
          children: [
            Positioned.fill(
              // Lean (a TV): dimmed only. The video is on a surface of its own behind the
              // interface, where a blur can't reach it, so this one blurred nothing and still
              // cost an off-screen copy of the screen for every frame.
              child: Lean.on
                  ? const ColoredBox(color: Color(0xB8000000))
                  : ClipRect(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                  child: const ColoredBox(color: Color(0xB8000000)),
                ),
              ),
            ),
            Positioned.fill(child: child),
          ],
        );
}


class _Art extends StatelessWidget {
  const _Art({required this.url});
  final String? url;

  @override
  Widget build(BuildContext context) => url == null
      ? const ColoredBox(color: VyseDark.surface)
      : LayoutBuilder(
          builder: (context, c) => CachedNetworkImage(
            imageUrl: url!,
            fit: BoxFit.cover,
            alignment: Alignment.topCenter,
            memCacheWidth: _wideDecode(context, c),
            fadeInDuration: const Duration(milliseconds: 400),
            placeholder: (_, _) => const ColoredBox(color: VyseDark.bg),
            errorWidget: (_, _, _) => const ColoredBox(color: VyseDark.bg),
          ),
        );
}

/// The decode width of a backdrop (16:9 at the widest) covering a box of [c]: as wide as it is
/// drawn, which in a box taller than 16:9 is wider than the box.
int? _wideDecode(BuildContext context, BoxConstraints c) =>
    NetImage.decodeWidthFor(context, math.max(c.maxWidth, c.maxHeight.isFinite ? c.maxHeight * 16 / 9 : 0), most: 3840);

class _Back extends StatelessWidget {
  const _Back({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: 38,
      height: 38,
      decoration: Look.box(
        shape: BoxShape.circle,
        color: Colors.white.withValues(alpha: hovered ? .14 : .07),
      ),
      child: const Icon(Icons.arrow_back_rounded, size: 20, color: VyseDark.text),
    ),
  );
}

/// The title as its logo (or its name), the episode, and a line of facts.
class _Heading extends StatelessWidget {
  const _Heading({required this.info, required this.logo, required this.compact});
  final _Info info;
  final Future<String?> logo;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final name = info.show.isNotEmpty ? info.show : info.title;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        FutureBuilder<String?>(
          future: logo,
          builder: (context, snap) => snap.data == null
              ? ownText(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: compact ? 28 : 36, height: leading(1.05), fontWeight: FontWeight.w800, letterSpacing: tracking(-1)),
                )
              : ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: compact ? 56 : 92, maxWidth: compact ? 240 : 360),
                  child: CachedNetworkImage(
                    imageUrl: snap.data!,
                    fit: BoxFit.contain,
                    alignment: AlignmentDirectional.bottomStart.resolve(Lang.direction),
                    memCacheWidth: NetImage.decodeWidthFor(context, compact ? 240 : 360),
                    errorWidget: (_, _, _) => ownText(name, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
                  ),
                ),
        ),
        if (info.episode != null) ...[
          SizedBox(height: compact ? 10 : 16),
          ownText(
            info.episode!,
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: VyseDark.textDim),
          ),
          const SizedBox(height: 3),
          ownText(
            info.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: compact ? 17 : 20, fontWeight: FontWeight.w700, letterSpacing: -.3),
          ),
        ],
        if (info.meta.isNotEmpty) ...[
          SizedBox(height: compact ? 6 : 10),
          ownText(
            info.meta.join('   ·   '),
            style: const TextStyle(fontSize: 13, color: VyseDark.textDim, fontWeight: FontWeight.w600),
          ),
        ],
      ],
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({required this.label, required this.count, required this.loading, required this.selected, required this.onTap, this.failed = false});
  final String label;
  final int count;
  final bool loading;
  final bool failed;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    railEntry: selected, // where a D-pad comes into the row of tabs
    builder: (context, hovered, _) => Padding(
      padding: const EdgeInsetsDirectional.only(end: 26),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ownText(
                label,
                style: TextStyle(
                  fontSize: 16,
                  letterSpacing: -.2,
                  fontWeight: FontWeight.w700,
                  color: selected || hovered ? VyseDark.text : VyseDark.textDim,
                ),
              ),
              const SizedBox(width: 7),
              if (loading)
                const SizedBox.square(dimension: 10, child: CircularProgressIndicator(strokeWidth: 1.5, color: VyseDark.textFaint))
              else if (failed)
                Tooltip(
                  message: tr("This addon didn't answer"),
                  child: const Icon(Icons.error_outline_rounded, size: 14, color: Color(0xFFF26B6B)),
                )
              else
                ownText(
                  '$count',
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: VyseDark.textFaint),
                ),
            ],
          ),
          const SizedBox(height: 9),
          Visor(on: selected),
        ],
      ),
    ),
  );
}

/// A filter as a small button that opens its choices; it reads as the choice once one is made.
class _Dropdown<T> extends StatelessWidget {
  const _Dropdown({
    required this.label,
    required this.active,
    required this.value,
    required this.options,
    required this.onPick,
    this.icon,
    this.nullable = true,
  });
  final String label;
  final bool active;
  final T? value;
  final List<(T, String, int?)> options; // value, label, how many
  final ValueChanged<T?> onPick;
  final IconData? icon;
  final bool nullable;

  Future<void> _open(BuildContext context) async {
    final box = context.findRenderObject()! as RenderBox;
    final at = box.localToGlobal(Offset(0, box.size.height + 6));
    final picked = await showVyseMenu<Object>(
      context: context,
      color: const Color(0xFF1D1D20),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: VyseDark.stroke),
      ),
      position: RelativeRect.fromLTRB(InterfaceScale.inApp(at).dx, InterfaceScale.inApp(at).dy, InterfaceScale.inApp(at).dx + 1, InterfaceScale.inApp(at).dy + 1),
      items: [
        if (nullable) _item(tr('Any'), null, value == null),
        for (final (v, l, n) in options) _item(l, n, v == value, value: v),
      ],
    );
    if (picked == null) return;
    onPick(picked is _Any ? null : picked as T);
  }

  PopupMenuItem<Object> _item(String label, int? count, bool on, {Object? value}) => PopupMenuItem<Object>(
    value: value ?? const _Any(),
    height: 38,
    child: SizedBox(
      width: 180,
      child: Row(
        children: [
          SizedBox(width: 22, child: on ? Icon(Icons.check_rounded, size: 16, color: VyseColors.accent) : null),
          Expanded(
            child: ownText(label, style: TextStyle(fontSize: 13.5, fontWeight: on ? FontWeight.w700 : FontWeight.w500)),
          ),
          if (count != null) ownText('$count', style: const TextStyle(fontSize: 12.5, color: VyseDark.textFaint)),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: () => _open(context),
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      height: 34,
      padding: EdgeInsetsDirectional.fromSTEB(icon == null ? 13 : 10, 0, 9, 0),
      decoration: Look.box(
        borderRadius: BorderRadius.circular(12),
        color: active ? Colors.white.withValues(alpha: hovered ? .18 : .13) : Colors.white.withValues(alpha: hovered ? .08 : .04),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 16, color: active ? VyseDark.text : VyseDark.textDim), const SizedBox(width: 6)],
          ownText(
            label,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: active ? VyseDark.text : VyseDark.textDim),
          ),
          const SizedBox(width: 3),
          Icon(Icons.expand_more_rounded, size: 17, color: active ? VyseDark.text : VyseDark.textFaint),
        ],
      ),
    ),
  );
}

class _Any {
  const _Any();
}

class _ClearButton extends StatelessWidget {
  const _ClearButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, _) => SizedBox(
      height: 34,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Text(
            tr('Clear'),
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: hovered ? VyseDark.text : VyseColors.accent),
          ),
        ),
      ),
    ),
  );
}

/// One source: its addon's logo, the description as the addon wrote it, and the template's badges
/// underneath.
/// Where a source that is a link goes: VyseTV (a Stremio link), YouTube, the browser (on a TV, a
/// phone), or nowhere: a message from the addon.
class _Opens extends StatelessWidget {
  const _Opens({required this.link, this.notice = false});
  final String link;
  final bool notice;

  @override
  Widget build(BuildContext context) {
    final tv = PlatformDetector.isTV() || LinuxTv.isTv || AppleTv.isTv;
    final youTube = link.contains('youtube.com/') || link.contains('youtu.be/');
    final where = notice
        ? tr('A message from the addon, not a source')
        : StremioLink.parse(link) != null
        ? tr('Opens in VyseTV')
        : (youTube && !LinuxTv.isTv && !AppleTv.isTv ? tr('Opens on YouTube') : (tv ? tr('Opens on your phone (QR code)') : tr('Opens in your browser')));
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(notice ? Icons.info_outline_rounded : Icons.open_in_new_rounded, size: 14, color: VyseColors.accent),
        const SizedBox(width: 6),
        Flexible(
          child: ownText(where, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: VyseColors.accent)),
        ),
      ],
    );
  }
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({required this.stream, required this.phone, required this.onTap, this.playing = false, this.onReportBad, this.trustKind = StreamTrustKind.movie});
  final AddonStream stream;
  final bool phone;
  final VoidCallback onTap;
  final bool playing; // the one on screen now (in the player's overlay)
  final VoidCallback? onReportBad;
  final StreamTrustKind trustKind;

  static Widget get _now => Text(
    tr('NOW PLAYING'),
    style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: tracking(1.2), color: VyseColors.accent),
  );

  @override
  Widget build(BuildContext context) {
    final s = stream;
    // a release name is one long word: it may break at its dots ("…REMUX.DV.HDR.HEVC.TrueHD…")
    final description = s.usenet ? [for (final l in s.description.split('\n')) l.contains(' ') ? l : l.replaceAll('.', '.​')].join('\n') : s.description;
    final bad = ReportedBadStreams.isBad(s);
    final trust = evaluateStreamTrust(
      kind: trustKind,
      sizeBytes: parseHumanSizeBytes(s.description),
      height: switch (s.quality) {
        '4K' => 2160,
        '1440p' => 1440,
        '1080p' => 1080,
        '720p' => 720,
        '480p' => 480,
        _ => 0,
      },
      releaseGroup: extractReleaseGroup(s.release ?? ''),
      isCam: s.isCam,
    );
    // a Usenet release: how it went before (AVAILABLE, UNAVAILABLE, an episode of the same
    // upload that failed or played), a season pack, a full disc, before the template's badges
    final badges = [
      if (bad) _tagBadge(tr('Reported bad'), 0xFFDC3545),
      if (trust.level == StreamTrustLevel.stub) _tagBadge(tr('Stub'), 0xFFDC3545),
      if (trust.level == StreamTrustLevel.suspicious) _tagBadge(tr('Suspect'), 0xFFD97706),
      if (s.isCam) _tagBadge('CAM / TS', 0xFFFD7E14),
      if (s.usenet) for (final b in UsenetSearch.badgesOf(s)) _usenetBadge(b),
      ...s.badges,
    ];
    // The built-in Usenet source and bundled plugin streams lead with their individual source name.
    final headline = (s.usenet && s.addon.manifestUrl == Addon.usenet.manifestUrl && s.name.trim().isNotEmpty) ||
            (s.addon.plugins && s.name.trim().isNotEmpty)
        ? s.sourceName
        : null;
    // a torrent starts fetching its file list as soon as you point at it or press it
    void prepare() {
      if (s.torrent && !Debrid.active) Torrents.prepare(s.infoHash!, trackers: s.trackers, title: s.release);
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: MouseRegion(
        onEnter: (_) => prepare(),
        child: Listener(
          onPointerDown: (_) => prepare(),
          child: Pressable(
            onTap: onTap,
            builder: (context, hovered, pressed) => AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              padding: EdgeInsetsDirectional.fromSTEB(phone ? 14 : 18, 14, phone ? 14 : 16, 14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                color: pressed ? const Color(0x1FFFFFFF) : (hovered ? const Color(0x14FFFFFF) : const Color(0x0BFFFFFF)),
              ),
              child: phone
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (playing) ...[_now, const SizedBox(height: 8)],
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AddonLogo(addon: s.addon, size: 34, label: s.sourceName),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (headline != null) ...[ownText(headline, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: _headStyle), const SizedBox(height: 3)],
                                  if (description.isNotEmpty) ownText(description, maxLines: 7, overflow: TextOverflow.ellipsis, style: _descStyle),
                                  if (!s.playable) ...[SizedBox(height: description.isEmpty ? 0 : 8), _Opens(link: s.external!, notice: s.notice)],
                                ],
                              ),
                            ),
                            if (s.torrent && !AppSettings.hideCopyAndDownload.value) ...[const SizedBox(width: 6), _CopyMagnet(stream: s)],
                            if (onReportBad != null) ...[const SizedBox(width: 4), _FlagBad(bad: bad, onTap: onReportBad!)],
                          ],
                        ),
                        if (badges.isNotEmpty) ...[const SizedBox(height: 12), BadgeRow(badges: badges)],
                      ],
                    )
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AddonLogo(addon: s.addon, size: 44, label: s.sourceName),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (playing) ...[_now, const SizedBox(height: 6)],
                              if (headline != null) ...[ownText(headline, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: _headStyle), const SizedBox(height: 3)],
                              if (description.isNotEmpty) ownText(description, maxLines: 7, overflow: TextOverflow.ellipsis, style: _descStyle),
                              if (!s.playable) ...[SizedBox(height: description.isEmpty ? 0 : 8), _Opens(link: s.external!, notice: s.notice)],
                              if (badges.isNotEmpty) ...[SizedBox(height: description.isEmpty ? 0 : 12), BadgeRow(badges: badges)],
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        AnimatedOpacity(
                          duration: const Duration(milliseconds: 140),
                          opacity: hovered || bad ? 1 : 0,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (onReportBad != null) ...[_FlagBad(bad: bad, onTap: onReportBad!), const SizedBox(width: 6)],
                              if (s.torrent && !AppSettings.hideCopyAndDownload.value) ...[_CopyMagnet(stream: s), const SizedBox(width: 6)],
                              const Padding(
                                padding: EdgeInsets.only(top: 2),
                                child: Icon(Icons.play_arrow_rounded, size: 22, color: VyseDark.text),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }

  static const _descStyle = TextStyle(fontSize: 13, height: 1.5, color: Color(0xFFB4B9D2));
  static const _headStyle = TextStyle(fontSize: 14, height: 1.4, fontWeight: FontWeight.w700, color: VyseDark.text);

  static final _never = RegExp(r'(?!)');

  static SourceBadge _tagBadge(String label, int color) => SourceBadge(
    id: 'flag:$label',
    group: 'flag',
    name: label,
    pattern: _never,
    tag: color,
    text: 0xFFFFFFFF,
  );

  /// A Usenet badge as a text tag, white on its own colour.
  static SourceBadge _usenetBadge(UsenetBadge b) => SourceBadge(
    id: 'usenet:${b.text}',
    group: 'usenet',
    name: b.text,
    pattern: _never,
    tag: switch (b.kind) {
      UsenetBadgeKind.available => 0xFF198754,
      UsenetBadgeKind.unavailable => 0xFF6C757D,
      UsenetBadgeKind.failed => 0xFFFD7E14,
      UsenetBadgeKind.played => 0xFF0AA2C0,
      UsenetBadgeKind.pack => 0xFF6F42C1,
      UsenetBadgeKind.other => 0xFF0B5ED7,
    },
    text: 0xFFFFFFFF,
  );
}

/// Marks a stream as wrong title or broken file so it moves down and is skipped in autoplay.
class _FlagBad extends StatelessWidget {
  const _FlagBad({required this.bad, required this.onTap});
  final bool bad;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: bad ? tr('Clear bad source flag') : tr('Report wrong title / bad file'),
    onPressed: onTap,
    icon: Icon(bad ? Icons.flag_rounded : Icons.outlined_flag_rounded),
    iconSize: 18,
    color: bad ? const Color(0xFFFF6B6B) : VyseDark.textDim,
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints.tightFor(width: 28, height: 28),
  );
}

/// Copies a torrent source's magnet link, for opening it in another app.
class _CopyMagnet extends StatelessWidget {
  const _CopyMagnet({required this.stream});
  final AddonStream stream;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tr('Copy magnet link'),
    onPressed: () {
      Clipboard.setData(ClipboardData(text: Torrents.magnet(stream.infoHash!, trackers: stream.trackers, title: stream.release)));
      showToast(context, Text(tr('Magnet link copied'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.link_rounded);
    },
    icon: const Icon(Icons.link_rounded),
    iconSize: 18,
    color: VyseDark.textDim,
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints.tightFor(width: 28, height: 28),
  );
}

/// The addon's own logo (or its source's first letter when it has none), named in a tooltip.
class AddonLogo extends StatelessWidget {
  const AddonLogo({super.key, required this.addon, required this.size, this.label});
  final Addon addon;
  final double size;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final display = (label != null && label!.trim().isNotEmpty) ? label!.trim() : addon.name;
    final letter = Container(
      color: const Color(0x1FFFFFFF),
      alignment: Alignment.center,
      child: ownText(
        display.isEmpty ? '?' : display.characters.first.toUpperCase(),
        style: TextStyle(fontSize: size * .42, fontWeight: FontWeight.w800, color: VyseDark.textDim),
      ),
    );
    return Tooltip(
      message: display,
      waitDuration: tooltipWait(const Duration(milliseconds: 400)),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size * .24),
        child: SizedBox.square(
          dimension: size,
          child: (addon.plugins || addon.logo == null)
              ? letter
              : CachedNetworkImage(
                  imageUrl: addon.logo!,
                  fit: BoxFit.cover,
                  memCacheWidth: (size * 3).round(),
                  placeholder: (_, _) => const ColoredBox(color: Color(0x14FFFFFF)),
                  errorWidget: (_, _, _) => letter,
                ),
        ),
      ),
    );
  }
}

/// The badges, as their images at one height (or as text tags, for badges without one).
class BadgeRow extends StatelessWidget {
  const BadgeRow({super.key, required this.badges, this.height = 19});
  final List<SourceBadge> badges;
  final double height;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 7,
    runSpacing: 7,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [for (final b in badges) _BadgeView(badge: b, height: height)],
  );
}

class _BadgeView extends StatelessWidget {
  const _BadgeView({required this.badge, required this.height});
  final SourceBadge badge;
  final double height;

  static String _plain(String s) => s.replaceAll(RegExp(r'[^\x20-\x7E]'), '').trim();

  @override
  Widget build(BuildContext context) {
    final b = badge;
    final tag = Container(
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        color: b.tag != null && (b.tag! >> 24) > 0 ? Color(b.tag!) : const Color(0x1AFFFFFF),
      ),
      // (as wide as its words: a tag in a row of badges doesn't take the row)
      child: Center(
        widthFactor: 1,
        child: ownText(
          _plain(b.name),
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w800,
            letterSpacing: tracking(.3),
            color: b.text != null && (b.text! >> 24) > 0 ? Color(b.text!) : VyseDark.textDim,
          ),
        ),
      ),
    );
    if (b.image == null) return tag;
    return Tooltip(
      message: _plain(b.name),
      waitDuration: tooltipWait(const Duration(milliseconds: 500)),
      child: CachedNetworkImage(
        imageUrl: b.image!,
        height: height,
        fit: BoxFit.contain,
        memCacheHeight: (height * 3).round(), // some are 2000 px wide; keep them light
        fadeInDuration: const Duration(milliseconds: 150),
        placeholder: (_, _) => SizedBox(height: height, width: height * 2),
        errorWidget: (_, _, _) => tag,
      ),
    );
  }
}

class _Primary extends StatelessWidget {
  const _Primary({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, pressed) => Squish(
      scale: pressed ? .97 : 1,
      duration: const Duration(milliseconds: 100),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        height: 42,
        padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 20, 0),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), color: hovered ? const Color(0xFFE6E7EE) : Colors.white),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.play_arrow_rounded, size: 22, color: Colors.black),
            const SizedBox(width: 6),
            ownText(
              label,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Colors.black),
            ),
          ],
        ),
      ),
    ),
  );
}

class _Secondary extends StatelessWidget {
  const _Secondary({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, pressed) => AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      alignment: Alignment.center,
      decoration: Look.box(
        borderRadius: BorderRadius.circular(14),
        color: Colors.white.withValues(alpha: hovered ? .16 : .09),
      ),
      child: ownText(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
    ),
  );
}

class _Note extends StatelessWidget {
  const _Note({required this.title, required this.text, required this.actions});
  final String title;
  final String text;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ownText(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        ownText(text, style: const TextStyle(fontSize: 13.5, color: VyseDark.textDim, height: 1.45)),
        const SizedBox(height: 16),
        Wrap(spacing: 10, runSpacing: 10, children: actions),
      ],
    ),
  );
}

/// A row-shaped placeholder that breathes while addons answer.
class _Skeleton extends StatefulWidget {
  const _Skeleton();

  @override
  State<_Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<_Skeleton> with SingleTickerProviderStateMixin {
  late final _c = Lean.loop(AnimationController(vsync: this, duration: const Duration(milliseconds: 1000)), reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (context, _) {
      final a = .04 + .03 * Curves.easeInOut.transform(_c.value);
      Widget bar(double w, double h) => Container(
        width: w,
        height: h,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(4),
          color: Colors.white.withValues(alpha: a),
        ),
      );
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), color: const Color(0x0BFFFFFF)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              bar(120, 13),
              const SizedBox(height: 10),
              bar(260, 10),
              const SizedBox(height: 7),
              bar(200, 10),
              const SizedBox(height: 12),
              bar(170, 17),
            ],
          ),
        ),
      );
    },
  );
}
