import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

// ignore: depend_on_referenced_packages
import 'package:archive/archive.dart';
import 'package:csv/csv.dart';
import 'package:path/path.dart' as p;
import 'package:printing/printing.dart';
// ignore: depend_on_referenced_packages
import 'package:xml/xml.dart';

import '../../domain/entities/scanning.dart';
import 'ai_vision_ocr_service.dart';
import 'ocr_service.dart';
import 'table_detector_service.dart';
import 'universal_spreadsheet_parser.dart';

/// Result of inspecting or extracting an uploaded file of any supported format
/// (`Excel`, `CSV`, `PDF`, `PPTX`/`PPT`, `DOCX`, `TXT`, `JSON`, `HTML`, `JPG`/`PNG`).
class DocumentImportExtraction {
  final String sourceFileName;
  final String suggestedSheetTitle;
  final String formatLabel;
  final bool isDirectWorkbook;
  final DetectedTableGrid? tableGrid;
  final OcrRecognitionResult? ocrResult;
  final Uint8List? previewImageBytes;
  final String summaryLabel;

  const DocumentImportExtraction({
    required this.sourceFileName,
    required this.suggestedSheetTitle,
    required this.formatLabel,
    required this.isDirectWorkbook,
    this.tableGrid,
    this.ocrResult,
    this.previewImageBytes,
    required this.summaryLabel,
  });
}

/// Converts PDFs, PowerPoint decks (`.pptx`/`.ppt`), Word docs (`.docx`),
/// plain/structured text (`.txt`, `.json`, `.html`, `.xml`), and images
/// (`.jpg`, `.png`, `.webp`, `.bmp`) into structured Excel-ready grids so the
/// user can inspect every row, column, and cell color in [ScanToSheetPopup]
/// before confirming conversion to `.xlsx`.
class DocumentImportService {
  const DocumentImportService();

  static const Set<String> nativeSpreadsheetExtensions = {
    '.xlsx',
    '.xlsm',
    '.xltx',
    '.xltm',
    '.xlam',
    '.ods',
    '.fods',
    '.csv',
    '.tsv',
    '.tab',
    '.prn',
    '.dat',
  };

  static const Set<String> imageExtensions = {
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
    '.bmp',
    '.heic',
    '.heif',
  };

  static const Set<String> supportedDocumentExtensions = {
    '.xlsx',
    '.xlsm',
    '.csv',
    '.tsv',
    '.tab',
    '.prn',
    '.dat',
    '.xls',
    '.ods',
    '.fods',
    '.xltx',
    '.xltm',
    '.xlam',
    '.pdf',
    '.pptx',
    '.ppt',
    '.docx',
    '.doc',
    '.odt',
    '.odp',
    '.rtf',
    '.vcf',
    '.txt',
    '.log',
    '.md',
    '.yaml',
    '.yml',
    '.ini',
    '.sql',
    '.json',
    '.xml',
    '.html',
    '.htm',
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
    '.bmp',
    '.heic',
    '.heif',
  };

  static bool isNativeSpreadsheet(String fileName, {Uint8List? bytes}) {
    final ext = p.extension(fileName).toLowerCase();
    if (nativeSpreadsheetExtensions.contains(ext)) {
      if ((ext == '.xlsx' || ext == '.ods') &&
          bytes != null &&
          bytes.isNotEmpty &&
          UniversalSpreadsheetParser.isZipBytes(bytes)) {
        final kind = UniversalSpreadsheetParser.detectZipKind(bytes);
        return kind != 'pptx' && kind != 'docx';
      }
      return true;
    }
    if (bytes != null && bytes.isNotEmpty) {
      if (ext.isEmpty && UniversalSpreadsheetParser.isZipBytes(bytes)) {
        final kind = UniversalSpreadsheetParser.detectZipKind(bytes);
        return kind == 'xlsx' || kind == 'ods' || kind == 'encrypted_ooxml';
      }
      if (ext == '.xls' &&
          (UniversalSpreadsheetParser.isOle2Binary(bytes) ||
              UniversalSpreadsheetParser.isZipBytes(bytes))) {
        return true;
      }
    }
    return false;
  }

  static String resolveExtension(String fileName, Uint8List bytes) {
    final ext = p.extension(fileName).toLowerCase();
    if (ext.isNotEmpty) return ext;
    if (bytes.length >= 5 &&
        bytes[0] == 0x25 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x44 &&
        bytes[3] == 0x46) {
      return '.pdf';
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return '.png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return '.jpg';
    }
    if (bytes.length >= 2 && bytes[0] == 0x50 && bytes[1] == 0x4B) {
      final kind = _detectZipOOxmlKind(bytes);
      if (kind == 'pptx') return '.pptx';
      if (kind == 'docx') return '.docx';
      return '.xlsx';
    }
    return '.txt';
  }

