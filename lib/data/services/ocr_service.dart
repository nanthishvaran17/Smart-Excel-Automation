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

class ReceiptLineItem {
  final String itemName;
  final String qty;
  final String rate;
  final String amount;

  const ReceiptLineItem({
    required this.itemName,
    this.qty = '1',
    this.rate = '',
    required this.amount,
  });
}

/// #3 Structured invoice, bill, receipt & business card extraction result.
class ReceiptParseResult {
  final String? vendorName;
  final String? invoiceNumber;
  final String? date;
  final String? phone;
  final String? email;
  final String? gstin;
  final String? taxAmount;
  final String? grandTotal;
  final List<ReceiptLineItem> items;

  const ReceiptParseResult({
    this.vendorName,
    this.invoiceNumber,
    this.date,
    this.phone,
    this.email,
    this.gstin,
    this.taxAmount,
    this.grandTotal,
    this.items = const [],
  });

  bool get hasMeaningfulData =>
      items.isNotEmpty ||
      grandTotal != null ||
      invoiceNumber != null ||
      phone != null ||
      email != null;

  List<List<String>> toLineItemRows() {
    if (items.isNotEmpty) {
      return items
          .map(
            (i) => [
              invoiceNumber ?? date ?? (vendorName ?? 'BILL'),
              i.itemName,
              i.qty,
              i.rate.isEmpty ? i.amount : i.rate,
              i.amount,
              date ?? '',
            ],
          )
          .toList();
    }
    return [
      [
        invoiceNumber ?? date ?? 'BILL',
        vendorName ?? 'Receipt',
        '1',
        grandTotal ?? '',
        grandTotal ?? '',
        date ?? '',
      ],
    ];
  }
}

class OcrRecognitionResult {
  final String rawText;
  final String filteredValue;
  final String? detectedKey;
  final String? detectedLabel;
  final String? detectedBarcode;
  final List<String> extractedLines;
  final Map<String, String> extractedKeyValues;
  final ReceiptParseResult? receiptData;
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
    this.receiptData,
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
    Uint8List uprightBytes = imageBytes;
    try {
      final decoded = img.decodeImage(imageBytes);
      if (decoded != null &&
          decoded.exif.imageIfd.hasOrientation &&
          decoded.exif.imageIfd.orientation != 1) {
        uprightBytes = Uint8List.fromList(
          img.encodeJpg(img.bakeOrientation(decoded), quality: 94),
        );
      }
    } catch (_) {}

    final tempDir = await getTemporaryDirectory();
    final tempFile = File(
      p.join(tempDir.path, 'ocr_${DateTime.now().millisecondsSinceEpoch}.jpg'),
    );
    await tempFile.writeAsBytes(uprightBytes, flush: true);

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
    final needsOrientationBake = decoded.exif.imageIfd.hasOrientation &&
        decoded.exif.imageIfd.orientation != 1;
    final oriented =
        needsOrientationBake ? img.bakeOrientation(decoded) : decoded;
    final imgW = oriented.width.toDouble();
    final imgH = oriented.height.toDouble();
    final uprightBytes = needsOrientationBake
        ? Uint8List.fromList(img.encodeJpg(oriented, quality: 94))
        : imageBytes;

    final tempDir = await getTemporaryDirectory();
    final tempFile = File(
      p.join(tempDir.path, 'tbl_ocr_${DateTime.now().millisecondsSinceEpoch}.jpg'),
    );
    await tempFile.writeAsBytes(uprightBytes, flush: true);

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

    final parsedReceipt = extractStructuredReceiptOrCard(rawText);

