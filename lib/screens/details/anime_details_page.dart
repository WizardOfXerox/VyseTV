part of 'details_page.dart';

// An anime's page: the same page as a film's or a show's (backdrop, info, tabs, the episode
// explorer), with everything about the title from AniList. It's part of the details page so the
// two share their pieces and look the same.

/// Opens an anime's page.
Future<void> openAnime(BuildContext context, Anime a, {String? heroTag}) =>
    besideRail(context).push(ShellRoute(child: AnimeDetailsPage(anime: a, heroTag: heroTag)));

/// AniList's cover colour ("#e4a15d"), for placeholders and glows.
Color? animeColor(Anime a) {
  final c = a.color;
  if (c == null || c.length != 7 || !c.startsWith('#')) return null;
  final v = int.tryParse(c.substring(1), radix: 16);
  return v == null ? null : Color(0xFF000000 | v);
}

/// "2d 4h", "5h 12m", "12m" until [at].
String airsIn(DateTime at) {
  final d = at.difference(DateTime.now());
  if (d.isNegative) return 'now';
  if (d.inDays > 0) return tr('{d}d {h}h', {'d': d.inDays, 'h': d.inHours % 24});
  if (d.inHours > 0) return tr('{h}h {m}m', {'h': d.inHours, 'm': d.inMinutes % 60});
  return tr('{m}m', {'m': d.inMinutes.clamp(1, 59)});
}

class AnimeDetailsPage extends StatefulWidget {
  const AnimeDetailsPage({super.key, required this.anime, this.heroTag});

  /// What the card already knew; the rest loads in.
  final Anime anime;
  final String? heroTag;

  @override
  State<AnimeDetailsPage> createState() => _AnimeDetailsPageState();
}

