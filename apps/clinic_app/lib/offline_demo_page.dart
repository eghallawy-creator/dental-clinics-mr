import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'powersync_lab.dart';
import 'offline_demo_db.dart';
import 'synthetic_device_key_vault.dart';

/// Visible from the login screen only; contains auto-generated FAKE records.
class OfflineDemoPage extends StatefulWidget {
  const OfflineDemoPage({super.key});
  @override
  State<OfflineDemoPage> createState() => _OfflineDemoPageState();
}

class _OfflineDemoPageState extends State<OfflineDemoPage> {
  final store = SyntheticDemoDb();
  final demoKeyVault = SyntheticDeviceKeyVault(const PlatformDeviceSecretStore());
  String secureKeyStatus = 'لم يتم اختبار مخزن مفاتيح الجهاز.';
  bool secureKeyBusy = false;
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

  Future<void> createDemoSecureKey() async {
    if (secureKeyBusy) return;
    setState(() => secureKeyBusy = true);
    try {
      await demoKeyVault.createIfMissing();
      final present = await demoKeyVault.hasValidKey();
      if (mounted) setState(() => secureKeyStatus = present
          ? 'تم حفظ مفتاح اختباري في مخزن الجهاز الآمن. لا يُستخدم لتشفير سجلات المرضى.'
          : 'فشل التحقق من المفتاح الاختباري.');
    } catch (_) {
      if (mounted) setState(() => secureKeyStatus =
          'مخزن المفاتيح غير متاح أو غير آمن على هذا الجهاز. لن نستخدم تخزينًا غير مشفر بديلًا.');
    } finally {
      if (mounted) setState(() => secureKeyBusy = false);
    }
  }

  Future<void> clearDemoSecureKey() async {
    if (secureKeyBusy) return;
    setState(() => secureKeyBusy = true);
    try {
      await demoKeyVault.clearDemoKey();
      final remains = await demoKeyVault.hasValidKey();
      if (mounted) setState(() => secureKeyStatus = remains
          ? 'تعذر حذف مفتاح الاختبار.'
          : 'تم حذف مفتاح الاختبار فقط؛ لا توجد بيانات مرضى مرتبطة به.');
    } catch (_) {
      if (mounted) setState(() => secureKeyStatus =
          'تعذر مسح مفتاح الاختبار. لم يتم حذف أي سجلات.');
    } finally {
      if (mounted) setState(() => secureKeyBusy = false);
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
      appBar: AppBar(title: Semantics(container: true, label: 'مختبر التخزين دون إنترنت', child: const Text('مختبر التخزين دون إنترنت'))),
      body: Semantics(container: true, explicitChildNodes: true, child: ListView(padding: const EdgeInsets.all(20), children: [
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
        Semantics(container: true, label: 'عدد السجلات المعروضة: ' + entries.length.toString(), child: Text('عدد السجلات المعروضة: ' + entries.length.toString())),
        Semantics(container: true, label: busy ? 'التخزين المحلي جارٍ التحميل' : 'التخزين المحلي جاهز', child: Text(busy ? 'التخزين المحلي جارٍ التحميل' : 'التخزين المحلي جاهز')),
        if (error != null) Text(error!, style: const TextStyle(color: Colors.red)),
        for (final item in entries)
          ListTile(leading: const Icon(Icons.storage), title: Text(item)),

        const SizedBox(height: 20),
        const Divider(),
        Semantics(container: true, label: 'PowerSync — مختبر البيانات المحلية الوهمية', child: const Text('PowerSync — مختبر البيانات المحلية الوهمية',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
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
        Semantics(container: true, label: 'أحداث PowerSync الوهمية: ' + syncLabEvents.length.toString(), child: Text('أحداث PowerSync الوهمية: ' + syncLabEvents.length.toString())),
        Semantics(container: true, label: syncLabBusy ? 'PowerSync جارٍ التهيئة' : (syncLabError == null ? 'PowerSync جاهز' : 'PowerSync غير متاح'), child: Text(syncLabBusy ? 'PowerSync جارٍ التهيئة' : (syncLabError == null ? 'PowerSync جاهز' : 'PowerSync غير متاح'))),
        for (final item in syncLabEvents.take(10))
          ListTile(leading: const Icon(Icons.storage_outlined), title: Text(item)),

        const SizedBox(height: 20),
        const Divider(),
        Semantics(container: true, label: 'تجربة حماية مفتاح الجهاز — بدون معلومات طبية', child: const Text('تجربة حماية مفتاح الجهاز — بدون معلومات طبية',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
        const Text('يختبر هذا القسم flutter_secure_storage فقط. '
          'مفتاح الاختبار لا يُستخدم حاليًا لتشفير Drift أو PowerSync، '
          'ولا يُحفظ أي ملف مريض أو كلمة مرور.'),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: secureKeyBusy ? null : createDemoSecureKey,
          icon: const Icon(Icons.key_outlined),
          label: const Text('إنشاء أو التحقق من مفتاح اختباري محمي'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: secureKeyBusy ? null : clearDemoSecureKey,
          icon: const Icon(Icons.delete_outline),
          label: const Text('حذف مفتاح الاختبار'),
        ),
        Semantics(container: true, label: secureKeyStatus, child: Text(secureKeyStatus)),
      ])),
    ),
  );
}
