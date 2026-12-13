import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:csv/csv.dart';
import 'package:excel/excel.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../domain/entities/scanning.dart';
import '../../domain/entities/templates.dart';

class ExcelWorkbookPreview {
  final String filePath;
  final String fileName;
  final List<String> sheetNames;
  final String activeSheet;
  final List<String> headers;
  final List<List<String>> sampleRows;
  final Map<String, int> keyToRowIndex;
  final int headerRowIndex;
  final String keyColumnLetter;
  final String labelColumnLetter;
  final String? suggestedTargetColumnLetter;
  final int totalDataRows;

  const ExcelWorkbookPreview({
    required this.filePath,
    required this.fileName,
    required this.sheetNames,
    required this.activeSheet,
    required this.headers,
    required this.sampleRows,
    required this.keyToRowIndex,
    this.headerRowIndex = 0,
    this.keyColumnLetter = 'A',
    this.labelColumnLetter = 'B',
    this.suggestedTargetColumnLetter,
    this.totalDataRows = 0,
  });
}

class ExcelUndoEntry {
  final String filePath;
  final String sheetName;
  final int rowIndex;
  final int colIndex;
  final String previousValue;
  final String newValue;

  const ExcelUndoEntry({
    required this.filePath,
    required this.sheetName,
    required this.rowIndex,
    required this.colIndex,
    required this.previousValue,
    required this.newValue,
  });
}

/// Manages `.xlsx` & `.csv` workbooks: create new sheets/tabs, auto-detect
/// headers, append scanned rows, update by key column, undo/redo, and export.
class ExcelService {
  final Future<Directory> Function() _documentsDirectoryProvider;
  final List<ExcelUndoEntry> _undoStack = [];
  final List<ExcelUndoEntry> _redoStack = [];

  ExcelService({Future<Directory> Function()? documentsDirectoryProvider})
      : _documentsDirectoryProvider =
            documentsDirectoryProvider ?? getApplicationDocumentsDirectory;

  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;

  /// Converts A..Z column letters to 0-based column index.
  static int columnLetterToIndex(String letter) {
    final clean = letter.trim().toUpperCase();
    var result = 0;
    for (var i = 0; i < clean.length; i++) {
      final code = clean.codeUnitAt(i);
      if (code < 65 || code > 90) continue;
      result = result * 26 + (code - 64);
    }
    return result > 0 ? result - 1 : 0;
  }

  static String indexToColumnLetter(int index) {
    var n = index + 1;
    var letter = '';
    while (n > 0) {
      final rem = (n - 1) % 26;
      letter = String.fromCharCode(65 + rem) + letter;
      n = (n - 1) ~/ 26;
    }
    return letter;
  }

  /// Creates a clean starter workbook on disk if none exists yet.
  Future<String> createStarterWorkbook({
    String fileName = 'Quick_Scan_Sheet.xlsx',
    String sheetName = 'Sheet1',
    List<String> headers = const [
      'ID / Key',
      'Name / Item',
      'Value / Amount',
      'Date',
      'Notes',
    ],
    Directory? overrideDirectory,
  }) async {
    final dir = overrideDirectory ?? await _documentsDirectoryProvider();
    final excelDir = Directory(p.join(dir.path, 'excel_sheets'));
    if (!await excelDir.exists()) {
      await excelDir.create(recursive: true);
    }
    final outPath = p.join(excelDir.path, fileName);
    final file = File(outPath);
    if (await file.exists()) return outPath;

    return createNewWorkbook(
      title: p.basenameWithoutExtension(fileName),
      sheetName: sheetName,
      headers: headers,
      exactFileName: fileName,
      overrideDirectory: overrideDirectory,
    );
  }

