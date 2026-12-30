import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../data/account/account.dart';
import '../../data/party/lounges.dart';
import '../../widgets/common.dart';
import '../../widgets/section_chrome.dart';
import 'lounge_page.dart';
import 'party_widgets.dart';
import 'rooms_view.dart' show PartyField, PartySheet;
import '../../widgets/ambient.dart';
import '../../widgets/liquid.dart';

// Lounges: public chat rooms in Party, for talking rather than watching. Party's Lounges tab
// (official ones on top, then yours), the page to find others, and making one.

IconData loungeIcon(String topic) => switch (topic) {
  'films' => Icons.movie_rounded,
  'series' => Icons.tv_rounded,
  'anime' => Icons.auto_awesome_rounded,
  'music' => Icons.music_note_rounded,
  'games' => Icons.sports_esports_rounded,
  'help' => Icons.help_outline_rounded,
  'talk' => Icons.forum_rounded,
  _ => Icons.tag_rounded,
};

void _toast(BuildContext context, String text, {IconData icon = Icons.error_outline_rounded}) =>
    showToast(context, ownText(text, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: icon);

/// Opens a lounge in the current tab (or stays on it when it's on top already).
Future<void> openLounge(NavigatorState nav, Lounge lounge) async {
  final name = 'lounge/${lounge.id}';
  String? top;
  nav.popUntil((r) {
    top = r.settings.name;
    return true;
  });
  if (top == name) return;
  await nav.push(
    ShellRoute(
      settings: RouteSettings(name: name),
      child: LoungePage(lounge: lounge),
    ),
  );
}

/// The page that finds lounges people made.
Future<void> openLoungeList(NavigatorState nav) => nav.push(
  ShellRoute(
    settings: const RouteSettings(name: 'lounges'),
    child: const LoungesPage(),
  ),
);

/// Party's Lounges tab, the first beside Messages: Find and Make, then the official lounges and
/// the ones you have a seat in, one line each. Unread ones are bright, replies to you counted.
class PartyLoungesTab extends StatelessWidget {
  const PartyLoungesTab({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([Lounges.official, Lounges.mine]),
    builder: (context, _) {
      final mine = {for (final l in Lounges.mine.value) l.id: l};
      final official = [for (final l in Lounges.official.value) mine[l.id] ?? l];
      final yours = [for (final l in Lounges.mine.value) if (!l.official) l];
      final nav = Navigator.of(context);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              PartyChipButton(icon: Icons.explore_outlined, label: tr('Find lounges'), onTap: () => openLoungeList(nav)),
              PartyChipButton(icon: Icons.add_rounded, label: tr('Make a lounge'), onTap: () => showMakeLoungeDialog(context)),
            ],
          ),
          const SizedBox(height: 16),
          if (official.isEmpty && yours.isEmpty)
            PartyNote(icon: Icons.forum_outlined, text: tr('Public chat rooms. Find one to join, or make your own.'))
          else ...[
            if (official.isNotEmpty) _LoungeList(title: tr('Official'), lounges: official),
            if (official.isNotEmpty && yours.isNotEmpty) const SizedBox(height: 18),
            if (yours.isNotEmpty) _LoungeList(title: tr('Yours'), lounges: yours),
          ],
        ],
      );
    },
  );
}

/// A titled card of lounge lines, as the friend lists beside it.
class _LoungeList extends StatelessWidget {
  const _LoungeList({required this.title, required this.lounges});
  final String title;
  final List<Lounge> lounges;

