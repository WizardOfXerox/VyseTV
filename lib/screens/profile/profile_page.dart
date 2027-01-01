import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart' show Clipboard, ClipboardData, FilteringTextInputFormatter, LengthLimitingTextInputFormatter, MethodChannel, TextInputFormatter;
import 'package:shared_preferences/shared_preferences.dart' show SharedPreferences;
import 'package:url_launcher/url_launcher.dart';

import '../../data/account/account_sync.dart';
import '../../data/translation/ai_quota_guard.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/subtitles/whisper_sync.dart' show WhisperModel, WhisperModels, whisperOffered;
import '../../data/sources/addons.dart';
import '../../data/sources/hybrid_sources.dart';
import '../../data/sources/cloudstream/cs_host.dart' show CsHost;
import '../../data/sources/cloudstream/cs_lend.dart';
import '../../data/sources/cloudstream/cs_setup.dart';
import '../../data/sources/plugins/js_plugins.dart' show PluginEntry, PluginLog, PluginRepoInfo, PluginRepos;
import '../../data/sources/plugins/plugin_catalogs.dart' show PluginCatalogs;
import 'plugin_index_page.dart';
import '../../core/nav.dart' show ShellRoute;
import '../../data/catalog/meta_addons.dart' show MetaAddons;
import '../../data/catalog/tmdb_key.dart' show TmdbKey;
import '../../data/discord/discord_presence.dart' show DiscordPresence;
import '../../data/discord/discord_status.dart' show DiscordStatus;
import '../../data/net.dart' show EncryptedDns;
import '../home/addon_home.dart' show AddonHome;
import '../home/home_look.dart';
import '../../data/catalog/unreleased.dart';
import '../../data/sources/film_sources/febbox.dart' show FebBoxUser;
import '../../data/sources/film_sources/febbox_account.dart';
import '../../data/sources/film_sources/film_sources.dart';
import '../../data/sources/film_sources/source_settings.dart';
import '../../data/sources/torrents.dart';
import '../../data/subtitles/subtitles.dart' as subs show languageName;
import '../../data/playback/intro_db.dart' show SegmentKind;
import '../../data/account/account.dart';
import '../../core/platform/device_performance.dart' show DevicePerformance;
import '../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../core/platform/tizen_tv.dart';
import '../../data/phone_edit/phone_session.dart';
import '../../data/playback/playback_report.dart';
import '../../data/playback/player_buffer.dart';
import '../../data/playback/player_engine.dart';
import '../../data/playback/understood.dart';
import '../../data/playback/watch_next.dart';
import '../../data/playback/watch_progress.dart' show WatchProgress;
import '../../data/catalog/tmdb.dart' show MyList, Tmdb;
import '../player/player_info.dart' show showReportCard;
import '../../data/party/party.dart';
import '../../data/party/friends.dart';
import '../party/friends_view.dart';
import '../party/party_widgets.dart';
import 'account_sheet.dart';
import 'phone_edit_dialog.dart';
import 'recent_playbacks.dart';
import '../../data/usenet/usenet.dart' show Usenet;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;

import '../../core/accent.dart';
import '../../core/compat.dart' show reorderTo;
import '../../core/format.dart';
import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/nav_sections.dart';
import '../telegram/telegram_settings.dart';
import '../../core/platform/smooth_motion.dart';
import '../../data/downloads/download_folder.dart';
import '../../data/downloads/downloads.dart' show Downloads;
import '../../core/theme.dart';
import '../../core/lean.dart';
import '../../core/tv_theme.dart';
import '../../data/app_settings.dart';
import '../../data/updates/updater.dart';
import '../../data/usage/usage_count.dart';
import '../../widgets/dialogs/update_dialog.dart';
import '../../data/sources/debrid/debrid.dart';
import '../../data/subtitles/subtitle_style.dart';
import '../../data/trackers/tracker.dart';
import '../../data/trackers/tracker_hub.dart';
import '../../widgets/trackers/import_dialog.dart';
import '../../widgets/trackers/tracker_signin.dart';
import '../../widgets/liquid_lens.dart' show LiquidLens;
import '../../widgets/service_logos.dart';
import '../../data/manga/manga_library.dart';
import '../../data/novel/novel_library.dart' show NovelFontFamily, NovelHistory, NovelReaderSettings, NovelReaderTheme;
import '../../dpad/dpad_seek.dart' show DpadSlider;
import '../../dpad/dpad_traversal.dart';
import '../../dpad/gamepad.dart' show Gamepad;
import '../../dpad/dpad_root.dart' show DpadBackScope, backBindings;
import '../../dpad/input_mode_tracker.dart' show InputMode, InputModeTracker;
import '../../widgets/common.dart';
import '../../widgets/trailer_frame.dart';
import '../../widgets/voice_search.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import '../../widgets/m3.dart';
import '../../widgets/tv.dart';
import 'avatar_picker.dart';
import '../../data/profiles/profiles.dart';
import '../profiles/profiles_page.dart' show openProfiles;
import '../../data/usenet/newznab.dart' show Newznab;
import '../../data/usenet/nntp.dart' show NntpResult, NntpTarget, nntpResultText, testProvider;
import '../../data/usenet/usenet_engine.dart' show UsenetEngine;
import '../../data/usenet/usenet_play.dart' show UsenetPlay;
import '../../data/usenet/usenet_profile_json.dart';
import '../../data/usenet/usenet_sources.dart';
import '../shell/ambient_screensaver.dart';
import 'backup_settings.dart';
import 'lan_sync_settings.dart';
import 'usenet_stats_view.dart' show UsenetDiagnosticsCard, UsenetStatisticsSection;
import 'usenet_tuner_dialog.dart' show showConnectionTuner;
import '../../models/translation/translation_models.dart';
import '../../data/translation/local_llama_ffi.dart';
import '../../data/translation/local_model_manager.dart';
import '../../data/translation/translation_settings.dart';
import '../../data/translation/translation_service.dart';
import '../../widgets/ambient.dart';
import '../../core/look.dart';
import '../../widgets/liquid.dart';
import '../../core/liquid.dart';

part 'ambient_settings.dart';
part 'liquid_glass_settings.dart';
part 'usenet_settings.dart';
part 'ai_translation_settings.dart';
part 'cloudstream_settings.dart';

Color get _card => Look.fill;
const _danger = Color(0xFFF26B6B);

/// Settings' tabs: seven (2026-12-11, the user: Settings "feel overwhelming, its cluttered"; it
/// had fifteen). Each opens to a short list of parts (_Parts); every setting is still there.
enum _Tab {
  account('Account', 'Signing in, your profiles and sync, and how Party sees you.', Icons.person_outline_rounded),
  appearance('Appearance', 'How VyseTV looks: the style, Home, title pages, the player and the navbar.', Icons.palette_outlined),
  playback('Playback', 'How videos play, and their subtitles. Saved on this device.', Icons.play_circle_outline_rounded),
  sources('Sources', 'Where films and shows come from: the built-in sources, your addons and your own services.', Icons.dns_outlined),
  reading('Reading', 'Novels and manga: the reader, and translating them with AI.', Icons.menu_book_outlined),
  devices('Devices & backup', 'Your other devices on this network, and backups of your settings and libraries.', Icons.devices_rounded),
  about('About', 'VyseTV, its version and where to find us, and resets.', Icons.info_outline_rounded);

  const _Tab(this._label, this._blurb, this.icon);
  final String _label;
  String get label => tr(_label);
  final String _blurb;
  String get blurb => tr(_blurb);
  final IconData icon;
}

/// Profile & settings, opened from the avatar at the bottom of the rail.
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key, this.partyProfile = false, this.addons = false, this.translation = false, this.backup = false});
  static const route = 'profile';

  /// Open on Account > Party profile.
  final bool partyProfile;

  /// Open on Sources > Addons.
  final bool addons;

  /// Open on Reading > AI translation.
  final bool translation;

  /// Open on Devices & backup > Backup & Restore.
  final bool backup;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  static _Tab _last = _Tab.account;
  late _Tab _tab = _asked?.tab ?? _last;

  /// A part to open, asked for from outside (a page's link here, another part's button): its tab,
  /// its title, and a number that changes with each ask (the same part may be asked for again).
  /// No part: the tab's list of parts (its tab picked).
  late ({_Tab tab, String? part, int n})? _asked = widget.backup
      ? (tab: _Tab.devices, part: 'Backup & Restore', n: 0)
      : widget.translation
          ? (tab: _Tab.reading, part: 'AI translation', n: 0)
          : widget.partyProfile
              ? (tab: _Tab.account, part: 'Party profile', n: 0)
              : widget.addons
                  ? (tab: _Tab.sources, part: 'Addons', n: 0)
                  : null;
  final _scroll = ScrollController();
  final _searchCtrl = TextEditingController();
  String _searchQuery = '';

  static const _searchIndex = <_SettingSearchItem>[
    // Account
    _SettingSearchItem(_Tab.account, 'Profile and sign-in', 'Profiles & account switcher', 'Create unlimited profiles, Netflix-style startup prompt, sign in, or switch accounts', 'profile account switch netflix pin password logout security'),
    _SettingSearchItem(_Tab.account, 'Profile and sign-in', 'Account PIN', 'Require a 4-digit PIN on new or previously signed-in devices', 'pin lock security code password'),
    _SettingSearchItem(_Tab.account, 'Profile and sign-in', 'Password & logout other devices', 'Change password and optionally sign out other devices', 'password change logout sign out security session'),
    _SettingSearchItem(_Tab.account, 'Profile and sign-in', 'Discord Rich Presence', 'Show what you are watching on Discord', 'discord status activity presence'),
    _SettingSearchItem(_Tab.account, 'Party profile', 'Party profile', 'How everyone in Party sees you, bio, banner, status', 'party bio banner avatar status friends'),
    // Appearance
    _SettingSearchItem(_Tab.appearance, 'Look', 'Theme, style & accent', 'Dark/light mode, style, interface scale, background and accent color', 'theme dark light color accent scale size style ui'),
    _SettingSearchItem(_Tab.appearance, 'Language', 'Language', 'Menu, button and settings language', 'language locale translation english'),
    _SettingSearchItem(_Tab.appearance, 'Liquid Glass', 'Liquid Glass', 'Blur, bending, light, color, movement and quality', 'liquid glass blur frost transparency'),
    _SettingSearchItem(_Tab.appearance, 'Ambient light', 'Ambient light & screensaver', 'Dynamic lighting behind pages and fullscreen backdrop slideshow screensaver', 'ambient light glow flicker black screen screensaver slideshow'),
    _SettingSearchItem(_Tab.playback, 'Player', 'Night mode (dialogue boost)', 'Boost quiet dialogue and soften loud explosions in mpv', 'night mode dialogue boost audio compressor loud quiet'),
    _SettingSearchItem(_Tab.playback, 'Player', 'Stats for nerds (HUD)', 'Live video codec, resolution, FPS, dropped frames and audio overlay', 'stats debug hud codec bitrate fps dropped frames'),
    _SettingSearchItem(_Tab.playback, 'Player', 'Pause overlay & Chapters', 'Show title info after pausing 4s, chapter drawer, and OLED letterbox mask', 'pause overlay chapters letterbox oled mask black bars'),
    _SettingSearchItem(_Tab.appearance, 'Home', 'Home layout & adult catalogs', 'Cards, rows, hero banner, 18+ adult visibility, unreleased titles', 'home cards hero rows adult 18+ nsfw hentai unreleased'),
    _SettingSearchItem(_Tab.appearance, 'Title pages', 'Title pages', 'What film and show details pages show', 'title details overview cast trailer'),
    _SettingSearchItem(_Tab.appearance, 'Player', 'Player overlay appearance', 'What shows over the video player', 'player look stage hud overlay'),
    _SettingSearchItem(_Tab.appearance, 'Navigation', 'Navigation bar & tab order', 'Reorder or hide tabs in the sidebar or bottom bar', 'nav navbar tabs sidebar bottom order hide'),
    // Playback
    _SettingSearchItem(_Tab.playback, 'Player', 'Open videos in separate window', 'Launch movies and episodes in a separate VyseTV Player window / app task so you can browse freely', 'popup separate window task app split player pip'),
    _SettingSearchItem(_Tab.playback, 'Player', 'Video engine (mpv / Media3)', 'Choose between mpv and Android TV Media3 player engine', 'engine mpv media3 exoplayer hardware decode'),
    _SettingSearchItem(_Tab.playback, 'Player', 'Streaming mode', 'Play instantly from built-in servers or always pick from addons', 'streaming mode autoplay sources'),
    _SettingSearchItem(_Tab.playback, 'Player', 'Picture-in-picture & Watch Next', 'Auto PiP when leaving the app and Android TV Watch Next integration', 'pip picture in picture watch next android tv continue'),
    _SettingSearchItem(_Tab.playback, 'Player', 'External player & brightness', 'Open in external video player or adjust brightness', 'external vlc mpv brightness'),
    _SettingSearchItem(_Tab.playback, 'Quality and sound', 'Quality, audio & Sub/Dub', 'Preferred resolution, audio language, dub servers, and default volume', 'quality 4k 1080p audio sound language dub sub volume boost'),
    _SettingSearchItem(_Tab.playback, 'Subtitles', 'Subtitles & appearance', 'Subtitle language, font size, color, background, and auto-sync', 'subtitle captions font size style sync whisper delay srt vtt'),
    _SettingSearchItem(_Tab.playback, 'Episodes', 'Next episode & skipping', 'Auto-next countdown, seek step seconds, and skip buttons', 'episode next countdown skip intro seek'),
    _SettingSearchItem(_Tab.playback, 'Autoplay order', 'Autoplay source priority', 'Order qualities, HDR, codecs, and languages for Next episode', 'autoplay priority order hdr codec'),
    _SettingSearchItem(_Tab.playback, 'Controllers', 'Game controllers', 'Xbox, PlayStation and gamepad bindings', 'controller gamepad xbox playstation'),
    _SettingSearchItem(_Tab.playback, 'Torrents', 'Torrents & P2P engine', 'TorrServer settings, cache size, and speed limits', 'torrent p2p torrserver magnet seed'),
    _SettingSearchItem(_Tab.playback, 'Live TV', 'Live TV clock', '12-hour or 24-hour clock format for Live TV guide', 'live tv iptv clock epg'),
    _SettingSearchItem(_Tab.playback, 'Network', 'Encrypted DNS', 'DNS-over-HTTPS resolver for blocked sites', 'dns doh network blocked vpn'),
    _SettingSearchItem(_Tab.playback, 'Downloads', 'Downloads folder & limits', 'Choose download location, Wi-Fi only, and ask when downloaded', 'download folder path wifi speed ask offline'),
    // Sources
    _SettingSearchItem(_Tab.sources, 'Built-in sources', 'Built-in sources', 'Enable, disable, and reorder film and TV streaming servers', 'sources servers built-in order'),
    _SettingSearchItem(_Tab.sources, 'Addons', 'Addons & extensions', 'Install Stremio addons and VyseTV JS extension repositories', 'addons extensions repo plugins scrapers manifest stremio 18+ nsfw'),
    _SettingSearchItem(_Tab.sources, 'Debrid', 'Debrid services', 'Real-Debrid, AllDebrid, TorBox, Premiumize configuration', 'debrid real-debrid alldebrid torbox premiumize'),
    _SettingSearchItem(_Tab.sources, 'Usenet', 'Usenet & Newznab', 'Usenet providers, NZB indexers, fallback and cache tuning', 'usenet nzb newznab indexer'),
    _SettingSearchItem(_Tab.sources, 'Telegram', 'Telegram videos', 'Connect Telegram chats and channels as video sources', 'telegram channel chat'),
    // Reading
    _SettingSearchItem(_Tab.reading, 'WebNovel reader', 'WebNovel & manga reader', 'Theme, font, tap navigation and auto-scroll defaults', 'novel manga reader font theme scroll'),
    _SettingSearchItem(_Tab.reading, 'AI translation', 'AI translation', 'Gemini, OpenAI, OpenRouter, DeepSeek, Mistral, Ollama for novels & manga', 'ai translate gemini openai deepseek ollama novel manga'),
    // Devices & backup
    _SettingSearchItem(_Tab.devices, 'LAN Sync', 'LAN Bubble Sync & pairing', 'Sync accounts, profiles, history, lists and settings over Wi-Fi', 'lan bubble sync pair device handoff watch party wifi'),
    _SettingSearchItem(_Tab.devices, 'Backup & Restore', 'Backup & Restore', 'Export or import settings, libraries, and addons', 'backup restore export import file'),
    // About
    _SettingSearchItem(_Tab.about, 'About VyseTV', 'About & updates', 'App version, update checks, and links', 'about version update changelog'),
    _SettingSearchItem(_Tab.about, 'Danger zone', 'Reset & Danger zone', 'Reset settings or clear app data', 'reset clear delete danger wipe'),
  ];

  List<_SettingSearchItem> _filteredSettings() {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final tokens = q.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    return _searchIndex.where((item) {
      final hay = '${item.title} ${item.blurb} ${item.tab.label} ${item.part} ${item.keywords}'.toLowerCase();
      return tokens.every(hay.contains);
    }).toList();
  }

  Widget _searchBar() => Container(
    margin: const EdgeInsets.only(top: 18),
    decoration: BoxDecoration(
      color: VyseColors.ink.withValues(alpha: .07),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: Colors.white.withValues(alpha: .08)),
    ),
    child: TextField(
      controller: _searchCtrl,
      onChanged: (v) => setState(() => _searchQuery = v),
      decoration: InputDecoration(
        hintText: tr('Search settings (e.g. player pane, subtitles, LAN sync, PIN)…'),
        hintStyle: TextStyle(fontSize: 13.5, color: VyseColors.textDim),
        prefixIcon: Icon(Icons.search_rounded, size: 19, color: VyseColors.textDim),
        suffixIcon: _searchQuery.isEmpty
            ? null
            : IconButton(
                tooltip: tr('Clear search'),
                icon: Icon(Icons.close_rounded, size: 18, color: VyseColors.textDim),
                onPressed: () {
                  _searchCtrl.clear();
                  setState(() => _searchQuery = '');
                },
              ),
        border: InputBorder.none,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      ),
    ),
  );

  Widget _searchResults(List<_SettingSearchItem> hits) {
    if (hits.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: VyseColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withValues(alpha: .06)),
        ),
        child: Text(
          tr('No matching settings for "{q}"', {'q': _searchQuery.trim()}),
          style: TextStyle(fontSize: 13.5, color: VyseColors.textDim),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final h in hits)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () {
                _searchCtrl.clear();
                setState(() => _searchQuery = '');
                _openPart(h.tab, h.part);
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: VyseColors.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white.withValues(alpha: .08)),
                ),
                child: Row(
                  children: [
                    Icon(h.tab.icon, size: 19, color: VyseColors.accent),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ownText(tr(h.title), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 2),
                          ownText(tr(h.blurb), style: TextStyle(fontSize: 12.5, color: VyseColors.textDim)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: VyseColors.ink.withValues(alpha: .08),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text('${h.tab.label} · ${tr(h.part)}', style: TextStyle(fontSize: 11, color: VyseColors.textDim, fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  void initState() {
    super.initState();
    if (_asked != null) _last = _tab;
  }

  /// Opens [part] of [tab].
  void _openPart(_Tab tab, String part) => setState(() {
        _tab = _last = tab;
        _asked = (tab: tab, part: part, n: (_asked?.n ?? 0) + 1);
      });

  ({String? part, int n})? _askedOf(_Tab tab) => _asked?.tab == tab ? (part: _asked!.part, n: _asked!.n) : null;

  @override
  void dispose() {
    _scroll.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  // A tab picked opens on its list of parts, whatever was asked for before; the tab already
  // showing, picked again, goes back to its list from a part.
  void _pick(_Tab t) => setState(() {
        _tab = _last = t;
        _asked = (tab: t, part: null, n: (_asked?.n ?? 0) + 1);
      });

  // (lean: the tab just changes, with no cross-fade of two pages of settings)
  Widget _content() => AnimatedSwitcher(
    duration: Lean.on ? Duration.zero : const Duration(milliseconds: 220),
    child: KeyedSubtree(
      key: ValueKey(_tab),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ownText(_tab.label,
              style: tvLook
                  ? Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)
                  : TextStyle(fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: tracking(-.8))),
          const SizedBox(height: 6),
          ownText(_tab.blurb, style: TextStyle(fontSize: 13, color: VyseColors.textDim)),
          const SizedBox(height: 26),
          switch (_tab) {
            _Tab.account => _Parts(tab: 'Account', open: _askedOf(_Tab.account), parts: [
                _Part('Profile and sign-in', 'Your name and avatar, profiles, signing in, Discord and connected services', Icons.person_outline_rounded, (_) => const _AccountTab()),
                _Part('Party profile', 'How everyone in Party sees you', Icons.public_rounded, (_) => const _PartyTab()),
              ]),
            _Tab.appearance => _AppearanceTab(open: _askedOf(_Tab.appearance)),
            _Tab.playback => _PlaybackTab(open: _askedOf(_Tab.playback)),
            _Tab.sources => _Parts(tab: 'Sources', open: _askedOf(_Tab.sources), parts: [
                _Part('Built-in sources', 'Where films and shows play from, and in what order. Synced with your account', Icons.dns_outlined, (_) => const _SourcesTab()),
                _Part('Addons', 'Stremio addons and plugins for catalogs, sources and subtitles. Synced with your account', Icons.extension_outlined, (_) => const _AddonsTab()),
                _Part('Debrid', 'Stream torrents from a debrid service instead of peer to peer. Saved on this device', Icons.cloud_download_outlined, (_) => const _DebridTab()),
                _Part('Usenet', 'Your own Usenet providers and Newznab indexers. Saved on this device', Icons.newspaper_outlined, (_) => const _UsenetTab()),
                _Part('Telegram', 'Videos from your Telegram chats and channels. Saved on this device', Icons.chat_bubble_outline_rounded, (_) => const TelegramSettingsView()),
              ]),
            _Tab.reading => _Parts(tab: 'Reading', open: _askedOf(_Tab.reading), parts: [
                _Part('WebNovel reader', 'Theme, font, tap navigation and auto-scroll defaults', Icons.history_edu_outlined, (_) => const _WebNovelSection()),
                _Part('AI translation', 'Google Translate, Gemini, OpenAI, OpenRouter, DeepSeek, Mistral, NVIDIA or Ollama, for novels and manga', Icons.translate_rounded, (_) => const _AiTranslationTab()),
              ]),
            _Tab.devices => _Parts(tab: 'Devices & backup', open: _askedOf(_Tab.devices), parts: [
                _Part('LAN Sync', 'Watch history, lists and settings in step across your home network, no cloud', Icons.devices_rounded, (_) => const LanSyncSettingsView()),
                _Part('Backup & Restore', 'Your settings, libraries and addons to a file, the clipboard or a browser, and back', Icons.settings_backup_restore_rounded, (_) => const BackupSettingsView()),
              ]),
            _Tab.about => _Parts(tab: 'About', open: _askedOf(_Tab.about), parts: [
                _Part('About VyseTV', 'Its version, updates and where to find us', Icons.info_outline_rounded, (_) => const _AboutTab()),
                _Part('Danger zone', "Resets that can't be undone", Icons.warning_amber_rounded, (_) => const _DangerTab()),
              ]),
          },
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 30);

    final statusTop = MediaQuery.paddingOf(context).top;
    final base = Ambient.base(context);

    return Material(
      color: base,
      child: Stack(
        children: [
          PageScrollbar(
            controller: _scroll,
            child: CustomScrollView(
              controller: _scroll,
              slivers: [
                SliverPadding(
                  padding: EdgeInsetsDirectional.fromSTEB(inset, top, right, 0),
                  sliver: SliverToBoxAdapter(
                    // One layer for the page: it is a single scrolled child (not a list, whose
                    // rows each get a layer), so without this every frame of a scroll drew the
                    // header and all the tabs' names again.
                    child: RepaintBoundary(
                      child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1100),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (Navigator.of(context).canPop()) ...[
                              Transform.translate(
                                offset: Offset(-8 * onward, 0),
                                child: BackLink(onTap: () => Navigator.of(context).maybePop()),
                              ),
                              const SizedBox(height: 14),
                            ],
                            const _Header(),
                            _searchBar(),
                            const SizedBox(height: 22),
                            if (_searchQuery.trim().isNotEmpty)
                              _searchResults(_filteredSettings())
                            else if (phone) ...[
                              SizedBox(
                                height: 40,
                                // the tabs: one row to a D-pad, entered on the tab that is showing
                                child: DpadRail(
                                  child: ListView(
                                    scrollDirection: Axis.horizontal,
                                    children: [
                                      for (final t in _Tab.values)
                                        Padding(
                                          padding: const EdgeInsetsDirectional.only(end: 6),
                                          child: FilterChipPill(label: t.label, selected: _tab == t, tab: true, onTap: () => _pick(t)),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 20),
                              _content(),
                            ] else
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(
                                    width: 220,
                                    // the tabs: one list to a D-pad, entered on the tab that is showing
                                    child: DpadRail(
                                      axis: Axis.vertical,
                                      child: Column(
                                        children: [for (final t in _Tab.values) _SideItem(tab: t, selected: _tab == t, onTap: () => _pick(t))],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 40),
                                  Expanded(child: _content()),
                                ],
                              ),
                          ],
                        ),
                      ),
                      ),
                    ),
                  ),
                ),
                SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
              ],
            ),
          ),
          if (statusTop > 0)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: statusTop + 14,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [base, base.withValues(alpha: 0.86), base.withValues(alpha: 0)],
                      stops: const [0.0, 0.55, 1.0],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ───────────────────────── Header ─────────────────────────

class _SettingSearchItem {
  const _SettingSearchItem(this.tab, this.part, this.title, this.blurb, this.keywords);
  final _Tab tab;
  final String part;
  final String title;
  final String blurb;
  final String keywords;
}

class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final size = phone ? 84.0 : 116.0;
    final avatar = Pressable(
      tooltip: tr('Change avatar'),
      onTap: () => showAvatarPicker(context),
      builder: (context, hovered, _) => Stack(
        clipBehavior: Clip.none,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.all(3),
            decoration: Look.box(
              shape: BoxShape.circle,
              color: Look.fill,
            ),
            child: ProfileAvatar(size: size - 10),
          ),
          PositionedDirectional(
            end: 2,
            bottom: 2,
            child: Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                border: Border.all(color: VyseColors.bg, width: 3),
              ),
              child: const Icon(Icons.edit_rounded, size: 13, color: Colors.black),
            ),
          ),
        ],
      ),
    );

    final info = ListenableBuilder(
      listenable: Listenable.merge([AppSettings.displayName, Account.user]),
      builder: (context, _) {
        final u = Account.user.value;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ownText(
              AppSettings.displayName.value,
              style: Look.display(phone ? 34 : 50),
            ),
            const SizedBox(height: 8),
            ownText(
              u == null
                  ? tr('Local profile  ·  not signed in')
                  : (u.isLocal ? '@${u.username}  ·  ${tr('Local · LAN Bubble')}' : '@${u.username}'),
              style: TextStyle(fontSize: 14, color: VyseColors.textDim),
            ),
            const SizedBox(height: 3),
            ownText(u == null ? tr('Sign in to use your profile on every device') : u.email, style: TextStyle(fontSize: 12.5, color: VyseColors.textFaint)),
          ],
        );
      },
    );

    final actions = ValueListenableBuilder<AccountUser?>(
      valueListenable: Account.user,
      builder: (context, u, _) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          // On a TV: change everything here from a phone instead of with the remote.
          if (PlatformDetector.isTV() && PhoneSession.available)
            _SmallButton(label: tr('Edit on your phone'), icon: Icons.qr_code_2_rounded, onTap: () => showPhoneEditDialog(context)),
          if (u == null) ...[
            _SmallButton(label: tr('Create account'), onTap: () => showAccountSheet(context, register: true)),
            _SmallButton(label: tr('Sign in'), onTap: () => showAccountSheet(context), primary: true),
          ] else
            _SmallButton(label: tr('Sign out'), icon: Icons.logout_rounded, onTap: Account.signOut),
        ],
      ),
    );

    if (phone) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              avatar,
              const SizedBox(width: 18),
              Expanded(child: info),
            ],
          ),
          const SizedBox(height: 16),
          actions,
        ],
      );
    }
    return Row(
      children: [
        avatar,
        const SizedBox(width: 30),
        Expanded(child: info),
        actions,
      ],
    );
  }
}

/// The chosen character, or the default gradient avatar.
class ProfileAvatar extends StatelessWidget {
  const ProfileAvatar({super.key, required this.size});
  final double size;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: AppSettings.avatarUrl,
    builder: (context, url, _) {
      final fallback = Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: VyseColors.surfaceHi,
        ),
        child: Icon(Icons.person_rounded, size: size * .6, color: VyseColors.textDim),
      );
      return SizedBox.square(
        dimension: size,
        child: url == null
            ? fallback
            : ClipOval(
                child: CachedNetworkImage(
                  imageUrl: url,
                  fit: BoxFit.cover,
                  alignment: Alignment.topCenter,
                  fadeInDuration: const Duration(milliseconds: 200),
                  errorWidget: (_, _, _) => fallback,
                ),
              ),
      );
    },
  );
}

// ───────────────────────── Building blocks ─────────────────────────

class _SmallButton extends StatelessWidget {
  const _SmallButton({required this.label, required this.onTap, this.icon, this.primary = false, this.danger = false});
  final String label;
  final IconData? icon;
  final VoidCallback onTap;
  final bool primary;
  final bool danger;

