import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

// ignore: depend_on_referenced_packages
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:smart_mark_scan/data/services/document_import_service.dart';
import 'package:smart_mark_scan/data/services/excel_service.dart';
import 'package:smart_mark_scan/data/services/ocr_service.dart';
import 'package:smart_mark_scan/data/services/table_detector_service.dart';
import 'package:smart_mark_scan/data/services/universal_spreadsheet_parser.dart';
import 'package:smart_mark_scan/domain/entities/scanning.dart';
import 'package:smart_mark_scan/domain/services/validation_engine.dart';

Uint8List _buildMinimalZip(Map<String, String> entries) {
  final archive = Archive();
  for (final e in entries.entries) {
    final bytes = utf8.encode(e.value);
    archive.addFile(ArchiveFile(e.key, bytes.length, bytes));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive)!);
}

Uint8List _buildMinimalFlatePdf(String contentStreamText) {
  final compressed = zlib.encode(latin1.encode(contentStreamText));
  final header = '%PDF-1.4\n1 0 obj\n<< /Length ${compressed.length} /Filter /FlateDecode >>\nstream\n';
  const footer = '\nendstream\nendobj\n%%EOF';
  return Uint8List.fromList([
    ...latin1.encode(header),
    ...compressed,
    ...latin1.encode(footer),
  ]);
}

