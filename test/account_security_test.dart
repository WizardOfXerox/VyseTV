import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/account/local_accounts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    LocalAccounts.debugReset();
    await LocalAccounts.ensureLoaded();
  });

  test('changePassword bumps sessionVersion when sign-out-others is requested', () async {
    final reg = await LocalAccounts.register(
      email: 'a@example.com',
      username: 'alice',
      name: 'Alice',
      password: 'password123',
    );
    expect(reg.sessionVersion, 0);

    final kept = await LocalAccounts.changePassword(
      reg.id,
      'password123',
      'password456',
      bumpSession: false,
    );
    expect(kept.sessionVersion, 0);
    expect(LocalAccounts.verifyPassword(kept, 'password456'), isTrue);

    final revoked = await LocalAccounts.changePassword(
      reg.id,
      'password456',
      'password789',
      bumpSession: true,
    );
    expect(revoked.sessionVersion, 1);
    expect(LocalAccounts.verifyPassword(revoked, 'password789'), isTrue);
    expect(LocalAccountRecord.fromJson(revoked.toJson())?.sessionVersion, 1);
  });

  test('account PIN is salted-hashed, replicated cleanly, and enforces requirePinOnKnownDevices', () async {
    final reg = await LocalAccounts.register(
      email: 'b@example.com',
      username: 'bob',
      name: 'Bob',
      password: 'password123',
    );
    expect(reg.hasPin, isFalse);

    final pinned = await LocalAccounts.setPin(reg.id, '4321', requireOnKnownDevices: true);
    expect(pinned, isNotNull);
    expect(pinned!.hasPin, isTrue);
    expect(pinned.pinHash, isNot('4321'));
    expect(pinned.checkPin('4321'), isTrue);
    expect(pinned.checkPin('1234'), isFalse);
    expect(pinned.requirePinOnKnownDevices, isTrue);

    final roundTrip = LocalAccountRecord.fromJson(pinned.toJson());
    expect(roundTrip?.hasPin, isTrue);
    expect(roundTrip?.requirePinOnKnownDevices, isTrue);
    expect(roundTrip?.checkPin('4321'), isTrue);

    final toggled = await LocalAccounts.setRequirePinOnKnownDevices(reg.id, false);
    expect(toggled?.requirePinOnKnownDevices, isFalse);
    expect(toggled?.checkPin('4321'), isTrue);

    final cleared = await LocalAccounts.setPin(reg.id, null);
    expect(cleared?.hasPin, isFalse);
    expect(cleared?.checkPin(''), isTrue);
  });
}
