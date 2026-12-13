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

/// Validates and normalizes scanned OCR / manual values for any general sheet
/// column type (text, numbers/amounts, dates, ID codes, yes/no checks).
class ValidationEngine {
  static const List<String> validYesNo = ['YES', 'NO', 'Y', 'N', 'P', 'AB'];

  /// Strips non-numeric characters for numeric fields while preserving sign & decimals.
  String extractNumbersOnly(String raw) {
    final trimmed = raw.trim();
    final isNegative = trimmed.startsWith('-');
    final cleaned = trimmed
        .replaceAll('O', '0')
        .replaceAll('o', '0')
        .replaceAll('l', '1')
        .replaceAll('I', '1')
        .replaceAll('S', '5')
        .replaceAll('B', '8')
        .replaceAll(RegExp(r'[^0-9.]'), '');
    final firstDot = cleaned.indexOf('.');
    String normalized;
    if (firstDot == -1) {
      normalized = cleaned;
    } else {
      final before = cleaned.substring(0, firstDot + 1);
      final after = cleaned.substring(firstDot + 1).replaceAll('.', '');
      normalized = '$before$after';
    }
    if (normalized.isEmpty) return '';
    return isNegative ? '-$normalized' : normalized;
  }

  /// Validates and normalizes a cell value against [ColumnValueType].
  ValidationOutcome validateValue({
    required String rawValue,
    required ColumnValueType valueType,
    double? minNumeric,
    double? maxNumeric,
    bool uppercaseText = false,
    Set<String>? alreadyScannedKeys,
  }) {
    final issues = <ValidationIssue>[];
    final trimmed = rawValue.trim();

    if (trimmed.isEmpty) {
      issues.add(
        const ValidationIssue(
          code: 'BLANK_ENTRY',
          message: 'Entry is blank. Enter a value before saving.',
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
        if (minNumeric != null && parsed < minNumeric) {
          issues.add(
            ValidationIssue(
              code: 'OUT_OF_RANGE',
              message: 'Value $parsed is below minimum ($minNumeric).',
            ),
          );
        }
        if (maxNumeric != null && parsed > maxNumeric) {
          issues.add(
            ValidationIssue(
              code: 'OUT_OF_RANGE',
              message: 'Value $parsed exceeds maximum ($maxNumeric).',
            ),
          );
        }
        final formatted = parsed == parsed.roundToDouble()
            ? parsed.toInt().toString()
            : parsed.toString();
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

      case ColumnValueType.idCode:
        final normalizedKey =
            trimmed.replaceAll(RegExp(r'\s+'), '').toUpperCase();
        if (alreadyScannedKeys != null &&
            alreadyScannedKeys.contains(normalizedKey)) {
          issues.add(
            ValidationIssue(
              code: 'DUPLICATE_KEY',
              message: '$normalizedKey has already been scanned in this sheet.',
              isBlocking: false,
            ),
          );
        }
        return ValidationOutcome(
          isValid: issues.where((i) => i.isBlocking).isEmpty,
          normalizedValue: normalizedKey,
          issues: issues,
        );

      case ColumnValueType.date:
        final normalizedDate = tryFormatDate(trimmed);
        if (normalizedDate == null) {
          issues.add(
            const ValidationIssue(
              code: 'INVALID_DATE',
              message: 'Date must match DD-MM-YYYY (e.g. 13-12-2026).',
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

      case ColumnValueType.yesNo:
        final normalized = trimmed.toUpperCase();
        if (!validYesNo.contains(normalized)) {
          issues.add(
            const ValidationIssue(
              code: 'INVALID_YES_NO',
              message: 'Enter YES / NO (or P / AB).',
            ),
          );
        }
        return ValidationOutcome(
          isValid: issues.isEmpty,
          normalizedValue: normalized,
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
}