class _AnimeDetailsPageState extends State<AnimeDetailsPage> {
  final _scroll = ScrollController();
  late Future<Anime> _details = AniList.details(widget.anime.id);
  late final Future<AnimeExtras> _extras = AnimeExtras.of(widget.anime.id);
  Future<List<ExplorerEpisode>>? _episodes;
  String? _section;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _back() => Navigator.of(context).maybePop();

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    if (e.logicalKey == LogicalKeyboardKey.escape || e.logicalKey == LogicalKeyboardKey.backspace) {
      _back();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Every episode, worked out once the full details are in.
  Future<List<ExplorerEpisode>> _episodesOf(Anime a) => _episodes ??= Future.wait([
        AnimeExtras.episodesOf(a),
        AnimeFiller.forMalId(a.idMal),
      ]).then((res) {
        final list = res[0] as List<AnimeEpisode>;
        final flags = res[1] as Map<int, AnimeEpisodeFlag>;
        _names = {for (final e in list) if (e.title != 'Episode ${e.number}') e.number: e.title};
        _out = list.where((e) => !e.upcoming).length;
        return [
          for (final e in list)
            ExplorerEpisode(
              e.number,
              e.title,
              e.overview,
              e.image,
              e.image,
              e.aired,
              e.runtime,
              e.rating,
              notOut: e.upcoming,
              filler: flags[e.number]?.filler ?? false,
              recap: flags[e.number]?.recap ?? false,
            ),
        ];
      });
  Map<int, String> _names = const {};
  int? _out; // episodes out, once the list is in

  /// Plays [episode]; the Play button carries on where you were (see [_carryOn]).
  void _play(Anime a, [int? episode]) => openAnimePlayer(
    context,
    a,
    episode: episode ?? _carryOn(a).$1,
    episodes: _out ?? a.aired ?? a.episodes,
    names: _names,
  );

  /// "Random episode": any episode out so far, played as the episode list plays one.
  Future<void> _playRandom() async {
    Anime? a;
    (Season, ExplorerEpisode)? pick;
    try {
      // (the list is worked out from the full details: pressed before they are in, it waits)
      a = await _details;
      final eps = await _episodesOf(a);
      final now = DateTime.now();
      pick = await randomEpisode<ExplorerEpisode>(
        [Season(0, tr('Episodes'), eps.length, null, null)],
        (_) async => eps,
        (e) => !(e.notOut ?? (e.aired?.isAfter(now) ?? false)),
      );
    } catch (_) {}
    if (!mounted) return;
    if (a == null || pick == null) {
      showToast(context, Text(tr("Couldn't pick an episode"), style: const TextStyle(fontSize: 13)), icon: Icons.error_outline);
      return;
    }
    _play(a, pick.$2.number);
  }

  /// The episode the Play button plays, and what it says. The one you were part-way through
  /// ("Resume E5"); after one you finished, the next ("Play E6"), and the first again once the
  /// last one out was finished. Play used to resume the last episode recorded even when it was
  /// over, and only said "Play": once the last of a season had been watched, Play played that
  /// one again every time (a tester on a TV got the final episode of 13).
  (int, String) _carryOn(Anime a) {
    final saved = WatchProgress.find(a.media);
    final n = saved?.episode;
    if (a.isMovie || saved == null || n == null) return (1, tr('Play'));
    // (marked unwatched: back at the start of it)
    if (!saved.finished) return (n, saved.position > Duration.zero ? tr('Resume E{n}', {'n': n}) : tr('Play E{n}', {'n': n}));
    final out = _out ?? a.aired ?? a.episodes;
    final next = out != null && n >= out ? 1 : n + 1;
    return (next, next == 1 ? tr('Play') : tr('Play E{next}', {'next': next}));
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(valueListenable: AppSettings.detailsPage, builder: (context, _, _) => _page(context));

  /// The old page: how tall its words, tabs and open section are.
  double? _blockH;

  Widget _page(BuildContext context) {
    final phone = Layout.isPhone(context);
    final inset = Layout.inset(context);
    final right = phone ? 16.0 : 40.0;

    return Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: Listener(
        // Mouse "back" side button.
        onPointerDown: (e) {
          if (e.buttons & kBackMouseButton != 0) _back();
        },
        child: _AnimeArt(
          anime: widget.anime,
          extras: _extras,
          builder: (context, art) => LitBy(
            art: _old ? null : art ?? widget.anime.cover,
            child: _OldPage(
                backdrop: () => _AnimeBackdrop(anime: widget.anime, extras: _extras, scroll: _scroll),
                child: PageScrollbar(
                controller: _scroll,
                child: FutureBuilder<Anime>(
                  future: _details,
                  builder: (context, snap) {
                    final d = snap.data;
                    final a = d ?? widget.anime;
                    final top = Layout.topChrome(context) + (phone ? 10 : 22);
                    final bottom = phone ? 100 + MediaQuery.paddingOf(context).bottom : 32.0;
                    final block = Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: EdgeInsetsDirectional.only(start: inset, end: right),
                          // (what Play says follows what you watch: back from the player it is up to date)
                          child: ValueListenableBuilder<List<WatchEntry>>(
                            valueListenable: WatchProgress.entries,
                            builder: (context, _, _) => _AnimeHeader(
                              anime: a,
                              art: art,
                              loaded: d != null,
                              heroTag: widget.heroTag,
                              playLabel: _carryOn(a).$2,
                              onPlay: () => _play(a),
                              // a series with more than one episode out: one of them at random
                              onRandom: a.isMovie || (a.aired ?? a.episodes ?? 0) < 2 ? null : _playRandom,
                            ),
                          ),
                        ),
                        SizedBox(height: phone ? 28 : 34),
                        if (snap.hasError)
                          _LoadError(onRetry: () => setState(() => _details = AniList.details(widget.anime.id)))
                        else if (d == null)
                          const _CastSkeleton()
                        else
                          ..._sections(context, d),
                      ],
                    );
                    return ListView(
                      controller: _scroll,
                      padding: EdgeInsets.only(top: top, bottom: bottom),
                      children: [
                        Padding(
                          padding: EdgeInsetsDirectional.only(start: inset - 8),
                          child: Align(alignment: AlignmentDirectional.centerStart, child: _BackButton(onTap: _back)),
                        ),
                        if (_old && !phone)
                          ..._oldRoom(context, block, top + bottom, _blockH, (h) {
                            if (mounted && h != _blockH) setState(() => _blockH = h);
                          })
                        else ...[
                          SizedBox(height: phone ? 8 : (tvLook ? 12 : 18)),
                          block,
                        ],
                      ],
                    );
                  },
                ),
              )),
          ),
        ),
      ),
    );
  }

  List<Widget> _sections(BuildContext context, Anime a) {
    final ff = Layout.of(context);
    final posterW = switch (ff) {
      FormFactor.phone => 108.0,
      FormFactor.tablet => 128.0,
      FormFactor.desktop => (MediaQuery.sizeOf(context).width * .1).clamp(136.0, 180.0),
    };
    final videoW = ff == FormFactor.phone ? 240.0 : 300.0;
    final inset = Layout.inset(context);
    final right = ff == FormFactor.phone ? 16.0 : 40.0;
    final related = [for (final r in a.relations) if (r.anime.type == 'ANIME') r];

    final tabs = <(String, Widget)>[
      if (!a.isMovie || (a.episodes ?? 0) > 1)
        (
          tr('Episodes'),
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(inset, 6, right, 34),
            child: FutureBuilder<AnimeExtras>(
              future: _extras,
              builder: (context, x) => EpisodeExplorer.list(
                episodes: _episodesOf(a),
                backdrop: x.data?.fanart ?? a.banner,
                onPlay: (e) => _play(a, e.number),
                marks: a.media,
              ),
            ),
          ),
        ),
      if (a.characters.isNotEmpty)
        (
          tr('Characters'),
          Shelf<AnimeCharacter>(
            title: tr('Characters and their Japanese voices'),
            titleWidget: _heading(tr('Characters and their Japanese voices')),
            load: () async => a.characters,
            maxItems: 18,
            itemWidth: 116,
            itemHeight: 212,
            spacing: 14,
            itemBuilder: (_, c, _) => _CharacterTile(character: c),
          ),
        ),
      if (a.trailer != null)
        (
          tr('Trailers'),
          Shelf<Anime>(
            title: tr('1 video'),
            titleWidget: _heading('1 video'),
            load: () async => [a],
            itemWidth: videoW,
            itemHeight: videoW * 9 / 16,
            spacing: 14,
            itemBuilder: (_, m, _) => _AnimeTrailer(anime: m),
          ),
        ),
      if (related.isNotEmpty)
        (
          tr('Related'),
          Shelf<AnimeRelation>(
            title: tr('Seasons, films and side stories'),
            titleWidget: _heading(tr('Seasons, films and side stories')),
            load: () async => related,
            itemWidth: posterW,
            itemHeight: posterW * 1.5 + (PosterNames.on ? CardName.heightOf(context) : 0) + 22,
            spacing: 14,
            itemBuilder: (_, r, _) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: posterW, height: posterW * 1.5 + (PosterNames.on ? CardName.heightOf(context) : 0), child: AnimeCard(anime: r.anime, named: PosterNames.on)),
              const SizedBox(height: 6),
              ownText(r.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: VyseColors.textFaint)),
            ]),
          ),
        ),
      if (a.recommendations.isNotEmpty)
        (
          tr('More like this'),
          Shelf<Anime>(
            title: tr('Picked by fans of this on AniList'),
            titleWidget: _heading(tr('Picked by fans of this on AniList')),
            load: () async => a.recommendations,
            itemWidth: posterW,
            itemHeight: posterW * 1.5 + (PosterNames.on ? CardName.heightOf(context) : 0),
            spacing: 14,
            itemBuilder: (_, m, _) => AnimeCard(anime: m, named: PosterNames.on),
          ),
        ),
      (
        tr('Details'),
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(inset, 4, right, 30),
          child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 900), child: _AnimeFacts(anime: a)),
        ),
      ),
    ];
    final sel = tabs.indexWhere((t) => t.$1 == _section).clamp(0, tabs.length - 1);

    return [
      Padding(
        padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 0),
        child: Container(
          decoration: _oldLine(bottom: true),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            // the tabs: one row to a D-pad, entered on the tab that is showing
            child: DpadRail(child: Row(children: [
              for (final (i, t) in tabs.indexed) _SectionTab(label: t.$1, selected: i == sel, onTap: () => setState(() => _section = t.$1)),
            ])),
          ),
        ),
      ),
      const SizedBox(height: 22),
      AnimatedSwitcher(
        duration: const Duration(milliseconds: 260),
        switchInCurve: Curves.easeOutCubic,
        layoutBuilder: (current, previous) => Stack(alignment: AlignmentDirectional.topStart, children: [...previous, ?current]),
        child: KeyedSubtree(key: ValueKey(tabs[sel].$1), child: tabs[sel].$2),
      ),
    ];
  }
}

