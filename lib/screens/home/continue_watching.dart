import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../core/baked_gradient.dart';
import '../../core/layout.dart';
import '../../core/look.dart';
import '../../core/nav.dart' show openDetails;
import '../../core/theme.dart';
import '../../core/tv_theme.dart';
import '../../data/anime/anime_dubs.dart';
import '../../data/anime/anime_links.dart';
import '../../data/app_settings.dart';
import '../../data/catalog/meta_addons.dart';
import '../../data/catalog/tmdb.dart';
import '../../data/playback/watch_progress.dart';
import '../player/player_page.dart';
import '../../dpad/dpad_reveal.dart';
import '../../dpad/dpad_traversal.dart';
import '../../widgets/ambient.dart';
import '../../widgets/common.dart';
import '../../widgets/dub_widgets.dart';
import '../../widgets/media_rows.dart' show CardName, ShelfHeader, coverWidth, decodeWidth, tvRowGap, tvRowRoom;
import '../../widgets/section_chrome.dart' show NetImage;
import '../../widgets/tv.dart' show TvCard;
import '../../widgets/watched_marks.dart';
import 'up_next.dart';
import '../../core/interface_scale.dart' show InterfaceScale;
import '../../core/lang.dart';
import '../../widgets/liquid.dart';
import '../../widgets/in_language.dart';

/// What Continue watching can be split by (Settings > Appearance > Home).
enum ContinueKind {
  films('Films'),
  series('Series'),
  anime('Anime');

  const ContinueKind(this._label);
  final String _label;
  String get label => tr(_label);

  /// (TMDB's copy of an anime is one too)
  bool has(Media m) => this == (AnimeLinks.isAnime(m) ? anime : (m.isTv ? series : films));
}

/// "Continue watching": what's half watched, newest first, and shows whose episode was watched to
/// the end, with the next one when it's out ("Up next"). Hidden when there's nothing.
class ContinueWatchingRow extends StatefulWidget {
  const ContinueWatchingRow({super.key, this.posterWidth, this.scale = 1, this.logos = true, this.names = false, this.only});

  /// Only titles of this kind, with its name in the header; null: everything. The anime row has
  /// the Sub / Dub switch beside it.
  final ContinueKind? only;

  /// Poster cards this wide instead of wide ones (Settings > Appearance > Home: Posters).
  final double? posterWidth;

  /// The wide cards' size, times their usual one.
  final double scale;

  /// The wide cards show the title's logo art; false: its name.
  final bool logos;

  /// Poster cards have the title's name under them.
  final bool names;

  @override
  State<ContinueWatchingRow> createState() => _ContinueWatchingRowState();
}

class _ContinueWatchingRowState extends State<ContinueWatchingRow> {
  final _scroll = ScrollController();

  /// The episode each Up next card showed last: a card whose episode was just marked watched
  /// keeps its place (and the ring) while the one after it is found.
  final _shown = <String, PlayerEpisode>{};

  @override
  void initState() {
    super.initState();
    // shows watched to the end: the episode after, asked for where it isn't known yet
    WatchProgress.entries.addListener(_lookUp);
    AnimeLinks.changes.addListener(_lookUp);
    _lookUp();
  }

  void _lookUp() {
    final all = WatchProgress.entries.value;
    UpNext.lookUp(all);
    // (nothing is asked for who watches no anime)
    if (all.any((e) => AnimeLinks.could(e.media))) unawaited(AnimeLinks.load());
    if (all.any((e) => AnimeLinks.isAnime(e.media))) unawaited(AnimeDubs.load());
  }

  @override
  void dispose() {
    WatchProgress.entries.removeListener(_lookUp);
    AnimeLinks.changes.removeListener(_lookUp);
    _scroll.dispose();
    super.dispose();
  }

