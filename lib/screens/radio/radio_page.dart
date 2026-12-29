import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/radio/radio_library.dart';
import '../../data/radio/radio_player.dart';
import '../../data/radio/radio_service.dart';
import '../../dpad/dpad_traversal.dart' show DpadRail;
import '../../models/radio/radio_station.dart';
import '../../widgets/common.dart';
import '../../widgets/cover_deck.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import '../../widgets/ambient.dart';
import '../../widgets/liquid.dart';
import '../../core/look.dart';

/// Live internet radio: SomaFM's channels, Radio Browser's stations by genre, a search of
/// both, and your favorites, recent stations and own streams. The station playing sits at the
/// top with its controls.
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
      _loading = !_isLocal(category);
    });
    if (_isLocal(category)) return;
    try {
      final list = await RadioService.instance.browse(category, forceRefresh: forceRefresh);
      if (!mounted || _category != category || _searchQuery.isNotEmpty) return;
      setState(() {
        _stations = list;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || _category != category) return;
      setState(() {
        _error = tr("{label} didn't load. Check your connection and try again.", {'label': category.label});
        _loading = false;
      });
    }
  }

  Future<void> _runSearch(String raw) async {
    final q = raw.trim();
    if (q.isEmpty) return _loadCategory(_category);
    setState(() {
      _searchQuery = q;
      _loading = true;
      _error = null;
    });
    try {
      final results = await RadioService.instance.search(q);
      final lower = q.toLowerCase();
      final mine = [
        for (final s in RadioLibrary.custom.value)
          if (s.name.toLowerCase().contains(lower) || s.genre.toLowerCase().contains(lower)) s,
      ];
      if (!mounted || _searchQuery != q) return;
      setState(() {
        _stations = RadioService.dedupeStations([...mine, ...results]);
        _loading = false;
      });
    } catch (_) {
      if (!mounted || _searchQuery != q) return;
      setState(() {
        _error = tr('The search failed. Try another word, or try again.');
        _loading = false;
      });
    }
  }

  static bool _isLocal(RadioCategory c) => c == RadioCategory.favorites || c == RadioCategory.recents || c == RadioCategory.custom;

  List<RadioStation> _shown() {
    if (_searchQuery.isNotEmpty) return _stations;
    return switch (_category) {
      RadioCategory.favorites => RadioLibrary.favorites.value,
      RadioCategory.recents => RadioLibrary.recents.value,
      RadioCategory.custom => RadioLibrary.custom.value,
      _ => _stations,
    };
  }

  Future<void> _addStream() async {
    final created = await showVyseDialog<RadioStation>(context: context, builder: (_) => const _AddStreamDialog());
    if (created == null || !mounted) return;
    await RadioLibrary.addCustom(created);
    await RadioPlayer.instance.play(created, queue: RadioLibrary.custom.value);
    if (mounted) await _loadCategory(RadioCategory.custom);
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 34);

    return ColoredBox(
      color: Ambient.base(context),
      child: Stack(children: [
        const PositionedDirectional(top: -220, end: -160, child: PageGlow()),
        PageScrollbar(
          controller: _scroll,
          child: CustomScrollView(controller: _scroll, slivers: [
            SliverPadding(
              padding: EdgeInsetsDirectional.fromSTEB(inset, top, right, 18),
              sliver: SliverToBoxAdapter(
                child: SectionHeader(
                  title: tr('Radio'),
                  subtitle: tr('Live stations from around the world, SomaFM and your own streams'),
                  trailing: PillButton(label: phone ? tr('Add') : tr('Add a stream'), icon: Icons.add_rounded, onTap: _addStream),
                ),
              ),
            ),
            // the station playing, with its controls (only this part follows the player)
            SliverToBoxAdapter(
              child: ListenableBuilder(
                listenable: RadioPlayer.instance,
                builder: (context, _) {
                  final player = RadioPlayer.instance;
                  if (player.current == null) return const SizedBox.shrink();
                  return Padding(
                    padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 18),
                    child: _NowPlaying(player: player),
                  );
                },
              ),
            ),
            SliverPadding(
              padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 14),
              sliver: SliverToBoxAdapter(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 620),
                    child: VyseSearchField(
                      controller: _searchCtrl,
                      hint: tr('Search stations, genres or places'),
                      busy: _loading && _searchQuery.isNotEmpty,
                      onSubmit: _runSearch,
                    ),
                  ),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: ListenableBuilder(
                listenable: Listenable.merge([RadioLibrary.favorites, RadioLibrary.recents, RadioLibrary.custom]),
                builder: (context, _) => SizedBox(
                  height: 34,
                  child: DpadRail(
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: EdgeInsetsDirectional.only(start: inset, end: right),
                      itemCount: RadioCategory.values.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (_, i) {
                        final cat = RadioCategory.values[i];
                        return FilterChipPill(
                          label: _chipLabel(cat),
                          selected: _searchQuery.isEmpty && _category == cat,
                          tab: true,
                          onTap: () => _loadCategory(cat),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
            if (_searchQuery.isNotEmpty)
              SliverPadding(
                padding: EdgeInsetsDirectional.fromSTEB(inset, 18, right, 0),
                sliver: SliverToBoxAdapter(
                  child: Row(children: [
                    Flexible(
                      child: ownText(
                        _loading ? tr('Searching for "{searchQuery}"…', {'searchQuery': _searchQuery}) : tr('Results for "{searchQuery}"', {'searchQuery': _searchQuery}),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(width: 12),
                    FilterChipPill(label: tr('Clear'), icon: Icons.close_rounded, selected: false, onTap: () => _loadCategory(_category)),
                  ]),
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 22)),
            ..._stationSlivers(inset, right, phone),
          ]),
        ),
      ]),
    );
  }

  List<Widget> _stationSlivers(double inset, double right, bool phone) {
    if (_loading) {
      return [
        SliverPadding(
          padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 0),
          sliver: SliverGrid.builder(
            gridDelegate: _grid(phone),
            itemCount: 9,
            itemBuilder: (_, _) => const Shimmer(child: SkeletonBox(width: double.infinity, height: 84, radius: 14)),
          ),
        ),
      ];
    }
    if (_error != null) {
      return [
        SliverToBoxAdapter(
          child: Column(children: [
            EmptyState(icon: Icons.wifi_off_rounded, title: tr("Couldn't reach the stations"), body: _error!),
            PillButton(
              label: tr('Try again'),
              icon: Icons.refresh_rounded,
              onTap: () => _searchQuery.isNotEmpty ? _runSearch(_searchQuery) : _loadCategory(_category, forceRefresh: true),
            ),
          ]),
        ),
      ];
    }
    return [
      ListenableBuilder(
        listenable: Listenable.merge([RadioPlayer.instance, RadioLibrary.favorites, RadioLibrary.recents, RadioLibrary.custom]),
        builder: (context, _) {
          final stations = _shown();
          if (stations.isEmpty) {
            return SliverToBoxAdapter(
              child: Column(children: [
                EmptyState(icon: Icons.radio_outlined, title: _emptyTitle(), body: _emptyBody()),
                if (_category == RadioCategory.custom && _searchQuery.isEmpty)
                  PillButton(label: tr('Add a stream'), icon: Icons.add_rounded, primary: true, onTap: _addStream),
              ]),
            );
          }
          final player = RadioPlayer.instance;
          // Featured opens with a deck of stations; what plays is over it already
          final lead = _searchQuery.isEmpty && _category == RadioCategory.featured && player.current == null && stations.length >= 12;
          return SliverMainAxisGroup(slivers: [
            if (lead)
              SliverPadding(
                padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, phone ? 26 : 36),
                sliver: SliverToBoxAdapter(
                  child: CoverDeck(
                    aspect: 1,
                    items: [
                      for (final s in stations.take(CoverDeck.most))
                        DeckItem(
                          id: s.id,
                          title: s.name,
                          cover: s.displayArt,
                          kicker: tr('On air'),
                          meta: s.subtitle,
                          action: tr('Listen'),
                          fallback: Icons.radio_rounded,
                          onOpen: () => player.play(s, queue: stations),
                        ),
                    ],
                  ),
                ),
              ),
            SliverPadding(
            padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, pageBottom(context)),
            sliver: SliverGrid.builder(
              gridDelegate: _grid(phone),
              itemCount: stations.length,
              itemBuilder: (context, i) {
                final st = stations[i];
                final active = player.current?.id == st.id;
                return _StationTile(
                  station: st,
                  active: active,
                  playing: active && (player.playing || player.loading),
                  liveTrack: active ? player.liveTrack : null,
                  favorite: RadioLibrary.isFavorite(st.id),
                  onTap: () => active ? player.toggle() : player.play(st, queue: stations),
                  onFavorite: () => RadioLibrary.toggleFavorite(st),
                  onRemove: st.isCustom ? () => RadioLibrary.removeCustom(st.id) : null,
                );
              },
            ),
          )]);
        },
      ),
    ];
  }

  static SliverGridDelegate _grid(bool phone) => SliverGridDelegateWithMaxCrossAxisExtent(
    maxCrossAxisExtent: phone ? 460 : 400,
    mainAxisExtent: 84,
    mainAxisSpacing: 10,
    crossAxisSpacing: 10,
  );

  String _chipLabel(RadioCategory cat) {
    final n = switch (cat) {
      RadioCategory.favorites => RadioLibrary.favorites.value.length,
      RadioCategory.recents => RadioLibrary.recents.value.length,
      RadioCategory.custom => RadioLibrary.custom.value.length,
      _ => 0,
    };
    return n > 0 ? '${cat.label} · $n' : cat.label;
  }

  String _emptyTitle() => _searchQuery.isNotEmpty
      ? tr('No stations for "{searchQuery}"', {'searchQuery': _searchQuery})
      : switch (_category) {
          RadioCategory.favorites => tr('No favorite stations yet'),
          RadioCategory.recents => tr('Nothing played yet'),
          RadioCategory.custom => tr('No streams of your own yet'),
          _ => tr('No stations here'),
        };

  String _emptyBody() => _searchQuery.isNotEmpty
      ? tr('Try a broader word, a genre or a city.')
      : switch (_category) {
          RadioCategory.favorites => tr('Press the star on a station (or hold OK on it) to keep it here.'),
          RadioCategory.recents => tr('The stations you play show up here.'),
          RadioCategory.custom => tr('Add the link of any Shoutcast, Icecast, MP3, AAC, HLS (.m3u8) or .pls stream.'),
          _ => tr('Try another category, or search.'),
        };
}

