import 'dart:convert';
import 'dart:io';

import 'package:dental_clinic_mr/api.dart';
import 'package:dental_clinic_mr/clinical_device_key_vault.dart';
import 'package:dental_clinic_mr/clinical_offline_database.dart';
import 'package:dental_clinic_mr/clinical_sync_session.dart';
import 'package:dental_clinic_mr/offline_lease.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/offline_lease_fixture.dart';

late OfflineLeaseFixture signingFixture;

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
  required String deviceId,
  required String userId,
  required String clinicId,
  required int issuedAt,
}) async {
  final payload = <String, Object?>{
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
  };
  return signingFixture.sign(payload);
}

void main() {
  setUpAll(() {
    signingFixture = OfflineLeaseFixture();
  });
  test(
    'offline session opens only with a valid lease and logout clears it',
    () async {
      final folder = await Directory.systemTemp.createTemp(
        'dental-session-offline-',
      );
      final store = MemoryClinicalSecretStore();
      final vault = ClinicalDeviceKeyVault(store);
      try {
        final keys = await vault.loadOrCreate(databaseFileExists: false);
        const userId = 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f3';
        const clinicId = 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f4';
        final now = DateTime.now().toUtc();
        final lease = await createLease(
          deviceId: keys.deviceId,
          userId: userId,
          clinicId: clinicId,
          issuedAt: now.millisecondsSinceEpoch ~/ 1000,
        );
        await vault.storeOfflineLease(lease);

        final session = await ClinicalSyncSession.startOffline(
          offlineLeasePublicJwk: signingFixture.publicKeyJwk,
          databasePath: ClinicalOfflineDatabase.testFilePath(folder),
          api: DentalApi('https://api.example.invalid'),
          keyVault: vault,
          userId: userId,
          clinicId: clinicId,
          role: 'owner',
        );

        expect(session.isDatabaseOpen, isTrue);
        expect(session.isOnlineSyncEnabled, isFalse);
        await session.logout();
        expect(session.isDatabaseOpen, isFalse);
        expect(await vault.readOfflineLease(), isNull);
      } finally {
        await folder.delete(recursive: true);
      }
    },
  );

  test(
    'offline session refuses an expired lease before creating a database file',
    () async {
      final folder = await Directory.systemTemp.createTemp(
        'dental-session-expired-',
      );
      final store = MemoryClinicalSecretStore();
      final vault = ClinicalDeviceKeyVault(store);
      try {
        final keys = await vault.loadOrCreate(databaseFileExists: false);
        const userId = 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f3';
        const clinicId = 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f4';
        final old = DateTime.now().toUtc().subtract(const Duration(hours: 13));
        await vault.storeOfflineLease(
          await createLease(
            deviceId: keys.deviceId,
            userId: userId,
            clinicId: clinicId,
            issuedAt: old.millisecondsSinceEpoch ~/ 1000,
          ),
        );

        final path = ClinicalOfflineDatabase.testFilePath(folder);
        await expectLater(
          ClinicalSyncSession.startOffline(
            offlineLeasePublicJwk: signingFixture.publicKeyJwk,
            databasePath: path,
            api: DentalApi('https://api.example.invalid'),
            keyVault: vault,
            userId: userId,
            clinicId: clinicId,
            role: 'owner',
          ),
          throwsFormatException,
        );
        expect(await File(path).exists(), isFalse);
        expect(await vault.readOfflineLease(), isNotNull);
      } finally {
        await folder.delete(recursive: true);
      }
    },
  );
}
