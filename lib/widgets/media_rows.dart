import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SliverConstraints, SliverGridLayout, SliverGridRegularTileLayout;

import '../core/baked_gradient.dart';
import '../core/lang.dart';
import '../core/layout.dart';
import '../core/look.dart';
import '../core/nav.dart';
import '../core/platform/platform_detector.dart' show PlatformDetector;
import '../core/theme.dart';
import '../core/tv_theme.dart';
import '../data/app_settings.dart';
import '../data/catalog/discover.dart';
import '../data/catalog/tmdb.dart';
import '../data/catalog/release_badges.dart';
import '../data/catalog/tmdb_reach.dart';
import '../dpad/dpad_reveal.dart';
import '../dpad/dpad_traversal.dart';
import '../dpad/focus_chrome.dart' show FocusRingTarget;
import '../dpad/input_mode_tracker.dart';
import 'ambient.dart';
import 'common.dart';
import 'section_chrome.dart' show NetImage;
import 'tv.dart';
import 'watched_marks.dart' show WatchedCardBadge;
import 'liquid.dart';
import 'in_language.dart';

const _cardRadius = Look.card;

/// TV M3's room around a card in a row: 20 dp between cards, and above and below the row as much
/// as a card grows under focus (5 % of its height each way), so the row's clip never cuts it.
const tvRowGap = 20.0;
double tvRowRoom(double cardHeight) => (cardHeight * .05).ceilToDouble() + 2;

/// Titled horizontal shelf: small header, arrow paging on desktop, skeletons, staggered entrance.
/// A shelf that loads nothing isn't shown at all, heading and all.
class Shelf<T> extends StatefulWidget {
  const Shelf({
    super.key,
    required this.title,
    required this.load,
    required this.itemWidth,
    required this.itemHeight,
    required this.itemBuilder,
    this.spacing = 14,
    this.maxItems = 20,
    this.titleWidget,
    this.hideOnError = false,
    this.onAll,
  });

  /// Opens all there is of what the row shows a little of ("See all" beside its arrows).
  final VoidCallback? onAll;

  /// A load that fails hides the shelf too, instead of offering to try again (an addon's
  /// catalog: one that fails is left out, as in search).
  final bool hideOnError;

  final String title;

  /// Shown instead of [title] when set.
  final Widget? titleWidget;
  final Future<List<T>> Function() load;
  final double itemWidth;
  final double itemHeight;
  final double spacing;
  final int maxItems;
  final Widget Function(BuildContext context, T item, int index) itemBuilder;

  @override
  State<Shelf<T>> createState() => _ShelfState<T>();
}

class _ShelfState<T> extends State<Shelf<T>> {
  final _scroll = ScrollController();
  late Future<List<T>> _future = _ask();

  /// The load failed (the row shows Retry).
  bool _failed = false;

  /// The row's titles (asked once more if TMDB became worth asking again on the way).
  Future<List<T>> _ask() {
    _failed = false;
    final f = TmdbReach.again(widget.load);
    f.then((_) {}, onError: (Object _) {
      _failed = true;
    }).ignore();
    return f;
  }

  /// TMDB can be reached again (VyseTV just turned Encrypted DNS on, or a key of your own was
  /// added: data/catalog/tmdb_reach.dart): a row that failed asks again by itself.
  void _onReach() {
    if (!mounted || !_failed) return;
    setState(() {
      _future = _ask();
    });
  }

  @override
  void initState() {
    super.initState();
    TmdbReach.retry.addListener(_onReach);
  }

