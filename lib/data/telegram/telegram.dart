// Stream from Telegram: videos from your own chats and channels, played in VyseTV's player.
//
// You sign in with your Telegram account (a QR code scanned with the Telegram app on your phone,
// or your phone number and the code Telegram sends), then browse your chats, search them, or
// paste a link to a post. The pages talk to [Telegram.i]; the real thing is TelegramService
// (telegram_service.dart, a pure-Dart MTProto client, no native library), and the tests put a
// stand-in in its place. docs/telegram/RESEARCH.md says why it is built this way.

import 'dart:async';
import 'dart:io' show SocketException;

import 'package:flutter/foundation.dart';

import '../../core/lang.dart';
import 'telegram_models.dart';
import 'telegram_service.dart';
import 'telegram_store.dart';

export 'telegram_models.dart';
export 'telegram_store.dart' show TgPlace;

/// Where signing in stands.
enum TgStep {
  /// This build has no Telegram app key and you have given none.
  noKey,

  /// Not signed in.
  signedOut,

  /// Reading what was saved, or opening a connection for a sign-in.
  starting,

  /// A QR code is up, waiting to be scanned ([TgAuth.qr]).
  qr,

  /// Asking for the phone number.
  phone,

  /// Telegram sent a code ([TgAuth.codeVia] says where).
  code,

  /// The account has a cloud password ([TgAuth.hint]).
  password,

  /// Signed in as [TgAuth.name].
  signedIn,
}

class TgAuth {
  const TgAuth(this.step, {this.qr, this.phone, this.codeVia, this.hint, this.name, this.username});
  final TgStep step;

  /// The `tg://login?token=…` link the QR code holds.
  final String? qr;
  final String? phone;

  /// "in your Telegram app", "by SMS"…
  final String? codeVia;

  /// The cloud password's hint, when it has one.
  final String? hint;
  final String? name;
  final String? username;

  bool get signedIn => step == TgStep.signedIn;

  /// Somewhere in the middle of signing in.
  bool get signingIn => step == TgStep.qr || step == TgStep.phone || step == TgStep.code || step == TgStep.password;
}

/// Something that went wrong, in words a person can act on.
class TgTrouble implements Exception {
  const TgTrouble(this.message);
  final String message;

  @override
  String toString() => message;
}

/// A list of videos fetched a page at a time (a chat's, or a search across every chat).
abstract class TgVideoList {
  /// The next page. Empty once there is nothing more.
  Future<List<TgVideo>> more();
  bool get done;
}

/// What the Telegram pages need. See [TelegramService].
abstract class TelegramBackend {
  ValueListenable<TgAuth> get auth;

  /// The last thing that went wrong while signing in or loading, in words. Null: nothing.
  ValueListenable<String?> get problem;

  /// A sign-in step is on its way (the button shows it is working).
  ValueListenable<bool> get busy;

  /// The proxy Telegram is reached through, if any.
  ValueListenable<TgProxy?> get proxy;

  /// Whether the app key in use is one you gave (rather than this build's own).
  ValueListenable<bool> get ownKey;

  /// What you were watching, newest first.
  ValueListenable<List<TgPlace>> get places;

  /// Reads what this device kept (once; later calls wait for the first).
  Future<void> start();

  Future<void> signInWithQr();

  /// Goes to the phone number step.
  void signInWithPhone();
  Future<void> sendCode(String phone);
  Future<void> submitCode(String code);
  Future<void> submitPassword(String password);

  /// Back out of a sign-in half done.
  Future<void> cancelSignIn();
  Future<void> signOut();

  Future<void> setProxy(TgProxy? proxy);

  /// Your own app key (api_id, api_hash), or null for this build's. Changing it signs you out.
  Future<void> setAppKey((int, String)? key);

  /// Your chats, most recent first: the first page, or with [more] the next one.
  Future<List<TgChat>> chats({bool more = false});
  bool get moreChats;

  /// A chat's videos (and video files), newest first; with [query], those that match it.
  TgVideoList videos(TgChat chat, {String query = ''});

  /// Videos matching [query] in every chat.
  TgVideoList searchAll(String query);

  /// The video a link points at.
  Future<TgVideo> resolve(TgLink link);

  /// A video you watched before (from [places]), looked up again.
  Future<TgVideo> reopen(TgPlace place);

  Future<Uint8List?> thumbnail(TgVideo video);
  Future<Uint8List?> photo(TgChat chat);

  /// An address the player can open (with seeking), served from this device.
  Future<String> streamUrl(TgVideo video);

  /// The player is done with it.
  void release(TgVideo video);

