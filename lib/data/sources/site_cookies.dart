// Per-host session cookie + User-Agent store for sites gated behind browser/Cloudflare checks.
//
// Like Mihon / Aniyomi / Tadami / Mangayomi's "Open in WebView", verification is always
// user-interactive: on Android a visible in-app WebView lets the user complete any check and
// saves the resulting cookies + matching User-Agent on Done; on desktop platforms the user can
// open the site in their browser and paste the Cookie header (and optional User-Agent).

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme.dart';
import '../../widgets/common.dart';

const _prefsKey = 'site_cookies_v1';
const _channel = MethodChannel('vyse/site_cookies');

@immutable
class SiteCookieEntry {
  const SiteCookieEntry({
    required this.host,
    required this.cookie,
    this.userAgent = '',
    required this.updatedAt,
  });

  final String host;
  final String cookie;
  final String userAgent;
  final int updatedAt;

  Map<String, Object> toJson() => {
    'host': host,
    'cookie': cookie,
    'userAgent': userAgent,
    'updatedAt': updatedAt,
  };

  static SiteCookieEntry? fromJson(Object? j) {
    if (j is! Map) return null;
    final host = '${j['host'] ?? ''}'.trim().toLowerCase();
    final cookie = '${j['cookie'] ?? ''}'.trim();
    if (host.isEmpty || cookie.isEmpty) return null;
    return SiteCookieEntry(
      host: host,
      cookie: cookie,
      userAgent: '${j['userAgent'] ?? ''}'.trim(),
      updatedAt: (j['updatedAt'] as num?)?.toInt() ?? 0,
    );
  }
}

/// True when an HTTP answer looks like a Cloudflare / browser verification gate.
bool isCloudflareChallenge(int status, Map<String, String> headers, String body) {
  final server = (headers['server'] ?? headers['Server'] ?? '').toLowerCase();
  final hasCfRay = headers.keys.any((k) => k.toLowerCase() == 'cf-ray');
  final hasCfMitigated = (headers['cf-mitigated'] ?? headers['Cf-Mitigated'] ?? '').toLowerCase() == 'challenge';
  if (hasCfMitigated) return true;
  if (status == 403 || status == 503 || status == 429) {
    if (server.contains('cloudflare') || hasCfRay) return true;
  }
  final lower = body.length > 8192 ? body.substring(0, 8192).toLowerCase() : body.toLowerCase();
  return lower.contains('just a moment...') ||
      lower.contains('cf-browser-verification') ||
      lower.contains('challenges.cloudflare.com') ||
      lower.contains('attention required! | cloudflare');
}

/// Normalizes a hostname for matching (`www.` stripped so parent-domain cookies apply cleanly).
String normalizeCookieHost(String raw) {
  var h = raw.trim().toLowerCase();
  if (h.startsWith('http://') || h.startsWith('https://')) {
    h = Uri.tryParse(h)?.host.toLowerCase() ?? h;
  }
  h = h.replaceAll(RegExp(r'^\.+'), '').replaceAll(RegExp(r'[:/].*$'), '');
  if (h.startsWith('www.') && h.length > 4) h = h.substring(4);
  return h;
}

/// Merges [savedCookie] into an existing `Cookie` header without overwriting keys already set.
String mergeCookieHeaders(String existing, String savedCookie) {
  final map = <String, String>{};
  void addAll(String raw, {required bool overwrite}) {
    for (final part in raw.split(';')) {
      final p = part.trim();
      final eq = p.indexOf('=');
      if (eq <= 0) continue;
      final k = p.substring(0, eq).trim();
      final v = p.substring(eq + 1).trim();
      if (k.isEmpty) continue;
      if (overwrite || !map.containsKey(k)) map[k] = v;
    }
  }
  addAll(savedCookie, overwrite: true);
  addAll(existing, overwrite: true);
  return [for (final e in map.entries) '${e.key}=${e.value}'].join('; ');
}

/// Parses a `Cookie` header string into a key->value map (for Vega `getCookies()`).
Map<String, String> parseCookieMap(String raw) {
  final out = <String, String>{};
  for (final part in raw.split(';')) {
    final p = part.trim();
    final eq = p.indexOf('=');
    if (eq <= 0) continue;
    out[p.substring(0, eq).trim()] = p.substring(eq + 1).trim();
  }
  return out;
}

