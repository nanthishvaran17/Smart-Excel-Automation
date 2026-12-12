import 'package:flutter_test/flutter_test.dart';
import 'package:smart_mark_scan/domain/entities/scanning.dart';
import 'package:smart_mark_scan/domain/services/validation_engine.dart';

void main() {
  late ValidationEngine engine;

  setUp(() {
    engine = ValidationEngine();
  });

  group('ColumnValueType validation', () {
    test('number strips noisy OCR chars and enforces range 0..max', () {
      final ok = engine.validateValue(
        rawValue: '8O',
        valueType: ColumnValueType.number,
        maxMarks: 100,
      );
      expect(ok.isValid, isTrue);
      expect(ok.normalizedValue, '80');

      final outOfRange = engine.validateValue(
        rawValue: '108',
        valueType: ColumnValueType.number,
        maxMarks: 100,
      );
      expect(outOfRange.isValid, isFalse);
      expect(outOfRange.issues.first.code, 'OUT_OF_RANGE');
    });

    test('text trims whitespace and applies uppercase rule', () {
      final res = engine.validateValue(
        rawValue: '  aarav   krishnan ',
        valueType: ColumnValueType.text,
        uppercaseText: true,
      );
      expect(res.isValid, isTrue);
      expect(res.normalizedValue, 'AARAV KRISHNAN');
    });

    test('registerNo checks student list and duplicate set', () {
      final validSet = {'24CS001', '24CS002'};
      final scanned = {'24CS001'};

      final unknown = engine.validateValue(
        rawValue: '24CS999',
        valueType: ColumnValueType.registerNo,
        validRegisterNumbers: validSet,
      );
      expect(unknown.isValid, isFalse);
      expect(unknown.issues.first.code, 'UNKNOWN_REGISTER_NO');

      final dup = engine.validateValue(
        rawValue: '24cs001',
        valueType: ColumnValueType.registerNo,
        validRegisterNumbers: validSet,
        alreadyScannedRegisters: scanned,
      );
      expect(dup.isValid, isFalse);
      expect(dup.issues.first.code, 'DUPLICATE_REGISTER_NO');
    });

    test('date auto-formats DD/MM/YYYY and YYYY-MM-DD to DD-MM-YYYY', () {
      final d1 = engine.validateValue(
        rawValue: '2026-12-12',
        valueType: ColumnValueType.date,
      );
      expect(d1.isValid, isTrue);
      expect(d1.normalizedValue, '12-12-2026');

      final bad = engine.validateValue(
        rawValue: '31-02-2026',
        valueType: ColumnValueType.date,
      );
      expect(bad.isValid, isFalse);
    });

    test('attendance allows only P or AB and grade allows O..RA', () {
      expect(
        engine
            .validateValue(rawValue: 'ab', valueType: ColumnValueType.attendance)
            .isValid,
        isTrue,
      );
      expect(
        engine
            .validateValue(rawValue: 'X', valueType: ColumnValueType.attendance)
            .isValid,
        isFalse,
      );
      expect(
        engine
            .validateValue(rawValue: 'A+', valueType: ColumnValueType.grade)
            .isValid,
        isTrue,
      );
      expect(
        engine
            .validateValue(rawValue: 'Z', valueType: ColumnValueType.grade)
            .isValid,
        isFalse,
      );
    });
  });

  group('Booklet checks', () {
    test('hasAutoTotalMismatch flags mismatched question sum', () {
      expect(
        engine.hasAutoTotalMismatch(
          questionWiseMarks: [20, 20, 20, 15],
          writtenTotal: 75,
        ),
        isFalse,
      );
      expect(
        engine.hasAutoTotalMismatch(
          questionWiseMarks: [20, 20, 20, 15],
          writtenTotal: 78,
        ),
        isTrue,
      );
    });

    test('detectDualEntryMismatches flags differing marks between two staff', () {
      final now = DateTime.now();
      ScanResult makeRes(String reg, String val) => ScanResult(
            id: reg,
            sessionId: 'S1',
            registerNumber: reg,
            studentName: 'Student $reg',
            rawOcrText: val,
            confirmedValue: val,
            valueType: ColumnValueType.number,
            digitConfidences: const [],
            overallConfidence: 0.95,
            croppedImagePath: '',
            targetColumn: 'C',
            scannedAt: now,
          );

      final mismatches = engine.detectDualEntryMismatches(
        firstPass: [makeRes('24CS001', '82'), makeRes('24CS002', '64')],
        secondPass: [makeRes('24CS001', '82'), makeRes('24CS002', '69')],
        firstStaffName: 'Staff A',
        secondStaffName: 'Staff B',
      );
      expect(mismatches.length, 1);
      expect(mismatches.first.registerNumber, '24CS002');
      expect(mismatches.first.firstValue, '64');
      expect(mismatches.first.secondValue, '69');
    });
  });
}
