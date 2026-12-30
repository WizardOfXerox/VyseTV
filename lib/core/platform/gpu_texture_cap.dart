// Crash-safe first-boot GPU texture cap probe.
// Measures safe decode/upload limits once per device/OS/renderer fingerprint and persists them
// so large multi-image chapters (e.g., 132-image webtoons on MediaTek MT6835 / Mali Vulkan) never
// blow past driver texture or VRAM limits and trigger native SIGSEGV inside `libGLES_mali.so`.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../logs/start_log.dart';
import 'device_performance.dart';
import 'platform_detector.dart';

enum GpuCapTier { conservative, balanced, high, ultra }

@immutable
class GpuTextureProfile {
  const GpuTextureProfile({
    required this.tier,
    required this.maxTextureWidth,
    required this.maxTextureHeight,
    required this.scrollCacheExtentFactor,
    required this.imageCacheMaxBytes,
    required this.fingerprint,
    required this.reason,
    this.probeDurationMs = 0,
    this.probedAtMs = 0,
    this.crashedLastProbe = false,
  });

  final GpuCapTier tier;
  final int maxTextureWidth;
  final int maxTextureHeight;
  final double scrollCacheExtentFactor;
  final int imageCacheMaxBytes;
  final String fingerprint;
  final String reason;
  final int probeDurationMs;
  final int probedAtMs;
  final bool crashedLastProbe;

  static const fallback = GpuTextureProfile(
    tier: GpuCapTier.balanced,
    maxTextureWidth: 1440,
    maxTextureHeight: 3072,
    scrollCacheExtentFactor: 0.75,
    imageCacheMaxBytes: 80 << 20,
    fingerprint: 'default',
    reason: 'default before first-boot probe',
  );

  static GpuTextureProfile forTier(
    GpuCapTier tier, {
    required String fingerprint,
    required String reason,
    int probeDurationMs = 0,
    int probedAtMs = 0,
    bool crashedLastProbe = false,
  }) => switch (tier) {
    GpuCapTier.conservative => GpuTextureProfile(
      tier: tier,
      maxTextureWidth: 1080,
      maxTextureHeight: 2048,
      scrollCacheExtentFactor: 0.5,
      imageCacheMaxBytes: 48 << 20,
      fingerprint: fingerprint,
      reason: reason,
      probeDurationMs: probeDurationMs,
      probedAtMs: probedAtMs,
      crashedLastProbe: crashedLastProbe,
    ),
    GpuCapTier.balanced => GpuTextureProfile(
      tier: tier,
      maxTextureWidth: 1280,
      maxTextureHeight: 2560,
      scrollCacheExtentFactor: 0.65,
      imageCacheMaxBytes: 72 << 20,
      fingerprint: fingerprint,
      reason: reason,
      probeDurationMs: probeDurationMs,
      probedAtMs: probedAtMs,
      crashedLastProbe: crashedLastProbe,
    ),
    GpuCapTier.high => GpuTextureProfile(
      tier: tier,
      maxTextureWidth: 1600,
      maxTextureHeight: 4096,
      scrollCacheExtentFactor: 0.9,
      imageCacheMaxBytes: 120 << 20,
      fingerprint: fingerprint,
      reason: reason,
      probeDurationMs: probeDurationMs,
      probedAtMs: probedAtMs,
      crashedLastProbe: crashedLastProbe,
    ),
    GpuCapTier.ultra => GpuTextureProfile(
      tier: tier,
      maxTextureWidth: 2560,
      maxTextureHeight: 6144,
      scrollCacheExtentFactor: 1.25,
      imageCacheMaxBytes: 180 << 20,
      fingerprint: fingerprint,
      reason: reason,
      probeDurationMs: probeDurationMs,
      probedAtMs: probedAtMs,
      crashedLastProbe: crashedLastProbe,
    ),
  };

  GpuCapTier get downgraded => switch (tier) {
    GpuCapTier.ultra => GpuCapTier.high,
    GpuCapTier.high => GpuCapTier.balanced,
    GpuCapTier.balanced || GpuCapTier.conservative => GpuCapTier.conservative,
  };

