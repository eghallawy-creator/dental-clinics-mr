import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:dental_clinic_demo/local_store.dart';

void main() {
  test('fake patient persists in offline SQLite across reopening', () async {
    final directory = await Directory.systemTemp.createTemp('dental-test-');
    try {
      final store = LocalDemoStore(testDirectory: directory);
      await store.init();
      await store.addPatient('FAKE PATIENT', '000000');
      expect((await store.getPatients()).length, 1);
      await store.close();

      final reopened = LocalDemoStore(testDirectory: directory);
      await reopened.init();
      final records = await reopened.getPatients();
      expect(records.length, 1);
      expect(records.first.name, 'FAKE PATIENT');
      expect(records.first.phone, '000000');
      await reopened.close();
    } finally {
      await directory.delete(recursive: true);
    }
  });
}