  // the main one filled; the rest outlined (TV) or tonal (phone and PC)
  // VyseTV's own look (Settings > Appearance > Style); Material 3's, or the TV look's, in _m3
  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) => tvLook
      ? primary
          ? TvButton(icon: icon, label: label, onTap: onTap)
          : TvButton.outlined(icon: icon, label: label, onTap: onTap)
      : M3Button(icon: icon, label: label, onTap: onTap, danger: danger, kind: primary ? M3Kind.filled : M3Kind.tonal);

  Widget _vyse(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, pressed) {
      final fg = primary ? VyseColors.onPill : (danger ? _danger : VyseColors.text);
      return Squish(
        scale: pressed ? .95 : 1,
        duration: const Duration(milliseconds: 120),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: EdgeInsetsDirectional.fromSTEB(icon == null ? 18 : 14, 11, 18, 11),
          decoration: Look.box(
            borderRadius: BorderRadius.circular(14),
            color: primary
                ? VyseColors.pill(hovered, rest: const Color(0xFFF1F1F5), lit: Colors.white)
                : danger
                ? _danger.withValues(alpha: hovered ? .2 : .1)
                : VyseColors.ink.withValues(alpha: hovered ? .14 : .07),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[Icon(icon, size: 16, color: fg), const SizedBox(width: 7)],
              ownText(
                label,
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: fg),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Settings category in the left column: icon + label, a lit bar and tint when selected.
class _SideItem extends StatelessWidget {
  const _SideItem({required this.tab, required this.selected, required this.onTap});
  final _Tab tab;
  final bool selected;
  final VoidCallback onTap;

  // with a D-pad, settings start on the tab that is showing, and Left from what it shows comes
  // back to it (autofocusFallback). TV M3's list item, or M3's navigation drawer item.
  // VyseTV's own look (Settings > Appearance > Style); Material 3's, or the TV look's, in _m3
  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) {
    const pad = EdgeInsets.only(bottom: 4);
    if (tvLook) {
      return Padding(
        padding: pad,
        child: TvListItem(
          headline: tab.label,
          leading: Icon(tab.icon),
          selected: selected,
          dense: true,
          autofocusFallback: selected,
          content: selected ? null : Theme.of(context).colorScheme.onSurfaceVariant,
          onTap: onTap,
        ),
      );
    }
    return Padding(
      padding: pad,
      child: M3NavPill(
        label: tab.label,
        icon: Icon(tab.icon),
        selected: selected,
        autofocusFallback: selected,
        onTap: onTap,
      ),
    );
  }

  Widget _vyse(BuildContext context) {
    final fg = selected ? VyseColors.text : VyseColors.textDim;
    return Pressable(
      onTap: onTap,
      // with a D-pad, settings start on the tab that is showing, and Left from what it shows
      // comes back to it
      autofocusFallback: selected,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        margin: const EdgeInsets.only(bottom: 4),
        padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
        decoration: Look.box(
          borderRadius: BorderRadius.circular(Liquid.on ? 22 : 14),
          color: VyseColors.ink.withValues(alpha: Liquid.on && selected ? .14 : (hovered && !selected ? .06 : 0)),
        ),
        child: Row(
          children: [
            Padding(padding: const EdgeInsetsDirectional.only(end: 12), child: Liquid.on ? const SizedBox(width: 4) : Visor(on: selected, axis: Axis.vertical, length: 20, thickness: 4)),
            Icon(tab.icon, size: 19, color: fg),
            const SizedBox(width: 12),
            // (a long name in another language: a little smaller rather than cut)
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: ownText(
                  tab.label,
                  style: TextStyle(fontSize: 15.5, letterSpacing: -.2, fontWeight: FontWeight.w600, color: hovered ? VyseColors.text : fg),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Settings > Addons: sources come from your addons and plugins only with Streaming mode off. Says
/// which way it is, with the switch right there (the button stays put either way, so a remote's
/// focus does too).
class _StreamingModeNote extends StatelessWidget {
  const _StreamingModeNote();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([AppSettings.sourceMode, AppSettings.streamingMode]),
    builder: (context, _) {
      final mode = effectiveSourceMode;
      final desc = switch (mode) {
        SourceMode.builtIn => tr("Plays fast from VyseTV's built-in servers only. Third-party addons are ignored for video sources."),
        SourceMode.hybrid => tr('Starts fast from built-in servers, then loads Stremio, plugins & CloudStream into the player Sources menu with auto-fallback.'),
        SourceMode.picker => tr('Always opens the full Sources picker before playing so you choose from your addons and plugins first.'),
      };
      Widget chip(SourceMode m, String label, IconData icon) {
        final on = mode == m;
        return Pressable(
          onTap: () => setSourceMode(m),
          focusRadius: 999,
          builder: (context, hovered, _) => AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              color: on ? VyseColors.ink : VyseColors.ink.withValues(alpha: hovered ? .12 : .06),
              border: Border.all(color: on ? Colors.transparent : VyseColors.stroke),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: on ? Colors.black : VyseColors.textDim),
                const SizedBox(width: 6),
                ownText(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: on ? Colors.black : VyseColors.text)),
              ],
            ),
          ),
        );
      }

      return Container(
        margin: const EdgeInsets.only(bottom: 20),
        padding: const EdgeInsets.all(16),
        decoration: Look.box(
          color: mode == SourceMode.hybrid ? VyseColors.accent.withValues(alpha: .1) : Colors.white.withValues(alpha: .04),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  switch (mode) {
                    SourceMode.builtIn => Icons.dns_outlined,
                    SourceMode.hybrid => Icons.bolt_rounded,
                    SourceMode.picker => Icons.extension_outlined,
                  },
                  size: 19,
                  color: mode == SourceMode.hybrid ? VyseColors.accent : VyseColors.textDim,
                ),
                const SizedBox(width: 8),
                ownText(
                  switch (mode) {
                    SourceMode.builtIn => tr('Source mode: Built-in only'),
                    SourceMode.hybrid => tr('Source mode: Hybrid'),
                    SourceMode.picker => tr('Source mode: Picker first'),
                  },
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ownText(desc, style: TextStyle(fontSize: 13, color: VyseColors.textDim, height: 1.35)),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                chip(SourceMode.builtIn, tr('Built-in'), Icons.dns_outlined),
                chip(SourceMode.hybrid, tr('Hybrid'), Icons.bolt_rounded),
                chip(SourceMode.picker, tr('Picker'), Icons.extension_outlined),
              ],
            ),
          ],
        ),
      );
    },
  );
}

/// Titled group of rows on a flat card.
class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children, this.subtitle});
  final String title;
  final String? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 34),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ownText(title,
            style: tvLook
                ? Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600)
                : Look.heading),
        if (subtitle != null) ...[const SizedBox(height: 5), ownText(subtitle!, style: TextStyle(fontSize: 13, color: VyseColors.textDim))],
        const SizedBox(height: 14),
        Container(
          decoration: Look.box(
            color: _card,
            borderRadius: BorderRadius.circular(Look.panel),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 4),
          child: Column(
            children: [
              for (var i = 0; i < children.length; i++) ...[if (i > 0) Divider(height: 1, thickness: 1, color: VyseColors.stroke), children[i]],
            ],
          ),
        ),
      ],
    ),
  );
}

/// Title + description on the left, a control on the right (or below, for wide controls).
class _Row extends StatelessWidget {
  const _Row({required this.title, this.subtitle, this.subtitleWidget, this.trailing, this.below, this.leading});
  final String title;

  /// A logo or icon before the title (connected services).
  final Widget? leading;
  final String? subtitle;

  /// Shown instead of [subtitle] when set (e.g. live status).
  final Widget? subtitleWidget;
  final Widget? trailing;
  final Widget? below;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (leading != null) ...[leading!, const SizedBox(width: 14)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ownText(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  if (subtitleWidget != null || subtitle != null) ...[
                    const SizedBox(height: 4),
                    subtitleWidget ?? ownText(subtitle!, style: TextStyle(fontSize: 13, color: VyseColors.textDim, height: 1.35)),
                  ],
                ],
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 16), trailing!],
          ],
        ),
        if (below != null) ...[const SizedBox(height: 14), below!],
      ],
    ),
  );
}

/// Settings > Subtitles > Timing: sync by the words spoken (Whisper, on this device). On
/// downloads the speech model once (its progress under the title); off removes it.
class _SyncByWordsRow extends StatefulWidget {
  const _SyncByWordsRow();

  @override
  State<_SyncByWordsRow> createState() => _SyncByWordsRowState();
}

class _SyncByWordsRowState extends State<_SyncByWordsRow> {
  final _models = WhisperModels.instance;

  @override
  void initState() {
    super.initState();
    // (a model that went missing turns it off: there is nothing to listen with)
    unawaited(_models.find().then((path) {
      if (path == null && _models.progress.value == null && AppSettings.subtitleSyncAi.value) AppSettings.subtitleSyncAi.set(false);
    }));
  }

  Future<void> _set(bool on) async {
    if (!on) {
      _models.cancel();
      AppSettings.subtitleSyncAi.set(false);
      await _models.delete();
      return;
    }
    AppSettings.subtitleSyncAi.set(true);
    if (!await _models.download()) AppSettings.subtitleSyncAi.set(false);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([AppSettings.subtitleSyncAi, _models.progress, _models.status, _models.ready]),
    builder: (context, _) {
      final model = WhisperModel.forDevice;
      final busy = _models.progress.value != null;
      final note = _models.status.value ??
          (_models.ready.value != null
              ? tr('Speech model on this device ({size}). Turn off to remove it', {'size': model.size})
              : tr('Hears the words spoken and matches them to the lines: exact, even under music. Downloads a {size} speech model once; it runs on this device', {'size': model.size}));
      return _Row(
        title: tr('Recognise the words spoken'),
        subtitle: busy ? null : note,
        subtitleWidget: busy
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ownText(note, style: TextStyle(fontSize: 12.5, color: VyseColors.textDim)),
                  const SizedBox(height: 6),
                  LinearProgressIndicator(value: _models.progress.value, minHeight: 3),
                ],
              )
            : null,
        trailing: _Switch(value: AppSettings.subtitleSyncAi.value, onChanged: (v) => unawaited(_set(v))),
      );
    },
  );
}

class _Toggle extends StatelessWidget {
  const _Toggle(this.setting);
  final Setting<bool> setting;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: setting,
    builder: (context, on, _) => _Switch(value: on, onChanged: setting.set),
  );
}

class _Switch extends StatelessWidget {
  const _Switch({required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool> onChanged;

  // VyseTV's own look (Settings > Appearance > Style); Material 3's, or the TV look's, in _m3
  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) => M3Switch(value: value, onChanged: onChanged);

  Widget _vyse(BuildContext context) {
    final on = value;
    if (Liquid.on) return Pressable(onTap: () => onChanged(!on), focusRadius: 14, builder: (context, _, _) => LiquidSwitch(value: on, onChanged: onChanged));
    return Pressable(
      onTap: () => onChanged(!on),
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        width: 50,
        height: 28,
        padding: const EdgeInsets.all(3),
        alignment: on ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
        decoration: Look.box(
          borderRadius: BorderRadius.circular(18),
          color: on ? VyseColors.accent : VyseColors.ink.withValues(alpha: hovered ? .2 : .12),
        ),
        child: Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(color: on ? VyseColors.onAccent : Colors.white, shape: BoxShape.circle),
        ),
      ),
    );
  }
}

/// Row of options in a dark tray, the selected one lifted.
class _Segmented<T> extends StatelessWidget {
  const _Segmented({required this.setting, required this.options, required this.label});
  final Setting<T> setting;
  final List<T> options;
  final String Function(T) label;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<T>(
    valueListenable: setting,
    builder: (context, value, _) => _Choice<T>(value: value, options: options, label: label, onChanged: setting.set),
  );
}

class _Choice<T> extends StatelessWidget {
  const _Choice({required this.value, required this.options, required this.label, required this.onChanged});
  final T value;
  final List<T> options;
  final String Function(T) label;
  final ValueChanged<T> onChanged;

  // VyseTV's own look (Settings > Appearance > Style); Material 3's, or the TV look's, in _m3
  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) => M3Segments<T>(value: value, options: options, label: label, onChanged: onChanged);

  Widget _vyse(BuildContext context) => Container(
    padding: const EdgeInsets.all(4),
    decoration: Look.box(color: VyseColors.ink.withValues(alpha: .05), borderRadius: BorderRadius.circular(Liquid.on ? 22 : 14)),
    child: LiquidTrack(
     selected: value,
     child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final o in options)
         LiquidSpot(
          id: o,
          child: Pressable(
            onTap: () => onChanged(o),
            builder: (context, hovered, _) => AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
              decoration: Look.box(
                borderRadius: BorderRadius.circular(Liquid.on ? 17 : 11),
                color: o == value && !Liquid.on ? VyseColors.ink.withValues(alpha: .16) : VyseColors.ink.withValues(alpha: hovered && o != value ? .06 : 0),
              ),
              child: ownText(
                label(o),
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: o == value ? VyseColors.text : VyseColors.textDim),
              ),
            ),
          ),
         ),
      ],
     ),
    ),
  );
}

/// One part of a long tab (Settings > Playback, Appearance): a row in the tab's list that opens
/// its settings on their own.
class _Part {
  const _Part(this.title, this.blurb, this.icon, this.build);
  final String title;
  final String blurb;
  final IconData icon;
  final Widget Function(BuildContext context) build;
}

/// A tab as a short list of parts you open one at a time, instead of every setting in one long
/// page. An open part has a Back link above it; Back (Escape, a remote's Back, a controller's B)
/// closes it and puts focus back on its row.
class _Parts extends StatefulWidget {
  const _Parts({required this.tab, required this.parts, this.open});

  /// The tab's name, for "Back to …".
  final String tab;
  final List<_Part> parts;

  /// A part to open, asked for from outside ([n] changes with each ask); no part: the list.
  final ({String? part, int n})? open;

  @override
  State<_Parts> createState() => _PartsState();
}

class _PartsState extends State<_Parts> {
  late String? _open = widget.open?.part;

  @override
  void didUpdateWidget(_Parts old) {
    super.didUpdateWidget(old);
    final ask = widget.open;
    if (ask == null || ask.n == old.open?.n) return;
    final part = ask.part;
    // (its tab picked again: back to the list, the ring staying on the tab)
    part == null ? _close(refocus: false) : _show(part);
  }
  final _rows = <String, FocusNode>{};
  final _back = FocusNode(debugLabel: 'Settings part: back');
  final _inside = FocusNode(debugLabel: 'Settings part: its settings', canRequestFocus: false, skipTraversal: true);

  FocusNode _row(String title) => _rows.putIfAbsent(title, () => FocusNode(debugLabel: 'Settings part: $title'));

  @override
  void dispose() {
    for (final n in _rows.values) {
      n.dispose();
    }
    _back.dispose();
    _inside.dispose();
    super.dispose();
  }

  bool get _dpad => InputModeTracker.currentMode == InputMode.keyboard;

  /// Opened with a remote: the ring goes onto the part's first setting (Up from it is Back).
  /// Once the part is built, and again a moment later should it have been put elsewhere.
  void _show(String title) {
    setState(() => _open = title);
    if (!_dpad) return;
    void land() {
      if (!mounted || _open != title) return;
      final f = FocusManager.instance.primaryFocus;
      if (f != null && f != _back && _inside.hasFocus) return; // (already on one of its settings)
      if (!_back.canRequestFocus) return;
      _back.requestFocus();
      _back.focusInDirection(TraversalDirection.down);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      land();
      Timer(const Duration(milliseconds: 80), land);
    });
  }

  void _close({bool refocus = true}) {
    final was = _open;
    if (was == null) return;
    setState(() => _open = null);
    if (!_dpad || !refocus) return;
    // (once the list is back; and again a moment later, should the ring have been put
    // somewhere else as the part's controls went)
    void land() {
      final n = _row(was);
      if (mounted && !n.hasFocus && n.canRequestFocus) n.requestFocus();
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      land();
      Timer(const Duration(milliseconds: 80), land);
    });
  }

  @override
  Widget build(BuildContext context) {
    final part = widget.parts.where((p) => p.title == _open).firstOrNull;
    if (part == null) {
      return Container(
        margin: const EdgeInsets.only(bottom: 34),
        padding: const EdgeInsets.all(6),
        decoration: Look.box(color: _card, borderRadius: BorderRadius.circular(Look.panel)),
        child: DpadRail(
          axis: Axis.vertical,
          child: Column(children: [
            for (var i = 0; i < widget.parts.length; i++) ...[
              if (i > 0) Divider(height: 1, thickness: 1, color: VyseColors.stroke),
              _PartRow(part: widget.parts[i], focusNode: _row(widget.parts[i].title), onTap: () => _show(widget.parts[i].title)),
            ],
          ]),
        ),
      );
    }
    return DpadBackScope(
      onBack: () {
        if (_open == null) return false;
        _close();
        return true;
      },
      child: CallbackShortcuts(
        bindings: backBindings(_close), // Escape, a remote's Back, a controller's B
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Transform.translate(offset: Offset(-8 * onward, 0), child: _PartBack(label: tr('Back to {name}', {'name': tr(widget.tab)}), focusNode: _back, onTap: _close)),
          const SizedBox(height: 10),
          Row(children: [
            Flexible(
              child: Text(tr(part.title),
                  style: tvLook
                      ? Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)
                      : Look.display(28)),
            ),
          ]),
          const SizedBox(height: 4),
          Text(tr(part.blurb), style: TextStyle(fontSize: 13, color: VyseColors.textDim)),
          const SizedBox(height: 20),
            Focus(focusNode: _inside, child: part.build(context)),
          ],
        ),
      ),
    );
  }
}

class _PartRow extends StatelessWidget {
  const _PartRow({required this.part, required this.focusNode, required this.onTap});
  final _Part part;
  final FocusNode focusNode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    focusNode: focusNode,
    focusRadius: 20,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      decoration: Look.box(
        color: hovered ? Look.fill : Colors.transparent,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(children: [
        Icon(part.icon, size: 22, color: hovered ? VyseColors.text : VyseColors.textDim),
        const SizedBox(width: 16),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr(part.title), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 3),
            Text(tr(part.blurb), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: VyseColors.textDim, height: 1.3)),
          ]),
        ),
        const SizedBox(width: 10),
        Icon(Icons.chevron_right_rounded, color: VyseColors.textFaint),
      ]),
    ),
  );
}

/// "Back to Playback": a back link that can be given focus (the part's first stop for a remote).
class _PartBack extends StatelessWidget {
  const _PartBack({required this.label, required this.focusNode, required this.onTap});
  final String label;
  final FocusNode focusNode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    focusNode: focusNode,
    focusRadius: 8,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      padding: const EdgeInsetsDirectional.fromSTEB(6, 5, 12, 5),
      decoration: Look.box(borderRadius: BorderRadius.circular(12), color: hovered ? VyseColors.ink.withValues(alpha: .1) : Colors.transparent),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.chevron_left_rounded, size: 20, color: hovered ? VyseColors.text : VyseColors.textDim),
        ownText(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: hovered ? VyseColors.text : VyseColors.textDim)),
      ]),
    ),
  );
}

/// A pick from a list that is too long for a row of segments (a quality, a language).
class _Dropdown<T> extends StatelessWidget {
  const _Dropdown({required this.setting, required this.options, required this.label});
  final Setting<T> setting;
  final List<T> options;
  final String Function(T) label;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<T>(
    valueListenable: setting,
    builder: (context, value, _) => VyseMenuButton<T>(
      tooltip: '',
      color: VyseColors.surfaceHi,
      initialValue: value,
      onSelected: setting.set,
      itemBuilder: (_) => [for (final o in options) PopupMenuItem(value: o, height: 38, child: ownText(label(o)))],
      child: Container(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 10, 10),
        decoration: Look.box(color: VyseColors.ink.withValues(alpha: .07), borderRadius: BorderRadius.circular(14)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          ownText(label(value), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
          const SizedBox(width: 6),
          Icon(Icons.expand_more_rounded, size: 18, color: VyseColors.textDim),
        ]),
      ),
    ),
  );
}

// ───────────────────────── Tabs ─────────────────────────

class _AccountTab extends StatelessWidget {
  const _AccountTab();

  Future<void> _rename(BuildContext context) async {
    final c = TextEditingController(text: AppSettings.displayName.value);
    final name = await showVyseDialog<String>(
      context: context,
      builder: (ctx) => VyseAlertDialog(
        backgroundColor: VyseColors.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        title: Text(tr('Display name'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: 360,
          child: TextField(
            controller: c,
            autofocus: true,
            maxLength: 24,
            onSubmitted: (v) => Navigator.pop(ctx, v),
            decoration: InputDecoration(hintText: tr('Your name')),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel'))),
          TextButton(onPressed: () => Navigator.pop(ctx, c.text), child: Text(tr('Save'))),
        ],
      ),
    );
    c.dispose();
    if (name != null && name.trim().isNotEmpty) AppSettings.displayName.set(name.trim());
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      _Section(
        title: tr('Profile'),
        children: [
          ValueListenableBuilder(
            valueListenable: AppSettings.avatarLabel,
            builder: (context, label, _) => _Row(
              title: tr('Avatar'),
              subtitle: tr(label ?? 'Default'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const ProfileAvatar(size: 44),
                  const SizedBox(width: 12),
                  _SmallButton(label: tr('Change avatar'), onTap: () => showAvatarPicker(context)),
                ],
              ),
            ),
          ),
          ValueListenableBuilder(
            valueListenable: AppSettings.displayName,
            builder: (context, name, _) => _Row(
              title: tr('Display name'),
              subtitle: name,
              trailing: _SmallButton(label: tr('Rename'), onTap: () => _rename(context)),
            ),
          ),
          // Who's watching? (profiles/profiles_page.dart)
          ValueListenableBuilder<List<Profile>>(
            valueListenable: Profiles.list,
            builder: (context, list, _) => _Row(
              title: tr('Profiles'),
              subtitle: list.isEmpty
                  ? tr('Create profiles for everyone, each with their own Continue watching, lists, settings and connected services')
                  : tr('Watching as {name} · {n} profiles', {'name': Profiles.current?.name ?? tr('you'), 'n': list.length}),
              trailing: _SmallButton(label: list.isEmpty ? tr('Add a profile') : tr('Switch'), onTap: () => openProfiles(context)),
            ),
          ),
        ],
      ),
      ValueListenableBuilder<AccountUser?>(
        valueListenable: Account.user,
        builder: (context, u, _) => _Section(
          title: tr('Account'),
          subtitle: u == null
              ? tr('Sign in to keep My List, history and reading progress on all your devices.')
              : tr('Your profile follows this account to every device.'),
          children: [
            if (u == null)
              _Row(
                title: tr('Not signed in'),
                subtitle: tr('Everything is saved on this device for now.'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _SmallButton(label: tr('Create account'), onTap: () => showAccountSheet(context, register: true)),
                    const SizedBox(width: 8),
                    _SmallButton(label: tr('Sign in'), primary: true, onTap: () => showAccountSheet(context)),
                  ],
                ),
              )
            else
              _Row(
                title: '@${u.username}',
                subtitleWidget: ValueListenableBuilder<String>(
                  valueListenable: AccountSync.status,
                  builder: (context, s, _) =>
                      ownText(s.isEmpty ? u.email : '${u.email}  ·  ${tr(s)}', style: TextStyle(fontSize: 12.5, color: VyseColors.textDim)),
                ),
                subtitle: u.email,
                trailing: _SmallButton(label: tr('Sign out'), icon: Icons.logout_rounded, onTap: Account.signOut),
              ),
          ],
        ),
      ),
      ValueListenableBuilder<AccountUser?>(
        valueListenable: Account.user,
        builder: (context, u, _) => _Section(
          title: tr('Password & security'),
          children: [
            _Row(
              title: tr('Change password'),
              subtitle: u == null
                  ? tr('Sign in to change your password.')
                  : tr('Choose whether to sign out other devices or keep them signed in.'),
              trailing: u == null
                  ? _SmallButton(label: tr('Sign in'), onTap: () => showAccountSheet(context))
                  : _SmallButton(label: tr('Change'), onTap: () => showAccountSheet(context, changePassword: true)),
            ),
            if (u != null && u.isLocal)
              _Row(
                title: tr('Account PIN'),
                subtitle: !u.hasPin
                    ? tr('Optional 4-digit PIN synced across your Bubble LAN devices.')
                    : (u.requirePinOnKnownDevices
                        ? tr('PIN enabled · Required on previously signed-in devices')
                        : tr('PIN enabled · Not required on previously signed-in devices')),
                trailing: _SmallButton(
                  label: u.hasPin ? tr('Manage PIN') : tr('Set PIN'),
                  onTap: () => _showAccountPinDialog(context, u),
                ),
              ),
          ],
        ),
      ),
      const _ConnectedServices(),
      if (DiscordStatus.here) const _DiscordSection(),
    ],
  );
}

/// Dialog to configure, toggle, or remove the optional personal 4-digit account PIN synced
/// across Bubble LAN devices.
Future<void> _showAccountPinDialog(BuildContext context, AccountUser u) async {
  final pinCtl = TextEditingController();
  var requireOnKnown = u.hasPin ? u.requirePinOnKnownDevices : true;
  String? error;
  try {
    await showVyseDialog<void>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => VyseAlertDialog(
          backgroundColor: VyseColors.surfaceHi,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
          title: ownText(
            u.hasPin ? tr('Manage Account PIN') : tr('Set Account PIN'),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ownText(
                  tr('Synced across your Bubble LAN devices so previously signed-in devices can also require this PIN.'),
                  style: TextStyle(fontSize: 13, color: VyseColors.textDim, height: 1.4),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: pinCtl,
                  autofocus: true,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
                  decoration: InputDecoration(
                    labelText: u.hasPin ? tr('New 4-digit PIN (leave blank to keep)') : tr('4-digit PIN'),
                    counterText: '',
                  ),
                  onChanged: (_) {
                    if (error != null) setState(() => error = null);
                  },
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: requireOnKnown,
                  onChanged: (v) => setState(() => requireOnKnown = v),
                  title: ownText(tr('Require on previously signed-in devices'), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                ),
                if (error != null) ...[
                  const SizedBox(height: 6),
                  ownText(error!, style: const TextStyle(fontSize: 12.5, color: Color(0xFFFF8A8C))),
                ],
              ],
            ),
          ),
          actions: [
            if (u.hasPin)
              TextButton(
                onPressed: () async {
                  await Account.setAccountPin(null);
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: Text(tr('Remove PIN'), style: const TextStyle(color: Color(0xFFFF8A8C))),
              ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel'))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: VyseColors.accent, foregroundColor: VyseColors.onAccent),
              onPressed: () async {
                final text = pinCtl.text.trim();
                if (text.isEmpty && !u.hasPin) {
                  setState(() => error = tr('Enter 4 digits.'));
                  return;
                }
                if (text.isNotEmpty && text.length != 4) {
                  setState(() => error = tr('PIN must be exactly 4 digits.'));
                  return;
                }
                if (text.isEmpty && u.hasPin) {
                  await Account.setRequirePinOnKnownDevices(requireOnKnown);
                } else {
                  await Account.setAccountPin(text, requireOnKnownDevices: requireOnKnown);
                }
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: Text(tr('Save')),
            ),
          ],
        ),
      ),
    );
  } finally {
    pinCtl.dispose();
  }
}

/// A computer: your Discord status says what you're doing here (data/discord). Phones and TVs
/// have no way to set one, so they have no such section.
class _DiscordSection extends StatelessWidget {
  const _DiscordSection();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: AppSettings.discord,
    builder: (context, on, _) => _Section(
      title: tr('Discord'),
      subtitle: tr('Your Discord status shows what you watch, listen to and read here while the Discord app is open on this computer. '
          'Private Parties never show. Saved on this device.'),
      children: [
        _Row(
          title: tr('Show on Discord'),
          subtitleWidget: ValueListenableBuilder<bool>(
            valueListenable: DiscordPresence.connected,
            builder: (context, linked, _) => ownText(
              !on ? tr('Off: nothing from VyseTV on your status') : (linked ? tr('Connected to Discord') : tr('Waiting for the Discord app')),
              style: TextStyle(fontSize: 13, color: VyseColors.textDim, height: 1.35),
            ),
          ),
          trailing: _Toggle(AppSettings.discord),
        ),
        if (on)
          _Row(
            title: tr('Show titles'),
            subtitle: tr('Names and posters of films, shows, songs, books and manga. Off: only "Watching a movie", "Listening to music" and the like'),
            trailing: _Toggle(AppSettings.discordTitles),
          ),
      ],
    ),
  );
}

/// AniList, Simkl, Trakt and WeTrakr: what you watch here keeps your lists there up to
/// date. Each sign-in stays on this device.
class _ConnectedServices extends StatelessWidget {
  const _ConnectedServices();

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return tr('just now');
    if (d.inHours < 1) return trn(d.inMinutes, '{n} min ago', '{n} min ago');
    if (d.inDays < 1) return trn(d.inHours, '{n} h ago', '{n} h ago');
    return trn(d.inDays, '{n} d ago', '{n} d ago');
  }

  static String _status(TrackerState s) {
    if (!s.configured) return tr('Not set up yet');
    if (!s.connected) return tr('Not connected');
    if (s.reconnect) return [tr('Sign in again to keep it updated'), if (s.pending > 0) trn(s.pending, '{n} waiting', '{n} waiting')].join(' · ');
    return [
      s.userName.isEmpty ? tr('Connected') : tr('Connected as {userName}', {'userName': s.userName}),
      if (s.expiresSoon) tr('sign-in ends soon'),
      if (s.pending > 0) trn(s.pending, '{n} waiting', '{n} waiting') else if (s.lastSync != null) tr('updated {ago}', {'ago': _ago(s.lastSync!)}),
      if (s.note != null && s.pending > 0) s.note!,
      if (s.unmatched > 0) trn(s.unmatched, '{n} not found there', '{n} not found there'),
      if (s.problem != null) tr("last update didn't go through: {problem}", {'problem': s.problem}),
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Map<TrackerId, TrackerState>>(
    valueListenable: TrackerHub.states,
    builder: (context, states, _) {
      final anime = states[TrackerId.anilist]?.connected ?? false;
      return _Section(
        title: tr('Connected services'),
        subtitle: tr('What you watch in VyseTV keeps your lists there up to date. Signing in stays on this device.'),
        children: [
          for (final id in TrackerId.values) ...[
            // (WeTrakr without a key of VyseTV's: nothing to see)
            if (states[id] case final s? when s.configured || id != TrackerId.wetrakr) ...[
              _Row(
                leading: ServiceLogo(switch (id) {
                  TrackerId.anilist => Service.anilist,
                  TrackerId.simkl => Service.simkl,
                  TrackerId.trakt => Service.trakt,
                  TrackerId.wetrakr => Service.wetrakr,
                }, size: 38),
                title: id.label,
                subtitle: _status(s),
                trailing: !s.configured
                    ? null
                    : !s.connected
                    ? _SmallButton(label: tr('Connect'), onTap: () => connectTracker(context, id))
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (s.reconnect || s.expiresSoon) ...[
                            _SmallButton(label: tr('Reconnect'), primary: true, onTap: () => connectTracker(context, id)),
                            const SizedBox(width: 8),
                          ],
                          _SmallButton(label: tr('Disconnect'), onTap: () => TrackerHub.disconnect(id)),
                        ],
                      ),
              ),
              if (s.connected && !s.reconnect)
                _Row(
                  title: tr('Import from {label}', {'label': id.label}),
                  subtitle: switch (id) {
                    TrackerId.simkl => tr('Plan to watch, watching and on hold into My List; every film and episode you watched ticked in History'),
                    TrackerId.wetrakr => tr('Your planning list into My List; every film and episode you watched ticked in History'),
                    _ => tr('Your watchlist into My List, what you watched into History'),
                  },
                  trailing: _SmallButton(label: tr('Import'), onTap: () => importFromTracker(context, id)),
                ),
              if (s.connected && id == TrackerId.anilist)
                _Row(
                  title: tr('Update {label} progress', {'label': id.label}),
                  subtitle: tr('Anime episodes you finish here count there'),
                  trailing: _Toggle(AppSettings.trackAniList),
                ),
              if (s.connected && id == TrackerId.anilist)
                _Row(
                  title: tr('Update {label} manga progress', {'label': id.label}),
                  subtitle: tr('Manga chapters you read to the end here count on your manga list there'),
                  trailing: _Toggle(AppSettings.trackAniListManga),
                ),
              if (s.connected && id == TrackerId.simkl) ...[
                _Row(title: tr('Scrobble what I watch'), subtitle: tr('Films, shows and anime, as you play them'), trailing: _Toggle(AppSettings.simklScrobble)),
                _Row(title: tr('Sync My List'), subtitle: tr('Adding here puts it on your Simkl plan to watch'), trailing: _Toggle(AppSettings.simklList)),
                _Row(
                  title: tr('History removals reach Simkl'),
                  subtitle: tr('Removing a title from History here also clears its watch history on Simkl'),
                  trailing: _Toggle(AppSettings.simklHistory),
                ),
              ],
              if (s.connected && id == TrackerId.trakt) ...[
                _Row(title: tr('Scrobble what I watch'), subtitle: tr('Films, shows and anime, as you play them'), trailing: _Toggle(AppSettings.traktScrobble)),
                _Row(title: tr('Sync My List'), subtitle: tr('Adding here puts it on your Trakt watchlist'), trailing: _Toggle(AppSettings.traktList)),
                _Row(
                  title: tr('History removals reach Trakt'),
                  subtitle: tr('Removing a title from History here also removes the plays VyseTV sent to Trakt'),
                  trailing: _Toggle(AppSettings.traktHistory),
                ),
              ],
              if (s.connected && id == TrackerId.wetrakr) ...[
                _Row(title: tr('Scrobble what I watch'), subtitle: tr('Films, shows and anime, as you play them'), trailing: _Toggle(AppSettings.wetrakrScrobble)),
                _Row(title: tr('Sync My List'), subtitle: tr('Adding here puts it on your WeTrakr planning list'), trailing: _Toggle(AppSettings.wetrakrList)),
                _Row(
                  title: tr('History removals reach WeTrakr'),
                  subtitle: tr('Removing a title from History here also clears its watch history on WeTrakr'),
                  trailing: _Toggle(AppSettings.wetrakrHistory),
                ),
              ],
            ],
          ],
          if (anime)
            _Row(
              title: tr('Count rewatches'),
              subtitle: tr('Finishing episode 1 of something you completed starts a rewatch there'),
              trailing: _Toggle(AppSettings.trackRewatches),
            ),
        ],
      );
    },
  );
}