  /// Creates a brand-new `.xlsx` workbook on disk with optional headers & rows.
  Future<String> createNewWorkbook({
    required String title,
    String sheetName = 'Sheet1',
    List<String> headers = const [],
    List<List<String>> initialRows = const [],
    String? exactFileName,
    Directory? overrideDirectory,
  }) async {
    final dir = overrideDirectory ?? await _documentsDirectoryProvider();
    final excelDir = Directory(p.join(dir.path, 'excel_sheets'));
    if (!await excelDir.exists()) {
      await excelDir.create(recursive: true);
    }
    final safeBase = title
        .trim()
        .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final fileName = exactFileName ??
        '${safeBase.isEmpty ? 'Scan_Sheet' : safeBase}_${DateTime.now().millisecondsSinceEpoch}.xlsx';
    final outPath = p.join(excelDir.path, fileName);

    final workbook = Excel.createExcel();
    final cleanTab = sheetName.trim().isEmpty ? 'Sheet1' : sheetName.trim();
    final defaultSheet = workbook.getDefaultSheet();
    if (defaultSheet != null && defaultSheet != cleanTab) {
      workbook.rename(defaultSheet, cleanTab);
    }
    final sheet = workbook[cleanTab];

    if (headers.any((h) => h.trim().isNotEmpty)) {
      sheet.appendRow(headers.map((h) => TextCellValue(h.trim())).toList());
    }
    for (final row in initialRows) {
      if (row.every((c) => c.trim().isEmpty)) continue;
      sheet.appendRow(row.map((c) => TextCellValue(c.trim())).toList());
    }

    final bytes = workbook.save();
    if (bytes != null) {
      await File(outPath).writeAsBytes(bytes, flush: true);
    }
    return outPath;
  }

  /// Adds a new worksheet tab to an existing `.xlsx` workbook.
  Future<void> createNewSheetTab({
    required String filePath,
    required String newSheetName,
    List<String> headers = const [],
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw FileSystemException('Workbook file not found', filePath);
    }
    final workbook = Excel.decodeBytes(await file.readAsBytes());
    final cleanTab = newSheetName.trim();
    if (cleanTab.isEmpty) {
      throw ArgumentError('Sheet tab name cannot be empty.');
    }
    final sheet = workbook[cleanTab];
    if (sheet.rows.isEmpty && headers.any((h) => h.trim().isNotEmpty)) {
      sheet.appendRow(headers.map((h) => TextCellValue(h.trim())).toList());
    }
    final bytes = workbook.save();
    if (bytes != null) {
      await file.writeAsBytes(bytes, flush: true);
    }
  }

  /// Persists a user-picked `.xlsx` or `.csv` workbook into the app's permanent
  /// `excel_sheets` directory (converting `.csv` to `.xlsx`) and validates it.
  Future<String> persistUploadedWorkbook({
    String? sourcePath,
    Uint8List? bytes,
    required String originalFileName,
    Directory? overrideDirectory,
  }) async {
    Uint8List data;
    if (bytes != null && bytes.isNotEmpty) {
      data = bytes;
    } else if (sourcePath != null && sourcePath.isNotEmpty) {
      final srcFile = File(sourcePath);
      if (!await srcFile.exists()) {
        throw const FormatException(
          'Selected file could not be accessed on disk. Please pick it again.',
        );
      }
      data = await srcFile.readAsBytes();
    } else {
      throw const FormatException('No file path or bytes received from picker.');
    }

    if (data.isEmpty) {
      throw const FormatException('The selected Excel file is empty.');
    }

    if (data.length >= 4 &&
        data[0] == 0xD0 &&
        data[1] == 0xCF &&
        data[2] == 0x11 &&
        data[3] == 0xE0) {
      throw const FormatException(
        'Legacy .xls (Excel 97-2003) files are not supported. '
        'Please save/export the sheet as .xlsx or .csv and upload again.',
      );
    }

    final ext = p.extension(originalFileName).toLowerCase();
    final isZipXlsx = data.length >= 2 && data[0] == 0x50 && data[1] == 0x4B;
    final isCsv = ext == '.csv' || (!isZipXlsx && ext != '.xlsx');

    if (ext.isNotEmpty && ext != '.xlsx' && ext != '.csv') {
      throw FormatException(
        'Unsupported file type "$ext". Please upload an .xlsx or .csv file.',
      );
    }

    final dir = overrideDirectory ?? await _documentsDirectoryProvider();
    final excelDir = Directory(p.join(dir.path, 'excel_sheets'));
    if (!await excelDir.exists()) {
      await excelDir.create(recursive: true);
    }

    final baseName = p
        .basenameWithoutExtension(originalFileName)
        .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final safeBase = baseName.isEmpty ? 'Uploaded_Sheet' : baseName;
    final outPath = p.join(
      excelDir.path,
      '${safeBase}_${DateTime.now().millisecondsSinceEpoch}.xlsx',
    );

    if (isCsv && !isZipXlsx) {
      final rawText = utf8.decode(data, allowMalformed: true);
      final rows = _parseCsvRows(rawText);
      if (rows.isEmpty) {
        throw const FormatException('The selected CSV file has no readable rows.');
      }
      final workbook = Excel.createExcel();
      const sheetName = 'Sheet1';
      final defaultSheet = workbook.getDefaultSheet();
      if (defaultSheet != null && defaultSheet != sheetName) {
        workbook.rename(defaultSheet, sheetName);
      }
      final sheet = workbook[sheetName];
      for (final row in rows) {
        sheet.appendRow(row.map((cell) => TextCellValue(cell)).toList());
      }
      final outBytes = workbook.save();
      if (outBytes == null || outBytes.isEmpty) {
        throw const FormatException('Failed to convert CSV into .xlsx workbook.');
      }
      await File(outPath).writeAsBytes(outBytes, flush: true);
      return outPath;
    }

    final Excel workbook;
    try {
      workbook = Excel.decodeBytes(data);
    } catch (_) {
      throw const FormatException(
        'Could not read this .xlsx file. Make sure it is a valid, '
        'non-password-protected Excel (.xlsx) workbook.',
      );
    }
    if (workbook.tables.isEmpty) {
      throw const FormatException(
        'This Excel workbook contains no readable worksheets.',
      );
    }

    await File(outPath).writeAsBytes(data, flush: true);
    return outPath;
  }

