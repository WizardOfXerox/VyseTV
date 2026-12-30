part of 'downloads_page.dart';

/// Compact rolling throughput sparkline shown beside the active downloads header.
class _SpeedSparkline extends StatelessWidget {
  const _SpeedSparkline({required this.samples});
  final List<double> samples;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 72,
    height: 22,
    child: CustomPaint(
      painter: _SparkPainter(samples: samples, color: VyseColors.accent),
    ),
  );
}

class _SparkPainter extends CustomPainter {
  const _SparkPainter({required this.samples, required this.color});
  final List<double> samples;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (samples.length < 2) return;
    final peak = math.max(1024.0, samples.reduce(math.max));
    final path = Path();
    for (var i = 0; i < samples.length; i++) {
      final x = i / (samples.length - 1) * size.width;
      final y = size.height - (samples[i] / peak).clamp(0.0, 1.0) * (size.height - 2) - 1;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.8
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_SparkPainter old) => old.samples != samples || old.color != color;
}

/// Where a menu opens: the control it is for, and the point pressed (null: from a remote).
typedef _OnMenu = void Function(BuildContext card, Offset? at);

/// What everything takes on this device, and how much of it is each shelf's: one bar of light in
/// steps, brightest for the most.
class _Storage extends StatelessWidget {
  const _Storage({required this.sets});
  final List<SavedSet> sets;

  @override
  Widget build(BuildContext context) {
    final sizes = <Shelf, int>{};
    for (final s in sets) {
      sizes[s.shelf] = (sizes[s.shelf] ?? 0) + s.size;
    }
    final parts = sizes.entries.where((e) => e.value > 0).toList()..sort((a, b) => b.value.compareTo(a.value));
    final all = parts.fold(0, (n, e) => n + e.value);
    if (all == 0) return const SizedBox.shrink();
    Color shade(int i) => i == 0 ? VyseColors.accent : VyseColors.ink.withValues(alpha: math.max(.14, .62 - .14 * (i - 1)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: SizedBox(
            height: 8,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, e) in parts.indexed) ...[
                  if (i > 0) const SizedBox(width: 2),
                  // (never so thin that it can't be seen)
                  Expanded(flex: math.max(12, e.value * 1000 ~/ all), child: ColoredBox(color: shade(i))),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 11),
        Wrap(
          spacing: 18,
          runSpacing: 6,
          children: [
            _figure(null, tr('{size} in all', {'size': bytesLabel(all)}), true),
            if (parts.length > 1)
              for (final (i, e) in parts.indexed) _figure(shade(i), '${_shelfName(e.key)}  ${bytesLabel(e.value)}', false),
          ],
        ),
      ],
    );
  }

  Widget _figure(Color? dot, String text, bool strong) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (dot != null) ...[
        Container(width: 8, height: 8, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
        const SizedBox(width: 7),
      ],
      ownText(
        text,
        style: TextStyle(fontSize: 12.5, fontWeight: strong ? FontWeight.w700 : FontWeight.w500, color: strong ? VyseColors.text : VyseColors.textDim, fontFeatures: const [FontFeature.tabularFigures()]),
      ),
    ],
  );
}

/// A round button with an icon.
class _Round extends StatelessWidget {
  const _Round({required this.icon, required this.tooltip, required this.onTap, this.start = false, this.danger = false});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool start, danger;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: tooltip,
    onTap: onTap,
    autofocus: start,
    focusRadius: 21,
    builder: (context, hovered, pressed) => Squish(
      scale: pressed ? .94 : 1,
      duration: Look.quick,
      child: Container(
        width: 42,
        height: 42,
        decoration: Look.box(shape: BoxShape.circle, color: danger ? _red.withValues(alpha: hovered ? .3 : .17) : Look.fillFor(hovered)),
        child: Icon(icon, size: 20, color: danger ? _redInk : VyseColors.text),
      ),
    ),
  );
}

/// A word that is a button, with how many it is about.
class _Word extends StatelessWidget {
  const _Word(this.label, this.onTap, {this.count});
  final String label;
  final int? count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    focusRadius: Look.chip,
    builder: (context, hovered, _) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ownText(label, style: Look.label.copyWith(color: hovered ? VyseColors.text : VyseColors.textDim)),
          if (count != null) ...[const SizedBox(width: 6), ownText('$count', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: VyseColors.textFaint))],
        ],
      ),
    ),
  );
}

