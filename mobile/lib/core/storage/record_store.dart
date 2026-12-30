import 'dart:convert';

import 'package:flutter/foundation.dart' show compute;
import 'package:sqflite/sqflite.dart';

typedef RecordJson = Map<String, Object?>;

List<RecordJson> _decodeRecords(List<String> rows) =>
    rows.map((row) => jsonDecode(row) as RecordJson).toList();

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

  Future<RecordJson?> readOne(String collection, String id) async {
    final rows = await (await _database).query(
      'records',
      columns: ['payload'],
      where: 'collection = ? AND id = ?',
      whereArgs: [collection, id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final text = rows.single['payload'] as String;
    if (text.length > 32768) {
      return (await compute(_decodeRecords, [text])).single;
    }
    return jsonDecode(text) as RecordJson;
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
    final payloads = rows.map((row) => row['payload'] as String).toList();
    if (payloads.fold<int>(0, (n, text) => n + text.length) > 65536) {
      return compute(_decodeRecords, payloads);
    }
    return _decodeRecords(payloads);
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
