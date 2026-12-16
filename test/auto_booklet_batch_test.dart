import 'dart:io';

import 'package:excel/excel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_mark_scan/app.dart';
import 'package:smart_mark_scan/data/services/excel_service.dart';
import 'package:smart_mark_scan/data/services/ocr_service.dart';
import 'package:smart_mark_scan/data/services/table_detector_service.dart';
import 'package:smart_mark_scan/data/services/tts_voice_service.dart';
import 'package:smart_mark_scan/domain/entities/governance.dart';
import 'package:smart_mark_scan/domain/entities/reports.dart';
import 'package:smart_mark_scan/domain/entities/scanning.dart';
import 'package:smart_mark_scan/domain/entities/templates.dart';
import 'package:smart_mark_scan/domain/repositories/repositories.dart';
import 'package:smart_mark_scan/domain/services/validation_engine.dart';
import 'package:smart_mark_scan/presentation/providers/app_providers.dart';
import 'package:smart_mark_scan/presentation/screens/scan_screen.dart';
import 'package:smart_mark_scan/presentation/widgets/scan_to_sheet_popup.dart';

class _TestStorageRepo implements LocalStorageRepository {
  final List<ScanSession> _sessions = [
    ScanSession(
      id: 'SES-BOOKLET',
      title: 'Booklet Marks',
      excelFilePath: 'Booklet_Marks.xlsx',
      sheetName: 'Sheet1',
      targetColumn: 'C',
      valueType: ColumnValueType.text,
      mode: ScanMode.table,
      scannedCount: 0,
      ownerId: 'USR-1',
      ownerName: 'Staff',
      createdAt: DateTime(2026, 12, 1),
      updatedAt: DateTime(2026, 12, 1),
    ),
  ];
  final List<ScanResult> _results = [];
  final List<AuditEntry> _audits = [];
  final List<SyncQueueItem> _syncQueue = [];

  @override
  Future<void> initialize() async {}

  @override
  Future<List<ScanSession>> getSessions() async =>
      _sessions.where((s) => !s.isTrashed).toList();

  @override
  Future<List<ScanSession>> getSessionsForOwner(String ownerId) async =>
      _sessions.where((s) => s.ownerId == ownerId && !s.isTrashed).toList();

  @override
  Future<List<ScanSession>> getTrashedSessionsForOwner(String ownerId) async =>
      _sessions.where((s) => s.ownerId == ownerId && s.isTrashed).toList();

  @override
  Future<void> ensureStarterSessionForOwner({
    required String ownerId,
    required String ownerName,
  }) async {}

  @override
  Future<void> saveSession(ScanSession session) async {
    final idx = _sessions.indexWhere((s) => s.id == session.id);
    if (idx >= 0) {
      _sessions[idx] = session;
    } else {
      _sessions.insert(0, session);
    }
  }

  @override
  Future<void> softDeleteSession(String sessionId) async {}

  @override
  Future<void> restoreSession(String sessionId) async {}

  @override
  Future<List<ScanSession>> purgeExpiredTrash({
    Duration retention = const Duration(days: 7),
  }) async =>
      const [];

  @override
  Future<void> deleteSession(String sessionId) async {
    _sessions.removeWhere((s) => s.id == sessionId);
  }

  @override
  Future<List<ScanResult>> getResultsForSession(String sessionId) async =>
      _results.where((r) => r.sessionId == sessionId).toList();

  @override
  Future<List<ScanResult>> searchResults(String query, {int? limit}) async =>
      List.of(_results);

  @override
  Future<List<ScanResult>> searchResultsForOwner(
    String query, {
    required String ownerId,
    int? limit,
  }) async =>
      List.of(_results);

  @override
  Future<void> saveScanResult(ScanResult result) async {
    _results.removeWhere((r) => r.id == result.id);
    _results.add(result);
  }

  @override
  Future<void> saveScanResultsBatch(List<ScanResult> results) async {
    for (final r in results) {
      await saveScanResult(r);
    }
  }