  void _page(int dir) {
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    final target = (p.pixels + dir * p.viewportDimension * .8).clamp(0.0, p.maxScrollExtent);
    _scroll.animateTo(target, duration: const Duration(milliseconds: 600), curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<WatchEntry>>(
    valueListenable: WatchProgress.entries,
    builder: (context, all, _) => ListenableBuilder(
      listenable: Listenable.merge([UpNext.answered, AnimeDubs.data, AnimeLinks.changes, AppSettings.animeAudio]),
      builder: (context, _) => _row(context, all),
    ),
  );

  Widget _row(BuildContext context, List<WatchEntry> all) {
    final entries = <({WatchEntry entry, PlayerEpisode? next})>[];
    final shown = <String, PlayerEpisode>{};
    // anime whose next episode is out, but not in English yet
    final waiting = <({WatchEntry entry, PlayerEpisode next, DubWait dub})>[];
    final only = widget.only;
    // an anime watched from TV Shows as well as from Anime is there twice: the newest is shown
    final had = <int>{};
    for (final e in all) {
      if (only != null && !only.has(e.media)) continue;
      if (!e.blank) {
        final title = AnimeLinks.of(e.media, season: e.season, episode: e.episode);
        if (title != null && !had.add(title.id)) continue;
      }
      if (e.inContinue) {
        entries.add((entry: e, next: null));
        continue;
      }
      final next = UpNext.of(e) ?? (UpNext.asking(e) ? _shown[e.media.key] : null);
      if (next == null) {
        if (UpNext.waiting(e) case final w?) waiting.add((entry: e, next: w.next, dub: w.dub));
        continue;
      }
      entries.add((entry: e, next: next));
      shown[e.media.key] = next;
    }
    _shown
      ..clear()
      ..addAll(shown);
    // (the anime row stays while something waits for its dub: the switch to Sub is in its header)
    final waits = only == ContinueKind.anime && waiting.isNotEmpty;
    final held = waits && entries.isEmpty;
    if (entries.isEmpty && !held) return const SizedBox.shrink();
    final phone = Layout.isPhone(context);
    final tv = tvLook;
    final poster = widget.posterWidth;
    // (a TV writes the title under every card: no name of its own under a poster)
    final named = poster != null && widget.names && !tv;
    final w = poster ?? (phone ? 256.0 : (tv ? 260.0 : 336.0)) * widget.scale;
    // a TV: the TV look's card, the title and where you are written under the picture
    final h = (poster != null ? poster * 1.5 + (named ? CardName.height : 0) : w * 9 / 16) + (tv ? TvCard.textHeight(context, subtitle: true) : 0);
    final room = tv ? tvRowRoom(h) : 6.0;
    return DpadRevealBlock(
      child: Padding(
      padding: EdgeInsets.only(bottom: phone ? 30 : (tv ? 30 : 42)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ShelfHeader(
          title: only == null ? tr('Continue watching') : '${tr('Continue watching')} · ${only.label}',
          titleWidget: only != ContinueKind.anime || tvLook
              ? null
              : Row(children: [
                  Flexible(child: ownText('${tr('Continue watching')} · ${only!.label}', maxLines: 1, overflow: TextOverflow.ellipsis)),
                  const SizedBox(width: 12),
                  const SubDubSwitch(small: true),
                ]),
          onPrev: phone || entries.length < 3 ? null : () => _page(-1),
          onNext: phone || entries.length < 3 ? null : () => _page(1),
        ),
        if (!held)
        SizedBox(
          height: h + room * 2,
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context).copyWith(
              dragDevices: {PointerDeviceKind.touch, PointerDeviceKind.mouse, PointerDeviceKind.trackpad, PointerDeviceKind.stylus},
            ),
            child: DpadRail(
              child: ListView.separated(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              padding: EdgeInsetsDirectional.fromSTEB(Layout.inset(context), room, phone ? 16 : 40, room),
              itemCount: entries.length,
              separatorBuilder: (_, _) => SizedBox(width: tv ? tvRowGap : 14),
              itemBuilder: (context, i) => SizedBox(
                width: w,
                child: FadeSlideIn(
                  key: ValueKey(entries[i].entry.media.key),
                  delay: Duration(milliseconds: 35 * (i < 8 ? i : 8)),
                  offset: 10,
                  child: _ResumeCard(entry: entries[i].entry, next: entries[i].next, phone: phone, poster: poster != null, logo: widget.logos, named: named),
                ),
              ),
            ),
            ),
          ),
        ),
        if (waits)
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(Layout.inset(context), held ? 6 : 10, phone ? 16 : 40, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final w in waiting.take(4))
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: ownText(
                    '${w.entry.media.shown}  ·  ${dubWaitText(w.next.number, w.dub)}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: VyseColors.textDim),
                  ),
                ),
            ]),
          ),
      ]),
      ),
    );
  }
}

