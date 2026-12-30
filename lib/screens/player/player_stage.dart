import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/look.dart';
import '../../data/sources/addons.dart';
import '../../data/sources/badges.dart';
import '../../dpad/dpad_traversal.dart';
import '../../widgets/common.dart';
import '../../widgets/section_chrome.dart' show NetImage;
import 'player_chrome.dart';
import 'sources_page.dart' show AddonLogo, BadgeRow;
import '../../widgets/liquid.dart';
import '../../core/liquid.dart';
import '../../widgets/story.dart';
import '../../data/catalog/tmdb.dart' show Media;

/// The player's controls in VyseTV's own layout (Settings > Appearance > Player > Player layout:
/// VyseTV). Play is large in the middle of the picture; the title stands large at the foot over
/// the rail; and under the rail is the menu bar, every menu by its icon and its name. The menus
/// themselves rise over that bar (player_deck.dart). The classic layout is player_chrome.dart's
/// dock and player_menus.dart's card; both are given the same callbacks by the page, so whatever
/// one can do the other can.

const _soft = Color(0xD9FFFFFF);

/// One thing the tools can do: the same list is drawn as words, as icons, or as icons with their
/// names under them, by how much room there is.
@immutable
class StageTool {
  const StageTool({required this.label, required this.icon, required this.tooltip, required this.onTap, this.on = false, this.wordless = false, this.aside = false, this.open = false, this.main = false, this.detail});

  /// Liquid Glass: kept in sight. The others are behind one key (Stage More).
  final bool main;

  /// What it is set to, beside its name in that list.
  final String? detail;

  /// Its menu is open: lit white, and pressing it again closes it.
  final bool open;

  /// In a word: "Subtitles", "1.25x".
  final String label;
  final IconData icon;

  /// With its key: "Subtitles (C)".
  final String tooltip;
  final VoidCallback onTap;

  /// In use: the visor under it.
  final bool on;

  /// Drawn as its icon even where there is room for words: what an icon says better (full screen).
  final bool wordless;

  /// On a phone held upright, a key over the rail rather than one of the named tools under it.
  final bool aside;
}

/// What is playing, along the top: the title's logo or name with the episode under it, then where
/// it is playing from. [leading] and [trailing] are the page's own buttons (Back; the room's, the
/// small window's, the lock's).
class StageTop extends StatelessWidget {
  const StageTop({
    super.key,
    required this.leading,
    required this.trailing,
    this.title,
    this.logo,
    this.episode,
    this.source,
    this.addon,
    this.badges = const [],
    this.onSource,
    this.phone = false,
    this.onEdge,
  });
  final List<Widget> leading, trailing;

  /// Null: no title (a room's small tile).
  final String? title;
  final Future<String?>? logo;
  final String? episode, source;
  final Addon? addon;
  final List<SourceBadge> badges;
  final VoidCallback? onSource;
  final bool phone;
  final bool Function(TraversalDirection)? onEdge;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final upright = c.maxWidth < 560;
      final source = onSource == null ? null : _Source(label: this.source ?? '', addon: addon, badges: c.maxWidth < 900 ? const [] : badges, onTap: onSource!);
      return DpadRail(
        onEdge: onEdge,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ...leading,
                if (title != null) Expanded(child: _Title(title: title!, logo: logo, episode: episode, phone: phone)) else const Spacer(),
                const SizedBox(width: 12),
                if (source != null && !upright) ...[source, const SizedBox(width: 6)],
                ...trailing,
              ],
            ),
            // (a phone held upright: on a line of its own, so the title keeps its room)
            if (source != null && upright) Padding(padding: const EdgeInsetsDirectional.only(start: 6, top: 8), child: source),
          ],
        ),
      );
    },
  );
}

class _Title extends StatelessWidget {
  const _Title({required this.title, this.logo, this.episode, required this.phone});
  final String title;
  final Future<String?>? logo;
  final String? episode;
  final bool phone;

