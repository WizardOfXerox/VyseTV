// The Telegram page: sign in (a QR code on a TV), then your chats and channels, a search across
// all of them, and Continue watching. A chat opens on its videos (telegram_chat_page.dart);
// a video plays in VyseTV's own player (telegram_play.dart).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/platform/platform_detector.dart';
import '../../core/theme.dart';
import '../../data/telegram/telegram.dart';
import '../../dpad/dpad_traversal.dart' show DpadRail;
import '../../widgets/common.dart';
import '../../widgets/dialogs/link_qr.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import 'telegram_chat_page.dart';
import 'telegram_play.dart';
import 'telegram_settings.dart';
import 'telegram_sign_in.dart';
import 'telegram_widgets.dart';
import '../../widgets/ambient.dart';

/// Videos fetched a page at a time, for a grid: what is in, whether more is coming, what went wrong.
class TgVideoFeed extends ChangeNotifier {
  TgVideoList? _list;
  final videos = <TgVideo>[];
  bool loading = false;
  String? error;
  int _run = 0;

  bool get done => _list?.done ?? true;
  bool get started => _list != null;

  /// Starts over on [list] (null: empty).
  void start(TgVideoList? list) {
    _run++;
    _list = list;
    videos.clear();
    error = null;
    loading = false;
    notifyListeners();
    if (list != null) unawaited(more());
  }

  Future<void> more() async {
    final list = _list;
    if (list == null || loading || list.done || error != null) return;
    final run = _run;
    loading = true;
    notifyListeners();
    try {
      final page = await list.more();
      if (run != _run) return;
      videos.addAll(page);
    } catch (e) {
      if (run != _run) return;
      error = Telegram.say(e);
    }
    loading = false;
    notifyListeners();
  }

  /// After an error: the same list, from where it stopped.
  void retry() {
    error = null;
    unawaited(more());
  }
}

/// How many skeleton cards stand in for a grid that is loading.
const _skeletons = 8;

/// A grid of video cards (or their skeletons), as slivers.
List<Widget> tgVideoGrid(BuildContext context, TgVideoFeed feed, {required String empty, required String emptyBody, bool showChat = false}) {
  final inset = Layout.inset(context), right = pageRight(context);
  final phone = Layout.isPhone(context);
  final places = {for (final p in Telegram.i.places.value) p.video.id: p};
  final count = feed.videos.length + (feed.loading ? (feed.videos.isEmpty ? _skeletons : 0) : 0);
  return [
    if (count > 0)
      SliverPadding(
        padding: EdgeInsetsDirectional.fromSTEB(inset, 4, right, 8),
        sliver: captionedGrid(
          maxWidth: phone ? 200 : 300,
          aspect: 9 / 16,
          caption: tgCaption,
          itemCount: count,
          itemBuilder: (context, i) {
            if (i >= feed.videos.length) return Shimmer(child: Column(children: [Expanded(child: SkeletonBox(width: double.infinity, height: double.infinity)), const SizedBox(height: tgCaption)]));
            final v = feed.videos[i];
            final p = places[v.id];
            return TgVideoCard(
              video: v,
              showChat: showChat,
              progress: p == null || p.finished ? null : p.fraction,
              onTap: () => unawaited(playTelegramVideo(context, v)),
            );
          },
        ),
      ),
    if (feed.error != null)
      SliverToBoxAdapter(child: EmptyState(icon: Icons.cloud_off_rounded, title: tr("Couldn't load the videos"), body: feed.error!, action: (tr('Try again'), feed.retry)))
    else if (!feed.loading && feed.videos.isEmpty && feed.started)
      SliverToBoxAdapter(child: EmptyState(icon: Icons.video_library_outlined, title: empty, body: emptyBody))
    else if (feed.loading && feed.videos.isNotEmpty)
      const SliverToBoxAdapter(child: Padding(padding: EdgeInsets.all(20), child: Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.2)))))
    else if (!feed.done && feed.videos.isNotEmpty)
      SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsetsDirectional.fromSTEB(inset, 8, right, 8),
          child: Center(child: PillButton(label: tr('More videos'), icon: Icons.expand_more_rounded, onTap: () => unawaited(feed.more()))),
        ),
      ),
  ];
}