String _left(Duration d) {
  final m = (d.inSeconds / 60).ceil();
  if (m <= 1) return tr('Almost done');
  if (m < 60) return trn(m, '{n} min left', '{n} min left');
  final rest = m % 60;
  return rest == 0 ? tr('{n} h left', {'n': m ~/ 60}) : trn(m ~/ 60, '{n} h {rest} min left', '{n} h {rest} min left', {'rest': rest});
}

/// Backdrop and logo; a ring-shaped play button that shows how far in you are, and a glowing
/// line along the bottom. Hover offers to mark it watched or drop it from the row; a long press,
/// a right click or holding OK offers the same in a menu. With [next] (Up next), it is that
/// episode's card: played from the start, and the one marked watched.
class _ResumeCard extends StatefulWidget {
  const _ResumeCard({required this.entry, required this.phone, this.next, this.poster = false, this.logo = true, this.named = false});
  final WatchEntry entry;
  final bool phone;

  /// A poster card: the poster, where you are on it, and no title art (the poster has it).
  final bool poster;

  /// A wide card shows the title's logo art; false: its name.
  final bool logo;

  /// A poster card has the title's name and where you are under it.
  final bool named;

  /// The episode after the one [entry] finished.
  final PlayerEpisode? next;

  @override
  State<_ResumeCard> createState() => _ResumeCardState();
}

class _ResumeCardState extends State<_ResumeCard> {
  static final _artRefreshed = <String>{};
  late final Future<String?> _logo = HomeFeed.instance.logo(widget.entry.media);

  @override
  void initState() {
    super.initState();
    _repairAddonArt();
  }

