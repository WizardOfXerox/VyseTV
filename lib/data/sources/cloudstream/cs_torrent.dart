// A .torrent file an extension found, as the magnet link of the same torrent: that is what the
// player, the debrid services and a watch party take.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha1;
import 'package:http/http.dart' as http;

import '../../net.dart';

abstract final class CsTorrent {
  /// A bigger file is no .torrent worth waiting for.
  static const _most = 8 << 20;
  static const _wait = Duration(seconds: 12);

  /// The magnet link of the .torrent at [url]; null when it isn't one, or doesn't come.
  static Future<String?> magnetAt(String url, Map<String, String> headers) async {
    try {
      return await _get(url, headers).timeout(_wait);
    } catch (_) {
      return null;
    }
  }

  static Future<String?> _get(String url, Map<String, String> headers) async {
    final r = await netClient.send(http.Request('GET', Uri.parse(url))..headers.addAll(headers));
    final all = BytesBuilder(copy: false);
    // (left early, the rest is not downloaded)
    await for (final part in r.stream.timeout(_wait)) {
      all.add(part);
      if (r.statusCode != 200 || all.length > _most) return null;
    }
    return magnet(all.takeBytes());
  }

  /// The magnet link of the .torrent [file]; null when it isn't one VyseTV can play.
  static String? magnet(Uint8List file) {
    try {
      final all = _Bencode(file)..dictionary();
      final info = all.at['info'];
      if (info == null) return null;
      final inside = _Bencode(file, info.from)..dictionary();
      // (a torrent of the second version alone has none, and another kind of hash)
      if (!inside.at.containsKey('pieces')) return null;
      final name = inside.text('name.utf-8') ?? inside.text('name');
      final trackers = <String>{?all.text('announce'), ...all.texts('announce-list')};
      return 'magnet:?xt=urn:btih:${sha1.convert(Uint8List.sublistView(file, info.from, info.to))}'
          '${name == null || name.isEmpty ? '' : '&dn=${Uri.encodeQueryComponent(name)}'}'
          '${[for (final t in trackers.take(30)) '&tr=${Uri.encodeQueryComponent(t)}'].join()}';
    } catch (_) {
      return null;
    }
  }
}

/// The little of a .torrent's format that is needed: where each entry of a dictionary is.
class _Bencode {
  _Bencode(this.b, [this._at = 0]);
  final Uint8List b;
  int _at;
  final at = <String, ({int from, int to})>{};

  static const _i = 0x69, _l = 0x6c, _d = 0x64, _e = 0x65, _colon = 0x3a;

  void dictionary() {
    if (b[_at++] != _d) throw const FormatException();
    while (b[_at] != _e) {
      final key = _string();
      final from = _at;
      _skip(0);
      at[key] = (from: from, to: _at);
    }
  }

  String? text(String key) {
    final v = at[key];
    if (v == null || b[v.from] < 0x30 || b[v.from] > 0x39) return null;
    _at = v.from;
    return _string();
  }

  /// Every text in the lists of [key].
  List<String> texts(String key) {
    final v = at[key], out = <String>[];
    if (v == null) return out;
    _at = v.from;
    while (_at < v.to) {
      b[_at] == _l || b[_at] == _e ? _at++ : out.add(_string());
    }
    return out;
  }

  String _string() {
    final (from, to) = _bounds();
    _at = to;
    return utf8.decode(Uint8List.sublistView(b, from, to), allowMalformed: true);
  }

  (int, int) _bounds() {
    var n = 0, i = _at;
    for (; b[i] != _colon; i++) {
      final digit = b[i] - 0x30;
      if (digit < 0 || digit > 9 || i - _at > 9) throw const FormatException();
      n = n * 10 + digit;
    }
    if (i == _at || i + 1 + n > b.length) throw const FormatException();
    return (i + 1, i + 1 + n);
  }

  void _skip(int depth) {
    if (depth > 60) throw const FormatException();
    switch (b[_at]) {
      case _i:
        _at = b.indexOf(_e, _at) + 1;
        if (_at == 0) throw const FormatException();
      case _l || _d:
        _at++;
        while (b[_at] != _e) {
          _skip(depth + 1);
        }
        _at++;
      default:
        _at = _bounds().$2;
    }
  }
}
