import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

// ignore: depend_on_referenced_packages
import 'package:archive/archive.dart';
import 'package:csv/csv.dart';
import 'package:path/path.dart' as p;
// ignore: depend_on_referenced_packages
import 'package:xml/xml.dart';

/// Pure-Dart resilient reader for **all** spreadsheet formats:
/// - Modern ZIP OpenXML (`.xlsx`, `.xlsm`, `.xltx`, `.xltm`, `.xlam`, Strict OOXML)
/// - OpenDocument Spreadsheets (`.ods`, `.fods`)
/// - Legacy Binary Excel 97–2003 (`.xls` OLE2 Compound File + BIFF8)
/// - SpreadsheetML `.xml`, HTML `<table>` `.xls`/`.html`/`.htm`, and CSV/TSV/TXT
///   (UTF-8, UTF-16LE/BE with/without BOM, Latin-1 / Windows-1252, `;`/`,`/`\t`/`|`)
class UniversalSpreadsheetParser {
  UniversalSpreadsheetParser._();

  static const int _oleMagic0 = 0xD0;
  static const int _oleMagic1 = 0xCF;
  static const int _oleMagic2 = 0x11;
  static const int _oleMagic3 = 0xE0;

  static bool isZipBytes(Uint8List data) =>
      data.length >= 4 && data[0] == 0x50 && data[1] == 0x4B;

  static bool isOle2Binary(Uint8List data) =>
      data.length >= 8 &&
      data[0] == _oleMagic0 &&
      data[1] == _oleMagic1 &&
      data[2] == _oleMagic2 &&
      data[3] == _oleMagic3 &&
      data[4] == 0xA1 &&
      data[5] == 0xB1 &&
      data[6] == 0x1A &&
      data[7] == 0xE1;

  /// Detects if a ZIP container is a spreadsheet (OOXML `.xlsx`/`.xlsm`/`.xltx` or `.ods`)
  /// rather than a `.docx` or `.pptx`.
  static String detectZipKind(Uint8List data) {
    if (!isZipBytes(data)) return 'unknown';
    try {
      final archive = ZipDecoder().decodeBytes(data);
      final names = archive.files.map((f) => f.name.toLowerCase()).toSet();
      if (names.contains('encryptioninfo') ||
          names.contains('encryptedpackage')) {
        return 'encrypted_ooxml';
      }
      if (names.any((n) => n.startsWith('xl/'))) return 'xlsx';
      if (names.contains('content.xml')) {
        final mimeEntry = archive.files.cast<ArchiveFile?>().firstWhere(
              (f) => f?.name.toLowerCase() == 'mimetype',
              orElse: () => null,
            );
        if (mimeEntry != null) {
          final mime = utf8
              .decode(_fileBytes(mimeEntry), allowMalformed: true)
              .trim()
              .toLowerCase();
          if (mime.contains('spreadsheet')) return 'ods';
          if (mime.contains('text') || mime.contains('presentation')) {
            return 'odf_other';
          }
        }
        return 'ods';
      }
      if (names.any((n) => n.startsWith('ppt/'))) return 'pptx';
      if (names.any((n) => n.startsWith('word/'))) return 'docx';
    } catch (_) {}
    return 'unknown';
  }

  /// Parses any supported spreadsheet byte payload into `sheetName -> rows`.
  /// Throws a descriptive [FormatException] for password-protected or empty files.
  static Map<String, List<List<String>>> parseBytes(
    Uint8List data, {
    String fileName = '',
  }) {
    if (data.isEmpty) {
      throw const FormatException('The selected Excel file is empty.');
    }

    final ext = p.extension(fileName).toLowerCase();

    if (isZipBytes(data)) {
      final zipKind = detectZipKind(data);
      if (zipKind == 'encrypted_ooxml') {
        throw const FormatException(
          'This Excel file is password-protected. Remove the password and upload again.',
        );
      }
      if (zipKind == 'docx' || zipKind == 'pptx') {
        throw FormatException(
          'This file is a ${zipKind.toUpperCase()} document inside a renamed container.',
        );
      }
      if (zipKind == 'ods' || ext == '.ods') {
        final odsSheets = parseOdsBytes(data);
        if (odsSheets.isNotEmpty) return odsSheets;
      }
      final ooxmlSheets = parseOoxmlBytes(data);
      if (ooxmlSheets.isNotEmpty) return ooxmlSheets;
      if (ext == '.ods') {
        throw const FormatException(
          'This .ods spreadsheet has no readable worksheets.',
        );
      }
    }

    final hasOle2Prefix = data.length >= 4 &&
        data[0] == _oleMagic0 &&
        data[1] == _oleMagic1 &&
        data[2] == _oleMagic2 &&
        data[3] == _oleMagic3;
    if (hasOle2Prefix) {
      if (!isOle2Binary(data) || data.length < 512) {
        throw const FormatException(
          'Could not read this binary .xls file (corrupt, truncated, or password-protected). '
          'Please save an unprotected .xls or .xlsx/.csv file and upload again.',
        );
      }
      final xlsSheets = _Ole2Biff8Reader(data).parseWorkbook();
      if (xlsSheets.isNotEmpty) return xlsSheets;
      throw const FormatException(
        'No readable worksheets found inside this binary .xls file (it may be encrypted or password-protected).',
      );
    }

    final text = decodeSpreadsheetText(data);
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('The selected spreadsheet file is empty.');
    }

