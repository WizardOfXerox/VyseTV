import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart' show KeyUpEvent;
import 'package:flutter/widgets.dart';

/// For a list that follows something by itself (lyrics keeping up with the song): tells when the
/// person has taken it into their own hands, so whatever follows leaves it where they put it.
///
/// Wrap the list in [watch]. A finger, a wheel or a trackpad scrolling it, or a key pressed with
/// focus on one of its lines (a remote moving up the lyrics), is a touch; for [hold] after the
/// last one [held] is true. The follower checks [held] before it moves the list, and picks up
/// again by itself afterwards.
///
/// (Synced lyrics came back to the line being sung with every new line, so they could not be
/// read ahead or back. A listener, 2026-12-12: "You can't go up if you try to scroll. Its always
/// stuck in the same place.")
class FollowHold {
  FollowHold({this.hold = const Duration(seconds: 5)});

  final Duration hold;
  DateTime? _until;

  bool get held {
    final until = _until;
    return until != null && DateTime.now().isBefore(until);
  }

  void touched() => _until = DateTime.now().add(hold);

  /// Following starts again at once (the person asked for the line being sung).
  void release() => _until = null;

  Widget watch({required Widget child}) => NotificationListener<UserScrollNotification>(
    onNotification: (n) {
      // (idle is the list coming to rest, also after it was moved for them)
      if (n.direction != ScrollDirection.idle) touched();
      return false;
    },
    child: Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (event is! KeyUpEvent) touched();
        return KeyEventResult.ignored;
      },
      child: child,
    ),
  );
}
