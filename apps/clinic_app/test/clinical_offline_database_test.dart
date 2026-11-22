import 'dart:convert';
import 'dart:io';

import 'package:dental_clinic_mr/clinical_device_key_vault.dart';
import 'package:dental_clinic_mr/clinical_offline_database.dart';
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
  test('encrypted clinical schema persists and queues a synthetic patient mutation', () async {
    final folder = await Directory.systemTemp.createTemp('dental-clinical-encrypted-');
    final store = MemoryClinicalSecretStore();
    final vault = ClinicalDeviceKeyVault(store);
    final path = ClinicalOfflineDatabase.testFilePath(folder);
    const fakeName = 'FAKE-CLINICAL-ROW-NOT-A-REAL-PATIENT';
    const patientId = '0f50a8c0-01f2-4d67-99e8-3a9e3a9c2f71';

    try {
      final clinical = ClinicalOfflineDatabase(path: path, keyVault: vault, authorizeOpen: () async {});
      await clinical.open();
      expect(clinical.isOpen, isTrue);
      expect(clinical.deviceKeys.deviceId, isNotEmpty);

      await clinical.database.execute(
        'INSERT INTO patients (id, operation_id, name, phone, version, updated_at) '
        'VALUES (?, ?, ?, ?, ?, ?)',
        [
          patientId,
          '4c10b9d1-bbf5-4e08-92a2-75c4b8cb6d9a',
          fakeName,
          '000000000',
          1,
          DateTime.now().toUtc().toIso8601String(),
        ],
      );

      final uploadCount = await clinical.pendingUploadCount();
      expect(uploadCount, 1);
      final next = await clinical.database.getNextCrudTransaction();
      expect(next, isNotNull);
      expect(next!.crud.single.table, 'patients');
      expect(next.crud.single.op.toJson(), 'PUT');
      expect(next.crud.single.id, patientId);

      // Conflict records are local-only and must not recursively enter the upload queue.
      await clinical.database.execute(
        'INSERT INTO sync_conflicts '
        '(id, table_name, record_id, reason, local_payload_json, server_payload_json, created_at) '
        'VALUES (?, ?, ?, ?, ?, ?, ?)',
        [
          '1f50a8c0-01f2-4d67-99e8-3a9e3a9c2f71',
          'patients',
          patientId,
          'test_conflict',
          jsonEncode({'name': fakeName}),
          jsonEncode({'name': 'FAKE-SERVER-VERSION'}),
          DateTime.now().toUtc().toIso8601String(),
        ],
      );
      expect(await clinical.pendingUploadCount(), 1);
      await expectLater(clinical.disconnectAndClear(), throwsStateError);
      expect(await clinical.pendingUploadCount(), 1);

      await clinical.close();

      final fileBytes = await File(path).readAsBytes();
      expect(fileBytes, isNotEmpty);
      expect(utf8.decode(fileBytes, allowMalformed: true).contains(fakeName), isFalse);

      final reopened = ClinicalOfflineDatabase(path: path, keyVault: vault, authorizeOpen: () async {});
      await reopened.open();
      final rows = await reopened.database.getAll(
        'SELECT name FROM patients WHERE id = ?',
        [patientId],
      );
      expect(rows.single['name'], fakeName);
      final conflicts = await reopened.database.getAll(
        'SELECT reason FROM sync_conflicts WHERE record_id = ?',
        [patientId],
      );
      expect(conflicts.single['reason'], 'test_conflict');
      await reopened.close();
    } finally {
      await folder.delete(recursive: true);
    }
  });

  test('encrypted DB backup can be restored with the separate recovery bundle', () async {
    final originalFolder = await Directory.systemTemp.createTemp('dental-clinical-backup-source-');
    final restoredFolder = await Directory.systemTemp.createTemp('dental-clinical-backup-target-');
    const patientId = '0f50a8c0-01f2-4d67-99e8-3a9e3a9c2f71';
    try {
      final originalPath = ClinicalOfflineDatabase.testFilePath(originalFolder);
      final originalVault = ClinicalDeviceKeyVault(MemoryClinicalSecretStore());
      final original = ClinicalOfflineDatabase(path: originalPath, keyVault: originalVault, authorizeOpen: () async {});
      await original.open();
      await original.database.execute(
        'INSERT INTO patients (id, operation_id, name, phone, version, updated_at) '
        'VALUES (?, ?, ?, ?, ?, ?)',
        [
          patientId,
          '4c10b9d1-bbf5-4e08-92a2-75c4b8cb6d9a',
          'FAKE-BACKUP-RESTORE-PATIENT',
          '00000000',
          1,
          DateTime.now().toUtc().toIso8601String(),
        ],
      );
      final recovery = await originalVault.createRecoveryMaterial();
      await original.close();

      final restoredPath = ClinicalOfflineDatabase.testFilePath(restoredFolder);
      final restoredVault = ClinicalDeviceKeyVault(MemoryClinicalSecretStore());
      await restoredVault.restoreFromRecoveryMaterial(
        encryptedBundle: recovery.encryptedBundle,
        recoveryCode: recovery.recoveryCode,
        databaseFileExists: false,
      );
      await File(originalPath).copy(restoredPath);

      final restored = ClinicalOfflineDatabase(path: restoredPath, keyVault: restoredVault, authorizeOpen: () async {});
      await restored.open();
      final rows = await restored.database.getAll(
        'SELECT name FROM patients WHERE id = ?',
        [patientId],
      );
      expect(rows.single['name'], 'FAKE-BACKUP-RESTORE-PATIENT');
      await restored.close();
    } finally {
      await originalFolder.delete(recursive: true);
      await restoredFolder.delete(recursive: true);
    }
  });

  test('clinical schema exposes projected tables and encrypted local-only metadata', () {
    final names = ClinicalOfflineDatabase.schema.tables.map((table) => table.name).toSet();
    expect(names, containsAll([
      'patients',
      'visits',
      'appointments',
      'dental_chairs',
      'staff',
      'invoices',
      'payments',
      'medical_alerts',
      'tooth_findings',
      'treatment_plan_items',
      'lab_cases',
      'sync_conflicts',
      'sync_metadata',
      'sync_operation_metadata',
    ]));
    for (final name in ['sync_conflicts', 'sync_metadata', 'sync_operation_metadata']) {
      final localTable = ClinicalOfflineDatabase.schema.tables
          .singleWhere((table) => table.name == name);
      expect(localTable.localOnly, isTrue, reason: '$name must never enter the CRUD upload queue');
    }
    final patientTable = ClinicalOfflineDatabase.schema.tables
        .singleWhere((table) => table.name == 'patients');
    expect(patientTable.localOnly, isFalse);
  });

  test('clinical rows are not opened before offline lease authorization', () async {
    final folder = await Directory.systemTemp.createTemp('dental-clinical-lease-gate-');
    final path = ClinicalOfflineDatabase.testFilePath(folder);
    try {
      final clinical = ClinicalOfflineDatabase(
        path: path,
        keyVault: ClinicalDeviceKeyVault(MemoryClinicalSecretStore()),
        authorizeOpen: () async {
          throw StateError('synthetic test: offline lease expired');
        },
      );
      await expectLater(clinical.open(), throwsStateError);
      expect(clinical.isOpen, isFalse);
      expect(await File(path).exists(), isFalse);
    } finally {
      await folder.delete(recursive: true);
    }
  });

  test('existing encrypted database is not recreated when its device key is missing', () async {
    final folder = await Directory.systemTemp.createTemp('dental-clinical-missing-key-');
    final path = ClinicalOfflineDatabase.testFilePath(folder);
    try {
      await File(path).writeAsBytes([1, 2, 3]);
      final clinical = ClinicalOfflineDatabase(
        path: path,
        keyVault: ClinicalDeviceKeyVault(MemoryClinicalSecretStore()),
        authorizeOpen: () async {},
      );
      await expectLater(clinical.open(), throwsStateError);
      expect(clinical.isOpen, isFalse);
    } finally {
      await folder.delete(recursive: true);
    }
  });
}
