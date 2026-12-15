import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as enc;
import 'package:excel/excel.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:smart_mark_scan/data/datasources/local_database.dart';
import 'package:smart_mark_scan/data/repositories/local_storage_repository.dart';
import 'package:smart_mark_scan/data/services/ai_vision_ocr_service.dart';
import 'package:smart_mark_scan/data/services/auth_security_service.dart';
import 'package:smart_mark_scan/data/services/excel_automation_service.dart';
import 'package:smart_mark_scan/data/services/excel_service.dart';
import 'package:smart_mark_scan/data/services/image_processing_service.dart';
import 'package:smart_mark_scan/data/services/ocr_service.dart';
import 'package:smart_mark_scan/data/services/table_detector_service.dart';
import 'package:smart_mark_scan/domain/entities/scanning.dart';
import 'package:smart_mark_scan/domain/entities/templates.dart';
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

  test('AuthSecurityService AES-256 encrypts & decrypts bytes and enforces salted PIN + lockout', () async {
    final auth = AuthSecurityService();
    final testKey = enc.Key.fromUtf8('0123456789ABCDEF0123456789ABCDEF');
    final plain = Uint8List.fromList([10, 20, 30, 40, 50, 60]);

    final cipher = await auth.encryptBytes(plain, overrideKey: testKey);
    expect(cipher.length, greaterThan(plain.length));

    final decrypted = await auth.decryptBytes(cipher, overrideKey: testKey);
    expect(decrypted, plain);

    // Reject weak/trivial PINs
    expect(AuthSecurityService.validateNewPin('1234'), isNotNull);
    expect(AuthSecurityService.validateNewPin('0000'), isNotNull);
    expect(AuthSecurityService.validateNewPin('12'), isNotNull);
    expect(AuthSecurityService.validateNewPin('4829'), isNull);
    expect(() => auth.savePin('1234'), throwsArgumentError);

    // No default 1234 bypass when unconfigured
    expect(await auth.verifyPin('1234'), isFalse);

    await auth.savePin('4829');
    expect(await auth.hasPinConfigured(), isTrue);
    expect(await auth.verifyPin('4829'), isTrue);
    expect(await auth.verifyPin('0000'), isFalse);

    // 5 failed attempts trigger temporary lockout
    for (var i = 0; i < 4; i++) {
      final r = await auth.verifyPinWithLockout('9999');
      expect(r.ok, isFalse);
      expect(r.remainingAttempts, 4 - i);
      expect(r.lockoutSeconds, 0);
    }
    final locked = await auth.verifyPinWithLockout('9999');
    expect(locked.ok, isFalse);
    expect(locked.lockoutSeconds, greaterThan(0));
    // Even correct PIN is rejected during active lockout
    expect(await auth.verifyPin('4829'), isFalse);
    await auth.resetPinAttempts();
    expect(await auth.verifyPin('4829'), isTrue);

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

  test('ExcelService replaces starter headers on empty sheet and applies bold header borders and column widths', () async {
    final tempDir = await Directory.systemTemp.createTemp('sms_excel_style_');
    addTearDown(() => tempDir.delete(recursive: true));

    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tempDir);
    final starterPath = await excelSvc.createStarterWorkbook();

    final written = await excelSvc.writeTableRows(
      filePath: starterPath,
      sheetName: 'Sheet1',
      tableRows: const [
        ['Problems Solved', '1 of 563 attended'],
        ['Attended', '1'],
      ],
      columnMapping: const {
        0: ColumnRule(
          excelColumnLetter: 'A',
          headerName: 'Item / Metric',
          valueType: ColumnValueType.text,
        ),
        1: ColumnRule(
          excelColumnLetter: 'B',
          headerName: 'Value / Details',
          valueType: ColumnValueType.number,
        ),
      },
    );
    expect(written, 2);

    final preview = await excelSvc.inspectWorkbook(starterPath);
    expect(preview.headers.take(2).toList(), ['Item / Metric', 'Value / Details']);
    expect(preview.headers.skip(2).every((h) => h.isEmpty), isTrue);
    expect(preview.sampleRows.length, 2);
    expect(preview.sampleRows[0], ['Problems Solved', '1 of 563 attended', '', '', '']
        .take(preview.headers.length)
        .toList());

    final rawBook = Excel.decodeBytes(await File(starterPath).readAsBytes());
    final sheet = rawBook['Sheet1'];
    final hCell = sheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0));
    final dNumCell = sheet.cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: 2));

    expect(hCell.cellStyle?.isBold, isTrue);
    expect(hCell.cellStyle?.leftBorder.borderStyle, BorderStyle.Thin);
    expect(hCell.cellStyle?.bottomBorder.borderStyle, BorderStyle.Medium);
    expect(dNumCell.value, const IntCellValue(1));
    expect(dNumCell.cellStyle?.leftBorder.borderStyle, BorderStyle.Thin);
    expect(sheet.getColumnWidth(0), greaterThanOrEqualTo(14));
    expect(sheet.getColumnWidth(1), greaterThanOrEqualTo(14));
  });

  test('TableDetectorService extracts structured card/screenshot metrics cleanly without empty grids', () {
    final ocrSvc = OcrService(ValidationEngine());
    final ocr = ocrSvc.interpretRecognizedText(
      rawText: [
        'Contest Solve & Rank Breakdown',
        'Problems Solved',
        '1 of 563 attended',
        '4/4',
        '0',
        '0%',
        '2/4',
        '1',
        '100%',
        'Attended',
        '1',
        'Global Rank < 20,000',
        '0',
      ].join('\n'),
      valueType: ColumnValueType.text,
    );

    final grid = TableDetectorService.buildStructuredGridFromOcrResult(ocr);
    expect(grid.detectedHeaders, ['Item / Metric', 'Value / Details']);
    expect(grid.colCount, 2);
    expect(grid.cells, contains(equals(['Problems Solved', '1 of 563 attended'])));
    expect(grid.cells, contains(equals(['4/4', '0 (0%)'])));
    expect(grid.cells, contains(equals(['2/4', '1 (100%)'])));
    expect(grid.cells, contains(equals(['Attended', '1'])));
    expect(grid.cells, contains(equals(['Global Rank < 20,000', '0'])));
    expect(TableDetectorService.isCoherentTableGrid(grid), isTrue);

    const emptyGrid = DetectedTableGrid(
      rowDividers: [0.1, 0.5, 0.9],
      colDividers: [0.1, 0.5, 0.9],
      cells: [['', ''], ['', '']],
      cellConfidences: [[0.0, 0.0], [0.0, 0.0]],
    );
    expect(TableDetectorService.isCoherentTableGrid(emptyGrid), isFalse);
  });

  test('WorkspaceNotifier convertScanToSheet writes only selected fields and replaces starter headers', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;

    final tempDir = await Directory.systemTemp.createTemp('sms_selective_fields_');
    addTearDown(() => tempDir.delete(recursive: true));

    final db = LocalDatabase(customPath: p.join(tempDir.path, 'sel.db'));
    final storage = SqliteStorageRepository(db);
    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tempDir);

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

    // Simulate OCR scanning 6 fields, and user choosing ONLY Reg and Mark.
    final ocr = OcrService(ValidationEngine()).interpretRecognizedText(
      rawText: 'Name: Arun\nReg: 21CS101\nSection: A\nYear: III\nCollege: ABC\nMark: 94',
      valueType: ColumnValueType.text,
    );
    expect(ocr.extractedKeyValues.keys, containsAll(['Name', 'Reg', 'Section', 'Year', 'College', 'Mark']));

    await notifier.convertScanToSheet(
      rowKey: '21CS101',
      rowLabel: 'Arun',
      rawOcrText: ocr.rawText,
      confirmedValue: '21CS101 | 94',
      digitConfidences: ocr.digitConfidences,
      overallConfidence: ocr.overallConfidence,
      croppedProofBytes: null,
      multiColumnValues: const {'A': '21CS101', 'B': '94'},
      multiColumnHeaders: const {'A': 'Reg', 'B': 'Mark'},
      multiColumnTypes: const {'A': ColumnValueType.text, 'B': ColumnValueType.number},
    );

    final starterPath = container.read(workspaceProvider).activeSession!.excelFilePath;
    final preview = await excelSvc.inspectWorkbook(starterPath);
    expect(preview.headers.take(2).toList(), ['Reg', 'Mark']);
    expect(preview.headers.skip(2).every((h) => h.isEmpty), isTrue);
    expect(preview.sampleRows.first.take(2).toList(), ['21CS101', '94']);
  });

  test('ExcelService.createWorkbookFromSelectedColumns extracts only chosen columns into a formatted new Excel file', () async {
    final tempDir = await Directory.systemTemp.createTemp('sms_extract_cols_');
    addTearDown(() => tempDir.delete(recursive: true));

    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tempDir);
    final srcPath = await excelSvc.createNewWorkbook(
      title: 'Full_College_Data',
      sheetName: 'Marks',
      headers: const ['Name', 'Reg', 'Section', 'Year', 'College', 'Mark'],
      initialRows: const [
        ['Arun', '21CS101', 'A', 'III', 'ABC', '94'],
        ['Meena', '21CS102', 'B', 'III', 'ABC', '88'],
      ],
    );

    final outPath = await excelSvc.createWorkbookFromSelectedColumns(
      sourceFilePath: srcPath,
      sourceSheetName: 'Marks',
      selectedColumnIndices: const [1, 5],
      newTitle: 'Reg_And_Mark_Only',
    );
    expect(outPath, isNot(srcPath));
    expect(File(outPath).existsSync(), isTrue);

    final outPreview = await excelSvc.inspectWorkbook(outPath);
    expect(outPreview.activeSheet, 'Marks');
    expect(outPreview.headers, ['Reg', 'Mark']);
    expect(outPreview.sampleRows, [
      ['21CS101', '94'],
      ['21CS102', '88'],
    ]);

    final rawBook = Excel.decodeBytes(await File(outPath).readAsBytes());
    final headerCell = rawBook['Marks'].cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0));
    expect(headerCell.cellStyle?.isBold, isTrue);
    expect(headerCell.cellStyle?.leftBorder.borderStyle, BorderStyle.Thin);
  });

  test('OcrService.cleanDigitLookalikes repairs noisy phone digits while keeping alphanumeric IDs intact', () {
    expect(OcrService.cleanDigitLookalikes('84y0251663.'), '8490251663');
    expect(OcrService.cleanDigitLookalikes('8344282)68'), '8344282168');
    expect(OcrService.cleanDigitLookalikes('8344282168 59'), '8344282168');
    expect(OcrService.cleanDigitLookalikes('9784!]y21'), '978411921');
    expect(OcrService.cleanDigitLookalikes('gs244056 54'), '9524405654');
    expect(OcrService.cleanDigitLookalikes('q09o29)8 62.'), '9090291862');
    expect(OcrService.cleanDigitLookalikes('97889l1421,'), '9788911421');
    expect(OcrService.cleanDigitLookalikes('21CS101'), '21CS101');
    expect(OcrService.cleanDigitLookalikes('INV-101'), 'INV-101');
    expect(OcrService.cleanDigitLookalikes('சந்திரேசன்'), 'சந்திரேசன்');
  });

  test('OcrService.extractCleanNumbers and TableDetectorService.toNumbersOnlyGrid strip text/spaces/symbols', () {
    final nums = OcrService.extractCleanNumbers(
      'ifloosl= 84y0251663.\n8344282)68 59\nsi loma 9784!]y21\nAmount: 1,250.50',
    );
    expect(nums, ['8490251663', '8344282168', '978411921', '1250.50']);

    const noisyGrid = DetectedTableGrid(
      rowDividers: [0.1, 0.3, 0.5, 0.7, 0.9],
      colDividers: [0.05, 0.25, 0.5, 0.9],
      detectedHeaders: ['ifloosl', 'Name', 'Phone Number'],
      cells: [
        ['', '', '9784!]y21'],
        ['', '', '8344282168 59'],
        ['si', 'loma', '84y0251663.'],
        ['junk', 'text', ''],
      ],
      cellConfidences: [
        [0.4, 0.4, 0.85],
        [0.4, 0.4, 0.90],
        [0.4, 0.4, 0.90],
        [0.3, 0.3, 0.2],
      ],
    );

    final cleanGrid = TableDetectorService.toNumbersOnlyGrid(noisyGrid);
    expect(cleanGrid.colCount, 1);
    expect(cleanGrid.detectedHeaders, ['Phone Number']);
    expect(cleanGrid.cells, [
      ['978411921'],
      ['8344282168'],
      ['8490251663'],
    ]);

    expect(
      TableDetectorService.scoreTableGridQuality(cleanGrid),
      greaterThan(TableDetectorService.scoreTableGridQuality(noisyGrid)),
    );
  });

  test('TableDetectorService computes auto-total row for numeric metrics and merges multi-page grids cleanly', () {
    final sample = TableDetectorService.defaultSampleGrid();
    final totals = TableDetectorService.computeColumnTotals(sample);
    expect(totals, {2: 2090.0});

    final withTotal = TableDetectorService.appendAutoTotalRow(sample);
    expect(withTotal.cells.length, 3);
    expect(withTotal.cells.last, ['TOTAL', '', '2090']);

    const phoneGrid = DetectedTableGrid(
      rowDividers: [0.1, 0.5, 0.9],
      colDividers: [0.1, 0.5, 0.9],
      detectedHeaders: ['Name', 'Phone Number'],
      cells: [
        ['Arun', '9788911421'],
        ['Nandha', '8344282168'],
      ],
      cellConfidences: [
        [0.95, 0.95],
        [0.95, 0.95],
      ],
    );
    expect(TableDetectorService.computeColumnTotals(phoneGrid), isEmpty);

    const page2 = DetectedTableGrid(
      rowDividers: [0.1, 0.5, 0.9],
      colDividers: [0.1, 0.4, 0.7, 0.9],
      detectedHeaders: ['ID', 'Item', 'Amount'],
      cells: [
        ['INV-103', 'Folders', '410'],
      ],
      cellConfidences: [
        [0.95, 0.95, 0.95],
      ],
    );
    final merged = TableDetectorService.mergeMultiPageGrids([sample, page2]);
    expect(merged.cells.length, 3);
    expect(merged.cells[2], ['INV-103', 'Folders', '410']);
  });

  test('TableDetectorService flags sparse non-Latin phone notebooks for AI Vision even with phone digits', () {
    const sparseTamilScan = DetectedTableGrid(
      rowDividers: [0.1, 0.25, 0.4, 0.55, 0.7, 0.85, 0.95],
      colDividers: [0.05, 0.2, 0.45, 0.85],
      detectedHeaders: ['Column A', 'Column B', 'Phone Number'],
      cells: [
        ['', '', '978411921'],
        ['', '', '8349282168'],
        ['si', 'loma', '8440251663'],
        ['', '', '9740291862'],
        ['', '', '9787225635'],
        ['', '', '9547130980'],
      ],
      cellConfidences: [
        [0.4, 0.4, 0.8],
        [0.4, 0.4, 0.9],
        [0.4, 0.4, 0.95],
        [0.4, 0.4, 0.95],
        [0.4, 0.4, 0.95],
        [0.4, 0.4, 0.95],
      ],
    );
    expect(TableDetectorService.isLikelyGarbledOrSparseOcr(sparseTamilScan), isTrue);
  });

  test('Tilted pages, title banners, and wrapped bordered tables preserve every column & value into Excel', () async {
    // 1. Tilted ~6 degree paper elements (right column shifts +0.06 Y relative to left column)
    const tilted = [
      OcrPositionedElement(text: 'ID', left: 0.08, top: 0.18, right: 0.14, bottom: 0.205),
      OcrPositionedElement(text: 'Item', left: 0.35, top: 0.20, right: 0.45, bottom: 0.225),
      OcrPositionedElement(text: 'Amount', left: 0.78, top: 0.24, right: 0.90, bottom: 0.265),
      OcrPositionedElement(text: 'INV-101', left: 0.08, top: 0.28, right: 0.20, bottom: 0.305),
      OcrPositionedElement(text: 'Paper', left: 0.35, top: 0.30, right: 0.46, bottom: 0.325),
      OcrPositionedElement(text: '850', left: 0.78, top: 0.34, right: 0.85, bottom: 0.365),
      OcrPositionedElement(text: 'INV-102', left: 0.08, top: 0.38, right: 0.20, bottom: 0.405),
      OcrPositionedElement(text: 'Ink', left: 0.35, top: 0.40, right: 0.42, bottom: 0.425),
      OcrPositionedElement(text: '320', left: 0.78, top: 0.44, right: 0.85, bottom: 0.465),
    ];

    final spatial = OcrService.reconstructSpatialText(tilted);
    expect(spatial.split('\n'), [
      'ID\tItem\tAmount',
      'INV-101\tPaper\t850',
      'INV-102\tInk\t320',
    ]);

    final tiltedGrid = TableDetectorService.buildGridFromOcrElements(
      rowDividers: const [0.1, 0.5, 0.9],
      colDividers: const [0.05, 0.5, 0.95],
      hasDetectedRowLines: false,
      hasDetectedColLines: false,
      ocrElements: tilted,
    );
    expect(tiltedGrid.detectedHeaders, ['ID', 'Item', 'Amount']);
    expect(tiltedGrid.cells, [
      ['INV-101', 'Paper', '850'],
      ['INV-102', 'Ink', '320'],
    ]);

    // 2. Title banner row above real column headers promotes row 1 cleanly without losing data
    const bannerPlusTable = [
      OcrPositionedElement(text: 'DAILY', left: 0.32, top: 0.08, right: 0.42, bottom: 0.10),
      OcrPositionedElement(text: 'SALES', left: 0.43, top: 0.08, right: 0.54, bottom: 0.10),
      OcrPositionedElement(text: 'S.No', left: 0.06, top: 0.18, right: 0.12, bottom: 0.20),
      OcrPositionedElement(text: 'Item', left: 0.28, top: 0.18, right: 0.40, bottom: 0.20),
      OcrPositionedElement(text: 'Qty', left: 0.58, top: 0.18, right: 0.66, bottom: 0.20),
      OcrPositionedElement(text: 'Amount', left: 0.78, top: 0.18, right: 0.90, bottom: 0.20),
      OcrPositionedElement(text: '1', left: 0.06, top: 0.26, right: 0.09, bottom: 0.28),
      OcrPositionedElement(text: 'Notebook', left: 0.28, top: 0.26, right: 0.44, bottom: 0.28),
      OcrPositionedElement(text: '4', left: 0.58, top: 0.26, right: 0.62, bottom: 0.28),
      OcrPositionedElement(text: '240', left: 0.78, top: 0.26, right: 0.85, bottom: 0.28),
    ];
    final bannerGrid = TableDetectorService.buildGridFromOcrElements(
      rowDividers: const [0.05, 0.14, 0.23, 0.33],
      colDividers: const [0.04, 0.20, 0.52, 0.72, 0.95],
      hasDetectedRowLines: true,
      hasDetectedColLines: true,
      ocrElements: bannerPlusTable,
    );
    expect(bannerGrid.detectedHeaders, ['S.No', 'Item', 'Qty', 'Amount']);
    expect(bannerGrid.cells, [
      ['1', 'Notebook', '4', '240'],
    ]);

    // 3. End-to-end exact Excel persistence across all columns & rows
    final tempDir = await Directory.systemTemp.createTemp('sms_exact_tbl_');
    addTearDown(() => tempDir.delete(recursive: true));
    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tempDir);
    final xlsxPath = await excelSvc.createStarterWorkbook(fileName: 'Exact_Check.xlsx');
    final colTypes = TableDetectorService.inferColumnTypes(tiltedGrid);
    final written = await excelSvc.writeTableRows(
      filePath: xlsxPath,
      sheetName: 'Sheet1',
      tableRows: tiltedGrid.cells,
      columnMapping: {
        for (var c = 0; c < tiltedGrid.detectedHeaders.length; c++)
          c: ColumnRule(
            excelColumnLetter: ExcelService.indexToColumnLetter(c),
            headerName: tiltedGrid.detectedHeaders[c],
            valueType: colTypes[c],
          ),
      },
    );
    expect(written, 2);
    final preview = await excelSvc.inspectWorkbook(xlsxPath);
    expect(preview.headers.where((h) => h.isNotEmpty).toList(), ['ID', 'Item', 'Amount']);
    expect(preview.sampleRows, [
      ['INV-101', 'Paper', '850'],
      ['INV-102', 'Ink', '320'],
    ]);
  });

  test('TableDetectorService predicts semantic Name / Phone Number / Place headers and preserves phones as idCode', () {
    const rawGrid = DetectedTableGrid(
      rowDividers: [0.1, 0.4, 0.7, 0.95],
      colDividers: [0.05, 0.14, 0.42, 0.74, 0.95],
      detectedHeaders: [],
      cells: [
        ['1', 'சந்திரேசன்', '9788911421', 'ஈசர்'],
        ['2', 'நந்தா', '8344282168', 'ஏமூர்'],
        ['3', 'தீர்த்தமலை துரை', '84y0251663.', ''],
      ],
      cellConfidences: [
        [0.95, 0.95, 0.95, 0.95],
        [0.95, 0.95, 0.95, 0.95],
        [0.95, 0.95, 0.88, 0.95],
      ],
    );

    final predicted = TableDetectorService.predictSemanticHeadersAndRelations(rawGrid);
    expect(predicted.detectedHeaders, ['S.No', 'Name', 'Phone Number', 'Place / Relation']);
    expect(predicted.cells[2][2], '8490251663');

    final colTypes = TableDetectorService.inferColumnTypes(predicted);
    expect(colTypes[2], ColumnValueType.idCode);

    expect(
      TableDetectorService.isLikelyGarbledOrSparseOcr(
        const DetectedTableGrid(
          rowDividers: [0.1, 0.5],
          colDividers: [0.1, 0.4, 0.7],
          detectedHeaders: ['ifloosl', '', ''],
          cells: [
            ['', '', '84y0251663.'],
          ],
          cellConfidences: [
            [0.5, 0.5, 0.6],
          ],
        ),
      ),
      isTrue,
    );
    expect(TableDetectorService.isLikelyGarbledOrSparseOcr(predicted), isFalse);

    final rescued = TableDetectorService.predictSemanticHeadersAndRelations(
      const DetectedTableGrid(
        rowDividers: [0.1, 0.5, 0.9],
        colDividers: [0.1, 0.5, 0.9],
        detectedHeaders: ['ifloosl', ''],
        cells: [
          ['Arun', '8344282)68'],
          ['Nandha', 'gs244056 54'],
        ],
        cellConfidences: [
          [0.8, 0.8],
          [0.8, 0.8],
        ],
      ),
    );
    expect(rescued.detectedHeaders, ['Name', 'Phone Number']);
    expect(rescued.cells[0][1], '8344282168');
    expect(rescued.cells[1][1], '9524405654');
  });

  test('AiVisionOcrService extracts handwritten Tamil notebook table cleanly from Gemini API response', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) async {
        expect(req.method, 'POST');
        await req.drain<void>();
        final payload = jsonEncode({
          'candidates': [
            {
              'content': {
                'parts': [
                  {
                    'text': jsonEncode({
                      'headers': ['S.No', 'Name', 'Phone Number', 'Place / Relation'],
                      'rows': [
                        ['1', 'சந்திரேசன்', '9788911421', 'ஈசர்'],
                        ['3', 'தீர்த்தமலை துரை', '8940251663', ''],
                        ['8', 'ருத்திரயன்', '9443948976 / 9486070925', 'கலெக்டர் ஆபீஸ்'],
                        ['9', 'மாரியப்பன்', '9524405654 / 9597130980', 'சேலம்'],
                      ],
                    }),
                  },
                ],
              },
            },
          ],
        });
        req.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..add(utf8.encode(payload));
        await req.response.close();
      });

      final aiSvc = AiVisionOcrService(
        AuthSecurityService(),
        geminiBaseUriOverride: Uri.parse('http://127.0.0.1:${server.port}/v1beta'),
      );

      final grid = await aiSvc.extractStructuredTableWithAi(
        imageBytes: Uint8List.fromList([1, 2, 3, 4]),
        overrideApiKey: 'AIzaTestDummyKey123',
        hintContext: 'Phone Book',
      );

      expect(grid.detectedHeaders, ['S.No', 'Name', 'Phone Number', 'Place / Relation']);
      expect(grid.cells.length, 4);
      expect(grid.cells[0], ['1', 'சந்திரேசன்', '9788911421', 'ஈசர்']);
      expect(grid.cells[2][2], '9443948976 / 9486070925');
      expect(grid.cells[3][3], 'சேலம்');

      final ocrResult = AiVisionOcrService.gridToOcrResult(grid);
      expect(ocrResult.extractedKeyValues['Name'], 'சந்திரேசன்');
      expect(ocrResult.extractedKeyValues['Phone Number'], '9788911421');
      expect(ocrResult.extractedLines.length, 4);
    }, _DirectHttpOverrides());
  });

  test('Staff mark batch helpers extract only configured columns & fastMode skips heavy pass', () async {
    const ocr = OcrRecognitionResult(
      rawText: 'Name: Arun\nReg: 21CS101\nSection: A\nYear: III\nCollege: ABC\nMark: 94',
      filteredValue: '94',
      detectedKey: '21CS101',
      detectedLabel: 'Arun',
      extractedKeyValues: {
        'Name': 'Arun',
        'Reg': '21CS101',
        'Section': 'A',
        'Year': 'III',
        'College': 'ABC',
        'Mark': '94',
      },
      digitConfidences: [],
      overallConfidence: 0.96,
    );

    final cols = TableDetectorService.extractConfiguredColumnsFromOcr(
      ocr: ocr,
      targetHeaders: const ['Reg No', 'Mark'],
    );
    expect(cols, {'A': '21CS101', 'B': '94'});

    const fullRegister = DetectedTableGrid(
      rowDividers: [0.1, 0.5, 0.9],
      colDividers: [0.05, 0.25, 0.55, 0.75, 0.95],
      detectedHeaders: ['Reg No', 'Name', 'Section', 'Mark'],
      cells: [
        ['21CS101', 'Arun', 'A', '94'],
        ['21CS102', 'Meena', 'B', '88'],
      ],
      cellConfidences: [
        [0.95, 0.95, 0.95, 0.95],
        [0.95, 0.95, 0.95, 0.95],
      ],
    );

    final filtered = TableDetectorService.filterGridColumnsForHeaders(
      grid: fullRegister,
      targetHeaders: const ['Reg No', 'Mark'],
    );
    expect(filtered.detectedHeaders, ['Reg No', 'Mark']);
    expect(filtered.cells, [
      ['21CS101', '94'],
      ['21CS102', '88'],
    ]);

    final sampleBytes = ImageProcessingService.generateSampleDocumentImage(
      recordKey: '21CS101',
      title: 'Arun',
      valueText: '94',
    );
    final imgSvc = ImageProcessingService(AuthSecurityService());
    final fastProcessed = await imgSvc.processForOcr(
      sourceBytes: sampleBytes,
      selectedArea: const NormalizedRect(left: 0, top: 0, width: 1, height: 1),
      fastMode: true,
    );
    expect(fastProcessed.ocrPaperBytes, isNull);
    expect(fastProcessed.croppedRegionBytes, isNotEmpty);
  });

  test('ExcelAutomationService.deleteColumnFromSheet removes column cleanly and prevents deleting last column', () async {
    final tempDir = await Directory.systemTemp.createTemp('sms_del_col_');
    addTearDown(() => tempDir.delete(recursive: true));

    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tempDir);
    final autoSvc = ExcelAutomationService(
      excelSvc,
      documentsDirectoryProvider: () async => tempDir,
    );
    final path = await excelSvc.createNewWorkbook(
      title: 'ColsTest',
      sheetName: 'Data',
      headers: const ['ID', 'Item', 'Amount'],
      initialRows: const [
        ['1', 'Pen', '50'],
        ['2', 'Book', '120'],
      ],
    );

    final afterDeleteMiddle = await autoSvc.deleteColumnFromSheet(
      filePath: path,
      sheetName: 'Data',
      columnIndex: 1,
    );
    expect(afterDeleteMiddle.headers, ['ID', 'Amount']);
    expect(afterDeleteMiddle.sampleRows, [
      ['1', '50'],
      ['2', '120'],
    ]);

    final afterDeleteLast = await autoSvc.deleteColumnFromSheet(
      filePath: path,
      sheetName: 'Data',
      columnIndex: 1,
    );
    expect(afterDeleteLast.headers, ['ID']);
    expect(afterDeleteLast.sampleRows, [
      ['1'],
      ['2'],
    ]);

    await expectLater(
      autoSvc.deleteColumnFromSheet(
        filePath: path,
        sheetName: 'Data',
        columnIndex: 0,
      ),
      throwsArgumentError,
    );
  });

  test('OcrService spatial reconstruction, unit safety, and partial pixel border fallback prevent value mismatch', () {
    // 1. Spatial reconstruction keeps multi-column lines aligned row-by-row even when boxes arrive column-first
    const outOfOrderBoxes = [
      // Col 1 boxes first (simulating ML Kit block-by-block reading order)
      OcrPositionedElement(text: 'Item', left: 0.05, top: 0.10, right: 0.18, bottom: 0.13),
      OcrPositionedElement(text: 'Rice 5kg', left: 0.05, top: 0.20, right: 0.25, bottom: 0.23),
      OcrPositionedElement(text: 'Sugar 1kg', left: 0.05, top: 0.30, right: 0.27, bottom: 0.33),
      // Col 2 boxes next
      OcrPositionedElement(text: 'Qty', left: 0.45, top: 0.10, right: 0.52, bottom: 0.13),
      OcrPositionedElement(text: '2', left: 0.47, top: 0.20, right: 0.50, bottom: 0.23),
      OcrPositionedElement(text: '1', left: 0.47, top: 0.30, right: 0.50, bottom: 0.33),
      // Col 3 boxes last
      OcrPositionedElement(text: 'Amount', left: 0.75, top: 0.10, right: 0.90, bottom: 0.13),
      OcrPositionedElement(text: '640', left: 0.78, top: 0.20, right: 0.87, bottom: 0.23),
      OcrPositionedElement(text: '52', left: 0.80, top: 0.30, right: 0.87, bottom: 0.33),
    ];

    final spatial = OcrService.reconstructSpatialText(outOfOrderBoxes);
    expect(spatial.split('\n'), [
      'Item\tQty\tAmount',
      'Rice 5kg\t2\t640',
      'Sugar 1kg\t1\t52',
    ]);

    final ocrSvc = OcrService(ValidationEngine());
    final ocr = ocrSvc.interpretRecognizedText(
      rawText: spatial,
      valueType: ColumnValueType.text,
      mlConfidence: 0.94,
    );
    expect(ocr.overallConfidence, greaterThanOrEqualTo(0.88));
    final multiColGrid = TableDetectorService.buildStructuredGridFromOcrResult(ocr);
    expect(multiColGrid.detectedHeaders, ['Item', 'Qty', 'Amount']);
    expect(multiColGrid.cells, [
      ['Rice 5kg', '2', '640'],
      ['Sugar 1kg', '1', '52'],
    ]);

    // 2. Units, ordinals, and hyphenated IDs must not be corrupted
    expect(OcrService.cleanDigitLookalikes('500g'), '500g');
    expect(OcrService.cleanDigitLookalikes('250ml'), '250ml');
    expect(OcrService.cleanDigitLookalikes('2L'), '2L');
    expect(OcrService.cleanDigitLookalikes('1st'), '1st');
    expect(OcrService.cleanDigitLookalikes('1200 5000'), '1200 5000');

    final hyphenId = ocrSvc.interpretRecognizedText(
      rawText: 'INV-101\nAmount: 1250',
      valueType: ColumnValueType.number,
      mlConfidence: 0.93,
    );
    expect(hyphenId.extractedKeyValues.containsKey('INV'), isFalse);
    expect(hyphenId.extractedKeyValues['Amount'], '1250');
    expect(hyphenId.digitConfidences.any((d) => d.isLowConfidence), isFalse);

    // 3. Partial pixel grid borders (3 rows / 3 cols) must NOT squash 5 OCR rows or 4 columns
    const elems = [
      OcrPositionedElement(text: 'ID', left: 0.04, top: 0.10, right: 0.10, bottom: 0.125),
      OcrPositionedElement(text: 'Item', left: 0.22, top: 0.10, right: 0.34, bottom: 0.125),
      OcrPositionedElement(text: 'Qty', left: 0.56, top: 0.10, right: 0.64, bottom: 0.125),
      OcrPositionedElement(text: 'Total', left: 0.78, top: 0.10, right: 0.90, bottom: 0.125),
      OcrPositionedElement(text: 'A1', left: 0.04, top: 0.22, right: 0.10, bottom: 0.245),
      OcrPositionedElement(text: 'Office', left: 0.22, top: 0.22, right: 0.31, bottom: 0.245),
      OcrPositionedElement(text: 'Supplies', left: 0.32, top: 0.22, right: 0.44, bottom: 0.245),
      OcrPositionedElement(text: '2', left: 0.58, top: 0.22, right: 0.61, bottom: 0.245),
      OcrPositionedElement(text: '450', left: 0.80, top: 0.22, right: 0.88, bottom: 0.245),
      OcrPositionedElement(text: 'A2', left: 0.04, top: 0.35, right: 0.10, bottom: 0.375),
      OcrPositionedElement(text: 'Printer', left: 0.22, top: 0.35, right: 0.32, bottom: 0.375),
      OcrPositionedElement(text: 'Ink', left: 0.33, top: 0.35, right: 0.39, bottom: 0.375),
      OcrPositionedElement(text: '1', left: 0.58, top: 0.35, right: 0.61, bottom: 0.375),
      OcrPositionedElement(text: '840', left: 0.80, top: 0.35, right: 0.88, bottom: 0.375),
      OcrPositionedElement(text: 'A3', left: 0.04, top: 0.48, right: 0.10, bottom: 0.505),
      OcrPositionedElement(text: 'Paper', left: 0.22, top: 0.48, right: 0.31, bottom: 0.505),
      OcrPositionedElement(text: '3', left: 0.58, top: 0.48, right: 0.61, bottom: 0.505),
      OcrPositionedElement(text: '600', left: 0.80, top: 0.48, right: 0.88, bottom: 0.505),
    ];

    final grid = TableDetectorService.buildGridFromOcrElements(
      rowDividers: const [0.08, 0.16, 0.90], // Only 2 partial bands detected by pixel scan
      colDividers: const [0.02, 0.50, 0.95], // Only 2 partial cols detected by pixel scan
      hasDetectedRowLines: true,
      hasDetectedColLines: true,
      ocrElements: elems,
    );
    expect(grid.detectedHeaders, ['ID', 'Item', 'Qty', 'Total']);
    expect(grid.cells, [
      ['A1', 'Office Supplies', '2', '450'],
      ['A2', 'Printer Ink', '1', '840'],
      ['A3', 'Paper', '3', '600'],
    ]);
  });

  test('Dark-blue marksheet inversion, tight column separation, and sparse column alignment stay accurate', () async {
    // 1. Dark-blue 452x500 image with white grid borders spanning 42% of height & dense 12 rows
    final blueReport = img.Image(width: 452, height: 500);
    img.fill(blueReport, color: img.ColorRgb8(20, 62, 118));
    // Draw 13 horizontal table lines across 40% height (~16px row spacing)
    for (var r = 0; r <= 12; r++) {
      final y = 95 + r * 17;
      img.drawLine(
        blueReport,
        x1: 30,
        y1: y,
        x2: 416,
        y2: y,
        color: img.ColorRgb8(245, 245, 245),
        thickness: 2,
      );
    }
    // Draw 6 vertical column borders (including narrow Grade column)
    for (final x in [30, 106, 182, 272, 316, 416]) {
      img.drawLine(
        blueReport,
        x1: x,
        y1: 95,
        x2: x,
        y2: 299,
        color: img.ColorRgb8(245, 245, 245),
        thickness: 2,
      );
    }
    final blueBytes = Uint8List.fromList(img.encodeJpg(blueReport, quality: 92));

    final imgProc = ImageProcessingService(AuthSecurityService());
    final processed = await imgProc.processForOcr(
      sourceBytes: blueBytes,
      selectedArea: const NormalizedRect(left: 0, top: 0, width: 1, height: 1),
      fastMode: false,
    );
    final normalizedImg = img.decodeImage(processed.bestOcrBytes)!;
    expect(normalizedImg.width, greaterThanOrEqualTo(900));
    final corner = normalizedImg.getPixel(10, 10);
    final cornerLuma = 0.299 * corner.r + 0.587 * corner.g + 0.114 * corner.b;
    expect(cornerLuma, greaterThan(220.0));

    final detector = TableDetectorService();
    final detectedBorders = await detector.detectTableGrid(processed.bestOcrBytes);
    expect(detectedBorders.colCount, greaterThanOrEqualTo(5));
    expect(detectedBorders.rowCount, greaterThanOrEqualTo(10));

    // 2. Tight header spacing (`Total Marks` | `Marks Obtained` | `Grade`) & missing middle cells
    // must NOT merge headers or shift `Very Good` left into Col C.
    const marksheetElems = [
      // Tightly spaced 5-col table headers
      OcrPositionedElement(text: 'Subjects', left: 0.09, top: 0.20, right: 0.20, bottom: 0.222),
      OcrPositionedElement(text: 'Total', left: 0.25, top: 0.20, right: 0.31, bottom: 0.222),
      OcrPositionedElement(text: 'Marks', left: 0.316, top: 0.20, right: 0.39, bottom: 0.222),
      OcrPositionedElement(text: 'Marks', left: 0.415, top: 0.20, right: 0.49, bottom: 0.222),
      OcrPositionedElement(text: 'Obtained', left: 0.496, top: 0.20, right: 0.59, bottom: 0.222),
      OcrPositionedElement(text: 'Grade', left: 0.615, top: 0.20, right: 0.685, bottom: 0.222),
      OcrPositionedElement(text: 'Remarks', left: 0.75, top: 0.20, right: 0.86, bottom: 0.222),
      // Row 1 (full 5 cols)
      OcrPositionedElement(text: 'Sub-1', left: 0.11, top: 0.24, right: 0.18, bottom: 0.262),
      OcrPositionedElement(text: '100', left: 0.30, top: 0.24, right: 0.35, bottom: 0.262),
      OcrPositionedElement(text: '80', left: 0.48, top: 0.24, right: 0.52, bottom: 0.262),
      OcrPositionedElement(text: 'A', left: 0.64, top: 0.24, right: 0.66, bottom: 0.262),
      OcrPositionedElement(text: 'Very', left: 0.71, top: 0.24, right: 0.76, bottom: 0.262),
      OcrPositionedElement(text: 'Good', left: 0.766, top: 0.24, right: 0.83, bottom: 0.262),
      // Row 2 (suppose 80 & A were blank — `Very Good` must remain in Col 4, NOT Col 2)
      OcrPositionedElement(text: 'Sub-2', left: 0.11, top: 0.28, right: 0.18, bottom: 0.302),
      OcrPositionedElement(text: '100', left: 0.30, top: 0.28, right: 0.35, bottom: 0.302),
      OcrPositionedElement(text: 'Very', left: 0.71, top: 0.28, right: 0.76, bottom: 0.302),
      OcrPositionedElement(text: 'Good', left: 0.766, top: 0.28, right: 0.83, bottom: 0.302),
    ];

    final parsed = TableDetectorService.buildGridFromOcrElements(
      rowDividers: const [],
      colDividers: const [],
      hasDetectedRowLines: false,
      hasDetectedColLines: false,
      ocrElements: marksheetElems,
    );
    expect(
      parsed.detectedHeaders,
      ['Subjects', 'Total Marks', 'Marks Obtained', 'Grade', 'Remarks'],
    );
    expect(parsed.cells[0], ['Sub-1', '100', '80', 'A', 'Very Good']);
    expect(parsed.cells[1], ['Sub-2', '100', '', '', 'Very Good']);
    expect(TableDetectorService.isCoherentTableGrid(parsed), isTrue);
  });

  test('uploadWorkbookFromPickedFile creates named session and supports .tsv & Unicode filenames', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;

    final tempDir = await Directory.systemTemp.createTemp('sms_upload_named_');
    addTearDown(() => tempDir.delete(recursive: true));

    final db = LocalDatabase(customPath: p.join(tempDir.path, 'named.db'));
    final storage = SqliteStorageRepository(db);
    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tempDir);

    // Verify .tsv conversion works cleanly
    final tsvBytes = Uint8List.fromList(
      utf8.encode('ID\tItem\tAmount\nT1\tMilk\t64\n'),
    );
    final tsvPath = await excelSvc.persistUploadedWorkbook(
      bytes: tsvBytes,
      originalFileName: 'daily_log.tsv',
    );
    final tsvPreview = await excelSvc.inspectWorkbook(tsvPath);
    expect(tsvPreview.headers, ['ID', 'Item', 'Amount']);
    expect(tsvPreview.sampleRows.first, ['T1', 'Milk', '64']);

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

    final book1 = Excel.createExcel();
    book1['Sheet1'].appendRow([TextCellValue('ID'), TextCellValue('Amount')]);
    book1['Sheet1'].appendRow([TextCellValue('A1'), TextCellValue('100')]);
    final bytes1 = Uint8List.fromList(book1.save()!);

    // First upload renames untouched Quick Scan Sheet cleanly
    await notifier.uploadWorkbookFromPickedFile(
      bytes: bytes1,
      originalFileName: 'வரவு_செலவு.xlsx',
      activateOnCurrentSession: true,
    );
    var ws = container.read(workspaceProvider);
    expect(ws.activeSession?.title, 'வரவு_செலவு');

    // Simulate a scan on the first sheet, then upload a second sheet -> keeps both!
    await storage.saveSession(ws.activeSession!.copyWith(scannedCount: 1));
    await notifier.loadAll(skipGoogleSilentAuth: true);

    await notifier.uploadWorkbookFromPickedFile(
      bytes: tsvBytes,
      originalFileName: 'Shop_Sales.tsv',
      activateOnCurrentSession: true,
    );
    ws = container.read(workspaceProvider);
    expect(ws.activeSession?.title, 'Shop_Sales');
    expect(ws.sessions.map((s) => s.title), containsAll(['வரவு_செலவு', 'Shop_Sales']));

    // .xlsm workbook uploads cleanly without unsupported-extension error
    expect(ExcelService.cleanDisplayTitle('Macro_Book.xlsm'), 'Macro_Book');
    final xlsmPath = await excelSvc.persistUploadedWorkbook(
      bytes: bytes1,
      originalFileName: 'Macro_Book.xlsm',
      overrideDirectory: tempDir,
    );
    expect(File(xlsmPath).existsSync(), isTrue);
  });

  test('AiVisionOcrService.runTextCopilotPrompt calls Managed AI Proxy /v1/text-prompt cleanly', () async {
    final prevHttp = HttpOverrides.current;
    HttpOverrides.global = _DirectHttpOverrides();
    addTearDown(() => HttpOverrides.global = prevHttp);

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    String? requestedPath;
    server.listen((req) async {
      requestedPath = req.uri.path;
      await utf8.decoder.bind(req).join();
      req.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write('{"action":"sort","column":1}');
      await req.response.close();
    });

    final aiSvc = AiVisionOcrService(
      AuthSecurityService(),
      managedProxyUriOverride: Uri.parse('http://127.0.0.1:${server.port}'),
    );
    final result = await aiSvc.runTextCopilotPrompt(prompt: 'Sort by Amount');
    expect(requestedPath, '/v1/text-prompt');
    expect(result, '{"action":"sort","column":1}');
  });

  test('Portal HTML .xlsx & SpreadsheetML .xls exports convert cleanly and batch multi-sheet upload keeps every sheet switchable', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final tempDir = await Directory.systemTemp.createTemp('sms_multi_upload_');
    addTearDown(() => tempDir.delete(recursive: true));

    final db = LocalDatabase(customPath: p.join(tempDir.path, 'multi.db'));
    final storage = SqliteStorageRepository(db);
    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tempDir);

    // 1. Portal HTML <table> exported with .xlsx extension
    final htmlBytes = Uint8List.fromList(utf8.encode(
      '<html><body><table>'
      '<tr><th>Student</th><th>Marks</th></tr>'
      '<tr><td>Anitha</td><td>96</td></tr>'
      '<tr><td>Karthik</td><td>91</td></tr>'
      '</table></body></html>',
    ));
    final htmlPath = await excelSvc.persistUploadedWorkbook(
      bytes: htmlBytes,
      originalFileName: 'Portal_Marks.xlsx',
      overrideDirectory: tempDir,
    );
    final htmlPreview = await excelSvc.inspectWorkbook(htmlPath);
    expect(htmlPreview.headers, ['Student', 'Marks']);
    expect(htmlPreview.sampleRows, [
      ['Anitha', '96'],
      ['Karthik', '91'],
    ]);

    // 2. SpreadsheetML XML saved as .xls
    final xmlBytes = Uint8List.fromList(utf8.encode(
      '<?xml version="1.0"?>'
      '<Workbook xmlns="urn:schemas-microsoft-com:office:spreadsheet">'
      '<Worksheet ss:Name="Ledger">'
      '<Table>'
      '<Row><Cell><Data ss:Type="String">Item</Data></Cell>'
      '<Cell><Data ss:Type="String">Amount</Data></Cell></Row>'
      '<Row><Cell><Data ss:Type="String">Tea</Data></Cell>'
      '<Cell><Data ss:Type="Number">45</Data></Cell></Row>'
      '</Table></Worksheet></Workbook>',
    ));
    final xmlPath = await excelSvc.persistUploadedWorkbook(
      bytes: xmlBytes,
      originalFileName: 'Tally_Ledger.xls',
      overrideDirectory: tempDir,
    );
    final xmlPreview = await excelSvc.inspectWorkbook(xmlPath);
    expect(xmlPreview.activeSheet, 'Ledger');
    expect(xmlPreview.headers, ['Item', 'Amount']);
    expect(xmlPreview.sampleRows, [
      ['Tea', '45'],
    ]);

    // 3. Batch upload preserves EVERY valid sheet (including Unicode) & isolates corrupt files
    final book1 = Excel.createExcel();
    book1['Sheet1'].appendRow([TextCellValue('Code'), TextCellValue('Qty')]);
    book1['Sheet1'].appendRow([TextCellValue('A1'), TextCellValue('12')]);
    final book1Bytes = Uint8List.fromList(book1.save()!);

    final csv2Bytes = Uint8List.fromList(utf8.encode('Item,Total\nPen,150\nBook,320\n'));
    final badBytes = Uint8List.fromList([0xD0, 0xCF, 0x11, 0xE0, 0x00, 0x01]);

    final container = ProviderContainer(
      overrides: [
        localDatabaseProvider.overrideWithValue(db),
        excelServiceProvider.overrideWithValue(excelSvc),
        storageRepositoryProvider.overrideWithValue(storage),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });

    final notifier = container.read(workspaceProvider.notifier);
    await notifier.loadAll(skipGoogleSilentAuth: true);

    final batchRes = await notifier.uploadMultipleWorkbooksFromFiles([
      BatchUploadItemInput(bytes: book1Bytes, originalFileName: 'கணக்கு_1.xlsx'),
      BatchUploadItemInput(bytes: badBytes, originalFileName: 'Protected_Old.xls'),
      BatchUploadItemInput(bytes: csv2Bytes, originalFileName: 'Shop_Sales_Feb.csv'),
    ]);

    expect(batchRes.imported.length, 2);
    expect(batchRes.failed.keys, ['Protected_Old.xls']);

    final ws = container.read(workspaceProvider);
    expect(
      ws.sessions.map((s) => s.title),
      containsAll(['கணக்கு_1', 'Shop_Sales_Feb']),
    );
    expect(ws.activeSession?.title, 'Shop_Sales_Feb');

    // Switch back to the first uploaded Unicode sheet in 1 tap
    final firstSession = ws.sessions.firstWhere((s) => s.title == 'கணக்கு_1');
    await notifier.selectSession(firstSession);
    final switched = container.read(workspaceProvider);
    expect(switched.activeSession?.title, 'கணக்கு_1');
    expect(switched.excelPreview?.sampleRows.first, ['A1', '12']);
  });
}

class _DirectHttpOverrides extends HttpOverrides {}