/// A button with an icon and a word: white for what the page is for, red for what can't be undone.
class _Button extends StatelessWidget {
  const _Button({required this.icon, required this.label, required this.onTap, this.primary = false, this.danger = false, this.start = false});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool primary, danger, start;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    autofocus: start,
    focusRadius: 21,
    builder: (context, hovered, pressed) {
      final ink = primary ? Colors.black : (danger ? _redInk : VyseColors.text);
      return Squish(
        scale: pressed ? .96 : 1,
        duration: Look.quick,
        child: AnimatedOpacity(
          opacity: onTap == null ? .4 : 1,
          duration: Look.quick,
          child: Container(
            height: 42,
            padding: const EdgeInsetsDirectional.fromSTEB(14, 0, 18, 0),
            decoration: Look.box(
              borderRadius: BorderRadius.circular(21),
              color: primary
                  ? (hovered ? Colors.white : const Color(0xFFF1F1F5))
                  : danger
                  ? _red.withValues(alpha: hovered ? .3 : .17)
                  : Look.fillFor(hovered),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 20, color: ink),
                const SizedBox(width: 7),
                Flexible(child: ownText(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: Look.label.copyWith(fontWeight: FontWeight.w700, color: ink))),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// The three dots, for a pointer or a finger: a remote holds OK on what they are on instead, so
/// they are never a stop of its own.
class _Dots extends StatelessWidget {
  const _Dots({required this.onTap, this.onArt = false});
  final ValueChanged<Offset> onTap;
  final bool onArt;

  @override
  Widget build(BuildContext context) => Builder(
    builder: (context) => Pressable(
      focusable: false,
      tooltip: tr('More'),
      onTap: () {
        final box = context.findRenderObject()! as RenderBox;
        onTap(box.localToGlobal(box.size.bottomLeft(Offset.zero)));
      },
      builder: (context, hovered, _) => Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(shape: BoxShape.circle, color: onArt ? Colors.black.withValues(alpha: hovered ? .8 : .55) : (hovered ? Look.fillHover : Colors.transparent)),
        child: Icon(Icons.more_horiz_rounded, size: 19, color: onArt ? Colors.white : VyseColors.textDim),
      ),
    ),
  );
}

/// A thin line of how far something is. [value] null: it runs back and forth.
class _Line extends StatelessWidget {
  const _Line(this.value, {this.color, this.height = 4});
  final double? value;
  final Color? color;
  final double height;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(height / 2),
    child: LinearProgressIndicator(value: value, minHeight: height, backgroundColor: VyseColors.ink.withValues(alpha: .12), color: color ?? VyseColors.accent),
  );
}

/// A cover, or its shelf's icon where there is none.
class _Art extends StatelessWidget {
  const _Art({required this.url, required this.shelf, required this.width, required this.height, this.radius = Look.chip});
  final String? url;
  final Shelf shelf;
  final double width, height, radius;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: SizedBox(
      width: width,
      height: height,
      child: url == null ? ColoredBox(color: VyseColors.surfaceHi, child: Icon(_shelfIcon(shelf), color: VyseColors.textFaint, size: 22)) : NetImage(url: url, fallback: _shelfIcon(shelf)),
    ),
  );
}

/// How a download is doing, in words.
String _status(DownloadItem d) {
  final got = bytesLabel(d.received), size = bytesLabel(d.expected);
  final pct = d.progress == null ? null : '${(d.progress! * 100).floor()}%';
  final audTag = switch ('${d.meta['audioTag'] ?? ''}') {
    'sub' => 'Sub',
    'dub' => 'Dub',
    'dual' => 'Dual',
    _ => '',
  };
  final srcName = '${d.meta['source'] ?? ''}'.trim();
  final subCodes = [for (final s in d.subtitles) if ((s['lang'] ?? '').isNotEmpty) s['lang']!.toUpperCase()].join('/');
  return switch (d.state) {
    DownloadState.queued => [tr('Waiting its turn'), if (audTag.isNotEmpty) audTag, if (srcName.isNotEmpty) srcName].join('  ·  '),
    DownloadState.running => [
      if (d.kind == DownloadKind.manga)
        d.parts == 0 ? tr('Starting…') : tr('{partsDone} of {parts} pages', {'partsDone': d.partsDone, 'parts': d.parts})
      else if (got.isEmpty)
        (d.kind == DownloadKind.torrent ? tr('Finding peers…') : tr('Starting…'))
      else
        size.isEmpty ? got : tr('{got} of {size}', {'got': got, 'size': size}),
      ?pct,
      if (audTag.isNotEmpty) audTag,
      if (srcName.isNotEmpty) srcName,
      if (d.speed >= 1024) '${bytesLabel(d.speed.round())}/s' else if (d.kind == DownloadKind.torrent && got.isNotEmpty) tr('waiting for peers'),
      if (d.secondsLeft case final s?) _left(s),
    ].join('  ·  '),
    DownloadState.paused => [tr('Paused'), ?pct, if (got.isNotEmpty) got, if (audTag.isNotEmpty) audTag, if (srcName.isNotEmpty) srcName].join('  ·  '),
    DownloadState.failed => d.error ?? tr("It couldn't be downloaded."),
    DownloadState.done => [
      if (d.kind == DownloadKind.manga && d.parts > 0) trn(d.parts, '{n} page', '{n} pages'),
      if (bytesLabel(d.total).isNotEmpty) bytesLabel(d.total),
      if (audTag.isNotEmpty) audTag,
      if (srcName.isNotEmpty) srcName,
      if (subCodes.isNotEmpty) '$subCodes sub',
      if (SavedSet.isHalfway(d)) tr('stopped at {n}', {'n': _clock(d.positionMs ~/ 1000)}) else if (SavedSet.isWatched(d)) tr('Watched'),
    ].join('  ·  '),
  };
}

/// What pressing a download does while it isn't finished: pause it, carry on, or try again.
(IconData, String, VoidCallback) _next(List<DownloadItem> items) {
  final moving = items.where(SavedSet.isMoving).toList();
  if (moving.isNotEmpty) {
    return (
      Icons.pause_rounded,
      tr('Pause'),
      () {
        for (final d in moving.reversed) {
          Downloads.instance.pause(d);
        }
      },
    );
  }
  final failed = items.every((d) => d.state == DownloadState.failed);
  return (
    failed ? Icons.refresh_rounded : Icons.play_arrow_rounded,
    failed ? tr('Try again') : tr('Resume'),
    () {
      for (final d in items) {
        Downloads.instance.resume(d);
      }
    },
  );
}

/// The round sign at the start of a row that says what pressing the row does.
class _Sign extends StatelessWidget {
  const _Sign(this.icon, {required this.lit, this.strong = false});
  final IconData icon;
  final bool lit, strong;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: Look.quick,
    width: 38,
    height: 38,
    decoration: Look.box(shape: BoxShape.circle, color: strong && lit ? Colors.white : Look.fillFor(lit)),
    child: Icon(icon, size: 21, color: strong && lit ? Colors.black : VyseColors.text),
  );
}

/// A right click, a long press and a held OK alike.
Widget _pressed(BuildContext context, {required VoidCallback onTap, required _OnMenu onMenu, double radius = Look.control, EdgeInsetsGeometry inset = EdgeInsets.zero, bool start = false, String? tooltip, required Widget Function(BuildContext context, bool hovered, bool pressed) builder}) => GestureDetector(
  onLongPressStart: (d) => onMenu(context, d.globalPosition),
  onSecondaryTapUp: (d) => onMenu(context, d.globalPosition),
  child: Pressable(onTap: onTap, onLongPress: () => onMenu(context, null), focusRadius: radius, focusInset: inset, autofocusFallback: start, tooltip: tooltip, builder: builder),
);

/// Something on its way, or stopped: a film, a song, or all that is missing of a show.
class _ComingRow extends StatelessWidget {
  const _ComingRow({required this.set, required this.items, required this.phone, required this.onMenu, this.start = false});
  final SavedSet? set;
  final List<DownloadItem> items;
  final bool phone, start;
  final _OnMenu onMenu;

