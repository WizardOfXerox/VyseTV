import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import 'cast_media_relay.dart';
import 'cast_models.dart';

/// Wire codec for Google CastV2 length-prefixed protobuf `CastMessage` frames.
@immutable
class CastWireMessage {
  const CastWireMessage({
    required this.sourceId,
    required this.destinationId,
    required this.namespace,
    required this.payloadUtf8,
  });

  final String sourceId;
  final String destinationId;
  final String namespace;
  final String payloadUtf8;

  Uint8List encodeFramed() {
    final body = <int>[];
    // Field 1: protocol_version = CASTV2_1_0 (0)
    body.addAll([0x08, 0x00]);
    _writeStringField(body, 2, sourceId);
    _writeStringField(body, 3, destinationId);
    _writeStringField(body, 4, namespace);
    // Field 5: payload_type = STRING (0)
    body.addAll([0x28, 0x00]);
    _writeStringField(body, 6, payloadUtf8);

    final len = body.length;
    final framed = Uint8List(4 + len);
    framed[0] = (len >> 24) & 0xFF;
    framed[1] = (len >> 16) & 0xFF;
    framed[2] = (len >> 8) & 0xFF;
    framed[3] = len & 0xFF;
    framed.setRange(4, 4 + len, body);
    return framed;
  }

  static CastWireMessage? decodeBody(Uint8List buf) {
    var pos = 0;
    var sourceId = '';
    var destId = '';
    var ns = '';
    var payload = '';

    while (pos < buf.length) {
      final tagRes = _readVarint(buf, pos);
      if (tagRes == null) return null;
      final tag = tagRes.$1;
      pos = tagRes.$2;
      final field = tag >> 3;
      final wire = tag & 0x07;

      if (wire == 0) {
        final v = _readVarint(buf, pos);
        if (v == null) return null;
        pos = v.$2;
      } else if (wire == 2) {
        final l = _readVarint(buf, pos);
        if (l == null || l.$2 + l.$1 > buf.length) return null;
        final slice = buf.sublist(l.$2, l.$2 + l.$1);
        pos = l.$2 + l.$1;
        final text = utf8.decode(slice, allowMalformed: true);
        if (field == 2) sourceId = text;
        if (field == 3) destId = text;
        if (field == 4) ns = text;
        if (field == 6) payload = text;
      } else {
        return null;
      }
    }

    return CastWireMessage(
      sourceId: sourceId,
      destinationId: destId,
      namespace: ns,
      payloadUtf8: payload,
    );
  }

  static void _writeStringField(List<int> out, int fieldNumber, String value) {
    final bytes = utf8.encode(value);
    out.add((fieldNumber << 3) | 2);
    _writeVarint(out, bytes.length);
    out.addAll(bytes);
  }

  static void _writeVarint(List<int> out, int value) {
    var v = value;
    while (v >= 0x80) {
      out.add((v & 0x7F) | 0x80);
      v >>= 7;
    }
    out.add(v);
  }

  static (int, int)? _readVarint(Uint8List buf, int start) {
    var pos = start;
    var shift = 0;
    var result = 0;
    while (pos < buf.length && shift < 35) {
      final b = buf[pos++];
      result |= (b & 0x7F) << shift;
      if ((b & 0x80) == 0) return (result, pos);
      shift += 7;
    }
    return null;
  }
}

