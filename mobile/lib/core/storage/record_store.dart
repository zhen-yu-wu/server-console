import 'dart:convert';

import 'package:sqflite/sqflite.dart';

typedef RecordJson = Map<String, Object?>;

abstract interface class RecordStore {
  Future<List<RecordJson>> readAll(String collection);
  Future<void> put(String collection, String id, RecordJson value);
  Future<void> remove(String collection, String id);
}

class SqliteRecordStore implements RecordStore {
  SqliteRecordStore() : _database = _open();

  final Future<Database> _database;

  static Future<Database> _open() async {
    final directory = await getDatabasesPath();
    return openDatabase(
      '$directory/server_console.db',
      version: 1,
      onCreate: (db, _) => db.execute('''
        CREATE TABLE records (
          collection TEXT NOT NULL,
          id TEXT NOT NULL,
          payload TEXT NOT NULL,
          PRIMARY KEY (collection, id)
        )
      '''),
    );
  }

  @override
  Future<List<RecordJson>> readAll(String collection) async {
    final rows = await (await _database).query(
      'records',
      columns: ['payload'],
      where: 'collection = ?',
      whereArgs: [collection],
      orderBy: 'rowid',
    );
    return [
      for (final row in rows)
        Map<String, Object?>.from(jsonDecode(row['payload'] as String) as Map),
    ];
  }

  @override
  Future<void> put(String collection, String id, RecordJson value) async {
    await (await _database).insert('records', {
      'collection': collection,
      'id': id,
      'payload': jsonEncode(value),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> remove(String collection, String id) async {
    await (await _database).delete(
      'records',
      where: 'collection = ? AND id = ?',
      whereArgs: [collection, id],
    );
  }
}
