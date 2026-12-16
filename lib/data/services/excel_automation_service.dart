import 'dart:io';

import 'package:excel/excel.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../domain/entities/scanning.dart';
import 'excel_service.dart';

/// #5 Ready-made real-life Excel templates for everyday personal & business work.
class ExcelTemplatePreset {
  final String id;
  final String label;
  final String subtitle;
  final String defaultFileName;
  final String defaultTabName;
  final List<String> headers;
  final List<String> sampleRow;

  const ExcelTemplatePreset({
    required this.id,
    required this.label,
    required this.subtitle,
    required this.defaultFileName,
    required this.defaultTabName,
    required this.headers,
    this.sampleRow = const [],
  });

  static const List<ExcelTemplatePreset> presets = [
    ExcelTemplatePreset(
      id: 'expense',
      label: 'Expense & Cashbook',
      subtitle: 'Daily income, spending & balance',
      defaultFileName: 'Expense_Cashbook',
      defaultTabName: 'Expenses',
      headers: ['Date', 'Category', 'Description', 'Mode', 'Amount', 'Status'],
    ),
    ExcelTemplatePreset(
      id: 'gst_sales',
      label: 'Sales & GST Ledger',
      subtitle: 'Bill no, customer, qty, rate, tax & total',
      defaultFileName: 'Sales_GST_Register',
      defaultTabName: 'Sales',
      headers: [
        'Invoice No',
        'Date',
        'Customer',
        'Subtotal',
        'GST %',
        'Total',
        'Status',
      ],
    ),
    ExcelTemplatePreset(
      id: 'inventory',
      label: 'Inventory & Stock',
      subtitle: 'Barcode/SKU, item, qty, unit price & value',
      defaultFileName: 'Stock_Inventory',
      defaultTabName: 'Stock',
      headers: ['SKU / Barcode', 'Item Name', 'Category', 'Qty', 'Unit Price', 'Total Value'],
    ),
    ExcelTemplatePreset(
      id: 'attendance',
      label: 'Attendance / Roster',
      subtitle: 'ID, name, department, date & status',
      defaultFileName: 'Attendance_Roster',
      defaultTabName: 'Attendance',
      headers: ['ID', 'Name', 'Department', 'Date', 'Status', 'Remarks'],
    ),
    ExcelTemplatePreset(
      id: 'crm',
      label: 'Contacts & Leads CRM',
      subtitle: 'Name, phone, email, company & follow-up',
      defaultFileName: 'Leads_Contacts',
      defaultTabName: 'Contacts',
      headers: ['Name', 'Phone', 'Email', 'Company', 'Follow-up Date', 'Status'],
    ),
    ExcelTemplatePreset(
      id: 'collection',
      label: 'Fee / EMI Collection',
      subtitle: 'ID, name, due date, due, paid & pending',
      defaultFileName: 'Collection_Tracker',
      defaultTabName: 'Collections',
      headers: ['ID', 'Name', 'Due Date', 'Total Due', 'Paid', 'Pending', 'Status'],
    ),
    ExcelTemplatePreset(
      id: 'booklet_marks',
      label: 'Booklet Marks (Q1–Q5)',
      subtitle: 'Reg No, Student Name, Q1..Q5 & Total',
      defaultFileName: 'Booklet_Marks',
      defaultTabName: 'Marks',
      headers: ['Reg No', 'Student Name', 'Q1', 'Q2', 'Q3', 'Total'],
    ),
    ExcelTemplatePreset(
      id: 'delivery_pod',
      label: 'Delivery POD & Dispatch',
      subtitle: 'Order ID, receiver, phone, packages & status',
      defaultFileName: 'Delivery_Dispatch',
      defaultTabName: 'Deliveries',
      headers: ['Order ID', 'Receiver Name', 'Phone', 'Packages', 'Status', 'Date'],
    ),
    ExcelTemplatePreset(
      id: 'clinic_intake',
      label: 'Clinic Patient Intake',
      subtitle: 'Patient ID, name, age, phone, fee & visit date',
      defaultFileName: 'Clinic_Patients',
      defaultTabName: 'Patients',
      headers: ['Patient ID', 'Patient Name', 'Age', 'Phone', 'Fee', 'Date'],
    ),
  ];
}

/// #1 Summary statistics computed dynamically for a column in a sheet.
class ColumnSummaryStats {
  final int colIndex;
  final String columnLetter;
  final String header;
  final int totalRows;
  final int nonEmptyCount;
  final int numericCount;
  final int emptyCount;
  final int duplicateCount;
  final double sum;
  final double average;
  final double min;
  final double max;

  const ColumnSummaryStats({
    required this.colIndex,
    required this.columnLetter,
    required this.header,
    required this.totalRows,
    required this.nonEmptyCount,
    required this.numericCount,
    required this.emptyCount,
    required this.duplicateCount,
    required this.sum,
    required this.average,
    required this.min,
    required this.max,
  });

  bool get hasNumericData => numericCount > 0;
}

/// #1 Types of 1-tap Excel formula summary rows.
enum FormulaSummaryKind {
  sum('SUM'),
  average('AVERAGE'),
  count('COUNT'),
  min('MIN'),
  max('MAX');

  final String excelFunction;
  const FormulaSummaryKind(this.excelFunction);
}

/// #1 Types of calculated formula columns generated across all data rows.
enum CalculatedColumnFormula {
  multiply('Multiply (A × B)'),
  add('Add (A + B)'),
  subtract('Subtract / Balance (A − B)'),
  gstPercent('Tax / GST % (A × rate%)');

  final String label;
  const CalculatedColumnFormula(this.label);
}

/// #2 Case standardization modes during Magic Clean.
enum CleanTextCase {
  none('Keep As-Is'),
  titleCase('Title Case'),
  upper('UPPERCASE');

  final String label;
  const CleanTextCase(this.label);
}

/// #2 Summary of changes made by Magic Clean.
class MagicCleanResult {
  final int duplicatesRemoved;
  final int cellsTrimmed;
  final int datesNormalized;
  final int numbersCleaned;
  final int caseUpdated;
  final bool splitApplied;
  final ExcelWorkbookPreview preview;

  const MagicCleanResult({
    required this.duplicatesRemoved,
    required this.cellsTrimmed,
    required this.datesNormalized,
    required this.numbersCleaned,
    required this.caseUpdated,
    required this.splitApplied,
    required this.preview,
  });

  int get totalChanges =>
      duplicatesRemoved +
      cellsTrimmed +
      datesNormalized +
      numbersCleaned +
      caseUpdated +
      (splitApplied ? 1 : 0);
}

/// #4 Result of comparing two workbooks by a common key column.
class SheetComparisonResult {
  final String primaryFileName;
  final String secondaryFileName;
  final String primaryKeyHeader;
  final String secondaryKeyHeader;
  final int matchedCount;
  final List<List<String>> matchedPairs;
  final List<List<String>> onlyInPrimary;
  final List<List<String>> onlyInSecondary;
  final List<({String key, String primaryVal, String secondaryVal})> valueMismatches;

  const SheetComparisonResult({
    required this.primaryFileName,
    required this.secondaryFileName,
    required this.primaryKeyHeader,
    required this.secondaryKeyHeader,
    required this.matchedCount,
    required this.matchedPairs,
    required this.onlyInPrimary,
    required this.onlyInSecondary,
    required this.valueMismatches,
  });
}

/// #6 Cell-level audit result for conditional highlights & error filtering.
enum CellIssueType { blank, duplicate, negative, thresholdViolation }

class SheetAuditReport {
  final Map<String, CellIssueType> cellIssues; // key: "$rowIdx:$colIdx"
  final Set<int> flaggedRowIndices;
  final int blankCount;
  final int duplicateCount;
  final int negativeCount;
  final int thresholdCount;

  const SheetAuditReport({
    required this.cellIssues,
    required this.flaggedRowIndices,
    required this.blankCount,
    required this.duplicateCount,
    required this.negativeCount,
    required this.thresholdCount,
  });

  int get totalIssues =>
      blankCount + duplicateCount + negativeCount + thresholdCount;
}

/// #6 Bulk quick transforms on a single column.
enum BulkColumnAction {
  fillTodayDate('Fill Today\'s Date'),
  autoNumber('Auto Number (1, 2, 3...)'),
  fillBlanks('Fill Blank Cells'),
  findAndReplace('Find & Replace in Column');

  final String label;
  const BulkColumnAction(this.label);
}

/// #9 Aggregated bucket inside an instant mobile Pivot table.
class PivotBucket {
  final String category;
  final int rowCount;
  final double sum;
  final double average;
  final double min;
  final double max;

  const PivotBucket({
    required this.category,
    required this.rowCount,
    required this.sum,
    required this.average,
    required this.min,
    required this.max,
  });
}

class PivotSummaryResult {
  final String groupHeader;
  final String valueHeader;
  final List<PivotBucket> buckets;
  final double grandTotal;
  final int totalRows;

  const PivotSummaryResult({
    required this.groupHeader,
    required this.valueHeader,
    required this.buckets,
    required this.grandTotal,
    required this.totalRows,
  });
}

/// #10 Filtered/sorted row slice that preserves the original sheet row indices
/// so tapping any cell in a filtered table still updates the exact Excel row.
class FilteredPreviewRows {
  final List<List<String>> rows;
  final List<int> sheetRowIndices;

  const FilteredPreviewRows({
    required this.rows,
    required this.sheetRowIndices,
  });
}