/// The station playing: its art, name and song, and its controls in one row (a phone puts
/// the controls on a line of their own).
class _NowPlaying extends StatelessWidget {
  const _NowPlaying({required this.player});
  final RadioPlayer player;

  /// The sleep timer goes round: off, 15 minutes, 30, an hour, off.
  void _cycleSleep() {
    final at = player.sleepAt;
    if (at == null) return player.setSleep(const Duration(minutes: 15));
    final left = at.difference(DateTime.now());
    if (left <= const Duration(minutes: 15)) return player.setSleep(const Duration(minutes: 30));
    if (left <= const Duration(minutes: 30)) return player.setSleep(const Duration(minutes: 60));
    player.setSleep(null);
  }

  @override
  Widget build(BuildContext context) {
    final st = player.current!;
    final phone = Layout.isPhone(context);
    final fav = RadioLibrary.isFavorite(st.id);
    final live = player.liveTrack?.trim() ?? '';
    final line = player.error ?? (live.isNotEmpty ? live : st.subtitle);
    final state = player.error != null
        ? ('OFF AIR', VyseColors.alert)
        : player.loading || player.buffering
        ? ('TUNING', VyseColors.textDim)
        : player.playing
        ? ('LIVE', const Color(0xFFFF5A5F))
        : ('PAUSED', VyseColors.textDim);
    final left = player.sleepAt?.difference(DateTime.now());

    final about = Row(children: [
      _StationArt(url: st.displayArt, size: phone ? 52 : 60, radius: 12),
      const SizedBox(width: 14),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(999), color: state.$2.withValues(alpha: .16)),
              child: ownText(state.$1, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: tracking(.6), color: state.$2)),
            ),
            const SizedBox(width: 8),
            Expanded(child: ownText(st.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800))),
          ]),
          const SizedBox(height: 5),
          ownText(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: player.error != null ? VyseColors.alert : VyseColors.textDim)),
        ]),
      ),
    ]);

    final controls = DpadRail(
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        LeftToRight(child: Row(mainAxisSize: MainAxisSize.min, children: [_RoundButton(icon: Icons.skip_previous_rounded, label: tr('Previous station'), onTap: player.hasPrev ? player.previous : null),
        const SizedBox(width: 4),
        _RoundButton(
          icon: player.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
          label: player.playing ? tr('Pause') : tr('Play'),
          big: true,
          busy: player.loading || player.buffering,
          onTap: player.toggle,
        ),
        const SizedBox(width: 4),
        _RoundButton(icon: Icons.skip_next_rounded, label: tr('Next station'), onTap: player.hasNext ? player.next : null)])),
        const SizedBox(width: 10),
        _RoundButton(
          icon: fav ? Icons.star_rounded : Icons.star_outline_rounded,
          label: fav ? tr('Remove from favorites') : tr('Add to favorites'),
          lit: fav,
          onTap: () => RadioLibrary.toggleFavorite(st),
        ),
        _RoundButton(
          icon: player.sleeping ? Icons.bedtime_rounded : Icons.bedtime_outlined,
          label: left == null ? tr('Sleep timer (15, 30, 60 minutes)') : trn((left.inSeconds / 60).ceil(), 'Stops in {n} min', 'Stops in {n} min'),
          lit: player.sleeping,
          onTap: _cycleSleep,
        ),
        _RoundButton(icon: Icons.close_rounded, label: tr('Stop'), onTap: player.stop),
      ]),
    );

    return Container(
      padding: EdgeInsets.all(phone ? 12 : 14),
      decoration: BoxDecoration(
        color: VyseColors.surface,
        borderRadius: BorderRadius.circular(22),
      ),
      child: phone
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              about,
              const SizedBox(height: 10),
              Align(alignment: AlignmentDirectional.centerStart, child: FittedBox(fit: BoxFit.scaleDown, child: controls)),
            ])
          : Row(children: [
              Expanded(child: about),
              const SizedBox(width: 12),
              controls,
            ]),
    );
  }
}