// ───────────────────────── Backdrop ─────────────────────────

/// The anime's artwork for its frame and the page's light: its fanart, or its banner or cover.
class _AnimeArt extends StatelessWidget {
  const _AnimeArt({required this.anime, required this.extras, required this.builder});
  final Anime anime;
  final Future<AnimeExtras> extras;
  final Widget Function(BuildContext context, String? url) builder;

  @override
  Widget build(BuildContext context) => FutureBuilder<AnimeExtras>(
    future: extras,
    builder: (context, x) => builder(context, x.data?.fanart ?? (x.connectionState == ConnectionState.done ? anime.banner ?? anime.cover : null)),
  );
}

// ───────────────────────── Header ─────────────────────────

class _AnimeHeader extends StatelessWidget {
  const _AnimeHeader({required this.anime, required this.art, required this.loaded, required this.heroTag, required this.onPlay, String? playLabel, this.onRandom}) : _playLabel = playLabel;
  final Anime anime;
  final String? art;
  final bool loaded; // the full details are in (genres, description)
  final String? heroTag;
  final VoidCallback onPlay;
  final String? _playLabel;
  String get playLabel => _playLabel ?? tr('Play');
  final VoidCallback? onRandom;

  @override
  Widget build(BuildContext context) {
    if (_old && Layout.of(context) != FormFactor.phone) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _AnimeTitleBlock(anime: anime),
            const SizedBox(height: 18),
            _AnimeBody(anime: anime, loaded: loaded, onPlay: onPlay, playLabel: playLabel, onRandom: onRandom),
          ]),
        ),
      );
    }
    if (Layout.of(context) != FormFactor.phone) {
      return _HeaderFrame(
        art: _withTrailer(context, [if (anime.trailer case final id?) Video(id, 'Trailer', 'Trailer', true)], anime.title, _ArtFrame(url: art, fallback: anime.cover)),
        info: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _AnimeTitleBlock(anime: anime),
          const SizedBox(height: 18),
          _AnimeBody(anime: anime, loaded: loaded, onPlay: onPlay, playLabel: playLabel, onRandom: onRandom, actions: false),
        ]),
        actions: _AnimeBody(anime: anime, loaded: loaded, onPlay: onPlay, playLabel: playLabel, onRandom: onRandom, only: true),
      );
    }
    final size = MediaQuery.sizeOf(context);
    final w = size.width;
    if (Layout.isLandscapePhone(context)) {
      final posterW = (size.height * .6 / 1.5).clamp(96.0, 160.0);
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _AnimePoster(anime: anime, heroTag: heroTag, width: posterW),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _AnimeTitleBlock(anime: anime, compact: true, centered: false),
                const SizedBox(height: 12),
                _AnimeBody(anime: anime, loaded: loaded, onPlay: onPlay, playLabel: playLabel, onRandom: onRandom, compact: true, centered: false),
              ],
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(child: _AnimePoster(anime: anime, heroTag: heroTag, width: (w * .56).clamp(150.0, 250.0))),
        const SizedBox(height: 22),
        _AnimeTitleBlock(anime: anime, compact: true, centered: true),
        const SizedBox(height: 16),
        _AnimeBody(anime: anime, loaded: loaded, onPlay: onPlay, playLabel: playLabel, onRandom: onRandom, compact: true, centered: true),
      ],
    );
  }
}

