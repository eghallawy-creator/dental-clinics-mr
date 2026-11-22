import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'api.dart';
import 'session_store.dart';
import 'odontogram_page.dart';
import 'offline_demo_page.dart';
import 'clinic_workflows.dart';
import 'medical_alerts_page.dart';
import 'staff_management_page.dart';
import 'lab_cases_page.dart';
import 'synthetic_images_page.dart';
import 'platform_admin_page.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DentalApp());
}

class DentalApp extends StatefulWidget {
  const DentalApp({super.key, this.sessionStore = const DentalSessionStore()});

  final DentalSessionStore sessionStore;

  @override
  State<DentalApp> createState() => _DentalAppState();
}

class _DentalAppState extends State<DentalApp> {
  final messenger = GlobalKey<ScaffoldMessengerState>();
  final appNavigator = GlobalKey<NavigatorState>();
  final address = TextEditingController(text: const String.fromEnvironment(
    'API_BASE_URL', defaultValue: 'http://127.0.0.1:5000',
  ));
  final email = TextEditingController();
  final password = TextEditingController();
  DentalApi? api;
  String userName = '';
  String role = '';
  String? error;
  bool loading = false;
  bool platformLogin = false;
  int selected = 0;
  List<Map<String, dynamic>> patients = [];
  List<Map<String, dynamic>> appointments = [];
  List<Map<String, dynamic>> invoices = [];

  @override
  void initState() {
    super.initState();
    _restoreSession();
  }

  Future<void> _restoreSession() async {
    try {
      final saved = await widget.sessionStore.read();
      if (saved == null || !mounted) return;
      address.text = saved.apiBaseUrl;
      final client = DentalApi(saved.apiBaseUrl);
      client.accessToken = saved.accessToken;
      client.onUnauthorized = () => unawaited(logout());
      final me = await client.call('GET', '/api/v1/me');
      if (!mounted) return;
      setState(() {
        api = client;
        role = me['role'] as String;
        userName = me['name'] as String;
      });
      await refresh();
    } catch (exception) {
      if (mounted) {
        setState(() {
          error = 'تعذر استعادة الجلسة المحفوظة. تحقق من الاتصال بالخادم: $exception';
        });
      }
    }
  }

