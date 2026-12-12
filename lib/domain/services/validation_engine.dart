import '../entities/academic.dart';
import '../entities/governance.dart';
import '../entities/scanning.dart';

class ValidationIssue {
  final String code;
  final String message;
  final bool isBlocking;

  const ValidationIssue({
    required this.code,
    required this.message,
    this.isBlocking = true,
  });
}

class ValidationOutcome {
  final bool isValid;
  final String normalizedValue;
  final List<ValidationIssue> issues;

  const ValidationOutcome({
    required this.isValid,
    required this.normalizedValue,
    this.issues = const [],
  });

  bool get hasWarnings => issues.any((i) => !i.isBlocking);
  bool get hasErrors => issues.any((i) => i.isBlocking);
}

/// Validates OCR / manual values according to column rules, booklet totals,
/// student register lists, duplicate scans, and dual-entry verification.
class ValidationEngine {
  static const List<String> validGrades = ['O', 'A+', 'A', 'B', 'C', 'RA'];
  static const List<String> validAttendance = ['P', 'AB'];

  /// Strips non-numeric characters for mark fields while preserving decimals.
  String extractNumbersOnly(String raw) {
    final cleaned = raw
        .replaceAll('O', '0')
        .replaceAll('o', '0')
        .replaceAll('l', '1')
        .replaceAll('I', '1')
        .replaceAll('S', '5')
        .replaceAll('B', '8')
        .replaceAll(RegExp(r'[^0-9.]'), '');
    final firstDot = cleaned.indexOf('.');
    if (firstDot == -1) return cleaned;
    final before = cleaned.substring(0, firstDot + 1);
    final after = cleaned.substring(firstDot + 1).replaceAll('.', '');
    return '$before$after';
  }

  /// Validates and normalizes a cell value against [ColumnValueType].
  ValidationOutcome validateValue({
    required String rawValue,
    required ColumnValueType valueType,
    double maxMarks = 100,
    double minMarks = 0,
    bool uppercaseText = true,
    Set<String>? validRegisterNumbers,
    Set<String>? alreadyScannedRegisters,
    MarkSpecialStatus specialStatus = MarkSpecialStatus.normal,
  }) {
    final issues = <ValidationIssue>[];
    final trimmed = rawValue.trim();

    // Special statuses bypass numeric mark range checks
    if (specialStatus != MarkSpecialStatus.normal) {
      return ValidationOutcome(
        isValid: true,
        normalizedValue: specialStatus.code,
        issues: const [],
      );
    }

    if (trimmed.isEmpty) {
      issues.add(
        const ValidationIssue(
          code: 'BLANK_ENTRY',
          message: 'Entry is blank. Confirm value or mark Absent (AB).',
        ),
      );
      return ValidationOutcome(
        isValid: false,
        normalizedValue: '',
        issues: issues,
      );
    }

    switch (valueType) {
      case ColumnValueType.number:
        final upper = trimmed.toUpperCase();
        if (upper == 'AB' || upper == 'MP' || upper == 'WH') {
          return ValidationOutcome(
            isValid: true,
            normalizedValue: upper,
          );
        }
        final numericStr = extractNumbersOnly(trimmed);
        final parsed = double.tryParse(numericStr);
        if (parsed == null) {
          issues.add(
            const ValidationIssue(
              code: 'INVALID_NUMBER',
              message: 'Value must be a valid number.',
            ),
          );
          return ValidationOutcome(
            isValid: false,
            normalizedValue: trimmed,
            issues: issues,
          );
        }
        if (parsed < minMarks || parsed > maxMarks) {
          issues.add(
            ValidationIssue(
              code: 'OUT_OF_RANGE',
              message:
                  'Mark $parsed is outside allowed range ($minMarks to $maxMarks).',
            ),
          );
        }
        final formatted = parsed == parsed.roundToDouble()
            ? parsed.toInt().toString()
            : parsed.toStringAsFixed(1);
        return ValidationOutcome(
          isValid: issues.where((i) => i.isBlocking).isEmpty,
          normalizedValue: formatted,
          issues: issues,
        );

      case ColumnValueType.text:
        final collapsed = trimmed.replaceAll(RegExp(r'\s+'), ' ');
        final normalized =
            uppercaseText ? collapsed.toUpperCase() : collapsed;
        return ValidationOutcome(
          isValid: true,
          normalizedValue: normalized,
        );

      case ColumnValueType.registerNo:
        final normalizedReg =
            trimmed.replaceAll(RegExp(r'\s+'), '').toUpperCase();
        if (validRegisterNumbers != null &&
            validRegisterNumbers.isNotEmpty &&
            !validRegisterNumbers.contains(normalizedReg)) {
          issues.add(
            ValidationIssue(
              code: 'UNKNOWN_REGISTER_NO',
              message:
                  'Register number $normalizedReg was not found in the student list.',
            ),
          );
        }
        if (alreadyScannedRegisters != null &&
            alreadyScannedRegisters.contains(normalizedReg)) {
          issues.add(
            ValidationIssue(
              code: 'DUPLICATE_REGISTER_NO',
              message:
                  'Duplicate entry: $normalizedReg has already been scanned.',
            ),
          );
        }
        return ValidationOutcome(
          isValid: issues.where((i) => i.isBlocking).isEmpty,
          normalizedValue: normalizedReg,
          issues: issues,
        );

      case ColumnValueType.date:
        final normalizedDate = tryFormatDate(trimmed);
        if (normalizedDate == null) {
          issues.add(
            const ValidationIssue(
              code: 'INVALID_DATE',
              message: 'Date must match DD-MM-YYYY (e.g. 12-12-2026).',
            ),
          );
          return ValidationOutcome(
            isValid: false,
            normalizedValue: trimmed,
            issues: issues,
          );
        }
        return ValidationOutcome(
          isValid: true,
          normalizedValue: normalizedDate,
        );

      case ColumnValueType.attendance:
        final normalizedAtt = trimmed.toUpperCase();
        if (!validAttendance.contains(normalizedAtt)) {
          issues.add(
            const ValidationIssue(
              code: 'INVALID_ATTENDANCE',
              message: 'Attendance must be P (Present) or AB (Absent).',
            ),
          );
        }
        return ValidationOutcome(
          isValid: issues.isEmpty,
          normalizedValue: normalizedAtt,
          issues: issues,
        );

      case ColumnValueType.grade:
        final normalizedGrade = trimmed.toUpperCase().replaceAll(' ', '');
        if (!validGrades.contains(normalizedGrade)) {
          issues.add(
            ValidationIssue(
              code: 'INVALID_GRADE',
              message: 'Grade must be one of: ${validGrades.join(', ')}.',
            ),
          );
        }
        return ValidationOutcome(
          isValid: issues.isEmpty,
          normalizedValue: normalizedGrade,
          issues: issues,
        );
    }
  }

