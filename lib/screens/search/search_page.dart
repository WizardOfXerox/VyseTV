import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../core/baked_gradient.dart';
import '../../core/format.dart';
import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../core/lean.dart';
import '../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../core/tv_theme.dart';
import '../../dpad/dpad_root.dart' show backBindings;
import '../../dpad/dpad_traversal.dart';
import '../../dpad/input_mode_tracker.dart';
import '../../data/app_settings.dart';
import '../../data/catalog/discover.dart';
import '../../data/catalog/meta_addons.dart';
import '../../data/catalog/spelling.dart';
import '../../data/catalog/tmdb.dart';
import '../../data/catalog/tmdb_reach.dart';
import '../../data/sources/addons.dart';
import '../../widgets/common.dart';
import '../../widgets/dialogs/tmdb_help.dart' show installTmdbHelp;
import '../../widgets/voice_search.dart';
import '../../widgets/media_rows.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart' show NetImage, FilterChipPill, GenreChip, GenreLegend;
import '../../widgets/m3.dart';
import '../../widgets/tv.dart';
import '../../data/trackers/tracker_hub.dart';
import 'open_link.dart';
import '../home/addon_home.dart' show AddonGenreGrid, AddonHome, NoMetadata, afterBuild;
import '../player/player_page.dart';

/// Search: a glowing bar up top, then sliders. Before typing you get recents, suggestions,
/// trending and genres; while typing, a Top result spotlight plus Movies / TV / People rows.
class SearchPage extends StatefulWidget {
  const SearchPage({super.key, this.query});

  /// How long the typing has to have stopped before a better spelling is looked for (tests: none).
  @visibleForTesting
  static Duration spellingPause = const Duration(milliseconds: 700);

  /// Opens already searching for this (a Stremio link's search, opened over another page).
  final String? query;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  Timer? _debounce;
  Timer? _remember;
  String _query = '';

  /// A search to show as typed, never respelled: "Search instead for …" was pressed on it.
  String? _exact;

  // A link in the bar (a video's address, or a magnet link) plays instead of being searched for.
  String _before = ''; // the bar's text before this change, to tell a paste from typing
  bool _opening = false;
  PastedLink? get _link => PastedLink.parse(_text.text);

  @override
  void initState() {
    super.initState();
    // "Couldn't reach TMDB": Encrypted DNS turned on by itself, then a key of your own offered
    installTmdbHelp();
    final q = widget.query?.trim() ?? '';
    if (q.isNotEmpty) {
      // opened on a search: its results, with the bar holding it (and no keyboard)
      _text.text = q;
      _before = q;
      _query = q;
      _text.addListener(_onTyped);
      return;
    }
    _text.addListener(_onTyped);
    // Land with the cursor ready on touch/mouse, but keep the TV keyboard down until OK.
    Future.delayed(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      if (!PlatformDetector.isTV() && InputModeTracker.currentMode != InputMode.keyboard) {
        _focus.requestFocus();
      } else {
        Dpad.giveFocus(_focus);
      }
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _remember?.cancel();
    _text.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool get _typing => _text.text.trim() != _query;

  void _onTyped() {
    final now = _text.text.trim(), before = _before;
    _before = now;
    final link = PastedLink.parse(now);
    if (link != null) {
      _debounce?.cancel();
      _remember?.cancel();
      setState(() => _query = ''); // nothing to search for
      // pasted in one go (not typed out letter by letter): play it straight away
      if (now != before && now.length - before.length > 8 && PastedLink.parse(before) == null) _open(link);
      return;
    }
    setState(() {}); // clear button + spinner
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 320), () {
      final q = _text.text.trim();
      if (q == _query) return;
      setState(() {
        _query = q;
        if (q != _exact) _exact = null;
      });
      if (_scroll.hasClients) _scroll.jumpTo(0);
      // Settled on something for a moment: remember it.
      _remember?.cancel();
      _remember = Timer(const Duration(milliseconds: 1600), () => RecentSearches.add(q));
    });
  }

  /// Plays the link in the bar. One at a time: a second Enter while it's getting ready does nothing.
  Future<void> _open(PastedLink link) async {
    if (_opening) return;
    _opening = true;
    _focus.unfocus();
    try {
      await playPastedLink(context, link);
    } finally {
      _opening = false;
    }
  }

  void _searchFor(String q) {
    if (PastedLink.parse(q) case final link?) {
      _open(link);
      return;
    }
    _text.value = TextEditingValue(text: q, selection: TextSelection.collapsed(offset: q.length));
    _debounce?.cancel();
    setState(() => _query = q.trim());
    RecentSearches.add(q);
  }

  void _clear() {
    _text.clear();
    _debounce?.cancel();
    setState(() => _query = '');
    _focus.requestFocus();
  }

  /// "Search instead for [q]": its own results, as typed (the bar holds it already).
  void _searchExactly(String q) {
    _debounce?.cancel();
    setState(() {
      _exact = q;
      _query = q;
    });
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final inset = Layout.inset(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 34);
    final body = switch (_link) {
      final link? => _LinkCard(key: ValueKey('link/${link.isMagnet ? link.magnet!.hash : link.url}'), link: link, onPlay: () => _open(link)),
      _ when _query.isEmpty => _Idle(key: const ValueKey('idle'), onPick: _searchFor),
      _ when _exact == _query => _Results(key: ValueKey('q/$_query/exact'), query: _query, exact: true, onPick: _searchFor, onExact: _searchExactly),
      _ => _Results(key: ValueKey('q/$_query'), query: _query, onPick: _searchFor, onExact: _searchExactly),
    };

    // opened over another page (a Stremio link's search): a way back, as on Discover
    final pushed = widget.query != null && Navigator.of(context).canPop();
    return ColoredBox(
      color: VyseColors.bg,
      child: Stack(children: [
        const Positioned(top: -260, left: 0, right: 0, child: Center(child: _Glow())),
        PageScrollbar(
          controller: _scroll,
          child: CustomScrollView(controller: _scroll, slivers: [
            if (pushed)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(inset - 8, top, 0, 0),
                  child: Align(alignment: Alignment.centerLeft, child: _BackLink(onTap: () => Navigator.of(context).maybePop())),
                ),
              ),
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(inset, pushed ? 10 : top, phone ? 16 : 40, phone ? 18 : 30),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: FadeSlideIn(
                      offset: 14,
                      child: _SearchBar(
                        controller: _text,
                        focus: _focus,
                        busy: _link == null && _typing && _text.text.trim().isNotEmpty,
                        onClear: _clear,
                        onSubmit: _searchFor,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            SliverToBoxAdapter(
              // (lean: the page just changes; no fade of the whole page, see core/lean.dart)
              child: Lean.on
                  ? body
                  : AnimatedSwitcher(
                      duration: const Duration(milliseconds: 380),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, a) => FadeTransition(
                        opacity: a,
                        child: SlideTransition(
                          position: Tween(begin: const Offset(0, .02), end: Offset.zero).animate(a),
                          child: child,
                        ),
                      ),
                      layoutBuilder: (current, previous) =>
                          Stack(alignment: Alignment.topCenter, children: [...previous, ?current]),
                      child: body,
                    ),
            ),
            SliverToBoxAdapter(child: SizedBox(height: phone ? 110 + MediaQuery.paddingOf(context).bottom : 48)),
          ]),
        ),
      ]),
    );
  }
}

class _BackLink extends StatelessWidget {
  const _BackLink({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      padding: const EdgeInsets.fromLTRB(6, 5, 12, 5),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), color: hovered ? Colors.white.withValues(alpha: .1) : Colors.transparent),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.chevron_left_rounded, size: 20, color: hovered ? VyseColors.text : VyseColors.textDim),
        Text('Back', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: hovered ? VyseColors.text : VyseColors.textDim)),
      ]),
    ),
  );
}

