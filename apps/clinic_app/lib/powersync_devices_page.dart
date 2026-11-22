import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'powersync_device_auth.dart';
import 'session_store.dart';

/// Registers/revokes enrolled devices and validates short-lived sync credentials.
/// This screen does NOT connect or replicate clinical tables.
class PowerSyncDevicesPage extends StatefulWidget {
  const PowerSyncDevicesPage({
    super.key,
    required this.api,
    required this.staffId,
    required this.role,
    this.deviceStore = const FlutterSecureKeyValueStore(),
  });

  final DentalApi api;
  final String staffId;
  final String role;
  final SecureKeyValueStore deviceStore;

  @override
  State<PowerSyncDevicesPage> createState() => _PowerSyncDevicesPageState();
}

class _PowerSyncDevicesPageState extends State<PowerSyncDevicesPage> {
  late final DentalSyncDeviceIdStore deviceIds;
  late final DentalPowerSyncAuthenticator authenticator;

  List<Map<String, dynamic>> devices = [];
  String? currentDeviceId;
  String? endpoint;
  DateTime? expiresAt;
  String? error;
  String? notice;
  bool loading = false;

  bool get isOwner => widget.role == 'owner';

  @override
  void initState() {
    super.initState();
    deviceIds = DentalSyncDeviceIdStore(widget.deviceStore);
    authenticator = DentalPowerSyncAuthenticator(
      staffId: widget.staffId,
      deviceName: 'Dental Clinic App',
      deviceIds: deviceIds,
      apiCall: widget.api.call,
    );
    _loadDevices();
  }

