import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:drift_flutter/drift_flutter.dart';

/// Local-only demo with GENERATED synthetic IDs, not real patient data.
/// Deliberately UNENCRYPTED. Not part of the production medical record.
class SyntheticDemoDb extends GeneratedDatabase {
  SyntheticDemoDb() : super.connect(driftDatabase(name: 'dental_mr_synthetic_demo'));
  SyntheticDemoDb.memory() : super(NativeDatabase.memory());
  SyntheticDemoDb.testFile(File file) : super(NativeDatabase(file));

  @override
  int get schemaVersion => 1;

  @override
  Iterable<TableInfo<Table, dynamic>> get allTables => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(onCreate: (m) async {
    await customStatement(
      'CREATE TABLE IF NOT EXISTS synthetic_entries ('
      'id INTEGER PRIMARY KEY AUTOINCREMENT, '
      'fake_label TEXT NOT NULL, '
      'created_at TEXT NOT NULL'
      ')',
    );
  });

  Future<void> createFakeEntry() async {
    final marker = 'FAKE-' + DateTime.now().microsecondsSinceEpoch.toString();
    await customInsert(
      'INSERT INTO synthetic_entries (fake_label, created_at) VALUES (?, ?)',
      variables: [
        Variable.withString(marker),
        Variable.withString(DateTime.now().toUtc().toIso8601String()),
      ],
    );
  }

  Future<List<String>> fakeEntries() async {
    final rows = await customSelect(
      'SELECT fake_label FROM synthetic_entries ORDER BY id DESC LIMIT 100',
    ).get();
    return rows.map((row) => row.read<String>('fake_label')).toList();
  }
}