  @override
  Widget build(BuildContext context) {
    final nav = Navigator.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 4, bottom: 8),
          child: ownText(
            title,
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: tracking(.7), color: VyseColors.textDim),
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: partyCard,
            borderRadius: BorderRadius.circular(18),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < lounges.length; i++) ...[
                if (i > 0) Divider(height: 1, thickness: 1, color: VyseColors.stroke),
                LoungeRow(lounge: lounges[i], onTap: () => openLounge(nav, lounges[i])),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// A lounge's line: its topic's icon, its name (bright when there's something new) and what it
/// is about, replies to you, and how full it is.
class LoungeRow extends StatelessWidget {
  const LoungeRow({super.key, required this.lounge, required this.onTap});
  final Lounge lounge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = lounge;
    final fresh = l.joined && l.unread && !l.muted;
    final lit = fresh || l.replies > 0;
    final full = l.full && !l.joined;
    return Pressable(
      onTap: onTap,
      tooltip: l.joined ? null : (full ? tr('Full') : tr('Take a seat to read it')),
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        color: Colors.white.withValues(alpha: hovered ? .05 : 0),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: VyseColors.accent.withValues(alpha: lit ? .22 : .1),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(loungeIcon(l.topic), size: 20, color: lit ? VyseColors.accent : VyseColors.textDim),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ownText(
                    l.name,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: lit ? FontWeight.w900 : FontWeight.w700,
                      color: lit || l.joined ? VyseColors.text : VyseColors.textDim,
                    ),
                  ),
                  const SizedBox(height: 2),
                  ownText(
                    l.description.isEmpty ? l.topicName : l.description,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: VyseColors.textDim, fontWeight: FontWeight.w500),
                  ),
                ],
              ),
            ),
            if (l.replies > 0) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(color: VyseColors.accent, borderRadius: BorderRadius.circular(13)),
                child: ownText(
                  '@${l.replies > 9 ? '9+' : l.replies}',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: Colors.black),
                ),
              ),
            ] else if (fresh) ...[
              const SizedBox(width: 8),
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(color: VyseColors.text, shape: BoxShape.circle),
              ),
            ],
            const SizedBox(width: 10),
            Icon(Icons.event_seat_rounded, size: 13, color: full ? const Color(0xFFFF8A8C) : VyseColors.textFaint),
            const SizedBox(width: 4),
            ownText(
              '${l.size}/${l.limit}',
              style: TextStyle(fontSize: 12, color: full ? const Color(0xFFFF8A8C) : VyseColors.textFaint, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────── Finding lounges ─────────────────────────

/// Every lounge people made, busiest first: search by name, filter by topic, make your own.
class LoungesPage extends StatefulWidget {
  const LoungesPage({super.key});

  @override
  State<LoungesPage> createState() => _LoungesPageState();
}

class _LoungesPageState extends State<LoungesPage> {
  final _query = TextEditingController();
  String _topic = '';
  List<Lounge>? _results;
  String? _error;
  Timer? _debounce;
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final n = ++_asked;
    try {
      final list = await Lounges.browse(query: _query.text, topic: _topic);
      if (mounted && n == _asked) {
        setState(() {
          _results = list;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && n == _asked) setState(() => _error = Account.describe(e));
    }
  }

  void _typed(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _search);
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final side = phone ? 16.0 : Layout.inset(context);
    final right = pageRight(context);
    final nav = Navigator.of(context);
    return Material(
      color: Ambient.base(context),
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: EdgeInsetsDirectional.fromSTEB(side - 8, Layout.windowChrome(context) + (phone ? 6 : 14), right, 0),
            sliver: SliverToBoxAdapter(
              child: Row(
                children: [
                  if (nav.canPop())
                    IconButton(
                      tooltip: tr('Back'),
                      onPressed: () => nav.maybePop(),
                      icon: Icon(Icons.arrow_back_rounded, color: VyseColors.textDim),
                    ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      tr('Lounges'),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: phone ? 24 : 30, fontWeight: FontWeight.w900, letterSpacing: tracking(-.6)),
                    ),
                  ),
                  ValueListenableBuilder<LoungeMaking>(
                    valueListenable: Lounges.making,
                    builder: (context, m, _) => PartyChipButton(
                      icon: Icons.add_rounded,
                      label: phone ? tr('Make') : tr('Make a lounge'),
                      primary: m.can,
                      onTap: () => m.can ? showMakeLoungeDialog(context) : _toast(context, _whyNot(m), icon: Icons.info_outline_rounded),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsetsDirectional.fromSTEB(side, 14, right, 0),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _query,
                    onChanged: _typed,
                    onSubmitted: (_) => _search(),
                    onTapOutside: dismissKeyboard,
                    maxLength: 40,
                    style: const TextStyle(fontSize: 14.5),
                    cursorColor: VyseColors.accent,
                    decoration: InputDecoration(
                      counterText: '',
                      hintText: tr('Search lounges'),
                      hintStyle: TextStyle(color: VyseColors.textFaint),
                      prefixIcon: Icon(Icons.search_rounded, color: VyseColors.textFaint),
                      filled: true,
                      fillColor: Colors.white.withValues(alpha: .05),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(18),
                        borderSide: BorderSide(color: Colors.white.withValues(alpha: .06)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(18),
                        borderSide: BorderSide(color: VyseColors.accent.withValues(alpha: .7), width: 1.5),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final (id, label) in [('', tr('All')), for (final e in loungeTopics.entries) (e.key, tr(e.value))]) ...[
                          FilterChipPill(
                            label: label,
                            icon: id.isEmpty ? null : loungeIcon(id),
                            selected: _topic == id,
                            onTap: () {
                              setState(() => _topic = id);
                              _search();
                            },
                          ),
                          const SizedBox(width: 8),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
              ),
            ),
          ),
          ..._list(context, side, right),
          SliverToBoxAdapter(child: SizedBox(height: 40 + MediaQuery.paddingOf(context).bottom)),
        ],
      ),
    );
  }

  List<Widget> _list(BuildContext context, double side, double right) {
    if (_error != null && _results == null) {
      return [
        SliverPadding(
          padding: EdgeInsetsDirectional.fromSTEB(side, 24, right, 0),
          sliver: SliverToBoxAdapter(child: ownText(_error!, style: TextStyle(color: VyseColors.textDim))),
        ),
      ];
    }
    if (_results == null) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.only(top: 40),
            child: Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: VyseColors.textDim))),
          ),
        ),
      ];
    }
    final nav = Navigator.of(context);
    Widget section(String title, List<Lounge> list) => SliverPadding(
      padding: EdgeInsetsDirectional.fromSTEB(side, 18, right, 0),
      sliver: SliverToBoxAdapter(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: ownText(title, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: tracking(.7), color: VyseColors.textDim)),
            ),
            LayoutBuilder(
              builder: (context, c) {
                final cols = (c.maxWidth / 330).floor().clamp(1, 4);
                final w = (c.maxWidth - (cols - 1) * 12) / cols;
                return Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [for (final l in list) SizedBox(width: w, child: LoungeCard(lounge: l, onTap: () => openLounge(nav, l)))],
                );
              },
            ),
          ],
        ),
      ),
    );
    final mine = {for (final l in Lounges.mine.value) l.id: l};
    final searching = _query.text.trim().isNotEmpty || _topic.isNotEmpty;
    final official = [
      for (final l in Lounges.official.value)
        if (!searching || l.topic == _topic || l.name.toLowerCase().contains(_query.text.trim().toLowerCase())) mine[l.id] ?? l,
    ];
    final made = [for (final l in _results!) mine[l.id] ?? l];
    return [
      if (official.isNotEmpty) section('OFFICIAL', official),
      if (made.isNotEmpty)
        section(searching ? 'FOUND' : 'MADE BY PEOPLE', made)
      else
        SliverPadding(
          padding: EdgeInsetsDirectional.fromSTEB(side, 24, right, 0),
          sliver: SliverToBoxAdapter(
            child: ownText(
              searching ? tr('No lounge like that. Make it yourself?') : tr('Nobody has made a lounge yet. Be the first.'),
              style: TextStyle(fontSize: 13.5, color: VyseColors.textDim),
            ),
          ),
        ),
    ];
  }
}