  Map<String, Object?> toJson() => {
    'tier': tier.name,
    'maxTextureWidth': maxTextureWidth,
    'maxTextureHeight': maxTextureHeight,
    'scrollCacheExtentFactor': scrollCacheExtentFactor,
    'imageCacheMaxBytes': imageCacheMaxBytes,
    'fingerprint': fingerprint,
    'reason': reason,
    'probeDurationMs': probeDurationMs,
    'probedAtMs': probedAtMs,
    'crashedLastProbe': crashedLastProbe,
  };

  static GpuTextureProfile? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final tierName = '${raw['tier'] ?? ''}';
    final tier = GpuCapTier.values.where((t) => t.name == tierName).firstOrNull;
    if (tier == null) return null;
    return GpuTextureProfile(
      tier: tier,
      maxTextureWidth: ((raw['maxTextureWidth'] as num?)?.toInt() ?? 1280).clamp(720, 4096),
      maxTextureHeight: ((raw['maxTextureHeight'] as num?)?.toInt() ?? 2560).clamp(1536, 8192),
      scrollCacheExtentFactor: ((raw['scrollCacheExtentFactor'] as num?)?.toDouble() ?? 0.65).clamp(0.35, 1.5),
      imageCacheMaxBytes: ((raw['imageCacheMaxBytes'] as num?)?.toInt() ?? (72 << 20)).clamp(32 << 20, 256 << 20),
      fingerprint: '${raw['fingerprint'] ?? ''}',
      reason: '${raw['reason'] ?? ''}',
      probeDurationMs: (raw['probeDurationMs'] as num?)?.toInt() ?? 0,
      probedAtMs: (raw['probedAtMs'] as num?)?.toInt() ?? 0,
      crashedLastProbe: raw['crashedLastProbe'] == true,
    );
  }
}

/// Identifies MediaTek/Mali/PowerVR/Unisoc SoCs known to hit Impeller Vulkan allocation faults
/// under sustained tall-texture pressure (e.g., MT6835 `libGLES_mali.so` SIGSEGV).
bool isRiskyVulkanDriver({String? hardware, String? socModel, String? renderer}) {
  final isImpeller = renderer == null || renderer.toLowerCase().contains('impeller');
  if (!isImpeller) return false;
  final tag = '${hardware ?? ''} ${socModel ?? ''}'.toLowerCase();
  return RegExp(r'\b(mt68\d\d|mt67\d\d|mt69\d\d|mali|powervr|unisoc|ums\d+|t6\d\d)\b').hasMatch(tag);
}

/// Pure baseline classification before running the safe micro-probe.
GpuTextureProfile computeBaselineGpuProfile({
  required bool isDesktop,
  required bool isTv,
  required bool is64Bit,
  required bool isLowRam,
  int? totalMemBytes,
  String? hardware,
  String? socModel,
  String? renderer,
  required String fingerprint,
  bool crashedLastProbe = false,
}) {
  if (crashedLastProbe) {
    return GpuTextureProfile.forTier(
      GpuCapTier.conservative,
      fingerprint: fingerprint,
      reason: 'previous probe crashed',
      crashedLastProbe: true,
    );
  }
  if (isDesktop) {
    return GpuTextureProfile.forTier(GpuCapTier.ultra, fingerprint: fingerprint, reason: 'desktop');
  }
  if (!is64Bit || isLowRam || (totalMemBytes != null && totalMemBytes <= (3072 << 20))) {
    return GpuTextureProfile.forTier(
      GpuCapTier.conservative,
      fingerprint: fingerprint,
      reason: 'low memory / 32-bit',
    );
  }
  if (isTv) {
    return GpuTextureProfile.forTier(GpuCapTier.balanced, fingerprint: fingerprint, reason: 'TV memory cap');
  }
  if (isRiskyVulkanDriver(hardware: hardware, socModel: socModel, renderer: renderer)) {
    final memGiB = totalMemBytes == null ? 0.0 : totalMemBytes / (1024 * 1024 * 1024);
    final soc = (socModel?.isNotEmpty == true ? socModel : hardware) ?? 'mali';
    return GpuTextureProfile.forTier(
      memGiB >= 9.0 ? GpuCapTier.high : GpuCapTier.balanced,
      fingerprint: fingerprint,
      reason: 'Vulkan driver guard ($soc, ${memGiB.toStringAsFixed(1)}GiB)',
    );
  }
  if (totalMemBytes != null) {
    final gb = totalMemBytes / (1024 * 1024 * 1024);
    if (gb < 6.0) {
      return GpuTextureProfile.forTier(GpuCapTier.balanced, fingerprint: fingerprint, reason: 'mid RAM (${gb.toStringAsFixed(1)}GiB)');
    }
    if (gb >= 10.0) {
      return GpuTextureProfile.forTier(GpuCapTier.high, fingerprint: fingerprint, reason: 'flagship Android (${gb.toStringAsFixed(1)}GiB)');
    }
    return GpuTextureProfile.forTier(GpuCapTier.high, fingerprint: fingerprint, reason: 'high RAM (${gb.toStringAsFixed(1)}GiB)');
  }
  return GpuTextureProfile.forTier(GpuCapTier.balanced, fingerprint: fingerprint, reason: 'unknown RAM fallback');
}