  /// Reads an `.xlsx` file from disk and builds header + row preview.
  Future<ExcelWorkbookPreview> inspectWorkbook(
    String filePath, {
    String? preferredSheet,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw FileSystemException('Workbook file not found', filePath);
    }
    final bytes = await file.readAsBytes();
    return inspectWorkbookBytes(
      bytes: bytes,
      filePath: filePath,
      preferredSheet: preferredSheet,
    );
  }

  ExcelWorkbookPreview inspectWorkbookBytes({
    required Uint8List bytes,
    required String filePath,
    String? preferredSheet,
  }) {
    final workbook = Excel.decodeBytes(bytes);
    final sheets = workbook.tables.keys.toList();
    String activeSheet;
    if (preferredSheet != null && sheets.contains(preferredSheet)) {
      activeSheet = preferredSheet;
    } else if (sheets.isNotEmpty) {
      activeSheet = sheets.firstWhere(
        (name) => (workbook.tables[name]?.rows.isNotEmpty ?? false),
        orElse: () => sheets.first,
      );
    } else {
      activeSheet = 'Sheet1';
    }

    final sheet = workbook.tables[activeSheet];
    if (sheet == null || sheet.rows.isEmpty) {
      return ExcelWorkbookPreview(
        filePath: filePath,
        fileName: p.basename(filePath),
        sheetNames: sheets,
        activeSheet: activeSheet,
        headers: const [],
        sampleRows: const [],
        keyToRowIndex: const {},
      );
    }

    final allRows = sheet.rows
        .map((row) => row.map((c) => _cellToString(c?.value)).toList())
        .toList();
    final headerRowIdx = _detectHeaderRowIndex(allRows);
    final rawHeaders = allRows[headerRowIdx];
    final maxColCount = allRows.fold<int>(
      rawHeaders.length,
      (prev, row) => row.length > prev ? row.length : prev,
    );
    final headers = List<String>.generate(
      maxColCount,
      (i) => i < rawHeaders.length ? rawHeaders[i].trim() : '',
    );

    final dataRows = headerRowIdx + 1 < allRows.length
        ? allRows.sublist(headerRowIdx + 1)
        : const <List<String>>[];
    final keyColIdx = _guessKeyColumn(headers, dataRows: dataRows);
    final labelColIdx = _guessLabelColumn(headers, keyColIdx);
    final targetColIdx = _guessTargetColumn(headers, keyColIdx, labelColIdx);
    final keyToRow = <String, int>{};
    final sampleRows = <List<String>>[];
    var totalDataRows = 0;

    for (var r = headerRowIdx + 1; r < allRows.length; r++) {
      final strRow = allRows[r];
      final hasAnyValue = strRow.any((cell) => cell.trim().isNotEmpty);
      if (!hasAnyValue) continue;
      totalDataRows++;
      if (sampleRows.length < 50) {
        sampleRows.add(strRow);
      }
      if (keyColIdx < strRow.length) {
        final key = strRow[keyColIdx].trim().toUpperCase();
        if (key.isNotEmpty) {
          keyToRow[key] = r;
        }
      }
    }

    return ExcelWorkbookPreview(
      filePath: filePath,
      fileName: p.basename(filePath),
      sheetNames: sheets,
      activeSheet: activeSheet,
      headers: headers,
      sampleRows: sampleRows,
      keyToRowIndex: keyToRow,
      headerRowIndex: headerRowIdx,
      keyColumnLetter: indexToColumnLetter(keyColIdx),
      labelColumnLetter: indexToColumnLetter(labelColIdx),
      suggestedTargetColumnLetter:
          targetColIdx != null ? indexToColumnLetter(targetColIdx) : null,
      totalDataRows: totalDataRows,
    );
  }

