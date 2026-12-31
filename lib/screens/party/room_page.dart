import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/platform/apple_tv.dart';
import '../../core/platform/webos.dart';
import '../../core/nav.dart' show rootNavigatorKey;
import '../../core/theme.dart';
import '../../data/account/account.dart';
import '../../data/anime/anilist.dart';
import '../../data/party/alerts.dart' show PartyAlerts;
import '../../data/party/chat_quote.dart';
import '../../data/party/friends.dart';
import '../../data/party/party_live.dart';
import '../../data/party/rooms.dart';
import '../../data/party/voice.dart';
import '../../data/party/voice_lg.dart';
import '../../data/party/watch_party.dart';
import '../../dpad/dpad_navigator.dart';
import '../../widgets/common.dart';
import '../../widgets/section_chrome.dart';
import '../../data/anime/anime_sources.dart' show AnimeTarget;
import '../../data/catalog/tmdb.dart' show Media, episodeLabel;
import '../player/player_page.dart' show PlayerPage, PlayerEpisode, MiniPlayer;

import 'party_live_player.dart';
import 'party_music_room.dart';
import 'member_menu.dart';
import 'rooms_view.dart' show showRoomSizeDialog;
import 'party_strip.dart' show HoldToTalk;
import 'chat_view.dart';
import 'party_widgets.dart';
import '../../core/liquid.dart';
import '../../core/look.dart';
import '../../widgets/ambient.dart';
import '../../widgets/liquid.dart';

