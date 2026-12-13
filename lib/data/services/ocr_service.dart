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
  final String? detectedKey;
  final String? detectedLabel;
  final String? detectedBarcode;
  final List<String> extractedLines;
  final Map<String, String> extractedKeyValues;
  final List<DigitConfidence> digitConfidences;
  final double overallConfidence;

  const OcrRecognitionResult({
    required this.rawText,
    required this.filteredValue,
    this.detectedKey,
    this.detectedLabel,
    this.detectedBarcode,
    this.extractedLines = const [],
    this.extractedKeyValues = const {},
    required this.digitConfidences,
    required this.overallConfidence,
  });
}

/// Universal on-device offline OCR, Barcode/QR, Document Scanner, and
/// key-value / line extraction service for any document, receipt, form, or sheet.
class OcrService {
  final ValidationEngine _validationEngine;

  OcrService(this._validationEngine);

  /// Launches Google ML Kit's on-device Document Scanner UI (crop, filter, deskew).
  Future<List<String>> scanWithDocumentScanner({int maxPages = 5}) async {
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

  /// Runs on-device ML Kit Text Recognition + Barcode/QR scan on image bytes.
  Future<OcrRecognitionResult> recognizeFromBytes({
    required Uint8List imageBytes,
    required ColumnValueType valueType,
    Map<String, String> ocrCorrections = const {},
    Iterable<String> knownKeys = const [],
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
        ocrCorrections: ocrCorrections,
        knownKeys: knownKeys,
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

  /// Universal text parser: extracts lines, Key: Value pairs, IDs/barcodes,
  /// numbers/amounts, dates, and confidence scores without college-only limits.
  OcrRecognitionResult interpretRecognizedText({
    required String rawText,
    String? barcodeValue,
    required ColumnValueType valueType,
    Map<String, String> ocrCorrections = const {},
    Iterable<String> knownKeys = const [],
  }) {
    var effectiveText = rawText.trim();
    if (ocrCorrections.containsKey(effectiveText)) {
      effectiveText = ocrCorrections[effectiveText]!;
    }

    final lines = effectiveText
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final keyValues = _extractKeyValuePairs(lines);

    final detectedKey = _matchKnownKey(effectiveText, knownKeys) ??
        _matchKnownKey(barcodeValue ?? '', knownKeys) ??
        _extractKeyFromKeyValues(keyValues) ??
        _extractIdPattern(effectiveText) ??
        (barcodeValue != null && barcodeValue.trim().isNotEmpty
            ? barcodeValue.trim()
            : null);

    final detectedLabel = _extractLabelFromKeyValues(keyValues);

    String filtered;
    switch (valueType) {
      case ColumnValueType.number:
        filtered = _extractBestNumber(effectiveText, keyValues, detectedKey);
        break;
      case ColumnValueType.idCode:
        filtered = detectedKey ??
            effectiveText.replaceAll(RegExp(r'\s+'), '').toUpperCase();
        break;
      case ColumnValueType.date:
        filtered = _extractDate(effectiveText) ??
            _validationEngine.tryFormatDate(effectiveText) ??
            effectiveText;
        break;
      case ColumnValueType.yesNo:
        final upper = effectiveText.toUpperCase();
        if (RegExp(r'\b(YES|Y|PRESENT|P|TRUE|PAID|DONE)\b').hasMatch(upper)) {
          filtered = 'YES';
        } else if (RegExp(r'\b(NO|N|ABSENT|AB|FALSE|UNPAID)\b')
            .hasMatch(upper)) {
          filtered = 'NO';
        } else {
          filtered = effectiveText;
        }
        break;
      case ColumnValueType.text:
        filtered = keyValues.isNotEmpty
            ? keyValues.values.last
            : (lines.isNotEmpty ? lines.join(' ') : effectiveText);
        break;
    }

    final digitConfs = scoreCharacterConfidences(
      filtered,
      rawSource: rawText,
    );
    final avgConf = digitConfs.isEmpty
        ? (effectiveText.isNotEmpty ? 0.85 : 0.0)
        : digitConfs.map((d) => d.confidence).reduce((a, b) => a + b) /
            digitConfs.length;

    return OcrRecognitionResult(
      rawText: rawText,
      filteredValue: filtered,
      detectedKey: detectedKey,
      detectedLabel: detectedLabel,
      detectedBarcode: barcodeValue,
      extractedLines: lines,
      extractedKeyValues: keyValues,
      digitConfidences: digitConfs,
      overallConfidence: double.parse(avgConf.toStringAsFixed(2)),
    );
  }

  /// Flags visually ambiguous characters (`7` vs `1`, `5` vs `S`, `8` vs `B`, `0` vs `O`, `2` vs `Z`).
  List<DigitConfidence> scoreCharacterConfidences(
    String value, {
    required String rawSource,
  }) {
    final ambiguousChars = {'7', '1', '5', '8', '0', '2'};
    final hadSubstitution =
        rawSource != value && RegExp(r'[OlISBZ]').hasMatch(rawSource);

    return value.split('').map((ch) {
      double conf = 0.94;
      if (hadSubstitution && ambiguousChars.contains(ch)) {
        conf = 0.62;
      } else if (ch == '7' || ch == '1') {
        conf = 0.74;
      } else if (ch == '8' || ch == '5') {
        conf = 0.82;
      }
      return DigitConfidence(character: ch, confidence: conf);
    }).toList();
  }

  Map<String, String> _extractKeyValuePairs(List<String> lines) {
    final map = <String, String>{};
    final kvRegex = RegExp(r'^([A-Za-z][A-Za-z0-9\s./#\-]{1,28}?)\s*[:=\-]\s*(.+)$');
    for (final line in lines) {
      final m = kvRegex.firstMatch(line);
      if (m == null) continue;
      final k = m.group(1)!.trim();
      final v = m.group(2)!.trim();
      if (k.isNotEmpty && v.isNotEmpty) {
        map[k] = v;
      }
    }
    return map;
  }

  String? _extractKeyFromKeyValues(Map<String, String> kv) {
    for (final entry in kv.entries) {
      final k = entry.key.toLowerCase();
      if (k == 'id' ||
          k.contains('code') ||
          k.contains('inv') ||
          k.contains('bill') ||
          k.contains('ref') ||
          k.contains('no') ||
          k.contains('sku') ||
          k.contains('reg')) {
        return entry.value.trim();
      }
    }
    return null;
  }

  String? _extractLabelFromKeyValues(Map<String, String> kv) {
    for (final entry in kv.entries) {
      final k = entry.key.toLowerCase();
      if (k.contains('name') ||
          k.contains('item') ||
          k.contains('title') ||
          k.contains('desc') ||
          k.contains('customer') ||
          k.contains('vendor') ||
          k.contains('product')) {
        return entry.value.trim();
      }
    }
    return null;
  }

  String? _extractDate(String text) {
    final match = RegExp(
      r'\b(\d{1,2}[/\-.]\d{1,2}[/\-.]\d{4}|\d{4}[/\-.]\d{1,2}[/\-.]\d{1,2})\b',
    ).firstMatch(text);
    if (match == null) return null;
    return _validationEngine.tryFormatDate(match.group(1)!);
  }

  String? _extractIdPattern(String text) {
    if (text.trim().isEmpty) return null;
    final upper = text.toUpperCase();

    final labeled = RegExp(
      r'(?:ID|CODE|SKU|INV(?:OICE)?|BILL|REF|NO|REG(?:ISTER)?)\s*[:=\-#]?\s*([A-Z0-9\-]{3,20})',
      caseSensitive: false,
    ).firstMatch(upper);
    if (labeled != null) {
      final candidate = labeled.group(1)!.trim();
      if (RegExp(r'\d').hasMatch(candidate) && candidate.length >= 3) {
        return candidate;
      }
    }

    final alphaNum = RegExp(r'\b[A-Z]{2,5}-?\d{2,8}\b').firstMatch(upper) ??
        RegExp(r'\b\d{2,4}[A-Z]{1,5}\d{2,5}\b').firstMatch(upper);
    if (alphaNum != null) return alphaNum.group(0);

    return null;
  }

  String? _matchKnownKey(String text, Iterable<String> knownKeys) {
    if (text.trim().isEmpty) return null;
    final upper = text.toUpperCase();
    final collapsed = upper.replaceAll(RegExp(r'[\s\-]+'), '');
    final sorted = knownKeys
        .map((r) => r.trim().toUpperCase())
        .where((r) => r.isNotEmpty)
        .toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final key in sorted) {
      final pattern = RegExp('(^|[^A-Z0-9])${RegExp.escape(key)}([^A-Z0-9]|\$)');
      if (pattern.hasMatch(upper)) {
        return key;
      }
    }
    for (final key in sorted) {
      final compact = key.replaceAll(RegExp(r'[\s\-]+'), '');
      if (compact.length >= 4 && collapsed.contains(compact)) {
        return key;
      }
    }
    return null;
  }

  String _extractBestNumber(
    String source,
    Map<String, String> keyValues,
    String? detectedKey,
  ) {
    var working = source.trim();
    if (working.isEmpty) return '';

    // Check labeled numeric fields first (Total, Amount, Qty, Price, Value, etc.)
    for (final entry in keyValues.entries) {
      final k = entry.key.toLowerCase();
      if (k.contains('total') ||
          k.contains('amount') ||
          k.contains('price') ||
          k.contains('qty') ||
          k.contains('count') ||
          k.contains('val') ||
          k.contains('score') ||
          k.contains('rate') ||
          k.contains('balance')) {
        final cleaned = _validationEngine.extractNumbersOnly(entry.value);
        if (cleaned.isNotEmpty && double.tryParse(cleaned) != null) {
          return cleaned;
        }
      }
    }

    if (detectedKey != null && detectedKey.isNotEmpty) {
      working = working.replaceAll(
        RegExp(RegExp.escape(detectedKey), caseSensitive: false),
        ' ',
      );
    }

    final rawTokens = working
        .split(RegExp(r'\s+'))
        .map((t) => t.replaceAll(RegExp(r'^[^A-Za-z0-9.\-]+|[^A-Za-z0-9.]+$'), ''))
        .where((t) => t.isNotEmpty)
        .toList();

    final validTokens = <String>[];
    for (final token in rawTokens) {
      if (!_isValidNumberToken(token, allowPureLetters: rawTokens.length == 1)) {
        continue;
      }
      final numStr = _validationEngine.extractNumbersOnly(token);
      if (numStr.isNotEmpty && double.tryParse(numStr) != null) {
        validTokens.add(numStr);
      }
    }

    if (validTokens.isEmpty) return '';
    return validTokens.last;
  }

  bool _isValidNumberToken(String token, {required bool allowPureLetters}) {
    if (token.isEmpty) return false;
    if (RegExp(r'\d').hasMatch(token)) {
      final digitCount = RegExp(r'\d').allMatches(token).length;
      final letterCount = RegExp(r'[A-Za-z]').allMatches(token).length;
      if (letterCount > digitCount && letterCount >= 3) return false;
      return true;
    }
    return allowPureLetters &&
        token.length <= 2 &&
        RegExp(r'^[OlISB]+$').hasMatch(token);
  }
}
