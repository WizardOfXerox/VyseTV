import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../data/playback/outside_play.dart';
import '../../data/servers/network_shares.dart';
import '../../dpad/dpad_root.dart' show backBindings;
import '../../widgets/common.dart';
import '../../widgets/section_chrome.dart' show BackLink, EmptyState, pageBottom, pageRight;
import '../search/open_link.dart' show playDirect;

/// Inline browser & manager for WebDAV, DLNA / UPnP MediaServers, and mounted SMB / LAN shares.
class NetworkSharesCard extends StatefulWidget {
  const NetworkSharesCard({super.key});

  @override
  State<NetworkSharesCard> createState() => _NetworkSharesCardState();
}

class _NetworkSharesCardState extends State<NetworkSharesCard> {
  Future<List<DlnaServer>>? _dlna;
  bool _busyDlna = false;

  @override
  void initState() {
    super.initState();
    unawaited(NetworkShareStore.load());
  }

  Future<void> _addShare(NetworkShareKind kind) async {
    final nameCtrl = TextEditingController();
    final urlCtrl = TextEditingController(text: kind == NetworkShareKind.webdav ? 'https://' : r'\\server\share');
    final userCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: VyseColors.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: VyseColors.stroke)),
        title: Text(kind == NetworkShareKind.webdav ? 'Add WebDAV server' : 'Add SMB / LAN folder',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: nameCtrl, decoration: InputDecoration(labelText: tr('Name (optional)'))),
              const SizedBox(height: 10),
              TextField(
                controller: urlCtrl,
                decoration: InputDecoration(
                  labelText: kind == NetworkShareKind.webdav ? tr('WebDAV URL') : r'Share path (\\NAS\Media or /mnt/nas)',
                ),
              ),
              if (kind == NetworkShareKind.webdav) ...[
                const SizedBox(height: 10),
                TextField(controller: userCtrl, decoration: InputDecoration(labelText: tr('Username (optional)'))),
                const SizedBox(height: 10),
                TextField(controller: passCtrl, obscureText: true, decoration: InputDecoration(labelText: tr('Password (optional)'))),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Save'))),
        ],
      ),
    );
    if (saved == true && urlCtrl.text.trim().isNotEmpty) {
      final rawUrl = urlCtrl.text.trim();
      final name = nameCtrl.text.trim().isEmpty ? rawUrl : nameCtrl.text.trim();
      await NetworkShareStore.save(NetworkShare(
        id: '${DateTime.now().microsecondsSinceEpoch}',
        name: name,
        kind: kind,
        url: rawUrl,
        username: userCtrl.text.trim(),
        password: passCtrl.text,
      ));
    }
    nameCtrl.dispose();
    urlCtrl.dispose();
    userCtrl.dispose();
    passCtrl.dispose();
  }

  void _scanDlna() {
    setState(() {
      _busyDlna = true;
      _dlna = NetworkShareStore.discoverDlnaServers().whenComplete(() {
        if (mounted) setState(() => _busyDlna = false);
      });
    });
  }

  void _openShare(NetworkShare share) => Navigator.of(context).push(ShellRoute<void>(
    child: _ShareBrowserPage(
      title: share.name,
      load: (loc) => share.kind == NetworkShareKind.webdav
          ? NetworkShareStore.listWebDav(share, loc.isEmpty ? share.url : loc)
          : NetworkShareStore.listSmbOrLocalPath(loc.isEmpty ? share.url : loc),
      rootLocation: share.url,
    ),
  ));

  void _openDlna(DlnaServer srv) => Navigator.of(context).push(ShellRoute<void>(
    child: _ShareBrowserPage(
      title: srv.name,
      load: (loc) => NetworkShareStore.browseDlna(srv.controlUrl, objectId: loc.isEmpty ? '0' : loc),
      rootLocation: '0',
    ),
  ));

  @override
  Widget build(BuildContext context) {
    return Glass(
      radius: 18,
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('Network Shares & LAN Media'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text(
          tr('Browse and play videos directly over WebDAV, DLNA / UPnP, or mounted SMB folders.'),
          style: TextStyle(fontSize: 12.5, color: VyseColors.textDim),
        ),
        const SizedBox(height: 14),
        Wrap(spacing: 8, runSpacing: 8, children: [
          PillButton(icon: Icons.cloud_queue_rounded, label: tr('Add WebDAV'), onTap: () => _addShare(NetworkShareKind.webdav)),
          PillButton(icon: Icons.folder_shared_outlined, label: tr('Add SMB folder'), onTap: () => _addShare(NetworkShareKind.smb)),
          PillButton(
            icon: _busyDlna ? Icons.hourglass_top_rounded : Icons.cast_connected_rounded,
            label: _busyDlna ? tr('Scanning DLNA…') : tr('Scan DLNA'),
            onTap: _busyDlna ? null : _scanDlna,
          ),
        ]),
        ValueListenableBuilder<List<NetworkShare>>(
          valueListenable: NetworkShareStore.shares,
          builder: (context, list, _) {
            if (list.isEmpty) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('Saved shares'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: VyseColors.textFaint)),
                  const SizedBox(height: 6),
                  for (final s in list)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(children: [
                        Expanded(
                          child: Pressable(
                            onTap: () => _openShare(s),
                            builder: (ctx, hovered, _) => Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(10),
                                color: VyseColors.ink.withValues(alpha: hovered ? .08 : .04),
                              ),
                              child: Row(children: [
                                Icon(s.kind == NetworkShareKind.webdav ? Icons.language_rounded : Icons.folder_open_rounded,
                                    size: 18, color: VyseColors.textDim),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                    Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                                    Text(s.url, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: VyseColors.textDim)),
                                  ]),
                                ),
                              ]),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Pressable(
                          tooltip: tr('Remove share'),
                          onTap: () => NetworkShareStore.remove(s.id),
                          builder: (_, hovered, _) => Padding(
                            padding: const EdgeInsets.all(8),
                            child: Icon(Icons.delete_outline_rounded, size: 18, color: hovered ? VyseColors.text : VyseColors.textFaint),
                          ),
                        ),
                      ]),
                    ),
                ],
              ),
            );
          },
        ),
        if (_dlna != null)
          FutureBuilder<List<DlnaServer>>(
            future: _dlna,
            builder: (context, snap) {
              final servers = snap.data ?? const [];
              if (snap.connectionState == ConnectionState.waiting) return const SizedBox.shrink();
              if (servers.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(tr('No DLNA media servers responded on this LAN.'), style: TextStyle(fontSize: 12, color: VyseColors.textFaint)),
                );
              }
              return Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final srv in servers)
                    PillButton(icon: Icons.dns_rounded, label: srv.name, onTap: () => _openDlna(srv)),
                ]),
              );
            },
          ),
      ]),
    );
  }
}

