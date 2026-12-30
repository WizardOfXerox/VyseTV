part of 'details_page.dart';

// The old title page (Settings > Appearance > Title pages > Layout): the artwork behind the whole
// page, its words at the foot of the first screen, small outlined controls. The page itself, its
// tabs and what they hold are the new one's; this is what it is drawn with. And what both have:
// a trailer's way into the player, or into the new page's frame.

bool get _old => AppSettings.detailsPage.value == 'old';

EdgeInsets get _chipPad => _old ? const EdgeInsets.symmetric(horizontal: 9, vertical: 4) : const EdgeInsets.symmetric(horizontal: 12, vertical: 6);
double get _chipCorner => _old ? 6 : Look.chip;
double get _chipSize => _old ? 11.5 : 12.5;

const _oldShadow = [BoxShadow(color: Color(0x8C000000), blurRadius: 34, offset: Offset(0, 16))];

BoxDecoration get _oldTag => BoxDecoration(borderRadius: BorderRadius.circular(4), border: Border.all(color: VyseColors.ink.withValues(alpha: .3)));

BoxDecoration? _oldLine({bool bottom = false}) {
  if (!_old || tvLook || Liquid.on) return null;
  final line = BorderSide(color: VyseColors.ink.withValues(alpha: .08));
  return BoxDecoration(border: bottom ? Border(bottom: line) : Border(top: line));
}

Widget _oldName(String title, {required bool compact, required bool centered}) => ownText(
  title,
  maxLines: 3,
  overflow: TextOverflow.ellipsis,
  textAlign: centered ? TextAlign.center : TextAlign.start,
  style: tvLook
      ? TextStyle(fontSize: 36, height: leading(1.1), fontWeight: FontWeight.w700, letterSpacing: tracking(-.5))
      : TextStyle(
          fontSize: compact ? 26 : 34,
          height: leading(1.08),
          fontWeight: FontWeight.w800,
          letterSpacing: tracking(compact ? -.6 : -1),
          shadows: VyseColors.light ? null : const [Shadow(color: Colors.black45, blurRadius: 20)],
        ),
);

/// A row's title with a short bar of the accent before it; null on the new page, which has the
/// row's own.
Widget? _heading(String title) => !_old || tvLook
    ? null
    : Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 3,
            height: 15,
            margin: const EdgeInsetsDirectional.only(end: 9),
            decoration: BoxDecoration(color: VyseColors.accent, borderRadius: BorderRadius.circular(2)),
          ),
          Flexible(child: ownText(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, letterSpacing: -.2))),
        ],
      );

Widget _oldTab(_SectionTab tab) => Pressable(
  onTap: tab.onTap,
  railEntry: tab.selected,
  focusInset: const EdgeInsetsDirectional.fromSTEB(-10, -6, 18, 8),
  builder: (context, hovered, _) => Padding(
    padding: const EdgeInsetsDirectional.only(end: 28),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: ownText(
            tab.label,
            style: TextStyle(fontSize: 15, fontWeight: tab.selected ? FontWeight.w800 : FontWeight.w600, color: tab.selected || hovered ? VyseColors.text : VyseColors.textDim),
          ),
        ),
        AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          height: 2,
          width: tab.selected ? 28 : 0,
          decoration: BoxDecoration(color: VyseColors.accent, borderRadius: BorderRadius.circular(1)),
        ),
      ],
    ),
  ),
);

/// [child] over [backdrop] on the old page; [child] on the new one.
class _OldPage extends StatelessWidget {
  const _OldPage({required this.backdrop, required this.child});
  final Widget Function() backdrop;
  final Widget child;

  @override
  Widget build(BuildContext context) => !_old
      ? child
      : ColoredBox(
          color: VyseColors.bg,
          child: Stack(children: [Positioned.fill(child: backdrop()), child]),
        );
}