  static String cleanSuggestedTitle(String fileName) {
    final raw = p.basenameWithoutExtension(fileName).trim();
    final cleaned = raw
        .replaceAll(RegExp(r'[^a-zA-Z0-9 _-]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return cleaned.isEmpty ? 'Imported_Sheet' : cleaned;
  }

  /// Extracts tabular rows/columns (or key-value/text details) from any
  /// uploaded file (`.pdf`, `.pptx`, `.ppt`, `.docx`, `.txt`, `.json`,
  /// `.html`, `.xls`, `.jpg`, `.png`, `.xlsx`, `.csv`).
  Future<DocumentImportExtraction> extractFromFile({
    String? sourcePath,
    Uint8List? bytes,
    required String originalFileName,
    OcrService? ocrService,
    TableDetectorService? tableDetector,
    AiVisionOcrService? aiVisionService,
    bool useAiVision = false,
    bool numbersOnly = false,
    String? hintContext,
    void Function(String status)? onProgress,
  }) async {
    Uint8List data;
    if (bytes != null && bytes.isNotEmpty) {
      data = bytes;
    } else if (sourcePath != null && sourcePath.isNotEmpty) {
      final f = File(sourcePath);
      if (!await f.exists()) {
        throw const FormatException('Selected file could not be read.');
      }
      data = await f.readAsBytes();
    } else {
      throw const FormatException('No file bytes or path provided.');
    }

    if (data.isEmpty) {
      throw const FormatException('Selected file is empty.');
    }

    final ext = resolveExtension(originalFileName, data);
    final suggestedTitle = cleanSuggestedTitle(originalFileName);

    if (isNativeSpreadsheet(originalFileName, bytes: data)) {
      return DocumentImportExtraction(
        sourceFileName: originalFileName,
        suggestedSheetTitle: suggestedTitle,
        formatLabel: ext.replaceFirst('.', '').toUpperCase(),
        isDirectWorkbook: true,
        summaryLabel: '${ext.replaceFirst('.', '').toUpperCase()} workbook ready',
      );
    }

    if (ext == '.xls') {
      final grid = _tryExtractMarkupXls(data);
      if (grid != null) {
        return DocumentImportExtraction(
          sourceFileName: originalFileName,
          suggestedSheetTitle: suggestedTitle,
          formatLabel: 'XLS',
          isDirectWorkbook: false,
          tableGrid: grid,
          summaryLabel: 'XLS • ${grid.cells.length} rows × ${grid.colCount} cols',
        );
      }
      final parsedSheets = UniversalSpreadsheetParser.parseBytes(
        data,
        fileName: originalFileName,
      );
      if (parsedSheets.isNotEmpty) {
        return DocumentImportExtraction(
          sourceFileName: originalFileName,
          suggestedSheetTitle: suggestedTitle,
          formatLabel: 'XLS',
          isDirectWorkbook: true,
          summaryLabel: 'XLS • ${parsedSheets.length} sheet(s) ready',
        );
      }
      throw const FormatException(
        'No readable worksheets found inside this .xls file.',
      );
    }

    if (ext == '.pptx') {
      onProgress?.call('Reading PowerPoint slides ($originalFileName)...');
      final grid = extractGridFromPptxBytes(data);
      if (grid.cells.isEmpty) {
        throw const FormatException(
          'No readable text or tables found inside this .pptx presentation.',
        );
      }
      final outGrid = numbersOnly ? TableDetectorService.toNumbersOnlyGrid(grid) : grid;
      return DocumentImportExtraction(
        sourceFileName: originalFileName,
        suggestedSheetTitle: suggestedTitle,
        formatLabel: 'PPTX',
        isDirectWorkbook: false,
        tableGrid: outGrid,
        summaryLabel:
            'PPTX • ${outGrid.cells.length} rows × ${outGrid.colCount} cols',
      );
    }

    if (ext == '.ppt') {
      onProgress?.call('Extracting text from .ppt presentation...');
      final lines = _extractReadableStringsFromLegacyBinary(data);
      final grid = buildGridFromLines(lines, defaultHeaders: const ['Slide / Item', 'Details']);
      if (grid.cells.isEmpty) {
        throw const FormatException(
          'Could not extract text from legacy .ppt binary file. Export as .pptx or .pdf for best accuracy.',
        );
      }
      final outGrid = numbersOnly ? TableDetectorService.toNumbersOnlyGrid(grid) : grid;
      return DocumentImportExtraction(
        sourceFileName: originalFileName,
        suggestedSheetTitle: suggestedTitle,
        formatLabel: 'PPT',
        isDirectWorkbook: false,
        tableGrid: outGrid,
        summaryLabel:
            'PPT • ${outGrid.cells.length} rows × ${outGrid.colCount} cols',
      );
    }

    if (ext == '.docx') {
      onProgress?.call('Reading Word document ($originalFileName)...');
      final grid = extractGridFromDocxBytes(data);
      if (grid.cells.isEmpty) {
        throw const FormatException(
          'No readable tables or text found inside this .docx file.',
        );
      }
      final outGrid = numbersOnly ? TableDetectorService.toNumbersOnlyGrid(grid) : grid;
      return DocumentImportExtraction(
        sourceFileName: originalFileName,
        suggestedSheetTitle: suggestedTitle,
        formatLabel: 'DOCX',
        isDirectWorkbook: false,
        tableGrid: outGrid,
        summaryLabel:
            'DOCX • ${outGrid.cells.length} rows × ${outGrid.colCount} cols',
      );
    }

    if (ext == '.doc') {
      onProgress?.call('Extracting text from .doc Word file...');
      final lines = _extractReadableStringsFromLegacyBinary(data);
      final grid = buildGridFromLines(lines, defaultHeaders: const ['Section', 'Content']);
      if (grid.cells.isEmpty) {
        throw const FormatException(
          'Could not read text from this legacy .doc binary file. Save as .docx or .pdf and try again.',
        );
      }
      final outGrid = numbersOnly ? TableDetectorService.toNumbersOnlyGrid(grid) : grid;
      return DocumentImportExtraction(
        sourceFileName: originalFileName,
        suggestedSheetTitle: suggestedTitle,
        formatLabel: 'DOC',
        isDirectWorkbook: false,
        tableGrid: outGrid,
        summaryLabel: 'DOC • ${outGrid.cells.length} rows × ${outGrid.colCount} cols',
      );
    }

    if (ext == '.odt' || ext == '.odp') {
      onProgress?.call('Reading OpenDocument ($originalFileName)...');
      final grid = _extractGridFromOpenDocumentTextOrSlides(data);
      if (grid.cells.isEmpty) {
        throw FormatException(
          'No readable tables or paragraphs found inside this $ext file.',
        );
      }
      final outGrid = numbersOnly ? TableDetectorService.toNumbersOnlyGrid(grid) : grid;
      final fmtLabel = ext.replaceFirst('.', '').toUpperCase();
      return DocumentImportExtraction(
        sourceFileName: originalFileName,
        suggestedSheetTitle: suggestedTitle,
        formatLabel: fmtLabel,
        isDirectWorkbook: false,
        tableGrid: outGrid,
        summaryLabel:
            '$fmtLabel • ${outGrid.cells.length} rows × ${outGrid.colCount} cols',
      );
    }

    if (ext == '.rtf') {
      onProgress?.call('Reading RTF document ($originalFileName)...');
      final plainText = _stripRtfToPlainLines(
        UniversalSpreadsheetParser.decodeSpreadsheetText(data),
      );
      final grid = extractGridFromTextOrMarkup(plainText, extension: '.txt');
      if (grid.cells.isEmpty) {
        throw const FormatException('No readable text found inside this .rtf file.');
      }
      final outGrid = numbersOnly ? TableDetectorService.toNumbersOnlyGrid(grid) : grid;
      return DocumentImportExtraction(
        sourceFileName: originalFileName,
        suggestedSheetTitle: suggestedTitle,
        formatLabel: 'RTF',
        isDirectWorkbook: false,
        tableGrid: outGrid,
        summaryLabel: 'RTF • ${outGrid.cells.length} rows × ${outGrid.colCount} cols',
      );
    }

    if (ext == '.vcf') {
      onProgress?.call('Extracting contacts ($originalFileName)...');
      final vcfText = UniversalSpreadsheetParser.decodeSpreadsheetText(data);
      final grid = _extractVcfContactsGrid(vcfText);
      if (grid.cells.isEmpty) {
        throw const FormatException('No contacts found in this .vcf file.');
      }
      final outGrid = numbersOnly ? TableDetectorService.toNumbersOnlyGrid(grid) : grid;
      return DocumentImportExtraction(
        sourceFileName: originalFileName,
        suggestedSheetTitle: suggestedTitle,
        formatLabel: 'VCF',
        isDirectWorkbook: false,
        tableGrid: outGrid,
        summaryLabel: 'VCF • ${outGrid.cells.length} contacts',
      );
    }

    if (ext == '.pdf') {
      onProgress?.call('Scanning PDF pages ($originalFileName)...');
      return _extractFromPdfBytes(
        data,
        fileName: originalFileName,
        suggestedTitle: suggestedTitle,
        ocrService: ocrService,
        tableDetector: tableDetector,
        aiVisionService: aiVisionService,
        useAiVision: useAiVision,
        numbersOnly: numbersOnly,
        hintContext: hintContext,
        onProgress: onProgress,
      );
    }

    if (imageExtensions.contains(ext)) {
      onProgress?.call('Scanning image ($originalFileName)...');
      return _extractFromImageBytes(
        data,
        sourcePath: sourcePath,
        fileName: originalFileName,
        suggestedTitle: suggestedTitle,
        formatLabel: ext.replaceFirst('.', '').toUpperCase(),
        ocrService: ocrService,
        tableDetector: tableDetector,
        aiVisionService: aiVisionService,
        useAiVision: useAiVision,
        numbersOnly: numbersOnly,
        hintContext: hintContext,
      );
    }

    if (ext == '.txt' ||
        ext == '.log' ||
        ext == '.md' ||
        ext == '.yaml' ||
        ext == '.yml' ||
        ext == '.ini' ||
        ext == '.sql' ||
        ext == '.json' ||
        ext == '.html' ||
        ext == '.htm' ||
        ext == '.xml') {
      onProgress?.call('Converting ${ext.toUpperCase()} into table rows...');
      final raw = UniversalSpreadsheetParser.decodeSpreadsheetText(data);
      final grid = extractGridFromTextOrMarkup(raw, extension: ext);
      if (grid.cells.isEmpty) {
        throw const FormatException(
          'The selected text/document file has no readable rows.',
        );
      }
      final outGrid = numbersOnly ? TableDetectorService.toNumbersOnlyGrid(grid) : grid;
      return DocumentImportExtraction(
        sourceFileName: originalFileName,
        suggestedSheetTitle: suggestedTitle,
        formatLabel: ext.replaceFirst('.', '').toUpperCase(),
        isDirectWorkbook: false,
        tableGrid: outGrid,
        summaryLabel:
            '${ext.replaceFirst('.', '').toUpperCase()} • ${outGrid.cells.length} rows × ${outGrid.colCount} cols',
      );
    }

    throw FormatException(
      'Unsupported file format "$ext". Supported: Excel/CSV (.xlsx/.xlsm/.xls/.ods/.csv/.tsv/.prn), PDF, Word (.docx/.doc/.odt/.rtf), PPT/PPTX, TXT/JSON/HTML/XML/VCF, and Images.',
    );
  }

  /// Extracts tables and slide text from `.pptx` bytes in slide order.
  static DetectedTableGrid extractGridFromPptxBytes(Uint8List bytes) {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } catch (_) {
      throw const FormatException(
        'Could not open this .pptx file. Make sure it is a valid PowerPoint (.pptx) archive.',
      );
    }

    final slideFiles = archive.files
        .where(
          (f) =>
              f.isFile &&
              RegExp(r'^ppt/slides/slide\d+\.xml$', caseSensitive: false)
                  .hasMatch(f.name),
        )
        .toList()
      ..sort((a, b) => _extractTrailingNumber(a.name).compareTo(_extractTrailingNumber(b.name)));

    final tableGrids = <DetectedTableGrid>[];
    final slideLines = <List<String>>[];

    for (var sIdx = 0; sIdx < slideFiles.length; sIdx++) {
      final slideXmlStr = utf8.decode(
        slideFiles[sIdx].content as List<int>,
        allowMalformed: true,
      );
      final slideNum = _extractTrailingNumber(slideFiles[sIdx].name);
      final doc = XmlDocument.parse(slideXmlStr);

      // Extract any native PowerPoint tables (<a:tbl>) first
      final tables = doc.findAllElements('a:tbl').toList();
      final tablesUnprefixed =
          tables.isNotEmpty ? tables : doc.findAllElements('tbl').toList();
      for (final tbl in tablesUnprefixed) {
        final rows = <List<String>>[];
        final trNodes = tbl.findAllElements('a:tr').isNotEmpty
            ? tbl.findAllElements('a:tr')
            : tbl.findAllElements('tr');
        for (final tr in trNodes) {
          final cells = <String>[];
          final tcNodes = tr.findAllElements('a:tc').isNotEmpty
              ? tr.findAllElements('a:tc')
              : tr.findAllElements('tc');
          for (final tc in tcNodes) {
            final textParts = (tc.findAllElements('a:t').isNotEmpty
                    ? tc.findAllElements('a:t')
                    : tc.findAllElements('t'))
                .map((n) => n.innerText.trim())
                .where((t) => t.isNotEmpty)
                .toList();
            cells.add(textParts.join(' '));
          }
          if (cells.any((c) => c.isNotEmpty)) {
            rows.add(cells);
          }
        }
        if (rows.isNotEmpty) {
          tableGrids.add(_gridFromMatrix(rows, hasHeaderRow: rows.length >= 2));
        }
      }

      // Collect paragraph lines outside tables or from the full slide
      final pNodes = doc.findAllElements('a:p').isNotEmpty
          ? doc.findAllElements('a:p')
          : doc.findAllElements('p');
      final linesOnSlide = <String>[];
      for (final pNode in pNodes) {
        // Skip paragraphs that already belong to an <a:tbl> when tables exist
        if (tablesUnprefixed.isNotEmpty &&
            pNode.ancestors.any(
              (a) => a is XmlElement && (a.name.local == 'tbl'),
            )) {
          continue;
        }
        final runs = (pNode.findAllElements('a:t').isNotEmpty
                ? pNode.findAllElements('a:t')
                : pNode.findAllElements('t'))
            .map((t) => t.innerText.trim())
            .where((t) => t.isNotEmpty)
            .toList();
        final line = runs.join(' ').trim();
        if (line.isNotEmpty && !linesOnSlide.contains(line)) {
          linesOnSlide.add(line);
        }
      }

      if (linesOnSlide.isNotEmpty) {
        final title = linesOnSlide.first;
        if (linesOnSlide.length == 1) {
          slideLines.add(['Slide $slideNum', title, '']);
        } else {
          for (var i = 1; i < linesOnSlide.length; i++) {
            final item = linesOnSlide[i];
            final splitKv = _trySplitKeyValueOrAmount(item);
            if (splitKv != null && splitKv.length >= 2) {
              slideLines.add([
                'Slide $slideNum • $title',
                splitKv[0],
                splitKv.sublist(1).join(' | '),
              ]);
            } else {
              slideLines.add(['Slide $slideNum', title, item]);
            }
          }
        }
      }
    }

    if (tableGrids.isNotEmpty && slideLines.isEmpty) {
      return TableDetectorService.mergeMultiPageGrids(tableGrids);
    }
    if (tableGrids.isNotEmpty &&
        tableGrids.fold<int>(0, (s, g) => s + g.cells.length) >=
            slideLines.length) {
      return TableDetectorService.mergeMultiPageGrids(tableGrids);
    }

    // If slide text lines themselves are delimited tabular lines, parse cleanly
    final rawSlideText = [
      for (final r in slideLines)
        if (r[2].isNotEmpty) r[2] else r[1],
    ];
    final parsedDirect = buildGridFromLines(rawSlideText);
    if (parsedDirect.colCount >= 2 &&
        parsedDirect.cells.length >= 2 &&
        tableGrids.isEmpty) {
      return parsedDirect;
    }

    if (slideLines.isEmpty && tableGrids.isNotEmpty) {
      return TableDetectorService.mergeMultiPageGrids(tableGrids);
    }

    final cleanRows = slideLines.map((r) {
      if (r[2].isEmpty) return [r[0], r[1]];
      return r;
    }).toList();
    final hasThirdCol = cleanRows.any((r) => r.length >= 3 && r[2].isNotEmpty);
    final padded = [
      for (final r in cleanRows)
        hasThirdCol
            ? [
                r[0],
                r.length > 1 ? r[1] : '',
                r.length > 2 ? r[2] : '',
              ]
            : [r[0], r.length > 1 ? r[1] : ''],
    ];
    return _gridFromMatrix(
      padded,
      explicitHeaders: hasThirdCol
          ? const ['Slide', 'Topic / Item', 'Content / Value']
          : const ['Slide', 'Content'],
      hasHeaderRow: false,
    );
  }

  /// Extracts tables and paragraphs from `.docx` bytes.
  static DetectedTableGrid extractGridFromDocxBytes(Uint8List bytes) {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } catch (_) {
      throw const FormatException(
        'Could not open this .docx file. Make sure it is a valid Word (.docx) document.',
      );
    }

    final docFile = archive.files.cast<ArchiveFile?>().firstWhere(
          (f) => f != null && f.name.toLowerCase() == 'word/document.xml',
          orElse: () => null,
        );
    if (docFile == null) {
      throw const FormatException('No readable body found inside .docx document.');
    }

    final xmlStr = utf8.decode(docFile.content as List<int>, allowMalformed: true);
    final doc = XmlDocument.parse(xmlStr);

    final tableGrids = <DetectedTableGrid>[];
    for (final tbl in doc.findAllElements('w:tbl')) {
      final rows = <List<String>>[];
      for (final tr in tbl.findAllElements('w:tr')) {
        final cells = <String>[];
        for (final tc in tr.findAllElements('w:tc')) {
          final txt = tc
              .findAllElements('w:t')
              .map((t) => t.innerText.trim())
              .where((t) => t.isNotEmpty)
              .join(' ');
          cells.add(txt);
        }
        if (cells.any((c) => c.isNotEmpty)) rows.add(cells);
      }
      if (rows.isNotEmpty) {
        tableGrids.add(_gridFromMatrix(rows, hasHeaderRow: rows.length >= 2));
      }
    }

    if (tableGrids.isNotEmpty) {
      return TableDetectorService.mergeMultiPageGrids(tableGrids);
    }

    final lines = <String>[];
    for (final pNode in doc.findAllElements('w:p')) {
      final txt = pNode
          .findAllElements('w:t')
          .map((t) => t.innerText)
          .join('')
          .trim();
      if (txt.isNotEmpty) lines.add(txt);
    }
    return buildGridFromLines(lines);
  }

