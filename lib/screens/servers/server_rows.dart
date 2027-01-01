// Your own servers outside their section: their rows on Home, and the button on a title page
// that plays the title from the server that has it (media_servers/server_catalog.dart).

import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/look.dart';
import '../../core/nav.dart' show openDetails;
import '../../core/theme.dart';
import '../../core/tv_theme.dart' show tvLook;
import '../../data/app_settings.dart';
import '../../data/catalog/tmdb.dart' show Media;
import '../../media_servers/media_servers.dart';
import '../../media_servers/server_catalog.dart';
import '../../media_servers/server_playback.dart' show ServerPlayback;
import '../../widgets/common.dart';
import '../../widgets/media_rows.dart' show Shelf;
import 'server_widgets.dart';
import 'servers_page.dart' show openServerItem;

/// Opens what [on] is: VyseTV's own page for it, which then offers the server's copy, or the
/// server's page when the catalog has no such title (a home video, a film TMDB doesn't know).
Future<void> openFromServer(BuildContext context, OnServer on) async {
  final media = await ServerCatalog.mediaOf(on);
  if (!context.mounted) return;
  await (media == null ? openServerItem(context, on.server, on.item) : openDetails(context, media));
}

/// Each server's Continue watching and what was added to it last, as rows on Home. Nothing at
/// all without a server, while one can't be reached, or with "Rows on Home" off (Servers >
/// Accounts).
class ServerRows extends StatefulWidget {
  const ServerRows({super.key, required this.posterWidth, required this.wideWidth});
  final double posterWidth, wideWidth;

  @override
  State<ServerRows> createState() => _ServerRowsState();
}

class _ServerRowsState extends State<ServerRows> {
  @override
  void initState() {
    super.initState();
    unawaited(MediaServers.instance.load());
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([MediaServers.instance, AppSettings.serverRows, ServerPlayback.ended]),
    builder: (context, _) {
      final servers = MediaServers.instance.servers;
      if (!AppSettings.serverRows.value || servers.isEmpty) return const SizedBox.shrink();
      final watched = ServerPlayback.ended.value;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final s in servers.take(4)) ...[
            Shelf<OnServer>(
              // (asked again once something was watched from a server)
              key: ValueKey('server/resume/${s.key}/$watched'),
              title: '${tr('Continue watching')} · ${s.name}',
              hideOnError: true,
              load: () => ServerCatalog.resume(s),
              itemWidth: widget.wideWidth,
              itemHeight: widget.wideWidth * 9 / 16,
              itemBuilder: (context, on, _) => ServerWideCard(
                client: on.client,
                item: on.item,
                onTap: () => playFromServer(context, on.server, on.item),
                onLongPress: () => openFromServer(context, on),
              ),
            ),
            Shelf<OnServer>(
              key: ValueKey('server/recent/${s.key}'),
              title: '${tr('Recently added')} · ${s.name}',
              hideOnError: true,
              load: () => ServerCatalog.recent(s),
              itemWidth: widget.posterWidth,
              itemHeight: widget.posterWidth * 1.5,
              maxItems: 30,
              itemBuilder: (context, on, _) => ServerPoster(client: on.client, item: on.item, onTap: () => openFromServer(context, on)),
            ),
          ],
        ],
      );
    },
  );
}

/// On a title page: a button for each of your servers that has the title, which plays it from
/// there (a show from where you are in it). Nothing until one is found.
class OnYourServers extends StatefulWidget {
  const OnYourServers({super.key, required this.media, this.small = false});
  final Media media;
  final bool small;

  @override
  State<OnYourServers> createState() => _OnYourServersState();
}

class _OnYourServersState extends State<OnYourServers> {
  late Future<List<OnServer>> _found = ServerCatalog.find(widget.media);

  @override
  void initState() {
    super.initState();
    MediaServers.instance.addListener(_again);
  }

  @override
  void didUpdateWidget(OnYourServers old) {
    super.didUpdateWidget(old);
    if (old.media.key != widget.media.key) _again();
  }

  @override
  void dispose() {
    MediaServers.instance.removeListener(_again);
    super.dispose();
  }

  void _again() {
    if (mounted) setState(() => _found = ServerCatalog.find(widget.media));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<OnServer>>(
    future: _found,
    builder: (context, snap) {
      final found = snap.data ?? const <OnServer>[];
      if (found.isEmpty) return const SizedBox.shrink();
      final height = widget.small ? 38.0 : 46.0;
      return Wrap(
        spacing: tvLook ? 12 : 8,
        runSpacing: 8,
        children: [
          for (final on in found.take(3))
            Pressable(
                tooltip: tr('Straight from your server'),
                focusRadius: Look.control,
                onTap: () => playFromServer(context, on.server, on.item),
                builder: (context, hovered, pressed) => Container(
                  height: height,
                  constraints: const BoxConstraints(maxWidth: 260),
                  padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 16, 0),
                  decoration: Look.box(
                    borderRadius: BorderRadius.circular(Look.control),
                    color: hovered ? Look.fillStrong : Look.fillHover,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      BrandMark(on.server.backend, size: widget.small ? 18 : 22),
                      const SizedBox(width: 9),
                      Flexible(
                        child: Text(
                          on.server.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: widget.small ? 13 : 14.5, fontWeight: FontWeight.w700, color: VyseColors.text),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
        ],
      );
    },
  );
}