/// [block] with the room above it that puts its foot at the foot of the first screen: [taken] is
/// gone already (above and below), [tall] is how tall it was found to be.
List<Widget> _oldRoom(BuildContext context, Widget block, double taken, double? tall, ValueChanged<double> onTall) {
  final screen = MediaQuery.sizeOf(context).height;
  return [
    AnimatedContainer(
      duration: Lean.on ? Duration.zero : const Duration(milliseconds: 380),
      curve: Curves.easeOutCubic,
      height: tall == null ? screen * .2 : (screen - taken - 48 - tall).clamp(24.0, double.infinity),
    ),
    _MeasureSize(onChange: (s) => onTall(s.height), child: block),
  ];
}

/// Reports its child's size after each layout that changes it.
class _MeasureSize extends SingleChildRenderObjectWidget {
  const _MeasureSize({required this.onChange, required super.child});
  final ValueChanged<Size> onChange;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMeasureSize(onChange);

  @override
  void updateRenderObject(BuildContext context, _RenderMeasureSize renderObject) => renderObject.onChange = onChange;
}

class _RenderMeasureSize extends RenderProxyBox {
  _RenderMeasureSize(this.onChange);
  ValueChanged<Size> onChange;
  Size? _last;

  @override
  void performLayout() {
    super.performLayout();
    if (size == _last) return;
    _last = size;
    final s = size;
    WidgetsBinding.instance.addPostFrameCallback((_) => onChange(s));
  }
}

class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.media, required this.scroll});
  final Media media;
  final ScrollController scroll;

  @override
  Widget build(BuildContext context) {
    final size = Layout.isPhone(context) ? 'w780' : backdropSize;
    final url = media.backdrop(size) ?? (media.isAddon ? media.poster(size) : null);
    return _OldArt(url: url, fallback: media.isAddon && url != media.poster(size) ? media.poster(size) : null, small: media.backdrop() ?? (media.isAddon ? media.poster() : null), scroll: scroll);
  }
}

/// Like a show's: 16:9 fan art when the anime databases have it, else AniList's banner or cover.
class _AnimeBackdrop extends StatelessWidget {
  const _AnimeBackdrop({required this.anime, required this.extras, required this.scroll});
  final Anime anime;
  final Future<AnimeExtras> extras;
  final ScrollController scroll;

  @override
  Widget build(BuildContext context) => _AnimeArt(
    anime: anime,
    extras: extras,
    builder: (context, url) => _OldArt(url: url, scroll: scroll, bare: animeColor(anime)),
  );
}

/// The artwork over the whole page, dimmed, darker on the left behind the words and melting into
/// the page at its foot, darker still as the page is scrolled.
class _OldArt extends StatelessWidget {
  const _OldArt({required this.url, required this.scroll, this.fallback, this.small, this.bare});
  final String? url;
  final ScrollController scroll;

  /// In place of [url] when it can't be had; a copy a card left in memory, while it loads.
  final String? fallback, small;

  /// The page's colour with no picture.
  final Color? bare;

