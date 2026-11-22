import 'dart:convert';
import 'dart:io';

import 'package:dental_clinic_mr/device_encrypted_synthetic_lab.dart';
import 'package:dental_clinic_mr/synthetic_device_key_vault.dart';
import 'package:flutter_test/flutter_test.dart';

class MemorySecretStore implements DeviceSecretStore {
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
  test('OS-vault key encrypts a persisted offline FAKE record', () async {
    final folder = await Directory.systemTemp.createTemp('device-fake-enc-');
    final path = '${folder.path}/local-fake.sqlite';
    final secrets = MemorySecretStore();
    final cache = SyntheticDeviceEncryptedCache(
      path: path,
      vault: SyntheticDeviceKeyVault(secrets),
    );
    try {
      final original = await cache.open();
      await original.addMarker('FAKE-OFFLINE-QUEUED');
      await original.close();

      final bytes = await File(path).readAsBytes();
      expect(
        utf8.decode(bytes, allowMalformed: true).contains('FAKE-OFFLINE-QUEUED'),
        isFalse,
      );

      final reopened = await cache.open();
      expect(await reopened.markers(), contains('FAKE-OFFLINE-QUEUED'));
      await reopened.close();
    } finally {
      await folder.delete(recursive: true);
    }
  });

  test('lost key never silently rekeys a preexisting fake database', () async {
    final folder = await Directory.systemTemp.createTemp('device-fake-key-');
    final path = '${folder.path}/local-fake.sqlite';
    final secrets = MemorySecretStore();
    final vault = SyntheticDeviceKeyVault(secrets);
    final cache = SyntheticDeviceEncryptedCache(path: path, vault: vault);
    try {
      final original = await cache.open();
      await original.addMarker('FAKE-SAVED');
      await original.close();

      final before = await File(path).readAsBytes();
      await vault.clearDemoKey();
      await expectLater(cache.open(), throwsStateError);
      expect(secrets.values, isEmpty);
      expect(await File(path).readAsBytes(), before);
    } finally {
      await folder.delete(recursive: true);
    }
  });

  test('corrupt or mismatched key is rejected for existing file', () async {
    final folder = await Directory.systemTemp.createTemp('device-fake-bad-');
    final path = '${folder.path}/local-fake.sqlite';
    final secrets = MemorySecretStore();
    final vault = SyntheticDeviceKeyVault(secrets);
    final cache = SyntheticDeviceEncryptedCache(path: path, vault: vault);
    try {
      final original = await cache.open();
      await original.addMarker('FAKE-PERSISTED');
      await original.close();

      secrets.values[SyntheticDeviceKeyVault.keyName] = 'invalid!';
      await expectLater(cache.open(), throwsStateError);

      secrets.values[SyntheticDeviceKeyVault.keyName] =
          base64UrlEncode(List<int>.filled(32, 7));
      await expectLater(cache.open(), throwsA(anything));
    } finally {
      await folder.delete(recursive: true);
    }
  });
}