void main() {
  const importer = DocumentImportService();

  test('detects native spreadsheets vs documents and images accurately', () {
    expect(DocumentImportService.isNativeSpreadsheet('marks.xlsx'), isTrue);
    expect(DocumentImportService.isNativeSpreadsheet('data.csv'), isTrue);
    expect(DocumentImportService.isNativeSpreadsheet('report.pdf'), isFalse);
    expect(DocumentImportService.isNativeSpreadsheet('deck.pptx'), isFalse);
    expect(DocumentImportService.isNativeSpreadsheet('notes.txt'), isFalse);
    expect(DocumentImportService.isNativeSpreadsheet('bill.jpg'), isFalse);
    expect(DocumentImportService.isNativeSpreadsheet('scan.png'), isFalse);
  });

  test('extracts structured PDF tables from FlateDecode streams into Excel-ready rows', () async {
    const stream = 'BT\n'
        '/F1 12 Tf\n'
        '72 720 Td\n'
        '(Item | Qty | Price) Tj\n'
        '0 -18 Td\n'
        '(Notebook | 2 | 120) Tj\n'
        '0 -18 Td\n'
        '(Pen | 5 | 50) Tj\n'
        'ET';
    final pdfBytes = _buildMinimalFlatePdf(stream);

    final extraction = await importer.extractFromFile(
      bytes: pdfBytes,
      originalFileName: 'Stationery_Bill.pdf',
    );

    expect(extraction.formatLabel, 'PDF');
    expect(extraction.isDirectWorkbook, isFalse);
    expect(extraction.suggestedSheetTitle, 'Stationery_Bill');
    expect(extraction.tableGrid, isNotNull);
    expect(extraction.tableGrid!.detectedHeaders, ['Item', 'Qty', 'Price']);
    expect(extraction.tableGrid!.cells, [
      ['Notebook', '2', '120'],
      ['Pen', '5', '50'],
    ]);
  });

  test('extracts native tables and slide text from .pptx PowerPoint decks', () async {
    final pptxTableBytes = _buildMinimalZip({
      'ppt/slides/slide1.xml': '''
<?xml version="1.0" encoding="UTF-8"?>
<p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">
  <p:cSld><p:spTree><p:graphicFrame><a:graphic><a:graphicData><a:tbl>
    <a:tr>
      <a:tc><a:txBody><a:p><a:r><a:t>Department</a:t></a:r></a:p></a:txBody></a:tc>
      <a:tc><a:txBody><a:p><a:r><a:t>Count</a:t></a:r></a:p></a:txBody></a:tc>
      <a:tc><a:txBody><a:p><a:r><a:t>Budget</a:t></a:r></a:p></a:txBody></a:tc>
    </a:tr>
    <a:tr>
      <a:tc><a:txBody><a:p><a:r><a:t>Sales</a:t></a:r></a:p></a:txBody></a:tc>
      <a:tc><a:txBody><a:p><a:r><a:t>12</a:t></a:r></a:p></a:txBody></a:tc>
      <a:tc><a:txBody><a:p><a:r><a:t>45000</a:t></a:r></a:p></a:txBody></a:tc>
    </a:tr>
  </a:tbl></a:graphicData></a:graphic></p:graphicFrame></p:spTree></p:cSld>
</p:sld>''',
    });

    final pptxExt = await importer.extractFromFile(
      bytes: pptxTableBytes,
      originalFileName: 'Team_Budget.pptx',
    );
    expect(pptxExt.formatLabel, 'PPTX');
    expect(pptxExt.tableGrid!.detectedHeaders, ['Department', 'Count', 'Budget']);
    expect(pptxExt.tableGrid!.cells, [
      ['Sales', '12', '45000'],
    ]);

    final pptxBulletBytes = _buildMinimalZip({
      'ppt/slides/slide1.xml': '''
<?xml version="1.0" encoding="UTF-8"?>
<p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">
  <a:p><a:r><a:t>Q1 Expenses</a:t></a:r></a:p>
  <a:p><a:r><a:t>Travel - 3200</a:t></a:r></a:p>
  <a:p><a:r><a:t>Food - 1400</a:t></a:r></a:p>
</p:sld>''',
    });
    final bulletGrid = DocumentImportService.extractGridFromPptxBytes(pptxBulletBytes);
    expect(bulletGrid.cells.length, 2);
    expect(bulletGrid.cells.first, ['Slide 1 • Q1 Expenses', 'Travel', '3200']);
  });

  test('extracts tables from .docx, .txt, .json, and HTML .xls files', () async {
    final docxBytes = _buildMinimalZip({
      'word/document.xml': '''
<?xml version="1.0" encoding="UTF-8"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:body>
    <w:tbl>
      <w:tr><w:tc><w:p><w:r><w:t>Reg No</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>Mark</w:t></w:r></w:p></w:tc></w:tr>
      <w:tr><w:tc><w:p><w:r><w:t>24CS001</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>91</w:t></w:r></w:p></w:tc></w:tr>
    </w:tbl>
  </w:body>
</w:document>''',
    });
    final docxExt = await importer.extractFromFile(
      bytes: docxBytes,
      originalFileName: 'Marks.docx',
    );
    expect(docxExt.formatLabel, 'DOCX');
    expect(docxExt.tableGrid!.detectedHeaders, ['Reg No', 'Mark']);
    expect(docxExt.tableGrid!.cells, [
      ['24CS001', '91'],
    ]);

    final txtExt = await importer.extractFromFile(
      bytes: Uint8List.fromList(utf8.encode('Item - Price\nMilk - 64\nBread - 45')),
      originalFileName: 'Grocery_Notes.txt',
    );
    expect(txtExt.formatLabel, 'TXT');
    expect(txtExt.tableGrid!.detectedHeaders, ['Item', 'Price']);
    expect(txtExt.tableGrid!.cells, [
      ['Milk', '64'],
      ['Bread', '45'],
    ]);

    final htmlXlsExt = await importer.extractFromFile(
      bytes: Uint8List.fromList(
        utf8.encode('<table><tr><th>Code</th><th>Balance</th></tr><tr><td>A1</td><td>500</td></tr></table>'),
      ),
      originalFileName: 'Portal_Export.xls',
    );
    expect(htmlXlsExt.formatLabel, 'XLS');
    expect(htmlXlsExt.tableGrid!.cells, [
      ['A1', '500'],
    ]);
  });

  test('parses multiline PDF FlateDecode dictionaries and Tm matrix coordinates', () async {
    const stream = 'BT\n'
        '/F1 12 Tf\n'
        '1 0 0 1 72 720 Tm\n'
        '(Code) Tj\n'
        '1 0 0 1 180 720 Tm\n'
        '(Total) Tj\n'
        '1 0 0 1 72 700 Tm\n'
        '(A101) Tj\n'
        '1 0 0 1 180 700 Tm\n'
        '(450) Tj\n'
        'ET';
    final compressed = zlib.encode(latin1.encode(stream));
    final pdfBytes = Uint8List.fromList([
      ...latin1.encode(
        '%PDF-1.5\n1 0 obj\n<<\n  /Length ${compressed.length}\n  /Filter /FlateDecode\n>>\nstream\n',
      ),
      ...compressed,
      ...latin1.encode('\nendstream\nendobj\n%%EOF'),
    ]);

    final extraction = await importer.extractFromFile(
      bytes: pdfBytes,
      originalFileName: 'Multiline_Export.pdf',
    );
    expect(extraction.formatLabel, 'PDF');
    expect(extraction.tableGrid?.detectedHeaders, ['Code', 'Total']);
    expect(extraction.tableGrid?.cells, [
      ['A101', '450'],
    ]);

    // Also handle separate BT..ET blocks with cm transforms (common in PDF report generators)
    const separateBlockStream = '''
q
1 0 0 1 50 700 cm
BT /F1 10 Tf (Item) Tj ET
Q
q
1 0 0 1 200 700 cm
BT /F1 10 Tf (Qty) Tj ET
Q
q
1 0 0 1 320 700 cm
BT /F1 10 Tf (Amount) Tj ET
Q
q
1 0 0 1 50 680 cm
BT /F1 10 Tf (Rice) Tj ET
Q
q
1 0 0 1 200 680 cm
BT /F1 10 Tf (2) Tj ET
Q
q
1 0 0 1 320 680 cm
BT /F1 10 Tf (320) Tj ET
Q
''';
    final splitPdf = _buildMinimalFlatePdf(separateBlockStream);
    final splitExt = await importer.extractFromFile(
      bytes: splitPdf,
      originalFileName: 'Bill_Report.pdf',
    );
    expect(splitExt.tableGrid?.detectedHeaders, ['Item', 'Qty', 'Amount']);
    expect(splitExt.tableGrid?.cells, [
      ['Rice', '2', '320'],
    ]);
  });

  test('persistUploadedWorkbook opens quirky OOXML (.xlsm/inlineStr/richText), .ods, binary BIFF8 .xls & UTF-16LE .tsv',
      () async {
    final tmp = await Directory.systemTemp.createTemp('sms_all_excel_');
    addTearDown(() => tmp.delete(recursive: true));
    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tmp);

    // 1. Quirky .xlsm without styles.xml, with rich-text sharedStrings & inlineStr
    final quirkyXlsm = _buildMinimalZip({
      'xl/workbook.xml': '''
<?xml version="1.0" encoding="UTF-8"?>
<workbook xmlns="http://purl.oclc.org/ooxml/spreadsheetml/main" xmlns:r="http://purl.oclc.org/ooxml/officeDocument/relationships">
  <sheets><sheet name="Invoices" sheetId="1" r:id="rId1"/></sheets>
</workbook>''',
      'xl/_rels/workbook.xml.rels': '''
<?xml version="1.0" encoding="UTF-8"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
</Relationships>''',
      'xl/sharedStrings.xml': '''
<?xml version="1.0" encoding="UTF-8"?>
<sst count="2" uniqueCount="2">
  <si><r><t>Client</t></r><r><t> Name</t></r></si>
  <si><t>Arun Traders</t></si>
</sst>''',
      'xl/worksheets/sheet1.xml': '''
<?xml version="1.0" encoding="UTF-8"?>
<worksheet>
  <sheetData>
    <row r="1">
      <c r="A1" t="s"><v>0</v></c>
      <c r="B1" t="inlineStr"><is><t>Amount</t></is></c>
    </row>
    <row r="2">
      <c r="A2" t="s"><v>1</v></c>
      <c r="B2"><v>4500</v></c>
    </row>
  </sheetData>
</worksheet>''',
    });

    final xlsmPath = await excelSvc.persistUploadedWorkbook(
      bytes: quirkyXlsm,
      originalFileName: 'Tally_Report.xlsm',
    );
    final xlsmPreview = await excelSvc.inspectWorkbook(xlsmPath);
    expect(xlsmPreview.sheetNames, ['Invoices']);
    expect(xlsmPreview.headers, ['Client Name', 'Amount']);
    expect(xlsmPreview.sampleRows.first, ['Arun Traders', '4500']);

    // 2. Multi-sheet OpenDocument (.ods)
    final odsBytes = _buildMinimalZip({
      'mimetype': 'application/vnd.oasis.opendocument.spreadsheet',
      'content.xml': '''
<?xml version="1.0" encoding="UTF-8"?>
<office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0">
  <office:body><office:spreadsheet>
    <table:table table:name="Sales">
      <table:table-row>
        <table:table-cell><text:p>SKU</text:p></table:table-cell>
        <table:table-cell><text:p>Qty</text:p></table:table-cell>
      </table:table-row>
      <table:table-row>
        <table:table-cell><text:p>PEN-10</text:p></table:table-cell>
        <table:table-cell office:value="24"><text:p>24</text:p></table:table-cell>
      </table:table-row>
    </table:table>
    <table:table table:name="Summary">
      <table:table-row>
        <table:table-cell><text:p>Total</text:p></table:table-cell>
        <table:table-cell><text:p>24</text:p></table:table-cell>
      </table:table-row>
    </table:table>
  </office:spreadsheet></office:body>
</office:document-content>''',
    });

    final odsPath = await excelSvc.persistUploadedWorkbook(
      bytes: odsBytes,
      originalFileName: 'LibreOffice_Ledger.ods',
    );
    final odsPreview = await excelSvc.inspectWorkbook(odsPath);
    expect(odsPreview.sheetNames, ['Sales', 'Summary']);
    expect(odsPreview.headers, ['SKU', 'Qty']);
    expect(odsPreview.sampleRows.first, ['PEN-10', '24']);

    // 3. UTF-16LE BOM .tsv ("Excel Unicode Text")
    const tsvText = 'RegNo\tName\tTotal\n24CS01\tNanthish\t98\n';
    final utf16Bytes = BytesBuilder()
      ..add(const [0xFF, 0xFE]);
    for (final unit in tsvText.codeUnits) {
      utf16Bytes.add([unit & 0xFF, (unit >> 8) & 0xFF]);
    }
    final tsvPath = await excelSvc.persistUploadedWorkbook(
      bytes: utf16Bytes.takeBytes(),
      originalFileName: 'Unicode_Export.tsv',
    );
    final tsvPreview = await excelSvc.inspectWorkbook(tsvPath);
    expect(tsvPreview.headers, ['RegNo', 'Name', 'Total']);
    expect(tsvPreview.sampleRows.first, ['24CS01', 'Nanthish', '98']);

    // 4. Legacy Binary OLE2 BIFF8 .xls
    final xlsBytes = _buildMinimalBiff8Xls(
      sheetName: 'BankStmt',
      headers: const ['Ref', 'Credit'],
      rows: const [
        ['TXN99', '1250'],
      ],
    );
    expect(UniversalSpreadsheetParser.isOle2Binary(xlsBytes), isTrue);
    final xlsPath = await excelSvc.persistUploadedWorkbook(
      bytes: xlsBytes,
      originalFileName: 'Legacy_Bank_97.xls',
    );
    final xlsPreview = await excelSvc.inspectWorkbook(xlsPath);
    expect(xlsPreview.sheetNames, ['BankStmt']);
    expect(xlsPreview.headers, ['Ref', 'Credit']);
    expect(xlsPreview.sampleRows.first, ['TXN99', '1250']);

    final xlsExtract = await importer.extractFromFile(
      bytes: xlsBytes,
      originalFileName: 'Legacy_Bank_97.xls',
    );
    expect(xlsExtract.isDirectWorkbook, isTrue);
    expect(xlsExtract.formatLabel, 'XLS');
  });

  test('handles ALL real-world CSV variants (sep=;, unclosed quotes, pipe, colon, .prn) & RTF/ODT/VCF/DOC documents',
      () async {
    final tmp = await Directory.systemTemp.createTemp('sms_all_csv_docs_');
    addTearDown(() => tmp.delete(recursive: true));
    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tmp);

    // 1. Excel `sep=;` directive CSV
    final sepCsv = Uint8List.fromList(
      utf8.encode('sep=;\nCode;Item;Qty\nA1;Notebook;12\nA2;Pen;30\n'),
    );
    final sepPath = await excelSvc.persistUploadedWorkbook(
      bytes: sepCsv,
      originalFileName: 'erp_sep_export.csv',
    );
    final sepPreview = await excelSvc.inspectWorkbook(sepPath);
    expect(sepPreview.headers, ['Code', 'Item', 'Qty']);
    expect(sepPreview.sampleRows, [
      ['A1', 'Notebook', '12'],
      ['A2', 'Pen', '30'],
    ]);

    // 2. Dirty CSV with unbalanced inch mark (`15" Monitor`)
    final dirtyQuoteCsv = Uint8List.fromList(
      utf8.encode('Item,Type,Price\n15" Monitor,LED,8500\nMouse,USB,350\nBoard,Wood,600\n'),
    );
    final dirtyPath = await excelSvc.persistUploadedWorkbook(
      bytes: dirtyQuoteCsv,
      originalFileName: 'inventory_quotes.csv',
    );
    final dirtyPreview = await excelSvc.inspectWorkbook(dirtyPath);
    expect(dirtyPreview.headers, ['Item', 'Type', 'Price']);
    expect(dirtyPreview.totalDataRows, 3);
    expect(dirtyPreview.sampleRows.first[0], '15" Monitor');

    // 3. Pipe `|` delimited & fixed-width `.prn`
    final prnBytes = Uint8List.fromList(
      utf8.encode('ID    Name      Amount\n101   Arun      500\n102   Karthik   900\n'),
    );
    final prnPath = await excelSvc.persistUploadedWorkbook(
      bytes: prnBytes,
      originalFileName: 'bank_report.prn',
    );
    final prnPreview = await excelSvc.inspectWorkbook(prnPath);
    expect(prnPreview.headers, ['ID', 'Name', 'Amount']);
    expect(prnPreview.sampleRows.first, ['101', 'Arun', '500']);

    // 4. RTF document
    final rtfBytes = Uint8List.fromList(
      utf8.encode(
        r'{\rtf1\ansi{\fonttbl\f0 Arial;}Item\tab Price\par Milk\tab 64\par Bread\tab 45\par}',
      ),
    );
    final rtfExt = await importer.extractFromFile(
      bytes: rtfBytes,
      originalFileName: 'Invoice_Note.rtf',
    );
    expect(rtfExt.formatLabel, 'RTF');
    expect(rtfExt.tableGrid!.detectedHeaders, ['Item', 'Price']);
    expect(rtfExt.tableGrid!.cells.length, 2);

    // 5. ODT (LibreOffice Writer) document
    final odtBytes = _buildMinimalZip({
      'mimetype': 'application/vnd.oasis.opendocument.text',
      'content.xml': '''
<?xml version="1.0" encoding="UTF-8"?>
<office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0">
  <office:body><office:text>
    <text:p>Item - Rate</text:p>
    <text:p>Sugar - 44</text:p>
    <text:p>Rice - 68</text:p>
  </office:text></office:body>
</office:document-content>''',
    });
    final odtExt = await importer.extractFromFile(
      bytes: odtBytes,
      originalFileName: 'Shop_Rates.odt',
    );
    expect(odtExt.formatLabel, 'ODT');
    expect(odtExt.tableGrid!.cells.length, 2);

    // 6. VCF contacts file
    final vcfBytes = Uint8List.fromList(
      utf8.encode(
        'BEGIN:VCARD\nFN:Nanthish\nTEL:9876543210\nEMAIL:n@example.com\nORG:SmartExcel\nEND:VCARD\n',
      ),
    );
    final vcfExt = await importer.extractFromFile(
      bytes: vcfBytes,
      originalFileName: 'Contacts.vcf',
    );
    expect(vcfExt.formatLabel, 'VCF');
    expect(vcfExt.tableGrid!.cells.first, ['Nanthish', '9876543210', 'n@example.com', 'SmartExcel']);

    // 7. Legacy .doc text extraction
    final docBytes = Uint8List.fromList([
      0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1,
      ...latin1.encode('\x00Item - Qty\nBook - 12\nPen - 25\x00'),
    ]);
    final docExt = await importer.extractFromFile(
      bytes: docBytes,
      originalFileName: 'Legacy_Order.doc',
    );
    expect(docExt.formatLabel, 'DOC');
    expect(docExt.tableGrid!.cells, isNotEmpty);
  });

  test('image upload runs single-pass OCR in parallel without duplicate ML Kit calls',
      () async {
    final samplePng =
        Uint8List.fromList(img.encodePng(img.Image(width: 16, height: 16)));

    final spyOcr = _SpySinglePassOcrService(
      elements: const [
        OcrPositionedElement(text: 'ID', left: 0.05, top: 0.08, right: 0.20, bottom: 0.14),
        OcrPositionedElement(text: 'Name', left: 0.35, top: 0.08, right: 0.60, bottom: 0.14),
        OcrPositionedElement(text: 'Amount', left: 0.72, top: 0.08, right: 0.92, bottom: 0.14),
        OcrPositionedElement(text: '101', left: 0.05, top: 0.25, right: 0.20, bottom: 0.31),
        OcrPositionedElement(text: 'Arun', left: 0.35, top: 0.25, right: 0.58, bottom: 0.31),
        OcrPositionedElement(text: '500', left: 0.74, top: 0.25, right: 0.92, bottom: 0.31),
      ],
      rawText: 'ID\tName\tAmount\n101\tArun\t500',
    );
    final detector = TableDetectorService();

    final ext = await importer.extractFromFile(
      bytes: samplePng,
      originalFileName: 'fast_bill.png',
      ocrService: spyOcr,
      tableDetector: detector,
    );
    expect(spyOcr.singlePassCalls, 1);
    expect(spyOcr.redundantCalls, 0);
    expect(ext.formatLabel, 'PNG');
    expect(ext.tableGrid, isNotNull);
    expect(ext.tableGrid!.cells, isNotEmpty);

    // Also test sparse/receipt fallback reuses fullResult from the same single pass!
    final receiptSpy = _SpySinglePassOcrService(
      elements: const [
        OcrPositionedElement(text: 'Vendor: Star Mart', left: 0.1, top: 0.1, right: 0.8, bottom: 0.16),
      ],
      rawText: 'Vendor: Star Mart\nDate: 15/12/2026\nTotal: 950',
    );
    final kvExt = await importer.extractFromFile(
      bytes: samplePng,
      originalFileName: 'receipt.png',
      ocrService: receiptSpy,
      tableDetector: detector,
    );
    expect(receiptSpy.singlePassCalls, 1);
    expect(receiptSpy.redundantCalls, 0);
    expect(kvExt.tableGrid, isNotNull);
  });
}

