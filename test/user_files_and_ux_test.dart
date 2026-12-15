import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:smart_mark_scan/app.dart';
import 'package:smart_mark_scan/data/datasources/local_database.dart';
import 'package:smart_mark_scan/data/repositories/local_storage_repository.dart';
import 'package:smart_mark_scan/data/services/excel_service.dart';
import 'package:smart_mark_scan/domain/entities/scanning.dart';
import 'package:smart_mark_scan/presentation/screens/files_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('User-scoped sessions, search, soft-delete Trash, restore & 7-day purge',
      () async {
    final tempDir = await Directory.systemTemp.createTemp('sms_user_iso_');
    addTearDown(() => tempDir.delete(recursive: true));

    final db = LocalDatabase(customPath: p.join(tempDir.path, 'iso.db'));
    final storage = SqliteStorageRepository(db);
    await storage.initialize();

    await storage.ensureStarterSessionForOwner(
      ownerId: 'USR-ALICE',
      ownerName: 'Alice',
    );
    await storage.ensureStarterSessionForOwner(
      ownerId: 'USR-BOB',
      ownerName: 'Bob',
    );

    final aliceSess = ScanSession(
      id: 'SES-ALICE-1',
      title: 'Alice Bills',
      excelFilePath: p.join(tempDir.path, 'excel_sheets', 'USR-ALICE', 'Alice.xlsx'),
      sheetName: 'Sheet1',
      targetColumn: 'C',
      valueType: ColumnValueType.number,
      mode: ScanMode.table,
      scannedCount: 1,
      ownerId: 'USR-ALICE',
      ownerName: 'Alice',
      isPinned: true,
      category: 'Bills',
      createdAt: DateTime(2026, 12, 1),
      updatedAt: DateTime(2026, 12, 10),
    );
    final bobSess = ScanSession(
      id: 'SES-BOB-1',
      title: 'Bob Marks',
      excelFilePath: p.join(tempDir.path, 'excel_sheets', 'USR-BOB', 'Bob.xlsx'),
      sheetName: 'Sheet1',
      targetColumn: 'C',
      valueType: ColumnValueType.number,
      mode: ScanMode.table,
      scannedCount: 1,
      ownerId: 'USR-BOB',
      ownerName: 'Bob',
      category: 'Marks',
      createdAt: DateTime(2026, 12, 1),
      updatedAt: DateTime(2026, 12, 10),
    );

    await storage.saveSession(aliceSess);
    await storage.saveSession(bobSess);

    await storage.saveScanResult(
      ScanResult(
        id: 'RES-A1',
        sessionId: 'SES-ALICE-1',
        rowKey: 'BILL-01',
        rowLabel: 'Power',
        rawOcrText: '450',
        confirmedValue: '450',
        valueType: ColumnValueType.number,
        digitConfidences: const [],
        overallConfidence: 0.96,
        croppedImagePath: '',
        targetColumn: 'C',
        scannedAt: DateTime(2026, 12, 10),
      ),
    );
    await storage.saveScanResult(
      ScanResult(
        id: 'RES-B1',
        sessionId: 'SES-BOB-1',
        rowKey: 'REG-09',
        rowLabel: 'Math',
        rawOcrText: '98',
        confirmedValue: '98',
        valueType: ColumnValueType.number,
        digitConfidences: const [],
        overallConfidence: 0.99,
        croppedImagePath: '',
        targetColumn: 'C',
        scannedAt: DateTime(2026, 12, 10),
      ),
    );

    final aliceSessions = await storage.getSessionsForOwner('USR-ALICE');
    expect(aliceSessions.any((s) => s.id == 'SES-ALICE-1'), isTrue);
    expect(aliceSessions.any((s) => s.id == 'SES-BOB-1'), isFalse);
    expect(aliceSessions.first.id, 'SES-ALICE-1'); // Pinned first

    final aliceResults =
        await storage.searchResultsForOwner('', ownerId: 'USR-ALICE');
    expect(aliceResults.map((r) => r.id), ['RES-A1']);

    // Soft-delete Alice's session -> hidden from active list & search, present in Trash
    await storage.softDeleteSession('SES-ALICE-1');
    expect(
      (await storage.getSessionsForOwner('USR-ALICE'))
          .any((s) => s.id == 'SES-ALICE-1'),
      isFalse,
    );
    expect(
      await storage.searchResultsForOwner('', ownerId: 'USR-ALICE'),
      isEmpty,
    );
    final trashed = await storage.getTrashedSessionsForOwner('USR-ALICE');
    expect(trashed.map((s) => s.id), ['SES-ALICE-1']);

    // Restore brings it back
    await storage.restoreSession('SES-ALICE-1');
    expect(
      (await storage.getSessionsForOwner('USR-ALICE'))
          .any((s) => s.id == 'SES-ALICE-1'),
      isTrue,
    );

    // Expired trash older than 7 days is purged
    await storage.saveSession(
      bobSess.copyWith(
        deletedAt: DateTime.now().subtract(const Duration(days: 9)),
      ),
    );
    final purged = await storage.purgeExpiredTrash();
    expect(purged.map((s) => s.id), ['SES-BOB-1']);
    expect(await storage.getTrashedSessionsForOwner('USR-BOB'), isEmpty);

    await db.close();
  });

  test('ExcelService user folders, duplicateWorkbook, clearCellAt & safe delete',
      () async {
    final tempDir = await Directory.systemTemp.createTemp('sms_excel_user_');
    addTearDown(() => tempDir.delete(recursive: true));

    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tempDir);
    final pathA = await excelSvc.createNewWorkbook(
      title: 'Invoices',
      headers: ['ID', 'Item', 'Amount'],
      initialRows: [
        ['INV-1', 'Tea', '120'],
        ['INV-2', 'Coffee', '240'],
      ],
      userFolderId: 'USR-ALICE',
    );
    expect(pathA, contains('USR-ALICE'));
    expect(await File(pathA).exists(), isTrue);

    final copyPath = await excelSvc.duplicateWorkbook(
      sourcePath: pathA,
      newTitle: 'Invoices Copy',
      userFolderId: 'USR-ALICE',
    );
    expect(await File(copyPath).exists(), isTrue);

    // Clear only row 1, col 2 (120) without affecting row 2 (240)
    await excelSvc.clearCellAt(
      filePath: pathA,
      sheetName: 'Sheet1',
      rowIndex: 1,
      colIndex: 2,
    );
    final inspected = await excelSvc.inspectWorkbook(pathA);
    expect(inspected.sampleRows[0][2], '');
    expect(inspected.sampleRows[1][2], '240');

    // Managed delete deletes inside excel_sheets, refuses outside
    expect(await excelSvc.deleteWorkbookFileIfManaged(copyPath), isTrue);
    expect(await File(copyPath).exists(), isFalse);

    final outsideFile = File(p.join(tempDir.path, 'outside.xlsx'));
    await outsideFile.writeAsBytes([1, 2, 3]);
    expect(
      await excelSvc.deleteWorkbookFileIfManaged(outsideFile.path),
      isFalse,
    );
    expect(await outsideFile.exists(), isTrue);
  });

  testWidgets('FilesScreen renders category filter chips and Trash modal cleanly',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(
      const ProviderScope(
        child: SmartMarkScanApp(homeOverride: FilesScreen(initialTab: 1)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Pinned'), findsOneWidget);
    expect(find.text('Bills'), findsOneWidget);

    await tester.tap(find.byTooltip('Recently Deleted (Trash)'));
    await tester.pumpAndSettle();
    expect(find.text('Recently Deleted (Trash)'), findsOneWidget);
    expect(find.text('Trash is empty.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
