import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

// ignore: depend_on_referenced_packages
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_mark_scan/data/services/document_import_service.dart';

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
  });
}
