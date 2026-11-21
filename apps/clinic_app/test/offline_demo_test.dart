import 'package:flutter_test/flutter_test.dart';
import 'package:dental_clinic_mr/offline_demo_db.dart';

void main() {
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
