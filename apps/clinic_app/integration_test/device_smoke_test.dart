import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:dental_clinic_mr/main.dart';
import 'package:dental_clinic_mr/session_store.dart';

class NoopSessionStore implements SecureKeyValueStore {
  @override
  Future<String?> read(String key) async => null;
  @override
  Future<void> write(String key, String value) async {}
  @override
  Future<void> delete(String key) async {}
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('app shell and OS-backed secure storage on supported targets',
      (tester) async {
    await tester.pumpWidget(
      DentalApp(sessionStore: DentalSessionStore(storage: NoopSessionStore())),
    );
    await tester.pumpAndSettle();

    expect(find.text('منصة عيادات الأسنان'), findsOneWidget);
    expect(find.text('تسجيل الدخول'), findsOneWidget);

    const secureStorage = FlutterSecureStorage();
    const key = 'g2.qa.synthetic.device-key';
    const value = 'synthetic-device-key-test';

    try {
      await secureStorage.write(key: key, value: value);
      expect(await secureStorage.read(key: key), value);
    } finally {
      await secureStorage.delete(key: key);
    }

    expect(await secureStorage.read(key: key), isNull);
  });
}
