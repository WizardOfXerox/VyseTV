import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/playback/audio_focus.dart';
import '../../data/reels/reel_sources.dart';
import '../../data/reels/reels_library.dart';
import '../../models/reels/reel_item.dart';
import '../../mpv/mpv.dart';
import '../../widgets/common.dart' show Pressable;
import '../../widgets/section_chrome.dart' show NetImage;

/// Vertical short-video Reels feed powered by curated HTTP/JS feeds (Coub, Sakugabooru,
/// PeerTube Shorts, and user JS plugins) and VyseTV's shared native `mpv`/ExoPlayer surface.
class ReelsPage extends StatefulWidget {
  const ReelsPage({super.key});

  @override
  State<ReelsPage> createState() => _ReelsPageState();
}

class _ReelsPageState extends State<ReelsPage> with WidgetsBindingObserver {
  final _pageCtrl = PageController();
  final _focusNode = FocusNode(debugLabel: 'reels-player');
  late final Player _player = Player();
  final _subs = <StreamSubscription<Object?>>[];

  List<ReelSource> _sources = ReelSources.builtIn;
  late ReelSource _source = _sources.first;
  String? _category;
  String _searchQuery = '';
  String? _creatorFilter;

  final _items = <ReelItem>[];
  final _seenIds = <String>{};
  final _resolvedCache = <String, ReelItem>{};
  final _resolving = <String, Future<ReelItem>>{};
  final _prefetchedPosters = <String>{};
  int _page = 1;
  String? _cursor;
  bool _hasMore = true;
  bool _loadingFeed = true;
  String? _feedError;
  int _feedGen = 0;

  int _activeIndex = 0;
  int _openGen = 0;
  bool _pausedByUser = false;
  bool _playing = false;
  bool _showLikeHeart = false;
  Timer? _heartTimer;
  Timer? _swipeDebounce;
  DateTime? _lastTapAt;

  bool? _appliedLoop;
  bool? _appliedFill;
  double? _appliedVol;
  double? _appliedRate;

