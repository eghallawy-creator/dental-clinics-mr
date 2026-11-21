import 'dart:io';
import 'package:powersync/powersync.dart' as ps;

/// Actual PowerSync SDK in an isolated, synthetic-only lab.
/// Uses Table.localOnly so NO protected clinical record is ever cached or uploaded.
/// No remote service is configured; real cross-device sync is NOT yet implemented.
class PowerSyncSyntheticLab {
  PowerSyncSyntheticLab(this.path);
  final String path;

  static final schema = ps.Schema([
    ps.Table.localOnly('fake_events', [
      ps.Column.text('fake_label'),
      ps.Column.text('created_at'),
    ]),
  ]);

  late final ps.PowerSyncDatabase database;

  Future<void> open() async {
    database = ps.PowerSyncDatabase(schema: schema, path: path);
    await database.initialize();
  }

  Future<void> addFakeEvent() async {
    final label = 'FAKE-' + DateTime.now().microsecondsSinceEpoch.toString();
    await database.execute(
      'INSERT INTO fake_events (id, fake_label, created_at) VALUES (?, ?, ?)',
      [
        ps.Uuid.v4(),
        label,
        DateTime.now().toUtc().toIso8601String(),
      ],
    );
  }

  Future<List<String>> readFakeEvents() async {
    final rows = await database.getAll(
      'SELECT fake_label FROM fake_events ORDER BY created_at DESC LIMIT 100',
    );
    return rows.map((r) => r['fake_label'] as String).toList();
  }

  Future<void> close() => database.close();

  static String testFilePath(Directory dir) =>
      dir.path + Platform.pathSeparator + 'powersync-fake.sqlite';
}