/// A link is in the bar: what it is, how it will play, and a button (Enter does the same).
class _LinkCard extends StatelessWidget {
  const _LinkCard({super.key, required this.link, required this.onPlay});
  final PastedLink link;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final magnet = link.isMagnet;
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(magnet ? 'MAGNET LINK' : 'LINK', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.1, color: VyseColors.accent)),
        const SizedBox(height: 6),
        Text(link.what, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, height: 1.25, fontWeight: FontWeight.w800)),
        const SizedBox(height: 5),
        Text(
          magnet ? '${link.how}. You pick the file to play.' : '${link.how}. Plays in the player as it is.',
          style: TextStyle(fontSize: 13, height: 1.4, color: VyseColors.textDim),
        ),
      ],
    );
    final icon = Container(
      width: 46,
      height: 46,
      decoration: BoxDecoration(shape: BoxShape.circle, color: VyseColors.accent.withValues(alpha: .14)),
      child: Icon(magnet ? Icons.hub_outlined : Icons.link_rounded, color: VyseColors.accent, size: 22),
    );
    final play = PillButton(label: 'Play', icon: Icons.play_arrow_rounded, primary: true, expand: phone, onTap: onPlay);
    return Padding(
      padding: EdgeInsets.fromLTRB(Layout.inset(context), 6, phone ? 16 : 40, 0),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Container(
            padding: EdgeInsets.all(phone ? 16 : 20),
            decoration: BoxDecoration(
              color: VyseColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: VyseColors.stroke),
            ),
            child: phone
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [icon, const SizedBox(width: 14), Expanded(child: details)]),
                      const SizedBox(height: 16),
                      play,
                    ],
                  )
                : Row(children: [icon, const SizedBox(width: 16), Expanded(child: details), const SizedBox(width: 16), play]),
          ),
        ),
      ),
    );
  }
}

class _Glow extends StatelessWidget {
  const _Glow();

  // (not on the weakest TV boxes: see PageGlow; nor in the TV look, TV Material 3 has none)
  @override
  Widget build(BuildContext context) {
    final haze = VyseColors.haze(.15);
    if (Lean.weak || haze == null) return const SizedBox.shrink();
    return IgnorePointer(
        child: SizedBox(
          width: 900,
          height: 520,
          child: GradientBox(gradient: haze),
        ),
      );
  }
}

// ───────────────────────── Search bar ─────────────────────────

class _SearchBar extends StatefulWidget {
  const _SearchBar({
    required this.controller,
    required this.focus,
    required this.busy,
    required this.onClear,
    required this.onSubmit,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final bool busy;
  final VoidCallback onClear;
  final ValueChanged<String> onSubmit;

  @override
  State<_SearchBar> createState() => _SearchBarState();
}

class _SearchBarState extends State<_SearchBar> {
  final _fieldKey = GlobalKey();
  bool _focused = false;
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    widget.focus.addListener(_onFocus);
  }

  @override
  void dispose() {
    widget.focus.removeListener(_onFocus);
    super.dispose();
  }

  void _onFocus() => setState(() => _focused = widget.focus.hasFocus);

  /// The box itself: Back clears the text, then leaves the box.
  Widget _field({required double size, required String hint, required Color cursor, required Color ink, required Color faint, required bool hasText}) =>
      CallbackShortcuts(
        // Back (Escape, a remote's Back, a controller's B): clears the text, then leaves the box
        bindings: backBindings(() {
          if (hasText) {
            widget.onClear();
          } else if (InputModeTracker.currentMode != InputMode.keyboard || !Dpad.stepOut(widget.focus)) {
            widget.focus.unfocus();
          }
        }),
        child: TextField(
          key: _fieldKey,
          controller: widget.controller,
          focusNode: widget.focus,
          textInputAction: TextInputAction.search,
          onSubmitted: widget.onSubmit,
          cursorColor: cursor,
          cursorWidth: 2,
          cursorRadius: const Radius.circular(2),
          style: TextStyle(fontSize: size, fontWeight: FontWeight.w500, color: ink),
          decoration: InputDecoration.collapsed(
            // says what else the bar takes: a pasted link plays, a magnet lists its files
            hintText: hint,
            hintMaxLines: 1,
            hintStyle: TextStyle(fontSize: size, color: faint),
          ),
        ),
      );

  /// The TV look: TV M3's search field, a 56 dp pill that a border goes round under focus (no
  /// glow: nothing to blur on a weak TV).
  Widget _tvBar(BuildContext context, bool hasText) {
    final scheme = Theme.of(context).colorScheme;
    final tv = TvTheme.maybeOf(context);
    return GestureDetector(
      onTap: widget.focus.requestFocus,
      child: AnimatedContainer(
        duration: TvTheme.colourChange,
        height: 56,
        padding: const EdgeInsets.only(left: 20, right: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(28),
          color: _focused ? scheme.surfaceContainerHighest : scheme.surfaceContainerHigh,
          border: Border.all(color: _focused ? (tv?.border ?? scheme.onSurface) : scheme.surfaceContainerHigh, width: tv?.borderWidth ?? 2),
        ),
        child: Row(children: [
          if (widget.busy)
            SizedBox.square(dimension: 22, child: Padding(padding: const EdgeInsets.all(2), child: CircularProgressIndicator(strokeWidth: 2, color: scheme.primary)))
          else
            Icon(Icons.search_rounded, size: 24, color: _focused ? scheme.onSurface : scheme.onSurfaceVariant),
          const SizedBox(width: 16),
          Expanded(
            child: _field(
              size: 18,
              hint: 'Movies, shows and people, or paste a magnet or stream link',
              cursor: scheme.primary,
              ink: scheme.onSurface,
              faint: scheme.onSurfaceVariant,
              hasText: hasText,
            ),
          ),
          const SizedBox(width: 8),
          IgnorePointer(
            ignoring: !hasText,
            child: ExcludeFocus(
              excluding: !hasText,
              child: AnimatedOpacity(
                opacity: hasText ? 1 : 0,
                duration: const Duration(milliseconds: 120),
                child: TvIconButton(icon: Icons.close_rounded, label: 'Clear', onTap: widget.onClear, size: 36),
              ),
            ),
          ),
          // say what to look for
          if (VoiceSearch.offered) ...[
            const SizedBox(width: 8),
            VoiceSearchButton(controller: widget.controller, onHeard: widget.onSubmit, prompt: 'Movies, shows and people', size: 36),
          ],
        ]),
      ),
    );
  }

  // VyseTV's own look (Settings > Appearance > Style); Material 3's, or the TV look's, in _m3
  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) {
    final phone = Layout.isPhone(context);
    final hasText = widget.controller.text.isNotEmpty;
    if (tvLook) return _tvBar(context, hasText);

    // phone and PC: M3's search bar, a 56 dp pill on surfaceContainerHigh (no glow); a
    // keyboard's focus outlines it in the primary
    final s = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.text,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.focus.requestFocus,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: 56,
          padding: const EdgeInsets.only(left: 16, right: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            color: Color.alphaBlend(s.onSurface.withValues(alpha: _hovered && !_focused ? .08 : 0), s.surfaceContainerHigh),
            border: Border.all(color: _focused ? s.primary : Colors.transparent, width: 2),
          ),
          child: Row(children: [
            if (widget.busy)
              SizedBox.square(dimension: 24, child: Padding(padding: const EdgeInsets.all(3), child: CircularProgressIndicator(strokeWidth: 2, color: s.primary)))
            else
              Icon(Icons.search_rounded, size: 24, color: s.onSurface),
            const SizedBox(width: 16),
            Expanded(
              child: _field(
                size: 16,
                hint: phone ? 'Search, or paste a link or magnet' : 'Movies, shows and people, or paste a magnet or stream link',
                cursor: s.primary,
                ink: s.onSurface,
                faint: s.onSurfaceVariant,
                hasText: hasText,
              ),
            ),
            AnimatedScale(
              scale: hasText ? 1 : 0,
              duration: const Duration(milliseconds: 150),
              child: M3IconButton(icon: Icons.close_rounded, tooltip: 'Clear (Esc)', onTap: widget.onClear),
            ),
            if (VoiceSearch.offered) ...[
              const SizedBox(width: 4),
              VoiceSearchButton(controller: widget.controller, onHeard: widget.onSubmit, prompt: 'Movies, shows and people', size: 40),
            ],
          ]),
        ),
      ),
    );
  }

  Widget _vyse(BuildContext context) {
    final phone = Layout.isPhone(context);
    final hasText = widget.controller.text.isNotEmpty;

    return MouseRegion(
      cursor: SystemMouseCursors.text,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.focus.requestFocus,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          height: phone ? 52 : 60,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(phone ? 16 : 20),
            color: VyseColors.ink.withValues(alpha: _focused ? .09 : (_hovered ? .07 : .05)),
            border: Border.all(
              color: _focused ? VyseColors.accent.withValues(alpha: .55) : VyseColors.ink.withValues(alpha: _hovered ? .14 : .08),
              width: _focused ? 1.5 : 1,
            ),
            boxShadow: [
              BoxShadow(
                color: _focused ? VyseColors.accent.withValues(alpha: .18) : Colors.black.withValues(alpha: .25),
                blurRadius: _focused ? 36 : 20,
                spreadRadius: _focused ? 2 : 0,
                offset: Offset(0, _focused ? 0 : 8),
              ),
            ],
          ),
          child: Row(children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: widget.busy
                  ? SizedBox.square(
                      key: ValueKey('busy'),
                      dimension: 20,
                      child: Padding(
                        padding: EdgeInsets.all(2),
                        child: CircularProgressIndicator(strokeWidth: 2, color: VyseColors.accent),
                      ),
                    )
                  : Icon(Icons.search_rounded,
                      key: const ValueKey('icon'),
                      size: 22,
                      color: _focused ? VyseColors.accent : VyseColors.textDim),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: CallbackShortcuts(
                // Back (Escape, a remote's Back, a controller's B): clears the text, then leaves the box
                bindings: backBindings(() {
                  if (hasText) {
                    widget.onClear();
                  } else if (InputModeTracker.currentMode != InputMode.keyboard || !Dpad.stepOut(widget.focus)) {
                    widget.focus.unfocus();
                  }
                }),
                child: TextField(
                  controller: widget.controller,
                  focusNode: widget.focus,
                  textInputAction: TextInputAction.search,
                  onSubmitted: widget.onSubmit,
                  cursorColor: VyseColors.accent,
                  cursorWidth: 2,
                  cursorRadius: const Radius.circular(2),
                  style: TextStyle(fontSize: phone ? 15.5 : 17, fontWeight: FontWeight.w500, color: VyseColors.text),
                  decoration: InputDecoration.collapsed(
                    // says what else the bar takes: a pasted link plays, a magnet lists its files
                    hintText: phone ? 'Search, or paste a link or magnet' : 'Movies, shows and people, or paste a magnet or stream link',
                    hintMaxLines: 1,
                    hintStyle: TextStyle(fontSize: phone ? 15.5 : 17, color: VyseColors.textFaint),
                  ),
                ),
              ),
            ),
            AnimatedScale(
              scale: hasText ? 1 : 0,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutBack,
              child: Pressable(
                onTap: widget.onClear,
                tooltip: 'Clear (Esc)',
                builder: (context, hovered, _) => AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: VyseColors.ink.withValues(alpha: hovered ? .2 : .1),
                  ),
                  child: const Icon(Icons.close_rounded, size: 16),
                ),
              ),
            ),
            // on a TV: say what to look for
            if (VoiceSearch.offered) ...[
              const SizedBox(width: 10),
              VoiceSearchButton(controller: widget.controller, onHeard: widget.onSubmit, prompt: 'Movies, shows and people', size: 34),
            ],
          ]),
        ),
      ),
    );
  }
}