  @override
  Widget build(BuildContext context) {
    final one = items.length == 1 ? items.single : null;
    final running = items.where((d) => d.state == DownloadState.running).toList();
    final failed = items.where((d) => d.state == DownloadState.failed).length;
    final moving = items.any(SavedSet.isMoving);
    final (icon, word, act) = _next(items);
    final total = set?.items.length ?? items.length;
    final done = total - items.length;
    final speed = running.fold<double>(0, (n, d) => n + d.speed);
    final title = one?.title ?? set?.title ?? trn(items.length, '{n} song', '{n} songs');
    final detail = one != null ? one.detail : (running.firstOrNull == null ? '' : [if (set == null) running.first.title, running.first.detail].where((s) => s.isNotEmpty).join(' · '));
    final status = one != null
        ? _status(one)
        : [
            if (set == null) trn(items.length, '{n} left', '{n} left') else tr('{done} of {total} ready', {'done': done, 'total': total}),
            if (!moving && failed < items.length) tr('Paused'),
            if (speed >= 1024) '${bytesLabel(speed.round())}/s',
            if (failed > 0) trn(failed, "{n} couldn't be downloaded", "{n} couldn't be downloaded"),
          ].join('  ·  ');
    final value = one != null ? one.progress : (set?.progress ?? items.fold<double>(0, (n, d) => n + (d.progress ?? 0)) / items.length);
    final bad = one?.state == DownloadState.failed;
    final square = set == null || set!.shelf == Shelf.music;
    return _pressed(
      context,
      onTap: act,
      onMenu: onMenu,
      radius: Look.card,
      start: start,
      builder: (context, hovered, pressed) => AnimatedContainer(
        duration: Look.quick,
        constraints: const BoxConstraints(minHeight: 88),
        padding: const EdgeInsets.all(10),
        decoration: Look.box(borderRadius: BorderRadius.circular(Look.card), color: Look.fillFor(hovered)),
        child: Row(
          children: [
            _Art(url: set?.cover ?? items.first.poster, shelf: set?.shelf ?? Shelf.music, width: square ? 56 : 44, height: square ? 56 : 66, radius: Look.inside(Look.card, 10)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(child: ownText(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: phone ? 14.5 : 15.5, fontWeight: FontWeight.w700, letterSpacing: tracking(-.2)))),
                      if (detail.isNotEmpty) ...[
                        const SizedBox(width: 9),
                        Flexible(child: ownText(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: VyseColors.textFaint))),
                      ],
                    ],
                  ),
                  const SizedBox(height: 9),
                  _Line(running.isNotEmpty && value == null ? null : (value ?? 0), color: bad ? _red : (moving ? null : VyseColors.textFaint)),
                  const SizedBox(height: 8),
                  ownText(
                    status,
                    maxLines: bad ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, height: 1.3, fontWeight: FontWeight.w500, color: bad ? _redInk : VyseColors.textDim, fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Semantics(label: word, child: _Sign(icon, lit: hovered)),
            if (!PlatformDetector.isTV()) ...[const SizedBox(width: 2), _Dots(onTap: (at) => onMenu(context, at))],
          ],
        ),
      ),
    );
  }
}