enum PreviewSortOrder {
  original('Default Order'),
  asc('A → Z / Low → High'),
  desc('Z → A / High → Low');

  final String label;
  const PreviewSortOrder(this.label);
}

/// Universal Excel automation tools designed to eliminate manual spreadsheet
/// cleanup, formulas, VLOOKUP matching, merging, pivoting, and reporting.
class ExcelAutomationService {
  final ExcelService _excelService;
  final Future<Directory> Function() _documentsDirectoryProvider;

  ExcelAutomationService(
    this._excelService, {
    Future<Directory> Function()? documentsDirectoryProvider,
  }) : _documentsDirectoryProvider =
            documentsDirectoryProvider ?? getApplicationDocumentsDirectory;

  // ---------------------------------------------------------------------------
  // Shared workbook open / save helper (zero duplicated file/decode logic)
  // ---------------------------------------------------------------------------

  Future<T> _mutateWorkbook<T>({
    required String filePath,
    required String sheetName,
    required T Function(Excel book, String resolvedSheet, Sheet sheet, int headerRowIdx)
        transform,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw FileSystemException('Workbook file not found', filePath);
    }
    final bytes = await file.readAsBytes();
    final workbook = Excel.decodeBytes(bytes);
    final resolvedSheet = workbook.tables.containsKey(sheetName)
        ? sheetName
        : (workbook.tables.keys.isNotEmpty ? workbook.tables.keys.first : sheetName);
    final sheet = workbook[resolvedSheet];
    final rowsAsText = _sheetToTextMatrix(sheet);
    final headerIdx =
        rowsAsText.isEmpty ? 0 : ExcelService.detectHeaderRowIndex(rowsAsText);

    final result = transform(workbook, resolvedSheet, sheet, headerIdx);

    final outBytes = _excelService.saveStyledWorkbook(
      workbook,
      targetSheetName: resolvedSheet,
      targetHeaderRowIdx: headerIdx,
    );
    if (outBytes != null) {
      await file.writeAsBytes(outBytes, flush: true);
    }
    return result;
  }

  List<List<String>> _sheetToTextMatrix(Sheet sheet) {
    return sheet.rows
        .map((r) => r.map((c) => ExcelService.cellValueToString(c?.value)).toList())
        .toList();
  }

