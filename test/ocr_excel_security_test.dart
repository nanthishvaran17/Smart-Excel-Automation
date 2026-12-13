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

  test('OcrService applies handwriting correction and flags ambiguous digits', () {
    final ocr = OcrService(ValidationEngine());

    final corrected = ocr.interpretRecognizedText(
      rawText: '7l',
      valueType: ColumnValueType.number,
      staffHandwritingCorrections: {'7l': '77'},
    );
    expect(corrected.filteredValue, '77');
    expect(corrected.digitConfidences.any((d) => d.isLowConfidence), isTrue);

    final regAndMark = ocr.interpretRecognizedText(
      rawText: 'REG: 24CS001\nTOTAL MARK: 85',
      valueType: ColumnValueType.number,
      knownRegisterNumbers: const ['24CS001', '24CS002'],
    );
    expect(regAndMark.detectedRegisterNumber, '24CS001');
    expect(regAndMark.filteredValue, '85');

    final customReg = ocr.interpretRecognizedText(
      rawText: 'Roll: 2024CSE019  Score: 92',
      valueType: ColumnValueType.number,
      knownRegisterNumbers: const ['2024CSE019'],
    );
    expect(customReg.detectedRegisterNumber, '2024CSE019');
    expect(customReg.filteredValue, '92');
  });

  test('ExcelService auto-maps headers and decodes xlsx bytes', () {
    final excelSvc = ExcelService();
    expect(ExcelService.columnLetterToIndex('A'), 0);
    expect(ExcelService.columnLetterToIndex('C'), 2);
    expect(ExcelService.indexToColumnLetter(2), 'C');

    final book = Excel.createExcel();
    final sheet = book['Marks'];
    sheet.appendRow([
      TextCellValue('Register No'),
      TextCellValue('Student Name'),
      TextCellValue('External Mark'),
    ]);
    sheet.appendRow([
      TextCellValue('24CS001'),
      TextCellValue('Aarav'),
      const IntCellValue(86),
    ]);
    final bytes = Uint8List.fromList(book.save()!);

    final preview = excelSvc.inspectWorkbookBytes(
      bytes: bytes,
      filePath: 'sample.xlsx',
      preferredSheet: 'Marks',
    );
    expect(preview.registerToRowIndex['24CS001'], 1);

    final mapping = excelSvc.autoMapHeaders(
      mappingId: 'M1',
      filePath: 'sample.xlsx',
      sheetName: 'Marks',
      headers: preview.headers,
    );
    expect(mapping.registerNoColumn, 'A');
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

    expect(await auth.isBiometricLockEnabled(), isTrue);
    await auth.setBiometricLockEnabled(false);
    expect(await auth.isBiometricLockEnabled(), isFalse);

    final cap = await auth.getBiometricCapability();
    expect(cap.displayLabel, isNotEmpty);

    final bioOutcome = await auth.authenticateBiometricDetailed('Test unlock');
    expect(bioOutcome.isSuccess, isFalse);
  });

  test('ExcelService extracts student rosters from xlsx bytes and CSV', () {
    final excelSvc = ExcelService();
    final book = Excel.createExcel();
    final sheet = book['Marks'];
    sheet.appendRow([
      TextCellValue('Register No'),
      TextCellValue('Student Name'),
      TextCellValue('Mark'),
    ]);
    sheet.appendRow([
      TextCellValue('24IT010'),
      TextCellValue('Priya S'),
      const IntCellValue(91),
    ]);
    final bytes = Uint8List.fromList(book.save()!);

    final xlsxStudents = excelSvc.extractStudentsFromBytes(
      bytes: bytes,
      preferredSheet: 'Marks',
      department: 'IT',
    );
    expect(xlsxStudents.length, 1);
    expect(xlsxStudents.first.registerNumber, '24IT010');
    expect(xlsxStudents.first.name, 'Priya S');
    expect(xlsxStudents.first.excelRowIndex, 1);

    final csvStudents = excelSvc.extractStudentsFromCsv(
      'Register No,Student Name\n24CS099,Karthik V\n24CS100,Divya M',
      department: 'CSE',
    );
    expect(csvStudents.length, 2);
    expect(csvStudents.first.registerNumber, '24CS099');
    expect(csvStudents.last.name, 'Divya M');
  });

  test('ExcelService persists uploaded .xlsx/.csv, rejects .xls, and detects banner-offset columns', () async {
    final tempDir = await Directory.systemTemp.createTemp('sms_excel_upload_');
    addTearDown(() => tempDir.delete(recursive: true));

    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tempDir);

    // 1. Legacy .xls binary must throw clear FormatException
    await expectLater(
      excelSvc.persistUploadedWorkbook(
        bytes: Uint8List.fromList([0xD0, 0xCF, 0x11, 0xE0, 0x00, 0x01]),
        originalFileName: 'legacy.xls',
      ),
      throwsA(isA<FormatException>()),
    );

    // 2. CSV upload converts cleanly into a persistent .xlsx workbook
    final csvBytes = Uint8List.fromList(
      utf8.encode('\uFEFFS.No;Register No;Student Name;External Mark\n1;24IT101;Ananya R;\n'),
    );
    final convertedPath = await excelSvc.persistUploadedWorkbook(
      bytes: csvBytes,
      originalFileName: 'it_marks.csv',
    );
    expect(File(convertedPath).existsSync(), isTrue);
    expect(convertedPath.endsWith('.xlsx'), isTrue);

    final csvPreview = await excelSvc.inspectWorkbook(convertedPath);
    expect(csvPreview.registerColumnLetter, 'B');
    expect(csvPreview.studentNameColumnLetter, 'C');
    expect(csvPreview.suggestedMarkColumnLetter, 'D');
    expect(csvPreview.registerToRowIndex['24IT101'], 1);

    // 3. Banner-offset .xlsx sheet with Register No in Column B writes to exact row
    final book = Excel.createExcel();
    const sheetName = 'CS301';
    final defaultSheet = book.getDefaultSheet();
    if (defaultSheet != null && defaultSheet != sheetName) {
      book.rename(defaultSheet, sheetName);
    }
    final sheet = book[sheetName];
    sheet.appendRow([TextCellValue('SRI MURUGAN COLLEGE OF ENGINEERING')]);
    sheet.appendRow([TextCellValue('')]);
    sheet.appendRow([
      TextCellValue('S.No'),
      TextCellValue('Register No'),
      TextCellValue('Student Name'),
      TextCellValue('External Mark'),
    ]);
    sheet.appendRow([
      const IntCellValue(1),
      TextCellValue('24CS501'),
      TextCellValue('Karthik K'),
      TextCellValue(''),
    ]);
    final xlsxBytes = Uint8List.fromList(book.save()!);

    final persistedXlsx = await excelSvc.persistUploadedWorkbook(
      bytes: xlsxBytes,
      originalFileName: 'college_sheet.xlsx',
    );
    final preview = await excelSvc.inspectWorkbook(persistedXlsx);
    expect(preview.headerRowIndex, 2);
    expect(preview.registerColumnLetter, 'B');
    expect(preview.suggestedMarkColumnLetter, 'D');
    expect(preview.registerToRowIndex['24CS501'], 3);

    final writtenRow = await excelSvc.writeCellByRegisterNumber(
      filePath: persistedXlsx,
      sheetName: sheetName,
      registerNumber: '24CS501',
      targetColumnLetter: 'D',
      value: '89',
      valueType: ColumnValueType.number,
    );
    expect(writtenRow, 3);

    final reloaded = await excelSvc.inspectWorkbook(persistedXlsx);
    expect(reloaded.sampleRows.first[3], '89');
  });

  test('WorkspaceNotifier preserves uploaded workbook across loadAll and tab switches', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;

    final tempDir = await Directory.systemTemp.createTemp('sms_ws_upload_');
    addTearDown(() => tempDir.delete(recursive: true));

    final db = LocalDatabase(customPath: p.join(tempDir.path, 'ws.db'));
    final storage = SqliteStorageRepository(db);
    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tempDir);

    final book = Excel.createExcel();
    const sheet1 = 'Theory';
    final def = book.getDefaultSheet();
    if (def != null && def != sheet1) {
      book.rename(def, sheet1);
    }
    book[sheet1].appendRow([
      TextCellValue('Register No'),
      TextCellValue('Student Name'),
      TextCellValue('Theory Mark'),
    ]);
    book[sheet1].appendRow([
      TextCellValue('24AI007'),
      TextCellValue('Meenakshi S'),
      TextCellValue(''),
    ]);
    book['Lab'].appendRow([
      TextCellValue('Register No'),
      TextCellValue('Student Name'),
      TextCellValue('Lab Mark'),
    ]);
    book['Lab'].appendRow([
      TextCellValue('24AI008'),
      TextCellValue('Surya P'),
      TextCellValue(''),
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
      originalFileName: 'AI_Marks.xlsx',
      activateOnCurrentSession: true,
    );
    expect(preview.activeSheet, 'Theory');
    expect(preview.registerToRowIndex.containsKey('24AI007'), isTrue);

    // Calling loadAll() must keep the uploaded workbook active (not revert to Sample_Mark_Sheet.xlsx)
    await notifier.loadAll();
    final stateAfterReload = container.read(workspaceProvider);
    expect(stateAfterReload.excelPreview?.filePath, preview.filePath);
    expect(stateAfterReload.activeSession?.excelFilePath, preview.filePath);

    // Switching tab must inspect the chosen worksheet tab
    final labPreview = await notifier.loadWorkbookFromPath(
      preview.filePath,
      preferredSheet: 'Lab',
    );
    expect(labPreview.activeSheet, 'Lab');
    expect(labPreview.registerToRowIndex.containsKey('24AI008'), isTrue);

    // Saving a scanned mark writes directly to the uploaded workbook row & column
    final saved = await notifier.confirmAndSaveScanResult(
      registerNumber: '24AI007',
      rawOcrText: '93',
      confirmedValue: '93',
      specialStatus: MarkSpecialStatus.normal,
      digitConfidences: const [
        DigitConfidence(character: '9', confidence: 0.94),
        DigitConfidence(character: '3', confidence: 0.94),
      ],
      overallConfidence: 0.94,
      croppedProofBytes: null,
    );
    expect(saved.excelRowIndex, 1);

    final afterWrite = await excelSvc.inspectWorkbook(preview.filePath, preferredSheet: 'Theory');
    expect(afterWrite.sampleRows.first[2], '93');
  });

  test('OcrService ignores non-numeric English words and parses university register numbers & totals', () {
    final ocr = OcrService(ValidationEngine());

    // Must NOT turn "PASS" -> "55" or "BOOKLET" -> "8001" or "NO" -> "0"
    final wordsOnly = ocr.interpretRecognizedText(
      rawText: 'ANSWER BOOKLET PASS SUB NO',
      valueType: ColumnValueType.number,
    );
    expect(wordsOnly.filteredValue, isEmpty);
    expect(wordsOnly.detectedRegisterNumber, isNull);

    // 12-digit university register number + "GRAND TOTAL: 88 / 100"
    final univResult = ocr.interpretRecognizedText(
      rawText: 'REGISTER NO: 714024104001\nSUB: CS301 PASS\nGRAND TOTAL: 88 / 100',
      valueType: ColumnValueType.number,
    );
    expect(univResult.detectedRegisterNumber, '714024104001');
    expect(univResult.filteredValue, '88');

    // Space-separated known register number from Excel roster
    final spacedKnown = ocr.interpretRecognizedText(
      rawText: 'REG: 24 IT 105\nMARKS OBTAINED: 74',
      valueType: ColumnValueType.number,
      knownRegisterNumbers: const ['24IT105'],
    );
    expect(spacedKnown.detectedRegisterNumber, '24IT105');
    expect(spacedKnown.filteredValue, '74');
  });
}
