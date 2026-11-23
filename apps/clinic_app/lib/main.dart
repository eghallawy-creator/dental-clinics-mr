import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:path_provider/path_provider.dart';
import 'clinical_device_key_vault.dart';
import 'clinical_sync_session.dart';
import 'sync_conflicts_page.dart';
import 'trusted_devices_page.dart';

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

class _DentalAppState extends State<DentalApp> with WidgetsBindingObserver {
  final messenger = GlobalKey<ScaffoldMessengerState>();
  final appNavigator = GlobalKey<NavigatorState>();
  BuildContext get uiContext => appNavigator.currentContext ?? context;
  final address = TextEditingController(text: const String.fromEnvironment(
    'API_BASE_URL', defaultValue: 'http://127.0.0.1:5000',
  ));
  final email = TextEditingController();
  final password = TextEditingController();
  DentalApi? api;
  ClinicalSyncSession? clinicalSession;
  static const _powerSyncEndpoint = String.fromEnvironment('POWER_SYNC_ENDPOINT', defaultValue: '');
  String userName = '';
  String role = '';
  String? error;
  bool loading = false;
  bool platformLogin = false;
  int selected = 0;
  Locale locale = const Locale('ar');
  String l(String arabic, String french) => locale.languageCode == 'fr' ? french : arabic;
  List<Map<String, dynamic>> patients = [];
  List<Map<String, dynamic>> appointments = [];
  List<Map<String, dynamic>> invoices = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _restoreSession();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_resumeClinicalSession());
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      final session = clinicalSession;
      if (session != null) unawaited(session.pauseSync());
    }
  }

  Future<void> _resumeClinicalSession() async {
    final session = clinicalSession;
    if (session == null || !session.isDatabaseOpen) return;
    if (session.isOnlineSyncEnabled) {
      try {
        await session.resumeOnlineSync();
        await refresh();
      } catch (exception) {
        try {
          await session.pauseSync();
        } catch (_) {}
        try {
          await session.leaseManager.verifyStoredLease();
        } catch (_) {
          await logout();
          return;
        }
        if (!await session.isOfflineReady) {
          message('المزامنة الأولية لم تكتمل بعد؛ يلزم الاتصال بالخادم قبل تفعيل العمل دون اتصال.');
          return;
        }
        if (await _refreshLocal()) {
          message('عاد التطبيق دون اتصال؛ يستمر العمل المحلي ضمن مدة التصريح.');
        } else {
          await logout();
        }
      }
    } else if (!await _refreshLocal()) {
      await logout();
    }
  }

  Future<String> _clinicalDatabasePath(String scope) async {
    final directory = await getApplicationSupportDirectory();
    return '${directory.path}${Platform.pathSeparator}clinical-$scope.sqlite';
  }

  Future<ClinicalDeviceKeyVault> _clinicalKeyVault({
    required String userId,
    required String clinicId,
    required String currentRole,
  }) async {
    final scope = await ClinicalDeviceKeyVault.scopeFor(
      clinicId: clinicId,
      userId: userId,
      role: currentRole,
    );
    return ClinicalDeviceKeyVault(
      const FlutterClinicalDeviceSecretStore(),
      scope: scope,
    );
  }

  Future<ClinicalSyncSession?> _startOnlineClinicalSession(
    DentalApi client,
    Map<String, dynamic> me,
  ) async {
    if (_powerSyncEndpoint.trim().isEmpty || me['role'] == 'platform_admin') {
      return null;
    }
    final userId = me['id']?.toString();
    final clinicId = me['clinicId']?.toString();
    final currentRole = me['role']?.toString();
    if (userId == null || clinicId == null || currentRole == null) {
      throw StateError('The authenticated clinic identity is incomplete.');
    }
    final vault = await _clinicalKeyVault(
      userId: userId,
      clinicId: clinicId,
      currentRole: currentRole,
    );
    final scope = await ClinicalDeviceKeyVault.scopeFor(
      clinicId: clinicId,
      userId: userId,
      role: currentRole,
    );
    final path = await _clinicalDatabasePath(scope);
    final session = await ClinicalSyncSession.startOnline(
      databasePath: path,
      api: client,
      keyVault: vault,
      userId: userId,
      clinicId: clinicId,
      role: currentRole,
      deviceName: '${defaultTargetPlatform.name} clinic app',
      powerSyncEndpoint: _powerSyncEndpoint.trim(),
    );
    clinicalSession = session;
    try {
      await session.resumeOnlineSync();
      return session;
    } catch (_) {
      if (identical(clinicalSession, session)) clinicalSession = null;
      await session.close();
      rethrow;
    }
  }

  Future<ClinicalSyncSession?> _startOfflineClinicalSession(
    DentalApi client,
    DentalSession saved,
  ) async {
    if (_powerSyncEndpoint.trim().isEmpty ||
        saved.userId == null ||
        saved.clinicId == null ||
        saved.role == null ||
        saved.role == 'platform_admin') {
      return null;
    }
    final vault = await _clinicalKeyVault(
      userId: saved.userId!,
      clinicId: saved.clinicId!,
      currentRole: saved.role!,
    );
    final scope = await ClinicalDeviceKeyVault.scopeFor(
      clinicId: saved.clinicId!,
      userId: saved.userId!,
      role: saved.role!,
    );
    final path = await _clinicalDatabasePath(scope);
    final session = await ClinicalSyncSession.startOffline(
      databasePath: path,
      api: client,
      keyVault: vault,
      userId: saved.userId!,
      clinicId: saved.clinicId!,
      role: saved.role!,
    );
    clinicalSession = session;
    return session;
  }

  Future<bool> _refreshLocal() async {
    final session = clinicalSession;
    if (session == null || !session.isDatabaseOpen) return false;
    if (!await session.isOfflineReady) {
      message('لم تكتمل المزامنة الأولية؛ لا يمكن فتح البيانات محلياً بعد.');
      return false;
    }
    try {
      await session.leaseManager.verifyStoredLease();
      final database = session.database.database;
      final p = await database.getAll(
        'SELECT id, name, phone, version FROM patients ORDER BY name',
      );
      final a = role == 'assistant' || role == 'accountant'
          ? <Map<String, dynamic>>[]
          : await database.getAll(
              'SELECT id, patient_id AS patientId, dentist_id AS dentistId, '
              'chair_id AS chairId, starts_at AS startsAt, ends_at AS endsAt, '
              'reason, status FROM appointments ORDER BY starts_at',
            );
      final invoiceRows = role == 'owner' || role == 'reception' || role == 'accountant'
          ? await database.getAll(
              'SELECT id, patient_id AS patientId, total_mru AS totalMru, '
              'description FROM invoices',
            )
          : <Map<String, dynamic>>[];
      final paidByInvoice = <String, double>{};
      if (invoiceRows.isNotEmpty) {
        final paymentRows = await database.getAll(
          'SELECT invoice_id AS invoiceId, amount_mru AS amountMru FROM payments',
        );
        for (final payment in paymentRows) {
          final invoiceId = payment['invoiceId']?.toString();
          if (invoiceId == null) continue;
          paidByInvoice[invoiceId] = (paidByInvoice[invoiceId] ?? 0) +
              _displayAmount(payment['amountMru']);
        }
      }
      final localInvoices = invoiceRows.map((row) {
        final invoice = Map<String, dynamic>.from(row);
        invoice['paidMru'] = paidByInvoice[invoice['id'].toString()] ?? 0.0;
        return invoice;
      }).toList();
      if (mounted) {
        setState(() {
          patients = p.map((row) => Map<String, dynamic>.from(row)).toList();
          appointments = a.map((row) => Map<String, dynamic>.from(row)).toList();
          invoices = localInvoices;
        });
      }
      return true;
    } catch (exception) {
      message('انتهت صلاحية العمل دون اتصال أو تعذر فتح البيانات المحلية: $exception');
      await logout();
      return false;
    }
  }

  Future<void> _handleUnauthorized() async {
    final session = clinicalSession;
    if (session != null && session.isDatabaseOpen) {
      try {
        await session.leaseManager.verifyStoredLease();
        await session.pauseSync();
        if (await _refreshLocal()) {
          message('انتهت جلسة الخادم؛ تم الانتقال إلى البيانات المحلية المشفرة.');
          return;
        }
      } catch (_) {
        // An expired/revoked lease must not leave the clinical workspace open.
      }
    }
    await logout();
  }

  bool _canFallbackOffline(Object exception) {
    if (exception is DentalApiException) return exception.statusCode == 401;
    return exception is IOException || exception is TimeoutException;
  }

  Future<void> editPatient(Map<String, dynamic> patient) async {
    final name = TextEditingController(text: patient['name']?.toString() ?? '');
    final phone = TextEditingController(text: patient['phone']?.toString() ?? '');
    try {
      final result = await showDialog<Map<String, String>>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('تعديل بيانات المريض'),
          content: SizedBox(
            width: 390,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: name,
                  maxLength: 120,
                  decoration: const InputDecoration(labelText: 'اسم المريض'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: phone,
                  maxLength: 40,
                  decoration: const InputDecoration(labelText: 'رقم الهاتف'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, {
                'name': name.text.trim(),
                'phone': phone.text.trim(),
              }),
              child: const Text('حفظ'),
            ),
          ],
        ),
      );
      if (result == null) return;
      if (result['name']!.isEmpty || result['name']!.length > 120 ||
          result['phone']!.length > 40) {
        message('اسم المريض أو رقم الهاتف غير صالح.');
        return;
      }

      final session = clinicalSession;
      if (session != null && session.isDatabaseOpen &&
          await session.isOfflineReady) {
        final lease = await session.leaseManager.verifyStoredLease();
        if (!lease.canWritePatients) {
          message('التصريح المحلي لا يسمح بتعديل بيانات المرضى.');
          return;
        }
        final cached = await session.database.database.getAll(
          'SELECT id FROM patients WHERE id = ? LIMIT 1',
          [patient['id'].toString()],
        );
        if (cached.isNotEmpty) {
          await session.database.database.execute(
            'UPDATE patients SET name = ?, phone = ? WHERE id = ?',
            [
              result['name'],
              result['phone'].isEmpty ? null : result['phone'],
              patient['id'].toString(),
            ],
          );
          message('تم حفظ التعديل في قاعدة البيانات المشفرة؛ ستتم مزامنته عند توفر الاتصال.');
          await _refreshLocal();
          return;
        }
        if (!session.isOnlineSyncEnabled) {
          message('لا توجد نسخة محلية من هذا المريض لتعديلها دون اتصال.');
          return;
        }
      }

      try {
        await api!.call(
          'PUT',
          '/api/v1/patients/' + patient['id'].toString(),
          {
            'version': patient['version'] is int ? patient['version'] : 1,
            'name': result['name'],
            'phone': result['phone'].isEmpty ? null : result['phone'],
          },
        );
        message('تم تحديث بيانات المريض.');
        await refresh();
      } catch (exception) {
        if (_canFallbackOffline(exception) &&
            session != null && session.isDatabaseOpen &&
            await session.isOfflineReady) {
          final lease = await session.leaseManager.verifyStoredLease();
          final cached = await session.database.database.getAll(
            'SELECT id FROM patients WHERE id = ? LIMIT 1',
            [patient['id'].toString()],
          );
          if (lease.canWritePatients && cached.isNotEmpty) {
            await session.database.database.execute(
              'UPDATE patients SET name = ?, phone = ? WHERE id = ?',
              [
                result['name'],
                result['phone'].isEmpty ? null : result['phone'],
                patient['id'].toString(),
              ],
            );
            message('تم حفظ التعديل محلياً بصورة مشفرة؛ ستتم مزامنته عند عودة الاتصال.');
            await _refreshLocal();
            return;
          }
        }
        message('تعذر تحديث بيانات المريض: ' + exception.toString());
      }
    } finally {
      name.dispose();
      phone.dispose();
    }
  }

  Future<void> _restoreSession() async {
    try {
      final saved = await widget.sessionStore.read();
      if (saved == null || !mounted) return;
      address.text = saved.apiBaseUrl;
      final client = DentalApi(saved.apiBaseUrl)..accessToken = saved.accessToken;
      client.onAccessRevoked = () => unawaited(logout());

      Map<String, dynamic>? me;
      try {
        me = await client.call('GET', '/api/v1/me') as Map<String, dynamic>;
      } catch (onlineError) {
        if (!_canFallbackOffline(onlineError)) rethrow;
        final offline = await _startOfflineClinicalSession(client, saved);
        if (offline == null) rethrow;
        client.onUnauthorized = () => unawaited(_handleUnauthorized());
        if (!mounted) {
          await offline.close();
          return;
        }
        setState(() {
          api = client;
          role = saved.role!;
          userName = saved.userName ?? saved.userId ?? 'مستخدم';
        });
        await _refreshLocal();
        message('لا يوجد اتصال بالخادم؛ تم فتح النسخة المحلية ضمن مدة التصريح.');
        return;
      }

      final profile = me;
      if (profile == null) throw StateError('The server returned no clinic identity.');
      client.onUnauthorized = () => unawaited(_handleUnauthorized());
      client.onAccessRevoked = () => unawaited(logout());
      if (!mounted) return;
      setState(() {
        api = client;
        role = profile['role'] as String;
        userName = profile['name'] as String;
      });
      try {
        await _startOnlineClinicalSession(client, profile);
      } catch (syncError) {
        message('تعذر تشغيل المزامنة الطبية؛ يستمر العمل المتصل دون تخزين سريري محلي: $syncError');
      }
      await refresh();
    } catch (exception) {
      if (mounted) {
        setState(() {
          error = 'تعذر استعادة الجلسة أو التصريح المحلي: $exception';
        });
      }
    }
  }

  @override

  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final session = clinicalSession;
    if (session != null) unawaited(session.close());
    address.dispose();
    email.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> login() async {
    setState(() { loading = true; error = null; });
    try {
      final previousSession = clinicalSession;
      clinicalSession = null;
      if (previousSession != null) await previousSession.logout();

      final client = DentalApi(address.text.trim());
      final result = await client.call(
        'POST',
        platformLogin ? '/api/v1/platform/auth/login' : '/api/v1/auth/login',
        {
          'email': email.text.trim(),
          'password': password.text,
        },
      ) as Map<String, dynamic>;
      final token = result['accessToken'] as String;
      client.accessToken = token;
      final me = await client.call('GET', '/api/v1/me') as Map<String, dynamic>;
      final currentRole = me['role']?.toString() ?? result['role'] as String;
      await widget.sessionStore.save(
        apiBaseUrl: client.baseUrl,
        accessToken: token,
        userId: me['id']?.toString(),
        clinicId: me['clinicId']?.toString(),
        role: currentRole,
        userName: me['name']?.toString(),
      );
      client.onUnauthorized = () => unawaited(_handleUnauthorized());
      client.onAccessRevoked = () => unawaited(logout());
      if (!mounted) return;
      setState(() {
        api = client;
        role = currentRole;
        userName = me['name'] as String;
        password.clear();
      });
      try {
        await _startOnlineClinicalSession(client, me);
      } catch (syncError) {
        message('تم تسجيل الدخول، لكن تعذر تفعيل التخزين الطبي المحلي: $syncError');
      }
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
      if (!_canFallbackOffline(exception)) {
        message('رفض الخادم تحديث البيانات: ' + exception.toString());
        return;
      }
      if (await _refreshLocal()) {
        message('تعذر الاتصال بالخادم؛ عُرضت البيانات المحلية المشفرة.');
      } else {
        message('خطأ الاتصال: ' + exception.toString());
      }
    }
  }

  void message(String text) {
    if (mounted) messenger.currentState?.showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> logout() async {
    if (!mounted) return;
    final activeSession = clinicalSession;
    clinicalSession = null;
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
      await activeSession?.logout();
    } catch (exception) {
      message('تم قفل الجلسة، لكن تعذر إغلاق قاعدة البيانات المحلية بالكامل: $exception');
    }
    try {
      await widget.sessionStore.clear();
    } catch (_) {
      if (mounted) {
        message('تعذر حذف الجلسة من التخزين الآمن. أعد المحاولة قبل تسليم الجهاز.');
      }
    }
  }

  Future<void> addPatient() async {
    if (api == null) return;
    final name = TextEditingController();
    final phone = TextEditingController();
    try {
      final result = await showDialog<Map<String, String>>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('تسجيل مريض'),
          content: SizedBox(width: 390, child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: name, maxLength: 120,
                decoration: const InputDecoration(labelText: 'اسم المريض')),
              const SizedBox(height: 12),
              TextField(controller: phone, maxLength: 40,
                decoration: const InputDecoration(labelText: 'رقم الهاتف')),
            ],
          )),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext),
              child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, {
              'name': name.text, 'phone': phone.text,
            }), child: const Text('حفظ')),
          ],
        ),
      );
      if (result == null) return;
      final patientName = result['name']!.trim();
      final phoneValue = result['phone']!.trim();
      if (patientName.isEmpty || patientName.length > 120 || phoneValue.length > 40) {
        message('اسم المريض أو رقم الهاتف غير صالح.');
        return;
      }

      // One stable identity is shared by the online POST and offline outbox row.
      final patientId = newOperationId();
      final operationId = newOperationId();
      Future<bool> saveLocally(ClinicalSyncSession session) async {
        if (!session.isDatabaseOpen || !await session.isOfflineReady) return false;
        final lease = await session.leaseManager.verifyStoredLease();
        if (!lease.canWritePatients) return false;
        final existing = await session.database.database.getAll(
          'SELECT id, name, phone FROM patients WHERE operation_id = ? LIMIT 1',
          [operationId],
        );
        if (existing.isNotEmpty) {
          final row = existing.first;
          if (row['id']?.toString() != patientId ||
              row['name']?.toString() != patientName ||
              (row['phone']?.toString() ?? '') != phoneValue) {
            throw StateError('مفتاح العملية مستخدم لبيانات مريض مختلفة.');
          }
          return true;
        }
        await session.database.database.execute(
          'INSERT INTO patients (id, operation_id, name, phone, version, updated_at) '
          'VALUES (?, ?, ?, ?, ?, ?)',
          [
            patientId,
            operationId,
            patientName,
            phoneValue.isEmpty ? null : phoneValue,
            1,
            DateTime.now().toUtc().toIso8601String(),
          ],
        );
        message('تم حفظ المريض في قاعدة البيانات المشفّرة؛ ستتم مزامنته عند توفر الاتصال.');
        await _refreshLocal();
        return true;
      }

      final session = clinicalSession;
      if (session != null && session.isDatabaseOpen &&
          await session.isOfflineReady && session.isOnlineSyncEnabled) {
        if (await saveLocally(session)) return;
      }

      try {
        await api!.callIdempotent('POST', '/api/v1/patients', {
          'id': patientId,
          'operationId': operationId,
          'name': patientName,
          'phone': phoneValue.isEmpty ? null : phoneValue,
        });
        message('تم تسجيل المريض.');
        await refresh();
      } catch (exception) {
        if (_canFallbackOffline(exception) && session != null &&
            await saveLocally(session)) {
          return;
        }
        rethrow;
      }
    } catch (exception) {
      message('لم يتم حفظ المريض: ' + exception.toString());
    } finally {
      name.dispose();
      phone.dispose();
    }
  }

  Future<void> openPatient(Map<String, dynamic> patient) async {
    try {
      List<Map<String, dynamic>> visits;
      var offlineMode = false;
      var canWritePatientOffline = false;
      var canWriteVisitOffline = false;
      final session = clinicalSession;

      if (role == 'reception') {
        visits = <Map<String, dynamic>>[];
      } else {
        try {
          visits = await api!.list(
            '/api/v1/patients/' + patient['id'].toString() + '/visits',
          );
        } catch (onlineError) {
          if (!_canFallbackOffline(onlineError)) rethrow;
          if (session == null || !session.isDatabaseOpen ||
              !await session.isOfflineReady) rethrow;
          offlineMode = true;
          final lease = await session.leaseManager.verifyStoredLease();
          canWritePatientOffline = lease.canWritePatients;
          canWriteVisitOffline = lease.canWriteVisits;
          final rows = await session.database.database.getAll(
            'SELECT tooth_fdi AS toothFdi, clinical_note AS clinicalNote '
            'FROM visits WHERE patient_id = ? ORDER BY occurred_at DESC',
            [patient['id'].toString()],
          );
          visits = rows.map((row) => Map<String, dynamic>.from(row)).toList();
        }
      }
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
              if (offlineMode)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'وضع عدم الاتصال: تُعرض الجلسات المحفوظة محلياً فقط. '
                    'الحساسية ومخطط الأسنان والصور والمختبر ليست متاحة دون اتصال.',
                    style: TextStyle(color: Colors.deepOrange),
                  ),
                ),
              const SizedBox(height: 8),
              if ((!offlineMode && (role == 'owner' || role == 'dentist' || role == 'reception')) ||
                  (offlineMode && canWritePatientOffline))
                OutlinedButton.icon(
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('تعديل بيانات المريض'),
                  onPressed: () {
                    Navigator.pop(context);
                    editPatient(patient);
                  },
                ),
              if (!offlineMode && (role == 'owner' || role == 'dentist' || role == 'assistant'))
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
              if (!offlineMode && (role == 'owner' || role == 'dentist' || role == 'assistant'))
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
              if (!offlineMode)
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
                if ((role == 'dentist' || role == 'owner') &&
                    (!offlineMode || canWriteVisitOffline))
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
                          title: Text(
                            item['toothFdi'] == null
                                ? 'جلسة علاجية'
                                : 'السن FDI: ' + item['toothFdi'].toString(),
                          ),
                          subtitle: Text(item['clinicalNote']?.toString() ?? ''),
                        );
                      },
                    )),
            ],
          )),
        )),
      );
    } catch (exception) {
      message('تعذر فتح ملف المريض: ' + exception.toString());
    }
  }

  bool isValidFdiTooth(int value) {
    final quadrant = value ~/ 10;
    final tooth = value % 10;
    return (quadrant >= 1 && quadrant <= 4 ||
            quadrant >= 5 && quadrant <= 8) &&
        tooth >= 1 && tooth <= 8;
  }

  Future<void> addVisit(Map<String, dynamic> patient) async {
    if (api == null) return;
    final tooth = TextEditingController();
    final note = TextEditingController();
    try {
      final result = await showDialog<Map<String, String>>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('تسجيل جلسة أسنان'),
          content: SizedBox(width: 390, child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: tooth, keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'رقم السن FDI (مثل 36)')),
              const SizedBox(height: 12),
              TextField(controller: note, maxLines: 4,
                decoration: const InputDecoration(labelText: 'ملاحظة طبية تجريبية')),
            ],
          )),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext),
              child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, {
              'tooth': tooth.text, 'note': note.text,
            }), child: const Text('حفظ')),
          ],
        ),
      );
      if (result == null) return;
      final number = int.tryParse(result['tooth']!);
      final visitNote = result['note']!.trim();
      if (visitNote.isEmpty || visitNote.length > 4000 ||
          (result['tooth']!.isNotEmpty &&
              (number == null || !isValidFdiTooth(number)))) {
        message('الملاحظة أو رقم السن غير صالح.');
        return;
      }

      // Stable IDs survive an ambiguous response and are reused by PowerSync.
      final visitId = newOperationId();
      final operationId = newOperationId();
      final patientId = patient['id'].toString();
      Future<bool> saveLocally(ClinicalSyncSession session) async {
        if (!session.isDatabaseOpen || !await session.isOfflineReady) return false;
        final lease = await session.leaseManager.verifyStoredLease();
        if (!lease.canWriteVisits) return false;
        final cached = await session.database.database.getAll(
          'SELECT id FROM patients WHERE id = ? LIMIT 1',
          [patientId],
        );
        if (cached.isEmpty) return false;
        final existing = await session.database.database.getAll(
          'SELECT id, patient_id, tooth_fdi, clinical_note FROM visits '
          'WHERE operation_id = ? LIMIT 1',
          [operationId],
        );
        if (existing.isNotEmpty) {
          final row = existing.first;
          if (row['id']?.toString() != visitId ||
              row['patient_id']?.toString() != patientId ||
              row['tooth_fdi'] != number ||
              row['clinical_note']?.toString() != visitNote) {
            throw StateError('مفتاح العملية مستخدم لجلسة مختلفة.');
          }
          return true;
        }
        await session.database.database.execute(
          'INSERT INTO visits (id, operation_id, patient_id, tooth_fdi, clinical_note, occurred_at) '
          'VALUES (?, ?, ?, ?, ?, ?)',
          [
            visitId,
            operationId,
            patientId,
            number,
            visitNote,
            DateTime.now().toUtc().toIso8601String(),
          ],
        );
        message('حُفظت الجلسة في قاعدة البيانات المشفّرة؛ ستتم مزامنتها عند توفر الاتصال.');
        await _refreshLocal();
        return true;
      }

      final session = clinicalSession;
      if (session != null && session.isDatabaseOpen &&
          await session.isOfflineReady && session.isOnlineSyncEnabled) {
        if (await saveLocally(session)) return;
      }

      try {
        await api!.callIdempotent('POST', '/api/v1/visits', {
          'id': visitId,
          'operationId': operationId,
          'patientId': patientId,
          'toothFdi': number,
          'note': visitNote,
        });
        message('حُفظت الجلسة العلاجية.');
        await refresh();
      } catch (exception) {
        if (_canFallbackOffline(exception) && session != null &&
            await saveLocally(session)) {
          return;
        }
        rethrow;
      }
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
      final ok = await ClinicWorkflowDialogs.appointment(uiContext, api!, patients);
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
        context: uiContext,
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
      final ok = await ClinicWorkflowDialogs.invoice(uiContext, api!, options);
      if (ok) { message('تم حفظ الفاتورة'); await refresh(); }
    } catch (_) {
      message('تعذر تحميل قائمة مرضى العيادة للمحاسبة.');
    }
  }

  Future<void> recordPayment(Map<String, dynamic> invoice) async {
    if (api == null) return;
    final ok = await ClinicWorkflowDialogs.payment(uiContext, api!, invoice);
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
        child: Card(child: Padding(padding: const EdgeInsets.all(28), child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButton<String>(
              key: const ValueKey('language-selector'),
              value: locale.languageCode,
              items: const [
                DropdownMenuItem(value: 'ar', child: Text('العربية')),
                DropdownMenuItem(value: 'fr', child: Text('Français')),
              ],
              onChanged: (value) { if (value != null) setState(() => locale = Locale(value)); },
            ),
            const CircleAvatar(radius: 34, child: Icon(Icons.medical_services_outlined, size: 34)),
            const SizedBox(height: 16),
            Text(l('منصة عيادات الأسنان', 'Plateforme des cliniques dentaires'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 8),
            Text(l('موريتانيا • تطبيق تجريبي للكمبيوتر والهاتف', 'Mauritanie • Prototype ordinateur et mobile')),
            const SizedBox(height: 16),
            Text(l('⚠️ يمنع إدخال بيانات مرضى حقيقية في هذه النسخة.', '⚠️ Aucune donnée réelle de patient dans cette version.'), textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFF9A4A00))),
            const SizedBox(height: 22),
            TextField(controller: address, decoration: InputDecoration(labelText: l('عنوان الخادم', 'Adresse du serveur'))),
            const SizedBox(height: 12),
            TextField(controller: email, decoration: InputDecoration(labelText: l('البريد الإلكتروني', 'Adresse e-mail'))),
            const SizedBox(height: 12),
            TextField(controller: password, obscureText: true, decoration: InputDecoration(labelText: l('كلمة المرور', 'Mot de passe'))),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: platformLogin,
              onChanged: loading ? null : (value) => setState(() { platformLogin = value; error = null; }),
              title: Text(l('الدخول كمدير المنصة', 'Connexion administrateur de la plateforme')),
              subtitle: Text(l('إدارة العيادات فقط — دون الوصول إلى ملفات المرضى', 'Gestion des cliniques uniquement, sans accès aux dossiers des patients')),
            ),
            const SizedBox(height: 8),
            if (error != null) Text(error!, style: const TextStyle(color: Colors.red)),
            SizedBox(width: double.infinity, child: FilledButton.icon(
              onPressed: loading ? null : login,
              icon: const Icon(Icons.login),
              label: Text(loading ? l('اتصال...', 'Connexion…') : l('تسجيل الدخول', 'Se connecter')),
            )),
            const SizedBox(height: 10),
            Builder(builder: (routeContext) => OutlinedButton.icon(
              icon: const Icon(Icons.storage_outlined),
              onPressed: () => Navigator.of(routeContext).push(MaterialPageRoute(
                builder: (_) => const OfflineDemoPage(),
              )),
              label: Text(l('تجربة التخزين دون إنترنت — بيانات FAKE', 'Essai de stockage hors ligne — données FAKE')),
            )),
          ],
        ))),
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
    const SizedBox(height: 8),
    Card(child: ListTile(
      leading: Icon(
        clinicalSession?.isOnlineSyncEnabled == true
            ? Icons.sync_outlined
            : clinicalSession?.isDatabaseOpen == true
                ? Icons.lock_outline
                : Icons.cloud_off_outlined,
      ),
      title: Text(
        clinicalSession?.isOnlineSyncEnabled == true
            ? 'المزامنة الطبية متصلة'
            : clinicalSession?.isDatabaseOpen == true
                ? 'قاعدة محلية مشفرة — المزامنة متوقفة'
                : 'وضع متصل فقط — المزامنة السريرية غير مفعّلة',
      ),
      subtitle: Text(
        clinicalSession?.isOnlineSyncEnabled == true
            ? 'تأكد من اكتمال أول مزامنة قبل السماح بالعمل دون اتصال.'
            : 'لا تعتمد على العمل دون اتصال ما لم تكتمل المزامنة الأولية ويكن تصريح الجهاز صالحاً.',
      ),
    )),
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
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (role == 'owner' || role == 'dentist' || role == 'reception')
            IconButton(
              tooltip: l('تعديل بيانات المريض', 'Modifier le patient'),
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => editPatient(patients[i]),
            ),
          const Icon(Icons.chevron_left),
        ]),
        onTap: () => openPatient(patients[i]),
      )),
    )),
  ]);

  Future<void> cancelAppointment(Map<String, dynamic> item) async {
    if (api == null || item['status'] == 'cancelled') return;
    final confirmed = await showDialog<bool>(
      context: uiContext,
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
        context: uiContext,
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
        context: uiContext,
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
          actions: [IconButton(onPressed: logout, tooltip: l('خروج', 'Déconnexion'), icon: const Icon(Icons.logout))],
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
    final names = [l('الرئيسية', 'Accueil'), l('المرضى', 'Patients'), l('المواعيد', 'Rendez-vous'), l('الفواتير', 'Factures'),
      if (clinical) l('المختبر', 'Laboratoire')];
    final symbols = [Icons.dashboard_outlined, Icons.people_outline,
      Icons.calendar_month_outlined, Icons.receipt_outlined,
      if (clinical) Icons.science_outlined];
    final wide = MediaQuery.sizeOf(context).width >= 860;
    final pages = [dashboard(), patientsPage(), appointmentsPage(), invoicesPage(),
      if (clinical) LabCasesPage(api: api!, patients: patients, role: role)];
    return Scaffold(
      appBar: AppBar(
        title: Text(l('عيادات الأسنان MR', 'Cliniques dentaires MR')),
        actions: [
          if (role == 'owner')
            Builder(builder: (navContext) => IconButton(
              tooltip: l('إدارة حسابات العيادة', 'Gestion des comptes de la clinique'),
              icon: const Icon(Icons.manage_accounts_outlined),
              onPressed: () => Navigator.of(navContext).push(MaterialPageRoute(
                builder: (_) => ClinicStaffPage(api: api!),
              )),
            )),
          if (role == 'owner' && api != null)
            IconButton(
              tooltip: l('إدارة الأجهزة', 'Appareils autorisés'),
              icon: const Icon(Icons.devices_other_outlined),
              onPressed: () {
                final session = clinicalSession;
                Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => TrustedDevicesPage(
                    api: api!,
                    currentDeviceId: session?.leaseManager.deviceId,
                  ),
                ));
              },
            ),
          if (clinicalSession?.isDatabaseOpen ?? false)
            IconButton(
              tooltip: l('تعارضات المزامنة', 'Conflits de synchronisation'),
              icon: const Icon(Icons.sync_problem_outlined),
              onPressed: () {
                final session = clinicalSession;
                if (session == null || !session.isDatabaseOpen) return;
                Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => SyncConflictsPage(database: session.database, api: api!),
                ));
              },
            ),
          IconButton(onPressed: refresh, tooltip: l('تحديث', 'Actualiser'), icon: const Icon(Icons.refresh)),
          IconButton(onPressed: logout, tooltip: l('خروج', 'Déconnexion'), icon: const Icon(Icons.logout)),
        ],
      ),
      body: Column(children: [
        Container(
          color: const Color(0xFFFFF3DD),
          padding: const EdgeInsets.all(10),
          width: double.infinity,
          child: Text(l('نسخة هندسية فقط — تتطلب اتصالًا بالخادم — لا تستخدم ملفات مرضى حقيقية', 'Prototype technique — connexion au serveur requise — aucun dossier réel de patient'), style: TextStyle(fontSize: 12)),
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
    title: l('منصة عيادات الأسنان', 'Plateforme des cliniques dentaires'),
    scaffoldMessengerKey: messenger,
    navigatorKey: appNavigator,
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF087C78)),
      scaffoldBackgroundColor: const Color(0xFFF6F8FA),
      inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
    ),
    locale: locale,
    supportedLocales: const [Locale('ar'), Locale('fr')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: api == null ? loginPage() : homePage(),
  );
}