    return OcrRecognitionResult(
      rawText: rawText,
      filteredValue: filtered,
      detectedKey: detectedKey,
      detectedLabel: detectedLabel,
      detectedBarcode: barcodeValue,
      extractedLines: lines,
      extractedKeyValues: keyValues,
      receiptData: parsedReceipt.hasMeaningfulData ? parsedReceipt : null,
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
      final cleanedToken = cleanDigitLookalikes(token);
      final numStr = _validationEngine.extractNumbersOnly(cleanedToken);
      if (numStr.isNotEmpty && double.tryParse(numStr) != null) {
        validTokens.add(numStr);
      }
    }

    if (validTokens.isEmpty) return '';
    return validTokens.last;
  }

  bool _isValidNumberToken(String token, {required bool allowPureLetters}) {
    if (token.isEmpty) return false;
    // Prefer clean digit recovery for noisy phone numbers / amounts before parsing.
    final cleanedToken = cleanDigitLookalikes(token);
    if (RegExp(r'\d').hasMatch(cleanedToken)) {
      final digitCount = RegExp(r'\d').allMatches(cleanedToken).length;
      final letterCount = RegExp(r'[A-Za-z]').allMatches(cleanedToken).length;
      if (letterCount > digitCount && letterCount >= 3) return false;
      return true;
    }
    return allowPureLetters &&
        token.length <= 2 &&
        RegExp(r'^[OlISB]+$').hasMatch(token);
  }

  /// Cleans OCR digit lookalikes (e.g. `84y0251663.` -> `8490251663`,
  /// `9l88911421` -> `9188911421`) ONLY when the token is predominantly numeric
  /// and not a structured alphanumeric ID/reg code like `21CS101` or `INV-101`.
  static String cleanDigitLookalikes(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';

    // Collapse space-broken phone numbers like `gs244056 54` -> `9524405654`
    // or `90902918 62` -> `9090291862`.
    final noSpaceCandidate = trimmed.replaceAll(' ', '');
    if (trimmed.contains(' ') &&
        RegExp(r'^[+\dA-Za-z()\[\].,\-]{8,16}$').hasMatch(noSpaceCandidate)) {
      final joinedClean = _cleanSingleDigitToken(noSpaceCandidate);
      if (RegExp(r'^\+?\d{8,14}$').hasMatch(joinedClean)) {
        return joinedClean;
      }
    }

    // Never mutate multi-word prose sentences unless they are isolated phone/number runs.
    if (trimmed.contains(' ') && !RegExp(r'^[\d\s.\-+()/]{7,}$').hasMatch(trimmed)) {
      return trimmed
          .split(RegExp(r'\s+'))
          .map(cleanDigitLookalikes)
          .join(' ');
    }

    return _cleanSingleDigitToken(trimmed);
  }

  static String _cleanSingleDigitToken(String trimmed) {
    var candidate = trimmed.replaceAll(RegExp(r'[.,;:]+$'), '');
    if (candidate.isEmpty) return trimmed;

    // Preserve structured uppercase ID / Reg codes (e.g., INV-101, CS301, 21CS101, TN01AB1234).
    if (RegExp(r'^[A-Z]{2,5}(?:[-_/]\d{2,10}|\d{2,5})$').hasMatch(candidate) ||
        RegExp(r'^\d{2,4}[A-Z]{2,5}\d{2,6}$').hasMatch(candidate) ||
        RegExp(r'^[A-Z]{2}\d{2}[A-Z]{1,2}\d{4}$').hasMatch(candidate)) {
      return trimmed;
    }

    final digitCount = RegExp(r'\d').allMatches(candidate).length;
    final alphaNumCount = RegExp(r'[A-Za-z0-9]').allMatches(candidate).length;
    if (digitCount == 0 || alphaNumCount == 0) return trimmed;

    // Require >= 65% digits (or 5+ digits with <= 4 lookalike chars).
    final nonDigitCount = candidate.length - digitCount;
    if (digitCount / alphaNumCount < 0.65 &&
        !(digitCount >= 5 && nonDigitCount <= 4)) {
      return trimmed;
    }

    // Handwritten `1` inside digit sequences is often misread as `)` `(` `]` `[` `!` `|`.
    var normalized = candidate.replaceAllMapped(
      RegExp(r'(?<=[0-9A-Za-z()\[\]!|])[()\[\]!|](?=[0-9A-Za-z()\[\]!|])'),
      (_) => '1',
    );
    normalized = normalized.replaceAll(RegExp(r'[.)!]+$'), '');

    final mapped = normalized
        .replaceAll('O', '0')
        .replaceAll('o', '0')
        .replaceAll('D', '0')
        .replaceAll('Q', '0')
        .replaceAll('l', '1')
        .replaceAll('i', '1')
        .replaceAll('I', '1')
        .replaceAll('|', '1')
        .replaceAll('!', '1')
        .replaceAll('Z', '2')
        .replaceAll('z', '2')
        .replaceAll('E', '3')
        .replaceAll('S', '5')
        .replaceAll('s', '5')
        .replaceAll('b', '6')
        .replaceAll('G', '6')
        .replaceAll('T', '7')
        .replaceAll('t', '7')
        .replaceAll('B', '8')
        .replaceAll('y', '9')
        .replaceAll('g', '9')
        .replaceAll('q', '9');

    // Only accept conversion if the result is actually a clean number/phone token.
    if (RegExp(r'^[+\-]?\d[\d\-/]*\d$|^\d+$').hasMatch(mapped)) {
      return mapped;
    }
    return trimmed;
  }

  /// #3 Extracts structured Vendor, Invoice No, Date, Phone/Email/GSTIN,
  /// Grand Total, and multi-row Line Items from bills, receipts, or cards.
  ReceiptParseResult extractStructuredReceiptOrCard(String rawText) {
    final lines = rawText
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (lines.isEmpty) return const ReceiptParseResult();

    String? vendor;
    for (final line in lines.take(4)) {
      if (line.length >= 3 &&
          !RegExp(r'^(tax\s*invoice|receipt|bill|cash\s*memo|gstin|date|inv)',
                  caseSensitive: false)
              .hasMatch(line) &&
          !RegExp(r'^\d+$').hasMatch(line)) {
        vendor = line;
        break;
      }
    }

    final invMatch = RegExp(
      r'\b(?:inv(?:oice)?|bill|receipt)\s*(?:no|#|number)?[:\s.\-]*([A-Za-z0-9\-/]{2,20})',
      caseSensitive: false,
    ).firstMatch(rawText);
    final gstMatch = RegExp(
      r'\b(\d{2}[A-Z]{5}\d{4}[A-Z][A-Z\d]Z[A-Z\d])\b',
    ).firstMatch(rawText.toUpperCase());
    final emailMatch = RegExp(
      r'[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}',
    ).firstMatch(rawText);
    final phoneMatch = RegExp(
      r'(?:\+91[\s\-]?)?[6-9]\d{9}\b',
    ).firstMatch(rawText.replaceAll(' ', ''));

    String? detectedDate;
    final dateM = RegExp(r'\b(\d{1,2}[/\-.]\d{1,2}[/\-.]\d{2,4})\b')
        .firstMatch(rawText);
    if (dateM != null) detectedDate = dateM.group(1);

    String? taxAmt;
    String? grandTotal;
    final items = <ReceiptLineItem>[];

    final skipSummaryPattern = RegExp(
      r'^(sub\s*total|subtotal|grand\s*total|total|net\s*amount|payable|cgst|sgst|igst|gst|tax|discount|round\s*off|cash|upi|card|change|balance)\b',
      caseSensitive: false,
    );

    // Match lines ending with price/qty tokens: e.g. "Sugar  2  50  100.00" or "Milk 2x32 64" or "Tea 45.00"
    final multiColLine = RegExp(
      r'^(.+?)\s+(\d+(?:\.\d+)?)\s*[xX*]\s*(\d+(?:\.\d+)?)\s*[=:\s]*[₹$€£]?\s*(\d+(?:,\d{3})*(?:\.\d{1,2})?)$',
    );
    final threeNumLine = RegExp(
      r'^(.+?)\s+(\d+(?:\.\d+)?)\s+[₹$€£]?\s*(\d+(?:,\d{3})*(?:\.\d{1,2})?)\s+[₹$€£]?\s*(\d+(?:,\d{3})*(?:\.\d{1,2})?)$',
    );
    final singlePriceLine = RegExp(
      r'^([A-Za-z][A-Za-z0-9\s\-/&().]{2,40}?)\s+[₹$€£]?\s*(\d+(?:,\d{3})*(?:\.\d{1,2})?)$',
    );

    for (final line in lines) {
      final cleanLine = line.replaceAll(RegExp(r'\s+'), ' ').trim();
      final lower = cleanLine.toLowerCase();

      if (RegExp(r'\b(grand\s*total|net\s*amount|total\s*payable|total)\b')
          .hasMatch(lower)) {
        final nums = RegExp(r'(\d+(?:,\d{3})*(?:\.\d{1,2})?)')
            .allMatches(cleanLine)
            .toList();
        if (nums.isNotEmpty) {
          grandTotal = nums.last.group(1)!.replaceAll(',', '');
        }
        continue;
      }
      if (RegExp(r'\b(gst|cgst|sgst|igst|vat|tax)\b').hasMatch(lower) &&
          !lower.contains('invoice')) {
        final nums = RegExp(r'(\d+(?:,\d{3})*(?:\.\d{1,2})?)')
            .allMatches(cleanLine)
            .toList();
        if (nums.isNotEmpty && !cleanLine.trim().endsWith('%')) {
          taxAmt = nums.last.group(1)!.replaceAll(',', '');
        }
        continue;
      }

      if (skipSummaryPattern.hasMatch(cleanLine) ||
          lower.contains('phone') ||
          lower.contains('mob') ||
          lower.contains('date') ||
          lower.contains('gstin')) {
        continue;
      }

      final m1 = multiColLine.firstMatch(cleanLine);
      if (m1 != null) {
        items.add(
          ReceiptLineItem(
            itemName: m1.group(1)!.trim(),
            qty: m1.group(2)!,
            rate: m1.group(3)!,
            amount: m1.group(4)!.replaceAll(',', ''),
          ),
        );
        continue;
      }
      final m2 = threeNumLine.firstMatch(cleanLine);
      if (m2 != null) {
        items.add(
          ReceiptLineItem(
            itemName: m2.group(1)!.trim(),
            qty: m2.group(2)!,
            rate: m2.group(3)!.replaceAll(',', ''),
            amount: m2.group(4)!.replaceAll(',', ''),
          ),
        );
        continue;
      }
      final m3 = singlePriceLine.firstMatch(cleanLine);
      if (m3 != null) {
        final name = m3.group(1)!.trim();
        final amt = m3.group(2)!.replaceAll(',', '');
        if (name.length >= 3 && !RegExp(r'^(no|pin|code)$', caseSensitive: false).hasMatch(name)) {
          items.add(ReceiptLineItem(itemName: name, amount: amt));
        }
      }
    }

    if (grandTotal == null && items.isNotEmpty) {
      final sum = items
          .map((e) => double.tryParse(e.amount) ?? 0)
          .fold<double>(0, (a, b) => a + b);
      if (sum > 0) {
        grandTotal = sum.toStringAsFixed(sum == sum.roundToDouble() ? 0 : 2);
      }
    }

    return ReceiptParseResult(
      vendorName: vendor,
      invoiceNumber: invMatch?.group(1),
      date: detectedDate,
      phone: phoneMatch?.group(0),
      email: emailMatch?.group(0),
      gstin: gstMatch?.group(1),
      taxAmount: taxAmt,
      grandTotal: grandTotal,
      items: items,
    );
  }
}