  /// Auto-maps Excel headers to ColumnRules based on column titles.
  ExcelMapping autoMapHeaders({
    required String mappingId,
    required String filePath,
    required String sheetName,
    required List<String> headers,
  }) {
    final keyIdx = _guessKeyColumn(headers);
    final labelIdx = _guessLabelColumn(headers, keyIdx);

    final colMap = <int, ColumnRule>{};
    for (var i = 0; i < headers.length; i++) {
      final h = headers[i];
      final lower = h.toLowerCase();
      final letter = indexToColumnLetter(i);
      ColumnValueType type = ColumnValueType.text;
      if (i == keyIdx ||
          lower.contains('id') ||
          lower.contains('code') ||
          lower.contains('sku') ||
          lower.contains('inv') ||
          lower.contains('reg') ||
          lower.contains('roll')) {
        type = ColumnValueType.idCode;
      } else if (lower.contains('amount') ||
          lower.contains('price') ||
          lower.contains('qty') ||
          lower.contains('total') ||
          lower.contains('value') ||
          lower.contains('count') ||
          lower.contains('mark') ||
          lower.contains('score') ||
          lower.contains('rate')) {
        type = ColumnValueType.number;
      } else if (lower.contains('date')) {
        type = ColumnValueType.date;
      } else if (lower.contains('status') ||
          lower.contains('paid') ||
          lower.contains('done')) {
        type = ColumnValueType.yesNo;
      }
      colMap[i] = ColumnRule(
        excelColumnLetter: letter,
        headerName: h.isEmpty ? 'Column $letter' : h,
        valueType: type,
      );
    }

    return ExcelMapping(
      id: mappingId,
      filePath: filePath,
      sheetName: sheetName,
      keyColumn: indexToColumnLetter(keyIdx),
      labelColumn: indexToColumnLetter(labelIdx),
      detectedColumnToExcel: colMap,
    );
  }

  /// Appends a single row of column-letter -> value pairs to the sheet.
  Future<int> appendColumnValuesRow({
    required String filePath,
    required String sheetName,
    required Map<String, String> columnValues,
    Map<String, ColumnValueType> columnTypes = const {},
    List<String>? createHeadersIfEmpty,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw FileSystemException('Workbook file not found', filePath);
    }
    final workbook = Excel.decodeBytes(await file.readAsBytes());
    final resolvedSheet = workbook.tables.containsKey(sheetName)
        ? sheetName
        : (workbook.tables.keys.isNotEmpty
            ? workbook.tables.keys.first
            : sheetName);
    final sheet = workbook[resolvedSheet];

    if (sheet.rows.isEmpty &&
        createHeadersIfEmpty != null &&
        createHeadersIfEmpty.any((h) => h.trim().isNotEmpty)) {
      sheet.appendRow(
        createHeadersIfEmpty.map((h) => TextCellValue(h.trim())).toList(),
      );
    }

    final targetRow = sheet.maxRows;
    for (final entry in columnValues.entries) {
      final colIdx = columnLetterToIndex(entry.key);
      final type = columnTypes[entry.key] ?? ColumnValueType.text;
      sheet.updateCell(
        CellIndex.indexByColumnRow(columnIndex: colIdx, rowIndex: targetRow),
        _toCellValue(entry.value, type),
      );
    }

    final outBytes = workbook.save();
    if (outBytes != null) {
      await file.writeAsBytes(outBytes, flush: true);
    }
    if (columnValues.isNotEmpty) {
      final firstEntry = columnValues.entries.first;
      _undoStack.add(
        ExcelUndoEntry(
          filePath: filePath,
          sheetName: resolvedSheet,
          rowIndex: targetRow,
          colIndex: columnLetterToIndex(firstEntry.key),
          previousValue: '',
          newValue: firstEntry.value,
        ),
      );
      _redoStack.clear();
    }
    return targetRow;
  }