  /// Extracts readable text lines from pure PDF content streams (including
  /// `FlateDecode` compressed streams) without requiring native libraries.
  static List<String> extractTextLinesFromPdfBytes(Uint8List pdfBytes) {
    final rawLatin = latin1.decode(pdfBytes, allowInvalid: true);
    final lines = <String>[];

    final streamPattern = RegExp(
      r'<<([\s\S]*?)>>\s*stream\r?\n([\s\S]*?)endstream',
      multiLine: true,
      dotAll: true,
    );

    for (final match in streamPattern.allMatches(rawLatin)) {
      final dict = match.group(1) ?? '';
      final rawStreamStr = match.group(2) ?? '';
      if (rawStreamStr.isEmpty) continue;

      final streamBytes = Uint8List.fromList(latin1.encode(rawStreamStr));
      String? decodedContent;

      if (dict.contains('/FlateDecode')) {
        decodedContent = _tryInflateFlateStream(streamBytes);
      } else if (dict.contains('/ASCII85Decode') ||
          dict.contains('/DCTDecode') ||
          dict.contains('/JPXDecode') ||
          dict.contains('/CCITTFaxDecode')) {
        continue;
      } else {
        decodedContent = rawStreamStr;
      }

      if (decodedContent == null ||
          (!decodedContent.contains('Tj') &&
              !decodedContent.contains('TJ') &&
              !decodedContent.contains("'") &&
              !decodedContent.contains('"'))) {
        continue;
      }

      _parsePdfContentStream(decodedContent, lines);
    }

    // Fallback: some minimal PDFs have uncompressed BT..ET blocks outside standard dict match
    if (lines.isEmpty && rawLatin.contains('BT') && rawLatin.contains('ET')) {
      _parsePdfContentStream(rawLatin, lines);
    }

    return lines
        .map(
          (l) => l
              .split('\t')
              .map((cell) => cell.replaceAll(RegExp(r'\s+'), ' ').trim())
              .where((c) => c.isNotEmpty)
              .join('\t'),
        )
        .where((l) => l.isNotEmpty && _looksReadablePdfLine(l))
        .toList();
  }