    final markupTables = parseMarkupTables(text);
    if (markupTables.isNotEmpty) return markupTables;

    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      final jsonRows = _tryParseJsonTable(trimmed);
      if (jsonRows.isNotEmpty) return {'Sheet1': jsonRows};
    }

    final csvRows = parseDelimitedRows(text);
    if (csvRows.isNotEmpty) return {'Sheet1': csvRows};

    throw const FormatException(
      'Could not find any readable rows or worksheets in this file.',
    );
  }

  /// Resilient OOXML XML parser for `.xlsx`, `.xlsm`, `.xltx`, `.xltm`, Strict OOXML.
  static Map<String, List<List<String>>> parseOoxmlBytes(Uint8List data) {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(data);
    } catch (_) {
      return const {};
    }

    final fileByLower = <String, ArchiveFile>{};
    for (final f in archive.files) {
      if (f.isFile) {
        fileByLower[f.name.replaceAll('\\', '/').toLowerCase()] = f;
      }
    }

    if (fileByLower.containsKey('encryptioninfo') ||
        fileByLower.containsKey('encryptedpackage')) {
      throw const FormatException(
        'This Excel file is password-protected. Remove the password and upload again.',
      );
    }

    // 1. Shared Strings (`xl/sharedStrings.xml`)
    final sharedStrings = <String>[];
    final sstEntry = fileByLower['xl/sharedstrings.xml'];
    if (sstEntry != null) {
      try {
        final sstXml = XmlDocument.parse(
          decodeSpreadsheetText(_fileBytes(sstEntry)),
        );
        for (final si in _elementsNamed(sstXml, 'si')) {
          final buf = StringBuffer();
          for (final t in _elementsNamed(si, 't')) {
            buf.write(t.innerText);
          }
          sharedStrings.add(buf.toString());
        }
      } catch (_) {}
    }

    // 2. Workbook sheet list + relationships (`xl/workbook.xml` + `.rels`)
    final relTargets = <String, String>{};
    final relsEntry = fileByLower['xl/_rels/workbook.xml.rels'];
    if (relsEntry != null) {
      try {
        final relsXml = XmlDocument.parse(
          decodeSpreadsheetText(_fileBytes(relsEntry)),
        );
        for (final rel in _elementsNamed(relsXml, 'Relationship')) {
          final id = rel.getAttribute('Id');
          final target = rel.getAttribute('Target');
          if (id != null && target != null) {
            var norm = target.replaceAll('\\', '/');
            if (norm.startsWith('/')) {
              norm = norm.substring(1);
            } else if (!norm.toLowerCase().startsWith('xl/')) {
              norm = 'xl/$norm';
            }
            relTargets[id] = norm.toLowerCase();
          }
        }
      } catch (_) {}
    }

    final sheetEntries = <({String name, String path})>[];
    final wbEntry = fileByLower['xl/workbook.xml'];
    if (wbEntry != null) {
      try {
        final wbXml = XmlDocument.parse(
          decodeSpreadsheetText(_fileBytes(wbEntry)),
        );
        var idx = 1;
        for (final sh in _elementsNamed(wbXml, 'sheet')) {
          final name = (sh.getAttribute('name') ?? 'Sheet$idx').trim();
          final rid = sh.getAttribute('r:id') ??
              sh.attributes
                  .cast<XmlAttribute?>()
                  .firstWhere(
                    (a) => a?.name.local == 'id',
                    orElse: () => null,
                  )
                  ?.value;
          final targetPath = (rid != null ? relTargets[rid] : null) ??
              'xl/worksheets/sheet$idx.xml';
          if (fileByLower.containsKey(targetPath)) {
            sheetEntries.add((
              name: name.isEmpty ? 'Sheet$idx' : name,
              path: targetPath,
            ));
          }
          idx++;
        }
      } catch (_) {}
    }

    if (sheetEntries.isEmpty) {
      final wsPaths = fileByLower.keys
          .where((k) => k.startsWith('xl/worksheets/sheet') && k.endsWith('.xml'))
          .toList()
        ..sort();
      for (var i = 0; i < wsPaths.length; i++) {
        sheetEntries.add((name: 'Sheet${i + 1}', path: wsPaths[i]));
      }
    }

    final result = <String, List<List<String>>>{};
    for (final entry in sheetEntries) {
      final af = fileByLower[entry.path];
      if (af == null) continue;
      final rows = _parseOoxmlWorksheetXml(
        decodeSpreadsheetText(_fileBytes(af)),
        sharedStrings,
      );
      result[entry.name] = rows;
    }
    return result;
  }

  static List<List<String>> _parseOoxmlWorksheetXml(
    String xmlText,
    List<String> sharedStrings,
  ) {
    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(xmlText);
    } catch (_) {
      return const [];
    }

    final rowMap = <int, Map<int, String>>{};
    var fallbackRowIdx = 0;
    var maxCol = -1;

    for (final rowEl in _elementsNamed(doc, 'row')) {
      final rAttr = int.tryParse(rowEl.getAttribute('r') ?? '');
      final rowIdx = rAttr != null && rAttr > 0 ? rAttr - 1 : fallbackRowIdx;
      fallbackRowIdx = math.max(fallbackRowIdx + 1, rowIdx + 1);
      final colMap = rowMap.putIfAbsent(rowIdx, () => <int, String>{});
      var fallbackColIdx = 0;

      for (final cEl in rowEl.children.whereType<XmlElement>()) {
        if (cEl.name.local != 'c') continue;
        final ref = cEl.getAttribute('r');
        final colIdx = ref != null
            ? (_columnIndexFromA1(ref) ?? fallbackColIdx)
            : fallbackColIdx;
        fallbackColIdx = colIdx + 1;

        final cellType = (cEl.getAttribute('t') ?? '').trim();
        final vEl = _firstChildNamed(cEl, 'v');
        final fEl = _firstChildNamed(cEl, 'f');
        final isEl = _firstChildNamed(cEl, 'is');

        String value = '';
        if (cellType == 's') {
          final idx = int.tryParse(vEl?.innerText.trim() ?? '');
          if (idx != null && idx >= 0 && idx < sharedStrings.length) {
            value = sharedStrings[idx];
          }
        } else if (cellType == 'inlineStr' || isEl != null) {
          final target = isEl ?? cEl;
          final buf = StringBuffer();
          for (final t in _elementsNamed(target, 't')) {
            buf.write(t.innerText);
          }
          value = buf.toString();
        } else if (cellType == 'b') {
          final rawB = vEl?.innerText.trim() ?? '';
          if (rawB == '1' || rawB.toLowerCase() == 'true') {
            value = 'TRUE';
          } else if (rawB == '0' || rawB.toLowerCase() == 'false') {
            value = 'FALSE';
          }
        } else if (vEl != null && vEl.innerText.isNotEmpty) {
          value = _normalizeNumericString(vEl.innerText.trim(), cellType);
        } else if (fEl != null && fEl.innerText.trim().isNotEmpty) {
          value = '=${fEl.innerText.trim()}';
        }

        if (value.isNotEmpty) {
          colMap[colIdx] = value;
          if (colIdx > maxCol) maxCol = colIdx;
        }
      }
    }

    if (rowMap.isEmpty || maxCol < 0) return const [];
    final maxRow = rowMap.keys.reduce(math.max);
    final rows = <List<String>>[];
    for (var r = 0; r <= maxRow; r++) {
      final cols = rowMap[r];
      if (cols == null || cols.isEmpty) {
        if (rows.isNotEmpty) {
          rows.add(List<String>.filled(maxCol + 1, ''));
        }
        continue;
      }
      rows.add(
        List<String>.generate(
          maxCol + 1,
          (c) => (cols[c] ?? '').trim(),
        ),
      );
    }
    // Trim trailing completely empty rows
    while (rows.isNotEmpty && rows.last.every((c) => c.isEmpty)) {
      rows.removeLast();
    }
    return rows;
  }

  /// Parses OpenDocument Spreadsheet (`.ods` ZIP or flat `.fods` XML).
  static Map<String, List<List<String>>> parseOdsBytes(Uint8List data) {
    String? contentXmlText;
    if (isZipBytes(data)) {
      try {
        final archive = ZipDecoder().decodeBytes(data);
        final contentFile = archive.files.cast<ArchiveFile?>().firstWhere(
              (f) => f != null && f.name.toLowerCase() == 'content.xml',
              orElse: () => null,
            );
        if (contentFile != null) {
          contentXmlText = decodeSpreadsheetText(_fileBytes(contentFile));
        }
      } catch (_) {
        return const {};
      }
    } else {
      contentXmlText = decodeSpreadsheetText(data);
    }
    if (contentXmlText == null || contentXmlText.trim().isEmpty) {
      return const {};
    }

    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(contentXmlText);
    } catch (_) {
      return const {};
    }

    final sheets = <String, List<List<String>>>{};
    var idx = 1;
    for (final table in _elementsNamed(doc, 'table')) {
      final rawName =
          (_attrLocal(table, 'name') ?? 'Sheet$idx').trim();
      idx++;
      final rows = <List<String>>[];
      for (final rowEl in _elementsNamed(table, 'table-row')) {
        final repeatRows =
            int.tryParse(_attrLocal(rowEl, 'number-rows-repeated') ?? '') ?? 1;
        final cells = <String>[];
        for (final child in rowEl.children.whereType<XmlElement>()) {
          final local = child.name.local;
          if (local != 'table-cell' && local != 'covered-table-cell') continue;
          final repeatCols =
              (int.tryParse(_attrLocal(child, 'number-columns-repeated') ?? '') ??
                      1)
                  .clamp(1, 64);
          var textVal = '';
          if (local == 'table-cell') {
            final pParts = _elementsNamed(child, 'p')
                .map((pEl) => pEl.innerText.trim())
                .where((s) => s.isNotEmpty)
                .toList();
            textVal = pParts.join(' ');
            if (textVal.isEmpty) {
              textVal = (_attrLocal(child, 'value') ??
                      _attrLocal(child, 'date-value') ??
                      '')
                  .trim();
            }
          }
          for (var c = 0; c < repeatCols; c++) {
            cells.add(textVal);
          }
        }
        while (cells.isNotEmpty && cells.last.isEmpty) {
          cells.removeLast();
        }
        if (cells.isEmpty) {
          if (rows.isNotEmpty && repeatRows <= 20) {
            for (var r = 0; r < repeatRows; r++) {
              rows.add(const []);
            }
          }
          continue;
        }
        final cappedRepeat = repeatRows.clamp(1, 200);
        for (var r = 0; r < cappedRepeat; r++) {
          rows.add(List<String>.from(cells));
        }
      }
      while (rows.isNotEmpty && rows.last.every((c) => c.isEmpty)) {
        rows.removeLast();
      }
      if (rows.isNotEmpty) {
        sheets[rawName.isEmpty ? 'Sheet${sheets.length + 1}' : rawName] = rows;
      }
    }
    return sheets;
  }

  /// Decodes raw bytes using BOM & encoding heuristics (UTF-8, UTF-16LE/BE, Latin-1).
  static String decodeSpreadsheetText(Uint8List data) {
    if (data.isEmpty) return '';
    if (data.length >= 2 && data[0] == 0xFF && data[1] == 0xFE) {
      return _decodeUtf16(data.sublist(2), littleEndian: true);
    }
    if (data.length >= 2 && data[0] == 0xFE && data[1] == 0xFF) {
      return _decodeUtf16(data.sublist(2), littleEndian: false);
    }
    if (data.length >= 3 &&
        data[0] == 0xEF &&
        data[1] == 0xBB &&
        data[2] == 0xBF) {
      return utf8.decode(data.sublist(3), allowMalformed: true);
    }

    // Heuristic: Excel "Unicode Text" sometimes writes UTF-16LE without BOM
    final probeLen = math.min(data.length, 64);
    if (probeLen >= 6) {
      var oddZeros = 0;
      var evenZeros = 0;
      for (var i = 0; i < probeLen; i++) {
        if (data[i] == 0) {
          if (i.isOdd) {
            oddZeros++;
          } else {
            evenZeros++;
          }
        }
      }
      if (oddZeros >= probeLen ~/ 4 && evenZeros == 0) {
        return _decodeUtf16(data, littleEndian: true);
      }
      if (evenZeros >= probeLen ~/ 4 && oddZeros == 0) {
        return _decodeUtf16(data, littleEndian: false);
      }
    }

    try {
      return utf8.decode(data);
    } catch (_) {
      return latin1.decode(data, allowInvalid: true);
    }
  }

  static String _decodeUtf16(Uint8List bytes, {required bool littleEndian}) {
    final len = bytes.length - (bytes.length % 2);
    final codeUnits = Uint16List(len ~/ 2);
    final bd = ByteData.sublistView(bytes);
    for (var i = 0; i < codeUnits.length; i++) {
      codeUnits[i] = bd.getUint16(
        i * 2,
        littleEndian ? Endian.little : Endian.big,
      );
    }
    return String.fromCharCodes(codeUnits).replaceFirst('\uFEFF', '');
  }

  /// Parses CSV, TSV, semicolon, pipe, fixed-width `.prn`, and Excel `sep=...`
  /// files (including messy CSVs with unclosed quotes) into trimmed non-empty rows.
  static List<List<String>> parseDelimitedRows(String text) {
    var cleaned = text
        .replaceFirst('\uFEFF', '')
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n');
    if (cleaned.trim().isEmpty) return const [];

    // 1. Handle Excel `sep=;` / `sep=,` / `sep=\t` directive on first line
    String? explicitDelim;
    final lines = cleaned.split('\n');
    if (lines.isNotEmpty) {
      final firstTrim = lines.first.trim();
      final sepMatch = RegExp(
        r'^sep\s*=\s*(.+)$',
        caseSensitive: false,
      ).firstMatch(firstTrim);
      if (sepMatch != null) {
        final rawSep = sepMatch.group(1)!.trim();
        explicitDelim = rawSep == r'\t' ? '\t' : rawSep.substring(0, 1);
        cleaned = lines.skip(1).join('\n');
      }
    }
    if (cleaned.trim().isEmpty) return const [];

    final nonEmptyLines = cleaned
        .split('\n')
        .where((l) => l.trim().isNotEmpty)
        .toList();
    final sampleLines = nonEmptyLines.take(15).toList();
    final sampleText = sampleLines.join('\n');

    String? bestDelimiter = explicitDelim;
    if (bestDelimiter == null) {
      var bestScore = -1;
      for (final d in const ['\t', ',', ';', '|']) {
        final counts = sampleLines
            .map((l) => d.allMatches(l).length)
            .where((c) => c > 0)
            .toList();
        if (counts.isEmpty) continue;
        // Prefer delimiter present across multiple rows with consistent counts
        final score = counts.length * 10 + counts.fold<int>(0, (a, b) => a + b);
        if (score > bestScore) {
          bestScore = score;
          bestDelimiter = d;
        }
      }
    }

    final delim = bestDelimiter ?? ',';
    List<List<String>> parsed = const [];
    try {
      final rawRows = CsvToListConverter(
        eol: '\n',
        fieldDelimiter: delim,
        shouldParseNumbers: false,
      ).convert(cleaned);
      parsed = rawRows
          .map((r) => r.map((c) => c.toString().trim()).toList())
          .where((r) => r.any((c) => c.isNotEmpty))
          .toList();
    } catch (_) {
      parsed = const [];
    }

    // Rescue messy CSVs where an unclosed `"` collapsed many lines into 1 giant row
    if (parsed.isEmpty ||
        (nonEmptyLines.length >= 3 && parsed.length * 2 < nonEmptyLines.length)) {
      final tolerant = _parseLineByLineDelimited(nonEmptyLines, delim);
      if (tolerant.length > parsed.length) {
        parsed = tolerant;
      }
    }

    // If still single-column across rows, try colon or fixed-width multi-space (.prn)
    if (parsed.isNotEmpty &&
        parsed.every((r) => r.length <= 1) &&
        explicitDelim == null) {
      final spaceSplitRows = nonEmptyLines
          .where((l) => RegExp(r'\S\s{2,}\S').hasMatch(l))
          .toList();
      if (spaceSplitRows.length >= 2) {
        return nonEmptyLines
            .map((l) => l.trim().split(RegExp(r'\s{2,}')).map((c) => c.trim()).toList())
            .where((r) => r.any((c) => c.isNotEmpty))
            .toList();
      }
      final colonRows = nonEmptyLines
          .where((l) => RegExp(r'^[^:\n]{1,40}:\s+\S+').hasMatch(l.trim()))
          .toList();
      if (colonRows.length >= 2 && !sampleText.contains('http')) {
        return nonEmptyLines.map((l) {
          final idx = l.indexOf(':');
          if (idx > 0) {
            return [l.substring(0, idx).trim(), l.substring(idx + 1).trim()];
          }
          return [l.trim()];
        }).toList();
      }
    }

    return parsed;
  }

  /// Quote-tolerant line-by-line CSV parser for real-world dirty exports with
  /// stray inch marks (`15" Screen`) or unbalanced quotes.
  static List<List<String>> _parseLineByLineDelimited(
    List<String> lines,
    String delim,
  ) {
    final delimUnit = delim.codeUnitAt(0);
    final rows = <List<String>>[];
    for (final line in lines) {
      final cells = <String>[];
      final buf = StringBuffer();
      var inQuotes = false;
      for (var i = 0; i < line.length; i++) {
        final ch = line.codeUnitAt(i);
        if (ch == 0x22 /* " */) {
          if (inQuotes && i + 1 < line.length && line.codeUnitAt(i + 1) == 0x22) {
            buf.write('"');
            i++;
          } else {
            // Treat quote as closing/opening only if another quote exists ahead on this line
            // or we are already closing an opening quote at field start.
            final hasClosingQuote =
                !inQuotes && line.indexOf('"', i + 1) != -1 && buf.isEmpty;
            if (inQuotes || hasClosingQuote) {
              inQuotes = !inQuotes;
            } else {
              buf.write('"');
            }
          }
        } else if (ch == delimUnit && !inQuotes) {
          cells.add(buf.toString().trim());
          buf.clear();
        } else {
          buf.writeCharCode(ch);
        }
      }
      cells.add(buf.toString().trim());
      if (cells.any((c) => c.isNotEmpty)) rows.add(cells);
    }
    return rows;
  }

  /// Parses SpreadsheetML `.xml`, HTML `<table>` exports (including multi-table),
  /// and flat `.fods` XML.
  static Map<String, List<List<String>>> parseMarkupTables(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const {};
    final lower = trimmed.toLowerCase();

    if (lower.contains('office:document') &&
        lower.contains('table:table')) {
      final fods = parseOdsBytes(Uint8List.fromList(utf8.encode(raw)));
      if (fods.isNotEmpty) return fods;
    }

    // 1. Excel 2003 SpreadsheetML XML (<Workbook><Worksheet ss:Name="...">)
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
      final idxAttr = RegExp(
        r'(?:\w+:)?Index="(\d+)"',
        caseSensitive: false,
      );
      final dataRegex = RegExp(
        r'<(?:\w+:)?Data\b[^>]*>([\s\S]*?)</(?:\w+:)?Data>',
        caseSensitive: false,
      );

      var wsIdx = 1;
      for (final wsMatch in wsRegex.allMatches(trimmed)) {
        final rawName = nameAttr.firstMatch(wsMatch.group(1) ?? '')?.group(1);
        final sheetName =
            (rawName == null || rawName.trim().isEmpty)
                ? 'Sheet$wsIdx'
                : decodeXmlHtmlEntities(rawName).trim();
        wsIdx++;
        final rows = <List<String>>[];
        for (final rowMatch in rowRegex.allMatches(wsMatch.group(2) ?? '')) {
          final cells = <String>[];
          for (final cellMatch in cellRegex.allMatches(rowMatch.group(1) ?? '')) {
            final idxStr =
                idxAttr.firstMatch(cellMatch.group(1) ?? '')?.group(1);
            if (idxStr != null) {
              final targetCol = int.tryParse(idxStr);
              if (targetCol != null && targetCol > 0) {
                while (cells.length < targetCol - 1) {
                  cells.add('');
                }
              }
            }
            final dataMatch = dataRegex.firstMatch(cellMatch.group(2) ?? '');
            final value = decodeXmlHtmlEntities(
              (dataMatch?.group(1) ?? cellMatch.group(2) ?? '')
                  .replaceAll(RegExp(r'<[^>]*>'), ''),
            ).trim();
            cells.add(value);
          }
          if (cells.any((c) => c.isNotEmpty)) rows.add(cells);
        }
        if (rows.isNotEmpty) sheets[sheetName] = rows;
      }
      if (sheets.isNotEmpty) return sheets;
    }

    // 2. HTML <table> exports (support multiple <table> sections cleanly)
    if (lower.contains('<tr') &&
        (lower.contains('<td') || lower.contains('<th'))) {
      final sanitized = trimmed
          .replaceAll(
            RegExp(r'<(script|style)\b[^>]*>[\s\S]*?</\1>', caseSensitive: false),
            '',
          );
      final tableRegex = RegExp(
        r'<table\b[^>]*>([\s\S]*?)</table>',
        caseSensitive: false,
      );
      final tableMatches = tableRegex.allMatches(sanitized).toList();
      final blocks = tableMatches.isNotEmpty
          ? tableMatches.map((m) => m.group(1) ?? '').toList()
          : <String>[sanitized];

      final trRegex = RegExp(
        r'<tr\b[^>]*>([\s\S]*?)</tr>',
        caseSensitive: false,
      );
      final tdRegex = RegExp(
        r'<(?:td|th)\b([^>]*)>([\s\S]*?)</(?:td|th)>',
        caseSensitive: false,
      );
      final colspanAttr = RegExp(
        r'colspan\s*=\s*"?(\d+)"?',
        caseSensitive: false,
      );

      final sheets = <String, List<List<String>>>{};
      var tableIdx = 1;
      for (final block in blocks) {
        final rows = <List<String>>[];
        for (final tr in trRegex.allMatches(block)) {
          final cells = <String>[];
          for (final cell in tdRegex.allMatches(tr.group(1) ?? '')) {
            final text = decodeXmlHtmlEntities(
              (cell.group(2) ?? '')
                  .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), ' ')
                  .replaceAll(RegExp(r'<[^>]*>'), ''),
            ).replaceAll(RegExp(r'\s+'), ' ').trim();
            final span = (int.tryParse(
                      colspanAttr.firstMatch(cell.group(1) ?? '')?.group(1) ??
                          '',
                    ) ??
                    1)
                .clamp(1, 24);
            cells.add(text);
            for (var s = 1; s < span; s++) {
              cells.add('');
            }
          }
          if (cells.any((c) => c.isNotEmpty)) rows.add(cells);
        }
        if (rows.isNotEmpty) {
          sheets['Sheet$tableIdx'] = rows;
          tableIdx++;
        }
      }
      if (sheets.isNotEmpty) return sheets;
    }

    return const {};
  }

  static List<List<String>> _tryParseJsonTable(String raw) {
    try {
      final decoded = jsonDecode(raw);
      final list = switch (decoded) {
        List<dynamic> l => l,
        Map<String, dynamic> m => m.values.whereType<List<dynamic>>().firstOrNull,
        _ => null,
      };
      if (list == null || list.isEmpty) return const [];
      if (list.first is Map) {
        final headers = <String>[];
        for (final item in list.whereType<Map>()) {
          for (final k in item.keys) {
            final key = k.toString().trim();
            if (key.isNotEmpty && !headers.contains(key)) headers.add(key);
          }
        }
        if (headers.isEmpty) return const [];
        final rows = <List<String>>[headers];
        for (final item in list.whereType<Map>()) {
          rows.add(
            headers.map((h) => (item[h] ?? '').toString().trim()).toList(),
          );
        }
        return rows;
      }
      if (list.first is List) {
        return list
            .whereType<List>()
            .map((r) => r.map((c) => (c ?? '').toString().trim()).toList())
            .where((r) => r.any((c) => c.isNotEmpty))
            .toList();
      }
    } catch (_) {}
    return const [];
  }

  static String decodeXmlHtmlEntities(String input) {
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

  static Uint8List _fileBytes(ArchiveFile f) {
    final c = f.content;
    if (c is Uint8List) return c;
    if (c is List<int>) return Uint8List.fromList(c);
    return Uint8List(0);
  }

  static Iterable<XmlElement> _elementsNamed(XmlNode root, String localName) sync* {
    for (final node in root.descendants) {
      if (node is XmlElement && node.name.local == localName) {
        yield node;
      }
    }
  }

  static XmlElement? _firstChildNamed(XmlElement parent, String localName) {
    for (final node in parent.children) {
      if (node is XmlElement && node.name.local == localName) return node;
    }
    return null;
  }

  static String? _attrLocal(XmlElement el, String localName) {
    for (final attr in el.attributes) {
      if (attr.name.local == localName) return attr.value;
    }
    return null;
  }

  static int? _columnIndexFromA1(String ref) {
    final m = RegExp(r'^([A-Za-z]+)').firstMatch(ref.trim());
    if (m == null) return null;
    var col = 0;
    for (final code in m.group(1)!.toUpperCase().codeUnits) {
      if (code < 65 || code > 90) return null;
      col = col * 26 + (code - 64);
    }
    return col - 1;
  }

  static String _normalizeNumericString(String raw, String cellType) {
    if (cellType == 'str' || cellType == 'e') return raw;
    final numVal = double.tryParse(raw);
    if (numVal == null || !numVal.isFinite) return raw;
    if ((numVal - numVal.roundToDouble()).abs() < 1e-11 &&
        numVal.abs() < 1e15) {
      return numVal.round().toString();
    }
    return raw;
  }
}