// ───────────────────────── Before typing ─────────────────────────

class _Idle extends StatefulWidget {
  const _Idle({super.key, required this.onPick});
  final ValueChanged<String> onPick;

  @override
  State<_Idle> createState() => _IdleState();
}

class _IdleState extends State<_Idle> {
  /// What to try searching for: TMDB's trending titles, or with TMDB off your first catalog's
  /// (asked again when that changes in Settings > Addons).
  CatalogRef? get _source => Addons.tmdbOn
      ? null
      : [
          for (final r in MetaAddons.catalogs)
            if (r.catalog.board && AddonHome.isAllowedOnHome(r.addon, r.catalog)) r,
        ].firstOrNull;
  late CatalogRef? _from = _source;
  late bool _tmdb = Addons.tmdbOn;
  late Future<List<Media>> _trending = _load();

  Future<List<Media>> _load() => _tmdb
      ? HomeFeed.instance.trendingToday()
      : (_from == null ? Future.value(const <Media>[]) : MetaAddons.page(_from!.addon, _from!.catalog).catchError((Object _) => const <Media>[]));

  void _onAddons() {
    if (!mounted || (Addons.tmdbOn == _tmdb && _source == _from)) return;
    if (afterBuild(_onAddons)) return;
    setState(() {
      _tmdb = Addons.tmdbOn;
      _from = _source;
      _trending = _load();
    });
  }

  @override
  void initState() {
    super.initState();
    Addons.list.addListener(_onAddons);
    AppSettings.showAdultHomeCatalogs.addListener(_onAddons);
  }

  @override
  void dispose() {
    AppSettings.showAdultHomeCatalogs.removeListener(_onAddons);
    Addons.list.removeListener(_onAddons);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final inset = Layout.inset(context);
    final phone = Layout.isPhone(context);
    final right = phone ? 16.0 : 40.0;
    final landW = tvLook ? 196.0 : (phone ? 240.0 : (MediaQuery.sizeOf(context).width * .2).clamp(250.0, 360.0));

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ValueListenableBuilder<List<String>>(
        valueListenable: RecentSearches.items,
        builder: (context, recent, _) => AnimatedSize(
          duration: const Duration(milliseconds: 260),
          alignment: Alignment.topLeft,
          child: recent.isEmpty
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: EdgeInsets.fromLTRB(inset, 0, right, 26),
                  child: _ChipSection(
                    title: 'Recent',
                    icon: Icons.history_rounded,
                    children: [
                      for (final (i, r) in recent.indexed)
                        FadeSlideIn(
                          key: ValueKey('recent/$r'),
                          delay: Duration(milliseconds: 30 * i),
                          offset: 6,
                          child: _SuggestionChip(
                            label: r,
                            onTap: () => widget.onPick(r),
                            onRemove: () => RecentSearches.remove(r),
                          ),
                        ),
                    ],
                  ),
                ),
        ),
      ),
      FutureBuilder<List<Media>>(
        future: _trending,
        builder: (context, snap) {
          final picks = (snap.data ?? const <Media>[]).take(10).toList();
          return AnimatedSize(
            duration: const Duration(milliseconds: 300),
            alignment: Alignment.topLeft,
            child: picks.isEmpty
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: EdgeInsets.fromLTRB(inset, 0, right, 30),
                    child: _ChipSection(
                      title: 'Try searching',
                      icon: Icons.trending_up_rounded,
                      children: [
                        for (final (i, m) in picks.indexed)
                          FadeSlideIn(
                            delay: Duration(milliseconds: 30 * i),
                            offset: 6,
                            child: _SuggestionChip(label: m.title, onTap: () => widget.onPick(m.title)),
                          ),
                      ],
                    ),
                  ),
          );
        },
      ),
      if (_tmdb) ...[
        Shelf<Media>(
          title: 'Trending today',
          load: () => _trending,
          itemWidth: landW,
          itemHeight: landW * 9 / 16 + (tvLook ? TvCard.textHeight(context, subtitle: true) : 0),
          itemBuilder: (_, m, _) => LandscapeCard(media: m),
        ),
        const GenreGrid(),
        const _GenreMix(),
      ] else if (_from == null)
        const NoMetadata(compact: true)
      else ...[
        Shelf<Media>(
          key: ValueKey(_from!.key),
          title: _from!.title,
          load: () async => [for (final m in await _trending) if (m.backdropPath != null) m],
          itemWidth: landW,
          itemHeight: landW * 9 / 16 + (tvLook ? TvCard.textHeight(context, subtitle: true) : 0),
          itemBuilder: (_, m, _) => LandscapeCard(media: m),
        ),
        const AddonGenreGrid(),
      ],
    ]);
  }
}

