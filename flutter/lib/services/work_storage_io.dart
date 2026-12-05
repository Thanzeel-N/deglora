import 'dart:convert';
import 'package:sqflite/sqflite.dart';
import 'work_storage_contract.dart';

WorkStorage createWorkStorage() => SqliteWorkStorage();

class SqliteWorkStorage implements WorkStorage {
  Future<Database>? _database;
  Future<Database> get _db => _database ??= _openWithRetry();
  Future<Database> _openWithRetry() async {
    try {
      return await _open();
    } catch (_) {
      // A transient open failure must not poison every later status retry.
      _database = null;
      rethrow;
    }
  }

  Future<Database> _open() async => openDatabase(
        '${await getDatabasesPath()}/fieldwork_fieldwork.db',
        version: 1,
        onConfigure: (db) async {
          await db.execute('PRAGMA synchronous = FULL');
          // This PRAGMA returns a row; Android execSQL rejects such statements.
          await db.rawQuery('PRAGMA busy_timeout = 5000');
        },
        onCreate: (db, _) => db.execute('CREATE TABLE records ('
            'owner INTEGER NOT NULL, kind TEXT NOT NULL, id TEXT NOT NULL, '
            'payload TEXT NOT NULL, PRIMARY KEY(owner, kind, id))'),
      );
  @override
  Future<void> put(
      int owner, String kind, String id, Map<String, dynamic> data) async {
    await (await _db).insert('records',
        {'owner': owner, 'kind': kind, 'id': id, 'payload': jsonEncode(data)},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<Map<String, dynamic>?> get(int owner, String kind, String id) async {
    final rows = await (await _db).query('records',
        where: 'owner = ? AND kind = ? AND id = ?',
        whereArgs: [owner, kind, id]);
    return rows.isEmpty
        ? null
        : Map<String, dynamic>.from(
            jsonDecode(rows.first['payload'] as String));
  }

  @override
  Future<List<Map<String, dynamic>>> list(int owner, String kind) async {
    final rows = await (await _db).query('records',
        where: 'owner = ? AND kind = ?',
        whereArgs: [owner, kind],
        orderBy: 'id');
    return rows
        .map((r) =>
            Map<String, dynamic>.from(jsonDecode(r['payload'] as String)))
        .toList();
  }

  @override
  Future<void> remove(int owner, String kind, String id) async {
    await (await _db).delete('records',
        where: 'owner = ? AND kind = ? AND id = ?',
        whereArgs: [owner, kind, id]);
  }
}
