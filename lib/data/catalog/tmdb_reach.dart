import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../app_settings.dart';
import '../net.dart';

/// What the interface is told when TMDB can't be reached ([TmdbReach.handler]).
enum TmdbTrouble {
  /// Encrypted DNS was off, and TMDB didn't answer: VyseTV has turned it on (Cloudflare
  /// 1.1.1.1) and asks TMDB again. Say so.
  dnsOn,

  /// Still no answer with Encrypted DNS on (VyseTV's or yours): offer a TMDB key of your own.
  unreachable,

  /// TMDB answers, but no longer takes VyseTV's own key: offer a key of your own.
  keyRefused,
}

/// "Couldn't reach TMDB", and what VyseTV does about it by itself. Every TMDB request goes
/// through TmdbKey.get, which tells this about each one that got no answer at all (no
/// connection, a broken handshake, a timeout: how a network that blocks TMDB, often by its
/// DNS, looks; never an answer TMDB gave, such as a 404).
///
/// The first such failure in a run, while the device is online: with Encrypted DNS off
/// (Settings > Playback > Network), it is turned on with Cloudflare 1.1.1.1, which usually gets
/// through, the interface says so ([TmdbTrouble.dnsOn]) and the pages that failed ask again
/// ([retry]). If TMDB still doesn't answer (a request made after the switch fails the same way),
/// or Encrypted DNS was on already, the interface offers to add a free TMDB key of your own
/// ([TmdbTrouble.unreachable]). Each at most once a run, one at a time, never in a loop.
/// Offline (nothing at all answers) nothing changes: [offline] is set, so the pages say so.
abstract final class TmdbReach {
  /// The interface's part (widgets/dialogs/tmdb_help.dart): the toast and the key dialog.
  /// Awaited: while it runs (a dialog is up) nothing else is handled.
  static Future<void> Function(TmdbTrouble trouble)? handler;

  /// Bumped when TMDB is worth asking again (Encrypted DNS just turned on, a key just added):
  /// rows and pages that failed try again by themselves.
  static final retry = ValueNotifier<int>(0);

  /// The last TMDB request that failed did so with no network at all: the pages say "You're
  /// offline" instead of "Couldn't reach TMDB". Cleared by the next answer.
  static final offline = ValueNotifier<bool>(false);

  /// Whether anything at all answers (Cloudflare's and Google's addresses, and google.com).
  /// A test's stand-in.
  @visibleForTesting
  static Future<bool> Function() isOnline = _reachesAnything;

  static bool _busy = false;
  static bool _dnsSwitched = false;
  static DateTime? _switchedAt;
  static bool _prompted = false;

  /// VyseTV turned Encrypted DNS on by itself this run.
  static bool get switchedDns => _dnsSwitched;

  /// A failure of the kind a blocked network gives: no answer at all, not an answer TMDB gave.
  static bool looksBlocked(Object error) =>
      error is SocketException || error is TimeoutException || error is HandshakeException || error is TlsException || error is http.ClientException;

  /// A TMDB request set out at [started] and got no answer ([error]). Called by TmdbKey.get.
  static void failed(Object error, DateTime started) {
    if (!looksBlocked(error) || _busy) return;
    // a request that set out before Encrypted DNS was turned on says nothing about it
    final at = _switchedAt;
    if (at != null && started.isBefore(at)) return;
    // all said and done for this run
    if (_prompted && (_dnsSwitched || EncryptedDns.choice != EncryptedDns.off)) return;
    unawaited(_handle(TmdbTrouble.unreachable));
  }

  /// TMDB answered a request with VyseTV's own key: it no longer takes it (401).
  static void keyRefused() {
    if (_busy || _prompted) return;
    unawaited(_handle(TmdbTrouble.keyRefused));
  }

  /// [load], asked once more when it fails and [retry] moved while it was on its way (TMDB became
  /// worth asking again before its answer came): what a row or a page that asks TMDB wraps its
  /// load in, beside listening to [retry] for one that had failed already.
  static Future<T> again<T>(Future<T> Function() load) {
    final asked = retry.value;
    final f = load();
    // (an answer that is there already cannot fail, and its catchError never completes: a row of
    // things at hand, Continue listening, stayed blank for good)
    if (f is SynchronousFuture<T>) return f;
    return f.catchError((Object e, StackTrace s) => retry.value != asked ? load() : Future<T>.error(e, s));
  }

  /// TMDB answered (whatever it said).
  static void answered() {
    if (offline.value) offline.value = false;
  }

  static Future<void> _handle(TmdbTrouble trouble) async {
    _busy = true;
    try {
      if (trouble == TmdbTrouble.unreachable) {
        if (!await isOnline()) {
          offline.value = true;
          return;
        }
        offline.value = false;
        // Encrypted DNS off: Cloudflare's, once a run (a choice of yours, Custom included, is left alone)
        if (!_dnsSwitched && EncryptedDns.choice == EncryptedDns.off) {
          _dnsSwitched = true;
          _switchedAt = DateTime.now();
          AppSettings.dns.set(EncryptedDns.cloudflare);
          await handler?.call(TmdbTrouble.dnsOn);
          retry.value++;
          return;
        }
      }
      final h = handler;
      if (_prompted || h == null) return;
      _prompted = true;
      await h(trouble);
    } catch (_) {
      // (the interface's part failing is no reason to stop the app)
    } finally {
      _busy = false;
    }
  }

  static Future<bool> _reachesAnything() async {
    Future<bool> answers(String url) => netClient
        .head(Uri.parse(url))
        .timeout(const Duration(seconds: 4))
        .then((_) => true, onError: (Object _) => false);
    final all = await Future.wait([answers('https://1.1.1.1/'), answers('https://8.8.8.8/'), answers('https://www.google.com/generate_204')]);
    return all.contains(true);
  }

  /// Back to how a run starts (tests).
  @visibleForTesting
  static void debugReset() {
    _busy = false;
    _dnsSwitched = false;
    _switchedAt = null;
    _prompted = false;
    offline.value = false;
    handler = null;
    isOnline = _reachesAnything;
  }
}
