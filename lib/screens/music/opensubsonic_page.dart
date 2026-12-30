// OpenSubsonic / Subsonic server browser (compatible with Caye, Navidrome, Airsonic, Gonic).
// Credentials are stored with FlutterSecureStorage and sent via salted MD5 tokens.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../data/servers/opensubsonic_client.dart';
import '../../models/music/music_track.dart';
import '../../widgets/ambient.dart';
import '../../widgets/common.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import 'music_detail_pages.dart' show playTracks;

void openSubsonicPage(BuildContext context) =>
    Navigator.of(context).push(ShellRoute(child: const OpenSubsonicPage()));

class OpenSubsonicPage extends StatefulWidget {
  const OpenSubsonicPage({super.key});

  @override
  State<OpenSubsonicPage> createState() => _OpenSubsonicPageState();
}

class _OpenSubsonicPageState extends State<OpenSubsonicPage> {
  static const _prefUrl = 'subsonic.url';
  static const _prefUser = 'subsonic.user';
  static const _secPass = 'vyse.subsonic.pass';
  static const _storage = FlutterSecureStorage();

  final _scroll = ScrollController();
  final _urlCtrl = TextEditingController();
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();

  OpenSubsonicClient? _client;
  List<SubsonicAlbum> _albums = const [];
  bool _busy = false;
  String? _status;

  @override
  void initState() {
    super.initState();
    _loadSaved();
  }

  @override
  void dispose() {
    _client?.close();
    _scroll.dispose();
    _urlCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadSaved() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final url = prefs.getString(_prefUrl) ?? '';
      final user = prefs.getString(_prefUser) ?? '';
      String pass = '';
      try {
        pass = await _storage.read(key: _secPass) ?? '';
      } catch (_) {}
      if (!mounted) return;
      _urlCtrl.text = url;
      _userCtrl.text = user;
      _passCtrl.text = pass;
      if (url.isNotEmpty && user.isNotEmpty && pass.isNotEmpty) {
        unawaited(_connect());
      }
    } catch (_) {}
  }

  Future<void> _connect() async {
    final url = _urlCtrl.text.trim();
    final user = _userCtrl.text.trim();
    final pass = _passCtrl.text;
    if (url.isEmpty || user.isEmpty || pass.isEmpty) {
      setState(() => _status = 'Server URL, username & password required');
      return;
    }
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final client = OpenSubsonicClient(OpenSubsonicConfig(baseUrl: url, username: user, password: pass));
      final ok = await client.ping();
      if (!ok) {
        client.close();
        if (mounted) {
          setState(() {
            _busy = false;
            _status = 'Ping failed';
          });
        }
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefUrl, url);
      await prefs.setString(_prefUser, user);
      try {
        await _storage.write(key: _secPass, value: pass);
      } catch (_) {}
      final albums = await client.getAlbumList(type: 'newest', size: 40);
      _client?.close();
      if (!mounted) {
        client.close();
        return;
      }
      setState(() {
        _client = client;
        _albums = albums;
        _busy = false;
        _status = 'Connected (${albums.length})';
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = '$e';
        });
      }
    }
  }

  Future<void> _playAlbum(SubsonicAlbum album) async {
    final client = _client;
    if (client == null) return;
    try {
      final tracks = await client.getAlbumTracks(album.id);
      if (tracks.isEmpty) {
        if (mounted) showToast(context, ownText(album.name), icon: Icons.album_rounded);
        return;
      }
      final mapped = [
        for (final t in tracks)
          MusicTrack(
            id: 'subsonic:${t.id}',
            title: t.title,
            artist: t.artist ?? album.artist ?? '',
            album: t.album ?? album.name,
            durationSeconds: t.durationSeconds,
            coverUrl: t.coverArt != null ? client.coverArtUrl(t.coverArt!) : (album.coverArt != null ? client.coverArtUrl(album.coverArt!) : ''),
            previewUrl: client.streamUrl(t.id),
          ),
      ];
      if (!mounted) return;
      await playTracks(mapped);
    } catch (e) {
      if (mounted) showToast(context, ownText('$e'), icon: Icons.error_outline_rounded);
    }
  }

  @override
  Widget build(BuildContext context) {
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final phone = Layout.isPhone(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 34);

    return ColoredBox(
      color: Ambient.base(context),
      child: Stack(children: [
        const PositionedDirectional(top: -220, end: -160, child: PageGlow()),
        PageScrollbar(
          controller: _scroll,
          child: CustomScrollView(
            controller: _scroll,
            slivers: [
              SliverPadding(
                padding: EdgeInsetsDirectional.fromSTEB(inset, top, right, 20),
                sliver: SliverToBoxAdapter(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      GlassIconButton(
                        icon: Icons.arrow_back_rounded,
                        label: tr('Back'),
                        size: 40,
                        onTap: () => Navigator.of(context).maybePop(),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ownText(
                          'OpenSubsonic',
                          style: TextStyle(fontSize: phone ? 22 : 28, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 16),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          color: VyseColors.surfaceHi,
                          border: Border.all(color: VyseColors.stroke),
                        ),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          TextField(
                            controller: _urlCtrl,
                            decoration: const InputDecoration(hintText: 'https://music.example.com'),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _userCtrl,
                            decoration: InputDecoration(hintText: tr('Username')),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _passCtrl,
                            obscureText: true,
                            decoration: InputDecoration(hintText: tr('Password')),
                          ),
                          const SizedBox(height: 14),
                          Row(children: [
                            PillButton(
                              primary: true,
                              icon: _busy ? Icons.hourglass_top_rounded : Icons.link_rounded,
                              label: _busy ? tr('Loading…') : tr('Save'),
                              onTap: _busy ? () {} : _connect,
                            ),
                            if (_status != null) ...[
                              const SizedBox(width: 12),
                              Expanded(
                                child: ownText(
                                  _status!,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 12.5, color: VyseColors.textDim),
                                ),
                              ),
                            ],
                          ]),
                        ]),
                      ),
                    ),
                  ]),
                ),
              ),
              if (_albums.isNotEmpty)
                SliverPadding(
                  padding: EdgeInsetsDirectional.fromSTEB(inset, 0, right, pageBottom(context)),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: phone ? 170 : 200,
                      mainAxisSpacing: 14,
                      crossAxisSpacing: 14,
                      childAspectRatio: 0.78,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, i) {
                        final a = _albums[i];
                        final art = a.coverArt != null ? _client?.coverArtUrl(a.coverArt!) : null;
                        return Pressable(
                          focusRadius: 12,
                          onTap: () => _playAlbum(a),
                          builder: (context, hovered, _) => Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(12),
                                  child: NetImage(url: art, fallback: Icons.album_rounded),
                                ),
                              ),
                              const SizedBox(height: 6),
                              ownText(a.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                              ownText(a.artist ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: VyseColors.textDim)),
                            ],
                          ),
                        );
                      },
                      childCount: _albums.length,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ]),
    );
  }
}