  @override
  void dispose() {
    TmdbReach.retry.removeListener(_onReach);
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
  Widget build(BuildContext context) => FutureBuilder<List<T>>(
    future: _future,
    builder: (context, snap) {
      // nothing came back: no empty row (nor a failed one, where it asks)
      if ((snap.data?.isEmpty ?? false) || (snap.hasError && widget.hideOnError)) return const SizedBox.shrink();
      return _row(context, snap);
    },
  );

  Widget _row(BuildContext context, AsyncSnapshot<List<T>> snap) {
    final inset = Layout.inset(context);
    final phone = Layout.isPhone(context);
    final tv = tvLook;
    final room = tv ? tvRowRoom(widget.itemHeight) : RowLight.room(widget.itemHeight);

    // D-pad: the row and its heading come into view together, and the row is a rail (focus
    // moves along it, and comes back to where it was).
    return DpadRevealBlock(
      child: Padding(
      padding: EdgeInsets.only(bottom: phone ? 30 : (tv ? 18 : 42)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ShelfHeader(title: widget.title, titleWidget: widget.titleWidget, onAll: widget.onAll, onPrev: phone ? null : () => _page(-1), onNext: phone ? null : () => _page(1)),
          SizedBox(
            // vertical room so the hover outline (on a TV: the focused card, grown) isn't clipped
            height: widget.itemHeight + room * 2,
            child: Builder(
              builder: (context) {
                if (snap.hasError) {
                  return _RowError(
                    onRetry: () => setState(() {
                      _future = _ask();
                    }),
                  );
                }
                final data = snap.data;
                final count = data == null ? 10 : math.min(data.length, widget.maxItems);
                return ScrollConfiguration(
                  behavior: ScrollConfiguration.of(context).copyWith(
                    dragDevices: {PointerDeviceKind.touch, PointerDeviceKind.mouse, PointerDeviceKind.trackpad, PointerDeviceKind.stylus},
                  ),
                  child: RowLight(
                   child: DpadRail(
                    child: ListView.separated(
                    controller: _scroll,
                    scrollDirection: Axis.horizontal,
                    clipBehavior: tv ? Clip.none : Clip.hardEdge,
                    padding: EdgeInsetsDirectional.fromSTEB(inset, room, phone ? 16 : (tv ? inset + 16 : 40), room),
                    itemCount: count,
                    separatorBuilder: (_, _) => SizedBox(width: tv ? tvRowGap : widget.spacing),
                    itemBuilder: (context, i) => SizedBox(
                      width: widget.itemWidth,
                      child: data == null
                          ? Shimmer(
                              child: SkeletonBox(width: widget.itemWidth, height: widget.itemHeight, radius: _cardRadius),
                            )
                          : FadeSlideIn(
                              delay: Duration(milliseconds: 35 * math.min(i, 10)),
                              offset: 10,
                              child: widget.itemBuilder(context, data[i], i),
                            ),
                    ),
                  ),
                  ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
      ),
    );
  }
}

class ShelfHeader extends StatelessWidget {
  const ShelfHeader({super.key, required this.title, this.titleWidget, this.onAll, this.onPrev, this.onNext});
  final String title;
  final Widget? titleWidget;
  final VoidCallback? onAll;
  final VoidCallback? onPrev;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    if (tvLook) {
      return Padding(
        padding: EdgeInsetsDirectional.only(start: Layout.inset(context), end: 40, bottom: 2),
        child: DefaultTextStyle.merge(
          style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          child: titleWidget ?? ownText(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      );
    }
    return Padding(
      padding: EdgeInsetsDirectional.only(start: Layout.inset(context), end: phone ? 16 : 40, bottom: phone ? 8 : 10),
      child: Row(
        children: [
          Expanded(
            child: DefaultTextStyle.merge(
              style: phone ? Look.headingSmall : Look.heading,
              child: titleWidget ?? ownText(title, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
          // (a D-pad passes it over, as it does the arrows: the same list is a section of the rail)
          if (onAll != null)
            Pressable(
              onTap: onAll,
              focusable: false,
              builder: (context, hovered, _) => Padding(
                padding: EdgeInsetsDirectional.fromSTEB(12, 6, onPrev == null ? 0 : 8, 6),
                child: Text(tr('See all'), style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: hovered ? VyseColors.text : VyseColors.textFaint)),
              ),
            ),
          if (onPrev != null) _Chevron(icon: Icons.chevron_left_rounded, onTap: onPrev!),
          if (onNext != null) ...[const SizedBox(width: 4), _Chevron(icon: Icons.chevron_right_rounded, onTap: onNext!)],
        ],
      ),
    );
  }
}

class _Chevron extends StatelessWidget {
  const _Chevron({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;

  // Paging arrows are for a mouse. A D-pad pages a row by moving along it, so it passes these
  // over: two fewer stops above every row.
  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    focusable: false,
    builder: (context, hovered, pressed) => AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      width: 32,
      height: 32,
      decoration: Look.box(
        borderRadius: BorderRadius.circular(Look.chip),
        color: hovered ? Look.fillHover : Colors.transparent,
      ),
      child: Icon(icon, size: 20, color: hovered ? VyseColors.text : Color.lerp(VyseColors.textDim, VyseColors.textFaint, .5)),
    ),
  );
}

class _RowError extends StatelessWidget {
  const _RowError({required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsetsDirectional.only(start: Layout.inset(context)),
    child: Row(
      children: [
        Icon(Icons.wifi_off_rounded, size: 18, color: VyseColors.textFaint),
        const SizedBox(width: 10),
        Text(tr("Couldn't load this row."), style: TextStyle(color: VyseColors.textDim, fontSize: 13)),
        const SizedBox(width: 8),
        TextButton(onPressed: onRetry, child: Text(tr('Retry'))),
      ],
    ),
  );
}

// ───────────────────────── Card shell ─────────────────────────

/// A row of cards under one light: the card under the pointer comes forward, the others step back
/// into the dark, and the page takes on the colours of its artwork ([Ambient.lend]).
///
/// For a pointer only: with a remote the ring says where you are, and darkening a row for every
/// press would redraw all of it on a TV.
class RowLight extends StatefulWidget {
  const RowLight({super.key, required this.child});
  final Widget child;

  /// Room a row leaves above and below its cards, [height] tall: what one grows by on each side.
  static double room(double height) => (height * .02).ceilToDouble() + 3;

  static ValueNotifier<Object?>? _of(BuildContext context) => context.getInheritedWidgetOfExactType<_RowLightScope>()?.lit;

  @override
  State<RowLight> createState() => _RowLightState();
}

class _RowLightScope extends InheritedWidget {
  const _RowLightScope({required this.lit, required super.child});

  /// The card under the pointer (its state), or null.
  final ValueNotifier<Object?> lit;

  @override
  bool updateShouldNotify(_RowLightScope old) => old.lit != lit;
}

class _RowLightState extends State<RowLight> {
  final _lit = ValueNotifier<Object?>(null);

  @override
  void dispose() {
    _lit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _RowLightScope(lit: _lit, child: widget.child);
}

/// A picture card: big soft corners and nothing around it. Under the pointer it grows a little
/// and its row steps back ([RowLight]); with a remote it wears the ring.
class OutlineCard extends StatefulWidget {
  const OutlineCard({super.key, required this.label, required this.builder, this.radius = _cardRadius, this.onTap, this.onLongPress, this.below, this.art});
  final String label;
  final double radius;
  final Widget Function(bool hovered) builder;
  final VoidCallback? onTap;

  /// What holding OK (or the Menu key) does on this card: its menu, or its remove.
  final VoidCallback? onLongPress;

  /// Under the card, outside its frame but part of what is pressed: a poster's name.
  final Widget? below;

  /// The artwork that lights the page while the pointer is on the card.
  final String? art;

  @override
  State<OutlineCard> createState() => _OutlineCardState();
}

class _OutlineCardState extends State<OutlineCard> {
  ValueNotifier<Object?>? _row;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _row = RowLight._of(context);
  }

  void _pointer(bool on) {
    if (!mounted) return;
    final row = _row;
    if (on) {
      row?.value = this;
      Ambient.lend(context, widget.art);
    } else {
      if (row?.value == this) row?.value = null;
      Ambient.lend(context, null);
    }
  }

  // (a remote's ring goes round the card, not the name under it)
  Widget _framed(Widget card) => widget.below == null
      ? card
      : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: FocusRingTarget(child: card)), widget.below!]);

  @override
  Widget build(BuildContext context) => tvLook ? _tv(context) : _card(context);

  Widget _tv(BuildContext context) => Semantics(
    label: widget.label,
    child: Pressable(
      onTap: widget.onTap ?? () => comingSoon(context, widget.label),
      onLongPress: widget.onLongPress,
      focusScale: TvTheme.maybeOf(context)?.cardScale ?? 1.1,
      builder: (context, lit, _) => _framed(
        ClipRRect(
          borderRadius: TvCard.radius,
          child: ColoredBox(color: Theme.of(context).colorScheme.surfaceContainerHigh, child: widget.builder(lit)),
        ),
      ),
    ),
  );

  Widget _card(BuildContext context) => MouseRegion(
    onEnter: (_) => _pointer(true),
    onExit: (_) => _pointer(false),
    child: Pressable(
      onTap: widget.onTap ?? () => comingSoon(context, widget.label),
      onLongPress: widget.onLongPress,
      focusScale: 1.04,
      builder: (context, hovered, pressed) => _framed(
        Squish(
          scale: pressed ? .98 : (hovered && !InputModeTracker.isKeyboardMode(context) ? 1.04 : 1),
          duration: pressed ? const Duration(milliseconds: 110) : const Duration(milliseconds: 260),
          curve: Look.curve,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(widget.radius),
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: Look.fill, child: widget.builder(hovered)),
                if (_row != null)
                  IgnorePointer(
                    child: ValueListenableBuilder<Object?>(
                      valueListenable: _row!,
                      builder: (context, lit, _) => AnimatedContainer(
                        duration: const Duration(milliseconds: 260),
                        curve: Look.curve,
                        color: VyseColors.bg.withValues(alpha: lit != null && lit != this ? .5 : 0),
                      ),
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

/// How wide to decode a picture drawn [shown] logical pixels wide: its real pixels, a step up
/// ([NetImage.decodeWidthFor]). Only the width is given, so the picture keeps its shape. An
/// addon's posters and backgrounds come at whatever size it serves them (a 1080p background is
/// 8 MB once decoded): decoded as they are, five addons' rows held 311 MB of pictures on a TV.
int? decodeWidth(BuildContext context, double shown) => NetImage.decodeWidthFor(context, shown);

/// [url] filling its box, decoded at the size it is drawn ([decodeWidth]), [dim] of black over
/// it (0 to 1).
Widget _image(String? url, {Alignment alignment = Alignment.center, double dim = 0}) {
  // (what a see-through black box over the picture comes to, painted with the picture itself)
  final veil = dim > 0 ? Colors.black.withValues(alpha: dim) : null;
  Color under(Color c) => veil == null ? c : Color.alphaBlend(veil, c);
  final surface = under(VyseColors.surface);
  return url == null
      ? ColoredBox(
          color: surface,
          child: Center(child: Icon(Icons.image_not_supported_outlined, color: under(VyseColors.textFaint), size: 20)),
        )
      : LayoutBuilder(builder: (context, c) {
          final width = NetImage.note(url, decodeWidth(context, coverWidth(c)));
          return CachedNetworkImage(
            imageUrl: url,
            httpHeaders: NetImage.effectiveHeaders(url),
            fit: BoxFit.cover,
            alignment: alignment,
            memCacheWidth: width,
            color: veil,
            colorBlendMode: BlendMode.srcATop,
            fadeInDuration: const Duration(milliseconds: 300),
            // another copy of the picture while this one loads, if one is in memory (a Hero flight)
            placeholder: (_, _) {
              final copy = NetImage.decodedCopy(url, except: width);
              return copy == null
                  ? ColoredBox(color: surface)
                  : Image(image: copy, fit: BoxFit.cover, alignment: alignment, color: veil, colorBlendMode: BlendMode.srcATop);
            },
            errorWidget: (_, _, _) => ColoredBox(color: surface),
          );
        });
}

/// The width a picture is drawn at to fill (cover) a box of [c]: the box's, or for a picture as
/// wide as [aspect] (width over height), what fills the box's height.
double coverWidth(BoxConstraints c, [double aspect = 0]) =>
    math.max(c.maxWidth, c.maxHeight.isFinite ? c.maxHeight * aspect : 0);

/// A card's picture: on a TV a touch darker (8% black) until the card is focused, painted with
/// the picture itself ([_dimmedImage]); elsewhere as it was, the picture with [_dimmer] laid
/// over it.
Widget _cardImage(String? url, bool hovered, {Alignment alignment = Alignment.center}) =>
    _dimInPicture ? _dimmedImage(url, hovered, alignment: alignment) : _image(url, alignment: alignment);

/// On a TV a card's dim is part of the picture's own draw (a colour filter), not a see-through
/// box over the card: that box was one more blended fill over every card on screen, for every
/// frame drawn (a third of the screen with Home's rows up). The same look, give or take one
/// level of 255 where the two round differently; elsewhere the box stays, so a mouse or a
/// finger sees the very same pixels as before.
bool get _dimInPicture => PlatformDetector.isTV();

Widget _dimmedImage(String? url, bool hovered, {Alignment alignment = Alignment.center}) => TweenAnimationBuilder<double>(
  tween: Tween(end: hovered ? 0 : .08),
  duration: const Duration(milliseconds: 180),
  builder: (context, dim, _) => _image(url, alignment: alignment, dim: dim),
);

/// The dim over a card's picture where it is not part of the picture ([_dimInPicture]).
Widget _dimmer(bool hovered) => _dimInPicture
    ? const SizedBox.shrink()
    : IgnorePointer(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          color: Colors.black.withValues(alpha: hovered ? 0 : .08),
        ),
      );

// ───────────────────────── Cards ─────────────────────────

class PosterCard extends StatelessWidget {
  const PosterCard({super.key, required this.media, required this.heroTag, this.named = false, this.rank, this.badge, this.detail});
  final Media media;

  /// Unique per row, so the poster can fly into the details page.
  final String heroTag;

  /// The title's name and year under the poster (Settings > Appearance > Home), in the last
  /// [CardName.height] of the card's height.
  final bool named;

  /// Its place in a top 10, on a tag in the corner.
  final int? rank;

  /// In the top right corner: a Franchise row's "Viewing" or watched tick.
  final Widget? badge;

  /// The line under the name when [named] (the year, or the kind, when null); on a TV, under the
  /// title (none when null).
  final String? detail;

  @override
  Widget build(BuildContext context) => InLanguage(media: media, builder: _drawn);

  Widget _drawn(BuildContext context) => tvLook
      // a TV: the TV look's card, the title written under it (whatever [named] says)
      ? TvCard(
          title: media.shown,
          subtitle: detail,
          onTap: () => openDetails(context, media, heroTag: heroTag),
          image: Stack(fit: StackFit.expand, children: [
            Hero(tag: heroTag, child: _image(media.poster())),
            if (rank != null)
              PositionedDirectional(top: 7, start: 7, child: RankTag(rank: rank!))
            else
              PositionedDirectional(top: 7, start: 7, child: _ReleaseCardBadge(media: media)),
            PositionedDirectional(top: 7, end: 7, child: badge ?? WatchedCardBadge(media: media)),
          ]),
        )
      : OutlineCard(
    label: media.shown,
    art: media.backdrop('w780') ?? media.poster(),
    onTap: () => openDetails(context, media, heroTag: heroTag),
    below: named ? CardName(title: media.shown, detail: detail ?? media.year ?? media.kind) : null,
    builder: (hovered) => Stack(
      fit: StackFit.expand,
      children: [
        Hero(tag: heroTag, child: _cardImage(media.poster(), hovered)),
        _dimmer(hovered),
        if (rank != null)
          PositionedDirectional(top: 7, start: 7, child: RankTag(rank: rank!))
        else
          PositionedDirectional(top: 7, start: 7, child: _ReleaseCardBadge(media: media)),
        PositionedDirectional(top: 7, end: 7, child: badge ?? WatchedCardBadge(media: media)),
      ],
    ),
  );
}

/// Shows `'4K'`, `'HD'`, or `'CAM'` only when real resolved streams were previously seen for [media].
class _ReleaseCardBadge extends StatelessWidget {
  const _ReleaseCardBadge({required this.media});
  final Media media;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: ReleaseBadges.version,
    builder: (context, _, _) {
      final tag = ReleaseBadges.of(media);
      if (tag == null) return const SizedBox.shrink();
      final bg = switch (tag) {
        'CAM' => const Color(0xD9D96B00),
        '4K' => const Color(0xD96B4EFF),
        _ => const Color(0xCC0C7A5B),
      };
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(6),
        ),
        child: ownText(
          tag,
          style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Colors.white, letterSpacing: .4),
        ),
      );
    },
  );
}

/// A title's name and a quieter line under it, beneath a card ([PosterCard.named], and the
/// grids' cards when [PosterNames.on]). One height whatever it says, so a grid's rows stay level.
class CardName extends StatelessWidget {
  const CardName({super.key, required this.title, this.detail});
  final String title;
  final String? detail;

  /// What it adds under the card (a phone's, a tablet's or a computer's; [heightOf] for any).
  static const height = 38.0;

  /// What it adds under a card here: [height], or in the TV look the height of a TV card's title
  /// and the line under it (TvCard's own text, at the TV's text size).
  static double heightOf(BuildContext context) => tvLook ? TvCard.textHeight(context, subtitle: true) : height;

  @override
  Widget build(BuildContext context) {
    final more = detail != null && detail!.isNotEmpty;
    if (tvLook) {
      // the TV look: as TvCard writes a title under its frame
      final text = Theme.of(context).textTheme;
      return SizedBox(
        height: heightOf(context),
        child: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ownText(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
              if (more)
                ownText(detail!, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ],
          ),
        ),
      );
    }
    return SizedBox(
      height: height,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ownText(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, height: 1.2, fontWeight: FontWeight.w600)),
            if (more) ownText(detail!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, height: 1.2, color: VyseColors.textFaint)),
          ],
        ),
      ),
    );
  }
}

/// Names under posters (Settings > Appearance > Home > Names under posters): the title and its
/// year under every poster in the app's grids, as under Home's (Discover and the pages made from
/// it: Movies, TV Shows, Top Rated, Shorts, an addon's catalog; Anime; My List). Where nothing
/// hovers (a phone, a tablet) there is no other way to tell an unknown poster's name; a computer
/// writes it on the poster under the mouse. The TV look always writes it, as its cards do.
abstract final class PosterNames {
  static bool get on => tvLook || AppSettings.homeNames.value;

  /// Changes with the switch: a grid on screen lays itself out again.
  static ValueListenable<bool> get changes => AppSettings.homeNames;
}

/// A grid of cards at most [maxCrossAxisExtent] wide (as [SliverGridDelegateWithMaxCrossAxisExtent]
/// lays them out), each [aspectRatio] (width over height) with [extra] under it: a name
/// ([CardName.heightOf]), the same under every card, so its rows stay level.
class PosterGridDelegate extends SliverGridDelegate {
  const PosterGridDelegate({
    required this.maxCrossAxisExtent,
    this.aspectRatio = 2 / 3,
    this.extra = 0,
    this.mainAxisSpacing = 0,
    this.crossAxisSpacing = 0,
  });

  final double maxCrossAxisExtent;
  final double aspectRatio;
  final double extra;
  final double mainAxisSpacing;
  final double crossAxisSpacing;

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    final across = math.max(1, (constraints.crossAxisExtent / (maxCrossAxisExtent + crossAxisSpacing)).ceil());
    final width = math.max(0.0, constraints.crossAxisExtent - crossAxisSpacing * (across - 1)) / across;
    final height = width / aspectRatio + extra;
    return SliverGridRegularTileLayout(
      crossAxisCount: across,
      mainAxisStride: height + mainAxisSpacing,
      crossAxisStride: width + crossAxisSpacing,
      childMainAxisExtent: height,
      childCrossAxisExtent: width,
      reverseCrossAxis: axisDirectionIsReversed(constraints.crossAxisDirection),
    );
  }

  @override
  bool shouldRelayout(PosterGridDelegate oldDelegate) =>
      oldDelegate.maxCrossAxisExtent != maxCrossAxisExtent ||
      oldDelegate.aspectRatio != aspectRatio ||
      oldDelegate.extra != extra ||
      oldDelegate.mainAxisSpacing != mainAxisSpacing ||
      oldDelegate.crossAxisSpacing != crossAxisSpacing;
}

/// A grid cell while its card loads: the picture's shape, and the name's two lines under it
/// when names are on ([extra] > 0).
class PosterSkeleton extends StatelessWidget {
  const PosterSkeleton({super.key, this.extra = 0});
  final double extra;

  @override
  Widget build(BuildContext context) => Shimmer(
    child: extra <= 0
        ? const SkeletonBox(width: double.infinity, height: double.infinity, radius: _cardRadius)
        : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Expanded(child: SkeletonBox(width: double.infinity, height: double.infinity, radius: _cardRadius)),
            SizedBox(
              height: extra,
              child: const Padding(
                padding: EdgeInsets.fromLTRB(2, 9, 2, 0),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  FractionallySizedBox(widthFactor: .8, child: SkeletonBox(width: double.infinity, height: 10, radius: 3)),
                  SizedBox(height: 6),
                  FractionallySizedBox(widthFactor: .4, child: SkeletonBox(width: double.infinity, height: 8, radius: 3)),
                ]),
              ),
            ),
          ]),
  );
}