  // Fine-grained notifiers eliminate full-page 60Hz rebuilds during playback & swipe gestures.
  final _posN = ValueNotifier<Duration>(Duration.zero);
  final _durN = ValueNotifier<Duration>(Duration.zero);
  final _bufN = ValueNotifier<bool>(true);
  final _pausedN = ValueNotifier<bool>(false);
  final _playErrN = ValueNotifier<String?>(null);
  final _frameReadyIndexN = ValueNotifier<int>(-1);
  final _draggingN = ValueNotifier<bool>(false);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _warmStaticPlayerConfig();
    _subs
      ..add(_player.streams.buffering.listen((b) => _bufN.value = b))
      ..add(_player.streams.playing.listen((p) {
        _playing = p;
        if (p) _bufN.value = false;
      }))
      ..add(_player.streams.position.listen((pos) => _posN.value = pos))
      ..add(_player.streams.duration.listen((dur) => _durN.value = dur))
      ..add(_player.streams.error.listen((err) => _playErrN.value = err.message))
      ..add(_player.streams.playbackRestart.listen((_) {
        _frameReadyIndexN.value = _activeIndex;
        _bufN.value = false;
      }))
      ..add(_player.streams.completed.listen((done) {
        if (!done || !mounted) return;
        if (!ReelsSettings.current.value.loopClip && _activeIndex + 1 < _items.length) {
          _pageCtrl.nextPage(duration: const Duration(milliseconds: 240), curve: Curves.easeOutCubic);
        }
      }));
    _initSources();
  }

  void _warmStaticPlayerConfig() {
    unawaited(_player.setProperty('cache', 'yes').catchError((Object _) {}));
    unawaited(_player.setProperty('demuxer-max-bytes', '12MiB').catchError((Object _) {}));
    unawaited(_player.setProperty('demuxer-max-back-bytes', '4MiB').catchError((Object _) {}));
    unawaited(_player.setProperty('demuxer-readahead-secs', '6').catchError((Object _) {}));
    unawaited(_player.setProperty('cache-pause-initial', 'no').catchError((Object _) {}));
    unawaited(_player.setProperty('cache-pause-wait', '0.5').catchError((Object _) {}));
    unawaited(_player.setProperty('network-timeout', '8').catchError((Object _) {}));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _heartTimer?.cancel();
    _swipeDebounce?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    AudioFocus.release(this);
    _posN.dispose();
    _durN.dispose();
    _bufN.dispose();
    _pausedN.dispose();
    _playErrN.dispose();
    _frameReadyIndexN.dispose();
    _draggingN.dispose();
    _player.dispose();
    _pageCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      _pauseForFocusLoss();
    }
  }

  void _pauseForFocusLoss() {
    if (!mounted) return;
    _pausedByUser = true;
    _pausedN.value = true;
    unawaited(_player.pause());
  }

  Future<void> _initSources() async {
    final all = await ReelSources.all();
    if (!mounted) return;
    final lastId = ReelsSettings.current.value.lastSourceId;
    final initial = all.where((s) => s.id == lastId).firstOrNull ?? all.first;
    setState(() {
      _sources = all;
      _source = initial;
      _category = initial.categories.isNotEmpty ? initial.categories.first : null;
    });
    await _reloadFeed();
  }

  void _selectSource(ReelSource s) {
    if (_source.id == s.id && _creatorFilter == null && _searchQuery.isEmpty) return;
    unawaited(ReelsSettings.save(ReelsSettings.current.value.copyWith(lastSourceId: s.id)));
    setState(() {
      _source = s;
      _category = s.categories.isNotEmpty ? s.categories.first : null;
      _searchQuery = '';
      _creatorFilter = null;
    });
    _reloadFeed();
  }

  Future<void> _reloadFeed() async {
    final gen = ++_feedGen;
    _swipeDebounce?.cancel();
    _frameReadyIndexN.value = -1;
    _playErrN.value = null;
    _pausedN.value = false;
    setState(() {
      _items.clear();
      _seenIds.clear();
      _resolvedCache.clear();
      _resolving.clear();
      _prefetchedPosters.clear();
      _page = 1;
      _cursor = null;
      _hasMore = true;
      _loadingFeed = true;
      _feedError = null;
      _activeIndex = 0;
    });
    if (_pageCtrl.hasClients) _pageCtrl.jumpToPage(0);
    unawaited(_player.stop().catchError((Object _) {}));
    await _loadMore(gen);
    if (mounted && gen == _feedGen && _items.isNotEmpty) {
      unawaited(_openIndex(0));
    }
  }

  Future<void> _loadMore([int? explicitGen]) async {
    final gen = explicitGen ?? _feedGen;
    if (!_hasMore) return;
    try {
      final ReelFeedPage res;
      if (_creatorFilter != null && _creatorFilter!.isNotEmpty && _source.supportsCreatorFeed) {
        res = await _source.creatorFeed(creator: _creatorFilter!, page: _page, cursor: _cursor);
      } else if (_searchQuery.isNotEmpty && _source.supportsSearch) {
        res = await _source.searchFeed(query: _searchQuery, page: _page, cursor: _cursor, category: _category);
      } else {
        res = await _source.getFeed(page: _page, cursor: _cursor, category: _category);
      }
      if (!mounted || gen != _feedGen) return;
      final hidden = ReelsHidden.ids.value;
      final fresh = [
        for (final item in res.items)
          if (!hidden.contains(item.id) && _seenIds.add(item.id)) item,
      ];
      final startIdx = _items.length;
      setState(() {
        _items.addAll(fresh);
        _page++;
        _cursor = res.nextCursor;
        _hasMore = res.hasNextPage;
        _loadingFeed = false;
      });
      if (fresh.isNotEmpty) {
        _prefetchWindow(startIdx);
      }
    } catch (e) {
      if (!mounted || gen != _feedGen) return;
      setState(() {
        _feedError = '$e';
        _loadingFeed = false;
      });
    }
  }

  Future<ReelItem> _resolveCached(ReelItem item) {
    final cached = _resolvedCache[item.id];
    if (cached != null) return Future.value(cached);
    if (item.videoUrl.isNotEmpty) {
      _resolvedCache[item.id] = item;
      return Future.value(item);
    }
    return _resolving.putIfAbsent(item.id, () async {
      try {
        final resolved = await _source.resolvePlayable(item);
        _resolvedCache[item.id] = resolved;
        return resolved;
      } finally {
        _resolving.remove(item.id);
      }
    });
  }

  void _prefetchWindow(int centerIndex) {
    final decodeW = mounted ? NetImage.decodeWidthFor(context, MediaQuery.sizeOf(context).width) : null;
    for (var offset = 0; offset <= 3; offset++) {
      final idx = centerIndex + offset;
      if (idx < 0 || idx >= _items.length) continue;
      final it = _items[idx];
      if (it.posterUrl.isNotEmpty && _prefetchedPosters.add(it.posterUrl) && mounted) {
        final rawProvider = CachedNetworkImageProvider(
          it.posterUrl,
          headers: it.headers.isEmpty ? null : it.headers,
        );
        final ImageProvider sizedProvider = decodeW == null ? rawProvider : ResizeImage.resizeIfNeeded(decodeW, null, rawProvider);
        unawaited(precacheImage(sizedProvider, context).catchError((Object _) {}));
      }
      if (it.videoUrl.isEmpty && !_resolvedCache.containsKey(it.id)) {
        unawaited(
          _resolveCached(it).then((resolved) {
            if (mounted && idx < _items.length && _items[idx].id == resolved.id) {
              _items[idx] = resolved;
            }
          }).catchError((Object _) {}),
        );
      }
    }
  }

  void _onPageChanged(int i) {
    _activeIndex = i;
    _frameReadyIndexN.value = -1;
    _bufN.value = true;
    _playErrN.value = null;
    _pausedByUser = false;
    _pausedN.value = false;
    _posN.value = Duration.zero;
    _durN.value = Duration.zero;
    _prefetchWindow(i + 1);
    if (_hasMore && !_loadingFeed && i >= _items.length - 4) {
      unawaited(_loadMore());
    }
    _swipeDebounce?.cancel();
    _swipeDebounce = Timer(const Duration(milliseconds: 55), () {
      if (mounted && _activeIndex == i) {
        unawaited(_openIndex(i));
      }
    });
  }

  Future<void> _openIndex(int index) async {
    if (index < 0 || index >= _items.length) return;
    final gen = ++_openGen;
    _activeIndex = index;
    _pausedByUser = false;
    _pausedN.value = false;
    _bufN.value = true;
    _playErrN.value = null;
    _posN.value = Duration.zero;
    _durN.value = Duration.zero;
    if (_frameReadyIndexN.value != index) _frameReadyIndexN.value = -1;

    _prefetchWindow(index + 1);
    if (_hasMore && !_loadingFeed && index >= _items.length - 4) {
      unawaited(_loadMore());
    }

    var item = _items[index];
    try {
      item = await _resolveCached(item);
      if (!mounted || gen != _openGen) return;
      _items[index] = item;
      final settings = ReelsSettings.current.value;
      final url = item.preferredPlayUrl(preferHd: settings.preferHd);
      if (url.isEmpty) throw StateError('No playable stream URL');

      AudioFocus.claim(this, _pauseForFocusLoss);

      // Push delta playback options without blocking open() behind serial awaits.
      if (_appliedLoop != settings.loopClip) {
        _appliedLoop = settings.loopClip;
        unawaited(_player.setProperty('loop-file', settings.loopClip ? 'inf' : 'no').catchError((Object _) {}));
      }
      if (_appliedFill != settings.fillScreen) {
        _appliedFill = settings.fillScreen;
        unawaited(_player.setProperty('panscan', settings.fillScreen ? '1.0' : '0.0').catchError((Object _) {}));
      }
      final targetVol = settings.muted || !item.hasAudio ? 0.0 : 100.0;
      if (_appliedVol != targetVol) {
        _appliedVol = targetVol;
        unawaited(_player.setVolume(targetVol).catchError((Object _) {}));
      }
      if (_appliedRate != settings.playbackRate) {
        _appliedRate = settings.playbackRate;
        unawaited(_player.setRate(settings.playbackRate).catchError((Object _) {}));
      }

      await _player.open(
        Media(url, headers: item.headers.isEmpty ? null : item.headers),
        play: true,
      );
    } catch (e) {
      if (!mounted || gen != _openGen) return;
      _bufN.value = false;
      _playErrN.value = '$e';
    }
  }

  Future<void> _togglePlayPause() async {
    if (_pausedByUser || !_playing) {
      _pausedByUser = false;
      _pausedN.value = false;
      AudioFocus.claim(this, _pauseForFocusLoss);
      await _player.play();
    } else {
      _pausedByUser = true;
      _pausedN.value = true;
      await _player.pause();
    }
  }

  Future<void> _toggleMute() async {
    final next = ReelsSettings.current.value.copyWith(muted: !ReelsSettings.current.value.muted);
    await ReelsSettings.save(next);
    _appliedVol = next.muted ? 0.0 : 100.0;
    await _player.setVolume(_appliedVol!);
    if (mounted) setState(() {});
  }

  void _handleViewportTap(ReelItem item, bool active) {
    final now = DateTime.now();
    if (_lastTapAt != null && now.difference(_lastTapAt!) < const Duration(milliseconds: 260)) {
      _lastTapAt = null;
      _triggerDoubleTapLike(item);
      return;
    }
    _lastTapAt = now;
    if (active) unawaited(_togglePlayPause());
  }

  void _triggerDoubleTapLike(ReelItem item) {
    if (!ReelsFavorites.contains(item)) {
      unawaited(ReelsFavorites.toggle(item));
    }
    _heartTimer?.cancel();
    setState(() => _showLikeHeart = true);
    _heartTimer = Timer(const Duration(milliseconds: 650), () {
      if (mounted) setState(() => _showLikeHeart = false);
    });
  }

  void _hideCurrent(ReelItem item) {
    unawaited(ReelsHidden.hide(item.id));
    final idx = _activeIndex;
    setState(() => _items.removeAt(idx));
    if (_items.isEmpty) {
      _reloadFeed();
      return;
    }
    final nextIdx = idx >= _items.length ? _items.length - 1 : idx;
    unawaited(_openIndex(nextIdx));
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final k = event.logicalKey;
    if (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.pageDown) {
      if (_activeIndex + 1 < _items.length) {
        _pageCtrl.nextPage(duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.pageUp) {
      if (_activeIndex > 0) {
        _pageCtrl.previousPage(duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.space ||
        ((k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter) && _focusNode.hasPrimaryFocus)) {
      _togglePlayPause();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.keyM) {
      _toggleMute();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _openSearchDialog() {
    final ctrl = TextEditingController(text: _searchQuery);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: VyseColors.surface,
        title: Text('Search ${_source.name}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Enter tag, anime, creator, or keyword…'),
          onSubmitted: (v) {
            Navigator.pop(ctx);
            setState(() {
              _searchQuery = v.trim();
              _creatorFilter = null;
            });
            _reloadFeed();
          },
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              setState(() {
                _searchQuery = ctrl.text.trim();
                _creatorFilter = null;
              });
              _reloadFeed();
            },
            child: const Text('Search'),
          ),
        ],
      ),
    );
  }

  void _openLibrarySheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: VyseColors.surface,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.65,
        minChildSize: 0.35,
        maxChildSize: 0.9,
        builder: (_, sc) => DefaultTabController(
          length: 2,
          child: Column(children: [
            const TabBar(tabs: [Tab(text: 'Liked Reels'), Tab(text: 'Following')]),
            Expanded(
              child: TabBarView(children: [
                ValueListenableBuilder<List<ReelItem>>(
                  valueListenable: ReelsFavorites.items,
                  builder: (_, favs, _) {
                    if (favs.isEmpty) {
                      return Center(child: Text('Double-tap or Heart a reel to save it here.', style: TextStyle(color: VyseColors.textDim)));
                    }
                    return ListView.builder(
                      controller: sc,
                      itemCount: favs.length,
                      itemBuilder: (_, i) {
                        final item = favs[i];
                        return ListTile(
                          leading: ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: SizedBox(width: 48, height: 64, child: NetImage(url: item.posterUrl, fallback: Icons.play_circle_fill_rounded)),
                          ),
                          title: Text(item.title.isEmpty ? item.ownId : item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text('${item.sourceName}${item.creatorLabel.isEmpty ? '' : ' · @${item.creatorLabel}'}'),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline_rounded),
                            onPressed: () => ReelsFavorites.toggle(item),
                          ),
                          onTap: () {
                            Navigator.pop(ctx);
                            final matchedSource = _sources.where((s) => s.id == item.sourceId).firstOrNull ?? _source;
                            setState(() {
                              _source = matchedSource;
                              _items.insert(0, item);
                              _seenIds.add(item.id);
                              _activeIndex = 0;
                            });
                            if (_pageCtrl.hasClients) _pageCtrl.jumpToPage(0);
                            _openIndex(0);
                          },
                        );
                      },
                    );
                  },
                ),
                ValueListenableBuilder<List<ReelFollow>>(
                  valueListenable: ReelsFollows.items,
                  builder: (_, follows, _) {
                    if (follows.isEmpty) {
                      return Center(child: Text('Follow creators from any reel to jump to their clips.', style: TextStyle(color: VyseColors.textDim)));
                    }
                    return ListView.builder(
                      controller: sc,
                      itemCount: follows.length,
                      itemBuilder: (_, i) {
                        final f = follows[i];
                        return ListTile(
                          leading: const CircleAvatar(child: Icon(Icons.person_rounded)),
                          title: Text('@${f.displayName}'),
                          subtitle: Text(f.sourceId),
                          trailing: IconButton(
                            icon: const Icon(Icons.person_remove_outlined),
                            onPressed: () => ReelsFollows.toggle(f),
                          ),
                          onTap: () {
                            Navigator.pop(ctx);
                            final matchedSource = _sources.where((s) => s.id == f.sourceId).firstOrNull;
                            if (matchedSource != null) {
                              setState(() {
                                _source = matchedSource;
                                _creatorFilter = f.creatorId;
                                _searchQuery = '';
                              });
                              _reloadFeed();
                            }
                          },
                        );
                      },
                    );
                  },
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  void _openOptionsSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: VyseColors.surface,
      builder: (_) => ValueListenableBuilder<ReelsSettings>(
        valueListenable: ReelsSettings.current,
        builder: (context, s, _) => Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 28),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Reels Playback Settings', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Prefer HD streams'),
              value: s.preferHd,
              onChanged: (v) async {
                await ReelsSettings.save(s.copyWith(preferHd: v));
                if (_items.isNotEmpty) unawaited(_openIndex(_activeIndex));
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Loop current clip'),
              value: s.loopClip,
              onChanged: (v) async {
                await ReelsSettings.save(s.copyWith(loopClip: v));
                await _player.setProperty('loop-file', v ? 'inf' : 'no');
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Fill screen (crop edges)'),
              value: s.fillScreen,
              onChanged: (v) async {
                await ReelsSettings.save(s.copyWith(fillScreen: v));
                await _player.setProperty('panscan', v ? '1.0' : '0.0');
              },
            ),
            const SizedBox(height: 6),
            Row(children: [
              const Text('Speed', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(width: 12),
              for (final rate in const [0.75, 1.0, 1.25, 1.5, 2.0])
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text('${rate}x'),
                    selected: (s.playbackRate - rate).abs() < 0.05,
                    onSelected: (_) async {
                      await ReelsSettings.save(s.copyWith(playbackRate: rate));
                      await _player.setRate(rate);
                    },
                  ),
                ),
            ]),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final topPad = Layout.topChrome(context) + 8;
    final phone = Layout.isPhone(context);
    final bottomReserve = phone ? 92 + MediaQuery.paddingOf(context).bottom : 24.0;

    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _onKey,
      child: ColoredBox(
        color: Colors.transparent,
        child: Stack(children: [
          if (_loadingFeed && _items.isEmpty)
            const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
          else if (_feedError != null && _items.isEmpty)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.wifi_off_rounded, size: 42, color: Colors.white54),
                  const SizedBox(height: 12),
                  Text('Couldn\'t load ${_source.name}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  Text(_feedError!, textAlign: TextAlign.center, style: TextStyle(color: VyseColors.textDim, fontSize: 12.5)),
                  const SizedBox(height: 16),
                  FilledButton.icon(onPressed: _reloadFeed, icon: const Icon(Icons.refresh_rounded), label: const Text('Retry')),
                ]),
              ),
            )
          else if (_items.isEmpty)
            Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text('No clips matched this filter.', style: TextStyle(color: VyseColors.textDim)),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () {
                    setState(() {
                      _searchQuery = '';
                      _creatorFilter = null;
                    });
                    _reloadFeed();
                  },
                  child: const Text('Reset Feed'),
                ),
              ]),
            )
          else
            Stack(
              fit: StackFit.expand,
              children: [
                // Single stationary native video surface: avoids tearing/re-creating surfaces while swiping.
                Positioned.fill(
                  child: VyseVideo(player: _player, backgroundColor: Colors.transparent),
                ),
                ScrollConfiguration(
                  behavior: ScrollConfiguration.of(context).copyWith(
                    dragDevices: const {
                      PointerDeviceKind.touch,
                      PointerDeviceKind.mouse,
                      PointerDeviceKind.trackpad,
                      PointerDeviceKind.stylus,
                    },
                  ),
                  child: NotificationListener<ScrollNotification>(
                    onNotification: (n) {
                      if (n is ScrollStartNotification) {
                        _draggingN.value = true;
                      } else if (n is ScrollEndNotification) {
                        _draggingN.value = false;
                      }
                      return false;
                    },
                    child: PageView.builder(
                      controller: _pageCtrl,
                      scrollDirection: Axis.vertical,
                      allowImplicitScrolling: true,
                      physics: const PageScrollPhysics(parent: BouncingScrollPhysics()),
                      itemCount: _items.length,
                      onPageChanged: _onPageChanged,
                      itemBuilder: (context, i) => _buildReelViewport(_items[i], index: i, bottomReserve: bottomReserve),
                    ),
                  ),
                ),
              ],
            ),

          // Top selector bar (sources + categories + search + saved).
          Positioned(
            top: topPad,
            left: 12,
            right: 12,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                  child: SizedBox(
                    height: 36,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _sources.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (_, i) {
                        final s = _sources[i];
                        final selected = s.id == _source.id;
                        return Pressable(
                          focusRadius: 20,
                          onTap: () => _selectSource(s),
                          builder: (_, hovered, _) => AnimatedContainer(
                            duration: const Duration(milliseconds: 140),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(20),
                              color: selected
                                  ? Colors.white
                                  : Colors.black.withValues(alpha: hovered ? .72 : .52),
                              border: Border.all(color: selected ? Colors.white : Colors.white24),
                            ),
                            child: Text(
                              s.name,
                              style: TextStyle(
                                color: selected ? Colors.black : Colors.white,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (_source.supportsSearch)
                  _CircleHudButton(icon: Icons.search_rounded, tooltip: 'Search Reels', onTap: _openSearchDialog),
                const SizedBox(width: 6),
                _CircleHudButton(icon: Icons.bookmarks_outlined, tooltip: 'Saved & Following', onTap: _openLibrarySheet),
              ]),
              if (_creatorFilter != null || _searchQuery.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: InputChip(
                    label: Text(_creatorFilter != null ? 'Creator: @$_creatorFilter' : 'Search: "$_searchQuery"'),
                    onDeleted: () {
                      setState(() {
                        _creatorFilter = null;
                        _searchQuery = '';
                      });
                      _reloadFeed();
                    },
                  ),
                )
              else if (_source.categories.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: SizedBox(
                    height: 30,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _source.categories.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 6),
                      itemBuilder: (_, i) {
                        final cat = _source.categories[i];
                        final selected = cat == _category;
                        return Pressable(
                          focusRadius: 14,
                          onTap: () {
                            if (selected) return;
                            setState(() => _category = cat);
                            _reloadFeed();
                          },
                          builder: (_, hovered, _) => Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              color: selected
                                  ? VyseColors.accent
                                  : Colors.black.withValues(alpha: hovered ? .68 : .42),
                            ),
                            child: Text(
                              cat,
                              style: TextStyle(
                                color: selected ? Colors.black : Colors.white.withValues(alpha: .9),
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _buildReelViewport(ReelItem item, {required int index, required double bottomReserve}) {
    final active = index == _activeIndex;
    final decodeW = NetImage.decodeWidthFor(context, MediaQuery.sizeOf(context).width);

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => _handleViewportTap(item, active),
      child: Stack(fit: StackFit.expand, children: [
        // Poster backdrop slides smoothly at GPU speed during swipes and hides only once frame 1 arrives.
        ValueListenableBuilder<int>(
          valueListenable: _frameReadyIndexN,
          builder: (_, readyIdx, _) => ValueListenableBuilder<bool>(
            valueListenable: _draggingN,
            builder: (_, dragging, _) {
              final showVideo = active && !dragging && readyIdx == index;
              if (showVideo) return const SizedBox.shrink();
              return ColoredBox(
                color: Colors.black,
                child: item.posterUrl.isNotEmpty
                    ? NetImage(url: item.posterUrl, fit: BoxFit.contain, decodeWidth: decodeW, fallback: Icons.movie_creation_outlined)
                    : const SizedBox.shrink(),
              );
            },
          ),
        ),

        // Subtle bottom gradient scrim for legible metadata without opaque hole-blocking layers above video.
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: 220 + bottomReserve,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [Colors.black.withValues(alpha: .82), Colors.transparent],
                ),
              ),
            ),
          ),
        ),

        if (active)
          ValueListenableBuilder<bool>(
            valueListenable: _bufN,
            builder: (_, buffering, _) => ValueListenableBuilder<String?>(
              valueListenable: _playErrN,
              builder: (_, err, _) => buffering && err == null
                  ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white70))
                  : const SizedBox.shrink(),
            ),
          ),

        if (active)
          ValueListenableBuilder<bool>(
            valueListenable: _pausedN,
            builder: (_, paused, _) => ValueListenableBuilder<String?>(
              valueListenable: _playErrN,
              builder: (_, err, _) => paused && err == null
                  ? Center(
                      child: Container(
                        width: 64,
                        height: 64,
                        decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.black.withValues(alpha: .55)),
                        child: const Icon(Icons.play_arrow_rounded, size: 42, color: Colors.white),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ),

        if (active)
          ValueListenableBuilder<String?>(
            valueListenable: _playErrN,
            builder: (_, err, _) {
              if (err == null) return const SizedBox.shrink();
              return Center(
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 28),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), color: Colors.black87),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text('Playback error: $err', textAlign: TextAlign.center, style: const TextStyle(fontSize: 12.5)),
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: () => _openIndex(_activeIndex),
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Retry'),
                    ),
                  ]),
                ),
              );
            },
          ),

        if (active && _showLikeHeart)
          Center(
            child: Icon(Icons.favorite_rounded, size: 88, color: VyseColors.accent.withValues(alpha: .92)),
          ),

        // Right-side action column (Tadami-style: Like, Follow, Audio, Options, Open URL, Hide).
        Positioned(
          right: 12,
          bottom: bottomReserve + 18,
          child: Column(children: [
            ValueListenableBuilder<List<ReelItem>>(
              valueListenable: ReelsFavorites.items,
              builder: (_, _, _) {
                final fav = ReelsFavorites.contains(item);
                return _ActionPill(
                  icon: fav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  color: fav ? VyseColors.accent : Colors.white,
                  label: item.likesCount != null ? _compactNum(item.likesCount! + (fav ? 1 : 0)) : 'Like',
                  onTap: () => ReelsFavorites.toggle(item),
                );
              },
            ),
            if (item.author.isNotEmpty) ...[
              const SizedBox(height: 14),
              ValueListenableBuilder<List<ReelFollow>>(
                valueListenable: ReelsFollows.items,
                builder: (_, _, _) {
                  final following = ReelsFollows.isFollowing(item.sourceId, item.author);
                  return _ActionPill(
                    icon: following ? Icons.how_to_reg_rounded : Icons.person_add_alt_1_rounded,
                    color: following ? VyseColors.accent : Colors.white,
                    label: following ? 'Following' : 'Follow',
                    onTap: () => ReelsFollows.toggle(
                      ReelFollow(sourceId: item.sourceId, creatorId: item.author, displayName: item.creatorLabel),
                    ),
                  );
                },
              ),
            ],
            const SizedBox(height: 14),
            ValueListenableBuilder<ReelsSettings>(
              valueListenable: ReelsSettings.current,
              builder: (_, s, _) => _ActionPill(
                icon: !item.hasAudio || s.muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                label: !item.hasAudio ? 'Silent' : (s.muted ? 'Muted' : 'Sound'),
                onTap: item.hasAudio ? _toggleMute : null,
              ),
            ),
            const SizedBox(height: 14),
            _ActionPill(icon: Icons.tune_rounded, label: 'Options', onTap: _openOptionsSheet),
            if (item.webUrl != null) ...[
              const SizedBox(height: 14),
              _ActionPill(
                icon: Icons.open_in_new_rounded,
                label: 'Source',
                onTap: () => unawaited(launchUrl(Uri.parse(item.webUrl!), mode: LaunchMode.externalApplication)),
              ),
            ],
            const SizedBox(height: 14),
            _ActionPill(
              icon: Icons.visibility_off_outlined,
              label: 'Hide',
              onTap: () => _hideCurrent(item),
            ),
          ]),
        ),

        // Bottom caption, clickable creator & tags, and slim seek bar.
        Positioned(
          left: 14,
          right: 78,
          bottom: bottomReserve + 14,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            if (item.creatorLabel.isNotEmpty)
              Pressable(
                focusRadius: 8,
                onTap: _source.supportsCreatorFeed && item.author.isNotEmpty
                    ? () {
                        setState(() {
                          _creatorFilter = item.author;
                          _searchQuery = '';
                        });
                        _reloadFeed();
                      }
                    : null,
                builder: (_, _, _) => Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(
                    '@${item.creatorLabel}',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: Colors.white),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), color: Colors.white24),
                    child: Text(item.sourceName, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600)),
                  ),
                ]),
              ),
            if (item.title.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  item.title,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13.5, color: Colors.white, height: 1.3),
                ),
              ),
            if (item.tags.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final tag in item.tags.take(4))
                      Pressable(
                        focusRadius: 6,
                        onTap: _source.supportsSearch
                            ? () {
                                setState(() {
                                  _searchQuery = tag;
                                  _creatorFilter = null;
                                });
                                _reloadFeed();
                              }
                            : null,
                        builder: (_, _, _) => Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
                          child: Text(
                            '#$tag',
                            style: TextStyle(fontSize: 12, color: VyseColors.accent, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            if (active)
              ValueListenableBuilder<Duration>(
                valueListenable: _durN,
                builder: (_, dur, _) {
                  if (dur.inMilliseconds <= 0) return const SizedBox.shrink();
                  final maxMs = dur.inMilliseconds.toDouble();
                  return ValueListenableBuilder<Duration>(
                    valueListenable: _posN,
                    builder: (_, pos, _) {
                      final posMs = pos.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();
                      return Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 2.5,
                            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                            overlayShape: SliderComponentShape.noOverlay,
                          ),
                          child: Slider(
                            value: posMs,
                            min: 0,
                            max: maxMs,
                            activeColor: VyseColors.accent,
                            inactiveColor: Colors.white24,
                            onChanged: (v) => unawaited(_player.seek(Duration(milliseconds: v.round()))),
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
          ]),
        ),
      ]),
    );
  }
}

class _CircleHudButton extends StatelessWidget {
  const _CircleHudButton({required this.icon, required this.tooltip, required this.onTap});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      tooltip: tooltip,
      focusRadius: 18,
      onTap: onTap,
      builder: (_, hovered, _) => Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.black.withValues(alpha: hovered ? .74 : .52),
          border: Border.all(color: Colors.white24),
        ),
        child: Icon(icon, size: 19, color: Colors.white),
      ),
    );
  }
}

class _ActionPill extends StatelessWidget {
  const _ActionPill({required this.icon, required this.label, this.onTap, this.color = Colors.white});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      focusRadius: 22,
      onTap: onTap,
      builder: (_, hovered, _) => Column(children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.black.withValues(alpha: hovered ? .68 : .46),
            border: Border.all(color: Colors.white24),
          ),
          child: Icon(icon, color: color, size: 22),
        ),
        const SizedBox(height: 3),
        Text(
          label,
          style: const TextStyle(fontSize: 11, color: Colors.white, fontWeight: FontWeight.w600, shadows: [Shadow(blurRadius: 4)]),
        ),
      ]),
    );
  }
}

String _compactNum(int n) {
  if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1)}M';
  if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}K';
  return '$n';
}