/// Pure Dart UPnP/DLNA SOAP builder and response parser.
abstract final class DlnaSoap {
  static String xmlEscape(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  static String envelope(String serviceType, String action, String innerXml) =>
      '<?xml version="1.0" encoding="utf-8"?>'
      '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">'
      '<s:Body><u:$action xmlns:u="$serviceType">$innerXml</u:$action></s:Body>'
      '</s:Envelope>';

  static String didlMetadata({required String title, required String url, String mimeType = 'video/mp4', String? subtitleUrl}) {
    final subTag = (subtitleUrl != null && subtitleUrl.isNotEmpty)
        ? '<res protocolInfo="http-get:*:text/vtt:*">${xmlEscape(subtitleUrl)}</res>'
        : '';
    return '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
        'xmlns:dc="http://purl.org/dc/elements/1.1/" '
        'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">'
        '<item id="0" parentID="-1" restricted="1">'
        '<dc:title>${xmlEscape(title)}</dc:title>'
        '<upnp:class>object.item.videoItem</upnp:class>'
        '<res protocolInfo="http-get:*:${xmlEscape(mimeType)}:*">${xmlEscape(url)}</res>'
        '$subTag'
        '</item>'
        '</DIDL-Lite>';
  }

  static String setAvTransportUriBody({
    required String url,
    required String title,
    String mimeType = 'video/mp4',
    String? subtitleUrl,
  }) {
    final didl = didlMetadata(title: title, url: url, mimeType: mimeType, subtitleUrl: subtitleUrl);
    return envelope(
      'urn:schemas-upnp-org:service:AVTransport:1',
      'SetAVTransportURI',
      '<InstanceID>0</InstanceID>'
      '<CurrentURI>${xmlEscape(url)}</CurrentURI>'
      '<CurrentURIMetaData>${xmlEscape(didl)}</CurrentURIMetaData>',
    );
  }

  static String formatHms(Duration d) {
    final sec = d.inSeconds < 0 ? 0 : d.inSeconds;
    final h = (sec ~/ 3600).toString().padLeft(2, '0');
    final m = ((sec % 3600) ~/ 60).toString().padLeft(2, '0');
    final s = (sec % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  static Duration parseHms(String raw) {
    final parts = raw.trim().split(':');
    if (parts.length != 3) return Duration.zero;
    final h = int.tryParse(parts[0]) ?? 0;
    final m = int.tryParse(parts[1]) ?? 0;
    final sFloat = double.tryParse(parts[2]) ?? 0;
    return Duration(milliseconds: ((h * 3600 + m * 60 + sFloat) * 1000).round());
  }

  @visibleForTesting
  static ({Duration position, Duration duration}) parsePositionInfo(String xmlText) {
    try {
      final doc = XmlDocument.parse(xmlText);
      final rel = doc.findAllElements('RelTime').firstOrNull?.innerText ?? '';
      final dur = doc.findAllElements('TrackDuration').firstOrNull?.innerText ?? '';
      return (position: parseHms(rel), duration: parseHms(dur));
    } catch (_) {
      return (position: Duration.zero, duration: Duration.zero);
    }
  }

  @visibleForTesting
  static String parseTransportState(String xmlText) {
    try {
      final doc = XmlDocument.parse(xmlText);
      return doc.findAllElements('CurrentTransportState').firstOrNull?.innerText.trim().toUpperCase() ?? '';
    } catch (_) {
      return '';
    }
  }
}

/// Manages active Cast playback over Chromecast CastV2 (TLS 8009) or DLNA SOAP.
class CastController {
  CastController._();

  static final CastController instance = CastController._();

  static const _nsConn = 'urn:x-cast:com.google.cast.tp.connection';
  static const _nsHeartbeat = 'urn:x-cast:com.google.cast.tp.heartbeat';
  static const _nsReceiver = 'urn:x-cast:com.google.cast.receiver';
  static const _nsMedia = 'urn:x-cast:com.google.cast.media';
  static const _defaultMediaAppId = 'CC1AD845';
  static const _senderId = 'sender-vysetv';

  final ValueNotifier<CastDevice?> activeDevice = ValueNotifier<CastDevice?>(null);
  final ValueNotifier<CastConnectionState> connectionState = ValueNotifier<CastConnectionState>(CastConnectionState.disconnected);
  final ValueNotifier<CastPlaybackStatus> status = ValueNotifier<CastPlaybackStatus>(const CastPlaybackStatus());
  final ValueNotifier<String?> lastError = ValueNotifier<String?>(null);

  bool get isCasting => activeDevice.value != null && connectionState.value == CastConnectionState.connected;

  SecureSocket? _castSocket;
  StreamSubscription<Uint8List>? _castSub;
  final List<int> _rxBuf = [];
  Timer? _heartbeatTimer;
  Timer? _pollTimer;
  String? _transportId;
  int? _mediaSessionId;
  int _reqId = 1;
  final Map<int, Completer<Map<String, dynamic>>> _pendingReq = {};

  Future<bool> castMedia(CastDevice device, CastMediaItem item) async {
    await disconnect(stopMedia: false);
    lastError.value = null;
    activeDevice.value = device;
    connectionState.value = CastConnectionState.connecting;
    status.value = CastPlaybackStatus(
      isBuffering: true,
      isIdle: false,
      mediaTitle: item.title,
      position: item.position,
    );

    try {
      final prepared = await CastMediaRelay.instance.prepare(item, targetDeviceHost: device.host);
      if (device.protocol == CastProtocol.chromecast) {
        await _startChromecast(device, item, prepared);
      } else {
        await _startDlna(device, item, prepared);
      }
      connectionState.value = CastConnectionState.connected;
      _startStatusPolling(device);
      return true;
    } catch (e) {
      lastError.value = 'Cast failed: $e';
      await disconnect(stopMedia: false);
      return false;
    }
  }

  Future<void> _startChromecast(CastDevice device, CastMediaItem item, RelayedCastMedia prepared) async {
    final sock = await SecureSocket.connect(
      device.host,
      device.port,
      onBadCertificate: (_) => true,
      timeout: const Duration(seconds: 8),
    );
    _castSocket = sock;
    _rxBuf.clear();
    _castSub = sock.listen(
      _onCastBytes,
      onError: (_) => unawaited(disconnect(stopMedia: false)),
      onDone: () => unawaited(disconnect(stopMedia: false)),
    );

    // Connect virtual channel & keep heartbeat alive.
    _sendCast('receiver-0', _nsConn, {'type': 'CONNECT', 'origin': {}});
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_castSocket == null) return;
      _sendCast('receiver-0', _nsHeartbeat, {'type': 'PING'});
    });

    // Launch Default Media Receiver.
    final launchRes = await _requestCast(
      'receiver-0',
      _nsReceiver,
      {'type': 'LAUNCH', 'appId': _defaultMediaAppId},
    ).timeout(const Duration(seconds: 12));

    final apps = (launchRes['status'] as Map?)?['applications'] as List? ?? const [];
    Map? app;
    for (final a in apps) {
      if (a is Map && a['transportId'] != null) {
        app = a;
        break;
      }
    }
    final transportId = '${app?['transportId'] ?? ''}';
    if (transportId.isEmpty) {
      throw StateError('Chromecast did not return a transportId');
    }
    _transportId = transportId;
    _sendCast(transportId, _nsConn, {'type': 'CONNECT', 'origin': {}});

    final tracks = <Map<String, Object?>>[
      for (var i = 0; i < prepared.subtitles.length; i++)
        {
          'trackId': i + 1,
          'type': 'TEXT',
          'trackContentId': prepared.subtitles[i].url,
          'trackContentType': 'text/vtt',
          'name': prepared.subtitles[i].title,
          'language': prepared.subtitles[i].language,
          'subtype': 'SUBTITLES',
        },
    ];

    final loadRes = await _requestCast(
      transportId,
      _nsMedia,
      {
        'type': 'LOAD',
        'autoplay': true,
        'currentTime': item.position.inMilliseconds / 1000.0,
        if (tracks.isNotEmpty) 'activeTrackIds': [1],
        'media': {
          'contentId': prepared.streamUrl,
          'contentType': prepared.contentType,
          'streamType': item.isLive ? 'LIVE' : 'BUFFERED',
          'metadata': {
            'metadataType': 1,
            'title': item.title,
            if (item.subtitle.isNotEmpty) 'subtitle': item.subtitle,
            if (item.posterUrl != null && item.posterUrl!.isNotEmpty)
              'images': [
                {'url': item.posterUrl},
              ],
          },
          if (tracks.isNotEmpty) 'tracks': tracks,
        },
      },
    ).timeout(const Duration(seconds: 15));

    final loadType = '${loadRes['type'] ?? ''}'.toUpperCase();
    if (loadType == 'LOAD_FAILED' || loadType == 'INVALID_REQUEST') {
      throw StateError('Cast receiver rejected stream ($loadType: ${loadRes['reason'] ?? 'unknown'})');
    }
    _ingestCastMediaStatus(loadRes);
  }

