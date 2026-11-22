import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'clinical_offline_database.dart';

class SyncConflictsPage extends StatefulWidget {
  const SyncConflictsPage({super.key, required this.database});

  final ClinicalOfflineDatabase database;

  @override
  State<SyncConflictsPage> createState() => _SyncConflictsPageState();
}

class _SyncConflictsPageState extends State<SyncConflictsPage> {
  late Future<List<Map<String, Object?>>> _conflicts;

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

  Future<void> _copy(Map<String, Object?> row) async {
    final text = [
      'table: ${row['table_name']}',
      'record_id: ${row['record_id']}',
      'reason: ${row['reason']}',
      'local: ${row['local_payload_json']}',
      'server: ${row['server_payload_json']}',
    ].join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم نسخ تفاصيل التعارض')),
      );
    }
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
                  'التغييرات المتعارضة محفوظة محلياً بصورة مشفّرة. لا يتم دمج الملاحظات أو البيانات السريرية تلقائياً؛ راجع القيم المحلية وقيم الخادم قبل اتخاذ قرار.',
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
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton.icon(
                                onPressed: () => _copy(row),
                                icon: const Icon(Icons.copy),
                                label: const Text('نسخ التفاصيل'),
                              ),
                            ),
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
