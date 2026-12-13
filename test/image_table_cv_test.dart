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

    // Create a dark, tilted synthetic booklet sample
    final sample = ImageProcessingService.generateSampleBookletImage(
      registerNumber: '24CS005',
      markText: '81',
    );
    final decoded = img.decodeImage(sample)!;
    final darkTilted = img.adjustColor(
      img.copyRotate(decoded, angle: 3.5),
      brightness: 0.45,
    );
    final darkBytes = Uint8List.fromList(img.encodeJpg(darkTilted));

    final processed = await service.processForOcr(
      sourceBytes: darkBytes,
      selectedArea: NormalizedRect.defaultBookletBox,
      autoFixLowLight: true,
      autoSharpen: true,
      autoDeskew: true,
    );

    expect(processed.enhancedBytes, isNotEmpty);
    expect(processed.croppedRegionBytes, isNotEmpty);
    expect(processed.quality.wasAutoEnhanced, isTrue);
    expect(processed.quality.brightnessScore, lessThan(0.55));
  });

  test('TableDetectorService detects grid lines and appends multi-page rows', () async {
    final detector = TableDetectorService();

    // Draw a synthetic 3x2 bordered table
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

  test('TableDetectorService.buildGridFromOcrElements populates real cells and strips header row', () {
    const elements = [
      // Header row
      OcrPositionedElement(text: 'Reg', left: 0.05, top: 0.10, right: 0.15, bottom: 0.15),
      OcrPositionedElement(text: 'No', left: 0.16, top: 0.10, right: 0.24, bottom: 0.15),
      OcrPositionedElement(text: 'Student', left: 0.35, top: 0.10, right: 0.50, bottom: 0.15),
      OcrPositionedElement(text: 'Mark', left: 0.78, top: 0.10, right: 0.90, bottom: 0.15),
      // Row 1
      OcrPositionedElement(text: '24IT010', left: 0.05, top: 0.25, right: 0.25, bottom: 0.30, confidence: 0.96),
      OcrPositionedElement(text: 'Priya', left: 0.35, top: 0.25, right: 0.48, bottom: 0.30, confidence: 0.94),
      OcrPositionedElement(text: 'S', left: 0.49, top: 0.25, right: 0.53, bottom: 0.30, confidence: 0.94),
      OcrPositionedElement(text: '91', left: 0.79, top: 0.25, right: 0.88, bottom: 0.30, confidence: 0.95),
      // Row 2
      OcrPositionedElement(text: '24IT011', left: 0.05, top: 0.40, right: 0.25, bottom: 0.45, confidence: 0.95),
      OcrPositionedElement(text: 'Arjun', left: 0.35, top: 0.40, right: 0.48, bottom: 0.45, confidence: 0.93),
      OcrPositionedElement(text: '78', left: 0.79, top: 0.40, right: 0.88, bottom: 0.45, confidence: 0.92),
    ];

    final grid = TableDetectorService.buildGridFromOcrElements(
      rowDividers: const [],
      colDividers: const [],
      hasDetectedRowLines: false,
      hasDetectedColLines: false,
      ocrElements: elements,
    );

    expect(grid.cells.length, 2);
    expect(grid.colCount, 3);
    expect(grid.cells[0], ['24IT010', 'Priya S', '91']);
    expect(grid.cells[1], ['24IT011', 'Arjun', '78']);

    final roles = TableDetectorService.guessTableColumnRoles(grid);
    expect(roles.regCol, 0);
    expect(roles.nameCol, 1);
    expect(roles.markCol, 2);
  });
}