class _PartyTab extends StatelessWidget {
  const _PartyTab();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<AccountUser?>(
    valueListenable: Account.user,
    builder: (context, u, _) {
      if (u == null) {
        return _Section(
          title: tr('Your Party profile'),
          subtitle: tr('Bio, banner, privacy and status belong to your account.'),
          children: [
            _Row(
              title: tr('Not signed in'),
              subtitle: tr('Sign in to set up how others see you.'),
              trailing: _SmallButton(label: tr('Sign in'), primary: true, onTap: () => showAccountSheet(context)),
            ),
          ],
        );
      }
      final phone = Layout.isPhone(context);
      final preview = ListenableBuilder(
        listenable: Listenable.merge([AppSettings.displayName, AppSettings.avatarUrl]),
        builder: (context, _) => PartyProfileCard(profile: PartyProfile.mine()!, preview: true),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr('PREVIEW'),
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: tracking(.8), color: VyseColors.textDim),
          ),
          const SizedBox(height: 10),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: phone ? double.infinity : 380),
            child: preview,
          ),
          const SizedBox(height: 34),
          _Section(
            title: tr('Look'),
            children: [
              ValueListenableBuilder(
                valueListenable: AppSettings.avatarLabel,
                builder: (context, label, _) => _Row(
                  title: tr('Avatar'),
                  subtitle: tr(label ?? 'Default'),
                  trailing: _SmallButton(label: tr('Change'), onTap: () => showAvatarPicker(context)),
                ),
              ),
              _Row(
                title: tr('Banner'),
                subtitle: u.bannerUrl.isEmpty ? tr('None yet. A colour from your username shows instead.') : tr('Shown across the top of your profile.'),
                trailing: _SmallButton(label: u.bannerUrl.isEmpty ? tr('Add') : tr('Change'), onTap: () => showBannerDialog(context)),
              ),
              _Row(
                title: tr('Bio'),
                subtitle: u.bio.isEmpty ? tr('A few words about you.') : u.bio,
                trailing: _SmallButton(
                  label: tr('Edit'),
                  onTap: () async {
                    final v = await showTextEditDialog(context, title: tr('Bio'), initial: u.bio, maxLength: 190, maxLines: 4, hint: tr('Movies, shows, vibes…'));
                    if (v != null && v != u.bio && context.mounted) await saveProfile(context, {'bio': v});
                  },
                ),
              ),
              _Row(
                title: tr('Status line'),
                subtitle: u.customStatus.isEmpty ? tr('Shows under your name, e.g. "rewatching Dark".') : u.customStatus,
                trailing: _SmallButton(
                  label: tr('Edit'),
                  onTap: () async {
                    final v = await showTextEditDialog(context, title: tr('Status line'), initial: u.customStatus, maxLength: 80, hint: tr('What are you up to?'));
                    if (v != null && v != u.customStatus && context.mounted) await saveProfile(context, {'customStatus': v});
                  },
                ),
              ),
            ],
          ),
          _Section(
            title: tr('Privacy'),
            children: [
              _Row(
                title: tr('Profile'),
                subtitle: u.private
                    ? tr("Private. Nobody can add you or message you, and only friends see your bio, banner, status line and what you watch. You can still add people, and once you're friends it works both ways.")
                    : tr('Public. Anyone can add you and see your profile and what you watch. Friends can message you.'),
                below: _Choice<bool>(
                  value: u.private,
                  options: const [false, true],
                  label: (v) => v ? tr('Private') : tr('Public'),
                  onChanged: (v) => saveProfile(context, {'visibility': v ? 'private' : 'public'}),
                ),
              ),
              _Row(
                title: tr('Online list'),
                subtitle: u.onlineListHidden
                    ? tr("Hidden. You never appear in Party's online list, but your profile still shows when you're online. To look offline everywhere, set Status to Invisible.")
                    : u.private
                    ? tr("Shown. You appear in Party's online list with your name and avatar; your status line and what you watch stay with friends.")
                    : tr("Shown. You appear in Party's online list, with what you're watching."),
                below: _Choice<bool>(
                  value: u.onlineListHidden,
                  options: const [false, true],
                  label: (v) => v ? tr('Hide') : tr('Show'),
                  onChanged: (v) => saveProfile(context, {'onlineList': v ? 'hide' : 'show'}),
                ),
              ),
              _Row(
                title: tr('Who can message me'),
                subtitle: tr('Messages disappear 24 hours after they are sent.'),
                below: _Choice<bool>(
                  value: u.dmsOff,
                  options: const [false, true],
                  label: (v) => v ? tr('Nobody') : tr('Friends'),
                  onChanged: (v) => saveProfile(context, {'dmPolicy': v ? 'nobody' : 'friends'}),
                ),
              ),
              _Row(
                title: tr("Show what I'm watching"),
                subtitle: u.private
                    ? tr('Only your friends see the title you have playing while your profile is private.')
                    : tr('Your profile and the online list show the title you have playing.'),
                trailing: _Switch(value: !u.hideActivity, onChanged: (v) => saveProfile(context, {'hideActivity': !v})),
              ),
              _Row(
                title: tr('Show my library'),
                subtitle: u.private
                    ? tr('Friends can open your My List, liked songs, public playlists and the artists you follow from your profile.')
                    : tr('People can open your My List, liked songs, public playlists and the artists you follow from your profile.'),
                trailing: _Toggle(AppSettings.partyLibrary),
              ),
              _Row(
                title: tr('Music autoplay'),
                subtitle: tr('When your queue runs out, keep playing songs like the last one.'),
                trailing: _Toggle(AppSettings.musicAutoplay),
              ),
              _Row(
                title: tr('Hide spoilers (Spoiler Guard)'),
                subtitle: tr('Hides episode descriptions, overviews and ratings until you turn it off.'),
                trailing: _Toggle(AppSettings.hideSpoilers),
              ),
              _Row(
                title: tr('Hide Copy Link & Download buttons'),
                subtitle: tr('Removes Copy link, Copy magnet and Download actions from the player and sources list.'),
                trailing: _Toggle(AppSettings.hideCopyAndDownload),
              ),
              _Row(
                title: tr('Disable Torrent & Debrid sources'),
                subtitle: tr('Shows only direct streaming sources and disables P2P/Debrid torrent playback.'),
                trailing: _Toggle(AppSettings.disableTorrentDebrid),
              ),
              _Row(
                title: tr('Hide Live TV tab & sources'),
                subtitle: tr('Removes Live TV from the navigation bar on this profile.'),
                trailing: _Toggle(AppSettings.disableLiveTvSources),
              ),
              ValueListenableBuilder<FriendLists>(
                valueListenable: Friends.lists,
                builder: (context, l, _) => _Row(
                  title: tr('Blocked people'),
                  subtitle: l.blocked.isEmpty
                      ? tr("Nobody. Blocked people can't add you, message you or see your profile.")
                      : tr('{n} blocked. They can\'t add you, message you or see your profile.', {'n': l.blocked.length}),
                  trailing: _SmallButton(label: tr('Manage'), onTap: () => showBlockedDialog(context)),
                ),
              ),
              _Row(
                title: tr('Party rules'),
                subtitle: switch (u.termsAt) {
                  final d? => tr('You accepted these on {day} {month} {year}.', {'day': d.day, 'month': fmtMonth(d.month), 'year': d.year}),
                  null => tr('What everyone in Party agrees to.'),
                },
                trailing: _SmallButton(label: tr('Read'), onTap: () => showPartyRules(context)),
              ),
            ],
          ),
          _Section(
            title: tr('Status'),
            children: [
              _Row(
                title: tr('Show me as'),
                subtitle: switch (u.statusMode) {
                  'idle' => tr('Idle: you look away from keyboard.'),
                  'dnd' => tr('Do not disturb: no message pop-ups.'),
                  'invisible' => tr('Invisible: you appear offline but can use everything.'),
                  _ => tr('Online: everyone sees when you are around.'),
                },
                below: SingleChildScrollView(
                  scrollDirection: Axis.horizontal, // four options don't fit a phone's width
                  child: _Choice<String>(
                    value: u.statusMode,
                    options: const ['online', 'idle', 'dnd', 'invisible'],
                    label: (v) => switch (v) {
                      'idle' => tr('Idle'),
                      'dnd' => tr('Do not disturb'),
                      'invisible' => tr('Invisible'),
                      _ => tr('Online'),
                    },
                    onChanged: (v) => saveProfile(context, {'statusMode': v}),
                  ),
                ),
              ),
            ],
          ),
        ],
      );
    },
  );
}

class _AppearanceTab extends StatelessWidget {
  const _AppearanceTab({this.open});
  final ({String? part, int n})? open;

  @override
  Widget build(BuildContext context) => _Parts(
    tab: 'Appearance',
    open: open,
    parts: [
      _Part('Look', 'Style, Liquid Glass, the background, light or dark, interface size and the accent', Icons.palette_outlined, (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
            _Section(title: tr('Look'), children: [
              // VyseTV's own controls, or Solid (Material 3's)
              ValueListenableBuilder<String>(
                valueListenable: AppSettings.themeStyle,
                builder: (context, style, _) => _Row(
                  title: tr('Style'),
                  subtitle: style == 'solid'
                      ? tr("Solid: Material 3's controls, in your accent")
                      : tr("VyseTV: its own controls. Either way pages are black, lit by the artwork they're about"),
                  below: _Segmented<String>(
                    setting: AppSettings.themeStyle,
                    options: const ['glow', 'solid'],
                    label: (s) => s == 'solid' ? tr('Solid') : tr('VyseTV'),
                  ),
                ),
              ),
              // over either style; a TV's switch is its own, and off
                _Row(
                  title: tr('Liquid Glass'),
                  subtitle: tr('The navbar, buttons, menus, player and notifications turn to clear glass that bends, stretches and settles as you use it'),
                  trailing: _Toggle(Liquid.choice),
                  below: !Liquid.on
                      ? null
                      : Pressable(
                          onTap: () => context.findAncestorStateOfType<_ProfilePageState>()?._openPart(_Tab.appearance, 'Liquid Glass'),
                          focusRadius: 18,
                          builder: (context, hovered, _) => Container(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                            decoration: Look.box(color: hovered ? Look.fillHover : Look.fill, borderRadius: BorderRadius.circular(18)),
                            child: Text(tr('Customise'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                          ),
                        ),
                ),
              const _BackgroundRow(),
              // light or dark (a TV is always dark, and a background of your own says it itself)
              if (!PlatformDetector.isTV() && pageColour == null)
                _Row(
                  title: tr('Light or dark'),
                  subtitle: tr('Dark by default. System follows your device'),
                  below: _Segmented<String>(
                    setting: AppSettings.themeMode,
                    options: const ['dark', 'light', 'system'],
                    label: (m) => switch (m) {
                      'light' => trAs('Light (not dark)', 'Light'),
                      'system' => tr('System'),
                      _ => tr('Dark'),
                    },
                  ),
                ),
              const _ScaleRow(),
              if (SmoothMotion.offered)
                _Row(
                  title: tr('Smooth motion'),
                  subtitle: tr("Draws VyseTV at your screen's fastest refresh rate (90 or 120 Hz) when it has one. Uses a little more battery"),
                  trailing: _Toggle(AppSettings.smoothMotion),
                ),
            ]),
            Padding(
              padding: const EdgeInsets.only(bottom: 34),
              child: ValueListenableBuilder(
                valueListenable: AppSettings.themeId,
                builder: (context, id, _) => LayoutBuilder(
                  builder: (context, c) {
                    const gap = 14.0;
                    final cols = c.maxWidth > 760 ? 3 : (c.maxWidth > 460 ? 2 : 1);
                    final w = (c.maxWidth - gap * (cols - 1)) / cols;
                    return Wrap(
                      spacing: gap,
                      runSpacing: gap,
                      children: [
                        for (final t in appThemes)
                          SizedBox(
                            width: w,
                            child: _ThemeCard(theme: t, selected: t.id == id, onTap: () => AppSettings.themeId.set(t.id)),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
        ],
      )),
      _Part('Language', 'The language of the menus, buttons and settings', Icons.language_rounded, (context) => const _LanguageSection()),
      _Part('Liquid Glass', 'Blur, bending, light, colour, movement and quality', Icons.water_drop_outlined, (context) => const _GlassSettings()),
      _Part('Ambient light', 'The light behind the pages and around a video: brightness, colours and movement', Icons.wb_twilight_rounded, (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _AmbientSettings(),
          const SizedBox(height: 12),
          _Section(
            title: tr('Screensaver'),
            children: [
              _Row(
                title: tr('Ambient screensaver'),
                subtitle: tr('Fullscreen Ken Burns backdrop slideshow of trending titles with clock'),
                trailing: FilledButton.tonalIcon(
                  onPressed: () => Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(builder: (_) => const AmbientScreensaverPage())),
                  icon: const Icon(Icons.slideshow_rounded, size: 17),
                  label: Text(tr('Start')),
                ),
              ),
            ],
          ),
        ],
      )),
      _Part('Home', 'Cards, rows, the hero, and titles not out yet', Icons.home_outlined, (context) => const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [_HomeLookSection(), _UnreleasedSection()],
      )),
      _Part('Title pages', 'What a film or show page shows', Icons.movie_outlined, (context) => const _TitlePagesSection()),
      _Part('Player', 'What shows over the video', Icons.smart_display_outlined, (context) => _Section(
        title: tr('Player'),
        children: [
          _Row(
            title: tr('Content warning'),
            subtitle: tr("For a few seconds when a film or an episode starts: its age rating and what's in it "
                '(violence, language, nudity, drugs), top left'),
            trailing: _Toggle(AppSettings.contentWarning),
          ),
          if (_handheld) const _SidewaysRow(),
          // (a TV's is laid out for its remote: one layout)
          if (!PlatformDetector.isTV())
            _Row(
              title: tr('Player layout'),
              subtitle: tr('VyseTV: what is playing at the top, tools in words. Classic: everything at the bottom, tools as icons. Both do the same things'),
              below: _Segmented<String>(
                setting: AppSettings.playerLook,
                options: const ['stage', 'classic'],
                label: (l) => l == 'classic' ? tr('Classic') : tr('VyseTV'),
              ),
            ),
        ],
      )),
      if (PlatformDetector.isTV())
        _Part('Interface', 'Animations, frame timing and the renderer on this TV', Icons.tv_rounded, (context) => _Section(
          title: tr('Interface'),
          children: [const _LeanRow(), const _FrameTimingRow(), if (defaultTargetPlatform == TargetPlatform.android) const _RendererRow()],
        )),
      _Part('Navigation', 'The tabs in the navigation bar and their order', Icons.view_sidebar_outlined, (context) => const _Navigation()),
    ],
  );
}

/// Settings > Appearance > Home: where titles that are not out yet show (data/catalog/unreleased.dart).
class _UnreleasedSection extends StatelessWidget {
  const _UnreleasedSection();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
    valueListenable: AppSettings.unreleased,
    builder: (context, _, _) {
      final mode = Unreleased.mode;
      return _Section(
        title: tr('Not out yet'),
        children: [
          _Row(
            title: tr('Unreleased titles'),
            subtitle: mode.blurb,
            below: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: _Choice<UnreleasedMode>(
                value: mode,
                options: UnreleasedMode.values,
                label: (m) => m.label,
                onChanged: (m) => AppSettings.unreleased.set(m.name),
              ),
            ),
          ),
        ],
      );
    },
  );
}

/// Settings > Appearance > Look: what is behind the pages.
class _BackgroundRow extends StatelessWidget {
  const _BackgroundRow();

  static const _dark = [('black', 'Black'), ('0B1020', 'Midnight'), ('101418', 'Graphite'), ('0D1A14', 'Forest'), ('1A0F1E', 'Plum'), ('1C1210', 'Cocoa')];
  static const _light = [('white', 'White'), ('F3EFE6', 'Paper'), ('E8EEF7', 'Mist')];

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
    valueListenable: AppSettings.pageBack,
    builder: (context, value, _) {
      final all = [('', 'The artwork'), ..._dark, if (!PlatformDetector.isTV()) ..._light];
      final own = value.isNotEmpty && !all.any((c) => c.$1 == value);
      return _Row(
        title: tr('Background'),
        subtitle: value.isEmpty
            ? tr('The light of the artwork a page is about, blurred. Or pick one colour for every page')
            : own
                ? tr('Your own colour, #{value}, on every page', {'value': value})
                : tr('{colour}, on every page', {'colour': tr(all.firstWhere((c) => c.$1 == value).$2)}),
        below: Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final (c, name) in all) _BackSwatch(value: c, name: tr(name), on: c == value),
            _BackSwatch(value: own ? value : null, name: tr('Your own colour'), on: own, onTap: () => _own(context, value)),
            if (value.isEmpty) _Pill(tr('Customise'), () => context.findAncestorStateOfType<_ProfilePageState>()?._openPart(_Tab.appearance, 'Ambient light')),
          ],
        ),
      );
    },
  );

  Future<void> _own(BuildContext context, String now) async {
    final v = await showVyseDialog<String>(context: context, builder: (context) => _ColourDialog(start: now));
    if (v != null) unawaited(Future.microtask(() => AppSettings.pageBack.set(v)));
  }
}

class _BackSwatch extends StatelessWidget {
  const _BackSwatch({required this.value, required this.name, required this.on, this.onTap});
  final String? value;
  final String name;
  final bool on;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final v = value;
    final fill = switch (v) { null || '' => null, 'black' => Colors.black, 'white' => Colors.white, _ => Color(0xFF000000 | (int.tryParse(v, radix: 16) ?? 0)) };
    final rim = VyseColors.ink.withValues(alpha: .22);
    return Pressable(
      onTap: onTap ?? () => AppSettings.pageBack.set(v ?? ''),
      tooltip: name,
      focusRadius: 20,
      builder: (context, hovered, _) => Container(
        width: 40,
        height: 40,
        // (a line round it, or the one the page has already would be a hole)
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: fill ?? (v == '' ? null : VyseColors.ink.withValues(alpha: hovered ? .16 : .08)),
          gradient: v == '' ? const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF8E3B5E), Color(0xFF3A3A78), Color(0xFF1C5C5A)]) : null,
          border: fill == null ? null : Border.all(color: rim),
        ),
        child: on || (v == null)
            ? Icon(on ? Icons.check_rounded : Icons.colorize_rounded, size: 19, color: fill == null ? (v == '' ? Colors.white : VyseColors.text) : (fill.computeLuminance() > .3 ? Colors.black : Colors.white))
            : null,
      ),
    );
  }
}

/// A colour by its hue, its richness and its lightness. Pops its six hex digits.
class _ColourDialog extends StatefulWidget {
  const _ColourDialog({required this.start});
  final String start;

  @override
  State<_ColourDialog> createState() => _ColourDialogState();
}

class _ColourDialogState extends State<_ColourDialog> {
  late HSLColor _c = HSLColor.fromColor(switch (int.tryParse(widget.start, radix: 16)) { null => const Color(0xFF12203A), final v => Color(0xFF000000 | v) });

  String get _hex => (_c.toColor().toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();

  Widget _slider(String title, double value, double max, double step, HSLColor Function(double) to) => Row(
    children: [
      SizedBox(width: 78, child: ownText(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
      Expanded(
        child: DpadSlider(
          value: value,
          max: max,
          step: step,
          onChanged: (v) => setState(() => _c = to(v)),
          child: Slider(value: value, max: max, onChanged: (v) => setState(() => _c = to(v))),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final colour = _c.toColor();
    final words = colour.computeLuminance() > .3 ? Colors.black : Colors.white;
    return VyseAlertDialog(
      title: Text(tr('Your own colour')),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              height: 84,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: colour, borderRadius: BorderRadius.circular(20)),
              child: ownText('#$_hex', style: TextStyle(color: words, fontSize: 16, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(height: 14),
            _slider(tr('Colour'), _c.hue, 360, 10, _c.withHue),
            _slider(tr('Richness'), _c.saturation, 1, .05, _c.withSaturation),
            _slider(tr('Lightness'), _c.lightness, 1, .02, _c.withLightness),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
        FilledButton(onPressed: () => Navigator.pop(context, _hex), child: Text(tr('Use it'))),
      ],
    );
  }
}

/// Settings > Appearance > Title pages.
class _TitlePagesSection extends StatelessWidget {
  const _TitlePagesSection();

  @override
  Widget build(BuildContext context) => _Section(
    title: tr('Title pages'),
    children: [
      _Row(
        title: tr('Layout'),
        subtitle: tr('New: the artwork in a frame beside the words. Old: the artwork behind the whole page'),
        below: _Segmented<String>(
          setting: AppSettings.detailsPage,
          options: const ['new', 'old'],
          label: (l) => l == 'old' ? tr('Old') : tr('New'),
        ),
      ),
      if (TrailerFrame.offered)
        _Row(
          title: tr('Play trailers by themselves'),
          subtitle: tr('On the new page, in the frame, with no sound until you turn it on'),
          trailing: _Toggle(AppSettings.trailerAuto),
        ),
      _Row(
        title: tr('Complete franchise'),
        subtitle: tr("A film's page lists every film of its series, numbered in release order, in a Franchise tab"),
        trailing: _Toggle(AppSettings.franchise),
      ),
    ],
  );
}

/// Settings > Appearance > WebNovel reader.
class _WebNovelSection extends StatelessWidget {
  const _WebNovelSection();

  /// A −/+ stepper: a remote's way of changing a number (a slider took Left and Right, which
  /// move between controls; 2026-12-10).
  Widget _step({required double value, required double min, required double max, required double by, required String Function(double) label, required ValueChanged<double> onChanged}) {
    double to(double v) => double.parse(v.clamp(min, max).toStringAsFixed(2));
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _RoundIcon(icon: Icons.remove_rounded, onTap: value > min + 1e-6 ? () => onChanged(to(value - by)) : null),
        SizedBox(
          width: 78,
          child: ownText(label(value), textAlign: TextAlign.center, maxLines: 1, style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
        _RoundIcon(icon: Icons.add_rounded, onTap: value < max - 1e-6 ? () => onChanged(to(value + by)) : null),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<NovelReaderSettings>(
    valueListenable: NovelReaderSettings.current,
    builder: (context, s, _) {
      void save(NovelReaderSettings n) => NovelReaderSettings.save(n);
      return _Section(
        title: tr('WebNovel reader'),
        subtitle: tr('How chapters open: the page, the text and the reading controls. The reader changes them for itself too.'),
        children: [
          _Row(
            title: tr('Theme'),
            subtitle: tr('The page and the text colours'),
            below: SingleChildScrollView(
              scrollDirection: Axis.horizontal, // six themes don't fit a phone's width
              child: _Choice<NovelReaderTheme>(value: s.theme, options: NovelReaderTheme.values, label: (t) => t.label, onChanged: (t) => save(s.copyWith(theme: t))),
            ),
          ),
          _Row(
            title: tr('Font'),
            subtitle: tr("The chapters' typeface"),
            below: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: _Choice<NovelFontFamily>(value: s.fontFamily, options: NovelFontFamily.values, label: (f) => f.label, onChanged: (f) => save(s.copyWith(fontFamily: f))),
            ),
          ),
          _Row(
            title: tr('Text size'),
            subtitle: tr('How big the text is'),
            trailing: _step(value: s.fontSize, min: 13, max: 30, by: 1, label: (v) => tr('{v} px', {'v': v.round()}), onChanged: (v) => save(s.copyWith(fontSize: v))),
          ),
          _Row(
            title: tr('Line height'),
            subtitle: tr('Space between lines'),
            trailing: _step(value: s.lineHeight, min: 1.25, max: 2.25, by: .05, label: (v) => v.toStringAsFixed(2), onChanged: (v) => save(s.copyWith(lineHeight: v))),
          ),
          _Row(
            title: tr('Paragraph spacing'),
            subtitle: tr('Space between paragraphs'),
            trailing: _step(value: s.paragraphSpacing, min: 6, max: 32, by: 2, label: (v) => tr('{v} px', {'v': v.round()}), onChanged: (v) => save(s.copyWith(paragraphSpacing: v))),
          ),
          _Row(
            title: tr('Column width'),
            subtitle: tr('How wide the text runs at most'),
            trailing: _step(value: s.maxWidth, min: 540, max: 1080, by: 30, label: (v) => tr('{v} px', {'v': v.round()}), onChanged: (v) => save(s.copyWith(maxWidth: v))),
          ),
          _Row(
            title: tr('Brightness'),
            subtitle: tr('The page dimmed for reading in the dark'),
            trailing: _step(value: s.brightness, min: .35, max: 1, by: .05, label: (v) => '${(v * 100).round()}%', onChanged: (v) => save(s.copyWith(brightness: v))),
          ),
          _Row(
            title: tr('Justify text'),
            subtitle: tr('Paragraphs straight on both sides'),
            trailing: _Switch(value: s.justifyText, onChanged: (v) => save(s.copyWith(justifyText: v))),
          ),
          _Row(
            title: tr('Tap the edges to scroll'),
            subtitle: tr('A tap on the left or right margin moves a page; in the middle it shows the controls'),
            trailing: _Switch(value: s.tapToScroll, onChanged: (v) => save(s.copyWith(tapToScroll: v))),
          ),
          _Row(
            title: tr('Smooth page turns'),
            subtitle: tr('A page glides into place instead of jumping'),
            trailing: _Switch(value: s.pageTurnAnimation, onChanged: (v) => save(s.copyWith(pageTurnAnimation: v))),
          ),
          if (PlatformDetector.isMobile(context))
            _Row(
              title: tr('Volume buttons turn pages'),
              subtitle: tr('Volume up and down move a page'),
              trailing: _Switch(value: s.volumeKeyTurn, onChanged: (v) => save(s.copyWith(volumeKeyTurn: v))),
            ),
          _Row(
            title: tr('Auto-scroll speed'),
            subtitle: tr('How fast the page moves by itself'),
            trailing: _step(value: s.autoScrollSpeed, min: 10, max: 120, by: 5, label: (v) => tr('{v} px/s', {'v': v.round()}), onChanged: (v) => save(s.copyWith(autoScrollSpeed: v))),
          ),
          _Row(
            title: tr('Keep the screen on'),
            subtitle: tr("The screen doesn't go to sleep while you read"),
            trailing: _Switch(value: s.keepScreenAwake, onChanged: (v) => save(s.copyWith(keepScreenAwake: v))),
          ),
          _Row(
            title: tr('Progress bar'),
            subtitle: tr("A thin line along the bottom: how far into the chapter you are"),
            trailing: _Switch(value: s.showProgressBar, onChanged: (v) => save(s.copyWith(showProgressBar: v))),
          ),
          _Row(
            title: tr('Back to the defaults'),
            subtitle: tr('Every choice above as it first was'),
            trailing: _SmallButton(label: tr('Reset'), icon: Icons.restart_alt_rounded, onTap: NovelReaderSettings.reset),
          ),
        ],
      );
    },
  );
}

/// Settings > Playback > Controllers: game controllers drive the app as a remote does
/// (dpad/gamepad.dart).
class _ControllersSection extends StatelessWidget {
  const _ControllersSection();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String?>(
    valueListenable: Gamepad.instance.connected,
    builder: (context, name, _) => _Section(
      title: tr('Controllers'),
      children: [
        _Row(
          title: tr('Game controllers'),
          subtitle: [
            if (name != null) tr('{name} connected.', {'name': name}),
            tr('A or Cross selects, B or Circle goes back, X or Square opens the menu, '
              'Y or Start plays and pauses, the bumpers skip episodes and the triggers seek'),
          ].join(' '),
          trailing: _Toggle(AppSettings.gamepad),
        ),
      ],
    ),
  );
}

/// Settings > Appearance: how Home lays out its rows (screens/home/home_look.dart). Home follows
/// at once.
class _HomeLookSection extends StatelessWidget {
  const _HomeLookSection();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: HomeLook.changes,
    builder: (context, _) {
      final cards = HomeLook.cards;
      return _Section(
        title: tr('Home'),
        subtitle: tr('How Home lays out its rows of films and shows.'),
        children: [
          _Row(
            title: tr('Cards'),
            subtitle: cards.blurb,
            below: SingleChildScrollView(
              scrollDirection: Axis.horizontal, // four options don't fit a phone's width
              child: _Choice<HomeCards>(
                value: cards,
                options: HomeCards.values,
                label: (c) => c.label,
                onChanged: (c) => AppSettings.homeCards.set(c.name),
              ),
            ),
          ),
          _Row(
            title: tr('Card size'),
            subtitle: tr('Larger reads better from across the room; smaller fits more on the screen'),
            below: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: _Choice<HomeCardSize>(
                value: HomeLook.size,
                options: HomeCardSize.values,
                label: (s) => s.label,
                onChanged: (s) => AppSettings.homeCardSize.set(s.name),
              ),
            ),
          ),
          _Row(
            title: tr('Hero carousel'),
            subtitle: tr('The big slideshow of featured titles at the top. Off: Home is only rows'),
            trailing: _Toggle(AppSettings.homeHero),
          ),
          _Row(
            title: tr('Genre and collection cards'),
            subtitle: tr("Explore genres, and each addon's More from cards. Off: they're still in Discover"),
            trailing: _Toggle(AppSettings.homeCategories),
          ),
          _Row(
            title: tr('Continue watching by kind'),
            subtitle: tr('A row each for films, series and anime'),
            trailing: _Toggle(AppSettings.homeContinueKinds),
          ),
          // (each shows once there is something of its kind with rows on Home)
          if (Addons.list.value.any((a) => !a.builtIn && !a.plugins && a.catalogs.isNotEmpty))
            _Row(
              title: tr('Addon rows'),
              subtitle: tr("Your Stremio addons' catalogs as rows on Home. Off: Home leaves them out; they're still in Discover"),
              trailing: _Toggle(AppSettings.homeAddonRows),
            ),
          if (Addons.list.value.any((a) => a.plugins && a.catalogs.isNotEmpty))
            _Row(
              title: tr('Plugin rows'),
              subtitle: tr("Your plugin repositories' catalogs as rows on Home. Off: Home leaves them out; they're still in Discover"),
              trailing: _Toggle(AppSettings.homePluginRows),
            ),
          _Row(
            title: tr('On backdrop cards'),
            subtitle: tr("The title's logo art, or its name in plain letters"),
            trailing: _Choice<bool>(
              value: HomeLook.logos,
              options: const [true, false],
              label: (v) => v ? tr('Logo') : tr('Name'),
              onChanged: AppSettings.homeLogos.set,
            ),
          ),
          _Row(
            title: tr('Names under posters'),
            subtitle: tr("The title and its year under every poster: Home, Discover, Movies, TV Shows, Anime, My List and a title's rows. On a TV they're always there"),
            trailing: _Toggle(AppSettings.homeNames),
          ),
        ],
      );
    },
  );
}

/// A phone or tablet (not a TV, not a computer): where the screen can be turned.
bool get _handheld => (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS) && !PlatformDetector.isTV();

/// Settings → Appearance, on a phone or tablet: the player opens sideways, or goes the way the
/// device is held.
class _SidewaysRow extends StatelessWidget {
  const _SidewaysRow();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: AppSettings.playSideways,
    builder: (context, on, _) => _Row(
      title: tr('Play videos sideways'),
      subtitle: tr('The player turns the screen sideways by itself. Off: it follows how you hold your phone'),
      trailing: _Switch(value: on, onChanged: AppSettings.playSideways.set),
    ),
  );
}

/// Settings → Playback, on a phone, tablet or Mac: a playing video goes into a small window
/// by itself when you leave it (mpv/extras/pip.dart), or not.
class _AutoPipRow extends StatelessWidget {
  const _AutoPipRow();

  static bool get offered =>
      !kIsWeb &&
      !PlatformDetector.isTV() &&
      (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.macOS);

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: AppSettings.autoPip,
    builder: (context, on, _) => _Row(
      title: tr('Picture-in-picture when you leave'),
      subtitle: defaultTargetPlatform == TargetPlatform.macOS
          ? tr("A playing video carries on in a small window when VyseTV's window is covered, minimised or hidden. "
                'Off: it stays where it is')
          : tr('A playing video carries on in a small window when you go to the home screen. Off: it stays in the app'),
      trailing: _Switch(value: on, onChanged: AppSettings.autoPip.set),
    ),
  );
}

/// Settings → Playback, on Android TV / Google TV: publish in-progress titles and next episodes
/// to the launcher's Watch Next row (data/playback/watch_next.dart).
class _WatchNextRow extends StatelessWidget {
  const _WatchNextRow();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: AppSettings.androidTvWatchNext,
    builder: (context, on, _) => _Row(
      title: tr('Android TV Watch Next'),
      subtitle: tr("Show in-progress titles and next episodes in your TV launcher's Watch Next row. Turning this off clears VyseTV's cards"),
      trailing: _Switch(value: on, onChanged: AppSettings.androidTvWatchNext.set),
    ),
  );
}

/// Settings → Appearance, on a TV: the lean way of drawing (core/lean.dart), on or off.
class _LeanRow extends StatelessWidget {
  const _LeanRow();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: Lean.changes,
    builder: (context, on, _) => _Row(
      title: tr('Lighter interface'),
      subtitle: tr('Fewer animations and effects, so VyseTV stays quick on this TV. Switch it off for the full look if your TV keeps up'),
      trailing: _Switch(value: on, onChanged: Lean.choose),
    ),
  );
}

/// Settings → Appearance, on a TV: Flutter's frame graphs and a line of what the app runs with,
/// over every page (core/frame_timing.dart), for a tester to photograph.
class _FrameTimingRow extends StatelessWidget {
  const _FrameTimingRow();

  @override
  Widget build(BuildContext context) => _Row(
    title: tr('Show frame timing'),
    subtitle: tr('Graphs of how long each frame takes to draw, over every page, with the renderer, the picture memory in use and the screen size. For testing: a photo of it shows how this TV copes'),
    trailing: _Toggle(AppSettings.frameTiming),
  );
}

/// Settings → Appearance, on an Android TV: what draws VyseTV, Skia or Impeller, picked here or
/// by the app for this TV (RendererChoice in FlutterRendererPolicy.kt). It applies at the next
/// start; a pick the TV can't start with is dropped by itself after two tries.
class _RendererRow extends StatelessWidget {
  const _RendererRow();

  static String _label(String v) => switch (v) {
    'skia' => 'Skia',
    'impeller' => 'Impeller',
    _ => tr('Automatic'),
  };

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
    valueListenable: AppSettings.renderer,
    builder: (context, chosen, _) {
      final auto = DevicePerformance.rendererAutomatic, now = DevicePerformance.renderer;
      return _Row(
        title: tr('Renderer'),
        subtitle: [
          tr('What draws VyseTV. One can be quicker than the other on a given TV: compare them with the frame timing.'),
          auto == null ? tr('Automatic picks for this TV.') : tr('Automatic picks for this TV ({name} here).', {'name': auto}),
          now == null ? tr('A change applies the next time VyseTV starts') : tr('A change applies the next time VyseTV starts; {name} draws it now', {'name': now}),
        ].join(' '),
        below: _Choice<String>(
          value: const ['skia', 'impeller'].contains(chosen) ? chosen : '',
          options: const ['', 'skia', 'impeller'],
          label: _label,
          onChanged: AppSettings.renderer.set,
        ),
      );
    },
  );
}

/// Settings → Appearance: the navbar's sections in your order, each with a switch. Drag a row by
/// its handle or use the arrows; the rail and the phone's bar follow at once (the shell listens
/// to [NavLayout.changes]). Profile and settings aren't in the list: they can't be hidden.
class _Navigation extends StatelessWidget {
  const _Navigation();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([NavLayout.changes, AppSettings.phoneNav]),
    builder: (context, _) {
      final list = NavLayout.all;
      final more = AppSettings.phoneNav.value == 'more';
      final shown = NavLayout.visible;
      void move(int from, int to) {
        final next = [...list];
        next.insert(to, next.removeAt(from));
        NavLayout.setOrder(next);
      }

      return _Section(
        title: tr('Navigation'),
        subtitle: '${more ? tr('The sections in the navbar, in order: top to bottom on the rail; on a phone, the first three in the bar and the rest under More.') : tr('The sections in the navbar, in order: top to bottom on the rail; on a phone, left to right in a bar that slides.')} ${tr('Drag a row or use the arrows to move it; switch one off to hide it. VyseTV opens on the first one showing, and Back returns to it. Profile and settings are always there.')}',
        children: [
          // a phone's bar: every section sliding sideways, or the first few and More
          if (!PlatformDetector.isTV())
            _Row(
              title: tr('Phone navbar'),
              subtitle: more ? tr('The first sections, and the rest behind More') : tr('Every section, in a bar you slide sideways'),
              below: _Segmented<String>(
                setting: AppSettings.phoneNav,
                options: const ['slide', 'more'],
                label: (v) => v == 'more' ? tr('More button') : tr('Sliding'),
              ),
            ),
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: list.length,
            // ignore: deprecated_member_use
            onReorder: reorderTo(move),
            proxyDecorator: (child, _, _) => Material(
              color: Colors.transparent,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: VyseColors.surfaceHi,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: child,
              ),
            ),
            itemBuilder: (context, i) {
              final on = shown.contains(list[i]);
              return _NavRow(
                key: ValueKey(list[i].id),
                item: list[i],
                index: i,
                count: list.length,
                on: on,
                first: list[i] == shown.first,
                // the last one showing stays: an empty navbar leads nowhere
                locked: on && shown.length == 1,
                onMove: (d) => move(i, i + d),
              );
            },
          ),
          _Row(
            title: tr('Default order'),
            subtitle: tr('Home first and every section showing'),
            trailing: _SmallButton(label: tr('Reset'), icon: Icons.restart_alt_rounded, onTap: NavLayout.reset),
          ),
        ],
      );
    },
  );
}