class _ChipSection extends StatelessWidget {
  const _ChipSection({required this.title, required this.icon, required this.children, this.trailing, this.lead});
  final String title;
  final IconData icon;
  final List<Widget> children;

  /// At the end of the heading (a Clear link).
  final Widget? trailing;

  /// Between the heading and the chips.
  final Widget? lead;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icon, size: tvLook ? 18 : 15, color: VyseColors.textFaint),
          SizedBox(width: tvLook ? 8 : 6),
          Text(title,
              style: tvLook
                  ? Theme.of(context).textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)
                  : TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: VyseColors.textDim)),
          if (trailing != null) ...[const Spacer(), trailing!],
        ]),
        SizedBox(height: tvLook ? 14 : 10),
        if (lead != null) ...[lead!, SizedBox(height: tvLook ? 14 : 10)],
        // (the TV look: room for a chip to grow under focus)
        Wrap(spacing: tvLook ? 12 : 8, runSpacing: tvLook ? 12 : 8, children: children),
      ]);
}

/// Genres mixed three ways (any of, must have, not), under "Explore genres": the titles that
/// match come up in a row below as the chips change, and All opens them in Discover.
class _GenreMix extends StatefulWidget {
  const _GenreMix();

  @override
  State<_GenreMix> createState() => _GenreMixState();
}

class _GenreMixState extends State<_GenreMix> {
  DiscoverQuery _q = const DiscoverQuery();

  /// What the row shows: the chips as they were a moment ago (null: no genre picked).
  DiscoverQuery? _shown;

  /// How many TMDB has for what the row shows, and how many came in its first page.
  ({DiscoverQuery q, int total, int found})? _count;
  Timer? _wait;

  @override
  void dispose() {
    _wait?.cancel();
    super.dispose();
  }

  void _set(DiscoverQuery q) {
    setState(() => _q = q);
    // (a few taps in a row ask once, for where they end)
    _wait?.cancel();
    _wait = Timer(const Duration(milliseconds: 400), () {
      if (mounted) setState(() => _shown = q.hasGenres ? q : null);
    });
  }

  Future<List<Media>> _load(DiscoverQuery q) async {
    final r = await fetchDiscover(q, 1);
    final found = [for (final m in r.items) if (m.posterPath != null) m];
    if (mounted) setState(() => _count = (q: q, total: r.total, found: found.length));
    return found;
  }

  void _seeAll(DiscoverQuery q) => openDiscover(
        context,
        title: 'Mixed genres',
        subtitle: switch (q.type) {
          MediaType.movie => 'Movies',
          MediaType.tv => 'TV shows',
          MediaType.shorts => 'Shorts',
          MediaType.all => 'Movies and TV shows',
        },
        query: q,
      );

  @override
  Widget build(BuildContext context) {
    final ff = Layout.of(context);
    final phone = ff == FormFactor.phone;
    final inset = Layout.inset(context);
    final right = phone ? 16.0 : 40.0;
    final tv = tvLook;
    final posterW = tv ? 124.0 : switch (ff) {
      FormFactor.phone => 112.0,
      FormFactor.tablet => 132.0,
      FormFactor.desktop => (MediaQuery.sizeOf(context).width * .1).clamp(140.0, 184.0),
    };
    final q = _q, shown = _shown;
    final count = _count != null && _count!.q == shown ? _count : null;

    Widget link(String label, VoidCallback onTap) => Pressable(
          onTap: onTap,
          builder: (context, hovered, _) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            child: Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: hovered ? VyseColors.text : VyseColors.accent)),
          ),
        );

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: EdgeInsets.fromLTRB(inset, 0, right, shown == null ? 30 : 18),
        child: _ChipSection(
          title: 'Mix genres',
          icon: Icons.tune_rounded,
          trailing: q == const DiscoverQuery() ? null : link('Clear', () => _set(const DiscoverQuery())),
          lead: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final (t, label) in const [(MediaType.all, 'All'), (MediaType.movie, 'Movies'), (MediaType.tv, 'TV Shows')])
                FilterChipPill(label: label, selected: q.type == t, onTap: () => _set(q.copyWith(type: t).availableGenresOnly())),
            ]),
            SizedBox(height: tv ? 14 : 10),
            const GenreLegend(),
          ]),
          children: [
            for (final g in discoverGenres)
              if (q.genreAvailable(g)) GenreChip(label: g.name, mode: q.genreMode(g.name), onTap: () => _set(q.cycleGenre(g.name))),
          ],
        ),
      ),
      if (shown != null)
        Shelf<Media>(
          key: ValueKey(shown),
          title: shown.genreSummary,
          titleWidget: Row(children: [
            Expanded(
              child: Row(children: [
                Flexible(child: Text(shown.genreSummary, maxLines: 1, overflow: TextOverflow.ellipsis)),
                if (count != null && count.total > 0)
                  Text('  ·  ${fmtThousands(count.total)} titles', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: VyseColors.textFaint)),
              ]),
            ),
            link('All', () => _seeAll(shown)),
          ]),
          load: () => _load(shown),
          itemWidth: posterW,
          itemHeight: posterW * 1.5 + (tv ? TvCard.textHeight(context) : 38),
          itemBuilder: (_, m, _) => _TitledPoster(media: m, heroTag: 'search/mix/${m.key}'),
        ),
      if (count != null && count.found == 0)
        Padding(
          padding: EdgeInsets.fromLTRB(inset, 0, right, 30),
          child: Text('Nothing has all of these. Try fewer must-haves or exclusions.', style: TextStyle(fontSize: 13, color: VyseColors.textDim)),
        ),
    ]);
  }
}

class _SuggestionChip extends StatelessWidget {
  const _SuggestionChip({required this.label, required this.onTap, this.onRemove});
  final String label;
  final VoidCallback onTap;
  final VoidCallback? onRemove;

  // TV M3's or M3's chip; a recent search's cross beside it is a button of its own
  // VyseTV's own look (Settings > Appearance > Style); Material 3's, or the TV look's, in _m3
  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) {
    final remove = onRemove;
    if (tvLook) {
      return remove == null
          ? TvChip(label: label, onTap: onTap)
          : Row(mainAxisSize: MainAxisSize.min, children: [
              TvChip(label: label, icon: Icons.history_rounded, onTap: onTap),
              const SizedBox(width: 4),
              TvIconButton(icon: Icons.close_rounded, label: 'Remove $label', onTap: remove, size: 32),
            ]);
    }
    return M3Chip(
      label: label,
      icon: remove == null ? null : Icons.history_rounded,
      onTap: onTap,
      trailing: remove == null
          ? null
          : Pressable(
              onTap: remove,
              tooltip: 'Remove',
              focusRadius: 9,
              builder: (context, h, _) => Icon(Icons.close_rounded, size: 18, color: h ? VyseColors.text : VyseColors.textDim),
            ),
    );
  }

  Widget _vyse(BuildContext context) => Pressable(
        onTap: onTap,
        builder: (context, hovered, pressed) => AnimatedScale(
          scale: pressed ? .95 : 1,
          duration: const Duration(milliseconds: 120),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: EdgeInsets.fromLTRB(12, 7, onRemove == null ? 12 : 6, 7),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              color: VyseColors.ink.withValues(alpha: hovered ? .12 : .05),
              border: Border.all(color: VyseColors.ink.withValues(alpha: hovered ? .18 : .07)),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(label,
                  style: TextStyle(
                      fontSize: 12.5, fontWeight: FontWeight.w600, color: hovered ? VyseColors.text : const Color(0xFFC3C7D4))),
              if (onRemove != null) ...[
                const SizedBox(width: 4),
                Pressable(
                  onTap: onRemove,
                  builder: (context, h, _) =>
                      Icon(Icons.close_rounded, size: 14, color: h ? VyseColors.text : VyseColors.textFaint),
                ),
              ],
            ]),
          ),
        ),
      );
}