/// Pure-Dart OLE2 Compound Document + BIFF8/BIFF5 `.xls` reader supporting
/// multi-sheet legacy Excel 97–2003 binary workbooks (Tally, banks, ERP portals).
class _Ole2Biff8Reader {
  final Uint8List bytes;
  late final ByteData bd = ByteData.sublistView(bytes);

  _Ole2Biff8Reader(this.bytes);

  static const int _freeSect = 0xFFFFFFFF;
  static const int _endOfChain = 0xFFFFFFFE;
  static const int _fatSect = 0xFFFFFFFD;
  static const int _difSect = 0xFFFFFFFC;

  Map<String, List<List<String>>> parseWorkbook() {
    if (bytes.length < 512) return const {};

    final sectorShift = bd.getUint16(0x1E, Endian.little);
    final miniSectorShift = bd.getUint16(0x20, Endian.little);
    if (sectorShift < 7 || sectorShift > 16) return const {};
    final sectorSize = 1 << sectorShift;
    final miniSectorSize = 1 << miniSectorShift;
    final numFatSectors = bd.getUint32(0x2C, Endian.little);
    final firstDirSector = bd.getUint32(0x30, Endian.little);
    final miniCutoff = bd.getUint32(0x38, Endian.little);
    final firstMiniFatSector = bd.getUint32(0x3C, Endian.little);
    final firstDifatSector = bd.getUint32(0x44, Endian.little);
    final numDifatSectors = bd.getUint32(0x48, Endian.little);

    // 1. Collect FAT sector indices (109 DIFAT entries in header + extra DIFAT chain)
    final fatSectorIndices = <int>[];
    for (var i = 0; i < 109; i++) {
      final s = bd.getUint32(0x4C + i * 4, Endian.little);
      if (s < _difSect) fatSectorIndices.add(s);
    }
    var difatSec = firstDifatSector;
    var difatVisited = 0;
    final entriesPerSector = sectorSize ~/ 4;
    while (difatSec < _difSect &&
        difatVisited < numDifatSectors + 2 &&
        fatSectorIndices.length < numFatSectors) {
      difatVisited++;
      final off = _sectorOffset(difatSec, sectorSize);
      if (off + sectorSize > bytes.length) break;
      for (var i = 0; i < entriesPerSector - 1; i++) {
        final s = bd.getUint32(off + i * 4, Endian.little);
        if (s < _difSect) fatSectorIndices.add(s);
      }
      difatSec = bd.getUint32(off + (entriesPerSector - 1) * 4, Endian.little);
    }

    // 2. Build FAT table
    final fat = <int>[];
    for (final fSec in fatSectorIndices) {
      final off = _sectorOffset(fSec, sectorSize);
      if (off + sectorSize > bytes.length) break;
      for (var i = 0; i < entriesPerSector; i++) {
        fat.add(bd.getUint32(off + i * 4, Endian.little));
      }
    }
    if (fat.isEmpty) return const {};

    // 3. Read Directory stream & Mini-stream container
    final dirBytes = _readChainBytes(firstDirSector, sectorSize, fat);
    if (dirBytes.isEmpty) return const {};
    final dirBd = ByteData.sublistView(dirBytes);

    Uint8List? miniContainer;
    Uint8List? workbookStream;
    bool hasEncryptedEntry = false;

    final dirCount = dirBytes.length ~/ 128;
    final entries = <({String name, int type, int startSect, int size})>[];
    for (var i = 0; i < dirCount; i++) {
      final off = i * 128;
      final objType = dirBytes[off + 0x42];
      if (objType == 0) continue;
      final nameByteLen = bdGetUint16(dirBd, off + 0x40);
      final usableBytes = math.min(math.max(nameByteLen - 2, 0), 64);
      final nameUnits = <int>[];
      for (var u = 0; u + 1 < usableBytes; u += 2) {
        nameUnits.add(dirBd.getUint16(off + u, Endian.little));
      }
      final name = String.fromCharCodes(nameUnits).trim();
      final startSect = dirBd.getUint32(off + 0x74, Endian.little);
      final sizeLow = dirBd.getUint32(off + 0x78, Endian.little);
      entries.add((name: name, type: objType, startSect: startSect, size: sizeLow));

      final lowerName = name.toLowerCase();
      if (lowerName == 'encryptedpackage' || lowerName == 'encryptioninfo') {
        hasEncryptedEntry = true;
      }
      if (objType == 5 && startSect < _difSect && sizeLow > 0) {
        miniContainer = _readChainBytes(
          startSect,
          sectorSize,
          fat,
          maxBytes: sizeLow,
        );
      }
    }

    if (hasEncryptedEntry) {
      throw const FormatException(
        'This Excel (.xls) file is password-protected. Remove the password and upload again.',
      );
    }

    final wbEntry = entries.cast<({String name, int type, int startSect, int size})?>()
        .firstWhere(
          (e) =>
              e != null &&
              e.type == 2 &&
              (e.name.toLowerCase() == 'workbook' ||
                  e.name.toLowerCase() == 'book'),
          orElse: () => null,
        );
    if (wbEntry == null) {
      throw const FormatException(
        'This file does not contain a readable Excel Workbook stream.',
      );
    }

    if (wbEntry.size < miniCutoff &&
        miniContainer != null &&
        miniContainer.isNotEmpty &&
        firstMiniFatSector < _difSect) {
      final miniFatBytes = _readChainBytes(firstMiniFatSector, sectorSize, fat);
      final mfBd = ByteData.sublistView(miniFatBytes);
      final miniFat = List<int>.generate(
        miniFatBytes.length ~/ 4,
        (i) => mfBd.getUint32(i * 4, Endian.little),
      );
      workbookStream = _readMiniChainBytes(
        wbEntry.startSect,
        miniSectorSize,
        miniFat,
        miniContainer,
        maxBytes: wbEntry.size,
      );
    } else {
      workbookStream = _readChainBytes(
        wbEntry.startSect,
        sectorSize,
        fat,
        maxBytes: wbEntry.size,
      );
    }

    if (workbookStream.length < 8) return const {};
    return _parseBiffStream(workbookStream);
  }