/// The chips that narrow the chat list.
enum _Show {
  all('All', Icons.forum_outlined),
  channels('Channels', Icons.campaign_outlined),
  groups('Groups', Icons.groups_outlined),
  people('People', Icons.person_outline_rounded);

  const _Show(this._label, this.icon);
  final String _label;
  String get label => tr(_label);
  final IconData icon;

  bool has(TgChat c) => switch (this) {
        _Show.all => true,
        _Show.channels => c.kind == TgChatKind.channel,
        _Show.groups => c.kind == TgChatKind.group,
        _Show.people => c.kind == TgChatKind.person || c.kind == TgChatKind.bot || c.kind == TgChatKind.saved,
      };
}

class TelegramPage extends StatefulWidget {
  const TelegramPage({super.key, this.link});

  /// A post to play once you are signed in (a link pasted into Search before you were).
  final TgLink? link;

  @override
  State<TelegramPage> createState() => _TelegramPageState();
}

class _TelegramPageState extends State<TelegramPage> {
  final _scroll = ScrollController();
  final _search = TextEditingController();
  final _found = TgVideoFeed();

  List<TgChat>? _chats;
  bool _loadingChats = false;
  String? _chatError;
  _Show _show = _Show.all;
  String _query = '';
  bool _linkDone = false;
  TgStep? _was;

  final TelegramBackend _tg = Telegram.i;

  @override
  void initState() {
    super.initState();
    _tg.auth.addListener(_authChanged);
    _tg.places.addListener(_changed); // back from the player: Continue watching moves on
    _found.addListener(_changed);
    _scroll.addListener(_nearEnd);
    unawaited(_tg.start().then((_) => _authChanged()));
  }