void _toast(BuildContext context, String text, {IconData icon = Icons.error_outline_rounded}) => showToast(
  context,
  ownText(text, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
  icon: icon,
);

/// The room you're in: its voice call, its watch party (playing right here, like a screen share),
/// owner tools and the chat. Being in the room means being in the call: this page connects it,
/// and Leave hangs up and leaves. Leaving this page keeps you in.
class RoomPage extends StatefulWidget {
  const RoomPage({super.key});

  /// The watch party fills the window (full screen on desktop).
  static final theater = ValueNotifier<bool>(false);

  /// Room pages open anywhere (one per tab at most); only the newest plays the video.
  static final _open = <_RoomPageState>[];
  static final _openChanged = ValueNotifier<int>(0);

  static bool isOpenIn(NavigatorState nav) => _open.any((s) => s.mounted && s._nav == nav);

  // The watch party's player: one per title, and the same one wherever it shows. Its key moves
  // it between the tile, full screen and the small window over the app without a restart.
  static GlobalKey _playerKey = GlobalKey();
  static String? _playerFor;
  static ({Media media, PlayerEpisode? episode, AnimeTarget? anime})? _playing;

  /// The watch party in the small window over the app ([MiniPlayer.room]), with this page
  /// closed: the room is still yours, and so is the rest of the app.
  static Widget? miniPlayer() {
    final p = _playing;
    if (p == null) return null;
    return PlayerPage(
      key: _playerKey,
      media: p.media,
      episode: p.episode,
      party: true,
      embedded: true,
      anime: p.anime,
      mini: true,
      onRestore: restoreMini,
      onClose: () => MiniPlayer.room.value = false,
    );
  }

  /// Back from the small window: the room opens with the watch party filling the window, and
  /// takes its player back as it does.
  static void restoreMini() {
    theater.value = true;
    rootNavigatorKey.currentState?.popUntil((r) => r.isFirst); // a page over the app would hide it
    PartyAlerts.onOpen?.call('room');
  }

  @override
  State<RoomPage> createState() => _RoomPageState();
}

/// The room's watch party in the small window (the floating layer shows this while
/// [MiniPlayer.room] is on). It ends with the watch, and when the room moves on to another
/// title: that one starts on the room page.
class RoomMiniPlayer extends StatefulWidget {
  // Not const on purpose: the floating layer makes a new one every time it builds (a drag, a
  // resize), which is what gets the video underneath to report where it has moved to.
  // ignore: prefer_const_constructors_in_immutables
  RoomMiniPlayer({super.key});

  @override
  State<RoomMiniPlayer> createState() => _RoomMiniPlayerState();
}

class _RoomMiniPlayerState extends State<RoomMiniPlayer> {
  @override
  void initState() {
    super.initState();
    WatchParty.state.addListener(_watchChanged);
  }

  @override
  void dispose() {
    WatchParty.state.removeListener(_watchChanged);
    super.dispose();
  }

  void _watchChanged() {
    final s = WatchParty.state.value;
    if (s != null && !s.isMusic && !s.isLive && s.media.key == RoomPage._playerFor) return;
    MiniPlayer.room.value = false;
    if (s != null && !s.mine && mounted) {
      _toast(context, s.isMusic ? tr('Music is on in your room now.') : tr('{title} is on in your room now. Open the room to watch together.', {'title': s.media.shown}), icon: Icons.groups_rounded);
    }
  }

  @override
  Widget build(BuildContext context) => RoomPage.miniPlayer() ?? const SizedBox.shrink();
}

/// A room message as a line of the chat.
ChatLine _line(RoomMessage m) => ChatLine.message(id: m.id, user: m.user, name: m.name, avatarUrl: m.avatarUrl, body: m.body, created: m.created, quote: m.reply);

class _RoomPageState extends State<RoomPage> {
  final _lines = <ChatLine>[]; // oldest first, with "X joined" / "X left"
  ChatQuote? _replying; // the message the box answers
  final _scroll = ScrollController();
  final _input = TextEditingController();
  final _focus = FocusNode();
  StreamSubscription<RoomMessage>? _sub;
  String? _roomId;
  Map<String, String> _people = {}; // id → name, to notice joins and leaves
  bool _sending = false;
  NavigatorState? _nav;
  WatchState? _watch; // what the video tile shows
  bool _full = false; // this page has the whole window for the video
  Anime? _anime; // an anime watch's AniList details, for its player
  int? _animeAsked;

  /// The watch's anime, once AniList has answered (asked once per title).
  Anime? _animeOf(Media m) {
    if (_anime?.id == m.id) return _anime;
    if (_animeAsked != m.id) {
      _animeAsked = m.id;
      AniList.details(m.id).then((a) {
        if (mounted && _animeAsked == a.id) setState(() => _anime = a);
      }, onError: (Object _) {});
    }
    return null;
  }

  bool get _active => RoomPage._open.isNotEmpty && identical(RoomPage._open.last, this);

  @override
  void initState() {
    super.initState();
    Rooms.mine.addListener(_roomChanged);
    WatchParty.state.addListener(_watchChanged);
    RoomPage.theater.addListener(_syncTheater);
    RoomPage._openChanged.addListener(_syncTheater);
    MiniPlayer.room.addListener(_syncTheater);
    RoomPage._open.add(this);
    PartyAlerts.roomChatsOpen++; // its chat is on screen: no sound for it
    _tellOthers();
    _watch = WatchParty.state.value;
    hideBottomBar.value++; // phones: the room gets the whole screen
    _sub = Rooms.messages.listen((m) {
      if (_lines.any((l) => l.id == m.id) || Friends.lists.value.blockedIds.contains(m.user)) return;
      setState(() => _lines.add(_line(m)));
      _toBottom();
    });
    _roomChanged();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (Voice.state.value == VoiceState.off && Rooms.mine.value != null) _joinVoice();
      // the room is on screen again: its watch party comes back from the small window
      if (mounted) MiniPlayer.room.value = false;
      _syncTheater();
    });
  }

  bool _minimized = false; // the player left for the small window from here: this page is closing

  /// The watch party carries on in the small window over the app, and this page closes.
  void _minimize() {
    _minimized = true;
    RoomPage.theater.value = false;
    MiniPlayer.session.value = null; // one video at a time
    MiniPlayer.room.value = true;
    Navigator.of(context).maybePop().then((left) {
      if (!left && mounted) setState(() => _minimized = false);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _nav = Navigator.maybeOf(context);
  }

  static void _tellOthers() => WidgetsBinding.instance.addPostFrameCallback((_) => RoomPage._openChanged.value++);

  Future<void> _joinVoice() async {
    // (an LG TV joins through VyseTV's own listening client, lib/data/party/voice_lg.dart; a
    // package built without it has no voice. A Samsung TV has Samsung's WebRTC, added by
    // tool/tizen/stage.py; an Apple TV the iPhone's, compiled into the app for tvOS 17. A TV with
    // no microphone listens: Voice.noMic)
    if (WebOS.isTv && !LgVoice.available) return _toast(context, tr('Voice calls are not available on this TV'));
    try {
      await Voice.join();
    } catch (e) {
      if (mounted) _toast(context, tr("Couldn't connect to the room's voice: {Account}", {'Account': Account.describe(e)}));
    }
  }

  /// A new title (or none) in the room: the tile follows; full screen ends with the watch.
  void _watchChanged() {
    final s = WatchParty.state.value, was = _watch;
    _watch = s;
    if (s == null && RoomPage.theater.value) RoomPage.theater.value = false;
    if ((s == null) != (was == null) || (s != null && !s.sameTitle(was))) {
      _syncTheater();
    }
  }

  /// Takes the whole window for the video, or gives it back.
  void _syncTheater() {
    final want = RoomPage.theater.value && _watch != null && _active && mounted;
    if (want != _full) {
      _full = want;
      fullWindow.value += want ? 1 : -1;
      if (isDesktopNative) unawaited(windowManager.setFullScreen(want));
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    Rooms.mine.removeListener(_roomChanged);
    WatchParty.state.removeListener(_watchChanged);
    RoomPage.theater.removeListener(_syncTheater);
    RoomPage._openChanged.removeListener(_syncTheater);
    MiniPlayer.room.removeListener(_syncTheater);
    RoomPage._open.remove(this);
    final full = _full;
    if (full && isDesktopNative) unawaited(windowManager.setFullScreen(false));
    // after this frame: the tree is locked while pages are being taken down
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (full) fullWindow.value--;
      if (RoomPage._open.isEmpty) RoomPage.theater.value = false;
    });
    _tellOthers();
    PartyAlerts.roomChatsOpen--;
    hideBottomBar.value--;
    _sub?.cancel();
    _scroll.dispose();
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _roomChanged() {
    final room = Rooms.mine.value;
    if (room == null) {
      if (mounted) setState(() {});
      return;
    }
    if (room.id != _roomId) {
      _roomId = room.id;
      _people = {for (final m in room.members) m.id: m.name};
      _lines.clear();
      Rooms.history(room.id).then((list) {
        if (!mounted || _roomId != room.id) return;
        final blocked = Friends.lists.value.blockedIds;
        setState(() => _lines.insertAll(0, list.where((m) => !blocked.contains(m.user)).map(_line)));
        _toBottom();
      }, onError: (Object _) {});
    } else {
      final now = {for (final m in room.members) m.id: m.name};
      for (final e in now.entries) {
        if (!_people.containsKey(e.key)) _lines.add(ChatLine.note(tr('{name} joined', {'name': e.value})));
      }
      for (final e in _people.entries) {
        if (!now.containsKey(e.key)) _lines.add(ChatLine.note(tr('{name} left', {'name': e.value})));
      }
      _people = now;
    }
    if (mounted) setState(() {});
  }

  void _toBottom() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_scroll.hasClients) _scroll.animateTo(0, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
  });

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final m = await Rooms.send(text, replyTo: _replying?.id);
      _input.clear();
      if (mounted) setState(() => _replying = null);
      if (mounted && !_lines.any((l) => l.id == m.id)) {
        setState(() => _lines.add(_line(m)));
        _toBottom();
      }
    } catch (e) {
      if (mounted) _toast(context, Account.describe(e));
    } finally {
      if (mounted) setState(() => _sending = false);
      _focus.requestFocus();
    }
  }

  Future<void> _leave() async {
    try {
      await Rooms.leave();
      if (mounted) Navigator.of(context).maybePop();
    } catch (e) {
      if (mounted) _toast(context, Account.describe(e));
    }
  }

  Future<void> _manage(Map<String, dynamic> body, {String? done}) async {
    try {
      await Rooms.manage(body);
      if (mounted && done != null) _toast(context, done, icon: Icons.check_circle_rounded);
    } catch (e) {
      if (mounted) _toast(context, Account.describe(e));
    }
  }

  Future<void> _edit(PartyRoom room) async {
    final name = TextEditingController(text: room.name);
    final topic = TextEditingController(text: room.topic);
    final ok = await showVyseDialog<bool>(
      context: context,
      builder: (ctx) => VyseAlertDialog(
        backgroundColor: VyseColors.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        title: Text(tr('Edit room'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                onTapOutside: dismissKeyboard,
                controller: name,
                maxLength: 40,
                autofocus: true,
                decoration: InputDecoration(labelText: tr('Name')),
              ),
              TextField(
                onTapOutside: dismissKeyboard,
                controller: topic,
                maxLength: 120,
                decoration: InputDecoration(labelText: tr('Topic')),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel'))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Save'))),
        ],
      ),
    );
    if (ok == true && name.text.trim().isNotEmpty) await _manage({'name': name.text.trim(), 'topic': topic.text.trim()});
    name.dispose();
    topic.dispose();
  }

  Future<void> _kick(RoomMember m) async {
    final ok = await showVyseDialog<bool>(
      context: context,
      builder: (ctx) => VyseAlertDialog(
        backgroundColor: VyseColors.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        title: Text(tr('Remove {name}?', {'name': m.name}), style: const TextStyle(fontWeight: FontWeight.w800)),
        content: Text(tr("They can't come back for 10 minutes."), style: TextStyle(color: VyseColors.textDim)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Cancel'), style: TextStyle(color: VyseColors.text)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFFF4D4F), foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Remove'), style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (ok == true) await _manage({'kick': m.id});
  }

  @override
  Widget build(BuildContext context) {
    final room = Rooms.mine.value;
    final phone = Layout.isPhone(context);
    final side = phone ? 12.0 : Layout.inset(context);
    if (room == null) {
      return Material(
        color: Ambient.base(context),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.meeting_room_outlined, size: 40, color: VyseColors.textFaint),
              const SizedBox(height: 12),
              Text(tr("You're not in a room."), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              PartyChipButton(icon: Icons.arrow_back_rounded, label: tr('Back to Party'), onTap: () => Navigator.of(context).maybePop()),
            ],
          ),
        ),
      );
    }
    // the watch party's player: one per title, kept while it moves between the tile and full screen
    final s = _watch;
    Widget? video;
    if (s != null && !s.isMusic && _active) {
      final id = s.media.key;
      if (id != RoomPage._playerFor) {
        RoomPage._playerFor = id;
        RoomPage._playerKey = GlobalKey();
        RoomPage._playing = null;
      }
      final a = s.media.anime ? _animeOf(s.media) : null;
      if (s.isLive) {
        video = PartyLivePlayer(
          key: RoomPage._playerKey,
          url: PartyLive.urlFor(s),
          title: s.media.shown,
          full: _full,
          onExpand: () => RoomPage.theater.value = !RoomPage.theater.value,
        );
      } else
      // an anime plays from the anime servers, once AniList has given its details
      if (!s.media.anime || a != null) {
        // kept for the small window, which shows this same player when it's minimized
        final p = RoomPage._playing = (
          media: a?.media ?? s.media,
          episode: s.season != null && s.episode != null ? PlayerEpisode(season: s.season!, number: s.episode!, name: s.episodeName) : null,
          anime: a == null ? null : AnimeTarget(a, episodes: a.aired ?? a.episodes),
        );
        // minimized: it plays in the small window over the app, not here
        if (!MiniPlayer.room.value && !_minimized) {
          video = PlayerPage(
            key: RoomPage._playerKey,
            media: p.media,
            episode: p.episode,
            party: true,
            embedded: true,
            expanded: _full,
            onExpand: () => RoomPage.theater.value = !RoomPage.theater.value,
            anime: p.anime,
            onMinimize: playersCanMinimize ? _minimize : null,
          );
        }
      }
    }
    if (_full && video != null) return Material(color: Colors.black, child: video);
    if (_full && s != null && s.isMusic) {
      return Material(
        color: Colors.black,
        child: PartyMusicRoom(full: true, onExpand: () => RoomPage.theater.value = false),
      );
    }

    // the call's controls: built here, so they can stay put while the people above them scroll
    final bar = _VoiceBar(onJoin: _joinVoice, onLeave: _leave, silenced: room.members.any((m) => m.isMe && m.silenced));
    Widget stageFor({bool typing = false, bool compact = false, double? videoHeight}) => _Stage(
      room: room,
      watch: s,
      video: video,
      typing: typing,
      compact: compact,
      showBar: false,
      videoHeight: videoHeight,
      onKick: _kick,
      onOwner: (m) => _manage({'owner': m.id}, done: tr('{name} owns the room now', {'name': m.name})),
      onSilence: (m, on) => _manage({on ? 'mute' : 'unmute': m.id}, done: on ? tr('{name} is muted for everyone', {'name': m.name}) : tr('{name} can talk again', {'name': m.name})),
      onControl: (m, on) =>
          _manage({on ? 'allow' : 'disallow': m.id}, done: on ? tr('{name} can play and pause for everyone now', {'name': m.name}) : tr('{name} can no longer play or pause', {'name': m.name})),
      onJoinVoice: _joinVoice,
      onLeave: _leave,
    );
    // with an on-screen keyboard the box waits for a tap: opening a room shouldn't cover half of it
    final chat = _Chat(
      lines: _lines,
      scroll: _scroll,
      input: _input,
      focus: _focus,
      sending: _sending,
      onSend: _send,
      autofocus: !phone && !hasSoftKeyboard,
      replying: _replying,
      onReply: (q) {
        setState(() => _replying = q);
        focusAfterMenu(_focus);
      },
      onCancelReply: () => setState(() => _replying = null),
    );
    return Material(
      color: Ambient.base(context),
      // The page is laid out for the room it really has: the window's, less the keyboard.
      child: LayoutBuilder(
        builder: (context, page) {
          // the keyboard is up (read from the window itself: the shell has already taken its
          // height out of this page, which is what makes this builder run again)
          final typing = View.of(context).viewInsets.bottom > 0;
          // Side by side when there's width for both. A phone on its side counts: it has the
          // width, and no height to stack them.
          final beside = !phone || (page.maxWidth >= 520 && page.maxHeight < 480);
          // hardly any height left (a phone on its side with the keyboard up): the chat alone
          final cramped = page.maxHeight < 250;
          if (cramped) return SafeArea(bottom: false, child: chat);
          return Column(
            children: [
              _Header(room: room, side: side, onEdit: () => _edit(room), onManage: _manage),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, c) {
                    if (beside) {
                      final chatWidth = (c.maxWidth * .38).clamp(250.0, 380.0);
                      // not much height (a phone on its side, a small window): the people as a strip
                      final short = c.maxHeight < 520;
                      final right = phone || short ? 12.0 : 24.0;
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: Column(
                              children: [
                                Expanded(
                                  child: SingleChildScrollView(
                                    padding: EdgeInsetsDirectional.fromSTEB(side, short ? 12 : 22, right, 12),
                                    child: stageFor(compact: short),
                                  ),
                                ),
                                Padding(padding: EdgeInsetsDirectional.fromSTEB(side, 0, right, short ? 10 : 18), child: bar),
                              ],
                            ),
                          ),
                          Container(
                            width: chatWidth,
                            decoration: Look.box(
                              color: Look.fill,
                            ),
                            child: chat,
                          ),
                        ],
                      );
                    }
                    // Stacked (a phone held upright). The chat always keeps room for its box and
                    // a few messages; the stage above takes the rest and scrolls if it's taller.
                    // While typing the stage shrinks to the call's controls (and the video).
                    final video = s != null && !s.isMusic;
                    // typing with something on: the video and the chat; otherwise the controls stay
                    final showBar = !(typing && video);
                    final showStage = !typing || video;
                    final barRoom = !showBar ? 0.0 : (Voice.state.value == VoiceState.on && Voice.pushToTalk.value ? 124.0 : 74.0);
                    final stageMax = math.max(0.0, c.maxHeight - barRoom - (typing ? 140 : 170));
                    return Column(
                      children: [
                        if (showStage)
                          ConstrainedBox(
                            constraints: BoxConstraints(maxHeight: stageMax),
                            child: SingleChildScrollView(
                              padding: EdgeInsets.fromLTRB(side, typing ? 8 : 12, side, showBar ? 10 : 8),
                              child: stageFor(typing: typing, videoHeight: typing ? math.max(120.0, stageMax - 16) : null),
                            ),
                          ),
                        if (showBar) Padding(padding: EdgeInsets.fromLTRB(side, showStage ? 0 : 8, side, 8), child: bar),
                        Divider(height: 1, color: VyseColors.stroke),
                        Expanded(child: chat),
                      ],
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.room, required this.side, required this.onEdit, required this.onManage});
  final PartyRoom room;
  final double side;
  final VoidCallback onEdit;
  final Future<void> Function(Map<String, dynamic> body, {String? done}) onManage;

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsetsDirectional.fromSTEB(side - 8, Layout.windowChrome(context) + 10, pageRight(context), 12),
    decoration: Look.box(
      color: Look.fill,
    ),
    // One row at every width: Back, the room's name and topic (which give way first), then the
    // invite code and the owner's settings.
    child: LayoutBuilder(
      builder: (context, c) {
        final narrow = c.maxWidth < 520;
        return Row(
          children: [
            if (Navigator.of(context).canPop())
              IconButton(
                tooltip: tr('Back'),
                onPressed: () => Navigator.of(context).maybePop(),
                icon: Icon(Icons.arrow_back_rounded, color: VyseColors.textDim),
              ),
            const SizedBox(width: 4),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: ownText(
                          room.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: narrow ? 17 : 20, fontWeight: FontWeight.w900),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(room.private ? Icons.lock_rounded : Icons.public_rounded, size: 16, color: VyseColors.textDim),
                      const SizedBox(width: 8),
                      ownText(
                        '${room.size}/${room.limit}',
                        style: TextStyle(fontSize: 13, color: VyseColors.textDim, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  if (room.topic.isNotEmpty)
                    ownText(
                      room.topic,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: VyseColors.textDim),
                    ),
                ],
              ),
            ),
            if (room.private && room.code.isNotEmpty) ...[
              const SizedBox(width: 8),
              Pressable(
                tooltip: tr('Copy invite code'),
                onTap: () async {
                  await Clipboard.setData(ClipboardData(text: room.code));
                  if (context.mounted) _toast(context, tr('Invite code copied'), icon: Icons.check_circle_rounded);
                },
                builder: (context, hovered, _) => AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  padding: EdgeInsets.symmetric(horizontal: narrow ? 10 : 12, vertical: 8),
                  decoration: Look.box(
                    color: VyseColors.ink.withValues(alpha: hovered ? .12 : .07),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.vpn_key_outlined, size: 15, color: VyseColors.textDim),
                      SizedBox(width: narrow ? 6 : 8),
                      ownText(room.code, style: TextStyle(fontSize: narrow ? 13 : 14, fontWeight: FontWeight.w800, letterSpacing: tracking(narrow ? 1.2 : 2.5))),
                      if (!narrow) ...[const SizedBox(width: 8), Icon(Icons.copy_rounded, size: 14, color: VyseColors.textFaint)],
                    ],
                  ),
                ),
              ),
            ],
            if (room.iOwn)
              VyseMenuButton<String>(
                tooltip: tr('Room settings'),
                color: VyseColors.surfaceHi,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                icon: Icon(Icons.tune_rounded, color: VyseColors.textDim),
                onSelected: (v) {
                  switch (v) {
                    case 'edit':
                      onEdit();
                    case 'public':
                      onManage({'visibility': 'public'}, done: tr('The room is public now'));
                    case 'private':
                      onManage({'visibility': 'private'}, done: tr('The room is private; share the invite code'));
                    case 'code':
                      onManage({'newCode': true}, done: tr('New invite code made; the old one stopped working'));
                    case 'size':
                      showRoomSizeDialog(context, room).then((n) {
                        if (n != null && n != room.limit) onManage({'limit': n}, done: trn(n, 'Up to {n} people now', 'Up to {n} people now'));
                      });
                    case 'controls-owner':
                      onManage({'controls': 'owner'}, done: tr('Only you and the people you pick control the watch party now'));
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'edit', child: Text(tr('Edit name and topic'))),
                  PopupMenuItem(value: 'size', child: Text(tr('Room size (up to {limit})', {'limit': room.limit}))),
                  room.private
                      ? PopupMenuItem(value: 'public', child: Text(tr('Make public')))
                      : PopupMenuItem(value: 'private', child: Text(tr('Make private'))),
                  if (room.private) PopupMenuItem(value: 'code', child: Text(tr('New invite code'))),
                  // rooms from before per-person control: anyone could play/pause
                  if (room.everyoneControls) PopupMenuItem(value: 'controls-owner', child: Text(tr("Stop letting everyone play/pause"))),
                ],
              ),
          ],
        );
      },
    ),
  );
}

