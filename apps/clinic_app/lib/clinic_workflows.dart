import 'package:material_ui/material_ui.dart';
import 'api.dart';

/// MRU parser, with at most two decimal places. The backend checks amount again.
double? parseMru(String raw) {
  final value = raw.trim().replaceAll(',', '.');
  if (!RegExp(r'^\d{1,9}(\.\d{1,2})?$').hasMatch(value)) return null;
  final amount = double.tryParse(value);
  return amount == null || amount <= 0 || amount > 100000000 ? null : amount;
}

/// The operation UUID lives for an entire dialog, including retries after a
/// lost HTTP response. A second new attempt gets a different UUID.
class ClinicWorkflowDialogs {
  const ClinicWorkflowDialogs._();

  static Future<bool> appointment(
    BuildContext context, DentalApi api, List<Map<String, dynamic>> patients) async {
    if (patients.isEmpty) return false;
    // Booking-safe resource names/IDs only; no clinical record leaves the clinic.
    final resourceData = Map<String, dynamic>.from(
        await api.call('GET', '/api/v1/scheduling/resources') as Map);
    final dentists = (resourceData['dentists'] as List<dynamic>)
        .map((item) => Map<String, dynamic>.from(item as Map)).toList();
    final chairs = (resourceData['chairs'] as List<dynamic>)
        .map((item) => Map<String, dynamic>.from(item as Map)).toList();
    // Default to real resources whenever configured: prevents silent
    // double-booking from the main Flutter flow.
    String dentistId = dentists.isEmpty ? '' : dentists.first['id'].toString();
    String chairId = chairs.isEmpty ? '' : chairs.first['id'].toString();
    final reason = TextEditingController();
    String patient = patients.first['id'].toString();
    DateTime day = DateTime.now().add(const Duration(days: 1));
    TimeOfDay time = const TimeOfDay(hour: 9, minute: 0);
    int duration = 30;
    final operation = newOperationId();
    String? error;
    bool sending = false;
    try {
      final saved = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, redraw) => AlertDialog(
            title: const Text('حجز موعد جديد'),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  DropdownButtonFormField<String>(
                    initialValue: patient,
                    decoration: const InputDecoration(labelText: 'المريض'),
                    items: [
                      for (final row in patients)
                        DropdownMenuItem<String>(
                          value: row['id'].toString(),
                          child: Text(row['name'].toString(),
                              overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: sending ? null : (value) =>
                        redraw(() => patient = value ?? patient),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.date_range_outlined),
                    label: Text('التاريخ ' + day.year.toString() + '-' +
                        day.month.toString() + '-' + day.day.toString()),
                    onPressed: sending ? null : () async {
                      final picked = await showDatePicker(
                        context: dialogContext,
                        initialDate: day,
                        firstDate: DateTime.now().subtract(const Duration(days: 1)),
                        lastDate: DateTime.now().add(const Duration(days: 730)),
                      );
                      if (picked != null && dialogContext.mounted) {
                        redraw(() => day = picked);
                      }
                    },
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.access_time_outlined),
                    label: Text('الوقت ' + time.format(dialogContext)),
                    onPressed: sending ? null : () async {
                      final picked = await showTimePicker(
                        context: dialogContext, initialTime: time);
                      if (picked != null && dialogContext.mounted) {
                        redraw(() => time = picked);
                      }
                    },
                  ),
                  DropdownButtonFormField<int>(
                    initialValue: duration,
                    decoration: const InputDecoration(labelText: 'المدة'),
                    items: const [
                      DropdownMenuItem(value: 15, child: Text('15 دقيقة')),
                      DropdownMenuItem(value: 30, child: Text('30 دقيقة')),
                      DropdownMenuItem(value: 45, child: Text('45 دقيقة')),
                      DropdownMenuItem(value: 60, child: Text('60 دقيقة')),
                    ],
                    onChanged: sending ? null : (value) =>
                        redraw(() => duration = value ?? 30),
                  ),
                  const SizedBox(height: 8),
                  if (dentists.isNotEmpty) ...[
                    DropdownButtonFormField<String>(
                      initialValue: dentistId,
                      decoration: const InputDecoration(labelText: 'الطبيب المسؤول'),
                      items: [
                         for (final row in dentists)
                          DropdownMenuItem<String>(
                            value: row['id'].toString(),
                            child: Text(row['name'].toString(), overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: sending ? null : (value) =>
                          redraw(() => dentistId = value ?? ''),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (chairs.isNotEmpty) ...[
                    DropdownButtonFormField<String>(
                      initialValue: chairId,
                      decoration: const InputDecoration(labelText: 'كرسي العلاج'),
                      items: [
                        for (final row in chairs)
                          DropdownMenuItem<String>(
                            value: row['id'].toString(),
                            child: Text(row['name'].toString(), overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: sending ? null : (value) =>
                          redraw(() => chairId = value ?? ''),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (dentists.isEmpty || chairs.isEmpty)
                    const Text('تنبيه: بعض موارد العيادة غير مهيأة. الحجوزات بدون موارد لا تحمي من جميع التعارضات.'),
                  TextField(controller: reason, maxLength: 500,
                      decoration: const InputDecoration(labelText: 'سبب الموعد')),
                  if (error != null)
                    Text(error!, style: const TextStyle(color: Colors.red)),
                ]),
              ),
            ),
            actions: [
              TextButton(
                onPressed: sending ? null : () => Navigator.pop(dialogContext, false),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: sending ? null : () async {
                  redraw(() { sending = true; error = null; });
                  final start = DateTime(day.year, day.month, day.day, time.hour, time.minute);
                  try {
                    await api.call('POST', '/api/v1/appointments', {
                      'operationId': operation,
                      'patientId': patient,
                      'startsAt': start.toUtc().toIso8601String(),
                      'endsAt': start.add(Duration(minutes: duration)).toUtc().toIso8601String(),
                      'reason': reason.text.trim(),
                      'dentistId': dentistId.isEmpty ? null : dentistId,
                      'chairId': chairId.isEmpty ? null : chairId,
                    });
                    if (dialogContext.mounted) Navigator.pop(dialogContext, true);
                  } catch (_) {
                    if (dialogContext.mounted) {
                      redraw(() => error = 'تعذر التأكيد. أعد المحاولة بنفس رقم العملية.');
                    }
                  } finally {
                    if (dialogContext.mounted) redraw(() => sending = false);
                  }
                },
                child: Text(sending ? 'جارٍ الحفظ' : 'حفظ الموعد'),
              ),
            ],
          ),
        ),
      );
      return saved ?? false;
    } finally {
      reason.dispose();
    }
  }

  static Future<bool> invoice(
    BuildContext context, DentalApi api,
    List<Map<String, dynamic>> patientOptions) async {
    if (patientOptions.isEmpty) return false;
    String patient = patientOptions.first['id'].toString();
    final price = TextEditingController();
    final description = TextEditingController();
    final operation = newOperationId();
    bool sending = false;
    String? error;
    try {
      final saved = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, redraw) => AlertDialog(
            title: const Text('فاتورة علاج MRU'),
            content: SizedBox(width: 420, child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                DropdownButtonFormField<String>(
                  initialValue: patient,
                  decoration: const InputDecoration(labelText: 'المريض'),
                  items: [
                    for (final row in patientOptions)
                      DropdownMenuItem<String>(value: row['id'].toString(),
                        child: Text(row['name'].toString(),
                          overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: sending ? null : (value) =>
                      redraw(() => patient = value ?? patient),
                ),
                const SizedBox(height: 8),
                TextField(controller: description, maxLength: 500,
                    decoration: const InputDecoration(labelText: 'وصف الخدمة')),
                TextField(controller: price,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'التكلفة MRU')),
                if (error != null)
                  Text(error!, style: const TextStyle(color: Colors.red)),
              ]),
            )),
            actions: [
              TextButton(
                onPressed: sending ? null : () => Navigator.pop(dialogContext, false),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: sending ? null : () async {
                  final amount = parseMru(price.text);
                  if (amount == null) {
                    redraw(() => error = 'مبلغ غير صالح أو أكثر من منزلتين عشريتين.');
                    return;
                  }
                  redraw(() { sending = true; error = null; });
                  try {
                    await api.call('POST', '/api/v1/invoices', {
                      'operationId': operation,
                      'patientId': patient,
                      'totalMru': amount,
                      'description': description.text.trim(),
                    });
                    if (dialogContext.mounted) Navigator.pop(dialogContext, true);
                  } catch (_) {
                    if (dialogContext.mounted) {
                      redraw(() => error = 'تعذر تأكيد الفاتورة. أعد المحاولة قبل إنشاء أخرى.');
                    }
                  } finally {
                    if (dialogContext.mounted) redraw(() => sending = false);
                  }
                },
                child: Text(sending ? 'جارٍ الحفظ' : 'إصدار الفاتورة'),
              ),
            ],
          ),
        ),
      );
      return saved ?? false;
    } finally {
      price.dispose();
      description.dispose();
    }
  }

