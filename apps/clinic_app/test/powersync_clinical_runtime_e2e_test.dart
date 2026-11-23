import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:powersync/powersync.dart' as ps;

import '../lib/api.dart';
import '../lib/clinical_device_key_vault.dart';
import '../lib/dental_powersync_connector.dart';

const _enabled = bool.fromEnvironment('POWERSYNC_RUNTIME_E2E');

class _MemoryDeviceStore implements ClinicalDeviceSecretStore {
  final Map<String, String> values = <String, String>{};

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

Future<(DentalApi, Map<String, dynamic>)> _login(
  String base,
  String email,
  String password,
) async {
  final api = DentalApi(base);
  final login = await api.call('POST', '/api/v1/auth/login', {
    'email': email,
    'password': password,
  }) as Map<String, dynamic>;
  final accessToken = login['accessToken'];
  if (accessToken is! String || accessToken.isEmpty) {
    throw StateError('Synthetic API login did not return an access token.');
  }
  api.accessToken = accessToken;
  final me = await api.call('GET', '/api/v1/me') as Map<String, dynamic>;
  return (api, me);
}

Future<void> _verifyStaff({
  required String base,
  required String powerSyncEndpoint,
  required String password,
  required String email,
  required String expectedRole,
  required String expectedClinicId,
  required List<String> expectedNames,
  required DentalApi clinicOwnerApi,
}) async {
  final (api, me) = await _login(base, email, password);
  expect(me['role'], expectedRole, reason: 'synthetic role for $email');
  expect(me['clinicId'], expectedClinicId, reason: 'clinic identity for $email');

  final store = _MemoryDeviceStore();
  final scope = await ClinicalDeviceKeyVault.scopeFor(
    clinicId: expectedClinicId,
    userId: me['id'] as String,
    role: expectedRole,
  );
  final vault = ClinicalDeviceKeyVault(store, scope: scope);
  final keys = await vault.loadOrCreate(databaseFileExists: false);
  final deviceSecret = await vault.loadOrCreateDeviceSecret();

  final registration = await api.call('POST', '/api/v1/devices/register', {
    'deviceId': keys.deviceId,
    'deviceName': 'Synthetic PowerSync runtime E2E',
    'deviceSecret': deviceSecret,
  }) as Map<String, dynamic>;
  expect(registration['active'], isTrue);

  final directory = await Directory.systemTemp.createTemp('dental-powersync-e2e-');
  final path = '${directory.path}${Platform.pathSeparator}clinical-runtime.sqlite';
  const schema = ps.Schema([
    ps.Table('fake_patients', [
      ps.Column.text('fake_name'),
      ps.Column.text('fake_phone'),
      ps.Column.text('created_at'),
    ]),
  ]);

  var rejectedAfterRevocation = false;
  final connector = DentalPowerSyncConnector(
    api: api,
    powerSyncEndpoint: powerSyncEndpoint,
    deviceId: keys.deviceId,
    clinicId: expectedClinicId,
    userId: me['id'] as String,
    loadDeviceSecret: vault.loadOrCreateDeviceSecret,
    onDeviceRejected: () async {
      rejectedAfterRevocation = true;
    },
  );

  ps.PowerSyncDatabase? database;
  ps.PowerSyncDatabase? reopened;
  try {
    database = ps.PowerSyncDatabase(
      schema: schema,
      path: path,
      encryption: ps.EncryptionOptions(key: keys.databaseKey),
    );
    await database.initialize();
    await database.connect(connector: connector);
    await database.waitForFirstSync().timeout(const Duration(seconds: 90));

    final rows = await database.getAll(
      'SELECT fake_name FROM fake_patients ORDER BY fake_name',
    );
    final names = rows.map((row) => row['fake_name'] as String).toList();
    expect(names, unorderedEquals(expectedNames),
        reason: 'PowerSync tenant/role stream for $email');

    await database.disconnect();
    final offlineRows = await database.getAll(
      'SELECT fake_name FROM fake_patients ORDER BY fake_name',
    );
    expect(
      offlineRows.map((row) => row['fake_name'] as String).toList(),
      unorderedEquals(expectedNames),
      reason: 'offline cache for $email',
    );
    await database.close();
    database = null;

    final artifacts = directory.listSync(recursive: true).whereType<File>();
    final raw = <int>[];
    for (final file in artifacts) {
      raw.addAll(await file.readAsBytes());
    }
    final plaintext = latin1.decode(raw, allowInvalid: true);
    expect(plaintext.contains('FAKE-CLINIC-A-PATIENT'), isFalse);
    expect(plaintext.contains('FAKE-CLINIC-B-PATIENT'), isFalse);

    reopened = ps.PowerSyncDatabase(
      schema: schema,
      path: path,
      encryption: ps.EncryptionOptions(key: keys.databaseKey),
    );
    await reopened.initialize();
    final reopenedRows = await reopened.getAll(
      'SELECT fake_name FROM fake_patients ORDER BY fake_name',
    );
    expect(
      reopenedRows.map((row) => row['fake_name'] as String).toList(),
      unorderedEquals(expectedNames),
      reason: 'encrypted offline reopen for $email',
    );
    await reopened.close();
    reopened = null;

    await clinicOwnerApi.call(
      'POST',
      '/api/v1/devices/${keys.deviceId}/revoke',
    );
    await expectLater(
      connector.fetchCredentials(),
      throwsA(isA<DentalApiException>()),
    );
    expect(rejectedAfterRevocation, isTrue,
        reason: 'revoked-device callback for $email');
  } finally {
    if (database != null) {
      try {
        await database.disconnect();
      } catch (_) {}
      await database.close();
    }
    if (reopened != null) {
      await reopened.close();
    }
    store.values.clear();
    await directory.delete(recursive: true);
  }
}

void main() {
  test(
    'PowerSync runtime enforces clinic, role, device, revocation and encrypted offline cache',
    () async {
      final base = Platform.environment['DENTAL_TEST_BASE'] ??
          'http://127.0.0.1:5000';
      final endpoint = Platform.environment['DENTAL_POWERSYNC_ENDPOINT'] ??
          'http://127.0.0.1:8088';
      final password = Platform.environment['DENTAL_BOOTSTRAP_PASSWORD'];
      if (password == null || password.isEmpty) {
        throw StateError('DENTAL_BOOTSTRAP_PASSWORD is required for the synthetic E2E test.');
      }

      final (ownerAApi, ownerAMe) =
          await _login(base, 'clinic-a@example.invalid', password);
      final (ownerBApi, ownerBMe) =
          await _login(base, 'clinic-b@example.invalid', password);
      final clinicA = ownerAMe['clinicId'] as String;
      final clinicB = ownerBMe['clinicId'] as String;
      expect(clinicA, isNot(clinicB));

      await _verifyStaff(
        base: base,
        powerSyncEndpoint: endpoint,
        password: password,
        email: 'clinic-a@example.invalid',
        expectedRole: 'owner',
        expectedClinicId: clinicA,
        expectedNames: const ['FAKE-CLINIC-A-PATIENT'],
        clinicOwnerApi: ownerAApi,
      );
      await _verifyStaff(
        base: base,
        powerSyncEndpoint: endpoint,
        password: password,
        email: 'staff-0@example.invalid',
        expectedRole: 'dentist',
        expectedClinicId: clinicA,
        expectedNames: const ['FAKE-CLINIC-A-PATIENT'],
        clinicOwnerApi: ownerAApi,
      );
      await _verifyStaff(
        base: base,
        powerSyncEndpoint: endpoint,
        password: password,
        email: 'staff-1@example.invalid',
        expectedRole: 'assistant',
        expectedClinicId: clinicA,
        expectedNames: const ['FAKE-CLINIC-A-PATIENT'],
        clinicOwnerApi: ownerAApi,
      );
      await _verifyStaff(
        base: base,
        powerSyncEndpoint: endpoint,
        password: password,
        email: 'staff-2@example.invalid',
        expectedRole: 'reception',
        expectedClinicId: clinicA,
        expectedNames: const ['FAKE-CLINIC-A-PATIENT'],
        clinicOwnerApi: ownerAApi,
      );
      await _verifyStaff(
        base: base,
        powerSyncEndpoint: endpoint,
        password: password,
        email: 'staff-3@example.invalid',
        expectedRole: 'accountant',
        expectedClinicId: clinicA,
        expectedNames: const [],
        clinicOwnerApi: ownerAApi,
      );
      await _verifyStaff(
        base: base,
        powerSyncEndpoint: endpoint,
        password: password,
        email: 'clinic-b@example.invalid',
        expectedRole: 'owner',
        expectedClinicId: clinicB,
        expectedNames: const ['FAKE-CLINIC-B-PATIENT'],
        clinicOwnerApi: ownerBApi,
      );
    },
    skip: !_enabled,
    timeout: const Timeout(Duration(minutes: 12)),
  );
}
