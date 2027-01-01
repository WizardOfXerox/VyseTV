import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import 'cast_models.dart';

/// Parsed mDNS service details accumulated across PTR/SRV/TXT/A records.
@immutable
class MdnsServiceRecord {
  const MdnsServiceRecord({
    required this.instanceName,
    this.host = '',
    this.target = '',
    this.port = 8009,
    this.txt = const {},
  });

  final String instanceName;
  final String host;
  final String target;
  final int port;
  final Map<String, String> txt;
}

/// Discovers Chromecast devices (mDNS `_googlecast._tcp.local`) and DLNA/UPnP
/// MediaRenderers (SSDP `239.255.255.250:1900`) on the local network in pure Dart.
class CastDiscovery {
  CastDiscovery._();

  static final CastDiscovery instance = CastDiscovery._();

  static const _mdnsGroup = '224.0.0.251';
  static const _mdnsPort = 5353;
  static const _ssdpGroup = '239.255.255.250';
  static const _ssdpPort = 1900;

  final ValueNotifier<List<CastDevice>> devices = ValueNotifier<List<CastDevice>>(const []);
  final ValueNotifier<bool> scanning = ValueNotifier<bool>(false);

  final Map<String, CastDevice> _found = {};
  final Map<String, _PendingCast> _pendingCast = {};
  final Set<String> _fetchedLocations = {};
  final List<RawDatagramSocket> _sockets = [];
  Timer? _scanTimer;
  int _scanGen = 0;

  Future<void> startScan({Duration timeout = const Duration(seconds: 6)}) async {
    await stopScan();
    final gen = ++_scanGen;
    _found.clear();
    _pendingCast.clear();
    _fetchedLocations.clear();
    devices.value = const [];
    scanning.value = true;

    _scanTimer = Timer(timeout, () {
      if (gen == _scanGen) unawaited(stopScan());
    });

    await Future.wait([
      _probeMdns(gen),
      _probeSsdp(gen),
    ]);
  }

  Future<void> stopScan() async {
    _scanTimer?.cancel();
    _scanTimer = null;
    for (final s in _sockets) {
      try {
        s.close();
      } catch (_) {}
    }
    _sockets.clear();
    if (scanning.value) scanning.value = false;
  }

  void _addDevice(CastDevice d) {
    _found[d.id] = d;
    final list = _found.values.toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    devices.value = list;
  }

