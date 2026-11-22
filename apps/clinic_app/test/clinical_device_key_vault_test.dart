import 'package:dental_clinic_mr/clinical_device_key_vault.dart';
import 'package:flutter_test/flutter_test.dart';

class MemoryClinicalSecretStore implements ClinicalDeviceSecretStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

void main() {
  test('creates a device-bound 256-bit key exactly once', () async {
    final store = MemoryClinicalSecretStore();
    final vault = ClinicalDeviceKeyVault(store);

    final first = await vault.loadOrCreate(databaseFileExists: false);
    final second = await vault.loadOrCreate(databaseFileExists: false);

    expect(first.databaseKey, second.databaseKey);
    expect(first.deviceId, second.deviceId);
    expect(first.keyId, second.keyId);
    expect(first.databaseKey.length, greaterThanOrEqualTo(43));
  });

  test('database keys are isolated by clinic, user and role scope', () async {
    final store = MemoryClinicalSecretStore();
    final scopeA = await ClinicalDeviceKeyVault.scopeFor(
      clinicId: 'clinic-a',
      userId: 'user-1',
      role: 'dentist',
    );
    final scopeB = await ClinicalDeviceKeyVault.scopeFor(
      clinicId: 'clinic-b',
      userId: 'user-1',
      role: 'dentist',
    );
    final scopeC = await ClinicalDeviceKeyVault.scopeFor(
      clinicId: 'clinic-a',
      userId: 'user-1',
      role: 'reception',
    );
    expect(scopeA, isNot(scopeB));
    expect(scopeA, isNot(scopeC));

    final a = await ClinicalDeviceKeyVault(store, scope: scopeA)
        .loadOrCreate(databaseFileExists: false);
    final b = await ClinicalDeviceKeyVault(store, scope: scopeB)
        .loadOrCreate(databaseFileExists: false);
    final c = await ClinicalDeviceKeyVault(store, scope: scopeC)
        .loadOrCreate(databaseFileExists: false);

    expect(a.databaseKey, isNot(b.databaseKey));
    expect(a.databaseKey, isNot(c.databaseKey));
    expect(a.deviceId, isNot(b.deviceId));
    expect(a.deviceId, isNot(c.deviceId));
    expect(await ClinicalDeviceKeyVault(store, scope: scopeA).readOfflineLease(), isNull);
    expect(await ClinicalDeviceKeyVault(store, scope: scopeB).readOfflineLease(), isNull);
  });

  test('device proof key is separate from the database key and remains stable', () async {
    final store = MemoryClinicalSecretStore();
    final vault = ClinicalDeviceKeyVault(store);
    final keys = await vault.loadOrCreate(databaseFileExists: false);

    final proofKey = await vault.loadOrCreateDeviceSecret();
    final repeated = await vault.loadOrCreateDeviceSecret();

    expect(proofKey, repeated);
    expect(proofKey, isNot(keys.databaseKey));
    expect(proofKey.length, greaterThanOrEqualTo(43));
  });

  test('lost device proof key rotates device ID and invalidates stored offline lease', () async {
    final store = MemoryClinicalSecretStore();
    final vault = ClinicalDeviceKeyVault(store);
    final first = await vault.loadOrCreate(databaseFileExists: false);
    final firstSecret = await vault.loadOrCreateDeviceSecret();
    await vault.storeOfflineLease('synthetic-offline-lease');
    await store.delete(ClinicalDeviceKeyVault.deviceSecretName);

    final second = await vault.loadOrCreate(databaseFileExists: false);
    final secondSecret = await vault.loadOrCreateDeviceSecret();

    expect(second.deviceId, isNot(first.deviceId));
    expect(secondSecret, isNot(firstSecret));
    expect(await vault.readOfflineLease(), isNull);
  });

  test('encrypted recovery bundle restores the same DB key on a new device', () async {
    final originalVault = ClinicalDeviceKeyVault(MemoryClinicalSecretStore());
    final original = await originalVault.loadOrCreate(databaseFileExists: false);
    final originalDeviceSecret = await originalVault.loadOrCreateDeviceSecret();
    final recovery = await originalVault.createRecoveryMaterial();

    expect(recovery.recoveryCode, isNotEmpty);
    expect(recovery.encryptedBundle, isNot(contains(original.databaseKey)));
    expect(recovery.encryptedBundle, isNot(contains(recovery.recoveryCode)));

    final newStore = MemoryClinicalSecretStore();
    final newVault = ClinicalDeviceKeyVault(newStore);
    await newVault.restoreFromRecoveryMaterial(
      encryptedBundle: recovery.encryptedBundle,
      recoveryCode: recovery.recoveryCode,
      databaseFileExists: false,
    );
    final restored = await newVault.loadOrCreate(databaseFileExists: false);

    expect(restored.databaseKey, original.databaseKey);
    expect(restored.keyId, original.keyId);
    expect(restored.deviceId, isNot(original.deviceId));
    final restoredDeviceSecret = await newVault.loadOrCreateDeviceSecret();
    expect(restoredDeviceSecret, isNot(originalDeviceSecret));
  });

  test('wrong recovery code and tampered bundle fail closed', () async {
    final source = ClinicalDeviceKeyVault(MemoryClinicalSecretStore());
    await source.loadOrCreate(databaseFileExists: false);
    final recovery = await source.createRecoveryMaterial();

    final wrongCodeVault = ClinicalDeviceKeyVault(MemoryClinicalSecretStore());
    await expectLater(
      wrongCodeVault.restoreFromRecoveryMaterial(
        encryptedBundle: recovery.encryptedBundle,
        recoveryCode: 'A' * recovery.recoveryCode.length,
        databaseFileExists: false,
      ),
      throwsA(anything),
    );
    expect(
      await wrongCodeVault.store.read(ClinicalDeviceKeyVault.databaseKeyName),
      isNull,
    );

    final tampered = recovery.encryptedBundle.replaceFirst('"ciphertext":"', '"ciphertext":"AA');
    final tamperedVault = ClinicalDeviceKeyVault(MemoryClinicalSecretStore());
    await expectLater(
      tamperedVault.restoreFromRecoveryMaterial(
        encryptedBundle: tampered,
        recoveryCode: recovery.recoveryCode,
        databaseFileExists: false,
      ),
      throwsA(anything),
    );
    expect(
      await tamperedVault.store.read(ClinicalDeviceKeyVault.databaseKeyName),
      isNull,
    );
  });

  test('missing key cannot silently create a new key for an existing DB file', () async {
    final vault = ClinicalDeviceKeyVault(MemoryClinicalSecretStore());
    await expectLater(
      vault.loadOrCreate(databaseFileExists: true),
      throwsStateError,
    );
    expect(
      await vault.store.read(ClinicalDeviceKeyVault.databaseKeyName),
      isNull,
    );
  });

  test('recovery never overwrites an existing device key', () async {
    final source = ClinicalDeviceKeyVault(MemoryClinicalSecretStore());
    await source.loadOrCreate(databaseFileExists: false);
    final recovery = await source.createRecoveryMaterial();

    final targetStore = MemoryClinicalSecretStore();
    final target = ClinicalDeviceKeyVault(targetStore);
    final existing = await target.loadOrCreate(databaseFileExists: false);
    await expectLater(
      target.restoreFromRecoveryMaterial(
        encryptedBundle: recovery.encryptedBundle,
        recoveryCode: recovery.recoveryCode,
        databaseFileExists: false,
      ),
      throwsStateError,
    );
    expect(
      (await target.loadOrCreate(databaseFileExists: false)).databaseKey,
      existing.databaseKey,
    );
  });
}