/// A top 10's place, on the accent colour: a poster's corner in a top 10 row.
class RankTag extends StatelessWidget {
  const RankTag({super.key, required this.rank});
  final int rank;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(Look.tag)),
    child: ownText('$rank', style: const TextStyle(fontSize: 13, height: 1.2, fontWeight: FontWeight.w800, color: Colors.black)),
  );
}

/// Backdrop with the title's logo art; on hover the logo gives way to title + details.
class LandscapeCard extends StatefulWidget {
  const LandscapeCard({super.key, required this.media, this.logo = true, this.standIns = false});
  final Media media;

  /// The title's logo art on the card at rest; false: its name, in plain text (Settings >
  /// Appearance > Home).
  final bool logo;

  /// A title with no logo art shows its name instead, and one with no backdrop its poster (an
  /// addon's title, say): for the looks chosen in Settings > Appearance > Home.
  final bool standIns;

  @override
  State<LandscapeCard> createState() => _LandscapeCardState();
}

class _LandscapeCardState extends State<LandscapeCard> {
  // (not on a TV, where the title is written under the card: one picture less per card)
  late final _logo = tvLook ? Future<String?>.value() : HomeFeed.instance.logo(widget.media);

  /// The logo art was looked for and there is none ([LandscapeCard.standIns]).
  bool _noLogo = false;