  Future<void> _loadDevices() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final id = await deviceIds.read(widget.staffId);
      final rows = await widget.api.list('/api/v1/sync/devices');
      if (!mounted) return;
      setState(() {
        currentDeviceId = id;
        devices = rows;
      });
    } catch (exception) {
      if (mounted) setState(() { error = exception.toString(); });
    } finally {
      if (mounted) setState(() { loading = false; });
    }
  }

  Future<void> _registerCurrentDevice() async {
    setState(() {
      loading = true;
      error = null;
      notice = null;
      endpoint = null;
      expiresAt = null;
    });
    try {
      // Revalidate with the API; a cached, not-yet-expired token may have been revoked remotely.
      authenticator.invalidateCredentials();
      // Register this device and obtain a short-lived credential in memory.
      // The bearer token is never displayed or persisted by this screen.
      final credentials = await authenticator.prepare();
      final id = await deviceIds.read(widget.staffId);
      final rows = await widget.api.list('/api/v1/sync/devices');
      if (!mounted) return;
      setState(() {
        currentDeviceId = id;
        endpoint = credentials.endpoint;
        expiresAt = credentials.expiresAt;
        devices = rows;
        notice = 'تم تسجيل هذا الجهاز والتحقق من إصدار رمز قصير الأجل.';
      });
    } catch (exception) {
      String? localId;
      List<Map<String, dynamic>>? latestRows;
      try {
        localId = await deviceIds.read(widget.staffId);
      } catch (_) {
        // Preserve the original credential error.
      }
      try {
        latestRows = await widget.api.list('/api/v1/sync/devices');
      } catch (_) {
        // The device list may also be unavailable while offline.
      }
      if (mounted) {
        setState(() {
          currentDeviceId = localId;
          if (latestRows != null) devices = latestRows;
          error = exception.toString();
        });
      }
    } finally {
      if (mounted) setState(() { loading = false; });
    }
  }

  Future<void> _revokeDevice(Map<String, dynamic> device) async {
    final id = device['deviceId']?.toString() ?? '';
    if (id.isEmpty) return;
    final deviceName = device['deviceName']?.toString() ?? id;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('إلغاء تفويض الجهاز'),
        content: Text('هل تريد إيقاف الجهاز $deviceName؟ لن يستطيع طلب رمز مزامنة جديد.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('رجوع'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('إيقاف الجهاز'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() {
      loading = true;
      error = null;
      notice = null;
    });
    try {
      if (id == currentDeviceId) {
        await authenticator.revokeCurrentDevice();
        currentDeviceId = null;
        endpoint = null;
        expiresAt = null;
      } else {
        await widget.api.call('DELETE', '/api/v1/sync/devices/$id');
      }
      final rows = await widget.api.list('/api/v1/sync/devices');
      if (!mounted) return;
      setState(() {
        devices = rows;
        notice = 'تم إيقاف تفويض الجهاز.';
      });
    } catch (exception) {
      if (mounted) setState(() { error = exception.toString(); });
    } finally {
      if (mounted) setState(() { loading = false; });
    }
  }

  String _dateLabel(dynamic value) {
    if (value == null) return '—';
    final parsed = DateTime.tryParse(value.toString());
    return parsed == null ? '—' : parsed.toLocal().toString().substring(0, 16);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('الأجهزة وتفويض المزامنة'),
      actions: [
        IconButton(
          tooltip: 'تحديث القائمة',
          onPressed: loading ? null : _loadDevices,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('تسجيل هذا الجهاز', style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                const Text(
                  'يسجل الجهاز لدى الخادم ويتحقق من إصدار رمز RS256 قصير الأجل. '
                  'لا يعرض الرمز ولا يبدأ تنزيل سجلات المرضى.',
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: loading ? null : _registerCurrentDevice,
                  icon: const Icon(Icons.phonelink_lock),
                  label: const Text('تسجيل الجهاز والتحقق من الرمز'),
                ),
                if (currentDeviceId != null) ...[
                  const SizedBox(height: 8),
                  SelectableText('معرّف الجهاز: $currentDeviceId'),
                ],
                if (endpoint != null) ...[
                  const SizedBox(height: 8),
                  Text('خادم المزامنة: $endpoint'),
                  Text('انتهاء الرمز: ${_dateLabel(expiresAt?.toIso8601String())}'),
                ],
              ],
            ),
          ),
        ),
        Card(
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          child: const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'حدود الأمان الحالية: اتصال المزامنة السريرية غير مفعّل في واجهة العيادة. '
              'الاختبار الحي يستخدم بيانات FAKE فقط. لن تُزامَن السجلات الطبية قبل '
              'اعتماد قاعدة الإسقاط السريري وسياسات RLS والتشفير والاستعادة.',
            ),
          ),
        ),
        if (loading) const LinearProgressIndicator(),
        if (error != null) ...[
          const SizedBox(height: 8),
          Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
        if (notice != null) ...[
          const SizedBox(height: 8),
          Text(notice!, style: TextStyle(color: Theme.of(context).colorScheme.primary)),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            const Expanded(
              child: Text('الأجهزة المسجلة', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
            Text('${devices.length}'),
          ],
        ),
        const SizedBox(height: 8),
        if (devices.isEmpty && !loading)
          const Card(child: Padding(
            padding: EdgeInsets.all(16),
            child: Text('لا توجد أجهزة مسجلة بعد.'),
          )),
        ...devices.map((device) {
          final id = device['deviceId']?.toString() ?? '';
          final ownDevice = id == currentDeviceId;
          final revoked = device['revokedAt'] != null;
          final staffId = device['staffId']?.toString() ?? '';
          final canRevoke = (isOwner || staffId == widget.staffId) &&
              (!revoked || ownDevice);
          final deviceLabel = ownDevice ? 'هذا الجهاز' : 'جهاز آخر';
          final lastSeenLabel = _dateLabel(device['lastSeenAt']);
          final revokedInfo = revoked
              ? '\nموقوف منذ: ${_dateLabel(device['revokedAt'])}'
              : '';
          final ownerInfo = isOwner ? '\nالموظف: $staffId' : '';
          final subtitle = '$deviceLabel • آخر طلب رمز: $lastSeenLabel$revokedInfo$ownerInfo';
          return Card(
            child: ListTile(
              leading: Icon(
                revoked ? Icons.phonelink_erase : Icons.phonelink,
                color: revoked ? Theme.of(context).colorScheme.error : null,
              ),
              title: Text(device['deviceName']?.toString() ?? 'جهاز دون اسم'),
              subtitle: Text(subtitle),
              isThreeLine: isOwner || revoked,
              trailing: canRevoke
                  ? IconButton(
                      tooltip: 'إيقاف الجهاز',
                      onPressed: loading ? null : () => _revokeDevice(device),
                      icon: const Icon(Icons.block),
                    )
                  : Icon(
                      revoked ? Icons.block : Icons.verified_user_outlined,
                      color: revoked ? Theme.of(context).colorScheme.error : null,
                    ),
            ),
          );
        }),
      ],
    ),
  );
}
