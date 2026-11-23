import 'dart:io';

import 'package:powersync/powersync.dart' as ps;

import 'clinical_device_key_vault.dart';

/// Encrypted PowerSync database with the clinic read model.
///
/// The syncable table names and columns match
/// infra/powersync-clinical/sync-config.yaml.example. Only synthetic test data
/// is used by the automated tests. Do not connect this database to production
/// patient data until the PostgreSQL stream integration tests and release gates
/// documented in docs/POWERSYNC_CLINICAL_SYNC.md pass.
class ClinicalOfflineDatabase {
  ClinicalOfflineDatabase({
    required this.path,
    required this.keyVault,
    required this.authorizeOpen,
  });

  final String path;
  final ClinicalDeviceKeyVault keyVault;

  /// Must validate the signed, device-bound offline lease before any local
  /// clinical row is opened. Unit tests inject a synthetic-only no-op callback.
  final Future<void> Function() authorizeOpen;

  ps.PowerSyncDatabase? _database;
  ClinicalDeviceKeys? _deviceKeys;

  static const schema = ps.Schema([
    ps.Table(
      'patients',
      [
        ps.Column.text('operation_id'),
        ps.Column.text('name'),
        ps.Column.text('phone'),
        ps.Column.integer('version'),
        ps.Column.text('updated_at'),
      ],
      trackPreviousValues: ps.TrackPreviousValuesOptions(
        columnFilter: ['version'],
      ),
    ),
    ps.Table('visits', [
      ps.Column.text('operation_id'),
      ps.Column.text('patient_id'),
      ps.Column.integer('tooth_fdi'),
      ps.Column.text('clinical_note'),
      ps.Column.text('occurred_at'),
    ]),
    ps.Table(
      'appointments',
      [
        ps.Column.text('operation_id'),
        ps.Column.text('patient_id'),
        ps.Column.text('dentist_id'),
        ps.Column.text('chair_id'),
        ps.Column.text('starts_at'),
        ps.Column.text('ends_at'),
        ps.Column.text('reason'),
        ps.Column.text('status'),
        ps.Column.integer('version'),
      ],
      trackPreviousValues: ps.TrackPreviousValuesOptions(
        columnFilter: ['version'],
      ),
    ),
    ps.Table('dental_chairs', [
      ps.Column.text('name'),
      ps.Column.integer('active'),
    ]),
    ps.Table('staff', [
      ps.Column.text('name'),
      ps.Column.integer('active'),
    ]),
    ps.Table('invoices', [
      ps.Column.text('patient_id'),
      ps.Column.text('operation_id'),
      ps.Column.text('total_mru'),
      ps.Column.text('description'),
    ]),
    ps.Table('payments', [
      ps.Column.text('invoice_id'),
      ps.Column.text('operation_id'),
      ps.Column.text('amount_mru'),
      ps.Column.text('method'),
    ]),
    ps.Table(
      'medical_alerts',
      [
        ps.Column.text('patient_id'),
        ps.Column.text('operation_id'),
        ps.Column.text('category'),
        ps.Column.text('name'),
        ps.Column.text('details'),
        ps.Column.text('severity'),
        ps.Column.text('status'),
        ps.Column.integer('version'),
        ps.Column.text('recorded_at'),
        ps.Column.text('resolved_at'),
      ],
      trackPreviousValues: ps.TrackPreviousValuesOptions(
        columnFilter: ['version'],
      ),
    ),
    ps.Table('tooth_findings', [
      ps.Column.text('patient_id'),
      ps.Column.text('operation_id'),
      ps.Column.integer('tooth_fdi'),
      ps.Column.text('surface'),
      ps.Column.text('condition'),
      ps.Column.text('note'),
      ps.Column.text('recorded_at'),
    ]),
    ps.Table(
      'treatment_plan_items',
      [
        ps.Column.text('patient_id'),
        ps.Column.text('operation_id'),
        ps.Column.integer('tooth_fdi'),
        ps.Column.text('procedure_name'),
        ps.Column.text('fee_mru'),
        ps.Column.text('status'),
        ps.Column.integer('version'),
        ps.Column.text('created_at'),
      ],
      trackPreviousValues: ps.TrackPreviousValuesOptions(
        columnFilter: ['version'],
      ),
    ),
    ps.Table(
      'lab_cases',
      [
        ps.Column.text('patient_id'),
        ps.Column.text('operation_id'),
        ps.Column.text('lab_name'),
        ps.Column.text('case_type'),
        ps.Column.integer('tooth_fdi'),
        ps.Column.text('shade'),
        ps.Column.text('fee_mru'),
        ps.Column.text('note'),
        ps.Column.text('status'),
        ps.Column.integer('version'),
        ps.Column.text('sent_at'),
        ps.Column.text('due_at'),
        ps.Column.text('received_at'),
        ps.Column.text('seated_at'),
        ps.Column.text('created_at'),
      ],
      trackPreviousValues: ps.TrackPreviousValuesOptions(
        columnFilter: ['version'],
      ),
    ),
    ps.Table.localOnly('sync_operation_metadata', [
      ps.Column.text('client_id'),
      ps.Column.integer('transaction_id'),
      ps.Column.integer('client_operation_id'),
      ps.Column.text('operation_id'),
      ps.Column.text('created_at'),
    ]),
    ps.Table.localOnly('sync_conflicts', [
      ps.Column.text('table_name'),
      ps.Column.text('record_id'),
      ps.Column.text('reason'),
      ps.Column.text('local_payload_json'),
      ps.Column.text('server_payload_json'),
      ps.Column.text('created_at'),
      ps.Column.text('resolved_at'),
    ]),
    ps.Table.localOnly('sync_metadata', [
      ps.Column.text('value'),
    ]),
  ]);