/// Who's here, Discord-style: the watch party's video as the big tile (like a screen share) when
/// something's on, one tile per person (lit up while they talk), the voice controls, and the
/// owner's tools.
class _Stage extends StatelessWidget {
  const _Stage({
    required this.room,
    required this.watch,
    required this.video,
    required this.onKick,
    required this.onOwner,
    required this.onSilence,
    required this.onControl,
    required this.onJoinVoice,
    required this.onLeave,
    this.typing = false,
    this.compact = false,
    this.showBar = true,
    this.videoHeight,
  });
  final PartyRoom room;
  final WatchState? watch;
  final Widget? video;

  /// A phone with its keyboard up: only the call's controls (and the video) stay, so the chat
  /// has the room.
  final bool typing;

  /// The people as a strip, as on a phone, wherever height is short (a phone on its side).
  final bool compact;

  /// Whether the call's controls are part of it (the room page keeps them outside, pinned).
  final bool showBar;

  /// The most the video may take then.
  final double? videoHeight;
  final ValueChanged<RoomMember> onKick;
  final ValueChanged<RoomMember> onOwner;
  final void Function(RoomMember m, bool on) onSilence;
  final void Function(RoomMember m, bool on) onControl;
  final VoidCallback onJoinVoice;
  final Future<void> Function() onLeave;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([Voice.state, Voice.speaking, Voice.inCall]),
    builder: (context, _) {
      final phone = compact || Layout.isPhone(context);
      final live = Voice.state.value == VoiceState.on;
      final watching = watch != null;
      final tiles = [
        for (final m in room.members)
          _Tile(
            member: m,
            speaking: Voice.speaking.value.contains(m.id),
            inVoice: live ? Voice.inCall.value.containsKey(m.id) : null,
            micOn: Voice.inCall.value[m.id] ?? false,
            ownerTools: room.iOwn && !m.isMe,
            small: watching,
            compact: phone,
            onKick: () => onKick(m),
            onOwner: () => onOwner(m),
            onSilence: (on) => onSilence(m, on),
            onControl: (on) => onControl(m, on),
          ),
        if (!watching)
          for (var i = room.size; i < room.limit; i++) const _EmptySeat(),
      ];
      final bar = _VoiceBar(onJoin: onJoinVoice, onLeave: onLeave, silenced: room.members.any((m) => m.isMe && m.silenced));
      final Widget screen = watching
          ? (watch!.isMusic
                ? PartyMusicRoom(onExpand: () => RoomPage.theater.value = true)
                : _WatchTile(state: watch!, video: video, host: WatchParty.canControl, maxVideoHeight: videoHeight, bare: typing))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PartyNote(
                  icon: Icons.movie_outlined,
                  text: room.iOwn
                      ? tr('Watch or listen together: play any film, show or song and it plays right here for everyone, in sync.')
                      : tr("When the room's owner plays something, it shows up right here."),
                ),
              ],
            );
      if (phone && typing) {
        // the video if there is one, otherwise the call's controls: the chat has the rest
        return watching && !watch!.isMusic ? screen : (showBar ? bar : const SizedBox.shrink());
      }
      if (phone) {
        return Column(
          children: [
            if (watching) ...[screen, const SizedBox(height: 10)],
            SizedBox(
              height: watching ? 84 : 112,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final t in tiles)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 10),
                      child: SizedBox(width: watching ? 76 : 96, child: t),
                    ),
                ],
              ),
            ),
            if (showBar) ...[const SizedBox(height: 10), bar],
            if (!watching) ...[const SizedBox(height: 10), screen],
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (watching) ...[screen, const SizedBox(height: 14)],
          LayoutBuilder(
            builder: (context, c) {
              if (watching) {
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [for (final t in tiles) SizedBox(width: 132, height: 112, child: t)],
                );
              }
              // bigger rooms: four across and a little shorter, so 10 seats still fit
              final big = room.limit > 6;
              final cols = c.maxWidth > 760 ? (big ? 4 : 3) : 2;
              final w = (c.maxWidth - (cols - 1) * 14) / cols;
              return Wrap(
                spacing: 14,
                runSpacing: 14,
                children: [for (final t in tiles) SizedBox(width: w, height: big ? 140 : 170, child: t)],
              );
            },
          ),
          if (showBar) ...[const SizedBox(height: 16), bar],
          if (!watching) ...[const SizedBox(height: 16), screen],
        ],
      );
    },
  );
}

