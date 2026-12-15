import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../../domain/entities/governance.dart';
import '../../domain/entities/reports.dart';
import '../../domain/entities/scanning.dart';
import '../../domain/entities/templates.dart';
import '../../domain/repositories/repositories.dart';
import '../datasources/local_database.dart';

/// Offline-first SQLite repository implementation for Smart Excel Scan.
class SqliteStorageRepository implements LocalStorageRepository {
  final LocalDatabase _dbHelper;
  bool _initialized = false;

  SqliteStorageRepository(this._dbHelper);

  @override
  Future<void> initialize() async {
    if (_initialized) return;
    final db = await _dbHelper.database;
    await _seedStarterSessionIfEmpty(db);
    _initialized = true;
  }

  Future<void> _seedStarterSessionIfEmpty(Database db) async {
    final count = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM scan_sessions'),
        ) ??
        0;
    if (count > 0) return;

    final now = DateTime.now();
    await db.insert('scan_sessions', {
      'id': 'SES-QUICK-01',
      'title': 'Quick Scan Sheet',
      'excel_file_path': 'Quick_Scan_Sheet.xlsx',
      'sheet_name': 'Sheet1',
      'target_column': 'C',
      'key_column_letter': 'A',
      'value_type': ColumnValueType.text.name,
      'mode': ScanMode.table.name,
      'scanned_count': 0,
      'owner_id': 'USR-LOCAL-01',
      'owner_name': 'User',
      'is_synced': 0,
      'is_pinned': 0,
      'category': '',
      'deleted_at': null,
      'created_at': now.toIso8601String(),
      'updated_at': now.toIso8601String(),
    });
  }

  @override
  Future<void> ensureStarterSessionForOwner({
    required String ownerId,
    required String ownerName,
  }) async {
    final db = await _dbHelper.database;
    final count = Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM scan_sessions WHERE owner_id = ?',
            [ownerId],
          ),
        ) ??
        0;
    if (count > 0) return;
    final now = DateTime.now();
    final safeTag = ownerId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
    await db.insert('scan_sessions', {
      'id': ownerId == 'USR-LOCAL-01' ? 'SES-QUICK-01' : 'SES-QUICK-$safeTag',
      'title': 'Quick Scan Sheet',
      'excel_file_path': 'Quick_Scan_Sheet.xlsx',
      'sheet_name': 'Sheet1',
      'target_column': 'C',
      'key_column_letter': 'A',
      'value_type': ColumnValueType.text.name,
      'mode': ScanMode.table.name,
      'scanned_count': 0,
      'owner_id': ownerId,
      'owner_name': ownerName.trim().isEmpty ? 'User' : ownerName.trim(),
      'is_synced': 0,
      'is_pinned': 0,
      'category': '',
      'deleted_at': null,
      'created_at': now.toIso8601String(),
      'updated_at': now.toIso8601String(),
    });
  }

  @override
  Future<List<ScanSession>> getSessions() async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'scan_sessions',
      where: 'deleted_at IS NULL',
      orderBy: 'is_pinned DESC, updated_at DESC',
    );
    return rows.map(_mapSession).toList();
  }

  @override
  Future<List<ScanSession>> getSessionsForOwner(String ownerId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'scan_sessions',
      where: 'owner_id = ? AND deleted_at IS NULL',
      whereArgs: [ownerId],
      orderBy: 'is_pinned DESC, updated_at DESC',
    );
    return rows.map(_mapSession).toList();
  }

  @override
  Future<List<ScanSession>> getTrashedSessionsForOwner(String ownerId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'scan_sessions',
      where: 'owner_id = ? AND deleted_at IS NOT NULL',
      whereArgs: [ownerId],
      orderBy: 'deleted_at DESC',
    );
    return rows.map(_mapSession).toList();
  }

  ScanSession _mapSession(Map<String, Object?> r) {
    final rawDeletedAt = r['deleted_at'] as String?;
    return ScanSession(
      id: r['id'] as String,
      title: r['title'] as String,
      excelFilePath: r['excel_file_path'] as String,
      sheetName: r['sheet_name'] as String,
      targetColumn: r['target_column'] as String,
      keyColumnLetter: (r['key_column_letter'] as String?) ?? 'A',
      valueType: ColumnValueType.values.firstWhere(
        (v) => v.name == r['value_type'],
        orElse: () => ColumnValueType.text,
      ),
      mode: ScanMode.values.firstWhere(
        (m) => m.name == r['mode'],
        orElse: () => ScanMode.table,
      ),
      scannedCount: r['scanned_count'] as int,
      ownerId: r['owner_id'] as String,
      ownerName: r['owner_name'] as String,
      isSynced: (r['is_synced'] as int) == 1,
      isPinned: ((r['is_pinned'] as int?) ?? 0) == 1,
      category: (r['category'] as String?) ?? '',
      deletedAt: rawDeletedAt != null && rawDeletedAt.isNotEmpty
          ? DateTime.tryParse(rawDeletedAt)
          : null,
      createdAt: DateTime.parse(r['created_at'] as String),
      updatedAt: DateTime.parse(r['updated_at'] as String),
    );
  }

  @override
  Future<void> saveSession(ScanSession session) async {
    final db = await _dbHelper.database;
    await db.insert(
      'scan_sessions',
      {
        'id': session.id,
        'title': session.title,
        'excel_file_path': session.excelFilePath,
        'sheet_name': session.sheetName,
        'target_column': session.targetColumn,
        'key_column_letter': session.keyColumnLetter,
        'value_type': session.valueType.name,
        'mode': session.mode.name,
        'scanned_count': session.scannedCount,
        'owner_id': session.ownerId,
        'owner_name': session.ownerName,
        'is_synced': session.isSynced ? 1 : 0,
        'is_pinned': session.isPinned ? 1 : 0,
        'category': session.category,
        'deleted_at': session.deletedAt?.toIso8601String(),
        'created_at': session.createdAt.toIso8601String(),
        'updated_at': session.updatedAt.toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> softDeleteSession(String sessionId) async {
    final db = await _dbHelper.database;
    await db.update(
      'scan_sessions',
      {'deleted_at': DateTime.now().toIso8601String(), 'is_pinned': 0},
      where: 'id = ?',
      whereArgs: [sessionId],
    );
  }

  @override
  Future<void> restoreSession(String sessionId) async {
    final db = await _dbHelper.database;
    await db.update(
      'scan_sessions',
      {
        'deleted_at': null,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [sessionId],
    );
  }

  @override
  Future<List<ScanSession>> purgeExpiredTrash({
    Duration retention = const Duration(days: 7),
  }) async {
    final db = await _dbHelper.database;
    final cutoff = DateTime.now().subtract(retention).toIso8601String();
    final expiredRows = await db.query(
      'scan_sessions',
      where: 'deleted_at IS NOT NULL AND deleted_at < ?',
      whereArgs: [cutoff],
    );
    final expired = expiredRows.map(_mapSession).toList();
    for (final s in expired) {
      await deleteSession(s.id);
    }
    return expired;
  }

  @override
  Future<void> deleteSession(String sessionId) async {
    final db = await _dbHelper.database;
    await db.delete('scan_results', where: 'session_id = ?', whereArgs: [sessionId]);
    await db.delete('audit_entries', where: 'session_id = ?', whereArgs: [sessionId]);
    await db.delete('scan_sessions', where: 'id = ?', whereArgs: [sessionId]);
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
  Future<List<ScanResult>> searchResults(String query, {int? limit}) async {
    final db = await _dbHelper.database;
    final q = '%${query.trim().toLowerCase()}%';
    const activeClause =
        'session_id IN (SELECT id FROM scan_sessions WHERE deleted_at IS NULL)';
    final rows = q == '%%'
        ? await db.query(
            'scan_results',
            where: activeClause,
            orderBy: 'scanned_at DESC',
            limit: limit,
          )
        : await db.query(
            'scan_results',
            where:
                '$activeClause AND (LOWER(row_key) LIKE ? OR LOWER(row_label) LIKE ? OR LOWER(confirmed_value) LIKE ? OR LOWER(raw_ocr_text) LIKE ? OR LOWER(extra_column_values_json) LIKE ?)',
            whereArgs: [q, q, q, q, q],
            orderBy: 'scanned_at DESC',
            limit: limit,
          );
    return rows.map(_mapResult).toList();
  }

  @override
  Future<List<ScanResult>> searchResultsForOwner(
    String query, {
    required String ownerId,
    int? limit,
  }) async {
    final db = await _dbHelper.database;
    final q = '%${query.trim().toLowerCase()}%';
    const ownerClause =
        'session_id IN (SELECT id FROM scan_sessions WHERE owner_id = ? AND deleted_at IS NULL)';
    final rows = q == '%%'
        ? await db.query(
            'scan_results',
            where: ownerClause,
            whereArgs: [ownerId],
            orderBy: 'scanned_at DESC',
            limit: limit,
          )
        : await db.query(
            'scan_results',
            where:
                '$ownerClause AND (LOWER(row_key) LIKE ? OR LOWER(row_label) LIKE ? OR LOWER(confirmed_value) LIKE ? OR LOWER(raw_ocr_text) LIKE ? OR LOWER(extra_column_values_json) LIKE ?)',
            whereArgs: [ownerId, q, q, q, q, q],
            orderBy: 'scanned_at DESC',
            limit: limit,
          );
    return rows.map(_mapResult).toList();
  }

  ScanResult _mapResult(Map<String, Object?> r) {
    final digitsJson =
        jsonDecode(r['digit_confidences_json'] as String) as List<dynamic>;
    final extraRaw =
        jsonDecode((r['extra_column_values_json'] as String?) ?? '{}')
            as Map<String, dynamic>;
    return ScanResult(
      id: r['id'] as String,
      sessionId: r['session_id'] as String,
      rowKey: r['row_key'] as String,
      rowLabel: r['row_label'] as String,
      barcodeValue: r['barcode_value'] as String?,
      rawOcrText: r['raw_ocr_text'] as String,
      confirmedValue: r['confirmed_value'] as String,
      valueType: ColumnValueType.values.firstWhere(
        (v) => v.name == r['value_type'],
        orElse: () => ColumnValueType.text,
      ),
      digitConfidences: digitsJson
          .map((e) => DigitConfidence.fromJson(e as Map<String, dynamic>))
          .toList(),
      overallConfidence: (r['overall_confidence'] as num).toDouble(),
      croppedImagePath: r['cropped_image_path'] as String,
      excelRowIndex: r['excel_row_index'] as int?,
      targetColumn: r['target_column'] as String,
      extraColumnValues: extraRaw.map((k, v) => MapEntry(k, v.toString())),
      isEncryptedProof: (r['is_encrypted_proof'] as int) == 1,
      scannedAt: DateTime.parse(r['scanned_at'] as String),
    );
  }

  Map<String, Object?> _resultToRow(ScanResult result) => {
        'id': result.id,
        'session_id': result.sessionId,
        'row_key': result.rowKey,
        'row_label': result.rowLabel,
        'barcode_value': result.barcodeValue,
        'raw_ocr_text': result.rawOcrText,
        'confirmed_value': result.confirmedValue,
        'value_type': result.valueType.name,
        'digit_confidences_json': jsonEncode(
          result.digitConfidences.map((d) => d.toJson()).toList(),
        ),
        'overall_confidence': result.overallConfidence,
        'cropped_image_path': result.croppedImagePath,
        'excel_row_index': result.excelRowIndex,
        'target_column': result.targetColumn,
        'extra_column_values_json': jsonEncode(result.extraColumnValues),
        'is_encrypted_proof': result.isEncryptedProof ? 1 : 0,
        'scanned_at': result.scannedAt.toIso8601String(),
      };

  @override
  Future<void> saveScanResult(ScanResult result) async {
    final db = await _dbHelper.database;
    await db.insert(
      'scan_results',
      _resultToRow(result),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> saveScanResultsBatch(List<ScanResult> results) async {
    if (results.isEmpty) return;
    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final result in results) {
        batch.insert(
          'scan_results',
          _resultToRow(result),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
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
  Future<void> deleteTableTemplate(String id) async {
    final db = await _dbHelper.database;
    await db.delete('table_templates', where: 'id = ?', whereArgs: [id]);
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
            recordKey: r['record_key'] as String,
            fieldName: r['field_name'] as String,
            oldValue: r['old_value'] as String,
            newValue: r['new_value'] as String,
            changedByUserId: r['changed_by_user_id'] as String,
            changedByUserName: r['changed_by_user_name'] as String,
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
        'record_key': entry.recordKey,
        'field_name': entry.fieldName,
        'old_value': entry.oldValue,
        'new_value': entry.newValue,
        'changed_by_user_id': entry.changedByUserId,
        'changed_by_user_name': entry.changedByUserName,
        'reason': entry.reason,
        'timestamp': entry.timestamp.toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<Map<String, String>> getOcrCorrections(String userId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'ocr_corrections',
      where: 'user_id = ?',
      whereArgs: [userId],
    );
    return {
      for (final r in rows)
        r['raw_ocr'] as String: r['corrected_value'] as String,
    };
  }

  @override
  Future<void> recordOcrCorrection({
    required String userId,
    required String rawOcr,
    required String correctedValue,
  }) async {
    final normalizedRaw = rawOcr.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalizedRaw.isEmpty) return;
    final db = await _dbHelper.database;
    await db.insert(
      'ocr_corrections',
      {
        'id': '${userId}_$normalizedRaw',
        'user_id': userId,
        'raw_ocr': normalizedRaw,
        'corrected_value': correctedValue.trim(),
        'updated_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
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
            provider: CloudProviderType.values.firstWhere(
              (p) => p.name == r['provider'],
              orElse: () => CloudProviderType.googleDrive,
            ),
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
      {'is_completed': 1, 'last_error': null},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  @override
  Future<void> updateSyncItemFailure({
    required String id,
    required int retryCount,
    required String lastError,
  }) async {
    final db = await _dbHelper.database;
    await db.update(
      'sync_queue',
      {
        'retry_count': retryCount,
        'last_error': lastError,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }
}
