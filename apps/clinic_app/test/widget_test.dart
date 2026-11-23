import 'package:flutter_test/flutter_test.dart';
import 'package:dental_clinic_mr/main.dart';
import 'package:dental_clinic_mr/session_store.dart';

class MemorySecureStore implements SecureKeyValueStore {
  final Map<String, String> values = {};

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
  testWidgets('Arabic login screen shows privacy warning and offline demo entry',
      (tester) async {
    await tester.pumpWidget(
      DentalApp(
        sessionStore: DentalSessionStore(storage: MemorySecureStore()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('منصة عيادات الأسنان'), findsOneWidget);
    expect(find.text('تسجيل الدخول'), findsOneWidget);
    expect(
      find.text('⚠️ يمنع إدخال بيانات مرضى حقيقية في هذه النسخة.'),
      findsOneWidget,
    );
    expect(
      find.text('تجربة التخزين دون إنترنت — بيانات FAKE'),
      findsOneWidget,
    );
  });
}
