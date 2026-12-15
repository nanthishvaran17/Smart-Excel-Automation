import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// SQLite offline database helper for Smart Excel Scan.
class LocalDatabase {
  static const _dbName = 'smart_excel_scan.db';
  static const _dbVersion = 3;

  Database? _database;
  final String? customPath;

  LocalDatabase({this.customPath});

  Future<Database> get database async {
    if (_database != null && _database!.isOpen) return _database!;
    _database = await _open();
    return _database!;
  }

  Future<void> _createIndexes(Database db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_scan_results_session_time '
      'ON scan_results(session_id, scanned_at DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sync_queue_pending '
      'ON sync_queue(is_completed, queued_at ASC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_audit_entries_time '
      'ON audit_entries(timestamp DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_scan_sessions_owner_deleted '
      'ON scan_sessions(owner_id, deleted_at, updated_at DESC)',
    );
  }

  Future<Database> _open() async {
    final dbPath = customPath ?? p.join(await getDatabasesPath(), _dbName);
    return openDatabase(
      dbPath,
      version: _dbVersion,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE scan_sessions (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            excel_file_path TEXT NOT NULL,
            sheet_name TEXT NOT NULL,
            target_column TEXT NOT NULL,
            key_column_letter TEXT NOT NULL,
            value_type TEXT NOT NULL,
            mode TEXT NOT NULL,
            scanned_count INTEGER NOT NULL,
            owner_id TEXT NOT NULL,
            owner_name TEXT NOT NULL,
            is_synced INTEGER NOT NULL,
            is_pinned INTEGER NOT NULL DEFAULT 0,
            category TEXT NOT NULL DEFAULT '',
            deleted_at TEXT,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE scan_results (
            id TEXT PRIMARY KEY,
            session_id TEXT NOT NULL,
            row_key TEXT NOT NULL,
            row_label TEXT NOT NULL,
            barcode_value TEXT,
            raw_ocr_text TEXT NOT NULL,
            confirmed_value TEXT NOT NULL,
            value_type TEXT NOT NULL,
            digit_confidences_json TEXT NOT NULL,
            overall_confidence REAL NOT NULL,
            cropped_image_path TEXT NOT NULL,
            excel_row_index INTEGER,
            target_column TEXT NOT NULL,
            extra_column_values_json TEXT NOT NULL,
            is_encrypted_proof INTEGER NOT NULL,
            scanned_at TEXT NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE area_templates (
            id TEXT PRIMARY KEY,
            json_data TEXT NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE table_templates (
            id TEXT PRIMARY KEY,
            json_data TEXT NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE audit_entries (
            id TEXT PRIMARY KEY,
            session_id TEXT NOT NULL,
            record_key TEXT NOT NULL,
            field_name TEXT NOT NULL,
            old_value TEXT NOT NULL,
            new_value TEXT NOT NULL,
            changed_by_user_id TEXT NOT NULL,
            changed_by_user_name TEXT NOT NULL,
            reason TEXT NOT NULL,
            timestamp TEXT NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE ocr_corrections (
            id TEXT PRIMARY KEY,
            user_id TEXT NOT NULL,
            raw_ocr TEXT NOT NULL,
            corrected_value TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            UNIQUE(user_id, raw_ocr)
          )
        ''');

        await db.execute('''
          CREATE TABLE sync_queue (
            id TEXT PRIMARY KEY,
            payload_type TEXT NOT NULL,
            reference_id TEXT NOT NULL,
            provider TEXT NOT NULL,
            is_completed INTEGER NOT NULL,
            retry_count INTEGER NOT NULL,
            last_error TEXT,
            queued_at TEXT NOT NULL
          )
        ''');

        await _createIndexes(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await _createIndexes(db);
        }
        if (oldVersion < 3) {
          await db.execute(
            'ALTER TABLE scan_sessions ADD COLUMN is_pinned INTEGER NOT NULL DEFAULT 0',
          );
          await db.execute(
            "ALTER TABLE scan_sessions ADD COLUMN category TEXT NOT NULL DEFAULT ''",
          );
          await db.execute(
            'ALTER TABLE scan_sessions ADD COLUMN deleted_at TEXT',
          );
          await _createIndexes(db);
        }
      },
    );
  }

  Future<void> close() async {
    await _database?.close();
    _database = null;
  }
}
