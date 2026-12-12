import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path/path.dart' as p;
import 'package:smart_mark_scan/app.dart';
import 'package:smart_mark_scan/data/datasources/local_database.dart';
import 'package:smart_mark_scan/data/repositories/local_storage_repository.dart';
import 'package:smart_mark_scan/data/repositories/sync_backup_repository.dart';
import 'package:smart_mark_scan/data/services/auth_security_service.dart';
import 'package:smart_mark_scan/data/services/excel_service.dart';
import 'package:smart_mark_scan/data/services/omr_auto_grader_service.dart';
import 'package:smart_mark_scan/data/services/pdf_report_service.dart';
import 'package:smart_mark_scan/data/services/table_detector_service.dart';
import 'package:smart_mark_scan/domain/entities/academic.dart';
import 'package:smart_mark_scan/domain/entities/reports.dart';
import 'package:smart_mark_scan/domain/entities/scanning.dart';
import 'package:smart_mark_scan/domain/services/future_hooks.dart';
import 'package:smart_mark_scan/presentation/screens/omr_grader_sheet.dart';
import 'package:smart_mark_scan/presentation/screens/template_designer_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeCloudProvider implements CloudBackupProvider {
  @override
  final CloudProviderType providerType;
  final List<String> uploadedFiles = [];

  _FakeCloudProvider(this.providerType);

  @override
  Future<bool> isConnected() async => true;

  @override
  Future<String> uploadEncryptedArchive({
    required String fileName,
    required Uint8List encryptedBytes,
  }) async {
    uploadedFiles.add(fileName);
    return 'gdrive://mock-$fileName';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  test('1. Cloud Sync stages AES-256 fallback & uploads via CloudBackupProvider',
      () async {
    final tempDir = await Directory.systemTemp.createTemp('sms_sync_test_');
    addTearDown(() => tempDir.delete(recursive: true));

    final db = LocalDatabase(customPath: p.join(tempDir.path, 'test.db'));
    final storage = SqliteStorageRepository(db);
    await storage.initialize();
    final security = AuthSecurityService();

    await security.saveCloudAccessToken('googleDrive', 'ya29.test-token');
    expect(
      await security.readCloudAccessToken('googleDrive'),
      'ya29.test-token',
    );

    final fakeDrive = _FakeCloudProvider(CloudProviderType.googleDrive);
    final syncRepo = SyncBackupRepository(
      storage,
      security,
      directoryProvider: () async => tempDir,
      providers: {
        CloudProviderType.googleDrive: fakeDrive,
        CloudProviderType.oneDrive:
            LocalEncryptedBackupProvider(CloudProviderType.oneDrive, directoryProvider: () async => tempDir),
        CloudProviderType.localBundle:
            LocalEncryptedBackupProvider(CloudProviderType.localBundle, directoryProvider: () async => tempDir),
      },
    );

    await syncRepo.queueForSync(payloadType: 'result', referenceId: 'RES-1');
    final summary = await syncRepo.runEncryptedBackupAndSync(
      CloudProviderType.googleDrive,
    );

    expect(summary.uploadedToCloud, isTrue);
    expect(summary.syncedCount, 1);
    expect(summary.pendingCount, 0);
    expect(fakeDrive.uploadedFiles, hasLength(1));
    expect(summary.latestBackupPath, startsWith('gdrive://mock-'));

    await db.close();
  });

  test('2. OMR Auto-Grader detects shaded bubbles and applies negative marking',
      () async {
    final omr = OmrAutoGraderService();
    final key = OmrAutoGraderService.parseAnswerKey(
      '1:A, 2:C, 3:B, 4:D, 5:A, 6:B, 7:C, 8:D, 9:A, 10:B',
    );

    // Question 8 intentionally shaded A instead of D (9 right, 1 wrong)
    final imageBytes = OmrAutoGraderService.generateSampleOmrSheetBytes(
      shadedAnswers: const {
        1: 'A',
        2: 'C',
        3: 'B',
        4: 'D',
        5: 'A',
        6: 'B',
        7: 'C',
        8: 'A',
        9: 'A',
        10: 'B',
      },
    );

    final eval = await omr.evaluateFromBytes(
      imageBytes: imageBytes,
      answerKey: key,
      questionCount: 10,
      marksPerCorrect: 2.0,
      negativePenalty: 0.5,
    );

    expect(eval.correctCount, 9);
    expect(eval.wrongCount, 1);
    expect(eval.unansweredCount, 0);
    expect(eval.totalScore, 17.5);
  });

  test('3. AI Predictor computes multi-factor arrear risk scores and factors',
      () async {
    final predictor = WeightedTrendPerformancePredictor();
    final summaries = [
      const StudentResultSummary(
        registerNumber: '24CS001',
        studentName: 'Aarav',
        subjects: [
          SubjectGradeOutcome(
            subjectCode: 'CS301',
            subjectName: 'DSA',
            credits: 4,
            rawMark: 88,
            graceApplied: 0,
            finalMark: 88,
            maxMarks: 100,
            gradeLetter: 'A+',
            gradePoint: 9,
            isArrear: false,
          ),
        ],
        sgpa: 9.0,
        cgpa: 8.9,
        arrearSubjects: [],
      ),
      const StudentResultSummary(
        registerNumber: '24CS003',
        studentName: 'Karthik',
        subjects: [
          SubjectGradeOutcome(
            subjectCode: 'CS301',
            subjectName: 'DSA',
            credits: 4,
            rawMark: 32,
            graceApplied: 0,
            finalMark: 32,
            maxMarks: 100,
            gradeLetter: 'RA',
            gradePoint: 0,
            isArrear: true,
          ),
          SubjectGradeOutcome(
            subjectCode: 'MA301',
            subjectName: 'Discrete Math',
            credits: 4,
            rawMark: 42,
            graceApplied: 0,
            finalMark: 42,
            maxMarks: 100,
            gradeLetter: 'C',
            gradePoint: 5,
            isArrear: false,
          ),
        ],
        sgpa: 2.5,
        cgpa: 5.1,
        arrearSubjects: ['CS301'],
      ),
    ];

    final preds = await predictor.predictCohortRisk(
      historicalSummaries: summaries,
      priorSgpasByRegister: {
        '24CS003': [5.8],
      },
    );

    expect(preds.first.registerNumber, '24CS003');
    expect(preds.first.riskBand, 'High Arrear Risk');
    expect(preds.first.riskScore, greaterThanOrEqualTo(50));
    expect(preds.first.factors, isNotEmpty);
    expect(preds.last.riskBand, 'On Track');
  });

  test('4. Multi-Institution Tenancy persists, lists, and switches tenants',
      () async {
    final tempDir = await Directory.systemTemp.createTemp('sms_tenant_test_');
    addTearDown(() => tempDir.delete(recursive: true));

    final db = LocalDatabase(customPath: p.join(tempDir.path, 'tenant.db'));
    final storage = SqliteStorageRepository(db);
    await storage.initialize();
    final adapter = SqliteMultiInstitutionAdapter(storage);

    final list = await adapter.listInstitutions();
    expect(list.length, greaterThanOrEqualTo(1));

    await storage.saveInstitution(
      const InstitutionConfig(
        id: 'INST-002',
        name: 'Anna University Regional Campus',
        code: 'AURC-2104',
        address: 'Madurai',
        department: 'IT',
      ),
      setActive: false,
    );
    await adapter.switchInstitution('INST-002');
    final active = await storage.getActiveInstitution();
    expect(active?.id, 'INST-002');
    expect(active?.code, 'AURC-2104');

    await storage.saveInstitution(
      const InstitutionConfig(
        id: 'INST-003',
        name: 'PSG College of Technology',
        code: 'PSG-101',
        address: 'Coimbatore',
        department: 'AI & DS',
      ),
      setActive: true,
    );
    final newlyActive = await storage.getActiveInstitution();
    expect(newlyActive?.id, 'INST-003');
    expect(newlyActive?.department, 'AI & DS');

    await db.close();
  });

  test('5. PDF QR verification detects tampering & ERP JSON/XML export cleanly',
      () async {
    final tempDir = await Directory.systemTemp.createTemp('sms_erp_test_');
    addTearDown(() => tempDir.delete(recursive: true));

    const inst = InstitutionConfig(
      id: 'INST-001',
      name: 'Test Engineering College',
      code: 'TEC-4120',
      address: 'Chennai',
    );
    final session = ScanSession(
      id: 'SES-1',
      title: 'CS301 Marks',
      subjectId: 'SUB-CS301',
      subjectName: 'Data Structures',
      examId: 'EXM-1',
      examName: 'Nov 2026',
      excelFilePath: 'CS301.xlsx',
      sheetName: 'Marks',
      targetColumn: 'C',
      valueType: ColumnValueType.number,
      mode: ScanMode.booklet,
      totalExpected: 1,
      scannedCount: 1,
      staffId: 'USR-1',
      staffName: 'Dr. Kavitha',
      createdAt: DateTime(2026, 12, 1),
      updatedAt: DateTime(2026, 12, 1),
    );
    final results = [
      ScanResult(
        id: 'RES-1',
        sessionId: 'SES-1',
        registerNumber: '24CS001',
        studentName: 'Aarav',
        rawOcrText: '86',
        confirmedValue: '86',
        valueType: ColumnValueType.number,
        digitConfidences: const [
          DigitConfidence(character: '8', confidence: 0.96),
          DigitConfidence(character: '6', confidence: 0.96),
        ],
        overallConfidence: 0.96,
        croppedImagePath: '',
        targetColumn: 'C',
        scannedAt: DateTime(2026, 12, 1),
      ),
    ];
    const analytics = ClassAnalytics(
      totalStudents: 1,
      appearedCount: 1,
      absentCount: 0,
      passCount: 1,
      failCount: 0,
      malpracticeCount: 0,
      withheldCount: 0,
      classAverage: 86,
      highestMark: 86,
      topperName: 'Aarav',
      topperRegisterNumber: '24CS001',
      gradeDistribution: {'A+': 1},
      scoreBuckets: [0, 0, 0, 0, 1],
    );

    final pdfSvc = PdfReportService();
    final pdfBytes = await pdfSvc.buildResultSheetPdf(
      institution: inst,
      session: session,
      results: results,
      analytics: analytics,
    );
    expect(pdfBytes.length, greaterThan(1000));

    final qrPayload = PdfReportService.buildVerificationPayload(
      institution: inst,
      session: session,
      results: results,
    );
    expect(
      PdfReportService.verifyPdfPayloadJson(
        qrJson: qrPayload,
        institution: inst,
        session: session,
        results: results,
      ),
      isTrue,
    );

    // Tamper mark 86 -> 96 and confirm verification fails
    final tamperedResults = [
      results.first.copyWith(confirmedValue: '96'),
    ];
    expect(
      PdfReportService.verifyPdfPayloadJson(
        qrJson: qrPayload,
        institution: inst,
        session: session,
        results: tamperedResults,
      ),
      isFalse,
    );

    final excelSvc = ExcelService();
    final jsonPath = await excelSvc.exportResultsToUniversityErpJson(
      institution: inst,
      session: session,
      results: results,
      overrideDirectory: tempDir,
    );
    final xmlPath = await excelSvc.exportResultsToUniversityErpXml(
      institution: inst,
      session: session,
      results: results,
      overrideDirectory: tempDir,
    );

    final jsonMap =
        jsonDecode(await File(jsonPath).readAsString()) as Map<String, dynamic>;
    expect(jsonMap['schema'], 'SmartMarkScan.UniversityERP.v1');
    expect(jsonMap['sha256Checksum'], isNotEmpty);

    final xmlStr = await File(xmlPath).readAsString();
    expect(xmlStr, contains('<UniversityErpMarkBatch'));
    expect(xmlStr, contains('registerNo="24CS001"'));
  });

  testWidgets('6. TemplateDesignerScreen & OmrGraderSheet render without overflow',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(
      const ProviderScope(
        child: SmartMarkScanApp(homeOverride: TemplateDesignerScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Booklet Template Designer'), findsOneWidget);
    expect(find.text('Total Mark Box'), findsOneWidget);

    await tester.pumpWidget(
      const ProviderScope(
        child: SmartMarkScanApp(
          homeOverride: Scaffold(body: OmrGraderSheet()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('OMR / MCQ Bubble Auto-Grader'), findsOneWidget);
    expect(find.text('Sample'), findsOneWidget);
  });

  test(
      '7. Fresh DB & sample workbook keep exactly ONE clean sample without fake marks',
      () async {
    final tempDir = await Directory.systemTemp.createTemp('sms_single_sample_');
    addTearDown(() => tempDir.delete(recursive: true));

    final db = LocalDatabase(customPath: p.join(tempDir.path, 'clean.db'));
    final storage = SqliteStorageRepository(db);
    await storage.initialize();

    final institutions = await storage.getInstitutions();
    final subjects = await storage.getSubjects();
    final exams = await storage.getExams();
    final students = await storage.getStudents();
    final sessions = await storage.getSessions();
    final audits = await storage.getAuditEntries();
    final notifications = await storage.getNotifications();

    expect(institutions.length, 1);
    expect(subjects.length, 1);
    expect(exams.length, 1);
    expect(students.length, 1);
    expect(students.first.registerNumber, '24CS001');
    expect(sessions.length, 1);
    expect(sessions.first.scannedCount, 0);

    final results = await storage.getResultsForSession(sessions.first.id);
    expect(results, isEmpty);
    expect(audits, isEmpty);
    expect(notifications, isEmpty);

    final grid = TableDetectorService.defaultSampleGrid();
    expect(grid.cells.length, 1);
    expect(grid.cells.first.first, '24CS001');

    final excelSvc = ExcelService();
    final xlsxPath = await excelSvc.createSampleCollegeWorkbook(
      students: students,
      overrideDirectory: tempDir,
    );
    final preview = await excelSvc.inspectWorkbook(xlsxPath);
    expect(preview.sampleRows.length, 1);
    expect(preview.registerToRowIndex.keys.toList(), ['24CS001']);
    expect(preview.sampleRows.first[2], isEmpty);
    expect(preview.sampleRows.first[3], isEmpty);

    await db.close();
  });
}