class _NavRow extends StatelessWidget {
  const _NavRow({
    super.key,
    required this.item,
    required this.index,
    required this.count,
    required this.on,
    required this.first,
    required this.locked,
    required this.onMove,
  });
  final NavItem item;
  final int index;
  final int count;
  final bool on;

  /// The first one showing: where the app opens and where Back ends up.
  final bool first;

  /// The only one showing: its switch stays on.
  final bool locked;
  final ValueChanged<int> onMove;

  @override
  Widget build(BuildContext context) {
    final accent = accentOf(context);
    final phone = Layout.isPhone(context);
    final handle = ReorderableDragStartListener(
      index: index,
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: Padding(
          padding: EdgeInsetsDirectional.only(end: 10),
          child: Icon(Icons.drag_indicator_rounded, size: 20, color: VyseColors.textFaint),
        ),
      ),
    );
    final tint = on ? accent : VyseColors.textFaint;
    final badge = AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: Look.box(
        borderRadius: BorderRadius.circular(13),
        color: on ? accent.withValues(alpha: .16) : VyseColors.ink.withValues(alpha: .06),
      ),
      child: item.glyph != null
          ? Text(item.glyph!, style: TextStyle(fontSize: 16, height: 1, fontWeight: FontWeight.w700, color: tint))
          : Icon(on ? item.activeIcon : item.icon, size: 18, color: tint),
    );
    final info = Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ownText(item.label, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: on ? VyseColors.text : VyseColors.textDim)),
        if (first) _Kind(tr('Opens first'), Icons.flag_rounded),
        if (!on) _Kind(tr('Hidden'), Icons.visibility_off_outlined),
      ],
    );
    final controls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _IconAction(icon: Icons.arrow_upward_rounded, tooltip: tr('Move up'), onTap: index == 0 ? null : () => onMove(-1)),
        _IconAction(icon: Icons.arrow_downward_rounded, tooltip: tr('Move down'), onTap: index == count - 1 ? null : () => onMove(1)),
        const SizedBox(width: 8),
        Tooltip(
          message: locked ? tr('At least one section stays on') : (on ? tr('Hide this section') : tr('Show this section')),
          child: _Switch(value: on, onChanged: (v) => NavLayout.setOn(item, v)),
        ),
      ],
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (index > 0) Divider(height: 1, thickness: 1, color: VyseColors.stroke),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: phone
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [handle, badge, const SizedBox(width: 14), Expanded(child: info)]),
                    const SizedBox(height: 6),
                    Align(alignment: AlignmentDirectional.centerEnd, child: controls),
                  ],
                )
              : Row(children: [handle, badge, const SizedBox(width: 16), Expanded(child: info), const SizedBox(width: 16), controls]),
        ),
      ],
    );
  }
}

/// Settings > Appearance > Language: the device's, or any language there is a file for in
/// assets/lang, each under its own name. Applies at once.
class _LanguageSection extends StatefulWidget {
  const _LanguageSection();
  @override
  State<_LanguageSection> createState() => _LanguageSectionState();
}

class _LanguageSectionState extends State<_LanguageSection> {
  @override
  void initState() {
    super.initState();
    unawaited(Lang.findNames());
  }

  @override
  Widget build(BuildContext context) => _Section(
    title: tr('Language'),
    children: [
      ValueListenableBuilder<List<AppLanguage>>(
        valueListenable: Lang.languages,
        builder: (context, languages, _) => _Row(
          title: tr('Interface language'),
          subtitle: tr("Menus, buttons and settings. Titles, descriptions and source names stay as they come"),
          trailing: _Dropdown<String>(
            setting: AppSettings.language,
            options: ['', for (final l in languages) l.code],
            label: (code) => languages.where((l) => l.code == code).firstOrNull?.name ?? tr('System default'),
          ),
        ),
      ),
    ],
  );
}

/// Settings > Appearance > Interface size: the whole interface bigger or smaller, like a zoom
/// (on this device only).
class _ScaleRow extends StatelessWidget {
  const _ScaleRow();

  static const _sizes = [75, 85, 100, 115, 130, 150];

  @override
  Widget build(BuildContext context) => _Row(
    title: tr('Interface size'),
    subtitle: tr('Everything bigger or smaller, on this device. Smaller fits more on the screen; bigger reads better from across the room'),
    below: SingleChildScrollView(
      scrollDirection: Axis.horizontal, // six options don't fit a phone's width
      child: _Segmented<int>(
        setting: AppSettings.uiScale,
        options: _sizes,
        label: (s) => '$s%',
      ),
    ),
  );
}

class _ThemeCard extends StatelessWidget {
  const _ThemeCard({required this.theme, required this.selected, required this.onTap});
  final AppTheme theme;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      padding: const EdgeInsets.all(14),
      decoration: Look.box(
        color: selected ? Look.fillStrong : Look.fillFor(hovered),
        borderRadius: BorderRadius.circular(Look.panel),
      ),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: theme.swatch,
            ),
            child: selected ? Icon(Icons.check_rounded, size: 20, color: theme.swatch.computeLuminance() > .5 ? Colors.black : Colors.white) : null,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ownText(theme.name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                const SizedBox(height: 3),
                ownText(
                  theme.about,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: VyseColors.textDim),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _PlaybackTab extends StatelessWidget {
  const _PlaybackTab({this.open});
  final ({String? part, int n})? open;

  static const _qualities = ['auto', 'best', '2160', '1080', '720', '480'];

  static String _quality(String q) => switch (q) {
    'best' => tr('Best there is'),
    '2160' => '4K',
    'auto' => tr('Automatic'),
    _ => '${q}p',
  };

  @override
  Widget build(BuildContext context) => _Parts(
    tab: 'Playback',
    open: open,
    parts: [
      _Part('Player', 'The engine, streaming mode, picture-in-picture and brightness', Icons.play_circle_outline_rounded, (context) => _Section(
        title: tr('Player'),
        children: [
          if (PlayerEngine.offered) const _EngineRow(),
          if (_AutoPipRow.offered) const _AutoPipRow(),
          if (playersCanMinimize)
            _Row(
              title: tr('Open videos in separate window'),
              subtitle: tr('Launch movies and episodes in a separate VyseTV Player window on desktop or separate app task on Android so you can browse freely (off on TVs)'),
              trailing: _Toggle(AppSettings.openInPopup),
            ),
          if (WatchNext.offered) const _WatchNextRow(),
          if (!kIsWeb && !LinuxTv.isTv) ...[
            _Row(
              title: tr('Prefer external player'),
              subtitle: tr('Open streams directly in VLC, MPC-HC, PotPlayer or your device player and keep VyseTV paused'),
              trailing: _Toggle(AppSettings.preferExternalPlayer),
            ),
            ValueListenableBuilder<String>(
              valueListenable: AppSettings.externalPlayerName,
              builder: (context, picked, _) => _Row(
                title: tr('External player app'),
                subtitle: picked.isEmpty ? tr('Automatic (first available app on this device)') : tr('Prefers {picked} when available', {'picked': tr(picked)}),
                trailing: _Dropdown<String>(
                  setting: AppSettings.externalPlayerName,
                  options: ['', 'VLC', 'MPC-HC', 'MPC-BE', 'PotPlayer', 'Infuse', 'Another app'],
                  label: (v) => v.isEmpty ? tr('Automatic') : tr(v),
                ),
              ),
            ),
          ],
          // (a Samsung TV: what it can't play as it is goes through the converter in the app)
          if (TizenTv.isTv)
            _Row(
              title: tr('Convert films for the TV'),
              subtitle: tr("Film files play the way this TV plays best. Sound it can't play (DTS, TrueHD) becomes Dolby Digital. "
                  'Off: files go to the TV as they are'),
              trailing: _Toggle(AppSettings.tvConverter),
            ),
          _Row(
            title: tr('Streaming mode'),
            subtitle: tr("On: videos play right away from VyseTV's servers. Off: pick a source from your addons first"),
            trailing: _Toggle(AppSettings.streamingMode),
          ),
          _Row(
            title: tr('Autoplay the best source'),
            subtitle: tr('With streaming mode off: the Next episode button plays the best match from your addons. '
                'Nothing starts by itself, and opening a title still shows its sources first. '
                'What counts as best is yours to set: Autoplay order'),
            trailing: _Toggle(AppSettings.autoplayBest),
          ),
          _Row(
            title: tr('Auto-swap stalled sources'),
            subtitle: tr('Move on to the next source automatically when a stream fails to start or stalls while loading'),
            trailing: _Toggle(AppSettings.autoSourceSwap),
          ),
          _Row(
            title: tr('Keep awake while paused / idle'),
            subtitle: tr('Prevent the screen from sleeping while playback is paused or browsing the app'),
            trailing: _Toggle(AppSettings.keepAwakeIdle),
          ),
          _Row(
            title: tr('Hide CAM / TS copies'),
            subtitle: tr('Hide camera and telesync releases from addon source lists and autoplay'),
            trailing: _Toggle(AppSettings.hideCamStreams),
          ),
          _Row(
            title: tr('Hide suspicious / stub streams'),
            subtitle: tr('Filter tiny or implausibly small releases using Harbor size floors'),
            trailing: _Toggle(AppSettings.hideSuspiciousStreams),
          ),
          _Row(
            title: tr('P2P streaming'),
            subtitle: tr('Play torrent sources. You connect directly to other people, who can see your IP address'),
            trailing: _Toggle(AppSettings.p2pStreaming),
          ),
          ValueListenableBuilder<int>(
            valueListenable: AppSettings.videoBrightness,
            builder: (context, b, _) => _Row(
              title: tr('Brightness'),
              subtitle: b == 100
                  ? tr('The picture as it comes. Brighter helps dark films, dimmer helps at night. On this device')
                  : tr('The picture at {b}%. Also in the player: [ dimmer, ] brighter, \\ as it comes', {'b': b}),
              below: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: _Segmented<int>(setting: AppSettings.videoBrightness, options: const [70, 85, 100, 115, 130, 160, 200], label: (v) => '$v%'),
              ),
            ),
          ),
          const _RecentPlaybacksRow(),
        ],
      )),
      _Part('Quality and sound', 'The quality a video starts in, and its language', Icons.high_quality_outlined, (context) => _Section(
        title: tr('Quality and sound'),
        children: [
          ValueListenableBuilder<String>(
            valueListenable: AppSettings.preferredQuality,
            builder: (context, q, _) => _Row(
              title: tr('Preferred quality'),
              subtitle: switch (q) {
                'auto' => tr('Each source starts where it plays best (most on 1080p). The player\'s Quality menu changes it'),
                'best' => askAllSourcesAtOnce
                    ? tr('The highest there is, 4K when a source has it. Links are gathered for a few seconds and the best of them plays')
                    : tr('The highest a source has, 4K when there is one'),
                _ => askAllSourcesAtOnce
                    ? tr('{quality} when a source has it, or the nearest below. Links are gathered for a few seconds and the nearest plays', {'quality': _quality(q)})
                    : tr('{quality} when a source has it, or the nearest below', {'quality': _quality(q)}),
              },
              trailing: _Dropdown<String>(setting: AppSettings.preferredQuality, options: _qualities, label: _quality),
            ),
          ),
          if (playersHaveVolume)
            ValueListenableBuilder<int>(
              valueListenable: AppSettings.defaultVolume,
              builder: (context, v, _) => _Row(
                title: tr('Default volume'),
                subtitle: tr('Volume videos start at on this device ({v}%)', {'v': v}),
                below: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: _Segmented<int>(setting: AppSettings.defaultVolume, options: const [50, 75, 80, 100], label: (n) => '$n%'),
                ),
              ),
            ),
          _Row(
            title: tr('Audio language'),
            subtitle: tr("The sound a video starts in when it has several. If it doesn't have that language, its own default plays"),
            trailing: _Dropdown<String>(
              setting: AppSettings.audioLanguage,
              options: const ['', ...subtitleLanguages],
              label: (l) => l.isEmpty ? tr("The video's own") : tr(l),
            ),
          ),
          // (only with a language picked: with "The video's own" there is nothing to look for)
          ValueListenableBuilder<String>(
            valueListenable: AppSettings.audioLanguage,
            builder: (context, l, _) => l.isEmpty
                ? const SizedBox.shrink()
                : _Row(
                    title: tr('Servers in {l} first', {'l': l}),
                    subtitle: tr("When a title isn't in {l} already, the servers that say they're in it (a dubbed server, a {l} link) are tried before the rest", {'l': l}),
                    trailing: _Toggle(AppSettings.audioServers),
                  ),
          ),
        ],
      )),
      _Part('Subtitles', 'The language they start in, how they look, and their timing', Icons.closed_caption_outlined, (context) => const _SubtitlesTab()),
      // (an LG or Samsung TV's own player decides this itself)
      if (!LinuxTv.isTv && !TizenTv.isTv) _Part('Buffering', 'How much of a video loads ahead', Icons.downloading_rounded, (context) => const _BufferSection()),
      _Part('Episodes', 'Next episode, its countdown, skip buttons and seeking', Icons.video_library_outlined, (context) => _Section(
        title: tr('Episodes'),
        children: [
          _Row(title: tr('Auto next episode'), subtitle: tr('Play the next episode when one ends'), trailing: _Toggle(AppSettings.autoNext)),
          ValueListenableBuilder<int>(
            valueListenable: AppSettings.autoNextSeconds,
            builder: (context, s, _) => _Row(
              title: tr('Next episode countdown'),
              subtitle: tr('The next episode starts {s}s after the card comes up', {'s': s}),
              below: _Segmented<int>(setting: AppSettings.autoNextSeconds, options: const [5, 10, 15, 30, 60], label: (v) => tr('{n}s', {'n': v})),
            ),
          ),
          ValueListenableBuilder(
            valueListenable: AppSettings.seekSeconds,
            builder: (context, s, _) => _Row(
              title: tr('Seek amount'),
              subtitle: tr('{s}s per skip (← → in the player)', {'s': s}),
              below: _Segmented<int>(setting: AppSettings.seekSeconds, options: const [5, 10, 15, 30], label: (v) => tr('{n}s', {'n': v})),
            ),
          ),
          const _SkipButtons(),
        ],
      )),
      _Part('Autoplay order', 'What counts as the best source for the Next episode button', Icons.format_list_numbered_rounded, (context) => const _AutoplayOrder()),
      _Part('Controllers', 'Xbox, PlayStation and other game controllers', Icons.sports_esports_outlined, (context) => const _ControllersSection()),
      if (Torrents.supported) _Part('Torrents', 'The torrent engine and its limits', Icons.swap_vert_rounded, (context) => const _TorrentSection()),
      if (!AppSettings.disableLiveTvSources.value) _Part('Live TV', 'The 12-hour or 24-hour clock', Icons.live_tv_rounded, (context) => const _LiveTvSection()),
      _Part('Network', 'Encrypted DNS', Icons.lan_outlined, (context) => const _NetworkSection()),
      if (NavLayout.downloadsHere && DownloadFolder.changeable)
        _Part('Downloads', 'The folder or drive new downloads go in', Icons.download_outlined, (context) => const _DownloadsSection()),
    ],
  );
}

/// Settings → Playback → Buffering: how much of a video loads ahead (playback/player_buffer.dart).
class _BufferSection extends StatelessWidget {
  const _BufferSection();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([AppSettings.bufferSize, AppSettings.bufferWait, PlayerEngine.changes]),
    builder: (context, _) => _Section(
      title: tr('Buffering'),
      children: [
        _Row(
          title: tr('Load ahead'),
          subtitle: tr('{note}. Applies from the next video', {'note': PlayerBuffer.note(PlayerBuffer.size)}),
          below: _Choice<String>(value: PlayerBuffer.size, options: PlayerBuffer.sizes, label: PlayerBuffer.label, onChanged: AppSettings.bufferSize.set),
        ),
        // (Media3 has its own)
        if (!PlayerEngine.isMedia3)
          _Row(
            title: tr('After a stop to load'),
            subtitle: tr('How much has to be loaded before the video goes on. More means longer stops, but fewer of them'),
            below: _Choice<int>(value: PlayerBuffer.wait, options: PlayerBuffer.waits, label: PlayerBuffer.waitLabel, onChanged: AppSettings.bufferWait.set),
          ),
      ],
    ),
  );
}

/// Settings → Playback → Downloads: where new downloads go on this device (a tester's ask,
/// 2026-12-10). A computer picks a folder with Windows' own picker; an Android phone or TV picks
/// a drive, a USB drive or memory card while one is plugged in. What was downloaded before
/// stays where it went.
class _DownloadsSection extends StatefulWidget {
  const _DownloadsSection();

  @override
  State<_DownloadsSection> createState() => _DownloadsSectionState();
}

class _DownloadsSectionState extends State<_DownloadsSection> {
  Future<List<DownloadDrive>>? _drives = DownloadFolder.drives ? DownloadFolder.androidDrives() : null;
  String? _inUse; // the folder new downloads go in now
  bool _reachable = true; // the one picked can be written to

  @override
  void initState() {
    super.initState();
    AppSettings.downloadFolder.addListener(_changed);
    _changed();
  }

  @override
  void dispose() {
    AppSettings.downloadFolder.removeListener(_changed);
    super.dispose();
  }

  Future<void> _changed() async {
    final want = AppSettings.downloadFolder.value;
    final ok = await Downloads.reachable(want);
    final root = await Downloads.instance.root();
    if (mounted) {
      setState(() {
        _reachable = ok;
        _inUse = root.path;
      });
    }
  }

