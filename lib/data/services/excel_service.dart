import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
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
  final List<int> sampleRowSheetIndices;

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
    this.sampleRowSheetIndices = const [],
  });
}

class ExcelUndoEntry {
  final String filePath;
  final String sheetName;
  final int rowIndex;
  final int colIndex;
  final String previousValue;
  final String newValue;
  final List<ExcelUndoEntry> batchCells;

  const ExcelUndoEntry({
    required this.filePath,
    required this.sheetName,
    required this.rowIndex,
    required this.colIndex,
    required this.previousValue,
    required this.newValue,
    this.batchCells = const [],
  });
}

class ExcelHeaderColorPreset {
  final String name;
  final String bgHex;
  final String textHex;
  final bool isPlainWhite;

  const ExcelHeaderColorPreset({
    required this.name,
    required this.bgHex,
    required this.textHex,
    this.isPlainWhite = false,
  });

  static const List<ExcelHeaderColorPreset> presets = [
    ExcelHeaderColorPreset(
      name: 'Normal White',
      bgHex: '#FFFFFF',
      textHex: '#0F172A',
      isPlainWhite: true,
    ),
    ExcelHeaderColorPreset(
      name: 'Royal Blue',
      bgHex: '#1D4ED8',
      textHex: '#FFFFFF',
    ),
    ExcelHeaderColorPreset(
      name: 'Emerald Green',
      bgHex: '#059669',
      textHex: '#FFFFFF',
    ),
    ExcelHeaderColorPreset(
      name: 'Charcoal',
      bgHex: '#1E293B',
      textHex: '#FFFFFF',
    ),
    ExcelHeaderColorPreset(
      name: 'Maroon Red',
      bgHex: '#991B1B',
      textHex: '#FFFFFF',
    ),
    ExcelHeaderColorPreset(
      name: 'Deep Purple',
      bgHex: '#6D28D9',
      textHex: '#FFFFFF',
    ),
    ExcelHeaderColorPreset(
      name: 'Ocean Teal',
      bgHex: '#0F766E',
      textHex: '#FFFFFF',
    ),
    ExcelHeaderColorPreset(
      name: 'Soft Gray',
      bgHex: '#E2E8F0',
      textHex: '#0F172A',
    ),
  ];
}

/// Border layout modes applied to both live Sheet view and exported `.xlsx` files.
enum ExcelBorderMode {
  allBorders('All Borders'),
  thickAllBorders('Bold Grid'),
  outerAndHeader('Outer Box'),
  headerOnly('Header Only'),
  none('No Borders');

  final String label;
  const ExcelBorderMode(this.label);

  static ExcelBorderMode fromName(String? raw) {
    if (raw == null) return ExcelBorderMode.allBorders;
    for (final v in values) {
      if (v.name == raw) return v;
    }
    return ExcelBorderMode.allBorders;
  }
}

/// User-customizable Excel font, dual colors, border style & plain-white styling options.
class ExcelFormattingOptions {
  static const List<String> fontPresets = [
    'Times New Roman',
    'Calibri',
    'Arial',
    'Cambria',
    'Georgia',
    'Verdana',
  ];

  static const List<int> fontSizePresets = [9, 10, 11, 12, 14, 16, 18];

  final String fontFamily;
  final String headerBgHex;
  final String headerTextHex;
  final String stripeBgHex;
  final String borderColorHex;
  final ExcelBorderMode borderMode;
  final bool plainWhite;
  final bool zebraStripes;
  final int headerFontSize;
  final int dataFontSize;

  const ExcelFormattingOptions({
    this.fontFamily = 'Times New Roman',
    this.headerBgHex = '#1D4ED8',
    this.headerTextHex = '#FFFFFF',
    this.stripeBgHex = '#F8FAFC',
    this.borderColorHex = '#94A3B8',
    this.borderMode = ExcelBorderMode.allBorders,
    this.plainWhite = false,
    this.zebraStripes = true,
    this.headerFontSize = 11,
    this.dataFontSize = 11,
  });

  const ExcelFormattingOptions.normalWhite({
    this.fontFamily = 'Times New Roman',
    this.headerFontSize = 11,
    this.dataFontSize = 11,
    this.borderMode = ExcelBorderMode.allBorders,
    this.borderColorHex = '#94A3B8',
  })  : headerBgHex = '#FFFFFF',
        headerTextHex = '#0F172A',
        stripeBgHex = '#FFFFFF',
        plainWhite = true,
        zebraStripes = false;

  /// Normalizes `#RRGGBB`, `RRGGBB`, or `#RGB` hex input into uppercase `#RRGGBB`, or `null` if invalid.
  static String? normalizeHexColor(String raw) {
    var cleaned = raw.trim().toUpperCase();
    if (cleaned.startsWith('#')) cleaned = cleaned.substring(1);
    if (cleaned.length == 8 && cleaned.startsWith('FF')) {
      cleaned = cleaned.substring(2);
    }
    if (RegExp(r'^[0-9A-F]{3}$').hasMatch(cleaned)) {
      cleaned = cleaned.split('').map((c) => '$c$c').join();
    }
    if (!RegExp(r'^[0-9A-F]{6}$').hasMatch(cleaned)) return null;
    return '#$cleaned';
  }

  /// Picks crisp white or dark slate text automatically for any custom background hex.
  static String contrastTextHexFor(String bgHex) {
    final norm = normalizeHexColor(bgHex);
    if (norm == null) return '#FFFFFF';
    final hex = norm.substring(1);
    final r = int.parse(hex.substring(0, 2), radix: 16);
    final g = int.parse(hex.substring(2, 4), radix: 16);
    final b = int.parse(hex.substring(4, 6), radix: 16);
    final luma = 0.299 * r + 0.587 * g + 0.114 * b;
    return luma < 148 ? '#FFFFFF' : '#0F172A';
  }

  ExcelFormattingOptions copyWith({
    String? fontFamily,
    String? headerBgHex,
    String? headerTextHex,
    String? stripeBgHex,
    String? borderColorHex,
    ExcelBorderMode? borderMode,
    bool? plainWhite,
    bool? zebraStripes,
    int? headerFontSize,
    int? dataFontSize,
  }) {
    return ExcelFormattingOptions(
      fontFamily: fontFamily ?? this.fontFamily,
      headerBgHex: headerBgHex ?? this.headerBgHex,
      headerTextHex: headerTextHex ?? this.headerTextHex,
      stripeBgHex: stripeBgHex ?? this.stripeBgHex,
      borderColorHex: borderColorHex ?? this.borderColorHex,
      borderMode: borderMode ?? this.borderMode,
      plainWhite: plainWhite ?? this.plainWhite,
      zebraStripes: zebraStripes ?? this.zebraStripes,
      headerFontSize: headerFontSize ?? this.headerFontSize,
      dataFontSize: dataFontSize ?? this.dataFontSize,
    );
  }

  Map<String, dynamic> toJson() => {
        'fontFamily': fontFamily,
        'headerBgHex': headerBgHex,
        'headerTextHex': headerTextHex,
        'stripeBgHex': stripeBgHex,
        'borderColorHex': borderColorHex,
        'borderMode': borderMode.name,
        'plainWhite': plainWhite,
        'zebraStripes': zebraStripes,
        'headerFontSize': headerFontSize,
        'dataFontSize': dataFontSize,
      };