  void _onCastBytes(Uint8List chunk) {
    _rxBuf.addAll(chunk);
    while (_rxBuf.length >= 4) {
      final len = (_rxBuf[0] << 24) | (_rxBuf[1] << 16) | (_rxBuf[2] << 8) | _rxBuf[3];
      if (len <= 0 || len > 2 * 1024 * 1024) {
        _rxBuf.clear();
        return;
      }
      if (_rxBuf.length < 4 + len) return;
      final body = Uint8List.fromList(_rxBuf.sublist(4, 4 + len));
      _rxBuf.removeRange(0, 4 + len);
      final msg = CastWireMessage.decodeBody(body);
      if (msg != null) _handleCastMessage(msg);
    }
  }

  void _handleCastMessage(CastWireMessage msg) {
    if (msg.namespace == _nsHeartbeat && msg.payloadUtf8.contains('"PING"')) {
      _sendCast('receiver-0', _nsHeartbeat, {'type': 'PONG'});
      return;
    }
    if (msg.payloadUtf8.isEmpty) return;
    try {
      final decoded = jsonDecode(msg.payloadUtf8);
      if (decoded is! Map) return;
      final map = decoded.cast<String, dynamic>();
      final reqId = map['requestId'];
      if (reqId is int && _pendingReq.containsKey(reqId)) {
        _pendingReq.remove(reqId)?.complete(map);
      }
      if (map['type'] == 'MEDIA_STATUS') {
        _ingestCastMediaStatus(map);
      } else if (map['type'] == 'RECEIVER_STATUS') {
        final vol = (map['status'] as Map?)?['volume'] as Map?;
        if (vol != null) {
          status.value = status.value.copyWith(
            volume: (vol['level'] as num?)?.toDouble() ?? status.value.volume,
            muted: vol['muted'] == true,
          );
        }
      }
    } catch (_) {}
  }