  @override
  Widget build(BuildContext context) {
    final bg = VyseColors.bg;
    final u = url, other = fallback, copy = small;
    CachedNetworkImage picture(String from, Color dim, {Widget Function()? waiting, Widget Function()? failed}) => CachedNetworkImage(
      imageUrl: from,
      httpHeaders: NetImage.effectiveHeaders(from),
      fit: BoxFit.cover,
      alignment: const Alignment(.4, -.3),
      memCacheWidth: screenDecodeWidth(context),
      filterQuality: FilterQuality.low,
      fadeInDuration: Lean.on ? Duration.zero : const Duration(milliseconds: 500),
      // (the even dim is painted with the picture, not as one more layer over the screen)
      color: dim,
      colorBlendMode: BlendMode.srcOver,
      placeholder: (_, _) => waiting?.call() ?? ColoredBox(color: bg),
      errorWidget: (_, _, _) => failed?.call() ?? ColoredBox(color: bg),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        if (u == null)
          ColoredBox(color: bare == null ? bg : Color.alphaBlend(bg.withValues(alpha: .58), Color.alphaBlend(bare!.withValues(alpha: .25), bg)))
        else
          ScrollVeil(
            scroll: scroll,
            base: .58,
            builder: (context, dim) => TweenAnimationBuilder<double>(
              key: ValueKey(u),
              tween: Tween(begin: Lean.on ? 1.0 : 1.06, end: 1.0),
              duration: Lean.on ? Duration.zero : const Duration(milliseconds: 1600),
              curve: Curves.easeOutCubic,
              builder: (_, s, child) => Transform.scale(scale: s, child: child),
              child: picture(
                u,
                dim,
                waiting: copy == null
                    ? null
                    : () => Image(
                        image: NetImage.decodedCopy(copy) ?? ResizeImage(CachedNetworkImageProvider(copy, headers: NetImage.effectiveHeaders(copy)), width: screenDecodeWidth(context)),
                        fit: BoxFit.cover,
                        color: dim,
                        colorBlendMode: BlendMode.srcOver,
                      ),
                failed: other == null ? null : () => picture(other, dim),
              ),
            ),
          ),
        Scrim.left(alphas: const [.75, .2, 0], stops: const [0, .45, .8]),
        Scrim.bottom(alphas: const [1, .6, 0], stops: const [0, .3, .65]),
        if (!Lean.on)
          IgnorePointer(
            child: ListenableBuilder(
              listenable: scroll,
              builder: (context, _) => ColoredBox(color: bg.withValues(alpha: .55 * (scroll.hasClients ? (scroll.offset / 500).clamp(0.0, 1.0) : 0.0))),
            ),
          ),
      ],
    );
  }
}

// ───────────────────────── Trailers ─────────────────────────

/// Which of a title's [videos] are trailers, the best first.
List<Video> _trailersOf(Iterable<Video> videos) => [for (final v in videos) if (v.type == 'Trailer' || v.type == 'Teaser') v];

/// [frame], with the first of [trailers] that plays here playing in it by itself where that is so (widgets/trailer_frame.dart).
Widget _withTrailer(BuildContext context, List<Video> trailers, String of, Widget frame) => !TrailerFrame.offered
    ? frame
    : TrailerFrame(
        videos: [for (final v in trailers) v.key],
        radius: Look.sheet,
        onOpen: (id) => _playTrailer(context, trailers.firstWhere((v) => v.key == id, orElse: () => trailers.first), of, trailers),
        child: frame,
      );

/// Plays [video] in VyseTV's player. One YouTube doesn't play in this country, or took down, gives
/// way to the next of [others]; on YouTube only when none can be had for another reason.
Future<void> _playTrailer(BuildContext context, Video video, String of, [List<Video> others = const []]) async {
  if (_finding) return;
  _finding = true;
  // (said only when it takes long enough to wonder)
  final slow = Timer(const Duration(milliseconds: 700), () {
    if (context.mounted) showToast(context, Text(tr('Getting the trailer…'), style: const TextStyle(fontSize: 13)), icon: Icons.movie_outlined);
  });
  var plays = video;
  TrailerStream? found;
  try {
    found = await YtTrailer.of(video.key);
    if (found == null && YtTrailer.empty(video.key)) {
      final rest = [for (final v in others) if (v.key != video.key) v];
      if (await YtTrailer.firstOf([for (final v in rest) v.key]) case (final id, final s)) {
        plays = rest.firstWhere((v) => v.key == id);
        found = s;
      }
    }
  } finally {
    slow.cancel();
    _finding = false;
  }
  if (!context.mounted) return;
  if (found == null && YtTrailer.refused(video.key)) {
    return showToast(context, Text(tr("YouTube doesn't play this trailer in your country, or took it down"), style: const TextStyle(fontSize: 13)), icon: Icons.movie_outlined);
  }
  if (found == null) return _open(context, video.url);
  if (plays != video) {
    showToast(context, Text(tr("YouTube doesn't play that one here. This is another trailer"), style: const TextStyle(fontSize: 13)), icon: Icons.movie_outlined);
  }
  await playDirect(
    context,
    DirectPlayback(title: '$of · ${plays.name}', url: found.url, headers: found.headers, hls: found.hls, label: tr('Trailer'), note: tr('From YouTube'), downloadable: false),
  );
}

bool _finding = false;
