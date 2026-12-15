import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:smart_mark_scan/data/services/auth_security_service.dart';
import 'package:smart_mark_scan/data/services/image_processing_service.dart';
import 'package:smart_mark_scan/data/services/ocr_service.dart';
import 'package:smart_mark_scan/data/services/table_detector_service.dart';
import 'package:smart_mark_scan/domain/entities/scanning.dart';

void main() {
  test('ImageProcessingService enhances low-light, tilted, and blurry samples in isolate', () async {
    final service = ImageProcessingService(AuthSecurityService());

    final sample = ImageProcessingService.generateSampleDocumentImage(
      recordKey: 'INV-105',
      title: 'Stationery',
      valueText: '850',
    );
    final decoded = img.decodeImage(sample)!;
    final darkTilted = img.adjustColor(
      img.copyRotate(decoded, angle: 3.5),
      brightness: 0.45,
    );
    final darkBytes = Uint8List.fromList(img.encodeJpg(darkTilted));

    final processed = await service.processForOcr(
      sourceBytes: darkBytes,
      selectedArea: NormalizedRect.defaultDocumentBox,
      autoFixLowLight: true,
      autoSharpen: true,
      autoDeskew: true,
    );

    expect(processed.enhancedBytes, isNotEmpty);
    expect(processed.croppedRegionBytes, isNotEmpty);
    expect(processed.bestOcrBytes, isNotEmpty);
    expect(processed.quality.wasAutoEnhanced, isTrue);
    expect(processed.quality.brightnessScore, lessThan(0.55));
  });

  test('TableDetectorService detects grid lines and appends multi-page rows', () async {
    final detector = TableDetectorService();

    final canvas = img.Image(width: 400, height: 300);
    img.fill(canvas, color: img.ColorRgb8(255, 255, 255));
    for (final y in [20, 100, 180, 260]) {
      img.drawLine(canvas, x1: 20, y1: y, x2: 380, y2: y, color: img.ColorRgb8(0, 0, 0), thickness: 3);
    }
    for (final x in [20, 200, 380]) {
      img.drawLine(canvas, x1: x, y1: 20, x2: x, y2: 260, color: img.ColorRgb8(0, 0, 0), thickness: 3);
    }
    final bytes = Uint8List.fromList(img.encodePng(canvas));

    final grid = await detector.detectTableGrid(bytes);
    expect(grid.rowCount, greaterThanOrEqualTo(2));
    expect(grid.colCount, greaterThanOrEqualTo(2));

    final sample = TableDetectorService.defaultSampleGrid();
    final merged = detector.appendMultiPageRows(existing: sample, nextPage: sample);
    expect(merged.cells.length, sample.cells.length * 2);
  });

  test('TableDetectorService.buildGridFromOcrElements populates cells, keeps headers, and infers types', () {
    const elements = [
      // Header row
      OcrPositionedElement(text: 'ID', left: 0.05, top: 0.10, right: 0.15, bottom: 0.15),
      OcrPositionedElement(text: 'Item', left: 0.35, top: 0.10, right: 0.50, bottom: 0.15),
      OcrPositionedElement(text: 'Amount', left: 0.78, top: 0.10, right: 0.90, bottom: 0.15),
      // Row 1
      OcrPositionedElement(text: 'INV-101', left: 0.05, top: 0.25, right: 0.25, bottom: 0.30, confidence: 0.96),
      OcrPositionedElement(text: 'Paper', left: 0.35, top: 0.25, right: 0.48, bottom: 0.30, confidence: 0.94),
      OcrPositionedElement(text: 'Ream', left: 0.49, top: 0.25, right: 0.56, bottom: 0.30, confidence: 0.94),
      OcrPositionedElement(text: '450', left: 0.79, top: 0.25, right: 0.88, bottom: 0.30, confidence: 0.95),
      // Row 2
      OcrPositionedElement(text: 'INV-102', left: 0.05, top: 0.40, right: 0.25, bottom: 0.45, confidence: 0.95),
      OcrPositionedElement(text: 'Ink', left: 0.35, top: 0.40, right: 0.48, bottom: 0.45, confidence: 0.93),
      OcrPositionedElement(text: '840', left: 0.79, top: 0.40, right: 0.88, bottom: 0.45, confidence: 0.92),
    ];

    final grid = TableDetectorService.buildGridFromOcrElements(
      rowDividers: const [],
      colDividers: const [],
      hasDetectedRowLines: false,
      hasDetectedColLines: false,
      ocrElements: elements,
    );

    expect(grid.detectedHeaders, ['ID', 'Item', 'Amount']);
    expect(grid.cells.length, 2);
    expect(grid.colCount, 3);
    expect(grid.cells[0], ['INV-101', 'Paper Ream', '450']);
    expect(grid.cells[1], ['INV-102', 'Ink', '840']);

    final types = TableDetectorService.inferColumnTypes(grid);
    expect(types, [ColumnValueType.idCode, ColumnValueType.text, ColumnValueType.number]);
  });

  test('TableDetectorService detects arbitrary non-keyword image headers and receipt grids', () {
    const customHeaderElements = [
      // Header row without hardcoded keywords
      OcrPositionedElement(text: 'Branch', left: 0.05, top: 0.10, right: 0.20, bottom: 0.15),
      OcrPositionedElement(text: 'Manager', left: 0.35, top: 0.10, right: 0.52, bottom: 0.15),
      OcrPositionedElement(text: 'Target', left: 0.72, top: 0.10, right: 0.90, bottom: 0.15),
      // Data rows
      OcrPositionedElement(text: 'Chennai', left: 0.05, top: 0.25, right: 0.22, bottom: 0.30),
      OcrPositionedElement(text: 'Arun', left: 0.35, top: 0.25, right: 0.48, bottom: 0.30),
      OcrPositionedElement(text: '25000', left: 0.72, top: 0.25, right: 0.88, bottom: 0.30),
    ];

    final grid = TableDetectorService.buildGridFromOcrElements(
      rowDividers: const [],
      colDividers: const [],
      hasDetectedRowLines: false,
      hasDetectedColLines: false,
      ocrElements: customHeaderElements,
    );

    expect(grid.detectedHeaders, ['Branch', 'Manager', 'Target']);
    expect(grid.cells, [
      ['Chennai', 'Arun', '25000'],
    ]);
    expect(TableDetectorService.isCoherentTableGrid(grid), isTrue);

    const receipt = ReceiptParseResult(
      vendorName: 'Fresh Mart',
      invoiceNumber: 'BILL-88',
      date: '14-12-2026',
      items: [
        ReceiptLineItem(itemName: 'Rice 5kg', qty: '2', rate: '320', amount: '640'),
        ReceiptLineItem(itemName: 'Oil 1L', qty: '1', rate: '180', amount: '180'),
      ],
    );
    final receiptGrid = TableDetectorService.buildGridFromReceipt(receipt);
    expect(receiptGrid.detectedHeaders, ['Bill / ID', 'Item', 'Qty', 'Rate', 'Amount', 'Date']);
    expect(receiptGrid.cells.length, 2);
    expect(receiptGrid.cells.first[1], 'Rice 5kg');
  });

  test('Fast scan header reader & zero-decode fastMode bypass avoid redundant image re-encodes', () async {
    // JPEG header inspection
    final jpgCanvas = img.Image(width: 1280, height: 720);
    final jpgBytes = Uint8List.fromList(img.encodeJpg(jpgCanvas, quality: 75));
    final jpgHdr = OcrService.readImageHeaderFast(jpgBytes);
    expect(jpgHdr, isNotNull);
    expect(jpgHdr!.isJpeg, isTrue);
    expect(jpgHdr.width, 1280);
    expect(jpgHdr.height, 720);
    expect(jpgHdr.orientation, 1);

    // PNG header inspection
    final pngCanvas = img.Image(width: 800, height: 1000);
    final pngBytes = Uint8List.fromList(img.encodePng(pngCanvas));
    final pngHdr = OcrService.readImageHeaderFast(pngBytes);
    expect(pngHdr, isNotNull);
    expect(pngHdr!.isJpeg, isFalse);
    expect(pngHdr.width, 800);
    expect(pngHdr.height, 1000);

    // Zero-decode fastMode returns exact source bytes when full-frame upright
    final service = ImageProcessingService(AuthSecurityService());
    final fast = await service.processForOcr(
      sourceBytes: jpgBytes,
      selectedArea: const NormalizedRect(left: 0.0, top: 0.0, width: 1.0, height: 1.0),
      fastMode: true,
    );
    expect(identical(fast.croppedRegionBytes, jpgBytes), isTrue);
    expect(fast.ocrPaperBytes, isNull);
    expect(fast.quality.wasAutoEnhanced, isFalse);

    // Parallel divider detection helper detects drawn bordered grid
    final gridImg = img.Image(width: 320, height: 240);
    img.fill(gridImg, color: img.ColorRgb8(255, 255, 255));
    for (final y in [20, 80, 140, 200]) {
      img.drawLine(gridImg, x1: 20, y1: y, x2: 300, y2: y, color: img.ColorRgb8(0, 0, 0), thickness: 3);
    }
    for (final x in [20, 120, 220, 300]) {
      img.drawLine(gridImg, x1: x, y1: 20, x2: x, y2: 200, color: img.ColorRgb8(0, 0, 0), thickness: 3);
    }
    final divs = await TableDetectorService().detectRawDividers(
      Uint8List.fromList(img.encodePng(gridImg)),
    );
    expect(divs.$3, isTrue);
    expect(divs.$4, isTrue);
    expect(divs.$1.length, greaterThanOrEqualTo(3));
    expect(divs.$2.length, greaterThanOrEqualTo(3));
  });
}
