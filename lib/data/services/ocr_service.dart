import 'dart:io';
import 'dart:typed_data';

import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../domain/entities/scanning.dart';
import '../../domain/services/validation_engine.dart';

class OcrRecognitionResult {
  final String rawText;
  final String filteredValue;
  final String? detectedRegisterNumber;
  final String? detectedBarcode;
  final List<DigitConfidence> digitConfidences;
  final double overallConfidence;
  final List<double> detectedQuestionMarks;
  final double? detectedWrittenTotal;

  const OcrRecognitionResult({
    required this.rawText,
    required this.filteredValue,
    this.detectedRegisterNumber,
    this.detectedBarcode,
    required this.digitConfidences,
    required this.overallConfidence,
    this.detectedQuestionMarks = const [],
    this.detectedWrittenTotal,
  });
}

/// On-device offline OCR, Barcode/QR, Document Scanner, and Handwriting
/// correction learning service.
class OcrService {
  final ValidationEngine _validationEngine;

  OcrService(this._validationEngine);

  /// Launches Google ML Kit's on-device Document Scanner UI (crop, filter, deskew).
  Future<List<String>> scanWithDocumentScanner({int maxPages = 1}) async {
    final options = DocumentScannerOptions(
      documentFormats: const {DocumentFormat.jpeg},
      mode: ScannerMode.full,
      pageLimit: maxPages,
      isGalleryImport: true,
    );
    final scanner = DocumentScanner(options: options);
    try {
      final result = await scanner.scanDocument();
      return result.images ?? const [];
    } finally {
      await scanner.close();
    }
  }

  /// Runs on-device ML Kit Text Recognition + Barcode/QR scan on cropped bytes.
  Future<OcrRecognitionResult> recognizeFromBytes({
    required Uint8List imageBytes,
    required ColumnValueType valueType,
    Map<String, String> staffHandwritingCorrections = const {},
    Iterable<String> knownRegisterNumbers = const [],
  }) async {
    final tempDir = await getTemporaryDirectory();
    final tempFile = File(
      p.join(tempDir.path, 'ocr_${DateTime.now().millisecondsSinceEpoch}.jpg'),
    );
    await tempFile.writeAsBytes(imageBytes, flush: true);

    final inputImage = InputImage.fromFilePath(tempFile.path);
    final textRecognizer = TextRecognizer(script: TextRecognitionScript.latin);
    final barcodeScanner = BarcodeScanner(formats: [BarcodeFormat.all]);

    try {
      final recognized = await textRecognizer.processImage(inputImage);
      final barcodes = await barcodeScanner.processImage(inputImage);

      final barcodeVal =
          barcodes.isNotEmpty ? barcodes.first.rawValue : null;
      final rawText = recognized.text.trim();

      return interpretRecognizedText(
        rawText: rawText,
        barcodeValue: barcodeVal,
        valueType: valueType,
        staffHandwritingCorrections: staffHandwritingCorrections,
        knownRegisterNumbers: knownRegisterNumbers,
      );
    } finally {
      await textRecognizer.close();
      await barcodeScanner.close();
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    }
  }

