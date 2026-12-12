import 'dart:io';
import 'dart:typed_data';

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

  const ExcelWorkbookPreview({
    required this.filePath,
    required this.fileName,
    required this.sheetNames,
    required this.activeSheet,
    required this.headers,
    required this.sampleRows,
    required this.registerToRowIndex,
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

  /// Creates a real sample college marks workbook on disk if none was picked yet.
  Future<String> createSampleCollegeWorkbook({
    required List<Student> students,
    String fileName = 'CS301_EndSem_Marks.xlsx',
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
        const IntCellValue(22),
        TextCellValue(''),
        TextCellValue('P'),
      ]);
    }

    final bytes = workbook.save();
    if (bytes != null) {
      await file.writeAsBytes(bytes, flush: true);
    }
    return outPath;
  }

  /// Reads an .xlsx file from bytes or path and builds header + register-row preview.
  Future<ExcelWorkbookPreview> inspectWorkbook(
    String filePath, {
    String? preferredSheet,
  }) async {
    final bytes = await File(filePath).readAsBytes();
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
    final activeSheet = (preferredSheet != null && sheets.contains(preferredSheet))
        ? preferredSheet
        : (sheets.isNotEmpty ? sheets.first : 'Marks');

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

    final headerRow = sheet.rows.first;
    final headers = headerRow
        .map((cell) => _cellToString(cell?.value))
        .toList();

    final regColIdx = _guessRegisterColumn(headers);
    final regToRow = <String, int>{};
    final sampleRows = <List<String>>[];

    for (var r = 1; r < sheet.rows.length; r++) {
      final row = sheet.rows[r];
      final strRow = row.map((c) => _cellToString(c?.value)).toList();
      if (r <= 15) {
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
        : (sheets.isNotEmpty ? sheets.first : null);
    if (activeSheet == null) return const [];

    final sheet = workbook.tables[activeSheet];
    if (sheet == null || sheet.rows.length <= 1) return const [];

    final headers =
        sheet.rows.first.map((cell) => _cellToString(cell?.value)).toList();
    final regColIdx = _guessRegisterColumn(headers);
    final nameColIdx = _guessNameColumn(headers, regColIdx);

    final students = <Student>[];
    for (var r = 1; r < sheet.rows.length; r++) {
      final row = sheet.rows[r];
      if (regColIdx >= row.length) continue;
      final reg = _cellToString(row[regColIdx]?.value).trim().toUpperCase();
      if (reg.isEmpty) continue;
      final name = nameColIdx < row.length
          ? _cellToString(row[nameColIdx]?.value).trim()
          : '';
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
    final rows = const CsvToListConverter(eol: '\n').convert(
      csvContent.replaceAll('\r\n', '\n'),
    );
    if (rows.length <= 1) return const [];

    final headers = rows.first.map((c) => c.toString().trim()).toList();
    final regColIdx = _guessRegisterColumn(headers);
    final nameColIdx = _guessNameColumn(headers, regColIdx);

    final students = <Student>[];
    for (var r = 1; r < rows.length; r++) {
      final row = rows[r];
      if (regColIdx >= row.length) continue;
      final reg = row[regColIdx].toString().trim().toUpperCase();
      if (reg.isEmpty) continue;
      final name =
          nameColIdx < row.length ? row[nameColIdx].toString().trim() : '';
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
    final idx = headers.indexWhere((h) => h.toLowerCase().contains('name'));
    if (idx != -1) return idx;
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
    String registerColumnLetter = 'A',
    int? fallbackRowIndex,
  }) async {
    final file = File(filePath);
    final bytes = await file.readAsBytes();
    final workbook = Excel.decodeBytes(bytes);
    final sheet = workbook[sheetName];

    final regCol = columnLetterToIndex(registerColumnLetter);
    final targetCol = columnLetterToIndex(targetColumnLetter);

    var targetRow = _findRowForRegister(sheet, regCol, registerNumber);
    if (targetRow == null) {
      if (fallbackRowIndex != null && fallbackRowIndex > 0) {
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
        sheetName: sheetName,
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
    String registerExcelColumnLetter = 'A',
  }) async {
    final file = File(filePath);
    final bytes = await file.readAsBytes();
    final workbook = Excel.decodeBytes(bytes);
    final sheet = workbook[sheetName];
    final regExcelCol = columnLetterToIndex(registerExcelColumnLetter);

    var written = 0;
    for (final row in tableRows) {
      int? targetRow;
      if (registerSourceColumnIndex != null &&
          registerSourceColumnIndex < row.length) {
        final reg = row[registerSourceColumnIndex].trim();
        if (reg.isNotEmpty) {
          targetRow = _findRowForRegister(sheet, regExcelCol, reg);
        }
      }
      targetRow ??= sheet.maxRows;

      for (final entry in columnMapping.entries) {
        final srcIdx = entry.key;
        if (srcIdx >= row.length) continue;
        final rule = entry.value;
        final colIdx = columnLetterToIndex(rule.excelColumnLetter);
        sheet.updateCell(
          CellIndex.indexByColumnRow(columnIndex: colIdx, rowIndex: targetRow),
          _toCellValue(row[srcIdx], rule.valueType),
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

  int? _findRowForRegister(Sheet sheet, int regCol, String registerNumber) {
    final target = registerNumber.trim().toUpperCase();
    for (var r = 1; r < sheet.rows.length; r++) {
      final row = sheet.rows[r];
      if (regCol < row.length) {
        final cellText = _cellToString(row[regCol]?.value).trim().toUpperCase();
        if (cellText == target) return r;
      }
    }
    return null;
  }

  int _guessRegisterColumn(List<String> headers) {
    final idx = headers.indexWhere((h) {
      final l = h.toLowerCase();
      return l.contains('reg') || l.contains('roll') || l.contains('id');
    });
    return idx == -1 ? 0 : idx;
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
      TextCellValue() => value.value.text ?? '',
      IntCellValue() => value.value.toString(),
      DoubleCellValue() => value.value.toString(),
      BoolCellValue() => value.value.toString(),
      DateCellValue() =>
        '${value.day.toString().padLeft(2, '0')}-${value.month.toString().padLeft(2, '0')}-${value.year}',
      _ => value?.toString() ?? '',
    };
  }
}
