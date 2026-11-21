import 'dart:io';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// DEMO ONLY. This SQLite database is not encrypted. No real patient information.
class DemoPatient {
  final int id;
  final String name;
  final String phone;
  DemoPatient(this.id, this.name, this.phone);
}

class LocalDemoStore {
  LocalDemoStore({Directory? testDirectory}) : _testDirectory = testDirectory;
  final Directory? _testDirectory;
  Database? _database;
  Future<void> init() async {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
    final folder = _testDirectory ?? await getApplicationSupportDirectory();
    await folder.create(recursive: true);
    final file = path.join(folder.path, 'synthetic-demo.sqlite');
    _database = await databaseFactory.openDatabase(file, options: OpenDatabaseOptions(
      version: 1,
      onCreate: (db, version) async {
        await db.execute('CREATE TABLE demo_patients (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, phone TEXT NOT NULL)');
      },
    ));
  }
  Future<List<DemoPatient>> getPatients() async {
    final db = _database;
    if (db == null) throw StateError('Not initialized');
    final rows = await db.query('demo_patients', orderBy: 'id DESC', limit: 100);
    return rows.map((r) => DemoPatient(r['id'] as int, r['name'] as String, r['phone'] as String)).toList();
  }
  Future<void> addPatient(String name, String phone) async {
    final db = _database;
    if (db == null) throw StateError('Not initialized');
    await db.insert('demo_patients', {'name': name.trim(), 'phone': phone.trim()});
  }
  Future<void> close() async => _database?.close();
}