  @override
  void didUpdateWidget(_ResumeCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entry.media.key != widget.entry.media.key) _repairAddonArt();
  }

  void _repairAddonArt() {
    final m = widget.entry.media;
    if (!m.isAddon) return;
    if (m.backdropPath != null &&
        m.posterPath != null &&
        !MetaAddons.isPlaceholderArt(m.backdropPath) &&
        !MetaAddons.isPlaceholderArt(m.posterPath)) {
      return;
    }
    if (!_artRefreshed.add(m.key)) return;
    MetaAddons.meta(m).then((meta) {
      if (meta.media.backdropPath != null || meta.media.posterPath != null) {
        WatchProgress.refreshMedia(meta.media);
      }
    }, onError: (Object _) {
      _artRefreshed.remove(m.key);
    });
  }

  Widget _artImage(BuildContext context, String url, {int? memWidth, String? fallbackUrl}) => CachedNetworkImage(
    imageUrl: url,
    httpHeaders: NetImage.effectiveHeaders(url),
    fit: BoxFit.cover,
    memCacheWidth: memWidth,
    fadeInDuration: const Duration(milliseconds: 300),
    placeholder: (_, _) => ColoredBox(color: VyseColors.surface),
    errorWidget: (_, _, _) => fallbackUrl != null && fallbackUrl != url
        ? CachedNetworkImage(
            imageUrl: fallbackUrl,
            httpHeaders: NetImage.effectiveHeaders(fallbackUrl),
            fit: BoxFit.cover,
            memCacheWidth: memWidth,
            fadeInDuration: const Duration(milliseconds: 220),
            placeholder: (_, _) => ColoredBox(color: VyseColors.surface),
            errorWidget: (_, _, _) => ColoredBox(color: VyseColors.surface),
          )
        : ColoredBox(color: VyseColors.surface),
  );

  /// The name, not the logo art (Settings > Appearance > Home): never looked for.
  static final Future<String?> _noLogo = Future.value();

  void _play() {
    final e = widget.entry;
    openPlayer(
      context,
      e.media,
      again: true, // (Streaming mode off: on the source it played from last time)
      // (Up next: from its start; nothing of it was played)
      episode: widget.next ?? (e.season != null && e.episode != null ? PlayerEpisode(season: e.season!, number: e.episode!, name: e.episodeName) : null),
    );
  }

  // off this row only; it stays in History
  void _remove() => WatchProgress.dismiss(widget.entry.media);

  /// The episode (or film) it's on, watched: it leaves the row as if played to the end. Up next's
  /// episode: the card moves on to the one after it.
  void _watched() {
    final e = widget.entry;
    final next = widget.next;
    if (next != null) {
      setEpisodesWatched(context, e.media, [(season: next.season, number: next.number, name: next.name, runtime: next.runtime)], watched: true);
    } else if (e.season != null && e.episode != null) {
      setEpisodesWatched(context, e.media, [(season: e.season!, number: e.episode!, name: e.episodeName, runtime: null)], watched: true);
    } else {
      setFilmWatched(context, e.media, watched: true);
    }
  }

  Future<void> _menu([Offset? at]) async {
    final box = context.findRenderObject() as RenderBox?;
    final p = at ?? (box == null ? Offset.zero : box.localToGlobal(box.size.center(Offset.zero)));
    PopupMenuItem<String> item(String value, IconData icon, String label) => PopupMenuItem(
      value: value,
      height: 40,
      child: Row(
        children: [
          Icon(icon, size: 18, color: VyseColors.textDim),
          const SizedBox(width: 10),
          ownText(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        ],
      ),
    );
    final choice = await showVyseMenu<String>(
      context: context,
      // (on a phone, above the navbar)
      useRootNavigator: true,
      color: VyseColors.surfaceHi,
      position: RelativeRect.fromLTRB(InterfaceScale.inApp(p).dx, InterfaceScale.inApp(p).dy, InterfaceScale.inApp(p).dx, InterfaceScale.inApp(p).dy),
      items: [
        item('watched', Icons.check_circle_outline_rounded, tr('Mark as watched')),
        item('remove', Icons.close_rounded, tr('Remove from Continue watching')),
        item('details', Icons.info_outline_rounded, widget.entry.media.isTv ? tr('Go to show') : tr('Go to film')),
      ],
    );
    if (!mounted) return;
    switch (choice) {
      case 'details':
        unawaited(openDetails(context, widget.entry.media));
      case 'watched':
        _watched();
      case 'remove':
        _remove();
    }
  }

  @override
  Widget build(BuildContext context) => InLanguage(media: widget.entry.media, builder: _drawn);

  Widget _drawn(BuildContext context) {
    final e = widget.entry;
    final next = widget.next;
    final (season, episode, name) = next != null ? (next.season, next.number, next.name) : (e.season, e.episode, e.episodeName);
    final sub = season != null && episode != null
        ? '${episodeLabel(season, episode)}${name == null ? '' : '  $name'}'
        : (e.media.year ?? e.media.kind);
    final fraction = next != null ? 0.0 : e.fraction;
    final left = next != null ? tr('Up next') : _left(e.left);
    // the poster; a wide card's backdrop (anime or addon without a banner: their cover)
    final art = widget.poster
        ? (e.media.poster() ?? e.media.backdrop('w780'))
        : (e.media.backdrop('w780') ?? (e.media.anime || e.media.isAddon ? e.media.poster() : null));
    final fallbackArt = widget.poster ? e.media.backdrop('w780') : e.media.poster();
    // (a poster card with the backdrop instead: decoded wide enough to fill the card's height)
    final wideArt = widget.poster && e.media.poster() == null;
    return _card(context, e, sub: sub, left: left, art: art, fallbackArt: fallbackArt, wideArt: wideArt, fraction: fraction);
  }

  Widget _card(BuildContext context, WatchEntry e, {required String sub, required String left, required String? art, String? fallbackArt, required double fraction, bool wideArt = false}) {
    final phone = widget.phone;
    final poster = widget.poster;
    // (part of what is pressed, outside the card's outline)
    if (tvLook) return _tvCard(context, sub: sub, left: left, art: art, fallbackArt: fallbackArt, wideArt: wideArt, fraction: fraction);
    final below = widget.named ? CardName(title: e.media.shown, detail: sub) : null;
    return GestureDetector(
      onLongPressStart: (d) => _menu(d.globalPosition),
      onSecondaryTapUp: (d) => _menu(d.globalPosition),
      child: MouseRegion(
       onEnter: (_) => Ambient.lend(context, e.media.backdrop('w780') ?? art),
       onExit: (_) => Ambient.lend(context, null),
       child: Pressable(
        onTap: _play,
        // holding OK does what a long press does: the menu
        onLongPress: _menu,
        // (the ring goes round the card, not the name under it)
        focusInset: below == null ? EdgeInsets.zero : const EdgeInsets.only(bottom: CardName.height),
        builder: (context, hovered, pressed) => _withBelow(below, Squish(
          scale: pressed ? .98 : (hovered ? 1.02 : 1),
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: VyseColors.surface,
              borderRadius: BorderRadius.circular(poster ? Look.card : 22),
            ),
            child: Stack(fit: StackFit.expand, children: [
              // backdrop, drifting in a touch on hover
              AnimatedScale(
                scale: hovered ? 1.06 : 1,
                duration: const Duration(milliseconds: 600),
                curve: Curves.easeOutCubic,
                // (decoded at the size it is drawn, not the file's: an addon's backdrop can be 1080p)
                child: art == null
                    ? ColoredBox(color: VyseColors.surface)
                    : LayoutBuilder(
                        builder: (context, c) => _artImage(
                          context,
                          art,
                          memWidth: decodeWidth(context, coverWidth(c, wideArt ? 16 / 9 : 0)),
                          fallbackUrl: fallbackArt,
                        ),
                      ),
              ),
              // shade for the text (on a TV from a strip of itself, core/baked_gradient.dart)
              const GradientBox(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [Color(0xF2000000), Color(0x99000000), Color(0x00000000)],
                  stops: [0, .38, .75],
                ),
              ),
              // where you are, on a poster (its own art has the title)
              if (poster)
                Positioned(
                  left: 10,
                  right: 10,
                  bottom: 22,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    // (with its name under the card, this line is there)
                    if (!widget.named)
                      ownText(
                        sub,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5, height: 1.2, fontWeight: FontWeight.w600, color: Color(0xFFD2D2D8)),
                      ),
                    ownText(left, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, height: 1.25, fontWeight: FontWeight.w700, color: Colors.white)),
                  ]),
                )
              else
              // title art and where you are
              PositionedDirectional(
                start: 16,
                end: phone ? 62 : 16,
                bottom: 26,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  FutureBuilder<String?>(
                    future: widget.logo ? _logo : _noLogo,
                    builder: (context, snap) => snap.data == null
                        ? ownText(
                            e.media.shown,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: phone ? 16 : 18, fontWeight: FontWeight.w700, letterSpacing: -.3, color: Colors.white),
                          )
                        : ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: phone ? 130 : 170, maxHeight: phone ? 30 : 38),
                            child: CachedNetworkImage(
                              imageUrl: snap.data!,
                              fit: BoxFit.contain,
                              alignment: AlignmentDirectional.bottomStart.resolve(Lang.direction),
                              // (never drawn wider than its box: decoded at most that wide)
                              memCacheWidth: decodeWidth(context, phone ? 130 : 170),
                              fadeInDuration: const Duration(milliseconds: 250),
                              errorWidget: (_, _, _) => ownText(e.media.shown, style: const TextStyle(fontWeight: FontWeight.w700, color: Colors.white)),
                            ),
                          ),
                  ),
                  const SizedBox(height: 7),
                  Row(children: [
                    Flexible(
                      child: ownText(
                        sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFFD2D2D8)),
                      ),
                    ),
                    Container(
                      width: 3,
                      height: 3,
                      margin: const EdgeInsets.symmetric(horizontal: 7),
                      decoration: BoxDecoration(color: VyseColors.textFaint, shape: BoxShape.circle),
                    ),
                    ownText(left, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Colors.white)),
                  ]),
                ]),
              ),
              // play: a ring that fills with progress. Centre on hover; always there on touch
              // (a poster's top corner, above its art's title).
              if (phone && poster)
                PositionedDirectional(end: 8, top: 8, child: _Ring(fraction: fraction, size: 32))
              else if (phone)
                PositionedDirectional(end: 14, bottom: 24, child: _Ring(fraction: fraction, size: 38))
              else
                Center(
                  child: AnimatedOpacity(
                    opacity: hovered ? 1 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: AnimatedScale(
                      scale: hovered ? 1 : .8,
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutBack,
                      child: _Ring(fraction: fraction, size: poster ? 46 : 58),
                    ),
                  ),
                ),
              // mark watched, remove (desktop hover)
              if (!phone)
                PositionedDirectional(
                  top: 8,
                  end: 8,
                  child: AnimatedOpacity(
                    opacity: hovered ? 1 : 0,
                    duration: const Duration(milliseconds: 160),
                    child: IgnorePointer(
                      ignoring: !hovered,
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        _HoverButton(icon: Icons.check_rounded, tooltip: tr('Mark as watched'), onTap: _watched),
                        const SizedBox(width: 6),
                        _HoverButton(icon: Icons.close_rounded, tooltip: tr('Remove from Continue watching'), onTap: _remove),
                      ]),
                    ),
                  ),
                ),
              // an anime: whether this very episode can be heard in English
              PositionedDirectional(
                start: 10,
                top: 10,
                child: MediaDubTag(media: e.media, season: widget.next?.season ?? e.season, episode: widget.next?.number ?? e.episode, size: 10),
              ),
              // how far in you are: a visor, clear of the card's corners
              Positioned(
                left: 16,
                right: 16,
                bottom: 14,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: Stack(children: [
                    Container(height: 4, color: Colors.white.withValues(alpha: .24)),
                    if (fraction > 0) FractionallySizedBox(widthFactor: fraction, child: Container(height: 4, color: VyseColors.accent)),
                  ]),
                ),
              ),
            ]),
          ),
        )),
      ),
      ),
    );
  }

  static Widget _withBelow(Widget? below, Widget card) =>
      below == null ? card : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: card), below]);
}

