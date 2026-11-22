import 'dart:convert';
import 'dart:io';

import 'package:dental_clinic_mr/api.dart';
import 'package:dental_clinic_mr/powersync_device_auth.dart';
import 'package:dental_clinic_mr/session_store.dart';
import 'package:dental_clinic_mr/synthetic_device_key_vault.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:powersync/powersync.dart' as ps;

class MemorySecureStore implements SecureKeyValueStore, DeviceSecretStore {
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

const _enabled = bool.fromEnvironment('POWERSYNC_E2E', defaultValue: false);

void main() {
  test(
    'encrypted PowerSync stream enforces clinic and staff-role access offline',
    () async {
      final base = Platform.environment['DENTAL_TEST_BASE'] ?? 'http://127.0.0.1:5000';
      final password = Platform.environment['DENTAL_BOOTSTRAP_PASSWORD'];
      if (password == null || password.isEmpty) {
        throw StateError('DENTAL_BOOTSTRAP_PASSWORD is required for this E2E test');
      }

      // Owner and dentist in clinic A can read its patient summary stream.
      await _verifyStaff(
        baseUrl: base,
        email: 'clinic-a@example.invalid',
        password: password,
        expectedLabels: const ['FAKE-CLINIC-A-PATIENT'],
        forbiddenLabels: const ['FAKE-CLINIC-B-PATIENT'],
      );
      await _verifyStaff(
        baseUrl: base,
        email: 'staff-0@example.invalid',
        password: password,
        expectedLabels: const ['FAKE-CLINIC-A-PATIENT'],
        forbiddenLabels: const ['FAKE-CLINIC-B-PATIENT'],
      );
      await _verifyStaff(
        baseUrl: base,
        email: 'staff-1@example.invalid',
        password: password,
        expectedLabels: const ['FAKE-CLINIC-A-PATIENT'],
        forbiddenLabels: const ['FAKE-CLINIC-B-PATIENT'],
      );

      // Accountants can obtain a sync token but must not receive this clinical stream.
      await _verifyStaff(
        baseUrl: base,
        email: 'staff-3@example.invalid',
        password: password,
        expectedLabels: const [],
        forbiddenLabels: const ['FAKE-CLINIC-A-PATIENT', 'FAKE-CLINIC-B-PATIENT'],
      );

      // Clinic B receives only its own synthetic patient summary.
      await _verifyStaff(
        baseUrl: base,
        email: 'clinic-b@example.invalid',
        password: password,
        expectedLabels: const ['FAKE-CLINIC-B-PATIENT'],
        forbiddenLabels: const ['FAKE-CLINIC-A-PATIENT'],
      );
    },
    skip: !_enabled,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

Future<void> _verifyStaff({
  required String baseUrl,
  required String email,
  required String password,
  required List<String> expectedLabels,
  required List<String> forbiddenLabels,
}) async {
  final api = DentalApi(baseUrl);
  final login = await api.call('POST', '/api/v1/auth/login', {
    'email': email,
    'password': password,
  });
  api.accessToken = login['accessToken'] as String;
  final me = await api.call('GET', '/api/v1/me');
  final staffId = me['id'] as String;

  final store = MemorySecureStore();
  final vault = SyntheticDeviceKeyVault(store);
  await vault.createIfMissing();
  final deviceIds = DentalSyncDeviceIdStore(store);
  final auth = DentalPowerSyncAuthenticator(
    staffId: staffId,
    deviceName: 'FAKE Flutter E2E device',
    deviceIds: deviceIds,
    apiCall: api.call,
  );

  final folder = await Directory.systemTemp.createTemp('powersync-fake-e2e-');
  final path = '${folder.path}/encrypted-cache.sqlite';
  final schema = ps.Schema([
    ps.Table('fake_patients', [
      ps.Column.text('fake_name'),
      ps.Column.text('fake_phone'),
      ps.Column.text('created_at'),
    ]),
  ]);
  late final ps.PowerSyncDatabase database;
  var databaseOpen = false;

  try {
    database = await vault.withExistingDemoKey((key) async => ps.PowerSyncDatabase(
      schema: schema,
      path: path,
      encryption: ps.EncryptionOptions(key: key),
    ));
    databaseOpen = true;
    await database.initialize();
    await auth.connectReadOnly(database);
    await database.waitForFirstSync().timeout(const Duration(seconds: 60));

    final onlineRows = await database.getAll(
      'SELECT fake_name FROM fake_patients ORDER BY fake_name',
    );
    final onlineLabels = onlineRows.map((row) => row['fake_name'] as String).toList();
    expect(onlineLabels, expectedLabels);
    for (final forbidden in forbiddenLabels) {
      expect(onlineLabels, isNot(contains(forbidden)));
    }

    // Disconnect to simulate offline operation; already-synced data stays local.
    await database.disconnect();
    final offlineRows = await database.getAll(
      'SELECT fake_name FROM fake_patients ORDER BY fake_name',
    );
    expect(offlineRows.map((row) => row['fake_name'] as String).toList(), expectedLabels);

    await database.close();
    databaseOpen = false;

    // The on-disk SQLite file and WAL sidecars must not contain any patient marker in plaintext.
    for (final entity in folder.listSync()) {
      if (entity is File) {
        final bytes = await entity.readAsBytes();
        final plaintext = utf8.decode(bytes, allowMalformed: true);
        for (final marker in [
          ...expectedLabels,
          ...forbiddenLabels,
          'FAKE-5550001',
          'FAKE-5550002',
        ]) {
          expect(plaintext, isNot(contains(marker)));
        }
      }
    }

    // Reopen with the same device-held key and confirm the offline cache persists.
    final reopened = await vault.withExistingDemoKey((key) async => ps.PowerSyncDatabase(
      schema: schema,
      path: path,
      encryption: ps.EncryptionOptions(key: key),
    ));
    try {
      await reopened.initialize();
      final persistedRows = await reopened.getAll(
        'SELECT fake_name FROM fake_patients ORDER BY fake_name',
      );
      expect(persistedRows.map((row) => row['fake_name'] as String).toList(), expectedLabels);
    } finally {
      try {
        await reopened.disconnectAndClear();
      } catch (_) {
        // Best-effort cleanup if initialization failed.
      }
      try {
        await reopened.close();
      } catch (_) {
        // Preserve the original test failure.
      }
    }
    await vault.clearDemoKey();

    await auth.revokeCurrentDevice();
  } finally {
    if (databaseOpen) {
      try {
        await database.disconnectAndClear();
      } catch (_) {
        // Preserve the original test failure; cleanup is best-effort.
      }
      try {
        await database.close();
      } catch (_) {
        // Preserve the original test failure; cleanup is best-effort.
      }
    }
    try {
      await vault.clearDemoKey();
    } catch (_) {
      // Best-effort deletion of the synthetic local encryption key.
    }
    try {
      await auth.revokeCurrentDevice();
    } catch (_) {
      // CI teardown removes only the disposable test database and service.
    }
    await folder.delete(recursive: true);
  }
}