  static int bdGetUint16(ByteData data, int offset) =>
      data.getUint16(offset, Endian.little);

  int _sectorOffset(int sectorIndex, int sectorSize) =>
      512 + sectorIndex * sectorSize;

  Uint8List _readChainBytes(
    int startSector,
    int sectorSize,
    List<int> fat, {
    int? maxBytes,
  }) {
    final builder = BytesBuilder(copy: false);
    final visited = <int>{};
    var sec = startSector;
    while (sec >= 0 &&
        sec < fat.length &&
        sec != _endOfChain &&
        sec != _freeSect &&
        sec != _fatSect &&
        sec != _difSect &&
        visited.add(sec)) {
      final off = _sectorOffset(sec, sectorSize);
      if (off >= bytes.length) break;
      final end = math.min(off + sectorSize, bytes.length);
      builder.add(Uint8List.sublistView(bytes, off, end));
      if (maxBytes != null && builder.length >= maxBytes) break;
      sec = fat[sec];
    }
    final all = builder.takeBytes();
    if (maxBytes != null && all.length > maxBytes) {
      return Uint8List.sublistView(all, 0, maxBytes);
    }
    return all;
  }

  Uint8List _readMiniChainBytes(
    int startSector,
    int miniSectorSize,
    List<int> miniFat,
    Uint8List miniContainer, {
    required int maxBytes,
  }) {
    final builder = BytesBuilder(copy: false);
    final visited = <int>{};
    var sec = startSector;
    while (sec >= 0 &&
        sec < miniFat.length &&
        sec < _difSect &&
        visited.add(sec)) {
      final off = sec * miniSectorSize;
      if (off >= miniContainer.length) break;
      final end = math.min(off + miniSectorSize, miniContainer.length);
      builder.add(Uint8List.sublistView(miniContainer, off, end));
      if (builder.length >= maxBytes) break;
      sec = miniFat[sec];
    }
    final all = builder.takeBytes();
    if (all.length > maxBytes) {
      return Uint8List.sublistView(all, 0, maxBytes);
    }
    return all;
  }

