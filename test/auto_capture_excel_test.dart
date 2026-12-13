import 'dart:io';

import 'package:excel/excel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:smart_mark_scan/app.dart';
import 'package:smart_mark_scan/data/services/excel_service.dart';
import 'package:smart_mark_scan/data/services/tts_voice_service.dart';
import 'package:smart_mark_scan/domain/entities/academic.dart';
import 'package:smart_mark_scan/domain/entities/governance.dart';
import 'package:smart_mark_scan/domain/entities/reports.dart';
import 'package:smart_mark_scan/domain/entities/scanning.dart';
import 'package:smart_mark_scan/domain/entities/templates.dart';
import 'package:smart_mark_scan/domain/repositories/repositories.dart';
import 'package:smart_mark_scan/presentation/providers/app_providers.dart';
import 'package:smart_mark_scan/presentation/screens/result_bottom_sheet.dart';
import 'package:smart_mark_scan/presentation/screens/scan_screen.dart';

class _InMemoryStorageRepo implements LocalStorageRepository {
  final List<Student> _students = [
    const Student(
      id: 'STU-1',
      registerNumber: '24CS001',
      name: 'Aarav',
      department: 'Computer Science',
      excelRowIndex: 1,
    ),
    const Student(
      id: 'STU-2',
      registerNumber: '24CS002',
      name: 'Bala',
      department: 'Computer Science',
      excelRowIndex: 2,
    ),
  ];
  final List<Subject> _subjects = [
    const Subject(
      id: 'SUB-CS301',
      code: 'CS301',
      name: 'Data Structures',
      credits: 4,
      maxMarks: 100,
      passMarks: 40,
      semester: 3,
    ),
  ];
  final List<Exam> _exams = [
    Exam(
      id: 'EXM-1',
      name: 'Midsem',
      examType: 'Internal',
      academicYear: '2026-27',
      examDate: DateTime(2026, 12, 1),
    ),
  ];
  final List<ScanSession> _sessions = [
    ScanSession(
      id: 'SES-1',
      title: 'CS301 • Midsem',
      subjectId: 'SUB-CS301',
      subjectName: 'Data Structures',
      examId: 'EXM-1',
      examName: 'Midsem',
      excelFilePath: 'Sample_Mark_Sheet.xlsx',
      sheetName: 'Marks',
      targetColumn: 'C',
      valueType: ColumnValueType.number,
      mode: ScanMode.booklet,
      totalExpected: 2,
      scannedCount: 0,
      staffId: 'USR-1',
      staffName: 'Staff',
      createdAt: DateTime(2026, 12, 1),
      updatedAt: DateTime(2026, 12, 1),
    ),
  ];
  final List<ScanResult> _results = [];
  final List<AuditEntry> _audits = [];
  final List<AppNotification> _notifications = [];
  final List<SyncQueueItem> _syncQueue = [];

  @override
  Future<void> initialize() async {}

  @override
  Future<List<Subject>> getSubjects() async => _subjects;

  @override
  Future<List<Exam>> getExams() async => _exams;

  @override
  Future<List<Student>> getStudents() async => _students;

  @override
  Future<Student?> findStudentByRegisterNumber(String regNo) async {
    final target = regNo.trim().toUpperCase();
    for (final s in _students) {
      if (s.registerNumber.toUpperCase() == target) return s;
    }
    return null;
  }

  @override
  Future<void> upsertStudents(List<Student> students) async {}

  @override
  Future<List<ScanSession>> getSessions() async => List.of(_sessions);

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
  Future<List<ScanResult>> getResultsForSession(String sessionId) async =>
      _results.where((r) => r.sessionId == sessionId).toList();

  @override
  Future<List<ScanResult>> searchResults(String query) async => List.of(_results);

