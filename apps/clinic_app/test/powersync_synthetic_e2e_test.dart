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
    'encrypted download-only PowerSync sync isolates two synthetic clinics',
    () async {
      final base = Platform.environment['DENTAL_TEST_BASE'] ?? 'http://127.0.0.1:5000';
      final password = Platform.environment['DENTAL_BOOTSTRAP_PASSWORD'];
      if (password == null || password.isEmpty) {
        throw StateError('DENTAL_BOOTSTRAP_PASSWORD is required for this E2E test');
      }

      await _verifyClinic(
        baseUrl: base,
        email: 'clinic-a@example.invalid',
        password: password,
        expectedLabel: 'FAKE-CLINIC-A-ONLY',
        forbiddenLabels: const [
          'FAKE-CLINIC-B-ONLY',
          'FAKE-CLINIC-A-OTHER-STAFF-DECOY',
          'FAKE-CROSS-CLINIC-STAFF-DECOY',
          'FAKE-CROSS-CLINIC-DECOY',
        ],
      );
      await _verifyClinic(
        baseUrl: base,
        email: 'clinic-b@example.invalid',
        password: password,
        expectedLabel: 'FAKE-CLINIC-B-ONLY',
        forbiddenLabels: const [
          'FAKE-CLINIC-A-ONLY',
          'FAKE-CLINIC-A-OTHER-STAFF-DECOY',
          'FAKE-CROSS-CLINIC-STAFF-DECOY',
          'FAKE-CROSS-CLINIC-DECOY',
        ],
      );
    },
    skip: !_enabled,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}

Future<void> _verifyClinic({
  required String baseUrl,
  required String email,
  required String password,
  required String expectedLabel,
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
    ps.Table('fake_events', [
      ps.Column.text('fake_label'),
      ps.Column.text('created_at'),
    ]),
  ]);
  var databaseOpen = false;

  final database = await vault.withExistingDemoKey((key) async => ps.PowerSyncDatabase(
    schema: schema,
    path: path,
    encryption: ps.EncryptionOptions(key: key),
  ));

  try {
    await database.initialize();
    databaseOpen = true;
    await auth.connectReadOnly(database);
    await database.waitForFirstSync().timeout(const Duration(seconds: 90));

    final onlineRows = await database.getAll(
      'SELECT fake_label FROM fake_events ORDER BY fake_label',
    );
    final onlineLabels = onlineRows.map((row) => row['fake_label'] as String).toList();
    expect(onlineLabels, [expectedLabel]);
    for (final forbidden in forbiddenLabels) {
      expect(onlineLabels, isNot(contains(forbidden)));
    }

    // Disconnect to simulate offline operation; already-synced data stays local.
    await database.disconnect();
    final offlineRows = await database.getAll(
      'SELECT fake_label FROM fake_events ORDER BY fake_label',
    );
    expect(offlineRows.map((row) => row['fake_label'] as String).toList(), [expectedLabel]);

    await database.close();
    databaseOpen = false;

    // The on-disk SQLite file and any WAL sidecars must not contain the marker in plaintext.
    for (final entity in folder.listSync()) {
      if (entity is File) {
        final bytes = await entity.readAsBytes();
        final plaintext = utf8.decode(bytes, allowMalformed: true);
        expect(plaintext, isNot(contains(expectedLabel)));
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
        'SELECT fake_label FROM fake_events ORDER BY fake_label',
      );
      expect(persistedRows.map((row) => row['fake_label'] as String).toList(), [expectedLabel]);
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