/// The call: mic, deafen, devices, and Leave (which leaves the room: the room is its call).
class _VoiceBar extends StatelessWidget {
  const _VoiceBar({required this.onJoin, required this.onLeave, required this.silenced});
  final VoidCallback onJoin; // reconnect after the call dropped
  final Future<void> Function() onLeave;
  final bool silenced; // the owner muted you

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([Voice.state, Voice.micOn, Voice.noMic, Voice.deafened, Voice.pushToTalk, Voice.talking, Voice.pttKey]),
    builder: (context, _) {
      final state = Voice.state.value;
      final phone = Layout.isPhone(context);
      final on = state == VoiceState.on;
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: Look.box(
          color: Liquid.on ? Look.fill : partyCard,
          borderRadius: BorderRadius.circular(Liquid.on ? 28 : 22),
        ),
        // Laid out for the width the bar really has (a phone, a narrow window, the strip beside
        // the chat), not for the window's: the buttons always fit, and the words give way.
        child: LayoutBuilder(
          builder: (context, c) {
            final labels = c.maxWidth >= 560; // room to name the buttons
            final ptt = on && Voice.pushToTalk.value;
            // the hold-to-talk button gets a row of its own (and a bigger target) when the bar is narrow
            final pttBelow = ptt && c.maxWidth < 520;
            final controls = <Widget>[
              if (state == VoiceState.off)
                PartyChipButton(icon: Icons.refresh_rounded, label: tr('Reconnect'), primary: true, onTap: onJoin)
              else if (state == VoiceState.connecting)
                SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2, color: VyseColors.textDim))
              else ...[
                // (no microphone here; an Apple TV can borrow an iPhone's or iPad's)
                if (Voice.noMic.value && AppleTv.isTv)
                  PartyChipButton(icon: Icons.mic_external_on_rounded, label: labels ? tr("Use an iPhone's mic") : tr('Mic'), onTap: () async {
                    if (await AppleTv.pickMicrophone() && !await Voice.retryMic() && context.mounted) {
                      _toast(context, tr("The microphone didn't start. You can still listen."));
                    }
                  })
                else if (Voice.noMic.value)
                  const SizedBox.shrink()
                else if (ptt) ...[if (!pttBelow) const HoldToTalk()] else
                  _RoundToggle(
                    icon: Voice.micOn.value ? Icons.mic_rounded : Icons.mic_off_rounded,
                    tooltip: Voice.micOn.value ? tr('Mute') : tr('Unmute'),
                    label: labels ? (Voice.micOn.value ? tr('Mute') : tr('Unmute')) : null,
                    off: !Voice.micOn.value,
                    onTap: Voice.toggleMic,
                  ),
                if (!pttBelow) const SizedBox(width: 6),
                _RoundToggle(
                  icon: Voice.deafened.value ? Icons.headset_off_rounded : Icons.headset_rounded,
                  tooltip: Voice.deafened.value ? tr('Undeafen') : tr('Deafen'),
                  label: labels ? (Voice.deafened.value ? tr('Undeafen') : tr('Deafen')) : null,
                  off: Voice.deafened.value,
                  onTap: Voice.toggleDeafen,
                ),
                const SizedBox(width: 6),
                _RoundToggle(icon: Icons.settings_rounded, tooltip: tr('Voice settings (microphone, speakers, push to talk)'), onTap: () => _devices(context)),
              ],
              const SizedBox(width: 6),
              _RoundToggle(icon: Icons.call_end_rounded, tooltip: tr('Leave the room'), label: labels ? tr('Leave') : null, danger: true, onTap: onLeave),
            ];
            final status = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // one line each, cut short when the bar is narrow: never a letter per line
                ownText(
                  switch (state) {
                    VoiceState.on => labels ? tr('Voice connected') : tr('Connected'),
                    VoiceState.connecting => tr('Connecting…'),
                    VoiceState.off => tr('Not connected'),
                  },
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: on ? const Color(0xFF3DDC97) : VyseColors.text),
                ),
                ownText(
                  silenced
                      ? tr('The owner muted you')
                      : switch (state) {
                          VoiceState.on when Voice.deafened.value => tr('Deafened'),
                          VoiceState.on when Voice.noMic.value => tr('Listening: no microphone on this device'),
                          VoiceState.on when Voice.pushToTalk.value =>
                            Voice.talking.value ? tr('Talking') : (phone || hasSoftKeyboard ? tr('Hold the talk button') : tr('Hold {keyName} to talk', {'keyName': keyName(Voice.pttKey.value)})),
                          VoiceState.on => Voice.micOn.value ? tr('Mic on') : tr('Mic off'),
                          VoiceState.connecting => tr('Joining the call'),
                          VoiceState.off => labels ? tr("Reconnect to stay in the room (you're taken out after a minute)") : tr('Reconnect to stay in'),
                        },
                  maxLines: labels ? 2 : 1,
                  softWrap: labels,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: silenced ? const Color(0xFFFF8A8C) : VyseColors.textDim),
                ),
              ],
            );
            final row = Row(
              children: [
                // a very narrow bar keeps the words rather than the picture
                if (c.maxWidth >= 300) ...[
                  Icon(
                    on ? Icons.graphic_eq_rounded : Icons.headset_off_rounded,
                    color: on ? const Color(0xFF3DDC97) : VyseColors.textFaint,
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(child: status),
                const SizedBox(width: 6),
                ...controls,
              ],
            );
            if (!pttBelow) return row;
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                row,
                const SizedBox(height: 10),
                const SizedBox(width: double.infinity, child: HoldToTalk()),
              ],
            );
          },
        ),
      );
    },
  );

  Future<void> _devices(BuildContext context) async {
    final ins = await Voice.inputs();
    final outs = await Voice.outputs();
    if (!context.mounted) return;
    await showVyseDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => VyseAlertDialog(
          backgroundColor: VyseColors.surfaceHi,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
          title: Text(tr('Voice settings'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: Voice.pushToTalk.value,
                    activeThumbColor: VyseColors.accent,
                    title: Text(tr('Push to talk'), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                    subtitle: Text(
                      tr('Your mic only sends while you hold the key or the talk button. Best without headphones, so the movie stays out of your mic.'),
                      style: TextStyle(fontSize: 12, color: VyseColors.textDim),
                    ),
                    onChanged: (v) async {
                      await Voice.setPushToTalk(v);
                      if (ctx.mounted) setState(() {});
                    },
                  ),
                  if (Voice.pushToTalk.value && !Layout.isPhone(context))
                    Row(
                      children: [
                        Expanded(
                          child: Text(tr('Push-to-talk key'), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: Look.box(color: VyseColors.ink.withValues(alpha: .08), borderRadius: BorderRadius.circular(12)),
                          child: ownText(keyName(Voice.pttKey.value), style: const TextStyle(fontWeight: FontWeight.w800)),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: () async {
                            final k = await _askKey(ctx);
                            if (k != null) await Voice.setPushToTalk(true, key: k);
                            if (ctx.mounted) setState(() {});
                          },
                          child: Text(tr('Change')),
                        ),
                      ],
                    ),
                  Divider(color: VyseColors.stroke),
                  for (final (label, list, current, use) in [
                    (tr('Microphone'), ins, Voice.inputId, Voice.useInput),
                    (tr('Speakers / headphones'), outs, Voice.outputId, Voice.useOutput),
                  ]) ...[
                    ownText(
                      label,
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: VyseColors.textDim),
                    ),
                    const SizedBox(height: 6),
                    DropdownButton<String>(
                      isExpanded: true,
                      value: list.any((d) => d.deviceId == current) ? current : (list.isEmpty ? null : list.first.deviceId),
                      dropdownColor: VyseColors.surfaceHi,
                      items: [
                        for (final d in list)
                          DropdownMenuItem(
                            value: d.deviceId,
                            child: ownText(d.label.isEmpty ? tr('Default') : d.label, overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: (id) async {
                        final d = list.where((x) => x.deviceId == id).firstOrNull;
                        if (d != null) await use(d);
                        if (ctx.mounted) setState(() {});
                      },
                    ),
                    const SizedBox(height: 14),
                  ],
                  Divider(color: VyseColors.stroke),
                  for (final (label, hint, value, set) in [
                    (
                      tr('Noise suppression'),
                      tr('Less background noise. Off sounds more natural on a good mic.'),
                      Voice.noiseSuppression.value,
                      (bool v) => Voice.setProcessing(noise: v),
                    ),
                    (
                      tr('Echo cancellation'),
                      tr('Stops your speakers from coming back through your mic.'),
                      Voice.echoCancellation.value,
                      (bool v) => Voice.setProcessing(echo: v),
                    ),
                    (tr('Automatic volume'), tr('Evens out how loud you are.'), Voice.autoGain.value, (bool v) => Voice.setProcessing(gain: v)),
                  ])
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: value,
                      activeThumbColor: VyseColors.accent,
                      title: ownText(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                      subtitle: ownText(hint, style: TextStyle(fontSize: 12, color: VyseColors.textDim)),
                      onChanged: (v) async {
                        await set(v);
                        if (ctx.mounted) setState(() {});
                      },
                    ),
                ],
              ),
            ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Done')))],
        ),
      ),
    );
  }
}

