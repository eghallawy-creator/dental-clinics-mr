import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:dental_clinic_mr/powersync_lab.dart';

void main() {
  test('PowerSync actual local-only SDK persists synthetic events while disconnected', () async {
    final tmp = await Directory.systemTemp.createTemp('powersync-dental-fake-');
    try {
      final path = PowerSyncSyntheticLab.testFilePath(tmp);
      final first = PowerSyncSyntheticLab(path);
      await first.open();
      expect(await first.readFakeEvents(), isEmpty);
      await first.addFakeEvent();
      final before = await first.readFakeEvents();
      expect(before.length, 1);
      expect(before.single.startsWith('FAKE-'), isTrue);
      await first.close();
      final second = PowerSyncSyntheticLab(path);
      await second.open();
      expect(await second.readFakeEvents(), before);
      await second.close();
    } finally {
      await tmp.delete(recursive: true);
    }
  });
}
