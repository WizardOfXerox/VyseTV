// Harbor-inspired Roku ECP casting helper (mirrors src-tauri/src/roku.rs):
// SSDP discovery (`roku:ecp`), `/query/device-info` XML parsing, and `/input` media launch.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

@immutable
class RokuDevice {
  const RokuDevice({
    required this.name,
    required this.baseUrl,
    this.model = '',
  });

  final String name;
  final String baseUrl; // e.g. http://192.168.1.40:8060
  final String model;
}

abstract final class RokuEcp {
  /// Parses Roku `/query/device-info` XML into a [RokuDevice].
  @visibleForTesting
  static RokuDevice? parseDeviceInfo(String xmlText, String baseUrl) {
    try {
      final doc = XmlDocument.parse(xmlText);
      String field(String tag) => doc.findAllElements(tag).firstOrNull?.innerText.trim() ?? '';
      final name = field('friendly-device-name').isNotEmpty
          ? field('friendly-device-name')
          : (field('user-device-name').isNotEmpty ? field('user-device-name') : field('model-name'));
      if (name.isEmpty) return null;
      return RokuDevice(name: name, baseUrl: baseUrl, model: field('model-name'));
    } catch (_) {
      return null;
    }
  }

  /// Discovers Roku devices on the local LAN via SSDP `roku:ecp`.
  static Future<List<RokuDevice>> discover({Duration timeout = const Duration(seconds: 3)}) async {
    final locations = <String>{};
    RawDatagramSocket? sock;
    try {
      sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      sock.broadcastEnabled = true;
      const msg = 'M-SEARCH * HTTP/1.1\r\n'
          'HOST: 239.255.255.250:1900\r\n'
          'MAN: "ssdp:discover"\r\n'
          'ST: roku:ecp\r\n'
          'MX: 2\r\n\r\n';
      sock.send(utf8.encode(msg), InternetAddress('239.255.255.250'), 1900);
      sock.listen((ev) {
        if (ev != RawSocketEvent.read) return;
        final dg = sock?.receive();
        if (dg == null) return;
        final text = utf8.decode(dg.data, allowMalformed: true);
        final m = RegExp(r'^LOCATION:\s*(.+)$', caseSensitive: false, multiLine: true).firstMatch(text);
        final loc = m?.group(1)?.trim();
        if (loc != null && loc.startsWith('http')) locations.add(loc.replaceFirst(RegExp(r'/$'), ''));
      });
      await Future<void>.delayed(timeout);
    } catch (_) {
    } finally {
      sock?.close();
    }

    final devices = <RokuDevice>[];
    for (final loc in locations) {
      try {
        final uri = Uri.parse('$loc/query/device-info');
        final resp = await http.get(uri).timeout(const Duration(seconds: 3));
        if (resp.statusCode != 200) continue;
        final dev = parseDeviceInfo(resp.body, loc);
        if (dev != null) devices.add(dev);
      } catch (_) {}
    }
    return devices;
  }

  /// Launches a stream URL on Roku's built-in PlayOnRoku / Media Assistant channel (`15985`).
  static Future<bool> launchStream(RokuDevice device, String streamUrl, {String title = 'VyseTV'}) async {
    try {
      final uri = Uri.parse('${device.baseUrl}/launch/15985').replace(
        queryParameters: {'t': 'v', 'u': streamUrl, 'videoName': title},
      );
      final resp = await http.post(uri).timeout(const Duration(seconds: 5));
      return resp.statusCode >= 200 && resp.statusCode < 300;
    } catch (_) {
      return false;
    }
  }
}