  void _rewriteSheetRows(
    Excel workbook,
    String sheetName,
    List<List<String>> rows, {
    int headerRowIdx = 0,
  }) {
    // excel v4 ignores delete() when sheetName is the default sheet or only sheet,
    // so create a clean temporary sheet, swap names if needed, then delete the old one.
    final tmpName = '__rewrite_tmp_${sheetName.hashCode.abs()}';
    if (workbook.tables.containsKey(tmpName)) {
      workbook.delete(tmpName);
    }
    final fresh = workbook[tmpName];
    for (var r = 0; r < rows.length; r++) {
      for (var c = 0; c < rows[r].length; c++) {
        final raw = rows[r][c];
        final type = (r > headerRowIdx &&
                !raw.trim().startsWith('=') &&
                tryParseFlexibleNumber(raw) != null)
            ? ColumnValueType.number
            : ColumnValueType.text;
        fresh.updateCell(
          CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r),
          ExcelService.toTypedCellValue(raw, type),
        );
      }
    }
    final oldDropName = '__old_drop_${sheetName.hashCode.abs()}';
    if (workbook.tables.containsKey(sheetName)) {
      workbook.rename(sheetName, oldDropName);
    }
    workbook.rename(tmpName, sheetName);
    if (workbook.tables.containsKey(oldDropName)) {
      workbook.delete(oldDropName);
    }
  }

  /// Parses numbers cleanly even when formatted with currency (`₹`, `$`), commas, or `%`.
  static double? tryParseFlexibleNumber(String raw) {
    var clean = raw.trim();
    if (clean.isEmpty || clean.startsWith('=')) return null;
    clean = clean
        .replaceAll(RegExp(r'[₹$€£,\s]'), '')
        .replaceAll('%', '');
    if (clean.isEmpty) return null;
    return double.tryParse(clean);
  }

  static String formatCompactNumber(double v) {
    if (!v.isFinite) return '0';
    if ((v - v.roundToDouble()).abs() < 1e-6) {
      return v.round().toString();
    }
    return v.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
  }

  // ---------------------------------------------------------------------------
  // #1 Auto-Formula & Column Summary Engine + Mobile Formula Evaluator
  // ---------------------------------------------------------------------------

  bool _isSummaryTotalRow(List<String> row) {
    final first = row.isNotEmpty ? row.first.trim().toUpperCase() : '';
    if (first == 'SUM' ||
        first == 'AVERAGE' ||
        first == 'COUNT' ||
        first == 'MIN' ||
        first == 'MAX' ||
        first == 'GRAND TOTAL' ||
        first == 'TOTAL') {
      return row.any((c) => RegExp(r'^=\s*(SUM|AVERAGE|AVG|COUNT|MIN|MAX)\(', caseSensitive: false).hasMatch(c.trim()));
    }
    return false;
  }

  /// Evaluates any `=FORMULA` cells (`SUM`, `AVERAGE`, `COUNT`, `MIN`, `MAX`,
  /// `B2*C2`, etc.) across [preview.sampleRows] for live display & totals.
  List<List<String>> evaluateSheetValues(ExcelWorkbookPreview preview) {
    if (preview.sampleRows.isEmpty) return const [];
    final rowIdxLookup = <int, List<String>>{};
    for (var i = 0; i < preview.sampleRows.length; i++) {
      final oneBasedExcelRow = (i < preview.sampleRowSheetIndices.length
              ? preview.sampleRowSheetIndices[i]
              : (preview.headerRowIndex + 1 + i)) +
          1;
      rowIdxLookup[oneBasedExcelRow] = preview.sampleRows[i];
    }

    final cache = <String, String>{};
    String evalCell(int oneBasedRow, int colIdx, Set<String> visiting) {
      final key = '$oneBasedRow:$colIdx';
      if (cache.containsKey(key)) return cache[key]!;
      final row = rowIdxLookup[oneBasedRow];
      if (row == null || colIdx < 0 || colIdx >= row.length) return '';
      final raw = row[colIdx].trim();
      if (!raw.startsWith('=') || raw.length <= 1) {
        cache[key] = raw;
        return raw;
      }
      if (!visiting.add(key)) return raw;
      try {
        final evaluated = _evaluateFormulaExpr(
          raw.substring(1).trim(),
          rowIdxLookup: rowIdxLookup,
          evalCell: evalCell,
          visiting: visiting,
        );
        cache[key] = evaluated ?? raw;
        return cache[key]!;
      } finally {
        visiting.remove(key);
      }
    }

    return List<List<String>>.generate(preview.sampleRows.length, (r) {
      final excelOneBased = (r < preview.sampleRowSheetIndices.length
              ? preview.sampleRowSheetIndices[r]
              : (preview.headerRowIndex + 1 + r)) +
          1;
      final row = preview.sampleRows[r];
      return List<String>.generate(
        row.length,
        (c) => evalCell(excelOneBased, c, <String>{}),
      );
    });
  }

  String? _evaluateFormulaExpr(
    String expr, {
    required Map<int, List<String>> rowIdxLookup,
    required String Function(int oneBasedRow, int colIdx, Set<String> visiting)
        evalCell,
    required Set<String> visiting,
  }) {
    if (visiting.length > 8) return null;

    // 1. Expand range/list functions: SUM(C2:C10), SUM(B2,C2), AVERAGE(...), COUNT(...), MIN(...), MAX(...)
    final expanded = expr.replaceAllMapped(
      RegExp(
        r'\b(SUM|AVERAGE|AVG|COUNTA|COUNT|MIN|MAX)\s*\(([^()]+)\)',
        caseSensitive: false,
      ),
      (m) {
        final fn = m.group(1)!.toUpperCase();
        final argParts = m
            .group(2)!
            .split(',')
            .map((p) => p.trim())
            .where((p) => p.isNotEmpty);

        final vals = <double>[];
        var nonEmpty = 0;

        for (final part in argParts) {
          if (part.contains(':')) {
            final rangeParts = part.split(':');
            if (rangeParts.length != 2) continue;
            final start = _parseCellRef(rangeParts[0].trim());
            final end = _parseCellRef(rangeParts[1].trim());
            if (start == null || end == null) continue;

            final minR = start.row < end.row ? start.row : end.row;
            final maxR = start.row > end.row ? start.row : end.row;
            final minC = start.col < end.col ? start.col : end.col;
            final maxC = start.col > end.col ? start.col : end.col;

            for (var r = minR; r <= maxR; r++) {
              for (var c = minC; c <= maxC; c++) {
                final s = evalCell(r, c, visiting);
                if (s.trim().isNotEmpty) nonEmpty++;
                final n = tryParseFlexibleNumber(s);
                if (n != null && n.isFinite) vals.add(n);
              }
            }
          } else {
            final single = _parseCellRef(part);
            if (single != null) {
              final s = evalCell(single.row, single.col, visiting);
              if (s.trim().isNotEmpty) nonEmpty++;
              final n = tryParseFlexibleNumber(s);
              if (n != null && n.isFinite) vals.add(n);
            } else {
              final n = tryParseFlexibleNumber(part);
              if (n != null && n.isFinite) {
                nonEmpty++;
                vals.add(n);
              }
            }
          }
        }
        final out = switch (fn) {
          'SUM' => vals.fold<double>(0, (a, b) => a + b),
          'AVERAGE' || 'AVG' =>
            vals.isEmpty ? 0.0 : vals.reduce((a, b) => a + b) / vals.length,
          'COUNT' => vals.length.toDouble(),
          'COUNTA' => nonEmpty.toDouble(),
          'MIN' => vals.isEmpty ? 0.0 : vals.reduce((a, b) => a < b ? a : b),
          'MAX' => vals.isEmpty ? 0.0 : vals.reduce((a, b) => a > b ? a : b),
          _ => 0.0,
        };
        return out.toString();
      },
    );

    // 2. Replace standalone single-cell references like B2 or C14
    final withValues = expanded.replaceAllMapped(
      RegExp(r'\b([A-Za-z]{1,3})(\d{1,5})\b'),
      (m) {
        final col = ExcelService.columnLetterToIndex(m.group(1)!);
        final row = int.tryParse(m.group(2)!) ?? 0;
        final v = evalCell(row, col, visiting);
        final num = tryParseFlexibleNumber(v);
        return (num ?? 0).toString();
      },
    );

    final numResult = _evalArithmeticExpr(withValues);
    if (numResult == null || !numResult.isFinite) return null;
    return formatCompactNumber(numResult);
  }

  ({int row, int col})? _parseCellRef(String ref) {
    final m = RegExp(r'^([A-Za-z]{1,3})(\d{1,5})$').firstMatch(ref);
    if (m == null) return null;
    final col = ExcelService.columnLetterToIndex(m.group(1)!);
    final row = int.tryParse(m.group(2)!);
    if (row == null) return null;
    return (row: row, col: col);
  }

  double? _evalArithmeticExpr(String raw) {
    final tokens = <String>[];
    final s = raw.replaceAll(' ', '');
    var i = 0;
    while (i < s.length) {
      final ch = s[i];
      if ('+-*/()'.contains(ch)) {
        // Unary minus before number or '('
        if (ch == '-' &&
            (tokens.isEmpty || '+-*/('.contains(tokens.last))) {
          if (i + 1 < s.length && s[i + 1] == '(') {
            tokens.add('-1');
            tokens.add('*');
            i++;
            continue;
          }
          final start = i;
          i++;
          while (i < s.length && RegExp(r'[0-9.]').hasMatch(s[i])) {
            i++;
          }
          if (i == start + 1) return null;
          tokens.add(s.substring(start, i));
          continue;
        }
        tokens.add(ch);
        i++;
      } else if (ch == '%') {
        tokens.add('*');
        tokens.add('0.01');
        i++;
      } else if (RegExp(r'[0-9.]').hasMatch(ch)) {
        final start = i;
        while (i < s.length && RegExp(r'[0-9.]').hasMatch(s[i])) {
          i++;
        }
        tokens.add(s.substring(start, i));
      } else {
        return null;
      }
    }
    if (tokens.isEmpty) return null;

    var pos = 0;
    late final double? Function() parseExpr;

    double? parseFactor() {
      if (pos >= tokens.length) return null;
      final t = tokens[pos];
      if (t == '(') {
        pos++;
        final inner = parseExpr();
        if (pos < tokens.length && tokens[pos] == ')') pos++;
        return inner;
      }
      pos++;
      return double.tryParse(t);
    }

    double? parseTerm() {
      final first = parseFactor();
      if (first == null) return null;
      var acc = first;
      while (pos < tokens.length && (tokens[pos] == '*' || tokens[pos] == '/')) {
        final op = tokens[pos++];
        final right = parseFactor();
        if (right == null) return null;
        if (op == '*') {
          acc = acc * right;
        } else {
          acc = right == 0 ? 0 : acc / right;
        }
      }
      return acc;
    }

    parseExpr = () {
      final first = parseTerm();
      if (first == null) return null;
      var acc = first;
      while (pos < tokens.length && (tokens[pos] == '+' || tokens[pos] == '-')) {
        final op = tokens[pos++];
        final right = parseTerm();
        if (right == null) return null;
        acc = op == '+' ? acc + right : acc - right;
      }
      return acc;
    };

    final res = parseExpr();
    return pos == tokens.length ? res : null;
  }

  List<ColumnSummaryStats> computeColumnSummaries(ExcelWorkbookPreview preview) {
    final colCount = preview.headers.isNotEmpty
        ? preview.headers.length
        : (preview.sampleRows.isNotEmpty ? preview.sampleRows.first.length : 0);
    if (colCount == 0) return const [];

    final evaluatedRows = evaluateSheetValues(preview);
    final stats = <ColumnSummaryStats>[];
    for (var c = 0; c < colCount; c++) {
      var nonEmpty = 0;
      var empty = 0;
      var numCount = 0;
      var sum = 0.0;
      var minVal = double.infinity;
      var maxVal = -double.infinity;
      final seen = <String>{};
      var dupes = 0;

      for (var r = 0; r < evaluatedRows.length; r++) {
        if (_isSummaryTotalRow(preview.sampleRows[r])) continue;
        final row = evaluatedRows[r];
        final raw = c < row.length ? row[c].trim() : '';
        if (raw.isEmpty) {
          empty++;
          continue;
        }
        nonEmpty++;
        final norm = raw.toLowerCase();
        if (!seen.add(norm)) dupes++;

        final parsed = tryParseFlexibleNumber(raw);
        if (parsed != null && parsed.isFinite) {
          numCount++;
          sum += parsed;
          if (parsed < minVal) minVal = parsed;
          if (parsed > maxVal) maxVal = parsed;
        }
      }

      final h = c < preview.headers.length && preview.headers[c].trim().isNotEmpty
          ? preview.headers[c].trim()
          : 'Col ${ExcelService.indexToColumnLetter(c)}';

      stats.add(
        ColumnSummaryStats(
          colIndex: c,
          columnLetter: ExcelService.indexToColumnLetter(c),
          header: h,
          totalRows: preview.sampleRows.length,
          nonEmptyCount: nonEmpty,
          numericCount: numCount,
          emptyCount: empty,
          duplicateCount: dupes,
          sum: sum,
          average: numCount > 0 ? sum / numCount : 0,
          min: numCount > 0 ? minVal : 0,
          max: numCount > 0 ? maxVal : 0,
        ),
      );
    }
    return stats;
  }

  /// Appends a real Excel formula summary row (e.g. `=SUM(C2:C25)`) for all
  /// selected numeric columns at the bottom of the active sheet.
  Future<ExcelWorkbookPreview> addFormulaTotalRow({
    required String filePath,
    required String sheetName,
    required List<int> numericColumnIndices,
    FormulaSummaryKind kind = FormulaSummaryKind.sum,
    String? rowLabel,
  }) async {
    await _mutateWorkbook(
      filePath: filePath,
      sheetName: sheetName,
      transform: (book, resolvedSheet, sheet, headerIdx) {
        final rows = _sheetToTextMatrix(sheet);
        final hasExistingTotal =
            rows.length > headerIdx + 1 && _isSummaryTotalRow(rows.last);
        final firstDataOneBased = headerIdx + 2; // 1-based Excel row index
        final lastDataRowZeroBased =
            hasExistingTotal ? rows.length - 2 : rows.length - 1;
        if (lastDataRowZeroBased <= headerIdx) return;

        final targetRow = hasExistingTotal ? rows.length - 1 : rows.length;
        final label = rowLabel ?? kind.excelFunction;
        sheet.updateCell(
          CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: targetRow),
          TextCellValue(label),
        );

        final lastDataOneBased = lastDataRowZeroBased + 1;
        for (final colIdx in numericColumnIndices) {
          if (colIdx < 0) continue;
          final ltr = ExcelService.indexToColumnLetter(colIdx);
          final formula =
              '${kind.excelFunction}($ltr$firstDataOneBased:$ltr$lastDataOneBased)';
          sheet.updateCell(
            CellIndex.indexByColumnRow(columnIndex: colIdx, rowIndex: targetRow),
            FormulaCellValue(formula),
          );
        }
      },
    );
    return _excelService.inspectWorkbook(filePath, preferredSheet: sheetName);
  }

  /// #6 Appends Excel formula columns for `Result` (`PASS`/`FAIL`), `Grade`, and
  /// `Rank` (`=RANK(...)`), plus an optional `Class_Summary` worksheet tab.
  Future<ExcelWorkbookPreview> addMarksheetResultFormulas({
    required String filePath,
    required String sheetName,
    required int marksColIndex,
    double passMark = 35.0,
    double maxMark = 100.0,
    bool addSummaryTab = true,
  }) async {
    await _mutateWorkbook(
      filePath: filePath,
      sheetName: sheetName,
      transform: (book, resolvedSheet, sheet, headerIdx) {
        final rows = _sheetToTextMatrix(sheet);
        if (rows.length <= headerIdx + 1) return;

        final maxCols = rows.fold<int>(0, (p, r) => r.length > p ? r.length : p);
        final headers = headerIdx < rows.length ? rows[headerIdx] : const <String>[];
        final dataRowIndices = <int>[];
        for (var r = headerIdx + 1; r < rows.length; r++) {
          if (rows[r].every((c) => c.trim().isEmpty)) continue;
          final markCell =
              marksColIndex < rows[r].length ? rows[r][marksColIndex].trim() : '';
          if (markCell.toUpperCase() == 'TOTAL' ||
              (rows[r].isNotEmpty &&
                  rows[r].first.trim().toUpperCase().startsWith('TOTAL'))) {
            continue;
          }
          dataRowIndices.add(r);
        }
        if (dataRowIndices.isEmpty) return;

        int findOrAppendCol(String name, int fallbackOffset) {
          final existing = headers.indexWhere(
            (h) => h.trim().toLowerCase() == name.toLowerCase(),
          );
          if (existing >= 0) return existing;
          return maxCols + fallbackOffset;
        }

        var nextOffset = 0;
        int allocCol(String name) {
          final existing = headers.indexWhere(
            (h) => h.trim().toLowerCase() == name.toLowerCase(),
          );
          if (existing >= 0) return existing;
          final idx = maxCols + nextOffset;
          nextOffset++;
          return idx;
        }

        final resultCol = allocCol('Result');
        final gradeCol = allocCol('Grade');
        final rankCol = allocCol('Rank');
        // Keep helper reference deterministic without unused warnings.
        assert(findOrAppendCol('Result', 0) >= 0);

        sheet.updateCell(
          CellIndex.indexByColumnRow(columnIndex: resultCol, rowIndex: headerIdx),
          TextCellValue('Result'),
        );
        sheet.updateCell(
          CellIndex.indexByColumnRow(columnIndex: gradeCol, rowIndex: headerIdx),
          TextCellValue('Grade'),
        );
        sheet.updateCell(
          CellIndex.indexByColumnRow(columnIndex: rankCol, rowIndex: headerIdx),
          TextCellValue('Rank'),
        );

        final markLtr = ExcelService.indexToColumnLetter(marksColIndex);
        final firstExcelRow = dataRowIndices.first + 1;
        final lastExcelRow = dataRowIndices.last + 1;
        final passText = passMark == passMark.roundToDouble()
            ? passMark.toInt().toString()
            : passMark.toString();
        final safeMax = maxMark <= 0 ? 100.0 : maxMark;
        String pctMark(double pct) {
          final v = safeMax * pct;
          return v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);
        }

        for (final r in dataRowIndices) {
          final excelRow = r + 1;
          final refCell = '$markLtr$excelRow';
          sheet.updateCell(
            CellIndex.indexByColumnRow(columnIndex: resultCol, rowIndex: r),
            FormulaCellValue(
              'IF($refCell="","",IF($refCell>=$passText,"PASS","FAIL"))',
            ),
          );
          sheet.updateCell(
            CellIndex.indexByColumnRow(columnIndex: gradeCol, rowIndex: r),
            FormulaCellValue(
              'IF($refCell="","",IF($refCell>=${pctMark(0.90)},"O",IF($refCell>=${pctMark(0.80)},"A+",IF($refCell>=${pctMark(0.70)},"A",IF($refCell>=${pctMark(0.60)},"B",IF($refCell>=$passText,"P","F"))))))',
            ),
          );
          sheet.updateCell(
            CellIndex.indexByColumnRow(columnIndex: rankCol, rowIndex: r),
            FormulaCellValue(
              'IF($refCell="","",RANK($refCell,\$$markLtr\$$firstExcelRow:\$$markLtr\$$lastExcelRow))',
            ),
          );
        }

        if (addSummaryTab) {
          final summaryTab = book['Class_Summary'];
          final resultLtr = ExcelService.indexToColumnLetter(resultCol);
          final rangeRef = "'$resolvedSheet'!\$$markLtr\$$firstExcelRow:\$$markLtr\$$lastExcelRow";
          final resRangeRef =
              "'$resolvedSheet'!\$$resultLtr\$$firstExcelRow:\$$resultLtr\$$lastExcelRow";
          final summaryRows = <(String, CellValue)>[
            ('Total Students', FormulaCellValue('COUNT($rangeRef)')),
            ('Pass Count', FormulaCellValue('COUNTIF($resRangeRef,"PASS")')),
            ('Fail Count', FormulaCellValue('COUNTIF($resRangeRef,"FAIL")')),
            ('Pass %', FormulaCellValue('IF(B2=0,0,ROUND((B3/B2)*100,1))')),
            ('Highest Mark', FormulaCellValue('MAX($rangeRef)')),
            ('Lowest Mark', FormulaCellValue('MIN($rangeRef)')),
            ('Class Average', FormulaCellValue('ROUND(AVERAGE($rangeRef),1)')),
          ];
          summaryTab.updateCell(
            CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0),
            TextCellValue('Metric'),
          );
          summaryTab.updateCell(
            CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: 0),
            TextCellValue('Value'),
          );
          for (var i = 0; i < summaryRows.length; i++) {
            summaryTab.updateCell(
              CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: i + 1),
              TextCellValue(summaryRows[i].$1),
            );
            summaryTab.updateCell(
              CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: i + 1),
              summaryRows[i].$2,
            );
          }
        }
      },
    );
    return _excelService.inspectWorkbook(filePath, preferredSheet: sheetName);
  }

  /// Appends a calculated formula column (e.g. `Total = Qty * Price` or `GST = Amount * 18%`).
  Future<ExcelWorkbookPreview> addCalculatedFormulaColumn({
    required String filePath,
    required String sheetName,
    required String newColumnHeader,
    required CalculatedColumnFormula operation,
    required int colAIndex,
    int? colBIndex,
    double taxPercent = 18.0,
  }) async {
    await _mutateWorkbook(
      filePath: filePath,
      sheetName: sheetName,
      transform: (book, resolvedSheet, sheet, headerIdx) {
        final rows = _sheetToTextMatrix(sheet);
        final newColIdx = rows.fold<int>(
          0,
          (prev, r) => r.length > prev ? r.length : prev,
        );
        final headerText = newColumnHeader.trim().isEmpty
            ? operation.label.split('(').first.trim()
            : newColumnHeader.trim();
        sheet.updateCell(
          CellIndex.indexByColumnRow(columnIndex: newColIdx, rowIndex: headerIdx),
          TextCellValue(headerText),
        );

        final colALtr = ExcelService.indexToColumnLetter(colAIndex);
        final colBLtr = ExcelService.indexToColumnLetter(colBIndex ?? colAIndex);

        for (var r = headerIdx + 1; r < rows.length; r++) {
          if (rows[r].every((c) => c.trim().isEmpty)) continue;
          final excelRow = r + 1;
          final formula = switch (operation) {
            CalculatedColumnFormula.multiply => '$colALtr$excelRow*$colBLtr$excelRow',
            CalculatedColumnFormula.add => '$colALtr$excelRow+$colBLtr$excelRow',
            CalculatedColumnFormula.subtract => '$colALtr$excelRow-$colBLtr$excelRow',
            CalculatedColumnFormula.gstPercent =>
              '$colALtr$excelRow*${(taxPercent / 100).toStringAsFixed(4).replaceFirst(RegExp(r'\.?0+$'), '')}',
          };
          sheet.updateCell(
            CellIndex.indexByColumnRow(columnIndex: newColIdx, rowIndex: r),
            FormulaCellValue(formula),
          );
        }
      },
    );
    return _excelService.inspectWorkbook(filePath, preferredSheet: sheetName);
  }


  // ---------------------------------------------------------------------------
  // #2 Magic Clean (Deduplicate, Trim, Normalize Dates/Numbers, Split Column)
  // ---------------------------------------------------------------------------

  Future<MagicCleanResult> cleanAndDeduplicateSheet({
    required String filePath,
    required String sheetName,
    bool removeDuplicates = true,
    bool trimWhitespace = true,
    CleanTextCase caseMode = CleanTextCase.none,
    bool normalizeDatesIso = true,
    bool stripCurrencyFromNumbers = true,
    int? splitColumnIndex,
    String splitDelimiter = '-',
  }) async {
    var duplicatesRemoved = 0;
    var cellsTrimmed = 0;
    var datesNormalized = 0;
    var numbersCleaned = 0;
    var caseUpdated = 0;
    var splitApplied = false;

    await _mutateWorkbook(
      filePath: filePath,
      sheetName: sheetName,
      transform: (book, resolvedSheet, sheet, headerIdx) {
        final rawRows = _sheetToTextMatrix(sheet);
        if (rawRows.isEmpty) return;

        final maxCols = rawRows.fold<int>(0, (p, r) => r.length > p ? r.length : p);
        final normalizedRows = <List<String>>[];
        final seenDataSignatures = <String>{};

        for (var r = 0; r < rawRows.length; r++) {
          final padded = List<String>.generate(
            maxCols,
            (c) => c < rawRows[r].length ? rawRows[r][c] : '',
          );

          if (r <= headerIdx) {
            normalizedRows.add(padded.map((c) => c.trim()).toList());
            continue;
          }

          if (padded.every((c) => c.trim().isEmpty)) continue;

          final cleanedRow = <String>[];
          for (var c = 0; c < padded.length; c++) {
            var val = padded[c];
            if (trimWhitespace) {
              final trimmed = val.trim().replaceAll(RegExp(r'\s+'), ' ');
              if (trimmed != val) {
                cellsTrimmed++;
                val = trimmed;
              }
            }
            if (stripCurrencyFromNumbers &&
                RegExp(r'^[₹$€£\s\-+]*[\d,]+(\.\d+)?\s*%?$').hasMatch(val)) {
              final parsed = tryParseFlexibleNumber(val);
              if (parsed != null && val.contains(RegExp(r'[₹$€£,]'))) {
                val = formatCompactNumber(parsed);
                numbersCleaned++;
              }
            }
            if (normalizeDatesIso) {
              final iso = _tryNormalizeIsoDate(val);
              if (iso != null && iso != val) {
                val = iso;
                datesNormalized++;
              }
            }
            if (caseMode != CleanTextCase.none &&
                !val.startsWith('=') &&
                double.tryParse(val) == null &&
                !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(val)) {
              final cased = caseMode == CleanTextCase.upper
                  ? val.toUpperCase()
                  : _toTitleCase(val);
              if (cased != val) {
                val = cased;
                caseUpdated++;
              }
            }
            cleanedRow.add(val);
          }

          if (removeDuplicates) {
            final sig = cleanedRow.map((e) => e.trim().toLowerCase()).join('\u0001');
            if (!seenDataSignatures.add(sig)) {
              duplicatesRemoved++;
              continue;
            }
          }
          normalizedRows.add(cleanedRow);
        }

        if (splitColumnIndex != null &&
            splitColumnIndex >= 0 &&
            splitColumnIndex < maxCols &&
            splitDelimiter.isNotEmpty) {
          splitApplied = true;
          for (var r = 0; r < normalizedRows.length; r++) {
            final row = normalizedRows[r];
            if (r == headerIdx) {
              final h = row[splitColumnIndex];
              row[splitColumnIndex] = '$h (Part 1)';
              row.insert(splitColumnIndex + 1, '$h (Part 2)');
            } else if (r > headerIdx) {
              final cell = row[splitColumnIndex];
              final idx = cell.indexOf(splitDelimiter);
              if (idx != -1) {
                final left = cell.substring(0, idx).trim();
                final right = cell.substring(idx + splitDelimiter.length).trim();
                row[splitColumnIndex] = left;
                row.insert(splitColumnIndex + 1, right);
              } else {
                row.insert(splitColumnIndex + 1, '');
              }
            } else {
              row.insert(splitColumnIndex + 1, '');
            }
          }
        }

        _rewriteSheetRows(book, resolvedSheet, normalizedRows);
      },
    );

    final preview =
        await _excelService.inspectWorkbook(filePath, preferredSheet: sheetName);
    return MagicCleanResult(
      duplicatesRemoved: duplicatesRemoved,
      cellsTrimmed: cellsTrimmed,
      datesNormalized: datesNormalized,
      numbersCleaned: numbersCleaned,
      caseUpdated: caseUpdated,
      splitApplied: splitApplied,
      preview: preview,
    );
  }

  String? _tryNormalizeIsoDate(String raw) {
    final m = RegExp(r'^(\d{1,2})[/.\-](\d{1,2})[/.\-](\d{2,4})$').firstMatch(raw);
    if (m == null) return null;
    final day = int.parse(m.group(1)!);
    final month = int.parse(m.group(2)!);
    var year = int.parse(m.group(3)!);
    if (year < 100) year += 2000;
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    final dt = DateTime(year, month, day);
    if (dt.year != year || dt.month != month || dt.day != day) return null;
    return '${year.toString().padLeft(4, '0')}-'
        '${month.toString().padLeft(2, '0')}-'
        '${day.toString().padLeft(2, '0')}';
  }

  String _toTitleCase(String input) {
    if (input.isEmpty) return input;
    return input
        .split(' ')
        .map((w) => w.isEmpty
            ? w
            : '${w[0].toUpperCase()}${w.length > 1 ? w.substring(1).toLowerCase() : ''}')
        .join(' ');
  }

  // ---------------------------------------------------------------------------
  // #4 Cross-Sheet Lookup & Reconcile (Zero-Formula VLOOKUP / XLOOKUP)
  // ---------------------------------------------------------------------------

  Future<SheetComparisonResult> compareWorkbooks({
    required String primaryPath,
    String? primarySheet,
    required int primaryKeyCol,
    required String secondaryPath,
    String? secondarySheet,
    required int secondaryKeyCol,
    int? primaryCompareCol,
    int? secondaryCompareCol,
  }) async {
    final p1 = await _excelService.inspectWorkbook(
      primaryPath,
      preferredSheet: primarySheet,
    );
    final p2 = await _excelService.inspectWorkbook(
      secondaryPath,
      preferredSheet: secondarySheet,
    );

    final primaryByKey = <String, List<String>>{};
    for (final row in p1.sampleRows) {
      final k = primaryKeyCol < row.length ? row[primaryKeyCol].trim() : '';
      if (k.isEmpty) continue;
      primaryByKey.putIfAbsent(k.toUpperCase(), () => row);
    }

    final secondaryByKey = <String, List<String>>{};
    for (final row in p2.sampleRows) {
      final k = secondaryKeyCol < row.length ? row[secondaryKeyCol].trim() : '';
      if (k.isEmpty) continue;
      secondaryByKey.putIfAbsent(k.toUpperCase(), () => row);
    }

    final matchedPairs = <List<String>>[];
    final onlyInPrimary = <List<String>>[];
    final onlyInSecondary = <List<String>>[];
    final mismatches = <({String key, String primaryVal, String secondaryVal})>[];

    for (final entry in primaryByKey.entries) {
      final other = secondaryByKey[entry.key];
      if (other == null) {
        onlyInPrimary.add(entry.value);
      } else {
        matchedPairs.add(entry.value);
        if (primaryCompareCol != null && secondaryCompareCol != null) {
          final v1 = primaryCompareCol < entry.value.length
              ? entry.value[primaryCompareCol].trim()
              : '';
          final v2 = secondaryCompareCol < other.length
              ? other[secondaryCompareCol].trim()
              : '';
          if (v1.toUpperCase() != v2.toUpperCase()) {
            mismatches.add((key: entry.key, primaryVal: v1, secondaryVal: v2));
          }
        }
      }
    }

    for (final entry in secondaryByKey.entries) {
      if (!primaryByKey.containsKey(entry.key)) {
        onlyInSecondary.add(entry.value);
      }
    }

    return SheetComparisonResult(
      primaryFileName: p1.fileName,
      secondaryFileName: p2.fileName,
      primaryKeyHeader: primaryKeyCol < p1.headers.length
          ? p1.headers[primaryKeyCol]
          : 'Col ${ExcelService.indexToColumnLetter(primaryKeyCol)}',
      secondaryKeyHeader: secondaryKeyCol < p2.headers.length
          ? p2.headers[secondaryKeyCol]
          : 'Col ${ExcelService.indexToColumnLetter(secondaryKeyCol)}',
      matchedCount: matchedPairs.length,
      matchedPairs: matchedPairs,
      onlyInPrimary: onlyInPrimary,
      onlyInSecondary: onlyInSecondary,
      valueMismatches: mismatches,
    );
  }

  /// VLOOKUP-style auto-fill: copies [secondarySourceCol] values from
  /// [secondaryPath] into [primaryPath] (`targetColumnName`) wherever keys match.
  Future<({int updatedRows, ExcelWorkbookPreview preview})>
      applyLookupFillToPrimary({
    required String primaryPath,
    required String primarySheet,
    required int primaryKeyCol,
    required String secondaryPath,
    String? secondarySheet,
    required int secondaryKeyCol,
    required int secondarySourceCol,
    String? targetHeaderName,
    int? existingPrimaryTargetCol,
  }) async {
    final secPreview = await _excelService.inspectWorkbook(
      secondaryPath,
      preferredSheet: secondarySheet,
    );
    final lookupMap = <String, String>{};
    for (final row in secPreview.sampleRows) {
      if (secondaryKeyCol >= row.length || secondarySourceCol >= row.length) {
        continue;
      }
      final k = row[secondaryKeyCol].trim().toUpperCase();
      final v = row[secondarySourceCol].trim();
      if (k.isNotEmpty && v.isNotEmpty) {
        lookupMap[k] = v;
      }
    }

    var updated = 0;
    await _mutateWorkbook(
      filePath: primaryPath,
      sheetName: primarySheet,
      transform: (book, resolvedSheet, sheet, headerIdx) {
        final rows = _sheetToTextMatrix(sheet);
        final maxCols = rows.fold<int>(0, (p, r) => r.length > p ? r.length : p);
        final destCol = existingPrimaryTargetCol ?? maxCols;

        if (existingPrimaryTargetCol == null) {
          final fallbackTitle = secondarySourceCol < secPreview.headers.length &&
                  secPreview.headers[secondarySourceCol].trim().isNotEmpty
              ? secPreview.headers[secondarySourceCol].trim()
              : 'Lookup';
          sheet.updateCell(
            CellIndex.indexByColumnRow(columnIndex: destCol, rowIndex: headerIdx),
            TextCellValue(
              (targetHeaderName?.trim().isNotEmpty ?? false)
                  ? targetHeaderName!.trim()
                  : fallbackTitle,
            ),
          );
        }

        for (var r = headerIdx + 1; r < rows.length; r++) {
          if (primaryKeyCol >= rows[r].length) continue;
          final k = rows[r][primaryKeyCol].trim().toUpperCase();
          final matchedVal = lookupMap[k];
          if (matchedVal == null) continue;
          final type = tryParseFlexibleNumber(matchedVal) != null
              ? ColumnValueType.number
              : ColumnValueType.text;
          sheet.updateCell(
            CellIndex.indexByColumnRow(columnIndex: destCol, rowIndex: r),
            ExcelService.toTypedCellValue(matchedVal, type),
          );
          updated++;
        }
      },
    );

    final refreshed = await _excelService.inspectWorkbook(
      primaryPath,
      preferredSheet: primarySheet,
    );
    return (updatedRows: updated, preview: refreshed);
  }

  // ---------------------------------------------------------------------------
  // #6 Conditional Audit Highlights & Bulk Column Quick Actions
  // ---------------------------------------------------------------------------

  SheetAuditReport auditSheetCells(
    ExcelWorkbookPreview preview, {
    int? keyColIndex,
    int? numericColIndex,
    double? maxAllowedValue,
    bool flagBlanks = true,
    bool flagDuplicates = true,
    bool flagNegatives = true,
  }) {
    final issues = <String, CellIssueType>{};
    final flaggedRows = <int>{};
    var blanks = 0;
    var dupes = 0;
    var negatives = 0;
    var threshold = 0;

    final keyCol = keyColIndex ?? ExcelService.columnLetterToIndex(preview.keyColumnLetter);
    final seenKeys = <String>{};

    for (var r = 0; r < preview.sampleRows.length; r++) {
      final row = preview.sampleRows[r];
      final colLen = preview.headers.length > row.length
          ? preview.headers.length
          : row.length;

      for (var c = 0; c < colLen; c++) {
        final raw = c < row.length ? row[c].trim() : '';
        final cellKey = '$r:$c';
        if (flagBlanks && raw.isEmpty) {
          issues[cellKey] = CellIssueType.blank;
          flaggedRows.add(r);
          blanks++;
          continue;
        }
        if (flagDuplicates && c == keyCol && raw.isNotEmpty) {
          final norm = raw.toUpperCase();
          if (!seenKeys.add(norm)) {
            issues[cellKey] = CellIssueType.duplicate;
            flaggedRows.add(r);
            dupes++;
          }
        }
        final numVal = tryParseFlexibleNumber(raw);
        if (numVal != null) {
          if (flagNegatives && numVal < 0) {
            issues[cellKey] = CellIssueType.negative;
            flaggedRows.add(r);
            negatives++;
          } else if (maxAllowedValue != null &&
              (numericColIndex == null || numericColIndex == c) &&
              numVal > maxAllowedValue) {
            issues[cellKey] = CellIssueType.thresholdViolation;
            flaggedRows.add(r);
            threshold++;
          }
        }
      }
    }

    return SheetAuditReport(
      cellIssues: issues,
      flaggedRowIndices: flaggedRows,
      blankCount: blanks,
      duplicateCount: dupes,
      negativeCount: negatives,
      thresholdCount: threshold,
    );
  }

  Future<({int affectedCells, ExcelWorkbookPreview preview})>
      bulkTransformColumn({
    required String filePath,
    required String sheetName,
    required int columnIndex,
    required BulkColumnAction action,
    String fillValue = '',
    String findText = '',
    String replaceText = '',
    bool caseSensitive = true,
  }) async {
    var affected = 0;
    final now = DateTime.now();
    final todayIso =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

    await _mutateWorkbook(
      filePath: filePath,
      sheetName: sheetName,
      transform: (book, resolvedSheet, sheet, headerIdx) {
        final rows = _sheetToTextMatrix(sheet);
        var serial = 1;
        final findPattern = findText.isEmpty
            ? null
            : RegExp(RegExp.escape(findText), caseSensitive: caseSensitive);
        for (var r = headerIdx + 1; r < rows.length; r++) {
          if (rows[r].every((c) => c.trim().isEmpty)) continue;
          final colIndices = (columnIndex < 0 &&
                  action == BulkColumnAction.findAndReplace)
              ? List<int>.generate(rows[r].length, (i) => i)
              : [if (columnIndex >= 0) columnIndex];

          for (final targetCol in colIndices) {
            final current =
                targetCol < rows[r].length ? rows[r][targetCol].trim() : '';

            String? nextVal;
            ColumnValueType type = ColumnValueType.text;
            switch (action) {
              case BulkColumnAction.fillTodayDate:
                if (current.isEmpty) {
                  nextVal = todayIso;
                }
                break;
              case BulkColumnAction.autoNumber:
                nextVal = '${serial++}';
                type = ColumnValueType.number;
                break;
              case BulkColumnAction.fillBlanks:
                if (current.isEmpty && fillValue.trim().isNotEmpty) {
                  nextVal = fillValue.trim();
                  type = tryParseFlexibleNumber(nextVal) != null
                      ? ColumnValueType.number
                      : ColumnValueType.text;
                }
                break;
              case BulkColumnAction.findAndReplace:
                if (findPattern != null && findPattern.hasMatch(current)) {
                  nextVal = current.replaceAll(findPattern, replaceText);
                  type = tryParseFlexibleNumber(nextVal) != null
                      ? ColumnValueType.number
                      : ColumnValueType.text;
                }
                break;
            }

            if (nextVal != null && nextVal != current) {
              sheet.updateCell(
                CellIndex.indexByColumnRow(columnIndex: targetCol, rowIndex: r),
                ExcelService.toTypedCellValue(nextVal, type),
              );
              affected++;
            }
          }
        }
      },
    );

    final refreshed = await _excelService.inspectWorkbook(
      filePath,
      preferredSheet: sheetName,
    );
    return (affectedCells: affected, preview: refreshed);
  }

  // ---------------------------------------------------------------------------
  // #7 Voice-to-Row Natural Spoken Phrase Parser
  // ---------------------------------------------------------------------------

  /// Converts natural spoken dictation into a column-letter map (`{'A': ..., 'B': ...}`)
  /// matching the sheet's headers (supports both `"Name Ravi, Amount 500"` and
  /// positional commas `"INV-01, Sugar, 450"`).
  Map<String, String> parseSpokenRowToColumns({
    required String spokenText,
    required List<String> headers,
  }) {
    final cleaned = spokenText.trim();
    if (cleaned.isEmpty || headers.isEmpty) return const {};

    final result = <String, String>{};
    final parts = cleaned
        .split(RegExp(r'\s*(?:,|;|\band\b|\bthen\b)\s*', caseSensitive: false))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    var usedNamed = false;
    final normalizedHeaders = headers
        .map((h) => h.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9 ]'), ''))
        .toList();

    for (final part in parts) {
      var matchedCol = -1;
      var matchedVal = '';
      for (var c = 0; c < normalizedHeaders.length; c++) {
        final h = normalizedHeaders[c];
        if (h.isEmpty) continue;
        final tokens = h.split(' ').where((t) => t.length >= 2).toList();
        for (final token in [h, ...tokens]) {
          final m = RegExp(
            '^${RegExp.escape(token)}\\s*(?::|is|=)?\\s+(.+)\$',
            caseSensitive: false,
          ).firstMatch(part);
          if (m != null) {
            matchedCol = c;
            matchedVal = m.group(1)!.trim();
            break;
          }
        }
        if (matchedCol != -1) break;
      }

      if (matchedCol != -1 && matchedVal.isNotEmpty) {
        result[ExcelService.indexToColumnLetter(matchedCol)] = matchedVal;
        usedNamed = true;
      }
    }

    if (usedNamed) return result;

    for (var i = 0; i < parts.length && i < headers.length; i++) {
      result[ExcelService.indexToColumnLetter(i)] = parts[i];
    }
    return result;
  }

  // ---------------------------------------------------------------------------
  // #8 Multi-File Merger & Splitter
  // ---------------------------------------------------------------------------

  Future<({String filePath, ExcelWorkbookPreview preview, int totalMergedRows})>
      mergeWorkbooksToMaster({
    required List<String> sourceFilePaths,
    required String outputTitle,
    bool includeSourceColumn = true,
    Directory? overrideDirectory,
  }) async {
    if (sourceFilePaths.length < 2) {
      throw ArgumentError('Select at least 2 Excel/CSV files to merge.');
    }

    final unionHeaders = <String>[];
    final unionLower = <String>{};
    final previews = <ExcelWorkbookPreview>[];

    for (final path in sourceFilePaths) {
      final prev = await _excelService.inspectWorkbook(path);
      previews.add(prev);
      for (final h in prev.headers) {
        final clean = h.trim();
        if (clean.isNotEmpty && unionLower.add(clean.toLowerCase())) {
          unionHeaders.add(clean);
        }
      }
    }

    if (includeSourceColumn) {
      unionHeaders.add('Source File');
    }

    final mergedRows = <List<String>>[];
    for (final prev in previews) {
      final headerIndexMap = <int, int>{};
      for (var srcCol = 0; srcCol < prev.headers.length; srcCol++) {
        final hLower = prev.headers[srcCol].trim().toLowerCase();
        final dstIdx =
            unionHeaders.indexWhere((uh) => uh.toLowerCase() == hLower);
        if (dstIdx != -1) headerIndexMap[srcCol] = dstIdx;
      }

      for (final row in prev.sampleRows) {
        if (row.every((c) => c.trim().isEmpty)) continue;
        final outRow = List<String>.filled(unionHeaders.length, '');
        for (final entry in headerIndexMap.entries) {
          if (entry.key < row.length) {
            outRow[entry.value] = row[entry.key].trim();
          }
        }
        if (includeSourceColumn) {
          outRow[unionHeaders.length - 1] = prev.fileName;
        }
        mergedRows.add(outRow);
      }
    }

    final outPath = await _excelService.createNewWorkbook(
      title: outputTitle.trim().isEmpty ? 'Merged_Master' : outputTitle.trim(),
      sheetName: 'Merged',
      headers: unionHeaders,
      initialRows: mergedRows,
      overrideDirectory: overrideDirectory,
    );
    final preview = await _excelService.inspectWorkbook(outPath);
    return (
      filePath: outPath,
      preview: preview,
      totalMergedRows: mergedRows.length,
    );
  }

  /// Splits the active sheet into separate worksheet tabs inside the workbook
  /// grouped by distinct values in [groupColumnIndex].
  Future<({List<String> createdTabs, ExcelWorkbookPreview preview})>
      splitSheetIntoTabsByColumn({
    required String filePath,
    required String sheetName,
    required int groupColumnIndex,
  }) async {
    final createdTabs = <String>[];
    await _mutateWorkbook(
      filePath: filePath,
      sheetName: sheetName,
      transform: (book, resolvedSheet, sheet, headerIdx) {
        final rows = _sheetToTextMatrix(sheet);
        if (headerIdx >= rows.length) return;
        final headers = rows[headerIdx];
        final grouped = <String, List<List<String>>>{};

        for (var r = headerIdx + 1; r < rows.length; r++) {
          final row = rows[r];
          if (row.every((c) => c.trim().isEmpty)) continue;
          final keyRaw = groupColumnIndex < row.length
              ? row[groupColumnIndex].trim()
              : '';
          final groupKey = keyRaw.isEmpty ? 'Other' : keyRaw;
          grouped.putIfAbsent(groupKey, () => <List<String>>[]).add(row);
        }

        for (final entry in grouped.entries) {
          final safeTab = entry.key
              .replaceAll(RegExp(r'[:\\/?*\[\]]'), '_')
              .trim();
          final tabName = safeTab.length > 28 ? safeTab.substring(0, 28) : safeTab;
          if (tabName.isEmpty || tabName == resolvedSheet) continue;
          createdTabs.add(tabName);
          _rewriteSheetRows(book, tabName, [headers, ...entry.value]);
        }
      },
    );

    final preview =
        await _excelService.inspectWorkbook(filePath, preferredSheet: sheetName);
    return (createdTabs: createdTabs, preview: preview);
  }

  // ---------------------------------------------------------------------------
  // #9 Instant Mobile Pivot & Summary Tab
  // ---------------------------------------------------------------------------

  PivotSummaryResult buildPivotSummary(
    ExcelWorkbookPreview preview, {
    required int groupColIndex,
    required int valueColIndex,
  }) {
    final groupHeader = groupColIndex < preview.headers.length &&
            preview.headers[groupColIndex].trim().isNotEmpty
        ? preview.headers[groupColIndex].trim()
        : 'Col ${ExcelService.indexToColumnLetter(groupColIndex)}';
    final valueHeader = valueColIndex < preview.headers.length &&
            preview.headers[valueColIndex].trim().isNotEmpty
        ? preview.headers[valueColIndex].trim()
        : 'Col ${ExcelService.indexToColumnLetter(valueColIndex)}';

    final groups = <String, List<double>>{};
    final counts = <String, int>{};
    final evaluatedRows = evaluateSheetValues(preview);

    for (var r = 0; r < evaluatedRows.length; r++) {
      if (_isSummaryTotalRow(preview.sampleRows[r])) continue;
      final row = evaluatedRows[r];
      if (row.every((c) => c.trim().isEmpty)) continue;
      final catRaw =
          groupColIndex < row.length ? row[groupColIndex].trim() : '';
      final cat = catRaw.isEmpty ? '(Blank)' : catRaw;
      counts[cat] = (counts[cat] ?? 0) + 1;
      final valStr =
          valueColIndex < row.length ? row[valueColIndex].trim() : '';
      final parsed = tryParseFlexibleNumber(valStr);
      if (parsed != null) {
        groups.putIfAbsent(cat, () => <double>[]).add(parsed);
      } else {
        groups.putIfAbsent(cat, () => <double>[]);
      }
    }

    var grandTotal = 0.0;
    final buckets = <PivotBucket>[];
    for (final entry in counts.entries) {
      final nums = groups[entry.key] ?? const [];
      final sum = nums.fold<double>(0, (a, b) => a + b);
      grandTotal += sum;
      final min =
          nums.isEmpty ? 0.0 : nums.reduce((a, b) => a < b ? a : b);
      final max =
          nums.isEmpty ? 0.0 : nums.reduce((a, b) => a > b ? a : b);
      buckets.add(
        PivotBucket(
          category: entry.key,
          rowCount: entry.value,
          sum: sum,
          average: nums.isEmpty ? 0 : sum / nums.length,
          min: min,
          max: max,
        ),
      );
    }

    buckets.sort((a, b) {
      final cmp = b.sum.compareTo(a.sum);
      return cmp != 0 ? cmp : b.rowCount.compareTo(a.rowCount);
    });

    return PivotSummaryResult(
      groupHeader: groupHeader,
      valueHeader: valueHeader,
      buckets: buckets,
      grandTotal: grandTotal,
      totalRows: preview.sampleRows.length,
    );
  }

  Future<ExcelWorkbookPreview> savePivotSummaryTab({
    required String filePath,
    required PivotSummaryResult summary,
    String tabName = 'Pivot_Summary',
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw FileSystemException('Workbook file not found', filePath);
    }
    final workbook = Excel.decodeBytes(await file.readAsBytes());
    final rows = <List<String>>[
      [
        summary.groupHeader,
        'Count',
        'Total (${summary.valueHeader})',
        'Average',
        'Min',
        'Max',
      ],
      ...summary.buckets.map(
        (b) => [
          b.category,
          '${b.rowCount}',
          formatCompactNumber(b.sum),
          formatCompactNumber(b.average),
          formatCompactNumber(b.min),
          formatCompactNumber(b.max),
        ],
      ),
      [
        'GRAND TOTAL',
        '${summary.totalRows}',
        formatCompactNumber(summary.grandTotal),
        '',
        '',
        '',
      ],
    ];
    _rewriteSheetRows(workbook, tabName, rows);
    final outBytes = _excelService.saveStyledWorkbook(
      workbook,
      targetSheetName: tabName,
      targetHeaderRowIdx: 0,
    );
    if (outBytes != null) {
      await file.writeAsBytes(outBytes, flush: true);
    }
    return _excelService.inspectWorkbook(filePath, preferredSheet: tabName);
  }

  // ---------------------------------------------------------------------------
  // #10 In-Sheet Search, Sort, Filter & WhatsApp / Filtered .xlsx Export
  // ---------------------------------------------------------------------------

  FilteredPreviewRows filterAndSortPreviewRows(
    ExcelWorkbookPreview preview, {
    String searchQuery = '',
    int? sortColumnIndex,
    PreviewSortOrder sortOrder = PreviewSortOrder.original,
    Set<int>? onlyFlaggedRowIndices,
    List<List<String>>? overrideDisplayRows,
  }) {
    final q = searchQuery.trim().toLowerCase();
    final sourceRows = overrideDisplayRows ?? preview.sampleRows;
    final matched = <({List<String> row, int sheetIdx})>[];

    for (var r = 0; r < sourceRows.length; r++) {
      if (onlyFlaggedRowIndices != null && !onlyFlaggedRowIndices.contains(r)) {
        continue;
      }
      final row = sourceRows[r];
      if (q.isNotEmpty && !row.any((c) => c.toLowerCase().contains(q))) {
        continue;
      }
      final sheetIdx = r < preview.sampleRowSheetIndices.length
          ? preview.sampleRowSheetIndices[r]
          : (preview.headerRowIndex + 1 + r);
      matched.add((row: row, sheetIdx: sheetIdx));
    }

    if (sortColumnIndex != null && sortOrder != PreviewSortOrder.original) {
      matched.sort((a, b) {
        final av = sortColumnIndex < a.row.length
            ? a.row[sortColumnIndex].trim()
            : '';
        final bv = sortColumnIndex < b.row.length
            ? b.row[sortColumnIndex].trim()
            : '';
        final an = tryParseFlexibleNumber(av);
        final bn = tryParseFlexibleNumber(bv);
        final cmp = (an != null && bn != null)
            ? an.compareTo(bn)
            : av.toLowerCase().compareTo(bv.toLowerCase());
        return sortOrder == PreviewSortOrder.asc ? cmp : -cmp;
      });
    }

    return FilteredPreviewRows(
      rows: matched.map((e) => e.row).toList(),
      sheetRowIndices: matched.map((e) => e.sheetIdx).toList(),
    );
  }

  String buildWhatsAppTextSummary(
    ExcelWorkbookPreview preview, {
    List<List<String>>? overrideRows,
    int maxRows = 25,
  }) {
    final rows = overrideRows ?? evaluateSheetValues(preview);
    final stats = computeColumnSummaries(preview);
    final numericCols = stats.where((s) => s.hasNumericData).toList();
    final buf = StringBuffer()
      ..writeln('*${ExcelService.cleanDisplayTitle(preview.fileName)}* (${preview.activeSheet})')
      ..writeln('Rows: ${rows.length}');
    for (final s in numericCols) {
      buf.writeln('• *${s.header}* Total: ${formatCompactNumber(s.sum)} (Avg: ${formatCompactNumber(s.average)})');
    }
    buf.writeln('---');
    final take = rows.length < maxRows ? rows.length : maxRows;
    for (var i = 0; i < take; i++) {
      final line = rows[i]
          .where((c) => c.trim().isNotEmpty)
          .take(4)
          .join(' | ');
      if (line.isNotEmpty) buf.writeln('${i + 1}. $line');
    }
    if (rows.length > maxRows) {
      buf.writeln('...and ${rows.length - maxRows} more rows');
    }
    return buf.toString().trim();
  }

  Future<String> exportFilteredRowsWorkbook({
    required ExcelWorkbookPreview preview,
    required List<List<String>> rows,
    String suffix = 'Filtered',
    Directory? overrideDirectory,
  }) async {
    final dir = overrideDirectory ?? await _documentsDirectoryProvider();
    final exportDir = Directory(p.join(dir.path, 'exports'));
    if (!await exportDir.exists()) {
      await exportDir.create(recursive: true);
    }
    final stem = ExcelService.cleanDisplayTitle(preview.fileName)
        .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_');
    return _excelService.createNewWorkbook(
      title: '${stem}_$suffix',
      sheetName: preview.activeSheet,
      headers: preview.headers,
      initialRows: rows,
      overrideDirectory: exportDir,
    );
  }

  // ---------------------------------------------------------------------------
  // Row & Column Structure Ops + Smart Mobile Auto-Fill + Clipboard Text->Rows
  // ---------------------------------------------------------------------------

  Future<ExcelWorkbookPreview> deleteRowAt({
    required String filePath,
    required String sheetName,
    required int sheetRowIndex,
  }) async {
    await _mutateWorkbook(
      filePath: filePath,
      sheetName: sheetName,
      transform: (book, resolvedSheet, sheet, headerIdx) {
        final rows = _sheetToTextMatrix(sheet);
        if (sheetRowIndex <= headerIdx || sheetRowIndex >= rows.length) return;
        rows.removeAt(sheetRowIndex);
        _rewriteSheetRows(book, resolvedSheet, rows);
      },
    );
    return _excelService.inspectWorkbook(filePath, preferredSheet: sheetName);
  }


  Future<ExcelWorkbookPreview> duplicateRowAt({
    required String filePath,
    required String sheetName,
    required int sheetRowIndex,
  }) async {
    await _mutateWorkbook(
      filePath: filePath,
      sheetName: sheetName,
      transform: (book, resolvedSheet, sheet, headerIdx) {
        final rows = _sheetToTextMatrix(sheet);
        if (sheetRowIndex <= headerIdx || sheetRowIndex >= rows.length) return;
        final clone = List<String>.from(rows[sheetRowIndex]);
        rows.insert(sheetRowIndex + 1, clone);
        _rewriteSheetRows(book, resolvedSheet, rows);
      },
    );
    return _excelService.inspectWorkbook(filePath, preferredSheet: sheetName);
  }


  Future<ExcelWorkbookPreview> addColumnToSheet({
    required String filePath,
    required String sheetName,
    required String headerName,
    String defaultValue = '',
  }) async {
    final cleanHeader = headerName.trim();
    if (cleanHeader.isEmpty) {
      throw ArgumentError('Column header cannot be empty.');
    }
    await _mutateWorkbook(
      filePath: filePath,
      sheetName: sheetName,
      transform: (book, resolvedSheet, sheet, headerIdx) {
        final rows = _sheetToTextMatrix(sheet);
        final nextCol = rows.fold<int>(0, (p, r) => r.length > p ? r.length : p);
        sheet.updateCell(
          CellIndex.indexByColumnRow(columnIndex: nextCol, rowIndex: headerIdx),
          TextCellValue(cleanHeader),
        );
        if (defaultValue.trim().isNotEmpty) {
          final type = tryParseFlexibleNumber(defaultValue) != null
              ? ColumnValueType.number
              : ColumnValueType.text;
          for (var r = headerIdx + 1; r < rows.length; r++) {
            if (rows[r].every((c) => c.trim().isEmpty)) continue;
            sheet.updateCell(
              CellIndex.indexByColumnRow(columnIndex: nextCol, rowIndex: r),
              ExcelService.toTypedCellValue(defaultValue, type),
            );
          }
        }
      },
    );
    return _excelService.inspectWorkbook(filePath, preferredSheet: sheetName);
  }


  /// Removes column [columnIndex] (header + all row cells in that column)
  /// from [sheetName] and shifts remaining columns cleanly left.
  Future<ExcelWorkbookPreview> deleteColumnFromSheet({
    required String filePath,
    required String sheetName,
    required int columnIndex,
  }) async {
    await _mutateWorkbook(
      filePath: filePath,
      sheetName: sheetName,
      transform: (book, resolvedSheet, sheet, headerIdx) {
        final rows = _sheetToTextMatrix(sheet);
        final maxCols = rows.fold<int>(0, (p, r) => r.length > p ? r.length : p);
        if (maxCols <= 1) {
          throw ArgumentError('Keep at least one column in the sheet.');
        }
        if (columnIndex < 0 || columnIndex >= maxCols) {
          throw RangeError.index(columnIndex, List<int>.filled(maxCols, 0), 'columnIndex');
        }
        final updatedRows = <List<String>>[];
        for (final row in rows) {
          final nextRow = List<String>.from(row);
          if (columnIndex < nextRow.length) {
            nextRow.removeAt(columnIndex);
          }
          updatedRows.add(nextRow);
        }
        _rewriteSheetRows(
          book,
          resolvedSheet,
          updatedRows,
          headerRowIdx: headerIdx,
        );
      },
    );
    return _excelService.inspectWorkbook(filePath, preferredSheet: sheetName);
  }


  /// Auto-suggests Today's Date (`YYYY-MM-DD`) or Next Serial/ID (`INV-103`, `4`)
  /// when opening Add Row so users don't type repetitive IDs & dates.
  String suggestNextValueForColumn(
    ExcelWorkbookPreview preview,
    int colIndex,
  ) {
    final header = colIndex < preview.headers.length
        ? preview.headers[colIndex].trim().toLowerCase()
        : '';
    if (header.contains('date')) {
      final now = DateTime.now();
      return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    }

    final existing = <String>[
      for (final row in preview.sampleRows)
        if (colIndex < row.length && row[colIndex].trim().isNotEmpty)
          row[colIndex].trim(),
    ];
    if (existing.isEmpty) {
      if (header == 's.no' || header == 'sno' || header == 'sl.no' || header == '#') {
        return '1';
      }
      return '';
    }

    final isIdOrSerial = header == 'id' ||
        header.contains('sno') ||
        header.contains('s.no') ||
        header.contains('inv') ||
        header.contains('bill') ||
        header.contains('code') ||
        header.contains('ref') ||
        header.contains('reg');
    if (!isIdOrSerial) return '';

    final last = existing.last;
    final m = RegExp(r'^(.*?)(\d+)$').firstMatch(last);
    if (m == null) return '';
    final prefix = m.group(1)!;
    final numPart = m.group(2)!;
    final nextNum = (int.tryParse(numPart) ?? 0) + 1;
    final padded = nextNum.toString().padLeft(numPart.length, '0');
    return '$prefix$padded';
  }

  /// Returns top distinct recurring values in [colIndex] as quick-tap chips
  /// (e.g. `Paid`, `Pending`, `Food`, `Travel`).
  List<String> suggestTopChoicesForColumn(
    ExcelWorkbookPreview preview,
    int colIndex, {
    int limit = 5,
  }) {
    final header = colIndex < preview.headers.length
        ? preview.headers[colIndex].trim().toLowerCase()
        : '';
    final counts = <String, int>{};
    for (var r = 0; r < preview.sampleRows.length; r++) {
      if (_isSummaryTotalRow(preview.sampleRows[r])) continue;
      final val = colIndex < preview.sampleRows[r].length
          ? preview.sampleRows[r][colIndex].trim()
          : '';
      if (val.isEmpty || val.startsWith('=')) continue;
      counts[val] = (counts[val] ?? 0) + 1;
    }

    final recurring = counts.entries
        .where((e) => e.value >= 2 || counts.length <= 6)
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final out = recurring.map((e) => e.key).take(limit).toList();
    if (out.isEmpty && header.contains('status')) {
      return const ['Paid', 'Pending', 'Completed'];
    }
    return out;
  }

  /// Parses multi-line WhatsApp / SMS / Email / Tab-separated text into clean
  /// tabular rows ready to append into Excel (`Tab`, `|`, `,`, ` - `, `: `, or `Item Amount`).
  List<List<String>> parseTextBlockToRows(String rawText) {
    final lines = rawText
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .split('\n')
        .map((l) => l.replaceFirst(RegExp(r'^\s*(?:[-*•]+|\d+[.)])\s+'), '').trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (lines.isEmpty) return const [];

    final rows = <List<String>>[];
    for (final line in lines) {
      if (line.contains('\t')) {
        rows.add(line.split('\t').map((c) => c.trim()).toList());
      } else if (line.contains('|')) {
        rows.add(line.split('|').map((c) => c.trim()).toList());
      } else if (line.contains(',')) {
        rows.add(line.split(',').map((c) => c.trim()).toList());
      } else if (line.contains(' - ')) {
        rows.add(line.split(RegExp(r'\s+-\s+')).map((c) => c.trim()).toList());
      } else if (line.contains(': ')) {
        rows.add(line.split(RegExp(r':\s+')).map((c) => c.trim()).toList());
      } else {
        final trailingAmt = RegExp(
          r'^(.+?)\s+[₹$€£]?\s*(\d+(?:,\d{3})*(?:\.\d{1,2})?)$',
        ).firstMatch(line);
        if (trailingAmt != null) {
          rows.add([
            trailingAmt.group(1)!.trim(),
            trailingAmt.group(2)!.replaceAll(',', ''),
          ]);
        } else {
          rows.add([line]);
        }
      }
    }
    return rows;
  }
}
