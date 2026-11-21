import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dental_clinic_demo/main.dart';

void main() {
  testWidgets('shows local demo warning and five pages', (tester) async {
    await tester.pumpWidget(const ClinicApp());
    await tester.pump();
    expect(find.textContaining('البيانات المحلية غير مشفرة'), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationDestination), findsNWidgets(5));
  });
}