  static DetectedTableGrid extractGridFromTextOrMarkup(
    String rawText, {
    String extension = '.txt',
  }) {
    final ext = extension.toLowerCase();
    if (ext == '.json') {
      final jsonGrid = _tryExtractJsonGrid(rawText);
      if (jsonGrid != null && jsonGrid.cells.isNotEmpty) return jsonGrid;
    }
    if (ext == '.html' || ext == '.htm') {
      final htmlGrid = _tryExtractHtmlTableGrid(rawText);
      if (htmlGrid != null && htmlGrid.cells.isNotEmpty) return htmlGrid;
    }
    if (ext == '.xml') {
      final xmlGrid = _tryExtractSpreadsheetXmlGrid(rawText);
      if (xmlGrid != null && xmlGrid.cells.isNotEmpty) return xmlGrid;
    }

    final lines = rawText
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    return buildGridFromLines(lines);
  }

  /// Smart multi-delimiter parser converting plain lines (tabs, pipes, CSV,
  /// multi-spaces, key:value, `item - amount`, `item 250`) into a clean grid.
  static DetectedTableGrid buildGridFromLines(
    List<String> rawLines, {
    List<String>? defaultHeaders,
  }) {
    final cleanedLines = rawLines
        .map((l) => l.replaceFirst(RegExp(r'^\s*(?:[-*•]+|\d+[.)])\s+'), '').trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (cleanedLines.isEmpty) {
      return const DetectedTableGrid(
        rowDividers: [0.1, 0.9],
        colDividers: [0.1, 0.9],
        detectedHeaders: ['Item'],
        cells: [],
        cellConfidences: [],
      );
    }

    // Check if consistent CSV when lines have commas and no tabs/pipes
    final hasTabs = cleanedLines.where((l) => l.contains('\t')).length >= 2;
    final hasPipes = cleanedLines.where((l) => l.contains('|')).length >= 2;
    final hasCommas = !hasTabs &&
        !hasPipes &&
        cleanedLines.where((l) => l.contains(',')).length >=
            math.max(2, cleanedLines.length ~/ 2);

    final parsedRows = <List<String>>[];
    if (hasCommas) {
      final csvRows = const CsvToListConverter(
        eol: '\n',
        shouldParseNumbers: false,
      ).convert(cleanedLines.join('\n'));
      for (final row in csvRows) {
        final cells = row.map((e) => e.toString().trim()).toList();
        if (cells.any((c) => c.isNotEmpty)) parsedRows.add(cells);
      }
    }

    if (parsedRows.isEmpty) {
      for (final line in cleanedLines) {
        if (line.contains('\t')) {
          parsedRows.add(line.split('\t').map((c) => c.trim()).toList());
        } else if (line.contains('|')) {
          final cells = line
              .split('|')
              .map((c) => c.trim())
              .where((c) => c.isNotEmpty)
              .toList();
          if (cells.isNotEmpty) parsedRows.add(cells);
        } else if (RegExp(r'\s{2,}').hasMatch(line)) {
          parsedRows.add(
            line.split(RegExp(r'\s{2,}')).map((c) => c.trim()).toList(),
          );
        } else {
          final splitKv = _trySplitKeyValueOrAmount(line);
          if (splitKv != null) {
            parsedRows.add(splitKv);
          } else if (line.contains(',')) {
            parsedRows.add(line.split(',').map((c) => c.trim()).toList());
          } else {
            parsedRows.add([line]);
          }
        }
      }
    }

    if (parsedRows.isEmpty) {
      return const DetectedTableGrid(
        rowDividers: [0.1, 0.9],
        colDividers: [0.1, 0.9],
        detectedHeaders: ['Item'],
        cells: [],
        cellConfidences: [],
      );
    }

    final firstIsHeader = parsedRows.length >= 2 &&
        parsedRows.first.length >= 2 &&
        _looksLikeHeaderRow(parsedRows.first);

    return _gridFromMatrix(
      parsedRows,
      explicitHeaders: firstIsHeader ? null : defaultHeaders,
      hasHeaderRow: firstIsHeader,
    );
  }

  Future<DocumentImportExtraction> _extractFromPdfBytes(
    Uint8List data, {
    required String fileName,
    required String suggestedTitle,
    OcrService? ocrService,
    TableDetectorService? tableDetector,
    AiVisionOcrService? aiVisionService,
    required bool useAiVision,
    required bool numbersOnly,
    String? hintContext,
    void Function(String status)? onProgress,
  }) async {
    final pureLines = extractTextLinesFromPdfBytes(data);
    Uint8List? firstPageThumb;

    // On real Android/iOS devices, capture a quick thumbnail and use raster OCR
    // whenever pure-Dart text extraction finds little/no readable content (e.g.
    // scanned PDFs or subset-font CID PDFs).
    final isFlutterTest = Platform.environment['FLUTTER_TEST'] == 'true';

    if (pureLines.length >= 2) {
      final textGrid = buildGridFromLines(pureLines);
      final looksSubstantial = pureLines.length >= 3 &&
          textGrid.cells.length >= 2 &&
          (textGrid.colCount >= 2 || pureLines.length >= 6);
      if (textGrid.cells.isNotEmpty &&
          (looksSubstantial ||
              isFlutterTest ||
              ocrService == null ||
              tableDetector == null)) {
        if (!isFlutterTest) {
          try {
            await for (final rasterPage in Printing.raster(
              data,
              pages: const [0],
              dpi: 72,
            )) {
              firstPageThumb = await rasterPage.toPng();
              break;
            }
          } catch (_) {}
        }
        final outGrid =
            numbersOnly ? TableDetectorService.toNumbersOnlyGrid(textGrid) : textGrid;
        return DocumentImportExtraction(
          sourceFileName: fileName,
          suggestedSheetTitle: suggestedTitle,
          formatLabel: 'PDF',
          isDirectWorkbook: false,
          tableGrid: outGrid,
          previewImageBytes: firstPageThumb,
          summaryLabel:
              'PDF • ${outGrid.cells.length} rows × ${outGrid.colCount} cols',
        );
      }
    }

    if (!isFlutterTest && (ocrService != null && tableDetector != null)) {
      final pageGrids = <DetectedTableGrid>[];
      var pageIdx = 0;
      const maxPdfPages = 12;
      try {
        await for (final rasterPage in Printing.raster(
          data,
          pages: List<int>.generate(maxPdfPages, (i) => i),
          dpi: 150,
        )) {
          pageIdx++;
          onProgress?.call('OCR scanning PDF page $pageIdx...');
          final pngBytes = await rasterPage.toPng();
          firstPageThumb ??= pngBytes;
          final pageExt = await _extractFromImageBytes(
            pngBytes,
            fileName: '$fileName (Page $pageIdx)',
            suggestedTitle: suggestedTitle,
            formatLabel: 'PDF',
            ocrService: ocrService,
            tableDetector: tableDetector,
            aiVisionService: aiVisionService,
            useAiVision: useAiVision,
            numbersOnly: numbersOnly,
            hintContext: hintContext,
          );
          if (pageExt.tableGrid != null && pageExt.tableGrid!.cells.isNotEmpty) {
            pageGrids.add(pageExt.tableGrid!);
          } else if (pageExt.ocrResult != null &&
              pageExt.ocrResult!.rawText.trim().isNotEmpty) {
            final fallbackGrid =
                TableDetectorService.buildStructuredGridFromOcrResult(
              pageExt.ocrResult!,
            );
            if (fallbackGrid.cells.isNotEmpty) pageGrids.add(fallbackGrid);
          }
        }
      } catch (_) {
        // Ignore out-of-range page termination from PdfRenderer
      }

      if (pageGrids.isNotEmpty) {
        final combined = TableDetectorService.mergeMultiPageGrids(pageGrids);
        final outGrid =
            numbersOnly ? TableDetectorService.toNumbersOnlyGrid(combined) : combined;
        return DocumentImportExtraction(
          sourceFileName: fileName,
          suggestedSheetTitle: suggestedTitle,
          formatLabel: 'PDF',
          isDirectWorkbook: false,
          tableGrid: outGrid,
          previewImageBytes: firstPageThumb,
          summaryLabel:
              'PDF ($pageIdx pages) • ${outGrid.cells.length} rows × ${outGrid.colCount} cols',
        );
      }
    }

    if (pureLines.isNotEmpty) {
      final fallbackGrid = buildGridFromLines(pureLines);
      final outGrid =
          numbersOnly ? TableDetectorService.toNumbersOnlyGrid(fallbackGrid) : fallbackGrid;
      return DocumentImportExtraction(
        sourceFileName: fileName,
        suggestedSheetTitle: suggestedTitle,
        formatLabel: 'PDF',
        isDirectWorkbook: false,
        tableGrid: outGrid,
        previewImageBytes: firstPageThumb,
        summaryLabel:
            'PDF • ${outGrid.cells.length} rows × ${outGrid.colCount} cols',
      );
    }

    throw const FormatException(
      'Could not detect readable text or tables from this PDF. '
      'If it is password-protected, remove the password and upload again.',
    );
  }

  static DetectedTableGrid _extractGridFromOpenDocumentTextOrSlides(
    Uint8List bytes,
  ) {
    final odsTables = UniversalSpreadsheetParser.parseOdsBytes(bytes);
    if (odsTables.isNotEmpty) {
      final firstRows = odsTables.values.first;
      if (firstRows.length >= 2 ||
          (firstRows.isNotEmpty && firstRows.first.length >= 2)) {
        return _gridFromMatrix(firstRows, hasHeaderRow: firstRows.length >= 2);
      }
    }
    try {
      final archive = ZipDecoder().decodeBytes(bytes);
      final content = archive.files.cast<ArchiveFile?>().firstWhere(
            (f) => f != null && f.name.toLowerCase() == 'content.xml',
            orElse: () => null,
          );
      if (content != null) {
        final rawXml = UniversalSpreadsheetParser.decodeSpreadsheetText(
          Uint8List.fromList(content.content as List<int>),
        );
        final doc = XmlDocument.parse(rawXml);
        final lines = <String>[];
        for (final node in doc.descendants.whereType<XmlElement>()) {
          if (node.name.local == 'p' || node.name.local == 'h') {
            final t = node.innerText.trim();
            if (t.isNotEmpty) lines.add(t);
          }
        }
        return buildGridFromLines(lines);
      }
    } catch (_) {}
    return const DetectedTableGrid(
      rowDividers: [0.1, 0.9],
      colDividers: [0.1, 0.9],
      detectedHeaders: ['Item'],
      cells: [],
      cellConfidences: [],
    );
  }

  static String _stripRtfToPlainLines(String rtf) {
    if (!rtf.trimLeft().startsWith(r'{\rtf')) return rtf;
    var s = rtf
        .replaceAll(
          RegExp(r'\{\\(?:fonttbl|colortbl|stylesheet|info|pict|object)\b[^{}]*(?:\{[^{}]*\}[^{}]*)*\}'),
          ' ',
        )
        .replaceAll(r'\tab', '\t')
        .replaceAll(r'\cell', '\t')
        .replaceAll(RegExp(r'\\(?:par|line|row)\b\s?'), '\n')
        .replaceAllMapped(
          RegExp(r"\\'([0-9a-fA-F]{2})"),
          (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)),
        )
        .replaceAllMapped(
          RegExp(r'\\u(-?\d+)\??'),
          (m) {
            var code = int.tryParse(m.group(1)!) ?? 32;
            if (code < 0) code += 65536;
            return String.fromCharCode(code);
          },
        )
        .replaceAll(RegExp(r'\\[a-zA-Z]+-?\d*\s?'), '')
        .replaceAll('{', '')
        .replaceAll('}', '');
    return s
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .join('\n');
  }

