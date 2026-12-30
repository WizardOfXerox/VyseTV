import 'package:flutter/material.dart';

import '../../core/accent.dart';
import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/music/music_library.dart';
import '../../data/music/yt_music.dart';
import '../../models/music/music_track.dart';
import '../../widgets/common.dart';
import '../../widgets/music_widgets.dart';
import '../../widgets/section_chrome.dart';
import 'music_detail_pages.dart' show playTracks;
import 'music_pages.dart';
import 'music_ui.dart';
import '../../widgets/liquid.dart';

/// Music's search when what was typed or pasted is a YouTube or YouTube Music playlist (its link,
/// or its id on its own): the playlist instead of results. Its cover, name, owner and songs,
/// every page of them, to play, or to keep as a playlist of yours that syncs like the others.
/// Kept before: the same button brings that copy up to date instead of making another.
class PlaylistImportView extends StatefulWidget {
  const PlaylistImportView({super.key, required this.link, required this.orSearch});
  final YtListLink link;

  /// What the search shows instead when an id typed on its own is no playlist after all.
  final WidgetBuilder orSearch;

  @override
  State<PlaylistImportView> createState() => _PlaylistImportViewState();
}

class _PlaylistImportViewState extends State<PlaylistImportView> {
  YtPlaylist? _list;
  List<MusicTrack> _tracks = const [];
  bool _done = false;
  Object? _error;
  int _run = 0;
  int _shown = 100;

  String get _source => widget.link.id;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _retry() => setState(_load);

  /// Reads the playlist from its first page to its last, showing the songs as they come.
  void _load() {
    final run = ++_run;
    _error = null;
    _done = false;
    YtMusic.instance
        .wholePlaylist(_source, onPage: (p) {
          if (mounted && run == _run) setState(() => _take(p));
        })
        .then(
          (p) {
            if (mounted && run == _run) {
              setState(() {
                _take(p);
                _done = true;
              });
            }
          },
          onError: (Object e) {
            if (mounted && run == _run) setState(() => _error = e);
          },
        );
  }

  /// The songs so far as the app's tracks, adding only the new ones (a long list comes in pages).
  void _take(YtPlaylist p) {
    final fresh = p.tracks.length < _tracks.length ? const <MusicTrack>[] : _tracks;
    _tracks = [...fresh, ...ytTracks(p.tracks.skip(fresh.length))];
    _list = p;
  }

  void _play({bool shuffled = false}) {
    if (_tracks.isNotEmpty) playTracks(_tracks, shuffled: shuffled);
  }

  Future<void> _save(YtPlaylist p, List<MyPlaylist> mine) async {
    if (!_done) {
      final left = _error != null ? tr("Some songs didn't load. Try again first.") : tr('Still loading songs: {got}', {'got': _got(p)});
      showToast(context, ownText(left), icon: Icons.hourglass_top_rounded);
      return;
    }
    // a song listed twice is kept once, as in every playlist of yours
    final seen = <String>{};
    final tracks = [for (final t in _tracks) if (seen.add(t.id)) t];
    final answer = await showVyseDialog<(String, bool)>(
      context: context,
      builder: (_) => _SaveDialog(name: mine.firstOrNull?.name ?? (p.title.isEmpty ? tr('Playlist') : p.title), songs: tracks.length, parts: MusicLibrary.fitRows(tracks).length, before: mine),
    );
    if (answer == null || !mounted) return;
    final ids = MusicLibrary.saveFromYouTube(
      source: _source,
      name: answer.$1,
      tracks: tracks,
      description: p.description,
      cover: p.thumb == null ? null : sizedArt(p.thumb, 600),
      public: answer.$2,
    );
    final name = MusicLibrary.playlist(ids.first)?.name ?? answer.$1;
    showToast(
      context,
      ownText(mine.isEmpty ? tr('Saved to your playlists: {name}', {'name': name}) : tr('Updated {name}: {songs}', {'name': name, 'songs': _songs(tracks.length)}), maxLines: 1, overflow: TextOverflow.ellipsis),
      icon: Icons.playlist_add_check_rounded,
      onTap: () {
        if (mounted) openMyPlaylist(context, ids.first);
      },
    );
  }

  String _got(YtPlaylist p) => p.count != null && p.count! > _tracks.length ? tr('{num} of {num2}', {'num': _num(_tracks.length), 'num2': _num(p.count!)}) : _num(_tracks.length);