class _AnimePoster extends StatelessWidget {
  const _AnimePoster({required this.anime, required this.heroTag, required this.width});
  final Anime anime;
  final String? heroTag;
  final double width;

  @override
  Widget build(BuildContext context) {
    final small = anime.coverSmall;
    final poster = Container(
      width: width,
      height: width * 1.5,
      decoration: BoxDecoration(
        color: animeColor(anime) ?? VyseColors.surface,
        borderRadius: BorderRadius.circular(_old ? 10 : Look.panel),
        boxShadow: _old ? _oldShadow : null,
      ),
      clipBehavior: Clip.antiAlias,
      child: anime.cover == null
          ? Icon(Icons.movie_outlined, color: VyseColors.textFaint)
          : CachedNetworkImage(
              imageUrl: anime.cover!,
              fit: BoxFit.cover,
              memCacheWidth: decodeWidth(context, width),
              fadeInDuration: Duration.zero,
              placeholder: (_, _) => small == null ? const SizedBox() : Image(image: NetImage.copyFor(context, small, width), fit: BoxFit.cover),
            ),
    );
    if (heroTag == null) return FadeSlideIn(offset: 14, child: poster);
    return Hero(tag: heroTag!, child: poster);
  }
}

class _AnimeTitleBlock extends StatelessWidget {
  const _AnimeTitleBlock({required this.anime, this.compact = false, this.centered = false});
  final Anime anime;
  final bool compact;
  final bool centered;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      FadeSlideIn(
        delay: const Duration(milliseconds: 60),
        offset: 12,
        child: _old ? _oldName(anime.title, compact: compact, centered: centered) : ownText(
          anime.title,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          textAlign: centered ? TextAlign.center : TextAlign.start,
          style: Look.display(compact ? 34 : (tvLook ? 34 : (anime.title.length > 26 ? 42 : 54))),
        ),
      ),
      const SizedBox(height: 10),
      FadeSlideIn(delay: const Duration(milliseconds: 110), offset: 10, child: _AnimeMetaLine(anime: anime, centered: centered)),
      const SizedBox(height: 12),
      AnimatedSize(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
        alignment: centered ? Alignment.topCenter : AlignmentDirectional.topStart,
        child: anime.genres.isEmpty
            ? const SizedBox(width: double.infinity)
            : FadeSlideIn(
                offset: 6,
                child: Wrap(
                  alignment: centered ? WrapAlignment.center : WrapAlignment.start,
                  spacing: 6,
                  runSpacing: 6,
                  children: [for (final g in anime.genres) _AnimeGenreChip(label: g)],
                ),
              ),
      ),
    ],
  );
}