  /// Auto-formats common date strings (DD/MM/YYYY, DD.MM.YYYY, YYYY-MM-DD)
  /// to DD-MM-YYYY and validates calendar bounds.
  String? tryFormatDate(String input) {
    final clean = input.trim().replaceAll('/', '-').replaceAll('.', '-');
    final dmy = RegExp(r'^(\d{1,2})-(\d{1,2})-(\d{4})$').firstMatch(clean);
    int? day, month, year;
    if (dmy != null) {
      day = int.parse(dmy.group(1)!);
      month = int.parse(dmy.group(2)!);
      year = int.parse(dmy.group(3)!);
    } else {
      final ymd = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$').firstMatch(clean);
      if (ymd != null) {
        year = int.parse(ymd.group(1)!);
        month = int.parse(ymd.group(2)!);
        day = int.parse(ymd.group(3)!);
      }
    }
    if (day == null || month == null || year == null) return null;
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    final parsed = DateTime(year, month, day);
    if (parsed.year != year || parsed.month != month || parsed.day != day) {
      return null;
    }
    final dd = day.toString().padLeft(2, '0');
    final mm = month.toString().padLeft(2, '0');
    return '$dd-$mm-$year';
  }

  /// Compares sum of question-wise marks against the written booklet total.
  bool hasAutoTotalMismatch({
    required List<double> questionWiseMarks,
    required double? writtenTotal,
    double tolerance = 0.01,
  }) {
    if (questionWiseMarks.isEmpty || writtenTotal == null) return false;
    final sum = questionWiseMarks.fold(0.0, (a, b) => a + b);
    return (sum - writtenTotal).abs() > tolerance;
  }

  /// Checks if a booklet barcode or register number was already scanned in this session.
  bool isDuplicateBooklet({
    required String registerNumber,
    String? bookletBarcode,
    required List<ScanResult> existingResults,
  }) {
    final normalizedReg = registerNumber.trim().toUpperCase();
    return existingResults.any((r) {
      final sameReg = r.registerNumber.trim().toUpperCase() == normalizedReg;
      final sameBarcode = bookletBarcode != null &&
          bookletBarcode.isNotEmpty &&
          r.bookletBarcode == bookletBarcode;
      return sameReg || sameBarcode;
    });
  }

  /// Compares first-pass and second-pass scan results by two staff members
  /// and returns every mismatched register number.
  List<DualEntryMismatch> detectDualEntryMismatches({
    required List<ScanResult> firstPass,
    required List<ScanResult> secondPass,
    required String firstStaffName,
    required String secondStaffName,
  }) {
    final secondByReg = <String, ScanResult>{
      for (final r in secondPass) r.registerNumber.toUpperCase(): r,
    };
    final mismatches = <DualEntryMismatch>[];
    for (final first in firstPass) {
      final key = first.registerNumber.toUpperCase();
      final second = secondByReg[key];
      if (second == null) continue;
      if (first.confirmedValue.trim().toUpperCase() !=
          second.confirmedValue.trim().toUpperCase()) {
        mismatches.add(
          DualEntryMismatch(
            registerNumber: first.registerNumber,
            studentName: first.studentName,
            firstStaffName: firstStaffName,
            firstValue: first.confirmedValue,
            secondStaffName: secondStaffName,
            secondValue: second.confirmedValue,
          ),
        );
      }
    }
    return mismatches;
  }
}