abstract final class SiteCookies {
  static final entries = ValueNotifier<Map<String, SiteCookieEntry>>({});
  static final blockedHosts = ValueNotifier<Set<String>>({});
  static bool _loaded = false;

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      final map = <String, SiteCookieEntry>{};
      for (final x in decoded) {
        final e = SiteCookieEntry.fromJson(x);
        if (e != null) map[e.host] = e;
      }
      entries.value = map;
    } catch (_) {}
  }

  static Future<void> _persist() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_prefsKey, jsonEncode([for (final e in entries.value.values) e.toJson()]));
    } catch (_) {}
  }

  /// Finds the saved entry matching [uriOrHost] (exact host or parent domain).
  static SiteCookieEntry? lookup(String uriOrHost) {
    final target = normalizeCookieHost(uriOrHost);
    if (target.isEmpty) return null;
    final all = entries.value;
    if (all.containsKey(target)) return all[target];
    for (final e in all.entries) {
      if (target.endsWith('.${e.key}')) return e.value;
    }
    return null;
  }

  /// Applies saved cookies and matching User-Agent to [headers] for [uri].
  static void applyTo(Uri uri, Map<String, String> headers) {
    final entry = lookup(uri.host);
    if (entry == null) return;
    String? existingKey;
    for (final k in headers.keys) {
      if (k.toLowerCase() == 'cookie') {
        existingKey = k;
        break;
      }
    }
    final existing = existingKey == null ? '' : (headers[existingKey] ?? '');
    headers[existingKey ?? 'Cookie'] = mergeCookieHeaders(existing, entry.cookie);
    if (entry.userAgent.isNotEmpty) {
      headers.removeWhere((k, _) => k.toLowerCase() == 'user-agent');
      headers['User-Agent'] = entry.userAgent;
    }
  }

  /// Records a host that returned a Cloudflare/browser gate so the UI can surface a verify button.
  static void markBlocked(String host) {
    final h = normalizeCookieHost(host);
    if (h.isEmpty || blockedHosts.value.contains(h)) return;
    blockedHosts.value = {...blockedHosts.value, h};
  }

  static void clearBlocked(String host) {
    final h = normalizeCookieHost(host);
    if (!blockedHosts.value.contains(h)) return;
    blockedHosts.value = {...blockedHosts.value}..remove(h);
  }

  static Future<void> save(String hostOrUrl, String cookie, {String userAgent = ''}) async {
    final h = normalizeCookieHost(hostOrUrl);
    final c = cookie.trim();
    if (h.isEmpty || c.isEmpty) return;
    entries.value = {
      ...entries.value,
      h: SiteCookieEntry(host: h, cookie: c, userAgent: userAgent.trim(), updatedAt: DateTime.now().millisecondsSinceEpoch),
    };
    clearBlocked(h);
    await _persist();
  }

  static Future<void> remove(String host) async {
    final h = normalizeCookieHost(host);
    final next = {...entries.value}..remove(h);
    entries.value = next;
    await _persist();
  }

  /// Snapshot suitable for passing into a plugin worker isolate.
  static Map<String, Map<String, String>> snapshot() => {
    for (final e in entries.value.entries)
      e.key: {'cookie': e.value.cookie, 'userAgent': e.value.userAgent},
  };

  /// Opens a visible interactive WebView on Android (or a browser + cookie paste dialog on
  /// desktop) so the user can complete any site/Cloudflare check directly.
  static Future<bool> verifyInBrowser(BuildContext context, Uri url) async {
    await load();
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final res = await _channel.invokeMapMethod<String, dynamic>('openWebView', {
          'url': url.toString(),
        });
        if (res != null && res['cookie'] is String && (res['cookie'] as String).trim().isNotEmpty) {
          final host = (res['host'] as String?) ?? url.host;
          final ua = (res['userAgent'] as String?) ?? '';
          await save(host, res['cookie'] as String, userAgent: ua);
          return true;
        }
        return false;
      } catch (_) {
        // fall through to manual dialog if WebView is unavailable (e.g. stripped TV ROM)
      }
    }
    if (!context.mounted) return false;
    return _showManualCookieDialog(context, url);
  }

  static Future<bool> _showManualCookieDialog(BuildContext context, Uri url) async {
    final existing = lookup(url.host);
    final cookieCtrl = TextEditingController(text: existing?.cookie ?? '');
    final uaCtrl = TextEditingController(text: existing?.userAgent ?? '');
    final hostCtrl = TextEditingController(text: normalizeCookieHost(url.host));
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: VyseColors.surface,
        title: Text('Site verification (${normalizeCookieHost(url.host)})', style: TextStyle(color: VyseColors.text, fontSize: 16, fontWeight: FontWeight.w700)),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Open the site in your browser, finish any verification check, then paste its Cookie header (and User-Agent if required) below.',
                style: TextStyle(color: VyseColors.textDim, fontSize: 12.5),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: hostCtrl,
                style: TextStyle(color: VyseColors.text, fontSize: 13),
                decoration: const InputDecoration(labelText: 'Host', hintText: 'jable.tv'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: cookieCtrl,
                maxLines: 3,
                style: TextStyle(color: VyseColors.text, fontSize: 12.5),
                decoration: const InputDecoration(labelText: 'Cookie header', hintText: 'cf_clearance=...; ...'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: uaCtrl,
                style: TextStyle(color: VyseColors.text, fontSize: 12.5),
                decoration: const InputDecoration(labelText: 'User-Agent (optional)'),
              ),
            ],
          ),
        ),
        actions: [
          PillButton(
            label: 'Open browser',
            icon: Icons.open_in_browser_rounded,
            onTap: () => launchUrl(url, mode: LaunchMode.externalApplication),
          ),
          PillButton(label: 'Cancel', icon: Icons.close_rounded, onTap: () => Navigator.of(ctx).pop(false)),
          PillButton(
            label: 'Save',
            icon: Icons.check_rounded,
            primary: true,
            onTap: () async {
              final h = hostCtrl.text.trim();
              final c = cookieCtrl.text.trim();
              if (h.isEmpty || c.isEmpty) {
                Navigator.of(ctx).pop(false);
                return;
              }
              await save(h, c, userAgent: uaCtrl.text.trim());
              if (ctx.mounted) Navigator.of(ctx).pop(true);
            },
          ),
        ],
      ),
    );
    cookieCtrl.dispose();
    uaCtrl.dispose();
    hostCtrl.dispose();
    return saved == true;
  }
}