  @override
  Widget build(BuildContext context) {
    final name = ownText(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: phone ? 18 : 26, height: leading(1.1), fontWeight: FontWeight.w700, letterSpacing: tracking(phone ? -.4 : -.9), color: Colors.white),
    );
    final wide = phone ? 170.0 : 240.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        FutureBuilder<String?>(
          future: logo,
          builder: (context, snap) => snap.data == null
              ? name
              : ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: phone ? 32 : 48, maxWidth: wide),
                  child: Image(
                    // (decoded as wide as it is drawn: a logo's file can be 2000 wide)
                    image: ResizeImage.resizeIfNeeded(NetImage.decodeWidthFor(context, wide), null, CachedNetworkImageProvider(snap.data!)),
                    fit: BoxFit.contain,
                    alignment: AlignmentDirectional.centerStart,
                    semanticLabel: title,
                    errorBuilder: (_, _, _) => name,
                  ),
                ),
        ),
        if (episode != null) ...[
          SizedBox(height: phone ? 3 : 6),
          ownText(
            episode!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: phone ? 12.5 : 14.5, fontWeight: FontWeight.w500, color: _soft),
          ),
        ],
      ],
    );
  }
}

/// Where it is playing from, and the way to another: the source's name, with its badges where
/// there is room.
class _Source extends StatelessWidget {
  const _Source({required this.label, required this.addon, required this.badges, required this.onTap});
  final String label;
  final Addon? addon;
  final List<SourceBadge> badges;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: tr('Change source'),
    onTap: onTap,
    builder: (context, hovered, pressed) => AnimatedContainer(
      duration: Look.quick,
      height: 38,
      padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 8, 0),
      decoration: Look.box(
        borderRadius: BorderRadius.circular(14),
        color: Colors.white.withValues(alpha: pressed ? .28 : (hovered ? .22 : .13)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (addon != null) ...[AddonLogo(addon: addon!, size: 18), const SizedBox(width: 8)],
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 230),
            child: ownText(label, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white)),
          ),
          if (badges.isNotEmpty) ...[const SizedBox(width: 10), BadgeRow(badges: badges, height: 13)],
          const SizedBox(width: 2),
          const Icon(Icons.expand_more_rounded, size: 19, color: _soft),
        ],
      ),
    ),
  );
}

/// The seek rail with the time at both its ends: how far in on the left, how much is left on the
/// right, and over it the chapter and when it will end.
class StageRail extends StatelessWidget {
  const StageRail({super.key, required this.position, required this.duration, required this.rail, this.chapters = const [], this.rate = 1, this.phone = false, this.aside = const [], this.keys});

  /// Liquid Glass: the player's few keys, in place of [aside].
  final Widget? keys;
  final ValueListenable<Duration> position, duration;
  final List<PlayerChapter> chapters;
  final double rate;
  final bool phone;

  /// Keys at the end of the line over the rail ([StageTool.aside]).
  final List<StageTool> aside;

  /// The page's [PlayerRail].
  final Widget rail;