  @override
  void initState() {
    super.initState();
    if (widget.logo && widget.standIns) {
      void none() {
        if (mounted) setState(() => _noLogo = true);
      }

      _logo.then((url) {
        if (url == null) none();
      }, onError: (Object _) => none()).ignore();
    }
  }

  @override
  Widget build(BuildContext context) => InLanguage(media: widget.media, builder: _drawn);

  Widget _drawn(BuildContext context) {
    final m = widget.media;
    // its name at rest, on the shade the details have on hover
    final named = !widget.logo || _noLogo;
    final art = m.backdrop('w780') ?? (widget.standIns ? m.poster() : null);
    if (tvLook) {
      return TvCard(
        title: m.shown,
        subtitle: [m.year ?? '', m.kind, '★ ${m.rating.toStringAsFixed(1)}'].where((s) => s.isNotEmpty).join('  ·  '),
        onTap: () => openDetails(context, m),
        image: _image(art, alignment: m.backdropPath == null ? const Alignment(0, -.4) : Alignment.center),
      );
    }
    return OutlineCard(
      label: m.shown,
      art: art,
      onTap: () => openDetails(context, m),
      builder: (hovered) => Stack(
        fit: StackFit.expand,
        children: [
          _cardImage(art, hovered, alignment: m.backdropPath == null ? const Alignment(0, -.4) : Alignment.center),
          _dimmer(hovered),
          AnimatedOpacity(
            opacity: hovered || named ? 1 : 0,
            duration: const Duration(milliseconds: 200),
            // (on a TV from a strip of itself, core/baked_gradient.dart)
            child: const GradientBox(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.center,
                colors: [Color(0xE6000000), Color(0x00000000)],
              ),
            ),
          ),
          // its name (resting state, when it has no logo art or the name was chosen)
          if (named)
            Positioned(
              left: 12,
              right: 12,
              bottom: 10,
              child: AnimatedOpacity(
                opacity: hovered ? 0 : 1,
                duration: const Duration(milliseconds: 200),
                child: ownText(
                  m.shown,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15, height: 1.15, letterSpacing: -.2, color: Colors.white),
                ),
              ),
            )
          else
          // logo art (resting state)
          PositionedDirectional(
            start: 12,
            bottom: 10,
            child: AnimatedOpacity(
              opacity: hovered ? 0 : 1,
              duration: const Duration(milliseconds: 200),
              child: FutureBuilder<String?>(
                future: _logo,
                builder: (context, snap) => snap.data == null
                    ? const SizedBox.shrink()
                    : LayoutBuilder(
                        builder: (context, _) {
                          return ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 130, maxHeight: 46),
                            // (never drawn wider than its box: decoded at most that wide)
                            child: CachedNetworkImage(
                              imageUrl: snap.data!,
                              fit: BoxFit.contain,
                              alignment: AlignmentDirectional.bottomStart.resolve(Lang.direction),
                              memCacheWidth: decodeWidth(context, 130),
                              fadeInDuration: const Duration(milliseconds: 300),
                            ),
                          );
                        },
                      ),
              ),
            ),
          ),
          // title + details (hover state)
          Positioned(
            left: 12,
            right: 12,
            bottom: 10,
            child: AnimatedOpacity(
              opacity: hovered ? 1 : 0,
              duration: const Duration(milliseconds: 200),
              child: AnimatedSlide(
                offset: Offset(0, hovered ? 0 : .3),
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ownText(
                      m.shown,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: Colors.white),
                    ),
                    const SizedBox(height: 2),
                    ownText(
                      [m.year ?? '', m.kind, '★ ${m.rating.toStringAsFixed(1)}'].where((s) => s.isNotEmpty).join('  ·  '),
                      style: const TextStyle(fontSize: 11, color: Color(0xFFD2D2D8)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Chart card: backdrop, its place in big white numerals and the title beside it.
class Top10Card extends StatelessWidget {
  const Top10Card({super.key, required this.media, required this.rank});
  final Media media;
  final int rank;

  @override
  Widget build(BuildContext context) => InLanguage(media: media, builder: _drawn);

  Widget _drawn(BuildContext context) => OutlineCard(
    label: media.shown,
    art: media.backdrop('w780'),
    onTap: () => openDetails(context, media),
    builder: (hovered) => Stack(
      fit: StackFit.expand,
      children: [
        _image(media.backdrop('w780')),
        // (on a TV from a picture of itself, the card's size: core/baked_gradient.dart)
        const GradientBox(
          gradient: LinearGradient(
            begin: Alignment.bottomLeft,
            end: Alignment.topRight,
            colors: [Color(0xF0000000), Color(0x55000000), Color(0x00000000)],
            stops: [0, .45, .8],
          ),
        ),
        Positioned(
          left: 10,
          right: 10,
          bottom: 6,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              ownText(
                '$rank',
                style: TextStyle(
                  fontSize: 64,
                  height: leading(1),
                  fontWeight: FontWeight.w700,
                  letterSpacing: -4.5,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 5),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ownText(
                        media.shown,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: Colors.white),
                      ),
                      ownText(media.year ?? '', style: const TextStyle(fontSize: 11, color: Color(0xFFD2D2D8))),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class PlatformTile extends StatelessWidget {
  const PlatformTile({super.key, required this.provider});
  final WatchProvider provider;

  @override
  Widget build(BuildContext context) => OutlineCard(
    label: provider.name,
    onTap: () => openDiscover(
      context,
      title: provider.name,
      subtitle: tr('Streaming now in the US'),
      query: DiscoverQuery(providers: {provider.id}),
    ),
    builder: (hovered) => ColoredBox(
      color: Look.fillFor(hovered),
      child: LayoutBuilder(
        builder: (context, c) {
          final logo = (c.maxHeight * .48).clamp(36.0, 58.0);
          return Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedScale(
                scale: hovered ? 1.08 : 1,
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: provider.logo == null
                    ? SizedBox.square(
                        dimension: logo,
                        child: Icon(Icons.live_tv_rounded, color: VyseColors.textFaint),
                      )
                    : ClipRRect(
                        borderRadius: BorderRadius.circular(logo * .24),
                        child: CachedNetworkImage(imageUrl: provider.logo!, width: logo, height: logo, fit: BoxFit.cover, memCacheWidth: decodeWidth(context, logo)),
                      ),
              ),
              const SizedBox(height: 9),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: ownText(
                  provider.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: hovered ? VyseColors.text : VyseColors.textDim),
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}

// ───────────────────────── Genres ─────────────────────────

/// "Pick a genre" grid: each tile fans three posters that spread on hover.
class GenreGrid extends StatelessWidget {
  const GenreGrid({super.key});

  @override
  Widget build(BuildContext context) {
    final genres = homeGenres.take(FanGrid.columns(context) * 2).toList();
    return FanGrid(
      title: tr('Explore genres'),
      tiles: [
        for (final g in genres)
          FanTile(
            label: tr(g.name),
            load: () => HomeFeed.instance.genre(g.id),
            onTap: () => openDiscover(
              context,
              title: g.name,
              query: DiscoverQuery(genres: {DiscoverGenre.byName(g.name)?.name ?? g.name}),
            ),
          ),
      ],
    );
  }
}

/// Fan tiles under a heading, four to a row on desktop (three on tablets, two on phones): the
/// genres, or a metadata addon's catalogs (its collections).
class FanGrid extends StatelessWidget {
  const FanGrid({super.key, required this.title, required this.tiles});
  final String title;
  final List<Widget> tiles;

  static int columns(BuildContext context) => switch (Layout.of(context)) {
    FormFactor.phone => 2,
    FormFactor.tablet => 3,
    FormFactor.desktop => 4,
  };

  @override
  Widget build(BuildContext context) {
    final ff = Layout.of(context);
    final inset = Layout.inset(context);
    final cols = columns(context);
    final gap = tvLook ? tvRowGap : 12.0;

    return DpadRevealBlock(
      child: Padding(
      padding: EdgeInsets.only(bottom: ff == FormFactor.phone ? 22 : 30),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ShelfHeader(title: title),
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(inset, tvLook ? 12 : 4, ff == FormFactor.phone ? 16 : 40, 0),
            child: LayoutBuilder(
              builder: (context, c) {
                final w = (c.maxWidth - gap * (cols - 1)) / cols;
                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: [
                    for (var i = 0; i < tiles.length; i++)
                      SizedBox(
                        width: w,
                        height: (w * .52).clamp(110.0, 170.0),
                        child: FadeSlideIn(
                          delay: Duration(milliseconds: 40 * math.min(i, 12)),
                          offset: 10,
                          child: tiles[i],
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
      ),
    );
  }
}

/// A tile that fans three posters out over its name and spreads them on hover: a genre, or a
/// collection (one of a metadata addon's catalogs).
class FanTile extends StatefulWidget {
  const FanTile({super.key, required this.label, required this.load, required this.onTap});
  final String label;

  /// The titles whose posters it fans (the first three with one).
  final Future<List<Media>> Function() load;
  final VoidCallback onTap;

  @override
  State<FanTile> createState() => _FanTileState();
}

class _FanTileState extends State<FanTile> {
  late final _posters = widget.load();

  @override
  Widget build(BuildContext context) => OutlineCard(
    label: widget.label,
    onTap: widget.onTap,
    builder: (hovered) => ColoredBox(
      color: Look.fillFor(hovered),
      child: LayoutBuilder(
        builder: (context, c) {
          final ph = c.maxHeight * .62;
          final pw = ph / 1.5;
          return Stack(
            children: [
              Positioned.fill(
                child: FutureBuilder<List<Media>>(
                  future: _posters,
                  builder: (context, snap) {
                    final posters = (snap.data ?? const <Media>[]).where((m) => m.posterPath != null).take(3).toList();
                    return Align(
                      alignment: const Alignment(0, -.45),
                      child: SizedBox(
                        width: pw,
                        height: ph,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            for (var i = posters.length - 1; i >= 0; i--)
                              AnimatedSlide(
                                duration: const Duration(milliseconds: 340),
                                curve: Curves.easeOutBack,
                                offset: Offset((i - 1) * (hovered ? .62 : .42), 0),
                                child: AnimatedRotation(
                                  duration: const Duration(milliseconds: 340),
                                  curve: Curves.easeOutBack,
                                  turns: (i - 1) * (hovered ? .03 : .018),
                                  child: Container(
                                    width: pw,
                                    height: ph,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    child: CachedNetworkImage(imageUrl: posters[i].poster('w185')!, fit: BoxFit.cover, memCacheWidth: decodeWidth(context, pw)),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 10,
                child: ownText(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5, color: hovered ? VyseColors.text : VyseColors.textDim),
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}

// ───────────────────────── Studios & networks ─────────────────────────

/// TMDB studio/network logos are drawn for light backgrounds, so they sit on a soft light tile.
class StudioLogo extends StatelessWidget {
  const StudioLogo({super.key, required this.url, this.height = 56});
  final String url;
  final double height;

  @override
  Widget build(BuildContext context) => Container(
    height: height,
    padding: EdgeInsets.symmetric(horizontal: height * .32, vertical: height * .2),
    decoration: BoxDecoration(
      color: const Color(0xFFEDEEF3),
      borderRadius: BorderRadius.circular(height * .3),
    ),
    // (drawn by its height, its width following: decoded that tall)
    child: CachedNetworkImage(imageUrl: url, fit: BoxFit.contain, memCacheHeight: decodeWidth(context, height * .6), fadeInDuration: const Duration(milliseconds: 250)),
  );
}

class StudioTile extends StatelessWidget {
  const StudioTile({super.key, required this.studio});
  final Studio studio;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: OutlineCard(
          label: studio.name,
          onTap: () => openStudio(context, studio),
          builder: (hovered) => AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            color: studio.logo == null
                ? Look.fillFor(hovered)
                : (hovered ? Colors.white : const Color(0xFFE6E8EF)),
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
            alignment: Alignment.center,
            child: studio.logo == null
                ? ownText(
                    studio.name,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: VyseColors.textDim),
                  )
                : AnimatedScale(
                    scale: hovered ? 1.06 : 1,
                    duration: const Duration(milliseconds: 260),
                    curve: Curves.easeOutCubic,
                    // (never drawn wider than its box: decoded at most that wide)
                    child: LayoutBuilder(
                      builder: (context, c) => CachedNetworkImage(imageUrl: studio.logo!, fit: BoxFit.contain, memCacheWidth: decodeWidth(context, c.maxWidth)),
                    ),
                  ),
          ),
        ),
      ),
      const SizedBox(height: 7),
      ownText(
        studio.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
      ),
      ownText([studio.kind, ?studio.country].join(' · '), maxLines: 1, style: TextStyle(fontSize: 11, color: VyseColors.textFaint)),
    ],
  );
}
