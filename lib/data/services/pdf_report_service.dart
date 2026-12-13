import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../domain/entities/scanning.dart';

/// Generates clean A4 PDF exports for any scanned sheet or workbook entries.
class PdfReportService {
  Future<Uint8List> buildSheetPdf({
    required String title,
    required String sheetName,
    required List<String> headers,
    required List<List<String>> rows,
    String? accountEmail,
  }) async {
    final doc = pw.Document();
    final safeHeaders = headers.isEmpty
        ? const ['Column A', 'Column B', 'Column C']
        : headers;

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (context) => [
          pw.Container(
            padding: const pw.EdgeInsets.only(bottom: 10),
            decoration: const pw.BoxDecoration(
              border: pw.Border(
                bottom: pw.BorderSide(color: PdfColors.indigo800, width: 1.5),
              ),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  title,
                  style: pw.TextStyle(
                    fontSize: 16,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.indigo900,
                  ),
                ),
                pw.SizedBox(height: 4),
                pw.Text(
                  'Tab: $sheetName • ${rows.length} rows'
                  '${accountEmail != null && accountEmail.isNotEmpty ? ' • $accountEmail' : ''}',
                  style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 14),
          pw.TableHelper.fromTextArray(
            headers: safeHeaders,
            data: rows,
            headerStyle: pw.TextStyle(
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.white,
              fontSize: 10,
            ),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.indigo800),
            cellStyle: const pw.TextStyle(fontSize: 9.5),
            cellPadding: const pw.EdgeInsets.symmetric(
              horizontal: 8,
              vertical: 6,
            ),
          ),
        ],
      ),
    );

    return doc.save();
  }

  Future<Uint8List> buildResultsPdf({
    required ScanSession session,
    required List<ScanResult> results,
    String? accountEmail,
  }) {
    return buildSheetPdf(
      title: session.title,
      sheetName: session.sheetName,
      headers: const ['ID / Key', 'Label / Item', 'Value', 'Col'],
      rows: results
          .map((r) => [r.rowKey, r.rowLabel, r.confirmedValue, r.targetColumn])
          .toList(),
      accountEmail: accountEmail,
    );
  }

  Future<String> savePdfFile({
    required Uint8List bytes,
    required String fileName,
    Directory? overrideDirectory,
  }) async {
    final dir = overrideDirectory ?? await getApplicationDocumentsDirectory();
    final exportDir = Directory(p.join(dir.path, 'exports'));
    if (!await exportDir.exists()) {
      await exportDir.create(recursive: true);
    }
    final outPath = p.join(exportDir.path, fileName);
    await File(outPath).writeAsBytes(bytes, flush: true);
    return outPath;
  }

  Future<void> shareOrPrintPdf({
    required Uint8List bytes,
    required String fileName,
  }) async {
    await Printing.sharePdf(bytes: bytes, filename: fileName);
  }
}
