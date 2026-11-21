import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dental_clinic_demo/main.dart';

void main() {
  testWidgets('shows local warning and five responsive navigation entries', (tester) async {
    await tester.pumpWidget(const ClinicApp());
    await tester.pump();
    expect(find.textContaining('البيانات المحلية غير مشفرة'), findsOneWidget);

    final barFinder = find.byType(NavigationBar);
    final railFinder = find.byType(NavigationRail);
    expect(barFinder.evaluate().length + railFinder.evaluate().length, 1,
        reason: 'Exactly one responsive navigation component expected');

    if (railFinder.evaluate().isNotEmpty) {
      final rail = tester.widget<NavigationRail>(railFinder);
      expect(rail.destinations.length, 5);
    } else {
      final bar = tester.widget<NavigationBar>(barFinder);
      expect(bar.destinations.length, 5);
    }
  });
}