// ───────────────────────── Results ─────────────────────────

class _Results extends StatefulWidget {
  const _Results({super.key, required this.query, required this.onPick, required this.onExact, this.exact = false});
  final String query;
  final ValueChanged<String> onPick;

  /// "Search instead for …": the search as it was typed, never respelled.
  final ValueChanged<String> onExact;

  /// Shown as typed, even when it finds nothing ("Search instead for" was pressed).
  final bool exact;

  @override
  State<_Results> createState() => _ResultsState();
}

/// What a search found: TMDB's films, shows, people and studios, and the other kinds of titles
/// your addons found (anime, channels…), by kind.
class _Found {
  const _Found(this.movies, this.shows, this.people, this.studios, this.others, {required this.query, this.typed});
  final List<Media> movies;
  final List<Media> shows;
  final List<Person> people;
  final List<Studio> studios;
  final List<(String, List<Media>)> others;

  /// What these are the results for.
  final String query;

  /// What was typed, when these are the results for a better spelling of it ("Showing results
  /// for", as Google has it).
  final String? typed;

  _Found respelling(String typed) => _Found(movies, shows, people, studios, others, query: query, typed: typed);

  List<Media> get titles => [...movies, ...shows, for (final o in others) ...o.$2];

  bool get isEmpty => movies.isEmpty && shows.isEmpty && people.isEmpty && studios.isEmpty && others.isEmpty;

  /// No titles, nor anyone well known: what a misspelling finds.
  bool get missed => titles.isEmpty && !people.any((p) => p.photo != null && p.popularity >= 2);

  /// A few little-known titles, none named like what was typed: what a misspelling often finds
  /// ("the boyz").
  bool thin(String typed) {
    final t = titles;
    if (t.isEmpty || t.length > 4) return false;
    final n = Spelling.norm(typed);
    return !t.any((m) => Spelling.norm(m.title).contains(n)) && t.every((m) => m.voteCount < 50);
  }

  /// How well known the best known of its titles is (TMDB's votes).
  int get best => titles.fold(0, (most, m) => math.max(most, m.voteCount));

  /// The better spelling as one of its titles writes it ("Interstellar" for "interstellar"), or
  /// as it was suggested.
  String get named {
    final n = Spelling.norm(query);
    return titles.where((m) => Spelling.norm(m.title) == n).firstOrNull?.title ?? query;
  }
}

class _ResultsState extends State<_Results> {
  // (its failure is the builder's to show, even when it fails before the builder is told of it)
  late Future<_Found> _all = _load()..ignore();

  /// A better spelling's results, for a search that found a few little-known titles: offered as
  /// "Did you mean" over them when it comes (null: not looked for).
  Future<_Found?>? _better;

  /// Nothing was found, and a better spelling is being looked for (its results take the page's
  /// place when it comes).
  bool _respelling = false;