class _ShareBrowserPage extends StatefulWidget {
  const _ShareBrowserPage({required this.title, required this.load, required this.rootLocation});
  final String title;
  final Future<List<NetworkEntry>> Function(String location) load;
  final String rootLocation;

  @override
  State<_ShareBrowserPage> createState() => _ShareBrowserPageState();
}

class _ShareBrowserPageState extends State<_ShareBrowserPage> {
  final _stack = <(String title, String location)>[];
  late Future<List<NetworkEntry>> _future = widget.load(widget.rootLocation);

  void _openFolder(NetworkEntry entry) {
    setState(() {
      _stack.add((entry.name, entry.location));
      _future = widget.load(entry.location);
    });
  }

  void _up() {
    if (_stack.isEmpty) {
      Navigator.of(context).maybePop();
      return;
    }
    setState(() {
      _stack.removeLast();
      final loc = _stack.isEmpty ? widget.rootLocation : _stack.last.$2;
      _future = widget.load(loc);
    });
  }

  @override
  Widget build(BuildContext context) {
    final subtitle = _stack.isEmpty ? widget.rootLocation : _stack.map((e) => e.$1).join(' / ');
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final top = Layout.topChrome(context) + 12;
    return CallbackShortcuts(
      bindings: backBindings(_up),
      child: ColoredBox(
        color: VyseColors.bg,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: EdgeInsets.fromLTRB(inset, top, right, 10),
            child: Row(children: [
              BackLink(onTap: _up),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                  Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: VyseColors.textDim)),
                ]),
              ),
            ]),
          ),
          Expanded(
            child: FutureBuilder<List<NetworkEntry>>(
              future: _future,
              builder: (context, snap) {
                if (snap.hasError) {
                  return EmptyState(
                    icon: Icons.wifi_off_rounded,
                    title: tr("Couldn't read folder"),
                    body: '${snap.error}',
                    action: (tr('Retry'), () => setState(() => _future = widget.load(_stack.isEmpty ? widget.rootLocation : _stack.last.$2))),
                  );
                }
                final items = snap.data;
                if (items == null) return const Center(child: CircularProgressIndicator());
                if (items.isEmpty) {
                  return EmptyState(icon: Icons.folder_off_outlined, title: tr('Empty folder'), body: tr('No files or subfolders found here.'));
                }
                return ListView.builder(
                  padding: EdgeInsets.fromLTRB(inset, 8, right, pageBottom(context)),
                  itemCount: items.length,
                  itemBuilder: (context, i) {
                    final e = items[i];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Pressable(
                        onTap: () {
                          if (e.isFolder) {
                            _openFolder(e);
                          } else {
                            playDirect(
                              context,
                              DirectPlayback(
                                title: e.name,
                                url: e.location,
                                headers: e.headers,
                                label: widget.title,
                                note: 'Network share',
                              ),
                            );
                          }
                        },
                        builder: (ctx, hovered, _) => Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            color: VyseColors.ink.withValues(alpha: hovered ? .08 : .03),
                          ),
                          child: Row(children: [
                            Icon(
                              e.isFolder ? Icons.folder_rounded : (e.isPlayableVideo ? Icons.movie_rounded : Icons.insert_drive_file_outlined),
                              size: 20,
                              color: e.isFolder ? VyseColors.accent : VyseColors.textDim,
                            ),
                            const SizedBox(width: 12),
                            Expanded(child: Text(e.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))),
                            if (e.sizeBytes > 0)
                              ownText('${(e.sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB', style: TextStyle(fontSize: 12, color: VyseColors.textFaint)),
                          ]),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ]),
      ),
    );
  }
}