  @override
  Future<void> saveScanResult(ScanResult result) async {
    _results.removeWhere((r) => r.id == result.id);
    _results.add(result);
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
  Future<List<AuditEntry>> getAuditEntries() async => List.of(_audits);

  @override
  Future<void> addAuditEntry(AuditEntry entry) async => _audits.add(entry);

  @override
  Future<List<RevaluationRecord>> getRevaluationRecords() async => const [];

  @override
  Future<void> saveRevaluationRecord(RevaluationRecord record) async {}

  @override
  Future<GraceRule> getGraceRule() async =>
      const GraceRule(id: 'GR-1', name: 'Default');

  @override
  Future<void> saveGraceRule(GraceRule rule) async {}

  @override
  Future<Map<String, String>> getHandwritingCorrections(String staffId) async =>
      const {};

  @override
  Future<void> recordHandwritingCorrection({
    required String staffId,
    required String rawOcr,
    required String correctedValue,
  }) async {}

  @override
  Future<List<AppNotification>> getNotifications() async =>
      List.of(_notifications);

  @override
  Future<void> addNotification(AppNotification notification) async =>
      _notifications.add(notification);

  @override
  Future<void> markAllNotificationsRead() async {}

  @override
  Future<List<SyncQueueItem>> getPendingSyncItems() async =>
      List.of(_syncQueue);

  @override
  Future<void> enqueueSyncItem(SyncQueueItem item) async =>
      _syncQueue.add(item);

  @override
  Future<void> markSyncItemCompleted(String id) async {}

  @override
  Future<List<InstitutionConfig>> getInstitutions() async => const [
        InstitutionConfig(
          id: 'INST-1',
          name: 'Test College',
          code: 'TC-1',
          address: 'Coimbatore',
        ),
      ];

  @override
  Future<InstitutionConfig?> getActiveInstitution() async =>
      const InstitutionConfig(
        id: 'INST-1',
        name: 'Test College',
        code: 'TC-1',
        address: 'Coimbatore',
      );

  @override
  Future<void> saveInstitution(
    InstitutionConfig config, {
    bool setActive = true,
  }) async {}

  @override
  Future<void> setActiveInstitution(String institutionId) async {}
}

class _NoopTtsService extends TtsVoiceService {
  @override
  Future<void> speakConfirmation({
    required String registerNumber,
    required String value,
    required String languageCode,
  }) async {}

  @override
  Future<void> stop() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  testWidgets(
    'Auto Capture on ScanScreen saves verified sample mark directly into Excel without modal confirmation',
    (tester) async {
      final tempDir =
          Directory.systemTemp.createTempSync('sms_autocap_test_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final storage = _InMemoryStorageRepo();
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

      // Enable Auto Capture to Excel
      await tester.tap(find.text('Auto'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.textContaining('Auto Excel ON'), findsOneWidget);

      // Trigger Test Sample while Auto Capture is ON -> saves directly to Excel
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

      // ResultBottomSheet must NOT open for high-confidence auto-capture
      expect(find.byType(ResultBottomSheet), findsNothing);
      expect(
        find.textContaining('Auto-saved 24CS001 → 85'),
        findsAtLeastNWidgets(1),
      );

      // Verify the actual .xlsx file on disk contains 85 in Col C for 24CS001
      await tester.runAsync(() async {
        final ws = container.read(workspaceProvider);
        final excelPath = ws.activeSession!.excelFilePath;
        final workbook =
            Excel.decodeBytes(await File(excelPath).readAsBytes());
        final sheet = workbook[ws.activeSession!.sheetName];
        expect(sheet.rows[1][0]?.value.toString(), '24CS001');
        expect(sheet.rows[1][2]?.value.toString(), '85');
      });

      // Re-scanning the same sample in Auto mode skips duplicate cleanly
      await tester.tap(find.text('Test Sample'));
      await tester.pump();
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 50));
        if (find
            .textContaining('Already in Excel: 24CS001')
            .evaluate()
            .isNotEmpty) {
          break;
        }
      }
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('Already in Excel: 24CS001'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
