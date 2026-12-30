// Centralized AI token quota & per-feature approval guard modeled after Caye's `caye.ai` policy:
// - Tracks monthly token usage per feature (`novel_translate`, `manga_translate`, `quick_translate`).
// - Enforces an optional monthly token budget (`0` = unlimited, preserving default behavior).
// - Enforces explicit per-feature approval toggles so plugins or background tasks cannot burn
//   paid tokens unexpectedly.

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Named AI features governed by approval and monthly token budgets.
enum AiFeature {
  novelTranslate('novel_translate'),
  mangaTranslate('manga_translate'),
  quickTranslate('quick_translate');

  const AiFeature(this.id);
  final String id;
}

/// Decision returned before calling a remote AI provider.
class AiQuotaDecision {
  const AiQuotaDecision({
    required this.allowed,
    required this.estimatedTokens,
    required this.usedThisMonth,
    required this.monthlyBudget,
    this.deniedReason,
  });

  final bool allowed;
  final int estimatedTokens;
  final int usedThisMonth;
  final int monthlyBudget; // 0 = unlimited
  final String? deniedReason;

  int get remaining => monthlyBudget <= 0 ? -1 : (monthlyBudget - usedThisMonth).clamp(0, monthlyBudget);
}

/// Conservative token estimate (~4 characters per token, minimum 1 for non-empty input).
int estimateAiTokens(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return 0;
  return (trimmed.length / 4).ceil();
}

/// Format current month bucket key (`YYYY-MM`).
String aiMonthBucket(DateTime now) =>
    '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}';

/// Pure quota check helper (no I/O) used by [AiQuotaGuard] and unit tests.
AiQuotaDecision evaluateAiQuota({
  required AiFeature feature,
  required int estimatedTokens,
  required int usedThisMonth,
  required int monthlyBudget,
  required bool featureApproved,
}) {
  if (!featureApproved) {
    return AiQuotaDecision(
      allowed: false,
      estimatedTokens: estimatedTokens,
      usedThisMonth: usedThisMonth,
      monthlyBudget: monthlyBudget,
      deniedReason: 'AI feature "${feature.id}" is disabled by approval policy.',
    );
  }
  if (monthlyBudget > 0 && usedThisMonth + estimatedTokens > monthlyBudget) {
    return AiQuotaDecision(
      allowed: false,
      estimatedTokens: estimatedTokens,
      usedThisMonth: usedThisMonth,
      monthlyBudget: monthlyBudget,
      deniedReason: 'Monthly AI token budget exceeded ($usedThisMonth / $monthlyBudget).',
    );
  }
  return AiQuotaDecision(
    allowed: true,
    estimatedTokens: estimatedTokens,
    usedThisMonth: usedThisMonth,
    monthlyBudget: monthlyBudget,
  );
}

/// Persistent monthly token budget and per-feature approval guard.
class AiQuotaGuard {
  AiQuotaGuard._();

  static const _prefKey = 'ai_trans.quota.v1';
  static String _month = '';
  static int _monthlyBudget = 0; // 0 = unlimited
  static Map<String, int> _usage = {};
  static Map<String, bool> _approvals = {};
  static bool _loaded = false;

  static Future<void> load({DateTime? now}) async {
    if (_loaded) {
      _rollMonthIfNeeded(now ?? DateTime.now());
      return;
    }
    _loaded = true;
    final currentMonth = aiMonthBucket(now ?? DateTime.now());
    _month = currentMonth;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      _monthlyBudget = ((decoded['budget'] as num?)?.toInt() ?? 0).clamp(0, 100000000);
      final savedMonth = '${decoded['month'] ?? ''}';
      if (savedMonth == currentMonth && decoded['usage'] is Map) {
        _usage = {
          for (final e in (decoded['usage'] as Map).entries)
            if (e.key is String && e.value is num) e.key as String: (e.value as num).toInt(),
        };
      } else {
        _usage = {};
      }
      if (decoded['approvals'] is Map) {
        _approvals = {
          for (final e in (decoded['approvals'] as Map).entries)
            if (e.key is String && e.value is bool) e.key as String: e.value as bool,
        };
      }
    } catch (_) {}
  }

  static void _rollMonthIfNeeded(DateTime now) {
    final m = aiMonthBucket(now);
    if (_month != m) {
      _month = m;
      _usage = {};
    }
  }

  static int get monthlyBudget => _monthlyBudget;

  static int get totalUsedThisMonth => _usage.values.fold(0, (a, b) => a + b);

  static int usedFor(AiFeature feature) => _usage[feature.id] ?? 0;

  static bool isApproved(AiFeature feature) => _approvals[feature.id] ?? true;

  static Future<void> setMonthlyBudget(int tokens) async {
    _monthlyBudget = tokens.clamp(0, 100000000);
    await _persist();
  }

  static Future<void> setFeatureApproved(AiFeature feature, bool approved) async {
    _approvals[feature.id] = approved;
    await _persist();
  }

  static Future<AiQuotaDecision> check(
    AiFeature feature, {
    required int estimatedTokens,
    DateTime? now,
  }) async {
    await load(now: now);
    return evaluateAiQuota(
      feature: feature,
      estimatedTokens: estimatedTokens,
      usedThisMonth: totalUsedThisMonth,
      monthlyBudget: _monthlyBudget,
      featureApproved: isApproved(feature),
    );
  }

  static Future<void> recordUsage(
    AiFeature feature,
    int tokens, {
    DateTime? now,
  }) async {
    if (tokens <= 0) return;
    await load(now: now);
    _usage[feature.id] = (_usage[feature.id] ?? 0) + tokens;
    await _persist();
  }

  static Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefKey,
        jsonEncode({
          'month': _month,
          'budget': _monthlyBudget,
          'usage': _usage,
          'approvals': _approvals,
        }),
      );
    } catch (_) {}
  }

  static void debugReset({DateTime? now}) {
    _month = aiMonthBucket(now ?? DateTime.now());
    _monthlyBudget = 0;
    _usage = {};
    _approvals = {};
    _loaded = true;
  }
}
