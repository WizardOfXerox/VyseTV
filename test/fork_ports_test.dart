import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/interface_scale.dart';
import 'package:vyse_tv/core/lean.dart';
import 'package:vyse_tv/core/platform/device_performance.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/services/iptv/m3u_parser.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('displayChannelName strips leading country and category tags', () {
    expect(displayChannelName('UK - BBC One HD'), 'BBC One HD');
    expect(displayChannelName('[US] | ESPN HD'), 'ESPN HD');
    expect(displayChannelName('(PH) - GMA 7'), 'GMA 7');
    expect(displayChannelName('AR / SPORTS: beIN Sports 1'), 'beIN Sports 1');
    expect(displayChannelName('HBO Family'), 'HBO Family');
    expect(displayChannelName('  *** UK : Sky Cinema  '), 'Sky Cinema');
    expect(displayChannelName(''), '');
    expect(displayChannelName('UK - '), 'UK -');
  });

  test('InterfaceScale.steps includes TV sizes up to 300%', () {
    expect(InterfaceScale.steps, [75, 85, 100, 115, 130, 150, 175, 200, 250, 300]);
  });

  test('Lean auto-enables on low-end hardware without forcing modern devices', () {
    final prev = AppSettings.leanMotion.value;
    addTearDown(() {
      AppSettings.leanMotion.value = prev;
      DevicePerformance.debugReset();
      Lean.debugOn = null;
      Lean.debugWeak = null;
    });
    AppSettings.leanMotion.value = '';
    DevicePerformance.debugReset(autoReduced: true, totalMemBytes: 1484812 * 1024);
    Lean.decide();
    expect(Lean.on, isTrue);
    expect(Lean.weak, isTrue);

    AppSettings.leanMotion.value = 'off';
    Lean.decide();
    expect(Lean.on, isFalse);

    AppSettings.leanMotion.value = '';
    DevicePerformance.debugReset(autoReduced: false, totalMemBytes: 6 << 30);
    Lean.decide();
    expect(Lean.on, isFalse);
  });
}
