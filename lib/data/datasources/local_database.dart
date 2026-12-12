import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// SQLite offline database helper for Smart Mark Scan.
class LocalDatabase {
  static const _dbName = 'smart_mark_scan.db';
  static const _dbVersion = 2;

  Database? _database;
  final String? customPath;

  LocalDatabase({this.customPath});

  Future<Database> get database async {
    if (_database != null && _database!.isOpen) return _database!;
    _database = await _open();
    return _database!;
  }

  Future<Database> _open() async {
    final dbPath = customPath ?? p.join(await getDatabasesPath(), _dbName);
    return openDatabase(
      dbPath,
      version: _dbVersion,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE subjects (
            id TEXT PRIMARY KEY,
            code TEXT NOT NULL,
            name TEXT NOT NULL,
            credits INTEGER NOT NULL,
            max_marks REAL NOT NULL,
            pass_marks REAL NOT NULL,
            semester INTEGER NOT NULL,
            is_high_risk INTEGER NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE exams (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            academic_year TEXT NOT NULL,
            exam_date TEXT NOT NULL,
            exam_type TEXT NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE students (
            id TEXT PRIMARY KEY,
            register_number TEXT NOT NULL UNIQUE,
            name TEXT NOT NULL,
            department TEXT NOT NULL,
            semester INTEGER NOT NULL,
            excel_row_index INTEGER
          )
        ''');

        await db.execute('''
          CREATE TABLE scan_sessions (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            subject_id TEXT NOT NULL,
            subject_name TEXT NOT NULL,
            exam_id TEXT NOT NULL,
            exam_name TEXT NOT NULL,
            excel_file_path TEXT NOT NULL,
            sheet_name TEXT NOT NULL,
            target_column TEXT NOT NULL,
            value_type TEXT NOT NULL,
            mode TEXT NOT NULL,
            total_expected INTEGER NOT NULL,
            scanned_count INTEGER NOT NULL,
            staff_id TEXT NOT NULL,
            staff_name TEXT NOT NULL,
            is_dual_entry_second_pass INTEGER NOT NULL,
            is_synced INTEGER NOT NULL,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE scan_results (
            id TEXT PRIMARY KEY,
            session_id TEXT NOT NULL,
            register_number TEXT NOT NULL,
            student_name TEXT NOT NULL,
            booklet_barcode TEXT,
            raw_ocr_text TEXT NOT NULL,
            confirmed_value TEXT NOT NULL,
            value_type TEXT NOT NULL,
            special_status TEXT NOT NULL,
            digit_confidences_json TEXT NOT NULL,
            overall_confidence REAL NOT NULL,
            cropped_image_path TEXT NOT NULL,
            excel_row_index INTEGER,
            target_column TEXT NOT NULL,
            question_wise_marks_json TEXT NOT NULL,
            question_sum REAL,
            has_total_mismatch INTEGER NOT NULL,
            has_dual_entry_mismatch INTEGER NOT NULL,
            dual_entry_other_value TEXT,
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
            register_number TEXT NOT NULL,
            subject_code TEXT NOT NULL,
            field_name TEXT NOT NULL,
            old_value TEXT NOT NULL,
            new_value TEXT NOT NULL,
            changed_by_user_id TEXT NOT NULL,
            changed_by_user_name TEXT NOT NULL,
            changed_by_role TEXT NOT NULL,
            reason TEXT NOT NULL,
            timestamp TEXT NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE revaluation_records (
            id TEXT PRIMARY KEY,
            register_number TEXT NOT NULL,
            student_name TEXT NOT NULL,
            subject_code TEXT NOT NULL,
            subject_name TEXT NOT NULL,
            old_mark REAL NOT NULL,
            new_mark REAL NOT NULL,
            reason TEXT NOT NULL,
            reviewed_by TEXT NOT NULL,
            reviewed_at TEXT NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE grace_rules (
            id TEXT PRIMARY KEY,
            institution_id TEXT NOT NULL,
            name TEXT NOT NULL,
            pass_mark REAL NOT NULL,
            max_grace_per_subject REAL NOT NULL,
            max_total_grace_per_semester REAL NOT NULL,
            moderation_boost_percent REAL NOT NULL,
            apply_only_if_passing_all INTEGER NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE handwriting_corrections (
            id TEXT PRIMARY KEY,
            staff_id TEXT NOT NULL,
            raw_ocr TEXT NOT NULL,
            corrected_value TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            UNIQUE(staff_id, raw_ocr)
          )
        ''');

        await db.execute('''
          CREATE TABLE notifications (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            body TEXT NOT NULL,
            target_role TEXT NOT NULL,
            is_read INTEGER NOT NULL,
            created_at TEXT NOT NULL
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

        await _createInstitutionsTable(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await _createInstitutionsTable(db);
        }
      },
    );
  }

  Future<void> _createInstitutionsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS institutions (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        code TEXT NOT NULL,
        address TEXT NOT NULL,
        department TEXT NOT NULL,
        default_pass_mark REAL NOT NULL,
        enable_dual_entry INTEGER NOT NULL,
        is_active INTEGER NOT NULL
      )
    ''');
  }

  Future<void> close() async {
    await _database?.close();
    _database = null;
  }
}