  @override
  Future<void> deleteScanResult(String resultId) async {
    _results.removeWhere((r) => r.id == resultId);
  }

  @override
  Future<List<AreaTemplate>> getAreaTemplates() async => const [];

  @override
  Future<void> saveAreaTemplate(AreaTemplate template) async {}

  @override
  Future<void> deleteAreaTemplate(String id) async {}

  @override
  Future<List<TableTemplate>> getTableTemplates() async => const [];

  @override
  Future<void> saveTableTemplate(TableTemplate template) async {}

  @override
  Future<void> deleteTableTemplate(String id) async {}

  @override
  Future<List<AuditEntry>> getAuditEntries() async => List.of(_audits);

  @override
  Future<void> addAuditEntry(AuditEntry entry) async => _audits.add(entry);

  @override
  Future<Map<String, String>> getOcrCorrections(String userId) async => const {};

  @override
  Future<void> recordOcrCorrection({
    required String userId,
    required String rawOcr,
    required String correctedValue,
  }) async {}

  @override
  Future<List<SyncQueueItem>> getPendingSyncItems() async => List.of(_syncQueue);

  @override
  Future<void> enqueueSyncItem(SyncQueueItem item) async =>
      _syncQueue.add(item);

  @override
  Future<void> markSyncItemCompleted(String id) async {}

  @override
  Future<void> updateSyncItemFailure({
    required String id,
    required int retryCount,
    required String lastError,
  }) async {}
}

class _NoopTtsService extends TtsVoiceService {
  @override
  Future<void> speakConfirmation({
    required String label,
    required String value,
    required String languageCode,
  }) async {}

