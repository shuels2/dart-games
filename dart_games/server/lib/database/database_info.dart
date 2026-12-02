import 'dart:io';

import 'package:sqlite3/sqlite3.dart' as sqlite3;

import 'migration.dart';

/// Read-only facts about a database file, for the kiosk scripts.
///
/// Used by `server.exe --print-db-info <db>`: the kiosk has no SQLite
/// tool, so the backup and rollback scripts ask the server binary itself.
/// The file is opened READ-ONLY and no migration runs, so this is safe on
/// a backup copy and on a database written by a different build.
///
/// Keys: path, exists, schemaVersion (null if unreadable),
/// supportedSchemaVersion (what THIS build understands), integrity
/// ("ok" or SQLite's first complaint), playerCount, gameHistoryCount,
/// error (only when something failed).
Map<String, dynamic> readDatabaseInfo(String dbPath) {
  final info = <String, dynamic>{
    'path': dbPath,
    'exists': File(dbPath).existsSync(),
    'supportedSchemaVersion': MigrationRunner.currentVersion,
    'schemaVersion': null,
    'integrity': null,
    'playerCount': null,
    'gameHistoryCount': null,
  };
  if (info['exists'] != true) {
    info['error'] = 'database file not found';
    return info;
  }

  sqlite3.Database? db;
  try {
    db = sqlite3.sqlite3.open(dbPath, mode: sqlite3.OpenMode.readOnly);
    final integrity = db.select('PRAGMA integrity_check;');
    info['integrity'] =
        integrity.isEmpty ? 'unknown' : integrity.first.values.first.toString();
    info['schemaVersion'] = _scalar(db, 'SELECT version FROM schema_version;');
    info['playerCount'] = _scalar(db, 'SELECT COUNT(*) FROM players;');
    info['gameHistoryCount'] =
        _scalar(db, 'SELECT COUNT(*) FROM game_history;');
  } catch (e) {
    info['error'] = e.toString();
  } finally {
    db?.close();
  }
  return info;
}

/// First column of the first row, or null if the table is missing/empty.
int? _scalar(sqlite3.Database db, String sql) {
  try {
    final rows = db.select(sql);
    if (rows.isEmpty) return null;
    final v = rows.first.values.first;
    return v is int ? v : int.tryParse('$v');
  } on sqlite3.SqliteException {
    return null;
  }
}
