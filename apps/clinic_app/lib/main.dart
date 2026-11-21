import 'package:material_ui/material_ui.dart';
import 'local_store.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ClinicApp());
}

class ClinicApp extends StatelessWidget {
  const ClinicApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Dental Clinics MR',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF128E91)),
      scaffoldBackgroundColor: const Color(0xFFF2F7F8),
      useMaterial3: true,
    ),
    builder: (context, child) => Directionality(
      textDirection: TextDirection.rtl, child: child ?? const SizedBox.shrink()),
    home: const ClinicHome(),
  );
}

class ClinicHome extends StatefulWidget {
  const ClinicHome({super.key});
  @override
  State<ClinicHome> createState() => _ClinicHomeState();
}

class _ClinicHomeState extends State<ClinicHome> {
  final store = LocalDemoStore();
  List<DemoPatient> patients = [];
  bool loading = true;
  int selected = 0;
  String? error;
  final titles = const ['الرئيسية', 'المرضى', 'المواعيد', 'المحاسبة', 'الإعدادات'];
  final icons = const [Icons.dashboard_outlined, Icons.people_outline,
    Icons.calendar_month_outlined, Icons.receipt_long_outlined, Icons.settings_outlined];

  @override
  void initState() {
    super.initState();
    load(first: true);
  }

  Future<void> load({bool first = false}) async {
    try {
      if (first) await store.init();
      final result = await store.getPatients();
      if (mounted) setState(() { patients = result; loading = false; error = null; });
    } catch (_) {
      if (mounted) setState(() { error = 'خطأ في قاعدة البيانات التجريبية'; loading = false; });
    }
  }

  @override
  void dispose() {
    store.close();
    super.dispose();
  }

  Future<void> addDemo() async {
    final name = TextEditingController();
    final phone = TextEditingController();
    final save = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('إضافة مريض افتراضي'),
        content: SizedBox(width: 420, child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('للتجربة فقط — لا تدخل بيانات حقيقية.',
                style: TextStyle(color: Colors.deepOrange)),
            const SizedBox(height: 12),
            TextField(controller: name, maxLength: 160,
              decoration: const InputDecoration(labelText: 'اسم افتراضي', border: OutlineInputBorder())),
            TextField(controller: phone, maxLength: 40,
              decoration: const InputDecoration(labelText: 'رقم تجريبي', border: OutlineInputBorder())),
          ],
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () {
            if (name.text.trim().isNotEmpty) Navigator.pop(dialogContext, true);
          }, child: const Text('حفظ')),
        ],
      ),
    );
    if (save == true) {
      try {
        await store.addPatient(name.text, phone.text);
        await load();
      } catch (_) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تعذر الحفظ')));
      }
    }
    name.dispose();
    phone.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final desktop = MediaQuery.sizeOf(context).width > 760;
    return Scaffold(
      appBar: AppBar(title: const Text('🦷 عيادتي | Dental MR')),
      body: Row(children: [
        if (desktop) NavigationRail(
          selectedIndex: selected,
          labelType: NavigationRailLabelType.all,
          onDestinationSelected: (v) => setState(() => selected = v),
          destinations: List.generate(titles.length,
            (i) => NavigationRailDestination(icon: Icon(icons[i]), label: Text(titles[i]))),
        ),
        Expanded(child: Column(children: [
          Container(width: double.infinity, color: const Color(0xFFFFEBDD),
            padding: const EdgeInsets.all(12),
            child: const Text('⚠️ نسخة تطوير دون إنترنت: البيانات المحلية غير مشفرة. ممنوع استخدام ملفات مرضى حقيقيين.',
              style: TextStyle(color: Color(0xFF87451F), fontWeight: FontWeight.bold))),
          Expanded(child: loading ? const Center(child: CircularProgressIndicator())
          : error != null ? Center(child: Text(error!))
          : ListView(padding: const EdgeInsets.all(20), children: [
              Text(titles[selected], style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: 12),
              if (selected == 0) ...[
                Wrap(spacing: 12, children: [
                  _stat('المرضى التجريبيون', patients.length.toString(), Icons.people),
                  _stat('المواعيد', '—', Icons.event),
                  _stat('الفواتير', '—', Icons.receipt),
                ]),
                const SizedBox(height: 20),
                const Text('الملفات التجريبية', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                _list(),
              ] else if (selected == 1) ...[
                Align(alignment: Alignment.centerRight, child: FilledButton.icon(
                  onPressed: addDemo, icon: const Icon(Icons.add),
                  label: const Text('إضافة ملف تجريبي'))),
                _list(),
              ] else Card(child: Padding(padding: const EdgeInsets.all(24),
                child: Column(children: [
                  Icon(icons[selected], size: 48),
                  const SizedBox(height: 14),
                  Text('وحدة ' + titles[selected] + ' — قيد التطوير',
                    style: const TextStyle(fontSize: 20)),
                  const Text('هذه الشاشة ليست خاصية طبية مكتملة.'),
                ]))),
            ])),
        ])),
      ]),
      floatingActionButton: selected == 0 ? FloatingActionButton.extended(
        onPressed: addDemo, icon: const Icon(Icons.add), label: const Text('مريض افتراضي')) : null,
      bottomNavigationBar: desktop ? null : NavigationBar(
        selectedIndex: selected, onDestinationSelected: (v) => setState(() => selected = v),
        destinations: List.generate(titles.length,
          (i) => NavigationDestination(icon: Icon(icons[i]), label: titles[i])),
      ),
    );
  }
  Widget _stat(String name, String number, IconData icon) => SizedBox(
    width: 190, child: Card(child: Padding(padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: const Color(0xFF128E91)), const SizedBox(height: 10),
        Text(number, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.bold)),
        Text(name),
      ]),
    )),
  );
  Widget _list() => patients.isEmpty
    ? const Card(child: Padding(padding: EdgeInsets.all(24),
      child: Text('لا توجد ملفات افتراضية. يمكنك تجربة إضافة ملف دون اتصال بالإنترنت.')))
    : Column(children: patients.map((p) => Card(child: ListTile(
      leading: CircleAvatar(child: Text(p.name.isNotEmpty ? p.name[0] : '?')),
      title: Text(p.name), subtitle: Text(p.phone.isEmpty ? 'لا يوجد رقم تجريبي' : p.phone),
    ))).toList());
}