  /// Writes a single value into a matched key row (if [matchByKey] is true and
  /// found) or appends a new row cleanly.
  Future<int> writeCellByKeyOrAppend({
    required String filePath,
    required String sheetName,
    required String rowKey,
    String rowLabel = '',
    required String targetColumnLetter,
    required String value,
    required ColumnValueType valueType,
    String keyColumnLetter = 'A',
    String? labelColumnLetter,
    bool matchByKey = true,
    int? fallbackRowIndex,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw FileSystemException('Workbook file not found', filePath);
    }
    final bytes = await file.readAsBytes();
    final workbook = Excel.decodeBytes(bytes);
    final resolvedSheet = workbook.tables.containsKey(sheetName)
        ? sheetName
        : (workbook.tables.keys.isNotEmpty
            ? workbook.tables.keys.first
            : sheetName);
    final sheet = workbook[resolvedSheet];

    final allRows = sheet.rows
        .map((row) => row.map((c) => _cellToString(c?.value)).toList())
        .toList();
    final headerRowIdx = allRows.isEmpty ? 0 : _detectHeaderRowIndex(allRows);
    final keyCol = columnLetterToIndex(keyColumnLetter);
    final targetCol = columnLetterToIndex(targetColumnLetter);

    int? targetRow;
    if (matchByKey && rowKey.trim().isNotEmpty) {
      targetRow = _findRowForKey(
        sheet,
        keyCol,
        rowKey,
        startRow: headerRowIdx + 1,
      );
    }
    if (targetRow == null && fallbackRowIndex != null && fallbackRowIndex > headerRowIdx) {
      targetRow = fallbackRowIndex;
    }
    if (targetRow == null) {
      targetRow = sheet.maxRows;
      if (rowKey.trim().isNotEmpty && keyCol != targetCol) {
        sheet.updateCell(
          CellIndex.indexByColumnRow(columnIndex: keyCol, rowIndex: targetRow),
          TextCellValue(rowKey.trim()),
        );
      }
      if (rowLabel.trim().isNotEmpty && labelColumnLetter != null) {
        final labelCol = columnLetterToIndex(labelColumnLetter);
        if (labelCol != targetCol && labelCol != keyCol) {
          sheet.updateCell(
            CellIndex.indexByColumnRow(columnIndex: labelCol, rowIndex: targetRow),
            TextCellValue(rowLabel.trim()),
          );
        }
      }
    }

    final existingCell = sheet.cell(
      CellIndex.indexByColumnRow(columnIndex: targetCol, rowIndex: targetRow),
    );
    final prevVal = _cellToString(existingCell.value);

    sheet.updateCell(
      CellIndex.indexByColumnRow(columnIndex: targetCol, rowIndex: targetRow),
      _toCellValue(value, valueType),
    );

    final outBytes = workbook.save();
    if (outBytes != null) {
      await file.writeAsBytes(outBytes, flush: true);
    }

    _undoStack.add(
      ExcelUndoEntry(
        filePath: filePath,
        sheetName: resolvedSheet,
        rowIndex: targetRow,
        colIndex: targetCol,
        previousValue: prevVal,
        newValue: value,
      ),
    );
    _redoStack.clear();
    return targetRow;
  }