  factory ExcelFormattingOptions.fromJson(Map<String, dynamic> json) {
    return ExcelFormattingOptions(
      fontFamily: (json['fontFamily'] as String?) ?? 'Times New Roman',
      headerBgHex: (json['headerBgHex'] as String?) ?? '#1D4ED8',
      headerTextHex: (json['headerTextHex'] as String?) ?? '#FFFFFF',
      stripeBgHex: (json['stripeBgHex'] as String?) ?? '#F8FAFC',
      borderColorHex: (json['borderColorHex'] as String?) ?? '#94A3B8',
      borderMode: ExcelBorderMode.fromName(json['borderMode'] as String?),
      plainWhite: (json['plainWhite'] as bool?) ?? false,
      zebraStripes: (json['zebraStripes'] as bool?) ?? true,
      headerFontSize: (json['headerFontSize'] as int?) ?? 11,
      dataFontSize: (json['dataFontSize'] as int?) ?? 11,
    );
  }
}

/// Manages `.xlsx` & `.csv` workbooks: create new sheets/tabs, auto-detect
/// headers, append scanned rows, update by key column, undo/redo, and export.
class ExcelService {
  final Future<Directory> Function() _documentsDirectoryProvider;
  final List<ExcelUndoEntry> _undoStack = [];
  final List<ExcelUndoEntry> _redoStack = [];
  ExcelFormattingOptions defaultFormatting;

  ExcelService({
    Future<Directory> Function()? documentsDirectoryProvider,
    this.defaultFormatting = const ExcelFormattingOptions(),
  }) : _documentsDirectoryProvider =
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

  static String cleanDisplayTitle(String fileName) {
    final withoutExt = fileName.replaceAll(
      RegExp(r'\.(xlsx|xlsm|csv|tsv|txt)$', caseSensitive: false),
      '',
    );
    return withoutExt.replaceAll(RegExp(r'_\d{10,}$'), '').trim();
  }

  static String defaultSheetBaseName([DateTime? now]) {
    final dt = now ?? DateTime.now();
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return 'Scan_${months[dt.month - 1]}_${dt.day}';
  }

  Future<String> _uniqueWorkbookPath(Directory excelDir, String baseName) async {
    final stem = baseName.isEmpty ? 'Scan_Sheet' : baseName;
    var candidate = p.join(excelDir.path, '$stem.xlsx');
    var suffix = 2;
    while (await File(candidate).exists()) {
      candidate = p.join(excelDir.path, '${stem}_$suffix.xlsx');
      suffix++;
    }
    return candidate;
  }

  /// Default header row seeded into an unused starter workbook.
  static const List<String> defaultStarterHeaders = [
    'ID / Key',
    'Name / Item',
    'Value / Amount',
    'Date',
    'Notes',
  ];

  Future<Directory> _resolveExcelDir({
    Directory? overrideDirectory,
    String? userFolderId,
  }) async {
    final dir = overrideDirectory ?? await _documentsDirectoryProvider();
    final cleanUser = userFolderId?.trim() ?? '';
    final folder = (cleanUser.isEmpty || cleanUser == 'USR-LOCAL-01')
        ? Directory(p.join(dir.path, 'excel_sheets'))
        : Directory(
            p.join(
              dir.path,
              'excel_sheets',
              cleanUser.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_'),
            ),
          );
    if (!await folder.exists()) {
      await folder.create(recursive: true);
    }
    return folder;
  }

  /// Creates a clean starter workbook on disk if none exists yet.
  Future<String> createStarterWorkbook({
    String fileName = 'Quick_Scan_Sheet.xlsx',
    String sheetName = 'Sheet1',
    List<String> headers = defaultStarterHeaders,
    Directory? overrideDirectory,
    String? userFolderId,
  }) async {
    final excelDir = await _resolveExcelDir(
      overrideDirectory: overrideDirectory,
      userFolderId: userFolderId,
    );
    final outPath = p.join(excelDir.path, fileName);
    final file = File(outPath);
    if (await file.exists()) return outPath;

    return createNewWorkbook(
      title: p.basenameWithoutExtension(fileName),
      sheetName: sheetName,
      headers: headers,
      exactFileName: fileName,
      overrideDirectory: overrideDirectory,
      userFolderId: userFolderId,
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
    String? userFolderId,
  }) async {
    final excelDir = await _resolveExcelDir(
      overrideDirectory: overrideDirectory,
      userFolderId: userFolderId,
    );
    final safeBase = title
        .trim()
        .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final outPath = exactFileName != null
        ? p.join(excelDir.path, exactFileName)
        : await _uniqueWorkbookPath(excelDir, safeBase);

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
    _applyProfessionalSheetStyle(sheet);

    final bytes = workbook.save();
    if (bytes != null) {
      await File(outPath).writeAsBytes(bytes, flush: true);
    }
    return outPath;
  }

  /// Creates a brand-new formatted `.xlsx` workbook containing ONLY the chosen
  /// [selectedColumnIndices] (headers + all non-empty rows) from [sourceFilePath].
  Future<String> createWorkbookFromSelectedColumns({
    required String sourceFilePath,
    required String sourceSheetName,
    required List<int> selectedColumnIndices,
    required String newTitle,
    String? newSheetName,
    Directory? overrideDirectory,
    String? userFolderId,
  }) async {
    final uniqueSortedCols = selectedColumnIndices.toSet().toList()..sort();
    if (uniqueSortedCols.isEmpty) {
      throw ArgumentError('Select at least one column to create a new Excel file.');
    }

    final srcFile = File(sourceFilePath);
    if (!await srcFile.exists()) {
      throw FileSystemException('Source workbook not found', sourceFilePath);
    }

    final srcBook = Excel.decodeBytes(await srcFile.readAsBytes());
    final resolvedSheet = srcBook.tables.containsKey(sourceSheetName)
        ? sourceSheetName
        : (srcBook.tables.keys.isNotEmpty
            ? srcBook.tables.keys.first
            : sourceSheetName);
    final srcSheet = srcBook.tables[resolvedSheet];
    if (srcSheet == null || srcSheet.rows.isEmpty) {
      throw StateError('Source worksheet "$resolvedSheet" has no rows to extract.');
    }

    final allRows = srcSheet.rows
        .map((row) => row.map((c) => _cellToString(c?.value)).toList())
        .toList();
    final headerRowIdx = _detectHeaderRowIndex(allRows);
    final rawHeaders = allRows[headerRowIdx];

    final selectedHeaders = [
      for (final c in uniqueSortedCols)
        (c < rawHeaders.length && rawHeaders[c].trim().isNotEmpty)
            ? rawHeaders[c].trim()
            : 'Col ${indexToColumnLetter(c)}',
    ];

    final excelDir = await _resolveExcelDir(
      overrideDirectory: overrideDirectory,
      userFolderId: userFolderId,
    );
    final safeBase = newTitle
        .trim()
        .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final outPath = await _uniqueWorkbookPath(
      excelDir,
      safeBase.isEmpty ? 'Selected_Columns' : safeBase,
    );

    final outBook = Excel.createExcel();
    final cleanTab = (newSheetName?.trim().isNotEmpty ?? false)
        ? newSheetName!.trim()
        : resolvedSheet;
    final defaultSheet = outBook.getDefaultSheet();
    if (defaultSheet != null && defaultSheet != cleanTab) {
      outBook.rename(defaultSheet, cleanTab);
    }
    final dstSheet = outBook[cleanTab];

    for (var i = 0; i < selectedHeaders.length; i++) {
      dstSheet.updateCell(
        CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0),
        TextCellValue(selectedHeaders[i]),
      );
    }

