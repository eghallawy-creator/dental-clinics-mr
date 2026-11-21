import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dental_clinic_mr/encrypted_synthetic_lab.dart';
import 'package:flutter_test/flutter_test.dart';

String randomTestKey() {
  final random = Random.secure();
  return List<int>.generate(32, (_) => random.nextInt(256))
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();
}

void main() {
  test('PowerSync encrypted fake SQLite survives reopen and refuses bad key', () async {
    final folder = await Directory.systemTemp.createTemp('dental-enc-fake-');
    final file = File(folder.path + Platform.pathSeparator + 'cipher.sqlite');
    final validKey = randomTestKey();
    final invalidKey = randomTestKey();
    const marker = 'FAKE-NOT-REAL-CLINICAL-DATA';
    try {
      final original = EncryptedSyntheticLab(path: file.path, key: validKey);
      await original.open();
      await original.addMarker(marker);
      expect(await original.markers(), contains(marker));
      await original.close();

      final bytes = await file.readAsBytes();
      expect(bytes, isNotEmpty);
      expect(utf8.decode(bytes, allowMalformed: true).contains(marker), false);

      final bad = EncryptedSyntheticLab(path: file.path, key: invalidKey);
      await expectLater(bad.open(), throwsA(anything));
      await bad.close();

      final reopened = EncryptedSyntheticLab(path: file.path, key: validKey);
      await reopened.open();
      expect(await reopened.markers(), contains(marker));
      await reopened.close();
    } finally {
      await folder.delete(recursive: true);
    }
  });

  test('reject short encryption secrets and non-fake entries', () async {
    expect(() => EncryptedSyntheticLab(path: '/tmp/fake', key: 'too-short'), throwsArgumentError);
    final folder = await Directory.systemTemp.createTemp('dental-enc-guard-');
    try {
      final db = EncryptedSyntheticLab(
        path: folder.path + Platform.pathSeparator + 'guard.sqlite',
        key: randomTestKey(),
      );
      await db.open();
      await expectLater(db.addMarker('Not Fake'), throwsArgumentError);
      await db.close();
    } finally {
      await folder.delete(recursive: true);
    }
  });
}