  void _said(String text, IconData icon) => showToast(context, ownText(text, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: icon);

  Future<void> _pick() async {
    final picked = await DownloadFolder.pick(start: _inUse);
    if (picked == null || !mounted) return;
    if (!await Downloads.reachable(picked)) {
      if (mounted) _said(tr("VyseTV can't save to that folder. Pick another one"), Icons.block_rounded);
      return;
    }
    DownloadFolder.use(picked);
    if (mounted) _said(tr('New downloads go to {picked}', {'picked': picked}), Icons.check_circle_rounded);
  }

  @override
  Widget build(BuildContext context) {
    final chosen = AppSettings.downloadFolder.value;
    final note = ownText(
      DownloadFolder.drives
          ? tr("What was downloaded before stays where it went. A drive keeps VyseTV's downloads in its own VyseTV folder, which Android removes if VyseTV is uninstalled")
          : tr('What was downloaded before stays where it went.'),
      style: TextStyle(fontSize: 12.5, color: VyseColors.textFaint, height: 1.4),
    );
    return _Section(
      title: tr('Downloads'),
      children: [
        _Row(
          title: tr('Ask when downloaded'),
          subtitle: tr('When a downloaded movie or episode is played, ask for the local file or a new stream'),
          trailing: _Toggle(AppSettings.askWhenDownloaded),
        ),
        if (DownloadFolder.picks)
          _Row(
            title: tr('Folder'),
            subtitle: [
              _inUse ?? '…',
              if (chosen.isEmpty) tr('(the usual one)'),
              if (!_reachable) tr("· the folder you picked can't be reached now, so the usual one is used"),
            ].join(' '),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (chosen.isNotEmpty) ...[
                  _SmallButton(label: tr('Usual folder'), icon: Icons.undo_rounded, onTap: () => DownloadFolder.use('')),
                  const SizedBox(width: 8),
                ],
                _SmallButton(label: tr('Change'), icon: Icons.folder_open_rounded, primary: true, onTap: _pick),
              ],
            ),
            below: note,
          ),
        if (DownloadFolder.drives)
          FutureBuilder<List<DownloadDrive>>(
            future: _drives,
            builder: (context, snap) {
              final drives = snap.data ?? const <DownloadDrive>[];
              final known = drives.any((d) => d.path == chosen);
              return _Row(
                title: tr('Drive'),
                subtitle: !_reachable || (chosen.isNotEmpty && snap.hasData && !known)
                    ? tr("The drive you picked isn't plugged in, so downloads go on this device until it's back")
                    : drives.length > 1
                    ? tr('Where new downloads go')
                    : tr('Plug in a USB drive or put in a memory card to save downloads on it'),
                trailing: _SmallButton(
                  label: tr('Look again'),
                  icon: Icons.refresh_rounded,
                  onTap: () => setState(() => _drives = DownloadFolder.androidDrives()),
                ),
                below: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (drives.length > 1)
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: _Choice<String>(
                          value: chosen,
                          options: [for (final d in drives) d.path],
                          label: (p) => drives.firstWhere((d) => d.path == p).label,
                          onChanged: DownloadFolder.use,
                        ),
                      ),
                    if (drives.length > 1) const SizedBox(height: 12),
                    note,
                  ],
                ),
              );
            },
          ),
        _Row(
          title: tr('Wi-Fi only'),
          subtitle: tr('Pause queued downloads when using mobile data'),
          trailing: _Toggle(AppSettings.downloadOnlyWifi),
        ),
        _Row(
          title: tr('Download notifications'),
          subtitle: tr('Show progress and completion alerts'),
          trailing: _Toggle(AppSettings.downloadNotifications),
        ),
        ListenableBuilder(
          listenable: AppSettings.downloadSpeedLimitKbps,
          builder: (context, _) => _Row(
            title: tr('Speed limit'),
            subtitle: tr('Cap total download speed across active tasks'),
            below: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: _Choice<int>(
                value: AppSettings.downloadSpeedLimitKbps.value,
                options: const [0, 512, 1024, 2048, 5120, 10240],
                label: (v) => v == 0 ? tr('Unlimited') : (v < 1024 ? '$v KB/s' : '${v ~/ 1024} MB/s'),
                onChanged: AppSettings.downloadSpeedLimitKbps.set,
              ),
            ),
          ),
        ),
        ListenableBuilder(
          listenable: AppSettings.downloadHeavySlots,
          builder: (context, _) => _Row(
            title: tr('Video download slots'),
            subtitle: tr('How many videos or torrents run at once'),
            below: _Choice<int>(
              value: AppSettings.downloadHeavySlots.value,
              options: const [1, 2, 3, 4],
              label: (v) => '$v',
              onChanged: AppSettings.downloadHeavySlots.set,
            ),
          ),
        ),
        ListenableBuilder(
          listenable: AppSettings.downloadLightSlots,
          builder: (context, _) => _Row(
            title: tr('Chapter & song slots'),
            subtitle: tr('How many manga, novel, song, or audiobook tasks run at once'),
            below: _Choice<int>(
              value: AppSettings.downloadLightSlots.value,
              options: const [1, 2, 4, 6, 8],
              label: (v) => '$v',
              onChanged: AppSettings.downloadLightSlots.set,
            ),
          ),
        ),
        ListenableBuilder(
          listenable: AppSettings.downloadVideoConnections,
          builder: (context, _) => _Row(
            title: tr('Video parallel connections'),
            subtitle: tr('Split direct HTTP video downloads across multiple Range requests'),
            below: _Choice<int>(
              value: AppSettings.downloadVideoConnections.value,
              options: const [1, 2, 4, 6, 8],
              label: (v) => '$v',
              onChanged: AppSettings.downloadVideoConnections.set,
            ),
          ),
        ),
        _Row(
          title: tr('Resumable video downloads'),
          subtitle: tr('Keep partial files and resume with HTTP Range headers'),
          trailing: _Toggle(AppSettings.downloadResumableVideo),
        ),
        ListenableBuilder(
          listenable: AppSettings.downloadPageConcurrency,
          builder: (context, _) => _Row(
            title: tr('Manga page concurrency'),
            subtitle: tr('Parallel page downloads per chapter'),
            below: _Choice<int>(
              value: AppSettings.downloadPageConcurrency.value,
              options: const [1, 2, 4, 6, 8],
              label: (v) => '$v',
              onChanged: AppSettings.downloadPageConcurrency.set,
            ),
          ),
        ),
        _Row(
          title: tr('Save manga as CBZ'),
          subtitle: tr('Pack each finished chapter into a portable .cbz archive with ComicInfo.xml'),
          trailing: _Toggle(AppSettings.saveMangaAsCbz),
        ),
        _Row(
          title: tr('Split tall manga images'),
          subtitle: tr('Slice very tall webtoon strips into smaller PNG segments'),
          trailing: _Toggle(AppSettings.splitTallMangaImages),
        ),
        ListenableBuilder(
          listenable: AppSettings.downloadHlsConcurrency,
          builder: (context, _) => _Row(
            title: tr('HLS segment concurrency'),
            subtitle: tr('Parallel segment workers for HLS streams'),
            below: _Choice<int>(
              value: AppSettings.downloadHlsConcurrency.value,
              options: const [1, 2, 4, 6, 8],
              label: (v) => '$v',
              onChanged: AppSettings.downloadHlsConcurrency.set,
            ),
          ),
        ),
        ListenableBuilder(
          listenable: AppSettings.novelDownloadFormat,
          builder: (context, _) => _Row(
            title: tr('Novel download format'),
            subtitle: tr('File format written for saved novel chapters'),
            below: _Choice<String>(
              value: AppSettings.novelDownloadFormat.value,
              options: const ['html', 'txt', 'md'],
              label: (v) => v == 'txt' ? 'TXT' : v == 'md' ? 'Markdown' : 'HTML',
              onChanged: AppSettings.novelDownloadFormat.set,
            ),
          ),
        ),
        _Row(
          title: tr('Translate novels on download'),
          subtitle: tr('Run AI translation before saving novel chapters offline'),
          trailing: _Toggle(AppSettings.novelDownloadTranslated),
        ),
        ListenableBuilder(
          listenable: AppSettings.novelDownloadDelayMs,
          builder: (context, _) => _Row(
            title: tr('Novel request delay'),
            subtitle: tr('Pause between novel chapter requests to avoid rate limits'),
            below: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: _Choice<int>(
                value: AppSettings.novelDownloadDelayMs.value,
                options: const [0, 600, 1200, 2000, 3000],
                label: (v) => v == 0 ? tr('Off') : '${v}ms',
                onChanged: AppSettings.novelDownloadDelayMs.set,
              ),
            ),
          ),
        ),
        ListenableBuilder(
          listenable: AppSettings.novelDownloadCooldownMs,
          builder: (context, _) => _Row(
            title: tr('Novel failure cooldown'),
            subtitle: tr('Pause novel requests after a failure before retrying'),
            below: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: _Choice<int>(
                value: AppSettings.novelDownloadCooldownMs.value,
                options: const [0, 30000, 60000, 120000],
                label: (v) => v == 0 ? tr('Off') : '${v ~/ 1000}s',
                onChanged: AppSettings.novelDownloadCooldownMs.set,
              ),
            ),
          ),
        ),
        ListenableBuilder(
          listenable: AppSettings.autoDownloadWhileReading,
          builder: (context, _) => _Row(
            title: tr('Auto-download while reading'),
            subtitle: tr('Automatically queue the next chapters when reading manga or novels'),
            below: _Choice<int>(
              value: AppSettings.autoDownloadWhileReading.value,
              options: const [0, 1, 2, 3, 5],
              label: (v) => v == 0 ? tr('Off') : '$v',
              onChanged: AppSettings.autoDownloadWhileReading.set,
            ),
          ),
        ),
        _Row(
          title: tr('Auto-delete read chapters'),
          subtitle: tr('Remove downloaded chapters once you read past them'),
          trailing: _Toggle(AppSettings.autoDeleteAfterRead),
        ),
        ListenableBuilder(
          listenable: AppSettings.externalDownloaderUrl,
          builder: (context, _) => _Row(
            title: tr('External downloader'),
            subtitle: AppSettings.externalDownloaderUrl.value.trim().isEmpty
                ? tr('Optional URL template with {url}, such as idmp://{url}')
                : AppSettings.externalDownloaderUrl.value.trim(),
            trailing: _SmallButton(
              label: AppSettings.externalDownloaderUrl.value.trim().isEmpty ? tr('Set') : tr('Change'),
              icon: Icons.open_in_new_rounded,
              onTap: () async {
                final ctrl = TextEditingController(text: AppSettings.externalDownloaderUrl.value);
                final saved = await showVyseDialog<String>(
                  context: context,
                  builder: (dctx) => AlertDialog(
                    backgroundColor: VyseColors.surfaceHi,
                    title: Text(tr('External downloader')),
                    content: TextField(
                      controller: ctrl,
                      decoration: InputDecoration(hintText: 'idmp://{url}'),
                    ),
                    actions: [
                      TextButton(onPressed: () => Navigator.of(dctx).pop(null), child: Text(tr('Cancel'))),
                      TextButton(onPressed: () => Navigator.of(dctx).pop(''), child: Text(tr('Clear'))),
                      TextButton(onPressed: () => Navigator.of(dctx).pop(ctrl.text.trim()), child: Text(tr('Save'))),
                    ],
                  ),
                );
                ctrl.dispose();
                if (saved != null) AppSettings.externalDownloaderUrl.set(saved);
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// Settings → Playback → Network: Encrypted DNS (EncryptedDns, data/net.dart), for this device.
/// A preset applies at once; Custom asks for its server's address first, unless one was saved.
class _NetworkSection extends StatelessWidget {
  const _NetworkSection();

  Future<void> _pick(BuildContext context, String choice) async {
    if (choice != EncryptedDns.custom || EncryptedDns.parseAddress(AppSettings.dnsUrl.value) != null) {
      AppSettings.dns.set(choice);
      return;
    }
    await _ask(context);
  }

  Future<void> _ask(BuildContext context) async {
    final saved = await showVyseDialog<bool>(context: context, builder: (_) => const _DnsAddressDialog());
    if (saved != true || !context.mounted) return;
    showToast(context, Text(tr('Names are looked up with your server now'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.check_circle_rounded);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([AppSettings.dns, AppSettings.dnsUrl]),
    builder: (context, _) {
      final choice = EncryptedDns.choice;
      return _Section(
        title: tr('Network'),
        children: [
          _Row(
            title: tr('Encrypted DNS'),
            subtitle: tr("Look up the sites VyseTV uses over HTTPS with the service you pick, instead of your network's DNS. "
                "It gets past DNS blocks and keeps the lookups private. Off: your network's DNS"),
            below: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal, // five options don't fit a phone's width
                  child: _Choice<String>(
                    value: choice,
                    options: EncryptedDns.choices,
                    label: (c) => c == EncryptedDns.custom ? tr('Custom…') : EncryptedDns.label(c),
                    onChanged: (c) => _pick(context, c),
                  ),
                ),
                const SizedBox(height: 12),
                ownText(
                  EncryptedDns.coverage(media3: PlayerEngine.isMedia3, tvPlayer: LinuxTv.isTv),
                  style: TextStyle(fontSize: 12.5, color: VyseColors.textFaint, height: 1.4),
                ),
              ],
            ),
          ),
          if (choice == EncryptedDns.custom)
            _Row(
              title: tr('Your server'),
              subtitle: EncryptedDns.server?.toString() ?? tr("No address saved, so your network's DNS is used"),
              trailing: _SmallButton(label: tr('Change'), icon: Icons.edit_outlined, onTap: () => _ask(context)),
            ),
        ],
      );
    },
  );
}

/// The box a DNS-over-HTTPS server's address is typed into. "Check and save" asks it for a name
/// first: an address that doesn't answer stays in the box with the reason under it, and nothing
/// is saved.
class _DnsAddressDialog extends StatefulWidget {
  const _DnsAddressDialog();

  @override
  State<_DnsAddressDialog> createState() => _DnsAddressDialogState();
}

class _DnsAddressDialogState extends State<_DnsAddressDialog> {
  final _address = TextEditingController(text: AppSettings.dnsUrl.value);
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final text = _address.text.trim();
    if (_busy || text.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final problem = await EncryptedDns.chooseCustom(text);
    if (!mounted) return;
    if (problem == null) return Navigator.pop(context, true);
    setState(() {
      _busy = false;
      _error = problem;
    });
  }

  @override
  Widget build(BuildContext context) => VyseAlertDialog(
    backgroundColor: VyseColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    title: Text(tr('DNS over HTTPS address'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr("Your DNS service's DNS-over-HTTPS address. An IP address alone becomes https://<that address>/dns-query."),
            style: TextStyle(color: VyseColors.textDim, height: 1.35),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _address,
            autofocus: true,
            enabled: !_busy,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.url,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _check(),
            cursorColor: VyseColors.accent,
            style: const TextStyle(fontSize: 14),
            decoration: InputDecoration(
              hintText: 'https://dns.example.com/dns-query',
              hintStyle: TextStyle(color: VyseColors.textFaint, fontSize: 14),
              errorText: _error,
              errorMaxLines: 3,
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: Text(tr('Cancel'))),
      TextButton(
        onPressed: _busy || _address.text.trim().isEmpty ? null : _check,
        child: ownText(_busy ? tr('Checking…') : tr('Check and save'), style: const TextStyle(fontWeight: FontWeight.w700)),
      ),
    ],
  );
}

/// Settings → Playback → Torrents: how the torrent engine runs on this device (memory, what
/// loads before playing, connections, uploading) and the trackers added to every torrent.
class _TorrentSection extends StatelessWidget {
  const _TorrentSection();

  static String _size(int mb) => mb >= 1024 ? '${mb ~/ 1024} GB' : '$mb MB';

  Future<void> _editTrackers(BuildContext context) async {
    final c = TextEditingController(text: Torrents.yourTrackers.join('\n'));
    final text = await showVyseDialog<String>(
      context: context,
      builder: (ctx) => VyseAlertDialog(
        backgroundColor: VyseColors.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        title: Text(tr('Your trackers'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: 460,
          child: TextField(
            controller: c,
            autofocus: true,
            minLines: 4,
            maxLines: 8,
            keyboardType: TextInputType.multiline,
            style: const TextStyle(fontSize: 13.5, height: 1.4),
            decoration: InputDecoration(hintText: tr('One per line, like udp://tracker.example.org:1337/announce')),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel'))),
          TextButton(onPressed: () => Navigator.pop(ctx, c.text), child: Text(tr('Save'))),
        ],
      ),
    );
    c.dispose();
    if (text == null) return;
    final list = Torrents.trackersIn(text);
    AppSettings.torrentTrackers.set(list.join('\n'));
    final words = text.split(RegExp(r'[\s,]+')).where((w) => w.isNotEmpty).toSet();
    final bad = words.length - list.length;
    if (!context.mounted) return;
    final saved = list.isEmpty ? tr('No trackers of your own') : trn(list.length, '{n} tracker saved', '{n} trackers saved');
    showToast(
      context,
      ownText(bad > 0 ? '$saved. ${trn(bad, "Left out {n} that isn't a tracker", "Left out {n} that aren't trackers")}' : saved, style: const TextStyle(fontSize: 13)),
      icon: bad > 0 ? Icons.info_outline_rounded : Icons.check_circle_rounded,
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([AppSettings.torrentMemory, AppSettings.torrentPreload, AppSettings.torrentConnections, AppSettings.torrentTrackers]),
    builder: (context, _) {
      final yours = Torrents.yourTrackers.length;
      return _Section(
        title: tr('Torrents'),
        subtitle: tr('For torrent sources, with P2P streaming on. Changes apply from the next torrent you play'),
        children: [
          _Row(
            title: tr('Memory'),
            subtitle: tr('How much of the video is kept ready. More plays smoother; too much can close VyseTV on a device with little memory'),
            below: _Choice<int>(value: Torrents.memory, options: Torrents.memoryChoices, label: _size, onChanged: AppSettings.torrentMemory.set),
          ),
          _Row(
            title: tr('Load before playing'),
            subtitle: tr('More takes longer to start, with fewer stops early on'),
            below: _Choice<int>(value: Torrents.preload, options: Torrents.preloadChoices, label: _size, onChanged: AppSettings.torrentPreload.set),
          ),
          _Row(
            title: tr('Connections'),
            subtitle: tr('Peers per torrent at once. Fewer can help a slow router'),
            below: _Choice<int>(value: Torrents.connections, options: Torrents.connectionChoices, label: (v) => '$v', onChanged: AppSettings.torrentConnections.set),
          ),
          _Row(title: tr('Upload while watching'), subtitle: tr('Peers send more to those who share. Off: download only'), trailing: _Toggle(AppSettings.torrentUpload)),
          _Row(title: tr('Public trackers'), subtitle: tr('Add well-known public trackers to every torrent, to find more peers'), trailing: _Toggle(AppSettings.publicTrackers)),
          _Row(
            title: tr('Your trackers'),
            subtitle: yours == 0 ? tr('Trackers of your own, added to every torrent') : tr('{yours} added to every torrent', {'yours': yours}),
            trailing: _SmallButton(label: yours == 0 ? tr('Add') : tr('Edit'), icon: yours == 0 ? Icons.add_rounded : Icons.edit_outlined, onTap: () => _editTrackers(context)),
          ),
        ],
      );
    },
  );
}

/// Settings → Playback → Player engine (Android TV): Media3 or mpv, from the next video on.
class _EngineRow extends StatelessWidget {
  const _EngineRow();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: PlayerEngine.changes,
    builder: (context, _) => Column(
      children: [
        _Row(
          title: tr('Player engine'),
          subtitle: PlayerEngine.isMedia3
              ? tr("Media3 is Android's own player. "
                    'Upscaling, ambient lighting, the 5.1 limit and some subtitle styling need mpv. Applies from the next video')
              : tr('mpv has upscaling, ambient lighting, the 5.1 limit and every subtitle style. Applies from the next video'),
          below: _Choice<String>(
            value: PlayerEngine.current,
            options: const [PlayerEngine.media3, PlayerEngine.mpv],
            label: (v) => v == PlayerEngine.media3 ? tr('Media3') : 'mpv',
            onChanged: PlayerEngine.choose,
          ),
        ),
        // (only Media3 hands a video over)
        if (PlayerEngine.isMedia3)
          _Row(
            title: tr("Switch to mpv when Media3 can't play"),
            subtitle: tr('mpv carries on from the same spot. Off: the video is said not to play, and you pick another source'),
            trailing: _Toggle(AppSettings.mpvHandOver),
          ),
        if (PlayerEngine.isMedia3)
          ValueListenableBuilder<String>(
            valueListenable: AppSettings.videoDecoding,
            builder: (context, _, _) => _Row(
              title: tr('Video decoding'),
              subtitle: tr('{PlayerEngine}. Applies from the next video', {'PlayerEngine': PlayerEngine.decodingNote(PlayerEngine.videoDecoding)}),
              below: _Choice<String>(
                value: PlayerEngine.videoDecoding,
                options: PlayerEngine.decodings,
                label: PlayerEngine.decodingLabel,
                onChanged: PlayerEngine.chooseVideoDecoding,
              ),
            ),
          ),
        _Row(
          title: tr('Prefer H.264 over software AV1'),
          subtitle: tr('Automatically skips CPU-heavy 1080p/4K/48fps AV1 streams when this device has no hardware AV1 decoder'),
          trailing: _Toggle(AppSettings.avoidSoftwareAv1),
        ),
      ],
    ),
  );
}

/// Settings → Playback → Recent playbacks: the report cards of the last few videos opened,
/// kept after the player has closed, so one that never started can still be photographed and
/// reported after another has been tried (the player's own Stream info shows the same while it
/// is open).
class _RecentPlaybacksRow extends StatefulWidget {
  const _RecentPlaybacksRow();

  @override
  State<_RecentPlaybacksRow> createState() => _RecentPlaybacksRowState();
}

class _RecentPlaybacksRowState extends State<_RecentPlaybacksRow> {
  @override
  void initState() {
    super.initState();
    PlaybackReport.load();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: PlaybackReport.recent,
    builder: (context, reports, _) => _Row(
      title: tr('Recent playbacks'),
      subtitle: reports.isEmpty
          ? trn(PlaybackReport.keepCount, 'Nothing played yet. The last {n} videos you open are kept here, each with a report card to photograph when one will not play', 'Nothing played yet. The last {n} videos you open are kept here, each with a report card to photograph when one will not play')
          : trn(PlaybackReport.keepCount, 'The last {n} videos you opened. Pick one for its report card, and take a photo of it when you report a problem', 'The last {n} videos you opened. Pick one for its report card, and take a photo of it when you report a problem'),
      below: reports.isEmpty ? null : RecentPlaybackList(reports: reports, onOpen: (r) => showReportCard(context, r)),
    ),
  );
}

/// Settings → Playback → Skip buttons: which of Skip intro, recap, preview and credits the
/// player offers. Each is on or off by itself; a part whose button is off just plays.
class _SkipButtons extends StatelessWidget {
  const _SkipButtons();

  static const _names = {
    SegmentKind.intro: 'Intro',
    SegmentKind.recap: 'Recap',
    SegmentKind.preview: 'Preview',
    SegmentKind.credits: 'Credits',
  };

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
    valueListenable: AppSettings.skipButtonsOff,
    builder: (context, value, _) {
      final off = value.split(',').where((s) => s.isNotEmpty).toSet();
      void flip(SegmentKind k) {
        final next = {...off};
        if (!next.remove(k.name)) next.add(k.name);
        AppSettings.skipButtonsOff.set([for (final x in SegmentKind.values) if (next.contains(x.name)) x.name].join(','));
      }

      return _Row(
        title: tr('Skip buttons'),
        subtitle: tr('Which ones the player offers. A part you turn off just plays'),
        below: Container(
          padding: const EdgeInsets.all(4),
          decoration: Look.box(color: VyseColors.ink.withValues(alpha: .05), borderRadius: BorderRadius.circular(14)),
          child: Wrap(spacing: 2, runSpacing: 2, children: [
            for (final k in SegmentKind.values)
              Pressable(
                tooltip: '${off.contains(k.name) ? tr('Offer') : tr('Stop offering')} ${k.action}',
                onTap: () => flip(k),
                builder: (context, hovered, _) {
                  final on = !off.contains(k.name);
                  return AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                    decoration: Look.box(
                      borderRadius: BorderRadius.circular(11),
                      color: on ? VyseColors.ink.withValues(alpha: .16) : VyseColors.ink.withValues(alpha: hovered ? .06 : 0),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(on ? Icons.check_rounded : Icons.close_rounded, size: 15, color: on ? VyseColors.accent : VyseColors.textFaint),
                      const SizedBox(width: 6),
                      Text(tr(_names[k]!), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: on ? VyseColors.text : VyseColors.textDim)),
                    ]),
                  );
                },
              ),
          ]),
        ),
      );
    },
  );
}

/// Settings → Playback: your own order for "Autoplay the best source". Each step says what a
/// source has to be (a quality, a sound format, its channels; any of them left open), and the
/// first step your addons have something for is what plays.
class _AutoplayOrder extends StatelessWidget {
  const _AutoplayOrder();

  static const _example = [
    AutoplayStep(quality: '4K'),
    AutoplayStep(quality: '1080p', audio: 'Atmos', channels: '7.1'),
    AutoplayStep(quality: '1080p', audio: 'Dolby Digital', channels: '7.1'),
    AutoplayStep(quality: '1080p', channels: '5.1'),
    AutoplayStep(quality: '1080p'),
  ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([AppSettings.autoplayOrder, AppSettings.autoplayRest]),
    builder: (context, _) {
      final steps = AutoplayOrder.steps;
      void move(int from, int to) {
        final next = [...steps];
        next.insert(to, next.removeAt(from));
        AutoplayOrder.save(next);
      }

      return _Section(
        title: tr('Autoplay order'),
        subtitle: tr('What "Autoplay the best source" goes for, from the top down: the first step your addons have a source for plays, '
            "and if that one doesn't play, the next one down does. Leave a box on Any to take whatever it is. "
            'Dolby Digital also takes Dolby Digital+, and DTS takes DTS-HD.'),
        children: [
          if (steps.isNotEmpty)
            ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: steps.length,
              // ignore: deprecated_member_use
              onReorder: reorderTo(move),
              proxyDecorator: (child, _, _) => Material(
                color: Colors.transparent,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xFF1D1D20),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: child,
                ),
              ),
              itemBuilder: (context, i) => _StepRow(
                key: ValueKey('$i ${steps[i].label}'),
                step: steps[i],
                index: i,
                count: steps.length,
                onChange: (s) => AutoplayOrder.save([...steps]..[i] = s),
                onMove: (d) => move(i, i + d),
                onRemove: () => AutoplayOrder.save([...steps]..removeAt(i)),
              ),
            ),
          _Row(
            title: steps.isEmpty ? tr('No steps yet') : tr('Another step'),
            subtitle: steps.isEmpty ? tr('Autoplay decides by itself: 4K first, then the best sound') : tr('It goes at the bottom: set it, then move it to where it belongs'),
            trailing: _SmallButton(label: tr('Add a step'), icon: Icons.add_rounded, primary: steps.isEmpty, onTap: () => AutoplayOrder.save([...steps, const AutoplayStep()])),
          ),
          if (steps.isEmpty)
            _Row(
              title: tr('Start from an example'),
              subtitle: tr('4K, then 1080p with Atmos 7.1, then with Dolby Digital 7.1, then with 5.1, then any 1080p'),
              trailing: _SmallButton(label: tr('Use it'), icon: Icons.auto_awesome_rounded, onTap: () => AutoplayOrder.save(_example)),
            )
          else ...[
            _Row(
              title: tr('When no step has a source'),
              subtitle: tr('On: play the best of what there is. Off: open the sources list to pick from'),
              trailing: _Toggle(AppSettings.autoplayRest),
            ),
            _Row(
              title: tr('Clear the order'),
              subtitle: tr('Back to deciding by itself'),
              trailing: _SmallButton(label: tr('Clear'), icon: Icons.restart_alt_rounded, onTap: () => AutoplayOrder.save(const [])),
            ),
          ],
        ],
      );
    },
  );
}

class _StepRow extends StatelessWidget {
  const _StepRow({super.key, required this.step, required this.index, required this.count, required this.onChange, required this.onMove, required this.onRemove});
  final AutoplayStep step;
  final int index;
  final int count;
  final ValueChanged<AutoplayStep> onChange;
  final ValueChanged<int> onMove;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final s = step;
    final phone = Layout.isPhone(context);
    final handle = ReorderableDragStartListener(
      index: index,
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: Padding(
          padding: EdgeInsetsDirectional.only(end: 10),
          child: Icon(Icons.drag_indicator_rounded, size: 20, color: VyseColors.textFaint),
        ),
      ),
    );
    final badge = Container(
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(13), color: VyseColors.accent.withValues(alpha: .16)),
      child: ownText('${index + 1}', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: VyseColors.accent)),
    );
    final picks = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        _StepPick(
          any: tr('Any quality'),
          value: s.quality,
          options: AutoplayStep.qualities,
          onPick: (v) => onChange(AutoplayStep(quality: v, audio: s.audio, channels: s.channels)),
        ),
        _StepPick(
          any: tr('Any sound'),
          value: s.audio,
          options: AutoplayStep.audios,
          label: (a) => a == 'Atmos' ? tr('Dolby Atmos') : a,
          onPick: (v) => onChange(AutoplayStep(quality: s.quality, audio: v, channels: s.channels)),
        ),
        _StepPick(
          any: tr('Any channels'),
          value: s.channels,
          options: AutoplayStep.layouts,
          label: (c) => c == '2.0' ? tr('Stereo') : c,
          onPick: (v) => onChange(AutoplayStep(quality: s.quality, audio: s.audio, channels: v)),
        ),
      ],
    );
    final controls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _IconAction(icon: Icons.arrow_upward_rounded, tooltip: tr('Try it sooner'), onTap: index == 0 ? null : () => onMove(-1)),
        _IconAction(icon: Icons.arrow_downward_rounded, tooltip: tr('Try it later'), onTap: index == count - 1 ? null : () => onMove(1)),
        const SizedBox(width: 4),
        _IconAction(icon: Icons.close_rounded, tooltip: tr('Remove this step'), danger: true, onTap: onRemove),
      ],
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (index > 0) Divider(height: 1, thickness: 1, color: VyseColors.stroke),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: phone
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [handle, badge, const SizedBox(width: 14), Expanded(child: picks)]),
                    const SizedBox(height: 8),
                    Align(alignment: AlignmentDirectional.centerEnd, child: controls),
                  ],
                )
              : Row(children: [handle, badge, const SizedBox(width: 16), Expanded(child: picks), const SizedBox(width: 16), controls]),
        ),
      ],
    );
  }
}

/// One part of a step: a menu of what it can ask for, with "Any" on top.
class _StepPick extends StatelessWidget {
  const _StepPick({required this.any, required this.value, required this.options, required this.onPick, this.label});
  final String any;
  final String? value;
  final List<String> options;
  final ValueChanged<String?> onPick;
  final String Function(String)? label;

  String _name(String o) => label?.call(o) ?? o;

  @override
  Widget build(BuildContext context) => VyseMenuButton<String>(
    tooltip: '',
    color: VyseColors.surfaceHi,
    initialValue: value ?? '',
    onSelected: (v) => onPick(v.isEmpty ? null : v),
    itemBuilder: (_) => [
      PopupMenuItem(value: '', height: 38, child: ownText(any)),
      for (final o in options) PopupMenuItem(value: o, height: 38, child: ownText(_name(o))),
    ],
    child: Container(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 9, 8, 9),
      decoration: Look.box(
        color: value == null ? VyseColors.ink.withValues(alpha: .06) : VyseColors.accent.withValues(alpha: .16),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ownText(
            value == null ? any : _name(value!),
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: value == null ? VyseColors.textDim : VyseColors.text),
          ),
          const SizedBox(width: 4),
          Icon(Icons.expand_more_rounded, size: 18, color: VyseColors.textDim),
        ],
      ),
    ),
  );
}

const _captionColors = captionColors;

