import 'package:material_ui/material_ui.dart';
import 'api.dart';

/// Functional financial report: always loads real backend aggregates.
/// Only owner/accountant should receive this page; the API enforces roles/RLS.
class CashMovementReportPage extends StatefulWidget {
  const CashMovementReportPage({super.key, required this.api});
  final DentalApi api;

  @override
  State<CashMovementReportPage> createState() => _CashMovementReportPageState();
}

class _CashMovementReportPageState extends State<CashMovementReportPage> {
  Map<String, dynamic>? report;
  bool loading = false;
  String? error;

  @override
  void initState() {
    super.initState();
    reload();
  }

  String money(dynamic input) {
    if (input is num) return '${input.toStringAsFixed(2)} MRU';
    return '— MRU';
  }

  Future<void> reload() async {
    if (loading) return;
    setState(() { loading = true; error = null; });
    final now = DateTime.now().toUtc();
    final from = DateTime.utc(now.year, now.month);
    final until = DateTime.utc(now.year, now.month + 1);
    final query = Uri(queryParameters: {
      'from': from.toIso8601String(),
      'until': until.toIso8601String(),
    }).query;
    try {
      final result = await widget.api.call(
        'GET', '/api/v1/reports/cash-movements?$query');
      if (!mounted) return;
      setState(() => report = Map<String, dynamic>.from(result as Map));
    } catch (_) {
      if (!mounted) return;
      setState(() => error = 'تعذر تحميل التقرير / Rapport indisponible');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fr = Localizations.localeOf(context).languageCode == 'fr';
    String label(String ar, String french) => fr ? french : ar;
    final methods = (report?['methods'] as List<dynamic>?) ?? const <dynamic>[];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(label('حركة الأموال لهذا الشهر', 'Mouvements du mois'),
          style: Theme.of(context).textTheme.titleLarge)),
        IconButton(
          onPressed: loading ? null : reload,
          tooltip: label('تحديث التقرير', 'Actualiser le rapport'),
          icon: const Icon(Icons.refresh)),
      ]),
      if (loading) const LinearProgressIndicator(),
      if (error != null) Text(error!, style: const TextStyle(color: Colors.red)),
      if (report == null && !loading) Text(label(
          'لا توجد بيانات مالية متاحة.', 'Aucune donnée financière disponible.')),
      if (report != null)
        Expanded(child: ListView(children: [
          Card(child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label('التحصيل الإجمالي', 'Encaissements bruts')),
              Text(money(report!['grossReceivedMru'])),
              const SizedBox(height: 12),
              Text(label('المبالغ المستردة', 'Remboursements')),
              Text(money(report!['refundedMru'])),
              const SizedBox(height: 12),
              Text(label('الصافي', 'Net encaissé'),
                style: Theme.of(context).textTheme.titleMedium),
              Text(money(report!['netReceivedMru']),
                style: Theme.of(context).textTheme.headlineSmall),
            ]),
          )),
          for (final method in methods)
            if (method is Map)
              Card(child: ListTile(
                title: Text(method['method']?.toString() ?? '—'),
                subtitle: Text(
                  label('الإجمالي', 'Brut') + ': ' +
                    money(method['grossReceivedMru']) + '\n' +
                  label('المرتجعات', 'Remboursements') + ': ' +
                    money(method['refundedMru']),
                ),
              )),
          Padding(padding: const EdgeInsets.all(8),
            child: Text(label(
              'تقرير تشغيلي تجريبي؛ ليس كشفًا محاسبيًا قانونيًا.',
              'Rapport opérationnel provisoire, non certifié pour la comptabilité.'))),
        ])),
    ]);
  }
}
