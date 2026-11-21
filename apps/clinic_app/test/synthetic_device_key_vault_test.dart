import 'dart:convert';

import 'package:dental_clinic_mr/synthetic_device_key_vault.dart';
import 'package:flutter_test/flutter_test.dart';

class MemorySecretStore implements DeviceSecretStore {
  final entries = <String, String>{};
  int writes = 0;
  bool discardWrites = false;

  @override
  Future<String?> read(String key) async => entries[key];

  @override
  Future<void> write(String key, String value) async {
    writes++;
    if (!discardWrites) entries[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    entries.remove(key);
  }
}

class UnavailableSecretStore implements DeviceSecretStore {
  @override
  Future<String?> read(String key) async => throw StateError('Unavailable');
  @override
  Future<void> write(String key, String value) async => throw StateError('Unavailable');
  @override
  Future<void> delete(String key) async => throw StateError('Unavailable');
}

void main() {
  test('synthetic 256-bit key is created, validated and never rotated on retry', () async {
    final store = MemorySecretStore();
    final vault = SyntheticDeviceKeyVault(store);
    expect(await vault.hasValidKey(), isFalse);
    await vault.createIfMissing();
    expect(await vault.hasValidKey(), isTrue);
    final encoded = store.entries[SyntheticDeviceKeyVault.keyName]!;
    expect(base64Url.decode(encoded).length, SyntheticDeviceKeyVault.lengthBytes);
    expect(store.writes, 1);

    await vault.createIfMissing();
    expect(store.entries[SyntheticDeviceKeyVault.keyName], encoded);
    expect(store.writes, 1);
    await vault.clearDemoKey();
    expect(await vault.hasValidKey(), isFalse);
  });

  test('corrupted vault value fails closed and is never silently replaced', () async {
    final store = MemorySecretStore();
    final vault = SyntheticDeviceKeyVault(store);
    store.entries[SyntheticDeviceKeyVault.keyName] = 'invalid-and-not-base64!';
    await expectLater(vault.hasValidKey(), throwsStateError);
    await expectLater(vault.createIfMissing(), throwsStateError);
    expect(store.writes, 0);
    expect(store.entries[SyntheticDeviceKeyVault.keyName],
        'invalid-and-not-base64!');
  });

  test('a missing persistence acknowledgement fails closed', () async {
    final store = MemorySecretStore()..discardWrites = true;
    final vault = SyntheticDeviceKeyVault(store);
    await expectLater(vault.createIfMissing(), throwsStateError);
    expect(await vault.hasValidKey(), isFalse);
  });

  test('unavailable OS storage fails; no plaintext fallback occurs', () async {
    final vault = SyntheticDeviceKeyVault(UnavailableSecretStore());
    await expectLater(vault.createIfMissing(), throwsStateError);
    await expectLater(vault.hasValidKey(), throwsStateError);
    await expectLater(vault.clearDemoKey(), throwsStateError);
  });
}