class _SubtitlesTab extends StatelessWidget {
  const _SubtitlesTab();

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: PlayerEngine.changes, builder: (context, _) => _body(context, PlayerEngine.isMedia3));

  /// [m3]: Media3 is the engine, so the parts of the look only mpv draws
  /// (SubtitleStyle.media3Skips) are left out. They are back when the engine is mpv.
  Widget _body(BuildContext context, bool m3) => Column(
    children: [
      _Section(
        title: tr('Language'),
        children: [
          _Row(
            title: tr('Default language'),
            subtitle: tr("If a video doesn't have it, no subtitles are loaded. Off: every video starts without subtitles"),
            trailing: ListenableBuilder(
              listenable: Listenable.merge([AppSettings.subtitleLanguage, AppSettings.autoSubtitles]),
              builder: (context, _) {
                final lang = AppSettings.subtitlesEnabled ? AppSettings.subtitleLanguage.value : 'Off';
                return VyseMenuButton<String>(
                tooltip: '',
                color: VyseColors.surfaceHi,
                initialValue: lang,
                onSelected: (l) {
                  // Off is Auto-enable subtitles off; a language turns it back on
                  AppSettings.autoSubtitles.set(l != 'Off');
                  if (l != 'Off') AppSettings.subtitleLanguage.set(l);
                },
                itemBuilder: (_) => [for (final l in ['Off', ...subtitleLanguages]) PopupMenuItem(value: l, height: 38, child: ownText(l == 'Off' ? tr('None (Off)') : tr(l)))],
                child: Container(
                  padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 10, 10),
                  decoration: Look.box(color: VyseColors.ink.withValues(alpha: .07), borderRadius: BorderRadius.circular(14)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(tr(lang), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                      const SizedBox(width: 6),
                      Icon(Icons.expand_more_rounded, size: 18, color: VyseColors.textDim),
                    ],
                  ),
                ),
              );
              },
            ),
          ),
          const _UnderstoodRow(),
        ],
      ),
      _Section(
        title: tr('Timing'),
        children: [
          _Row(
            title: tr('Sync automatically'),
            subtitle: tr("Lines downloaded subtitles up with the video's own, or with the voices in it"),
            trailing: _Toggle(AppSettings.autoSyncSubtitles),
          ),
          ListenableBuilder(
            listenable: AppSettings.subtitleTranslateEngine,
            builder: (context, _) => _Row(
              title: tr('Subtitle translation engine'),
              subtitle: tr('Choose Google or your configured AI translation provider for on-demand subtitles'),
              below: _Choice<String>(
                value: AppSettings.subtitleTranslateEngine.value,
                options: const ['google', 'ai'],
                label: (v) => v == 'ai' ? tr('AI Provider') : tr('Google'),
                onChanged: AppSettings.subtitleTranslateEngine.set,
              ),
            ),
          ),
          if (whisperOffered) const _SyncByWordsRow(),
        ],
      ),
      _Section(
        title: tr('Sources & API keys'),
        subtitle: tr('Built-in keyless sources (OpenSubtitles mirrors, Vdrk, Movy, CineSrc, Cinejoy, YIFYSubtitles, Kitsunekko, SubtitleCat, The Subtitle DB) always run. Optional keys below unlock extra providers and sync across your devices.'),
        children: [
          _SubtitleApiKeyRow(
            title: 'Wyzie',
            hint: tr('Paste your sub.wyzie.ru API key'),
            setting: AppSettings.wyzieApiKey,
          ),
          _SubtitleApiKeyRow(
            title: 'Jimaku (Anime)',
            hint: tr('Paste your jimaku.cc API key for Japanese & anime subtitles'),
            setting: AppSettings.jimakuApiKey,
          ),
          _SubtitleApiKeyRow(
            title: 'OpenSubtitles API',
            hint: tr('Paste your opensubtitles.com REST API v1 key'),
            setting: AppSettings.openSubtitlesApiKey,
          ),
          _SubtitleApiKeyRow(
            title: 'SubDL',
            hint: tr('Paste your subdl.com API key'),
            setting: AppSettings.subdlApiKey,
          ),
        ],
      ),
      _Section(
        title: tr('Caption style'),
        subtitle: m3 || LinuxTv.isTv
            ? tr('Drawn by the player, so the preview is close but not exact.')
            : tr("Drawn by the player's subtitle engine (libass), so the preview is close but not exact."),
        children: [
          const Padding(padding: EdgeInsets.only(top: 18, bottom: 4), child: _SubtitlePreview()),
          if (!m3)
            _Row(
              title: tr('Font'),
              subtitle: tr('Go Noto covers every language. Other fonts fall back to it for letters they lack.'),
              trailing: const _FontButton(),
            ),
          _Row(title: tr('Bold'), trailing: _Toggle(AppSettings.subtitleBold)),
          _Row(title: tr('Italic'), trailing: _Toggle(AppSettings.subtitleItalic)),
          ValueListenableBuilder(
            valueListenable: AppSettings.subtitleSize,
            builder: (context, size, _) => _Row(
              title: tr('Text size'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _RoundIcon(icon: Icons.remove_rounded, onTap: size > captionSizeMin ? () => AppSettings.subtitleSize.set(size - captionSizeStep) : null),
                  SizedBox(
                    width: 62,
                    child: Text(
                      tr('{size}px', {'size': size}),
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  _RoundIcon(icon: Icons.add_rounded, onTap: size < captionSizeMax ? () => AppSettings.subtitleSize.set(size + captionSizeStep) : null),
                ],
              ),
            ),
          ),
          _Row(title: tr('Text colour'), trailing: _Swatches(setting: AppSettings.subtitleColor, colors: _captionColors)),
          if (!m3)
            _Row(
              title: tr('Brightness in HDR'),
              subtitle: tr('How bright subtitles are over an HDR video. Dim is easier on the eyes, and on OLED screens. SDR videos are not affected.'),
              below: _Segmented<int>(
                setting: AppSettings.subtitleHdrPeak,
                options: const [60, 100, 0],
                label: (v) => switch (v) { 60 => tr('Dimmer'), 100 => tr('Dim'), _ => tr('Standard') },
              ),
            ),
          if (!m3)
            _Row(
              title: tr('Letter spacing'),
              trailing: _Stepper(setting: AppSettings.subtitleSpacing, min: -20, max: 50, step: 5, label: (v) => v == 0 ? tr('Normal') : _tenths(v)),
            ),
        ],
      ),
      _Section(
        title: tr('Background box'),
        children: [
          _Row(
            title: tr('Box'),
            subtitle: m3 ? tr('A box behind the text. With no box, the outline below is used.') : tr('A box behind the text. With no box, the outline and shadow below are used.'),
            below: _Segmented<int>(setting: AppSettings.subtitleBackground, options: captionBoxLevels, label: (v) => v == 0 ? tr('None') : '$v%'),
          ),
          _Row(title: tr('Box colour'), trailing: _Swatches(setting: AppSettings.subtitleBackColor, colors: captionBoxColors)),
        ],
      ),
      ValueListenableBuilder(
        valueListenable: AppSettings.subtitleBackground,
        builder: (context, back, _) => _Section(
          title: m3 ? tr('Outline') : tr('Outline & shadow'),
          subtitle: back > 0 ? (m3 ? tr('Turn the background box off to use it.') : tr('Turn the background box off to use these.')) : null,
          children: [
            _Row(
              title: tr('Outline'),
              subtitle: m3 ? tr('On or off: Media3 draws it at one thickness') : null,
              trailing: m3
                  ? ValueListenableBuilder(
                      valueListenable: AppSettings.subtitleOutline,
                      builder: (context, v, _) => _Switch(value: v > 0, onChanged: SubtitleStyle.setOutline),
                    )
                  : _Stepper(setting: AppSettings.subtitleOutline, min: 0, max: 80, step: 5, label: (v) => v == 0 ? tr('None') : _tenths(v)),
            ),
            _Row(title: tr('Outline colour'), trailing: _Swatches(setting: AppSettings.subtitleOutlineColor, colors: captionOutlineColors)),
            if (!m3) ...[
              _Row(
                title: tr('Shadow'),
                trailing: _Stepper(setting: AppSettings.subtitleShadow, min: 0, max: 60, step: 5, label: (v) => v == 0 ? tr('None') : _tenths(v)),
              ),
              _Row(
                title: tr('Shadow strength'),
                below: _Segmented<int>(
                  setting: AppSettings.subtitleShadowColor,
                  options: const [0x60000000, 0xA0000000, 0xFF000000],
                  label: (v) => switch (v) { 0x60000000 => tr('Soft'), 0xA0000000 => tr('Medium'), _ => tr('Strong') },
                ),
              ),
              _Row(
                title: tr('Soft edges'),
                subtitle: tr('Blurs the outline a little'),
                trailing: _Stepper(setting: AppSettings.subtitleBlur, min: 0, max: 30, step: 5, label: (v) => v == 0 ? tr('Off') : _tenths(v)),
              ),
            ],
          ],
        ),
      ),
      _Section(
        title: tr('Position'),
        children: [
          _Row(
            title: tr('Place at'),
            trailing: _Segmented<bool>(setting: AppSettings.subtitleTop, options: const [false, true], label: (v) => v ? tr('Top') : tr('Bottom')),
          ),
          _Row(
            title: tr('Distance from the edge'),
            subtitle: tr("Of the screen's height. Bottom subtitles still move up while the controls show."),
            trailing: _Stepper(setting: AppSettings.subtitleLift, min: 0, max: 45, step: 1, label: (v) => v == 0 ? tr('Edge') : '$v%'),
          ),
          _Row(
            title: tr('Keep on the picture'),
            subtitle: tr("Never put subtitles in a film's black bars"),
            trailing: _Toggle(AppSettings.subtitleOnPicture),
          ),
        ],
      ),
      // (Media3 leaves styled subtitles as their makers styled them: nothing to choose)
      // (an LG or a Samsung TV's player reads styled subtitles as plain text: nothing to choose there)
      if (!m3 && !LinuxTv.isTv) ValueListenableBuilder(
        valueListenable: AppSettings.subtitleAss,
        builder: (context, mode, _) => _Section(
          title: tr('Styled subtitles'),
          subtitle: tr('Anime fansubs (ASS/SSA) often bring their own fonts, colours, signs and karaoke.'),
          children: [
            _Row(
              title: tr('Show them'),
              subtitle: switch (mode) {
                'force' => tr('Your font and colours on everything. Signs and karaoke can look wrong.'),
                'strip' => tr('Plain text in your style: no signs, karaoke or positions.'),
                _ => tr('As their makers styled them, only scaled to the screen.'),
              },
              below: _Segmented<String>(
                setting: AppSettings.subtitleAss,
                options: const ['scale', 'force', 'strip'],
                label: (v) => switch (v) { 'force' => tr('Use my style'), 'strip' => tr('Plain'), _ => tr('Keep as made') },
              ),
            ),
          ],
        ),
      ),
      _Section(
        title: tr('Reset'),
        children: [
          _Row(
            title: tr('Caption style'),
            subtitle: tr('Back to how VyseTV draws subtitles out of the box'),
            trailing: _SmallButton(label: tr('Reset'), icon: Icons.restart_alt_rounded, onTap: SubtitleStyle.resetCaption),
          ),
        ],
      ),
    ],
  );
}

String _tenths(int v) => (v / 10).toStringAsFixed(v % 10 == 0 ? 0 : 1);



/// A row of colour dots for a colour setting.
class _Swatches extends StatelessWidget {
  const _Swatches({required this.setting, required this.colors});
  final Setting<int> setting;
  final List<int> colors;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: setting,
    builder: (context, value, _) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final c in colors)
          Pressable(
            onTap: () => setting.set(c),
            builder: (context, hovered, _) => AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              margin: const EdgeInsetsDirectional.only(start: 8),
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: Color(c),
                shape: BoxShape.circle,
                border: Border.all(
                  color: c == value ? VyseColors.accent : VyseColors.ink.withValues(alpha: hovered ? .5 : .14),
                  width: c == value ? 3 : 1.5,
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// − value + for an int setting.
class _Stepper extends StatelessWidget {
  const _Stepper({required this.setting, required this.min, required this.max, required this.step, required this.label});
  final Setting<int> setting;
  final int min, max, step;
  final String Function(int) label;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: setting,
    builder: (context, v, _) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _RoundIcon(icon: Icons.remove_rounded, onTap: v > min ? () => setting.set((v - step).clamp(min, max)) : null),
        SizedBox(
          width: 70,
          child: ownText(label(v), textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
        _RoundIcon(icon: Icons.add_rounded, onTap: v < max ? () => setting.set((v + step).clamp(min, max)) : null),
      ],
    ),
  );
}

class _SubtitleApiKeyRow extends StatelessWidget {
  const _SubtitleApiKeyRow({required this.title, required this.hint, required this.setting});
  final String title;
  final String hint;
  final Setting<String> setting;

  Future<void> _edit(BuildContext context) async {
    final ctl = TextEditingController(text: setting.value);
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: VyseColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(tr('{title} API key', {'title': title}), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(hint, style: TextStyle(color: VyseColors.textDim, height: 1.35)),
              const SizedBox(height: 14),
              TextField(
                controller: ctl,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                onTapOutside: dismissKeyboard,
                onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
                decoration: InputDecoration(
                  hintText: 'API key',
                  filled: true,
                  fillColor: VyseColors.ink.withValues(alpha: .06),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    ctl.dispose();
    if (saved != null) setting.set(saved);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
    valueListenable: setting,
    builder: (context, val, _) {
      final has = val.trim().isNotEmpty;
      return _Row(
        title: title,
        subtitle: has ? 'Key saved and synced' : 'Not configured',
        trailing: Wrap(
          spacing: 8,
          children: [
            if (has) _SmallButton(label: 'Clear', icon: Icons.delete_outline_rounded, danger: true, onTap: () => setting.set('')),
            _SmallButton(label: has ? 'Edit' : 'Set key', icon: Icons.vpn_key_outlined, onTap: () => _edit(context)),
          ],
        ),
      );
    },
  );
}

/// How the subtitles will look, drawn by Flutter from the same settings libass gets.
class _SubtitlePreview extends StatelessWidget {
  const _SubtitlePreview();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([...SubtitleStyle.settings, PlayerEngine.changes]),
    builder: (context, _) {
      const h = 190.0;
      // (Media3 draws its own font, one outline thickness, no shadow or blur: SubtitleStyle.media3Skips)
      final m3 = PlayerEngine.isMedia3;
      final size = AppSettings.subtitleSize.value * .8;
      final back = AppSettings.subtitleBackground.value;
      final box = back > 0;
      final top = AppSettings.subtitleTop.value;
      final edge = 14 + AppSettings.subtitleLift.value / 100 * h;
      final outline = box ? 0.0 : (m3 ? (AppSettings.subtitleOutline.value > 0 ? 1.6 : 0.0) : AppSettings.subtitleOutline.value / 10 * 1.2);
      final shadow = box || m3 ? 0.0 : AppSettings.subtitleShadow.value / 10 * 1.2;
      final blur = m3 ? 0.0 : AppSettings.subtitleBlur.value / 10 * 1.5;
      final base = TextStyle(
        fontFamily: m3 ? null : SubtitleStyle.choiceFor(AppSettings.subtitleFont.value).preview,
        fontSize: size,
        height: 1.25,
        fontWeight: AppSettings.subtitleBold.value ? FontWeight.w700 : FontWeight.w400,
        fontStyle: AppSettings.subtitleItalic.value ? FontStyle.italic : FontStyle.normal,
        letterSpacing: m3 ? 0 : AppSettings.subtitleSpacing.value / 10 * 1.2,
      );
      final sample = tr('This is how subtitles will look');
      Widget text = Stack(
        children: [
          if (outline > 0)
            Text(
              sample,
              textAlign: TextAlign.center,
              style: base.copyWith(
                foreground: Paint()
                  ..style = PaintingStyle.stroke
                  ..strokeWidth = outline * 2
                  ..strokeJoin = StrokeJoin.round
                  ..color = Color(AppSettings.subtitleOutlineColor.value)
                  ..maskFilter = blur > 0 ? MaskFilter.blur(BlurStyle.normal, blur) : null,
              ),
            ),
          Text(
            sample,
            textAlign: TextAlign.center,
            style: base.copyWith(
              color: Color(AppSettings.subtitleColor.value),
              shadows: shadow > 0 ? [Shadow(offset: Offset(shadow, shadow), blurRadius: blur, color: Color(AppSettings.subtitleShadowColor.value))] : null,
            ),
          ),
        ],
      );
      if (box) {
        text = Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: Color(AppSettings.subtitleBackColor.value).withValues(alpha: back / 100),
            borderRadius: BorderRadius.circular(10),
          ),
          child: text,
        );
      }
      return Container(
        height: h,
        alignment: top ? Alignment.topCenter : Alignment.bottomCenter,
        padding: EdgeInsetsDirectional.only(top: top ? edge : 0, bottom: top ? 0 : edge, start: 16, end: 16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          gradient: const LinearGradient(colors: [Color(0xFF2A1F3D), Color(0xFF16263A), Color(0xFF3A1F1F)]),
        ),
        child: text,
      );
    },
  );
}

/// The current font; opens the font list.
class _FontButton extends StatelessWidget {
  const _FontButton();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
    valueListenable: AppSettings.subtitleFont,
    builder: (context, family, _) {
      final choice = SubtitleStyle.choiceFor(family);
      return Pressable(
        onTap: () => _pickFont(context),
        builder: (context, hovered, _) => Container(
          constraints: const BoxConstraints(maxWidth: 240),
          padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 10, 10),
          decoration: Look.box(color: VyseColors.ink.withValues(alpha: hovered ? .11 : .07), borderRadius: BorderRadius.circular(14)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: ownText(
                  choice.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontFamily: choice.preview, fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 6),
              Icon(Icons.expand_more_rounded, size: 18, color: VyseColors.textDim),
            ],
          ),
        ),
      );
    },
  );

  static Future<void> _pickFont(BuildContext context) async {
    final picked = await showVyseDialog<String>(context: context, builder: (_) => const _FontDialog());
    if (picked == null) return;
    AppSettings.subtitleFont.set(picked == SubtitleStyle.defaultFamily ? '' : picked);
  }
}

class _FontDialog extends StatefulWidget {
  const _FontDialog();

  @override
  State<_FontDialog> createState() => _FontDialogState();
}

class _FontDialogState extends State<_FontDialog> {
  final _search = TextEditingController();
  late final Future<List<SubtitleFontChoice>> _fonts = SubtitleStyle.available();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = SubtitleStyle.family;
    return VyseDialog(
      backgroundColor: VyseColors.surfaceHi,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460, maxHeight: 560),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('Subtitle font'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              TextField(
                controller: _search,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(fontSize: 14),
                decoration: InputDecoration(
                  hintText: tr('Search fonts'),
                  isDense: true,
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  suffixIcon: withVoiceSearch(null, controller: _search, onHeard: (_) => setState(() {}), prompt: tr('Search fonts')), // (a TV only)
                  filled: true,
                  fillColor: VyseColors.ink.withValues(alpha: .06),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: FutureBuilder<List<SubtitleFontChoice>>(
                  future: _fonts,
                  builder: (context, snap) {
                    final q = _search.text.trim().toLowerCase();
                    final list = [for (final f in snap.data ?? const <SubtitleFontChoice>[]) if (q.isEmpty || f.name.toLowerCase().contains(q)) f];
                    if (!snap.hasData) return const Center(child: CircularProgressIndicator(strokeWidth: 2));
                    return ListView.builder(
                      itemCount: list.length,
                      itemBuilder: (context, i) {
                        final f = list[i];
                        final on = f.family == current;
                        return Pressable(
                          onTap: () => Navigator.of(context).pop(f.family),
                          builder: (context, hovered, _) => Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                            decoration: Look.box(
                              color: on ? VyseColors.accent.withValues(alpha: .14) : VyseColors.ink.withValues(alpha: hovered ? .06 : 0),
                              borderRadius: BorderRadius.circular(13),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: ownText(
                                    f.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontFamily: f.preview, fontSize: 15, fontWeight: on ? FontWeight.w700 : FontWeight.w500),
                                  ),
                                ),
                                if (on) Icon(Icons.check_rounded, size: 18, color: VyseColors.accent),
                              ],
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RoundIcon extends StatelessWidget {
  const _RoundIcon({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, _) => Container(
      width: 36,
      height: 36,
      decoration: Look.box(
        shape: BoxShape.circle,
        color: VyseColors.ink.withValues(alpha: onTap == null ? .03 : (hovered ? .16 : .08)),
      ),
      child: Icon(icon, size: 18, color: onTap == null ? VyseColors.textFaint : VyseColors.text),
    ),
  );
}

class _AboutTab extends StatelessWidget {
  const _AboutTab();

  static const _localNotes = '''
• Windows: faster startup visibility, zero find.exe / ping updater console popups, and smoother FF/RW seeks without lingering black overlays.
• Music: true playlist shuffle from the first track, resilient YouTube Music home loading, background audio wake locks across track switches, and batch multi-select in playlists.
• Player & TV: Back dismisses HUD before leaving playback on Android TV, iOS lock-screen progress clamping, credit-exit watched sync, configurable default volume, and auto-saved offline subtitles.
• Downloads & Manga: fixed Android downloaded manga persistence across restarts and smoother zoom in scroll mode.
• Live TV, IPTV & Trackers: search inside IPTV lists, AniList manga tracking support, stable TV search typing, and hardened M3U parsing.
• New Readers & Network: built-in EPUB/CBZ local book & comic reader, WebDAV/DLNA/SMB network media browsing, Live TV/Player AI subtitle voice reader (TTS), and updated catalog sorting.''';

  Future<void> _showChangelog(BuildContext context, Updater up) async {
    final newer = up.newer;
    final notes = newer != null && newer.notes.isNotEmpty ? '${newer.notes}\n\n$_localNotes' : _localNotes;
    final title = newer != null ? 'Changelog (${up.current} → ${newer.version})' : 'Changelog (${up.current.isEmpty ? 'Current build' : 'v${up.current}'})';
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: VyseColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: VyseColors.stroke)),
        title: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520, maxHeight: 420),
          child: SingleChildScrollView(
            child: SelectableText(notes, style: TextStyle(color: VyseColors.textSoft, height: 1.5, fontSize: 13.5)),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      ListenableBuilder(
        listenable: Updater.instance,
        builder: (context, _) {
          final up = Updater.instance;
          final newer = up.newer;
          return _Section(
            title: tr('VyseTV'),
            children: [
              _Row(
                title: tr('Version'),
                subtitle: tr('Tap Changelog to view recent fixes and additions'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ownText(
                      up.current.isEmpty ? '…' : up.current,
                      style: TextStyle(fontWeight: FontWeight.w700, color: VyseColors.textDim),
                    ),
                    const SizedBox(width: 10),
                    _SmallButton(
                      label: tr('Changelog'),
                      icon: Icons.history_rounded,
                      onTap: () => _showChangelog(context, up),
                    ),
                  ],
                ),
              ),
              _Row(
                title: tr('Updates'),
                subtitle: switch (up.stage) {
                  UpdateStage.checking => tr('Checking…'),
                  UpdateStage.failed => up.error ?? tr("Couldn't check for updates."),
                  _ when newer != null => tr('Version {version} is ready', {'version': newer.version}),
                  UpdateStage.upToDate => tr("You're on the newest version"),
                  _ => tr('Not checked yet'),
                },
                trailing: _SmallButton(
                  label: newer != null ? tr('Update') : tr('Check now'),
                  icon: newer != null ? Icons.system_update_alt_rounded : Icons.refresh_rounded,
                  primary: newer != null,
                  onTap: () async {
                    if (up.busy) return;
                    if (up.newer == null) await up.check();
                    if (up.newer != null && context.mounted) await showUpdateDialog(context);
                  },
                ),
              ),
              _Row(
                title: tr('Check automatically'),
                subtitle: tr('Looks for a new version when VyseTV starts, and tells you'),
                trailing: _Toggle(AppSettings.updateAuto),
              ),
              // (only where there is a server to count: a build of someone else's has none)
              if (UsageCount.available)
                _Row(
                  title: tr('Count this device'),
                  subtitle: tr('Lets VyseTV know how many devices use it: a random number, the kind of device and the version. No account, nothing you watch'),
                  trailing: _Toggle(AppSettings.usageCount),
                ),
              _Row(title: tr('Movies, Music, Manga, Audiobooks and Live TV'), subtitle: tr('Everything you watch, read and listen to in one place.')),
            ],
          );
        },
      ),
      _Section(
        title: tr('Community'),
        children: [
          _Row(
            title: tr('Discord'),
            subtitle: tr('News, help and a place to say what you want next.'),
            trailing: _SmallButton(label: tr('Join'), icon: Icons.open_in_new_rounded, onTap: () => openDiscord(context)),
          ),
        ],
      ),
    ],
  );
}

class _DangerTab extends StatelessWidget {
  const _DangerTab();

  Future<bool> _confirm(BuildContext context, String title, String body, String action) async =>
      await showVyseDialog<bool>(
        context: context,
        builder: (ctx) => VyseAlertDialog(
          backgroundColor: VyseColors.surfaceHi,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
          title: ownText(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          content: ownText(body, style: TextStyle(color: VyseColors.textDim)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel'))),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: ownText(action, style: const TextStyle(color: _danger, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ) ??
      false;

  static void _done(BuildContext context, String message, IconData icon) {
    if (context.mounted) showToast(context, ownText(message, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: icon);
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      _Section(
        title: tr('Reset'),
        children: [
          _Row(
            title: tr('Reset preferences'),
            subtitle: tr('Appearance, home, playback, subtitle and sync settings go back to defaults. Your name, avatar and addons stay.'),
            trailing: _SmallButton(
              label: tr('Reset'),
              danger: true,
              onTap: () async {
                if (!await _confirm(context, tr('Reset preferences?'), tr('Every setting goes back to its default. Your name, avatar and addons stay.'), tr('Reset'))) return;
                AppSettings.resetPreferences();
                if (context.mounted) _done(context, tr('Preferences reset'), Icons.restart_alt_rounded);
              },
            ),
          ),
          _Row(
            title: tr('Forget Usenet setup'),
            subtitle: tr('Removes your Usenet providers and indexers, with their passwords and API keys, from this device, and forgets what releases did and the statistics.'),
            trailing: _SmallButton(
              label: tr('Forget'),
              danger: true,
              onTap: () async {
                final u = UsenetSourcesStore.current.value;
                if (u.providers.isEmpty && u.indexers.isEmpty) return _done(context, tr('No Usenet setup on this device'), Icons.dns_outlined);
                if (!await _confirm(
                  context,
                  tr('Forget Usenet setup?'),
                  tr('Your {providers} and {indexers} are removed from this device, with what releases did and the statistics.', {
                    'providers': trn(u.providers.length, '{n} provider', '{n} providers'),
                    'indexers': trn(u.indexers.length, '{n} indexer', '{n} indexers'),
                  }),
                  tr('Forget'),
                )) {
                  return;
                }
                await Usenet.reset();
                if (context.mounted) _done(context, tr('Usenet setup forgotten'), Icons.dns_outlined);
              },
            ),
          ),
          _Row(
            title: tr('Clear manga reading history'),
            subtitle: tr('Empties Continue reading and forgets every saved page.'),
            trailing: _SmallButton(
              label: tr('Clear'),
              danger: true,
              onTap: () async {
                final all = await MangaHistory.load();
                if (!context.mounted) return;
                if (all.isEmpty) return _done(context, tr('No reading history to clear'), Icons.menu_book_rounded);
                if (!await _confirm(context, tr('Clear reading history?'), trn(all.length, 'Continue reading will be empty ({n} title).', 'Continue reading will be empty ({n} titles).'), tr('Clear'))) return;
                for (final p in all) {
                  await MangaHistory.remove(p.manga);
                }
                if (context.mounted) _done(context, tr('Reading history cleared'), Icons.menu_book_rounded);
              },
            ),
          ),
          _Row(
            title: tr('Clear novel reading history'),
            subtitle: tr('Empties Continue reading and forgets every saved chapter position.'),
            trailing: _SmallButton(
              label: tr('Clear'),
              danger: true,
              onTap: () async {
                final all = await NovelHistory.load();
                if (!context.mounted) return;
                if (all.isEmpty) return _done(context, tr('No novel history to clear'), Icons.auto_stories_rounded);
                if (!await _confirm(context, tr('Clear novel reading history?'), trn(all.length, 'Continue reading will be empty ({n} novel).', 'Continue reading will be empty ({n} novels).'), tr('Clear'))) return;
                for (final p in all) {
                  await NovelHistory.remove(p.novel);
                }
                if (context.mounted) _done(context, tr('Novel reading history cleared'), Icons.auto_stories_rounded);
              },
            ),
          ),
        ],
      ),
      ValueListenableBuilder(
        valueListenable: Account.user,
        builder: (context, u, _) => u == null
            ? const SizedBox.shrink()
            : _Section(
                title: tr('Account'),
                children: [
                  _Row(
                    title: tr('Delete account'),
                    subtitle: tr('Deletes @{username} with your profile, friends, messages and synced data. This can\'t be undone.', {'username': u.username}),
                    trailing: _SmallButton(
                      label: tr('Delete'),
                      danger: true,
                      onTap: () async {
                        final gone = await showVyseDialog<bool>(context: context, builder: (_) => const _DeleteAccountDialog());
                        if (gone == true && context.mounted) _done(context, tr('Account deleted'), Icons.person_off_rounded);
                      },
                    ),
                  ),
                ],
              ),
      ),
    ],
  );
}

/// Asks for the password before the account is deleted for good.
class _DeleteAccountDialog extends StatefulWidget {
  const _DeleteAccountDialog();

  @override
  State<_DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<_DeleteAccountDialog> {
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _delete() async {
    if (_busy || _password.text.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final problem = await Account.deleteAccount(_password.text);
    if (!mounted) return;
    if (problem == null) return Navigator.pop(context, true);
    setState(() {
      _busy = false;
      _error = problem;
    });
  }

  @override
  Widget build(BuildContext context) => VyseAlertDialog(
    backgroundColor: VyseColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    title: Text(tr('Delete your account?'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
    content: SizedBox(
      width: 380,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr("Your profile, friends, messages and everything synced to your account are deleted from the server. What's saved on this device stays."),
            style: TextStyle(color: VyseColors.textDim, height: 1.35),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _password,
            obscureText: true,
            autofocus: true,
            enabled: !_busy,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _delete(),
            cursorColor: VyseColors.accent,
            decoration: InputDecoration(
              hintText: tr('Your password'),
              hintStyle: TextStyle(color: VyseColors.textFaint, fontSize: 14),
              errorText: _error,
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: Text(tr('Cancel'))),
      TextButton(
        onPressed: _busy || _password.text.isEmpty ? null : _delete,
        child: ownText(
          _busy ? tr('Deleting…') : tr('Delete for good'),
          style: TextStyle(color: _busy || _password.text.isEmpty ? VyseColors.textFaint : _danger, fontWeight: FontWeight.w700),
        ),
      ),
    ],
  );
}

// ───────────────────────── Addons ─────────────────────────

enum _AddonsSub { installed, plugins, stremio, cloudstream, options }

class _AddonsTab extends StatefulWidget {
  const _AddonsTab();

  @override
  State<_AddonsTab> createState() => _AddonsTabState();
}

class _AddonsTabState extends State<_AddonsTab> {
  final _link = TextEditingController();
  _AddonsSub _sub = _AddonsSub.installed;
  bool _busy = false;
  String? _message;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    Addons.start();
  }

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _install() async {
    final text = _link.text.trim();
    if (text.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final a = await Addons.install(text);
      _link.clear();
      _failed = false;
      final gives = [if (a.catalogs.isNotEmpty) tr('catalogs'), if (a.meta) tr('details'), if (a.streams) tr('sources'), if (a.subtitles) tr('subtitles')];
      final what = gives.length < 2 ? gives.join() : tr('{list} and {last}', {'list': gives.take(gives.length - 1).join(tr(', ')), 'last': gives.last});
      _message = a.cloudstream
          ? tr('{name} is added. Pick the extensions you want from it.', {'name': a.name})
          : a.plugins
          ? tr('{name} is installed ({description}). Their sources show with your other addons.', {'name': a.name, 'description': a.description})
          : [
              tr('{name} is installed ({what}).', {'name': a.name, 'what': what}),
              if (a.catalogs.isNotEmpty) tr('Its catalogs are on Home, Discover and search.'),
            ].join(' ');
      if (a.cloudstream && mounted) unawaited(_showExtensions(context, a));
    } catch (e) {
      _failed = true;
      _message = '$e';
    }
    if (mounted) setState(() => _busy = false);
  }

  Widget _subPill(_AddonsSub id, String label, IconData icon, {int? count}) {
    final on = _sub == id;
    return Pressable(
      onTap: () => setState(() => _sub = id),
      focusRadius: 999,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: on
              ? VyseColors.ink
              : hovered
                  ? VyseColors.ink.withValues(alpha: .12)
                  : VyseColors.ink.withValues(alpha: .06),
          border: Border.all(color: on ? Colors.transparent : VyseColors.stroke),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: on ? Colors.black : VyseColors.textDim),
            const SizedBox(width: 6),
            ownText(
              count != null && count > 0 ? '$label ($count)' : label,
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: on ? Colors.black : VyseColors.text),
            ),
          ],
        ),
      ),
    );
  }

  Widget _addByLinkSection() {
    final phone = Layout.isPhone(context);
    final field = TextField(
      controller: _link,
      enabled: !_busy,
      onSubmitted: (_) => _install(),
      style: const TextStyle(fontSize: 14),
      decoration: InputDecoration(
        hintText: tr('https://…/manifest.json,  stremio://…  or a repo.json'),
        hintStyle: TextStyle(color: VyseColors.textFaint),
        isDense: true,
        filled: true,
        fillColor: VyseColors.ink.withValues(alpha: .05),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        prefixIcon: Icon(Icons.link_rounded, size: 18, color: VyseColors.textDim),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: VyseColors.stroke)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: VyseColors.stroke)),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: VyseColors.accent.withValues(alpha: .7)),
        ),
      ),
    );
    final installBtn = _busy
        ? const SizedBox(width: 92, height: 38, child: Center(child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))))
        : _SmallButton(label: tr('Install'), icon: Icons.add_rounded, primary: true, onTap: _install);
    return _Section(
      title: tr('Add by link'),
      subtitle: tr('Paste a Stremio addon link (manifest.json / stremio://), a plugin repo.json, or a CloudStream repo URL / short code.'),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (phone) ...[
                field,
                const SizedBox(height: 10),
                Align(alignment: AlignmentDirectional.centerEnd, child: installBtn),
              ] else
                Row(children: [Expanded(child: field), const SizedBox(width: 10), installBtn]),
              if (_busy)
                ValueListenableBuilder(
                  valueListenable: PluginRepos.installing,
                  builder: (context, i, _) => i == null || i.total == 0
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text(tr('Downloading its plugins: {done} of {total}', {'done': i.done, 'total': i.total}), style: TextStyle(fontSize: 13, color: VyseColors.textDim)),
                        ),
                ),
              if (_message != null) ...[
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(_failed ? Icons.error_outline_rounded : Icons.check_circle_rounded, size: 16, color: _failed ? _danger : const Color(0xFF3DDC97)),
                    const SizedBox(width: 8),
                    Expanded(child: ownText(_message!, style: TextStyle(fontSize: 13, color: _failed ? _danger : VyseColors.textDim, height: 1.35))),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _pluginsPane(List<Addon> list) {
    final pluginRepos = [for (final a in list) if (a.plugins && !a.cloudstream) a];
    return Column(
      children: [
        _Section(
          title: tr('Find plugins'),
          subtitle: tr('Community JS scraper repos, Shorts (DramaBox, ReelShort), and Vega plugins — separate from Stremio addons.'),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _SmallButton(
                    label: tr('Browse plugins'),
                    icon: Icons.travel_explore_rounded,
                    primary: true,
                    onTap: () => Navigator.of(context).push(ShellRoute<void>(child: const PluginIndexPage())),
                  ),
                  _SmallButton(
                    label: tr('Plugin log'),
                    icon: Icons.receipt_long_rounded,
                    onTap: () => unawaited(_showPluginLog(context)),
                  ),
                ],
              ),
            ),
          ],
        ),
        _Section(
          title: tr('Installed plugin repos'),
          subtitle: pluginRepos.isEmpty ? null : tr('Toggle repos or pick which catalogs appear on Home and Discover.'),
          children: [
            if (pluginRepos.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 18),
                child: Text(tr('No plugin repos installed yet. Tap Browse plugins above to add one.'), style: TextStyle(fontSize: 13.5, color: VyseColors.textDim)),
              )
            else
              for (final (i, a) in pluginRepos.indexed) _AddonRow(addon: a, first: i == 0, last: i == pluginRepos.length - 1),
          ],
        ),
      ],
    );
  }

  Widget _optionsPane() => Column(
    children: [
      _Section(
        title: tr('Hybrid background sources'),
        subtitle: tr('In Hybrid mode these are searched in the background after playback starts and appear inside the player Sources menu.'),
        children: [
          _Row(
            title: tr('Stremio stream addons'),
            subtitle: tr('Timeout 8s per addon; skipped automatically after repeated failures'),
            trailing: _Toggle(AppSettings.hybridIncludeStremio),
          ),
          _Row(
            title: tr('JS scraper plugins'),
            subtitle: tr('Community repo.json scrapers and Short Dramas'),
            trailing: _Toggle(AppSettings.hybridIncludePlugins),
          ),
          _Row(
            title: tr('CloudStream extensions'),
            subtitle: CsHost.ready ? tr('Engine ready — only extensions you picked are queried') : tr('Engine is off — turn it on in the CloudStream tab'),
            trailing: _Toggle(AppSettings.hybridIncludeCloudStream),
          ),
          _Row(
            title: tr('Torrents / Knaben / Debrid'),
            subtitle: tr('Metadata only — nothing downloads unless you pick one'),
            trailing: _Toggle(AppSettings.hybridIncludeTorrents),
          ),
          _Row(
            title: tr('Usenet'),
            subtitle: Addons.usenetReady ? tr('Ready — searches your configured indexers') : tr('Not configured'),
            trailing: _Toggle(AppSettings.hybridIncludeUsenet),
          ),
          _Row(
            title: tr('Wrong-length video guard'),
            subtitle: tr('Auto-skip trailers or wrong movies when duration does not match TMDB runtime'),
            trailing: _Toggle(AppSettings.durationGuard),
          ),
        ],
      ),
      _Section(
        title: tr('Sources mode'),
        children: [
          _Row(
            title: tr('Use your own sources only'),
            subtitle: tr('Hides built-in film, anime, manga, and novel scrapers so only repositories and addons you add are used (supports repo.json, manifest.json, and vyse://plugin?repo=… links)'),
            trailing: _Toggle(AppSettings.userSourcesOnly),
          ),
        ],
      ),
      const _TmdbKeySection(),
      _Section(
        title: tr('Content visibility'),
        children: [
          _Row(
            title: tr('Show 18+ extensions & catalogs'),
            subtitle: tr('Off hides 18+ extensions and catalogs from Home, Discover, Search, and Anime'),
            trailing: _Toggle(AppSettings.showAdultHomeCatalogs),
          ),
          _Row(
            title: tr('Show 18+ anime (AniList)'),
            subtitle: tr('Include adult AniList titles and tags in the Anime tab'),
            trailing: _Toggle(AppSettings.animeAdult),
          ),
        ],
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<Addon>>(
    valueListenable: Addons.list,
    builder: (context, list, _) {
      final pluginCount = list.where((a) => a.plugins && !a.cloudstream).length;
      final csCount = list.where((a) => a.cloudstream).length;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _StreamingModeNote(),
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _subPill(_AddonsSub.installed, tr('Installed'), Icons.layers_rounded, count: list.length),
                  const SizedBox(width: 8),
                  _subPill(_AddonsSub.plugins, tr('Plugins'), Icons.extension_rounded, count: pluginCount),
                  const SizedBox(width: 8),
                  _subPill(_AddonsSub.stremio, tr('Stremio'), Icons.hub_rounded),
                  const SizedBox(width: 8),
                  _subPill(_AddonsSub.cloudstream, tr('CloudStream'), Icons.cloud_download_outlined, count: csCount),
                  const SizedBox(width: 8),
                  _subPill(_AddonsSub.options, tr('Options'), Icons.tune_rounded),
                ],
              ),
            ),
          ),
          switch (_sub) {
            _AddonsSub.installed => Column(
              children: [
                _addByLinkSection(),
                _Section(
                  title: tr('Your addons'),
                  subtitle: list.isEmpty
                      ? null
                      : tr('Home rows and sources follow this order. Torrent results play with P2P streaming (Playback) or your debrid service (Debrid).'),
                  children: [
                    _Row(
                      title: tr('Auto-update addons & repos on launch'),
                      subtitle: tr('Checks installed addon manifests and plugin repositories once a day automatically'),
                      trailing: _Toggle(AppSettings.addonsAutoUpdate),
                    ),
                    if (list.any((a) => !a.builtIn))
                      _Row(
                        title: tr('Addon health & updates'),
                        subtitle: tr('Refresh manifests and check whether each remote addon responds'),
                        trailing: _SmallButton(
                          label: tr('Check updates now'),
                          icon: Icons.refresh_rounded,
                          onTap: () => unawaited(Addons.refresh(force: true)),
                        ),
                      ),
                    if (list.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 22),
                        child: Text(tr('No addons yet. Paste one above or browse Plugins / Stremio.'), style: TextStyle(fontSize: 13.5, color: VyseColors.textDim)),
                      )
                    else
                      for (final (i, a) in list.indexed) _AddonRow(addon: a, first: i == 0, last: i == list.length - 1),
                  ],
                ),
              ],
            ),
            _AddonsSub.plugins => _pluginsPane(list),
            _AddonsSub.stremio => const _AddonLists(),
            _AddonsSub.cloudstream => Column(
              children: [
                const _CloudStreamSection(),
                if (csCount > 0)
                  _Section(
                    title: tr('CloudStream repositories'),
                    children: [
                      for (final (i, a) in list.where((x) => x.cloudstream).indexed)
                        _AddonRow(addon: a, first: i == 0, last: i == csCount - 1),
                    ],
                  ),
              ],
            ),
            _AddonsSub.options => _optionsPane(),
          },
        ],
      );
    },
  );
}