  static Future<bool> treatmentInvoice(
    BuildContext context, DentalApi api,
    List<Map<String, dynamic>> patientOptions) async {
    if (patientOptions.isEmpty) return false;

    String patient = patientOptions.first['id'].toString();
    List<Map<String, dynamic>> billable = [];
    final selectedIds = <String>{};
    final operation = newOperationId();
    bool loadingItems = true;
    bool sending = false;
    String? error;

    try {
      billable = await api.list(
        '/api/v1/billing/patients/' + patient + '/billable-treatment-items',
      );
      loadingItems = false;
    } catch (_) {
      loadingItems = false;
      error = 'تعذر تحميل العلاجات المكتملة. تحقق من صلاحية الفوترة.';
    }

    try {
      final saved = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, redraw) {
            final total = billable
                .where((item) => selectedIds.contains(item['id'].toString()))
                .fold<double>(0, (sum, item) =>
                    sum + ((item['feeMru'] as num?)?.toDouble() ?? 0));
            return AlertDialog(
              title: const Text('فاتورة من خطة العلاج'),
              content: SizedBox(
                width: 460,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      initialValue: patient,
                      decoration: const InputDecoration(labelText: 'المريض'),
                      items: [
                        for (final row in patientOptions)
                          DropdownMenuItem<String>(
                            value: row['id'].toString(),
                            child: Text(row['name'].toString(),
                                overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: sending ? null : (value) async {
                        final next = value ?? patient;
                        redraw(() {
                          patient = next;
                          loadingItems = true;
                          billable = [];
                          selectedIds.clear();
                          error = null;
                        });
                        try {
                          final result = await api.list(
                            '/api/v1/billing/patients/' + patient +
                                '/billable-treatment-items',
                          );
                          if (dialogContext.mounted) {
                            redraw(() {
                              billable = result;
                              loadingItems = false;
                            });
                          }
                        } catch (_) {
                          if (dialogContext.mounted) {
                            redraw(() {
                              loadingItems = false;
                              error = 'تعذر تحميل بنود خطة العلاج لهذا المريض.';
                            });
                          }
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    if (loadingItems)
                      const Padding(
                        padding: EdgeInsets.all(20),
                        child: CircularProgressIndicator(),
                      )
                    else if (billable.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('لا توجد علاجات مكتملة وغير مفوترة لهذا المريض.'),
                      )
                    else
                      SizedBox(
                        height: 250,
                        child: ListView(
                          shrinkWrap: true,
                          children: [
                            for (final item in billable)
                              CheckboxListTile(
                                dense: true,
                                value: selectedIds.contains(item['id'].toString()),
                                onChanged: sending ? null : (checked) =>
                                    redraw(() {
                                      final id = item['id'].toString();
                                      if (checked == true) {
                                        if (selectedIds.length >= 25) {
                                          error = 'يمكن اختيار 25 بندًا كحد أقصى للفاتورة.';
                                          return;
                                        }
                                        selectedIds.add(id);
                                        error = null;
                                      } else {
                                        selectedIds.remove(id);
                                      }
                                    }),
                                title: Text(item['procedureName'].toString()),
                                subtitle: Text(
                                  'السن: ' + (item['toothFdi']?.toString() ?? '—') +
                                  ' · ' + item['feeMru'].toString() + ' MRU',
                                ),
                              ),
                          ],
                        ),
                      ),
                    const Divider(),
                    Row(
                      children: [
                        const Expanded(child: Text('الإجمالي')),
                        Text(total.toStringAsFixed(2) + ' MRU',
                            style: const TextStyle(fontWeight: FontWeight.bold)),
                      ],
                    ),
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(error!, style: const TextStyle(color: Colors.red)),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: sending ? null : () => Navigator.pop(dialogContext, false),
                  child: const Text('إلغاء'),
                ),
                FilledButton(
                  onPressed: sending || loadingItems || selectedIds.isEmpty || total <= 0
                      ? null
                      : () async {
                          redraw(() { sending = true; error = null; });
                          try {
                            await api.call(
                              'POST',
                              '/api/v1/billing/patients/' + patient + '/treatment-invoices',
                              {
                                'operationId': operation,
                                'treatmentPlanItemIds': selectedIds.toList()..sort(),
                              },
                            );
                            if (dialogContext.mounted) {
                              Navigator.pop(dialogContext, true);
                            }
                          } catch (_) {
                            if (dialogContext.mounted) {
                              redraw(() {
                                sending = false;
                                error = 'تعذر إصدار الفاتورة. حدّث القائمة ثم أعد المحاولة.';
                              });
                            }
                          }
                        },
                  child: Text(sending ? 'جارٍ الإصدار' : 'إصدار الفاتورة'),
                ),
              ],
            );
          },
        ),
      );
      return saved ?? false;
    } finally {
      // No text controllers or patient data are persisted by this dialog.
    }
  }

  static Future<bool> payment(
    BuildContext context, DentalApi api,
    Map<String, dynamic> invoice) async {
    final total = (invoice['totalMru'] as num).toDouble();
    final paid = (invoice['paidMru'] as num).toDouble();
    final balance = total - paid;
    if (balance <= 0) return false;
    final input = TextEditingController(text: balance.toStringAsFixed(2));
    final operation = newOperationId();
    String method = 'cash';
    bool sending = false;
    String? error;
    try {
      final saved = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, redraw) => AlertDialog(
            title: const Text('تحصيل دفعة'),
            content: SizedBox(width: 390, child: Column(
              mainAxisSize: MainAxisSize.min, children: [
                Text('المتبقي: ' + balance.toStringAsFixed(2) + ' MRU'),
                const SizedBox(height: 10),
                TextField(controller: input,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'المبلغ المدفوع MRU')),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: method,
                  decoration: const InputDecoration(labelText: 'طريقة الدفع'),
                  items: const [
                    DropdownMenuItem(value: 'cash', child: Text('نقدًا')),
                    DropdownMenuItem(value: 'bankily', child: Text('Bankily')),
                    DropdownMenuItem(value: 'masrvi', child: Text('Masrvi')),
                    DropdownMenuItem(value: 'bank_transfer', child: Text('تحويل بنكي')),
                  ],
                  onChanged: sending ? null : (value) =>
                      redraw(() => method = value ?? 'cash'),
                ),
                if (error != null)
                  Text(error!, style: const TextStyle(color: Colors.red)),
              ],
            )),
            actions: [
              TextButton(
                onPressed: sending ? null : () => Navigator.pop(dialogContext, false),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: sending ? null : () async {
                  final amount = parseMru(input.text);
                  if (amount == null || amount > balance + 0.00001) {
                    redraw(() => error = 'المبلغ غير صالح أو يتجاوز المستحق.');
                    return;
                  }
                  redraw(() { sending = true; error = null; });
                  try {
                    await api.call('POST', '/api/v1/payments', {
                      'operationId': operation,
                      'invoiceId': invoice['id'],
                      'amountMru': amount,
                      'method': method,
                    });
                    if (dialogContext.mounted) Navigator.pop(dialogContext, true);
                  } catch (_) {
                    if (dialogContext.mounted) {
                      redraw(() => error = 'نتيجة الدفع غير مؤكدة. أعد المحاولة بنفس رقم العملية.');
                    }
                  } finally {
                    if (dialogContext.mounted) redraw(() => sending = false);
                  }
                },
                child: Text(sending ? 'جارٍ الحفظ' : 'تسجيل الدفعة'),
              ),
            ],
          ),
        ),
      );
      return saved ?? false;
    } finally {
      input.dispose();
    }
  }
}