  @override
  void dispose() {
    _tg.auth.removeListener(_authChanged);
    _tg.places.removeListener(_changed);
    _found.removeListener(_changed);
    _found.dispose();
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _authChanged() {
    if (!mounted) return;
    final step = _tg.auth.value.step;
    if (step == TgStep.signedIn && _was != TgStep.signedIn) {
      unawaited(_loadChats());
      final link = widget.link;
      if (link != null && !_linkDone) {
        _linkDone = true;
        unawaited(openTelegramLink(context, link));
      }
    }
    if (step != TgStep.signedIn) {
      _chats = null;
      _query = '';
      _found.start(null);
    }
    _was = step;
    setState(() {});
  }

  Future<void> _loadChats({bool more = false}) async {
    if (_loadingChats) return;
    setState(() {
      _loadingChats = true;
      _chatError = null;
    });
    try {
      final list = await _tg.chats(more: more);
      if (!mounted) return;
      setState(() => _chats = list);
    } catch (e) {
      if (!mounted) return;
      setState(() => _chatError = Telegram.say(e));
    } finally {
      if (mounted) setState(() => _loadingChats = false);
    }
  }

  void _nearEnd() {
    if (!_scroll.hasClients || _scroll.position.extentAfter > 700) return;
    if (_query.isNotEmpty) {
      unawaited(_found.more());
    } else if (_chats != null && _tg.moreChats && _chatError == null) {
      unawaited(_loadChats(more: true));
    }
  }

  void _runSearch(String text) {
    final q = text.trim();
    // a link to a post, pasted here: play it
    final link = TgLink.parse(q);
    if (link != null) {
      _search.clear();
      unawaited(openTelegramLink(context, link));
      return;
    }
    setState(() => _query = q);
    _found.start(q.isEmpty ? null : _tg.searchAll(q));
  }

  void _openChat(TgChat c) => unawaited(besideRail(context).push(ShellRoute(child: TelegramChatPage(chat: c))));

  Future<void> _resume(TgPlace p) async {
    try {
      final v = await _tg.reopen(p);
      if (!mounted) return;
      await playTelegramVideo(context, v);
    } catch (e) {
      if (mounted) showToast(context, ownText(Telegram.say(e), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = _tg.auth.value;
    final phone = Layout.isPhone(context);
    final inset = Layout.inset(context), right = pageRight(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 34);
    final signedIn = a.signedIn;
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
                  title: 'Telegram',
                  subtitle: signedIn
                      ? tr('Signed in as {name} · videos from your chats', {'name': a.username == null || a.username!.isEmpty ? a.name : '${a.name} (@${a.username})'})
                      : tr('Videos from your chats and channels, in VyseTV\'s player'),
                  trailing: signedIn ? PillButton(label: tr('Options'), icon: Icons.tune_rounded, onTap: () => showTelegramOptions(context)) : null,
                ),
              ),
            ),
            ...switch (a.step) {
              TgStep.signedIn => _signedIn(context),
              TgStep.noKey => [_padded(context, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const TgNoKeyCard(), const SizedBox(height: 18), const TgSignInFooter()]))],
              TgStep.starting when _was == null => [
                  _padded(context, const Padding(padding: EdgeInsets.all(40), child: Center(child: SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2.2))))),
                ],
              _ => [_padded(context, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const TgSignInCard(), const SizedBox(height: 18), const TgSignInFooter()]))],
            },
            SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
          ]),
        ),
      ]),
    );
  }

  Widget _padded(BuildContext context, Widget child) => SliverPadding(
        padding: EdgeInsetsDirectional.fromSTEB(Layout.inset(context), 0, pageRight(context), 0),
        sliver: SliverToBoxAdapter(child: FadeSlideIn(offset: 10, child: child)),
      );

  Widget _label(BuildContext context, String text, {Widget? trailing}) => SliverPadding(
        padding: EdgeInsetsDirectional.fromSTEB(Layout.inset(context), 22, pageRight(context), 12),
        sliver: SliverToBoxAdapter(
          child: Row(children: [
            Expanded(child: ownText(text, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, letterSpacing: -.3))),
            ?trailing,
          ]),
        ),
      );

  List<Widget> _signedIn(BuildContext context) {
    final inset = Layout.inset(context), right = pageRight(context);
    final phone = Layout.isPhone(context);
    final out = <Widget>[
      SliverPadding(
        padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 4),
        sliver: SliverToBoxAdapter(
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: FadeSlideIn(
                delay: const Duration(milliseconds: 90),
                offset: 10,
                child: VyseSearchField(controller: _search, hint: tr('Search videos in all your chats, or paste a t.me link'), busy: _found.loading && _found.videos.isEmpty, onSubmit: _runSearch),
              ),
            ),
          ),
        ),
      ),
    ];
    if (_query.isNotEmpty) {
      out
        ..add(_label(context, tr('Videos matching "{query}"', {'query': _query})))
        ..addAll(tgVideoGrid(context, _found, showChat: true, empty: tr('Nothing found'), emptyBody: tr('No video in your chats matches "{query}". Try fewer words, or look inside one chat.', {'query': _query})));
      return out;
    }

    // Continue watching
    final places = [for (final p in _tg.places.value) if (!p.finished) p].take(12).toList();
    if (places.isNotEmpty) {
      final w = phone ? 220.0 : 280.0;
      out
        ..add(_label(context, tr('Continue watching')))
        ..add(SliverToBoxAdapter(
          child: SizedBox(
            height: w * 9 / 16 + tgCaption,
            child: DpadRail(
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: EdgeInsetsDirectional.only(start: inset, end: right),
                itemCount: places.length,
                separatorBuilder: (_, _) => const SizedBox(width: 14),
                itemBuilder: (context, i) => SizedBox(
                  width: w,
                  child: TgVideoCard(
                    video: places[i].video,
                    showChat: true,
                    progress: places[i].fraction,
                    onTap: () => unawaited(_resume(places[i])),
                    // holding OK (a long press, a right click) takes it off the row
                    onLongPress: () async {
                      await _tg.forgetPlace(places[i].video);
                      if (mounted) setState(() {});
                    },
                  ),
                ),
              ),
            ),
          ),
        ));
    }

    // your chats
    out.add(_label(context, tr('Your chats')));
    out.add(SliverToBoxAdapter(
      child: SizedBox(
        height: 36,
        child: DpadRail(
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsetsDirectional.only(start: inset, end: right),
            itemCount: _Show.values.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (_, i) {
              final s = _Show.values[i];
              return FilterChipPill(label: s.label, icon: s.icon, selected: _show == s, onTap: () => setState(() => _show = s));
            },
          ),
        ),
      ),
    ));
    out.add(const SliverToBoxAdapter(child: SizedBox(height: 14)));
    final chats = _chats;
    if (chats == null) {
      if (_chatError != null) {
        out.add(SliverToBoxAdapter(child: EmptyState(icon: Icons.cloud_off_rounded, title: tr("Couldn't load your chats"), body: _chatError!, action: (tr('Try again'), () => unawaited(_loadChats())))));
      } else {
        out.add(SliverPadding(
          padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 0),
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 380, mainAxisExtent: 70, crossAxisSpacing: 12, mainAxisSpacing: 12),
            itemCount: 9,
            itemBuilder: (_, _) => Shimmer(child: SkeletonBox(width: double.infinity, height: 70, radius: 14)),
          ),
        ));
      }
      return out;
    }
    final shown = [for (final c in chats) if (_show.has(c)) c];
    if (shown.isEmpty && !_loadingChats) {
      out.add(SliverToBoxAdapter(
        child: EmptyState(
          icon: Icons.forum_outlined,
          title: switch (_show) {
            _Show.all => tr('No chats yet'),
            _Show.channels => tr('No channels yet'),
            _Show.groups => tr('No groups yet'),
            _Show.people => tr('No people yet'),
          },
          body: _show == _Show.all ? tr('Join channels in Telegram and they show up here.') : tr('Nothing of this kind in the chats loaded so far.'),
        ),
      ));
    } else {
      out.add(SliverPadding(
        padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, 0),
        sliver: SliverGrid.builder(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 380, mainAxisExtent: 70, crossAxisSpacing: 12, mainAxisSpacing: 12),
          itemCount: shown.length,
          itemBuilder: (_, i) => TgChatTile(chat: shown[i], onTap: () => _openChat(shown[i])),
        ),
      ));
    }
    if (_chatError != null) {
      out.add(SliverToBoxAdapter(child: EmptyState(icon: Icons.cloud_off_rounded, title: tr("Couldn't load more chats"), body: _chatError!, action: (tr('Try again'), () => unawaited(_loadChats(more: true))))));
    } else if (_loadingChats) {
      out.add(const SliverToBoxAdapter(child: Padding(padding: EdgeInsets.all(20), child: Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.2))))));
    } else if (_tg.moreChats) {
      out.add(SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsetsDirectional.fromSTEB(inset, 16, right, 0),
          child: Center(child: PillButton(label: tr('More chats'), icon: Icons.expand_more_rounded, onTap: () => unawaited(_loadChats(more: true)))),
        ),
      ));
    }
    return out;
  }
}