/// Settings → Addons → TMDB key, above Your addons: your own key from themoviedb.org, used for
/// everything VyseTV asks TMDB instead of VyseTV's. TMDB checks it; it is kept in the keychain.
class _TmdbKeySection extends StatelessWidget {
  const _TmdbKeySection();

  Future<void> _ask(BuildContext context) async {
    final saved = await showVyseDialog<bool>(context: context, builder: (_) => const _TmdbKeyDialog());
    if (saved != true || !context.mounted) return;
    showToast(context, Text(tr('Your TMDB key is used now'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.check_circle_rounded);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([TmdbKey.own, TmdbKey.stale]),
    builder: (context, _) {
      final own = TmdbKey.own.value;
      final stale = TmdbKey.stale.value;
      return _Section(
        title: tr('TMDB key'),
        subtitle: tr("Use your own key from themoviedb.org (Settings > API) instead of VyseTV's. It stays in this device's keychain and never goes to your VyseTV account."),
        children: [
          _Row(
            title: !own ? tr("VyseTV's key is used") : (stale ? tr('Key not accepted') : tr('Your key')),
            subtitle: !own
                ? tr('Add yours to use it instead')
                : (stale ? tr("TMDB no longer accepts your key, so VyseTV's is used. Add a new one") : tr('TMDB is asked with your key')),
            trailing: own ? null : _SmallButton(label: tr('Add your key'), icon: Icons.key_rounded, primary: true, onTap: () => _ask(context)),
            below: !own
                ? null
                : Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _SmallButton(label: tr('Change key'), icon: Icons.key_rounded, onTap: () => _ask(context)),
                      _SmallButton(label: tr('Remove'), icon: Icons.delete_outline_rounded, danger: true, onTap: TmdbKey.remove),
                    ],
                  ),
          ),
        ],
      );
    },
  );
}

/// The box a TMDB key is pasted into. "Check and save" asks TMDB: a key TMDB doesn't take stays
/// in the box with the reason under it, and nothing is saved.
class _TmdbKeyDialog extends StatefulWidget {
  const _TmdbKeyDialog();

  @override
  State<_TmdbKeyDialog> createState() => _TmdbKeyDialogState();
}

class _TmdbKeyDialogState extends State<_TmdbKeyDialog> {
  final _key = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final text = _key.text.trim();
    if (_busy || text.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    var saved = false;
    var problem = tr("TMDB didn't accept that key. Check you copied all of it");
    try {
      saved = await TmdbKey.save(text);
    } catch (_) {
      problem = tr("Couldn't reach TMDB. Try again in a moment");
    }
    if (!mounted) return;
    if (saved) return Navigator.pop(context, true);
    setState(() {
      _busy = false;
      _error = problem;
    });
  }

  @override
  Widget build(BuildContext context) => VyseAlertDialog(
    backgroundColor: VyseColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    title: Text(tr('TMDB key'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr('Sign in at themoviedb.org, open Settings > API, and copy your API key or your API Read Access Token.'),
            style: TextStyle(color: VyseColors.textDim, height: 1.35),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _key,
            autofocus: true,
            enabled: !_busy,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _check(),
            cursorColor: VyseColors.accent,
            style: const TextStyle(fontSize: 14),
            decoration: InputDecoration(
              hintText: tr('Paste your API key or API Read Access Token'),
              hintStyle: TextStyle(color: VyseColors.textFaint, fontSize: 14),
              errorText: _error,
              errorMaxLines: 3,
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: Text(tr('Cancel'))),
      TextButton(
        onPressed: _busy || _key.text.trim().isEmpty ? null : _check,
        child: ownText(_busy ? tr('Checking…') : tr('Check and save'), style: const TextStyle(fontWeight: FontWeight.w700)),
      ),
    ],
  );
}

/// Addons to install from the lists your addons offer (Stremio's addon catalogs: Cinemeta has
/// an Official and a Community list). Shown when one of yours has a list.
class _AddonLists extends StatefulWidget {
  const _AddonLists();

  @override
  State<_AddonLists> createState() => _AddonListsState();
}

class _AddonListsState extends State<_AddonLists> {
  static const _first = 20;
  static const _step = 30;
  final _search = TextEditingController();
  Timer? _debounce;
  String _query = '';
  String? _picked; // the list on show (its key)
  Future<List<Addon>>? _future;
  String? _futureOf;
  int _limit = _first;
  final _busy = <String>{};
  final _failed = <String, String>{};

  @override
  void initState() {
    super.initState();
    _search.addListener(() {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 180), () {
        if (!mounted) return;
        final q = _search.text.trim();
        if (q != _query) {
          setState(() {
            _query = q;
            _limit = _first;
          });
        }
      });
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  static String _key((Addon, AddonCatalog) l) => '${l.$1.manifestUrl}|${l.$2.id}';

  /// One per list (a list offered for each kind is the same list: its "all kinds" copy, or the
  /// first), from your addons that are on.
  static List<(Addon, AddonCatalog)> _lists(List<Addon> installed) {
    final out = <String, (Addon, AddonCatalog)>{};
    for (final a in installed) {
      if (!a.enabled || a.builtIn) continue;
      for (final c in a.addonCatalogs) {
        final k = _key((a, c));
        if (out[k] == null || c.type == 'all') out[k] = (a, c);
      }
    }
    return out.values.toList();
  }

  Future<void> _install(Addon a) async {
    setState(() {
      _busy.add(a.manifestUrl);
      _failed.remove(a.manifestUrl);
    });
    try {
      await Addons.install(a.manifestUrl);
    } catch (e) {
      _failed[a.manifestUrl] = '$e';
    }
    if (mounted) setState(() => _busy.remove(a.manifestUrl));
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<Addon>>(
    valueListenable: Addons.list,
    builder: (context, installed, _) {
      final lists = _lists(installed);
      if (lists.isEmpty) {
        return _Section(
          title: tr('Stremio addons'),
          subtitle: tr('No Stremio catalog addon (like Cinemeta or stremio-addons.net) is enabled in Installed.'),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: Text(tr('Enable a catalog addon or paste a manifest.json link in Installed to browse Stremio addons here.'), style: TextStyle(fontSize: 13.5, color: VyseColors.textDim)),
            ),
          ],
        );
      }
      final picked = lists.where((l) => _key(l) == _picked).firstOrNull ?? lists.first;
      if (_futureOf != _key(picked)) {
        _futureOf = _key(picked);
        _future = MetaAddons.addonList(picked.$1, picked.$2);
      }
      bool has(Addon a) => installed.any((x) => x.manifestUrl == a.manifestUrl || x.id == a.id);
      return _Section(
        title: tr('Stremio addons'),
        subtitle: tr('Community Stremio addon catalogs (for scraper plugins & Shorts, use the Plugins tab). Results load in pages to stay smooth.'),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final l in lists)
                  _SmallButton(
                    label: l.$2.name.toLowerCase() == l.$1.name.toLowerCase() ? l.$2.name : '${l.$2.name} · ${l.$1.name}',
                    primary: _key(l) == _key(picked),
                    onTap: () => setState(() {
                      _picked = _key(l);
                      _limit = _first;
                    }),
                  ),
              ],
            ),
          ),
          FutureBuilder<List<Addon>>(
            future: _future,
            builder: (context, snap) {
              if (snap.hasError) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Text(tr("Couldn't load this list from {name}.", {'name': picked.$1.name}), style: TextStyle(fontSize: 13.5, color: VyseColors.textDim)),
                );
              }
              final found = snap.data;
              if (found == null) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))),
                );
              }
              if (found.isEmpty) {
                return Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Text(tr('This list is empty.'), style: TextStyle(fontSize: 13.5, color: VyseColors.textDim)),
                );
              }
              final q = _query.toLowerCase();
              final filtered = q.isEmpty
                  ? found
                  : [
                      for (final a in found)
                        if (a.name.toLowerCase().contains(q) || a.description.toLowerCase().contains(q)) a,
                    ];
              final shown = filtered.take(_limit).toList();
              final remaining = filtered.length - shown.length;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: TextField(
                      controller: _search,
                      autocorrect: false,
                      enableSuggestions: false,
                      cursorColor: VyseColors.accent,
                      style: const TextStyle(fontSize: 14),
                      decoration: InputDecoration(
                        hintText: trn(found.length, 'Search {name} ({n} addons)', 'Search {name} ({n} addons)', {'name': picked.$2.name}),
                        hintStyle: TextStyle(color: VyseColors.textFaint, fontSize: 13.5),
                        prefixIcon: Icon(Icons.search_rounded, size: 18, color: VyseColors.textDim),
                        suffixIcon: _query.isEmpty
                            ? null
                            : IconButton(
                                icon: Icon(Icons.close_rounded, size: 18, color: VyseColors.textDim),
                                onPressed: () => _search.clear(),
                              ),
                        isDense: true,
                        filled: true,
                        fillColor: VyseColors.bg,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: VyseColors.stroke),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: VyseColors.stroke),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: VyseColors.accent),
                        ),
                      ),
                    ),
                  ),
                  if (filtered.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      child: Text(tr('No addons match "{query}".', {'query': _query}), style: TextStyle(fontSize: 13.5, color: VyseColors.textDim)),
                    ),
                  for (final (i, a) in shown.indexed) ...[
                    if (i > 0) Divider(height: 1, thickness: 1, color: VyseColors.stroke),
                    _ListedAddon(
                      addon: a,
                      installed: has(a),
                      busy: _busy.contains(a.manifestUrl),
                      error: _failed[a.manifestUrl],
                      onInstall: () => _install(a),
                    ),
                  ],
                  if (remaining > 0) ...[
                    Divider(height: 1, thickness: 1, color: VyseColors.stroke),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _SmallButton(
                            label: tr('Show {n} more', {'n': math.min(_step, remaining)}),
                            onTap: () => setState(() => _limit += _step),
                          ),
                          ownText(
                            tr('Showing {shown} of {total}', {'shown': shown.length, 'total': filtered.length}),
                            style: TextStyle(fontSize: 12.5, color: VyseColors.textFaint),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ],
      );
    },
  );
}

/// An addon in one of those lists: what it gives, and Install (Set up, for one that needs it
/// first; Installed, once it is yours).
class _ListedAddon extends StatelessWidget {
  const _ListedAddon({required this.addon, required this.installed, required this.busy, required this.onInstall, this.error});
  final Addon addon;
  final bool installed;
  final bool busy;
  final String? error;
  final VoidCallback onInstall;

  @override
  Widget build(BuildContext context) {
    final a = addon;
    final phone = Layout.isPhone(context);
    final logo = ClipRRect(
      borderRadius: BorderRadius.circular(15),
      child: SizedBox.square(
        dimension: 42,
        child: a.logo == null
            ? _Initial(a.name)
            : CachedNetworkImage(imageUrl: a.logo!, fit: BoxFit.cover, memCacheWidth: 96, memCacheHeight: 96, errorWidget: (_, _, _) => _Initial(a.name)),
      ),
    );
    final Widget action = installed
        ? _Kind(tr('Installed'), Icons.check_rounded)
        : busy
        ? const SizedBox(width: 92, child: Center(child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))))
        : a.needsSetup
        ? _SmallButton(
            label: tr('Set up'),
            icon: Icons.tune_rounded,
            onTap: () => launchUrl(Uri.parse(a.configureUrl ?? '${a.base}/configure'), mode: LaunchMode.externalApplication),
          )
        : _SmallButton(label: tr('Install'), icon: Icons.add_rounded, primary: true, onTap: onInstall);
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ownText(a.name, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
            if (a.version.isNotEmpty) ownText('v${a.version}', style: TextStyle(fontSize: 12, color: VyseColors.textFaint)),
            if (a.catalogs.isNotEmpty) _Kind(tr('Catalogs'), Icons.view_carousel_outlined),
            if (a.meta) _Kind(tr('Details'), Icons.info_outline_rounded),
            if (a.streams) _Kind(tr('Sources'), Icons.play_circle_outline_rounded),
            if (a.subtitles) _Kind(tr('Subtitles'), Icons.closed_caption_outlined),
          ],
        ),
        if (a.description.isNotEmpty) ...[
          const SizedBox(height: 5),
          Text(tr(a.description), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: VyseColors.textDim, height: 1.35)),
        ],
        if (error != null) ...[
          const SizedBox(height: 6),
          ownText(error!, style: const TextStyle(fontSize: 12.5, color: _danger, height: 1.35)),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: phone
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [logo, const SizedBox(width: 14), Expanded(child: info)]),
                const SizedBox(height: 10),
                Align(alignment: AlignmentDirectional.centerEnd, child: action),
              ],
            )
          : Row(children: [logo, const SizedBox(width: 16), Expanded(child: info), const SizedBox(width: 16), action]),
    );
  }
}

/// What the plugins said on their last runs, newest at the bottom: what they found, their own
/// lines, what failed.
Future<void> _showPluginLog(BuildContext context) => showVyseDialog<void>(
  context: context,
  builder: (ctx) => VyseAlertDialog(
    backgroundColor: VyseColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    title: Text(tr('Plugin log'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
    content: SizedBox(
      width: double.maxFinite,
      height: 360,
      child: ValueListenableBuilder<List<String>>(
        valueListenable: PluginLog.lines,
        builder: (context, lines, _) => lines.isEmpty
            ? Center(
                child: Text(tr('Nothing yet. Plugins write here when they look for a title.'), textAlign: TextAlign.center, style: TextStyle(color: VyseColors.textDim)),
              )
            : ListView(
                reverse: true, // (opens on the newest)
                children: [
                  for (final l in lines.reversed)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: ownText(l, style: TextStyle(fontSize: 12, height: 1.35, fontFamily: 'monospace', color: VyseColors.textDim)),
                    ),
                ],
              ),
      ),
    ),
    actions: [
      _SmallButton(label: tr('Clear'), icon: Icons.delete_sweep_outlined, onTap: PluginLog.clear),
      _SmallButton(label: tr('Close'), icon: Icons.close_rounded, primary: true, onTap: () => Navigator.pop(ctx)),
    ],
  ),
);

/// Enable or disable individual plugins within a plugin repository addon without removing the repo.
Future<void> _showEnabledPlugins(BuildContext context, Addon a) => showDialog<void>(
  context: context,
  builder: (ctx) => AlertDialog(
    backgroundColor: VyseColors.surface,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    title: const Text('Enabled plugins', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
    content: SizedBox(width: double.maxFinite, height: 460, child: _PluginEnableList(addon: a)),
    actions: [_SmallButton(label: 'Done', icon: Icons.check_rounded, primary: true, onTap: () => Navigator.pop(ctx))],
  ),
);

class _PluginEnableList extends StatefulWidget {
  const _PluginEnableList({required this.addon});
  final Addon addon;

  @override
  State<_PluginEnableList> createState() => _PluginEnableListState();
}

class _PluginEnableListState extends State<_PluginEnableList> {
  late final Future<PluginRepoInfo> _info = _read();
  late final Set<String> _off = {...widget.addon.pluginsOff};
  String _query = '';

  Future<PluginRepoInfo> _read() async {
    final url = widget.addon.manifestUrl;
    var info = await PluginRepos.local(url) ?? await PluginRepos.install(url);
    if (info.plugins.any((p) => p.stale)) info = await PluginRepos.install(url);
    return info;
  }

  void _flip(PluginEntry p) {
    setState(() {
      if (!_off.remove(p.id)) _off.add(p.id);
    });
    unawaited(Addons.setPluginsOff(widget.addon, [..._off]));
  }

  void _setAll(List<PluginEntry> target, bool enable) {
    setState(() {
      if (enable) {
        for (final p in target) {
          _off.remove(p.id);
        }
      } else {
        for (final p in target) {
          _off.add(p.id);
        }
      }
    });
    unawaited(Addons.setPluginsOff(widget.addon, [..._off]));
  }

  static String _describe(PluginEntry p) {
    final kind = p.comic
        ? 'Manga'
        : p.novel
            ? 'Light Novel'
            : p.isShorts
                ? 'Short Drama'
                : 'Video scraper';
    final tags = <String>[
      kind,
      if (p.lang.isNotEmpty) p.lang.toUpperCase(),
      if (p.catalogs.isNotEmpty) '${p.catalogs.length} catalog${p.catalogs.length == 1 ? '' : 's'}',
      if (p.version.isNotEmpty) 'v${p.version}',
    ];
    return tags.join(' · ');
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<PluginRepoInfo>(
    future: _info,
    builder: (context, snap) {
      if (snap.hasError) {
        return Center(
          child: Text(tr("Couldn't read its plugins: {err}", {'err': '${snap.error}'}), textAlign: TextAlign.center, style: TextStyle(color: VyseColors.textDim)),
        );
      }
      final info = snap.data;
      if (info == null) {
        return Center(
          child: ValueListenableBuilder(
            valueListenable: PluginRepos.installing,
            builder: (context, i, _) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(height: 14),
                Text(
                  i == null || i.total == 0 ? tr('Reading its plugins…') : tr('Reading its plugins: {done} of {total}', {'done': i.done, 'total': i.total}),
                  style: TextStyle(fontSize: 13, color: VyseColors.textDim),
                ),
              ],
            ),
          ),
        );
      }
      final all = info.plugins;
      if (all.isEmpty) {
        return Center(child: Text(tr('No plugins in this repository.'), style: TextStyle(color: VyseColors.textDim)));
      }
      final q = _query.trim().toLowerCase();
      final filtered = q.isEmpty
          ? all
          : [
              for (final p in all)
                if ('${p.name} ${p.id} ${p.lang} ${_describe(p)}'.toLowerCase().contains(q)) p,
            ];
      final enabledCount = all.where((p) => !_off.contains(p.id)).length;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                trn(all.length, '{enabled} of {total} plugin enabled', '{enabled} of {total} plugins enabled', {'enabled': enabledCount, 'total': all.length}),
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: VyseColors.textDim),
              ),
              _SmallButton(label: tr('All on'), onTap: () => _setAll(filtered, true)),
              _SmallButton(label: tr('All off'), onTap: () => _setAll(filtered, false)),
            ],
          ),
          if (all.length > 6) ...[
            const SizedBox(height: 10),
            TextField(
              onChanged: (v) => setState(() => _query = v),
              style: const TextStyle(fontSize: 13.5),
              decoration: InputDecoration(
                isDense: true,
                hintText: tr('Search {count} plugins…', {'count': all.length}),
                prefixIcon: const Icon(Icons.search_rounded, size: 18),
                filled: true,
                fillColor: VyseColors.text.withValues(alpha: .06),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
            ),
          ],
          const SizedBox(height: 10),
          Expanded(
            child: filtered.isEmpty
                ? Center(child: Text(tr('No plugins match "{q}".', {'q': _query}), style: TextStyle(color: VyseColors.textDim)))
                : ListView(
                    children: [
                      for (final (i, p) in filtered.indexed)
                        _PluginEnableRow(
                          name: PluginCatalogs.plainName(p.name),
                          subtitle: _describe(p),
                          on: !_off.contains(p.id),
                          first: i == 0,
                          onTap: () => _flip(p),
                        ),
                    ],
                  ),
          ),
        ],
      );
    },
  );
}

class _PluginEnableRow extends StatelessWidget {
  const _PluginEnableRow({required this.name, required this.subtitle, required this.on, required this.first, required this.onTap});
  final String name;
  final String subtitle;
  final bool on;
  final bool first;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    autofocus: first,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), color: VyseColors.text.withValues(alpha: hovered ? .08 : .04)),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
                const SizedBox(height: 3),
                Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: VyseColors.textDim)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          ExcludeFocus(child: IgnorePointer(child: _Switch(value: on, onChanged: (_) {}))),
        ],
      ),
    ),
  );
}

/// A plugin repository's plugins that list titles to browse, each on or off: those on put their
/// catalogs on Home, Discover and search, and their titles' pages come from them.
Future<void> _showPluginCatalogs(BuildContext context, Addon a) => showVyseDialog<void>(
  context: context,
  builder: (ctx) => VyseAlertDialog(
    backgroundColor: VyseColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    title: Text(tr('Catalogs to browse'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
    content: SizedBox(width: double.maxFinite, height: 420, child: _PluginCatalogList(addon: a)),
    actions: [_SmallButton(label: tr('Done'), icon: Icons.check_rounded, primary: true, onTap: () => Navigator.pop(ctx))],
  ),
);

class _PluginCatalogList extends StatefulWidget {
  const _PluginCatalogList({required this.addon});
  final Addon addon;

  @override
  State<_PluginCatalogList> createState() => _PluginCatalogListState();
}

class _PluginCatalogListState extends State<_PluginCatalogList> {
  late final Future<PluginRepoInfo> _info = _read();
  late final Set<String> _on = {...?widget.addon.browse};

  /// Its comic and novel plugins turned off (the others show in Manga / Novels).
  late final Set<String> _comicsOff = {...widget.addon.comicsOff};
  late final Set<String> _novelsOff = {...widget.addon.novelsOff};

  /// Its 18+ plugins turned on (each starts off).
  late final Set<String> _adultOn = {...widget.addon.adultOn};

  /// The repository as this device has it; read again when the copy here predates its plugins'
  /// catalogs (a Vega provider's come down again with them).
  Future<PluginRepoInfo> _read() async {
    final url = widget.addon.manifestUrl;
    var info = await PluginRepos.local(url) ?? await PluginRepos.install(url);
    final stale = info.plugins.any((p) => p.stale);
    if (stale) info = await PluginRepos.install(url);
    // none picked yet (added before catalogs were read): a scraper list's that list titles are on
    final unpicked = widget.addon.browse == null;
    if (unpicked) _on.addAll([for (final p in info.plugins) if (!p.vega && !p.comic && !p.novel && p.catalogs.isNotEmpty) p.id]);
    if (stale || unpicked) await Addons.setBrowse(widget.addon, [..._on]);
    return info;
  }

  bool _isOn(PluginEntry p) => (!p.isAdult || p.cs != null || _adultOn.contains(p.id)) && _listed(p);

  bool _listed(PluginEntry p) => p.comic ? !_comicsOff.contains(p.id) : p.novel ? !_novelsOff.contains(p.id) : _on.contains(p.id);

  void _flip(PluginEntry p) {
    setState(() {
      final on = !_isOn(p);
      if (p.isAdult && p.cs == null) on ? _adultOn.add(p.id) : _adultOn.remove(p.id);
      if (p.comic || p.novel) {
        final off = p.comic ? _comicsOff : _novelsOff;
        on ? off.remove(p.id) : off.add(p.id);
      } else {
        on ? _on.add(p.id) : _on.remove(p.id);
      }
    });
    unawaited(Addons.setBrowse(widget.addon, [..._on], comicsOff: [..._comicsOff], novelsOff: [..._novelsOff], adultOn: [..._adultOn]));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<PluginRepoInfo>(
    future: _info,
    builder: (context, snap) {
      if (snap.hasError) {
        return Center(
          child: Text(tr("Couldn't read its plugins: {error}", {'error': snap.error}), textAlign: TextAlign.center, style: TextStyle(color: VyseColors.textDim)),
        );
      }
      final info = snap.data;
      if (info == null) {
        return Center(
          child: ValueListenableBuilder(
            valueListenable: PluginRepos.installing,
            builder: (context, i, _) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(height: 14),
                ownText(
                  i == null || i.total == 0 ? tr('Reading its plugins…') : tr('Reading its plugins: {done} of {total}', {'done': i.done, 'total': i.total}),
                  style: TextStyle(fontSize: 13, color: VyseColors.textDim),
                ),
              ],
            ),
          ),
        );
      }
      // (a CloudStream repository's: of the extensions you picked)
      final listing = [for (final p in info.plugins) if ((p.catalogs.isNotEmpty || p.novel) && (p.cs == null || widget.addon.picked.contains(p.id))) p];
      if (listing.isEmpty) {
        return Center(
          child: Text(
            tr("None of its plugins lists titles to browse. They still find sources for what you play."),
            textAlign: TextAlign.center,
            style: TextStyle(color: VyseColors.textDim, height: 1.35),
          ),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr("Turned on, a plugin's catalogs show on Home, Discover and search, and its titles open on their own pages. Comic and novel plugins show in Manga and Novels."),
            style: TextStyle(fontSize: 13, color: VyseColors.textDim, height: 1.35),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: ListView(
              children: [
                for (final (i, p) in listing.indexed)
                  _PluginBrowseRow(plugin: p, on: _isOn(p), first: i == 0, onTap: () => _flip(p)),
              ],
            ),
          ),
        ],
      );
    },
  );
}