/// A round button of the station playing. Without [onTap] it is dimmed and a D-pad passes
/// over it.
class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.label, required this.onTap, this.big = false, this.lit = false, this.busy = false});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool big, lit, busy;

  @override
  Widget build(BuildContext context) {
    final size = big ? 48.0 : 40.0;
    return Pressable(
      tooltip: label,
      onTap: onTap,
      builder: (context, hovered, pressed) => Squish(
        scale: pressed ? .92 : 1,
        duration: const Duration(milliseconds: 120),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: size,
          height: size,
          decoration: Look.box(
            shape: BoxShape.circle,
            color: big ? VyseColors.accent.withValues(alpha: hovered ? 1 : .9) : VyseColors.ink.withValues(alpha: hovered ? .16 : 0),
          ),
          child: Center(
            child: busy
                ? SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2, color: big ? VyseColors.onAccent : VyseColors.accent))
                : Icon(
                    icon,
                    size: big ? 26 : 21,
                    color: big
                        ? VyseColors.onAccent
                        : onTap == null
                        ? VyseColors.textFaint.withValues(alpha: .5)
                        : (lit ? VyseColors.accent : VyseColors.textSoft),
                  ),
          ),
        ),
      ),
    );
  }
}

/// A station: press it to play (or pause the one playing). The star beside it keeps it in
/// Favorites (Right from the station reaches it), and a stream of your own has a remove too.
class _StationTile extends StatelessWidget {
  const _StationTile({
    required this.station,
    required this.active,
    required this.playing,
    required this.favorite,
    required this.onTap,
    required this.onFavorite,
    this.liveTrack,
    this.onRemove,
  });