  Map<String, List<List<String>>> _parseBiffStream(Uint8List stream) {
    final sbd = ByteData.sublistView(stream);
    var offset = 0;

    final boundSheets = <({String name, int bofOffset})>[];
    final sst = <String>[];
    var biffVersion = 8;

    // 1. Scan globals (BOF -> EOF) for FILEPASS, BOUNDSHEET, SST
    while (offset + 4 <= stream.length) {
      final recId = sbd.getUint16(offset, Endian.little);
      final recLen = sbd.getUint16(offset + 2, Endian.little);
      final recStart = offset + 4;
      final recEnd = math.min(recStart + recLen, stream.length);
      final payload = Uint8List.sublistView(stream, recStart, recEnd);

      if (recId == 0x0809 && payload.length >= 2) {
        final vers = ByteData.sublistView(payload).getUint16(0, Endian.little);
        biffVersion = vers == 0x0600 ? 8 : 5;
      } else if (recId == 0x002F) {
        throw const FormatException(
          'This Excel (.xls) workbook is encrypted/password-protected. '
          'Save an unprotected copy and upload again.',
        );
      } else if (recId == 0x0085 && payload.length >= 8) {
        final pbd = ByteData.sublistView(payload);
        final bofOff = pbd.getUint32(0, Endian.little);
        final flags = pbd.getUint16(4, Endian.little);
        final hidden = flags & 0x03;
        final sheetType = (flags >> 8) & 0xFF;
        final nameLen = payload[6];
        var sheetName = 'Sheet${boundSheets.length + 1}';
        if (biffVersion >= 8 && payload.length >= 8) {
          final isUnicode = (payload[7] & 0x01) != 0;
          sheetName = _decodeBiffChars(
            payload,
            offset: 8,
            charCount: nameLen,
            isUnicode: isUnicode,
          );
        } else if (payload.length >= 7 + nameLen) {
          sheetName = latin1
              .decode(Uint8List.sublistView(payload, 7, 7 + nameLen))
              .trim();
        }
        // Only worksheet tabs (sheetType == 0), skip very-hidden if empty later
        if (sheetType == 0 && hidden != 2) {
          boundSheets.add((
            name: sheetName.trim().isEmpty
                ? 'Sheet${boundSheets.length + 1}'
                : sheetName.trim(),
            bofOffset: bofOff,
          ));
        }
      } else if (recId == 0x00FC && payload.length >= 8) {
        // Merge SST + immediate CONTINUE (0x003C) fragments cleanly
        final fragments = <Uint8List>[payload];
        var nextOff = recEnd;
        while (nextOff + 4 <= stream.length) {
          final nid = sbd.getUint16(nextOff, Endian.little);
          final nlen = sbd.getUint16(nextOff + 2, Endian.little);
          if (nid != 0x003C) break;
          final nEnd = math.min(nextOff + 4 + nlen, stream.length);
          fragments.add(Uint8List.sublistView(stream, nextOff + 4, nEnd));
          nextOff = nEnd;
        }
        sst.addAll(_parseSstFragments(fragments));
        offset = nextOff;
        continue;
      } else if (recId == 0x000A) {
        offset = recEnd;
        break;
      }
      offset = recEnd;
    }

    if (boundSheets.isEmpty) return const {};

    // 2. Parse each worksheet substream from its bofOffset -> EOF (0x000A)
    final result = <String, List<List<String>>>{};
    for (final bs in boundSheets) {
      if (bs.bofOffset < 0 || bs.bofOffset >= stream.length) continue;
      final rows = _parseSheetSubstream(
        stream,
        sbd,
        startOffset: bs.bofOffset,
        sst: sst,
        biffVersion: biffVersion,
      );
      if (rows.isNotEmpty) {
        result[bs.name] = rows;
      }
    }
    return result;
  }