/// A film, a show, a series or a book: its cover and its name.
class _CoverCard extends StatelessWidget {
  const _CoverCard({super.key, required this.set, required this.onTap, required this.onMenu, this.picking = false, this.picked = false});
  final SavedSet set;
  final VoidCallback onTap;
  final _OnMenu onMenu;
  final bool picking, picked;

  @override
  Widget build(BuildContext context) {
    final one = set.single ? set.first : null;
    final ready = set.ready.length;
    final size = bytesLabel(set.size);
    final detail = [
      if (one == null)
        set.shelf == Shelf.manga || set.shelf == Shelf.novels || set.shelf == Shelf.audiobooks ? trn(ready, '{n} chapter', '{n} chapters') : trn(ready, '{n} episode', '{n} episodes')
      else if (SavedSet.isHalfway(one))
        tr('stopped at {n}', {'n': _clock(one.positionMs ~/ 1000)})
      else if (one.detail.isNotEmpty)
        one.detail,
      if (size.isNotEmpty) size,
    ].join(' · ');
    // (a finger has nothing to hover with: the dots are always there)
    final touch = (Platform.isAndroid || Platform.isIOS) && !PlatformDetector.isTV();
    return _pressed(
      context,
      onTap: onTap,
      onMenu: onMenu,
      radius: Look.card,
      inset: EdgeInsets.only(bottom: CardName.heightOf(context)),
      builder: (context, hovered, pressed) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Squish(
              scale: pressed ? .97 : (picking && !picked ? .95 : 1),
              duration: Look.quick,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(Look.card),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    set.cover == null
                        ? ColoredBox(color: VyseColors.surfaceHi, child: Center(child: Icon(_shelfIcon(set.shelf), color: VyseColors.textFaint, size: 34)))
                        : NetImage(url: set.cover, fallback: _shelfIcon(set.shelf)),
                    if (!PlatformDetector.isTV())
                      AnimatedOpacity(
                        duration: Look.quick,
                        opacity: hovered && !picking ? 1 : 0,
                        child: ColoredBox(
                          color: const Color(0x66000000),
                          child: Center(
                            child: Container(
                              width: 48,
                              height: 48,
                              decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.white),
                              child: Icon(one == null ? Icons.format_list_bulleted_rounded : Icons.play_arrow_rounded, color: Colors.black, size: one == null ? 24 : 30),
                            ),
                          ),
                        ),
                      ),
                    if (!picking && !PlatformDetector.isTV() && (hovered || touch)) PositionedDirectional(top: 7, end: 7, child: _Dots(onArt: true, onTap: (at) => onMenu(context, at))),
                    if (set.moving)
                      PositionedDirectional(
                        top: 8,
                        start: 8,
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.black.withValues(alpha: .6)),
                          child: const Icon(Icons.arrow_downward_rounded, size: 14, color: Colors.white),
                        ),
                      ),
                    if (one != null && SavedSet.isHalfway(one) && one.durationMs > 0) Positioned(left: 10, right: 10, bottom: 10, child: _Line(one.positionMs / one.durationMs)),
                    if (picking) PositionedDirectional(top: 8, end: 8, child: _Tick(on: picked)),
                  ],
                ),
              ),
            ),
          ),
          CardName(title: set.title, detail: detail),
        ],
      ),
    );
  }
}