  /// The search failed: it asks again by itself when TMDB can be reached again (VyseTV turned
  /// Encrypted DNS on, or a key of your own was added: data/catalog/tmdb_reach.dart).
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    TmdbReach.retry.addListener(_onReach);
  }

  @override
  void dispose() {
    TmdbReach.retry.removeListener(_onReach);
    super.dispose();
  }

  void _onReach() {
    if (mounted && _failed) _retry();
  }

  void _retry() => setState(() {
        _better = null;
        _respelling = false;
        _all = _load()..ignore();
      });

  /// What [widget.query] finds, shown as soon as it's found. When that is nothing (or next to
  /// nothing) and a better spelling finds more, as Google does: nothing found, the better
  /// spelling's results take its place ("Showing results for", with a way back to what was
  /// typed); a few little-known titles, "Did you mean" over them. A search that finds what it
  /// should asks nothing more.
  Future<_Found> _load() async {
    _failed = false;
    final q = widget.query;
    try {
      // (asked once more if TMDB became worth asking again while this was on its way)
      final found = await TmdbReach.again(() => _search(q));
      if (widget.exact) return found;
      if (found.missed) {
        unawaited(_lookForBetter(q, found));
      } else if (found.thin(q)) {
        // (a few titles found: they show at once, and "Did you mean" comes over them when known)
        _better = _respell(q, found).timeout(const Duration(seconds: 6), onTimeout: () => null);
      }
      return found;
    } catch (_) {
      _failed = true;
      rethrow;
    }
  }

  /// Nothing found: a better spelling of [q], looked for once the typing has stopped, its results
  /// taking the page's place when it comes. (Nothing found used to be held back for up to six
  /// seconds while the spelling services answered, and each half-typed word, which finds nothing,
  /// waited for them: searching felt slow, the user said, 2026-12-11.)
  Future<void> _lookForBetter(String q, _Found found) async {
    await Future<void>.delayed(SearchPage.spellingPause);
    if (!mounted || widget.query != q) return;
    setState(() => _respelling = true);
    final f = await _respell(q, found).timeout(const Duration(seconds: 6), onTimeout: () => null);
    if (!mounted || widget.query != q) return;
    setState(() {
      _respelling = false;
      if (f != null) _all = Future.value(f);
    });
  }

  /// The results for a better spelling of [typed] (the first of two that finds titles better
  /// known than [first]'s), or null when there is none.
  Future<_Found?> _respell(String typed, _Found first) async {
    try {
      final tries = [...await Spelling.suggest(typed)];
      if (tries.isEmpty && Addons.tmdbOn) {
        final t = await Spelling.fromTmdb(typed);
        if (t != null) tries.add(t);
      }
      for (final t in tries.take(2)) {
        final f = await _search(t);
        if (f.titles.isNotEmpty && f.best > first.best && !f.thin(t)) return f.respelling(typed);
      }
    } catch (_) {
      // (no better spelling: what was typed stays)
    }
    return null;
  }

  /// TMDB's films, shows, people and studios (while TMDB is on), with what your addons' catalogs
  /// found merged in: their films and shows into TMDB's rows, other kinds (anime, channels…) in
  /// rows of their own. A title both found comes once, as TMDB's.
  Future<_Found> _search(String q) async {
    final feed = HomeFeed.instance;
    final tmdb = Addons.tmdbOn
        ? (
            feed.searchMedia(q, tv: false),
            feed.searchMedia(q, tv: true),
            feed.searchPeople(q),
            // A studio lookup failing shouldn't sink the whole search.
            feed.searchStudios(q).catchError((Object _) => <Studio>[]),
          ).wait
        : null;
    final addons = MetaAddons.searchable ? MetaAddons.search(q) : Future.value(const <(String, Media)>[]);
    var (movies, shows, people, studios) = (const <Media>[], const <Media>[], const <Person>[], const <Studio>[]);
    Object? failed;
    if (tmdb != null) {
      try {
        (movies, shows, people, studios) = await tmdb;
      } catch (e) {
        failed = e;
      }
    }
    final found = await addons;
    if (failed != null && found.isEmpty) throw failed;
    if (found.isEmpty) return _Found(movies, shows, people, studios, const <(String, List<Media>)>[], query: q);

    String norm(Media m) => '${m.title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '')}|${m.year ?? ''}|${m.isTv}';
    final keys = {for (final m in [...movies, ...shows]) m.key};
    final same = {for (final m in [...movies, ...shows]) norm(m)};
    final moreMovies = <Media>[], moreShows = <Media>[], others = <String, List<Media>>{};
    for (final (kind, m) in found) {
      if (!keys.add(m.key) || !same.add(norm(m))) continue;
      switch (kind) {
        case 'movie':
          moreMovies.add(m);
        case 'series':
          moreShows.add(m);
        default:
          (others[MetaAddons.typeLabel(kind)] ??= []).add(m);
      }
    }
    // TMDB's and the addons' in turn, best matches of each first: a row shows twenty, and
    // what the addons found mustn't all fall past the end of TMDB's
    List<Media> turns(List<Media> a, List<Media> b) => [
      for (var i = 0; i < a.length || i < b.length; i++) ...[if (i < a.length) a[i], if (i < b.length) b[i]],
    ];
    return _Found(
      turns(movies, moreMovies),
      turns(shows, moreShows),
      people,
      studios,
      [for (final e in others.entries) (e.key, e.value)],
      query: q,
    );
  }

  /// Most popular title among the closest matches (to [query]) from both catalogues.
  Media? _topResult(String query, List<Media> movies, List<Media> shows, [List<Media> others = const []]) {
    final q = query.toLowerCase();
    final pool = [...movies.take(6), ...shows.take(6), ...others.take(6)].where((m) => m.backdropPath != null).toList();
    if (pool.isEmpty) return null;
    int score(Media m) {
      final t = m.title.toLowerCase();
      final match = t == q ? 3 : (t.startsWith(q) ? 2 : (t.contains(q) ? 1 : 0));
      return match * 100000 + m.voteCount.clamp(0, 99999);
    }

    pool.sort((a, b) => score(b).compareTo(score(a)));
    return pool.first;
  }

  @override
  Widget build(BuildContext context) {
    final ff = Layout.of(context);
    final phone = ff == FormFactor.phone;
    final inset = Layout.inset(context);
    final right = phone ? 16.0 : 40.0;
    // (the TV look: TV M3's cards, their titles under them)
    final tv = tvLook;
    final posterW = tv ? 124.0 : switch (ff) {
      FormFactor.phone => 112.0,
      FormFactor.tablet => 132.0,
      FormFactor.desktop => (MediaQuery.sizeOf(context).width * .1).clamp(140.0, 184.0),
    };

    return FutureBuilder<_Found>(
      future: _all,
      builder: (context, snap) {
        if (snap.hasError) {
          // (with no network at all it says so: nothing VyseTV changes would help)
          return ValueListenableBuilder<bool>(
            valueListenable: TmdbReach.offline,
            builder: (context, offline, _) => _Empty(
              icon: Icons.wifi_off_rounded,
              title: offline ? "You're offline" : "Couldn't reach TMDB",
              body: offline ? 'Connect to the internet and try again.' : 'Check your connection and try again.',
              action: ('Retry', _retry),
            ),
          );
        }
        if (!snap.hasData) return _ResultsSkeleton(posterW: posterW);

        // TMDB off, and none of your addons takes a search
        if (!Addons.tmdbOn && !MetaAddons.searchable) {
          return const _Empty(
            icon: Icons.extension_outlined,
            title: 'Nothing to search',
            body: 'TMDB is off and none of your metadata addons can search. Turn one on in Settings > Sources > Addons.',
          );
        }
        final found = snap.data!;
        final (movies, shows, rawPeople, studios, others) = (found.movies, found.shows, found.people, found.studios, found.others);
        // TMDB lists every name-match; lead with recognisable faces.
        final people = [...rawPeople]..sort((a, b) {
            final photo = (b.photo != null ? 1 : 0) - (a.photo != null ? 1 : 0);
            return photo != 0 ? photo : b.popularity.compareTo(a.popularity);
          });
        if (found.isEmpty) {
          return _Empty(
            icon: Icons.search_off_rounded,
            title: 'No results for "${widget.query}"',
            body: _respelling ? 'Looking for a better spelling…' : 'Check the spelling, or try a shorter title.',
          );
        }

        // (results for a better spelling: the top result is the one closest to that)
        final q = found.query;
        final top = _topResult(q, movies, shows, [for (final o in others) ...o.$2]);
        List<Media> withPosters(List<Media> l) => l.where((m) => m.posterPath != null && m != top).toList();
        final typed = found.typed;
        final better = _better;

        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // a misspelling: the better spelling's results, and a way back to what was typed; or
          // what was typed found a few little-known titles: the better spelling, offered
          if (typed != null)
            _SpellingNote.showing(better: found.named, typed: typed, onTyped: () => widget.onExact(typed))
          else if (better != null)
            FutureBuilder<_Found?>(
              future: better,
              builder: (context, s) {
                final f = s.data;
                return AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  alignment: Alignment.topLeft,
                  child: f == null
                      ? const SizedBox(width: double.infinity)
                      : _SpellingNote.didYouMean(better: f.named, onBetter: () => widget.onPick(f.named)),
                );
              },
            ),
          if (top != null)
            Padding(
              padding: EdgeInsets.fromLTRB(inset, 0, right, phone ? 26 : 36),
              child: FadeSlideIn(offset: 16, child: _TopResult(media: top)),
            ),
          if (withPosters(movies).isNotEmpty)
            Shelf<Media>(
              key: ValueKey('movies/$q'),
              title: 'Movies',
              load: () async => withPosters(movies),
              itemWidth: posterW,
              itemHeight: posterW * 1.5 + (tv ? TvCard.textHeight(context) : 38),
              itemBuilder: (_, m, _) => _TitledPoster(media: m, heroTag: 'search/movies/${m.key}'),
            ),
          if (withPosters(shows).isNotEmpty)
            Shelf<Media>(
              key: ValueKey('shows/$q'),
              title: 'TV Shows',
              load: () async => withPosters(shows),
              itemWidth: posterW,
              itemHeight: posterW * 1.5 + (tv ? TvCard.textHeight(context) : 38),
              itemBuilder: (_, m, _) => _TitledPoster(media: m, heroTag: 'search/shows/${m.key}'),
            ),
          // what your addons found that is neither a film nor a show: anime, channels…
          for (final (kind, list) in others)
            if (withPosters(list).isNotEmpty)
              Shelf<Media>(
                key: ValueKey('$kind/$q'),
                title: kind,
                load: () async => withPosters(list),
                itemWidth: posterW,
                itemHeight: posterW * 1.5 + (tv ? TvCard.textHeight(context) : 38),
                itemBuilder: (_, m, _) => _TitledPoster(media: m, heroTag: 'search/$kind/${m.key}'),
              ),
          if (people.isNotEmpty)
            Shelf<Person>(
              key: ValueKey('people/$q'),
              title: 'People',
              load: () async => people,
              itemWidth: tv ? 124 : 108,
              itemHeight: tv ? 124 * 1.5 + TvCard.textHeight(context, subtitle: true) : 150,
              spacing: tv ? tvRowGap : 8,
              itemBuilder: (_, p, _) => _PersonTile(person: p, onPick: widget.onPick),
            ),
          if (studios.isNotEmpty)
            Shelf<Studio>(
              key: ValueKey('studios/$q'),
              title: 'Studios & Networks',
              load: () async => studios,
              itemWidth: phone ? 150 : 180,
              itemHeight: (phone ? 150 : 180) * .56 + 40,
              itemBuilder: (_, s, _) => StudioTile(studio: s),
            ),
        ]);
      },
    );
  }
}

/// Over the results of a misspelt search, as Google has it: "Showing results for Interstellar /
/// Search instead for intersteller" (what was typed found nothing), or "Did you mean
/// Interstellar?" (it found a few little-known titles). What can be pressed is a link, a stop of
/// its own for a D-pad: Down from the search box lands on it, Down again on the top result.
class _SpellingNote extends StatelessWidget {
  const _SpellingNote.showing({required this.better, required String this.typed, required VoidCallback this.onTyped}) : onBetter = null;
  const _SpellingNote.didYouMean({required this.better, required VoidCallback this.onBetter}) : typed = null, onTyped = null;

