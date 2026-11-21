import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'powersync_lab.dart';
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
  List<String> syncLabEvents = [];
  PowerSyncSyntheticLab? syncLab;
  bool syncLabBusy = true;
  String? syncLabError;
  bool busy = true;
  String? error;

  @override
  void initState() {
    super.initState();
    reload();
    initPowerSyncLab();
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


  Future<void> initPowerSyncLab() async {
    PowerSyncSyntheticLab? candidate;
    try {
      final Directory folder = await getApplicationSupportDirectory();
      candidate = PowerSyncSyntheticLab(PowerSyncSyntheticLab.testFilePath(folder));
      await candidate.open();
      if (!mounted) {
        await candidate.close();
        return;
      }
      syncLab = candidate;
      final events = await candidate.readFakeEvents();
      if (mounted) setState(() {
        syncLabEvents = events;
        syncLabBusy = false;
        syncLabError = null;
      });
    } catch (_) {
      if (candidate != null) {
        try { await candidate.close(); } catch (_) { /* no patient data */ }
      }
      if (mounted) setState(() {
        syncLabBusy = false;
        syncLabError = 'تعذر تهيئة تجربة PowerSync على هذا الجهاز.';
      });
    }
  }

  Future<void> addFakePowerSyncEvent() async {
    if (syncLab == null) return;
    setState(() => syncLabBusy = true);
    try {
      await syncLab!.addFakeEvent();
      final events = await syncLab!.readFakeEvents();
      if (mounted) setState(() {
        syncLabEvents = events;
        syncLabError = null;
      });
    } catch (_) {
      if (mounted) setState(() => syncLabError = 'تعذر تسجيل حدث اختبار PowerSync.');
    } finally {
      if (mounted) setState(() => syncLabBusy = false);
    }
  }

  @override
  void dispose() {
    store.close();
    syncLab?.close();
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

        const SizedBox(height: 20),
        const Divider(),
        const Text('PowerSync — مختبر البيانات المحلية الوهمية',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const Text('محرك PowerSync مستخدم فعليًا؛ لا يوجد خادم مزامنة أو بيانات طبية في هذا المختبر. '
          'البيانات غير مشفرة ولا يجوز إدخال أي معلومات شخصية.'),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: syncLabBusy || syncLab == null ? null : addFakePowerSyncEvent,
          icon: const Icon(Icons.sync),
          label: const Text('إضافة حدث وهمي عبر PowerSync'),
        ),
        if (syncLabError != null) Text(syncLabError!,
            style: const TextStyle(color: Colors.red)),
        Text('أحداث PowerSync الوهمية: ' + syncLabEvents.length.toString()),
        for (final item in syncLabEvents.take(10))
          ListTile(leading: const Icon(Icons.storage_outlined), title: Text(item)),

      ]),
    ),
  );
}
