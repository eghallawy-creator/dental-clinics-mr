import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:dental_clinic_mr/api.dart';
import 'package:dental_clinic_mr/cash_movement_report_page.dart';

class _ReportApi extends DentalApi {
  _ReportApi() : super('https://example.invalid');

  String? lastPath;
  int calls = 0;

  @override
  Future<dynamic> call(String method, String path, [Map<String, dynamic>? input]) async {
    calls++;
    lastPath = path;
    if (method != 'GET') throw StateError('report must be read-only');
    return {
      'currency': 'MRU',
      'grossReceivedMru': 100.5,
      'refundedMru': 20.25,
      'netReceivedMru': 80.25,
      'methods': [
        {'method': 'cash', 'grossReceivedMru': 100.5, 'refundedMru': 20.25}
      ],
    };
  }
}

void main() {
  testWidgets('French finance report loads actual API data and MRU totals', (tester) async {
    final api = _ReportApi();
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('fr'),
      home: Scaffold(body: CashMovementReportPage(api: api)),
    ));
    await tester.pumpAndSettle();
    expect(api.calls, 1);
    expect(api.lastPath, startsWith('/api/v1/reports/cash-movements?'));
    expect(api.lastPath, contains('from='));
    expect(api.lastPath, contains('until='));
    expect(find.text('Mouvements du mois'), findsOneWidget);
    expect(find.text('Net encaissé'), findsOneWidget);
    expect(find.text('80.25 MRU'), findsOneWidget);
    expect(find.text('cash'), findsOneWidget);
  });

  testWidgets('Arabic finance report renders actual totals', (tester) async {
    final api = _ReportApi();
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('ar'),
      home: Scaffold(body: CashMovementReportPage(api: api)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('حركة الأموال لهذا الشهر'), findsOneWidget);
    expect(find.text('الصافي'), findsOneWidget);
    expect(find.text('80.25 MRU'), findsOneWidget);
  });
}
