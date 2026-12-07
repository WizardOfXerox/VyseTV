import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/lan_sync/lan_handoff_router.dart' show LanHandoffRouter;
import '../../data/radio/radio_library.dart';
import '../../data/radio/radio_player.dart';
import '../../data/radio/radio_service.dart';
import '../../models/radio/radio_station.dart';
import '../../widgets/common.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import '../player/lan_handoff_sheet.dart' show showLanSwitchDeviceDialog;

/// Browse and listen to live global internet radio stations (SomaFM,
/// Radio Browser categories/search, Favorites, Recent history, and custom streams).
class RadioPage extends StatefulWidget {
  const RadioPage({super.key});

  @override
  State<RadioPage> createState() => _RadioPageState();
}

class _RadioPageState extends State<RadioPage> {
  final _scroll = ScrollController();
  final _searchCtrl = TextEditingController();

  RadioCategory _category = RadioCategory.featured;
  String _searchQuery = '';
  bool _loading = false;
  String? _error;
  List<RadioStation> _stations = const [];

  @override
  void initState() {
    super.initState();
    _loadCategory(_category);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadCategory(RadioCategory category, {bool forceRefresh = false}) async {
    setState(() {
      _category = category;
      _searchQuery = '';
      if (_searchCtrl.text.isNotEmpty) _searchCtrl.clear();
      _error = null;
      _loading = !_isLocalCategory(category);
    });

    if (_isLocalCategory(category)) return;

    try {
      final list = await RadioService.instance.browse(category, forceRefresh: forceRefresh);
      if (!mounted || _category != category || _searchQuery.isNotEmpty) return;
      setState(() {
        _stations = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || _category != category) return;
      setState(() {
        _error = 'Failed to load ${category.label} stations. Check internet connection and retry.';
        _loading = false;
      });
    }
  }

  Future<void> _runSearch(String raw) async {
    final q = raw.trim();
    if (q.isEmpty) {
      await _loadCategory(_category);
      return;
    }
    setState(() {
      _searchQuery = q;
      _loading = true;
      _error = null;
    });
    try {
      final results = await RadioService.instance.search(q);
      final customMatches = [
        for (final s in RadioLibrary.custom.value)
          if (s.name.toLowerCase().contains(q.toLowerCase()) ||
              s.genre.toLowerCase().contains(q.toLowerCase()))
            s,
      ];
      if (!mounted || _searchQuery != q) return;
      setState(() {
        _stations = RadioService.dedupeStations([...customMatches, ...results]);
        _loading = false;
      });
    } catch (e) {
      if (!mounted || _searchQuery != q) return;
      setState(() {
        _error = 'Search failed. Try another query or retry.';
        _loading = false;
      });
    }
  }

  bool _isLocalCategory(RadioCategory c) =>
      c == RadioCategory.favorites || c == RadioCategory.recents || c == RadioCategory.custom;

  List<RadioStation> _displayedStations() {
    if (_searchQuery.isNotEmpty) return _stations;
    return switch (_category) {
      RadioCategory.favorites => RadioLibrary.favorites.value,
      RadioCategory.recents => RadioLibrary.recents.value,
      RadioCategory.custom => RadioLibrary.custom.value,
      _ => _stations,
    };
  }

  Future<void> _showAddCustomDialog() async {
    final nameCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    final genreCtrl = TextEditingController();
    final logoCtrl = TextEditingController();

    final created = await showDialog<RadioStation>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: VyseColors.surfaceHi,
        title: const Text('Add Custom Radio Stream'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'Station Name', hintText: 'e.g. Nightride FM'),
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: 10),
              TextField(
                controller: urlCtrl,
                decoration: const InputDecoration(
                  labelText: 'Stream URL (.mp3, .aac, .m3u8, .pls)',
                  hintText: 'https://...',
                ),
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: 10),
              TextField(
                controller: genreCtrl,
                decoration: const InputDecoration(labelText: 'Genre (optional)', hintText: 'Synthwave'),
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: 10),
              TextField(
                controller: logoCtrl,
                decoration: const InputDecoration(labelText: 'Cover / Logo URL (optional)'),
                keyboardType: TextInputType.url,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final url = urlCtrl.text.trim();
              if (!url.startsWith('http://') && !url.startsWith('https://')) return;
              Navigator.of(ctx).pop(
                RadioStation.custom(
                  name: nameCtrl.text,
                  streamUrl: url,
                  genre: genreCtrl.text,
                  logoUrl: logoCtrl.text,
                ),
              );
            },
            child: const Text('Add & Save'),
          ),
        ],
      ),
    );

    nameCtrl.dispose();
    urlCtrl.dispose();
    genreCtrl.dispose();
    logoCtrl.dispose();

    if (created == null || !mounted) return;
    await RadioLibrary.addCustom(created);
    await RadioPlayer.instance.play(created, queue: RadioLibrary.custom.value);
    if (mounted) {
      setState(() => _category = RadioCategory.custom);
    }
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final padL = Layout.inset(context);
    final padR = pageRight(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 34);

    return Scaffold(
      backgroundColor: VyseColors.bg,
      body: Stack(
        children: [
          const Positioned(top: -120, right: -120, child: PageGlow()),
          ListenableBuilder(
            listenable: Listenable.merge([
              RadioPlayer.instance,
              RadioLibrary.favorites,
              RadioLibrary.recents,
              RadioLibrary.custom,
            ]),
            builder: (context, _) {
              final stations = _displayedStations();
              final player = RadioPlayer.instance;

              return PageScrollbar(
                controller: _scroll,
                child: CustomScrollView(
                  controller: _scroll,
                  slivers: [
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(padL, top, padR, 0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SectionHeader(
                              title: 'Radio',
                              subtitle: 'SomaFM ad-free channels, global Radio Browser stations & custom streams',
                              trailing: FilledButton.tonalIcon(
                                onPressed: _showAddCustomDialog,
                                icon: const Icon(Icons.add_rounded, size: 18),
                                label: const Text('Add Stream'),
                              ),
                            ),
                            const SizedBox(height: 18),
                            if (player.current != null) ...[
                              _RadioNowPlayingDeck(player: player),
                              const SizedBox(height: 18),
                            ],
                            VyseSearchField(
                              controller: _searchCtrl,
                              hint: 'Search stations, genres, countries (e.g. anime, jazz, Tokyo)...',
                              busy: _loading && _searchQuery.isNotEmpty,
                              onSubmit: _runSearch,
                            ),
                            const SizedBox(height: 14),
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (final cat in RadioCategory.values) ...[
                                    FilterChipPill(
                                      label: _chipLabel(cat),
                                      selected: _searchQuery.isEmpty && _category == cat,
                                      tab: true,
                                      onTap: () => _loadCategory(cat),
                                    ),
                                    const SizedBox(width: 8),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(height: 18),
                            if (_searchQuery.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'Results for "$_searchQuery" (${stations.length})',
                                        style: TextStyle(color: VyseColors.textDim, fontSize: 13, fontWeight: FontWeight.w600),
                                      ),
                                    ),
                                    TextButton(
                                      onPressed: () => _loadCategory(_category),
                                      child: const Text('Clear'),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (_loading)
                      const SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (_error != null)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: EmptyState(
                          icon: Icons.radio_rounded,
                          title: 'Could not reach stations',
                          body: _error!,
                          action: (
                            'Retry',
                            () => _searchQuery.isNotEmpty
                                ? _runSearch(_searchQuery)
                                : _loadCategory(_category, forceRefresh: true),
                          ),
                        ),
                      )
                    else if (stations.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: EmptyState(
                          icon: Icons.radio_outlined,
                          title: _emptyTitle(),
                          body: _emptySubtitle(),
                          action: _category == RadioCategory.custom
                              ? ('Add Custom Stream', _showAddCustomDialog)
                              : null,
                        ),
                      )
                    else
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(padL, 0, padR, pageBottom(context)),
                        sliver: SliverGrid(
                          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: phone ? 460 : 380,
                            mainAxisExtent: 92,
                            mainAxisSpacing: 12,
                            crossAxisSpacing: 12,
                          ),
                          delegate: SliverChildBuilderDelegate(
                            (context, i) {
                              final st = stations[i];
                              final active = player.current?.id == st.id;
                              return _RadioStationTile(
                                station: st,
                                active: active,
                                playing: active && (player.playing || player.loading),
                                liveTrack: active ? player.liveTrack : null,
                                favorite: RadioLibrary.isFavorite(st.id),
                                onTap: () {
                                  if (active) {
                                    player.toggle();
                                  } else {
                                    player.play(st, queue: stations);
                                  }
                                },
                                onToggleFavorite: () => RadioLibrary.toggleFavorite(st),
                                onRemoveCustom: st.isCustom ? () => RadioLibrary.removeCustom(st.id) : null,
                              );
                            },
                            childCount: stations.length,
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  String _chipLabel(RadioCategory cat) => switch (cat) {
        RadioCategory.favorites when RadioLibrary.favorites.value.isNotEmpty =>
          '${cat.label} (${RadioLibrary.favorites.value.length})',
        RadioCategory.recents when RadioLibrary.recents.value.isNotEmpty =>
          '${cat.label} (${RadioLibrary.recents.value.length})',
        RadioCategory.custom when RadioLibrary.custom.value.isNotEmpty =>
          '${cat.label} (${RadioLibrary.custom.value.length})',
        _ => cat.label,
      };

  String _emptyTitle() => switch (_category) {
        RadioCategory.favorites => 'No favorite stations yet',
        RadioCategory.recents => 'No recently played stations',
        RadioCategory.custom => 'No custom streams saved',
        _ => 'No matching stations found',
      };

  String _emptySubtitle() => switch (_category) {
        RadioCategory.favorites => 'Tap the star on any station to pin it here across your profile.',
        RadioCategory.recents => 'Stations you tune into will appear here for quick access.',
        RadioCategory.custom => 'Add any direct Shoutcast, Icecast, MP3, AAC, HLS (.m3u8), or .pls URL.',
        _ => 'Try a broader keyword or switch genre tabs.',
      };
}

class _RadioNowPlayingDeck extends StatelessWidget {
  const _RadioNowPlayingDeck({required this.player});
  final RadioPlayer player;

  @override
  Widget build(BuildContext context) {
    final st = player.current!;
    final phone = Layout.isPhone(context);
    final fav = RadioLibrary.isFavorite(st.id);
    final track = player.error ?? (player.liveTrack?.trim().isNotEmpty == true ? player.liveTrack!.trim() : st.subtitle);

    return Glass(
      radius: 18,
      opacity: .72,
      borderColor: VyseColors.accent.withValues(alpha: .45),
      child: Padding(
        padding: EdgeInsets.all(phone ? 12 : 16),
        child: Row(
          children: [
            _StationArt(url: st.displayArt, size: phone ? 54 : 64, radius: 12),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(999),
                          color: (player.playing ? Colors.redAccent : VyseColors.textDim).withValues(alpha: .18),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: player.error != null
                                    ? VyseColors.alert
                                    : (player.playing ? Colors.redAccent : VyseColors.textDim),
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              player.loading
                                  ? 'CONNECTING'
                                  : (player.playing ? 'LIVE' : 'PAUSED'),
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                letterSpacing: .6,
                                color: player.playing ? Colors.redAccent : VyseColors.textDim,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          st.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    track,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: player.error != null ? VyseColors.alert : VyseColors.textDim,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            IconButton(
              tooltip: 'Previous Station',
              onPressed: player.hasPrev ? player.previous : null,
              icon: const Icon(Icons.skip_previous_rounded),
            ),
            player.loading || player.buffering
                ? SizedBox.square(
                    dimension: 40,
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: CircularProgressIndicator(strokeWidth: 2, color: VyseColors.accent),
                    ),
                  )
                : IconButton(
                    tooltip: player.playing ? 'Pause' : 'Play',
                    onPressed: player.toggle,
                    icon: Icon(player.playing ? Icons.pause_circle_filled_rounded : Icons.play_circle_filled_rounded),
                    iconSize: 34,
                    color: VyseColors.accent,
                  ),
            IconButton(
              tooltip: 'Next Station',
              onPressed: player.hasNext ? player.next : null,
              icon: const Icon(Icons.skip_next_rounded),
            ),
            if (!phone) ...[
              PopupMenuButton<Duration?>(
                tooltip: player.sleeping ? 'Sleep timer active' : 'Sleep timer',
                icon: Icon(
                  player.sleeping ? Icons.bedtime_rounded : Icons.bedtime_outlined,
                  color: player.sleeping ? VyseColors.accent : VyseColors.textDim,
                  size: 20,
                ),
                onSelected: player.setSleep,
                itemBuilder: (_) => const [
                  PopupMenuItem(value: Duration(minutes: 15), child: Text('Stop in 15 min')),
                  PopupMenuItem(value: Duration(minutes: 30), child: Text('Stop in 30 min')),
                  PopupMenuItem(value: Duration(minutes: 60), child: Text('Stop in 1 hour')),
                  PopupMenuItem(value: null, child: Text('Turn off sleep timer')),
                ],
              ),
              IconButton(
                tooltip: fav ? 'Remove favorite' : 'Favorite',
                onPressed: () => RadioLibrary.toggleFavorite(st),
                icon: Icon(fav ? Icons.star_rounded : Icons.star_outline_rounded),
                color: fav ? Colors.amberAccent : VyseColors.textDim,
                iconSize: 21,
              ),
            ],
            IconButton(
              tooltip: 'Switch device',
              onPressed: () => unawaited(
                showLanSwitchDeviceDialog(
                  context,
                  capturePayload: LanHandoffRouter.captureRadioPayload,
                ),
              ),
              icon: const Icon(Icons.devices_rounded, size: 20),
              color: VyseColors.textDim,
            ),
            IconButton(
              tooltip: 'Stop',
              onPressed: player.stop,
              icon: const Icon(Icons.close_rounded, size: 19),
              color: VyseColors.textFaint,
            ),
          ],
        ),
      ),
    );
  }
}

class _RadioStationTile extends StatelessWidget {
  const _RadioStationTile({
    required this.station,
    required this.active,
    required this.playing,
    required this.favorite,
    required this.onTap,
    required this.onToggleFavorite,
    this.liveTrack,
    this.onRemoveCustom,
  });

  final RadioStation station;
  final bool active;
  final bool playing;
  final bool favorite;
  final String? liveTrack;
  final VoidCallback onTap;
  final VoidCallback onToggleFavorite;
  final VoidCallback? onRemoveCustom;

  @override
  Widget build(BuildContext context) {
    final subtitle = (active && liveTrack != null && liveTrack!.trim().isNotEmpty)
        ? liveTrack!.trim()
        : (station.nowPlaying?.trim().isNotEmpty == true ? station.nowPlaying!.trim() : station.subtitle);

    return Pressable(
      onTap: onTap,
      builder: (context, hovered, _) => Glass(
        radius: 14,
        opacity: active ? .72 : (hovered ? .58 : .42),
        borderColor: active
            ? VyseColors.accent
            : (hovered ? VyseColors.strokeHi : VyseColors.stroke),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Stack(
                alignment: Alignment.center,
                children: [
                  _StationArt(url: station.displayArt, size: 54, radius: 10),
                  if (active)
                    Container(
                      width: 54,
                      height: 54,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        color: Colors.black.withValues(alpha: .46),
                      ),
                      child: Icon(
                        playing ? Icons.graphic_eq_rounded : Icons.play_arrow_rounded,
                        color: VyseColors.accent,
                        size: 26,
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      station.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: active ? VyseColors.accent : VyseColors.text,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: VyseColors.textDim),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      station.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10.5, color: VyseColors.textFaint),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: favorite ? 'Remove favorite' : 'Favorite station',
                onPressed: onToggleFavorite,
                icon: Icon(favorite ? Icons.star_rounded : Icons.star_outline_rounded, size: 20),
                color: favorite ? Colors.amberAccent : VyseColors.textFaint,
              ),
              if (onRemoveCustom != null)
                IconButton(
                  tooltip: 'Delete stream',
                  onPressed: onRemoveCustom,
                  icon: const Icon(Icons.delete_outline_rounded, size: 19),
                  color: VyseColors.textFaint,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StationArt extends StatelessWidget {
  const _StationArt({required this.url, required this.size, required this.radius});
  final String url;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        color: VyseColors.surfaceHi,
      ),
      child: Icon(Icons.radio_rounded, color: VyseColors.textDim, size: size * .48),
    );
    if (url.trim().isEmpty) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Container(
        width: size,
        height: size,
        color: VyseColors.surfaceHi,
        child: NetImage(url: url, fit: BoxFit.cover, fallback: Icons.radio_rounded, decodeWidth: (size * 3).round()),
      ),
    );
  }
}