  static DetectedTableGrid _extractVcfContactsGrid(String raw) {
    final rows = <List<String>>[
      ['Name', 'Phone', 'Email', 'Company'],
    ];
    final blocks = raw.split(RegExp(r'END:VCARD', caseSensitive: false));
    for (final block in blocks) {
      if (!block.toUpperCase().contains('BEGIN:VCARD')) continue;
      String name = '';
      String phone = '';
      String email = '';
      String org = '';
      for (final line in block.split(RegExp(r'\r?\n'))) {
        final t = line.trim();
        final upper = t.toUpperCase();
        final colon = t.indexOf(':');
        if (colon <= 0) continue;
        final val = t.substring(colon + 1).trim();
        if (upper.startsWith('FN:') || upper.startsWith('FN;')) {
          if (name.isEmpty) name = val;
        } else if (upper.startsWith('TEL:') || upper.startsWith('TEL;')) {
          if (phone.isEmpty) phone = val;
        } else if (upper.startsWith('EMAIL:') || upper.startsWith('EMAIL;')) {
          if (email.isEmpty) email = val;
        } else if (upper.startsWith('ORG:') || upper.startsWith('ORG;')) {
          if (org.isEmpty) org = val.replaceAll(';', ' ').trim();
        }
      }
      if (name.isNotEmpty || phone.isNotEmpty || email.isNotEmpty) {
        rows.add([name, phone, email, org]);
      }
    }
    if (rows.length <= 1) {
      return const DetectedTableGrid(
        rowDividers: [0.1, 0.9],
        colDividers: [0.1, 0.9],
        detectedHeaders: ['Name'],
        cells: [],
        cellConfidences: [],
      );
    }
    return _gridFromMatrix(rows, hasHeaderRow: true);
  }