/// Manages the cached & dynamically probed [GpuTextureProfile] for this device.
abstract final class GpuTextureCap {
  static const _profileKey = 'gpu.textureCap.profile';
  static const _probingKey = 'gpu.textureCap.probing';
  static const _probeVersion = 1;

  static final profile = ValueNotifier<GpuTextureProfile>(GpuTextureProfile.fallback);

  static int get maxTextureWidth => profile.value.maxTextureWidth;
  static int get maxTextureHeight => profile.value.maxTextureHeight;
  static double get scrollCacheExtentFactor => profile.value.scrollCacheExtentFactor;
  static bool get isTight => profile.value.tier == GpuCapTier.conservative || profile.value.tier == GpuCapTier.balanced;

  static String _fingerprint() {
    final memMb = DevicePerformance.totalMemBytes == null ? 0 : DevicePerformance.totalMemBytes! >> 20;
    return [
      'v$_probeVersion',
      PlatformDetector.isDesktopOS() ? 'desktop' : (PlatformDetector.isTV() ? 'tv' : 'mobile'),
      DevicePerformance.hardware ?? '',
      DevicePerformance.socModel ?? '',
      DevicePerformance.osRelease ?? '',
      DevicePerformance.renderer ?? '',
      '$memMb',
    ].join('|');
  }

