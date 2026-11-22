import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dental_clinic_mr/api.dart';
import 'package:dental_clinic_mr/main.dart';
import 'package:dental_clinic_mr/session_store.dart';

class MemorySecureKeyValueStore implements SecureKeyValueStore {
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
  test('FDI numbering validation for permanent and primary teeth', () {
    expect(validFdiTooth(36), true);
    expect(validFdiTooth(85), true);
    expect(validFdiTooth(49), false);
    expect(validFdiTooth(96), false);
  });

  test('Idempotency operation IDs are unique UUIDs', () {
    final first = newOperationId();
    final second = newOperationId();
    expect(first, isNot(second));
    expect(
      RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      ).hasMatch(first),
      true,
    );
  });

  testWidgets(
    'French login changes reading direction and keeps privacy warning',
    (tester) async {
      await tester.pumpWidget(
        DentalApp(
          sessionStore: DentalSessionStore(
            storage: MemorySecureKeyValueStore(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('language-selector')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Français').last);
      await tester.pumpAndSettle();
      expect(find.text('Se connecter'), findsOneWidget);
      expect(find.textContaining('Aucune donnée réelle'), findsOneWidget);
      expect(
        Directionality.of(tester.element(find.text('Se connecter'))),
        TextDirection.ltr,
      );
    },
  );

  testWidgets('Arabic login and privacy warning are visible', (tester) async {
    await tester.pumpWidget(
      DentalApp(
        sessionStore: DentalSessionStore(storage: MemorySecureKeyValueStore()),
      ),
    );
    await tester.pump();
    expect(find.text('منصة عيادات الأسنان'), findsOneWidget);
    expect(find.text('تسجيل الدخول'), findsOneWidget);
    expect(find.text('الدخول كمدير المنصة'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(3));
    expect(find.textContaining('مرضى حقيقية'), findsOneWidget);
  });
}
