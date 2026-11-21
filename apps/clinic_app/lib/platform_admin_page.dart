import 'package:material_ui/material_ui.dart';
import 'api.dart';

/// Separate platform-admin view. It exposes clinic metadata and subscription
/// administration only; patient and clinical-data endpoints are never called here.
class PlatformAdminPage extends StatefulWidget {
  const PlatformAdminPage({super.key, required this.api});
  final DentalApi api;

  @override
  State<PlatformAdminPage> createState() => _PlatformAdminPageState();
}

class _PlatformAdminPageState extends State<PlatformAdminPage> {
  Map<String, dynamic> overview = {};
  List<Map<String, dynamic>> clinics = [];
  List<Map<String, dynamic>> plans = [];
  List<Map<String, dynamic>> subscriptions = [];
  List<Map<String, dynamic>> auditEvents = [];
  bool busy = true;
  String? error;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    if (mounted) setState(() { busy = true; error = null; });
    try {
      final summary = Map<String, dynamic>.from(
        await widget.api.call('GET', '/api/v1/platform/overview') as Map,
      );
      final clinicResponse = Map<String, dynamic>.from(
        await widget.api.call('GET', '/api/v1/platform/clinics?status=all&limit=100') as Map,
      );
      final planResponse = Map<String, dynamic>.from(
        await widget.api.call('GET', '/api/v1/platform/plans') as Map,
      );
      final subscriptionResponse = Map<String, dynamic>.from(
        await widget.api.call('GET', '/api/v1/platform/subscriptions?limit=100') as Map,
      );
      final auditResponse = Map<String, dynamic>.from(
        await widget.api.call('GET', '/api/v1/platform/audit?limit=30') as Map,
      );
      List<Map<String, dynamic>> rows(Map<String, dynamic> response) =>
          (response['items'] as List<dynamic>? ?? [])
              .map((item) => Map<String, dynamic>.from(item as Map)).toList();
      if (mounted) setState(() {
        overview = summary;
        clinics = rows(clinicResponse);
        plans = rows(planResponse);
        subscriptions = rows(subscriptionResponse);
        auditEvents = rows(auditResponse);
      });
    } catch (_) {
      if (mounted) setState(() {
        error = 'تعذر تحميل لوحة المنصة. تحقق من صلاحية مدير المنصة والاتصال بالخادم.';
      });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void message(String value) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(value)),
    );
  }

  Future<void> createClinic() async {
    final name = TextEditingController();
    final ownerName = TextEditingController();
    final ownerEmail = TextEditingController();
    final ownerPassword = TextEditingController();
    final input = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('إنشاء عيادة وحساب مالكها'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: name, maxLength: 160,
                decoration: const InputDecoration(labelText: 'اسم العيادة')),
              TextField(controller: ownerName, maxLength: 160,
                decoration: const InputDecoration(labelText: 'اسم المالك')),
              TextField(controller: ownerEmail, keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'البريد الإلكتروني للمالك')),
              TextField(controller: ownerPassword, obscureText: true, maxLength: 256,
                decoration: const InputDecoration(labelText: 'كلمة مرور مؤقتة (12 حرفًا على الأقل)')),
              const SizedBox(height: 8),
              const Text('لا يرسل النظام بريدًا إلكترونيًا بعد. سلّم كلمة المرور للمالك عبر قناة آمنة.'),
            ],
          )),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, {
              'name': name.text.trim(),
              'ownerName': ownerName.text.trim(),
              'ownerEmail': ownerEmail.text.trim(),
              'ownerPassword': ownerPassword.text,
            }),
            child: const Text('إنشاء العيادة'),
          ),
        ],
      ),
    );
    name.dispose();
    ownerName.dispose();
    ownerEmail.dispose();
    ownerPassword.dispose();
    if (input == null) return;
    if (input.values.any((value) => value.trim().isEmpty) ||
        input['ownerPassword']!.length < 12) {
      message('أكمل الحقول وتأكد أن كلمة المرور لا تقل عن 12 حرفًا.');
      return;
    }
    try {
      await widget.api.call('POST', '/api/v1/platform/clinics', input);
      message('تم إنشاء العيادة وحساب المالك. العيادة تبدأ بحد حساب واحد حتى تعيين باقة.');
      await refresh();
    } catch (_) {
      message('تعذر إنشاء العيادة. تحقق من البريد؛ قد يكون مستخدمًا من قبل.');
    }
  }

  Future<void> createPlan() async {
    final code = TextEditingController();
    final name = TextEditingController();
    final description = TextEditingController();
    final price = TextEditingController(text: '0');
    final maxUsers = TextEditingController(text: '5');
    final input = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('إضافة باقة اشتراك'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: code,
                decoration: const InputDecoration(labelText: 'رمز الباقة (starter / pro)')),
              TextField(controller: name,
                decoration: const InputDecoration(labelText: 'اسم الباقة')),
              TextField(controller: description, maxLength: 500,
                decoration: const InputDecoration(labelText: 'الوصف (اختياري)')),
              TextField(controller: price, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'السعر الشهري (MRU)')),
              TextField(controller: maxUsers, keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'عدد الحسابات النشطة')),
              const SizedBox(height: 8),
              const Text('السعر بالأوقية الجديدة MRU. لا توجد بوابة دفع متصلة في هذه المرحلة.'),
            ],
          )),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, {
            'code': code.text.trim(),
            'name': name.text.trim(),
            'description': description.text.trim(),
            'price': price.text.trim(),
            'maxUsers': maxUsers.text.trim(),
          }), child: const Text('حفظ الباقة')),
        ],
      ),
    );
    code.dispose();
    name.dispose();
    description.dispose();
    price.dispose();
    maxUsers.dispose();
    if (input == null) return;
    final parsedPrice = double.tryParse(input['price']!);
    final parsedUsers = int.tryParse(input['maxUsers']!);
    if (input['code']!.isEmpty || input['name']!.isEmpty ||
        parsedPrice == null || parsedPrice < 0 ||
        parsedUsers == null || parsedUsers < 1 || parsedUsers > 500) {
      message('تحقق من رمز الباقة والسعر وعدد الحسابات.');
      return;
    }
    try {
      await widget.api.call('POST', '/api/v1/platform/plans', {
        'code': input['code'],
        'name': input['name'],
        'description': input['description']!.isEmpty ? null : input['description'],
        'monthlyPriceMru': parsedPrice,
        'maxUsers': parsedUsers,
      });
      message('تمت إضافة الباقة.');
      await refresh();
    } catch (_) {
      message('تعذر إضافة الباقة. تأكد من أن رمزها غير مستخدم.');
    }
  }

  Future<void> assignPlan(Map<String, dynamic> clinic) async {
    if (plans.where((plan) => plan['active'] == true).isEmpty) {
      message('أنشئ باقة نشطة أولًا.');
      return;
    }
    String selectedPlan = plans.firstWhere((plan) => plan['active'] == true)['id'].toString();
    String selectedStatus = 'active';
    final trialDays = TextEditingController(text: '14');
    final chosen = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('تعيين باقة: ${clinic['name']}'),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<String>(
                initialValue: selectedPlan,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'الباقة النشطة'),
                items: plans.where((plan) => plan['active'] == true).map((plan) =>
                  DropdownMenuItem<String>(
                    value: plan['id'].toString(),
                    child: Text('${plan['name']} · ${money(plan['monthlyPriceMru'])}/شهر · ${plan['maxUsers']} حسابات'),
                  )).toList(),
                onChanged: (value) {
                  if (value != null) setDialogState(() => selectedPlan = value);
                },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: selectedStatus,
                decoration: const InputDecoration(labelText: 'نوع الاشتراك'),
                items: const [
                  DropdownMenuItem(value: 'active', child: Text('نشط')),
                  DropdownMenuItem(value: 'trial', child: Text('تجريبي')),
                ],
                onChanged: (value) {
                  if (value != null) setDialogState(() => selectedStatus = value);
                },
              ),
              if (selectedStatus == 'trial')
                TextField(
                  controller: trialDays,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'مدة التجربة بالأيام (1–90)'),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, {
              'planId': selectedPlan, 'status': selectedStatus, 'trialDays': trialDays.text,
            }), child: const Text('تعيين الباقة')),
          ],
        ),
      ),
    );
    final trialDaysValue = int.tryParse(trialDays.text);
    trialDays.dispose();
    if (chosen == null) return;
    if (chosen['status'] == 'trial' &&
        (trialDaysValue == null || trialDaysValue < 1 || trialDaysValue > 90)) {
      message('مدة التجربة يجب أن تكون بين يوم و90 يومًا.');
      return;
    }
    try {
      final startsAt = DateTime.now().toUtc();
      await widget.api.call('PUT', '/api/v1/platform/clinics/${clinic['id']}/subscription', {
        'planId': chosen['planId'],
        'status': chosen['status'],
        'startsAt': startsAt.toIso8601String(),
        if (chosen['status'] == 'trial')
          'trialEndsAt': startsAt.add(Duration(days: trialDaysValue!)).toIso8601String(),
      });
      message('تم تعيين الباقة وتحديث حد الحسابات.');
      await refresh();
    } catch (_) {
      message('تعذر تعيين الباقة. تحقق من حالة العيادة والباقة.');
    }
  }

  Future<void> cancelSubscription(Map<String, dynamic> subscription) async {
    final reasonController = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('إلغاء الاشتراك'),
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(subscription['clinicName']?.toString() ?? ''),
            TextField(
              controller: reasonController,
              minLines: 2,
              maxLines: 4,
              maxLength: 300,
              decoration: const InputDecoration(
                labelText: 'سبب الإلغاء (5 أحرف على الأقل)',
                border: OutlineInputBorder(),
              ),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, reasonController.text.trim()),
            child: const Text('تأكيد إلغاء الاشتراك'),
          ),
        ],
      ),
    );
    reasonController.dispose();
    if (reason == null) return;
    if (reason.length < 5) {
      message('اكتب سببًا واضحًا لا يقل عن خمسة أحرف.');
      return;
    }
    try {
      await widget.api.call('POST',
        '/api/v1/platform/subscriptions/${subscription['id']}/cancel',
        {'reason': reason});
      message('تم إلغاء الاشتراك. لم تُحذف حسابات العيادة؛ أصبح حد الحسابات الجديدة واحدًا.');
      await refresh();
    } catch (_) {
      message('تعذر إلغاء الاشتراك؛ ربما لم يعد اشتراكًا حاليًا.');
    }
  }

  Future<void> togglePlan(Map<String, dynamic> plan) async {
    final active = plan['active'] == true;
    try {
      await widget.api.call('PUT', '/api/v1/platform/plans/${plan['id']}', {
        'name': plan['name'],
        'description': plan['description'],
        'monthlyPriceMru': plan['monthlyPriceMru'],
        'maxUsers': plan['maxUsers'],
        'active': !active,
      });
      message(active ? 'تم إيقاف الباقة عن التعيينات الجديدة.' : 'تم تفعيل الباقة.');
      await refresh();
    } catch (_) {
      message('تعذر تحديث حالة الباقة.');
    }
  }

  Future<void> changeClinic(Map<String, dynamic> clinic, bool suspend) async {
    final reasonController = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(suspend ? 'تعليق العيادة' : 'إعادة تفعيل العيادة'),
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(clinic['name']?.toString() ?? ''),
            const SizedBox(height: 12),
            TextField(
              controller: reasonController,
              minLines: 2,
              maxLines: 4,
              maxLength: 300,
              decoration: const InputDecoration(
                labelText: 'سبب الإجراء (5 أحرف على الأقل)',
                border: OutlineInputBorder(),
              ),
            ),
          ]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, reasonController.text.trim()),
            child: Text(suspend ? 'تأكيد التعليق' : 'تأكيد التفعيل'),
          ),
        ],
      ),
    );
    reasonController.dispose();
    if (reason == null) return;
    if (reason.length < 5) {
      message('يجب كتابة سبب واضح لا يقل عن خمسة أحرف.');
      return;
    }
    try {
      final id = clinic['id'].toString();
      await widget.api.call(
        'POST',
        '/api/v1/platform/clinics/$id/${suspend ? 'suspend' : 'reactivate'}',
        {'reason': reason},
      );
      message(suspend ? 'تم تعليق العيادة.' : 'تمت إعادة تفعيل العيادة.');
      await refresh();
    } catch (_) {
      message('لم يتم تنفيذ الإجراء. قد تكون حالة العيادة تغيرت؛ حدّث القائمة.');
    }
  }

  String dateLabel(dynamic value) {
    final parsed = DateTime.tryParse(value?.toString() ?? '');
    if (parsed == null) return '—';
    return parsed.toLocal().toString().split('.').first;
  }

  String money(dynamic value) {
    final amount = num.tryParse(value?.toString() ?? '') ?? 0;
    return '${amount.toStringAsFixed(2)} MRU';
  }

  Widget metric(String label, dynamic value, IconData icon) => SizedBox(
    width: 155,
    child: Card(child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 24),
        const SizedBox(height: 8),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        Text(value?.toString() ?? '0',
          style: Theme.of(context).textTheme.headlineSmall),
      ]),
    )),
  );

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: refresh,
    child: ListView(padding: const EdgeInsets.all(16), children: [
      Row(children: [
        Expanded(child: Text('إدارة المنصة',
          style: Theme.of(context).textTheme.headlineSmall)),
        IconButton(
          onPressed: busy ? null : refresh,
          tooltip: 'تحديث',
          icon: const Icon(Icons.refresh),
        ),
      ]),
      const Text('تُعرض بيانات تشغيلية عن العيادات والباقات والاشتراكات فقط. لا توجد إمكانية لفتح ملفات المرضى أو الجلسات الطبية.'),
      if (error != null) Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(error!, style: const TextStyle(color: Colors.red)),
      ),
      if (busy && overview.isEmpty)
        const Padding(
          padding: EdgeInsets.all(28),
          child: Center(child: CircularProgressIndicator()),
        )
      else
        Wrap(spacing: 8, runSpacing: 4, children: [
          metric('إجمالي العيادات', overview['totalClinics'], Icons.business_outlined),
          metric('نشطة', overview['activeClinics'], Icons.check_circle_outline),
          metric('معلّقة', overview['suspendedClinics'], Icons.pause_circle_outline),
          metric('الحسابات النشطة', overview['activeStaff'], Icons.people_outline),
          metric('الاشتراكات النشطة', overview['activeSubscriptions'], Icons.receipt_long_outlined),
          metric('فترات تجريبية', overview['trialSubscriptions'], Icons.hourglass_bottom),
          metric('الباقات النشطة', overview['activePlans'], Icons.sell_outlined),
        ]),
      const SizedBox(height: 18),
      Wrap(spacing: 8, runSpacing: 8, children: [
        FilledButton.icon(onPressed: busy ? null : createClinic,
          icon: const Icon(Icons.add_business), label: const Text('إنشاء عيادة')),
        OutlinedButton.icon(onPressed: busy ? null : createPlan,
          icon: const Icon(Icons.add_card), label: const Text('إضافة باقة')),
      ]),
      const SizedBox(height: 18),
      Text('العيادات', style: Theme.of(context).textTheme.titleLarge),
      if (clinics.isEmpty && !busy)
        const Card(child: Padding(
          padding: EdgeInsets.all(16),
          child: Text('لا توجد عيادات في الدليل بعد.'),
        )),
      for (final clinic in clinics)
        Card(child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ListTile(
              isThreeLine: true,
              leading: Icon(clinic['status'] == 'active'
                  ? Icons.business_outlined : Icons.pause_circle_outline),
              title: Text(clinic['name']?.toString() ?? 'عيادة'),
              subtitle: Text(
                'الحالة: ${clinic['status'] == 'active' ? 'نشطة' : 'معلّقة'}'
                ' · الحسابات: ${clinic['activeStaffCount']}/${clinic['maxUsers']}'
                '\nتاريخ التسجيل:  ${dateLabel(clinic['createdAt'])}'
                '${clinic['suspensionReason'] == null ? '' : '\nالسبب:  ${clinic['suspensionReason']}'}',
              ),
              trailing: clinic['status'] == 'active'
                  ? IconButton(
                      tooltip: 'تعليق العيادة',
                      icon: const Icon(Icons.pause_circle_outline),
                      onPressed: busy ? null : () => changeClinic(clinic, true),
                    )
                  : IconButton(
                      tooltip: 'إعادة التفعيل',
                      icon: const Icon(Icons.play_circle_outline),
                      onPressed: busy ? null : () => changeClinic(clinic, false),
                    ),
            ),
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 16, end: 16, bottom: 12),
              child: Wrap(spacing: 8, runSpacing: 6, children: [
                Text(clinic['subscription'] == null
                    ? 'لا توجد باقة حالية'
                    : '${clinic['subscription']['planName']} · ${clinic['subscription']['status']} · ${money(clinic['subscription']['monthlyPriceMru'])}/شهر'),
                OutlinedButton.icon(
                  onPressed: busy || clinic['status'] != 'active' ? null : () => assignPlan(clinic),
                  icon: const Icon(Icons.assignment_outlined),
                  label: const Text('تعيين باقة'),
                ),
                if (clinic['subscription'] != null)
                  TextButton.icon(
                    onPressed: busy || clinic['subscription']['isCurrent'] == false
                        ? null : () {
                          final match = subscriptions.where((item) =>
                            item['id'] == clinic['subscription']['id']);
                          if (match.isNotEmpty) cancelSubscription(match.first);
                        },
                    icon: const Icon(Icons.cancel_outlined),
                    label: const Text('إلغاء الاشتراك'),
                  ),
              ]),
            ),
          ]),
        )),
      const SizedBox(height: 18),
      Text('الباقات', style: Theme.of(context).textTheme.titleLarge),
      if (plans.isEmpty)
        const Card(child: Padding(
          padding: EdgeInsets.all(16),
          child: Text('لم تُنشأ باقات بعد. أضف الباقة الأولى لتتمكن من تعيين اشتراك لعيادة.'),
        )),
      for (final plan in plans)
        Card(child: ListTile(
          leading: Icon(plan['active'] == true ? Icons.sell_outlined : Icons.pause_circle_outline),
          title: Text('${plan['name']} · ${plan['code']}'),
          subtitle: Text(
            '${money(plan['monthlyPriceMru'])}/شهر · ${plan['maxUsers']} حسابات'
            '${plan['description'] == null ? '' : '\n${plan['description']}'}'
            '\n${plan['active'] == true ? 'نشطة للتعيينات الجديدة' : 'متوقفة للتعيينات الجديدة'}',
          ),
          trailing: TextButton(
            onPressed: busy ? null : () => togglePlan(plan),
            child: Text(plan['active'] == true ? 'إيقاف' : 'تفعيل'),
          ),
        )),
      const SizedBox(height: 18),
      Text('الاشتراكات', style: Theme.of(context).textTheme.titleLarge),
      if (subscriptions.isEmpty)
        const Card(child: Padding(
          padding: EdgeInsets.all(16),
          child: Text('لا توجد اشتراكات بعد.'),
        )),
      for (final subscription in subscriptions)
        Card(child: ListTile(
          leading: Icon(subscription['isCurrent'] == true
              ? Icons.receipt_long_outlined : Icons.history),
          title: Text('${subscription['clinicName']} · ${subscription['planName']}'),
          subtitle: Text(
            'الحالة: ${subscription['status']} · ${money(subscription['monthlyPriceMru'])}/شهر'
            '\nالحد: ${subscription['maxUsers']} حسابات · البداية: ${dateLabel(subscription['startsAt'])}'
            '${subscription['trialEndsAt'] == null ? '' : '\nنهاية التجربة: ${dateLabel(subscription['trialEndsAt'])}'}'
            '${subscription['endsAt'] == null ? '' : '\nالنهاية: ${dateLabel(subscription['endsAt'])}'}',
          ),
          trailing: subscription['isCurrent'] == true
              ? IconButton(
                  tooltip: 'إلغاء الاشتراك',
                  icon: const Icon(Icons.cancel_outlined),
                  onPressed: busy ? null : () => cancelSubscription(subscription),
                )
              : const Icon(Icons.history),
        )),
      const SizedBox(height: 18),
      Text('سجل إجراءات المنصة', style: Theme.of(context).textTheme.titleLarge),
      if (auditEvents.isEmpty)
        const Card(child: Padding(
          padding: EdgeInsets.all(16),
          child: Text('لا توجد إجراءات مسجلة بعد.'),
        )),
      for (final event in auditEvents)
        Card(child: ListTile(
          leading: const Icon(Icons.history),
          title: Text(event['action']?.toString() ?? ''),
          subtitle: Text(
            '${event['reason'] ?? ''}\n${dateLabel(event['timestamp'])}',
          ),
        )),
    ]),
  );
}