  bool get isOpen => _database != null;

  ClinicalDeviceKeys get deviceKeys =>
      _deviceKeys ?? (throw StateError('Clinical database is not open.'));

  ps.PowerSyncDatabase get database =>
      _database ?? (throw StateError('Clinical database is not open.'));

  static Future<bool> hasDatabaseArtifacts(String databasePath) async {
    return await File(databasePath).exists() ||
        await File('$databasePath-wal').exists() ||
        await File('$databasePath-shm').exists() ||
        await File('$databasePath-journal').exists();
  }

  Future<void> open() async {
    if (_database != null) {
      throw StateError('Clinical database is already open.');
    }

    await authorizeOpen();
    final file = File(path);
    await file.parent.create(recursive: true);
    final databaseArtifactsExist = await hasDatabaseArtifacts(path);
    final keys = await keyVault.loadOrCreate(
      databaseFileExists: databaseArtifactsExist,
    );

    final db = ps.PowerSyncDatabase(
      schema: schema,
      path: path,
      encryption: ps.EncryptionOptions(key: keys.databaseKey),
    );

    try {
      await db.initialize();
      await db.execute(
        'CREATE UNIQUE INDEX IF NOT EXISTS ux_sync_operation_metadata '
        'ON sync_operation_metadata (client_id, transaction_id, client_operation_id)',
      );
      // Force reads from protected clinical and local-only tables before publishing the handle.
      await db.getAll('SELECT id FROM patients LIMIT 0');
      await db.getAll('SELECT id FROM sync_conflicts LIMIT 0');
      await db.getAll('SELECT id FROM sync_operation_metadata LIMIT 0');
      await db.getAll('SELECT id FROM sync_metadata LIMIT 0');
      _deviceKeys = keys;
      _database = db;
    } catch (_) {
      await db.close();
      rethrow;
    }
  }

  /// Closes network replication but retains the encrypted database on disk.
  /// Use only when the user is allowed to continue offline under a valid lease.
  Future<void> disconnect() async {
    final db = _database;
    if (db != null) await db.disconnect();
  }

  /// Logout/revocation cleanup. Never erase the local database while a
  /// PowerSync mutation or unresolved conflict exists: that would silently
  /// destroy the only copy of an offline edit.
  Future<void> disconnectAndClear() async {
    final db = _database;
    if (db == null) return;
    await db.disconnect();
    final pending = (await db.getUploadQueueStats()).count;
    final conflicts = await db.getAll(
      'SELECT id FROM sync_conflicts WHERE resolved_at IS NULL LIMIT 1',
    );
    if (pending > 0 || conflicts.isNotEmpty) {
      throw StateError(
        'Clinical cache cannot be cleared while pending uploads or unresolved conflicts exist.',
      );
    }
    await db.disconnectAndClear(clearLocal: true, soft: false);
  }

  Future<void> close() async {
    final db = _database;
    if (db == null) return;
    await db.disconnect();
    await db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
    await db.close();
    _database = null;
    _deviceKeys = null;
  }

  Future<bool> isOfflineReady() async {
    final rows = await database.getAll(
      "SELECT value FROM sync_metadata WHERE id = 'offline_ready' LIMIT 1",
    );
    return rows.isNotEmpty && rows.first['value'] == 'true';
  }

  Future<void> markOfflineReady() async {
    await database.execute(
      'INSERT OR REPLACE INTO sync_metadata (id, value) VALUES (?, ?)',
      ['offline_ready', 'true'],
    );
  }

  Future<int> pendingUploadCount() async =>
      (await database.getUploadQueueStats()).count;

  Future<List<Map<String, Object?>>> unresolvedConflicts() =>
      database.getAll(
        'SELECT id, table_name, record_id, reason, local_payload_json, '
        'server_payload_json, created_at FROM sync_conflicts '
        'WHERE resolved_at IS NULL ORDER BY created_at',
      );

  Future<void> markConflictResolved(String conflictId) async {
    await database.execute(
      'UPDATE sync_conflicts SET resolved_at = ? WHERE id = ? AND resolved_at IS NULL',
      [DateTime.now().toUtc().toIso8601String(), conflictId],
    );
  }

  static String testFilePath(Directory directory) =>
      '${directory.path}${Platform.pathSeparator}dental-clinical.sqlite';
}
