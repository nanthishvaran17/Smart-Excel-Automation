import 'package:flutter_test/flutter_test.dart';
import 'package:smart_mark_scan/domain/entities/scanning.dart';
import 'package:smart_mark_scan/domain/services/validation_engine.dart';

void main() {
  late ValidationEngine engine;

  setUp(() {
    engine = ValidationEngine();
  });

  group('Universal ColumnValueType validation', () {
    test('number strips noisy OCR chars and supports arbitrary amounts', () {
      final ok = engine.validateValue(
        rawValue: '125O',
        valueType: ColumnValueType.number,
      );
      expect(ok.isValid, isTrue);
      expect(ok.normalizedValue, '1250');

      final dec = engine.validateValue(
        rawValue: '245.5',
        valueType: ColumnValueType.number,
      );
      expect(dec.isValid, isTrue);
      expect(dec.normalizedValue, '245.5');

      final outOfRange = engine.validateValue(
        rawValue: '150',
        valueType: ColumnValueType.number,
        maxNumeric: 100,
      );
      expect(outOfRange.isValid, isFalse);
      expect(outOfRange.issues.first.code, 'OUT_OF_RANGE');
    });

    test('text trims repeated whitespace and supports optional uppercase', () {
      final res = engine.validateValue(
        rawValue: '  office   supplies ',
        valueType: ColumnValueType.text,
        uppercaseText: true,
      );
      expect(res.isValid, isTrue);
      expect(res.normalizedValue, 'OFFICE SUPPLIES');

      final normal = engine.validateValue(
        rawValue: '  Printer   Ink ',
        valueType: ColumnValueType.text,
      );
      expect(normal.isValid, isTrue);
      expect(normal.normalizedValue, 'Printer Ink');
    });

    test('idCode normalizes codes and warns on duplicates non-blockingly', () {
      final scanned = {'INV-101'};
      final dup = engine.validateValue(
        rawValue: 'inv-101',
        valueType: ColumnValueType.idCode,
        alreadyScannedKeys: scanned,
      );
      expect(dup.isValid, isTrue);
      expect(dup.hasWarnings, isTrue);
      expect(dup.normalizedValue, 'INV-101');
    });

    test('date auto-formats DD/MM/YYYY and YYYY-MM-DD to DD-MM-YYYY', () {
      final d1 = engine.validateValue(
        rawValue: '2026-12-13',
        valueType: ColumnValueType.date,
      );
      expect(d1.isValid, isTrue);
      expect(d1.normalizedValue, '13-12-2026');

      final bad = engine.validateValue(
        rawValue: '31-02-2026',
        valueType: ColumnValueType.date,
      );
      expect(bad.isValid, isFalse);
    });

    test('yesNo allows YES/NO/P/AB and rejects unknown tokens', () {
      expect(
        engine
            .validateValue(rawValue: 'yes', valueType: ColumnValueType.yesNo)
            .isValid,
        isTrue,
      );
      expect(
        engine
            .validateValue(rawValue: 'X', valueType: ColumnValueType.yesNo)
            .isValid,
        isFalse,
      );
    });
  });
}
