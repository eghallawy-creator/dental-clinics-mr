import 'package:material_ui/material_ui.dart';
import 'api.dart';

class AppointmentWaitlistPage extends StatefulWidget {
  const AppointmentWaitlistPage({super.key, required this.api});
  final DentalApi api;

  @override
  State<AppointmentWaitlistPage> createState() => _AppointmentWaitlistPageState();
}

class _AppointmentWaitlistPageState extends State<AppointmentWaitlistPage> {
  List<Map<String, dynamic>> entries = [];
  List<Map<String, dynamic>> patients = [];
  bool loading = true;
  String? error;

  static const days = <String, String>{
    'MONDAY': 'الإثنين',
    'TUESDAY': 'الثلاثاء',
    'WEDNESDAY': 'الأربعاء',
    'THURSDAY': 'الخميس',
    'FRIDAY': 'الجمعة',
    'SATURDAY': 'السبت',
    'SUNDAY': 'الأحد',
  };
  static const times = <String, String>{
    'any': 'أي وقت',
    'morning': 'صباحًا (08–12)',
    'afternoon': 'بعد الظهر (12–17)',
    'evening': 'مساءً (17–22)',
  };

  @override
  void initState() {
    super.initState();
    refresh();
  }

  void message(String value) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(value)),
      );
    }
  }

  Future<void> refresh() async {
    setState(() { loading = true; error = null; });
    try {
      final result = await Future.wait([
        widget.api.list('/api/v1/waitlist'),
        widget.api.list('/api/v1/patients'),
      ]);
      if (!mounted) return;
      setState(() {
        entries = result[0];
        patients = result[1];
        loading = false;
      });
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        loading = false;
        error = 'تعذر تحميل قائمة الانتظار: $exception';
      });
    }
  }

  Future<void> addEntry() async {
    if (patients.isEmpty) {
      message('لا يوجد مرضى مسجلون في العيادة.');
      return;
    }
    String patientId = patients.first['id'].toString();
    String preferredTime = 'any';
    final preferredDays = <String>{};
    final procedure = TextEditingController();
    final notes = TextEditingController();
    final operation = newOperationId();
    String? dialogError;
    bool sending = false;

    try {
      final saved = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, redraw) => AlertDialog(
            title: const Text('إضافة مريض إلى قائمة الانتظار'),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      initialValue: patientId,
                      decoration: const InputDecoration(labelText: 'المريض'),
                      items: [
                        for (final patient in patients)
                          DropdownMenuItem<String>(
                            value: patient['id'].toString(),
                            child: Text(patient['name'].toString(),
                                overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: sending ? null : (value) =>
                          redraw(() => patientId = value ?? patientId),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: procedure,
                      maxLength: 160,
                      decoration: const InputDecoration(
                        labelText: 'الخدمة المطلوبة (اختياري)',
                      ),
                    ),
                    const Align(
                      alignment: Alignment.centerRight,
                      child: Text('الأيام المفضلة'),
                    ),
                    Wrap(
                      spacing: 6,
                      runSpacing: 2,
                      children: [
                        for (final day in days.entries)
                          FilterChip(
                            label: Text(day.value),
                            selected: preferredDays.contains(day.key),
                            onSelected: sending ? null : (selected) =>
                                redraw(() {
                                  if (selected) {
                                    preferredDays.add(day.key);
                                  } else {
                                    preferredDays.remove(day.key);
                                  }
                                }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: preferredTime,
                      decoration: const InputDecoration(labelText: 'الفترة المفضلة'),
                      items: [
                        for (final time in times.entries)
                          DropdownMenuItem<String>(
                            value: time.key,
                            child: Text(time.value),
                          ),
                      ],
                      onChanged: sending ? null : (value) =>
                          redraw(() => preferredTime = value ?? 'any'),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: notes,
                      maxLength: 500,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'ملاحظات إدارية فقط — لا تكتب معلومات طبية',
                      ),
                    ),
                    if (dialogError != null)
                      Text(dialogError!, style: const TextStyle(color: Colors.red)),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: sending ? null : () => Navigator.pop(dialogContext, false),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: sending ? null : () async {
                  redraw(() { sending = true; dialogError = null; });
                  try {
                    await widget.api.call('POST', '/api/v1/waitlist', {
                      'operationId': operation,
                      'patientId': patientId,
                      'dentistId': null,
                      'preferredDays': preferredDays.toList()..sort(),
                      'preferredTime': preferredTime,
                      'procedureName': procedure.text.trim(),
                      'notes': notes.text.trim(),
                    });
                    if (dialogContext.mounted) Navigator.pop(dialogContext, true);
                  } catch (exception) {
                    if (dialogContext.mounted) {
                      redraw(() {
                        sending = false;
                        dialogError = 'تعذر الحفظ: $exception';
                      });
                    }
                  }
                },
                child: Text(sending ? 'جارٍ الحفظ' : 'إضافة إلى الانتظار'),
              ),
            ],
          ),
        ),
      );
      if (saved == true) {
        message('تمت إضافة المريض إلى قائمة الانتظار');
        await refresh();
      }
    } finally {
      procedure.dispose();
      notes.dispose();
    }
  }

  Future<void> notifyEntry(Map<String, dynamic> entry) async {
    try {
      await widget.api.call(
        'POST', '/api/v1/waitlist/' + entry['id'].toString() + '/notify',
      );
      message('تم تسجيل أن المريض أُبلغ هاتفيًا');
      await refresh();
    } catch (exception) {
      message('تعذر تحديث الحالة: $exception');
    }
  }

  Future<void> cancelEntry(Map<String, dynamic> entry) async {
    try {
      await widget.api.call(
        'POST', '/api/v1/waitlist/' + entry['id'].toString() + '/cancel',
      );
      message('تم إلغاء طلب الانتظار');
      await refresh();
    } catch (exception) {
      message('تعذر إلغاء الطلب: $exception');
    }
  }

  Future<void> bookEntry(Map<String, dynamic> entry) async {
    try {
      final available = await widget.api.list('/api/v1/appointments');
      final candidates = available.where((appointment) =>
        appointment['patientId'] == entry['patientId'] &&
        appointment['status'] == 'scheduled').toList();
      if (candidates.isEmpty) {
        message('احجز موعدًا للمريض أولًا، ثم اربطه بطلب الانتظار.');
        return;
      }
      String selectedId = candidates.first['id'].toString();
      final linked = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, redraw) => AlertDialog(
            title: const Text('ربط طلب الانتظار بموعد'),
            content: DropdownButtonFormField<String>(
              initialValue: selectedId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'الموعد المحجوز'),
              items: [
                for (final appointment in candidates)
                  DropdownMenuItem<String>(
                    value: appointment['id'].toString(),
                    child: Text(appointment['startsAt'].toString(),
                        overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (value) => redraw(() => selectedId = value ?? selectedId),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('رجوع'),
              ),
              FilledButton(
                onPressed: () async {
                  try {
                    await widget.api.call(
                      'POST',
                      '/api/v1/waitlist/' + entry['id'].toString() + '/book',
                      {
                        'appointmentId': selectedId,
                        'version': entry['version'],
                      },
                    );
                    if (dialogContext.mounted) Navigator.pop(dialogContext, true);
                  } catch (exception) {
                    if (dialogContext.mounted) {
                      message('تعذر ربط الموعد: $exception');
                      Navigator.pop(dialogContext, false);
                    }
                  }
                },
                child: const Text('تأكيد الربط'),
              ),
            ],
          ),
        ),
      );
      if (linked == true) {
        message('تم ربط طلب الانتظار بالموعد');
        await refresh();
      }
    } catch (exception) {
      message('تعذر تحميل المواعيد: $exception');
    }
  }

  String statusLabel(String? status) => switch (status) {
    'active' => 'بانتظار الاتصال',
    'notified' => 'تم الاتصال',
    'booked' => 'تم حجز موعد',
    'cancelled' => 'ملغى',
    _ => 'غير معروف',
  };

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('قائمة انتظار المرضى'),
      actions: [
        IconButton(onPressed: refresh, tooltip: 'تحديث', icon: const Icon(Icons.refresh)),
      ],
    ),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: addEntry,
      icon: const Icon(Icons.person_add_alt_1),
      label: const Text('إضافة مريض'),
    ),
    body: loading
      ? const Center(child: CircularProgressIndicator())
      : error != null
        ? Center(child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(error!, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(onPressed: refresh, child: const Text('إعادة المحاولة')),
            ]),
          ))
        : entries.isEmpty
          ? const Center(child: Text('قائمة الانتظار فارغة'))
          : RefreshIndicator(
              onRefresh: refresh,
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 90),
                itemCount: entries.length,
                itemBuilder: (context, index) {
                  final entry = entries[index];
                  final state = entry['status']?.toString() ?? 'active';
                  final dayNames = ((entry['preferredDays'] as List<dynamic>?) ?? [])
                      .map((day) => days[day.toString()] ?? day.toString()).join('، ');
                  final preferredDays = dayNames.isEmpty ? 'أي يوم' : dayNames;
                  final preferredTime = times[entry['preferredTime']] ?? 'أي وقت';
                  return Card(child: ListTile(
                    leading: const Icon(Icons.hourglass_empty_outlined),
                    title: Text(entry['patientName']?.toString() ?? 'مريض'),
                    subtitle: Text(
                      (entry['procedureName']?.toString().isNotEmpty == true
                          ? entry['procedureName'].toString() + ' · ' : '') +
                      preferredDays + ' · ' + preferredTime + ' · ' + statusLabel(state),
                    ),
                    trailing: state == 'booked'
                      ? const Icon(Icons.event_available_outlined)
                      : PopupMenuButton<String>(
                          onSelected: (action) {
                            if (action == 'notify') notifyEntry(entry);
                            if (action == 'book') bookEntry(entry);
                            if (action == 'cancel') cancelEntry(entry);
                          },
                          itemBuilder: (_) => [
                            if (state == 'active')
                              const PopupMenuItem(value: 'notify', child: Text('تسجيل الاتصال بالمريض')),
                            if (state == 'active' || state == 'notified')
                              const PopupMenuItem(value: 'book', child: Text('ربط بموعد محجوز')),
                            if (state == 'active' || state == 'notified')
                              const PopupMenuItem(value: 'cancel', child: Text('إلغاء طلب الانتظار')),
                          ],
                        ),
                  ));
                },
              ),
            ),
  );
}
