import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as enc;
import 'package:excel/excel.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:smart_mark_scan/data/datasources/local_database.dart';
import 'package:smart_mark_scan/data/repositories/local_storage_repository.dart';
import 'package:smart_mark_scan/data/services/auth_security_service.dart';
import 'package:smart_mark_scan/data/services/excel_service.dart';
import 'package:smart_mark_scan/data/services/ocr_service.dart';
import 'package:smart_mark_scan/domain/entities/scanning.dart';
import 'package:smart_mark_scan/domain/services/validation_engine.dart';
import 'package:smart_mark_scan/presentation/providers/app_providers.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('OcrService extracts key-value pairs, arbitrary numbers, and flags ambiguous chars', () {
    final ocr = OcrService(ValidationEngine());

    final corrected = ocr.interpretRecognizedText(
      rawText: '7l',
      valueType: ColumnValueType.number,
      ocrCorrections: {'7l': '77'},
    );
    expect(corrected.filteredValue, '77');
    expect(corrected.digitConfidences.any((d) => d.isLowConfidence), isTrue);

    final invoice = ocr.interpretRecognizedText(
      rawText: 'ID: INV-104\nItem: Printer Paper\nTotal: 2450.50',
      valueType: ColumnValueType.number,
    );
    expect(invoice.detectedKey, 'INV-104');
    expect(invoice.detectedLabel, 'Printer Paper');
    expect(invoice.filteredValue, '2450.50');
    expect(invoice.extractedKeyValues['Total'], '2450.50');

    // Words must never convert into fake numbers
    final wordsOnly = ocr.interpretRecognizedText(
      rawText: 'OFFICE SUPPLIES PAID NO',
      valueType: ColumnValueType.number,
    );
    expect(wordsOnly.filteredValue, isEmpty);
  });

  test('ExcelService creates workbooks, adds tabs, appends rows, and maps headers', () async {
    final tempDir = await Directory.systemTemp.createTemp('sms_excel_ops_');
    addTearDown(() => tempDir.delete(recursive: true));

    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tempDir);
    expect(ExcelService.columnLetterToIndex('A'), 0);
    expect(ExcelService.columnLetterToIndex('C'), 2);
    expect(ExcelService.indexToColumnLetter(2), 'C');

    final newPath = await excelSvc.createNewWorkbook(
      title: 'Daily Expenses',
      sheetName: 'April',
      headers: const ['ID', 'Item', 'Amount'],
    );
    expect(File(newPath).existsSync(), isTrue);

    await excelSvc.createNewSheetTab(
      filePath: newPath,
      newSheetName: 'May',
      headers: const ['ID', 'Item', 'Amount'],
    );

    final rowIdx = await excelSvc.appendColumnValuesRow(
      filePath: newPath,
      sheetName: 'April',
      columnValues: const {'A': 'EXP-1', 'B': 'Fuel', 'C': '1500'},
      columnTypes: const {'C': ColumnValueType.number},
    );
    expect(rowIdx, 1);

    final preview = await excelSvc.inspectWorkbook(newPath, preferredSheet: 'April');
    expect(preview.sheetNames, containsAll(['April', 'May']));
    expect(preview.sampleRows.first, ['EXP-1', 'Fuel', '1500']);

    final mapping = excelSvc.autoMapHeaders(
      mappingId: 'M1',
      filePath: newPath,
      sheetName: 'April',
      headers: preview.headers,
    );
    expect(mapping.keyColumn, 'A');
    expect(mapping.detectedColumnToExcel[2]?.valueType, ColumnValueType.number);
  });

  test('AuthSecurityService AES-256 encrypts & decrypts bytes and verifies PIN', () async {
    final auth = AuthSecurityService();
    final testKey = enc.Key.fromUtf8('0123456789ABCDEF0123456789ABCDEF');
    final plain = Uint8List.fromList([10, 20, 30, 40, 50, 60]);

    final cipher = await auth.encryptBytes(plain, overrideKey: testKey);
    expect(cipher.length, greaterThan(plain.length));

    final decrypted = await auth.decryptBytes(cipher, overrideKey: testKey);
    expect(decrypted, plain);

    await auth.savePin('4829');
    expect(await auth.verifyPin('4829'), isTrue);
    expect(await auth.verifyPin('0000'), isFalse);

    expect(await auth.isBiometricLockEnabled(), isFalse);
    await auth.setBiometricLockEnabled(true);
    expect(await auth.isBiometricLockEnabled(), isTrue);
  });

  test('ExcelService persists uploaded .xlsx/.csv and rejects legacy .xls', () async {
    final tempDir = await Directory.systemTemp.createTemp('sms_excel_upload_');
    addTearDown(() => tempDir.delete(recursive: true));

    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tempDir);

    await expectLater(
      excelSvc.persistUploadedWorkbook(
        bytes: Uint8List.fromList([0xD0, 0xCF, 0x11, 0xE0, 0x00, 0x01]),
        originalFileName: 'legacy.xls',
      ),
      throwsA(isA<FormatException>()),
    );

    final csvBytes = Uint8List.fromList(
      utf8.encode('\uFEFFS.No;Code;Item Name;Amount\n1;SKU-101;Monitor;12500\n'),
    );
    final convertedPath = await excelSvc.persistUploadedWorkbook(
      bytes: csvBytes,
      originalFileName: 'inventory.csv',
    );
    expect(File(convertedPath).existsSync(), isTrue);
    expect(convertedPath.endsWith('.xlsx'), isTrue);

    final csvPreview = await excelSvc.inspectWorkbook(convertedPath);
    expect(csvPreview.keyColumnLetter, 'B');
    expect(csvPreview.labelColumnLetter, 'C');
    expect(csvPreview.suggestedTargetColumnLetter, 'D');
    expect(csvPreview.keyToRowIndex['SKU-101'], 1);
  });

  test('WorkspaceNotifier preserves uploaded workbook across loadAll and converts scans to sheet', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;

    final tempDir = await Directory.systemTemp.createTemp('sms_ws_upload_');
    addTearDown(() => tempDir.delete(recursive: true));

    final db = LocalDatabase(customPath: p.join(tempDir.path, 'ws.db'));
    final storage = SqliteStorageRepository(db);
    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tempDir);

    final book = Excel.createExcel();
    const sheet1 = 'Expenses';
    final def = book.getDefaultSheet();
    if (def != null && def != sheet1) {
      book.rename(def, sheet1);
    }
    book[sheet1].appendRow([
      TextCellValue('ID'),
      TextCellValue('Item'),
      TextCellValue('Amount'),
    ]);
    book['Summary'].appendRow([
      TextCellValue('Month'),
      TextCellValue('Total'),
    ]);
    final uploadedBytes = Uint8List.fromList(book.save()!);

    final container = ProviderContainer(
      overrides: [
        localDatabaseProvider.overrideWithValue(db),
        storageRepositoryProvider.overrideWithValue(storage),
        excelServiceProvider.overrideWithValue(excelSvc),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });

    final notifier = container.read(workspaceProvider.notifier);
    await notifier.loadAll();

    final preview = await notifier.uploadWorkbookFromPickedFile(
      bytes: uploadedBytes,
      originalFileName: 'Expenses_2026.xlsx',
      activateOnCurrentSession: true,
    );
    expect(preview.activeSheet, 'Expenses');

    await notifier.loadAll();
    final stateAfterReload = container.read(workspaceProvider);
    expect(stateAfterReload.excelPreview?.filePath, preview.filePath);

    final saved = await notifier.convertScanToSheet(
      rowKey: 'INV-201',
      rowLabel: 'Desk Lamp',
      rawOcrText: '650',
      confirmedValue: '650',
      digitConfidences: const [
        DigitConfidence(character: '6', confidence: 0.94),
        DigitConfidence(character: '5', confidence: 0.94),
        DigitConfidence(character: '0', confidence: 0.94),
      ],
      overallConfidence: 0.94,
      croppedProofBytes: null,
      overrideSheetName: 'Expenses',
      overrideTargetColumn: 'C',
      multiColumnValues: const {'A': 'INV-201', 'B': 'Desk Lamp', 'C': '650'},
    );
    expect(saved.excelRowIndex, 1);

    final afterWrite = await excelSvc.inspectWorkbook(
      preview.filePath,
      preferredSheet: 'Expenses',
    );
    expect(afterWrite.sampleRows.first, ['INV-201', 'Desk Lamp', '650']);
  });
}
