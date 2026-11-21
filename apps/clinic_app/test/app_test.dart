import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dental_clinic_mr/api.dart';
import 'package:dental_clinic_mr/main.dart';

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
    expect(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$').hasMatch(first), true);
  });

  testWidgets('Arabic login and privacy warning are visible', (tester) async {
    await tester.pumpWidget(const DentalApp());
    expect(find.text('منصة عيادات الأسنان'), findsOneWidget);
    expect(find.text('تسجيل الدخول'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(3));
    expect(find.textContaining('مرضى حقيقية'), findsOneWidget);
  });
}
