import 'dart:io';
import 'dart:typed_data';

import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../domain/entities/scanning.dart';
import '../../domain/services/validation_engine.dart';

class OcrPositionedElement {
  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;
  final double confidence;

  const OcrPositionedElement({
    required this.text,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    this.confidence = 0.9,
  });

  double get centerX => (left + right) / 2.0;
  double get centerY => (top + bottom) / 2.0;
}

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

  /// Extracts word/token elements with normalized 0..1 bounding boxes for Table Mode OCR.
  Future<List<OcrPositionedElement>> recognizeTableElementsFromBytes(
    Uint8List imageBytes,
  ) async {
    final decoded = img.decodeImage(imageBytes);
    if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
      return const [];
    }
    final imgW = decoded.width.toDouble();
    final imgH = decoded.height.toDouble();

    final tempDir = await getTemporaryDirectory();
    final tempFile = File(
      p.join(tempDir.path, 'tbl_ocr_${DateTime.now().millisecondsSinceEpoch}.jpg'),
    );
    await tempFile.writeAsBytes(imageBytes, flush: true);

    final inputImage = InputImage.fromFilePath(tempFile.path);
    final textRecognizer = TextRecognizer(script: TextRecognitionScript.latin);

    try {
      final recognized = await textRecognizer.processImage(inputImage);
      final elements = <OcrPositionedElement>[];
      for (final block in recognized.blocks) {
        for (final line in block.lines) {
          if (line.elements.isEmpty) {
            final box = line.boundingBox;
            final txt = line.text.trim();
            if (txt.isEmpty) continue;
            elements.add(
              OcrPositionedElement(
                text: txt,
                left: (box.left / imgW).clamp(0.0, 1.0),
                top: (box.top / imgH).clamp(0.0, 1.0),
                right: (box.right / imgW).clamp(0.0, 1.0),
                bottom: (box.bottom / imgH).clamp(0.0, 1.0),
                confidence: line.confidence ?? 0.9,
              ),
            );
            continue;
          }
          for (final el in line.elements) {
            final box = el.boundingBox;
            final txt = el.text.trim();
            if (txt.isEmpty) continue;
            elements.add(
              OcrPositionedElement(
                text: txt,
                left: (box.left / imgW).clamp(0.0, 1.0),
                top: (box.top / imgH).clamp(0.0, 1.0),
                right: (box.right / imgW).clamp(0.0, 1.0),
                bottom: (box.bottom / imgH).clamp(0.0, 1.0),
                confidence: el.confidence ?? line.confidence ?? 0.9,
              ),
            );
          }
        }
      }
      return elements;
    } finally {
      await textRecognizer.close();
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

    // Extract register number: check known Excel roster first, then labeled/college patterns.
    final detectedReg = _matchKnownRegister(
          effectiveText,
          knownRegisterNumbers,
        ) ??
        _matchKnownRegister(barcodeValue ?? '', knownRegisterNumbers) ??
        _extractRegisterFromPatterns(effectiveText) ??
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
          // Also strip space-separated variants of detectedReg if matched loosely
          final looseRegPattern = detectedReg
              .split('')
              .map(RegExp.escape)
              .join(r'[\s\-]*');
          markSource = markSource.replaceAll(
            RegExp(looseRegPattern, caseSensitive: false),
            ' ',
          );
        }
        filtered = _extractMarkNumber(markSource);
        if (filtered.isEmpty && RegExp(r'\bAB\b').hasMatch(markSource.toUpperCase())) {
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
        filtered = RegExp(r'\bAB\b').hasMatch(effectiveText.toUpperCase()) ? 'AB' : 'P';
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
    return _extractRegisterFromPatterns(barcode);
  }

  String? _extractRegisterFromPatterns(String text) {
    if (text.trim().isEmpty) return null;
    final upper = text.toUpperCase();

    // 1. Explicit label match: REG NO / REGISTER NO / ROLL NO / USN / HT NO
    final labeled = RegExp(
      r'(?:REG(?:ISTER)?(?:\s*\.?\s*NO)?|ROLL(?:\s*\.?\s*NO)?|USN|HT\s*NO|HALL\s*TICKET|ADMISSION\s*NO)\s*[:=\-#]?\s*([A-Z0-9\-]{5,18})',
      caseSensitive: false,
    ).firstMatch(upper);
    if (labeled != null) {
      final candidate = labeled.group(1)!.replaceAll('-', '');
      if (RegExp(r'\d').hasMatch(candidate) && candidate.length >= 4) {
        return candidate;
      }
    }

    // 2. Common alphanumeric college register formats (e.g. 24CS001, 2024CSE019, RA2411003010)
    final alphaNum = RegExp(r'\b\d{2,4}[A-Z]{1,5}\d{2,5}\b').firstMatch(upper) ??
        RegExp(r'\b[A-Z]{1,4}\d{6,14}\b').firstMatch(upper);
    if (alphaNum != null) return alphaNum.group(0);

    // 3. Long pure numeric university register number (8..16 digits, e.g. 714024104001)
    final numericReg = RegExp(r'\b\d{8,16}\b').firstMatch(upper);
    if (numericReg != null) return numericReg.group(0);

    return null;
  }

  String? _matchKnownRegister(String text, Iterable<String> knownRegisters) {
    if (text.trim().isEmpty) return null;
    final upper = text.toUpperCase();
    final collapsed = upper.replaceAll(RegExp(r'[\s\-]+'), '');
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
    // Second pass: match when OCR inserted spaces/hyphens inside the register code
    for (final reg in sorted) {
      final regCompact = reg.replaceAll(RegExp(r'[\s\-]+'), '');
      if (regCompact.length >= 5 && collapsed.contains(regCompact)) {
        return reg;
      }
    }
    return null;
  }

  String _extractMarkNumber(String markSource) {
    final trimmed = markSource.trim();
    if (trimmed.isEmpty) return '';

    // 1. Prefer explicit total/mark/score labels (including "85 / 100" -> extracts 85)
    final labelMatch = RegExp(
      r'(?:GRAND\s+TOTAL|TOTAL\s+MARKS?(?:\s+OBTAINED)?|MARKS?\s+OBTAINED|NET\s+MARK|TOTAL|MARKS?|SCORE)\s*[:=\-]?\s*([0-9OlISB]+(?:\.[0-9OlISB]+)?)',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (labelMatch != null) {
      final rawToken = labelMatch.group(1)!;
      if (_isValidMarkToken(rawToken, allowPureLetters: true)) {
        final candidate = _validationEngine.extractNumbersOnly(rawToken);
        if (candidate.isNotEmpty) return candidate;
      }
    }

    // 2. Fraction format like "85 / 100" or "78/100"
    final fractionMatch = RegExp(
      r'\b([0-9]{1,3}(?:\.[0-9]+)?)\s*/\s*(?:100|50|75|80|60|25|20|10)\b',
    ).firstMatch(trimmed);
    if (fractionMatch != null) {
      return fractionMatch.group(1)!;
    }

    // 3. Collect real numeric tokens (must contain a digit unless single short handwritten token)
    final rawTokens = trimmed
        .split(RegExp(r'\s+'))
        .map((t) => t.replaceAll(RegExp(r'^[^A-Za-z0-9.]+|[^A-Za-z0-9.]+$'), ''))
        .where((t) => t.isNotEmpty)
        .toList();

    final validTokens = <String>[];
    for (final token in rawTokens) {
      if (!_isValidMarkToken(token, allowPureLetters: rawTokens.length == 1)) {
        continue;
      }
      final numStr = _validationEngine.extractNumbersOnly(token);
      if (numStr.isNotEmpty && double.tryParse(numStr) != null) {
        validTokens.add(numStr);
      }
    }

    if (validTokens.isEmpty) return '';
    if (validTokens.length == 1) return validTokens.first;

    // Prefer a plausible mark value (<= 100) if multiple numbers appear (e.g. "Q1 85" or "100 -> 85")
    final markCandidates = validTokens.where((t) {
      final v = double.tryParse(t);
      return v != null && v >= 0 && v <= 100;
    }).toList();
    if (markCandidates.isNotEmpty) {
      return markCandidates.last;
    }
    return validTokens.last;
  }

  /// Ensures normal English words (like "NO", "IS", "PASS", "SUB", "BOOKLET")
  /// are never converted into fake numbers via O->0, I->1, S->5, B->8 substitutions.
  bool _isValidMarkToken(String token, {required bool allowPureLetters}) {
    if (token.isEmpty) return false;
    if (RegExp(r'\d').hasMatch(token)) {
      // Reject long alphanumeric words that happen to have a digit unless mostly numeric
      final digitCount = RegExp(r'\d').allMatches(token).length;
      final letterCount = RegExp(r'[A-Za-z]').allMatches(token).length;
      if (letterCount > digitCount && letterCount >= 3) return false;
      return true;
    }
    // Only allow pure lookalike letters (e.g. "l", "O", "SO") when isolated in a tight mark crop
    return allowPureLetters &&
        token.length <= 2 &&
        RegExp(r'^[OlISB]+$').hasMatch(token);
  }
}
