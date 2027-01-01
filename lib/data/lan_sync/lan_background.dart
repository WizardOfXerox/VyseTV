import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import '../../core/lang.dart';
import 'lan_bubble_sync.dart';
import 'lan_sync_models.dart';

@pragma('vm:entry-point')
void _lanSyncTask() => FlutterForegroundTask.setTaskHandler(_LanSyncTask());

class _LanSyncTask extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    FlutterForegroundTask.sendDataToMain('sync_tick');
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    FlutterForegroundTask.sendDataToMain('sync_tick');
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}
}

class _LanLifecycleObserver with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(LanBubbleSync.instance.onAppResumed());
    }
  }
}

/// Manages instant resume sync and the Android foreground `dataSync` service so
/// Bubble LAN Sync stays alive and polls peers automatically when the app is backgrounded.
abstract final class LanBackground {
  static bool get isAndroid => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static bool _observerAttached = false;
  static bool _portReady = false;
  static final _observer = _LanLifecycleObserver();
  static bool _serviceRunning = false;

  static void _onTaskData(Object data) {
    if (data == 'sync_tick') {
      unawaited(LanBubbleSync.instance.onAppResumed());
    }
  }

  static void attachLifecycleObserver() {
    if (!_observerAttached) {
      _observerAttached = true;
      try {
        WidgetsBinding.instance.addObserver(_observer);
      } catch (_) {
        _observerAttached = false;
      }
    }
    if (isAndroid && !_portReady) {
      _portReady = true;
      try {
        FlutterForegroundTask.initCommunicationPort();
        FlutterForegroundTask.addTaskDataCallback(_onTaskData);
      } catch (_) {
        _portReady = false;
      }
    }
  }

  static Future<bool> isIgnoringBatteryOptimizations() async {
    if (!isAndroid) return true;
    try {
      return await FlutterForegroundTask.isIgnoringBatteryOptimizations;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> requestIgnoreBatteryOptimization() async {
    if (!isAndroid) return true;
    try {
      return await FlutterForegroundTask.requestIgnoreBatteryOptimization();
    } catch (_) {
      return false;
    }
  }

  static Future<void> syncServiceState(LanBubbleConfig cfg) async {
    if (!isAndroid) return;
    final want = cfg.backgroundSync && cfg.enabled && cfg.paired;
    if (want) {
      await start();
    } else if (_serviceRunning) {
      await stop();
    }
  }

  static Future<void> start() async {
    if (!isAndroid) return;
    attachLifecycleObserver();
    try {
      FlutterForegroundTask.init(
        androidNotificationOptions: AndroidNotificationOptions(
          channelId: 'vyse_lan_sync',
          channelName: tr('LAN Bubble Sync'),
          channelDescription: tr('Keeps household LAN sync responsive in the background'),
          channelImportance: NotificationChannelImportance.LOW,
          priority: NotificationPriority.LOW,
        ),
        iosNotificationOptions: const IOSNotificationOptions(),
        foregroundTaskOptions: ForegroundTaskOptions(
          eventAction: ForegroundTaskEventAction.repeat(30000),
          allowWakeLock: true,
          allowWifiLock: true,
        ),
      );
      if (await FlutterForegroundTask.checkNotificationPermission() != NotificationPermission.granted) {
        await FlutterForegroundTask.requestNotificationPermission();
      }
      if (await FlutterForegroundTask.isRunningService) {
        _serviceRunning = true;
        return;
      }
      await FlutterForegroundTask.startService(
        serviceId: 718,
        serviceTypes: [ForegroundServiceTypes.dataSync],
        notificationTitle: tr('VyseTV LAN Sync'),
        notificationText: tr('Keeping your household bubble in sync'),
        callback: _lanSyncTask,
      );
      _serviceRunning = true;
    } catch (_) {
      // Missing notification permission or OEM restriction: foreground sync still works normally.
    }
  }

  static Future<void> stop() async {
    if (!isAndroid) return;
    try {
      if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.stopService();
      }
    } catch (_) {}
    _serviceRunning = false;
  }
}
