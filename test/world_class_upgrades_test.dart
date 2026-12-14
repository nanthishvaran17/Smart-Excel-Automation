import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:smart_mark_scan/app.dart';
import 'package:smart_mark_scan/data/datasources/local_database.dart';
import 'package:smart_mark_scan/data/repositories/local_storage_repository.dart';
import 'package:smart_mark_scan/data/repositories/sync_backup_repository.dart';
import 'package:smart_mark_scan/data/services/auth_security_service.dart';
import 'package:smart_mark_scan/data/services/excel_automation_service.dart';
import 'package:smart_mark_scan/data/services/excel_service.dart';
import 'package:smart_mark_scan/data/services/sheet_copilot_service.dart';
import 'package:smart_mark_scan/domain/entities/document_packs.dart';
import 'package:smart_mark_scan/domain/entities/reports.dart';
import 'package:smart_mark_scan/domain/entities/scanning.dart';
import 'package:smart_mark_scan/domain/entities/templates.dart';
import 'package:smart_mark_scan/presentation/l10n/app_localizations.dart';
import 'package:smart_mark_scan/presentation/screens/home_screen.dart';
import 'package:smart_mark_scan/presentation/widgets/excel_charts_sheet.dart';
import 'package:smart_mark_scan/presentation/widgets/sheet_copilot_sheet.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FailingDriveProvider implements CloudBackupProvider {
  @override
  CloudProviderType get providerType => CloudProviderType.googleDrive;

  @override
  Future<bool> isConnected() async => true;

  @override
  Future<String> uploadEncryptedArchive({
    required String fileName,
    required Uint8List encryptedBytes,
  }) async {
    throw const HttpException('Simulated network outage');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('AuthSecurityService SMS2 Encrypt-then-MAC detects tampering and uses stable SHA-256 user IDs', () async {
    final sec = AuthSecurityService();
    final key = enc.Key.fromUtf8('0123456789ABCDEF0123456789ABCDEF');
    final plain = Uint8List.fromList(utf8.encode('Secret Tamil ₹1250 Data'));

    final cipher = await sec.encryptBytes(plain, overrideKey: key);
    expect(utf8.decode(cipher.sublist(0, 4)), 'SMS2');
    expect(await sec.decryptBytes(cipher, overrideKey: key), plain);

    // Tamper 1 byte in ciphertext and confirm HMAC rejects it
    final tampered = Uint8List.fromList(cipher);
    tampered[22] ^= 0xFF;
    await expectLater(
      sec.decryptBytes(tampered, overrideKey: key),
      throwsStateError,
    );

    final u1 = await sec.loginUser(name: 'Nanthish', email: 'User@Example.COM');
    final u2 = await sec.loginUser(name: 'Nanthish', email: 'user@example.com');
    expect(u1.id, u2.id);
    expect(u1.id, startsWith('USR-'));
    expect(u1.id.length, 16);
  });

  test('SyncBackupRepository performs full encrypted backup + restore and tracks cloud failures', () async {
    final tempDir = await Directory.systemTemp.createTemp('sms_restore_test_');
    addTearDown(() => tempDir.delete(recursive: true));

    final db = LocalDatabase(customPath: p.join(tempDir.path, 'src.db'));
    final storage = SqliteStorageRepository(db);
    await storage.initialize();
    final sec = AuthSecurityService();

    final session = ScanSession(
      id: 'SES-CUSTOM-99',
      title: 'GST Invoices',
      excelFilePath: 'GST_Invoices.xlsx',
      sheetName: 'Invoices',
      targetColumn: 'F',
      valueType: ColumnValueType.number,
      mode: ScanMode.table,
      scannedCount: 1,
      ownerId: 'USR-1',
      ownerName: 'Nanthish',
      createdAt: DateTime(2026, 12, 10),
      updatedAt: DateTime(2026, 12, 10),
    );
    await storage.saveSession(session);
    await storage.saveScanResult(
      ScanResult(
        id: 'RES-99',
        sessionId: 'SES-CUSTOM-99',
        rowKey: 'INV-99',
        rowLabel: 'Paper',
        rawOcrText: '1500',
        confirmedValue: '1500',
        valueType: ColumnValueType.number,
        digitConfidences: const [],
        overallConfidence: 0.98,
        croppedImagePath: '',
        targetColumn: 'F',
        extraColumnValues: const {'A': 'INV-99', 'F': '1500'},
        scannedAt: DateTime(2026, 12, 10),
      ),
    );
    await storage.saveTableTemplate(
      TableTemplate(
        id: 'TTPL-99',
        name: 'Invoice Layout',
        rowDividers: const [0.1, 0.9],
        colDividers: const [0.1, 0.5, 0.9],
        excelMapping: const ExcelMapping(
          id: 'MAP-99',
          filePath: 'GST_Invoices.xlsx',
          sheetName: 'Invoices',
          keyColumn: 'A',
          labelColumn: 'B',
          detectedColumnToExcel: {},
        ),
        createdAt: DateTime(2026, 12, 10),
      ),
    );

    final syncRepo = SyncBackupRepository(
      storage,
      sec,
      directoryProvider: () async => tempDir,
      providers: {
        CloudProviderType.googleDrive: _FailingDriveProvider(),
        CloudProviderType.localBundle: LocalEncryptedBackupProvider(
          CloudProviderType.localBundle,
          directoryProvider: () async => tempDir,
        ),
      },
    );
    await syncRepo.queueForSync(payloadType: 'result', referenceId: 'RES-99');

    // Cloud failure leaves item pending and increments retryCount
    final failSummary =
        await syncRepo.runEncryptedBackupAndSync(CloudProviderType.googleDrive);
    expect(failSummary.uploadedToCloud, isFalse);
    expect(failSummary.pendingCount, 1);
    final pendingAfterFail = await storage.getPendingSyncItems();
    expect(pendingAfterFail.first.retryCount, 1);
    expect(pendingAfterFail.first.lastError, contains('Simulated network outage'));

    // Restore staged encrypted archive into a fresh database
    final encBytes = await File(failSummary.latestBackupPath!).readAsBytes();
    final targetDb = LocalDatabase(customPath: p.join(tempDir.path, 'dst.db'));
    final targetStorage = SqliteStorageRepository(targetDb);
    await targetStorage.initialize();
    final restoreRepo = SyncBackupRepository(targetStorage, sec);
    final restored = await restoreRepo.restoreFromEncryptedBackup(encBytes);

    expect(restored.sessionsRestored, greaterThanOrEqualTo(2));
    expect(restored.resultsRestored, 1);
    expect(restored.templatesRestored, 1);
    final restoredResults = await targetStorage.getResultsForSession('SES-CUSTOM-99');
    expect(restoredResults.single.extraColumnValues['F'], '1500');

    await db.close();
    await targetDb.close();
  });

  test('ExcelService handles >250 rows without truncation, prevents CSV injection, and avoids SUM double-counting', () async {
    final tempDir = await Directory.systemTemp.createTemp('sms_300rows_');
    addTearDown(() => tempDir.delete(recursive: true));

    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tempDir);
    final autoSvc = ExcelAutomationService(
      excelSvc,
      documentsDirectoryProvider: () async => tempDir,
    );

    final rows = List.generate(300, (i) => ['ID-${i + 1}', 'Item ${i + 1}', '10']);
    final path = await excelSvc.createNewWorkbook(
      title: 'Large_Ledger',
      sheetName: 'Data',
      headers: const ['ID', 'Item', 'Amount'],
      initialRows: rows,
    );

    final preview = await excelSvc.inspectWorkbook(path);
    expect(preview.totalDataRows, 300);
    expect(preview.sampleRows.length, 300);

    final stats = autoSvc.computeColumnSummaries(preview);
    final amountStat = stats.firstWhere((s) => s.header == 'Amount');
    expect(amountStat.sum, 3000);

    // Calling addFormulaTotalRow twice must replace existing total row rather than double-count
    await autoSvc.addFormulaTotalRow(
      filePath: path,
      sheetName: 'Data',
      numericColumnIndices: const [2],
    );
    final afterSecondTotal = await autoSvc.addFormulaTotalRow(
      filePath: path,
      sheetName: 'Data',
      numericColumnIndices: const [2],
    );
    expect(afterSecondTotal.totalDataRows, 301);

    final pivot = autoSvc.buildPivotSummary(
      preview,
      groupColIndex: 1,
      valueColIndex: 2,
    );
    final pivotPreview = await autoSvc.savePivotSummaryTab(
      filePath: path,
      summary: pivot,
    );
    expect(pivotPreview.sheetNames, contains('Pivot_Summary'));
    expect(pivotPreview.activeSheet, 'Pivot_Summary');

    // CSV formula injection sanitization
    final csvPath = await excelSvc.exportResultsToCsv(
      sessionTitle: 'SafeCsv',
      results: [
        ScanResult(
          id: '1',
          sessionId: 'S',
          rowKey: '=HYPERLINK("http://evil")',
          rowLabel: '+cmd',
          rawOcrText: '-100',
          confirmedValue: '-100',
          valueType: ColumnValueType.number,
          digitConfidences: const [],
          overallConfidence: 1.0,
          croppedImagePath: '',
          targetColumn: 'A',
          scannedAt: DateTime(2026, 12, 14),
        ),
      ],
    );
    final csvText = await File(csvPath).readAsString();
    expect(csvText, contains("'=HYPERLINK"));
    expect(csvText, contains("'+cmd"));
    expect(csvText, contains(',-100,')); // Real negative numbers stay numeric
  });

  test('DocumentPack links roundtrip and SheetCopilotService parses natural language offline', () async {
    expect(DocumentPack.builtInPacks.length, 5);
    for (final pack in DocumentPack.builtInPacks) {
      final link = pack.toShareableLink();
      expect(link, startsWith('smartexcel://pack?d='));
      final parsed = DocumentPack.tryParseShareableLink(link);
      expect(parsed?.title, pack.title);
      expect(parsed?.headers, pack.headers);
    }

    const preview = ExcelWorkbookPreview(
      filePath: 'x.xlsx',
      fileName: 'Expenses.xlsx',
      sheetNames: ['Expenses'],
      activeSheet: 'Expenses',
      headers: ['Date', 'Vendor', 'Amount'],
      sampleRows: [
        ['2026-12-01', 'Office Depot', '6500'],
        ['2026-12-02', 'Coffee Shop', '250'],
      ],
      keyToRowIndex: {},
      totalDataRows: 2,
    );

    final copilot = SheetCopilotService();
    final gst = await copilot.interpretCommand(
      command: 'Add 18% GST column on Amount',
      preview: preview,
    );
    expect(gst.action, CopilotActionType.addGstColumn);
    expect(gst.threshold, 18.0);

    final filter = await copilot.interpretCommand(
      command: 'Show rows above 5000',
      preview: preview,
    );
    expect(filter.action, CopilotActionType.filterGreaterThan);
    expect(filter.threshold, 5000);

    final chart = await copilot.interpretCommand(
      command: 'Create bar chart of Amount by Vendor',
      preview: preview,
    );
    expect(chart.action, CopilotActionType.openChart);
  });

  test('AppLocalizations supports 6 languages including Arabic RTL and Tamil', () {
    expect(AppLocalizations.supportedLocales.length, 6);
    expect(const AppLocalizations(Locale('ar')).isRtl, isTrue);
    expect(const AppLocalizations(Locale('ta')).t('nav_home'), 'முகப்பு');
    expect(const AppLocalizations(Locale('hi')).t('nav_home'), 'होम');
    expect(const AppLocalizations(Locale('es')).t('nav_home'), 'Inicio');
    expect(const AppLocalizations(Locale('fr')).t('nav_home'), 'Accueil');
  });

  testWidgets('HomeScreen Document Packs, ExcelChartsSheet & SheetCopilotModal render without overflow', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(
      const ProviderScope(
        child: SmartMarkScanApp(homeOverride: HomeScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('One-Tap Document Packs'), findsOneWidget);
    expect(find.text('GST / Tax Invoice Scanner'), findsOneWidget);

    const preview = ExcelWorkbookPreview(
      filePath: 'demo.xlsx',
      fileName: 'Demo.xlsx',
      sheetNames: ['Sheet1'],
      activeSheet: 'Sheet1',
      headers: ['Vendor', 'Amount'],
      sampleRows: [
        ['Alpha', '1200'],
        ['Beta', '2400'],
      ],
      keyToRowIndex: {},
      totalDataRows: 2,
    );

    await tester.pumpWidget(
      ProviderScope(
        child: SmartMarkScanApp(
          homeOverride: Scaffold(
            body: Builder(
              builder: (ctx) => Column(
                children: [
                  ElevatedButton(
                    onPressed: () => showExcelChartsSheet(ctx, preview: preview),
                    child: const Text('Open Chart'),
                  ),
                  ElevatedButton(
                    onPressed: () => showSheetCopilotModal(
                      ctx,
                      preview: preview,
                      onApplyFilter: (_) {},
                      onApplySort: (_, __) {},
                    ),
                    child: const Text('Open Copilot'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Chart'));
    await tester.pumpAndSettle();
    expect(find.text('Visual Sheet Charts'), findsOneWidget);
    Navigator.of(tester.element(find.text('Visual Sheet Charts'))).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Copilot'));
    await tester.pumpAndSettle();
    expect(find.text('Talk to Your Sheet (AI Copilot)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
