import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:smart_mark_scan/app.dart';
import 'package:smart_mark_scan/data/datasources/local_database.dart';
import 'package:smart_mark_scan/data/repositories/local_storage_repository.dart';
import 'package:smart_mark_scan/data/repositories/sync_backup_repository.dart';
import 'package:smart_mark_scan/data/services/auth_security_service.dart';
import 'package:smart_mark_scan/data/services/excel_service.dart';
import 'package:smart_mark_scan/data/services/pdf_report_service.dart';
import 'package:smart_mark_scan/data/services/table_detector_service.dart';
import 'package:smart_mark_scan/domain/entities/reports.dart';
import 'package:smart_mark_scan/domain/entities/scanning.dart';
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
        CloudProviderType.oneDrive: LocalEncryptedBackupProvider(
          CloudProviderType.oneDrive,
          directoryProvider: () async => tempDir,
        ),
        CloudProviderType.localBundle: LocalEncryptedBackupProvider(
          CloudProviderType.localBundle,
          directoryProvider: () async => tempDir,
        ),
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

  test('2. PdfReportService exports general scanned sheet as clean A4 PDF',
      () async {
    final session = ScanSession(
      id: 'SES-1',
      title: 'Expense Sheet',
      excelFilePath: 'Expenses.xlsx',
      sheetName: 'Sheet1',
      targetColumn: 'C',
      valueType: ColumnValueType.number,
      mode: ScanMode.table,
      scannedCount: 1,
      ownerId: 'USR-1',
      ownerName: 'Nanthish',
      createdAt: DateTime(2026, 12, 1),
      updatedAt: DateTime(2026, 12, 1),
    );
    final results = [
      ScanResult(
        id: 'RES-1',
        sessionId: 'SES-1',
        rowKey: 'INV-101',
        rowLabel: 'Office Supplies',
        rawOcrText: '1250',
        confirmedValue: '1250',
        valueType: ColumnValueType.number,
        digitConfidences: const [],
        overallConfidence: 0.96,
        croppedImagePath: '',
        targetColumn: 'C',
        scannedAt: DateTime(2026, 12, 1),
      ),
    ];

    final pdfSvc = PdfReportService();
    expect(
      PdfReportService.buildCleanPdfFileName('Sales_2026.xlsx'),
      'Sales_2026.pdf',
    );
    final pdfBytes = await pdfSvc.buildSheetPdf(
      title: session.title,
      sheetName: session.sheetName,
      headers: const ['ID / Key', 'Item', 'Amount', 'Col'],
      rows: results
          .map((r) => [r.rowKey, '₹${r.rowLabel} தமிழ்', r.confirmedValue, r.targetColumn])
          .toList(),
      accountEmail: 'user@gmail.com',
      brand: const BrandReportConfig(organizationName: 'Smart Excel Pro'),
    );
    expect(pdfBytes.length, greaterThan(1000));

    // Wide 7-column multi-tab + totals export (auto-Landscape)
    final widePdf = await pdfSvc.buildSheetPdf(
      title: 'Store_Ledger.xlsx',
      sheetName: 'Sales',
      headers: const ['ID', 'Item', 'Category', 'Qty', 'Rate', 'Tax', 'Total'],
      rows: const [
        ['1', 'Rice', 'Grocery', '2', '300', '30', '630'],
        ['2', 'Oil', 'Grocery', '1', '180', '18', '198'],
      ],
      includeTotalsRow: true,
      extraTabs: const [
        PdfSheetTabData(
          sheetName: 'Summary',
          headers: ['Metric', 'Value'],
          rows: [
            ['Grand Total', '828'],
          ],
        ),
      ],
    );
    expect(widePdf.length, greaterThan(1000));
  });

  testWidgets('3. TemplateDesignerScreen renders cleanly without overflow',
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
    expect(find.text('Scan Area Designer'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Save & Apply Scan Box'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Save & Apply Scan Box'), findsOneWidget);
  });

  test('4. Fresh DB & starter workbook initialize cleanly without exam/grade data',
      () async {
    final tempDir = await Directory.systemTemp.createTemp('sms_clean_start_');
    addTearDown(() => tempDir.delete(recursive: true));

    final db = LocalDatabase(customPath: p.join(tempDir.path, 'clean.db'));
    final storage = SqliteStorageRepository(db);
    await storage.initialize();

    final sessions = await storage.getSessions();
    final audits = await storage.getAuditEntries();

    expect(sessions.length, 1);
    expect(sessions.first.title, 'Quick Scan Sheet');
    expect(sessions.first.scannedCount, 0);
    expect(audits, isEmpty);

    final grid = TableDetectorService.defaultSampleGrid();
    expect(grid.cells.length, 2);
    expect(grid.cells.first.first, 'INV-101');

    final excelSvc = ExcelService();
    final xlsxPath = await excelSvc.createStarterWorkbook(
      overrideDirectory: tempDir,
    );
    final preview = await excelSvc.inspectWorkbook(xlsxPath);
    expect(preview.activeSheet, 'Sheet1');
    expect(preview.headers, ['ID / Key', 'Name / Item', 'Value / Amount', 'Date', 'Notes']);

    await db.close();
  });
}