  List<List<String>> _parseSheetSubstream(
    Uint8List stream,
    ByteData sbd, {
    required int startOffset,
    required List<String> sst,
    required int biffVersion,
  }) {
    var offset = startOffset;
    final rowMap = <int, Map<int, String>>{};
    var maxCol = -1;
    ({int row, int col})? lastFormulaCell;

    void setCell(int r, int c, String val) {
      if (val.isEmpty) return;
      rowMap.putIfAbsent(r, () => <int, String>{})[c] = val;
      if (c > maxCol) maxCol = c;
    }

    var started = false;
    while (offset + 4 <= stream.length) {
      final recId = sbd.getUint16(offset, Endian.little);
      final recLen = sbd.getUint16(offset + 2, Endian.little);
      final recStart = offset + 4;
      final recEnd = math.min(recStart + recLen, stream.length);
      final payload = Uint8List.sublistView(stream, recStart, recEnd);
      final pbd = ByteData.sublistView(payload);

      if (recId == 0x0809) {
        started = true;
      } else if (recId == 0x000A && started) {
        break;
      } else if (recId == 0x00FD && payload.length >= 10) {
        // LABELSST: row(2), col(2), xf(2), sstIndex(4)
        final r = pbd.getUint16(0, Endian.little);
        final c = pbd.getUint16(2, Endian.little);
        final idx = pbd.getUint32(6, Endian.little);
        if (idx < sst.length) setCell(r, c, sst[idx]);
      } else if ((recId == 0x0204 || recId == 0x00D6) && payload.length >= 8) {
        // LABEL / RSTRING
        final r = pbd.getUint16(0, Endian.little);
        final c = pbd.getUint16(2, Endian.little);
        final charCount = pbd.getUint16(6, Endian.little);
        if (biffVersion >= 8 && payload.length >= 9) {
          final isUni = (payload[8] & 0x01) != 0;
          setCell(
            r,
            c,
            _decodeBiffChars(payload, offset: 9, charCount: charCount, isUnicode: isUni),
          );
        } else if (payload.length >= 8 + charCount) {
          setCell(
            r,
            c,
            latin1.decode(Uint8List.sublistView(payload, 8, 8 + charCount)).trim(),
          );
        }
      } else if (recId == 0x0203 && payload.length >= 14) {
        // NUMBER: IEEE-754 float64
        final r = pbd.getUint16(0, Endian.little);
        final c = pbd.getUint16(2, Endian.little);
        final val = pbd.getFloat64(6, Endian.little);
        setCell(r, c, _formatXlsDouble(val));
      } else if (recId == 0x027E && payload.length >= 10) {
        // RK: row(2), col(2), xf(2), rk(4)
        final r = pbd.getUint16(0, Endian.little);
        final c = pbd.getUint16(2, Endian.little);
        final rk = pbd.getUint32(6, Endian.little);
        setCell(r, c, _formatXlsDouble(_decodeRk(rk)));
      } else if (recId == 0x00BD && payload.length >= 6) {
        // MULRK: row(2), colFirst(2), [(xf(2), rk(4))*], colLast(2)
        final r = pbd.getUint16(0, Endian.little);
        final colFirst = pbd.getUint16(2, Endian.little);
        final count = (payload.length - 6) ~/ 6;
        for (var i = 0; i < count; i++) {
          final rk = pbd.getUint32(4 + i * 6 + 2, Endian.little);
          setCell(r, colFirst + i, _formatXlsDouble(_decodeRk(rk)));
        }
      } else if (recId == 0x0205 && payload.length >= 8) {
        // BOOLERR
        final r = pbd.getUint16(0, Endian.little);
        final c = pbd.getUint16(2, Endian.little);
        final valByte = payload[6];
        final isErr = payload[7] != 0;
        if (!isErr) {
          setCell(r, c, valByte != 0 ? 'TRUE' : 'FALSE');
        }
      } else if (recId == 0x0006 && payload.length >= 14) {
        // FORMULA: row(2), col(2), xf(2), result(8)
        final r = pbd.getUint16(0, Endian.little);
        final c = pbd.getUint16(2, Endian.little);
        final b6 = payload[12];
        final b7 = payload[13];
        if (b6 == 0xFF && b7 == 0xFF) {
          final kind = payload[6];
          if (kind == 0) {
            lastFormulaCell = (row: r, col: c);
          } else if (kind == 1) {
            setCell(r, c, payload[8] != 0 ? 'TRUE' : 'FALSE');
          }
        } else {
          final numVal = pbd.getFloat64(6, Endian.little);
          setCell(r, c, _formatXlsDouble(numVal));
        }
      } else if (recId == 0x0207 && lastFormulaCell != null && payload.length >= 3) {
        // STRING record immediately following a FORMULA with string cached result
        final charCount = pbd.getUint16(0, Endian.little);
        final isUni = (payload[2] & 0x01) != 0;
        final text = _decodeBiffChars(
          payload,
          offset: 3,
          charCount: charCount,
          isUnicode: isUni,
        );
        setCell(lastFormulaCell.row, lastFormulaCell.col, text);
        lastFormulaCell = null;
      }

      if (recId != 0x0006) {
        lastFormulaCell = null;
      }
      offset = recEnd;
    }

    if (rowMap.isEmpty || maxCol < 0) return const [];
    final maxRow = rowMap.keys.reduce(math.max);
    final rows = <List<String>>[];
    for (var r = 0; r <= maxRow; r++) {
      final cols = rowMap[r];
      if (cols == null || cols.isEmpty) {
        if (rows.isNotEmpty) {
          rows.add(List<String>.filled(maxCol + 1, ''));
        }
        continue;
      }
      rows.add(
        List<String>.generate(
          maxCol + 1,
          (c) => (cols[c] ?? '').trim(),
        ),
      );
    }
    while (rows.isNotEmpty && rows.last.every((c) => c.isEmpty)) {
      rows.removeLast();
    }
    return rows;
  }