  @override
  Widget build(BuildContext context) {
    const time = TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: Colors.white, fontFeatures: [FontFeature.tabularFigures()]);
    const quiet = TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: Color(0xB3FFFFFF), fontFeatures: [FontFeature.tabularFigures()]);
    return AnimatedBuilder(
      animation: Listenable.merge([position, duration]),
      child: rail,
      builder: (context, rail) {
        final p = position.value, d = duration.value;
        final left = d - p;
        final known = d > Duration.zero;
        final chapter = chapterAt(chapters, p)?.title ?? '';
        final ends = known ? DateTime.now().add(left * (1 / (rate <= 0 ? 1 : rate))) : null;
        // (wide enough for the longest it will show, so the rail does not move as it plays)
        final room = known && d.inHours > 0 ? 66.0 : 46.0;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (chapter.isNotEmpty || ends != null || aside.isNotEmpty || keys != null)
              Padding(
                padding: EdgeInsets.only(bottom: aside.isEmpty && keys == null ? 4 : 0),
                child: Row(
                  children: [
                    // (with keys at the end of the line, the time it ends comes first)
                    if ((aside.isNotEmpty || keys != null) && ends != null) ...[Text(tr('Ends {TimeOfDay}', {'TimeOfDay': TimeOfDay.fromDateTime(ends).format(context)}), style: quiet), const SizedBox(width: 12)],
                    Expanded(child: ownText(chapter, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white))),
                    if (aside.isEmpty && keys == null && ends != null) Text(tr('Ends {TimeOfDay}', {'TimeOfDay': TimeOfDay.fromDateTime(ends).format(context)}), style: quiet),
                    ?keys,
                    for (final t in aside) StageKey(icon: t.icon, tooltip: t.tooltip, onTap: t.onTap, on: t.on, width: 42),
                  ],
                ),
              ),
            LeftToRight(child: Row(
              children: [
                SizedBox(width: room, child: ownText(formatTime(p), maxLines: 1, softWrap: false, style: time)),
                Expanded(child: rail!),
                SizedBox(
                  width: room + 8,
                  child: Semantics(
                    label: known ? tr('{formatTime} left of {formatTime2}', {'formatTime': formatTime(left), 'formatTime2': formatTime(d)}) : null,
                    child: ownText(known ? '-${formatTime(left)}' : '--:--', maxLines: 1, softWrap: false, textAlign: TextAlign.end, style: quiet),
                  ),
                ),
              ],
            )),
            SizedBox(height: phone ? 2 : 8),
          ],
        );
      },
    );
  }
}

/// What is playing, large over the rail at the left, as a film's own title card: its logo or its
/// name, the episode, and while it is paused what it is about.
class StageTitle extends StatelessWidget {
  const StageTitle({super.key, required this.title, this.logo, this.episode, this.about, this.media});
  final String title;
  final Future<String?>? logo;
  final String? episode, about;

  /// Whose plot [about] is.
  final Media? media;

  @override
  Widget build(BuildContext context) {
    final name = ownText(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: Look.display(46).copyWith(color: Colors.white));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FutureBuilder<String?>(
          future: logo,
          builder: (context, snap) => snap.data == null
              ? name
              : ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 112, maxWidth: 400),
                  child: Image(
                    image: ResizeImage.resizeIfNeeded(NetImage.decodeWidthFor(context, 400), null, CachedNetworkImageProvider(snap.data!)),
                    fit: BoxFit.contain,
                    alignment: AlignmentDirectional.bottomStart,
                    semanticLabel: title,
                    errorBuilder: (_, _, _) => name,
                  ),
                ),
        ),
        if (episode != null) ...[
          const SizedBox(height: 12),
          ownText(
            episode!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, letterSpacing: -.2, color: Colors.white),
          ),
        ],
        AnimatedSize(
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          alignment: AlignmentDirectional.topStart,
          child: about == null || about!.isEmpty
              ? const SizedBox(width: 0)
              : Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Story(text: about!, about: media, builder: (context, plot) => ownText(plot, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, height: 1.5, color: _soft))),
                ),
        ),
      ],
    );
  }
}

/// The menu bar along the foot: every menu by its icon and its name, in the middle, with the
/// volume at the left and the window's own keys at the right. A menu that is open is lit white.
class StageDock extends StatelessWidget {
  const StageDock({super.key, required this.tools, this.volume, this.onMore});

  /// Told while the list behind More is open (the controls then stay up).
  final ValueChanged<bool>? onMore;
  final List<StageTool> tools;