  @override
  void dispose() {
    address.dispose();
    email.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> login() async {
    setState(() { loading = true; error = null; });
    try {
      final baseUrl = address.text.trim().replaceAll(RegExp(r'/+$'), '');
      if (!DentalSessionStore.isAllowedApiBaseUrl(baseUrl)) {
        throw const FormatException(
          'عنوان الخادم غير آمن. استخدم HTTPS؛ HTTP مسموح فقط لعناوين localhost أثناء التطوير.',
        );
      }
      final client = DentalApi(baseUrl);
      final result = await client.call('POST', platformLogin
          ? '/api/v1/platform/auth/login' : '/api/v1/auth/login', {
        'email': email.text.trim(), 'password': password.text,
      });
      final token = result['accessToken'] as String;
      client.accessToken = token;
      client.onUnauthorized = () => unawaited(logout());
      final me = await client.call('GET', '/api/v1/me');
      await widget.sessionStore.save(
        apiBaseUrl: client.baseUrl,
        accessToken: token,
      );
      if (!mounted) return;
      setState(() {
        api = client;
        role = result['role'] as String;
        userName = me['name'] as String;
        password.clear();
      });
      await refresh();
    } catch (exception) {
      if (mounted) setState(() { error = exception.toString(); });
    } finally {
      if (mounted) setState(() { loading = false; });
    }
  }

  Future<void> refresh() async {
    if (api == null || role == 'platform_admin') return;
    try {
      final p = role == 'accountant'
          ? <Map<String, dynamic>>[]
          : await api!.list('/api/v1/patients');
      final a = role == 'assistant' || role == 'accountant'
          ? <Map<String, dynamic>>[]
          : await api!.list('/api/v1/appointments');
      final i = role == 'owner' || role == 'reception' || role == 'accountant'
          ? await api!.list('/api/v1/invoices')
          : <Map<String, dynamic>>[];
      if (mounted) setState(() { patients = p; appointments = a; invoices = i; });
    } catch (exception) {
      message('خطأ الاتصال: ' + exception.toString());
    }
  }

  void message(String text) {
    if (mounted) messenger.currentState?.showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> logout() async {
    if (!mounted) return;
    api?.accessToken = null;
    appNavigator.currentState?.popUntil((route) => route.isFirst);
    setState(() {
      api = null;
      role = '';
      userName = '';
      platformLogin = false;
      patients = [];
      appointments = [];
      invoices = [];
      selected = 0;
    });
    try {
      await widget.sessionStore.clear();
    } catch (_) {
      if (mounted) {
        message('تعذر حذف الجلسة من التخزين الآمن. أعد المحاولة قبل تسليم الجهاز.');
      }
    }
  }

  Future<void> addPatient() async {
    final name = TextEditingController();
    final phone = TextEditingController();
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('تسجيل مريض'),
        content: SizedBox(width: 390, child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: name, decoration: const InputDecoration(labelText: 'اسم المريض')),
            const SizedBox(height: 12),
            TextField(controller: phone, decoration: const InputDecoration(labelText: 'رقم الهاتف')),
          ],
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, {'name': name.text, 'phone': phone.text}), child: const Text('حفظ')),
        ],
      ),
    );
    if (result == null) return;
    if (result['name']!.trim().isEmpty) {
      message('اسم المريض مطلوب');
      return;
    }
    try {
      await api!.call('POST', '/api/v1/patients', {
        'operationId': newOperationId(),
        'name': result['name'],
        'phone': result['phone'],
      });
      message('تم تسجيل المريض التجريبي');
      await refresh();
    } catch (exception) {
      message('لم يتم الحفظ: ' + exception.toString());
    } finally {
      name.dispose();
      phone.dispose();
    }
  }

  Future<void> openPatient(Map<String, dynamic> patient) async {
    try {
      final visits = role == 'reception'
          ? <Map<String, dynamic>>[]
          : await api!.list('/api/v1/patients/' + patient['id'].toString() + '/visits');
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (context) => SafeArea(child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .7,
          child: Padding(padding: const EdgeInsets.all(20), child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(patient['name'].toString(), style: Theme.of(context).textTheme.headlineSmall),
              Text('الهاتف: ' + (patient['phone']?.toString() ?? '')),
              const SizedBox(height: 8),
              if (role == 'owner' || role == 'dentist' || role == 'assistant')
                OutlinedButton.icon(
                  icon: const Icon(Icons.health_and_safety_outlined),
                  label: const Text('الحساسية والأمراض والأدوية'),
                  onPressed: () {
                    Navigator.pop(context);
                    appNavigator.currentState?.push(MaterialPageRoute(
                      builder: (_) => MedicalAlertsPage(
                        api: api!,
                        patientId: patient['id'].toString(),
                        patientName: patient['name'].toString(),
                        canWrite: role == 'owner' || role == 'dentist',
                      ),
                    ));
                  },
                ),
              if (role == 'owner' || role == 'dentist' || role == 'assistant')
                OutlinedButton.icon(
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('مختبر صور الأسنان — بيانات اصطناعية فقط'),
                  onPressed: () {
                    Navigator.pop(context);
                    appNavigator.currentState?.push(MaterialPageRoute(
                      builder: (_) => SyntheticImagesPage(
                        api: api!,
                        patientId: patient['id'].toString(),
                        patientName: patient['name'].toString(),
                        canWrite: role == 'owner' || role == 'dentist',
                      ),
                    ));
                  },
                ),
              OutlinedButton.icon(
                icon: const Icon(Icons.grid_view),
                label: const Text('مخطط الأسنان وخطة العلاج'),
                onPressed: () {
                  Navigator.pop(context);
                  appNavigator.currentState?.push(MaterialPageRoute(
                    builder: (_) => OdontogramPage(
                      api: api!,
                      patientId: patient['id'].toString(),
                      patientName: patient['name'].toString(),
                      canWrite: role == 'owner' || role == 'dentist',
                    ),
                  ));
                },
              ),
              const SizedBox(height: 16),
              Row(children: [
                const Expanded(child: Text('الجلسات العلاجية')),
                if (role == 'dentist' || role == 'owner')
                  FilledButton.icon(
                    onPressed: () { Navigator.pop(context); addVisit(patient); },
                    icon: const Icon(Icons.add),
                    label: const Text('جلسة جديدة'),
                  ),
              ]),
              const Divider(),
              Expanded(child: visits.isEmpty
                  ? const Center(child: Text('لا توجد جلسات متاحة'))
                  : ListView.builder(
                      itemCount: visits.length,
                      itemBuilder: (context, index) {
                        final item = visits[index];
                        return ListTile(
                          leading: const Icon(Icons.medical_information_outlined),
                          title: Text(item['clinicalNote']?.toString() ?? ''),
                          subtitle: Text('رقم السن: ' + (item['toothFdi']?.toString() ?? '-')),
                        );
                      },
                    )),
            ],
          ))),
        ),
      );
    } catch (exception) {
      message('تعذر قراءة الملف: ' + exception.toString());
    }
  }

  Future<void> addVisit(Map<String, dynamic> patient) async {
    final tooth = TextEditingController();
    final note = TextEditingController();
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('تسجيل جلسة أسنان'),
        content: SizedBox(width: 390, child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: tooth, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'رقم السن FDI (مثل 36)')),
            const SizedBox(height: 12),
            TextField(controller: note, maxLines: 4, decoration: const InputDecoration(labelText: 'ملاحظة طبية تجريبية')),
          ],
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, {'tooth': tooth.text, 'note': note.text}), child: const Text('حفظ')),
        ],
      ),
    );
    if (result == null) return;
    final number = int.tryParse(result['tooth']!);
    if (result['note']!.trim().isEmpty || (result['tooth']!.isNotEmpty && (number == null || !validFdiTooth(number)))) {
      message('الملاحظة أو رقم السن غير صالح');
      return;
    }
    try {
      await api!.call('POST', '/api/v1/visits', {
        // Keep the same operation ID if the server response is lost and the
        // operator retries this clinical write; never create a duplicate visit.
        'operationId': newOperationId(),
        'patientId': patient['id'],
        'toothFdi': number,
        'note': result['note'],
      });
      message('حُفظت الجلسة التجريبية');
    } catch (exception) {
      message('تعذر حفظ الجلسة: ' + exception.toString());
    } finally {
      tooth.dispose();
      note.dispose();
    }
  }


  Future<void> newAppointment() async {
    if (api == null) return;
    if (patients.isEmpty) {
      message('سجّل مريضًا أولًا قبل الحجز.');
      return;
    }
    try {
      final ok = await ClinicWorkflowDialogs.appointment(context, api!, patients);
      if (ok) { message('تم حفظ الموعد'); await refresh(); }
    } catch (exception) {
      message('تعذر تحميل موارد الحجز: ' + exception.toString());
    }
  }

  Future<void> addDentalChair() async {
    if (api == null || role != 'owner') return;
    final controller = TextEditingController();
    try {
      final name = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('إضافة كرسي علاج للعيادة'),
          content: TextField(
            controller: controller, maxLength: 80,
            decoration: const InputDecoration(labelText: 'اسم الكرسي مثل: كرسي 1'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext),
              child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
              child: const Text('إضافة')),
          ],
        ),
      );
      if (name == null || name.isEmpty) return;
      await api!.call('POST', '/api/v1/scheduling/chairs', {'name': name});
      message('تمت إضافة كرسي العلاج التجريبي.');
    } catch (exception) {
      message('تعذر إضافة الكرسي: ' + exception.toString());
    } finally {
      controller.dispose();
    }
  }

  Future<void> newInvoice() async {
    if (api == null) return;
    try {
      // Billing receives only an authorized ID/name directory, not medical notes.
      final options = await api!.list('/api/v1/billing/patient-options');
      if (!mounted) return;
      if (options.isEmpty) {
        message('لا يوجد مرضى مسجلون في العيادة.');
        return;
      }
      final ok = await ClinicWorkflowDialogs.invoice(context, api!, options);
      if (ok) { message('تم حفظ الفاتورة'); await refresh(); }
    } catch (_) {
      message('تعذر تحميل قائمة مرضى العيادة للمحاسبة.');
    }
  }

  Future<void> recordPayment(Map<String, dynamic> invoice) async {
    if (api == null) return;
    final ok = await ClinicWorkflowDialogs.payment(context, api!, invoice);
    if (ok) { message('تم تسجيل الدفعة'); await refresh(); }
  }

  double balance(Map<String, dynamic> invoice) {
    final total = (invoice['totalMru'] as num?)?.toDouble() ?? 0;
    final paid = (invoice['paidMru'] as num?)?.toDouble() ?? 0;
    return total - paid;
  }

  Widget loginPage() => Scaffold(
    body: Center(child: SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Card(child: Padding(padding: const EdgeInsets.all(28), child: Semantics(container: true, explicitChildNodes: true, child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircleAvatar(radius: 34, child: Icon(Icons.medical_services_outlined, size: 34)),
            const SizedBox(height: 16),
            Semantics(container: true, label: 'منصة عيادات الأسنان', child: Text('منصة عيادات الأسنان', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall)),
            const SizedBox(height: 8),
            const Text('موريتانيا • تطبيق تجريبي للكمبيوتر والهاتف'),
            const SizedBox(height: 16),
            Semantics(container: true, label: '⚠️ يمنع إدخال بيانات مرضى حقيقية في هذه النسخة.', child: const Text('⚠️ يمنع إدخال بيانات مرضى حقيقية في هذه النسخة.', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF9A4A00)))),
            const SizedBox(height: 22),
            TextField(controller: address, decoration: const InputDecoration(
              labelText: 'عنوان الخادم',
              helperText: 'HTTPS للإنتاج؛ HTTP مسموح فقط لـ localhost أثناء التطوير',
            )),
            const SizedBox(height: 12),
            TextField(controller: email, decoration: const InputDecoration(labelText: 'البريد الإلكتروني')),
            const SizedBox(height: 12),
            TextField(controller: password, obscureText: true, decoration: const InputDecoration(labelText: 'كلمة المرور')),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: platformLogin,
              onChanged: loading ? null : (value) => setState(() { platformLogin = value; error = null; }),
              title: const Text('الدخول كمدير المنصة'),
              subtitle: const Text('إدارة العيادات فقط — دون الوصول إلى ملفات المرضى'),
            ),
            const SizedBox(height: 8),
            if (error != null) Semantics(container: true, label: error!.startsWith('تعذر استعادة الجلسة المحفوظة') ? 'تعذر استعادة الجلسة المحفوظة' : error!, child: Text(error!, style: const TextStyle(color: Colors.red))),
            SizedBox(width: double.infinity, child: FilledButton.icon(
              onPressed: loading ? null : login,
              icon: const Icon(Icons.login),
              label: Text(loading ? 'اتصال...' : 'تسجيل الدخول'),
            )),
            const SizedBox(height: 10),
            Builder(builder: (routeContext) => OutlinedButton.icon(
              icon: const Icon(Icons.storage_outlined),
              onPressed: () => Navigator.of(routeContext).push(MaterialPageRoute(
                builder: (_) => const OfflineDemoPage(),
              )),
              label: const Text('تجربة التخزين دون إنترنت — بيانات FAKE'),
            )),
          ],
        )))),
      ),
    )),
  );

  Widget sectionHeader(String title, String detail, VoidCallback? onCreate) => Row(children: [
    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: Theme.of(context).textTheme.headlineSmall),
      Text(detail, style: Theme.of(context).textTheme.bodySmall),
    ])),
    if (onCreate != null) FilledButton.icon(
      onPressed: onCreate,
      icon: const Icon(Icons.add),
      label: const Text('إضافة'),
    ),
  ]);

  Widget dashboard() => ListView(children: [
    Text('مرحبًا، ' + userName, style: Theme.of(context).textTheme.headlineMedium),
    const SizedBox(height: 8),
    Text('صلاحية الحساب: ' + role),
    const SizedBox(height: 20),
    ...[
      ('المرضى المسجلون', patients.length, Icons.people_outline),
      ('المواعيد', appointments.length, Icons.event_available_outlined),
      ('الفواتير', invoices.length, Icons.receipt_long_outlined),
    ].map((item) => Card(child: ListTile(
      contentPadding: const EdgeInsets.all(18),
      leading: Icon(item.$3, size: 30),
      title: Text(item.$1),
      trailing: Text(item.$2.toString(), style: Theme.of(context).textTheme.headlineSmall),
    ))),
    const Card(child: Padding(
      padding: EdgeInsets.all(18),
      child: Text('لا تزال المزامنة دون إنترنت وتبادل الملفات الطبية غير منفذين. كل البيانات هنا يجب أن تكون افتراضية.'),
    )),
  ]);

  Widget patientsPage() => Column(children: [
    sectionHeader('المرضى', patients.length.toString() + ' ملف',
      role == 'owner' || role == 'dentist' || role == 'reception' ? addPatient : null),
    const SizedBox(height: 12),
    Expanded(child: patients.isEmpty ? const Center(child: Text('لا توجد ملفات مرضى تجريبية')) : ListView.builder(
      itemCount: patients.length,
      itemBuilder: (context, i) => Card(child: ListTile(
        leading: const CircleAvatar(child: Icon(Icons.person_outline)),
        title: Text(patients[i]['name']?.toString() ?? ''),
        subtitle: Text(patients[i]['phone']?.toString() ?? ''),
        trailing: const Icon(Icons.chevron_left),
        onTap: () => openPatient(patients[i]),
      )),
    )),
  ]);

  Future<void> cancelAppointment(Map<String, dynamic> item) async {
    if (api == null || item['status'] == 'cancelled') return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('إلغاء موعد تجريبي'),
        content: const Text('هل تريد إلغاء الموعد؟ يمكنك حجز نفس الفترة بعد الإلغاء.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext,false),
            child: const Text('رجوع')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext,true),
            child: const Text('تأكيد الإلغاء')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await api!.call('POST','/api/v1/appointments/' + item['id'].toString() + '/cancel');
      if (mounted) {
        message('تم إلغاء الموعد');
        await refresh();
      }
    } catch (_) {
      if (mounted) message('تعذر إلغاء الموعد. أعد المحاولة بعد التحقق من الاتصال.');
    }
  }

  Future<void> advanceAppointment(Map<String, dynamic> item, String action) async {
    if (api == null) return;
    if (action == 'check-out') {
      final approved = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('إنهاء الموعد'),
          content: const Text('هل انتهى الموعد؟ يجب توثيق الجلسة الطبية بصورة مستقلة في ملف المريض.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('رجوع')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('تأكيد')),
          ],
        ),
      );
      if (approved != true || !mounted) return;
    }
    try {
      await api!.call('POST', '/api/v1/appointments/' +
          item['id'].toString() + '/' + action);
      if (mounted) {
        message(action == 'check-in' ? 'تم تسجيل وصول المريض' : 'تم إنهاء الموعد');
        await refresh();
      }
    } catch (exception) {
      if (mounted) message('تعذر تحديث حالة الموعد: ' + exception.toString());
    }
  }

  Future<void> showInvoiceDetails(Map<String, dynamic> item) async {
    if (api == null) return;
    try {
      final details = await api!.call('GET', '/api/v1/invoices/' + item['id'].toString());
      if (!mounted) return;
      final payments = (details['payments'] as List<dynamic>?) ?? <dynamic>[];
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('تفاصيل الفاتورة التجريبية'),
          content: SizedBox(
            width: 390,
            child: SingleChildScrollView(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('الإجمالي: ${details['totalMru']} MRU'),
                Text('المدفوع: ${details['paidMru']} MRU'),
                Text('المتبقي: ${details['balanceMru']} MRU'),
                const Divider(),
                const Text('الدفعات المسجلة'),
                if (payments.isEmpty) const Text('لا توجد دفعات'),
                ...payments.map((payment) => Text(
                  '${payment['amountMru']} MRU · ${payment['method']}',
                )),
              ],
            )),
          ),
          actions: [TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('إغلاق'),
          )],
        ),
      );
    } catch (exception) {
      if (mounted) message('تعذر تحميل تفاصيل الفاتورة: ' + exception.toString());
    }
  }

  Widget appointmentsPage() => Column(children: [
    sectionHeader('المواعيد', appointments.length.toString() + ' موعد',
      role == 'owner' || role == 'dentist' || role == 'reception' ? newAppointment : null),
    if (role == 'owner') Align(
      alignment: Alignment.centerRight,
      child: OutlinedButton.icon(
        onPressed: addDentalChair,
        icon: const Icon(Icons.chair_outlined),
        label: const Text('إضافة كرسي علاج'),
      ),
    ),
    const SizedBox(height: 12),
    Expanded(child: appointments.isEmpty
      ? const Center(child: Text('لا توجد مواعيد'))
      : ListView.builder(
        itemCount: appointments.length,
        itemBuilder: (context, i) {
          final appointment = appointments[i];
          final status = appointment['status']?.toString() ?? 'scheduled';
          final scheduled = status == 'scheduled';
          final arrived = status == 'checked_in';
          final canBook = role == 'owner' || role == 'dentist' || role == 'reception';
          final canComplete = role == 'owner' || role == 'dentist';
          final statusLabel = switch (status) {
            'scheduled' => 'مجدول',
            'checked_in' => 'وصل المريض',
            'completed' => 'مكتمل',
            'cancelled' => 'ملغى',
            _ => 'غير معروف',
          };
          return Card(child: ListTile(
            leading: Icon(status == 'cancelled' ? Icons.event_busy_outlined : Icons.calendar_month_outlined),
            title: Text(appointment['reason']?.toString() ?? 'موعد'),
            subtitle: Text(
              (appointment['startsAt']?.toString() ?? '') +
              (appointment['dentistName'] == null ? '' :
                ' · الطبيب: ' + appointment['dentistName'].toString()) +
              (appointment['chairName'] == null ? '' :
                ' · الكرسي: ' + appointment['chairName'].toString()) +
              ' · ' + statusLabel,
            ),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              if (scheduled && canBook) IconButton(
                icon: const Icon(Icons.how_to_reg_outlined),
                tooltip: 'تسجيل وصول المريض',
                onPressed: () => advanceAppointment(appointment, 'check-in'),
              ),
              if (arrived && canComplete) IconButton(
                icon: const Icon(Icons.task_alt_outlined),
                tooltip: 'إنهاء الموعد — مع توثيق الجلسة بصورة مستقلة',
                onPressed: () => advanceAppointment(appointment, 'check-out'),
              ),
              if (scheduled && canBook) IconButton(
                icon: const Icon(Icons.cancel_outlined),
                tooltip: 'إلغاء الموعد',
                onPressed: () => cancelAppointment(appointment),
              ),
            ]),
          ));
        },
      )),
  ]);

  Widget invoicesPage() => Column(children: [
    sectionHeader('الفواتير', invoices.length.toString() + ' فاتورة',
      role == 'owner' || role == 'accountant' || role == 'reception' ? newInvoice : null),
    const SizedBox(height: 12),
    Expanded(child: invoices.isEmpty ? const Center(child: Text('لا توجد فواتير')) : ListView.builder(
      itemCount: invoices.length,
      itemBuilder: (context, i) => Card(child: ListTile(
        leading: const Icon(Icons.receipt_long_outlined),
        title: Text(invoices[i]['description']?.toString() ?? 'فاتورة'),
        onTap: () => showInvoiceDetails(invoices[i]),
        subtitle: Text(
          'الإجمالي: ' + invoices[i]['totalMru'].toString() + ' MRU\n' +
          'المدفوع: ' + invoices[i]['paidMru'].toString() + ' MRU\n' +
          'المتبقي: ' + balance(invoices[i]).toStringAsFixed(2) + ' MRU',
        ),
        trailing: balance(invoices[i]) > 0
          ? IconButton(
              tooltip: 'تحصيل دفعة',
              icon: const Icon(Icons.payments_outlined),
              onPressed: () => recordPayment(invoices[i]),
            )
          : const Icon(Icons.check_circle_outline, color: Colors.green),
      )),
    )),
  ]);

  Widget homePage() {
    if (role == 'platform_admin') {
      return Scaffold(
        appBar: AppBar(
          title: const Text('إدارة المنصة — مدير النظام'),
          actions: [IconButton(onPressed: logout, tooltip: 'خروج', icon: const Icon(Icons.logout))],
        ),
        body: Column(children: [
          Container(
            color: const Color(0xFFFFF3DD),
            padding: const EdgeInsets.all(10),
            width: double.infinity,
            child: const Text('صلاحية منصة منفصلة — تعرض بيانات العيادات التشغيلية فقط ولا تعرض أي بيانات طبية.', style: TextStyle(fontSize: 12)),
          ),
          Expanded(child: PlatformAdminPage(api: api!)),
        ]),
      );
    }
    final clinical = role == 'owner' || role == 'dentist' || role == 'assistant';
    final names = ['الرئيسية', 'المرضى', 'المواعيد', 'الفواتير',
      if (clinical) 'المختبر'];
    final symbols = [Icons.dashboard_outlined, Icons.people_outline,
      Icons.calendar_month_outlined, Icons.receipt_outlined,
      if (clinical) Icons.science_outlined];
    final wide = MediaQuery.sizeOf(context).width >= 860;
    final pages = [dashboard(), patientsPage(), appointmentsPage(), invoicesPage(),
      if (clinical) LabCasesPage(api: api!, patients: patients, role: role)];
    return Scaffold(
      appBar: AppBar(
        title: const Text('عيادات الأسنان MR'),
        actions: [
          if (role == 'owner')
            Builder(builder: (navContext) => IconButton(
              tooltip: 'إدارة حسابات العيادة',
              icon: const Icon(Icons.manage_accounts_outlined),
              onPressed: () => Navigator.of(navContext).push(MaterialPageRoute(
                builder: (_) => ClinicStaffPage(api: api!),
              )),
            )),
          IconButton(onPressed: refresh, tooltip: 'تحديث', icon: const Icon(Icons.refresh)),
          IconButton(onPressed: logout, tooltip: 'خروج', icon: const Icon(Icons.logout)),
        ],
      ),
      body: Column(children: [
        Container(
          color: const Color(0xFFFFF3DD),
          padding: const EdgeInsets.all(10),
          width: double.infinity,
          child: const Text('نسخة هندسية فقط — تتطلب اتصالًا بالخادم — لا تستخدم ملفات مرضى حقيقية', style: TextStyle(fontSize: 12)),
        ),
        Expanded(child: Row(children: [
          if (wide) NavigationRail(
            extended: MediaQuery.sizeOf(context).width >= 1050,
            selectedIndex: selected,
            onDestinationSelected: (value) => setState(() => selected = value),
            destinations: List.generate(names.length, (i) => NavigationRailDestination(
              icon: Icon(symbols[i]), label: Text(names[i]),
            )),
          ),
          Expanded(child: Padding(
            padding: const EdgeInsets.all(16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1100),
              child: pages[selected],
            ),
          )),
        ])),
      ]),
      bottomNavigationBar: wide ? null : NavigationBar(
        selectedIndex: selected,
        onDestinationSelected: (value) => setState(() => selected = value),
        destinations: List.generate(names.length, (i) => NavigationDestination(icon: Icon(symbols[i]), label: names[i])),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'منصة عيادات الأسنان',
    scaffoldMessengerKey: messenger,
    navigatorKey: appNavigator,
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF087C78)),
      scaffoldBackgroundColor: const Color(0xFFF6F8FA),
      inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
    ),
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: api == null ? loginPage() : homePage(),
    ),
  );
}
), '');
      if (!DentalSessionStore.isAllowedApiBaseUrl(baseUrl)) {
        throw const FormatException('عنوان الخادم غير آمن. استخدم HTTPS؛ HTTP مسموح فقط لعناوين localhost أثناء التطوير.');
      }
      final client = DentalApi(baseUrl);
      final result = await client.call('POST', platformLogin
          ? '/api/v1/platform/auth/login' : '/api/v1/auth/login', {
        'email': email.text.trim(), 'password': password.text,
      });
      final token = result['accessToken'] as String;
      client.accessToken = token;
      client.onUnauthorized = () => unawaited(logout());
      final me = await client.call('GET', '/api/v1/me');
      await widget.sessionStore.save(
        apiBaseUrl: client.baseUrl,
        accessToken: token,
      );
      if (!mounted) return;
      setState(() {
        api = client;
        role = result['role'] as String;
        userName = me['name'] as String;
        password.clear();
      });
      await refresh();
    } catch (exception) {
      if (mounted) setState(() { error = exception.toString(); });
    } finally {
      if (mounted) setState(() { loading = false; });
    }
  }

  Future<void> refresh() async {
    if (api == null || role == 'platform_admin') return;
    try {
      final p = role == 'accountant'
          ? <Map<String, dynamic>>[]
          : await api!.list('/api/v1/patients');
      final a = role == 'assistant' || role == 'accountant'
          ? <Map<String, dynamic>>[]
          : await api!.list('/api/v1/appointments');
      final i = role == 'owner' || role == 'reception' || role == 'accountant'
          ? await api!.list('/api/v1/invoices')
          : <Map<String, dynamic>>[];
      if (mounted) setState(() { patients = p; appointments = a; invoices = i; });
    } catch (exception) {
      message('خطأ الاتصال: ' + exception.toString());
    }
  }

  void message(String text) {
    if (mounted) messenger.currentState?.showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> logout() async {
    if (!mounted) return;
    api?.accessToken = null;
    appNavigator.currentState?.popUntil((route) => route.isFirst);
    setState(() {
      api = null;
      role = '';
      userName = '';
      platformLogin = false;
      patients = [];
      appointments = [];
      invoices = [];
      selected = 0;
    });
    try {
      await widget.sessionStore.clear();
    } catch (_) {
      if (mounted) {
        message('تعذر حذف الجلسة من التخزين الآمن. أعد المحاولة قبل تسليم الجهاز.');
      }
    }
  }

  Future<void> addPatient() async {
    final name = TextEditingController();
    final phone = TextEditingController();
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('تسجيل مريض'),
        content: SizedBox(width: 390, child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: name, decoration: const InputDecoration(labelText: 'اسم المريض')),
            const SizedBox(height: 12),
            TextField(controller: phone, decoration: const InputDecoration(labelText: 'رقم الهاتف')),
          ],
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, {'name': name.text, 'phone': phone.text}), child: const Text('حفظ')),
        ],
      ),
    );
    if (result == null) return;
    if (result['name']!.trim().isEmpty) {
      message('اسم المريض مطلوب');
      return;
    }
    try {
      await api!.call('POST', '/api/v1/patients', {
        'operationId': newOperationId(),
        'name': result['name'],
        'phone': result['phone'],
      });
      message('تم تسجيل المريض التجريبي');
      await refresh();
    } catch (exception) {
      message('لم يتم الحفظ: ' + exception.toString());
    } finally {
      name.dispose();
      phone.dispose();
    }
  }

  Future<void> openPatient(Map<String, dynamic> patient) async {
    try {
      final visits = role == 'reception'
          ? <Map<String, dynamic>>[]
          : await api!.list('/api/v1/patients/' + patient['id'].toString() + '/visits');
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (context) => SafeArea(child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .7,
          child: Padding(padding: const EdgeInsets.all(20), child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(patient['name'].toString(), style: Theme.of(context).textTheme.headlineSmall),
              Text('الهاتف: ' + (patient['phone']?.toString() ?? '')),
              const SizedBox(height: 8),
              if (role == 'owner' || role == 'dentist' || role == 'assistant')
                OutlinedButton.icon(
                  icon: const Icon(Icons.health_and_safety_outlined),
                  label: const Text('الحساسية والأمراض والأدوية'),
                  onPressed: () {
                    Navigator.pop(context);
                    appNavigator.currentState?.push(MaterialPageRoute(
                      builder: (_) => MedicalAlertsPage(
                        api: api!,
                        patientId: patient['id'].toString(),
                        patientName: patient['name'].toString(),
                        canWrite: role == 'owner' || role == 'dentist',
                      ),
                    ));
                  },
                ),
              if (role == 'owner' || role == 'dentist' || role == 'assistant')
                OutlinedButton.icon(
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('مختبر صور الأسنان — بيانات اصطناعية فقط'),
                  onPressed: () {
                    Navigator.pop(context);
                    appNavigator.currentState?.push(MaterialPageRoute(
                      builder: (_) => SyntheticImagesPage(
                        api: api!,
                        patientId: patient['id'].toString(),
                        patientName: patient['name'].toString(),
                        canWrite: role == 'owner' || role == 'dentist',
                      ),
                    ));
                  },
                ),
              OutlinedButton.icon(
                icon: const Icon(Icons.grid_view),
                label: const Text('مخطط الأسنان وخطة العلاج'),
                onPressed: () {
                  Navigator.pop(context);
                  appNavigator.currentState?.push(MaterialPageRoute(
                    builder: (_) => OdontogramPage(
                      api: api!,
                      patientId: patient['id'].toString(),
                      patientName: patient['name'].toString(),
                      canWrite: role == 'owner' || role == 'dentist',
                    ),
                  ));
                },
              ),
              const SizedBox(height: 16),
              Row(children: [
                const Expanded(child: Text('الجلسات العلاجية')),
                if (role == 'dentist' || role == 'owner')
                  FilledButton.icon(
                    onPressed: () { Navigator.pop(context); addVisit(patient); },
                    icon: const Icon(Icons.add),
                    label: const Text('جلسة جديدة'),
                  ),
              ]),
              const Divider(),
              Expanded(child: visits.isEmpty
                  ? const Center(child: Text('لا توجد جلسات متاحة'))
                  : ListView.builder(
                      itemCount: visits.length,
                      itemBuilder: (context, index) {
                        final item = visits[index];
                        return ListTile(
                          leading: const Icon(Icons.medical_information_outlined),
                          title: Text(item['clinicalNote']?.toString() ?? ''),
                          subtitle: Text('رقم السن: ' + (item['toothFdi']?.toString() ?? '-')),
                        );
                      },
                    )),
            ],
          ))),
        ),
      );
    } catch (exception) {
      message('تعذر قراءة الملف: ' + exception.toString());
    }
  }

  Future<void> addVisit(Map<String, dynamic> patient) async {
    final tooth = TextEditingController();
    final note = TextEditingController();
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('تسجيل جلسة أسنان'),
        content: SizedBox(width: 390, child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: tooth, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'رقم السن FDI (مثل 36)')),
            const SizedBox(height: 12),
            TextField(controller: note, maxLines: 4, decoration: const InputDecoration(labelText: 'ملاحظة طبية تجريبية')),
          ],
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, {'tooth': tooth.text, 'note': note.text}), child: const Text('حفظ')),
        ],
      ),
    );
    if (result == null) return;
    final number = int.tryParse(result['tooth']!);
    if (result['note']!.trim().isEmpty || (result['tooth']!.isNotEmpty && (number == null || !validFdiTooth(number)))) {
      message('الملاحظة أو رقم السن غير صالح');
      return;
    }
    try {
      await api!.call('POST', '/api/v1/visits', {
        'patientId': patient['id'],
        'toothFdi': number,
        'note': result['note'],
      });
      message('حُفظت الجلسة التجريبية');
    } catch (exception) {
      message('تعذر حفظ الجلسة: ' + exception.toString());
    } finally {
      tooth.dispose();
      note.dispose();
    }
  }


  Future<void> newAppointment() async {
    if (api == null) return;
    if (patients.isEmpty) {
      message('سجّل مريضًا أولًا قبل الحجز.');
      return;
    }
    try {
      final ok = await ClinicWorkflowDialogs.appointment(context, api!, patients);
      if (ok) { message('تم حفظ الموعد'); await refresh(); }
    } catch (exception) {
      message('تعذر تحميل موارد الحجز: ' + exception.toString());
    }
  }

  Future<void> addDentalChair() async {
    if (api == null || role != 'owner') return;
    final controller = TextEditingController();
    try {
      final name = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('إضافة كرسي علاج للعيادة'),
          content: TextField(
            controller: controller, maxLength: 80,
            decoration: const InputDecoration(labelText: 'اسم الكرسي مثل: كرسي 1'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext),
              child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
              child: const Text('إضافة')),
          ],
        ),
      );
      if (name == null || name.isEmpty) return;
      await api!.call('POST', '/api/v1/scheduling/chairs', {'name': name});
      message('تمت إضافة كرسي العلاج التجريبي.');
    } catch (exception) {
      message('تعذر إضافة الكرسي: ' + exception.toString());
    } finally {
      controller.dispose();
    }
  }

  Future<void> newInvoice() async {
    if (api == null) return;
    try {
      // Billing receives only an authorized ID/name directory, not medical notes.
      final options = await api!.list('/api/v1/billing/patient-options');
      if (!mounted) return;
      if (options.isEmpty) {
        message('لا يوجد مرضى مسجلون في العيادة.');
        return;
      }
      final ok = await ClinicWorkflowDialogs.invoice(context, api!, options);
      if (ok) { message('تم حفظ الفاتورة'); await refresh(); }
    } catch (_) {
      message('تعذر تحميل قائمة مرضى العيادة للمحاسبة.');
    }
  }

  Future<void> recordPayment(Map<String, dynamic> invoice) async {
    if (api == null) return;
    final ok = await ClinicWorkflowDialogs.payment(context, api!, invoice);
    if (ok) { message('تم تسجيل الدفعة'); await refresh(); }
  }

  double balance(Map<String, dynamic> invoice) {
    final total = (invoice['totalMru'] as num?)?.toDouble() ?? 0;
    final paid = (invoice['paidMru'] as num?)?.toDouble() ?? 0;
    return total - paid;
  }

  Widget loginPage() => Scaffold(
    body: Center(child: SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Card(child: Padding(padding: const EdgeInsets.all(28), child: Semantics(container: true, explicitChildNodes: true, child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircleAvatar(radius: 34, child: Icon(Icons.medical_services_outlined, size: 34)),
            const SizedBox(height: 16),
            Semantics(container: true, label: 'منصة عيادات الأسنان', child: Text('منصة عيادات الأسنان', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall)),
            const SizedBox(height: 8),
            const Text('موريتانيا • تطبيق تجريبي للكمبيوتر والهاتف'),
            const SizedBox(height: 16),
            Semantics(container: true, label: '⚠️ يمنع إدخال بيانات مرضى حقيقية في هذه النسخة.', child: const Text('⚠️ يمنع إدخال بيانات مرضى حقيقية في هذه النسخة.', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF9A4A00)))),
            const SizedBox(height: 22),
            TextField(controller: address, decoration: const InputDecoration(labelText: 'عنوان الخادم')),
            const SizedBox(height: 12),
            TextField(controller: email, decoration: const InputDecoration(labelText: 'البريد الإلكتروني')),
            const SizedBox(height: 12),
            TextField(controller: password, obscureText: true, decoration: const InputDecoration(labelText: 'كلمة المرور')),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: platformLogin,
              onChanged: loading ? null : (value) => setState(() { platformLogin = value; error = null; }),
              title: const Text('الدخول كمدير المنصة'),
              subtitle: const Text('إدارة العيادات فقط — دون الوصول إلى ملفات المرضى'),
            ),
            const SizedBox(height: 8),
            if (error != null) Semantics(container: true, label: error!.startsWith('تعذر استعادة الجلسة المحفوظة') ? 'تعذر استعادة الجلسة المحفوظة' : error!, child: Text(error!, style: const TextStyle(color: Colors.red))),
            SizedBox(width: double.infinity, child: FilledButton.icon(
              onPressed: loading ? null : login,
              icon: const Icon(Icons.login),
              label: Text(loading ? 'اتصال...' : 'تسجيل الدخول'),
            )),
            const SizedBox(height: 10),
            Builder(builder: (routeContext) => OutlinedButton.icon(
              icon: const Icon(Icons.storage_outlined),
              onPressed: () => Navigator.of(routeContext).push(MaterialPageRoute(
                builder: (_) => const OfflineDemoPage(),
              )),
              label: const Text('تجربة التخزين دون إنترنت — بيانات FAKE'),
            )),
          ],
        )))),
      ),
    )),
  );

  Widget sectionHeader(String title, String detail, VoidCallback? onCreate) => Row(children: [
    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: Theme.of(context).textTheme.headlineSmall),
      Text(detail, style: Theme.of(context).textTheme.bodySmall),
    ])),
    if (onCreate != null) FilledButton.icon(
      onPressed: onCreate,
      icon: const Icon(Icons.add),
      label: const Text('إضافة'),
    ),
  ]);

  Widget dashboard() => ListView(children: [
    Text('مرحبًا، ' + userName, style: Theme.of(context).textTheme.headlineMedium),
    const SizedBox(height: 8),
    Text('صلاحية الحساب: ' + role),
    const SizedBox(height: 20),
    ...[
      ('المرضى المسجلون', patients.length, Icons.people_outline),
      ('المواعيد', appointments.length, Icons.event_available_outlined),
      ('الفواتير', invoices.length, Icons.receipt_long_outlined),
    ].map((item) => Card(child: ListTile(
      contentPadding: const EdgeInsets.all(18),
      leading: Icon(item.$3, size: 30),
      title: Text(item.$1),
      trailing: Text(item.$2.toString(), style: Theme.of(context).textTheme.headlineSmall),
    ))),
    const Card(child: Padding(
      padding: EdgeInsets.all(18),
      child: Text('لا تزال المزامنة دون إنترنت وتبادل الملفات الطبية غير منفذين. كل البيانات هنا يجب أن تكون افتراضية.'),
    )),
  ]);

  Widget patientsPage() => Column(children: [
    sectionHeader('المرضى', patients.length.toString() + ' ملف',
      role == 'owner' || role == 'dentist' || role == 'reception' ? addPatient : null),
    const SizedBox(height: 12),
    Expanded(child: patients.isEmpty ? const Center(child: Text('لا توجد ملفات مرضى تجريبية')) : ListView.builder(
      itemCount: patients.length,
      itemBuilder: (context, i) => Card(child: ListTile(
        leading: const CircleAvatar(child: Icon(Icons.person_outline)),
        title: Text(patients[i]['name']?.toString() ?? ''),
        subtitle: Text(patients[i]['phone']?.toString() ?? ''),
        trailing: const Icon(Icons.chevron_left),
        onTap: () => openPatient(patients[i]),
      )),
    )),
  ]);

  Future<void> cancelAppointment(Map<String, dynamic> item) async {
    if (api == null || item['status'] == 'cancelled') return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('إلغاء موعد تجريبي'),
        content: const Text('هل تريد إلغاء الموعد؟ يمكنك حجز نفس الفترة بعد الإلغاء.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext,false),
            child: const Text('رجوع')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext,true),
            child: const Text('تأكيد الإلغاء')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await api!.call('POST','/api/v1/appointments/' + item['id'].toString() + '/cancel');
      if (mounted) {
        message('تم إلغاء الموعد');
        await refresh();
      }
    } catch (_) {
      if (mounted) message('تعذر إلغاء الموعد. أعد المحاولة بعد التحقق من الاتصال.');
    }
  }

  Future<void> advanceAppointment(Map<String, dynamic> item, String action) async {
    if (api == null) return;
    if (action == 'check-out') {
      final approved = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('إنهاء الموعد'),
          content: const Text('هل انتهى الموعد؟ يجب توثيق الجلسة الطبية بصورة مستقلة في ملف المريض.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('رجوع')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('تأكيد')),
          ],
        ),
      );
      if (approved != true || !mounted) return;
    }
    try {
      await api!.call('POST', '/api/v1/appointments/' +
          item['id'].toString() + '/' + action);
      if (mounted) {
        message(action == 'check-in' ? 'تم تسجيل وصول المريض' : 'تم إنهاء الموعد');
        await refresh();
      }
    } catch (exception) {
      if (mounted) message('تعذر تحديث حالة الموعد: ' + exception.toString());
    }
  }

  Future<void> showInvoiceDetails(Map<String, dynamic> item) async {
    if (api == null) return;
    try {
      final details = await api!.call('GET', '/api/v1/invoices/' + item['id'].toString());
      if (!mounted) return;
      final payments = (details['payments'] as List<dynamic>?) ?? <dynamic>[];
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('تفاصيل الفاتورة التجريبية'),
          content: SizedBox(
            width: 390,
            child: SingleChildScrollView(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('الإجمالي: ${details['totalMru']} MRU'),
                Text('المدفوع: ${details['paidMru']} MRU'),
                Text('المتبقي: ${details['balanceMru']} MRU'),
                const Divider(),
                const Text('الدفعات المسجلة'),
                if (payments.isEmpty) const Text('لا توجد دفعات'),
                ...payments.map((payment) => Text(
                  '${payment['amountMru']} MRU · ${payment['method']}',
                )),
              ],
            )),
          ),
          actions: [TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('إغلاق'),
          )],
        ),
      );
    } catch (exception) {
      if (mounted) message('تعذر تحميل تفاصيل الفاتورة: ' + exception.toString());
    }
  }

  Widget appointmentsPage() => Column(children: [
    sectionHeader('المواعيد', appointments.length.toString() + ' موعد',
      role == 'owner' || role == 'dentist' || role == 'reception' ? newAppointment : null),
    if (role == 'owner') Align(
      alignment: Alignment.centerRight,
      child: OutlinedButton.icon(
        onPressed: addDentalChair,
        icon: const Icon(Icons.chair_outlined),
        label: const Text('إضافة كرسي علاج'),
      ),
    ),
    const SizedBox(height: 12),
    Expanded(child: appointments.isEmpty
      ? const Center(child: Text('لا توجد مواعيد'))
      : ListView.builder(
        itemCount: appointments.length,
        itemBuilder: (context, i) {
          final appointment = appointments[i];
          final status = appointment['status']?.toString() ?? 'scheduled';
          final scheduled = status == 'scheduled';
          final arrived = status == 'checked_in';
          final canBook = role == 'owner' || role == 'dentist' || role == 'reception';
          final canComplete = role == 'owner' || role == 'dentist';
          final statusLabel = switch (status) {
            'scheduled' => 'مجدول',
            'checked_in' => 'وصل المريض',
            'completed' => 'مكتمل',
            'cancelled' => 'ملغى',
            _ => 'غير معروف',
          };
          return Card(child: ListTile(
            leading: Icon(status == 'cancelled' ? Icons.event_busy_outlined : Icons.calendar_month_outlined),
            title: Text(appointment['reason']?.toString() ?? 'موعد'),
            subtitle: Text(
              (appointment['startsAt']?.toString() ?? '') +
              (appointment['dentistName'] == null ? '' :
                ' · الطبيب: ' + appointment['dentistName'].toString()) +
              (appointment['chairName'] == null ? '' :
                ' · الكرسي: ' + appointment['chairName'].toString()) +
              ' · ' + statusLabel,
            ),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              if (scheduled && canBook) IconButton(
                icon: const Icon(Icons.how_to_reg_outlined),
                tooltip: 'تسجيل وصول المريض',
                onPressed: () => advanceAppointment(appointment, 'check-in'),
              ),
              if (arrived && canComplete) IconButton(
                icon: const Icon(Icons.task_alt_outlined),
                tooltip: 'إنهاء الموعد — مع توثيق الجلسة بصورة مستقلة',
                onPressed: () => advanceAppointment(appointment, 'check-out'),
              ),
              if (scheduled && canBook) IconButton(
                icon: const Icon(Icons.cancel_outlined),
                tooltip: 'إلغاء الموعد',
                onPressed: () => cancelAppointment(appointment),
              ),
            ]),
          ));
        },
      )),
  ]);

  Widget invoicesPage() => Column(children: [
    sectionHeader('الفواتير', invoices.length.toString() + ' فاتورة',
      role == 'owner' || role == 'accountant' || role == 'reception' ? newInvoice : null),
    const SizedBox(height: 12),
    Expanded(child: invoices.isEmpty ? const Center(child: Text('لا توجد فواتير')) : ListView.builder(
      itemCount: invoices.length,
      itemBuilder: (context, i) => Card(child: ListTile(
        leading: const Icon(Icons.receipt_long_outlined),
        title: Text(invoices[i]['description']?.toString() ?? 'فاتورة'),
        onTap: () => showInvoiceDetails(invoices[i]),
        subtitle: Text(
          'الإجمالي: ' + invoices[i]['totalMru'].toString() + ' MRU\n' +
          'المدفوع: ' + invoices[i]['paidMru'].toString() + ' MRU\n' +
          'المتبقي: ' + balance(invoices[i]).toStringAsFixed(2) + ' MRU',
        ),
        trailing: balance(invoices[i]) > 0
          ? IconButton(
              tooltip: 'تحصيل دفعة',
              icon: const Icon(Icons.payments_outlined),
              onPressed: () => recordPayment(invoices[i]),
            )
          : const Icon(Icons.check_circle_outline, color: Colors.green),
      )),
    )),
  ]);

  Widget homePage() {
    if (role == 'platform_admin') {
      return Scaffold(
        appBar: AppBar(
          title: const Text('إدارة المنصة — مدير النظام'),
          actions: [IconButton(onPressed: logout, tooltip: 'خروج', icon: const Icon(Icons.logout))],
        ),
        body: Column(children: [
          Container(
            color: const Color(0xFFFFF3DD),
            padding: const EdgeInsets.all(10),
            width: double.infinity,
            child: const Text('صلاحية منصة منفصلة — تعرض بيانات العيادات التشغيلية فقط ولا تعرض أي بيانات طبية.', style: TextStyle(fontSize: 12)),
          ),
          Expanded(child: PlatformAdminPage(api: api!)),
        ]),
      );
    }
    final clinical = role == 'owner' || role == 'dentist' || role == 'assistant';
    final names = ['الرئيسية', 'المرضى', 'المواعيد', 'الفواتير',
      if (clinical) 'المختبر'];
    final symbols = [Icons.dashboard_outlined, Icons.people_outline,
      Icons.calendar_month_outlined, Icons.receipt_outlined,
      if (clinical) Icons.science_outlined];
    final wide = MediaQuery.sizeOf(context).width >= 860;
    final pages = [dashboard(), patientsPage(), appointmentsPage(), invoicesPage(),
      if (clinical) LabCasesPage(api: api!, patients: patients, role: role)];
    return Scaffold(
      appBar: AppBar(
        title: const Text('عيادات الأسنان MR'),
        actions: [
          if (role == 'owner')
            Builder(builder: (navContext) => IconButton(
              tooltip: 'إدارة حسابات العيادة',
              icon: const Icon(Icons.manage_accounts_outlined),
              onPressed: () => Navigator.of(navContext).push(MaterialPageRoute(
                builder: (_) => ClinicStaffPage(api: api!),
              )),
            )),
          IconButton(onPressed: refresh, tooltip: 'تحديث', icon: const Icon(Icons.refresh)),
          IconButton(onPressed: logout, tooltip: 'خروج', icon: const Icon(Icons.logout)),
        ],
      ),
      body: Column(children: [
        Container(
          color: const Color(0xFFFFF3DD),
          padding: const EdgeInsets.all(10),
          width: double.infinity,
          child: const Text('نسخة هندسية فقط — تتطلب اتصالًا بالخادم — لا تستخدم ملفات مرضى حقيقية', style: TextStyle(fontSize: 12)),
        ),
        Expanded(child: Row(children: [
          if (wide) NavigationRail(
            extended: MediaQuery.sizeOf(context).width >= 1050,
            selectedIndex: selected,
            onDestinationSelected: (value) => setState(() => selected = value),
            destinations: List.generate(names.length, (i) => NavigationRailDestination(
              icon: Icon(symbols[i]), label: Text(names[i]),
            )),
          ),
          Expanded(child: Padding(
            padding: const EdgeInsets.all(16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1100),
              child: pages[selected],
            ),
          )),
        ])),
      ]),
      bottomNavigationBar: wide ? null : NavigationBar(
        selectedIndex: selected,
        onDestinationSelected: (value) => setState(() => selected = value),
        destinations: List.generate(names.length, (i) => NavigationDestination(icon: Icon(symbols[i]), label: names[i])),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'منصة عيادات الأسنان',
    scaffoldMessengerKey: messenger,
    navigatorKey: appNavigator,
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF087C78)),
      scaffoldBackgroundColor: const Color(0xFFF6F8FA),
      inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
    ),
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: api == null ? loginPage() : homePage(),
    ),
  );
}
