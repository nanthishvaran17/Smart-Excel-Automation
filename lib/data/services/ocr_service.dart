import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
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
  final List<OcrPositionedElement> positionedElements;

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
    this.positionedElements = const [],
  });
}

/// Universal on-device offline OCR, Barcode/QR, Document Scanner, and
/// key-value / line extraction service for any document, receipt, form, or sheet.
class OcrService {
  final ValidationEngine _validationEngine;
  int _tempSeq = 0;
  TextRecognizer? _cachedRecognizer;
  BarcodeScanner? _cachedBarcodeScanner;

  OcrService(this._validationEngine);

  TextRecognizer get _textRecognizer =>
      _cachedRecognizer ??= TextRecognizer(script: TextRecognitionScript.latin);

  BarcodeScanner get _barcodeScanner =>
      _cachedBarcodeScanner ??= BarcodeScanner(formats: [BarcodeFormat.all]);

  Future<void> dispose() async {
    await _cachedRecognizer?.close();
    _cachedRecognizer = null;
    await _cachedBarcodeScanner?.close();
    _cachedBarcodeScanner = null;
  }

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

  /// Reads JPEG SOF dimensions + EXIF orientation or PNG IHDR dimensions
  /// directly from raw header bytes in microseconds without pixel decoding.
  static ({int width, int height, int orientation, bool isJpeg})?
      readImageHeaderFast(Uint8List data) {
    // PNG: 8-byte signature + IHDR chunk (width at 16..19, height at 20..23)
    if (data.length >= 24 &&
        data[0] == 0x89 &&
        data[1] == 0x50 &&
        data[2] == 0x4E &&
        data[3] == 0x47) {
      final w = (data[16] << 24) | (data[17] << 16) | (data[18] << 8) | data[19];
      final h = (data[20] << 24) | (data[21] << 16) | (data[22] << 8) | data[23];
      if (w > 0 && h > 0) {
        return (width: w, height: h, orientation: 1, isJpeg: false);
      }
      return null;
    }

    // JPEG: SOI (FF D8), optional APP1 EXIF Orientation (tag 0x0112), and SOF0..2
    if (data.length < 24 || data[0] != 0xFF || data[1] != 0xD8) return null;
    var orientation = 1;
    int? width;
    int? height;
    var i = 2;
    while (i + 4 < data.length) {
      if (data[i] != 0xFF) break;
      final marker = data[i + 1];
      if (marker == 0xD9 || marker == 0xDA) break;
      if (marker == 0x00 ||
          marker == 0x01 ||
          (marker >= 0xD0 && marker <= 0xD7)) {
        i += 2;
        continue;
      }
      final segLen = (data[i + 2] << 8) | data[i + 3];
      if (segLen < 2 || i + 2 + segLen > data.length) break;

      if (marker == 0xE1 && segLen >= 18) {
        orientation = _parseExifOrientation(data, i + 4, i + 2 + segLen);
      } else if ((marker == 0xC0 || marker == 0xC1 || marker == 0xC2) &&
          i + 9 < data.length) {
        final h = (data[i + 5] << 8) | data[i + 6];
        final w = (data[i + 7] << 8) | data[i + 8];
        if (w > 0 && h > 0) {
          width = w;
          height = h;
          break;
        }
      }
      i += 2 + segLen;
    }
    if (width == null || height == null) return null;
    return (
      width: width,
      height: height,
      orientation: orientation,
      isJpeg: true,
    );
  }