  final RadioStation station;
  final bool active;
  final bool playing;
  final bool favorite;
  final String? liveTrack;
  final VoidCallback onTap;
  final VoidCallback onFavorite;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final live = active && (liveTrack?.trim().isNotEmpty ?? false)
        ? liveTrack!.trim()
        : (station.nowPlaying?.trim().isNotEmpty == true ? station.nowPlaying!.trim() : null);
    return Pressable(
      onTap: onTap,
      // holding OK does what the star does
      onLongPress: onFavorite,
      focusRadius: 14,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 6, 10),
        decoration: BoxDecoration(
          color: active || hovered ? VyseColors.surfaceHi : VyseColors.surface,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(children: [
          Stack(alignment: Alignment.center, children: [
            _StationArt(url: station.displayArt, size: 56, radius: 10),
            if (active)
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), color: Colors.black.withValues(alpha: .5)),
                child: Icon(playing ? Icons.graphic_eq_rounded : Icons.play_arrow_rounded, color: VyseColors.accent, size: 26),
              ),
          ]),
          const SizedBox(width: 12),
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              ownText(
                station.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: active ? VyseColors.accent : VyseColors.text),
              ),
              const SizedBox(height: 3),
              ownText(live ?? station.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: VyseColors.textDim)),
              if (live != null) ...[
                const SizedBox(height: 2),
                ownText(station.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: VyseColors.textFaint)),
              ],
            ]),
          ),
          _SmallIcon(
            icon: favorite ? Icons.star_rounded : Icons.star_outline_rounded,
            label: favorite ? tr('Remove from favorites') : tr('Add to favorites'),
            color: favorite ? VyseColors.accent : VyseColors.textFaint,
            onTap: onFavorite,
          ),
          if (onRemove != null) _SmallIcon(icon: Icons.delete_outline_rounded, label: tr('Remove this stream'), color: VyseColors.textFaint, onTap: onRemove!),
        ]),
      ),
    );
  }
}