  /// Where you are in it (the player says every few seconds); [done] when the player closes.
  void remember(TgVideo video, Duration position, Duration duration, {bool done = false});

  Future<void> forgetPlace(TgVideo video);
}

abstract final class Telegram {
  static TelegramBackend? _debug;

  /// What the pages talk to.
  static TelegramBackend get i => _debug ?? TelegramService.instance;

  /// A stand-in for the tests.
  @visibleForTesting
  static set debugBackend(TelegramBackend? b) => _debug = b;

  /// [e] in words.
  static String say(Object e) => tgSay(e);
}

/// What went wrong, as a person would want to hear it.
String tgSay(Object e) {
  if (e is TgTrouble) return e.message;
  if (e is TimeoutException || e is SocketException) {
    return tr("Telegram can't be reached. Check the connection; if Telegram is blocked where you are, add a proxy.");
  }
  final text = e.toString();
  String? code;
  final m = RegExp(r'\[([A-Z0-9_]+)\]').firstMatch(text) ?? RegExp(r'\b([A-Z][A-Z0-9]+(?:_[A-Z0-9]+)+)\b').firstMatch(text);
  code = m?.group(1);
  if (code != null) {
    final wait = RegExp(r'_(\d+)$').firstMatch(code);
    if (code.startsWith('FLOOD_WAIT') || code.startsWith('FLOOD_PREMIUM_WAIT')) {
      final s = int.tryParse(wait?.group(1) ?? '') ?? 0;
      return s > 90 ? trn((s / 60).ceil(), 'Telegram asks to wait {n} minutes before trying again.', 'Telegram asks to wait {n} minutes before trying again.') : (s > 0 ? trn(s, 'Telegram asks to wait {n} seconds before trying again.', 'Telegram asks to wait {n} seconds before trying again.') : tr('Telegram asks to wait a moment before trying again.'));
    }
    switch (code) {
      case 'PHONE_NUMBER_INVALID':
        return tr("That phone number isn't right. Put it with the country code, as +44 7700 900123.");
      case 'PHONE_NUMBER_BANNED':
        return tr('Telegram has blocked this phone number.');
      case 'PHONE_NUMBER_FLOOD':
        return tr('Telegram asked for too many codes for this number. Try again later.');
      case 'PHONE_CODE_INVALID':
      case 'PHONE_CODE_EMPTY':
        return tr("That code isn't right. Check it and try again.");
      case 'PHONE_CODE_EXPIRED':
        return tr('That code expired. Go back and ask for a new one.');
      case 'PASSWORD_HASH_INVALID':
        return tr("That password isn't right.");
      case 'AUTH_TOKEN_EXPIRED':
      case 'AUTH_TOKEN_INVALID':
        return tr('The QR code expired before it was scanned. A new one is up.');
      case 'API_ID_INVALID':
      case 'API_ID_PUBLISHED_FLOOD':
        return tr('Telegram refused this app key. Check the api_id and api_hash.');
      case 'AUTH_KEY_UNREGISTERED':
      case 'SESSION_REVOKED':
      case 'SESSION_EXPIRED':
      case 'USER_DEACTIVATED':
      case 'USER_DEACTIVATED_BAN':
        return tr('Your Telegram sign-in ended (signed out from another device?). Sign in again.');
      case 'CHANNEL_PRIVATE':
      case 'CHANNEL_INVALID':
      case 'CHAT_FORBIDDEN':
        return tr("You can't open this chat: join it in Telegram first.");
      case 'USERNAME_NOT_OCCUPIED':
      case 'USERNAME_INVALID':
        return tr('No chat or channel has that name.');
      case 'MSG_ID_INVALID':
        return tr("That post doesn't exist (any more).");
      case 'SEARCH_QUERY_EMPTY':
        return tr('Type something to search for.');
      case 'FILE_REFERENCE_EXPIRED':
        return tr('Telegram moved this file. Open it again from its chat.');
    }
  }
  if (text.contains('Not connected') || text.contains('Connection') || text.contains('timed out') || text.contains('reconnect') || text.contains('proxy')) {
    return tr("Telegram can't be reached. Check the connection; if Telegram is blocked where you are, add a proxy.");
  }
  return code != null ? tr('Telegram said {code}.', {'code': code}) : tr('Something went wrong with Telegram.');
}

/// Forgets every Telegram thing kept on this device (Settings > Danger Zone can call this).
Future<void> forgetTelegram() async {
  await Telegram.i.signOut();
  await Telegram.i.setProxy(null);
  await Telegram.i.setAppKey(null);
}