  /// Parses BIFF8 Shared String Table across SST + CONTINUE boundaries.
  static List<String> _parseSstFragments(List<Uint8List> fragments) {
    if (fragments.isEmpty || fragments.first.length < 8) return const [];
    final firstBd = ByteData.sublistView(fragments.first);
    final totalUnique = firstBd.getUint32(4, Endian.little);

    var fragIdx = 0;
    var pos = 8; // skip cstTotal(4) + cstUnique(4)

    bool hasByte() {
      while (fragIdx < fragments.length && pos >= fragments[fragIdx].length) {
        fragIdx++;
        pos = 0;
      }
      return fragIdx < fragments.length;
    }

    int readU8() {
      if (!hasByte()) return 0;
      return fragments[fragIdx][pos++];
    }

    int readU16() => readU8() | (readU8() << 8);
    int readU32() => readU16() | (readU16() << 16);

    void skipBytes(int count) {
      var left = count;
      while (left > 0 && hasByte()) {
        final avail = fragments[fragIdx].length - pos;
        final take = math.min(left, avail);
        pos += take;
        left -= take;
      }
    }

    final strings = <String>[];
    for (var s = 0; s < totalUnique && hasByte(); s++) {
      final cch = readU16();
      final flags = readU8();
      var isUnicode = (flags & 0x01) != 0;
      final hasAsian = (flags & 0x04) != 0;
      final hasRich = (flags & 0x08) != 0;
      final richRuns = hasRich ? readU16() : 0;
      final asianSize = hasAsian ? readU32() : 0;

      final codeUnits = <int>[];
      var remaining = cch;
      while (remaining > 0) {
        if (!hasByte()) break;
        // When crossing into a CONTINUE fragment mid-string, BIFF8 inserts a
        // 1-byte compression flag at offset 0 of the CONTINUE record!
        if (pos == 0 && fragIdx > 0) {
          isUnicode = (readU8() & 0x01) != 0;
          if (!hasByte()) break;
        }
        if (isUnicode) {
          final b0 = readU8();
          final b1 = hasByte() ? readU8() : 0;
          codeUnits.add(b0 | (b1 << 8));
        } else {
          codeUnits.add(readU8());
        }
        remaining--;
      }
      strings.add(String.fromCharCodes(codeUnits));
      if (richRuns > 0) skipBytes(richRuns * 4);
      if (asianSize > 0) skipBytes(asianSize);
    }
    return strings;
  }

