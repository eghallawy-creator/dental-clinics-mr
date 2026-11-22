import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dental_clinic_mr/clinical_device_key_vault.dart';
import 'package:dental_clinic_mr/clinical_encrypted_backup.dart';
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

Future<void> addSyntheticRows(ClinicalOfflineDatabase database) async {
  for (var i = 0; i < 25; i++) {
    await database.database.execute(
      'INSERT INTO patients (id, operation_id, name, phone, version, updated_at) '
      'VALUES (?, ?, ?, ?, ?, ?)',
      [
        'fake-backup-patient-$i',
        'fake-backup-operation-$i',
        'FAKE-BACKUP-ROW-$i-${List.filled(500, 'X').join()}',
        '00000000',
        1,
        DateTime.now().toUtc().toIso8601String(),
      ],
    );
  }
}

void main() {
  test('chunked AES-GCM backup restores the encrypted clinical database on a new device', () async {
    final sourceFolder = await Directory.systemTemp.createTemp('dental-backup-source-');
    final targetFolder = await Directory.systemTemp.createTemp('dental-backup-target-');
    const clinicId = 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f4';
    const marker = 'FAKE-BACKUP-ROW-0-';
    try {
      final sourcePath = ClinicalOfflineDatabase.testFilePath(sourceFolder);
      final sourceVault = ClinicalDeviceKeyVault(MemoryClinicalSecretStore());
      final source = ClinicalOfflineDatabase(
        path: sourcePath,
        keyVault: sourceVault,
        authorizeOpen: () async {},
      );
      await source.open();
      final sourceKeys = source.deviceKeys;
      await addSyntheticRows(source);
      final recovery = await sourceVault.createRecoveryMaterial();
      await source.close();

      final backupPath = '${sourceFolder.path}${Platform.pathSeparator}clinical.backup';
      await ClinicalEncryptedBackup.create(
        database: source,
        backupPath: backupPath,
        databaseKey: sourceKeys.databaseKey,
        clinicId: clinicId,
        chunkSize: 4096,
      );
      final backupBytes = await File(backupPath).readAsBytes();
      expect(backupBytes, isNotEmpty);
      expect(utf8.decode(backupBytes, allowMalformed: true).contains(marker), isFalse);

      final targetVault = ClinicalDeviceKeyVault(MemoryClinicalSecretStore());
      await targetVault.restoreFromRecoveryMaterial(
        encryptedBundle: recovery.encryptedBundle,
        recoveryCode: recovery.recoveryCode,
        databaseFileExists: false,
      );
      final targetKeys = await targetVault.loadOrCreate(databaseFileExists: false);
      final targetPath = ClinicalOfflineDatabase.testFilePath(targetFolder);
      await ClinicalEncryptedBackup.restore(
        backupPath: backupPath,
        databasePath: targetPath,
        databaseKey: targetKeys.databaseKey,
        clinicId: clinicId,
      );

      final restored = ClinicalOfflineDatabase(
        path: targetPath,
        keyVault: targetVault,
        authorizeOpen: () async {},
      );
      await restored.open();
      final count = await restored.database.getAll(
        'SELECT COUNT(*) AS count FROM patients',
      );
      expect(count.single['count'], 25);
      final row = await restored.database.getAll(
        'SELECT name FROM patients WHERE id = ?',
        ['fake-backup-patient-0'],
      );
      expect(row.single['name'], contains(marker));
      await restored.close();
    } finally {
      await sourceFolder.delete(recursive: true);
      await targetFolder.delete(recursive: true);
    }
  });

  test('backup rejects another clinic and authenticated ciphertext tampering', () async {
    final sourceFolder = await Directory.systemTemp.createTemp('dental-backup-tamper-source-');
    final targetFolder = await Directory.systemTemp.createTemp('dental-backup-tamper-target-');
    const clinicId = 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f4';
    try {
      final sourcePath = ClinicalOfflineDatabase.testFilePath(sourceFolder);
      final vault = ClinicalDeviceKeyVault(MemoryClinicalSecretStore());
      final database = ClinicalOfflineDatabase(
        path: sourcePath,
        keyVault: vault,
        authorizeOpen: () async {},
      );
      await database.open();
      final key = database.deviceKeys.databaseKey;
      await addSyntheticRows(database);
      await database.close();

      final backupPath = '${sourceFolder.path}${Platform.pathSeparator}clinical.backup';
      await ClinicalEncryptedBackup.create(
        database: database,
        backupPath: backupPath,
        databaseKey: key,
        clinicId: clinicId,
        chunkSize: 4096,
      );

      final wrongClinicTarget = '${targetFolder.path}${Platform.pathSeparator}wrong-clinic.sqlite';
      await expectLater(
        ClinicalEncryptedBackup.restore(
          backupPath: backupPath,
          databasePath: wrongClinicTarget,
          databaseKey: key,
          clinicId: 'different-clinic',
        ),
        throwsFormatException,
      );
      expect(await File(wrongClinicTarget).exists(), isFalse);

      // An attacker must not truncate at a valid chunk boundary and alter
      // totalLength to make the remaining authenticated prefix look complete.
      final prefix = (await File(backupPath).readAsBytes()).sublist(0, 53 + 4 + 12 + 16 + 4096);
      final reducedLength = ByteData(8)..setUint64(0, 4096, Endian.big);
      prefix.setRange(13, 21, reducedLength.buffer.asUint8List());
      final prefixPath = '${targetFolder.path}${Platform.pathSeparator}prefix.backup';
      await File(prefixPath).writeAsBytes(prefix);
      final prefixTarget = '${targetFolder.path}${Platform.pathSeparator}prefix.sqlite';
      await expectLater(ClinicalEncryptedBackup.restore(
        backupPath: prefixPath, databasePath: prefixTarget, databaseKey: key, clinicId: clinicId,
      ), throwsA(anything));
      expect(await File(prefixTarget).exists(), isFalse);

      final tamperedPath = '${targetFolder.path}${Platform.pathSeparator}tampered.backup';
      final bytes = await File(backupPath).readAsBytes();
      bytes[bytes.length - 1] ^= 0x01;
      await File(tamperedPath).writeAsBytes(bytes);
      final tamperedTarget = '${targetFolder.path}${Platform.pathSeparator}tampered.sqlite';
      await expectLater(
        ClinicalEncryptedBackup.restore(
          backupPath: tamperedPath,
          databasePath: tamperedTarget,
          databaseKey: key,
          clinicId: clinicId,
        ),
        throwsA(anything),
      );
      expect(await File(tamperedTarget).exists(), isFalse);
    } finally {
      await sourceFolder.delete(recursive: true);
      await targetFolder.delete(recursive: true);
    }
  });
}
