import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../domain/entities/academic.dart';
import '../../domain/entities/reports.dart';
import '../../domain/entities/scanning.dart';

/// Generates official college result PDF sheets with header, analytics summary,
/// student mark table, and Staff / HOD / Controller of Examinations signature blocks.
class PdfReportService {
  Future<Uint8List> buildResultSheetPdf({
    required InstitutionConfig institution,
    required ScanSession session,
    required List<ScanResult> results,
    required ClassAnalytics analytics,
  }) async {
    final doc = pw.Document();

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (context) => [
          // College Header
          pw.Container(
            padding: const pw.EdgeInsets.only(bottom: 12),
            decoration: const pw.BoxDecoration(
              border: pw.Border(
                bottom: pw.BorderSide(color: PdfColors.indigo900, width: 1.5),
              ),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                pw.Text(
                  institution.name.toUpperCase(),
                  style: pw.TextStyle(
                    fontSize: 16,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.indigo900,
                  ),
                ),
                pw.SizedBox(height: 3),
                pw.Text(
                  '${institution.address} • Institution Code: ${institution.code}',
                  style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
                ),
                pw.SizedBox(height: 6),
                pw.Text(
                  'OFFICIAL MARK STATEMENT • ${session.examName}',
                  style: pw.TextStyle(
                    fontSize: 11,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 12),

          // Subject Metadata & Analytics Strip
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text('Subject: ${session.subjectName}'),
              pw.Text('Staff: ${session.staffName}'),
              pw.Text('Column: ${session.targetColumn}'),
            ],
          ),
          pw.SizedBox(height: 8),
          pw.Container(
            padding: const pw.EdgeInsets.all(10),
            decoration: pw.BoxDecoration(
              color: PdfColors.grey100,
              borderRadius: pw.BorderRadius.circular(6),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceAround,
              children: [
                _stat('Total', '${analytics.totalStudents}'),
                _stat('Pass', '${analytics.passCount}'),
                _stat('Fail', '${analytics.failCount}'),
                _stat('Absent', '${analytics.absentCount}'),
                _stat('Avg', analytics.classAverage.toStringAsFixed(1)),
                _stat('Topper', '${analytics.highestMark.toStringAsFixed(0)}'),
              ],
            ),
          ),
          pw.SizedBox(height: 14),

          // Student Marks Table
          pw.TableHelper.fromTextArray(
            headerStyle: pw.TextStyle(
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.white,
              fontSize: 9.5,
            ),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.indigo800),
            cellStyle: const pw.TextStyle(fontSize: 9),
            cellAlignment: pw.Alignment.centerLeft,
            headers: const [
              'S.No',
              'Register No',
              'Student Name',
              'Mark / Value',
              'Status',
              'Confidence',
            ],
            data: List.generate(results.length, (index) {
              final r = results[index];
              final status = r.specialStatus == MarkSpecialStatus.normal
                  ? 'OK'
                  : r.specialStatus.code;
              return [
                '${index + 1}',
                r.registerNumber,
                r.studentName,
                r.confirmedValue,
                status,
                '${(r.overallConfidence * 100).round()}%',
              ];
            }),
          ),
          pw.SizedBox(height: 36),

          // Official Signatures
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              _signatureBlock('Evaluated By (Staff)', session.staffName),
              _signatureBlock('Head of Department (HOD)', 'Verified & Approved'),
              _signatureBlock('Controller of Examinations', 'Official Seal'),
            ],
          ),
        ],
      ),
    );

    return doc.save();
  }

  pw.Widget _stat(String label, String value) {
    return pw.Column(
      children: [
        pw.Text(
          value,
          style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
        ),
        pw.Text(
          label,
          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
        ),
      ],
    );
  }

  pw.Widget _signatureBlock(String roleTitle, String subtitle) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      children: [
        pw.Container(width: 130, height: 1, color: PdfColors.grey800),
        pw.SizedBox(height: 4),
        pw.Text(
          roleTitle,
          style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
        ),
        pw.Text(
          subtitle,
          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
        ),
      ],
    );
  }

  Future<String> savePdfToExports({
    required Uint8List pdfBytes,
    required String filePrefix,
  }) async {
    final dir = await getApplicationDocumentsDirectory();
    final exportDir = Directory(p.join(dir.path, 'exports'));
    if (!await exportDir.exists()) {
      await exportDir.create(recursive: true);
    }
    final safe = filePrefix.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final outPath = p.join(
      exportDir.path,
      '${safe}_${DateTime.now().millisecondsSinceEpoch}.pdf',
    );
    await File(outPath).writeAsBytes(pdfBytes, flush: true);
    return outPath;
  }

  Future<void> previewOrPrintPdf(Uint8List pdfBytes, String name) async {
    await Printing.layoutPdf(
      name: name,
      onLayout: (_) async => pdfBytes,
    );
  }
}
