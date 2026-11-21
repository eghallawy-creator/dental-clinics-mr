import 'package:material_ui/material_ui.dart';
import 'offline_demo_db.dart';

/// Visible from the login screen only; contains auto-generated FAKE records.
class OfflineDemoPage extends StatefulWidget {
  const OfflineDemoPage({super.key});
  @override
  State<OfflineDemoPage> createState() => _OfflineDemoPageState();
}

class _OfflineDemoPageState extends State<OfflineDemoPage> {
  final store = SyntheticDemoDb();
  List<String> entries = [];
  bool busy = true;
  String? error;

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    try {
      final items = await store.fakeEntries();
      if (mounted) setState(() { entries = items; error = null; });
    } catch (_) {
      if (mounted) setState(() => error = 'تعذر قراءة بيانات التجربة.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> addFakeEntry() async {
    setState(() => busy = true);
    try {
      await store.createFakeEntry();
      await reload();
    } catch (_) {
      if (mounted) setState(() { busy = false; error = 'تعذر الحفظ المحلي.'; });
    }
  }

  @override
  void dispose() {
    store.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      appBar: AppBar(title: const Text('مختبر التخزين دون إنترنت')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        const Card(child: Padding(padding: EdgeInsets.all(16), child: Text(
          '⚠️ تجربة SQLite باستخدام Drift، دون تشفير. '
          'يولد التطبيق سجلات FAKE تلقائيًا. لا يحتوي على بيانات مرضى ولا يتزامن مع الخادم.',
        ))),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: busy ? null : addFakeEntry,
          icon: const Icon(Icons.add),
          label: const Text('إضافة سجل افتراضي محلي'),
        ),
        Text('عدد السجلات المعروضة: ' + entries.length.toString()),
        if (error != null) Text(error!, style: const TextStyle(color: Colors.red)),
        for (final item in entries)
          ListTile(leading: const Icon(Icons.storage), title: Text(item)),
      ]),
    ),
  );
}