/// This build has no Telegram app key: what that means, and how to use your own.
class TgNoKeyCard extends StatelessWidget {
  const TgNoKeyCard({super.key});

  static const _site = 'https://my.telegram.org/apps';

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(maxWidth: 860),
        padding: EdgeInsets.all(Layout.isPhone(context) ? 18 : 28),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(28), color: VyseColors.surface),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const TgMark(),
          const SizedBox(height: 18),
          Text(tr('Telegram needs an app key'), style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: tracking(-.5))),
          const SizedBox(height: 8),
          Text(
            tr('Telegram lets an app sign people in only with an app key of its own, and this build of VyseTV has none. '
            'You can use your own: sign in at my.telegram.org, open "API development tools", create an app, '
            'then enter its api_id and api_hash here. It is free and takes a minute.'),
            style: TextStyle(fontSize: 13.5, color: VyseColors.textDim, height: 1.45),
          ),
          const SizedBox(height: 20),
          DpadRail(
            child: Wrap(spacing: 10, runSpacing: 10, children: [
              PillButton(label: tr('Enter your app key'), icon: Icons.key_rounded, primary: true, onTap: () => unawaited(changeTelegramAppKey(context))),
              PillButton(
                label: 'my.telegram.org',
                icon: PlatformDetector.isTV() ? Icons.qr_code_2_rounded : Icons.open_in_new_rounded,
                onTap: () => PlatformDetector.isTV() ? unawaited(showLinkQr(context, _site)) : unawaited(launchUrl(Uri.parse(_site), mode: LaunchMode.externalApplication)),
              ),
            ]),
          ),
        ]),
      );
}
