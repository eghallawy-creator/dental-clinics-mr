import 'package:powersync/powersync.dart' as ps;

/// Encrypted SQLite prototype; generated fake values only, never patient data.
/// Secrets MUST be supplied by a future OS-backed key provider, not hard-coded.
class EncryptedSyntheticLab {
  EncryptedSyntheticLab({required this.path, required this.key}) {
    if (key.length < 32) throw ArgumentError.value(key.length, 'key length', 'Minimum 32 characters');
  }

  final String path;
  final String key;
  static final schema = ps.Schema([
    ps.Table.localOnly('encrypted_fake_records', [
      ps.Column.text('fake_marker'),
    ]),
  ]);
  ps.PowerSyncDatabase? _database;

  Future<void> open() async {
    if (_database != null) throw StateError('Already open');
    final db = ps.PowerSyncDatabase(
      schema: schema, path: path, encryption: ps.EncryptionOptions(key: key),
    );
    try {
      await db.initialize();
      await db.getAll('SELECT fake_marker FROM encrypted_fake_records LIMIT 1');
      _database = db;
    } catch (_) {
      await db.close();
      rethrow;
    }
  }

  Future<void> addMarker(String value) async {
    if (!value.startsWith('FAKE-') || value.length > 120) {
      throw ArgumentError('Only synthetic FAKE records are permitted');
    }
    final db = _database ?? (throw StateError('Closed'));
    await db.execute(
      'INSERT INTO encrypted_fake_records (id, fake_marker) VALUES (?, ?)',
      [ps.uuid.v4(), value],
    );
  }

  Future<List<String>> markers() async {
    final db = _database ?? (throw StateError('Closed'));
    final data = await db.getAll(
      'SELECT fake_marker FROM encrypted_fake_records ORDER BY fake_marker LIMIT 100',
    );
    return data.map((row) => row['fake_marker'] as String).toList();
  }

  Future<void> close() async {
    final db = _database;
    _database = null;
    if (db != null) await db.close();
  }
}