    var dstRow = 1;
    for (var r = headerRowIdx + 1; r < srcSheet.rows.length; r++) {
      final srcRow = srcSheet.rows[r];
      final pickedVals = <CellValue?>[];
      var hasContent = false;
      for (final colIdx in uniqueSortedCols) {
        final rawVal = colIdx < srcRow.length ? srcRow[colIdx]?.value : null;
        final text = _cellToString(rawVal).trim();
        if (text.isNotEmpty) hasContent = true;
        pickedVals.add(rawVal);
      }
      if (!hasContent) continue;

      for (var c = 0; c < pickedVals.length; c++) {
        final v = pickedVals[c];
        final cellVal = switch (v) {
          IntCellValue() => v,
          DoubleCellValue() => v,
          BoolCellValue() => v,
          DateCellValue() => v,
          DateTimeCellValue() => v,
          FormulaCellValue() => v,
          _ => TextCellValue(_cellToString(v).trim()),
        };
        dstSheet.updateCell(
          CellIndex.indexByColumnRow(columnIndex: c, rowIndex: dstRow),
          cellVal,
        );
      }
      dstRow++;
    }

    _applyProfessionalSheetStyle(dstSheet, headerRowIdx: 0);
    final outBytes = outBook.save();
    if (outBytes != null) {
      await File(outPath).writeAsBytes(outBytes, flush: true);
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
    final bytes = _saveStyledWorkbook(
      workbook,
      targetSheetName: cleanTab,
      targetHeaderRowIdx: 0,
    );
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
    String? userFolderId,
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
        'Older .xls (Excel 97-2003) or password-protected files cannot be opened directly. '
        'Please save/export as an unprotected .xlsx or .csv file and upload again.',
      );
    }

    final ext = p.extension(originalFileName).toLowerCase();
    final isZipXlsx = data.length >= 2 && data[0] == 0x50 && data[1] == 0x4B;
    final isExcelOpenXml = ext == '.xlsx' || ext == '.xlsm';
    final isTabularText = ext == '.csv' || ext == '.tsv' || ext == '.txt';
    final isMarkupOrLegacyExt =
        ext == '.xls' || ext == '.html' || ext == '.htm' || ext == '.xml';

    if (ext.isNotEmpty &&
        !isExcelOpenXml &&
        !isTabularText &&
        !isMarkupOrLegacyExt) {
      throw FormatException(
        'Unsupported file type "$ext". Please select an .xlsx, .csv, or .tsv file.',
      );
    }

    final excelDir = await _resolveExcelDir(
      overrideDirectory: overrideDirectory,
      userFolderId: userFolderId,
    );

    final baseName = p
        .basenameWithoutExtension(originalFileName)
        .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final safeBase = baseName.isEmpty ? 'Uploaded_Sheet' : baseName;
    final outPath = await _uniqueWorkbookPath(excelDir, safeBase);

    if (!isZipXlsx) {
      final rawText = utf8.decode(data, allowMalformed: true);
      final markupTables = _tryParseMarkupTables(rawText);
      if (markupTables.isNotEmpty) {
        await _writeMultiSheetRowsToXlsx(markupTables, outPath);
        return outPath;
      }

      final looksLikeDelimitedText = isTabularText ||
          ext.isEmpty ||
          (!isMarkupOrLegacyExt &&
              !rawText.trimLeft().startsWith('<') &&
              (rawText.contains(',') ||
                  rawText.contains('\t') ||
                  rawText.contains(';')));
      if (looksLikeDelimitedText) {
        final rows = _parseCsvRows(rawText);
        if (rows.isEmpty) {
          throw const FormatException(
            'The selected CSV file has no readable rows.',
          );
        }
        await _writeMultiSheetRowsToXlsx({'Sheet1': rows}, outPath);
        return outPath;
      }

      if (ext == '.xls') {
        throw const FormatException(
          'Older .xls (Excel 97-2003) binary files cannot be opened directly. '
          'Please save/export as .xlsx or .csv and upload again.',
        );
      }
      if (isMarkupOrLegacyExt) {
        throw const FormatException(
          'No readable table found in this file. Please export as .xlsx or .csv.',
        );
      }
    }

    final hasTables = (data.length > 32768 &&
            Platform.environment['FLUTTER_TEST'] != 'true')
        ? await Isolate.run(() => _hasReadableXlsxTables(data))
        : _hasReadableXlsxTables(data);
    if (!hasTables) {
      throw const FormatException(
        'This Excel workbook contains no readable worksheets.',
      );
    }

    await File(outPath).writeAsBytes(data, flush: true);
    return outPath;
  }

  static bool _hasReadableXlsxTables(Uint8List data) {
    try {
      final workbook = Excel.decodeBytes(data);
      return workbook.tables.isNotEmpty;
    } catch (_) {
      throw const FormatException(
        'Could not read this .xlsx file. Make sure it is a valid, '
        'non-password-protected Excel (.xlsx) workbook.',
      );
    }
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
    if (bytes.length > 32768 && Platform.environment['FLUTTER_TEST'] != 'true') {
      return Isolate.run(
        () => ExcelService().inspectWorkbookBytes(
          bytes: bytes,
          filePath: filePath,
          preferredSheet: preferredSheet,
        ),
      );
    }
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
    var effectiveColCount = maxColCount;
    while (effectiveColCount > 0) {
      final c = effectiveColCount - 1;
      final hasHeader = c < rawHeaders.length && rawHeaders[c].trim().isNotEmpty;
      final hasData = headerRowIdx + 1 < allRows.length &&
          allRows.skip(headerRowIdx + 1).any(
                (row) => c < row.length && row[c].trim().isNotEmpty,
              );
      if (hasHeader || hasData) break;
      effectiveColCount--;
    }
    final headers = List<String>.generate(
      effectiveColCount,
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
    final sampleRowSheetIndices = <int>[];
    var totalDataRows = 0;

    for (var r = headerRowIdx + 1; r < allRows.length; r++) {
      final strRow = allRows[r];
      final hasAnyValue = strRow.any((cell) => cell.trim().isNotEmpty);
      if (!hasAnyValue) continue;
      totalDataRows++;
      if (sampleRows.length < 10000) {
        sampleRows.add(
          strRow.length > effectiveColCount
              ? strRow.sublist(0, effectiveColCount)
              : strRow,
        );
        sampleRowSheetIndices.add(r);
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
      sampleRowSheetIndices: sampleRowSheetIndices,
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
  /// If the sheet is empty or only contains untouched default starter headers
  /// with no data rows, replaces those headers with [columnHeaders] or [createHeadersIfEmpty].
  Future<int> appendColumnValuesRow({
    required String filePath,
    required String sheetName,
    required Map<String, String> columnValues,
    Map<String, ColumnValueType> columnTypes = const {},
    Map<String, String> columnHeaders = const {},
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

    final desiredHeaders = <int, String>{};
    if (columnHeaders.isNotEmpty) {
      for (final e in columnHeaders.entries) {
        if (e.value.trim().isNotEmpty) {
          desiredHeaders[columnLetterToIndex(e.key)] = e.value.trim();
        }
      }
    } else if (createHeadersIfEmpty != null) {
      for (var i = 0; i < createHeadersIfEmpty.length; i++) {
        if (createHeadersIfEmpty[i].trim().isNotEmpty) {
          desiredHeaders[i] = createHeadersIfEmpty[i].trim();
        }
      }
    }

    final prep = _prepareHeadersForWrite(sheet, desiredHeaders);
    final targetRow =
        prep.replacedStarter ? (prep.headerRowIdx + 1) : sheet.maxRows;
    for (final entry in columnValues.entries) {
      final colIdx = columnLetterToIndex(entry.key);
      final type = columnTypes[entry.key] ?? ColumnValueType.text;
      sheet.updateCell(
        CellIndex.indexByColumnRow(columnIndex: colIdx, rowIndex: targetRow),
        _toCellValue(entry.value, type),
      );
    }

    final outBytes = _saveStyledWorkbook(
      workbook,
      targetSheetName: resolvedSheet,
      targetHeaderRowIdx: prep.headerRowIdx,
    );
    if (outBytes != null) {
      await file.writeAsBytes(outBytes, flush: true);
    }
    if (columnValues.isNotEmpty) {
      final batch = columnValues.entries
          .map(
            (e) => ExcelUndoEntry(
              filePath: filePath,
              sheetName: resolvedSheet,
              rowIndex: targetRow,
              colIndex: columnLetterToIndex(e.key),
              previousValue: '',
              newValue: e.value,
            ),
          )
          .toList();
      final firstEntry = batch.first;
      _undoStack.add(
        ExcelUndoEntry(
          filePath: filePath,
          sheetName: resolvedSheet,
          rowIndex: targetRow,
          colIndex: firstEntry.colIndex,
          previousValue: '',
          newValue: firstEntry.newValue,
          batchCells: batch.length > 1 ? batch : const [],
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
    final outBytes = _saveStyledWorkbook(
      workbook,
      targetSheetName: resolvedSheet,
      targetHeaderRowIdx: headerRowIdx,
    );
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

    final desiredHeaders = <int, String>{
      for (final rule in columnMapping.values)
        columnLetterToIndex(rule.excelColumnLetter): rule.headerName,
    };
    final prep = _prepareHeadersForWrite(sheet, desiredHeaders);
    final allRows = prep.allRows;
    final headerRowIdx = prep.headerRowIdx;
    final isUntouchedStarter = prep.replacedStarter;

    final headers =
        headerRowIdx < allRows.length ? allRows[headerRowIdx] : const <String>[];
    final dataRows = headerRowIdx + 1 < allRows.length
        ? allRows.sublist(headerRowIdx + 1)
        : const <List<String>>[];

    final keyExcelCol = keyExcelColumnLetter != null
        ? columnLetterToIndex(keyExcelColumnLetter)
        : _guessKeyColumn(headers, dataRows: dataRows);

    var written = 0;
    final batchUndo = <ExcelUndoEntry>[];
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
      targetRow ??= isUntouchedStarter ? (headerRowIdx + 1 + written) : sheet.maxRows;

      for (final entry in columnMapping.entries) {
        final srcIdx = entry.key;
        if (srcIdx >= row.length) continue;
        final cellText = row[srcIdx].trim();
        if (cellText.isEmpty) continue;
        final rule = entry.value;
        final colIdx = columnLetterToIndex(rule.excelColumnLetter);
        final prev = _cellToString(
          sheet
              .cell(
                CellIndex.indexByColumnRow(
                  columnIndex: colIdx,
                  rowIndex: targetRow,
                ),
              )
              .value,
        );
        batchUndo.add(
          ExcelUndoEntry(
            filePath: filePath,
            sheetName: resolvedSheet,
            rowIndex: targetRow,
            colIndex: colIdx,
            previousValue: prev,
            newValue: cellText,
          ),
        );
        sheet.updateCell(
          CellIndex.indexByColumnRow(columnIndex: colIdx, rowIndex: targetRow),
          _toCellValue(cellText, rule.valueType),
        );
      }
      written++;
    }

    final outBytes = _saveStyledWorkbook(
      workbook,
      targetSheetName: resolvedSheet,
      targetHeaderRowIdx: headerRowIdx,
    );
    if (outBytes != null) {
      await file.writeAsBytes(outBytes, flush: true);
    }
    if (batchUndo.isNotEmpty) {
      _undoStack.add(
        ExcelUndoEntry(
          filePath: filePath,
          sheetName: resolvedSheet,
          rowIndex: batchUndo.first.rowIndex,
          colIndex: batchUndo.first.colIndex,
          previousValue: batchUndo.first.previousValue,
          newValue: batchUndo.first.newValue,
          batchCells: batchUndo,
        ),
      );
      _redoStack.clear();
    }
    return written;
  }

  Future<ExcelUndoEntry?> undoLastWrite() async {
    if (_undoStack.isEmpty) return null;
    final entry = _undoStack.removeLast();
    final cells = entry.batchCells.isNotEmpty ? entry.batchCells : [entry];
    await _applyRawCellsBatch(
      filePath: entry.filePath,
      sheetName: entry.sheetName,
      cells: cells
          .map((c) => (row: c.rowIndex, col: c.colIndex, val: c.previousValue))
          .toList(),
    );
    _redoStack.add(entry);
    return entry;
  }

  Future<ExcelUndoEntry?> redoLastWrite() async {
    if (_redoStack.isEmpty) return null;
    final entry = _redoStack.removeLast();
    final cells = entry.batchCells.isNotEmpty ? entry.batchCells : [entry];
    await _applyRawCellsBatch(
      filePath: entry.filePath,
      sheetName: entry.sheetName,
      cells: cells
          .map((c) => (row: c.rowIndex, col: c.colIndex, val: c.newValue))
          .toList(),
    );
    _undoStack.add(entry);
    return entry;
  }

  Future<void> _applyRawCellsBatch({
    required String filePath,
    required String sheetName,
    required List<({int row, int col, String val})> cells,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) return;
    final workbook = Excel.decodeBytes(await file.readAsBytes());
    final resolvedSheet = workbook.tables.containsKey(sheetName)
        ? sheetName
        : (workbook.tables.keys.isNotEmpty
            ? workbook.tables.keys.first
            : sheetName);
    final sheet = workbook[resolvedSheet];
    for (final c in cells) {
      final inferredType = c.row > 0 && double.tryParse(c.val.trim()) != null
          ? ColumnValueType.number
          : ColumnValueType.text;
      sheet.updateCell(
        CellIndex.indexByColumnRow(columnIndex: c.col, rowIndex: c.row),
        _toCellValue(c.val, inferredType),
      );
    }
    final styledRows = sheet.rows
        .map((row) => row.map((c) => _cellToString(c?.value)).toList())
        .toList();
    final headerIdx = styledRows.isEmpty ? 0 : _detectHeaderRowIndex(styledRows);
    final out = _saveStyledWorkbook(
      workbook,
      targetSheetName: resolvedSheet,
      targetHeaderRowIdx: headerIdx,
    );
    if (out != null) {
      await file.writeAsBytes(out, flush: true);
    }
  }

  /// Directly edits any cell (header or data row) in an `.xlsx` file while
  /// preserving professional styling, recording undo history, and returning
  /// the refreshed workbook preview.
  Future<ExcelWorkbookPreview> updateCellDirect({
    required String filePath,
    required String sheetName,
    required int rowIndex,
    required int colIndex,
    required String value,
    ColumnValueType valueType = ColumnValueType.text,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw FileSystemException('Workbook file not found', filePath);
    }
    final prevBytes = await file.readAsBytes();
    final prevBook = Excel.decodeBytes(prevBytes);
    final resolvedSheet = prevBook.tables.containsKey(sheetName)
        ? sheetName
        : (prevBook.tables.keys.isNotEmpty
            ? prevBook.tables.keys.first
            : sheetName);
    final prevCell = prevBook[resolvedSheet].cell(
      CellIndex.indexByColumnRow(columnIndex: colIndex, rowIndex: rowIndex),
    );
    final prevVal = _cellToString(prevCell.value);

    await _applyRawCell(
      filePath: filePath,
      sheetName: resolvedSheet,
      rowIndex: rowIndex,
      colIndex: colIndex,
      value: value,
      valueType: valueType,
    );

    _undoStack.add(
      ExcelUndoEntry(
        filePath: filePath,
        sheetName: resolvedSheet,
        rowIndex: rowIndex,
        colIndex: colIndex,
        previousValue: prevVal,
        newValue: value,
      ),
    );
    _redoStack.clear();

    return inspectWorkbook(filePath, preferredSheet: resolvedSheet);
  }

  /// Creates an exact copy of an existing `.xlsx` file under a new title.
  Future<String> duplicateWorkbook({
    required String sourcePath,
    required String newTitle,
    Directory? overrideDirectory,
    String? userFolderId,
  }) async {
    final src = File(sourcePath);
    if (!await src.exists()) {
      throw FileSystemException('Source workbook not found', sourcePath);
    }
    final excelDir = await _resolveExcelDir(
      overrideDirectory: overrideDirectory,
      userFolderId: userFolderId,
    );
    final safeBase = newTitle
        .trim()
        .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final outPath = await _uniqueWorkbookPath(
      excelDir,
      safeBase.isEmpty ? 'Copy_Sheet' : safeBase,
    );
    await src.copy(outPath);
    return outPath;
  }

  /// Clears a single cell without disturbing unrelated later writes on the undo stack.
  Future<void> clearCellAt({
    required String filePath,
    required String sheetName,
    required int rowIndex,
    required int colIndex,
  }) async {
    await _applyRawCell(
      filePath: filePath,
      sheetName: sheetName,
      rowIndex: rowIndex,
      colIndex: colIndex,
      value: '',
    );
  }

  /// Safely deletes a `.xlsx` file only if it lives inside the app's managed `excel_sheets` folder.
  Future<bool> deleteWorkbookFileIfManaged(
    String filePath, {
    Directory? overrideDirectory,
  }) async {
    if (filePath.trim().isEmpty) return false;
    final base = overrideDirectory ?? await _documentsDirectoryProvider();
    final managedRoot = p.normalize(p.join(base.path, 'excel_sheets'));
    final normalizedTarget = p.normalize(filePath);
    if (!p.isWithin(managedRoot, normalizedTarget)) return false;
    final file = File(normalizedTarget);
    if (await file.exists()) {
      await file.delete();
      return true;
    }
    return false;
  }

  Future<void> _applyRawCell({
    required String filePath,
    required String sheetName,
    required int rowIndex,
    required int colIndex,
    required String value,
    ColumnValueType valueType = ColumnValueType.text,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) return;
    final workbook = Excel.decodeBytes(await file.readAsBytes());
    final resolvedSheet = workbook.tables.containsKey(sheetName)
        ? sheetName
        : (workbook.tables.keys.isNotEmpty
            ? workbook.tables.keys.first
            : sheetName);
    final sheet = workbook[resolvedSheet];
    final inferredType = valueType == ColumnValueType.text &&
            rowIndex > 0 &&
            double.tryParse(value.trim()) != null
        ? ColumnValueType.number
        : valueType;
    sheet.updateCell(
      CellIndex.indexByColumnRow(columnIndex: colIndex, rowIndex: rowIndex),
      _toCellValue(value, inferredType),
    );
    final styledRows = sheet.rows
        .map((row) => row.map((c) => _cellToString(c?.value)).toList())
        .toList();
    final headerIdx = styledRows.isEmpty ? 0 : _detectHeaderRowIndex(styledRows);
    final out = _saveStyledWorkbook(
      workbook,
      targetSheetName: resolvedSheet,
      targetHeaderRowIdx: headerIdx,
    );
    if (out != null) {
      await file.writeAsBytes(out, flush: true);
    }
  }

  static String _sanitizeCsvCell(String raw) {
    final trimmed = raw.trimLeft();
    if (trimmed.isEmpty) return raw;
    final first = trimmed[0];
    final isNumeric = double.tryParse(trimmed) != null;
    if (!isNumeric &&
        (first == '=' ||
            first == '+' ||
            first == '-' ||
            first == '@' ||
            first == '\t' ||
            first == '\r')) {
      return "'$raw";
    }
    return raw;
  }

  /// Exports scanned results to a clean RFC-4180 CSV file (with formula-injection guard).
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
          _sanitizeCsvCell(r.rowKey),
          _sanitizeCsvCell(r.rowLabel),
          _sanitizeCsvCell(r.confirmedValue),
          '${(r.overallConfidence * 100).round()}%',
          _sanitizeCsvCell(r.targetColumn),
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

  Future<void> _writeMultiSheetRowsToXlsx(
    Map<String, List<List<String>>> sheets,
    String outPath,
  ) async {
    final workbook = Excel.createExcel();
    final defaultSheet = workbook.getDefaultSheet();
    var firstRenamed = false;
    var index = 1;
    for (final entry in sheets.entries) {
      final rows = entry.value;
      if (rows.isEmpty) continue;
      final safeName = _sanitizeSheetTabName(
        entry.key.isEmpty ? 'Sheet$index' : entry.key,
      );
      index++;
      if (!firstRenamed && defaultSheet != null && defaultSheet != safeName) {
        workbook.rename(defaultSheet, safeName);
      }
      firstRenamed = true;
      final sheet = workbook[safeName];
      for (final row in rows) {
        sheet.appendRow(row.map((cell) => TextCellValue(cell)).toList());
      }
      _applyProfessionalSheetStyle(sheet);
    }
    final outBytes = workbook.save();
    if (outBytes == null || outBytes.isEmpty) {
      throw const FormatException(
        'Failed to convert uploaded file into an .xlsx workbook.',
      );
    }
    await File(outPath).writeAsBytes(outBytes, flush: true);
  }

  static Map<String, List<List<String>>> _tryParseMarkupTables(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const {};
    final lower = trimmed.toLowerCase();

    // 1. Excel 2003 SpreadsheetML XML (<Workbook ...><Worksheet ss:Name="...">)
    if (lower.contains('<worksheet') &&
        (lower.contains('<row') || lower.contains('urn:schemas-microsoft-com'))) {
      final sheets = <String, List<List<String>>>{};
      final wsRegex = RegExp(
        r'<(?:\w+:)?Worksheet\b([^>]*)>([\s\S]*?)</(?:\w+:)?Worksheet>',
        caseSensitive: false,
      );
      final nameAttr = RegExp(
        r'(?:\w+:)?Name="([^"]+)"',
        caseSensitive: false,
      );
      final rowRegex = RegExp(
        r'<(?:\w+:)?Row\b[^>]*>([\s\S]*?)</(?:\w+:)?Row>',
        caseSensitive: false,
      );
      final cellRegex = RegExp(
        r'<(?:\w+:)?Cell\b([^>]*)>([\s\S]*?)</(?:\w+:)?Cell>',
        caseSensitive: false,
      );
      final idxAttr = RegExp(r'(?:\w+:)?Index="(\d+)"', caseSensitive: false);
      final dataRegex = RegExp(
        r'<(?:\w+:)?Data\b[^>]*>([\s\S]*?)</(?:\w+:)?Data>',
        caseSensitive: false,
      );

      var wsCounter = 1;
      for (final wsMatch in wsRegex.allMatches(trimmed)) {
        final rawName =
            nameAttr.firstMatch(wsMatch.group(1) ?? '')?.group(1) ??
                'Sheet$wsCounter';
        wsCounter++;
        final wsBody = wsMatch.group(2) ?? '';
        final rows = <List<String>>[];
        for (final rowMatch in rowRegex.allMatches(wsBody)) {
          final rowBody = rowMatch.group(1) ?? '';
          final row = <String>[];
          for (final cellMatch in cellRegex.allMatches(rowBody)) {
            final idxStr = idxAttr.firstMatch(cellMatch.group(1) ?? '')?.group(1);
            if (idxStr != null) {
              final targetIdx = (int.tryParse(idxStr) ?? 1) - 1;
              while (row.length < targetIdx) {
                row.add('');
              }
            }
            final dataMatch = dataRegex.firstMatch(cellMatch.group(2) ?? '');
            final value = _decodeXmlHtmlEntities(
              (dataMatch?.group(1) ?? cellMatch.group(2) ?? '')
                  .replaceAll(RegExp(r'<[^>]*>'), ''),
            ).trim();
            row.add(value);
          }
          if (row.any((c) => c.isNotEmpty)) {
            rows.add(row);
          }
        }
        if (rows.isNotEmpty) {
          sheets[rawName] = rows;
        }
      }
      if (sheets.isNotEmpty) return sheets;
    }

    // 2. HTML <table> export (common from college/ERP/bank portals saved as .xls/.xlsx)
    if (lower.contains('<tr') &&
        (lower.contains('<td') || lower.contains('<th'))) {
      final rows = <List<String>>[];
      final trRegex = RegExp(
        r'<tr\b[^>]*>([\s\S]*?)</tr>',
        caseSensitive: false,
      );
      final cellRegex = RegExp(
        r'<t[hd]\b[^>]*>([\s\S]*?)</t[hd]>',
        caseSensitive: false,
      );
      for (final tr in trRegex.allMatches(trimmed)) {
        final body = tr.group(1) ?? '';
        final row = <String>[];
        for (final cell in cellRegex.allMatches(body)) {
          final text = _decodeXmlHtmlEntities(
            (cell.group(1) ?? '')
                .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), ' ')
                .replaceAll(RegExp(r'<[^>]*>'), ''),
          ).replaceAll(RegExp(r'\s+'), ' ').trim();
          row.add(text);
        }
        if (row.any((c) => c.isNotEmpty)) {
          rows.add(row);
        }
      }
      if (rows.isNotEmpty) return {'Sheet1': rows};
    }
    return const {};
  }

  static String _decodeXmlHtmlEntities(String input) {
    var out = input
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&#39;', "'");
    out = out.replaceAllMapped(
      RegExp(r'&#(\d+);'),
      (m) => String.fromCharCode(int.tryParse(m.group(1) ?? '') ?? 32),
    );
    out = out.replaceAllMapped(
      RegExp(r'&#x([0-9a-fA-F]+);'),
      (m) => String.fromCharCode(
        int.tryParse(m.group(1) ?? '', radix: 16) ?? 32,
      ),
    );
    return out;
  }

  static String _sanitizeSheetTabName(String name) {
    final cleaned = name
        .replaceAll(RegExp(r'[:\\/?*\[\]]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.isEmpty) return 'Sheet1';
    return cleaned.length > 31 ? cleaned.substring(0, 31).trim() : cleaned;
  }

  static int detectHeaderRowIndex(List<List<String>> rows) {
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
        if (_isStrongKeyHeaderStatic(l)) {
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

  static bool _isStrongKeyHeaderStatic(String lower) {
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

  int _detectHeaderRowIndex(List<List<String>> rows) =>
      detectHeaderRowIndex(rows);

  bool _isStrongKeyHeader(String lower) => _isStrongKeyHeaderStatic(lower);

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

  static CellValue toTypedCellValue(String raw, ColumnValueType type) {
    final trimmed = raw.trim();
    if (trimmed.startsWith('=') && trimmed.length > 1) {
      return FormulaCellValue(trimmed.substring(1).trim());
    }
    if (type == ColumnValueType.number) {
      final asInt = int.tryParse(trimmed);
      if (asInt != null) return IntCellValue(asInt);
      final asDouble = double.tryParse(trimmed);
      if (asDouble != null) return DoubleCellValue(asDouble);
    }
    return TextCellValue(trimmed);
  }

  static String cellValueToString(CellValue? value) {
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
      FormulaCellValue() =>
        value.formula.trim().startsWith('=') ? value.formula.trim() : '=${value.formula.trim()}',
      _ => value?.toString() ?? '',
    };
  }

  CellValue _toCellValue(String raw, ColumnValueType type) =>
      toTypedCellValue(raw, type);

  String _cellToString(CellValue? value) => cellValueToString(value);

  /// Replaces untouched default starter headers (or seeds empty sheets)
  /// with [desiredHeadersByCol] so the output Excel displays the user's chosen headers.
  ({List<List<String>> allRows, int headerRowIdx, bool replacedStarter})
      _prepareHeadersForWrite(
    Sheet sheet,
    Map<int, String> desiredHeadersByCol,
  ) {
    var allRows = sheet.rows
        .map((row) => row.map((c) => _cellToString(c?.value)).toList())
        .toList();
    var headerRowIdx = allRows.isEmpty ? 0 : _detectHeaderRowIndex(allRows);
    final hasNoExistingData = headerRowIdx + 1 >= allRows.length ||
        allRows
            .sublist(headerRowIdx + 1)
            .every((r) => r.every((c) => c.trim().isEmpty));
    final isUntouchedStarter = allRows.isNotEmpty &&
        hasNoExistingData &&
        _matchesStarterHeaders(allRows[headerRowIdx]);

    if ((sheet.rows.isEmpty || isUntouchedStarter) &&
        desiredHeadersByCol.isNotEmpty) {
      final targetHeaderRow = isUntouchedStarter ? headerRowIdx : 0;
      if (isUntouchedStarter) {
        for (var c = 0; c < allRows[targetHeaderRow].length; c++) {
          sheet.updateCell(
            CellIndex.indexByColumnRow(
              columnIndex: c,
              rowIndex: targetHeaderRow,
            ),
            TextCellValue(''),
          );
        }
      }
      for (final entry in desiredHeadersByCol.entries) {
        sheet.updateCell(
          CellIndex.indexByColumnRow(
            columnIndex: entry.key,
            rowIndex: targetHeaderRow,
          ),
          TextCellValue(entry.value),
        );
      }
      allRows = sheet.rows
          .map((row) => row.map((c) => _cellToString(c?.value)).toList())
          .toList();
      headerRowIdx = allRows.isEmpty ? 0 : _detectHeaderRowIndex(allRows);
    }

    return (
      allRows: allRows,
      headerRowIdx: headerRowIdx,
      replacedStarter: isUntouchedStarter,
    );
  }

  bool _matchesStarterHeaders(List<String> row) {
    final nonEmpty = row.map((c) => c.trim()).where((c) => c.isNotEmpty).toList();
    if (nonEmpty.length == defaultStarterHeaders.length) {
      var match = true;
      for (var i = 0; i < defaultStarterHeaders.length; i++) {
        if (nonEmpty[i].toLowerCase() != defaultStarterHeaders[i].toLowerCase()) {
          match = false;
          break;
        }
      }
      if (match) return true;
    }
    const shortStarter = ['id / key', 'name / item', 'value / amount'];
    if (nonEmpty.length == shortStarter.length) {
      var match = true;
      for (var i = 0; i < shortStarter.length; i++) {
        if (nonEmpty[i].toLowerCase() != shortStarter[i]) {
          match = false;
          break;
        }
      }
      if (match) return true;
    }
    return false;
  }

  /// Re-applies [formatting] (font, header color, or plain white) to [filePath],
  /// writes the flushed bytes back to disk, and saves a clean copy inside a
  /// unique temporary folder so Android/WhatsApp Share never serves a stale
  /// cached version after edits.
  Future<String> prepareFreshShareCopy({
    required String filePath,
    required String sheetName,
    ExcelFormattingOptions? formatting,
    Directory? shareBaseDir,
  }) async {
    final sourceFile = File(filePath);
    if (!await sourceFile.exists()) {
      throw FileSystemException('Workbook file not found', filePath);
    }
    final activeFmt = formatting ?? defaultFormatting;
    defaultFormatting = activeFmt;

    final workbook = Excel.decodeBytes(await sourceFile.readAsBytes());
    final resolvedSheet = workbook.tables.containsKey(sheetName)
        ? sheetName
        : (workbook.tables.keys.isNotEmpty
            ? workbook.tables.keys.first
            : sheetName);
    final rowsAsText = workbook[resolvedSheet]
        .rows
        .map((r) => r.map((c) => _cellToString(c?.value)).toList())
        .toList();
    final headerIdx = rowsAsText.isEmpty ? 0 : _detectHeaderRowIndex(rowsAsText);
    final outBytes = _saveStyledWorkbook(
      workbook,
      targetSheetName: resolvedSheet,
      targetHeaderRowIdx: headerIdx,
      formatting: activeFmt,
    );
    if (outBytes != null) {
      await sourceFile.writeAsBytes(outBytes, flush: true);
    }

    final baseDir = shareBaseDir ?? await getTemporaryDirectory();
    try {
      await for (final entity in baseDir.list()) {
        if (entity is Directory &&
            p.basename(entity.path).startsWith('smart_share_')) {
          await entity.delete(recursive: true);
        }
      }
    } catch (_) {}

    final uniqueDir = Directory(
      p.join(
        baseDir.path,
        'smart_share_${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    if (!await uniqueDir.exists()) {
      await uniqueDir.create(recursive: true);
    }
    var safeName = p.basename(filePath);
    if (!safeName.toLowerCase().endsWith('.xlsx')) {
      safeName = '${p.basenameWithoutExtension(filePath)}.xlsx';
    }
    final sharePath = p.join(uniqueDir.path, safeName);
    final freshBytes = outBytes ?? await sourceFile.readAsBytes();
    await File(sharePath).writeAsBytes(freshBytes, flush: true);
    return sharePath;
  }

  /// Re-applies [formatting] (font, header color, or plain white) to [filePath]
  /// and saves as the active [defaultFormatting] for all future sheets.
  Future<ExcelWorkbookPreview> reformatWorkbook({
    required String filePath,
    required String sheetName,
    required ExcelFormattingOptions formatting,
  }) async {
    defaultFormatting = formatting;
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
    final rowsAsText = workbook[resolvedSheet]
        .rows
        .map((r) => r.map((c) => _cellToString(c?.value)).toList())
        .toList();
    final headerIdx = rowsAsText.isEmpty ? 0 : _detectHeaderRowIndex(rowsAsText);
    final outBytes = _saveStyledWorkbook(
      workbook,
      targetSheetName: resolvedSheet,
      targetHeaderRowIdx: headerIdx,
      formatting: formatting,
    );
    if (outBytes != null) {
      await file.writeAsBytes(outBytes, flush: true);
    }
    return inspectWorkbook(filePath, preferredSheet: resolvedSheet);
  }

  /// Rebuilds into a fresh [Excel] instance so `excel: ^4.0.6` writes clean
  /// bold fonts, header fills, borders, and alignment on repeated saves of
  /// decoded workbooks instead of silently falling back to `fontId=0`/`fillId=0`.
  List<int>? saveStyledWorkbook(
    Excel source, {
    required String targetSheetName,
    int targetHeaderRowIdx = 0,
    ExcelFormattingOptions? formatting,
  }) =>
      _saveStyledWorkbook(
        source,
        targetSheetName: targetSheetName,
        targetHeaderRowIdx: targetHeaderRowIdx,
        formatting: formatting,
      );

  List<int>? _saveStyledWorkbook(
    Excel source, {
    required String targetSheetName,
    required int targetHeaderRowIdx,
    ExcelFormattingOptions? formatting,
  }) {
    final fresh = Excel.createExcel();
    final sheetNames = source.tables.keys.toList();
    if (sheetNames.isNotEmpty) {
      final defaultSheet = fresh.getDefaultSheet();
      if (defaultSheet != null && !sheetNames.contains(defaultSheet)) {
        fresh.rename(defaultSheet, sheetNames.first);
      }
      for (final name in sheetNames) {
        final srcSheet = source.tables[name];
        final dstSheet = fresh[name];
        if (srcSheet == null) continue;
        for (var r = 0; r < srcSheet.rows.length; r++) {
          final row = srcSheet.rows[r];
          for (var c = 0; c < row.length; c++) {
            final srcCell = row[c];
            final val = srcCell?.value;
            if (val != null) {
              dstSheet.updateCell(
                CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r),
                val,
                cellStyle: srcCell?.cellStyle,
              );
            }
          }
        }
        final isTarget = name == targetSheetName;
        if (isTarget || formatting != null) {
          final rowsAsText = dstSheet.rows
              .map((row) => row.map((c) => _cellToString(c?.value)).toList())
              .toList();
          final hIdx = isTarget
              ? targetHeaderRowIdx
              : (rowsAsText.isEmpty ? 0 : _detectHeaderRowIndex(rowsAsText));
          _applyProfessionalSheetStyle(
            dstSheet,
            headerRowIdx: hIdx,
            formatting: formatting,
          );
        } else {
          for (final entry in srcSheet.getColumnWidths.entries) {
            if (entry.value > 0) {
              dstSheet.setColumnWidth(entry.key, entry.value);
            }
          }
        }
      }
    }
    return fresh.save();
  }

  /// Applies user-selected font family (`Times New Roman`, `Calibri`, etc.),
  /// header color or Normal White style, thin borders, and fitted widths.
  void _applyProfessionalSheetStyle(
    Sheet sheet, {
    int headerRowIdx = 0,
    ExcelFormattingOptions? formatting,
  }) {
    final fmt = formatting ?? defaultFormatting;
    final maxRow = sheet.maxRows;
    if (maxRow <= 0) return;

    var activeColCount = 0;
    final colMaxChars = <int, int>{};

    for (var r = 0; r < maxRow; r++) {
      if (r >= sheet.rows.length) continue;
      final row = sheet.rows[r];
      for (var c = 0; c < row.length; c++) {
        final txt = _cellToString(row[c]?.value).trim();
        if (txt.isEmpty) continue;
        if (c + 1 > activeColCount) activeColCount = c + 1;
        final longestLine = txt
            .split('\n')
            .fold<int>(0, (best, line) => math.max(best, line.length));
        final effectiveLen = r == headerRowIdx ? longestLine + 2 : longestLine;
        final prev = colMaxChars[c] ?? 0;
        if (effectiveLen > prev) colMaxChars[c] = effectiveLen;
      }
    }
    if (activeColCount == 0) return;

    final maxFontScale = (math.max(fmt.headerFontSize, fmt.dataFontSize) / 11.0)
        .clamp(1.0, 1.35);
    final fittedColWidths = List<double>.generate(activeColCount, (c) {
      final maxChars = colMaxChars[c] ?? 10;
      return ((maxChars * maxFontScale) + 6).clamp(14.0, 44.0).toDouble();
    });

    int estimateLines(String text, double colWidth) {
      final t = text.trim();
      if (t.isEmpty) return 1;
      final usable = math.max(8, (colWidth / maxFontScale).floor() - 3);
      var lines = 0;
      for (final part in t.split('\n')) {
        lines += math.max(1, (part.length / usable).ceil());
      }
      return math.max(1, lines);
    }

    final resolvedBorderHex =
        ExcelFormattingOptions.normalizeHexColor(fmt.borderColorHex) ??
            '#94A3B8';
    final headerBottomHex = fmt.plainWhite ? '#334155' : fmt.headerBgHex;
    final resolvedHeaderBg = fmt.plainWhite ? '#FFFFFF' : fmt.headerBgHex;
    final resolvedHeaderFg = fmt.plainWhite ? '#0F172A' : fmt.headerTextHex;
    final resolvedOddBg = (fmt.plainWhite || !fmt.zebraStripes)
        ? '#FFFFFF'
        : (ExcelFormattingOptions.normalizeHexColor(fmt.stripeBgHex) ??
            '#F8FAFC');

    final noBorder = Border(borderStyle: BorderStyle.None);
    final gridStrokeStyle = fmt.borderMode == ExcelBorderMode.thickAllBorders
        ? BorderStyle.Medium
        : BorderStyle.Thin;
    final gridBorder = Border(
      borderStyle: gridStrokeStyle,
      borderColorHex: ExcelColor.fromHexString(resolvedBorderHex),
    );
    final outerBorder = Border(
      borderStyle: BorderStyle.Medium,
      borderColorHex: ExcelColor.fromHexString(resolvedBorderHex),
    );
    final headerBottomBorder = fmt.borderMode == ExcelBorderMode.none
        ? noBorder
        : Border(
            borderStyle: BorderStyle.Medium,
            borderColorHex: ExcelColor.fromHexString(
              fmt.borderMode == ExcelBorderMode.thickAllBorders ||
                      fmt.borderMode == ExcelBorderMode.outerAndHeader
                  ? resolvedBorderHex
                  : headerBottomHex,
            ),
          );

    // Find last non-empty data row so outerAndHeader applies a clean bottom edge.
    var lastPopulatedRowIdx = headerRowIdx;
    for (var r = headerRowIdx + 1; r < maxRow; r++) {
      if (r < sheet.rows.length &&
          sheet.rows[r].any((c) => _cellToString(c?.value).trim().isNotEmpty)) {
        lastPopulatedRowIdx = r;
      }
    }

    CellStyle buildCellStyle({
      required bool isHeader,
      required String bgHex,
      required HorizontalAlign align,
      required bool isFirstCol,
      required bool isLastCol,
      required bool isLastDataRow,
    }) {
      late Border leftB, rightB, topB, bottomB;
      switch (fmt.borderMode) {
        case ExcelBorderMode.allBorders:
        case ExcelBorderMode.thickAllBorders:
          leftB = gridBorder;
          rightB = gridBorder;
          topB = gridBorder;
          bottomB = isHeader ? headerBottomBorder : gridBorder;
        case ExcelBorderMode.outerAndHeader:
          leftB = isFirstCol ? outerBorder : noBorder;
          rightB = isLastCol ? outerBorder : noBorder;
          topB = isHeader ? outerBorder : noBorder;
          bottomB = isHeader
              ? headerBottomBorder
              : (isLastDataRow ? outerBorder : noBorder);
        case ExcelBorderMode.headerOnly:
          leftB = noBorder;
          rightB = noBorder;
          topB = noBorder;
          bottomB = isHeader ? headerBottomBorder : noBorder;
        case ExcelBorderMode.none:
          leftB = noBorder;
          rightB = noBorder;
          topB = noBorder;
          bottomB = noBorder;
      }
      return CellStyle(
        bold: isHeader,
        fontFamily: fmt.fontFamily,
        fontSize: isHeader ? fmt.headerFontSize : fmt.dataFontSize,
        fontColorHex: ExcelColor.fromHexString(
          isHeader ? resolvedHeaderFg : '#0F172A',
        ),
        backgroundColorHex: ExcelColor.fromHexString(bgHex),
        horizontalAlign: align,
        verticalAlign: VerticalAlign.Center,
        textWrapping: TextWrapping.WrapText,
        leftBorder: leftB,
        rightBorder: rightB,
        topBorder: topB,
        bottomBorder: bottomB,
      );
    }

    var dataVisualIdx = 0;
    for (var r = headerRowIdx; r < maxRow; r++) {
      final rowValues = List<CellValue?>.generate(
        activeColCount,
        (c) => sheet
            .cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r))
            .value,
      );
      final hasContent =
          rowValues.any((v) => _cellToString(v).trim().isNotEmpty);
      if (r != headerRowIdx && !hasContent) continue;

      var maxLinesInRow = 1;
      for (var c = 0; c < activeColCount; c++) {
        final txt = _cellToString(rowValues[c]);
        maxLinesInRow = math.max(
          maxLinesInRow,
          estimateLines(txt, fittedColWidths[c]),
        );
      }

      if (r == headerRowIdx) {
        final headerHeight =
            (maxLinesInRow * (fmt.headerFontSize * 1.55) + 12)
                .clamp(28.0, 80.0);
        sheet.setRowHeight(r, headerHeight);
        for (var c = 0; c < activeColCount; c++) {
          sheet.updateCell(
            CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r),
            rowValues[c] ?? TextCellValue(''),
            cellStyle: buildCellStyle(
              isHeader: true,
              bgHex: resolvedHeaderBg,
              align: HorizontalAlign.Center,
              isFirstCol: c == 0,
              isLastCol: c == activeColCount - 1,
              isLastDataRow: lastPopulatedRowIdx == headerRowIdx,
            ),
          );
        }
      } else {
        final dataHeight =
            (maxLinesInRow * (fmt.dataFontSize * 1.50) + 10)
                .clamp(22.0, 140.0);
        sheet.setRowHeight(r, dataHeight);
        final isEven = dataVisualIdx % 2 == 0;
        dataVisualIdx++;
        final rowBg = isEven ? '#FFFFFF' : resolvedOddBg;
        final isLastRow = r == lastPopulatedRowIdx;
        for (var c = 0; c < activeColCount; c++) {
          final val = rowValues[c];
          final isNum = val is IntCellValue || val is DoubleCellValue;
          sheet.updateCell(
            CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r),
            val ?? TextCellValue(''),
            cellStyle: buildCellStyle(
              isHeader: false,
              bgHex: rowBg,
              align: isNum ? HorizontalAlign.Right : HorizontalAlign.Left,
              isFirstCol: c == 0,
              isLastCol: c == activeColCount - 1,
              isLastDataRow: isLastRow,
            ),
          );
        }
      }
    }

    for (var c = 0; c < activeColCount; c++) {
      sheet.setColumnWidth(c, fittedColWidths[c]);
    }
  }
}