  /// Writes all mapped table rows into Excel (appending new rows or matching
  /// existing rows by [keySourceColumnIndex] when [matchExistingByKey] is true).
  Future<int> writeTableRows({
    required String filePath,
    required String sheetName,
    required List<List<String>> tableRows,
    required Map<int, ColumnRule> columnMapping,
    int? keySourceColumnIndex,
    String? keyExcelColumnLetter,
    bool matchExistingByKey = false,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw FileSystemException('Workbook file not found', filePath);
    }
    final bytes = await file.readAsBytes();
    final workbook = Excel.decodeBytes(bytes);
    final resolvedSheet = workbook.tables.containsKey(sheetName)
        ? sheetName
        : (workbook.tables.keys.isNotEmpty
            ? workbook.tables.keys.first
            : sheetName);
    final sheet = workbook[resolvedSheet];

    // If sheet has no rows at all, seed header row from columnMapping headers.
    if (sheet.rows.isEmpty && columnMapping.isNotEmpty) {
      for (final rule in columnMapping.values) {
        final colIdx = columnLetterToIndex(rule.excelColumnLetter);
        sheet.updateCell(
          CellIndex.indexByColumnRow(columnIndex: colIdx, rowIndex: 0),
          TextCellValue(rule.headerName),
        );
      }
    }

    final allRows = sheet.rows
        .map((row) => row.map((c) => _cellToString(c?.value)).toList())
        .toList();
    final headerRowIdx = allRows.isEmpty ? 0 : _detectHeaderRowIndex(allRows);
    final headers =
        headerRowIdx < allRows.length ? allRows[headerRowIdx] : const <String>[];
    final dataRows = headerRowIdx + 1 < allRows.length
        ? allRows.sublist(headerRowIdx + 1)
        : const <List<String>>[];

    final keyExcelCol = keyExcelColumnLetter != null
        ? columnLetterToIndex(keyExcelColumnLetter)
        : _guessKeyColumn(headers, dataRows: dataRows);

    var written = 0;
    for (final row in tableRows) {
      if (row.every((c) => c.trim().isEmpty)) continue;
      final hasMappedValue = columnMapping.keys.any(
        (idx) => idx < row.length && row[idx].trim().isNotEmpty,
      );
      if (!hasMappedValue) continue;

      int? targetRow;
      if (matchExistingByKey &&
          keySourceColumnIndex != null &&
          keySourceColumnIndex < row.length) {
        final key = row[keySourceColumnIndex].trim();
        if (key.isNotEmpty) {
          targetRow = _findRowForKey(
            sheet,
            keyExcelCol,
            key,
            startRow: headerRowIdx + 1,
          );
        }
      }
      targetRow ??= sheet.maxRows;

      for (final entry in columnMapping.entries) {
        final srcIdx = entry.key;
        if (srcIdx >= row.length) continue;
        final cellText = row[srcIdx].trim();
        if (cellText.isEmpty) continue;
        final rule = entry.value;
        final colIdx = columnLetterToIndex(rule.excelColumnLetter);
        sheet.updateCell(
          CellIndex.indexByColumnRow(columnIndex: colIdx, rowIndex: targetRow),
          _toCellValue(cellText, rule.valueType),
        );
      }
      written++;
    }

    final outBytes = workbook.save();
    if (outBytes != null) {
      await file.writeAsBytes(outBytes, flush: true);
    }
    return written;
  }

  Future<ExcelUndoEntry?> undoLastWrite() async {
    if (_undoStack.isEmpty) return null;
    final entry = _undoStack.removeLast();
    await _applyRawCell(
      filePath: entry.filePath,
      sheetName: entry.sheetName,
      rowIndex: entry.rowIndex,
      colIndex: entry.colIndex,
      value: entry.previousValue,
    );
    _redoStack.add(entry);
    return entry;
  }

  Future<ExcelUndoEntry?> redoLastWrite() async {
    if (_redoStack.isEmpty) return null;
    final entry = _redoStack.removeLast();
    await _applyRawCell(
      filePath: entry.filePath,
      sheetName: entry.sheetName,
      rowIndex: entry.rowIndex,
      colIndex: entry.colIndex,
      value: entry.newValue,
    );
    _undoStack.add(entry);
    return entry;
  }

