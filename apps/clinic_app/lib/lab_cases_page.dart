import 'package:material_ui/material_ui.dart';
import 'api.dart';

/// Original Flutter lab workflow adapted to our clinic-isolated .NET API.
/// Only synthetic records are permitted until clinical release approval.
class LabCasesPage extends StatefulWidget {
  const LabCasesPage({
    super.key,
    required this.api,
    required this.patients,
    required this.role,
  });

  final DentalApi api;
  final List<Map<String, dynamic>> patients;
  final String role;

  @override
  State<LabCasesPage> createState() => _LabCasesPageState();
}

class _LabCasesPageState extends State<LabCasesPage> {
  List<Map<String, dynamic>> cases = [];
  bool loading = true;
  String? error;

  bool get canWrite => widget.role == 'owner' || widget.role == 'dentist';

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    if (mounted) setState(() { loading = true; error = null; });
    try {
      final result = await widget.api.list('/api/v1/lab-cases');
      if (mounted) setState(() { cases = result; loading = false; });
    } catch (_) {
      if (mounted) setState(() {
        error = 'تعذر تحميل أوامر المختبر. تحقق من اتصال الخادم وصلاحياتك.';
        loading = false;
      });
    }
  }

  String patientLabel(String id) {
    for (final patient in widget.patients) {
      if (patient['id']?.toString() == id) {
        return patient['name']?.toString() ?? id;
      }
    }
    return id;
  }

  String statusLabel(String status) => switch (status) {
    'sent' => 'أُرسل إلى المختبر',
    'in_lab' => 'قيد التصنيع',
    'received' => 'وصل إلى العيادة',
    'seated' => 'تم التركيب',
    'cancelled' => 'ملغى',
    _ => status,
  };

  List<String> nextStatuses(String status) => switch (status) {
    'sent' => ['in_lab', 'received', 'cancelled'],
    'in_lab' => ['received', 'cancelled'],
    'received' => ['seated'],
    _ => [],
  };

  Future<void> addCase() async {
    if (widget.patients.isEmpty || !canWrite) return;
    final lab = TextEditingController();
    final kind = TextEditingController();
    final tooth = TextEditingController();
    final shade = TextEditingController();
    final fee = TextEditingController(text: '0');
    String? patientId = widget.patients.first['id']?.toString();

    final payload = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('طلب مخبري تجريبي جديد'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Text('بيانات FAKE فقط — لا تُدخل بيانات مرضى حقيقية.'),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: patientId,
                  decoration: const InputDecoration(labelText: 'ملف المريض'),
                  items: widget.patients.map((p) => DropdownMenuItem<String>(
                    value: p['id'].toString(),
                    child: Text(p['name']?.toString() ?? 'مريض تجريبي'),
                  )).toList(),
                  onChanged: (value) => setDialogState(() => patientId = value),
                ),
                const SizedBox(height: 10),
                TextField(controller: lab, maxLength: 160,
                    decoration: const InputDecoration(labelText: 'اسم المختبر')),
                TextField(controller: kind, maxLength: 120,
                    decoration: const InputDecoration(labelText: 'نوع العمل (تاج، جسر، طقم...)')),
                TextField(controller: tooth,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'رقم السن FDI (اختياري)')),
                TextField(controller: shade, maxLength: 40,
                    decoration: const InputDecoration(labelText: 'درجة اللون (اختياري)')),
                TextField(controller: fee,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'التكلفة MRU')),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext),
                child: const Text('إلغاء')),
            FilledButton(
              onPressed: () {
                final toothNumber = tooth.text.trim().isEmpty ? null :
                    int.tryParse(tooth.text.trim());
                final amount = double.tryParse(fee.text.trim());
                if (patientId == null || lab.text.trim().isEmpty ||
                    kind.text.trim().isEmpty || amount == null ||
                    amount < 0 || amount > 100000000 ||
                    ((amount * 100).roundToDouble() - amount * 100).abs() > 0.00001 ||
                    (tooth.text.trim().isNotEmpty &&
                     (toothNumber == null || !validFdiTooth(toothNumber)))) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('تحقق من الحقول، التكلفة ورقم السن FDI')),
                  );
                  return;
                }
                Navigator.pop(dialogContext, {
                  'patientId': patientId,
                  'operationId': newOperationId(),
                  'labName': lab.text.trim(),
                  'caseType': kind.text.trim(),
                  'toothFdi': toothNumber,
                  'shade': shade.text.trim().isEmpty ? null : shade.text.trim(),
                  'feeMru': amount,
                  'dueAt': null,
                  'note': null,
                });
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
    // Keep controllers alive until the dialog route has completed.
    lab.dispose(); kind.dispose(); tooth.dispose(); shade.dispose(); fee.dispose();
    if (payload == null || !mounted) return;
    try {
      final patientId = payload.remove('patientId') as String;
      await widget.api.call('POST',
          '/api/v1/patients/$patientId/lab-cases', payload);
      await reload();
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('فشل إرسال الطلب. تحقق قبل إعادة الإنشاء لتجنب التكرار.')),
      );
    }
  }

  Future<void> changeStatus(Map<String, dynamic> item, String target) async {
    try {
      await widget.api.call('PUT', '/api/v1/lab-cases/${item['id']}/status', {
        'status': target,
        'version': item['version'],
      });
      await reload();
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تعذر تحديث الحالة؛ قد يكون السجل تغير على جهاز آخر.')),
      );
      await reload();
    }
  }

  @override
  Widget build(BuildContext context) => Column(children: [
    Row(children: [
      Expanded(child: Text('متابعة الأعمال المخبرية',
          style: Theme.of(context).textTheme.titleLarge)),
      IconButton(onPressed: reload, icon: const Icon(Icons.refresh),
          tooltip: 'تحديث'),
      if (canWrite) FilledButton.icon(
        onPressed: widget.patients.isEmpty ? null : addCase,
        icon: const Icon(Icons.add),
        label: const Text('طلب جديد'),
      ),
    ]),
    const Padding(
      padding: EdgeInsets.symmetric(vertical: 10),
      child: Text('وحدة تجريبية — لا تخزن بيانات حقيقية أو بيانات مرضى دون الموافقات المطلوبة.'),
    ),
    if (error != null) Text(error!, style: const TextStyle(color: Colors.red)),
    Expanded(
      child: loading
          ? const Center(child: CircularProgressIndicator())
          : cases.isEmpty
              ? const Center(child: Text('لا توجد أعمال مخبرية تجريبية'))
              : ListView.builder(
                  itemCount: cases.length,
                  itemBuilder: (context, index) {
                    final item = cases[index];
                    final next = nextStatuses(item['status']?.toString() ?? '');
                    return Card(child: ListTile(
                      leading: const Icon(Icons.science_outlined),
                      title: Text('${item['caseType']} — ${item['labName']}'),
                      subtitle: Text(
                          '${patientLabel(item['patientId'].toString())} · '
                          '${statusLabel(item['status'].toString())}\n'
                          'FDI: ${item['toothFdi'] ?? '-'} · '
                          'MRU ${item['feeMru']}'),
                      isThreeLine: true,
                      trailing: canWrite && next.isNotEmpty
                          ? PopupMenuButton<String>(
                              tooltip: 'تغيير حالة العمل',
                              onSelected: (target) => changeStatus(item, target),
                              itemBuilder: (_) => next.map((s) => PopupMenuItem(
                                value: s, child: Text(statusLabel(s)))).toList(),
                            )
                          : null,
                    ));
                  },
                ),
    ),
  ]);
}
