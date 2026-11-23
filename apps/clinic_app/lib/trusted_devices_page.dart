import 'package:material_ui/material_ui.dart';

import 'api.dart';

/// Owner-only registry view. The backend authorizes every list/revoke request;
/// this UI never handles or displays device secrets or PowerSync JWTs.
class TrustedDevicesPage extends StatefulWidget {
  const TrustedDevicesPage({
    super.key,
    required this.api,
    required this.currentDeviceId,
  });

  final DentalApi api;
  final String? currentDeviceId;

  @override
  State<TrustedDevicesPage> createState() => _TrustedDevicesPageState();
}

class _TrustedDevicesPageState extends State<TrustedDevicesPage> {
  late Future<List<Map<String, dynamic>>> _devices;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    _devices = widget.api.list('/api/v1/devices');
  }

  Future<void> _revoke(Map<String, dynamic> device) async {
    final id = device['deviceId']?.toString() ?? '';
    if (id.isEmpty || id == widget.currentDeviceId) return;
    final name = device['deviceName']?.toString() ?? id;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('إلغاء تفويض الجهاز'),
        content: Text(
          'سيُمنع الجهاز "$name" من إصدار رموز مزامنة جديدة. '
          'هل تريد المتابعة؟',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('إيقاف الجهاز'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      await widget.api.call('POST', '/api/v1/devices/$id/revoke');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم إلغاء تفويض الجهاز')),
      );
      setState(_reload);
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر إيقاف الجهاز: $exception')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('الأجهزة المصرّح بها'),
        actions: [
          IconButton(
            tooltip: 'تحديث القائمة',
            onPressed: () => setState(_reload),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _devices,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text('تعذر تحميل الأجهزة: ${snapshot.error}'),
              ),
            );
          }
          final devices = snapshot.data ?? const <Map<String, dynamic>>[];
          if (devices.isEmpty) {
            return const Center(child: Text('لا توجد أجهزة مسجّلة.'));
          }
          return ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: devices.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final device = devices[index];
              final id = device['deviceId']?.toString() ?? '';
              final active = device['active'] == true;
              final current = id == widget.currentDeviceId;
              return Card(
                child: ListTile(
                  leading: Icon(
                    current ? Icons.phone_iphone : Icons.devices,
                    color: active ? null : Theme.of(context).disabledColor,
                  ),
                  title: Text(device['deviceName']?.toString() ?? 'جهاز'),
                  subtitle: Text(
                    'المستخدم: ${device['userId'] ?? '—'}\n'
                    'آخر اتصال: ${device['lastSeenAt'] ?? '—'}\n'
                    'المعرّف: $id',
                  ),
                  isThreeLine: true,
                  trailing: current
                      ? const Chip(label: Text('هذا الجهاز'))
                      : active
                          ? IconButton(
                              tooltip: 'إلغاء التفويض',
                              onPressed: () => _revoke(device),
                              icon: const Icon(Icons.phonelink_erase_outlined),
                            )
                          : const Chip(label: Text('موقوف')),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
