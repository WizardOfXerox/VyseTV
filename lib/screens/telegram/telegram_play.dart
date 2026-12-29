// Playing a Telegram video in VyseTV's own player, opening a pasted t.me link, and the way into
// the Telegram page from anywhere.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/nav.dart';
import '../../data/playback/outside_play.dart';
import '../../data/telegram/telegram.dart';
import '../../widgets/common.dart';
import '../search/open_link.dart' show playDirect;
import 'telegram_page.dart';

/// Opens the Telegram page beside the rail. With [link], the post it points at plays once you
/// are signed in.
Future<void> openTelegram(BuildContext context, {TgLink? link}) => besideRail(context).push(ShellRoute(child: TelegramPage(link: link)));

void _say(BuildContext context, String text) =>
    showToast(context, ownText(text, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);

/// Plays [video] in the full player: seeking works (the relay answers byte ranges), it carries on
/// where you stopped, and the Telegram page remembers it under Continue watching.
Future<void> playTelegramVideo(BuildContext context, TgVideo video) async {
  final root = Navigator.of(context, rootNavigator: true);
  final String url;
  try {
    url = await Telegram.i.streamUrl(video);
  } catch (e) {
    if (root.mounted) _say(root.context, Telegram.say(e));
    return;
  }
  if (!root.mounted) return;
  final was = Telegram.i.places.value.where((p) => p.video.id == video.id && !p.finished).firstOrNull;
  var at = was?.position ?? Duration.zero;
  var length = was?.duration ?? (video.duration ?? Duration.zero);
  await playDirect(
    root.context,
    DirectPlayback(
      title: video.title,
      url: url,
      hls: false,
      label: 'Telegram',
      note: video.chatTitle.isEmpty ? tr('From Telegram') : tr('From {chatTitle}', {'chatTitle': video.chatTitle}),
      resumeAt: was != null && was.position > const Duration(seconds: 20) ? was.position : null,
      // the address only lives while the app runs: nothing to download from later
      downloadable: false,
      onProgress: (position, duration) {
        at = position;
        if (duration > Duration.zero) length = duration;
        Telegram.i.remember(video, position, duration);
      },
      onClose: () {
        Telegram.i.remember(video, at, length, done: true);
        Telegram.i.release(video);
      },
    ),
  );
}

/// A `t.me/...` link to a post: plays its video (after signing in, when you aren't).
Future<void> openTelegramLink(BuildContext context, TgLink link) async {
  await Telegram.i.start();
  if (!context.mounted) return;
  if (!Telegram.i.auth.value.signedIn) {
    // the page signs you in, then plays it
    unawaited(openTelegram(context, link: link));
    return;
  }
  final root = Navigator.of(context, rootNavigator: true);
  try {
    final video = await Telegram.i.resolve(link);
    if (!root.mounted) return;
    await playTelegramVideo(root.context, video);
  } catch (e) {
    if (root.mounted) _say(root.context, Telegram.say(e));
  }
}