  /// The volume control ([PlayerVolume]); null where the device has its own. Given whether there
  /// is room for its slider.
  final Widget Function(bool slider)? volume;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      // (a room's small tile has no ends to speak of: everything in one row that slides)
      final tiny = c.maxWidth < 420;
      final menus = [
        for (final t in tools)
          if (!t.wordless || tiny) t,
      ];
      final keys = [
        for (final t in tools)
          if (t.wordless && !tiny) t,
      ];
      final slider = c.maxWidth >= 860;
      if (Liquid.on) {
        return SizedBox(
          height: 52,
          child: Row(children: [if (volume != null) VideoGlass(padding: EdgeInsetsDirectional.fromSTEB(5, 5, c.maxWidth >= 560 ? 14 : 5, 5), child: volume!(c.maxWidth >= 560)), const Spacer(), StageKeys(tools: tools, onMore: onMore)]),
        );
      }
      final key = slider ? 46.0 : 38.0;
      final ends = math.max(volume == null ? 0.0 : (slider ? 140.0 : 40.0), keys.length * key);
      final middle = c.maxWidth - 2 * ends;
      // (the words are short and known: near enough to choose by)
      final inline = middle >= menus.fold(0.0, (w, t) => w + 62 + t.label.length * 8.4);
      final each = (middle / math.max(1, menus.length) - 2).clamp(50.0, 84.0);
      return SizedBox(
        height: 64,
        child: Row(
          children: [
            SizedBox(
              width: ends,
              child: Align(alignment: AlignmentDirectional.centerStart, child: volume?.call(slider)),
            ),
            Expanded(
              child: Center(
                // (a window too narrow for all of them slides them along: none is ever missing)
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [for (final t in menus) _MenuKey(tool: t, inline: inline, width: inline ? null : each)],
                  ),
                ),
              ),
            ),
            SizedBox(
              width: ends,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [for (final t in keys) StageKey(key: ValueKey('${t.label} $key'), icon: t.icon, tooltip: t.tooltip, onTap: t.onTap, on: t.on, width: key)],
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// Liquid Glass's player has only a few keys: the ones reached for while watching
/// ([StageTool.main]), and More, which pours out a list of all the rest with what each is set to.
/// No bar, no words. The drop lies under the one whose menu is open (More, for those behind it).
class StageKeys extends StatelessWidget {
  const StageKeys({super.key, required this.tools, this.onMore, this.width = 46});
  final List<StageTool> tools;
  final ValueChanged<bool>? onMore;
  final double width;

  Future<void> _more(BuildContext context, List<StageTool> rest) async {
    final overlay = Navigator.of(context, rootNavigator: true).overlay!.context.findRenderObject()! as RenderBox;
    final box = context.findRenderObject()! as RenderBox;
    final at = MatrixUtils.transformRect(box.getTransformTo(overlay), Offset.zero & box.size);
    onMore?.call(true);
    final picked = await showLiquidPanel<StageTool>(
      context,
      from: at,
      place: LiquidBeside(at),
      label: tr('More'),
      overVideo: true,
      builder: (panel) => SizedBox(
        width: 268,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [for (final (i, t) in rest.indexed) _MoreRow(tool: t, first: i == 0, onTap: () => Navigator.of(panel).pop(t))],
          ),
        ),
      ),
    );
    onMore?.call(false);
    picked?.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final shown = [for (final t in tools) if (t.main) t], rest = [for (final t in tools) if (!t.main) t];
    final open = shown.indexWhere((t) => t.open);
    return VideoGlass(
     padding: const EdgeInsets.all(2),
     child: LiquidTrack(
      selected: open >= 0 ? open : (rest.any((t) => t.open) ? 'more' : null),
      onDark: true,
      overVideo: true,
      color: const Color(0x33FFFFFF),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // (the window's own key stays at the very end)
          for (final (i, t) in shown.indexed)
            if (!t.wordless) LiquidSpot(id: i, child: _key(t)),
          if (rest.isNotEmpty)
            LiquidSpot(
              id: 'more',
              child: Builder(builder: (context) => StageKey(icon: Icons.more_horiz_rounded, tooltip: tr('More'), onTap: () => _more(context, rest), on: rest.any((t) => t.on && !t.open), width: width)),
            ),
          for (final t in shown)
            if (t.wordless) _key(t),
        ],
      ),
     ),
    );
  }

  Widget _key(StageTool t) => StageKey(key: ValueKey(t.label), icon: t.icon, tooltip: t.tooltip, onTap: t.onTap, on: t.on && !t.open, width: width);
}

