import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dental_clinic_demo/main.dart';

void main() {
  testWidgets('shows local warning and five responsive navigation entries', (tester) async {
    await tester.pumpWidget(const ClinicApp());
    await tester.pump();
    expect(find.textContaining('البيانات المحلية غير مشفرة'), findsOneWidget);
    final navBars = find.byType(NavigationBar).evaluate().length;
    final navRails = find.byType(NavigationRail).evaluate().length;
    expect(navBars + navRails, 1, reason: 'One responsive navigation component expected');
    final destinations = find.byType(NavigationDestination).evaluate().length
        + find.byType(NavigationRailDestination).evaluate().length;
    expect(destinations, 5, reason: 'All five clinic sections must be accessible');
  });
}