class _AnimeMetaLine extends StatelessWidget {
  const _AnimeMetaLine({required this.anime, this.centered = false});
  final Anime anime;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final dim = TextStyle(color: VyseColors.textSoft, fontSize: 13);
    final a = anime;
    final count = a.isMovie ? null : (a.episodes ?? a.aired);
    final parts = <Widget>[
      if (a.year != null) ownText('${a.year}', style: dim),
      ownText(a.formatLabel, style: dim),
      if (a.duration != null) ownText(fmtRuntime(a.duration!, perEpisode: !a.isMovie), style: dim),
      if (count != null && count > 0) Text(trn(count, '{n} episode', '{n} episodes'), style: dim),
      if (a.nextEpisode != null && a.nextEpisodeAt != null)
        Text(tr('EP {nextEpisode} in {airsIn}', {'nextEpisode': a.nextEpisode, 'airsIn': airsIn(a.nextEpisodeAt!)}), style: dim.copyWith(color: VyseColors.accent, fontWeight: FontWeight.w700)),
    ];
    return Wrap(
      alignment: centered ? WrapAlignment.center : WrapAlignment.start,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 6,
      children: [
        for (var i = 0; i < parts.length; i++) ...[
          if (i > 0) Text('·', style: TextStyle(color: VyseColors.textFaint, fontSize: 13)),
          parts[i],
        ],
        if (a.score != null) ...[
          const SizedBox(width: 2),
          Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.star_rounded, color: VyseColors.star, size: 15),
            const SizedBox(width: 3),
            ownText((a.score! / 10).toStringAsFixed(1), style: const TextStyle(color: VyseColors.star, fontWeight: FontWeight.w700, fontSize: 13)),
            if (a.popularity > 0) ...[
              const SizedBox(width: 4),
              ownText('(${fmtCompact(a.popularity)})', style: TextStyle(color: VyseColors.textFaint, fontSize: 12)),
            ],
          ]),
        ],
        if (a.status.isNotEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: _old ? _oldTag : Look.box(borderRadius: BorderRadius.circular(6), color: Look.fillHover),
            child: ownText(
              animeStatuses[a.status] ?? a.status,
              style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: VyseColors.textSoft),
            ),
          ),
      ],
    );
  }
}