/// A round button on the card under the mouse.
class _HoverButton extends StatelessWidget {
  const _HoverButton({required this.icon, required this.tooltip, required this.onTap});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: tooltip,
    onTap: onTap,
    // a mouse's button; with a D-pad, holding OK on the card opens the same choices
    focusable: false,
    builder: (context, h, _) => Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.black.withValues(alpha: h ? .85 : .55),
      ),
      child: Icon(icon, size: 16),
    ),
  );
}

extension on _ResumeCardState {
  /// A TV: the TV look's card. The picture with how far in you are along its foot; the title, and
  /// the episode and the time left (or Up next), under it. Holding OK opens the card's menu.
  Widget _tvCard(BuildContext context, {required String sub, required String left, required String? art, String? fallbackArt, required double fraction, bool wideArt = false}) {
    final scheme = Theme.of(context).colorScheme;
    return TvCard(
      title: widget.entry.media.shown,
      subtitle: '$sub  ·  $left',
      onTap: _play,
      onLongPress: _menu,
      image: Stack(fit: StackFit.expand, children: [
        if (art != null)
          // (decoded at the size it is drawn)
          LayoutBuilder(
            builder: (context, c) => _artImage(
              context,
              art,
              memWidth: decodeWidth(context, coverWidth(c, wideArt ? 16 / 9 : 0)),
              fallbackUrl: fallbackArt,
            ),
          ),
        if (fraction > 0)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              height: 4,
              color: Colors.black.withValues(alpha: .5),
              alignment: AlignmentDirectional.centerStart,
              child: FractionallySizedBox(widthFactor: fraction.clamp(0.0, 1.0), child: ColoredBox(color: scheme.primary, child: const SizedBox.expand())),
            ),
          ),
      ]),
    );
  }
}

class _Ring extends StatelessWidget {
  const _Ring({required this.fraction, required this.size});
  final double fraction;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: Stack(alignment: Alignment.center, children: [
      Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.black.withValues(alpha: .6),
        ),
      ),
      SizedBox.square(
        dimension: size,
        child: CircularProgressIndicator(
          value: fraction,
          strokeWidth: size > 50 ? 3 : 2.5,
          strokeCap: StrokeCap.round,
          color: VyseColors.accent,
          backgroundColor: VyseColors.ink.withValues(alpha: .18),
        ),
      ),
      Icon(Icons.play_arrow_rounded, size: size * .5, color: Colors.white),
    ]),
  );
}