  void _ingestCastMediaStatus(Map<String, dynamic> map) {
    final list = map['status'] as List? ?? const [];
    if (list.isEmpty || list.first is! Map) return;
    final st = (list.first as Map).cast<String, dynamic>();
    if (st['mediaSessionId'] is int) {
      _mediaSessionId = st['mediaSessionId'] as int;
    }
    final state = '${st['playerState'] ?? ''}'.toUpperCase();
    final curSec = (st['currentTime'] as num?)?.toDouble() ?? 0.0;
    final durSec = ((st['media'] as Map?)?['duration'] as num?)?.toDouble();
    final volMap = st['volume'] as Map?;
    status.value = status.value.copyWith(
      isPlaying: state == 'PLAYING',
      isPaused: state == 'PAUSED',
      isBuffering: state == 'BUFFERING' || state == 'LOADING',
      isIdle: state == 'IDLE',
      position: Duration(milliseconds: (curSec * 1000).round()),
      duration: durSec != null ? Duration(milliseconds: (durSec * 1000).round()) : status.value.duration,
      volume: (volMap?['level'] as num?)?.toDouble() ?? status.value.volume,
      muted: volMap?['muted'] as bool? ?? status.value.muted,
      idleReason: '${st['idleReason'] ?? ''}',
    );
  }

  void _sendCast(String dest, String ns, Map<String, Object?> payload) {
    final sock = _castSocket;
    if (sock == null) return;
    final frame = CastWireMessage(
      sourceId: _senderId,
      destinationId: dest,
      namespace: ns,
      payloadUtf8: jsonEncode(payload),
    ).encodeFramed();
    sock.add(frame);
  }

  Future<Map<String, dynamic>> _requestCast(String dest, String ns, Map<String, Object?> payload) {
    final id = _reqId++;
    final completer = Completer<Map<String, dynamic>>();
    _pendingReq[id] = completer;
    _sendCast(dest, ns, {...payload, 'requestId': id});
    return completer.future;
  }

  Future<void> _startDlna(CastDevice device, CastMediaItem item, RelayedCastMedia prepared) async {
    final subUrl = prepared.subtitles.isNotEmpty ? prepared.subtitles.first.url : null;
    await _soap(
      device.controlUrl,
      'urn:schemas-upnp-org:service:AVTransport:1',
      'SetAVTransportURI',
      DlnaSoap.setAvTransportUriBody(
        url: prepared.streamUrl,
        title: item.title,
        mimeType: prepared.contentType,
        subtitleUrl: subUrl,
      ),
    );
    await _soap(
      device.controlUrl,
      'urn:schemas-upnp-org:service:AVTransport:1',
      'Play',
      DlnaSoap.envelope(
        'urn:schemas-upnp-org:service:AVTransport:1',
        'Play',
        '<InstanceID>0</InstanceID><Speed>1</Speed>',
      ),
    );
    if (item.position > const Duration(seconds: 2)) {
      unawaited(seek(item.position).catchError((Object _) {}));
    }
    status.value = status.value.copyWith(isPlaying: true, isPaused: false, isBuffering: false, isIdle: false);
  }