  @override
  Widget build(BuildContext context) {
    final p = _list;
    final error = _error;
    if (p == null) {
      if (error == null) return const RowsSkeleton(rows: 6);
      if (widget.link.bare) return widget.orSearch(context);
      final gone = error is YtPlaylistUnavailable;
      final mix = gone && widget.link.mix;
      return EmptyState(
        icon: gone ? Icons.lock_outline_rounded : Icons.wifi_off_rounded,
        title: mix ? tr("That's a YouTube mix, not a playlist") : (gone ? tr("This playlist is private or doesn't exist") : tr("Couldn't load this playlist")),
        body: mix
            ? tr('YouTube makes a mix up as you listen, so there is no list to save. Paste the link of a playlist instead.')
            : gone
            ? tr('Only public and unlisted playlists can be saved. Check the link, or make the playlist public on YouTube and paste it again.')
            : tr('Check your connection and try again.'),
        action: (tr('Try again'), _retry),
      );
    }
    return ValueListenableBuilder(
      valueListenable: MusicLibrary.playlistsListenable,
      builder: (context, _, _) => _page(context, p, MusicLibrary.importedFrom(_source)),
    );
  }

  Widget _page(BuildContext context, YtPlaylist p, List<MyPlaylist> mine) {
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final n = _tracks.length;
    final saved = mine.isNotEmpty;
    final missing = _done && p.count != null && p.count! > n ? p.count! - n : 0;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      MusicHero(
        art: NetImage(url: sizedArt(p.thumb, 600), fallback: Icons.queue_music_rounded),
        kind: 'YouTube playlist',
        title: p.title.isEmpty ? tr('Playlist') : p.title,
        lines: [
          MetaLine(parts: [(p.author, null), (_songs(p.count ?? n), null)]),
          if (p.description.isNotEmpty)
            ownText(p.description, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: VyseColors.textDim)),
          if (_error != null)
            _Note(
              icon: Icons.error_outline_rounded,
              text: tr("Couldn't load every song ({got})", {'got': _got(p)}),
              action: (tr('Try again'), _retry),
            )
          else if (!_done)
            _Note(icon: Icons.downloading_rounded, text: tr('Loading songs: {got}', {'got': _got(p)}))
          else if (saved)
            _Note(
              icon: Icons.library_add_check_rounded,
              text: mine.length == 1 ? tr('In your playlists as {name}', {'name': mine.first.name}) : trn(mine.length - 1, 'In your playlists as {name} and {n} more part', 'In your playlists as {name} and {n} more parts', {'name': mine.first.name}),
              accent: true,
            )
          else if (missing > 0)
            _Note(icon: Icons.info_outline_rounded, text: trn(missing, '{n} song on it is no longer on YouTube and is left out', '{n} songs on it are no longer on YouTube and are left out', {'n': _num(missing)})),
        ],
        actions: [
          PillButton(
            primary: true,
            icon: saved ? Icons.sync_rounded : Icons.playlist_add_rounded,
            label: saved ? tr('Update my copy') : tr('Save to my playlists'),
            onTap: () => _save(p, mine),
          ),
          PillButton(icon: Icons.play_arrow_rounded, label: tr('Play'), onTap: _play),
          PillButton(icon: Icons.shuffle_rounded, label: tr('Shuffle'), onTap: () => _play(shuffled: true)),
          if (saved) RoundAction(icon: Icons.queue_music_rounded, tooltip: tr('Open my copy'), onTap: () => openMyPlaylist(context, mine.first.id)),
        ],
      ),
      if (n == 0 && _done)
        EmptyState(icon: Icons.playlist_remove_rounded, title: tr('No songs to play'), body: tr('It is empty, or every song on it has been taken off YouTube.'))
      else
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(inset - 10, 0, right - 10, 0),
          child: Column(children: [
            for (var i = 0; i < n && i < _shown; i++) TrackRow(track: _tracks[i], queue: _tracks, index: i),
          ]),
        ),
      if (n > _shown)
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(inset, 14, right, 0),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: PillButton(
              icon: Icons.expand_more_rounded,
              label: tr('Show {n} more', {'n': _num(n - _shown > 200 ? 200 : n - _shown)}),
              onTap: () => setState(() => _shown += 200),
            ),
          ),
        ),
    ]);
  }
}

