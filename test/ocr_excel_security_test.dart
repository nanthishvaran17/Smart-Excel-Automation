import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as enc;
import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_mark_scan/data/services/auth_security_service.dart';
import 'package:smart_mark_scan/data/services/excel_service.dart';
import 'package:smart_mark_scan/data/services/ocr_service.dart';
import 'package:smart_mark_scan/domain/entities/scanning.dart';
import 'package:smart_mark_scan/domain/services/validation_engine.dart';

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
}