  Future<DocumentImportExtraction> _extractFromImageBytes(
    Uint8List rawBytes, {
    String? sourcePath,
    required String fileName,
    required String suggestedTitle,
    required String formatLabel,
    OcrService? ocrService,
    TableDetectorService? tableDetector,
    AiVisionOcrService? aiVisionService,
    required bool useAiVision,
    required bool numbersOnly,
    String? hintContext,
  }) async {
    // Fast single-pass parallel path: native ML Kit OCR + C++ 480px Skia
    // divider detection overlap concurrently (~200-500ms), never running a
    // redundant second ML Kit pass when tables or text are already extracted.
    if (ocrService != null) {
      final colType =
          numbersOnly ? ColumnValueType.number : ColumnValueType.text;
      final (ocrBundle, dividers) = await (
        ocrService.recognizeTableAndFullResult(
          imageBytes: rawBytes,
          valueType: colType,
          sourceFilePath: sourcePath,
        ),
        tableDetector != null
            ? tableDetector.detectRawDividers(rawBytes)
            : Future<(List<double>, List<double>, bool, bool)>.value((
                const [0.08, 0.50, 0.90],
                const [0.06, 0.34, 0.72, 0.94],
                false,
                false,
              )),
      ).wait;

      final elems = ocrBundle.tableElements;
      final fullOcr = ocrBundle.fullResult;
      if (elems.isNotEmpty) {
        var grid = TableDetectorService.buildGridFromOcrElements(
          rowDividers: dividers.$1,
          colDividers: dividers.$2,
          hasDetectedRowLines: dividers.$3,
          hasDetectedColLines: dividers.$4,
          ocrElements: elems,
        );
        if (TableDetectorService.isCoherentTableGrid(grid) &&
            !TableDetectorService.isLikelyGarbledOrSparseOcr(grid)) {
          grid = TableDetectorService.predictSemanticHeadersAndRelations(grid);
          final finalGrid =
              numbersOnly ? TableDetectorService.toNumbersOnlyGrid(grid) : grid;
          return DocumentImportExtraction(
            sourceFileName: fileName,
            suggestedSheetTitle: suggestedTitle,
            formatLabel: formatLabel,
            isDirectWorkbook: false,
            tableGrid: finalGrid,
            ocrResult: fullOcr,
            previewImageBytes: rawBytes,
            summaryLabel:
                '$formatLabel • ${finalGrid.cells.length} rows × ${finalGrid.colCount} cols',
          );
        }
      }

      // Reuse already-recognized text/receipt/KV data without calling ML Kit again.
      if (fullOcr.rawText.trim().isNotEmpty ||
          fullOcr.extractedLines.isNotEmpty) {
        final fallbackGrid = numbersOnly
            ? TableDetectorService.buildNumbersGridFromText(fullOcr.rawText)
            : TableDetectorService.buildStructuredGridFromOcrResult(fullOcr);
        if (fallbackGrid.cells.isNotEmpty &&
            !TableDetectorService.isLikelyGarbledOrSparseOcr(fallbackGrid)) {
          final predicted =
              TableDetectorService.predictSemanticHeadersAndRelations(
            fallbackGrid,
          );
          return DocumentImportExtraction(
            sourceFileName: fileName,
            suggestedSheetTitle: suggestedTitle,
            formatLabel: formatLabel,
            isDirectWorkbook: false,
            tableGrid: predicted,
            ocrResult: fullOcr,
            previewImageBytes: rawBytes,
            summaryLabel:
                '$formatLabel • ${predicted.cells.length} rows × ${predicted.colCount} cols',
          );
        }
      }

      if (useAiVision &&
          aiVisionService != null &&
          await aiVisionService.hasConfiguredApiKey()) {
        try {
          final aiGrid = await aiVisionService.extractStructuredTableWithAi(
            imageBytes: rawBytes,
            hintContext: hintContext,
          );
          if (aiGrid.cells.any((r) => r.any((c) => c.trim().isNotEmpty))) {
            final finalGrid = numbersOnly
                ? TableDetectorService.toNumbersOnlyGrid(aiGrid)
                : aiGrid;
            return DocumentImportExtraction(
              sourceFileName: fileName,
              suggestedSheetTitle: suggestedTitle,
              formatLabel: formatLabel,
              isDirectWorkbook: false,
              tableGrid: finalGrid,
              previewImageBytes: rawBytes,
              summaryLabel:
                  '$formatLabel (AI) • ${finalGrid.cells.length} rows × ${finalGrid.colCount} cols',
            );
          }
        } catch (_) {}
      }

      if (fullOcr.rawText.trim().isEmpty && fullOcr.extractedLines.isEmpty) {
        throw const FormatException(
          'No readable text or numbers detected in this image.',
        );
      }

      final fallbackGrid = numbersOnly
          ? TableDetectorService.buildNumbersGridFromText(fullOcr.rawText)
          : TableDetectorService.buildStructuredGridFromOcrResult(fullOcr);
      if (fallbackGrid.cells.isNotEmpty) {
        final predicted =
            TableDetectorService.predictSemanticHeadersAndRelations(
          fallbackGrid,
        );
        return DocumentImportExtraction(
          sourceFileName: fileName,
          suggestedSheetTitle: suggestedTitle,
          formatLabel: formatLabel,
          isDirectWorkbook: false,
          tableGrid: predicted,
          ocrResult: fullOcr,
          previewImageBytes: rawBytes,
          summaryLabel:
              '$formatLabel • ${predicted.cells.length} rows × ${predicted.colCount} cols',
        );
      }
      return DocumentImportExtraction(
        sourceFileName: fileName,
        suggestedSheetTitle: suggestedTitle,
        formatLabel: formatLabel,
        isDirectWorkbook: false,
        ocrResult: fullOcr,
        previewImageBytes: rawBytes,
        summaryLabel: '$formatLabel • Text / Fields scanned',
      );
    }

    if (useAiVision && aiVisionService != null) {
      if (await aiVisionService.hasConfiguredApiKey()) {
        try {
          final aiGrid = await aiVisionService.extractStructuredTableWithAi(
            imageBytes: rawBytes,
            hintContext: hintContext,
          );
          if (aiGrid.cells.any((r) => r.any((c) => c.trim().isNotEmpty))) {
            final finalGrid =
                numbersOnly ? TableDetectorService.toNumbersOnlyGrid(aiGrid) : aiGrid;
            return DocumentImportExtraction(
              sourceFileName: fileName,
              suggestedSheetTitle: suggestedTitle,
              formatLabel: formatLabel,
              isDirectWorkbook: false,
              tableGrid: finalGrid,
              previewImageBytes: rawBytes,
              summaryLabel:
                  '$formatLabel (AI) • ${finalGrid.cells.length} rows × ${finalGrid.colCount} cols',
            );
          }
        } catch (_) {}
      }
    }

    throw const FormatException('OCR service unavailable for image import.');
  }

  static String? _detectZipOOxmlKind(Uint8List bytes) {
    try {
      final archive = ZipDecoder().decodeBytes(bytes);
      for (final f in archive.files) {
        final n = f.name.toLowerCase();
        if (n.startsWith('ppt/')) return 'pptx';
        if (n.startsWith('word/')) return 'docx';
        if (n.startsWith('xl/')) return 'xlsx';
      }
    } catch (_) {}
    return null;
  }

  static int _extractTrailingNumber(String text) {
    final m = RegExp(r'(\d+)\.xml$', caseSensitive: false).firstMatch(text);
    return m != null ? int.tryParse(m.group(1)!) ?? 0 : 0;
  }

  static List<String>? _trySplitKeyValueOrAmount(String line) {
    if (line.contains(' - ')) {
      final parts =
          line.split(RegExp(r'\s+-\s+')).map((c) => c.trim()).toList();
      if (parts.length >= 2 && parts.every((p) => p.isNotEmpty)) return parts;
    }
    if (line.contains(': ')) {
      final parts = line.split(RegExp(r':\s+')).map((c) => c.trim()).toList();
      if (parts.length >= 2 && parts.every((p) => p.isNotEmpty)) return parts;
    }
    if (line.contains('=') && !line.contains('==')) {
      final parts = line.split('=').map((c) => c.trim()).toList();
      if (parts.length >= 2 && parts.every((p) => p.isNotEmpty)) return parts;
    }
    final trailingAmt = RegExp(
      r'^(.+?)\s+[₹$€£]?\s*(\d+(?:,\d{3})*(?:\.\d{1,2})?)$',
    ).firstMatch(line);
    if (trailingAmt != null && trailingAmt.group(1)!.trim().length >= 2) {
      return [
        trailingAmt.group(1)!.trim(),
        trailingAmt.group(2)!.replaceAll(',', ''),
      ];
    }
    return null;
  }