  Future<void> _applyRawCell({
    required String filePath,
    required String sheetName,
    required int rowIndex,
    required int colIndex,
    required String value,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) return;
    final workbook = Excel.decodeBytes(await file.readAsBytes());
    final sheet = workbook[sheetName];
    sheet.updateCell(
      CellIndex.indexByColumnRow(columnIndex: colIndex, rowIndex: rowIndex),
      _toCellValue(value, ColumnValueType.text),
    );
    final out = workbook.save();
    if (out != null) {
      await file.writeAsBytes(out, flush: true);
    }
  }

  /// Exports scanned results to a clean RFC-4180 CSV file.
  Future<String> exportResultsToCsv({
    required String sessionTitle,
    required List<ScanResult> results,
  }) async {
    final dir = await _documentsDirectoryProvider();
    final exportDir = Directory(p.join(dir.path, 'exports'));
    if (!await exportDir.exists()) {
      await exportDir.create(recursive: true);
    }
    final safeName = sessionTitle.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final csvPath = p.join(
      exportDir.path,
      '${safeName}_${DateTime.now().millisecondsSinceEpoch}.csv',
    );

    final rows = <List<dynamic>>[
      [
        'ID / Key',
        'Label / Item',
        'Value',
        'Confidence',
        'Excel Column',
        'Excel Row',
        'Scanned At',
      ],
      ...results.map(
        (r) => [
          r.rowKey,
          r.rowLabel,
          r.confirmedValue,
          '${(r.overallConfidence * 100).round()}%',
          r.targetColumn,
          r.excelRowIndex ?? '-',
          r.scannedAt.toIso8601String(),
        ],
      ),
    ];

    final csvString = const ListToCsvConverter().convert(rows);
    await File(csvPath).writeAsString(csvString, flush: true);
    return csvPath;
  }

  int? _findRowForKey(
    Sheet sheet,
    int keyCol,
    String key, {
    int startRow = 1,
  }) {
    final target = key.trim().toUpperCase();
    for (var r = startRow; r < sheet.rows.length; r++) {
      final row = sheet.rows[r];
      if (keyCol < row.length) {
        final cellText = _cellToString(row[keyCol]?.value).trim().toUpperCase();
        if (cellText == target) return r;
      }
    }
    return null;
  }

  List<List<String>> _parseCsvRows(String csvContent) {
    final cleaned = csvContent
        .replaceFirst('\uFEFF', '')
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n');
    if (cleaned.trim().isEmpty) return const [];

    var rows = const CsvToListConverter(eol: '\n').convert(cleaned);
    if (rows.isNotEmpty && rows.first.length == 1) {
      final firstLine = cleaned.split('\n').first;
      if (firstLine.contains(';')) {
        rows = const CsvToListConverter(
          eol: '\n',
          fieldDelimiter: ';',
        ).convert(cleaned);
      } else if (firstLine.contains('\t')) {
        rows = const CsvToListConverter(
          eol: '\n',
          fieldDelimiter: '\t',
        ).convert(cleaned);
      }
    }

    return rows
        .map((r) => r.map((c) => c.toString().trim()).toList())
        .where((r) => r.any((c) => c.isNotEmpty))
        .toList();
  }

  int _detectHeaderRowIndex(List<List<String>> rows) {
    if (rows.isEmpty) return 0;
    final limit = rows.length < 10 ? rows.length : 10;
    var bestIdx = 0;
    var bestScore = -1;

    for (var r = 0; r < limit; r++) {
      final row = rows[r];
      final nonEmpty = row.where((c) => c.trim().isNotEmpty).toList();
      if (nonEmpty.isEmpty) continue;

      var score = 0;
      for (final cell in nonEmpty) {
        final l = cell.trim().toLowerCase();
        if (_isStrongKeyHeader(l)) {
          score += 4;
        } else if (l.contains('name') ||
            l.contains('item') ||
            l.contains('desc') ||
            l.contains('title')) {
          score += 3;
        } else if (l.contains('amount') ||
            l.contains('price') ||
            l.contains('total') ||
            l.contains('value') ||
            l.contains('qty') ||
            l.contains('date') ||
            l.contains('note')) {
          score += 2;
        } else if (l == 's.no' || l == 'sno' || l == 'sl.no' || l == '#') {
          score += 1;
        }
      }

      if (score > bestScore) {
        bestScore = score;
        bestIdx = r;
      }
    }

    if (bestScore >= 2) return bestIdx;
    final firstNonEmpty = rows.indexWhere(
      (r) => r.any((c) => c.trim().isNotEmpty),
    );
    return firstNonEmpty == -1 ? 0 : firstNonEmpty;
  }

