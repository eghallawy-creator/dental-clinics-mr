import 'package:material_ui/material_ui.dart';
import 'api.dart';

/// Desktop/mobile FDI tooth chart. Clinical entries are read/written using
/// the tenant-authenticated API. Never caches patient records on this device.
class OdontogramPage extends StatefulWidget {
  const OdontogramPage({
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
  State<OdontogramPage> createState() => _OdontogramPageState();
}

class _OdontogramPageState extends State<OdontogramPage> {
  static const conditions = <String, String>{
    'healthy': 'سليم', 'caries': 'تسوس', 'restoration': 'حشو',
    'crown': 'تلبيسة', 'endo': 'علاج جذور', 'implant': 'زرعة',
    'missing': 'مفقود', 'fracture': 'كسر', 'watch': 'متابعة',
  };
  static const treatmentStatuses = <String, String>{
    'planned': 'مخطط', 'accepted': 'مقبول',
    'in_progress': 'قيد العلاج', 'completed': 'مكتمل', 'cancelled': 'ملغى',
  };
  static const quadrants = <List<int>>[
    [18, 17, 16, 15, 14, 13, 12, 11],
    [21, 22, 23, 24, 25, 26, 27, 28],
    [48, 47, 46, 45, 44, 43, 42, 41],
    [31, 32, 33, 34, 35, 36, 37, 38],
  ];
  final findings = <Map<String, dynamic>>[];
  final plans = <Map<String, dynamic>>[];
  String? error;
  bool busy = true;
  int tab = 0;

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    setState(() { busy = true; error = null; });
    try {
      final base = '/api/v1/patients/' + widget.patientId;
      final teeth = await widget.api.list(base + '/tooth-findings');
      final treatment = await widget.api.list(base + '/treatment-plan');
      if (!mounted) return;
      setState(() {
        findings..clear()..addAll(teeth);
        plans..clear()..addAll(treatment);
      });
    } catch (_) {
      if (mounted) setState(() => error = 'تعذر تحميل مخطط الأسنان. تحقق من صلاحياتك واتصال الخادم.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Map<String, dynamic>? latest(int tooth) {
    for (final item in findings) {
      if (item['toothFdi'] == tooth && item['surface'] == 'all') return item;
    }
    return null;
  }

  Color toothColor(String condition) {
    switch (condition) {
      case 'caries': return const Color(0xFFF4A261);
      case 'restoration': return const Color(0xFF90CAF9);
      case 'crown': return const Color(0xFFCE93D8);
      case 'endo': return const Color(0xFFFFD54F);
      case 'missing': return const Color(0xFFE0E0E0);
      case 'implant': return const Color(0xFF80CBC4);
      case 'fracture': return const Color(0xFFEF9A9A);
      case 'watch': return const Color(0xFFFFE0B2);
      default: return const Color(0xFFE8F5E9);
    }
  }

  Future<void> recordTooth(int tooth) async {
    if (!widget.canWrite) return;
    String selected = 'caries';
    final note = TextEditingController();
    final selection = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, redraw) => AlertDialog(
          title: Text('السن FDI ' + tooth.toString()),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Text('اختر الحالة — للتجربة ببيانات وهمية فقط'),
                const SizedBox(height: 10),
                Wrap(spacing: 5, runSpacing: 5, children: [
                  for (final condition in conditions.entries)
                    ChoiceChip(
                      label: Text(condition.value),
                      selected: selected == condition.key,
                      onSelected: (_) => redraw(() => selected = condition.key),
                    ),
                ]),
                const SizedBox(height: 12),
                TextField(controller: note, maxLength: 1000, maxLines: 2,
                  decoration: const InputDecoration(labelText: 'ملاحظة اختيارية')),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, {
              'condition': selected, 'note': note.text,
            }), child: const Text('حفظ الحالة')),
          ],
        ),
      ),
    );
    note.dispose();
    if (selection == null) return;
    try {
      await widget.api.call('POST',
        '/api/v1/patients/' + widget.patientId + '/tooth-findings', {
        'operationId': newOperationId(),
        'toothFdi': tooth,
        'condition': selection['condition'],
        'surface': 'all',
        'note': selection['note'],
      });
      await reload();
    } catch (_) {
      if (mounted) setState(() => error = 'لم يتم حفظ حالة السن على الخادم.');
    }
  }

  Future<void> createPlan() async {
    if (!widget.canWrite) return;
    final procedure = TextEditingController();
    final fee = TextEditingController(text: '0');
    final tooth = TextEditingController();
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('إضافة بند إلى خطة العلاج'),
        content: SizedBox(width: 420, child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: procedure,
              decoration: const InputDecoration(labelText: 'نوع الإجراء')),
            TextField(controller: tooth,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'السن FDI (اختياري)')),
            TextField(controller: fee,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'التكلفة MRU')),
          ],
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, {
            'procedure': procedure.text, 'tooth': tooth.text, 'fee': fee.text,
          }), child: const Text('إضافة')),
        ],
      ),
    );
    procedure.dispose(); tooth.dispose(); fee.dispose();
    if (result == null) return;
    final fdi = result['tooth']!.trim().isEmpty ? null : int.tryParse(result['tooth']!);
    final amount = double.tryParse(result['fee']!);
    if (result['procedure']!.trim().isEmpty ||
        (result['tooth']!.trim().isNotEmpty && (fdi == null || !validFdiTooth(fdi))) ||
        amount == null || amount < 0 || amount > 100000000 ||
        (amount * 100).roundToDouble() != amount * 100) {
      if (mounted) setState(() => error = 'اسم العلاج أو رقم السن أو التكلفة غير صحيح.');
      return;
    }
    try {
      await widget.api.call('POST',
        '/api/v1/patients/' + widget.patientId + '/treatment-plan', {
          'operationId': newOperationId(),
          'toothFdi': fdi,
          'procedureName': result['procedure'],
          'feeMru': amount,
        });
      await reload();
    } catch (_) {
      if (mounted) setState(() => error = 'تعذر حفظ خطة العلاج.');
    }
  }

  Future<void> changeStatus(Map<String, dynamic> plan, String next) async {
    try {
      await widget.api.call('PUT',
        '/api/v1/treatment-plan/' + plan['id'].toString() + '/status', {
        'status': next, 'version': plan['version'],
      });
      await reload();
    } catch (_) {
      if (mounted) setState(() => error = 'تعارض تحديث: حدّث الملف وحاول مجددًا.');
    }
  }

  Widget toothCard(int number) {
    final current = latest(number);
    final condition = current?['condition']?.toString() ?? 'healthy';
    return InkWell(
      onTap: widget.canWrite ? () => recordTooth(number) : null,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: 63, height: 76, margin: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: toothColor(condition),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFBCCCD0)),
        ),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          const Icon(Icons.health_and_safety_outlined, size: 22),
          Text(number.toString(), style: const TextStyle(fontWeight: FontWeight.bold)),
          Text(conditions[condition] ?? condition, style: const TextStyle(fontSize: 10),
            textAlign: TextAlign.center),
        ]),
      ),
    );
  }

  Widget chart() => ListView(padding: const EdgeInsets.all(16), children: [
    const Text('مخطط الأسنان الدائمة — ترقيم FDI',
      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
    const SizedBox(height: 5),
    const Text('اضغط على أي سن لتسجيل حالته. لكل تعديل سجل مستقل قابل للمراجعة.'),
    for (var i = 0; i < quadrants.length; i++) ...[
      const SizedBox(height: 14),
      Text(['الفك العلوي الأيمن', 'الفك العلوي الأيسر',
        'الفك السفلي الأيمن', 'الفك السفلي الأيسر'][i]),
      Wrap(children: [for (final tooth in quadrants[i]) toothCard(tooth)]),
    ],
    const SizedBox(height: 18),
    Text('إجمالي الملاحظات المسجلة: ' + findings.length.toString()),
  ]);

  Widget treatmentList() => ListView(padding: const EdgeInsets.all(16), children: [
    if (widget.canWrite)
      FilledButton.icon(onPressed: createPlan, icon: const Icon(Icons.add),
        label: const Text('إضافة خطة علاج')),
    const SizedBox(height: 10),
    for (final item in plans)
      Card(child: ListTile(
        title: Text(item['procedureName']?.toString() ?? ''),
        subtitle: Text('السن: ' + (item['toothFdi']?.toString() ?? '—') +
          ' | ' + (treatmentStatuses[item['status']] ?? '—') +
          (item['invoiceId'] == null ? ' | غير مفوتر' : ' | تمت الفوترة')),
        trailing: Column(mainAxisSize: MainAxisSize.min, children: [
          Text((item['feeMru']?.toString() ?? '0') + ' MRU'),
          if (item['invoiceId'] != null)
            const Text('مفوتر', style: TextStyle(fontSize: 11)),
          if (widget.canWrite && item['invoiceId'] == null)
            PopupMenuButton<String>(
              tooltip: 'تغيير الحالة',
              onSelected: (next) => changeStatus(item, next),
              itemBuilder: (_) => [
                for (final status in treatmentStatuses.entries)
                  PopupMenuItem(value: status.key, child: Text(status.value)),
              ],
              child: const Icon(Icons.edit_outlined, size: 20),
            ),
        ]),
      )),
    if (plans.isEmpty) const Card(child: ListTile(
      title: Text('لا توجد خطة علاج مسجلة بعد'))),
  ]);

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      appBar: AppBar(title: Text('الأسنان — ' + widget.patientName),
        actions: [IconButton(onPressed: reload, icon: const Icon(Icons.refresh))]),
      body: Column(children: [
        Container(width: double.infinity, padding: const EdgeInsets.all(8),
          color: const Color(0xFFFFF1D6),
          child: const Text('نسخة هندسية تجريبية — يمنع إدخال بيانات مرضى حقيقيين',
            textAlign: TextAlign.center)),
        if (error != null)
          Padding(padding: const EdgeInsets.all(8),
            child: Text(error!, style: const TextStyle(color: Colors.red))),
        SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 0, label: Text('مخطط الأسنان')),
            ButtonSegment(value: 1, label: Text('خطة العلاج')),
          ],
          selected: {tab},
          onSelectionChanged: (selection) => setState(() => tab = selection.first),
        ),
        Expanded(child: busy
          ? const Center(child: CircularProgressIndicator())
          : tab == 0 ? chart() : treatmentList()),
      ]),
    ),
  );
}