/// A genre opens the Anime catalogue filtered to it.
class _AnimeGenreChip extends StatelessWidget {
  const _AnimeGenreChip({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: () => Navigator.of(context).push(ShellRoute(child: AnimePage(title: label, initial: AnimeQuery(genres: {label})))),
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      padding: _chipPad,
      decoration: Look.box(borderRadius: BorderRadius.circular(_chipCorner), color: Look.fillFor(hovered)),
      child: Text(tr(label), style: TextStyle(fontSize: _chipSize, fontWeight: FontWeight.w600, color: hovered ? VyseColors.text : VyseColors.textDim)),
    ),
  );
}

class _AnimeBody extends StatelessWidget {
  const _AnimeBody({required this.anime, required this.loaded, required this.onPlay, String? playLabel, this.onRandom, this.compact = false, this.centered = false, this.actions = true, this.only = false}) : _playLabel = playLabel;
  final Anime anime;
  final bool loaded;
  final VoidCallback onPlay;
  final String? _playLabel;
  String get playLabel => _playLabel ?? tr('Play');

  /// "Random episode" (null: not offered, a film or a single episode).
  final VoidCallback? onRandom;
  final bool compact;
  final bool centered;

  /// Its buttons alone, for [_HeaderFrame] to place.
  final bool actions, only;

  Widget _buttons(BuildContext context) {
    final a = anime;
    final link = a.siteUrl ?? 'https://anilist.co/anime/${a.id}';
    return Wrap(
            alignment: centered ? WrapAlignment.center : WrapAlignment.start,
            spacing: 8,
            runSpacing: 8,
            children: [
              _Pill(icon: Icons.play_arrow_rounded, label: playLabel, primary: true, onTap: onPlay),
              if (!a.isAdult) const _AudioToggle(),
              _SaveButton(media: a.media),
              // a series' episodes are marked in its episode list, or all at once here
              if (a.isMovie) WatchedButton(small: _old, media: a.media, runtime: a.duration),
              if (!a.isMovie)
                SeriesWatchedButton(
                  small: _old,
                  media: a.media,
                  seasons: [Season(0, tr('Episodes'), a.episodes ?? 0, null, null)],
                  episodes: (_) async => [for (final e in await AnimeEpisodeStore(a).season(0)) if (!e.upcoming) e.toMark()],
                ),
              if (onRandom != null) _RoundAction(icon: Icons.shuffle_rounded, tooltip: tr('Random episode'), onTap: onRandom!),
              _RoundAction(icon: Icons.open_in_new_rounded, tooltip: tr('Open on AniList'), onTap: () => _open(context, link)),
              _RoundAction(icon: Icons.groups_outlined, tooltip: tr('Watch party'), onTap: () => startWatchParty(context, a.media)),
            ],
          );
  }