  @override
  Future<void> stop() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'extractConfiguredColumnsFromOcr handles booklet multiline labels, fraction marks, and existing column mapping',
    () {
      final ocrSvc = OcrService(ValidationEngine());
      final ocr = ocrSvc.interpretRecognizedText(
        rawText:
            'ABC COLLEGE OF ENGINEERING\nRegister Number\n21CS045\nStudent Name KARTHIK R\nSubject: DBMS\nTotal Marks: 84 / 100',
        valueType: ColumnValueType.text,
      );

      final defaultCols = TableDetectorService.extractConfiguredColumnsFromOcr(
        ocr: ocr,
        targetHeaders: const ['Reg No', 'Mark'],
      );
      expect(defaultCols, {'A': '21CS045', 'B': '84'});

      final existingSheetCols =
          TableDetectorService.extractConfiguredColumnsFromOcr(
        ocr: ocr,
        targetHeaders: const ['Reg No', 'Mark'],
        columnLettersByHeader: const {'Reg No': 'B', 'Mark': 'D'},
      );
      expect(existingSheetCols, {'B': '21CS045', 'D': '84'});
    },
  );

  test(
    'ExcelService.appendColumnValuesRow updates matched student row without duplicating and supports undo',
    () async {
      final tempDir = Directory.systemTemp.createTempSync('sms_booklet_key_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final excelSvc =
          ExcelService(documentsDirectoryProvider: () async => tempDir);
      final path = await excelSvc.createNewWorkbook(
        title: 'Class_Marks',
        sheetName: 'Marks',
        headers: const ['S.No', 'Reg No', 'Student Name', 'Mark'],
        initialRows: const [
          ['1', '21CS045', 'Karthik', '70'],
          ['2', '21CS046', 'Meena', ''],
        ],
      );

      // Update existing student 21CS046's Mark in Col D (without creating a 3rd row)
      final updatedRow = await excelSvc.appendColumnValuesRow(
        filePath: path,
        sheetName: 'Marks',
        columnValues: const {'B': '21CS046', 'D': '92'},
        columnTypes: const {'D': ColumnValueType.number},
        rowKey: '21CS046',
        keyColumnLetter: 'B',
        matchByKey: true,
      );
      expect(updatedRow, 2);

      // Append a brand new student 21CS099
      final appendedRow = await excelSvc.appendColumnValuesRow(
        filePath: path,
        sheetName: 'Marks',
        columnValues: const {'B': '21CS099', 'D': '81'},
        columnTypes: const {'D': ColumnValueType.number},
        rowKey: '21CS099',
        keyColumnLetter: 'B',
        matchByKey: true,
      );
      expect(appendedRow, 3);

      var preview = await excelSvc.inspectWorkbook(path);
      expect(preview.totalDataRows, 3);
      expect(preview.sampleRows[1], ['2', '21CS046', 'Meena', '92']);
      expect(preview.sampleRows[2][1], '21CS099');
      expect(preview.sampleRows[2][3], '81');

      // Undo the 21CS099 write, then undo the 21CS046 update
      await excelSvc.undoLastWrite();
      await excelSvc.undoLastWrite();
      preview = await excelSvc.inspectWorkbook(path);
      expect(preview.sampleRows[1][3], '');
    },
  );

  testWidgets(
    'ScanScreen Required Fields setup turns on Auto Booklet scan and writes configured fields straight to Excel',
    (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('sms_booklet_ui_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final storage = _TestStorageRepo();
      final excelSvc =
          ExcelService(documentsDirectoryProvider: () async => tempDir);

      final container = ProviderContainer(
        overrides: [
          storageRepositoryProvider.overrideWithValue(storage),
          excelServiceProvider.overrideWithValue(excelSvc),
          ttsVoiceServiceProvider.overrideWithValue(_NoopTtsService()),
        ],
      );
      addTearDown(container.dispose);

      await tester.runAsync(() async {
        await container.read(workspaceProvider.notifier).loadAll();
      });

      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const SmartMarkScanApp(homeOverride: ScanScreen()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      // Tap the Required Fields setup pill on ScanScreen to configure fields once
      await tester.tap(find.byKey(const Key('auto_fields_setup_pill')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.text('Required Fields (Auto Scan)'), findsOneWidget);
      expect(find.text('Marks (Reg + Mark)'), findsOneWidget);

      await tester.ensureVisible(find.text('Marks (Reg + Mark)'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text('Marks (Reg + Mark)'));
      await tester.pump(const Duration(milliseconds: 50));

      final startBtn = find.textContaining('Start Auto-Scan');
      await tester.ensureVisible(startBtn);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(startBtn);
      for (var i = 0; i < 60; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump(const Duration(milliseconds: 50));
        if (find
            .textContaining('Auto Booklet ON (Reg No, Mark)')
            .evaluate()
            .isNotEmpty) {
          break;
        }
      }

      expect(find.textContaining('Auto Booklet ON (Reg No, Mark)'), findsOneWidget);
      expect(
        container.read(workspaceProvider).activeSession?.mode,
        ScanMode.document,
      );

      // Scan booklet sample — must save directly to Excel with zero popup
      await tester.tap(find.text('Test Sample'));
      await tester.pump();
      for (var i = 0; i < 240; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 50));
        if (container
            .read(workspaceProvider)
            .activeSessionResults
            .isNotEmpty) {
          break;
        }
      }
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(ScanToSheetPopup), findsNothing);
      expect(find.text('#1: INV-101 → 1250'), findsOneWidget);
      expect(find.text('Saved #1: INV-101 → 1250 ✓'), findsOneWidget);
      expect(find.text('View Excel'), findsOneWidget);

      await tester.runAsync(() async {
        final ws = container.read(workspaceProvider);
        final excelPath = ws.activeSession!.excelFilePath;
        final workbook =
            Excel.decodeBytes(await File(excelPath).readAsBytes());
        final sheet = workbook[ws.activeSession!.sheetName];
        expect(sheet.rows[0][0]?.value.toString(), 'Reg No');
        expect(sheet.rows[0][1]?.value.toString(), 'Mark');
        expect(sheet.rows[1][0]?.value.toString(), 'INV-101');
        expect(sheet.rows[1][1]?.value.toString(), '1250');
      });
      expect(tester.takeException(), isNull);
    },
  );
}