/// One plugin in [_PluginCatalogList]: its name, its catalogs, and whether they show. The whole
/// row is the switch (one stop for a remote).
class _PluginBrowseRow extends StatelessWidget {
  const _PluginBrowseRow({required this.plugin, required this.on, required this.first, required this.onTap});
  final PluginEntry plugin;
  final bool on;
  final bool first;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final names = [for (final c in plugin.catalogs) if (!c.searchOnly) c.name];
    final what = [
      if (plugin.comic) tr('In Manga'),
      if (names.isNotEmpty) trn(names.length, '{n} catalog: {names}{value}', '{n} catalogs: {names}{value}', {'names': names.take(4).join(', '), 'value': names.length > 4 ? '…' : ''}),
      if (plugin.catalogs.any((c) => c.search)) 'search',
    ].join(' · ');
    return Pressable(
      onTap: onTap,
      autofocus: first,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsetsDirectional.fromSTEB(14, 11, 12, 11),
        decoration: Look.box(borderRadius: BorderRadius.circular(14), color: Colors.white.withValues(alpha: hovered ? .08 : .04)),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ownText(PluginCatalogs.plainName(plugin.name), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
                  if (what.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    ownText(what, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: VyseColors.textDim, height: 1.3)),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            // (the row is what a press or OK turns: this only shows it)
            ExcludeFocus(child: IgnorePointer(child: _Switch(value: on, onChanged: (_) {}))),
          ],
        ),
      ),
    );
  }
}

/// A Stremio addon's catalogs, each on or off: those on are its rows on Home (the first five;
/// the rest are cards under "More from …") and its lists on Discover. The same as a plugin
/// repository's "Catalogs to browse", for the user, 2026-11-27: "make the same happen for stremio
/// addons".
Future<void> _showAddonCatalogs(BuildContext context, Addon a) => showVyseDialog<void>(
  context: context,
  builder: (ctx) => VyseAlertDialog(
    backgroundColor: VyseColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    title: Text(tr('Rows on Home · {name}', {'name': a.name}), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
    content: SizedBox(width: double.maxFinite, height: 420, child: _AddonCatalogList(addon: a)),
    actions: [_SmallButton(label: tr('Done'), icon: Icons.check_rounded, primary: true, onTap: () => Navigator.pop(ctx))],
  ),
);

class _AddonCatalogList extends StatefulWidget {
  const _AddonCatalogList({required this.addon});
  final Addon addon;

  /// The catalogs of [a] that can be on Home or Discover (not those only a search answers).
  static List<AddonCatalog> listed(Addon a) => [for (final c in a.catalogs) if (c.board || c.browsable) c];

  @override
  State<_AddonCatalogList> createState() => _AddonCatalogListState();
}

class _AddonCatalogListState extends State<_AddonCatalogList> {
  late final Set<String> _off = {...widget.addon.catalogsOff};

  void _flip(AddonCatalog c) {
    final key = Addon.catalogKey(c);
    setState(() => _off.contains(key) ? _off.remove(key) : _off.add(key));
    Addons.setCatalogsOff(widget.addon, [..._off]);
  }

  @override
  Widget build(BuildContext context) {
    final all = _AddonCatalogList.listed(widget.addon);
    // where each one that is on lands: the first rows on Home, then cards
    var rows = 0;
    String where(AddonCatalog c) {
      if (_off.contains(Addon.catalogKey(c))) return tr('Off');
      if (c.board && rows < AddonHome.rows) {
        rows++;
        return tr('A row on Home');
      }
      return tr('A card under "More from {name}", and on Discover', {'name': widget.addon.name});
    }

    final rowsOf = [for (final c in all.where((c) => c.board)) (c, where(c)), for (final c in all.where((c) => !c.board)) (c, where(c))];
    final order = {for (final r in rowsOf) r.$1: r.$2};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr('Turned off, a catalog leaves Home and Discover, and the next one takes its place. Search still asks it.'),
          style: TextStyle(fontSize: 13, color: VyseColors.textDim, height: 1.35),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: ListView(
            children: [
              for (final (i, c) in all.indexed)
                _CatalogSwitchRow(
                  name: MetaAddons.catalogTitle(c),
                  what: order[c] ?? '',
                  on: !_off.contains(Addon.catalogKey(c)),
                  first: i == 0,
                  onTap: () => _flip(c),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// One catalog in [_AddonCatalogList]: its name, where it shows, and the switch. The whole row is
/// the switch (one stop for a remote), as a plugin's in "Catalogs to browse".
class _CatalogSwitchRow extends StatelessWidget {
  const _CatalogSwitchRow({required this.name, required this.what, required this.on, required this.first, required this.onTap});
  final String name;
  final String what;
  final bool on;
  final bool first;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    autofocus: first,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsetsDirectional.fromSTEB(14, 11, 12, 11),
      decoration: Look.box(borderRadius: BorderRadius.circular(14), color: Colors.white.withValues(alpha: hovered ? .08 : .04)),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ownText(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
                if (what.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  ownText(what, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: VyseColors.textDim, height: 1.3)),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          // (the row is what a press or OK turns: this only shows it)
          ExcludeFocus(child: IgnorePointer(child: _Switch(value: on, onChanged: (_) {}))),
        ],
      ),
    ),
  );
}

class _AddonRow extends StatelessWidget {
  const _AddonRow({required this.addon, required this.first, required this.last});
  final Addon addon;
  final bool first;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final a = addon;
    final usenet = a.manifestUrl == Addon.usenet.manifestUrl;
    final phone = Layout.isPhone(context);
    final logo = ClipRRect(
      borderRadius: BorderRadius.circular(15),
      child: SizedBox.square(
        dimension: 46,
        child: a.logo == null
            ? _Initial(a.name)
            : CachedNetworkImage(imageUrl: a.logo!, fit: BoxFit.cover, errorWidget: (_, _, _) => _Initial(a.name)),
      ),
    );
    final controls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _IconAction(icon: Icons.arrow_upward_rounded, tooltip: tr('Move up'), onTap: first ? null : () => Addons.move(a, -1)),
        _IconAction(icon: Icons.arrow_downward_rounded, tooltip: tr('Move down'), onTap: last ? null : () => Addons.move(a, 1)),
        if (a.configureUrl != null)
          _IconAction(
            icon: Icons.tune_rounded,
            tooltip: tr('Configure (then paste the new link above)'),
            onTap: () => launchUrl(Uri.parse(a.configureUrl!), mode: LaunchMode.externalApplication),
          ),
        // which of its plugins are enabled, which catalogs to browse, and what its plugins said (a TV has no log of
        // its own to read)
        if (a.plugins) _IconAction(icon: Icons.checklist_rounded, tooltip: tr('Enabled plugins'), onTap: () => _showEnabledPlugins(context, a)),
        if (a.cloudstream) _IconAction(icon: Icons.checklist_rounded, tooltip: tr('Pick extensions'), onTap: () => _showExtensions(context, a)),
        if (a.plugins) _IconAction(icon: Icons.view_carousel_outlined, tooltip: tr('Catalogs to browse'), onTap: () => _showPluginCatalogs(context, a)),
        // which of a Stremio addon's catalogs are rows on Home (as a plugin repository's, above)
        if (!a.plugins && !a.builtIn && _AddonCatalogList.listed(a).isNotEmpty)
          _IconAction(icon: Icons.view_carousel_outlined, tooltip: tr('Rows on Home'), onTap: () => _showAddonCatalogs(context, a)),
        if (a.plugins) _IconAction(icon: Icons.receipt_long_rounded, tooltip: tr('Plugin log'), onTap: () => _showPluginLog(context)),
        // built-in Usenet is set up on a tab of its own
        if (usenet) _IconAction(icon: Icons.tune_rounded, tooltip: tr('Usenet settings'), onTap: () => _openUsenetTab(context)),
        // a built-in addon is part of the app: it is turned off, not removed
        if (!a.builtIn)
          _IconAction(
            icon: Icons.delete_outline_rounded,
            tooltip: tr('Remove'),
            danger: true,
            onTap: () {
              Addons.remove(a);
              showToast(context, Text(tr('Removed {name}', {'name': a.name}), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.delete_outline_rounded);
            },
          ),
        const SizedBox(width: 8),
        // (built-in Usenet's first time on shows its notice first)
        _Switch(value: a.enabled, onChanged: (on) => _setAddonOn(context, a, on)),
      ],
    );
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ownText(a.name, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: a.enabled ? VyseColors.text : VyseColors.textDim)),
            if (a.version.isNotEmpty) ownText('v${a.version}', style: TextStyle(fontSize: 12, color: VyseColors.textFaint)),
            for (final tag in a.categoryTags) _Kind(tr(tag.label), _categoryIcon(tag.label), accent: tag.adult),
            if (!a.builtIn)
              ValueListenableBuilder<Map<String, AddonHealth>>(
                valueListenable: Addons.health,
                builder: (context, map, _) {
                  final status = map[a.manifestUrl] ?? AddonHealth.unknown;
                  if (status == AddonHealth.unknown) return const SizedBox.shrink();
                  final ok = status == AddonHealth.ok;
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(shape: BoxShape.circle, color: ok ? const Color(0xFF3DDC97) : const Color(0xFFFF6B6B)),
                      ),
                      const SizedBox(width: 4),
                      ownText(ok ? tr('Reachable') : tr('Unreachable'), style: TextStyle(fontSize: 11.5, color: ok ? const Color(0xFF3DDC97) : const Color(0xFFFF6B6B), fontWeight: FontWeight.w600)),
                    ],
                  );
                },
              ),
            if (a.builtIn) _Kind(tr('Built in'), Icons.verified_outlined),
            if (a.plugins) _Kind(tr('Plugins'), Icons.code_rounded),
            if (a.catalogs.isNotEmpty || a.manifestUrl == Addon.tmdb.manifestUrl) _Kind(tr('Catalogs'), Icons.view_carousel_outlined),
            if (a.meta) _Kind(tr('Details'), Icons.info_outline_rounded),
            if (a.streams) _Kind(tr('Sources'), Icons.play_circle_outline_rounded),
            if (a.subtitles) _Kind(tr('Subtitles'), Icons.closed_caption_outlined),
          ],
        ),
        if (a.description.isNotEmpty) ...[
          const SizedBox(height: 5),
          Text(tr(a.description), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: VyseColors.textDim, height: 1.35)),
        ],
        // built-in Usenet: what it still needs before it can search
        if (usenet) _UsenetAddonNote(on: a.enabled),
        // TMDB off with nothing in its place: say what that leaves
        if (a.manifestUrl == Addon.tmdb.manifestUrl && !a.enabled && Addons.catalogAddons.isEmpty) ...[
          const SizedBox(height: 6),
          Text(
            tr('With TMDB off and no metadata addon on, Home, Discover and search have nothing to show.'),
            style: const TextStyle(fontSize: 12.5, color: _danger, height: 1.35),
          ),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: phone
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [logo, const SizedBox(width: 14), Expanded(child: info)]),
                const SizedBox(height: 10),
                Align(alignment: AlignmentDirectional.centerEnd, child: controls),
              ],
            )
          : Row(
              children: [
                logo,
                const SizedBox(width: 16),
                Expanded(child: info),
                const SizedBox(width: 16),
                controls,
              ],
            ),
    );
  }
}

class _Initial extends StatelessWidget {
  const _Initial(this.name);
  final String name;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: VyseColors.accent.withValues(alpha: .18),
    child: Center(
      child: ownText(name.isEmpty ? '?' : name.characters.first.toUpperCase(), style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
    ),
  );
}

IconData _categoryIcon(String label) => switch (label) {
  '18+' => Icons.local_fire_department_rounded,
  'Shorts' => Icons.smart_display_rounded,
  'Anime' => Icons.auto_awesome_rounded,
  'Asian Drama' => Icons.theaters_rounded,
  'Manga' => Icons.menu_book_outlined,
  'Novels' => Icons.history_edu_outlined,
  'Movies' => Icons.movie_outlined,
  'Series' => Icons.tv_rounded,
  _ => Icons.category_outlined,
};

class _Kind extends StatelessWidget {
  const _Kind(this.label, this.icon, {this.accent = false});
  final String label;
  final IconData icon;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final fg = accent ? VyseColors.accent : VyseColors.textDim;
    final bg = accent ? VyseColors.accent.withValues(alpha: .16) : VyseColors.ink.withValues(alpha: .07);
    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(7, 3, 9, 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(26)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: fg),
          const SizedBox(width: 4),
          ownText(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: fg)),
        ],
      ),
    );
  }
}

class _IconAction extends StatelessWidget {
  const _IconAction({required this.icon, required this.tooltip, required this.onTap, this.danger = false});
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Pressable(
      onTap: onTap ?? () {},
      builder: (context, hovered, _) => Container(
        width: 34,
        height: 34,
        decoration: Look.box(
          borderRadius: BorderRadius.circular(13),
          color: onTap != null && hovered ? (danger ? _danger.withValues(alpha: .14) : VyseColors.ink.withValues(alpha: .08)) : Colors.transparent,
        ),
        child: Icon(
          icon,
          size: 18,
          color: onTap == null
              ? VyseColors.textFaint.withValues(alpha: .4)
              : danger
                  ? _danger.withValues(alpha: hovered ? 1 : .82)
                  : VyseColors.textDim,
        ),
      ),
    ),
  );
}

// ── Sources ──

/// Settings → Sources: the film and TV sources in the order the player asks them, each with a
/// switch. Drag a row by its handle or use the arrows; the order is saved and synced.
class _SourcesTab extends StatelessWidget {
  const _SourcesTab();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([AppSettings.sourceOrder, AppSettings.sourcesOff, AppSettings.sourcesAllAtOnce, FebBox.signedIn]),
    builder: (context, _) {
      final list = orderedFilmSources();
      final firstOn = list.indexWhere(filmSourceOn);
      final onCount = list.where(filmSourceOn).length;
      final together = askAllSourcesAtOnce;
      void save(int from, int to) {
        final next = [...list];
        next.insert(to, next.removeAt(from));
        setFilmSourceOrder(next);
      }

      return Column(children: [
        const _FebBoxSection(),
        _Section(
        title: tr('Film and TV sources'),
        subtitle: together
            ? tr('When a film or episode starts, every source that is on is asked at once, and the best link of the first few seconds '
                'plays (Playback > Preferred quality; on Automatic, the first that plays). '
                'Switch a source off to leave it out; the order is the one the player lists them in. Anime has servers of its own.')
            : tr('When a film or episode starts these are asked from the top down, and the first to answer plays. '
                'Drag a row or use the arrows to change the order; switch one off to skip it. Anime has servers of its own.'),
        children: [
          _Row(
            title: tr('Ask every source at once'),
            subtitle: tr('Instead of one after another. Links are gathered for up to five seconds and the best plays, and the other '
                "sources keep looking while you watch: their links show up in the player's Sources menu as they come. "
                'Uses more data at the start. This device only'),
            trailing: _Toggle(AppSettings.sourcesAllAtOnce),
          ),
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: list.length,
            // ignore: deprecated_member_use
            onReorder: reorderTo(save),
            proxyDecorator: (child, _, _) => Material(
              color: Colors.transparent,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0xFF1D1D20),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: child,
              ),
            ),
            itemBuilder: (context, i) => _SourceRow(
              key: ValueKey(list[i].id),
              source: list[i],
              index: i,
              count: list.length,
              first: !together && i == firstOn,
              // the last one on stays on: with none, nothing would play
              locked: onCount == 1 && filmSourceOn(list[i]),
              onMove: (d) => save(i, i + d),
            ),
          ),
          _Row(
            title: tr('Default order'),
            subtitle: tr('Movy first and every source on'),
            trailing: _SmallButton(
              label: tr('Reset'),
              icon: Icons.restart_alt_rounded,
              onTap: () {
                AppSettings.sourceOrder.set('');
                AppSettings.sourcesOff.set('');
              },
            ),
          ),
        ],
        ),
      ]);
    },
  );
}

/// Settings → Sources → FebBox, above the list: your FebBox account's "ui" token. FebBox checks
/// it; a valid account's token is kept in the keychain, and the FebBox source is switched on
/// and put first in the list below.
class _FebBoxSection extends StatefulWidget {
  const _FebBoxSection();

  @override
  State<_FebBoxSection> createState() => _FebBoxSectionState();
}

class _FebBoxSectionState extends State<_FebBoxSection> {
  bool _stale = false; // FebBox no longer takes the saved token

  @override
  void initState() {
    super.initState();
    if (FebBox.signedIn.value && FebBox.user.value == null) _look();
  }

  /// Whose the saved token is, for the row. (FebBox not reached: the row says a token is
  /// saved, and no more.)
  Future<void> _look() async {
    try {
      final u = await FebBox.check();
      if (mounted) setState(() => _stale = u == null);
    } catch (_) {}
  }

  Future<void> _ask() async {
    final u = await showVyseDialog<FebBoxUser>(context: context, builder: (_) => const _FebBoxTokenDialog());
    if (u == null || !mounted) return;
    setState(() => _stale = false);
    showToast(context, Text(tr('FebBox is on and asked first'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.check_circle_rounded);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([FebBox.signedIn, FebBox.user]),
    builder: (context, _) {
      final on = FebBox.signedIn.value;
      final u = FebBox.user.value;
      return _Section(
        title: tr('FebBox'),
        subtitle: tr("Films and shows from your own FebBox account. Its token stays in this device's keychain and never goes to your VyseTV account."),
        children: [
          _Row(
            title: !on ? tr('FebBox UI token') : (_stale ? tr('Token not accepted') : (u == null ? tr('Token saved') : tr('Signed in'))),
            subtitle: !on
                ? tr('Add it, and FebBox is switched on and asked first')
                : _stale
                ? tr('FebBox no longer takes the saved token. Add a new one')
                : (u?.describe ?? tr('FebBox is asked with it')),
            trailing: on ? null : _SmallButton(label: tr('Add token'), icon: Icons.key_rounded, primary: true, onTap: _ask),
            below: !on
                ? null
                : Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _SmallButton(label: tr('Change token'), icon: Icons.key_rounded, onTap: _ask),
                      _SmallButton(
                        label: tr('Remove'),
                        icon: Icons.logout_rounded,
                        danger: true,
                        onTap: () {
                          setState(() => _stale = false);
                          FebBox.signOut();
                        },
                      ),
                    ],
                  ),
          ),
        ],
      );
    },
  );
}

/// The box the FebBox token is pasted into. "Check and save" asks FebBox whose it is: a token
/// FebBox doesn't take stays in the box with the reason under it, and nothing is saved.
class _FebBoxTokenDialog extends StatefulWidget {
  const _FebBoxTokenDialog();

  @override
  State<_FebBoxTokenDialog> createState() => _FebBoxTokenDialogState();
}

class _FebBoxTokenDialogState extends State<_FebBoxTokenDialog> {
  final _token = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _token.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final text = _token.text.trim();
    if (_busy || text.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    FebBoxUser? u;
    var problem = tr("FebBox didn't accept that token. Check you copied all of it");
    try {
      u = await FebBox.signIn(text);
    } catch (_) {
      problem = tr("Couldn't reach FebBox. Try again in a moment");
    }
    if (!mounted) return;
    if (u != null) return Navigator.pop(context, u);
    setState(() {
      _busy = false;
      _error = problem;
    });
  }

  @override
  Widget build(BuildContext context) => VyseAlertDialog(
    backgroundColor: VyseColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    title: Text(tr('FebBox UI token'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr('Sign in at febbox.com in a browser, then copy the value of its "ui" cookie and paste it here.'),
            style: TextStyle(color: VyseColors.textDim, height: 1.35),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _token,
            autofocus: true,
            enabled: !_busy,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _check(),
            cursorColor: VyseColors.accent,
            style: const TextStyle(fontSize: 14),
            decoration: InputDecoration(
              hintText: tr('Paste your FebBox UI token'),
              hintStyle: TextStyle(color: VyseColors.textFaint, fontSize: 14),
              errorText: _error,
              errorMaxLines: 3,
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: Text(tr('Cancel'))),
      TextButton(
        onPressed: _busy || _token.text.trim().isEmpty ? null : _check,
        child: ownText(_busy ? tr('Checking…') : tr('Check and save'), style: const TextStyle(fontWeight: FontWeight.w700)),
      ),
    ],
  );
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({
    super.key,
    required this.source,
    required this.index,
    required this.count,
    required this.first,
    required this.locked,
    required this.onMove,
  });
  final FilmSource source;
  final int index;
  final int count;
  final bool first;
  final bool locked;
  final ValueChanged<int> onMove;

  @override
  Widget build(BuildContext context) {
    final s = source;
    final on = filmSourceOn(s);
    final ready = filmSourceReady(s); // (FebBox: only with its token on this device)
    final phone = Layout.isPhone(context);
    final handle = ReorderableDragStartListener(
      index: index,
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: Padding(
          padding: EdgeInsetsDirectional.only(end: 10),
          child: Icon(Icons.drag_indicator_rounded, size: 20, color: VyseColors.textFaint),
        ),
      ),
    );
    final badge = AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: Look.box(
        borderRadius: BorderRadius.circular(13),
        color: on ? VyseColors.accent.withValues(alpha: .16) : VyseColors.ink.withValues(alpha: .06),
      ),
      child: ownText(
        '${index + 1}',
        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: on ? VyseColors.accent : VyseColors.textFaint),
      ),
    );
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ownText(s.name, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: on ? VyseColors.text : VyseColors.textDim)),
            if (first) _Kind(tr('Asked first'), Icons.bolt_rounded),
            if (s.filmsOnly) _Kind(tr('Films only'), Icons.movie_outlined),
            if (s.showsOnly) _Kind(tr('Shows only'), Icons.live_tv_rounded),
            if (!ready) _Kind(tr('Needs its token'), Icons.key_rounded) else if (!on) _Kind(tr('Off'), Icons.block_rounded),
          ],
        ),
        const SizedBox(height: 4),
        Text(tr(s.note), style: TextStyle(fontSize: 12.5, color: VyseColors.textDim, height: 1.35)),
      ],
    );
    final controls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _IconAction(icon: Icons.arrow_upward_rounded, tooltip: tr('Move up'), onTap: index == 0 ? null : () => onMove(-1)),
        _IconAction(icon: Icons.arrow_downward_rounded, tooltip: tr('Move down'), onTap: index == count - 1 ? null : () => onMove(1)),
        const SizedBox(width: 8),
        Tooltip(
          message: !ready ? tr('Add its token above first') : (locked ? tr('At least one source stays on') : (on ? tr('Skip this source') : tr('Use this source'))),
          child: _Switch(value: on, onChanged: (v) => locked || !ready ? null : setFilmSourceOn(s, v)),
        ),
      ],
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (index > 0) Divider(height: 1, thickness: 1, color: VyseColors.stroke),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: phone
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [handle, badge, const SizedBox(width: 14), Expanded(child: info)]),
                    const SizedBox(height: 8),
                    Align(alignment: AlignmentDirectional.centerEnd, child: controls),
                  ],
                )
              : Row(children: [handle, badge, const SizedBox(width: 16), Expanded(child: info), const SizedBox(width: 16), controls]),
        ),
      ],
    );
  }
}

// ───────────────────────── Debrid ─────────────────────────

/// Settings → Debrid: pick a service, paste its key (checked with the service, kept in the
/// keychain), and torrents play from its servers instead of peer to peer.
class _DebridTab extends StatefulWidget {
  const _DebridTab();

  @override
  State<_DebridTab> createState() => _DebridTabState();
}

class _DebridTabState extends State<_DebridTab> {
  final _key = TextEditingController();
  bool _show = false;
  bool _busy = false;
  String? _message;
  bool _failed = false;
  String? _account; // who the saved key belongs to

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final p = Debrid.provider;
    _key.clear();
    _account = null;
    _message = null;
    if (p == null) {
      if (mounted) setState(() {});
      return;
    }
    final k = await Debrid.keyOf(p) ?? '';
    if (!mounted || Debrid.provider != p) return;
    setState(() => _key.text = k);
    if (k.isEmpty) return;
    final user = await Debrid.verify(p, k);
    if (!mounted || Debrid.provider != p) return;
    setState(() {
      _account = user == null ? null : Debrid.describe(user);
      _failed = user == null;
      _message = user == null ? tr("{label} didn't accept the saved key. Paste a new one.", {'label': p.label}) : null;
    });
  }

  void _pick(DebridProvider? p) {
    AppSettings.debridProvider.set(p?.id ?? '');
    _load();
  }

  Future<void> _save() async {
    final p = Debrid.provider;
    final k = _key.text.trim();
    if (p == null || _busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    if (k.isEmpty) {
      await Debrid.saveKey(p, '');
      _account = null;
      _failed = false;
      _message = tr('Key removed.');
    } else {
      final user = await Debrid.verify(p, k);
      if (user == null) {
        _failed = true;
        _message = tr("{label} didn't accept that key. Check you copied all of it.", {'label': p.label});
      } else {
        await Debrid.saveKey(p, k);
        _failed = false;
        _account = Debrid.describe(user);
        _message = tr('Connected to {label}.', {'label': p.label});
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([AppSettings.debridProvider, AppSettings.debridOn, Debrid.keyed]),
    builder: (context, _) {
      final p = Debrid.provider;
      return Column(
        children: [
          _Section(
            title: tr('Service'),
            subtitle: tr('A debrid service downloads the torrent on its own servers and streams it to you over HTTPS. Nothing is shared peer to peer from your device.'),
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 18),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final o in <DebridProvider?>[null, ...DebridProvider.values])
                      Pressable(
                        onTap: () => _pick(o),
                        builder: (context, hovered, _) {
                          final on = o == p;
                          return AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                            decoration: Look.box(
                              borderRadius: BorderRadius.circular(14),
                              color: on ? VyseColors.ink.withValues(alpha: .16) : VyseColors.ink.withValues(alpha: hovered ? .08 : .04),
                            ),
                            child: Row(mainAxisSize: MainAxisSize.min, children: [
                              ownText(o?.label ?? tr('None'), style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: on ? VyseColors.text : VyseColors.textDim)),
                              if (o != null && Debrid.keyed.value.contains(o)) ...[
                                const SizedBox(width: 8),
                                const Icon(Icons.check_circle_rounded, size: 15, color: Color(0xFF3DDC97)),
                              ],
                            ]),
                          );
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (p != null)
            _Section(
              title: tr('{label} key', {'label': p.label}),
              subtitle: tr("Kept in this device's keychain. It never goes to your VyseTV account."),
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _key,
                              enabled: !_busy,
                              obscureText: !_show,
                              onSubmitted: (_) => _save(),
                              onChanged: (_) => setState(() {}),
                              style: const TextStyle(fontSize: 14),
                              decoration: InputDecoration(
                                hintText: tr('Paste your {label} API key', {'label': p.label}),
                                hintStyle: TextStyle(color: VyseColors.textFaint),
                                isDense: true,
                                filled: true,
                                fillColor: VyseColors.ink.withValues(alpha: .05),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                                prefixIcon: Icon(Icons.key_rounded, size: 18, color: VyseColors.textDim),
                                suffixIcon: IconButton(
                                  tooltip: _show ? tr('Hide') : tr('Show'),
                                  iconSize: 18,
                                  color: VyseColors.textDim,
                                  onPressed: () => setState(() => _show = !_show),
                                  icon: Icon(_show ? Icons.visibility_off_rounded : Icons.visibility_rounded),
                                ),
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: VyseColors.stroke)),
                                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: VyseColors.stroke)),
                                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: VyseColors.accent.withValues(alpha: .7))),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          _busy
                              ? const SizedBox(width: 92, child: Center(child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))))
                              : _SmallButton(
                                  label: _key.text.trim().isEmpty && Debrid.keyed.value.contains(p) ? tr('Remove') : tr('Save'),
                                  icon: Icons.check_rounded,
                                  primary: true,
                                  onTap: _save,
                                ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(children: [
                        Pressable(
                          onTap: () => launchUrl(Uri.parse(p.keyPage), mode: LaunchMode.externalApplication),
                          builder: (context, hovered, _) => Text(
                            tr('Get your key from {label} ↗', {'label': p.label}),
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: hovered ? VyseColors.text : VyseColors.accent),
                          ),
                        ),
                        const Spacer(),
                        if (_account != null)
                          Row(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(Icons.verified_rounded, size: 16, color: Color(0xFF3DDC97)),
                            const SizedBox(width: 6),
                            ownText(_account!, style: TextStyle(fontSize: 13, color: VyseColors.textDim)),
                          ]),
                      ]),
                      if (_message != null) ...[
                        const SizedBox(height: 10),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(_failed ? Icons.error_outline_rounded : Icons.check_circle_rounded, size: 16, color: _failed ? _danger : const Color(0xFF3DDC97)),
                            const SizedBox(width: 8),
                            Expanded(child: ownText(_message!, style: TextStyle(fontSize: 13, color: _failed ? _danger : VyseColors.textDim, height: 1.35))),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          _Section(
            title: tr('Streaming'),
            children: [
              _Row(
                title: tr('Play torrents through debrid'),
                subtitle: Debrid.active
                    ? tr('On: torrents play from {name} instead of peer to peer. In a watch party you host, everyone streams your link.', {'name': Debrid.name})
                    : p == null
                    ? tr('Pick a service and save its key first.')
                    : !Debrid.keyed.value.contains(p)
                    ? tr('Save your {label} key first.', {'label': p.label})
                    : tr('Off: torrents play peer to peer (when P2P streaming is allowed in Playback).'),
                trailing: _Toggle(AppSettings.debridOn),
              ),
              _Row(
                title: tr('Sync debrid keys across my devices'),
                subtitle: tr('Opt-in: saves your debrid API keys to your VyseTV account so other signed-in devices receive them automatically'),
                trailing: ValueListenableBuilder<bool>(
                  valueListenable: AppSettings.syncDebridKeys,
                  builder: (context, v, _) => _Switch(
                    value: v,
                    onChanged: (next) {
                      AppSettings.syncDebridKeys.set(next);
                      if (next) Debrid.syncRevision.value++;
                    },
                  ),
                ),
              ),
            ],
          ),
        ],
      );
    },
  );
}