  static String _decodeBiffChars(
    Uint8List data, {
    required int offset,
    required int charCount,
    required bool isUnicode,
  }) {
    if (charCount <= 0 || offset >= data.length) return '';
    if (isUnicode) {
      final availChars = math.min(charCount, (data.length - offset) ~/ 2);
      final units = List<int>.generate(
        availChars,
        (i) => data[offset + i * 2] | (data[offset + i * 2 + 1] << 8),
      );
      return String.fromCharCodes(units);
    }
    final availChars = math.min(charCount, data.length - offset);
    return latin1.decode(Uint8List.sublistView(data, offset, offset + availChars));
  }

  static double _decodeRk(int rk) {
    final div100 = (rk & 0x01) != 0;
    final isInt = (rk & 0x02) != 0;
    double value;
    if (isInt) {
      // Signed 30-bit int
      var shifted = rk >> 2;
      if ((rk & 0x80000000) != 0) {
        shifted |= -0x40000000;
      }
      value = shifted.toDouble();
    } else {
      final bdTmp = ByteData(8);
      bdTmp.setUint32(4, rk & 0xFFFFFFFC, Endian.little);
      bdTmp.setUint32(0, 0, Endian.little);
      value = bdTmp.getFloat64(0, Endian.little);
    }
    return div100 ? value / 100.0 : value;
  }

  static String _formatXlsDouble(double v) {
    if (!v.isFinite) return '';
    if ((v - v.roundToDouble()).abs() < 1e-11 && v.abs() < 1e15) {
      return v.round().toString();
    }
    var s = v.toStringAsPrecision(12);
    if (s.contains('.') && !s.contains('e') && !s.contains('E')) {
      s = s.replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
    }
    return s;
  }
}