  @override
  Widget build(BuildContext context) {
    if (only) return _buttons(context);
    final a = anime;
    final align = centered ? TextAlign.center : TextAlign.start;
    final other = a.english.isNotEmpty && a.romaji.isNotEmpty && a.romaji != a.title ? a.romaji : (a.native.isNotEmpty ? a.native : null);
    return Column(
      crossAxisAlignment: centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        if (actions && compact) ...[
          FadeSlideIn(delay: const Duration(milliseconds: 140), offset: 10, child: _buttons(context)),
          const SizedBox(height: 16),
        ],
        if (other != null) ...[
          FadeSlideIn(
            offset: 8,
            child: ownText(other, textAlign: align, style: TextStyle(color: VyseColors.textDim, fontSize: 13.5, fontStyle: FontStyle.italic)),
          ),
          const SizedBox(height: 10),
        ],
        FadeSlideIn(
          delay: const Duration(milliseconds: 170),
          offset: 10,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ValueListenableBuilder<bool>(
              valueListenable: AppSettings.hideSpoilers,
              builder: (context, hide, _) => Story(text: hide ? '' : a.description, builder: (context, plot) => ownText(
                hide ? tr('Overview hidden by Spoiler Guard.') : (plot.isNotEmpty ? plot : (loaded ? tr('No overview yet.') : '')),
                textAlign: align,
                style: TextStyle(color: VyseColors.textSoft, fontSize: compact ? 13.5 : 14, height: 1.65),
              )),
            ),
          ),
        ),
        if (actions && !compact) ...[
          const SizedBox(height: 22),
          FadeSlideIn(delay: const Duration(milliseconds: 230), offset: 10, child: _buttons(context)),
        ],
      ],
    );
  }
}

// ───────────────────────── Sections ─────────────────────────

/// Studios, dates, source and the other names, in the same grid as a show's details.
class _AnimeFacts extends StatelessWidget {
  const _AnimeFacts({required this.anime});
  final Anime anime;