  bool _isStrongKeyHeader(String lower) {
    return lower == 'id' ||
        lower.endsWith(' id') ||
        lower.contains('code') ||
        lower.contains('sku') ||
        lower.contains('inv') ||
        lower.contains('bill') ||
        lower.contains('ref') ||
        lower.contains('reg') ||
        lower.contains('roll') ||
        lower.contains('key');
  }

  int _guessKeyColumn(
    List<String> headers, {
    List<List<String>> dataRows = const [],
  }) {
    final strongIdx = headers.indexWhere(
      (h) => _isStrongKeyHeader(h.trim().toLowerCase()),
    );
    if (strongIdx != -1) return strongIdx;

    if (dataRows.isNotEmpty && headers.isNotEmpty) {
      final codePattern = RegExp(r'^[A-Z0-9-]{3,18}$');
      final sampleCount = dataRows.length < 8 ? dataRows.length : 8;
      var bestCol = -1;
      var bestHits = 0;
      for (var c = 0; c < headers.length; c++) {
        var hits = 0;
        for (var r = 0; r < sampleCount; r++) {
          if (c >= dataRows[r].length) continue;
          final val = dataRows[r][c].trim().toUpperCase();
          if (codePattern.hasMatch(val) && RegExp(r'\d').hasMatch(val)) {
            hits++;
          }
        }
        if (hits > bestHits) {
          bestHits = hits;
          bestCol = c;
        }
      }
      if (bestCol != -1 && bestHits >= 1) return bestCol;
    }

    return 0;
  }

  int _guessLabelColumn(List<String> headers, int keyColIdx) {
    final idx = headers.indexWhere((h) {
      final l = h.trim().toLowerCase();
      return l.contains('name') ||
          l.contains('item') ||
          l.contains('desc') ||
          l.contains('title');
    });
    if (idx != -1 && idx != keyColIdx) return idx;
    for (var i = 0; i < headers.length; i++) {
      if (i == keyColIdx) continue;
      final l = headers[i].trim().toLowerCase();
      if (l == 's.no' || l == 'sno' || l == 'sl.no' || l == '#') continue;
      return i;
    }
    if (headers.length > 1) return keyColIdx == 0 ? 1 : 0;
    return 0;
  }

  int? _guessTargetColumn(List<String> headers, int keyColIdx, int labelColIdx) {
    final idx = headers.indexWhere((h) {
      final l = h.trim().toLowerCase();
      return l.contains('amount') ||
          l.contains('value') ||
          l.contains('total') ||
          l.contains('price') ||
          l.contains('qty') ||
          l.contains('count');
    });
    if (idx != -1 && idx != keyColIdx && idx != labelColIdx) return idx;
    for (var i = 0; i < headers.length; i++) {
      if (i != keyColIdx && i != labelColIdx) return i;
    }
    return null;
  }

  CellValue _toCellValue(String raw, ColumnValueType type) {
    final trimmed = raw.trim();
    if (type == ColumnValueType.number) {
      final asInt = int.tryParse(trimmed);
      if (asInt != null) return IntCellValue(asInt);
      final asDouble = double.tryParse(trimmed);
      if (asDouble != null) return DoubleCellValue(asDouble);
    }
    return TextCellValue(trimmed);
  }

  String _cellToString(CellValue? value) {
    return switch (value) {
      TextCellValue() => value.value.toString(),
      IntCellValue() => value.value.toString(),
      DoubleCellValue() => (value.value.isFinite &&
              value.value == value.value.roundToDouble())
          ? value.value.toInt().toString()
          : value.value.toString(),
      BoolCellValue() => value.value.toString(),
      DateCellValue() =>
        '${value.day.toString().padLeft(2, '0')}-${value.month.toString().padLeft(2, '0')}-${value.year}',
      DateTimeCellValue() =>
        '${value.day.toString().padLeft(2, '0')}-${value.month.toString().padLeft(2, '0')}-${value.year}',
      TimeCellValue() => value.toString(),
      FormulaCellValue() => value.formula,
      _ => value?.toString() ?? '',
    };
  }
}