  static bool _looksLikeHeaderRow(List<String> row) {
    var hasAlpha = false;
    var numericCount = 0;
    for (final cell in row) {
      final t = cell.trim();
      if (t.isEmpty) continue;
      if (RegExp(r'[a-zA-Z\u0B80-\u0BFF]').hasMatch(t)) hasAlpha = true;
      if (double.tryParse(t.replaceAll(RegExp(r'[₹$,%\s]'), '')) != null) {
        numericCount++;
      }
    }
    return hasAlpha && numericCount == 0;
  }

  static DetectedTableGrid _gridFromMatrix(
    List<List<String>> matrix, {
    List<String>? explicitHeaders,
    required bool hasHeaderRow,
  }) {
    if (matrix.isEmpty) {
      return const DetectedTableGrid(
        rowDividers: [0.1, 0.9],
        colDividers: [0.1, 0.9],
        detectedHeaders: ['Column A'],
        cells: [],
        cellConfidences: [],
      );
    }
    var maxCols = 0;
    for (final r in matrix) {
      if (r.length > maxCols) maxCols = r.length;
    }
    if (maxCols == 0) maxCols = 1;

    final headers = <String>[];
    final bodyRows = <List<String>>[];

    if (hasHeaderRow && matrix.length >= 2) {
      for (var c = 0; c < maxCols; c++) {
        final h = c < matrix.first.length ? matrix.first[c].trim() : '';
        headers.add(h.isNotEmpty ? h : 'Column ${c + 1}');
      }
      for (var r = 1; r < matrix.length; r++) {
        bodyRows.add([
          for (var c = 0; c < maxCols; c++)
            c < matrix[r].length ? matrix[r][c].trim() : '',
        ]);
      }
    } else {
      for (var c = 0; c < maxCols; c++) {
        if (explicitHeaders != null && c < explicitHeaders.length) {
          headers.add(explicitHeaders[c]);
        } else {
          headers.add(maxCols == 1 ? 'Details' : 'Column ${c + 1}');
        }
      }
      for (final row in matrix) {
        bodyRows.add([
          for (var c = 0; c < maxCols; c++)
            c < row.length ? row[c].trim() : '',
        ]);
      }
    }

    final cleanRows = [
      for (final r in bodyRows)
        if (r.any((c) => c.isNotEmpty)) r,
    ];

    final rDivs = List<double>.generate(
      math.max(2, cleanRows.length + 1),
      (idx) => double.parse(
        (0.05 + 0.90 * idx / math.max(1, cleanRows.length)).toStringAsFixed(3),
      ),
    );
    final cDivs = List<double>.generate(
      maxCols + 1,
      (idx) => double.parse(
        (0.04 + 0.92 * idx / maxCols).toStringAsFixed(3),
      ),
    );

    final rawGrid = DetectedTableGrid(
      rowDividers: rDivs,
      colDividers: cDivs,
      detectedHeaders: headers,
      cells: cleanRows,
      cellConfidences: [
        for (var r = 0; r < cleanRows.length; r++)
          List<double>.filled(maxCols, 0.96),
      ],
    );

    // Run semantic header prediction only if headers are generic
    final genericHeaders = headers.every(
      (h) => h.startsWith('Column ') || h == 'Details',
    );
    return genericHeaders
        ? TableDetectorService.predictSemanticHeadersAndRelations(rawGrid)
        : rawGrid;
  }