  /// The better spelling.
  final String better;

  /// What was typed, when the results are the better spelling's.
  final String? typed;

  /// Back to what was typed ("Search instead for").
  final VoidCallback? onTyped;

  /// Search for the better spelling ("Did you mean").
  final VoidCallback? onBetter;

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final tv = tvLook;
    final size = tv ? 17.0 : (phone ? 14.5 : 15.5);
    final plain = TextStyle(fontSize: size, height: 1.35, color: VyseColors.textDim);
    final strong = plain.copyWith(color: VyseColors.text, fontWeight: FontWeight.w800, fontStyle: FontStyle.italic);
    final lines = <Widget>[
      if (typed != null) ...[
        Text.rich(TextSpan(children: [const TextSpan(text: 'Showing results for '), TextSpan(text: better, style: strong)]), style: plain),
        SizedBox(height: tv ? 6 : 3),
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text('Search instead for ', style: plain.copyWith(fontSize: size - 1.5)),
          _Link(label: typed!, size: size - 1.5, onTap: onTyped!),
        ]),
      ] else
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text('Did you mean ', style: plain),
          _Link(label: better, size: size, bold: true, onTap: onBetter!),
          Text('?', style: plain),
        ]),
    ];
    return Padding(
      padding: EdgeInsets.fromLTRB(Layout.inset(context), 0, phone ? 16 : 40, phone ? 18 : 24),
      child: FadeSlideIn(
        offset: 8,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: EdgeInsets.only(top: tv ? 2 : 1),
            child: Icon(Icons.spellcheck_rounded, size: tv ? 22 : 19, color: VyseColors.accent),
          ),
          SizedBox(width: tv ? 12 : 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: lines)),
        ]),
      ),
    );
  }
}

/// A word to press inside a line of text: in the accent colour, underlined under the mouse or
/// a D-pad's focus (whose ring goes round it, a little outside the letters).
class _Link extends StatelessWidget {
  const _Link({required this.label, required this.size, required this.onTap, this.bold = false});
  final String label;
  final double size;
  final bool bold;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    focusRadius: 6,
    focusInset: const EdgeInsets.symmetric(horizontal: -2, vertical: -2),
    builder: (context, hovered, _) => Padding(
      // (room for the ring, clear of the words beside it)
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: size,
          height: 1.35,
          fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
          fontStyle: bold ? FontStyle.italic : FontStyle.normal,
          color: hovered ? VyseColors.text : VyseColors.accent,
          decoration: hovered ? TextDecoration.underline : TextDecoration.none,
          decorationColor: VyseColors.text,
        ),
      ),
    ),
  );
}

/// Spotlight card for the best match: backdrop, poster, meta, overview and actions.
class _TopResult extends StatelessWidget {
  const _TopResult({required this.media});
  final Media media;

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final tag = 'search/top/${media.key}';
    return Pressable(
      onTap: () => openDetails(context, media, heroTag: tag),
      builder: (context, hovered, pressed) => AnimatedScale(
        scale: pressed ? .99 : 1,
        duration: const Duration(milliseconds: 140),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          height: phone ? 258 : 260,
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: hovered ? VyseColors.ink.withValues(alpha: .7) : VyseColors.ink.withValues(alpha: .07), width: hovered ? 2 : 1),
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            color: VyseColors.surface,
            // (the TV look: nothing blurred to draw at rest)
            boxShadow: tvLook ? null : [BoxShadow(color: Colors.black.withValues(alpha: .4), blurRadius: 30, offset: const Offset(0, 14))],
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(fit: StackFit.expand, children: [
            AnimatedScale(
              scale: hovered ? 1.04 : 1,
              duration: const Duration(milliseconds: 700),
              curve: Curves.easeOutCubic,
              child: LayoutBuilder(
                builder: (context, c) => CachedNetworkImage(
                  imageUrl: media.backdrop()!,
                  httpHeaders: NetImage.effectiveHeaders(media.backdrop()!),
                  fit: BoxFit.cover,
                  alignment: const Alignment(.5, -.3),
                  memCacheWidth: NetImage.decodeWidthFor(context, coverWidth(c, 16 / 9), most: 3840),
                  fadeInDuration: const Duration(milliseconds: 400),
                  placeholder: (_, _) => ColoredBox(color: VyseColors.surface),
                ),
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [VyseColors.bg.withValues(alpha: 0.95), Color(0xB3121212), Color(0x14121212)],
                  stops: [0, .45, 1],
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.all(phone ? 16 : 24),
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                if (!phone && media.poster() != null) ...[
                  Hero(
                    tag: tag,
                    child: Container(
                      width: 140,
                      height: 210,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(9),
                        boxShadow: tvLook ? null : [BoxShadow(color: Colors.black.withValues(alpha: .5), blurRadius: 20, offset: const Offset(0, 8))],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: CachedNetworkImage(
                        imageUrl: media.poster()!,
                        httpHeaders: NetImage.effectiveHeaders(media.poster()!),
                        fit: BoxFit.cover,
                        memCacheWidth: NetImage.note(media.poster()!, decodeWidth(context, 140)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 24),
                ],
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.end, children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(color: VyseColors.accent, borderRadius: BorderRadius.circular(4)),
                      child: Text('TOP RESULT',
                          style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w900, color: VyseColors.onAccent, letterSpacing: .4)),
                    ),
                    const SizedBox(height: 10),
                    Text(media.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: phone ? 22 : 30, fontWeight: FontWeight.w800, letterSpacing: -.8, height: 1.08)),
                    const SizedBox(height: 8),
                    Row(children: [
                      const Icon(Icons.star_rounded, size: 15, color: VyseColors.star),
                      const SizedBox(width: 3),
                      Text(media.rating.toStringAsFixed(1),
                          style: const TextStyle(color: VyseColors.star, fontWeight: FontWeight.w700, fontSize: 13)),
                      const SizedBox(width: 10),
                      Text([media.year ?? '', media.kind].where((s) => s.isNotEmpty).join('  ·  '),
                          style: TextStyle(color: VyseColors.textDim, fontSize: 13)),
                    ]),
                    if (!phone) ...[
                      const SizedBox(height: 10),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 560),
                        child: Text(media.overview,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: VyseColors.textDim, fontSize: 13.5, height: 1.55)),
                      ),
                    ],
                    SizedBox(height: tvLook ? 16 : 14),
                    // one row to a D-pad, entered on Play: Down from the search box lands there
                    // whichever button happens to sit under the middle of the box
                    // (they wrap on a narrow phone rather than run off the card)
                    DpadRail(child: Wrap(spacing: tvLook ? 12 : 8, runSpacing: 8, children: [
                      _MiniPill(
                        icon: Icons.play_arrow_rounded,
                        label: 'Play',
                        primary: true,
                        railEntry: true,
                        onTap: () => openPlayer(context, media, episode: media.isTv ? const PlayerEpisode(season: 1, number: 1) : null),
                      ),
                      _MiniPill(
                        icon: Icons.info_outline_rounded,
                        label: 'Details',
                        onTap: () => openDetails(context, media, heroTag: tag),
                      ),
                      ValueListenableBuilder<Set<String>>(
                        valueListenable: MyList.saved,
                        builder: (context, saved, _) {
                          final on = saved.contains(media.key);
                          return _MiniPill(
                            icon: on ? Icons.check_rounded : Icons.add_rounded,
                            label: on ? 'In My List' : 'My List',
                            onTap: () => TrackerHub.myListToggle(media),
                          );
                        },
                      ),
                    ])),
                  ]),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _MiniPill extends StatelessWidget {
  const _MiniPill({required this.icon, required this.label, required this.onTap, this.primary = false, this.railEntry = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary;

  /// Where a D-pad enters the row of buttons.
  final bool railEntry;

  // VyseTV's own look (Settings > Appearance > Style); Material 3's, or the TV look's, in _m3
  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) => tvLook
      ? primary
          ? TvButton(icon: icon, label: label, onTap: onTap, railEntry: railEntry, minWidth: 96)
          : TvButton.outlined(icon: icon, label: label, onTap: onTap, railEntry: railEntry)
      : M3Button(icon: icon, label: label, onTap: onTap, railEntry: railEntry, kind: primary ? M3Kind.filled : M3Kind.tonal);

  Widget _vyse(BuildContext context) => Pressable(
        onTap: onTap,
        builder: (context, hovered, pressed) {
          final fg = primary ? VyseColors.onPill : VyseColors.text;
          return AnimatedScale(
            scale: pressed ? .94 : 1,
            duration: const Duration(milliseconds: 120),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 13),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                color: primary
                    ? VyseColors.pill(hovered)
                    : VyseColors.ink.withValues(alpha: hovered ? .2 : .1),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 17, color: fg),
                const SizedBox(width: 5),
                Text(label, style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 12.5)),
              ]),
            ),
          );
        },
      );
}