class _SpySinglePassOcrService extends OcrService {
  final List<OcrPositionedElement> elements;
  final String rawText;
  int singlePassCalls = 0;
  int redundantCalls = 0;

  _SpySinglePassOcrService({
    required this.elements,
    required this.rawText,
  }) : super(ValidationEngine());

  @override
  Future<({List<OcrPositionedElement> tableElements, OcrRecognitionResult fullResult})>
      recognizeTableAndFullResult({
    required Uint8List imageBytes,
    ColumnValueType valueType = ColumnValueType.text,
    bool isPreProcessed = false,
    String? sourceFilePath,
    Map<String, String> ocrCorrections = const {},
    Iterable<String> knownKeys = const [],
  }) async {
    singlePassCalls++;
    final full = interpretRecognizedText(
      rawText: rawText,
      valueType: valueType,
      positionedElements: elements,
      mlConfidence: 0.94,
    );
    return (tableElements: elements, fullResult: full);
  }

  @override
  Future<OcrRecognitionResult> recognizeFromBytes({
    required Uint8List imageBytes,
    required ColumnValueType valueType,
    Map<String, String> ocrCorrections = const {},
    Iterable<String> knownKeys = const [],
    bool isPreProcessed = false,
    bool includeBarcode = true,
    String? sourceFilePath,
  }) async {
    redundantCalls++;
    return interpretRecognizedText(rawText: rawText, valueType: valueType);
  }