class _Tick extends StatelessWidget {
  const _Tick({required this.on});
  final bool on;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: Look.quick,
    width: 26,
    height: 26,
    decoration: BoxDecoration(shape: BoxShape.circle, color: on ? VyseColors.accent : Colors.black.withValues(alpha: .55)),
    child: on ? Icon(Icons.check_rounded, size: 17, color: VyseColors.onAccent) : null,
  );
}

/// A song on this device.
class _SongRow extends StatelessWidget {
  const _SongRow({super.key, required this.song, required this.onTap, required this.onMenu, this.picking = false, this.picked = false});
  final DownloadItem song;
  final VoidCallback onTap;
  final _OnMenu onMenu;
  final bool picking, picked;

  static const height = 64.0;

  @override
  Widget build(BuildContext context) => _pressed(
    context,
    onTap: onTap,
    onMenu: onMenu,
    radius: Look.control,
    builder: (context, hovered, pressed) => AnimatedContainer(
      duration: Look.quick,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(Look.control), color: picked ? Look.fillStrong : (hovered ? Look.fill : Colors.transparent)),
      child: Row(
        children: [
          Stack(
            alignment: Alignment.center,
            children: [
              _Art(url: song.poster, shelf: Shelf.music, width: 48, height: 48, radius: Look.inside(Look.control, 6)),
              if (picking) _Tick(on: picked) else if (hovered && !PlatformDetector.isTV()) const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 28, shadows: [Shadow(blurRadius: 12)]),
            ],
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ownText(song.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, height: 1.2, fontWeight: FontWeight.w600)),
                if (song.detail.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  ownText(song.detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, height: 1.2, color: VyseColors.textDim)),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          ownText(bytesLabel(song.total), style: TextStyle(fontSize: 12, color: VyseColors.textFaint, fontFeatures: const [FontFeature.tabularFigures()])),
          if (!picking && !PlatformDetector.isTV()) _Dots(onTap: (at) => onMenu(context, at)),
        ],
      ),
    ),
  );
}