String _whyNot(LoungeMaking m) {
  final at = m.at;
  if (at != null) {
    return tr('Accounts can make a lounge once they are 7 days old. Yours can from {day} {month}.', {'day': at.day, 'month': fmtMonth(at.month)});
  }
  return m.why.isEmpty ? tr("You can't make a lounge right now.") : m.why;
}

/// A lounge in the list: name, topic, what it's about, seats and who's there now.
class LoungeCard extends StatelessWidget {
  const LoungeCard({super.key, required this.lounge, required this.onTap});
  final Lounge lounge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = lounge;
    final full = l.full && !l.joined;
    return Pressable(
      onTap: onTap,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        height: 128,
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: hovered ? const Color(0xFF1D1D20) : partyCard,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(loungeIcon(l.topic), size: 18, color: VyseColors.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: ownText(
                    l.name,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                ),
                if (l.replies > 0)
                  Container(
                    margin: const EdgeInsetsDirectional.only(start: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(color: VyseColors.accent, borderRadius: BorderRadius.circular(13)),
                    child: ownText('@${l.replies}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: Colors.black)),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Expanded(
              child: ownText(
                l.description.isEmpty ? l.topicName : l.description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, height: 1.35, color: VyseColors.textDim),
              ),
            ),
            Row(
              children: [
                Icon(Icons.event_seat_rounded, size: 13, color: full ? const Color(0xFFFF8A8C) : VyseColors.textFaint),
                const SizedBox(width: 4),
                ownText(
                  full ? tr('Full · {size}/{limit}', {'size': l.size, 'limit': l.limit}) : '${l.size}/${l.limit}',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: full ? const Color(0xFFFF8A8C) : VyseColors.textFaint),
                ),
                if (l.here > 0) ...[
                  const SizedBox(width: 12),
                  Container(width: 7, height: 7, decoration: BoxDecoration(color: presenceColor('online'), shape: BoxShape.circle)),
                  const SizedBox(width: 5),
                  Text(trn(l.here, '{n} here', '{n} here'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: VyseColors.textFaint)),
                ],
                const Spacer(),
                Flexible(
                  child: ownText(
                    l.joined ? tr('Your seat') : l.topicName,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: l.joined ? VyseColors.accent : VyseColors.textFaint),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────── Making / editing ─────────────────────────

/// Makes a lounge (then opens it), or with [edit], changes one you own.
Future<void> showMakeLoungeDialog(BuildContext context, {Lounge? edit}) async {
  final nav = Navigator.of(context);
  if (edit == null && !Lounges.making.value.can) {
    await Lounges.refresh();
    if (!context.mounted) return;
    final m = Lounges.making.value;
    if (!m.can) return _toast(context, _whyNot(m), icon: Icons.info_outline_rounded);
  }
  final made = await showVyseDialog<Lounge>(
    context: context,
    useRootNavigator: true,
    barrierColor: Colors.black.withValues(alpha: .6),
    builder: (_) => _MakeLounge(edit: edit),
  );
  if (made != null && edit == null) await openLounge(nav, made);
}

class _MakeLounge extends StatefulWidget {
  const _MakeLounge({this.edit});
  final Lounge? edit;

  @override
  State<_MakeLounge> createState() => _MakeLoungeState();
}

class _MakeLoungeState extends State<_MakeLounge> {
  late final _name = TextEditingController(text: widget.edit?.name ?? '');
  late final _about = TextEditingController(text: widget.edit?.description ?? '');
  late String _topic = widget.edit?.topic ?? '';
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _name.dispose();
    _about.dispose();
    super.dispose();
  }

  bool get _ready => _name.text.trim().length >= 3 && _topic.isNotEmpty;

  Future<void> _save() async {
    if (!_ready || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final e = widget.edit;
      final l = e == null
          ? await Lounges.make(name: _name.text.trim(), description: _about.text.trim(), topic: _topic)
          : await Lounges.manage(e.id, {'name': _name.text.trim(), 'description': _about.text.trim(), 'topic': _topic});
      if (mounted) Navigator.pop(context, l);
    } catch (e) {
      if (mounted) setState(() => _error = Account.describe(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PartySheet(
    title: widget.edit == null ? tr('Make a lounge') : tr('Edit lounge'),
    subtitle: widget.edit == null
        ? tr('A public chat room for up to 30 people. It goes after 3 days without a message. You can have one.')
        : tr('Everyone in it sees the change.'),
    error: _error,
    action: widget.edit == null ? tr('Make lounge') : tr('Save'),
    busy: _busy,
    enabled: _ready,
    onAction: _save,
    children: [
      PartyField(controller: _name, label: tr('Name'), hint: tr('Horror club'), maxLength: 32, onSubmit: _save),
      const SizedBox(height: 12),
      PartyField(controller: _about, label: tr('What it is about (optional)'), hint: tr('Scary films, old and new'), maxLength: 200, onSubmit: _save),
      const SizedBox(height: 16),
      Padding(
        padding: EdgeInsetsDirectional.only(start: 4, bottom: 8),
        child: Text(tr('Topic'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: VyseColors.textDim)),
      ),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final e in loungeTopics.entries)
            FilterChipPill(label: tr(e.value), icon: loungeIcon(e.key), selected: _topic == e.key, onTap: () => setState(() => _topic = e.key)),
        ],
      ),
    ],
  );
}
