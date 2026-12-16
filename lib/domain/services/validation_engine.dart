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

  /// Cleans OCR digit lookalikes (e.g. `84y0251663.` -> `8490251663`,
  /// `9784!]y21` -> `978411921`, `gs244056 54` -> `9524405654`) ONLY when the
  /// token is predominantly numeric and not a structured ID like `21CS101`.
  static String cleanDigitLookalikes(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';

    // Only rejoin space-broken digit sequences when individual chunks are < 9
    // digits and combine into a standard 8..10 digit (or 0/91 prefixed) phone,
    // so an already-complete 10-digit number is never glued to stray trailing digits.
    if (trimmed.contains(' ')) {
      final parts = trimmed
          .split(RegExp(r'\s+'))
          .map((p) => p.replaceAll(RegExp(r'^[=:,;•]+|[.,;:!?]+$'), ''))
          .where((p) => p.isNotEmpty)
          .toList();
      if (parts.length >= 2 && parts.length <= 4) {
        final cleanedParts = parts.map(_cleanSingleDigitToken).toList();
        final firstHasFullPhone = cleanedParts.any(
          (p) => RegExp(r'^\+?\d{9,}$').hasMatch(p),
        );
        if (!firstHasFullPhone) {
          final noSpaceCandidate = parts.join();
          final allCleanShortInts =
              parts.every((p) => RegExp(r'^\d{1,5}$').hasMatch(p));
          if (RegExp(r'^[+\dA-Za-z()\[\]!|.,\-]{8,14}$')
              .hasMatch(noSpaceCandidate)) {
            final joinedClean = _cleanSingleDigitToken(noSpaceCandidate);
            final isValidJoinedPhone =
                RegExp(r'^(?:\+91\d{10}|0\d{10}|\+?\d{10})$')
                    .hasMatch(joinedClean) ||
                (!allCleanShortInts &&
                    RegExp(r'^\+?\d{8,10}$').hasMatch(joinedClean));
            if (isValidJoinedPhone) {
              return joinedClean;
            }
          }
        } else {
          // If an element is a full 10-digit phone and the remaining parts are
          // short stray tokens (e.g. `8344282168 59` from adjacent Tamil ink), keep the phone.
          final fullPhones = cleanedParts
              .where((p) => RegExp(r'^(?:\+91|0)?\d{10}$').hasMatch(p))
              .toList();
          final extras = cleanedParts
              .where((p) => !RegExp(r'^(?:\+91|0)?\d{10}$').hasMatch(p))
              .toList();
          if (fullPhones.length == 1 &&
              extras.isNotEmpty &&
              extras.every((e) => e.length <= 3)) {
            return fullPhones.first;
          }
        }
      }
    }

    // Never mutate multi-word prose sentences unless token-by-token is numeric.
    if (trimmed.contains(' ') &&
        !RegExp(r'^[\d\s.\-+()/]{7,}$').hasMatch(trimmed)) {
      return trimmed
          .split(RegExp(r'\s+'))
          .map(cleanDigitLookalikes)
          .join(' ');
    }

    return _cleanSingleDigitToken(trimmed);
  }

  static String _cleanSingleDigitToken(String trimmed) {
    var candidate = trimmed
        .replaceAll(RegExp(r'^[=:,;•]+'), '')
        .replaceAll(RegExp(r'[.,;:!?]+$'), '');
    if (candidate.isEmpty) return trimmed;

    // Preserve structured uppercase ID / Reg codes (e.g., INV-101, CS301, 21CS101, TN01AB1234).
    if (RegExp(r'^[A-Z]{2,5}(?:[-_/]\d{2,10}|\d{2,5})$').hasMatch(candidate) ||
        RegExp(r'^\d{2,4}[A-Z]{2,5}\d{2,6}$').hasMatch(candidate) ||
        RegExp(r'^[A-Z]{2}\d{2}[A-Z]{1,2}\d{4}$').hasMatch(candidate)) {
      return trimmed;
    }

    // Preserve common measurements, quantities, timestamps, and ordinals (e.g., 500g, 2L, 1st, 24hrs).
    if (RegExp(
          r'^\d+(?:\.\d+)?(?:st|nd|rd|th|kg|gm|mg|ml|km|cm|mm|hr|hrs|min|sec|pcs|px|mb|gb|tb|kb|rs|am|pm|[gGmMkK])$',
          caseSensitive: false,
        ).hasMatch(candidate) ||
        RegExp(r'^\d+(?:\.\d+)?L$').hasMatch(candidate)) {
      return trimmed;
    }

    final digitCount = RegExp(r'\d').allMatches(candidate).length;
    final alphaNumCount = RegExp(r'[A-Za-z0-9]').allMatches(candidate).length;
    if (digitCount == 0 || alphaNumCount == 0) return trimmed;

    // Require >= 65% digits (or 5+ digits with <= 4 lookalike chars).
    final nonDigitCount = candidate.length - digitCount;
    if (digitCount / alphaNumCount < 0.65 &&
        !(digitCount >= 5 && nonDigitCount <= 4)) {
      return trimmed;
    }

    // Handwritten `1` inside digit sequences is often misread as `)` `(` `]` `[` `!` `|`.
    var normalized = candidate.replaceAllMapped(
      RegExp(r'(?<=[0-9A-Za-z()\[\]!|])[()\[\]!|](?=[0-9A-Za-z()\[\]!|])'),
      (_) => '1',
    );
    normalized = normalized.replaceAll(RegExp(r'[.)!\]}]+$'), '');

    final mapped = normalized
        .replaceAll('O', '0')
        .replaceAll('o', '0')
        .replaceAll('D', '0')
        .replaceAll('Q', '0')
        .replaceAll('l', '1')
        .replaceAll('i', '1')
        .replaceAll('I', '1')
        .replaceAll('|', '1')
        .replaceAll('!', '1')
        .replaceAll('Z', '2')
        .replaceAll('z', '2')
        .replaceAll('E', '3')
        .replaceAll('S', '5')
        .replaceAll('s', '5')
        .replaceAll('b', '6')
        .replaceAll('G', '6')
        .replaceAll('T', '7')
        .replaceAll('t', '7')
        .replaceAll('B', '8')
        .replaceAll('y', '9')
        .replaceAll('g', '9')
        .replaceAll('q', '9');

    // Only accept conversion if the result is actually a clean number/phone token.
    if (RegExp(r'^[+\-]?\d[\d\-/]*\d$|^\d+$').hasMatch(mapped)) {
      return mapped;
    }
    return trimmed;
  }

  /// Strips non-numeric characters for numeric fields while repairing lookalikes,
  /// removing spaces inside broken digits, and preserving sign & decimal point.
  String extractNumbersOnly(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final isNegative = trimmed.startsWith('-');

    // Clean numeric lookalikes per token before extracting digits so prefixes like `Rs.` stay harmless.
    final preCleaned = cleanDigitLookalikes(trimmed);
    final tokens = preCleaned
        .split(RegExp(r'\s+'))
        .map((t) => t.replaceAll(RegExp(r'[^0-9.]'), ''))
        .where((t) => t.isNotEmpty)
        .toList();
    if (tokens.isEmpty) return '';

    final bestToken = tokens.lastWhere(
      (t) => RegExp(r'\d').hasMatch(t),
      orElse: () => '',
    );
    if (bestToken.isEmpty) return '';

    final firstDot = bestToken.indexOf('.');
    String normalized;
    if (firstDot == -1) {
      normalized = bestToken;
    } else {
      final before = bestToken.substring(0, firstDot + 1);
      final after = bestToken.substring(firstDot + 1).replaceAll('.', '');
      normalized = '$before$after';
    }
    if (normalized.isEmpty || normalized == '.') return '';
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

  /// #7 Smart Auto-Clean & Standardization: cleans dates, phones, Title-Case names,
  /// IDs/Reg Nos, and currency/fraction marks before writing into Excel.
  static String autoStandardizeFieldValue({
    required String header,
    required String rawValue,
  }) {
    final trimmed = rawValue.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (trimmed.isEmpty) return '';
    final h = header.toLowerCase().trim();

    if (h.contains('date') || h.contains('dob')) {
      final clean = trimmed.replaceAll('/', '-').replaceAll('.', '-');
      final shortYear = RegExp(r'^(\d{1,2})-(\d{1,2})-(\d{2})$').firstMatch(clean);
      if (shortYear != null) {
        final dd = shortYear.group(1)!.padLeft(2, '0');
        final mm = shortYear.group(2)!.padLeft(2, '0');
        final yy = int.parse(shortYear.group(3)!);
        final yyyy = yy >= 70 ? '19$yy' : '20${yy.toString().padLeft(2, '0')}';
        return '$dd-$mm-$yyyy';
      }
      final formatted = ValidationEngine().tryFormatDate(trimmed);
      if (formatted != null) return formatted;
      return trimmed;
    }

    if (h.contains('phone') || h.contains('mobile') || h.contains('tel')) {
      var digits = trimmed.replaceAll(RegExp(r'[^0-9+]'), '');
      if (digits.startsWith('+91') && digits.length == 13) {
        digits = digits.substring(3);
      } else if (digits.startsWith('91') && digits.length == 12) {
        digits = digits.substring(2);
      } else if (digits.startsWith('0') && digits.length == 11) {
        digits = digits.substring(1);
      }
      return digits.isNotEmpty ? digits : trimmed;
    }

    if (h == 'id' ||
        h.contains('reg') ||
        h.contains('roll') ||
        h.contains('usn') ||
        h.contains('code') ||
        h.contains('sku')) {
      return trimmed.replaceAll(' ', '').toUpperCase();
    }

    if (h.contains('name') ||
        h.contains('student') ||
        h.contains('patient') ||
        h.contains('customer') ||
        h.contains('city')) {
      final words = trimmed.split(' ').where((w) => w.isNotEmpty).toList();
      return words
          .map(
            (w) => w.length == 1
                ? w.toUpperCase()
                : '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}',
          )
          .join(' ');
    }

    if (h.contains('mark') ||
        h.contains('score') ||
        h.contains('total') ||
        h.contains('amount') ||
        h.contains('price') ||
        h.contains('qty')) {
      final frac = RegExp(
        r'^\s*(\d+(?:\.\d+)?)\s*/\s*\d+(?:\.\d+)?\b',
      ).firstMatch(trimmed);
      if (frac != null) return frac.group(1)!;
      final noCurr = trimmed.replaceAll(RegExp(r'[₹$€£,\s]'), '');
      final cleaned = cleanDigitLookalikes(noCurr);
      if (double.tryParse(cleaned) != null) return cleaned;
    }

    return trimmed;
  }
}
