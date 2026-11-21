import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:dental_clinic_mr/offline_demo_db.dart';

void main() {
  test('Drift fake records persist after closing and reopening SQLite', () async {
    final dir = await Directory.systemTemp.createTemp('dental-drift-');
    try {
      final file = File(dir.path + '/synthetic.sqlite');
      final first = SyntheticDemoDb.testFile(file);
      await first.createFakeEntry();
      await first.close();
      final reopened = SyntheticDemoDb.testFile(file);
      expect((await reopened.fakeEntries()).length, 1);
      await reopened.close();
    } finally {
      await dir.delete(recursive: true);
    }
  });
  test('Drift SQL demo stores generated, synthetic-only entries offline', () async {
    final db = SyntheticDemoDb.memory();
    try {
      expect(await db.fakeEntries(), isEmpty);
      await db.createFakeEntry();
      final values = await db.fakeEntries();
      expect(values.length, 1);
      expect(values.single.startsWith('FAKE-'), true);
    } finally {
      await db.close();
    }
  });
}