class _MoreRow extends StatelessWidget {
  const _MoreRow({required this.tool, required this.first, required this.onTap});
  final StageTool tool;
  final bool first;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final name = tool.tooltip.split(' (').first, detail = tool.detail?.trim() ?? '';
    return Pressable(
      onTap: onTap,
      autofocus: first,
      focusRadius: 18,
      builder: (context, hovered, pressed) => Container(
        height: 46,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), color: Colors.white.withValues(alpha: pressed ? .2 : (hovered || tool.open ? .12 : 0))),
        child: Row(
          children: [
            Icon(tool.icon, size: 21, color: Colors.white),
            const SizedBox(width: 14),
            ownText(name, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, letterSpacing: -.1, color: Colors.white)),
            const SizedBox(width: 14),
            Expanded(
              child: ownText(detail, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.end, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: Color(0x99FFFFFF))),
            ),
          ],
        ),
      ),
    );
  }
}

/// One menu of the bar: its icon and its name, beside each other or one over the other.
class _MenuKey extends StatelessWidget {
  const _MenuKey({required this.tool, required this.inline, this.width});
  final StageTool tool;
  final bool inline;
  final double? width;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: tool.tooltip,
    onTap: tool.onTap,
    focusRadius: inline ? 18 : 16,
    builder: (context, hovered, pressed) {
      final ink = tool.open ? Colors.black : (hovered || tool.on ? Colors.white : _soft);
      final word = ownText(
        tool.label,
        maxLines: 1,
        softWrap: false,
        style: TextStyle(
          fontSize: inline ? 15 : 11.5,
          height: 1.1,
          fontWeight: FontWeight.w600,
          letterSpacing: tracking(inline ? -.2 : 0),
          color: ink,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      );
      return Squish(
        scale: pressed ? .95 : 1,
        duration: Look.quick,
        child: AnimatedContainer(
          // (another shape is another key: its width is never on the way from one to the other)
          key: ValueKey(inline),
          duration: const Duration(milliseconds: 180),
          height: inline ? 50 : 56,
          width: width,
          margin: const EdgeInsets.symmetric(horizontal: 1),
          padding: EdgeInsets.symmetric(horizontal: inline ? 14 : 3),
          decoration: Look.box(
            borderRadius: BorderRadius.circular(inline ? 18 : 16),
            color: tool.open ? Colors.white : Colors.white.withValues(alpha: hovered ? .15 : 0),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (inline)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [Icon(tool.icon, size: 22, color: ink), const SizedBox(width: 8), word],
                )
              else
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(tool.icon, size: 22, color: ink),
                    const SizedBox(height: 4),
                    FittedBox(fit: BoxFit.scaleDown, child: word),
                  ],
                ),
              Positioned(bottom: inline ? 4 : 1, child: Visor(on: tool.on && !tool.open, length: 14)),
            ],
          ),
        ),
      );
    },
  );
}

/// An icon on its own.
class StageKey extends StatelessWidget {
  const StageKey({super.key, required this.icon, required this.tooltip, required this.onTap, this.size = 24, this.on = false, this.width = 46, this.glass = false});

  /// Liquid Glass: a round key of its own, not one of a row on one pill.
  final bool glass;
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final double size;
  final bool on;
  final double width;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: tooltip,
    onTap: onTap,
    builder: (context, hovered, pressed) => Squish(
      scale: pressed ? .9 : 1,
      duration: Look.quick,
      child: _onGlass(
       hovered,
       AnimatedContainer(
        duration: Look.quick,
        width: width,
        height: Liquid.on ? width : math.max(46, size * 1.35),
        decoration: Liquid.on
            ? Look.box(borderRadius: BorderRadius.circular(99), color: hovered && !glass ? const Color(0x26FFFFFF) : const Color(0x00FFFFFF))
            : Look.box(borderRadius: BorderRadius.circular(math.max(16, size * .45)), color: Colors.white.withValues(alpha: hovered ? .15 : 0)),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Icon(icon, size: size, color: hovered || on ? Colors.white : _soft),
            Positioned(bottom: 4, child: Visor(on: on, length: 14)),
          ],
        ),
       ),
      ),
    ),
  );

  Widget _onGlass(bool hovered, Widget key) => glass && Liquid.on ? VideoGlass(lit: hovered, child: key) : key;
}