/// A line under the playlist's name: where loading or saving stands.
class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text, this.action, this.accent = false});
  final IconData icon;
  final String text;
  final (String, VoidCallback)? action;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final color = accent ? accentOf(context) : VyseColors.textDim;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: Layout.isPhone(context) ? WrapAlignment.center : WrapAlignment.start,
      spacing: 8,
      runSpacing: 4,
      children: [
        Icon(icon, size: 16, color: color),
        ownText(text, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: color)),
        if (action != null)
          Pressable(
            onTap: action!.$2,
            builder: (context, hovered, _) => ownText(
              action!.$1,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                color: hovered ? accentOf(context) : VyseColors.text,
                decoration: TextDecoration.underline,
                decorationColor: hovered ? accentOf(context) : VyseColors.textDim,
              ),
            ),
          ),
      ],
    );
  }
}

/// The name to keep it under (YouTube's, or your copy's when it was kept before) and who sees it.
/// Pops the name and whether it is public.
class _SaveDialog extends StatefulWidget {
  const _SaveDialog({required this.name, required this.songs, required this.parts, required this.before});
  final String name;
  final int songs;
  final int parts;
  final List<MyPlaylist> before;

  @override
  State<_SaveDialog> createState() => _SaveDialogState();
}

class _SaveDialogState extends State<_SaveDialog> {
  late final _name = TextEditingController(text: widget.name);
  late bool _public = widget.before.firstOrNull?.public ?? true;

  bool get _update => widget.before.isNotEmpty;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _ok() {
    final name = _name.text.trim();
    Navigator.pop(context, (name.isEmpty ? widget.name : name, _public));
  }

  @override
  Widget build(BuildContext context) {
    final had = widget.before.fold<int>(0, (s, p) => s + p.tracks.length);
    final name = _name.text.trim().isEmpty ? widget.name : _name.text.trim();
    final border = OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: VyseColors.stroke));
    return VyseAlertDialog(
      backgroundColor: const Color(0xFF101118),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
      title: ownText(_update ? tr('Update your copy') : tr('Save to my playlists'), style: const TextStyle(fontWeight: FontWeight.w800)),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            controller: _name,
            maxLength: 80,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _ok(),
            decoration: InputDecoration(
              labelText: tr('Name'),
              labelStyle: TextStyle(color: VyseColors.textDim),
              filled: true,
              fillColor: Colors.white.withValues(alpha: .05),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              border: border,
              enabledBorder: border,
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: accentOf(context))),
            ),
          ),
          const SizedBox(height: 6),
          ownText(
            [
              if (_update)
                tr('Your copy has {songs}. Its songs become the {songs2} this playlist has now.', {'songs': _songs(had), 'songs2': _songs(widget.songs)})
              else
                tr('{songs}, synced to your account like your other playlists.', {'songs': _songs(widget.songs)}),
              if (widget.parts > 1)
                tr('That is more than one playlist holds, so it is kept as {parts} playlists: {name}, {name} (part 2){value}', {'parts': widget.parts, 'name': name, 'value': widget.parts > 2 ? '…' : ''}),
            ].join(' '),
            style: TextStyle(fontSize: 12.5, color: VyseColors.textDim, height: 1.4),
          ),
          if (!_update) ...[
            const SizedBox(height: 14),
            Pressable(
              onTap: () => setState(() => _public = !_public),
              builder: (context, hovered, _) => Row(children: [
                Icon(_public ? Icons.public_rounded : Icons.lock_outline_rounded, size: 20, color: VyseColors.textDim),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    ownText(_public ? tr('Public') : tr('Private'), style: const TextStyle(fontWeight: FontWeight.w700)),
                    ownText(_public ? tr('Shows on your Party profile') : tr('Only you see it'), style: TextStyle(fontSize: 12, color: VyseColors.textDim)),
                  ]),
                ),
                VyseSwitch(value: _public, activeThumbColor: accentOf(context), onChanged: (v) => setState(() => _public = v)),
              ]),
            ),
          ],
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'), style: TextStyle(color: VyseColors.text))),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: accentOf(context), foregroundColor: onAccentOf(context)),
          onPressed: _ok,
          child: ownText(_update ? tr('Update') : tr('Save'), style: const TextStyle(fontWeight: FontWeight.w800)),
        ),
      ],
    );
  }
}

/// 2140 → "2,140".
String _num(int n) {
  final s = n.abs().toString();
  final b = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

String _songs(int n) => trn(n, '{n} song', '{n} songs', {'n': _num(n)});