  /// Pure parsing + confidence scoring + staff handwriting correction lookup
  /// (also directly unit-testable without native ML Kit channel).
  OcrRecognitionResult interpretRecognizedText({
    required String rawText,
    String? barcodeValue,
    required ColumnValueType valueType,
    Map<String, String> staffHandwritingCorrections = const {},
    Iterable<String> knownRegisterNumbers = const [],
  }) {
    var effectiveText = rawText.trim();
    if (staffHandwritingCorrections.containsKey(effectiveText)) {
      effectiveText = staffHandwritingCorrections[effectiveText]!;
    }

    // Extract register number: check known Excel roster first, then standard college pattern.
    final detectedReg = _matchKnownRegister(
          effectiveText,
          knownRegisterNumbers,
        ) ??
        _matchKnownRegister(barcodeValue ?? '', knownRegisterNumbers) ??
        RegExp(r'\b\d{2}[A-Z]{2,4}\d{2,4}\b')
            .firstMatch(effectiveText.toUpperCase())
            ?.group(0) ??
        _extractRegFromBarcode(barcodeValue);

    String filtered;
    switch (valueType) {
      case ColumnValueType.number:
        var markSource = effectiveText;
        if (detectedReg != null && detectedReg.isNotEmpty) {
          markSource = markSource.replaceAll(
            RegExp(RegExp.escape(detectedReg), caseSensitive: false),
            ' ',
          );
        }
        filtered = _extractMarkNumber(markSource);
        if (filtered.isEmpty && markSource.toUpperCase().contains('AB')) {
          filtered = 'AB';
        }
        break;
      case ColumnValueType.registerNo:
        filtered = detectedReg ??
            effectiveText.replaceAll(RegExp(r'\s+'), '').toUpperCase();
        break;
      case ColumnValueType.date:
        filtered = _validationEngine.tryFormatDate(effectiveText) ?? effectiveText;
        break;
      case ColumnValueType.attendance:
        filtered = effectiveText.toUpperCase().contains('AB') ? 'AB' : 'P';
        break;
      case ColumnValueType.grade:
        filtered = effectiveText.toUpperCase().replaceAll(RegExp(r'[^A-Z+]'), '');
        break;
      case ColumnValueType.text:
        filtered = effectiveText;
        break;
    }

    final digitConfs = scoreCharacterConfidences(
      filtered,
      rawSource: rawText,
    );
    final avgConf = digitConfs.isEmpty
        ? 0.0
        : digitConfs.map((d) => d.confidence).reduce((a, b) => a + b) /
            digitConfs.length;

    return OcrRecognitionResult(
      rawText: rawText,
      filteredValue: filtered,
      detectedRegisterNumber: detectedReg,
      detectedBarcode: barcodeValue,
      digitConfidences: digitConfs,
      overallConfidence: double.parse(avgConf.toStringAsFixed(2)),
    );
  }

  /// Flags visually ambiguous handwritten digits (`7` vs `1`, `5` vs `S`, `8` vs `B`, `0` vs `O`, `2` vs `Z`).
  List<DigitConfidence> scoreCharacterConfidences(
    String value, {
    required String rawSource,
  }) {
    final ambiguousChars = {'7', '1', '5', '8', '0', '2'};
    final hadSubstitution = rawSource != value &&
        RegExp(r'[OlISBZ]').hasMatch(rawSource);

    return value.split('').map((ch) {
      double conf = 0.94;
      if (hadSubstitution && ambiguousChars.contains(ch)) {
        conf = 0.62;
      } else if (ch == '7' || ch == '1') {
        conf = 0.74; // Commonly confused handwritten digits highlighted in red
      } else if (ch == '8' || ch == '5') {
        conf = 0.82;
      }
      return DigitConfidence(character: ch, confidence: conf);
    }).toList();
  }

  String? _extractRegFromBarcode(String? barcode) {
    if (barcode == null || barcode.isEmpty) return null;
    final match =
        RegExp(r'\d{2}[A-Z]{2,4}\d{2,4}').firstMatch(barcode.toUpperCase());
    return match?.group(0);
  }

  String? _matchKnownRegister(String text, Iterable<String> knownRegisters) {
    if (text.trim().isEmpty) return null;
    final upper = text.toUpperCase();
    final sorted = knownRegisters
        .map((r) => r.trim().toUpperCase())
        .where((r) => r.isNotEmpty)
        .toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final reg in sorted) {
      final pattern = RegExp('(^|[^A-Z0-9])${RegExp.escape(reg)}([^A-Z0-9]|\$)');
      if (pattern.hasMatch(upper)) {
        return reg;
      }
    }
    return null;
  }

  String _extractMarkNumber(String markSource) {
    final trimmed = markSource.trim();
    if (trimmed.isEmpty) return '';
    // If there is a clear mark/total/score label line, prefer the number on it
    final labelMatch = RegExp(
      r'(?:TOTAL|MARK|MARKS|SCORE)\s*[:=\-]?\s*([0-9OlISB.]+)',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (labelMatch != null) {
      final candidate = _validationEngine.extractNumbersOnly(labelMatch.group(1)!);
      if (candidate.isNotEmpty) return candidate;
    }
    // If multiple whitespace-separated numeric tokens exist (e.g., "Q1 85"), prefer the last valid number token
    final tokens = trimmed
        .split(RegExp(r'\s+'))
        .map(_validationEngine.extractNumbersOnly)
        .where((t) => t.isNotEmpty)
        .toList();
    if (tokens.length > 1) {
      return tokens.last;
    }
    return _validationEngine.extractNumbersOnly(trimmed);
  }
}