  @override
  Widget build(BuildContext context) {
    final a = anime;
    String? date(DateTime? d) => d == null ? null : fmtDate(d);
    final rows = <(String, String?)>[
      (tr('Status'), animeStatuses[a.status] ?? a.status),
      (a.isMovie ? tr('Released') : tr('First aired'), date(a.started)),
      if (!a.isMovie && a.status == 'FINISHED') (tr('Last aired'), date(a.ended)),
      (tr('Format'), a.formatLabel),
      if (!a.isMovie) (tr('Episodes'), a.episodes?.toString()),
      (tr('Runtime'), a.duration == null ? null : fmtRuntime(a.duration!, perEpisode: !a.isMovie)),
      (tr('Season'), a.season != null && a.year != null ? '${animeSeasons[a.season] ?? a.season} ${a.year}' : null),
      (tr('Studio'), a.studios.isEmpty ? null : a.studios.join(', ')),
      (tr('Source'), a.source == null ? null : animeSources[a.source] ?? a.source),
      (tr('Country'), a.country == null ? null : animeCountries[a.country] ?? a.country),
      (tr('Native title'), a.native.isEmpty ? null : a.native),
      (tr('Romaji'), a.english.isEmpty || a.romaji.isEmpty ? null : a.romaji),
      (tr('Also known as'), a.synonyms.isEmpty ? null : a.synonyms.take(4).join(', ')),
      (tr('Favourited by'), a.favourites > 0 ? fmtThousands(a.favourites) : null),
    ];
    return LayoutBuilder(
      builder: (context, c) {
        final cols = c.maxWidth > 900 ? 4 : (c.maxWidth > 520 ? 3 : 2);
        final cellW = (c.maxWidth / cols).floorToDouble();
        return Wrap(
          children: [
            for (final (i, (label, value)) in rows.where((r) => r.$2 != null && r.$2!.isNotEmpty).indexed)
              FadeSlideIn(
                delay: Duration(milliseconds: 30 * i),
                offset: 6,
                child: Container(
                  width: cellW,
                  padding: const EdgeInsetsDirectional.fromSTEB(0, 13, 18, 13),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ownText(label, style: TextStyle(fontSize: 12, color: VyseColors.textFaint)),
                      const SizedBox(height: 4),
                      ownText(value!, maxLines: 2, overflow: TextOverflow.ellipsis, style: _FactsPanel._value),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Like a cast member's tile: the character, then who voices them.
class _CharacterTile extends StatelessWidget {
  const _CharacterTile({required this.character});
  final AnimeCharacter character;

  @override
  Widget build(BuildContext context) {
    final c = character;
    return Pressable(
      onTap: c.url == null ? null : () => _open(context, c.url!),
      builder: (context, hovered, pressed) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Squish(
            scale: pressed ? .95 : (hovered ? 1.03 : 1),
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 104,
              height: 140,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                color: VyseColors.surfaceHi,
              ),
              clipBehavior: Clip.antiAlias,
              child: c.image == null
                  ? Icon(Icons.person_rounded, color: VyseColors.textFaint, size: 32)
                  : CachedNetworkImage(
                      imageUrl: c.image!,
                      fit: BoxFit.cover,
                      alignment: Alignment.topCenter,
                      // (as wide as the tile is tall: a square picture, covering it, is drawn so)
                      memCacheWidth: decodeWidth(context, 140),
                      fadeInDuration: const Duration(milliseconds: 250),
                      placeholder: (_, _) => const SizedBox(),
                    ),
            ),
          ),
          const SizedBox(height: 8),
          ownText(
            c.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: hovered ? VyseColors.text : VyseColors.textSoft),
          ),
          const SizedBox(height: 2),
          ownText(
            c.actor ?? c.roleLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 10.5, color: VyseColors.textFaint),
          ),
        ],
      ),
    );
  }
}

/// The trailer, as a show's trailers look.
class _AnimeTrailer extends StatelessWidget {
  const _AnimeTrailer({required this.anime});
  final Anime anime;

  @override
  Widget build(BuildContext context) => _VideoCard(video: Video(anime.trailer!, tr('{title} trailer', {'title': anime.title}), 'Trailer', true), of: anime.title);
}

/// Sub or dub: which version Play and the episode list start on. Every server that has the dub
/// is tried first; with none, it plays the original. The player's Sources list (and its Audio
/// tab) can still switch either way, and that choice comes back here.
class _AudioToggle extends StatelessWidget {
  const _AudioToggle();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
    valueListenable: AppSettings.animeAudio,
    builder: (context, audio, _) {
      final dub = audio.isNotEmpty;
      Widget side(String label, bool on, VoidCallback pick) => Pressable(
        onTap: on ? () {} : pick,
        builder: (context, hovered, _) => AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 13),
          alignment: Alignment.center,
          decoration: Look.box(
            borderRadius: BorderRadius.circular(5),
            color: on ? Colors.white : VyseColors.ink.withValues(alpha: hovered ? .08 : 0),
          ),
          child: ownText(
            label,
            style: TextStyle(color: on ? Colors.black : (hovered ? VyseColors.text : VyseColors.textDim), fontWeight: FontWeight.w700, fontSize: 13),
          ),
        ),
      );
      return Tooltip(
        message: dub ? tr('{audio} dub where there is one', {'audio': audio}) : tr('Japanese audio with subtitles'),
        child: Container(
          height: 38,
          padding: const EdgeInsets.all(4),
          decoration: Look.box(
            borderRadius: BorderRadius.circular(8),
            color: VyseColors.ink.withValues(alpha: .06),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            side(tr('Sub'), !dub, () => AppSettings.animeAudio.set('')),
            side(tr('Dub'), dub, () => AppSettings.animeAudio.set('English')),
          ]),
        ),
      );
    },
  );
}