/// Dialog listing Cloudflare-blocked hosts and saved site cookies so users can verify or clear them.
Future<void> showSiteCookiesDialog(BuildContext context) async {
  await SiteCookies.load();
  if (!context.mounted) return;
  final urlCtrl = TextEditingController(text: 'https://');
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        backgroundColor: VyseColors.surface,
        title: Text('Site verification & cookies', style: TextStyle(color: VyseColors.text, fontSize: 16, fontWeight: FontWeight.w700)),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Sites protected by Cloudflare or browser checks can be verified directly in a browser/WebView. Cookies stay only on this device.',
                  style: TextStyle(color: VyseColors.textDim, fontSize: 12.5),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: urlCtrl,
                        style: TextStyle(color: VyseColors.text, fontSize: 13),
                        decoration: const InputDecoration(labelText: 'Site URL', hintText: 'https://jable.tv'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    PillButton(
                      label: 'Verify',
                      icon: Icons.verified_user_rounded,
                      primary: true,
                      onTap: () async {
                        final u = Uri.tryParse(urlCtrl.text.trim());
                        if (u == null || (u.scheme != 'http' && u.scheme != 'https')) return;
                        await SiteCookies.verifyInBrowser(ctx, u);
                        if (ctx.mounted) setLocal(() {});
                      },
                    ),
                  ],
                ),
                ValueListenableBuilder<Set<String>>(
                  valueListenable: SiteCookies.blockedHosts,
                  builder: (_, blocked, _) {
                    if (blocked.isEmpty) return const SizedBox.shrink();
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: 14),
                        Text('Needs verification', style: TextStyle(color: VyseColors.accent, fontSize: 12, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        for (final h in blocked)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              children: [
                                Expanded(child: Text(h, style: TextStyle(color: VyseColors.text, fontSize: 13))),
                                PillButton(
                                  label: 'Verify',
                                  icon: Icons.open_in_new_rounded,
                                  onTap: () async {
                                    await SiteCookies.verifyInBrowser(ctx, Uri.parse('https://$h/'));
                                    if (ctx.mounted) setLocal(() {});
                                  },
                                ),
                              ],
                            ),
                          ),
                      ],
                    );
                  },
                ),
                ValueListenableBuilder<Map<String, SiteCookieEntry>>(
                  valueListenable: SiteCookies.entries,
                  builder: (_, saved, _) {
                    if (saved.isEmpty) return const SizedBox.shrink();
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: 14),
                        Text('Saved cookies', style: TextStyle(color: VyseColors.textDim, fontSize: 12, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        for (final e in saved.values)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              children: [
                                Expanded(child: Text(e.host, style: TextStyle(color: VyseColors.text, fontSize: 13))),
                                Pressable(
                                  onTap: () async {
                                    await SiteCookies.remove(e.host);
                                    setLocal(() {});
                                  },
                                  builder: (_, hov, _) => Padding(
                                    padding: const EdgeInsets.all(6),
                                    child: Icon(Icons.delete_outline_rounded, size: 18, color: hov ? VyseColors.text : VyseColors.textDim),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          PillButton(label: 'Done', icon: Icons.check_rounded, primary: true, onTap: () => Navigator.of(ctx).pop()),
        ],
      ),
    ),
  );
  urlCtrl.dispose();
}
