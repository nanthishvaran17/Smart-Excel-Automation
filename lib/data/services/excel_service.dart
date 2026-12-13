import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:csv/csv.dart';
import 'package:excel/excel.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../domain/entities/academic.dart';
import '../../domain/entities/scanning.dart';
import '../../domain/entities/templates.dart';

class ExcelWorkbookPreview {
  final String filePath;
  final String fileName;
  final List<String> sheetNames;
  final String activeSheet;
  final List<String> headers;
  final List<List<String>> sampleRows;
  final Map<String, int> registerToRowIndex;
  final int headerRowIndex;
  final String registerColumnLetter;
  final String studentNameColumnLetter;
  final String? suggestedMarkColumnLetter;
  final int totalDataRows;

  const ExcelWorkbookPreview({
    required this.filePath,
    required this.fileName,
    required this.sheetNames,
    required this.activeSheet,
    required this.headers,
    required this.sampleRows,
    required this.registerToRowIndex,
    this.headerRowIndex = 0,
    this.registerColumnLetter = 'A',
    this.studentNameColumnLetter = 'B',
    this.suggestedMarkColumnLetter,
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

/// Manages real .xlsx read/write, college template auto-mapping, register-number
/// row matching, undo/redo stacks, and CSV export.
class ExcelService {
  final Future<Directory> Function() _documentsDirectoryProvider;
  final List<ExcelUndoEntry> _undoStack = [];
  final List<ExcelUndoEntry> _redoStack = [];

  ExcelService({Future<Directory> Function()? documentsDirectoryProvider})
      : _documentsDirectoryProvider =
            documentsDirectoryProvider ?? getApplicationDocumentsDirectory;

  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;

  /// Converts 1-based or A..Z column letters to 0-based column index.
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

  /// Creates a single clean sample college marks workbook on disk if none was picked yet.
  Future<String> createSampleCollegeWorkbook({
    required List<Student> students,
    String fileName = 'Sample_Mark_Sheet.xlsx',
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

    final workbook = Excel.createExcel();
    const sheetName = 'Marks';
    final defaultSheet = workbook.getDefaultSheet();
    if (defaultSheet != null && defaultSheet != sheetName) {
      workbook.rename(defaultSheet, sheetName);
    }
    final sheet = workbook[sheetName];

    sheet.appendRow([
      TextCellValue('Register No'),
      TextCellValue('Student Name'),
      TextCellValue('External Mark (100)'),
      TextCellValue('Internal (25)'),
      TextCellValue('Grade'),
      TextCellValue('Attendance'),
    ]);

    for (final s in students) {
      sheet.appendRow([
        TextCellValue(s.registerNumber),
        TextCellValue(s.name),
        TextCellValue(''),
        TextCellValue(''),
        TextCellValue(''),
        TextCellValue(''),
      ]);
    }

    final bytes = workbook.save();
    if (bytes != null) {
      await file.writeAsBytes(bytes, flush: true);
    }
    return outPath;
  }

  /// Persists a user-picked `.xlsx` or `.csv` workbook into the app's permanent
  /// `excel_sheets` directory (converting `.csv` to `.xlsx`) so Android cache
  /// cleanup never deletes active mark sheets, and validates readability.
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

    // Detect legacy binary .xls (OLE2 compound file: D0 CF 11 E0 A1 B1 1A E1)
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
    final safeBase = baseName.isEmpty ? 'Uploaded_Mark_Sheet' : baseName;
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
      const sheetName = 'Marks';
      final defaultSheet = workbook.getDefaultSheet();
      if (defaultSheet != null && defaultSheet != sheetName) {
        workbook.rename(defaultSheet, sheetName);
      }
      final sheet = workbook[sheetName];
      for (final row in rows) {
        sheet.appendRow(
          row.map((cell) => TextCellValue(cell)).toList(),
        );
      }
      final outBytes = workbook.save();
      if (outBytes == null || outBytes.isEmpty) {
        throw const FormatException('Failed to convert CSV into .xlsx workbook.');
      }
      await File(outPath).writeAsBytes(outBytes, flush: true);
      return outPath;
    }

    // Validate .xlsx structure before saving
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

  /// Reads an .xlsx file from bytes or path and builds header + register-row preview.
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
      activeSheet = 'Marks';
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
        registerToRowIndex: const {},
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
    final regColIdx = _guessRegisterColumn(headers, dataRows: dataRows);
    final nameColIdx = _guessNameColumn(headers, regColIdx);
    final markColIdx = _guessMarkColumn(headers, regColIdx, nameColIdx);
    final regToRow = <String, int>{};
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
      if (regColIdx < strRow.length) {
        final reg = strRow[regColIdx].trim().toUpperCase();
        if (reg.isNotEmpty) {
          regToRow[reg] = r;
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
      registerToRowIndex: regToRow,
      headerRowIndex: headerRowIdx,
      registerColumnLetter: indexToColumnLetter(regColIdx),
      studentNameColumnLetter: indexToColumnLetter(nameColIdx),
      suggestedMarkColumnLetter:
          markColIdx != null ? indexToColumnLetter(markColIdx) : null,
      totalDataRows: totalDataRows,
    );
  }

  /// Auto-maps any college Excel headers to Register No, Student Name, and Mark columns.
  ExcelMapping autoMapHeaders({
    required String mappingId,
    required String filePath,
    required String sheetName,
    required List<String> headers,
  }) {
    final regIdx = _guessRegisterColumn(headers);
    var nameIdx = headers.indexWhere(
      (h) => h.toLowerCase().contains('name'),
    );
    if (nameIdx == -1) nameIdx = headers.length > 1 ? 1 : 0;

    final colMap = <int, ColumnRule>{};
    for (var i = 0; i < headers.length; i++) {
      final h = headers[i];
      final lower = h.toLowerCase();
      final letter = indexToColumnLetter(i);
      ColumnValueType type = ColumnValueType.text;
      if (i == regIdx || lower.contains('reg') || lower.contains('roll')) {
        type = ColumnValueType.registerNo;
      } else if (lower.contains('mark') ||
          lower.contains('score') ||
          lower.contains('total') ||
          lower.contains('ext') ||
          lower.contains('int')) {
        type = ColumnValueType.number;
      } else if (lower.contains('grade')) {
        type = ColumnValueType.grade;
      } else if (lower.contains('date')) {
        type = ColumnValueType.date;
      } else if (lower.contains('att') || lower.contains('status')) {
        type = ColumnValueType.attendance;
      }
      colMap[i] = ColumnRule(
        excelColumnLetter: letter,
        headerName: h.isEmpty ? 'Column $letter' : h,
        valueType: type,
        minNumeric: type == ColumnValueType.number ? 0 : null,
        maxNumeric: type == ColumnValueType.number ? 100 : null,
      );
    }

    return ExcelMapping(
      id: mappingId,
      filePath: filePath,
      sheetName: sheetName,
      registerNoColumn: indexToColumnLetter(regIdx),
      studentNameColumn: indexToColumnLetter(nameIdx),
      detectedColumnToExcel: colMap,
    );
  }

  /// Extracts student roster entries (Register No, Name, Excel row index)
  /// from an `.xlsx` file on disk.
  Future<List<Student>> extractStudentsFromWorkbook(
    String filePath, {
    String? preferredSheet,
    String department = 'Computer Science',
    int semester = 3,
  }) async {
    final bytes = await File(filePath).readAsBytes();
    return extractStudentsFromBytes(
      bytes: bytes,
      preferredSheet: preferredSheet,
      department: department,
      semester: semester,
    );
  }

  /// Extracts student roster entries from decoded `.xlsx` bytes.
  List<Student> extractStudentsFromBytes({
    required Uint8List bytes,
    String? preferredSheet,
    String department = 'Computer Science',
    int semester = 3,
  }) {
    final workbook = Excel.decodeBytes(bytes);
    final sheets = workbook.tables.keys.toList();
    final activeSheet = (preferredSheet != null && sheets.contains(preferredSheet))
        ? preferredSheet
        : (sheets.isNotEmpty
            ? sheets.firstWhere(
                (name) => (workbook.tables[name]?.rows.length ?? 0) > 1,
                orElse: () => sheets.first,
              )
            : null);
    if (activeSheet == null) return const [];

    final sheet = workbook.tables[activeSheet];
    if (sheet == null || sheet.rows.length <= 1) return const [];

    final allRows = sheet.rows
        .map((row) => row.map((c) => _cellToString(c?.value)).toList())
        .toList();
    final headerRowIdx = _detectHeaderRowIndex(allRows);
    if (headerRowIdx + 1 >= allRows.length) return const [];

    final headers = allRows[headerRowIdx];
    final dataRows = allRows.sublist(headerRowIdx + 1);
    final regColIdx = _guessRegisterColumn(headers, dataRows: dataRows);
    final nameColIdx = _guessNameColumn(headers, regColIdx);

    final students = <Student>[];
    for (var r = headerRowIdx + 1; r < allRows.length; r++) {
      final row = allRows[r];
      if (regColIdx >= row.length) continue;
      final reg = row[regColIdx].trim().toUpperCase();
      if (reg.isEmpty || _looksLikeHeaderText(reg)) continue;
      final name = nameColIdx < row.length ? row[nameColIdx].trim() : '';
      students.add(
        Student(
          id: 'STU-$reg',
          registerNumber: reg,
          name: name.isEmpty ? 'Student $reg' : name,
          department: department,
          semester: semester,
          excelRowIndex: r,
        ),
      );
    }
    return students;
  }

  /// Extracts student roster entries from a `.csv` file content string.
  List<Student> extractStudentsFromCsv(
    String csvContent, {
    String department = 'Computer Science',
    int semester = 3,
  }) {
    final rows = _parseCsvRows(csvContent);
    if (rows.length <= 1) return const [];

    final headerRowIdx = _detectHeaderRowIndex(rows);
    if (headerRowIdx + 1 >= rows.length) return const [];

    final headers = rows[headerRowIdx];
    final dataRows = rows.sublist(headerRowIdx + 1);
    final regColIdx = _guessRegisterColumn(headers, dataRows: dataRows);
    final nameColIdx = _guessNameColumn(headers, regColIdx);

    final students = <Student>[];
    for (var r = headerRowIdx + 1; r < rows.length; r++) {
      final row = rows[r];
      if (regColIdx >= row.length) continue;
      final reg = row[regColIdx].trim().toUpperCase();
      if (reg.isEmpty || _looksLikeHeaderText(reg)) continue;
      final name = nameColIdx < row.length ? row[nameColIdx].trim() : '';
      students.add(
        Student(
          id: 'STU-$reg',
          registerNumber: reg,
          name: name.isEmpty ? 'Student $reg' : name,
          department: department,
          semester: semester,
          excelRowIndex: r,
        ),
      );
    }
    return students;
  }

  int _guessNameColumn(List<String> headers, int regColIdx) {
    final idx = headers.indexWhere((h) {
      final l = h.trim().toLowerCase();
      return l.contains('name') || l.contains('student') || l.contains('candidate');
    });
    if (idx != -1 && idx != regColIdx) return idx;
    for (var i = 0; i < headers.length; i++) {
      if (i == regColIdx) continue;
      final l = headers[i].trim().toLowerCase();
      if (l == 's.no' || l == 'sno' || l == 'sl.no' || l == '#') continue;
      return i;
    }
    if (headers.length > 1) return regColIdx == 0 ? 1 : 0;
    return 0;
  }

  /// Writes a single validated cell value into the matched student row & column
  /// and records an undo snapshot.
  Future<int> writeCellByRegisterNumber({
    required String filePath,
    required String sheetName,
    required String registerNumber,
    required String targetColumnLetter,
    required String value,
    required ColumnValueType valueType,
    String? registerColumnLetter,
    int? fallbackRowIndex,
  }) async {
    final cleanReg = registerNumber.trim();
    if (cleanReg.isEmpty) {
      throw ArgumentError('Register number cannot be empty when writing to Excel.');
    }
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
    final headers =
        headerRowIdx < allRows.length ? allRows[headerRowIdx] : const <String>[];
    final dataRows = headerRowIdx + 1 < allRows.length
        ? allRows.sublist(headerRowIdx + 1)
        : const <List<String>>[];

    final regCol = registerColumnLetter != null
        ? columnLetterToIndex(registerColumnLetter)
        : _guessRegisterColumn(headers, dataRows: dataRows);
    final targetCol = columnLetterToIndex(targetColumnLetter);

    var targetRow = _findRowForRegister(
      sheet,
      regCol,
      registerNumber,
      startRow: headerRowIdx + 1,
    );
    if (targetRow == null) {
      if (fallbackRowIndex != null && fallbackRowIndex > headerRowIdx) {
        targetRow = fallbackRowIndex;
      } else {
        targetRow = sheet.maxRows;
        sheet.updateCell(
          CellIndex.indexByColumnRow(columnIndex: regCol, rowIndex: targetRow),
          TextCellValue(registerNumber),
        );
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

  /// Writes all mapped rows from Table Mode in one batch operation.
  Future<int> writeTableRows({
    required String filePath,
    required String sheetName,
    required List<List<String>> tableRows,
    required Map<int, ColumnRule> columnMapping,
    int? registerSourceColumnIndex,
    String? registerExcelColumnLetter,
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
    final headers =
        headerRowIdx < allRows.length ? allRows[headerRowIdx] : const <String>[];
    final dataRows = headerRowIdx + 1 < allRows.length
        ? allRows.sublist(headerRowIdx + 1)
        : const <List<String>>[];

    final regExcelCol = registerExcelColumnLetter != null
        ? columnLetterToIndex(registerExcelColumnLetter)
        : _guessRegisterColumn(headers, dataRows: dataRows);

    var written = 0;
    for (final row in tableRows) {
      if (row.every((c) => c.trim().isEmpty)) continue;
      final hasMappedValue = columnMapping.keys.any(
        (idx) => idx < row.length && row[idx].trim().isNotEmpty,
      );
      if (!hasMappedValue) continue;

      int? targetRow;
      if (registerSourceColumnIndex != null &&
          registerSourceColumnIndex < row.length) {
        final reg = row[registerSourceColumnIndex].trim();
        if (reg.isNotEmpty) {
          targetRow = _findRowForRegister(
            sheet,
            regExcelCol,
            reg,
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

  /// Exports scan results to a clean RFC-4180 CSV file.
  Future<String> exportResultsToCsv({
    required String sessionTitle,
    required List<ScanResult> results,
  }) async {
    final dir = await getApplicationDocumentsDirectory();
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
        'Register No',
        'Student Name',
        'Confirmed Value',
        'Status',
        'Confidence',
        'Excel Column',
        'Excel Row',
        'Scanned At',
      ],
      ...results.map(
        (r) => [
          r.registerNumber,
          r.studentName,
          r.confirmedValue,
          r.specialStatus.name.toUpperCase(),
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

  /// Exports scan results in University ERP JSON format with SHA-256 integrity checksum.
  Future<String> exportResultsToUniversityErpJson({
    required InstitutionConfig institution,
    required ScanSession session,
    required List<ScanResult> results,
    Directory? overrideDirectory,
  }) async {
    final dir = overrideDirectory ?? await _documentsDirectoryProvider();
    final exportDir = Directory(p.join(dir.path, 'exports'));
    if (!await exportDir.exists()) {
      await exportDir.create(recursive: true);
    }
    final safeName = session.subjectId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final outPath = p.join(
      exportDir.path,
      '${safeName}_ERP_${DateTime.now().millisecondsSinceEpoch}.json',
    );

    final records = results
        .map(
          (r) => {
            'registerNumber': r.registerNumber,
            'studentName': r.studentName,
            'markOrValue': r.confirmedValue,
            'specialStatus': r.specialStatus.code,
            'targetColumn': r.targetColumn,
            'confidence': double.parse(r.overallConfidence.toStringAsFixed(2)),
            'scannedAt': r.scannedAt.toIso8601String(),
          },
        )
        .toList();

    final canonical = jsonEncode({
      'institutionCode': institution.code,
      'sessionId': session.id,
      'records': records,
    });
    final checksum = sha256.convert(utf8.encode(canonical)).toString();

    final payload = {
      'schema': 'SmartMarkScan.UniversityERP.v1',
      'exportedAt': DateTime.now().toIso8601String(),
      'institution': institution.toJson(),
      'examination': {
        'sessionId': session.id,
        'title': session.title,
        'subjectId': session.subjectId,
        'subjectName': session.subjectName,
        'examId': session.examId,
        'examName': session.examName,
        'staffName': session.staffName,
      },
      'sha256Checksum': checksum,
      'totalRecords': records.length,
      'records': records,
    };

    await File(outPath).writeAsString(
      const JsonEncoder.withIndent('  ').convert(payload),
      flush: true,
    );
    return outPath;
  }

  /// Exports scan results in University ERP XML format for legacy COE portals.
  Future<String> exportResultsToUniversityErpXml({
    required InstitutionConfig institution,
    required ScanSession session,
    required List<ScanResult> results,
    Directory? overrideDirectory,
  }) async {
    final dir = overrideDirectory ?? await _documentsDirectoryProvider();
    final exportDir = Directory(p.join(dir.path, 'exports'));
    if (!await exportDir.exists()) {
      await exportDir.create(recursive: true);
    }
    final safeName = session.subjectId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final outPath = p.join(
      exportDir.path,
      '${safeName}_ERP_${DateTime.now().millisecondsSinceEpoch}.xml',
    );

    String esc(String v) => v
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;');

    final buf = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
      ..writeln('<UniversityErpMarkBatch schema="v1">')
      ..writeln(
        '  <Institution code="${esc(institution.code)}" name="${esc(institution.name)}" department="${esc(institution.department)}" />',
      )
      ..writeln(
        '  <Session id="${esc(session.id)}" subject="${esc(session.subjectName)}" exam="${esc(session.examName)}" column="${esc(session.targetColumn)}" />',
      )
      ..writeln('  <Students count="${results.length}">');

    for (final r in results) {
      buf.writeln(
        '    <Student registerNo="${esc(r.registerNumber)}" name="${esc(r.studentName)}" value="${esc(r.confirmedValue)}" status="${esc(r.specialStatus.code)}" confidence="${r.overallConfidence.toStringAsFixed(2)}" />',
      );
    }
    buf.writeln('  </Students>');
    buf.writeln('</UniversityErpMarkBatch>');

    await File(outPath).writeAsString(buf.toString(), flush: true);
    return outPath;
  }

  int? _findRowForRegister(
    Sheet sheet,
    int regCol,
    String registerNumber, {
    int startRow = 1,
  }) {
    final target = registerNumber.trim().toUpperCase();
    for (var r = startRow; r < sheet.rows.length; r++) {
      final row = sheet.rows[r];
      if (regCol < row.length) {
        final cellText = _cellToString(row[regCol]?.value).trim().toUpperCase();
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
    // Fallback for semicolon/tab-delimited CSV exports (common in European Excel)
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
        if (_isStrongRegisterHeader(l)) {
          score += 4;
        } else if (l.contains('name') || l.contains('student')) {
          score += 3;
        } else if (l.contains('mark') ||
            l.contains('score') ||
            l.contains('total') ||
            l.contains('grade') ||
            l.contains('ext') ||
            l.contains('int') ||
            l.contains('att')) {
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

  bool _isStrongRegisterHeader(String lower) {
    return lower.contains('reg') ||
        lower.contains('roll') ||
        lower.contains('usn') ||
        lower.contains('hall') ||
        lower.contains('ht no') ||
        lower.contains('htno') ||
        lower.contains('enroll') ||
        lower.contains('matric') ||
        lower.contains('admission');
  }

  bool _looksLikeHeaderText(String upperValue) {
    final l = upperValue.trim().toLowerCase();
    return l == 'register no' ||
        l == 'reg no' ||
        l == 'regno' ||
        l == 'roll no' ||
        l == 'rollno' ||
        l == 'student id' ||
        l == 'usn';
  }

  int _guessRegisterColumn(
    List<String> headers, {
    List<List<String>> dataRows = const [],
  }) {
    final strongIdx = headers.indexWhere(
      (h) => _isStrongRegisterHeader(h.trim().toLowerCase()),
    );
    if (strongIdx != -1) return strongIdx;

    final idIdx = headers.indexWhere((h) {
      final l = h.trim().toLowerCase();
      if (l.contains('email') || l.contains('subject') || l.contains('course')) {
        return false;
      }
      return l.contains('student id') || l == 'id' || l.endsWith(' id');
    });
    if (idIdx != -1) return idIdx;

    // Fallback: inspect sample rows for register-number-like alphanumeric codes
    if (dataRows.isNotEmpty && headers.isNotEmpty) {
      final regPattern = RegExp(r'^[A-Z0-9-]{5,18}$');
      final sampleCount = dataRows.length < 8 ? dataRows.length : 8;
      var bestCol = -1;
      var bestHits = 0;
      for (var c = 0; c < headers.length; c++) {
        var hits = 0;
        for (var r = 0; r < sampleCount; r++) {
          if (c >= dataRows[r].length) continue;
          final val = dataRows[r][c].trim().toUpperCase();
          if (regPattern.hasMatch(val) && RegExp(r'\d').hasMatch(val)) {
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

  int? _guessMarkColumn(List<String> headers, int regColIdx, int nameColIdx) {
    final idx = headers.indexWhere((h) {
      final l = h.trim().toLowerCase();
      return l.contains('mark') ||
          l.contains('score') ||
          l.contains('total') ||
          l.contains('ext') ||
          l.contains('int');
    });
    if (idx != -1 && idx != regColIdx && idx != nameColIdx) return idx;
    for (var i = 0; i < headers.length; i++) {
      if (i != regColIdx && i != nameColIdx) return i;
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