  static DetectedTableGrid? _tryExtractJsonGrid(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List && decoded.isNotEmpty) {
        if (decoded.every((e) => e is Map)) {
          final keys = <String>[];
          for (final item in decoded) {
            for (final k in (item as Map).keys) {
              final ks = k.toString();
              if (!keys.contains(ks)) keys.add(ks);
            }
          }
          if (keys.isNotEmpty) {
            final rows = [
              for (final item in decoded)
                [
                  for (final k in keys)
                    (item as Map)[k]?.toString() ?? '',
                ],
            ];
            return _gridFromMatrix(
              rows,
              explicitHeaders: keys,
              hasHeaderRow: false,
            );
          }
        } else if (decoded.every((e) => e is List)) {
          final rows = [
            for (final r in decoded)
              (r as List).map((e) => e.toString()).toList(),
          ];
          return _gridFromMatrix(rows, hasHeaderRow: rows.length >= 2);
        }
      } else if (decoded is Map && decoded.isNotEmpty) {
        final rows = [
          for (final e in decoded.entries)
            [e.key.toString(), e.value?.toString() ?? ''],
        ];
        return _gridFromMatrix(
          rows,
          explicitHeaders: const ['Key', 'Value'],
          hasHeaderRow: false,
        );
      }
    } catch (_) {}
    return null;
  }

  static DetectedTableGrid? _tryExtractHtmlTableGrid(String raw) {
    final rows = <List<String>>[];
    final trRegex = RegExp(r'<tr\b[^>]*>([\s\S]*?)</tr>', caseSensitive: false);
    final tdRegex =
        RegExp(r'<t[hd]\b[^>]*>([\s\S]*?)</t[hd]>', caseSensitive: false);
    for (final tr in trRegex.allMatches(raw)) {
      final cells = <String>[];
      for (final td in tdRegex.allMatches(tr.group(1) ?? '')) {
        final text = (td.group(1) ?? '')
            .replaceAll(RegExp(r'<[^>]+>'), ' ')
            .replaceAll('&nbsp;', ' ')
            .replaceAll('&amp;', '&')
            .replaceAll('&lt;', '<')
            .replaceAll('&gt;', '>')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        cells.add(text);
      }
      if (cells.any((c) => c.isNotEmpty)) rows.add(cells);
    }
    if (rows.isNotEmpty) {
      return _gridFromMatrix(rows, hasHeaderRow: rows.length >= 2);
    }
    // Strip HTML tags as fallback lines
    final plain = raw
        .replaceAll(RegExp(r'<script[\s\S]*?</script>', caseSensitive: false), '')
        .replaceAll(RegExp(r'<style[\s\S]*?</style>', caseSensitive: false), '')
        .replaceAll(RegExp(r'</(p|div|li|h\d|br)\s*>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]+>'), ' ');
    return buildGridFromLines(plain.split('\n'));
  }

  static DetectedTableGrid? _tryExtractSpreadsheetXmlGrid(String raw) {
    try {
      final doc = XmlDocument.parse(raw);
      final rows = <List<String>>[];
      for (final rowNode in doc.findAllElements('Row')) {
        final rowCells = <String>[];
        for (final cellNode in rowNode.findElements('Cell')) {
          final data = cellNode.findElements('Data').firstOrNull?.innerText ??
              cellNode.innerText;
          rowCells.add(data.trim());
        }
        if (rowCells.any((c) => c.isNotEmpty)) rows.add(rowCells);
      }
      if (rows.isNotEmpty) {
        return _gridFromMatrix(rows, hasHeaderRow: rows.length >= 2);
      }
    } catch (_) {}
    return null;
  }

  static DetectedTableGrid? _tryExtractMarkupXls(Uint8List bytes) {
    final prefix = latin1
        .decode(bytes.sublist(0, math.min(bytes.length, 512)), allowInvalid: true)
        .toLowerCase();
    if (prefix.contains('<html') || prefix.contains('<table')) {
      return _tryExtractHtmlTableGrid(utf8.decode(bytes, allowMalformed: true));
    }
    if (prefix.contains('<?xml') || prefix.contains('workbook')) {
      return _tryExtractSpreadsheetXmlGrid(
        utf8.decode(bytes, allowMalformed: true),
      );
    }
    return null;
  }

  static List<String> _extractReadableStringsFromLegacyBinary(Uint8List bytes) {
    final out = <String>[];
    final buf = StringBuffer();
    for (final b in bytes) {
      if ((b >= 32 && b <= 126) || b == 9) {
        buf.writeCharCode(b);
      } else {
        final s = buf.toString().trim();
        buf.clear();
        if (s.length >= 4 &&
            RegExp(r'[a-zA-Z0-9]').hasMatch(s) &&
            !s.startsWith('Root Entry') &&
            !s.contains('Microsoft') &&
            !s.contains('PowerPoint')) {
          out.add(s);
        }
      }
    }
    return out;
  }

  static String? _tryInflateFlateStream(Uint8List bytes) {
    try {
      final decoded = zlib.decode(bytes);
      return latin1.decode(decoded, allowInvalid: true);
    } catch (_) {}
    try {
      final rawDecoded = ZLibCodec(raw: true).decode(bytes);
      return latin1.decode(rawDecoded, allowInvalid: true);
    } catch (_) {}
    return null;
  }

  static void _parsePdfContentStream(String content, List<String> outLines) {
    final tokenRegex = RegExp(
      r'\b(q|Q|BT|ET|T\*)\b|'
      r'(-?\d+(?:\.\d+)?)\s+(-?\d+(?:\.\d+)?)\s+(-?\d+(?:\.\d+)?)\s+(-?\d+(?:\.\d+)?)\s+(-?\d+(?:\.\d+)?)\s+(-?\d+(?:\.\d+)?)\s+(cm|Tm)\b|'
      r'(-?\d+(?:\.\d+)?)\s+(-?\d+(?:\.\d+)?)\s+(Td|TD)\b|'
      r'(-?\d+(?:\.\d+)?)\s+TL\b|'
      r'\(((?:\\.|[^\\()])*)\)\s*(?:Tj|' "'" r'|")|'
      r'\[((?:[^\[\]]|\((?:\\.|[^\\()])*\))*)\]\s*TJ',
    );

    final cmStack = <(double dx, double dy)>[(0.0, 0.0)];
    var inText = false;
    var textX = 0.0;
    var textY = 0.0;
    var lineStartX = 0.0;
    var leading = 14.0;
    var hasPosition = false;
    final fragments = <({double x, double y, String text, int order})>[];
    final fallbackLines = <String>[];
    final unpositioned = StringBuffer();
    var orderSeq = 0;

    void flushUnpositioned() {
      final t = unpositioned.toString().trim();
      unpositioned.clear();
      if (t.isNotEmpty) fallbackLines.add(t);
    }

    for (final m in tokenRegex.allMatches(content)) {
      final kw = m.group(1);
      if (kw == 'q') {
        cmStack.add(cmStack.last);
        continue;
      } else if (kw == 'Q') {
        if (cmStack.length > 1) cmStack.removeLast();
        continue;
      } else if (kw == 'BT') {
        inText = true;
        textX = 0.0;
        textY = 0.0;
        lineStartX = 0.0;
        hasPosition = false;
        continue;
      } else if (kw == 'ET') {
        inText = false;
        flushUnpositioned();
        continue;
      } else if (kw == 'T*' && inText) {
        textX = lineStartX;
        textY -= leading;
        hasPosition = true;
        continue;
      }

      final matrixOp = m.group(8);
      if (matrixOp == 'cm') {
        final tx = double.tryParse(m.group(6) ?? '0') ?? 0.0;
        final ty = double.tryParse(m.group(7) ?? '0') ?? 0.0;
        final cur = cmStack.last;
        cmStack[cmStack.length - 1] = (cur.$1 + tx, cur.$2 + ty);
        continue;
      } else if (matrixOp == 'Tm' && inText) {
        textX = double.tryParse(m.group(6) ?? '0') ?? 0.0;
        textY = double.tryParse(m.group(7) ?? '0') ?? 0.0;
        lineStartX = textX;
        hasPosition = true;
        continue;
      }

      final tdOp = m.group(11);
      if ((tdOp == 'Td' || tdOp == 'TD') && inText) {
        final dx = double.tryParse(m.group(9) ?? '0') ?? 0.0;
        final dy = double.tryParse(m.group(10) ?? '0') ?? 0.0;
        textX = (hasPosition ? lineStartX : 0.0) + dx;
        textY = (hasPosition ? textY : 0.0) + dy;
        lineStartX = textX;
        if (tdOp == 'TD' && dy != 0) leading = dy.abs();
        hasPosition = true;
        continue;
      }

      if (m.group(12) != null) {
        final tl = double.tryParse(m.group(12)!);
        if (tl != null && tl.abs() > 0.5) leading = tl.abs();
        continue;
      }

      if (!inText) continue;

      String chunk = '';
      if (m.group(13) != null) {
        chunk = _unescapePdfString(m.group(13)!);
      } else if (m.group(14) != null) {
        final buf = StringBuffer();
        final partRegex = RegExp(r'\(((?:\\.|[^\\()])*)\)|(-?\d+(?:\.\d+)?)');
        for (final part in partRegex.allMatches(m.group(14)!)) {
          if (part.group(1) != null) {
            buf.write(_unescapePdfString(part.group(1)!));
          } else if (part.group(2) != null) {
            final kern = double.tryParse(part.group(2)!) ?? 0;
            if (kern <= -180 && buf.isNotEmpty) buf.write(' ');
          }
        }
        chunk = buf.toString();
      }
      if (chunk.trim().isEmpty) continue;

      if (hasPosition || cmStack.last.$1 != 0.0 || cmStack.last.$2 != 0.0) {
        final absX = textX + cmStack.last.$1;
        final absY = textY + cmStack.last.$2;
        fragments.add((
          x: absX,
          y: absY,
          text: chunk.trim(),
          order: orderSeq++,
        ));
        textX += chunk.length * 4.2;
      } else {
        unpositioned.write(chunk);
      }
    }
    flushUnpositioned();

    if (fragments.isNotEmpty) {
      // Sort descending by Y (top of PDF page -> bottom), preserving stream order on ties.
      fragments.sort((a, b) {
        final dy = b.y.compareTo(a.y);
        return dy != 0 ? dy : a.order.compareTo(b.order);
      });
      final rows = <List<({double x, double y, String text, int order})>>[];
      final rowYs = <double>[];
      for (final f in fragments) {
        var placed = false;
        for (var i = rows.length - 1; i >= 0; i--) {
          if ((f.y - rowYs[i]).abs() <= 3.2) {
            rows[i].add(f);
            placed = true;
            break;
          }
          if (rowYs[i] - f.y > 6.5) break;
        }
        if (!placed) {
          rows.add([f]);
          rowYs.add(f.y);
        }
      }
      for (final row in rows) {
        row.sort((a, b) {
          final dx = a.x.compareTo(b.x);
          return dx != 0 ? dx : a.order.compareTo(b.order);
        });
        final sb = StringBuffer();
        double? prevX;
        for (final cell in row) {
          if (prevX != null) {
            final jump = cell.x - prevX;
            sb.write(jump > 10.0 ? '\t' : ' ');
          }
          sb.write(cell.text);
          prevX = cell.x + cell.text.length * 4.2;
        }
        final line = sb.toString().trim();
        if (line.isNotEmpty) outLines.add(line);
      }
    }
    outLines.addAll(fallbackLines);
  }

  static String _unescapePdfString(String s) {
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (s[i] == r'\' && i + 1 < s.length) {
        i++;
        final next = s[i];
        switch (next) {
          case 'n':
            buf.write('\n');
          case 'r':
            buf.write(' ');
          case 't':
            buf.write('  ');
          case 'b':
          case 'f':
            break;
          default:
            if (next.codeUnitAt(0) >= 48 && next.codeUnitAt(0) <= 55) {
              var oct = next;
              for (var k = 0; k < 2 && i + 1 < s.length; k++) {
                final c = s[i + 1].codeUnitAt(0);
                if (c >= 48 && c <= 55) {
                  oct += s[i + 1];
                  i++;
                } else {
                  break;
                }
              }
              final code = int.tryParse(oct, radix: 8) ?? 32;
              if (code >= 32) buf.writeCharCode(code);
            } else {
              buf.write(next);
            }
        }
      } else {
        buf.write(s[i]);
      }
    }
    return buf.toString();
  }

  static bool _looksReadablePdfLine(String s) {
    var readable = 0;
    var control = 0;
    for (final rune in s.runes) {
      if (rune < 32 && rune != 9 && rune != 10) {
        control++;
      } else if ((rune >= 48 && rune <= 57) ||
          (rune >= 65 && rune <= 90) ||
          (rune >= 97 && rune <= 122) ||
          rune >= 0x0B80) {
        readable++;
      }
    }
    return readable > 0 && control == 0 && (readable / math.max(1, s.length)) >= 0.30;
  }
}