  static int _parseExifOrientation(Uint8List data, int start, int end) {
    if (start + 14 > end) return 1;
    // Expect "Exif\0\0"
    if (data[start] != 0x45 ||
        data[start + 1] != 0x78 ||
        data[start + 2] != 0x69 ||
        data[start + 3] != 0x66 ||
        data[start + 4] != 0x00 ||
        data[start + 5] != 0x00) {
      return 1;
    }
    final tiff = start + 6;
    if (tiff + 8 > end) return 1;
    final littleEndian = data[tiff] == 0x49 && data[tiff + 1] == 0x49;
    final bigEndian = data[tiff] == 0x4D && data[tiff + 1] == 0x4D;
    if (!littleEndian && !bigEndian) return 1;

    int readU16(int o) => littleEndian
        ? (data[o] | (data[o + 1] << 8))
        : ((data[o] << 8) | data[o + 1]);
    int readU32(int o) => littleEndian
        ? (data[o] |
            (data[o + 1] << 8) |
            (data[o + 2] << 16) |
            (data[o + 3] << 24))
        : ((data[o] << 24) |
            (data[o + 1] << 16) |
            (data[o + 2] << 8) |
            data[o + 3]);

    final ifdOffset = readU32(tiff + 4);
    final ifdStart = tiff + ifdOffset;
    if (ifdStart + 2 > end) return 1;
    final count = readU16(ifdStart);
    for (var idx = 0; idx < count; idx++) {
      final entry = ifdStart + 2 + idx * 12;
      if (entry + 12 > end) break;
      final tag = readU16(entry);
      if (tag == 0x0112) {
        final val = readU16(entry + 8);
        return (val >= 1 && val <= 8) ? val : 1;
      }
    }
    return 1;
  }

  static Future<({Uint8List bytes, int width, int height})>
      _prepareUprightOcrImageAsync(
    Uint8List imageBytes, {
    bool isPreProcessed = false,
  }) async {
    final hdr = readImageHeaderFast(imageBytes);
    if (hdr != null) {
      final minDim = math.min(hdr.width, hdr.height);
      final maxDim = math.max(hdr.width, hdr.height);
      final rotated90 = hdr.orientation >= 5 && hdr.orientation <= 8;
      // Fast zero-decode pass for camera photos, screenshots, & pre-processed frames.
      // Android ML Kit InputImage.fromFilePath applies JPEG EXIF orientation natively
      // in C++, so swapped upright dimensions are all we need even for orientation 5..8!
      if (isPreProcessed || minDim >= 680 || maxDim >= 1100) {
        return (
          bytes: imageBytes,
          width: rotated90 ? hdr.height : hdr.width,
          height: rotated90 ? hdr.width : hdr.height,
        );
      }
    }
    if (Platform.environment['FLUTTER_TEST'] == 'true') {
      return _prepareUprightOcrImage(imageBytes);
    }
    return Isolate.run(() => _prepareUprightOcrImage(imageBytes));
  }

