import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../../domain/entities/academic.dart';
import '../../domain/entities/governance.dart';
import '../../domain/entities/reports.dart';
import '../../domain/entities/scanning.dart';
import '../../domain/entities/templates.dart';
import '../../domain/repositories/repositories.dart';
import '../../domain/services/future_hooks.dart';
import '../datasources/local_database.dart';

/// Offline-first SQLite repository implementation.
class SqliteStorageRepository implements LocalStorageRepository {
  final LocalDatabase _dbHelper;
  bool _initialized = false;

  SqliteStorageRepository(this._dbHelper);

  @override
  Future<void> initialize() async {
    if (_initialized) return;
    final db = await _dbHelper.database;
    await _seedInstitutionsIfEmpty(db);
    await _seedIfEmpty(db);
    _initialized = true;
  }

  Future<void> _seedInstitutionsIfEmpty(Database db) async {
    final count = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM institutions'),
        ) ??
        0;
    if (count > 0) return;

    final batch = db.batch();
    batch.insert('institutions', {
      'id': 'INST-001',
      'name': 'Sample College of Engineering',
      'code': 'SCE-101',
      'address': 'Coimbatore, Tamil Nadu',
      'department': 'Computer Science',
      'default_pass_mark': 40.0,
      'enable_dual_entry': 1,
      'is_active': 1,
    });
    await batch.commit(noResult: true);
  }

  Future<void> _seedIfEmpty(Database db) async {
    final subjectCount =
        Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM subjects')) ??
            0;
    if (subjectCount > 0) return;

    final batch = db.batch();

    final subjects = [
      const Subject(
        id: 'SUB-CS301',
        code: 'CS301',
        name: 'Data Structures & Algorithms',
        credits: 4,
        maxMarks: 100,
        passMarks: 40,
        semester: 3,
        isHighRisk: true,
      ),
    ];

    for (final s in subjects) {
      batch.insert('subjects', {
        'id': s.id,
        'code': s.code,
        'name': s.name,
        'credits': s.credits,
        'max_marks': s.maxMarks,
        'pass_marks': s.passMarks,
        'semester': s.semester,
        'is_high_risk': s.isHighRisk ? 1 : 0,
      });
    }

    final exams = [
      Exam(
        id: 'EXM-2026-01',
        name: 'Sample Semester Exam 2026',
        academicYear: '2026-2027',
        examDate: DateTime(2026, 12, 10),
        examType: 'End Semester',
      ),
    ];

    for (final e in exams) {
      batch.insert('exams', {
        'id': e.id,
        'name': e.name,
        'academic_year': e.academicYear,
        'exam_date': e.examDate.toIso8601String(),
        'exam_type': e.examType,
      });
    }

    // Keep one clean sample student ready to test out of the box; no bulk dummy roster.
    batch.insert('students', {
      'id': 'STU-01',
      'register_number': '24CS001',
      'name': 'Sample Student 1',
      'department': 'Computer Science',
      'semester': 3,
      'excel_row_index': 1,
    });

    batch.insert('grace_rules', {
      'id': 'GR-DEFAULT',
      'institution_id': 'INST-001',
      'name': 'College Grace Rule (Max 5/subject, 10/sem)',
      'pass_mark': 40.0,
      'max_grace_per_subject': 5.0,
      'max_total_grace_per_semester': 10.0,
      'moderation_boost_percent': 0.0,
      'apply_only_if_passing_all': 0,
    });

    final now = DateTime.now();
    batch.insert('scan_sessions', {
      'id': 'SES-SAMPLE-01',
      'title': 'Sample Session • CS301',
      'subject_id': 'SUB-CS301',
      'subject_name': 'Data Structures & Algorithms',
      'exam_id': 'EXM-2026-01',
      'exam_name': 'Sample Semester Exam 2026',
      'excel_file_path': 'Sample_Mark_Sheet.xlsx',
      'sheet_name': 'Marks',
      'target_column': 'C',
      'value_type': ColumnValueType.number.name,
      'mode': ScanMode.booklet.name,
      'total_expected': 1,
      'scanned_count': 0,
      'staff_id': 'USR-STAFF-01',
      'staff_name': 'Staff',
      'is_dual_entry_second_pass': 0,
      'is_synced': 0,
      'created_at': now.toIso8601String(),
      'updated_at': now.toIso8601String(),
    });

    final defaultTemplate = AreaTemplate(
      id: 'TPL-BOOKLET-TOTAL',
      name: 'Sample Booklet Total Box',
      subjectCode: 'CS301',
      targetColumn: 'C',
      valueType: ColumnValueType.number,
      area: NormalizedRect.defaultBookletBox,
      maxMarks: 100,
      createdAt: now,
    );
    batch.insert('area_templates', {
      'id': defaultTemplate.id,
      'json_data': jsonEncode(defaultTemplate.toJson()),
    });

    await batch.commit(noResult: true);
  }

  @override
  Future<List<Subject>> getSubjects() async {
    final db = await _dbHelper.database;
    final rows = await db.query('subjects', orderBy: 'code ASC');
    return rows
        .map(
          (r) => Subject(
            id: r['id'] as String,
            code: r['code'] as String,
            name: r['name'] as String,
            credits: r['credits'] as int,
            maxMarks: (r['max_marks'] as num).toDouble(),
            passMarks: (r['pass_marks'] as num).toDouble(),
            semester: r['semester'] as int,
            isHighRisk: (r['is_high_risk'] as int) == 1,
          ),
        )
        .toList();
  }

  @override
  Future<List<Exam>> getExams() async {
    final db = await _dbHelper.database;
    final rows = await db.query('exams', orderBy: 'exam_date DESC');
    return rows
        .map(
          (r) => Exam(
            id: r['id'] as String,
            name: r['name'] as String,
            academicYear: r['academic_year'] as String,
            examDate: DateTime.parse(r['exam_date'] as String),
            examType: r['exam_type'] as String,
          ),
        )
        .toList();
  }

  @override
  Future<List<Student>> getStudents() async {
    final db = await _dbHelper.database;
    final rows = await db.query('students', orderBy: 'register_number ASC');
    return rows.map(_mapStudent).toList();
  }

  Student _mapStudent(Map<String, Object?> r) => Student(
        id: r['id'] as String,
        registerNumber: r['register_number'] as String,
        name: r['name'] as String,
        department: r['department'] as String,
        semester: r['semester'] as int,
        excelRowIndex: r['excel_row_index'] as int?,
      );

  @override
  Future<void> upsertStudents(List<Student> students) async {
    final db = await _dbHelper.database;
    final batch = db.batch();
    for (final s in students) {
      batch.insert(
        'students',
        {
          'id': s.id,
          'register_number': s.registerNumber,
          'name': s.name,
          'department': s.department,
          'semester': s.semester,
          'excel_row_index': s.excelRowIndex,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  @override
  Future<Student?> findStudentByRegisterNumber(String registerNumber) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'students',
      where: 'UPPER(register_number) = ?',
      whereArgs: [registerNumber.trim().toUpperCase()],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _mapStudent(rows.first);
  }

  @override
  Future<List<ScanSession>> getSessions() async {
    final db = await _dbHelper.database;
    final rows = await db.query('scan_sessions', orderBy: 'updated_at DESC');
    return rows.map(_mapSession).toList();
  }

  ScanSession _mapSession(Map<String, Object?> r) => ScanSession(
        id: r['id'] as String,
        title: r['title'] as String,
        subjectId: r['subject_id'] as String,
        subjectName: r['subject_name'] as String,
        examId: r['exam_id'] as String,
        examName: r['exam_name'] as String,
        excelFilePath: r['excel_file_path'] as String,
        sheetName: r['sheet_name'] as String,
        targetColumn: r['target_column'] as String,
        valueType: ColumnValueType.values.byName(r['value_type'] as String),
        mode: ScanMode.values.byName(r['mode'] as String),
        totalExpected: r['total_expected'] as int,
        scannedCount: r['scanned_count'] as int,
        staffId: r['staff_id'] as String,
        staffName: r['staff_name'] as String,
        isDualEntrySecondPass: (r['is_dual_entry_second_pass'] as int) == 1,
        isSynced: (r['is_synced'] as int) == 1,
        createdAt: DateTime.parse(r['created_at'] as String),
        updatedAt: DateTime.parse(r['updated_at'] as String),
      );

  @override
  Future<void> saveSession(ScanSession session) async {
    final db = await _dbHelper.database;
    await db.insert(
      'scan_sessions',
      {
        'id': session.id,
        'title': session.title,
        'subject_id': session.subjectId,
        'subject_name': session.subjectName,
        'exam_id': session.examId,
        'exam_name': session.examName,
        'excel_file_path': session.excelFilePath,
        'sheet_name': session.sheetName,
        'target_column': session.targetColumn,
        'value_type': session.valueType.name,
        'mode': session.mode.name,
        'total_expected': session.totalExpected,
        'scanned_count': session.scannedCount,
        'staff_id': session.staffId,
        'staff_name': session.staffName,
        'is_dual_entry_second_pass': session.isDualEntrySecondPass ? 1 : 0,
        'is_synced': session.isSynced ? 1 : 0,
        'created_at': session.createdAt.toIso8601String(),
        'updated_at': session.updatedAt.toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<List<ScanResult>> getResultsForSession(String sessionId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'scan_results',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'scanned_at DESC',
    );
    return rows.map(_mapResult).toList();
  }

  @override
  Future<List<ScanResult>> searchResults(String query) async {
    final db = await _dbHelper.database;
    final q = '%${query.trim().toLowerCase()}%';
    final rows = q == '%%'
        ? await db.query('scan_results', orderBy: 'scanned_at DESC')
        : await db.query(
            'scan_results',
            where:
                'LOWER(register_number) LIKE ? OR LOWER(student_name) LIKE ? OR LOWER(confirmed_value) LIKE ?',
            whereArgs: [q, q, q],
            orderBy: 'scanned_at DESC',
          );
    return rows.map(_mapResult).toList();
  }

  ScanResult _mapResult(Map<String, Object?> r) {
    final digitsJson =
        jsonDecode(r['digit_confidences_json'] as String) as List<dynamic>;
    final qMarksJson =
        jsonDecode(r['question_wise_marks_json'] as String) as List<dynamic>;
    return ScanResult(
      id: r['id'] as String,
      sessionId: r['session_id'] as String,
      registerNumber: r['register_number'] as String,
      studentName: r['student_name'] as String,
      bookletBarcode: r['booklet_barcode'] as String?,
      rawOcrText: r['raw_ocr_text'] as String,
      confirmedValue: r['confirmed_value'] as String,
      valueType: ColumnValueType.values.byName(r['value_type'] as String),
      specialStatus:
          MarkSpecialStatus.values.byName(r['special_status'] as String),
      digitConfidences: digitsJson
          .map((e) => DigitConfidence.fromJson(e as Map<String, dynamic>))
          .toList(),
      overallConfidence: (r['overall_confidence'] as num).toDouble(),
      croppedImagePath: r['cropped_image_path'] as String,
      excelRowIndex: r['excel_row_index'] as int?,
      targetColumn: r['target_column'] as String,
      questionWiseMarks:
          qMarksJson.map((e) => (e as num).toDouble()).toList(),
      questionSum: (r['question_sum'] as num?)?.toDouble(),
      hasTotalMismatch: (r['has_total_mismatch'] as int) == 1,
      hasDualEntryMismatch: (r['has_dual_entry_mismatch'] as int) == 1,
      dualEntryOtherValue: r['dual_entry_other_value'] as String?,
      isEncryptedProof: (r['is_encrypted_proof'] as int) == 1,
      scannedAt: DateTime.parse(r['scanned_at'] as String),
    );
  }

  @override
  Future<void> saveScanResult(ScanResult result) async {
    final db = await _dbHelper.database;
    await db.insert(
      'scan_results',
      {
        'id': result.id,
        'session_id': result.sessionId,
        'register_number': result.registerNumber,
        'student_name': result.studentName,
        'booklet_barcode': result.bookletBarcode,
        'raw_ocr_text': result.rawOcrText,
        'confirmed_value': result.confirmedValue,
        'value_type': result.valueType.name,
        'special_status': result.specialStatus.name,
        'digit_confidences_json': jsonEncode(
          result.digitConfidences.map((d) => d.toJson()).toList(),
        ),
        'overall_confidence': result.overallConfidence,
        'cropped_image_path': result.croppedImagePath,
        'excel_row_index': result.excelRowIndex,
        'target_column': result.targetColumn,
        'question_wise_marks_json': jsonEncode(result.questionWiseMarks),
        'question_sum': result.questionSum,
        'has_total_mismatch': result.hasTotalMismatch ? 1 : 0,
        'has_dual_entry_mismatch': result.hasDualEntryMismatch ? 1 : 0,
        'dual_entry_other_value': result.dualEntryOtherValue,
        'is_encrypted_proof': result.isEncryptedProof ? 1 : 0,
        'scanned_at': result.scannedAt.toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> deleteScanResult(String resultId) async {
    final db = await _dbHelper.database;
    await db.delete('scan_results', where: 'id = ?', whereArgs: [resultId]);
  }

  @override
  Future<List<AreaTemplate>> getAreaTemplates() async {
    final db = await _dbHelper.database;
    final rows = await db.query('area_templates');
    return rows
        .map(
          (r) => AreaTemplate.fromJson(
            jsonDecode(r['json_data'] as String) as Map<String, dynamic>,
          ),
        )
        .toList();
  }

  @override
  Future<void> saveAreaTemplate(AreaTemplate template) async {
    final db = await _dbHelper.database;
    await db.insert(
      'area_templates',
      {'id': template.id, 'json_data': jsonEncode(template.toJson())},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> deleteAreaTemplate(String id) async {
    final db = await _dbHelper.database;
    await db.delete('area_templates', where: 'id = ?', whereArgs: [id]);
  }

  @override
  Future<List<TableTemplate>> getTableTemplates() async {
    final db = await _dbHelper.database;
    final rows = await db.query('table_templates');
    return rows
        .map(
          (r) => TableTemplate.fromJson(
            jsonDecode(r['json_data'] as String) as Map<String, dynamic>,
          ),
        )
        .toList();
  }

  @override
  Future<void> saveTableTemplate(TableTemplate template) async {
    final db = await _dbHelper.database;
    await db.insert(
      'table_templates',
      {'id': template.id, 'json_data': jsonEncode(template.toJson())},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<List<AuditEntry>> getAuditEntries() async {
    final db = await _dbHelper.database;
    final rows = await db.query('audit_entries', orderBy: 'timestamp DESC');
    return rows
        .map(
          (r) => AuditEntry(
            id: r['id'] as String,
            sessionId: r['session_id'] as String,
            registerNumber: r['register_number'] as String,
            subjectCode: r['subject_code'] as String,
            fieldName: r['field_name'] as String,
            oldValue: r['old_value'] as String,
            newValue: r['new_value'] as String,
            changedByUserId: r['changed_by_user_id'] as String,
            changedByUserName: r['changed_by_user_name'] as String,
            changedByRole: r['changed_by_role'] as String,
            reason: r['reason'] as String,
            timestamp: DateTime.parse(r['timestamp'] as String),
          ),
        )
        .toList();
  }

  @override
  Future<void> addAuditEntry(AuditEntry entry) async {
    final db = await _dbHelper.database;
    await db.insert(
      'audit_entries',
      {
        'id': entry.id,
        'session_id': entry.sessionId,
        'register_number': entry.registerNumber,
        'subject_code': entry.subjectCode,
        'field_name': entry.fieldName,
        'old_value': entry.oldValue,
        'new_value': entry.newValue,
        'changed_by_user_id': entry.changedByUserId,
        'changed_by_user_name': entry.changedByUserName,
        'changed_by_role': entry.changedByRole,
        'reason': entry.reason,
        'timestamp': entry.timestamp.toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<List<RevaluationRecord>> getRevaluationRecords() async {
    final db = await _dbHelper.database;
    final rows =
        await db.query('revaluation_records', orderBy: 'reviewed_at DESC');
    return rows
        .map(
          (r) => RevaluationRecord(
            id: r['id'] as String,
            registerNumber: r['register_number'] as String,
            studentName: r['student_name'] as String,
            subjectCode: r['subject_code'] as String,
            subjectName: r['subject_name'] as String,
            oldMark: (r['old_mark'] as num).toDouble(),
            newMark: (r['new_mark'] as num).toDouble(),
            reason: r['reason'] as String,
            reviewedBy: r['reviewed_by'] as String,
            reviewedAt: DateTime.parse(r['reviewed_at'] as String),
          ),
        )
        .toList();
  }

  @override
  Future<void> saveRevaluationRecord(RevaluationRecord record) async {
    final db = await _dbHelper.database;
    await db.insert(
      'revaluation_records',
      {
        'id': record.id,
        'register_number': record.registerNumber,
        'student_name': record.studentName,
        'subject_code': record.subjectCode,
        'subject_name': record.subjectName,
        'old_mark': record.oldMark,
        'new_mark': record.newMark,
        'reason': record.reason,
        'reviewed_by': record.reviewedBy,
        'reviewed_at': record.reviewedAt.toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<GraceRule> getGraceRule() async {
    final db = await _dbHelper.database;
    final rows = await db.query('grace_rules', limit: 1);
    if (rows.isEmpty) {
      return const GraceRule(
        id: 'GR-DEFAULT',
        name: 'Default Grace Rule',
      );
    }
    final r = rows.first;
    return GraceRule(
      id: r['id'] as String,
      institutionId: r['institution_id'] as String,
      name: r['name'] as String,
      passMark: (r['pass_mark'] as num).toDouble(),
      maxGracePerSubject: (r['max_grace_per_subject'] as num).toDouble(),
      maxTotalGracePerSemester:
          (r['max_total_grace_per_semester'] as num).toDouble(),
      moderationBoostPercent:
          (r['moderation_boost_percent'] as num).toDouble(),
      applyOnlyIfPassingAllSubjects:
          (r['apply_only_if_passing_all'] as int) == 1,
    );
  }

  @override
  Future<void> saveGraceRule(GraceRule rule) async {
    final db = await _dbHelper.database;
    await db.insert(
      'grace_rules',
      {
        'id': rule.id,
        'institution_id': rule.institutionId,
        'name': rule.name,
        'pass_mark': rule.passMark,
        'max_grace_per_subject': rule.maxGracePerSubject,
        'max_total_grace_per_semester': rule.maxTotalGracePerSemester,
        'moderation_boost_percent': rule.moderationBoostPercent,
        'apply_only_if_passing_all':
            rule.applyOnlyIfPassingAllSubjects ? 1 : 0,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<Map<String, String>> getHandwritingCorrections(String staffId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'handwriting_corrections',
      where: 'staff_id = ?',
      whereArgs: [staffId],
    );
    return {
      for (final r in rows)
        r['raw_ocr'] as String: r['corrected_value'] as String,
    };
  }

  @override
  Future<void> recordHandwritingCorrection({
    required String staffId,
    required String rawOcr,
    required String correctedValue,
  }) async {
    final db = await _dbHelper.database;
    await db.insert(
      'handwriting_corrections',
      {
        'id': '${staffId}_$rawOcr',
        'staff_id': staffId,
        'raw_ocr': rawOcr.trim(),
        'corrected_value': correctedValue.trim(),
        'updated_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<List<AppNotification>> getNotifications() async {
    final db = await _dbHelper.database;
    final rows = await db.query('notifications', orderBy: 'created_at DESC');
    return rows
        .map(
          (r) => AppNotification(
            id: r['id'] as String,
            title: r['title'] as String,
            body: r['body'] as String,
            targetRole: r['target_role'] as String,
            isRead: (r['is_read'] as int) == 1,
            createdAt: DateTime.parse(r['created_at'] as String),
          ),
        )
        .toList();
  }

  @override
  Future<void> addNotification(AppNotification notification) async {
    final db = await _dbHelper.database;
    await db.insert(
      'notifications',
      {
        'id': notification.id,
        'title': notification.title,
        'body': notification.body,
        'target_role': notification.targetRole,
        'is_read': notification.isRead ? 1 : 0,
        'created_at': notification.createdAt.toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> markAllNotificationsRead() async {
    final db = await _dbHelper.database;
    await db.update('notifications', {'is_read': 1});
  }

  @override
  Future<List<SyncQueueItem>> getPendingSyncItems() async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'sync_queue',
      where: 'is_completed = 0',
      orderBy: 'queued_at ASC',
    );
    return rows
        .map(
          (r) => SyncQueueItem(
            id: r['id'] as String,
            payloadType: r['payload_type'] as String,
            referenceId: r['reference_id'] as String,
            provider: CloudProviderType.values.byName(r['provider'] as String),
            isCompleted: (r['is_completed'] as int) == 1,
            retryCount: r['retry_count'] as int,
            lastError: r['last_error'] as String?,
            queuedAt: DateTime.parse(r['queued_at'] as String),
          ),
        )
        .toList();
  }

  @override
  Future<void> enqueueSyncItem(SyncQueueItem item) async {
    final db = await _dbHelper.database;
    await db.insert(
      'sync_queue',
      {
        'id': item.id,
        'payload_type': item.payloadType,
        'reference_id': item.referenceId,
        'provider': item.provider.name,
        'is_completed': item.isCompleted ? 1 : 0,
        'retry_count': item.retryCount,
        'last_error': item.lastError,
        'queued_at': item.queuedAt.toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> markSyncItemCompleted(String id) async {
    final db = await _dbHelper.database;
    await db.update(
      'sync_queue',
      {'is_completed': 1},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  @override
  Future<List<InstitutionConfig>> getInstitutions() async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'institutions',
      orderBy: 'is_active DESC, name ASC',
    );
    return rows.map(_rowToInstitution).toList();
  }

  @override
  Future<InstitutionConfig?> getActiveInstitution() async {
    final db = await _dbHelper.database;
    final active = await db.query(
      'institutions',
      where: 'is_active = 1',
      limit: 1,
    );
    if (active.isNotEmpty) {
      return _rowToInstitution(active.first);
    }
    final all = await db.query('institutions', limit: 1);
    if (all.isEmpty) return null;
    return _rowToInstitution(all.first);
  }

  @override
  Future<void> saveInstitution(
    InstitutionConfig institution, {
    bool setActive = false,
  }) async {
    final db = await _dbHelper.database;
    if (setActive) {
      await db.update('institutions', {'is_active': 0});
    }
    await db.insert(
      'institutions',
      {
        'id': institution.id,
        'name': institution.name,
        'code': institution.code,
        'address': institution.address,
        'department': institution.department,
        'default_pass_mark': institution.defaultPassMark,
        'enable_dual_entry': institution.enableDualEntryForHighRisk ? 1 : 0,
        'is_active': setActive ? 1 : 0,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> setActiveInstitution(String institutionId) async {
    final db = await _dbHelper.database;
    final batch = db.batch();
    batch.update('institutions', {'is_active': 0});
    batch.update(
      'institutions',
      {'is_active': 1},
      where: 'id = ?',
      whereArgs: [institutionId],
    );
    await batch.commit(noResult: true);
  }

  InstitutionConfig _rowToInstitution(Map<String, Object?> r) {
    return InstitutionConfig(
      id: r['id'] as String,
      name: r['name'] as String,
      code: r['code'] as String,
      address: r['address'] as String,
      department: (r['department'] as String?) ?? 'Computer Science',
      defaultPassMark: (r['default_pass_mark'] as num?)?.toDouble() ?? 40.0,
      enableDualEntryForHighRisk: (r['enable_dual_entry'] as int?) == 1,
    );
  }
}

/// SQLite-backed multi-college / multi-department tenancy adapter.
class SqliteMultiInstitutionAdapter implements MultiInstitutionAdapter {
  final LocalStorageRepository _storage;

  SqliteMultiInstitutionAdapter(this._storage);

  @override
  Future<List<InstitutionConfig>> listInstitutions() =>
      _storage.getInstitutions();

  @override
  Future<void> switchInstitution(String institutionId) =>
      _storage.setActiveInstitution(institutionId);
}
