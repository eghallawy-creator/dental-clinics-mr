import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:dental_clinic_mr/api.dart';
import 'package:dental_clinic_mr/clinical_device_key_vault.dart';
import 'package:dental_clinic_mr/clinical_offline_database.dart';
import 'package:dental_clinic_mr/clinical_sync_session.dart';
import 'package:dental_clinic_mr/offline_lease.dart';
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

String encode(List<int> bytes) => base64UrlEncode(bytes).replaceAll('=', '');

Future<String> createLease({
  required List<int> secret,
  required String deviceId,
  required String userId,
  required String clinicId,
  required int issuedAt,
}) async {
  final header = encode(utf8.encode(jsonEncode({
    'alg': 'HS256',
    'kid': deviceId,
    'typ': 'JWT',
  })));
  final payload = encode(utf8.encode(jsonEncode({
    'iss': OfflineLeaseVerifier.issuer,
    'aud': OfflineLeaseVerifier.audience,
    'sub': userId,
    'clinic_id': clinicId,
    'device_id': deviceId,
    'role': 'owner',
    'scope': 'clinical_offline:read',
    'offline_write': 'patients',
    'iat': issuedAt,
    'exp': issuedAt + OfflineLeaseVerifier.maximumLifetimeSeconds,
    'jti': 'synthetic-session-lease',
  })));
  final input = '$header.$payload';
  final signature = await Hmac.sha256().calculateMac(
    utf8.encode(input),
    secretKey: SecretKey(secret),
  );
  return '$input.${encode(signature.bytes)}';
}

Future<void> prepareDatabase({
  required String path,
  required ClinicalDeviceKeyVault vault,
  required bool markReady,
}) async {
  final database = ClinicalOfflineDatabase(
    path: path,
    keyVault: vault,
    authorizeOpen: () async {},
  );
  await database.open();
  if (markReady) await database.markOfflineReady();
  await database.close();
}

void main() {
  test('offline session opens only with a valid lease and a completed first sync', () async {
    final folder = await Directory.systemTemp.createTemp('dental-session-offline-');
    final store = MemoryClinicalSecretStore();
    final vault = ClinicalDeviceKeyVault(store);
    try {
      final keys = await vault.loadOrCreate(databaseFileExists: false);
      final secretText = await vault.loadOrCreateDeviceSecret();
      final secret = base64Url.decode(base64Url.normalize(secretText));
      const userId = 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f3';
      const clinicId = 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f4';
      final now = DateTime.now().toUtc();
      await vault.storeOfflineLease(await createLease(
        secret: secret,
        deviceId: keys.deviceId,
        userId: userId,
        clinicId: clinicId,
        issuedAt: now.millisecondsSinceEpoch ~/ 1000,
      ));

      final path = ClinicalOfflineDatabase.testFilePath(folder);
      await prepareDatabase(path: path, vault: vault, markReady: true);
      final session = await ClinicalSyncSession.startOffline(
        databasePath: path,
        api: DentalApi('https://api.example.invalid'),
        keyVault: vault,
        userId: userId,
        clinicId: clinicId,
        role: 'owner',
      );

      expect(session.isDatabaseOpen, isTrue);
      expect(session.isOnlineSyncEnabled, isFalse);
      expect(await session.isOfflineReady, isTrue);
      await session.logout();
      expect(session.isDatabaseOpen, isFalse);
      expect(await vault.readOfflineLease(), isNull);
    } finally {
      await folder.delete(recursive: true);
    }
  });

  test('offline session rejects an expired lease before opening the cached database', () async {
    final folder = await Directory.systemTemp.createTemp('dental-session-expired-');
    final store = MemoryClinicalSecretStore();
    final vault = ClinicalDeviceKeyVault(store);
    try {
      final keys = await vault.loadOrCreate(databaseFileExists: false);
      final secretText = await vault.loadOrCreateDeviceSecret();
      final secret = base64Url.decode(base64Url.normalize(secretText));
      const userId = 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f3';
      const clinicId = 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f4';
      final old = DateTime.now().toUtc().subtract(const Duration(hours: 13));
      await vault.storeOfflineLease(await createLease(
        secret: secret,
        deviceId: keys.deviceId,
        userId: userId,
        clinicId: clinicId,
        issuedAt: old.millisecondsSinceEpoch ~/ 1000,
      ));

      final path = ClinicalOfflineDatabase.testFilePath(folder);
      await prepareDatabase(path: path, vault: vault, markReady: true);
      await expectLater(
        ClinicalSyncSession.startOffline(
          databasePath: path,
          api: DentalApi('https://api.example.invalid'),
          keyVault: vault,
          userId: userId,
          clinicId: clinicId,
          role: 'owner',
        ),
        throwsFormatException,
      );
      expect(await File(path).exists(), isTrue);
      expect(await vault.readOfflineLease(), isNotNull);
    } finally {
      await folder.delete(recursive: true);
    }
  });

  test('offline session refuses a database that never completed its first sync', () async {
    final folder = await Directory.systemTemp.createTemp('dental-session-unready-');
    final store = MemoryClinicalSecretStore();
    final vault = ClinicalDeviceKeyVault(store);
    try {
      final keys = await vault.loadOrCreate(databaseFileExists: false);
      final secretText = await vault.loadOrCreateDeviceSecret();
      final secret = base64Url.decode(base64Url.normalize(secretText));
      const userId = 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f3';
      const clinicId = 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f4';
      final now = DateTime.now().toUtc();
      await vault.storeOfflineLease(await createLease(
        secret: secret,
        deviceId: keys.deviceId,
        userId: userId,
        clinicId: clinicId,
        issuedAt: now.millisecondsSinceEpoch ~/ 1000,
      ));

      final path = ClinicalOfflineDatabase.testFilePath(folder);
      await prepareDatabase(path: path, vault: vault, markReady: false);
      await expectLater(
        ClinicalSyncSession.startOffline(
          databasePath: path,
          api: DentalApi('https://api.example.invalid'),
          keyVault: vault,
          userId: userId,
          clinicId: clinicId,
          role: 'owner',
        ),
        throwsStateError,
      );
      expect(await File(path).exists(), isTrue);
      expect(await vault.readOfflineLease(), isNotNull);
    } finally {
      await folder.delete(recursive: true);
    }
  });

  test('offline session refuses to create a new empty database from a lease alone', () async {
    final folder = await Directory.systemTemp.createTemp('dental-session-no-cache-');
    final store = MemoryClinicalSecretStore();
    final vault = ClinicalDeviceKeyVault(store);
    try {
      final keys = await vault.loadOrCreate(databaseFileExists: false);
      final secretText = await vault.loadOrCreateDeviceSecret();
      final secret = base64Url.decode(base64Url.normalize(secretText));
      const userId = 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f3';
      const clinicId = 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f4';
      final now = DateTime.now().toUtc();
      await vault.storeOfflineLease(await createLease(
        secret: secret,
        deviceId: keys.deviceId,
        userId: userId,
        clinicId: clinicId,
        issuedAt: now.millisecondsSinceEpoch ~/ 1000,
      ));

      final path = ClinicalOfflineDatabase.testFilePath(folder);
      await expectLater(
        ClinicalSyncSession.startOffline(
          databasePath: path,
          api: DentalApi('https://api.example.invalid'),
          keyVault: vault,
          userId: userId,
          clinicId: clinicId,
          role: 'owner',
        ),
        throwsStateError,
      );
      expect(await File(path).exists(), isFalse);
    } finally {
      await folder.delete(recursive: true);
    }
  });
}