  /// Loads the persisted profile immediately if it matches this device fingerprint; otherwise
  /// applies a safe baseline right away and runs a crash-safe progressive micro-probe.
  static Future<GpuTextureProfile> loadAndMaybeProbe({bool forceReprobe = false}) async {
    final prefs = await SharedPreferences.getInstance();
    final fp = _fingerprint();
    final crashedLast = prefs.getBool(_probingKey) == true;

    if (!forceReprobe && !crashedLast) {
      final raw = prefs.getString(_profileKey);
      if (raw != null && raw.isNotEmpty) {
        try {
          final parsed = GpuTextureProfile.fromJson(jsonDecode(raw));
          if (parsed != null && parsed.fingerprint == fp) {
            profile.value = parsed;
            _applyCacheBudget(parsed);
            return parsed;
          }
        } catch (_) {}
      }
    }

    final baseline = computeBaselineGpuProfile(
      isDesktop: PlatformDetector.isDesktopOS(),
      isTv: PlatformDetector.isTV(),
      is64Bit: DevicePerformance.is64Bit,
      isLowRam: DevicePerformance.isLowRamDevice,
      totalMemBytes: DevicePerformance.totalMemBytes,
      hardware: DevicePerformance.hardware,
      socModel: DevicePerformance.socModel,
      renderer: DevicePerformance.renderer,
      fingerprint: fp,
      crashedLastProbe: crashedLast,
    );

    profile.value = baseline;
    _applyCacheBudget(baseline);

    if (crashedLast) {
      await prefs.setBool(_probingKey, false);
      await prefs.setString(_profileKey, jsonEncode(baseline.toJson()));
      StartLog.note('gpu cap: previous probe crashed -> locked ${baseline.tier.name} (${baseline.maxTextureWidth}x${baseline.maxTextureHeight})');
      return baseline;
    }

    // Write sentinel BEFORE any texture allocation so a native crash self-heals on next boot.
    await prefs.setBool(_probingKey, true);
    final sw = Stopwatch()..start();
    var finalProfile = baseline;
    try {
      final steps = <(int, int)>[
        (512, 512),
        (1024, 1024),
        if (baseline.tier.index >= GpuCapTier.balanced.index) (1024, 2048),
        if (baseline.tier.index >= GpuCapTier.high.index) (1024, 3072),
      ];
      for (final (w, h) in steps) {
        final stepSw = Stopwatch()..start();
        final ok = await _probePixelDecode(w, h);
        stepSw.stop();
        if (!ok || stepSw.elapsedMilliseconds > 350) {
          finalProfile = GpuTextureProfile.forTier(
            baseline.downgraded,
            fingerprint: fp,
            reason: '${baseline.reason}; downgraded at ${w}x$h (${stepSw.elapsedMilliseconds}ms)',
            probeDurationMs: sw.elapsedMilliseconds,
            probedAtMs: DateTime.now().millisecondsSinceEpoch,
          );
          break;
        }
      }
      sw.stop();
      if (finalProfile.probedAtMs == 0) {
        finalProfile = GpuTextureProfile.forTier(
          baseline.tier,
          fingerprint: fp,
          reason: '${baseline.reason}; probe ok',
          probeDurationMs: sw.elapsedMilliseconds,
          probedAtMs: DateTime.now().millisecondsSinceEpoch,
        );
      }
    } catch (e) {
      sw.stop();
      finalProfile = GpuTextureProfile.forTier(
        baseline.downgraded,
        fingerprint: fp,
        reason: '${baseline.reason}; probe error ($e)',
        probeDurationMs: sw.elapsedMilliseconds,
        probedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
    } finally {
      await prefs.setBool(_probingKey, false);
    }

    await prefs.setString(_profileKey, jsonEncode(finalProfile.toJson()));
    profile.value = finalProfile;
    _applyCacheBudget(finalProfile);
    StartLog.note(
      'gpu cap: ${finalProfile.tier.name} ${finalProfile.maxTextureWidth}x${finalProfile.maxTextureHeight} '
      'cache=${finalProfile.imageCacheMaxBytes >> 20}MB scroll=${finalProfile.scrollCacheExtentFactor}x '
      '(${finalProfile.probeDurationMs}ms, ${finalProfile.reason})',
    );
    return finalProfile;
  }

  /// Safely allocates and disposes a tiny synthetic RGBA bitmap through Flutter's image codec.
  static Future<bool> _probePixelDecode(int width, int height) {
    final c = Completer<bool>();
    final bytes = Uint8List(width * height * 4);
    // Touch sparse bytes so memory is actually backed without burning CPU.
    final stride = math.max(4, width * 4);
    for (var i = 0; i < bytes.length; i += stride) {
      bytes[i] = 0x40;
      bytes[i + 3] = 0xFF;
    }
    try {
      ui.decodeImageFromPixels(
        bytes,
        width,
        height,
        ui.PixelFormat.rgba8888,
        (image) {
          image.dispose();
          if (!c.isCompleted) c.complete(true);
        },
      );
    } catch (_) {
      if (!c.isCompleted) c.complete(false);
    }
    return c.future.timeout(const Duration(seconds: 2), onTimeout: () => false);
  }

  static void _applyCacheBudget(GpuTextureProfile p) {
    try {
      final cache = PaintingBinding.instance.imageCache;
      if (cache.maximumSizeBytes > p.imageCacheMaxBytes || p.tier == GpuCapTier.conservative || p.tier == GpuCapTier.balanced) {
        cache.maximumSizeBytes = p.imageCacheMaxBytes;
      }
      if (p.tier == GpuCapTier.conservative) {
        cache.maximumSize = math.min(cache.maximumSize, 260);
      } else if (p.tier == GpuCapTier.balanced) {
        cache.maximumSize = math.min(cache.maximumSize, 420);
      }
    } catch (_) {}
  }

  /// Trims live/cached images after exiting heavy multi-image readers on tight GPU profiles.
  static void trimIfTight() {
    if (!isTight) return;
    try {
      final cache = PaintingBinding.instance.imageCache;
      if (cache.currentSizeBytes > profile.value.imageCacheMaxBytes) {
        cache.clear();
      }
    } catch (_) {}
  }
}