class _RoundToggle extends StatelessWidget {
  const _RoundToggle({required this.icon, required this.tooltip, required this.onTap, this.off = false, this.danger = false, this.label});
  final IconData icon;
  final String tooltip;
  final Future<void> Function() onTap;
  final bool off; // shown red: muted / deafened
  final bool danger;
  final String? label; // written next to the icon, so similar icons can't be mixed up

  @override
  Widget build(BuildContext context) {
    final red = danger || off;
    final fg = red ? const Color(0xFFFF8A8C) : VyseColors.text;
    return Pressable(
      tooltip: label == null ? tooltip : null,
      onTap: () => unawaited(onTap()),
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        height: 40,
        width: label == null ? 40 : null,
        padding: label == null ? null : const EdgeInsets.symmetric(horizontal: 14),
        decoration: Look.box(
          borderRadius: BorderRadius.circular(26),
          color: red ? const Color(0xFFFF4D4F).withValues(alpha: hovered ? .3 : .18) : VyseColors.ink.withValues(alpha: hovered ? .14 : .08),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 20, color: fg),
            if (label != null) ...[
              const SizedBox(width: 7),
              ownText(
                label!,
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: fg),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.member,
    required this.speaking,
    required this.inVoice,
    required this.micOn,
    required this.ownerTools,
    required this.onKick,
    required this.onOwner,
    required this.onSilence,
    required this.onControl,
    this.small = false,
    this.compact = false,
  });
  final RoomMember member;
  final bool speaking;
  final bool? inVoice; // null while you aren't in the call yourself
  final bool micOn;
  final bool ownerTools;
  final bool small; // next to the watch party's video
  final bool compact; // in the strip of people (a phone, or any short window)
  final VoidCallback onKick;
  final VoidCallback onOwner;
  final ValueChanged<bool> onSilence;
  final ValueChanged<bool> onControl; // let them play/pause the watch party, or not

  void _menu(BuildContext context) => showMemberMenu(
    context,
    member,
    ownerTools: ownerTools,
    onKick: onKick,
    onOwner: onOwner,
    onSilence: onSilence,
    onControl: onControl,
  );

  @override
  Widget build(BuildContext context) {
    final m = member;
    final narrow = compact || Layout.isPhone(context);
    final phone = narrow || small;
    final size = small ? (narrow ? 40.0 : 52.0) : (phone ? 52.0 : 76.0);
    final away = inVoice == false; // in the room, not in the call (yet)
    return Pressable(
      // someone else: their volume and options (their profile is a tap away in there)
      onTap: () => m.isMe ? showPartyProfile(context, m.id) : _menu(context),
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        decoration: BoxDecoration(
          color: VyseColors.ink.withValues(alpha: hovered ? .07 : .04),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: speaking ? const Color(0xFF3DDC97).withValues(alpha: .7) : VyseColors.stroke, width: speaking ? 1.5 : 1),
        ),
        child: Stack(
          children: [
            Center(
              child: Opacity(
                opacity: away ? .45 : 1,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // green ring while they talk
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: speaking ? const Color(0xFF3DDC97) : Colors.transparent, width: 3),
                      ),
                      child: PartyAvatar(url: m.avatarUrl, name: m.name, size: size, presence: m.presence, ring: VyseColors.bg),
                    ),
                    SizedBox(height: phone ? 4 : 8),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (m.owner) ...[const Icon(Icons.workspace_premium_rounded, size: 15, color: VyseColors.star), const SizedBox(width: 4)],
                        if (m.controls && !m.owner)
                          Tooltip(
                            message: tr('Can play and pause for everyone'),
                            child: Padding(padding: EdgeInsetsDirectional.only(end: 4), child: Icon(Icons.smart_display_rounded, size: 14, color: VyseColors.accent)),
                          ),
                        Flexible(
                          child: ownText(
                            m.isMe ? tr('{name} (you)', {'name': m.name}) : m.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: phone ? 12 : 14, fontWeight: FontWeight.w800),
                          ),
                        ),
                        if (m.silenced || (inVoice == true && !micOn)) ...[
                          const SizedBox(width: 5),
                          Icon(Icons.mic_off_rounded, size: 14, color: m.silenced ? const Color(0xFFFF8A8C) : VyseColors.textFaint),
                        ],
                      ],
                    ),
                    if (away && !phone)
                      Padding(
                        padding: EdgeInsets.only(top: 2),
                        child: Text(tr('connecting…'), style: TextStyle(fontSize: 11, color: VyseColors.textFaint)),
                      ),
                  ],
                ),
              ),
            ),
            if (!m.isMe)
              PositionedDirectional(
                top: 6,
                end: 6,
                child: Pressable(
                  tooltip: tr('Volume and more'),
                  onTap: () => _menu(context),
                  builder: (context, hovered, _) => Container(
                    width: 30,
                    height: 30,
                    decoration: Look.box(shape: BoxShape.circle, color: VyseColors.ink.withValues(alpha: hovered ? .12 : .06)),
                    child: Icon(Icons.more_horiz_rounded, size: 18, color: hovered ? VyseColors.text : VyseColors.textDim),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _EmptySeat extends StatelessWidget {
  const _EmptySeat();

  @override
  Widget build(BuildContext context) => Container(
    decoration: Look.box(
      borderRadius: BorderRadius.circular(22),
      color: Look.fill,
    ),
    child: const Center(child: Icon(Icons.person_add_alt_outlined, size: 22, color: Color(0x22FFFFFF))),
  );
}

class _Chat extends StatelessWidget {
  const _Chat({
    required this.lines,
    required this.scroll,
    required this.input,
    required this.focus,
    required this.sending,
    required this.onSend,
    required this.autofocus,
    required this.replying,
    required this.onReply,
    required this.onCancelReply,
  });
  final List<ChatLine> lines; // oldest first
  final ScrollController scroll;
  final TextEditingController input;
  final FocusNode focus;
  final bool sending;
  final VoidCallback onSend;
  final bool autofocus;
  final ChatQuote? replying;
  final ValueChanged<ChatQuote> onReply;
  final VoidCallback onCancelReply;

  Future<void> _messageMenu(BuildContext context, ChatLine m, Offset at) async {
    final v = await showChatMenu(context, at, [
      ('reply', tr('Reply'), false),
      ('copy', tr('Copy text'), false),
      if (!m.mine) ('report', tr('Report'), true),
    ]);
    if (v == 'reply') {
      onReply(m.asQuote);
    } else if (v == 'copy') {
      await Clipboard.setData(ClipboardData(text: m.body));
    } else if (v == 'report' && context.mounted) {
      await showReportDialog(context, userId: m.user, name: m.name, kind: 'room_message', ref: m.id);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Expanded(
        child: PartyChatList(lines: lines, scroll: scroll, intro: tr('Room chat. It disappears when the room closes.'), onMenu: _messageMenu),
      ),
      PartyChatInput(
        input: input,
        focus: focus,
        sending: sending,
        onSend: onSend,
        autofocus: autofocus,
        hint: tr('Message the room'),
        replying: replying,
        onCancelReply: onCancelReply,
      ),
    ],
  );
}

/// The room's watch party: what's on and where the host is, with Join; for the host, Stop.
/// The watch party playing right here, like a screen share: the video, what's on, full screen,
/// and Stop for the host.
class _WatchTile extends StatelessWidget {
  const _WatchTile({required this.state, required this.video, required this.host, this.maxVideoHeight, this.bare = false});
  final WatchState state;
  final Widget? video; // null while the room is open in another tab, which plays it
  final bool host;
  final double? maxVideoHeight; // a phone with its keyboard up: the video makes room for the chat
  final bool bare; // just the video, without the line under it

  @override
  Widget build(BuildContext context) {
    final s = state;
    final screenH = MediaQuery.sizeOf(context).height;
    return LayoutBuilder(
      builder: (context, c) {
        // as big as fits without pushing the people and the call off the screen
        var w = math.min(c.maxWidth, screenH * .58 * 16 / 9);
        if (maxVideoHeight != null) w = math.min(w, maxVideoHeight! * 16 / 9);
        final h = w * 9 / 16;
        final v = video;
        return Column(
          crossAxisAlignment: bare ? CrossAxisAlignment.center : CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: SizedBox(
                width: w,
                height: h,
                child: v == null
                    ? ColoredBox(
                        color: Colors.black,
                        child: Center(
                          child: Text(tr('Playing in your other tab'), style: TextStyle(color: VyseColors.textDim)),
                        ),
                      )
                    // the player lays itself out for the tile's size, not the window's
                    : MediaQuery(
                        data: MediaQuery.of(context).copyWith(
                          size: Size(w, h),
                          padding: EdgeInsets.zero,
                          viewPadding: EdgeInsets.zero,
                          viewInsets: EdgeInsets.zero,
                        ),
                        child: v,
                      ),
              ),
            ),
            if (!bare) const SizedBox(height: 8),
            if (!bare)
            SizedBox(
              width: w,
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(color: const Color(0xFFE5484D), borderRadius: BorderRadius.circular(5)),
                    child: Text(tr('LIVE'), style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, letterSpacing: tracking(.6))),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: ownText(
                      [s.media.shown, if (s.season != null && s.episode != null) episodeLabel(s.season, s.episode ?? 0)].join('  ·  '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                    ),
                  ),
                  IconButton(
                    tooltip: tr('Full screen (F)'),
                    onPressed: v == null ? null : () => RoomPage.theater.value = true,
                    icon: Icon(Icons.fullscreen_rounded, color: VyseColors.textDim),
                  ),
                  if (host) ...[
                    const SizedBox(width: 4),
                    PartyChipButton(icon: Icons.stop_rounded, label: tr('Stop'), danger: true, onTap: WatchParty.stop),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// A key's name for people: "`", "V", "Caps Lock", "Mouse 4"…
String keyName(LogicalKeyboardKey k) => k.keyLabel.trim().isNotEmpty ? k.keyLabel : (k.debugName ?? tr('Key'));

/// Waits for the next key press and returns it (Esc cancels; so do a remote's Back and a
/// controller's B, which could never be the key you hold: they leave the page).
Future<LogicalKeyboardKey?> _askKey(BuildContext context) => showVyseDialog<LogicalKeyboardKey>(
  context: context,
  builder: (ctx) => VyseAlertDialog(
    backgroundColor: VyseColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    title: Text(tr('Press a key'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
    content: Focus(
      autofocus: true,
      onKeyEvent: (_, e) {
        if (e is KeyDownEvent) Navigator.pop(ctx, e.logicalKey.isBackKey ? null : e.logicalKey);
        return KeyEventResult.handled;
      },
      child: Text(tr('The key you hold to talk. Esc cancels.'), style: TextStyle(color: VyseColors.textDim)),
    ),
  ),
);