/// Poster with its title and year underneath (search results need the names visible).
class _TitledPoster extends StatelessWidget {
  const _TitledPoster({required this.media, required this.heroTag});
  final Media media;
  final String heroTag;

  @override
  Widget build(BuildContext context) => tvLook
      // (the TV look: the card's own title, under it)
      ? PosterCard(media: media, heroTag: heroTag)
      : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: PosterCard(media: media, heroTag: heroTag)),
        const SizedBox(height: 7),
        Text(media.title,
            maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
        const SizedBox(height: 1),
        Row(children: [
          Text(media.year ?? '—', style: TextStyle(fontSize: 11, color: VyseColors.textFaint)),
          const Spacer(),
          if (media.rating > 0) ...[
            const Icon(Icons.star_rounded, size: 11, color: VyseColors.star),
            const SizedBox(width: 2),
            Text(media.rating.toStringAsFixed(1), style: TextStyle(fontSize: 11, color: VyseColors.textFaint)),
          ],
        ]),
      ]);
}

class _PersonTile extends StatelessWidget {
  const _PersonTile({required this.person, required this.onPick});
  final Person person;
  final ValueChanged<String> onPick;

  String get _tag => 'search/person/${person.id}';

  // VyseTV's own look (Settings > Appearance > Style); Material 3's, or the TV look's, in _m3
  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) => tvLook
      // (the TV look: TV M3's card, as for a title's cast)
      ? TvCard(
          onTap: () => openPerson(context, id: person.id, name: person.name, profilePath: person.profilePath, heroTag: _tag),
          aspectRatio: 2 / 3,
          title: person.name,
          subtitle: person.knownFor.isNotEmpty ? person.knownFor.first : person.department,
          image: person.photo == null
              ? Center(child: Icon(Icons.person_rounded, color: VyseColors.textFaint, size: 36))
              : Hero(
                  tag: _tag,
                  child: CachedNetworkImage(
                    imageUrl: person.photo!,
                    fit: BoxFit.cover,
                    alignment: Alignment.topCenter,
                    memCacheWidth: (124 * MediaQuery.devicePixelRatioOf(context)).round(),
                    fadeInDuration: Duration.zero,
                    placeholder: (_, _) => const SizedBox(),
                  ),
                ),
        )
      : Pressable(
        onTap: () => openPerson(context, id: person.id, name: person.name, profilePath: person.profilePath, heroTag: _tag),
        tooltip: person.knownFor.isEmpty ? null : 'Known for ${person.knownFor.take(3).join(', ')}',
        builder: (context, hovered, pressed) => Column(children: [
          AnimatedScale(
            scale: pressed ? .95 : (hovered ? 1.05 : 1),
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: VyseColors.surfaceHi,
                border: Border.all(color: hovered ? Colors.white : VyseColors.ink.withValues(alpha: .06), width: hovered ? 2 : 1),
              ),
              clipBehavior: Clip.antiAlias,
              child: person.photo == null
                  ? Icon(Icons.person_rounded, color: VyseColors.textFaint, size: 36)
                  : Hero(
                      tag: _tag,
                      child: CachedNetworkImage(
                        imageUrl: person.photo!,
                        fit: BoxFit.cover,
                        memCacheWidth: NetImage.note(person.photo!, decodeWidth(context, 88)),
                        placeholder: (_, _) => const SizedBox(),
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 9),
          Text(person.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: hovered ? VyseColors.text : VyseColors.textSoft)),
          const SizedBox(height: 2),
          Text(
            person.knownFor.isNotEmpty ? person.knownFor.first : person.department,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 10.5, color: VyseColors.textFaint),
          ),
        ]),
      );

  Widget _vyse(BuildContext context) => Pressable(
        onTap: () => openPerson(context, id: person.id, name: person.name, profilePath: person.profilePath, heroTag: _tag),
        tooltip: person.knownFor.isEmpty ? null : 'Known for ${person.knownFor.take(3).join(', ')}',
        builder: (context, hovered, pressed) => Column(children: [
          AnimatedScale(
            scale: pressed ? .95 : (hovered ? 1.05 : 1),
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: VyseColors.surfaceHi,
                border: Border.all(color: hovered ? Colors.white : VyseColors.ink.withValues(alpha: .06), width: hovered ? 2 : 1),
              ),
              clipBehavior: Clip.antiAlias,
              child: person.photo == null
                  ? Icon(Icons.person_rounded, color: VyseColors.textFaint, size: 36)
                  : Hero(
                      tag: _tag,
                      child: CachedNetworkImage(
                        imageUrl: person.photo!,
                        fit: BoxFit.cover,
                        memCacheWidth: NetImage.note(person.photo!, decodeWidth(context, 88)),
                        placeholder: (_, _) => const SizedBox(),
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 9),
          Text(person.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: hovered ? VyseColors.text : const Color(0xFFDADCE6))),
          const SizedBox(height: 2),
          Text(
            person.knownFor.isNotEmpty ? person.knownFor.first : person.department,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 10.5, color: VyseColors.textFaint),
          ),
        ]),
      );
}

class _ResultsSkeleton extends StatelessWidget {
  const _ResultsSkeleton({required this.posterW});
  final double posterW;

  @override
  Widget build(BuildContext context) {
    final inset = Layout.inset(context);
    final phone = Layout.isPhone(context);
    return Padding(
      padding: EdgeInsets.only(left: inset, right: phone ? 16 : 40),
      child: Shimmer(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SkeletonBox(width: double.infinity, height: phone ? 258 : 260, radius: 16),
          const SizedBox(height: 36),
          const SkeletonBox(width: 90, height: 14, radius: 4),
          const SizedBox(height: 14),
          SizedBox(
            height: posterW * 1.5,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: 8,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (_, _) => SkeletonBox(width: posterW, height: posterW * 1.5, radius: 7),
            ),
          ),
        ]),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.icon, required this.title, required this.body, this.action});
  final IconData icon;
  final String title;
  final String body;
  final (String, VoidCallback)? action;

  @override
  Widget build(BuildContext context) => FadeSlideIn(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 60, horizontal: 24),
          child: Center(
            child: Column(children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(shape: BoxShape.circle, color: VyseColors.ink.withValues(alpha: .05)),
                child: Icon(icon, size: 28, color: VyseColors.textDim),
              ),
              const SizedBox(height: 16),
              Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(body, textAlign: TextAlign.center, style: TextStyle(color: VyseColors.textDim, fontSize: 13)),
              if (action != null) ...[
                const SizedBox(height: 16),
                TextButton(onPressed: action!.$2, child: Text(action!.$1)),
              ],
            ]),
          ),
        ),
      );
}