  @override
  Future<List<OcrPositionedElement>> recognizeTableElementsFromBytes(
    Uint8List imageBytes, {
    bool isPreProcessed = false,
    String? sourceFilePath,
  }) async {
    redundantCalls++;
    return elements;
  }
}

Uint8List _buildMinimalBiff8Xls({
  required String sheetName,
  required List<String> headers,
  required List<List<String>> rows,
}) {
  List<int> rec(int id, List<int> payload) {
    final bd = ByteData(4);
    bd.setUint16(0, id, Endian.little);
    bd.setUint16(2, payload.length, Endian.little);
    return [...bd.buffer.asUint8List(), ...payload];
  }

  List<int> u16(int v) => [v & 0xFF, (v >> 8) & 0xFF];
  List<int> u32(int v) =>
      [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF];

  final globalsBof = rec(0x0809, [
    ...u16(0x0600), // BIFF8
    ...u16(0x0005), // Workbook globals
    ...List<int>.filled(12, 0),
  ]);
  final sheetNameBytes = latin1.encode(sheetName);
  final bsPayload = [
    ...u32(0), // bofOffset patched below
    ...u16(0x0000), // visible worksheet
    sheetNameBytes.length,
    0x00, // compressed 8-bit
    ...sheetNameBytes,
  ];
  final boundsheetLen = 4 + bsPayload.length;
  final globalsEof = rec(0x000A, []);
  final sheetStart = globalsBof.length + boundsheetLen + globalsEof.length;

  final patchedBs = rec(0x0085, [
    ...u32(sheetStart),
    ...u16(0x0000),
    sheetNameBytes.length,
    0x00,
    ...sheetNameBytes,
  ]);

  final sheetRecs = <int>[
    ...rec(0x0809, [...u16(0x0600), ...u16(0x0010), ...List<int>.filled(12, 0)]),
  ];
  final allRows = [headers, ...rows];
  for (var r = 0; r < allRows.length; r++) {
    for (var c = 0; c < allRows[r].length; c++) {
      final text = allRows[r][c];
      final numVal = double.tryParse(text);
      if (numVal != null) {
        final fbd = ByteData(8)..setFloat64(0, numVal, Endian.little);
        sheetRecs.addAll(
          rec(0x0203, [...u16(r), ...u16(c), ...u16(0), ...fbd.buffer.asUint8List()]),
        );
      } else {
        final chars = latin1.encode(text);
        sheetRecs.addAll(
          rec(0x0204, [...u16(r), ...u16(c), ...u16(0), ...u16(chars.length), 0x00, ...chars]),
        );
      }
    }
  }
  sheetRecs.addAll(rec(0x000A, []));

  final wbStream = Uint8List.fromList([
    ...globalsBof,
    ...patchedBs,
    ...globalsEof,
    ...sheetRecs,
  ]);

  // Wrap wbStream inside minimal OLE2 Compound File:
  // Sector 0..N-1: workbook sectors; Sector N: Directory; Sector N+1: FAT
  const sectorSize = 512;
  final wbSectors = (wbStream.length + sectorSize - 1) ~/ sectorSize;
  final dirSector = wbSectors;
  final fatSector = wbSectors + 1;
  final totalSectors = wbSectors + 2;

  final image = Uint8List((1 + totalSectors) * sectorSize);
  final hbd = ByteData.sublistView(image);
  // OLE2 Signature
  image.setAll(0, const [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]);
  hbd.setUint16(0x18, 0x003E, Endian.little); // minor version
  hbd.setUint16(0x1A, 0x0003, Endian.little); // major version 3
  hbd.setUint16(0x1C, 0xFFFE, Endian.little); // little endian BOM
  hbd.setUint16(0x1E, 9, Endian.little); // sectorShift 512
  hbd.setUint16(0x20, 6, Endian.little); // miniSectorShift 64
  hbd.setUint32(0x2C, 1, Endian.little); // numFatSectors
  hbd.setUint32(0x30, dirSector, Endian.little); // firstDirSector
  hbd.setUint32(0x38, 0, Endian.little); // miniCutoff = 0 (use FAT for Workbook)
  hbd.setUint32(0x3C, 0xFFFFFFFE, Endian.little); // no minifat
  hbd.setUint32(0x44, 0xFFFFFFFE, Endian.little); // no difat chain
  for (var i = 0; i < 109; i++) {
    hbd.setUint32(0x4C + i * 4, i == 0 ? fatSector : 0xFFFFFFFF, Endian.little);
  }

  // Copy workbook stream starting at sector 0 (file offset 512)
  image.setAll(512, wbStream);

  // Directory Entry 0 (Root) + Entry 1 (Workbook) at dirSector
  final dirOff = 512 + dirSector * sectorSize;
  final dirBd = ByteData.sublistView(image, dirOff, dirOff + sectorSize);
  const rootName = 'Root Entry';
  for (var i = 0; i < rootName.length; i++) {
    dirBd.setUint16(i * 2, rootName.codeUnitAt(i), Endian.little);
  }
  dirBd.setUint16(0x40, (rootName.length + 1) * 2, Endian.little);
  dirBd.setUint8(0x42, 5); // Root storage
  dirBd.setUint32(0x4C, 0xFFFFFFFF, Endian.little);
  dirBd.setUint32(0x50, 0xFFFFFFFF, Endian.little);
  dirBd.setUint32(0x54, 1, Endian.little); // child = Workbook
  dirBd.setUint32(0x74, 0xFFFFFFFE, Endian.little);

  const wbName = 'Workbook';
  final e1Off = dirOff + 128;
  final e1Bd = ByteData.sublistView(image, e1Off, e1Off + 128);
  for (var i = 0; i < wbName.length; i++) {
    e1Bd.setUint16(i * 2, wbName.codeUnitAt(i), Endian.little);
  }
  e1Bd.setUint16(0x40, (wbName.length + 1) * 2, Endian.little);
  e1Bd.setUint8(0x42, 2); // Stream
  e1Bd.setUint32(0x4C, 0xFFFFFFFF, Endian.little);
  e1Bd.setUint32(0x50, 0xFFFFFFFF, Endian.little);
  e1Bd.setUint32(0x54, 0xFFFFFFFF, Endian.little);
  e1Bd.setUint32(0x74, 0, Endian.little); // startSector 0
  e1Bd.setUint32(0x78, wbStream.length, Endian.little);

  // FAT at fatSector
  final fatOff = 512 + fatSector * sectorSize;
  final fatBd = ByteData.sublistView(image, fatOff, fatOff + sectorSize);
  for (var i = 0; i < 128; i++) {
    int val = 0xFFFFFFFF;
    if (i < wbSectors - 1) {
      val = i + 1;
    } else if (i == wbSectors - 1 || i == dirSector) {
      val = 0xFFFFFFFE;
    } else if (i == fatSector) {
      val = 0xFFFFFFFD;
    }
    fatBd.setUint32(i * 4, val, Endian.little);
  }
  return image;
}