/// The transport, in the middle of the picture where the eye and the thumbs are: the skips beside a big Play, the
/// episodes either side of them. [play] is the page's Play (it turns into the spinner).
class StageTransport extends StatelessWidget {
  const StageTransport({super.key, required this.play, required this.seekSeconds, required this.onBack, required this.onForward, this.onPrevious, this.onNext, this.note, this.scale = 1});

  /// A computer's is larger than a phone's.
  final double scale;
  final Widget play;
  final int seekSeconds;
  final VoidCallback onBack, onForward;
  final VoidCallback? onPrevious, onNext;
  final String? note;

  // (the same way round in every language, as the picture and the seek bar are)
  @override
  Widget build(BuildContext context) => LeftToRight(child: Builder(builder: _build));

  Widget _build(BuildContext context) {
    final (back, fwd) = skipIcons(seekSeconds);
    final episodes = onPrevious != null || onNext != null;
    final gap = (MediaQuery.sizeOf(context).width < 380 ? 8.0 : 18.0) * (scale > 1 ? 1.7 : 1);
    final side = 46 * scale, skip = 34 * scale, jump = 30 * scale;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // (shrunk rather than cut at a large interface size)
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (episodes) ...[
                onPrevious == null ? SizedBox(width: side) : StageKey(icon: Icons.skip_previous_rounded, tooltip: scale > 1 ? tr('Previous episode (P)') : tr('Previous episode'), onTap: onPrevious!, size: jump, width: side),
                SizedBox(width: gap),
              ],
              StageKey(icon: back, tooltip: tr('Back {seekSeconds}s', {'seekSeconds': seekSeconds}), onTap: onBack, size: Liquid.on ? skip * .86 : skip, width: Liquid.on ? side * 1.12 : side, glass: true),
              SizedBox(width: gap),
              play,
              SizedBox(width: gap),
              StageKey(icon: fwd, tooltip: tr('Forward {seekSeconds}s', {'seekSeconds': seekSeconds}), onTap: onForward, size: Liquid.on ? skip * .86 : skip, width: Liquid.on ? side * 1.12 : side, glass: true),
              if (episodes) ...[
                SizedBox(width: gap),
                onNext == null ? SizedBox(width: side) : StageKey(icon: Icons.skip_next_rounded, tooltip: scale > 1 ? tr('Next episode (N)') : tr('Next episode'), onTap: onNext!, size: jump, width: side),
              ],
            ],
          ),
        ),
        if (note != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 14, 28, 0),
            child: ownText(note!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13, color: _soft)),
          ),
      ],
    );
  }
}

/// A phone's tools: each icon with its name under it, sharing the width. All of them are in sight.
class StagePhoneTools extends StatelessWidget {
  const StagePhoneTools({super.key, required this.tools});
  final List<StageTool> tools;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 56,
    child: Row(
      children: [
        for (final t in tools)
          Expanded(
            child: Pressable(
              tooltip: t.tooltip,
              onTap: t.onTap,
              focusInset: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
              focusRadius: 15,
              builder: (context, _, pressed) => Squish(
                scale: pressed ? .92 : 1,
                duration: Look.quick,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  decoration: Look.box(borderRadius: BorderRadius.circular(16), color: Colors.white.withValues(alpha: t.open ? 1 : 0)),
                  child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(t.icon, size: 23, color: t.open ? Colors.black : (t.on ? Colors.white : _soft)),
                    const SizedBox(height: 4),
                    // (a little smaller rather than cut, where the row is short of room)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: ownText(t.label, maxLines: 1, softWrap: false, style: TextStyle(fontSize: 11, height: 1.1, fontWeight: FontWeight.w600, color: t.open ? Colors.black : (t.on ? Colors.white : _soft))),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Visor(on: t.on && !t.open, length: 14),
                  ],
                ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}
