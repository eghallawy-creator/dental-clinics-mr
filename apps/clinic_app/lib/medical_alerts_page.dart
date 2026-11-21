import 'package:material_ui/material_ui.dart';
import 'api.dart';

/// Clinical-only per-clinic alerts, authenticated directly through DentalApi.
/// Does not persist sensitive patient information in the unencrypted demo database.
class MedicalAlertsPage extends StatefulWidget {
  const MedicalAlertsPage({
    super.key,
    required this.api,
    required this.patientId,
    required this.patientName,
    required this.canWrite,
  });
  final DentalApi api;
  final String patientId;
  final String patientName;
  final bool canWrite;

  @override
  State<MedicalAlertsPage> createState() => _MedicalAlertsPageState();
}

class _MedicalAlertsPageState extends State<MedicalAlertsPage> {
  final alerts = <Map<String, dynamic>>[];
  static const categories = {
    'allergy': 'حساسية',
    'condition': 'مرض أو حالة طبية',
    'medication': 'دواء يستخدمه المريض',
    'dental_risk': 'خطر متعلق بعلاج الأسنان',
  };
  static const severities = {
    'unknown': 'غير محددة',
    'mild': 'بسيطة',
    'moderate': 'متوسطة',
    'severe': 'شديدة',
  };
  String? error;
  bool busy = true;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    setState(() { busy = true; error = null; });
    try {
      final data = await widget.api.list(
        '/api/v1/patients/' + widget.patientId + '/medical-alerts',
      );
      if (!mounted) return;
      setState(() => alerts..clear()..addAll(data));
    } catch (_) {
      if (mounted) setState(() => error = 'تعذر تحميل التنبيهات الطبية.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> addAlert() async {
    if (!widget.canWrite) return;
    String category = 'allergy';
    String severity = 'unknown';
    final name = TextEditingController();
    final details = TextEditingController();
    final answer = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(builder: (context, redraw) =>
        AlertDialog(
          title: const Text('تنبيه طبي تجريبي جديد'),
          content: SizedBox(width: 440, child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<String>(
                initialValue: category,
                items: [for (final item in categories.entries)
                  DropdownMenuItem(value: item.key, child: Text(item.value))],
                onChanged: (v) { if (v != null) redraw(() => category = v); },
                decoration: const InputDecoration(labelText: 'نوع التنبيه'),
              ),
              const SizedBox(height: 8),
              TextField(controller: name, maxLength: 200,
                decoration: const InputDecoration(labelText: 'اسم الحساسية أو الحالة')),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: severity,
                items: [for (final item in severities.entries)
                  DropdownMenuItem(value: item.key, child: Text(item.value))],
                onChanged: (v) { if (v != null) redraw(() => severity = v); },
                decoration: const InputDecoration(labelText: 'الدرجة')),
              ),
              const SizedBox(height: 8),
              TextField(controller: details, maxLength: 1200, maxLines: 3,
                decoration: const InputDecoration(labelText: 'معلومات إضافية')),
            ]),
          )),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext),
              child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, {
              'category': category, 'severity': severity,
              'name': name.text, 'details': details.text,
            }), child: const Text('حفظ')),
          ],
        ),
      ),
    );
    name.dispose(); details.dispose();
    if (answer == null) return;
    if ((answer['name'] ?? '').trim().isEmpty) {
      if (mounted) setState(() => error = 'يجب تحديد اسم الحساسية أو الحالة الطبية.');
      return;
    }
    try {
      await widget.api.call('POST',
        '/api/v1/patients/' + widget.patientId + '/medical-alerts', {
        'operationId': newOperationId(),
        'category': answer['category'],
        'name': answer['name'],
        'details': answer['details'],
        'severity': answer['severity'],
      });
      await refresh();
    } catch (_) {
      if (mounted) setState(() => error = 'تعذر تسجيل التنبيه الطبي. لم يُحفظ على الجهاز.');
    }
  }

  Future<void> resolveAlert(Map<String, dynamic> alert, String next) async {
    if (!widget.canWrite) return;
    try {
      await widget.api.call('PUT',
        '/api/v1/medical-alerts/' + alert['id'].toString() + '/status', {
        'status': next,
        'version': alert['version'],
      });
      await refresh();
    } catch (_) {
      if (mounted) setState(() => error = 'تعذر تغيير حالة التنبيه. أعد تحميل الملف لتجنب تعارض النسخ.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = alerts.where((a) => a['status'] == 'active').length;
    return Directionality(textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: Text('التنبيهات الطبية — ' + widget.patientName),
          actions: [IconButton(onPressed: refresh, tooltip: 'تحديث',
            icon: const Icon(Icons.refresh))]),
        body: ListView(padding: const EdgeInsets.all(18), children: [
          const Card(child: Padding(padding: EdgeInsets.all(14),
            child: Text('⚠️ نسخة تجريبية ببيانات وهمية فقط؛ '
              'لا تستخدمها لاتخاذ قرارات علاجية حقيقية. البيانات لا تحفظ محليًا.'))),
          const SizedBox(height: 8),
          Text('تنبيهات نشطة: ' + active.toString(),
            style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          if (widget.canWrite) FilledButton.icon(
            onPressed: busy ? null : addAlert, icon: const Icon(Icons.add),
            label: const Text('إضافة تنبيه طبي')),
          if (error != null) Padding(padding: const EdgeInsets.all(8),
            child: Text(error!, style: const TextStyle(color: Colors.red))),
          if (busy) const Center(child: CircularProgressIndicator()),
          if (!busy && alerts.isEmpty)
            const ListTile(title: Text('لا توجد تنبيهات مسجلة')),
          for (final alert in alerts)
            Card(child: ListTile(
              leading: Icon(alert['status'] == 'active'
                ? Icons.warning_amber_rounded : Icons.check_circle_outline,
                color: alert['status'] == 'active'
                  ? const Color(0xFFB75C00) : const Color(0xFF52766E)),
              title: Text((categories[alert['category']] ?? 'تنبيه') +
                ': ' + (alert['name']?.toString() ?? '')),
              subtitle: Text(
                (severities[alert['severity']] ?? 'غير محددة') + ' · ' +
                (alert['status'] == 'active' ? 'نشط' : 'تم إغلاقه') +
                '\n' + (alert['details']?.toString() ?? ''),
              ),
              isThreeLine: true,
              trailing: !widget.canWrite ? null : PopupMenuButton<String>(
                tooltip: 'تعديل حالة التنبيه',
                onSelected: (status) => resolveAlert(alert, status),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'active', child: Text('نشط')),
                  PopupMenuItem(value: 'resolved', child: Text('تم إغلاقه')),
                ],
              ),
            )),
        ]),
      ),
    );
  }
}