/// A small round button inside a station's tile.
class _SmallIcon extends StatelessWidget {
  const _SmallIcon({required this.icon, required this.label, required this.color, required this.onTap});
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: label,
    onTap: onTap,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      width: 36,
      height: 36,
      decoration: Look.box(shape: BoxShape.circle, color: VyseColors.ink.withValues(alpha: hovered ? .14 : 0)),
      child: Icon(icon, size: 19, color: hovered ? VyseColors.text : color),
    ),
  );
}

class _StationArt extends StatelessWidget {
  const _StationArt({required this.url, required this.size, required this.radius});
  final String url;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: Container(
      width: size,
      height: size,
      color: VyseColors.ink.withValues(alpha: .06),
      child: url.trim().isEmpty
          ? Icon(Icons.radio_rounded, color: VyseColors.textDim, size: size * .46)
          : NetImage(url: url, fit: BoxFit.cover, fallback: Icons.radio_rounded, decodeWidth: (size * 3).round()),
    ),
  );
}

/// A stream of your own: its link (and a name, genre and picture if you like).
class _AddStreamDialog extends StatefulWidget {
  const _AddStreamDialog();

  @override
  State<_AddStreamDialog> createState() => _AddStreamDialogState();
}

class _AddStreamDialogState extends State<_AddStreamDialog> {
  final _name = TextEditingController();
  final _url = TextEditingController();
  final _genre = TextEditingController();
  final _logo = TextEditingController();
  String? _urlError;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _genre.dispose();
    _logo.dispose();
    super.dispose();
  }

  void _add() {
    final url = _url.text.trim();
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      setState(() => _urlError = tr('A stream link starts with http:// or https://'));
      return;
    }
    Navigator.of(context).pop(RadioStation.custom(name: _name.text, streamUrl: url, genre: _genre.text, logoUrl: _logo.text));
  }

  InputDecoration _field(String label, {String? hint, String? error}) => InputDecoration(
    labelText: label,
    hintText: hint,
    errorText: error,
    hintStyle: TextStyle(color: VyseColors.textFaint, fontSize: 14),
  );

  @override
  Widget build(BuildContext context) => VyseAlertDialog(
    backgroundColor: VyseColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    title: Text(tr('Add a stream'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
    content: SizedBox(
      width: 400,
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: _url,
            keyboardType: TextInputType.url,
            autocorrect: false,
            textInputAction: TextInputAction.next,
            cursorColor: VyseColors.accent,
            onChanged: (_) {
              if (_urlError != null) setState(() => _urlError = null);
            },
            decoration: _field(tr('Stream link'), hint: 'https://… (.mp3, .aac, .m3u8, .pls)', error: _urlError),
          ),
          const SizedBox(height: 10),
          TextField(controller: _name, textInputAction: TextInputAction.next, cursorColor: VyseColors.accent, decoration: _field(tr('Name'), hint: 'Nightride FM')),
          const SizedBox(height: 10),
          TextField(controller: _genre, textInputAction: TextInputAction.next, cursorColor: VyseColors.accent, decoration: _field(tr('Genre (if you like)'), hint: 'Synthwave')),
          const SizedBox(height: 10),
          TextField(
            controller: _logo,
            keyboardType: TextInputType.url,
            autocorrect: false,
            cursorColor: VyseColors.accent,
            onSubmitted: (_) => _add(),
            decoration: _field(tr('Picture link (if you like)')),
          ),
        ]),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Cancel'))),
      TextButton(onPressed: _add, child: Text(tr('Add and play'), style: const TextStyle(fontWeight: FontWeight.w700))),
    ],
  );
}
