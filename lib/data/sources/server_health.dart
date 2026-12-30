// Host health tracking (from Hikari's ServerHealthTracker + StreamLah's HostRecord) and
// user-configurable domain overrides (from Hikari's CloneHosts).

import 'dart:convert';
import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

class HostHealthStats {
  const HostHealthStats({
    this.successes = 0,
    this.failures = 0,
    this.consecutiveFailures = 0,
    this.latencyEmaMs,
    this.cooldownUntilMs = 0,
  });

  final int successes;
  final int failures;
  final int consecutiveFailures;
  final double? latencyEmaMs;
  final int cooldownUntilMs;

  bool isCoolingDown({int? nowMs}) => (nowMs ?? DateTime.now().millisecondsSinceEpoch) < cooldownUntilMs;

  /// Higher is healthier (used to rank mirror hosts / fallback servers).
  double get score {
    final total = successes + failures;
    final rate = total == 0 ? 0.5 : successes / total;
    final latencyPenalty = latencyEmaMs == null ? 0.0 : (latencyEmaMs! / 4000.0).clamp(0.0, 0.45);
    final failPenalty = (consecutiveFailures * 0.15).clamp(0.0, 0.6);
    return (rate - latencyPenalty - failPenalty).clamp(-1.0, 1.0);
  }
}

/// Lightweight host health & circuit-breaker tracker. Keeps dead or stalling scraper/CDN hosts
/// on a bounded exponential cooldown (5 s up to 2 min) so searches and server pickers stay snappy.
class ServerHealth {
  ServerHealth._();
  static final instance = ServerHealth._();

  final _stats = <String, HostHealthStats>{};

  static String _key(String hostOrUrl) {
    final trimmed = hostOrUrl.trim().toLowerCase();
    if (trimmed.isEmpty) return '';
    final uri = Uri.tryParse(trimmed);
    if (uri != null && uri.host.isNotEmpty) return uri.host;
    return trimmed.split('/').first;
  }

  HostHealthStats statsFor(String hostOrUrl) => _stats[_key(hostOrUrl)] ?? const HostHealthStats();

  bool isCoolingDown(String hostOrUrl, {int? nowMs}) {
    final k = _key(hostOrUrl);
    if (k.isEmpty) return false;
    final s = _stats[k];
    return s != null && s.isCoolingDown(nowMs: nowMs);
  }

  void recordSuccess(String hostOrUrl, {int? latencyMs}) {
    final k = _key(hostOrUrl);
    if (k.isEmpty) return;
    final prev = _stats[k] ?? const HostHealthStats();
    final ema = latencyMs == null
        ? prev.latencyEmaMs
        : prev.latencyEmaMs == null
            ? latencyMs.toDouble()
            : prev.latencyEmaMs! * 0.7 + latencyMs * 0.3;
    _stats[k] = HostHealthStats(
      successes: prev.successes + 1,
      failures: prev.failures,
      consecutiveFailures: 0,
      latencyEmaMs: ema,
      cooldownUntilMs: 0,
    );
  }

  void recordFailure(String hostOrUrl, {int? nowMs}) {
    final k = _key(hostOrUrl);
    if (k.isEmpty) return;
    final prev = _stats[k] ?? const HostHealthStats();
    final streak = prev.consecutiveFailures + 1;
    // Cooldown triggers on the 2nd consecutive failure: 5s, 10s, 20s, 40s, 80s, capped at 120s.
    final cooldownSec = streak < 2 ? 0 : math.min(120, 5 * (1 << math.min(streak - 2, 5)));
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    _stats[k] = HostHealthStats(
      successes: prev.successes,
      failures: prev.failures + 1,
      consecutiveFailures: streak,
      latencyEmaMs: prev.latencyEmaMs,
      cooldownUntilMs: cooldownSec == 0 ? 0 : now + cooldownSec * 1000,
    );
  }

  /// Sorts [candidates] with non-cooling hosts first and highest health score first.
  List<T> rank<T>(Iterable<T> candidates, String Function(T item) hostOf, {int? nowMs}) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final list = candidates.toList();
    list.sort((a, b) {
      final sa = statsFor(hostOf(a));
      final sb = statsFor(hostOf(b));
      final ca = sa.isCoolingDown(nowMs: now);
      final cb = sb.isCoolingDown(nowMs: now);
      if (ca != cb) return ca ? 1 : -1;
      return sb.score.compareTo(sa.score);
    });
    return list;
  }

  void reset([String? hostOrUrl]) {
    if (hostOrUrl == null) {
      _stats.clear();
    } else {
      _stats.remove(_key(hostOrUrl));
    }
  }
}

/// User-configured domain overrides (`oldHost -> newHost`) modeled after Hikari's `CloneHosts`.
/// Lets users swap rotated scraper domains (e.g. `.su` -> `.cc` or `.lol`) without updating plugins.
class HostMirrors {
  HostMirrors._();
  static final instance = HostMirrors._();
  static const _prefsKey = 'sources.hostMirrors';

  final _map = <String, String>{};

  Map<String, String> get overrides => Map.unmodifiable(_map);

  static String _normHost(String raw) {
    final t = raw.trim().toLowerCase();
    final uri = Uri.tryParse(t.contains('://') ? t : 'https://$t');
    return (uri?.host ?? t).replaceAll(RegExp(r'^www\.'), '');
  }

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    _map.clear();
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        decoded.forEach((k, v) {
          final oldH = _normHost('$k');
          final newH = _normHost('$v');
          if (oldH.isNotEmpty && newH.isNotEmpty && oldH != newH) {
            _map[oldH] = newH;
          }
        });
      }
    } catch (_) {}
  }

  Future<void> setOverride(String oldHost, String newHost) async {
    final oldH = _normHost(oldHost);
    final newH = _normHost(newHost);
    if (oldH.isEmpty) return;
    if (newH.isEmpty || oldH == newH) {
      _map.remove(oldH);
    } else {
      _map[oldH] = newH;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(_map));
  }

  void setMemoryOverride(String oldHost, String newHost) {
    final oldH = _normHost(oldHost);
    final newH = _normHost(newHost);
    if (oldH.isEmpty) return;
    if (newH.isEmpty || oldH == newH) {
      _map.remove(oldH);
    } else {
      _map[oldH] = newH;
    }
  }

  /// Rewrites outbound [url] if its host (or suffix) matches a configured mirror override.
  String rewriteUrl(String url) {
    if (_map.isEmpty || url.isEmpty) return url;
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return url;
    final host = uri.host.toLowerCase();
    for (final entry in _map.entries) {
      if (host == entry.key) {
        return uri.replace(host: entry.value).toString();
      }
      if (host.endsWith('.${entry.key}')) {
        final sub = host.substring(0, host.length - entry.key.length);
        return uri.replace(host: '$sub${entry.value}').toString();
      }
    }
    return url;
  }

  /// Rewrites links inside an HTML/JSON response body back from `newHost` to `oldHost` so
  /// unmodified plugin parsers continue matching expected domain names.
  String restoreResponseBody(String body) {
    if (_map.isEmpty || body.isEmpty) return body;
    var out = body;
    for (final entry in _map.entries) {
      if (out.contains(entry.value)) {
        out = out.replaceAll(entry.value, entry.key);
      }
    }
    return out;
  }
}