  static ({Uint8List bytes, int width, int height}) _prepareUprightOcrImage(
    Uint8List imageBytes,
  ) {
    try {
      final decoded = img.decodeImage(imageBytes);
      if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
        return (bytes: imageBytes, width: 0, height: 0);
      }
      final needsBake = decoded.exif.imageIfd.hasOrientation &&
          decoded.exif.imageIfd.orientation != 1;
      var working = needsBake ? img.bakeOrientation(decoded) : decoded;
      final minDim = math.min(working.width, working.height);
      final maxDim = math.max(working.width, working.height);
      var modified = needsBake;
      if (minDim < 680 && maxDim < 1100) {
        final scale = (1600 / maxDim).clamp(1.3, 2.2);
        working = img.copyResize(
          working,
          width: (working.width * scale).round(),
          height: (working.height * scale).round(),
          interpolation: img.Interpolation.linear,
        );
        modified = true;
      }
      final outBytes = modified
          ? Uint8List.fromList(img.encodeJpg(working, quality: 92))
          : imageBytes;
      return (bytes: outBytes, width: working.width, height: working.height);
    } catch (_) {
      return (bytes: imageBytes, width: 0, height: 0);
    }
  }

  /// Reconstructs reading order row-by-row from bounding boxes so multi-column
  /// layouts never scramble column-by-column. Wide horizontal gaps become `\t`.
  static String reconstructSpatialText(List<OcrPositionedElement> lineBoxes) {
    final valid = lineBoxes
        .where((e) => e.text.trim().isNotEmpty)
        .toList();
    if (valid.isEmpty) return '';

    final heights = valid
        .map((e) => (e.bottom - e.top).abs())
        .where((h) => h > 0)
        .toList()
      ..sort();
    final medianH = heights.isEmpty ? 0.025 : heights[heights.length ~/ 2];
    final rowTol = math.max(0.012, medianH * 0.55);
    final colGapThreshold = math.max(0.016, medianH * 1.15);

    // Compensate slight page tilt (±10 deg) so left & right columns on the same
    // line stay in the exact same text row.
    final slope = estimateTiltSlope(valid, medianH);
    double adjY(OcrPositionedElement e) => e.centerY - slope * (e.centerX - 0.5);

    valid.sort((a, b) => adjY(a).compareTo(adjY(b)));
    final rows = <List<OcrPositionedElement>>[];
    final rowCenters = <double>[];

    for (final item in valid) {
      final y = adjY(item);
      var placed = false;
      for (var i = rows.length - 1; i >= 0; i--) {
        if ((y - rowCenters[i]).abs() <= rowTol) {
          rows[i].add(item);
          final n = rows[i].length;
          rowCenters[i] = (rowCenters[i] * (n - 1) + y) / n;
          placed = true;
          break;
        }
        if (y - rowCenters[i] > rowTol * 2) break;
      }
      if (!placed) {
        rows.add([item]);
        rowCenters.add(y);
      }
    }

    final outLines = <String>[];
    for (final row in rows) {
      row.sort((a, b) => a.left.compareTo(b.left));
      final sb = StringBuffer();
      for (var i = 0; i < row.length; i++) {
        final cur = row[i].text.trim();
        if (i > 0) {
          final gap = row[i].left - row[i - 1].right;
          sb.write(gap >= colGapThreshold ? '\t' : ' ');
        }
        sb.write(cur);
      }
      final lineStr = sb.toString().trim();
      if (lineStr.isNotEmpty) outLines.add(lineStr);
    }
    return outLines.join('\n');
  }

  /// Estimates small horizontal camera/paper tilt (`dy / dx` clamped to ±10°)
  /// from same-band word/element pairs so tilted photos align rows accurately.
  static double estimateTiltSlope(
    List<OcrPositionedElement> items, [
    double? knownMedianHeight,
  ]) {
    if (items.length < 2) return 0.0;
    final medianH = knownMedianHeight ??
        (() {
          final hs = items
              .map((e) => (e.bottom - e.top).abs())
              .where((h) => h > 0)
              .toList()
            ..sort();
          return hs.isEmpty ? 0.025 : hs[hs.length ~/ 2];
        })();
    final maxDy = math.max(0.012, medianH * 0.85);
    final slopes = <double>[];

    for (var i = 0; i < items.length; i++) {
      final a = items[i];
      for (var j = i + 1; j < items.length; j++) {
        final b = items[j];
        final dx = (b.centerX - a.centerX).abs();
        if (dx < 0.14) continue;
        final dy = (b.centerY - a.centerY).abs();
        if (dy > maxDy) continue;
        final s = (b.centerY - a.centerY) / (b.centerX - a.centerX);
        if (s.abs() <= 0.18) {
          slopes.add(s);
        }
      }
    }
    if (slopes.length < 2) return 0.0;
    slopes.sort();
    return slopes[slopes.length ~/ 2];
  }

  /// Runs on-device ML Kit Text Recognition + optional Barcode/QR scan on image bytes
  /// and also returns normalized element boxes so Form mode needs only 1 ML Kit pass.
  Future<OcrRecognitionResult> recognizeFromBytes({
    required Uint8List imageBytes,
    required ColumnValueType valueType,
    Map<String, String> ocrCorrections = const {},
    Iterable<String> knownKeys = const [],
    bool isPreProcessed = false,
    bool includeBarcode = true,
    String? sourceFilePath,
  }) async {
    final prep = await _prepareUprightOcrImageAsync(
      imageBytes,
      isPreProcessed: isPreProcessed,
    );

    final canUseDirectFile = sourceFilePath != null &&
        sourceFilePath.trim().isNotEmpty &&
        identical(prep.bytes, imageBytes) &&
        await File(sourceFilePath).exists();
    File? tempFile;
    final String inputPath;
    if (canUseDirectFile) {
      inputPath = sourceFilePath;
    } else {
      final tempDir = await getTemporaryDirectory();
      tempFile = File(
        p.join(
          tempDir.path,
          'ocr_${DateTime.now().microsecondsSinceEpoch}_${_tempSeq++}.jpg',
        ),
      );
      await tempFile.writeAsBytes(prep.bytes);
      inputPath = tempFile.path;
    }

    final inputImage = InputImage.fromFilePath(inputPath);

    try {
      final recognizedFuture = _textRecognizer.processImage(inputImage);
      final barcodes = includeBarcode
          ? await _barcodeScanner.processImage(inputImage)
          : const <Barcode>[];
      final recognized = await recognizedFuture;

      final barcodeVal =
          barcodes.isNotEmpty ? barcodes.first.rawValue : null;

      return _buildFullResultFromRecognized(
        recognized: recognized,
        imgWidth: prep.width,
        imgHeight: prep.height,
        barcodeVal: barcodeVal,
        valueType: valueType,
        ocrCorrections: ocrCorrections,
        knownKeys: knownKeys,
      );
    } finally {
      tempFile?.delete().then<void>((_) {}, onError: (_) {});
    }
  }

  /// Extracts BOTH table word elements AND full structured OCR/receipt result
  /// in a single native ML Kit pass without duplicate image writes or decoding.
  Future<({List<OcrPositionedElement> tableElements, OcrRecognitionResult fullResult})>
      recognizeTableAndFullResult({
    required Uint8List imageBytes,
    ColumnValueType valueType = ColumnValueType.text,
    bool isPreProcessed = false,
    String? sourceFilePath,
    Map<String, String> ocrCorrections = const {},
    Iterable<String> knownKeys = const [],
  }) async {
    final prep = await _prepareUprightOcrImageAsync(
      imageBytes,
      isPreProcessed: isPreProcessed,
    );

    final canUseDirectFile = sourceFilePath != null &&
        sourceFilePath.trim().isNotEmpty &&
        identical(prep.bytes, imageBytes) &&
        await File(sourceFilePath).exists();
    File? tempFile;
    final String inputPath;
    if (canUseDirectFile) {
      inputPath = sourceFilePath;
    } else {
      final tempDir = await getTemporaryDirectory();
      tempFile = File(
        p.join(
          tempDir.path,
          'tbl_ocr_${DateTime.now().microsecondsSinceEpoch}_${_tempSeq++}.jpg',
        ),
      );
      await tempFile.writeAsBytes(prep.bytes);
      inputPath = tempFile.path;
    }

    final inputImage = InputImage.fromFilePath(inputPath);

    try {
      final recognized = await _textRecognizer.processImage(inputImage);
      final fullResult = _buildFullResultFromRecognized(
        recognized: recognized,
        imgWidth: prep.width,
        imgHeight: prep.height,
        barcodeVal: null,
        valueType: valueType,
        ocrCorrections: ocrCorrections,
        knownKeys: knownKeys,
      );
      return (
        tableElements: fullResult.positionedElements,
        fullResult: fullResult,
      );
    } finally {
      tempFile?.delete().then<void>((_) {}, onError: (_) {});
    }
  }

  OcrRecognitionResult _buildFullResultFromRecognized({
    required RecognizedText recognized,
    required int imgWidth,
    required int imgHeight,
    required String? barcodeVal,
    required ColumnValueType valueType,
    Map<String, String> ocrCorrections = const {},
    Iterable<String> knownKeys = const [],
  }) {
      final lineBoxes = <OcrPositionedElement>[];
      final positionedElements = <OcrPositionedElement>[];
      var confSum = 0.0;
      var confCount = 0;
      if (imgWidth > 0 && imgHeight > 0) {
        final imgW = imgWidth.toDouble();
        final imgH = imgHeight.toDouble();
        for (final block in recognized.blocks) {
          for (final line in block.lines) {
            final txt = line.text.trim();
            if (txt.isEmpty) continue;
            final c = line.confidence ?? 0.9;
            confSum += c;
            confCount++;

            if (line.elements.isEmpty) {
              final box = line.boundingBox;
              positionedElements.add(
                OcrPositionedElement(
                  text: txt,
                  left: (box.left / imgW).clamp(0.0, 1.0),
                  top: (box.top / imgH).clamp(0.0, 1.0),
                  right: (box.right / imgW).clamp(0.0, 1.0),
                  bottom: (box.bottom / imgH).clamp(0.0, 1.0),
                  confidence: c,
                ),
              );
            } else {
              for (final el in line.elements) {
                final elTxt = el.text.trim();
                if (elTxt.isEmpty) continue;
                final elBox = el.boundingBox;
                positionedElements.add(
                  OcrPositionedElement(
                    text: elTxt,
                    left: (elBox.left / imgW).clamp(0.0, 1.0),
                    top: (elBox.top / imgH).clamp(0.0, 1.0),
                    right: (elBox.right / imgW).clamp(0.0, 1.0),
                    bottom: (elBox.bottom / imgH).clamp(0.0, 1.0),
                    confidence: el.confidence ?? c,
                  ),
                );
              }
            }

            if (line.elements.length >= 2) {
              final lineH =
                  ((line.boundingBox.bottom - line.boundingBox.top) / imgH)
                      .abs();
              final splitGap = math.max(0.014, lineH * 0.78);
              final sortedEls = [...line.elements]..sort(
                  (a, b) => a.boundingBox.left.compareTo(b.boundingBox.left),
                );
              var segText = sortedEls.first.text.trim();
              var segLeft = (sortedEls.first.boundingBox.left / imgW).clamp(0.0, 1.0);
              var segTop = (sortedEls.first.boundingBox.top / imgH).clamp(0.0, 1.0);
              var segRight = (sortedEls.first.boundingBox.right / imgW).clamp(0.0, 1.0);
              var segBottom = (sortedEls.first.boundingBox.bottom / imgH).clamp(0.0, 1.0);
              for (var i = 1; i < sortedEls.length; i++) {
                final el = sortedEls[i];
                final elLeft = (el.boundingBox.left / imgW).clamp(0.0, 1.0);
                final elRight = (el.boundingBox.right / imgW).clamp(0.0, 1.0);
                final elTop = (el.boundingBox.top / imgH).clamp(0.0, 1.0);
                final elBottom = (el.boundingBox.bottom / imgH).clamp(0.0, 1.0);
                if (elLeft - segRight >= splitGap && segText.isNotEmpty) {
                  lineBoxes.add(
                    OcrPositionedElement(
                      text: segText,
                      left: segLeft,
                      top: segTop,
                      right: segRight,
                      bottom: segBottom,
                      confidence: c,
                    ),
                  );
                  segText = el.text.trim();
                  segLeft = elLeft;
                  segTop = elTop;
                  segRight = elRight;
                  segBottom = elBottom;
                } else {
                  if (el.text.trim().isNotEmpty) {
                    segText = segText.isEmpty
                        ? el.text.trim()
                        : '$segText ${el.text.trim()}';
                  }
                  segRight = math.max(segRight, elRight);
                  segTop = math.min(segTop, elTop);
                  segBottom = math.max(segBottom, elBottom);
                }
              }
              if (segText.isNotEmpty) {
                lineBoxes.add(
                  OcrPositionedElement(
                    text: segText,
                    left: segLeft,
                    top: segTop,
                    right: segRight,
                    bottom: segBottom,
                    confidence: c,
                  ),
                );
              }
              continue;
            }

            final box = line.boundingBox;
            lineBoxes.add(
              OcrPositionedElement(
                text: txt,
                left: (box.left / imgW).clamp(0.0, 1.0),
                top: (box.top / imgH).clamp(0.0, 1.0),
                right: (box.right / imgW).clamp(0.0, 1.0),
                bottom: (box.bottom / imgH).clamp(0.0, 1.0),
                confidence: c,
              ),
            );
          }
        }
      }

      final spatialText = reconstructSpatialText(lineBoxes);
      final rawText = spatialText.isNotEmpty
          ? spatialText
          : recognized.text.trim();
      final avgMlConf = confCount > 0 ? (confSum / confCount) : null;

      return interpretRecognizedText(
        rawText: rawText,
        barcodeValue: barcodeVal,
        valueType: valueType,
        ocrCorrections: ocrCorrections,
        knownKeys: knownKeys,
        mlConfidence: avgMlConf,
        positionedElements: positionedElements,
      );
  }

  /// Extracts word/token elements with normalized 0..1 bounding boxes for Table Mode OCR.
  Future<List<OcrPositionedElement>> recognizeTableElementsFromBytes(
    Uint8List imageBytes, {
    bool isPreProcessed = false,
    String? sourceFilePath,
  }) async {
    final prep = await _prepareUprightOcrImageAsync(
      imageBytes,
      isPreProcessed: isPreProcessed,
    );
    if (prep.width <= 0 || prep.height <= 0) {
      return const [];
    }
    final imgW = prep.width.toDouble();
    final imgH = prep.height.toDouble();

    final canUseDirectFile = sourceFilePath != null &&
        sourceFilePath.trim().isNotEmpty &&
        identical(prep.bytes, imageBytes) &&
        await File(sourceFilePath).exists();
    File? tempFile;
    final String inputPath;
    if (canUseDirectFile) {
      inputPath = sourceFilePath;
    } else {
      final tempDir = await getTemporaryDirectory();
      tempFile = File(
        p.join(
          tempDir.path,
          'tbl_ocr_${DateTime.now().microsecondsSinceEpoch}_${_tempSeq++}.jpg',
        ),
      );
      await tempFile.writeAsBytes(prep.bytes);
      inputPath = tempFile.path;
    }

    final inputImage = InputImage.fromFilePath(inputPath);

    try {
      final recognized = await _textRecognizer.processImage(inputImage);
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
      tempFile?.delete().then<void>((_) {}, onError: (_) {});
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
    double? mlConfidence,
    List<OcrPositionedElement> positionedElements = const [],
  }) {
    var effectiveText = rawText.trim();
    final compactKey = effectiveText.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (ocrCorrections.containsKey(effectiveText)) {
      effectiveText = ocrCorrections[effectiveText]!;
    } else if (ocrCorrections.containsKey(compactKey)) {
      effectiveText = ocrCorrections[compactKey]!;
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
      mlConfidence: mlConfidence,
    );
    final avgConf = digitConfs.isEmpty
        ? (effectiveText.isNotEmpty ? (mlConfidence ?? 0.85) : 0.0)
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
      positionedElements: positionedElements,
    );
  }

  /// Flags visually ambiguous characters (`7` vs `1`, `5` vs `S`, `8` vs `B`, `0` vs `O`, `2` vs `Z`).
  List<DigitConfidence> scoreCharacterConfidences(
    String value, {
    required String rawSource,
    double? mlConfidence,
  }) {
    final ambiguousChars = {'7', '1', '5', '8', '0', '2'};
    final isNumericTarget =
        RegExp(r'^[\d.\-+]+$').hasMatch(value.trim());
    final appearedVerbatim = value.trim().isNotEmpty && rawSource.contains(value.trim());
    final hadSubstitution = isNumericTarget &&
        !appearedVerbatim &&
        rawSource != value &&
        RegExp(r'[OlISBZ]').hasMatch(rawSource);
    final highMlConfidence =
        mlConfidence != null && mlConfidence >= 0.85 && !hadSubstitution;

    return value.split('').map((ch) {
      double conf = highMlConfidence ? mlConfidence.clamp(0.88, 0.98) : 0.94;
      if (hadSubstitution && ambiguousChars.contains(ch)) {
        conf = 0.62;
      } else if (!highMlConfidence && (ch == '7' || ch == '1')) {
        conf = 0.74;
      } else if (!highMlConfidence && (ch == '8' || ch == '5')) {
        conf = 0.82;
      }
      return DigitConfidence(character: ch, confidence: conf);
    }).toList();
  }

  Map<String, String> _extractKeyValuePairs(List<String> lines) {
    final map = <String, String>{};
    final kvRegex = RegExp(
      r'^([A-Za-z][A-Za-z0-9\s./#\-]{1,28}?)(?:\s*[:=]\s*|\s+-\s+|\t+)(.+)$',
    );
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

    // Check labeled numeric fields first (Total, Amount, Qty, Price, Value, Mark, etc.)
    for (final entry in keyValues.entries) {
      final k = entry.key.toLowerCase();
      if (k.contains('total') ||
          k.contains('amount') ||
          k.contains('price') ||
          k.contains('qty') ||
          k.contains('count') ||
          k.contains('val') ||
          k.contains('mark') ||
          k.contains('score') ||
          k.contains('rate') ||
          k.contains('balance')) {
        final fractionMatch = RegExp(
          r'^\s*(\d+(?:\.\d+)?)\s*/\s*\d+(?:\.\d+)?\b',
        ).firstMatch(entry.value);
        if (fractionMatch != null) {
          return fractionMatch.group(1)!;
        }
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

    // Process line-by-line so space-broken numbers like `gs244056 54` rejoin
    // before token splitting instead of returning trailing `54`.
    final validTokens = <String>[];
    for (final line in working.split(RegExp(r'\r?\n'))) {
      final cleanedLine = cleanDigitLookalikes(line);
      final rawTokens = cleanedLine
          .split(RegExp(r'\s+'))
          .map(
            (t) => t.replaceAll(
              RegExp(r'^[^A-Za-z0-9.\-]+|[^A-Za-z0-9.]+$'),
              '',
            ),
          )
          .where((t) => t.isNotEmpty)
          .toList();

      for (final token in rawTokens) {
        if (!_isValidNumberToken(
          token,
          allowPureLetters: rawTokens.length == 1,
        )) {
          continue;
        }
        final cleanedToken = cleanDigitLookalikes(token);
        final numStr = _validationEngine.extractNumbersOnly(cleanedToken);
        if (numStr.isNotEmpty && double.tryParse(numStr) != null) {
          validTokens.add(numStr);
        }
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
  /// `9784!]y21` -> `978411921`, `gs244056 54` -> `9524405654`) ONLY when the
  /// token is predominantly numeric and not a structured alphanumeric ID.
  static String cleanDigitLookalikes(String raw) =>
      ValidationEngine.cleanDigitLookalikes(raw);

  /// Extracts every clean numeric / phone value line-by-line from [rawText],
  /// dropping extra spaces, stray punctuation, and garbled non-numeric text.
  static List<String> extractCleanNumbers(String rawText) {
    final engine = ValidationEngine();
    final results = <String>[];
    for (final rawLine in rawText.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final lineCleaned = cleanDigitLookalikes(line);
      final tokens = lineCleaned.split(RegExp(r'\s+'));
      for (final token in tokens) {
        final stripped = token.replaceAll(RegExp(r'^[=:,;•]+|[.,;:!?]+$'), '');
        if (stripped.isEmpty) continue;
        // Skip structured alphanumeric IDs like INV-101 or 21CS101 in numbers-only extraction
        if (RegExp(r'^[A-Z]{2,5}(?:[-_/]\d{2,10}|\d{2,5})$').hasMatch(stripped) ||
            RegExp(r'^\d{2,4}[A-Z]{2,5}\d{2,6}$').hasMatch(stripped)) {
          continue;
        }
        final repaired = cleanDigitLookalikes(stripped);
        final numOnly = engine.extractNumbersOnly(repaired);
        if (numOnly.isEmpty) continue;
        final hasDigits = RegExp(r'\d').allMatches(numOnly).length;
        // Reject tiny 1-2 digit artifacts ONLY if they came from noisy alpha strings
        if (RegExp(r'[A-Za-z]').hasMatch(stripped) &&
            !RegExp(r'\d{2,}').hasMatch(stripped) &&
            hasDigits < 3) {
          continue;
        }
        results.add(numOnly);
      }
    }
    return results;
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