  Future<List<InternetAddress>> _lanInterfaces() async {
    final addrs = <InternetAddress>[];
    try {
      final ifaces = await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: false);
      for (final iface in ifaces) {
        for (final a in iface.addresses) {
          if (!a.isLoopback && !a.address.startsWith('169.254.')) {
            addrs.add(a);
          }
        }
      }
    } catch (_) {}
    if (addrs.isEmpty) addrs.add(InternetAddress.anyIPv4);
    return addrs;
  }

  Future<void> _probeMdns(int gen) async {
    final addrs = await _lanInterfaces();
    final q = buildMdnsPtrQuery('_googlecast._tcp.local');
    final dst = InternetAddress(_mdnsGroup);
    for (final bindAddr in addrs) {
      try {
        final sock = await RawDatagramSocket.bind(bindAddr, 0, reuseAddress: true);
        _sockets.add(sock);
        try {
          sock.joinMulticast(dst);
        } catch (_) {}
        sock.multicastLoopback = false;

        sock.listen((ev) {
          if (ev != RawSocketEvent.read || gen != _scanGen) return;
          final dg = sock.receive();
          if (dg == null) return;
          _ingestMdnsPacket(dg.data, dg.address.address);
        });

        sock.send(q, dst, _mdnsPort);
        // Re-send once after 900ms to cover packet loss on congested Wi-Fi.
        Timer(const Duration(milliseconds: 900), () {
          if (gen != _scanGen || !scanning.value) return;
          try {
            sock.send(q, dst, _mdnsPort);
          } catch (_) {}
        });
      } catch (_) {}
    }
  }

  void _ingestMdnsPacket(Uint8List data, String fallbackIp) {
    final parsed = parseMdnsPacket(data);
    if (parsed.isEmpty) return;

    // Collect host->IP mappings and TXT/SRV info across records in the same packet.
    final ipsByHost = <String, String>{};
    for (final r in parsed) {
      if (r.type == 1 && r.ipv4 != null && r.ipv4!.isNotEmpty) {
        ipsByHost[r.name.toLowerCase()] = r.ipv4!;
      }
    }

    for (final r in parsed) {
      if (r.type == 12 && r.ptrTarget != null) {
        final key = r.ptrTarget!.toLowerCase();
        _pendingCast.putIfAbsent(key, () => _PendingCast(r.ptrTarget!));
      } else if (r.type == 33 && r.srvTarget != null) {
        final key = r.name.toLowerCase();
        if (!key.contains('_googlecast')) continue;
        final p = _pendingCast.putIfAbsent(key, () => _PendingCast(r.name));
        p.port = r.srvPort > 0 ? r.srvPort : 8009;
        p.target = r.srvTarget!.toLowerCase();
        final resolved = ipsByHost[p.target!];
        if (resolved != null) p.host = resolved;
      } else if (r.type == 16 && r.txt != null) {
        final key = r.name.toLowerCase();
        if (!key.contains('_googlecast')) continue;
        final p = _pendingCast.putIfAbsent(key, () => _PendingCast(r.name));
        p.txt.addAll(r.txt!);
      }
    }

    // Also attach A records seen for known SRV targets.
    for (final p in _pendingCast.values) {
      if ((p.host == null || p.host!.isEmpty) && p.target != null) {
        final ip = ipsByHost[p.target!];
        if (ip != null && ip.isNotEmpty) p.host = ip;
      }
      final host = (p.host != null && p.host!.isNotEmpty) ? p.host! : fallbackIp;
      if (host.isEmpty) continue;
      if (p.port == null && p.txt.isEmpty) continue;
      final fn = p.txt['fn']?.trim();
      final instanceLabel = p.instance.split('.').first.replaceAll('-', ' ');
      final name = (fn != null && fn.isNotEmpty) ? fn : instanceLabel;
      final id = p.txt['id']?.trim();
      final devId = 'cast:${(id != null && id.isNotEmpty) ? id : '$host:${p.port ?? 8009}'}';
      _addDevice(
        CastDevice(
          id: devId,
          name: name.isEmpty ? 'Chromecast ($host)' : name,
          model: p.txt['md']?.trim() ?? 'Google Cast',
          manufacturer: 'Google',
          host: host,
          port: p.port ?? 8009,
          protocol: CastProtocol.chromecast,
        ),
      );
    }
  }

  Future<void> _probeSsdp(int gen) async {
    final addrs = await _lanInterfaces();
    final dst = InternetAddress(_ssdpGroup);
    const targets = [
      'urn:schemas-upnp-org:device:MediaRenderer:1',
      'urn:schemas-upnp-org:service:AVTransport:1',
      'upnp:rootdevice',
      'ssdp:all',
    ];
    for (final bindAddr in addrs) {
      try {
        final sock = await RawDatagramSocket.bind(bindAddr, 0, reuseAddress: true);
        _sockets.add(sock);
        sock.listen((ev) {
          if (ev != RawSocketEvent.read || gen != _scanGen) return;
          final dg = sock.receive();
          if (dg == null) return;
          final msg = utf8.decode(dg.data, allowMalformed: true);
          final loc = parseSsdpLocation(msg);
          if (loc == null || !_fetchedLocations.add(loc)) return;
          unawaited(_fetchUpnpDescription(loc, gen));
        });

        for (final st in targets) {
          final payload = utf8.encode(
            'M-SEARCH * HTTP/1.1\r\n'
            'HOST: $_ssdpGroup:$_ssdpPort\r\n'
            'MAN: "ssdp:discover"\r\n'
            'MX: 2\r\n'
            'ST: $st\r\n'
            '\r\n',
          );
          sock.send(payload, dst, _ssdpPort);
        }
      } catch (_) {}
    }
  }

  Future<void> _fetchUpnpDescription(String location, int gen) async {
    try {
      final res = await http.get(Uri.parse(location)).timeout(const Duration(seconds: 4));
      if (res.statusCode < 200 || res.statusCode >= 300 || gen != _scanGen) return;
      final dev = parseUpnpDeviceXml(res.body, location);
      if (dev != null) _addDevice(dev);
    } catch (_) {}
  }

  @visibleForTesting
  static String? parseSsdpLocation(String raw) {
    for (final line in raw.split(RegExp(r'\r?\n'))) {
      final idx = line.indexOf(':');
      if (idx <= 0) continue;
      if (line.substring(0, idx).trim().toLowerCase() == 'location') {
        final loc = line.substring(idx + 1).trim();
        if (loc.startsWith('http://') || loc.startsWith('https://')) return loc;
      }
    }
    return null;
  }

  @visibleForTesting
  static CastDevice? parseUpnpDeviceXml(String xmlText, String locationUrl) {
    try {
      final doc = XmlDocument.parse(xmlText);
      final devEl = doc.findAllElements('device').firstOrNull;
      if (devEl == null) return null;

      String textOf(XmlElement parent, String tag) =>
          parent.childElements.where((e) => e.name.local == tag).firstOrNull?.innerText.trim() ?? '';

      final deviceType = textOf(devEl, 'deviceType');
      String avTransportUrl = '';
      String renderingUrl = '';
      for (final svc in devEl.findAllElements('service')) {
        final st = textOf(svc, 'serviceType');
        final ctrl = textOf(svc, 'controlURL');
        if (ctrl.isEmpty) continue;
        if (st.contains('AVTransport')) {
          avTransportUrl = ctrl;
        } else if (st.contains('RenderingControl')) {
          renderingUrl = ctrl;
        }
      }
      if (avTransportUrl.isEmpty) return null;

      final locUri = Uri.parse(locationUrl);
      final urlBaseText = doc.findAllElements('URLBase').firstOrNull?.innerText.trim() ?? '';
      final baseUri = urlBaseText.isNotEmpty ? Uri.parse(urlBaseText) : locUri;
      final resolvedControl = baseUri.resolve(avTransportUrl).toString();
      final resolvedRender = renderingUrl.isEmpty ? '' : baseUri.resolve(renderingUrl).toString();

      final udn = textOf(devEl, 'UDN');
      final friendly = textOf(devEl, 'friendlyName');
      final model = textOf(devEl, 'modelName');
      final mfg = textOf(devEl, 'manufacturer');
      final host = locUri.host;
      final port = locUri.hasPort ? locUri.port : 80;
      if (host.isEmpty) return null;

      // Skip DIAL-only / non-renderer entries without friendly identity.
      if (deviceType.isEmpty && friendly.isEmpty) return null;

      return CastDevice(
        id: 'dlna:${udn.isNotEmpty ? udn : resolvedControl}',
        name: friendly.isNotEmpty ? friendly : 'DLNA TV ($host)',
        model: model,
        manufacturer: mfg,
        host: host,
        port: port,
        protocol: CastProtocol.dlna,
        controlUrl: resolvedControl,
        renderingControlUrl: resolvedRender,
      );
    } catch (_) {
      return null;
    }
  }

  /// Builds a standard RFC 6762 mDNS PTR query packet for [serviceName].
  @visibleForTesting
  static Uint8List buildMdnsPtrQuery(String serviceName) {
    final out = <int>[
      0x00, 0x00, // Transaction ID
      0x00, 0x00, // Flags: standard query
      0x00, 0x01, // Questions: 1
      0x00, 0x00, // Answer RRs
      0x00, 0x00, // Authority RRs
      0x00, 0x00, // Additional RRs
    ];
    for (final label in serviceName.split('.')) {
      if (label.isEmpty) continue;
      final bytes = utf8.encode(label);
      out.add(bytes.length & 0x3F);
      out.addAll(bytes);
    }
    out.add(0x00); // root terminator
    out.addAll([0x00, 0x0C]); // QTYPE = PTR (12)
    out.addAll([0x80, 0x01]); // QCLASS = IN (1) with QU=1 (request unicast reply to ephemeral port)
    return Uint8List.fromList(out);
  }

  /// Parses Answer + Authority + Additional records from an mDNS UDP packet.
  @visibleForTesting
  static List<MdnsParsedRecord> parseMdnsPacket(Uint8List data) {
    if (data.length < 12) return const [];
    final qdCount = (data[4] << 8) | data[5];
    final anCount = (data[6] << 8) | data[7];
    final nsCount = (data[8] << 8) | data[9];
    final arCount = (data[10] << 8) | data[11];
    final totalRrs = anCount + nsCount + arCount;
    if (totalRrs <= 0 || totalRrs > 128) return const [];

    var offset = 12;
    for (var q = 0; q < qdCount; q++) {
      final skipped = _readDnsName(data, offset);
      if (skipped == null || skipped.$2 + 4 > data.length) return const [];
      offset = skipped.$2 + 4;
    }

    final out = <MdnsParsedRecord>[];
    for (var i = 0; i < totalRrs; i++) {
      if (offset >= data.length) break;
      final nameRes = _readDnsName(data, offset);
      if (nameRes == null) break;
      final name = nameRes.$1;
      offset = nameRes.$2;
      if (offset + 10 > data.length) break;

      final type = (data[offset] << 8) | data[offset + 1];
      final rdLen = (data[offset + 8] << 8) | data[offset + 9];
      offset += 10;
      if (offset + rdLen > data.length) break;

      if (type == 1 && rdLen == 4) {
        final ip = '${data[offset]}.${data[offset + 1]}.${data[offset + 2]}.${data[offset + 3]}';
        out.add(MdnsParsedRecord(name: name, type: type, ipv4: ip));
      } else if (type == 12) {
        final target = _readDnsName(data, offset)?.$1;
        if (target != null && target.isNotEmpty) {
          out.add(MdnsParsedRecord(name: name, type: type, ptrTarget: target));
        }
      } else if (type == 33 && rdLen >= 6) {
        final port = (data[offset + 4] << 8) | data[offset + 5];
        final target = _readDnsName(data, offset + 6)?.$1;
        if (target != null && target.isNotEmpty) {
          out.add(MdnsParsedRecord(name: name, type: type, srvPort: port, srvTarget: target));
        }
      } else if (type == 16) {
        final kv = <String, String>{};
        var pos = offset;
        final end = offset + rdLen;
        while (pos < end) {
          final len = data[pos++];
          if (len == 0 || pos + len > end) break;
          final entry = utf8.decode(data.sublist(pos, pos + len), allowMalformed: true);
          pos += len;
          final eq = entry.indexOf('=');
          if (eq > 0) {
            kv[entry.substring(0, eq)] = entry.substring(eq + 1);
          }
        }
        if (kv.isNotEmpty) {
          out.add(MdnsParsedRecord(name: name, type: type, txt: kv));
        }
      }

      offset += rdLen;
    }
    return out;
  }

  static (String, int)? _readDnsName(Uint8List data, int start) {
    final labels = <String>[];
    var pos = start;
    var jumped = false;
    var nextOffset = start;
    var hops = 0;

    while (pos < data.length && hops < 16) {
      final len = data[pos];
      if (len == 0) {
        if (!jumped) nextOffset = pos + 1;
        return (labels.join('.'), nextOffset);
      }
      if ((len & 0xC0) == 0xC0) {
        if (pos + 1 >= data.length) return null;
        final ptr = ((len & 0x3F) << 8) | data[pos + 1];
        if (ptr >= data.length) return null;
        if (!jumped) nextOffset = pos + 2;
        jumped = true;
        pos = ptr;
        hops++;
        continue;
      }
      if ((len & 0xC0) != 0) return null;
      pos++;
      if (pos + len > data.length) return null;
      labels.add(utf8.decode(data.sublist(pos, pos + len), allowMalformed: true));
      pos += len;
    }
    return null;
  }
}

class _PendingCast {
  _PendingCast(this.instance);
  final String instance;
  String? host;
  String? target;
  int? port;
  final Map<String, String> txt = {};
}

class MdnsParsedRecord {
  const MdnsParsedRecord({
    required this.name,
    required this.type,
    this.ipv4,
    this.ptrTarget,
    this.srvPort = 0,
    this.srvTarget,
    this.txt,
  });

  final String name;
  final int type;
  final String? ipv4;
  final String? ptrTarget;
  final int srvPort;
  final String? srvTarget;
  final Map<String, String>? txt;
}