  Future<String> _soap(String endpoint, String serviceType, String action, String body) async {
    final res = await http
        .post(
          Uri.parse(endpoint),
          headers: {
            'Content-Type': 'text/xml; charset="utf-8"',
            'SOAPAction': '"$serviceType#$action"',
          },
          body: body,
        )
        .timeout(const Duration(seconds: 6));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpException('DLNA $action failed (${res.statusCode})');
    }
    return res.body;
  }

  void _startStatusPolling(CastDevice device) {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      if (!isCasting) return;
      try {
        if (device.protocol == CastProtocol.chromecast && _transportId != null) {
          _sendCast(_transportId!, _nsMedia, {'type': 'GET_STATUS', 'requestId': _reqId++});
        } else if (device.protocol == CastProtocol.dlna) {
          final posXml = await _soap(
            device.controlUrl,
            'urn:schemas-upnp-org:service:AVTransport:1',
            'GetPositionInfo',
            DlnaSoap.envelope('urn:schemas-upnp-org:service:AVTransport:1', 'GetPositionInfo', '<InstanceID>0</InstanceID>'),
          );
          final trXml = await _soap(
            device.controlUrl,
            'urn:schemas-upnp-org:service:AVTransport:1',
            'GetTransportInfo',
            DlnaSoap.envelope('urn:schemas-upnp-org:service:AVTransport:1', 'GetTransportInfo', '<InstanceID>0</InstanceID>'),
          );
          final parsed = DlnaSoap.parsePositionInfo(posXml);
          final st = DlnaSoap.parseTransportState(trXml);
          status.value = status.value.copyWith(
            position: parsed.position,
            duration: parsed.duration > Duration.zero ? parsed.duration : status.value.duration,
            isPlaying: st == 'PLAYING',
            isPaused: st == 'PAUSED_PLAYBACK',
            isBuffering: st == 'TRANSITIONING',
            isIdle: st == 'STOPPED' || st == 'NO_MEDIA_PRESENT',
          );
        }
      } catch (_) {}
    });
  }

  Future<void> togglePlayPause() => status.value.isPlaying ? pause() : play();

  Future<void> play() async {
    final dev = activeDevice.value;
    if (dev == null) return;
    if (dev.protocol == CastProtocol.chromecast && _transportId != null && _mediaSessionId != null) {
      _sendCast(_transportId!, _nsMedia, {'type': 'PLAY', 'mediaSessionId': _mediaSessionId, 'requestId': _reqId++});
    } else if (dev.protocol == CastProtocol.dlna) {
      await _soap(
        dev.controlUrl,
        'urn:schemas-upnp-org:service:AVTransport:1',
        'Play',
        DlnaSoap.envelope('urn:schemas-upnp-org:service:AVTransport:1', 'Play', '<InstanceID>0</InstanceID><Speed>1</Speed>'),
      );
      status.value = status.value.copyWith(isPlaying: true, isPaused: false);
    }
  }

  Future<void> pause() async {
    final dev = activeDevice.value;
    if (dev == null) return;
    if (dev.protocol == CastProtocol.chromecast && _transportId != null && _mediaSessionId != null) {
      _sendCast(_transportId!, _nsMedia, {'type': 'PAUSE', 'mediaSessionId': _mediaSessionId, 'requestId': _reqId++});
    } else if (dev.protocol == CastProtocol.dlna) {
      await _soap(
        dev.controlUrl,
        'urn:schemas-upnp-org:service:AVTransport:1',
        'Pause',
        DlnaSoap.envelope('urn:schemas-upnp-org:service:AVTransport:1', 'Pause', '<InstanceID>0</InstanceID>'),
      );
      status.value = status.value.copyWith(isPlaying: false, isPaused: true);
    }
  }

  Future<void> seek(Duration position) async {
    final dev = activeDevice.value;
    if (dev == null) return;
    final clamped = position < Duration.zero ? Duration.zero : position;
    if (dev.protocol == CastProtocol.chromecast && _transportId != null && _mediaSessionId != null) {
      _sendCast(_transportId!, _nsMedia, {
        'type': 'SEEK',
        'mediaSessionId': _mediaSessionId,
        'currentTime': clamped.inMilliseconds / 1000.0,
        'requestId': _reqId++,
      });
    } else if (dev.protocol == CastProtocol.dlna) {
      await _soap(
        dev.controlUrl,
        'urn:schemas-upnp-org:service:AVTransport:1',
        'Seek',
        DlnaSoap.envelope(
          'urn:schemas-upnp-org:service:AVTransport:1',
          'Seek',
          '<InstanceID>0</InstanceID><Unit>REL_TIME</Unit><Target>${DlnaSoap.formatHms(clamped)}</Target>',
        ),
      );
    }
    status.value = status.value.copyWith(position: clamped);
  }

  Future<void> seekBy(Duration delta) => seek(status.value.position + delta);

  Future<void> setVolume(double level) async {
    final dev = activeDevice.value;
    if (dev == null) return;
    final v = level.clamp(0.0, 1.0);
    if (dev.protocol == CastProtocol.chromecast) {
      _sendCast('receiver-0', _nsReceiver, {
        'type': 'SET_VOLUME',
        'volume': {'level': v},
        'requestId': _reqId++,
      });
    } else if (dev.protocol == CastProtocol.dlna && dev.renderingControlUrl.isNotEmpty) {
      await _soap(
        dev.renderingControlUrl,
        'urn:schemas-upnp-org:service:RenderingControl:1',
        'SetVolume',
        DlnaSoap.envelope(
          'urn:schemas-upnp-org:service:RenderingControl:1',
          'SetVolume',
          '<InstanceID>0</InstanceID><Channel>Master</Channel><DesiredVolume>${(v * 100).round()}</DesiredVolume>',
        ),
      );
    }
    status.value = status.value.copyWith(volume: v);
  }

  Future<void> setMuted(bool muted) async {
    final dev = activeDevice.value;
    if (dev == null) return;
    if (dev.protocol == CastProtocol.chromecast) {
      _sendCast('receiver-0', _nsReceiver, {
        'type': 'SET_VOLUME',
        'volume': {'muted': muted},
        'requestId': _reqId++,
      });
    } else if (dev.protocol == CastProtocol.dlna && dev.renderingControlUrl.isNotEmpty) {
      await _soap(
        dev.renderingControlUrl,
        'urn:schemas-upnp-org:service:RenderingControl:1',
        'SetMute',
        DlnaSoap.envelope(
          'urn:schemas-upnp-org:service:RenderingControl:1',
          'SetMute',
          '<InstanceID>0</InstanceID><Channel>Master</Channel><DesiredMute>${muted ? 1 : 0}</DesiredMute>',
        ),
      );
    }
    status.value = status.value.copyWith(muted: muted);
  }

  Future<void> disconnect({bool stopMedia = true}) async {
    final dev = activeDevice.value;
    _pollTimer?.cancel();
    _pollTimer = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;

    if (stopMedia && dev != null) {
      try {
        if (dev.protocol == CastProtocol.chromecast && _transportId != null && _mediaSessionId != null) {
          _sendCast(_transportId!, _nsMedia, {'type': 'STOP', 'mediaSessionId': _mediaSessionId, 'requestId': _reqId++});
        } else if (dev.protocol == CastProtocol.dlna && dev.controlUrl.isNotEmpty) {
          await _soap(
            dev.controlUrl,
            'urn:schemas-upnp-org:service:AVTransport:1',
            'Stop',
            DlnaSoap.envelope('urn:schemas-upnp-org:service:AVTransport:1', 'Stop', '<InstanceID>0</InstanceID>'),
          );
        }
      } catch (_) {}
    }

    for (final c in _pendingReq.values) {
      if (!c.isCompleted) c.completeError(StateError('Cast disconnected'));
    }
    _pendingReq.clear();

    await _castSub?.cancel();
    _castSub = null;
    try {
      await _castSocket?.close();
    } catch (_) {}
    _castSocket = null;
    _rxBuf.clear();
    _transportId = null;
    _mediaSessionId = null;

    activeDevice.value = null;
    connectionState.value = CastConnectionState.disconnected;
    status.value = const CastPlaybackStatus();
    await CastMediaRelay.instance.clearAll();
  }
}
