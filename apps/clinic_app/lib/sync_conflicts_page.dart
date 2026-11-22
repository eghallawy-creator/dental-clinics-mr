import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'clinical_offline_database.dart';

class SyncConflictsPage extends StatefulWidget {
  const SyncConflictsPage({
    super.key,
    required this.database,
    required this.api,
  });

  final ClinicalOfflineDatabase database;
  final DentalApi api;

  @override
  State<SyncConflictsPage> createState() => _SyncConflictsPageState();
}

class _SyncConflictsPageState extends State<SyncConflictsPage> {
  late Future<List<Map<String, Object?>>> _conflicts;
  String? _busyConflictId;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    _conflicts = widget.database.database.getAll(
      'SELECT id, table_name, record_id, reason, local_payload_json, '
      'server_payload_json, created_at FROM sync_conflicts '
      'WHERE resolved_at IS NULL ORDER BY created_at DESC',
    );
  }

  Map<String, dynamic>? _reapplicablePatientPatch(Map<String, Object?> row) {
    if (row['table_name'] != 'patients' || row['reason'] != 'stale_version') {
      return null;
    }
    try {
      final decoded = jsonDecode(row['local_payload_json']?.toString() ?? '');
      if (decoded is! Map) return null;
      final entry = decoded['entry'];
      if (entry is! Map ||
          entry['table'] != 'patients' ||
          entry['op'] != 'PATCH') {
        return null;
      }
      final data = entry['opData'] ?? entry['data'];
      if (data is! Map || data.isEmpty ||
          data.keys.any((key) => key != 'name' && key != 'phone')) {
        return null;
      }
      final patch = Map<String, dynamic>.from(data);
      if (patch.containsKey('name') &&
          (patch['name'] is! String ||
              (patch['name'] as String).trim().isEmpty ||
              (patch['name'] as String).length > 120)) {
        return null;
      }
      if (patch.containsKey('phone') &&
          patch['phone'] != null &&
          (patch['phone'] is! String || (patch['phone'] as String).length > 40)) {
        return null;
      }
      return patch;
    } on Object {
      return null;
    }
  }

  Future<bool> _confirmResolution(
    Map<String, Object?> row, {
    required bool reapplyLocal,
  }) async {
    final title = reapplyLocal
        ? 'إعادة تطبيق التعديل المحلي؟'
        : 'اعتماد أحدث نسخة من الخادم؟';
    final message = reapplyLocal
        ? 'سيُعاد تطبيق الحقول التي عدّلتها على أحدث إصدار محفوظ في الخادم، مع فحص رقم الإصدار لمنع الكتابة فوق تعديل متزامن جديد.'
        : 'سيُغلق هذا التعارض مع الاحتفاظ بسجل العملية المحلية الأصلية للمراجعة.';
    return await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(title),
            content: Text(message),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('تأكيد'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _resolve(
    Map<String, Object?> row, {
    required bool reapplyLocal,
  }) async {
    final conflictId = row['id']?.toString();
    final patientId = row['record_id']?.toString();
    if (conflictId == null || patientId == null || _busyConflictId != null) {
      return;
    }
    final patch = reapplyLocal ? _reapplicablePatientPatch(row) : null;
    if (reapplyLocal && patch == null) {
      _showMessage('لا يمكن إعادة تطبيق هذه العملية تلقائياً بأمان.');
      return;
    }

    setState(() => _busyConflictId = conflictId);
    try {
      // Always read the latest server version immediately before a manual
      // resolution. The existing PUT endpoint enforces optimistic concurrency.
      final current = await widget.api.call(
        'GET',
        '/api/v1/patients/$patientId',
      ) as Map<String, dynamic>;

      if (reapplyLocal) {
        final localPatch = patch!;
        final candidateName = localPatch.containsKey('name')
            ? localPatch['name']
            : current['name'];
        final candidatePhone = localPatch.containsKey('phone')
            ? localPatch['phone']
            : current['phone'];
        final version = current['version'];
        if (candidateName is! String ||
            candidateName.trim().isEmpty ||
            candidateName.length > 120 ||
            (candidatePhone != null && candidatePhone is! String) ||
            (candidatePhone is String && candidatePhone.length > 40) ||
            version is! int ||
            version < 1) {
          throw StateError('بيانات الخادم أو التعديل المحلي غير صالحة.');
        }
        final targetName = candidateName;
        final targetPhone = candidatePhone as String?;

        // If a previous attempt committed but its response was lost, this
        // read-before-write comparison makes the action idempotent by desired
        // patient state instead of blindly repeating a stale version.
        if (current['name'] != targetName || current['phone'] != targetPhone) {
          await widget.api.call(
            'PUT',
            '/api/v1/patients/$patientId',
            {
              'version': version,
              'name': targetName,
              'phone': targetPhone,
            },
          );
        }

        final confirmed = await widget.api.call(
          'GET',
          '/api/v1/patients/$patientId',
        ) as Map<String, dynamic>;
        if (confirmed['name'] != targetName ||
            confirmed['phone'] != targetPhone) {
          throw StateError('تغيّر سجل المريض مجدداً؛ أعد تحميل التعارض قبل المحاولة.');
        }
      }

      // For "keep server", the successful GET above proves that the server
      // record still exists. The next PowerSync download converges the cache.
      await widget.database.markConflictResolved(conflictId);
      if (!mounted) return;
      setState(_reload);
      _showMessage(
        reapplyLocal
            ? 'تمت إعادة تطبيق التعديل والتحقق من النسخة الخادمية.'
            : 'تم اعتماد أحدث نسخة خادمية؛ سيكتمل تحديث الذاكرة المحلية مع المزامنة.',
      );
    } catch (exception) {
      _showMessage('لم يُغلق التعارض؛ بقي محفوظاً للمراجعة: $exception');
    } finally {
      if (mounted) setState(() => _busyConflictId = null);
    }
  }

  void _showMessage(String value) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(value)),
    );
  }

  Future<void> _requestResolution(
    Map<String, Object?> row, {
    required bool reapplyLocal,
  }) async {
    if (!await _confirmResolution(row, reapplyLocal: reapplyLocal)) return;
    if (!mounted) return;
    await _resolve(row, reapplyLocal: reapplyLocal);
  }

  Future<void> _copy(Map<String, Object?> row) async {
    final text = [
      'table: ${row['table_name']}',
      'record_id: ${row['record_id']}',
      'reason: ${row['reason']}',
      'local: ${row['local_payload_json']}',
      'server: ${row['server_payload_json']}',
    ].join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    _showMessage('تم نسخ تفاصيل التعارض');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('تعارضات المزامنة'),
        actions: [
          IconButton(
            tooltip: 'تحديث',
            onPressed: () => setState(_reload),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, Object?>>>(
        future: _conflicts,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(child: Text('تعذر قراءة التعارضات: ${snapshot.error}'));
          }
          final rows = snapshot.data ?? const <Map<String, Object?>>[];
          if (rows.isEmpty) {
            return const Center(child: Text('لا توجد تعارضات غير محلولة.'));
          }
          return Column(
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'لا تُدمج الملاحظات أو البيانات السريرية تلقائياً. يمكن حل تعارض إصدار بيانات المريض باعتماد أحدث نسخة خادمية أو إعادة تطبيق الحقول المحلية بعد قراءة أحدث إصدار والتحقق من رقم النسخة.',
                  textAlign: TextAlign.center,
                ),
              ),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: rows.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final row = rows[index];
                    final conflictId = row['id']?.toString();
                    final busy = conflictId != null && _busyConflictId == conflictId;
                    final isPatientVersionConflict =
                        row['table_name'] == 'patients' &&
                        row['reason'] == 'stale_version';
                    final canReapply = _reapplicablePatientPatch(row) != null;
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              '${row['table_name']} • ${row['record_id']}',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            const SizedBox(height: 4),
                            Text('السبب: ${row['reason']}'),
                            Text('التاريخ: ${row['created_at']}'),
                            ExpansionTile(
                              tilePadding: EdgeInsets.zero,
                              title: const Text('عرض القيم المحلية والخادمية'),
                              children: [
                                const Align(
                                  alignment: Alignment.centerRight,
                                  child: Text('العملية المحلية'),
                                ),
                                SelectableText(row['local_payload_json']?.toString() ?? ''),
                                const SizedBox(height: 8),
                                const Align(
                                  alignment: Alignment.centerRight,
                                  child: Text('رد الخادم'),
                                ),
                                SelectableText(row['server_payload_json']?.toString() ?? ''),
                              ],
                            ),
                            if (isPatientVersionConflict) ...[
                              Wrap(
                                alignment: WrapAlignment.end,
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  OutlinedButton(
                                    onPressed: busy
                                        ? null
                                        : () => _requestResolution(
                                              row,
                                              reapplyLocal: false,
                                            ),
                                    child: const Text('اعتماد نسخة الخادم'),
                                  ),
                                  if (canReapply)
                                    FilledButton(
                                      onPressed: busy
                                          ? null
                                          : () => _requestResolution(
                                                row,
                                                reapplyLocal: true,
                                              ),
                                      child: const Text('إعادة تطبيق تعديلي'),
                                    ),
                                ],
                              ),
                            ] else
                              const Text(
                                'هذا النوع من التعارض لا يملك مسار دمج آلياً آمناً؛ احتفظ به للمراجعة السريرية أو الإدارية.',
                              ),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton.icon(
                                onPressed: () => _copy(row),
                                icon: const Icon(Icons.copy),
                                label: const Text('نسخ التفاصيل'),
                              ),
                            ),
                            if (busy)
                              const LinearProgressIndicator(),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
