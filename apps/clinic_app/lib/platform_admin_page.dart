import 'package:material_ui/material_ui.dart';
import 'api.dart';

/// Separate platform-admin view. The API exposes clinic metadata and aggregate
/// counts only; this screen has no patient or clinical-data endpoints.
class PlatformAdminPage extends StatefulWidget {
  const PlatformAdminPage({super.key, required this.api});
  final DentalApi api;

  @override
  State<PlatformAdminPage> createState() => _PlatformAdminPageState();
}

class _PlatformAdminPageState extends State<PlatformAdminPage> {
  Map<String, dynamic> overview = {};
  List<Map<String, dynamic>> clinics = [];
  List<Map<String, dynamic>> auditEvents = [];
  bool busy = true;
  String? error;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    if (mounted) setState(() { busy = true; error = null; });
    try {
      final summary = Map<String, dynamic>.from(
        await widget.api.call('GET', '/api/v1/platform/overview') as Map,
      );
      final clinicResponse = Map<String, dynamic>.from(
        await widget.api.call('GET', '/api/v1/platform/clinics?status=all&limit=100') as Map,
      );
      final auditResponse = Map<String, dynamic>.from(
        await widget.api.call('GET', '/api/v1/platform/audit?limit=30') as Map,
      );
      final clinicRows = (clinicResponse['items'] as List<dynamic>? ?? [])
          .map((item) => Map<String, dynamic>.from(item as Map)).toList();
      final auditRows = (auditResponse['items'] as List<dynamic>? ?? [])
          .map((item) => Map<String, dynamic>.from(item as Map)).toList();
      if (mounted) setState(() {
        overview = summary;
        clinics = clinicRows;
        auditEvents = auditRows;
      });
    } catch (_) {
      if (mounted) setState(() {
        error = 'تعذر تحميل لوحة المنصة. تحقق من صلاحية مدير المنصة والاتصال بالخادم.';
      });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void message(String value) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(value)),
    );
  }

  Future<void> changeClinic(Map<String, dynamic> clinic, bool suspend) async {
    final reasonController = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(suspend ? 'تعليق العيادة' : 'إعادة تفعيل العيادة'),
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(clinic['name']?.toString() ?? ''),
            const SizedBox(height: 12),
            TextField(
              controller: reasonController,
              minLines: 2,
              maxLines: 4,
              maxLength: 300,
              decoration: const InputDecoration(
                labelText: 'سبب الإجراء (5 أحرف على الأقل)',
                border: OutlineInputBorder(),
              ),
            ),
          ]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, reasonController.text.trim()),
            child: Text(suspend ? 'تأكيد التعليق' : 'تأكيد التفعيل'),
          ),
        ],
      ),
    );
    reasonController.dispose();
    if (reason == null) return;
    if (reason.length < 5) {
      message('يجب كتابة سبب واضح لا يقل عن خمسة أحرف.');
      return;
    }
    try {
      final id = clinic['id'].toString();
      await widget.api.call(
        'POST',
        '/api/v1/platform/clinics/$id/\${suspend ? 'suspend' : 'reactivate'}',
        {'reason': reason},
      );
      message(suspend ? 'تم تعليق العيادة.' : 'تمت إعادة تفعيل العيادة.');
      await refresh();
    } catch (_) {
      message('لم يتم تنفيذ الإجراء. قد تكون حالة العيادة تغيرت؛ حدّث القائمة.');
    }
  }

  String dateLabel(dynamic value) {
    final parsed = DateTime.tryParse(value?.toString() ?? '');
    if (parsed == null) return '—';
    return parsed.toLocal().toString().split('.').first;
  }

  Widget metric(String label, dynamic value, IconData icon) => SizedBox(
    width: 155,
    child: Card(child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 24),
        const SizedBox(height: 8),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        Text(value?.toString() ?? '0',
          style: Theme.of(context).textTheme.headlineSmall),
      ]),
    )),
  );

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: refresh,
    child: ListView(padding: const EdgeInsets.all(16), children: [
      Row(children: [
        Expanded(child: Text('ملخص المنصة',
          style: Theme.of(context).textTheme.headlineSmall)),
        IconButton(
          onPressed: busy ? null : refresh,
          tooltip: 'تحديث',
          icon: const Icon(Icons.refresh),
        ),
      ]),
      const Text('تُعرض بيانات تشغيلية عن العيادات والحسابات فقط. لا توجد إمكانية لفتح ملفات المرضى أو الجلسات الطبية.'),
      if (error != null) Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(error!, style: const TextStyle(color: Colors.red)),
      ),
      if (busy && overview.isEmpty)
        const Padding(
          padding: EdgeInsets.all(28),
          child: Center(child: CircularProgressIndicator()),
        )
      else
        Wrap(spacing: 8, runSpacing: 4, children: [
          metric('إجمالي العيادات', overview['totalClinics'], Icons.business_outlined),
          metric('نشطة', overview['activeClinics'], Icons.check_circle_outline),
          metric('معلّقة', overview['suspendedClinics'], Icons.pause_circle_outline),
          metric('الحسابات النشطة', overview['activeStaff'], Icons.people_outline),
        ]),
      const SizedBox(height: 18),
      Text('العيادات', style: Theme.of(context).textTheme.titleLarge),
      if (clinics.isEmpty && !busy)
        const Card(child: Padding(
          padding: EdgeInsets.all(16),
          child: Text('لا توجد عيادات في الدليل بعد.'),
        )),
      for (final clinic in clinics)
        Card(child: ListTile(
          isThreeLine: true,
          leading: Icon(clinic['status'] == 'active'
              ? Icons.business_outlined : Icons.pause_circle_outline),
          title: Text(clinic['name']?.toString() ?? 'عيادة'),
          subtitle: Text(
            'الحالة: \${clinic['status'] == 'active' ? 'نشطة' : 'معلّقة'}'
            ' · الحسابات: \${clinic['activeStaffCount']}/\${clinic['maxUsers']}'
            '\nتاريخ التسجيل: \ ${dateLabel(clinic['createdAt'])}'
            '\${clinic['suspensionReason'] == null ? '' : '\nالسبب: \ ${clinic['suspensionReason']}'}',
          ),
          trailing: clinic['status'] == 'active'
              ? IconButton(
                  tooltip: 'تعليق العيادة',
                  icon: const Icon(Icons.pause_circle_outline),
                  onPressed: busy ? null : () => changeClinic(clinic, true),
                )
              : IconButton(
                  tooltip: 'إعادة التفعيل',
                  icon: const Icon(Icons.play_circle_outline),
                  onPressed: busy ? null : () => changeClinic(clinic, false),
                ),
        )),
      const SizedBox(height: 18),
      Text('سجل إجراءات المنصة', style: Theme.of(context).textTheme.titleLarge),
      if (auditEvents.isEmpty)
        const Card(child: Padding(
          padding: EdgeInsets.all(16),
          child: Text('لا توجد إجراءات مسجلة بعد.'),
        )),
      for (final event in auditEvents)
        Card(child: ListTile(
          leading: const Icon(Icons.history),
          title: Text(event['action']?.toString() ?? ''),
          subtitle: Text(
            '\${event['reason'] ?? ''}\n\${dateLabel(event['timestamp'])}',
          ),
        )),
    ]),
  );
}
