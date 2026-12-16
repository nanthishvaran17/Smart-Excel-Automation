import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;

import '../../domain/entities/scanning.dart';
import 'ocr_service.dart';

class QuestionTotalCheckResult {
  final Map<String, double> questionMarks;
  final double computedSum;
  final double? statedTotal;
  final bool hasMismatch;

  const QuestionTotalCheckResult({
    required this.questionMarks,
    required this.computedSum,
    this.statedTotal,
    required this.hasMismatch,
  });

  String get formattedSum => computedSum == computedSum.roundToDouble()
      ? computedSum.toInt().toString()
      : computedSum.toStringAsFixed(1);

  String get formattedStated => statedTotal == null
      ? ''
      : (statedTotal! == statedTotal!.roundToDouble()
          ? statedTotal!.toInt().toString()
          : statedTotal!.toStringAsFixed(1));
}

class DetectedTableGrid {
  /// Normalized positions (0.0 .. 1.0) of horizontal row dividers (including top & bottom).
  final List<double> rowDividers;

  /// Normalized positions (0.0 .. 1.0) of vertical column dividers (including left & right).
  final List<double> colDividers;

  /// Extracted cell text matrix [row][col]
  final List<List<String>> cells;

  /// Confidence per cell [row][col]
  final List<List<double>> cellConfidences;

  /// Optional detected header row names when the first scanned row looks like headers.
  final List<String> detectedHeaders;

  const DetectedTableGrid({
    required this.rowDividers,
    required this.colDividers,
    required this.cells,
    required this.cellConfidences,
    this.detectedHeaders = const [],
  });

  int get rowCount => rowDividers.length <= 1 ? 0 : rowDividers.length - 1;
  int get colCount => colDividers.length <= 1 ? 0 : colDividers.length - 1;

  DetectedTableGrid copyWith({
    List<double>? rowDividers,
    List<double>? colDividers,
    List<List<String>>? cells,
    List<List<double>>? cellConfidences,
    List<String>? detectedHeaders,
  }) {
    return DetectedTableGrid(
      rowDividers: rowDividers ?? this.rowDividers,
      colDividers: colDividers ?? this.colDividers,
      cells: cells ?? this.cells,
      cellConfidences: cellConfidences ?? this.cellConfidences,
      detectedHeaders: detectedHeaders ?? this.detectedHeaders,
    );
  }
}

/// Isolate-backed table grid line detector plus universal OCR cell mapping and
/// multi-page table merging for any tabular sheet, bill, list, or register.
class TableDetectorService {
  /// Detects row & column divider lines in a table image inside a background isolate.
  Future<DetectedTableGrid> detectTableGrid(Uint8List imageBytes) async {
    final (rowDivs, colDivs, _, _) =
        await Isolate.run(() => _detectDividersInIsolate(imageBytes));
    final rCount = rowDivs.length <= 1 ? 0 : rowDivs.length - 1;
    final cCount = colDivs.length <= 1 ? 0 : colDivs.length - 1;
    return DetectedTableGrid(
      rowDividers: rowDivs,
      colDividers: colDivs,
      cells: List.generate(rCount, (_) => List.filled(cCount, '')),
      cellConfidences: List.generate(rCount, (_) => List.filled(cCount, 0.92)),
    );
  }

  /// Runs line divider detection using Android/Skia C++ native downscale
  /// (`~480px` in 10-25ms) when running in Flutter UI runtime, falling back to
  /// isolate pure-Dart decoding in headless test environments.
  Future<(List<double>, List<double>, bool, bool)> detectRawDividers(
    Uint8List imageBytes,
  ) async {
    if (Platform.environment['FLUTTER_TEST'] != 'true') {
      try {
        final hdr = OcrService.readImageHeaderFast(imageBytes);
        final rotated90 = hdr != null && hdr.orientation >= 5 && hdr.orientation <= 8;
        final w = hdr == null ? 0 : (rotated90 ? hdr.height : hdr.width);
        final h = hdr == null ? 0 : (rotated90 ? hdr.width : hdr.height);
        final codec = await ui.instantiateImageCodec(
          imageBytes,
          targetWidth: (w > 0 && h > 0 && w >= h) || hdr == null ? 480 : null,
          targetHeight: (w > 0 && h > 0 && h > w) ? 480 : null,
        );
        final frame = await codec.getNextFrame();
        final uiImg = frame.image;
        try {
          final byteData =
              await uiImg.toByteData(format: ui.ImageByteFormat.rawRgba);
          if (byteData != null) {
            final rgba = byteData.buffer.asUint8List();
            final iw = uiImg.width;
            final ih = uiImg.height;
            return _projectDividersFromLuma(iw, ih, (x, y) {
              final off = (y * iw + x) * 4;
              return (rgba[off] * 3 + rgba[off + 1] * 6 + rgba[off + 2]) ~/ 10;
            });
          }
        } finally {
          uiImg.dispose();
          codec.dispose();
        }
      } catch (_) {}
    }
    return Isolate.run(() => _detectDividersInIsolate(imageBytes));
  }

  /// Detects table lines AND maps recognized OCR elements into rows & columns.
  /// Works for both bordered tables and borderless printed/handwritten lists.
  Future<DetectedTableGrid> detectTableGridWithOcr(
    Uint8List imageBytes, {
    required List<OcrPositionedElement> ocrElements,
  }) async {
    final (rowDivs, colDivs, hasRowLines, hasColLines) =
        await detectRawDividers(imageBytes);

    return buildGridFromOcrElements(
      rowDividers: rowDivs,
      colDividers: colDivs,
      hasDetectedRowLines: hasRowLines,
      hasDetectedColLines: hasColLines,
      ocrElements: ocrElements,
    );
  }

  /// Purely builds and populates a [DetectedTableGrid] from OCR elements + optional grid lines.
  static DetectedTableGrid buildGridFromOcrElements({
    required List<double> rowDividers,
    required List<double> colDividers,
    required bool hasDetectedRowLines,
    required bool hasDetectedColLines,
    required List<OcrPositionedElement> ocrElements,
  }) {
    if (ocrElements.isEmpty) {
      final rCount = rowDividers.length <= 1 ? 0 : rowDividers.length - 1;
      final cCount = colDividers.length <= 1 ? 0 : colDividers.length - 1;
      return DetectedTableGrid(
        rowDividers: rowDividers,
        colDividers: colDividers,
        cells: List.generate(rCount, (_) => List.filled(cCount, '')),
        cellConfidences: List.generate(rCount, (_) => List.filled(cCount, 0.0)),
      );
    }

    final tiltSlope = OcrService.estimateTiltSlope(ocrElements);
    final adjustedElements = tiltSlope.abs() < 0.002
        ? ocrElements
        : [
            for (final el in ocrElements)
              OcrPositionedElement(
                text: el.text,
                left: el.left,
                top: el.top - tiltSlope * (el.centerX - 0.5),
                right: el.right,
                bottom: el.bottom - tiltSlope * (el.centerX - 0.5),
                confidence: el.confidence,
              ),
          ];

    final inferredRows = _inferRowDividersFromOcr(adjustedElements);
    final inferredCols = _inferColDividersFromOcr(adjustedElements);
    final pixelRowCount = rowDividers.length - 1;
    final inferredRowCount = inferredRows.length - 1;
    final pixelColCount = colDividers.length - 1;
    final inferredColCount = inferredCols.length - 1;

    // Trust pixel-detected grid lines only when they never squash OCR rows/cols
    // and less than 18% of words straddle a drawn divider line.
    final usePixelRows = hasDetectedRowLines &&
        rowDividers.length >= 3 &&
        pixelRowCount >= inferredRowCount &&
        pixelRowCount <= (inferredRowCount * 1.6).ceil() &&
        _pixelDividersFitElements(rowDividers, ocrElements, isRow: true);
    final usePixelCols = hasDetectedColLines &&
        colDividers.length >= 3 &&
        pixelColCount >= inferredColCount &&
        pixelColCount <= (inferredColCount * 1.5).ceil() &&
        _pixelDividersFitElements(colDividers, ocrElements, isRow: false);

    final resolvedRows = usePixelRows ? rowDividers : inferredRows;
    final resolvedCols = usePixelCols ? colDividers : inferredCols;
    final bucketElements = usePixelRows ? ocrElements : adjustedElements;

    final rCount = math.max(1, resolvedRows.length - 1);
    final cCount = math.max(1, resolvedCols.length - 1);

    final buckets = List.generate(
      rCount,
      (_) => List.generate(cCount, (_) => <OcrPositionedElement>[]),
    );

    for (final el in bucketElements) {
      final rIdx = _findIntervalIndex(el.centerY, resolvedRows, rCount);
      final cIdx = _findIntervalIndex(el.centerX, resolvedCols, cCount);
      buckets[rIdx][cIdx].add(el);
    }

    final cells = <List<String>>[];
    final confidences = <List<double>>[];

    for (var r = 0; r < rCount; r++) {
      final rowText = <String>[];
      final rowConf = <double>[];
      var hasNonEmpty = false;
      for (var c = 0; c < cCount; c++) {
        final items = buckets[r][c]
          ..sort((a, b) {
            final dy = (a.centerY - b.centerY).abs();
            if (dy > 0.012) return a.centerY.compareTo(b.centerY);
            return a.left.compareTo(b.left);
          });
        if (filteredItems(items).isEmpty) {
          rowText.add('');
          rowConf.add(0.90);
        } else {
          hasNonEmpty = true;
          final cleanItems = filteredItems(items);
          final rawCell = cleanItems.map((e) => e.text).join(' ').trim();
          rowText.add(
            RegExp(r'\d').hasMatch(rawCell)
                ? OcrService.cleanDigitLookalikes(rawCell)
                : rawCell,
          );
          final avg =
              cleanItems.map((e) => e.confidence).reduce((a, b) => a + b) /
                  cleanItems.length;
          rowConf.add(double.parse(avg.toStringAsFixed(2)));
        }
      }
      if (hasNonEmpty) {
        cells.add(rowText);
        confidences.add(rowConf);
      }
    }

    List<String> headers = const [];
    if (cells.length > 1 &&
        _looksLikeTableHeaderRow(cells.first, dataRows: cells.sublist(1))) {
      headers = cells.removeAt(0);
      confidences.removeAt(0);
    } else if (cells.length >= 3 &&
        cCount >= 3 &&
        cells.first.where((c) => c.trim().isNotEmpty).length == 1 &&
        _looksLikeTableHeaderRow(cells[1], dataRows: cells.sublist(2))) {
      // Skip decorative report title banner row (row 0) and promote actual table headers (row 1).
      cells.removeAt(0);
      confidences.removeAt(0);
      headers = cells.removeAt(0);
      confidences.removeAt(0);
    }

    final baseGrid = DetectedTableGrid(
      rowDividers: resolvedRows,
      colDividers: resolvedCols,
      cells: cells.isEmpty ? [List.filled(cCount, '')] : cells,
      cellConfidences:
          confidences.isEmpty ? [List.filled(cCount, 0.0)] : confidences,
      detectedHeaders: headers,
    );
    return headers.isEmpty && cells.isNotEmpty
        ? predictSemanticHeadersAndRelations(baseGrid)
        : baseGrid;
  }

  /// Infers general column value types (`idCode`, `number`, `date`, `text`)
  /// for any scanned table without college-only assumptions.
  static List<ColumnValueType> inferColumnTypes(DetectedTableGrid grid) {
    final cCount = grid.colCount;
    if (cCount <= 0) return const [];
    final types = <ColumnValueType>[];

    for (var c = 0; c < cCount; c++) {
      var idHits = 0;
      var numHits = 0;
      var dateHits = 0;
      var nonEmpty = 0;

      for (final row in grid.cells) {
        if (c >= row.length) continue;
        final val = row[c].trim();
        if (val.isEmpty) continue;
        nonEmpty++;
        final upper = val.toUpperCase();
        if (RegExp(r'^\d{1,4}[/\-.]\d{1,2}[/\-.]\d{2,4}$').hasMatch(val)) {
          dateHits++;
        } else if (RegExp(r'^\+?\d{8,15}$').hasMatch(val.replaceAll(RegExp(r'[\s\-]'), ''))) {
          // Keep 8-15 digit phone/account numbers as exact text IDs so Excel
          // never turns them into scientific notation (`9.78E+09`).
          idHits++;
        } else if (double.tryParse(val.replaceAll(',', '')) != null) {
          numHits++;
        } else if (RegExp(r'^[A-Z]{1,6}[-_]?\d{2,10}$').hasMatch(upper) ||
            RegExp(r'^\d{2,4}[A-Z]{1,5}\d{2,6}$').hasMatch(upper)) {
          idHits++;
        }
      }

      if (nonEmpty == 0) {
        types.add(ColumnValueType.text);
      } else if (dateHits >= (nonEmpty / 2).ceil()) {
        types.add(ColumnValueType.date);
      } else if (numHits >= (nonEmpty / 2).ceil()) {
        types.add(ColumnValueType.number);
      } else if (idHits >= (nonEmpty / 2).ceil()) {
        types.add(ColumnValueType.idCode);
      } else {
        types.add(ColumnValueType.text);
      }
    }
    return types;
  }

  static (List<double>, List<double>, bool, bool) _detectDividersInIsolate(
    Uint8List imageBytes,
  ) {
    img.Image? decoded;
    try {
      decoded = img.decodeImage(imageBytes);
    } catch (_) {
      decoded = null;
    }
    if (decoded == null) {
      return (
        const [0.08, 0.50, 0.90],
        const [0.06, 0.34, 0.72, 0.94],
        false,
        false,
      );
    }

    // Sample on a compact 480px virtual grid directly from decoded pixels
    // without allocating extra resized or grayscale image buffers.
    final src = decoded;
    const gridMaxDim = 480;
    final srcW = src.width;
    final srcH = src.height;
    final w = srcW > gridMaxDim || srcH > gridMaxDim
        ? (srcW >= srcH ? gridMaxDim : math.max(1, (srcW * gridMaxDim) ~/ srcH))
        : srcW;
    final h = srcW > gridMaxDim || srcH > gridMaxDim
        ? (srcH >= srcW ? gridMaxDim : math.max(1, (srcH * gridMaxDim) ~/ srcW))
        : srcH;

    int lumaAt(int vx, int vy) {
      final sx = ((vx * srcW) ~/ w).clamp(0, srcW - 1);
      final sy = ((vy * srcH) ~/ h).clamp(0, srcH - 1);
      final px = src.getPixel(sx, sy);
      return (px.r.toInt() * 3 + px.g.toInt() * 6 + px.b.toInt()) ~/ 10;
    }

    return _projectDividersFromLuma(w, h, lumaAt);
  }

  static (List<double>, List<double>, bool, bool) _projectDividersFromLuma(
    int w,
    int h,
    int Function(int x, int y) lumaAt,
  ) {
    if (w < 4 || h < 4) {
      return (
        const [0.08, 0.24, 0.40, 0.56, 0.72, 0.88],
        const [0.06, 0.34, 0.72, 0.94],
        false,
        false,
      );
    }

    var lumaSum = 0;
    var sampleCount = 0;
    final stepX = math.max(1, w ~/ 36);
    final stepY = math.max(1, h ~/ 36);
    for (var y = 0; y < h; y += stepY) {
      for (var x = 0; x < w; x += stepX) {
        lumaSum += lumaAt(x, y);
        sampleCount++;
      }
    }
    final meanLuma = sampleCount == 0 ? 180.0 : lumaSum / sampleCount;
    final isDarkCanvas = meanLuma < 125.0;
    final darkCutoff = math.min(115, (meanLuma * 0.62).round());
    final lightCutoff =
        math.max(165, (meanLuma + 75.0).round().clamp(165, 225));

    final rowLineRatio = List<double>.filled(h, 0.0);
    final colLineRatio = List<double>.filled(w, 0.0);

    final colStep = w >= 200 ? 2 : 1;
    final colSamples = ((w + colStep - 1) ~/ colStep).clamp(1, w);
    for (var y = 0; y < h; y++) {
      var hits = 0;
      for (var x = 0; x < w; x += colStep) {
        final v = lumaAt(x, y);
        if (isDarkCanvas ? v > lightCutoff : v < darkCutoff) hits++;
      }
      rowLineRatio[y] = hits / colSamples;
    }

    final rowStep = h >= 200 ? 2 : 1;
    final rowSamples = ((h + rowStep - 1) ~/ rowStep).clamp(1, h);
    for (var x = 0; x < w; x++) {
      var hits = 0;
      for (var y = 0; y < h; y += rowStep) {
        final v = lumaAt(x, y);
        if (isDarkCanvas ? v > lightCutoff : v < darkCutoff) hits++;
      }
      colLineRatio[x] = hits / rowSamples;
    }

    final rows = _extractLinePeaks(
      rowLineRatio,
      threshold: 0.50,
      minGap: math.max(6, h ~/ 42),
      maxThickness: math.max(12, h ~/ 40),
    ).where((pos) => pos >= 0.03 && pos <= 0.97).toList();
    final cols = _extractLinePeaks(
      colLineRatio,
      threshold: 0.36,
      minGap: math.max(10, w ~/ 18),
      maxThickness: math.max(12, w ~/ 40),
    ).where((pos) => pos >= 0.03 && pos <= 0.97).toList();

    final hasRows = rows.length >= 3;
    final hasCols = cols.length >= 3;

    final finalRows = hasRows ? rows : [0.08, 0.24, 0.40, 0.56, 0.72, 0.88];
    final finalCols = hasCols ? cols : [0.06, 0.34, 0.72, 0.94];

    return (finalRows, finalCols, hasRows, hasCols);
  }

  static List<OcrPositionedElement> filteredItems(
    List<OcrPositionedElement> items,
  ) {
    final cleaned = items
        .where(
          (e) =>
              e.text.trim().isNotEmpty &&
              !RegExp(r'^[=:,;•\-|_~]+$').hasMatch(e.text.trim()),
        )
        .toList();
    return cleaned.isEmpty ? items : cleaned;
  }

  static int _findIntervalIndex(double pos, List<double> dividers, int count) {
    for (var i = 0; i < count; i++) {
      final start = dividers[i];
      final end = dividers[i + 1];
      if (pos >= start && pos <= end) return i;
    }
    if (pos < dividers.first) return 0;
    return count - 1;
  }

  static double _medianLineHeight(List<OcrPositionedElement> items) {
    final heights = items
        .map((e) => (e.bottom - e.top).abs())
        .where((h) => h > 0)
        .toList()
      ..sort();
    return heights.isEmpty ? 0.025 : heights[heights.length ~/ 2];
  }

  static bool _pixelDividersFitElements(
    List<double> dividers,
    List<OcrPositionedElement> elements, {
    required bool isRow,
  }) {
    if (dividers.length < 3 || elements.isEmpty) return false;
    var crossings = 0;
    const tol = 0.008;
    for (final el in elements) {
      final start = isRow ? el.top : el.left;
      final end = isRow ? el.bottom : el.right;
      for (var i = 1; i < dividers.length - 1; i++) {
        final d = dividers[i];
        if (start < d - tol && end > d + tol) {
          crossings++;
          break;
        }
      }
    }
    return crossings <= (elements.length * 0.18).ceil();
  }

  static List<double> _inferRowDividersFromOcr(List<OcrPositionedElement> items) {
    if (items.isEmpty) return const [0.05, 0.95];
    final sorted = [...items]..sort((a, b) => a.centerY.compareTo(b.centerY));
    final medianHeight = _medianLineHeight(sorted);
    final rowGapThreshold = math.max(0.014, medianHeight * 0.60);

    final rowCenters = <double>[sorted.first.centerY];
    final rowCounts = <int>[1];
    for (var i = 1; i < sorted.length; i++) {
      final y = sorted[i].centerY;
      if ((y - rowCenters.last).abs() <= rowGapThreshold) {
        final c = rowCounts.last;
        rowCenters[rowCenters.length - 1] =
            (rowCenters.last * c + y) / (c + 1);
        rowCounts[rowCounts.length - 1] = c + 1;
      } else {
        rowCenters.add(y);
        rowCounts.add(1);
      }
    }

    final divs = <double>[
      (sorted.first.top - 0.015).clamp(0.0, 0.98),
    ];
    for (var i = 0; i < rowCenters.length - 1; i++) {
      divs.add(((rowCenters[i] + rowCenters[i + 1]) / 2.0).clamp(0.01, 0.99));
    }
    divs.add((sorted.last.bottom + 0.015).clamp(0.02, 1.0));
    return divs;
  }

  static List<double> _inferColDividersFromOcr(List<OcrPositionedElement> items) {
    if (items.isEmpty) return const [0.02, 0.98];

    // Step 1: Group elements into row bands and merge normal word spaces inside
    // each row into cell phrases so multi-word cells don't fracture into extra columns.
    final medianH = _medianLineHeight(items);
    final rowTol = math.max(0.012, medianH * 0.55);
    final wordSpaceTol = math.max(0.008, medianH * 0.55);

    final byY = [...items]..sort((a, b) => a.centerY.compareTo(b.centerY));
    final rowBands = <List<OcrPositionedElement>>[];
    final bandCenters = <double>[];
    for (final el in byY) {
      if (rowBands.isEmpty || (el.centerY - bandCenters.last).abs() > rowTol) {
        rowBands.add([el]);
        bandCenters.add(el.centerY);
      } else {
        rowBands.last.add(el);
        final n = rowBands.last.length;
        bandCenters[bandCenters.length - 1] =
            (bandCenters.last * (n - 1) + el.centerY) / n;
      }
    }

    final phrases = <({double left, double right})>[];
    for (final band in rowBands) {
      band.sort((a, b) => a.left.compareTo(b.left));
      var curLeft = band.first.left;
      var curRight = band.first.right;
      for (var i = 1; i < band.length; i++) {
        final next = band[i];
        if (next.left - curRight <= wordSpaceTol) {
          curRight = math.max(curRight, next.right);
        } else {
          phrases.add((left: curLeft, right: curRight));
          curLeft = next.left;
          curRight = next.right;
        }
      }
      phrases.add((left: curLeft, right: curRight));
    }

    const wideThreshold = 0.55;
    final narrowPhrases = phrases
        .where((e) => (e.right - e.left).abs() <= wideThreshold)
        .toList();
    final clusterSource = narrowPhrases.length >= 2 ? narrowPhrases : phrases;

    final sorted = [...clusterSource]..sort((a, b) => a.left.compareTo(b.left));
    final colClusters = <({double minX, double maxX})>[];

    for (final el in sorted) {
      var placed = false;
      for (var i = 0; i < colClusters.length; i++) {
        final cl = colClusters[i];
        final overlaps = el.left <= cl.maxX + 0.012 && el.right >= cl.minX - 0.012;
        final mergedSpan = math.max(cl.maxX, el.right) - math.min(cl.minX, el.left);
        if (overlaps && (mergedSpan <= 0.48 || el.left <= cl.maxX)) {
          colClusters[i] = (
            minX: math.min(cl.minX, el.left),
            maxX: math.max(cl.maxX, el.right),
          );
          placed = true;
          break;
        }
      }
      if (!placed) {
        colClusters.add((minX: el.left, maxX: el.right));
      }
    }

    colClusters.sort((a, b) => a.minX.compareTo(b.minX));
    if (colClusters.isEmpty) {
      return const [0.02, 0.98];
    }
    if (colClusters.length == 1) {
      return [
        (colClusters.first.minX - 0.02).clamp(0.0, 0.95),
        (colClusters.first.maxX + 0.02).clamp(0.05, 1.0),
      ];
    }

    final divs = <double>[
      (colClusters.first.minX - 0.02).clamp(0.0, 0.95),
    ];
    for (var i = 0; i < colClusters.length - 1; i++) {
      final mid = (colClusters[i].maxX + colClusters[i + 1].minX) / 2.0;
      divs.add(mid.clamp(0.02, 0.98));
    }
    divs.add((colClusters.last.maxX + 0.02).clamp(0.05, 1.0));
    return divs;
  }

  static bool _looksLikeTableHeaderRow(
    List<String> row, {
    List<List<String>> dataRows = const [],
  }) {
    final nonEmpty = row.map((c) => c.trim()).where((c) => c.isNotEmpty).toList();
    if (nonEmpty.isEmpty) return false;

    final joined = nonEmpty.join(' ').toLowerCase();
    final hasHeaderKeyword = joined.contains('id') ||
        joined.contains('no') ||
        joined.contains('name') ||
        joined.contains('item') ||
        joined.contains('desc') ||
        joined.contains('amount') ||
        joined.contains('price') ||
        joined.contains('qty') ||
        joined.contains('total') ||
        joined.contains('date') ||
        joined.contains('reg') ||
        joined.contains('section') ||
        joined.contains('year') ||
        joined.contains('college') ||
        joined.contains('mark') ||
        joined.contains('score') ||
        joined.contains('dept') ||
        joined.contains('roll') ||
        joined.contains('grade') ||
        joined.contains('student') ||
        joined.contains('class') ||
        joined.contains('s.no') ||
        joined.contains('sl.no') ||
        joined.contains('product') ||
        joined.contains('brand') ||
        joined.contains('stock') ||
        joined.contains('category') ||
        joined.contains('customer') ||
        joined.contains('phone') ||
        joined.contains('mobile') ||
        joined.contains('contact') ||
        joined.contains('number') ||
        joined.contains('place') ||
        joined.contains('relation') ||
        joined.contains('address') ||
        joined.contains('email') ||
        joined.contains('city') ||
        joined.contains('status') ||
        joined.contains('unit') ||
        joined.contains('rate') ||
        joined.contains('tax') ||
        joined.contains('gst') ||
        joined.contains('subject') ||
        joined.contains('month') ||
        joined.contains('salary') ||
        joined.contains('balance') ||
        joined.contains('particular') ||
        joined.contains('title');
    final hasCodeValue = nonEmpty.any(
      (c) =>
          RegExp(r'\d{2,4}[A-Z]{1,5}\d{2,5}', caseSensitive: false)
              .hasMatch(c) ||
          RegExp(r'^[A-Z]{2,5}[-_/]\d{2,}', caseSensitive: false).hasMatch(c),
    );
    final hasDateValue = nonEmpty.any(
      (c) => RegExp(r'^\d{1,4}[/\-.]\d{1,2}[/\-.]\d{2,4}$').hasMatch(c),
    );
    final numCount = nonEmpty
        .where(
          (c) =>
              double.tryParse(c.replaceAll(RegExp(r'[,₹$%]'), '').trim()) !=
              null,
        )
        .length;
    final hasMostlyNumbers = numCount >= math.max(1, nonEmpty.length ~/ 2);
    if (hasHeaderKeyword && !hasCodeValue && !hasDateValue && !hasMostlyNumbers) {
      return true;
    }

    final hasMostlyGarbled = nonEmpty.every(_looksLikeGarbledToken);
    if (hasMostlyGarbled) return false;

    // Structural fallback: if row 0 is short label-like words (zero numbers/codes/dates)
    // while rows below contain numeric, date, or ID-code data, treat row 0 as headers.
    if (dataRows.isNotEmpty &&
        nonEmpty.length >= math.max(2, (row.length * 0.6).ceil()) &&
        numCount == 0 &&
        !hasCodeValue &&
        !hasDateValue &&
        nonEmpty.every((c) => c.length <= 28 && !_looksLikeGarbledToken(c))) {
      final dataHasStructuredValues = dataRows.any(
        (r) => r.any((cell) {
          final t = cell.trim();
          if (t.isEmpty) return false;
          final cleaned = t.replaceAll(RegExp(r'[,₹$%]'), '').trim();
          return double.tryParse(cleaned) != null ||
              RegExp(r'^\d{1,4}[/\-.]\d{1,2}[/\-.]\d{2,4}$').hasMatch(t) ||
              RegExp(r'^[A-Z]{1,5}[-_/]?\d{2,}', caseSensitive: false)
                  .hasMatch(t);
        }),
      );
      if (dataHasStructuredValues) return true;
    }
    return false;
  }

  static List<double> _extractLinePeaks(
    List<double> ratios, {
    required double threshold,
    required int minGap,
    int maxThickness = 9999,
  }) {
    final peaks = <double>[];
    var i = 0;
    var lastIdx = -minGap;
    while (i < ratios.length) {
      if (ratios[i] >= threshold) {
        final start = i;
        var maxIdx = i;
        while (i < ratios.length && ratios[i] >= threshold) {
          if (ratios[i] > ratios[maxIdx]) maxIdx = i;
          i++;
        }
        final runLength = i - start;
        // Solid UI buttons/banners span too many rows/cols to be grid borders.
        if (runLength <= maxThickness && (maxIdx - lastIdx) >= minGap) {
          peaks.add(double.parse((maxIdx / ratios.length).toStringAsFixed(3)));
          lastIdx = maxIdx;
        }
      } else {
        i++;
      }
    }
    return peaks;
  }

  /// Builds a structured 2-column (Section/Item -> Value/Details) or multi-column
  /// [DetectedTableGrid] from general OCR output when an uploaded screenshot,
  /// card UI, or document does not form a strict bordered table grid.
  static DetectedTableGrid buildStructuredGridFromOcrResult(
    OcrRecognitionResult ocr,
  ) {
    final rawLines = ocr.extractedLines
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty && !RegExp(r'^[\W_]{1,2}$').hasMatch(l))
        .toList();

    final rows = <List<String>>[];
    final keyValues = ocr.extractedKeyValues;

    // 1) Try splitting delimited lines (`\t`, `|`, `:`) first if predominant.
    final delimitedRows = <List<String>>[];
    var maxDelimitedCols = 0;
    for (final line in rawLines) {
      if (line.contains('\t')) {
        final parts = line
            .split('\t')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
        if (parts.length >= 2) {
          delimitedRows.add(parts);
          if (parts.length > maxDelimitedCols) maxDelimitedCols = parts.length;
          continue;
        }
      }
      if (line.contains('|')) {
        final parts = line
            .split('|')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
        if (parts.length >= 2) {
          delimitedRows.add(parts);
          if (parts.length > maxDelimitedCols) maxDelimitedCols = parts.length;
          continue;
        }
      }
      final colonIdx = line.indexOf(':');
      if (colonIdx > 0 && colonIdx < line.length - 1 && !line.contains('http')) {
        final left = line.substring(0, colonIdx).trim();
        final right = line.substring(colonIdx + 1).trim();
        if (left.isNotEmpty && right.isNotEmpty) {
          delimitedRows.add([left, right]);
          if (2 > maxDelimitedCols) maxDelimitedCols = 2;
        }
      }
    }

    if (delimitedRows.length >= 2 && delimitedRows.length >= rawLines.length ~/ 2) {
      if (maxDelimitedCols >= 3) {
        final padded = delimitedRows
            .map((r) => List<String>.generate(maxDelimitedCols, (i) => i < r.length ? r[i] : ''))
            .toList();
        List<String> headers = const [];
        if (padded.length > 1 &&
            _looksLikeTableHeaderRow(padded.first, dataRows: padded.sublist(1))) {
          headers = padded.removeAt(0);
        }
        final rDivs = List<double>.generate(
          padded.length + 1,
          (idx) => double.parse((0.05 + (0.90 * idx / padded.length)).toStringAsFixed(3)),
        );
        final cDivs = List<double>.generate(
          maxDelimitedCols + 1,
          (idx) => double.parse((0.04 + (0.92 * idx / maxDelimitedCols)).toStringAsFixed(3)),
        );
        final base = DetectedTableGrid(
          rowDividers: rDivs,
          colDividers: cDivs,
          detectedHeaders: headers,
          cells: padded,
          cellConfidences: List<List<double>>.generate(
            padded.length,
            (_) => List<double>.filled(maxDelimitedCols, 0.90),
          ),
        );
        return headers.isEmpty
            ? predictSemanticHeadersAndRelations(base)
            : base;
      }
      rows.addAll(
        delimitedRows.map(
          (r) => r.length >= 2 ? [r[0], r[1]] : [r.first, ''],
        ),
      );
    } else if (rawLines.isNotEmpty) {
      // 2) Smart pairing for mobile UI cards & dashboards:
      //    e.g., "Attended" followed by "1" -> ["Attended", "1"]
      //    e.g., "4/4" followed by "0" and "0%" -> ["4/4", "0 (0%)"]
      final valuePattern = RegExp(
        r'^([0-9]+([.,][0-9]+)?(%|\s*of\s*[0-9]+.*)?|0\s*%|[0-9]+/[0-9]+)$',
        caseSensitive: false,
      );
      var i = 0;
      while (i < rawLines.length) {
        final cur = rawLines[i];
        final next = (i + 1 < rawLines.length) ? rawLines[i + 1] : null;
        final next2 = (i + 2 < rawLines.length) ? rawLines[i + 2] : null;

        final colonIdx = cur.indexOf(':');
        if (colonIdx > 0 && colonIdx < cur.length - 1 && !cur.contains('http')) {
          rows.add([
            cur.substring(0, colonIdx).trim(),
            cur.substring(colonIdx + 1).trim(),
          ]);
          i++;
          continue;
        }

        if (next != null && !valuePattern.hasMatch(cur) && valuePattern.hasMatch(next)) {
          if (next2 != null && next2.endsWith('%')) {
            rows.add([cur, '$next ($next2)']);
            i += 3;
          } else {
            rows.add([cur, next]);
            i += 2;
          }
          continue;
        }

        // Fraction card labels like "4/4" followed by count "0" and percent "0%".
        if (RegExp(r'^\d+/\d+$').hasMatch(cur) && next != null && RegExp(r'^\d+([.,]\d+)?$').hasMatch(next)) {
          if (next2 != null && next2.endsWith('%')) {
            rows.add([cur, '$next ($next2)']);
            i += 3;
          } else {
            rows.add([cur, next]);
            i += 2;
          }
          continue;
        }

        // Fallback to any matched key-value for the line if available.
        final kvVal = keyValues[cur];
        if (kvVal != null && kvVal.trim().isNotEmpty && kvVal != cur) {
          rows.add([cur, kvVal.trim()]);
        } else {
          rows.add([cur, '']);
        }
        i++;
      }
    } else if (keyValues.isNotEmpty) {
      for (final entry in keyValues.entries) {
        rows.add([entry.key, entry.value]);
      }
    }

    if (rows.isEmpty && ocr.filteredValue.trim().isNotEmpty) {
      rows.add(['Extracted Value', ocr.filteredValue.trim()]);
    }

    if (rows.isEmpty) {
      return const DetectedTableGrid(
        rowDividers: [0.05, 0.95],
        colDividers: [0.05, 0.50, 0.95],
        detectedHeaders: ['Item / Metric', 'Value / Details'],
        cells: [],
        cellConfidences: [],
      );
    }

    final rDivs = List<double>.generate(
      rows.length + 1,
      (idx) => double.parse((0.05 + (0.90 * idx / rows.length)).toStringAsFixed(3)),
    );
    final confs = List<List<double>>.generate(
      rows.length,
      (_) => [0.90, 0.90],
    );

    return DetectedTableGrid(
      rowDividers: rDivs,
      colDividers: const [0.04, 0.54, 0.96],
      detectedHeaders: const ['Item / Metric', 'Value / Details'],
      cells: rows,
      cellConfidences: confs,
    );
  }

  /// Returns true when [grid] represents a multi-column table rather than
  /// empty cells or fragmented single-column/card UI text.
  static bool isCoherentTableGrid(DetectedTableGrid grid) {
    final nonEmptyRows = grid.cells
        .where((r) => r.any((c) => c.trim().isNotEmpty))
        .toList();
    if (nonEmptyRows.isEmpty) return false;
    if (grid.colCount <= 1) return false;

    final multiCellRows = nonEmptyRows
        .where((r) => r.where((c) => c.trim().isNotEmpty).length >= 2)
        .length;
    if (grid.detectedHeaders.isEmpty && multiCellRows < 2) return false;
    if (grid.colCount >= 4 &&
        multiCellRows * 3 < nonEmptyRows.length &&
        !(grid.detectedHeaders.length >= 3 && multiCellRows >= 2)) {
      return false;
    }
    return true;
  }

  /// Appends newly scanned table rows continuously for multi-page documents.
  DetectedTableGrid appendMultiPageRows({
    required DetectedTableGrid existing,
    required DetectedTableGrid nextPage,
  }) {
    return existing.copyWith(
      cells: [...existing.cells, ...nextPage.cells],
      cellConfidences: [
        ...existing.cellConfidences,
        ...nextPage.cellConfidences,
      ],
    );
  }

  /// Converts parsed receipt/invoice line items into a structured [DetectedTableGrid]
  /// with real receipt headers (`Bill / ID`, `Item`, `Qty`, `Rate`, `Amount`, `Date`).
  static DetectedTableGrid buildGridFromReceipt(ReceiptParseResult receipt) {
    final rows = receipt.toLineItemRows();
    const headers = ['Bill / ID', 'Item', 'Qty', 'Rate', 'Amount', 'Date'];
    final colCount = headers.length;
    final rDivs = List<double>.generate(
      rows.length + 1,
      (idx) => double.parse((0.05 + (0.90 * idx / rows.length)).toStringAsFixed(3)),
    );
    final cDivs = List<double>.generate(
      colCount + 1,
      (idx) => double.parse((0.03 + (0.94 * idx / colCount)).toStringAsFixed(3)),
    );
    return DetectedTableGrid(
      rowDividers: rDivs,
      colDividers: cDivs,
      detectedHeaders: headers,
      cells: rows,
      cellConfidences: List<List<double>>.generate(
        rows.length,
        (_) => List<double>.filled(colCount, 0.90),
      ),
    );
  }

  /// Analyzes cell patterns per column to automatically predict semantic headers
  /// & relationships (e.g., `Name`, `Phone Number`, `Place / Relation`, `Amount / Mark`,
  /// `Date`, `ID / Reg No`) and clean OCR digit lookalikes across cells.
  static DetectedTableGrid predictSemanticHeadersAndRelations(
    DetectedTableGrid grid,
  ) {
    if (grid.cells.isEmpty) return grid;

    final cleanedCells = grid.cells
        .map(
          (row) => row.map((c) => OcrService.cleanDigitLookalikes(c)).toList(),
        )
        .toList();

    final colCount = cleanedCells.fold<int>(
      grid.colCount,
      (prev, r) => r.length > prev ? r.length : prev,
    );
    if (colCount <= 0) return grid.copyWith(cells: cleanedCells);

    final hasExistingMeaningfulHeaders = grid.detectedHeaders.isNotEmpty &&
        grid.detectedHeaders.any((h) {
          final t = h.trim();
          if (t.isEmpty) return false;
          if (RegExp(r'^(?:scan\s*)?col(?:umn)?\s*[A-Z0-9]+$', caseSensitive: false)
              .hasMatch(t)) {
            return false;
          }
          return !_looksLikeGarbledToken(t);
        });

    if (hasExistingMeaningfulHeaders) {
      return grid.copyWith(cells: cleanedCells);
    }

    final roles = <String>[];
    var seenPhoneCol = false;
    var textColRank = 0;

    // First pass: detect concrete pattern columns (Phone, Serial, Date, ID, Number).
    final colKinds = <String>[];
    for (var c = 0; c < colCount; c++) {
      final values = <String>[
        for (final r in cleanedCells)
          if (c < r.length && r[c].trim().isNotEmpty) r[c].trim(),
      ];
      if (values.isEmpty) {
        colKinds.add('empty');
        continue;
      }
      var phoneHits = 0;
      var dateHits = 0;
      var idHits = 0;
      var numHits = 0;
      var serialHits = 0;

      for (final v in values) {
        final compactPhone = v.replaceAll(RegExp(r'[\s\-()/]'), '');
        if (RegExp(r'^\+?\d{8,14}$').hasMatch(compactPhone)) {
          phoneHits++;
        } else if (RegExp(r'^\d{1,4}[/\-.]\d{1,2}[/\-.]\d{2,4}$').hasMatch(v)) {
          dateHits++;
        } else if (RegExp(r'^\d{1,3}$').hasMatch(v)) {
          serialHits++;
          numHits++;
        } else if (double.tryParse(v.replaceAll(RegExp(r'[,₹$%]'), '')) != null) {
          numHits++;
        } else if (RegExp(r'^[A-Z]{1,6}[-_/]?\d{2,10}$', caseSensitive: false)
                .hasMatch(v) ||
            RegExp(r'^\d{2,4}[A-Z]{1,5}\d{2,6}$', caseSensitive: false)
                .hasMatch(v)) {
          idHits++;
        }
      }

      final threshold = (values.length / 2).ceil();
      if (phoneHits >= threshold) {
        colKinds.add('phone');
        seenPhoneCol = true;
      } else if (dateHits >= threshold) {
        colKinds.add('date');
      } else if (idHits >= threshold) {
        colKinds.add('id');
      } else if (c == 0 && serialHits >= threshold && colCount >= 3) {
        colKinds.add('serial');
      } else if (numHits >= threshold) {
        colKinds.add('number');
      } else {
        colKinds.add('text');
      }
    }

    var textSeenAfterPhone = false;
    for (var c = 0; c < colCount; c++) {
      final kind = colKinds[c];
      switch (kind) {
        case 'phone':
          roles.add('Phone Number');
          textSeenAfterPhone = true;
          break;
        case 'serial':
          roles.add('S.No');
          break;
        case 'date':
          roles.add('Date');
          break;
        case 'id':
          roles.add('ID / Reg No');
          break;
        case 'number':
          roles.add('Amount / Mark');
          break;
        case 'empty':
          roles.add('Notes');
          break;
        default:
          if (seenPhoneCol) {
            if (textSeenAfterPhone) {
              roles.add('Place / Relation');
            } else {
              roles.add(textColRank == 0 ? 'Name' : 'Details');
            }
          } else {
            roles.add(textColRank == 0 ? 'Name / Item' : 'Relation / Notes');
          }
          textColRank++;
          break;
      }
    }

    return grid.copyWith(
      cells: cleanedCells,
      detectedHeaders: roles,
    );
  }

  /// Heuristic detector for offline Latin OCR noise on non-Latin/handwritten pages
  /// (e.g. `ifloosl`, single garbled fragment with very few extracted rows).
  static bool isLikelyGarbledOrSparseOcr(DetectedTableGrid grid) {
    final nonEmptyCells = [
      for (final row in grid.cells)
        for (final cell in row)
          if (cell.trim().isNotEmpty) cell.trim(),
    ];
    if (nonEmptyCells.isEmpty) return true;
    if (nonEmptyCells.length <= 2) return true;
    final garbledCount = nonEmptyCells.where(_looksLikeGarbledToken).length;
    if (garbledCount * 2 >= nonEmptyCells.length) return true;

    // Detect multi-row phone/number sheets where offline Latin OCR dropped the
    // handwritten Tamil name column (e.g., 7 phone numbers, only `si`/`loma`/blanks).
    if (grid.cells.length >= 3 && grid.colCount >= 2) {
      var phoneColCount = 0;
      var nonEmptyNonPhoneColCount = 0;
      var wellFilledTextColCount = 0;
      for (var c = 0; c < grid.colCount; c++) {
        final colVals = [
          for (final r in grid.cells)
            if (c < r.length && r[c].trim().isNotEmpty) r[c].trim(),
        ];
        if (colVals.isEmpty) continue;
        final phoneLike = colVals
            .where(
              (v) => RegExp(r'^\+?\d{7,14}$')
                  .hasMatch(v.replaceAll(RegExp(r'[\s\-()/]'), '')),
            )
            .length;
        if (phoneLike >= 3) {
          phoneColCount++;
        } else {
          nonEmptyNonPhoneColCount++;
          final readableWordCells = colVals
              .where(
                (v) =>
                    !_looksLikeGarbledToken(v) &&
                    RegExp(r'[\u0B80-\u0BFFA-Za-z]{3,}').hasMatch(v),
              )
              .length;
          if (readableWordCells * 2 >= grid.cells.length) {
            wellFilledTextColCount++;
          }
        }
      }
      if (phoneColCount >= 1 &&
          nonEmptyNonPhoneColCount >= 1 &&
          wellFilledTextColCount == 0) {
        return true;
      }
    }

    return false;
  }

  /// Checks raw multiline OCR output for Latin gibberish produced when reading
  /// handwritten Tamil or non-Latin scripts offline.
  static bool isLikelyGarbledRawText(String rawText) {
    final tokens = rawText
        .split(RegExp(r'\s+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (tokens.length <= 1) return true;
    final garbled = tokens.where(_looksLikeGarbledToken).length;
    return garbled >= 2 || garbled * 3 >= tokens.length;
  }

  static bool _looksLikeGarbledToken(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return false;
    if (RegExp(r'^[\d\s.,+\-/()]+$').hasMatch(t)) return false;
    // Mixed digits inside random lowercase Latin letters or brackets/bangs.
    if (RegExp(r'^(?=.*\d)(?=.*[a-z])[a-z0-9.)(!\[\]|]{5,}$')
        .hasMatch(t)) {
      return true;
    }
    // Unusual consonant/vowel clusters or gibberish like `ifloosl`, `hiesro`, `qsqnl`
    if (t.length >= 5 &&
        RegExp(r'^[a-zA-Z=.)(]+$').hasMatch(t) &&
        RegExp(r'(oo[a-z]+l|floo|^[bcdfghjklmnpqrstvwxyz]{3,}|[bcdfghjklmnpqrstvwxyz]{4,}|[=)])')
            .hasMatch(t.toLowerCase())) {
      return true;
    }
    return false;
  }

  /// Scores OCR grid extraction quality so multi-pass OCR (original vs
  /// paper-normalized image) automatically keeps the cleaner, higher-accuracy pass.
  static double scoreTableGridQuality(DetectedTableGrid grid) {
    var score = 0.0;
    var confSum = 0.0;
    var confCount = 0;

    for (var r = 0; r < grid.cells.length; r++) {
      final row = grid.cells[r];
      for (var c = 0; c < row.length; c++) {
        final t = row[c].trim();
        if (t.isEmpty) continue;
        if (_looksLikeGarbledToken(t) || RegExp(r'[!\]\[]').hasMatch(t)) {
          score -= 5.0;
          continue;
        }
        final digitsOnly = t.replaceAll(RegExp(r'[\s\-+.]'), '');
        if (RegExp(r'^\d{8,12}$').hasMatch(digitsOnly)) {
          score += 5.0;
        } else if (RegExp(r'^\d+(\.\d+)?$').hasMatch(digitsOnly)) {
          score += 3.0;
        } else if (RegExp(r'[\u0B80-\u0BFFA-Za-z]{2,}').hasMatch(t)) {
          score += 1.5;
        }
        if (r < grid.cellConfidences.length && c < grid.cellConfidences[r].length) {
          confSum += grid.cellConfidences[r][c];
          confCount++;
        }
      }
    }
    if (confCount > 0) {
      score += (confSum / confCount) * 2.0;
    }
    return score;
  }

  /// Strips all extra spaces, stray punctuation, and non-numeric string columns/rows,
  /// leaving strictly clean numeric/phone values ready for Excel.
  static DetectedTableGrid toNumbersOnlyGrid(DetectedTableGrid grid) {
    final cCount = grid.cells.fold<int>(
      grid.colCount,
      (prev, r) => r.length > prev ? r.length : prev,
    );
    if (cCount <= 0 || grid.cells.isEmpty) return grid;

    final cleanedMatrix = <List<String>>[];
    final confMatrix = <List<double>>[];

    for (var r = 0; r < grid.cells.length; r++) {
      final srcRow = grid.cells[r];
      final outRow = <String>[];
      final outConf = <double>[];
      for (var c = 0; c < cCount; c++) {
        final raw = c < srcRow.length ? srcRow[c].trim() : '';
        final conf = (r < grid.cellConfidences.length &&
                c < grid.cellConfidences[r].length)
            ? grid.cellConfidences[r][c]
            : 0.90;
        if (raw.isEmpty) {
          outRow.add('');
          outConf.add(conf);
          continue;
        }
        final nums = OcrService.extractCleanNumbers(raw);
        if (nums.isEmpty) {
          outRow.add('');
          outConf.add(conf);
        } else if (nums.length == 1) {
          outRow.add(nums.first);
          outConf.add(conf);
        } else {
          final preferred = nums.firstWhere(
            (n) => n.replaceAll('.', '').length >= 6,
            orElse: () => nums.last,
          );
          outRow.add(preferred);
          outConf.add(conf);
        }
      }
      cleanedMatrix.add(outRow);
      confMatrix.add(outConf);
    }

    final keepCols = <int>[];
    for (var c = 0; c < cCount; c++) {
      var origNonEmpty = 0;
      var numCount = 0;
      for (var r = 0; r < grid.cells.length; r++) {
        if (c < grid.cells[r].length && grid.cells[r][c].trim().isNotEmpty) {
          origNonEmpty++;
        }
        if (cleanedMatrix[r][c].isNotEmpty) numCount++;
      }
      if (numCount > 0 && (numCount * 2 >= origNonEmpty || numCount >= 2)) {
        keepCols.add(c);
      }
    }

    if (keepCols.isEmpty) {
      for (var c = 0; c < cCount; c++) {
        if (cleanedMatrix.any((r) => r[c].isNotEmpty)) {
          keepCols.add(c);
        }
      }
    }
    if (keepCols.isEmpty) {
      return const DetectedTableGrid(
        rowDividers: [0.1, 0.9],
        colDividers: [0.1, 0.9],
        detectedHeaders: ['Number'],
        cells: [],
        cellConfidences: [],
      );
    }

    final finalCells = <List<String>>[];
    final finalConfs = <List<double>>[];
    for (var r = 0; r < cleanedMatrix.length; r++) {
      final rowVals = [for (final c in keepCols) cleanedMatrix[r][c]];
      if (rowVals.every((v) => v.isEmpty)) continue;
      finalCells.add(rowVals);
      finalConfs.add([for (final c in keepCols) confMatrix[r][c]]);
    }

    final headers = <String>[];
    for (var i = 0; i < keepCols.length; i++) {
      final srcIdx = keepCols[i];
      final h = srcIdx < grid.detectedHeaders.length
          ? grid.detectedHeaders[srcIdx].trim()
          : '';
      final lower = h.toLowerCase();
      final isTextLabel = lower.contains('name') ||
          lower.contains('place') ||
          lower.contains('detail') ||
          lower.contains('item') ||
          lower.contains('note');
      if (h.isNotEmpty && !_looksLikeGarbledToken(h) && !isTextLabel) {
        headers.add(h);
      } else {
        headers.add(keepCols.length == 1 ? 'Number' : 'Value ${i + 1}');
      }
    }

    final rDivs = List<double>.generate(
      math.max(2, finalCells.length + 1),
      (idx) => double.parse(
        (0.05 + 0.90 * idx / math.max(1, finalCells.length)).toStringAsFixed(3),
      ),
    );
    final cDivs = List<double>.generate(
      keepCols.length + 1,
      (idx) => double.parse(
        (0.04 + 0.92 * idx / keepCols.length).toStringAsFixed(3),
      ),
    );

    return DetectedTableGrid(
      rowDividers: rDivs,
      colDividers: cDivs,
      detectedHeaders: headers,
      cells: finalCells,
      cellConfidences: finalConfs,
    );
  }

  /// Builds a clean multi-row table grid directly from raw OCR text when the user
  /// scans a list of numbers in Form/Document mode.
  static DetectedTableGrid buildNumbersGridFromText(String rawText) {
    final nums = OcrService.extractCleanNumbers(rawText);
    if (nums.isEmpty) {
      return const DetectedTableGrid(
        rowDividers: [0.1, 0.9],
        colDividers: [0.1, 0.9],
        detectedHeaders: ['Number'],
        cells: [],
        cellConfidences: [],
      );
    }
    final isPhoneList =
        nums.where((n) => n.replaceAll('.', '').length >= 8).length * 2 >=
            nums.length;
    final rows = [
      for (final n in nums) [n],
    ];
    final rDivs = List<double>.generate(
      rows.length + 1,
      (idx) => double.parse(
        (0.05 + 0.90 * idx / rows.length).toStringAsFixed(3),
      ),
    );
    return DetectedTableGrid(
      rowDividers: rDivs,
      colDividers: const [0.05, 0.95],
      detectedHeaders: [isPhoneList ? 'Phone Number' : 'Number'],
      cells: rows,
      cellConfidences: [
        for (var i = 0; i < rows.length; i++) [0.92],
      ],
    );
  }

  /// Matches only the user-requested [targetHeaders] (e.g. `['Reg No', 'Mark']`)
  /// from an OCR result, returning `Excel Column Letter -> Extracted Value`.
  /// When [columnLettersByHeader] is supplied (for existing Excel sheets), each
  /// matched header is written into its actual Excel column letter instead of
  /// overwriting A, B, C sequentially.
  static Map<String, String> extractConfiguredColumnsFromOcr({
    required OcrRecognitionResult ocr,
    required List<String> targetHeaders,
    Map<String, String> columnLettersByHeader = const {},
  }) {
    final cleanedHeaders = [
      for (final h in targetHeaders)
        if (h.trim().isNotEmpty) h.trim(),
    ];
    if (cleanedHeaders.isEmpty) return const {};

    bool isKeyHeader(String h) {
      final l = h.toLowerCase().trim();
      return l == 'id' ||
          l.contains('reg') ||
          l.contains('roll') ||
          l.contains('usn') ||
          l.contains('htno') ||
          l.contains('hall') ||
          l.contains('seat') ||
          l.contains('code') ||
          l.contains('key') ||
          l.contains('inv') ||
          l.contains('bill') ||
          l.contains('ref');
    }

    bool isNameHeader(String h) {
      final l = h.toLowerCase().trim();
      return l.contains('name') ||
          l.contains('student') ||
          l.contains('candidate') ||
          l.contains('person') ||
          l.contains('item') ||
          l.contains('title');
    }

    bool isNumericHeader(String h) {
      final l = h.toLowerCase().trim();
      return l.contains('mark') ||
          l.contains('score') ||
          l.contains('total') ||
          l.contains('amount') ||
          l.contains('value') ||
          l.contains('qty') ||
          l.contains('price') ||
          l.contains('rate') ||
          l.contains('internal') ||
          l.contains('external') ||
          l.contains('cgpa') ||
          l.contains('gpa') ||
          l.contains('part') ||
          RegExp(r'^q\.?\s*\d+$').hasMatch(l);
    }

    bool isPhoneHeader(String h) {
      final l = h.toLowerCase().trim();
      return l.contains('phone') ||
          l.contains('mobile') ||
          l.contains('contact') ||
          l.contains('tel');
    }

    bool matchesField(String target, String candidate) {
      final t = target.toLowerCase().replaceAll(RegExp(r'[.:]+$'), '').trim();
      final c =
          candidate.toLowerCase().replaceAll(RegExp(r'[.:]+$'), '').trim();
      if (t.isEmpty || c.isEmpty) return false;
      if (t == c || c.contains(t) || t.contains(c)) return true;
      const groups = [
        ['reg', 'reg no', 'register', 'roll', 'usn', 'htno', 'hall', 'id', 'key', 'code'],
        ['name', 'student', 'candidate', 'item', 'title', 'person'],
        ['mark', 'marks', 'score', 'total', 'obtained', 'amount', 'value', 'qty', 'price'],
        ['phone', 'mobile', 'contact', 'number', 'tel'],
        ['subject', 'course', 'paper', 'dept', 'department', 'section', 'class', 'place', 'city', 'address'],
      ];
      for (final g in groups) {
        final tHit = g.any((k) => t.contains(k));
        final cHit = g.any((k) => c.contains(k));
        if (tHit && cHit) return true;
      }
      return false;
    }

    String cleanExtractedFieldValue(String target, String raw) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) return '';
      if (isNumericHeader(target)) {
        final frac = RegExp(
          r'^\s*(\d+(?:\.\d+)?)\s*/\s*\d+(?:\.\d+)?\b',
        ).firstMatch(trimmed);
        if (frac != null) return frac.group(1)!;
        final cleaned = OcrService.cleanDigitLookalikes(trimmed);
        final numMatch = RegExp(r'(-?\d+(?:\.\d+)?)').firstMatch(cleaned);
        if (numMatch != null) return numMatch.group(1)!;
        return cleaned;
      }
      if (isKeyHeader(target)) {
        final compact = trimmed.replaceAll(RegExp(r'\s+'), '');
        if (RegExp(r'^[A-Za-z0-9\-_/]{3,24}$').hasMatch(compact) &&
            RegExp(r'\d').hasMatch(compact)) {
          return compact.toUpperCase();
        }
        return trimmed;
      }
      return OcrService.cleanDigitLookalikes(trimmed);
    }

    // Merge formal KV pairs + space-separated booklet lines + adjacent label/value lines.
    final kv = <String, String>{...ocr.extractedKeyValues};
    final lines = ocr.extractedLines
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    for (final line in lines) {
      for (final target in cleanedHeaders) {
        final escaped = RegExp.escape(
          target.replaceAll(RegExp(r'[.:]+$'), '').trim(),
        );
        final directMatch = RegExp(
          '^$escaped(?:\\s*(?:no|number|#)?)?\\s*[:=\\-]?\\s+(.+)\$',
          caseSensitive: false,
        ).firstMatch(line);
        if (directMatch != null) {
          final val = directMatch.group(1)!.trim();
          if (val.isNotEmpty) {
            kv.putIfAbsent(target, () => val);
          }
        }
      }
      // Common booklet shorthand without colon: "Reg No 21CS101", "Marks 84", "Total 84/100"
      final shorthand = RegExp(
        r'^(reg(?:ister)?(?:\s*(?:no\.?|number|#))?|roll(?:\s*(?:no\.?|number|#))?|student\s*name|name|total\s*marks?|marks?\s*obtained|marks?|score|total|subject|course|paper|section|dept|q\.?\s*\d+)\s+(.+)$',
        caseSensitive: false,
      ).firstMatch(line);
      if (shorthand != null) {
        final k = shorthand.group(1)!.trim();
        final v = shorthand.group(2)!.trim();
        const labelOnlyWords = {
          'no',
          'no.',
          'number',
          'name',
          'mark',
          'marks',
          'score',
          'total',
          'obtained',
        };
        if (v.isNotEmpty &&
            !v.startsWith(':') &&
            !labelOnlyWords.contains(v.toLowerCase())) {
          kv.putIfAbsent(k, () => v);
        }
      }
    }

    // Adjacent lines: "Register Number" followed on next line by "21CS101"
    for (var i = 0; i + 1 < lines.length; i++) {
      final cur = lines[i].replaceAll(RegExp(r'[:=\-]+$'), '').trim();
      final next = lines[i + 1].trim();
      if (cur.isEmpty || next.isEmpty) continue;
      final curMatchesAnyTarget =
          cleanedHeaders.any((t) => matchesField(t, cur));
      final nextLooksLikeLabel =
          cleanedHeaders.any((t) => matchesField(t, next)) ||
              next.endsWith(':');
      if (curMatchesAnyTarget && !nextLooksLikeLabel && cur.length <= 28) {
        kv.putIfAbsent(cur, () => next);
      }
    }

    // Spatial neighbor lookup from positionedElements when label & value sit in separate boxes.
    if (ocr.positionedElements.isNotEmpty) {
      for (final target in cleanedHeaders) {
        if (kv.entries.any((e) => matchesField(target, e.key))) continue;
        final labelEl = ocr.positionedElements.cast<OcrPositionedElement?>().firstWhere(
              (el) => el != null && matchesField(target, el.text),
              orElse: () => null,
            );
        if (labelEl == null) continue;
        final labelCy = (labelEl.top + labelEl.bottom) / 2;
        final rightNeighbors = ocr.positionedElements
            .where((el) {
              if (identical(el, labelEl)) return false;
              final cy = (el.top + el.bottom) / 2;
              return (cy - labelCy).abs() <= 0.035 &&
                  el.left >= labelEl.right - 0.01;
            })
            .toList()
          ..sort((a, b) => a.left.compareTo(b.left));
        if (rightNeighbors.isNotEmpty) {
          final sameRowVal = rightNeighbors
              .where((el) => el.left - rightNeighbors.first.left <= 0.25)
              .map((el) => el.text.trim())
              .where((t) => t.isNotEmpty && t != ':' && t != '-')
              .join(' ');
          if (sameRowVal.isNotEmpty) {
            kv.putIfAbsent(target, () => sameRowVal);
          }
        }
      }
    }

    final out = <String, String>{};
    final usedKvKeys = <String>{};
    final usedValues = <String>{};

    for (var i = 0; i < cleanedHeaders.length; i++) {
      final target = cleanedHeaders[i];
      String? matchedVal;
      for (final entry in kv.entries) {
        if (usedKvKeys.contains(entry.key)) continue;
        if (matchesField(target, entry.key) && entry.value.trim().isNotEmpty) {
          final cleaned = cleanExtractedFieldValue(target, entry.value);
          if (cleaned.isNotEmpty) {
            matchedVal = cleaned;
            usedKvKeys.add(entry.key);
            break;
          }
        }
      }

      if (matchedVal == null || matchedVal.isEmpty) {
        if (isKeyHeader(target)) {
          final candidate = (ocr.detectedKey?.trim().isNotEmpty == true)
              ? ocr.detectedKey!.trim()
              : ((ocr.detectedBarcode?.trim().isNotEmpty == true)
                  ? ocr.detectedBarcode!.trim()
                  : null);
          if (candidate != null && !usedValues.contains(candidate.toUpperCase())) {
            matchedVal = cleanExtractedFieldValue(target, candidate);
          }
        } else if (isNameHeader(target)) {
          final candidate = (ocr.detectedLabel?.trim().isNotEmpty == true)
              ? ocr.detectedLabel!.trim()
              : null;
          if (candidate != null && !usedValues.contains(candidate.toUpperCase())) {
            matchedVal = cleanExtractedFieldValue(target, candidate);
          }
        } else if (isPhoneHeader(target)) {
          final phones = OcrService.extractCleanNumbers(ocr.rawText)
              .where((n) => n.replaceAll('.', '').length >= 8)
              .toList();
          if (phones.isNotEmpty) matchedVal = phones.first;
        } else if (isNumericHeader(target)) {
          final rawFiltered = cleanExtractedFieldValue(target, ocr.filteredValue);
          if (rawFiltered.isNotEmpty &&
              double.tryParse(rawFiltered) != null &&
              !usedValues.contains(rawFiltered.toUpperCase())) {
            matchedVal = rawFiltered;
          } else {
            final nums = OcrService.extractCleanNumbers(ocr.rawText)
                .where((n) => !usedValues.contains(n.toUpperCase()))
                .toList();
            if (nums.isNotEmpty) {
              matchedVal = nums.last;
            }
          }
        }
      }

      if (matchedVal != null && matchedVal.isNotEmpty) {
        usedValues.add(matchedVal.toUpperCase());
        final mappedLetter = columnLettersByHeader[target] ??
            columnLettersByHeader.entries
                .cast<MapEntry<String, String>?>()
                .firstWhere(
                  (e) =>
                      e != null &&
                      e.key.trim().toLowerCase() == target.toLowerCase(),
                  orElse: () => null,
                )
                ?.value;
        final colLetter =
            (mappedLetter != null && mappedLetter.trim().isNotEmpty)
                ? mappedLetter.trim().toUpperCase()
                : _colIndexToLetter(i);
        out[colLetter] = matchedVal;
      }
    }
    return out;
  }

  /// Filters a multi-column [grid] down to only the user's configured
  /// [targetHeaders] (preserving order) for fast Staff/Mark auto-storage.
  static DetectedTableGrid filterGridColumnsForHeaders({
    required DetectedTableGrid grid,
    required List<String> targetHeaders,
  }) {
    final cleanedTargets = [
      for (final h in targetHeaders)
        if (h.trim().isNotEmpty) h.trim(),
    ];
    if (cleanedTargets.isEmpty || grid.colCount == 0) return grid;

    final pickedIndices = <int>[];
    final usedSourceCols = <int>{};

    for (final target in cleanedTargets) {
      final tLow = target.toLowerCase();
      var foundIdx = -1;
      for (var c = 0; c < grid.colCount; c++) {
        if (usedSourceCols.contains(c)) continue;
        final srcH = c < grid.detectedHeaders.length
            ? grid.detectedHeaders[c].toLowerCase().trim()
            : '';
        if (srcH.isNotEmpty &&
            (srcH == tLow ||
                srcH.contains(tLow) ||
                tLow.contains(srcH) ||
                ((tLow.contains('mark') || tLow.contains('score')) &&
                    (srcH.contains('amount') || srcH.contains('mark'))) ||
                ((tLow.contains('reg') || tLow.contains('roll')) &&
                    (srcH.contains('id') || srcH.contains('reg'))))) {
          foundIdx = c;
          break;
        }
      }
      if (foundIdx >= 0) {
        pickedIndices.add(foundIdx);
        usedSourceCols.add(foundIdx);
      }
    }

    if (pickedIndices.isEmpty) return grid;

    final filteredCells = <List<String>>[];
    final filteredConfs = <List<double>>[];
    for (var r = 0; r < grid.cells.length; r++) {
      final row = grid.cells[r];
      final confRow =
          r < grid.cellConfidences.length ? grid.cellConfidences[r] : const <double>[];
      filteredCells.add([
        for (final c in pickedIndices) c < row.length ? row[c] : '',
      ]);
      filteredConfs.add([
        for (final c in pickedIndices) c < confRow.length ? confRow[c] : 0.9,
      ]);
    }

    final resolvedHeaders = [
      for (var i = 0; i < pickedIndices.length; i++)
        i < cleanedTargets.length
            ? cleanedTargets[i]
            : (pickedIndices[i] < grid.detectedHeaders.length
                ? grid.detectedHeaders[pickedIndices[i]]
                : 'Col ${i + 1}'),
    ];

    return grid.copyWith(
      cells: filteredCells,
      cellConfidences: filteredConfs,
      detectedHeaders: resolvedHeaders,
    );
  }

  /// Computes exact sums per column index for numeric metric columns
  /// (skipping phones, IDs, dates, S.No, and 8+ digit identifiers).
  static Map<int, double> computeColumnTotals(DetectedTableGrid grid) {
    if (grid.cells.length < 2 || grid.colCount <= 0) return const {};
    final totals = <int, double>{};
    for (var c = 0; c < grid.colCount; c++) {
      final header = c < grid.detectedHeaders.length
          ? grid.detectedHeaders[c].trim().toLowerCase()
          : '';
      final isExcludedHeader = header.contains('phone') ||
          header.contains('mobile') ||
          header.contains('tel') ||
          header.contains('s.no') ||
          header.contains('sl.no') ||
          header == 'sno' ||
          header.contains('date') ||
          header.contains('reg') ||
          header.contains('roll') ||
          header == 'id' ||
          header.contains('id /');
      if (isExcludedHeader) continue;

      var numSum = 0.0;
      var numCount = 0;
      var nonEmptyCount = 0;
      var phoneLikeCount = 0;
      for (final row in grid.cells) {
        if (c >= row.length) continue;
        final raw = row[c].trim();
        if (raw.isEmpty) continue;
        if (raw.toUpperCase() == 'TOTAL') continue;
        nonEmptyCount++;
        final compact = raw.replaceAll(RegExp(r'[\s\-()/]'), '');
        if (RegExp(r'^\+?\d{8,15}$').hasMatch(compact)) {
          phoneLikeCount++;
          continue;
        }
        final val = double.tryParse(raw.replaceAll(RegExp(r'[,₹$€£\s]'), ''));
        if (val != null && val.isFinite) {
          numSum += val;
          numCount++;
        }
      }
      if (phoneLikeCount > 0) continue;
      final isExplicitMetricHeader = header.contains('amount') ||
          header.contains('total') ||
          header.contains('price') ||
          header.contains('rate') ||
          header.contains('qty') ||
          header.contains('mark') ||
          header.contains('score') ||
          header.contains('balance') ||
          header.contains('value');
      if (numCount >= 2 &&
          (isExplicitMetricHeader || numCount * 2 >= nonEmptyCount)) {
        totals[c] = numSum;
      }
    }
    return totals;
  }

  /// Appends a clean `'TOTAL'` summary row with calculated numeric column totals
  /// when eligible columns exist and no `'TOTAL'` row is already present.
  static DetectedTableGrid appendAutoTotalRow(DetectedTableGrid grid) {
    final totals = computeColumnTotals(grid);
    if (totals.isEmpty) return grid;
    final alreadyHasTotal = grid.cells.any(
      (r) => r.any((c) => c.trim().toUpperCase() == 'TOTAL'),
    );
    if (alreadyHasTotal) return grid;

    final colCount = grid.colCount;
    final totalRow = List<String>.filled(colCount, '');
    final totalConf = List<double>.filled(colCount, 1.0);
    var labelCol = 0;
    for (var c = 0; c < colCount; c++) {
      if (!totals.containsKey(c)) {
        labelCol = c;
        break;
      }
    }
    if (!totals.containsKey(labelCol)) {
      totalRow[labelCol] = 'TOTAL';
    }
    for (final entry in totals.entries) {
      final v = entry.value;
      totalRow[entry.key] =
          v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);
    }

    return grid.copyWith(
      cells: [...grid.cells, totalRow],
      cellConfidences: [...grid.cellConfidences, totalConf],
    );
  }

  /// #1 Verifies question-wise marks (`Q1: 12`, `Q2: 14`, `Part A: 18`...) against
  /// any stated `Total` / `Total Marks` / `Grand Total` in [ocr].
  static QuestionTotalCheckResult verifyQuestionTotals(
    OcrRecognitionResult ocr,
  ) {
    final qMarks = <String, double>{};
    double? statedTotal;

    final qKeyPattern = RegExp(
      r'^(?:q\.?\s*\d{1,2}|part\s*[a-d]|sec(?:tion)?\s*[a-d]|ia\s*\d|internal|external|\d{1,2}\s*[)\.])$',
      caseSensitive: false,
    );
    final totalKeyPattern = RegExp(
      r'^(?:grand\s*total|total\s*marks?|marks?\s*obtained|net\s*total|total)$',
      caseSensitive: false,
    );

    double? parseMarkValue(String raw) {
      final frac = RegExp(
        r'^\s*(\d+(?:\.\d+)?)\s*/\s*\d+(?:\.\d+)?\b',
      ).firstMatch(raw);
      if (frac != null) return double.tryParse(frac.group(1)!);
      final cleaned = OcrService.cleanDigitLookalikes(raw);
      final m = RegExp(r'^\s*(\d+(?:\.\d+)?)\b').firstMatch(cleaned);
      if (m == null) return null;
      final val = double.tryParse(m.group(1)!);
      if (val == null || val > 500) return null;
      return val;
    }

    for (final entry in ocr.extractedKeyValues.entries) {
      final k = entry.key.trim();
      final val = parseMarkValue(entry.value);
      if (val == null) continue;
      if (totalKeyPattern.hasMatch(k)) {
        statedTotal = val;
      } else if (qKeyPattern.hasMatch(k)) {
        qMarks[k.toUpperCase()] = val;
      }
    }

    for (final line in ocr.extractedLines) {
      final qMatch = RegExp(
        r'^(q\.?\s*\d{1,2}|part\s*[a-d])\s*[:=\-]?\s+(\d+(?:\.\d+)?)(?:\s*/\s*\d+)?\b',
        caseSensitive: false,
      ).firstMatch(line.trim());
      if (qMatch != null) {
        final key = qMatch.group(1)!.toUpperCase().replaceAll(' ', '');
        final val = double.tryParse(qMatch.group(2)!);
        if (val != null && val <= 500) {
          qMarks.putIfAbsent(key, () => val);
        }
        continue;
      }
      final tMatch = RegExp(
        r'^(?:grand\s*total|total\s*marks?|total)\s*[:=\-]?\s+(\d+(?:\.\d+)?)(?:\s*/\s*\d+)?\b',
        caseSensitive: false,
      ).firstMatch(line.trim());
      if (tMatch != null && statedTotal == null) {
        statedTotal = double.tryParse(tMatch.group(1)!);
      }
    }

    final sum = qMarks.values.fold<double>(0.0, (a, b) => a + b);
    final hasMismatch = qMarks.length >= 2 &&
        statedTotal != null &&
        (sum - statedTotal).abs() > 0.01;
    return QuestionTotalCheckResult(
      questionMarks: qMarks,
      computedSum: sum,
      statedTotal: statedTotal,
      hasMismatch: hasMismatch,
    );
  }

  /// #8 Detects gaps in sequential serial numbers (e.g. `1, 2, 4` -> missing `[3]`)
  /// in multi-page stitched registers.
  static List<int> findSerialGaps(DetectedTableGrid grid) {
    if (grid.cells.length < 3 || grid.colCount == 0) return const [];
    final h0 = grid.detectedHeaders.isNotEmpty
        ? grid.detectedHeaders.first.toLowerCase().trim()
        : '';
    final looksLikeSerialCol = h0.contains('s.no') ||
        h0.contains('sl') ||
        h0 == 'sno' ||
        h0 == '#' ||
        h0 == 'no';
    final nums = <int>[];
    for (final row in grid.cells) {
      if (row.isEmpty) continue;
      final n = int.tryParse(row.first.trim());
      if (n != null && n > 0 && n <= 5000) {
        nums.add(n);
      }
    }
    if (!looksLikeSerialCol && nums.length < (grid.cells.length * 0.7).ceil()) {
      return const [];
    }
    if (nums.length < 2) return const [];
    final sorted = nums.toSet().toList()..sort();
    final gaps = <int>[];
    for (var i = 0; i + 1 < sorted.length; i++) {
      final diff = sorted[i + 1] - sorted[i];
      if (diff > 1 && diff <= 20) {
        for (var k = sorted[i] + 1; k < sorted[i + 1]; k++) {
          gaps.add(k);
        }
      }
    }
    return gaps;
  }

  /// Merges multiple scanned page grids cleanly into one unified table for batch export.
  /// Automatically strips repeated header rows from pages 2..N and deduplicates identical rows.
  static DetectedTableGrid mergeMultiPageGrids(List<DetectedTableGrid> pages) {
    if (pages.isEmpty) return defaultSampleGrid();
    if (pages.length == 1) return pages.first;

    final baseHeaders = pages.first.detectedHeaders;
    var maxCols = baseHeaders.length;
    for (final page in pages) {
      if (page.colCount > maxCols) maxCols = page.colCount;
      for (final row in page.cells) {
        if (row.length > maxCols) maxCols = row.length;
      }
    }
    maxCols = math.max(1, maxCols);

    final mergedHeaders = List<String>.generate(
      maxCols,
      (i) => i < baseHeaders.length && baseHeaders[i].trim().isNotEmpty
          ? baseHeaders[i].trim()
          : 'Column ${_colIndexToLetter(i)}',
    );
    final normalizedHeaderSig =
        mergedHeaders.map((h) => h.toLowerCase().trim()).toList();

    bool isRepeatedHeaderRow(List<String> row) {
      var hits = 0;
      var nonEmpty = 0;
      for (var c = 0; c < row.length && c < normalizedHeaderSig.length; c++) {
        final cell = row[c].toLowerCase().trim();
        if (cell.isEmpty) continue;
        nonEmpty++;
        final hdr = normalizedHeaderSig[c];
        if (hdr.isNotEmpty && (cell == hdr || hdr.contains(cell) || cell.contains(hdr))) {
          hits++;
        }
      }
      return nonEmpty >= 2 && hits >= (nonEmpty * 0.65).ceil();
    }

    final mergedCells = <List<String>>[];
    final mergedConfs = <List<double>>[];
    final seenRowSignatures = <String>{};

    for (var pIdx = 0; pIdx < pages.length; pIdx++) {
      final page = pages[pIdx];
      for (var r = 0; r < page.cells.length; r++) {
        final src = page.cells[r];
        if (src.every((c) => c.trim().isEmpty)) continue;
        if (pIdx > 0 && r == 0 && isRepeatedHeaderRow(src)) {
          continue;
        }
        final padded = List<String>.generate(
          maxCols,
          (c) => c < src.length ? src[c] : '',
        );
        final sig = padded.map((c) => c.trim().toLowerCase()).join('|');
        if (pIdx > 0 && seenRowSignatures.contains(sig)) {
          continue;
        }
        seenRowSignatures.add(sig);

        final conf = r < page.cellConfidences.length
            ? page.cellConfidences[r]
            : const <double>[];
        mergedCells.add(padded);
        mergedConfs.add(
          List<double>.generate(maxCols, (c) => c < conf.length ? conf[c] : 0.90),
        );
      }
    }

    final rDivs = List<double>.generate(
      math.max(2, mergedCells.length + 1),
      (idx) => double.parse(
        (0.05 + 0.90 * idx / math.max(1, mergedCells.length)).toStringAsFixed(3),
      ),
    );
    final cDivs = List<double>.generate(
      maxCols + 1,
      (idx) => double.parse((0.04 + 0.92 * idx / maxCols).toStringAsFixed(3)),
    );

    return DetectedTableGrid(
      rowDividers: rDivs,
      colDividers: cDivs,
      detectedHeaders: mergedHeaders,
      cells: mergedCells,
      cellConfidences: mergedConfs,
    );
  }

  static String _colIndexToLetter(int index) {
    var n = index;
    var result = '';
    while (n >= 0) {
      result = String.fromCharCode((n % 26) + 65) + result;
      n = (n ~/ 26) - 1;
    }
    return result;
  }

  /// Provides a clean editable general table sample for quick testing.
  static DetectedTableGrid defaultSampleGrid() {
    return const DetectedTableGrid(
      rowDividers: [0.08, 0.45, 0.85],
      colDividers: [0.06, 0.34, 0.72, 0.94],
      detectedHeaders: ['ID / Code', 'Item / Description', 'Amount'],
      cells: [
        ['INV-101', 'Office Supplies', '1250'],
        ['INV-102', 'Printer Ink', '840'],
      ],
      cellConfidences: [
        [0.98, 0.97, 0.95],
        [0.96, 0.95, 0.94],
      ],
    );
  }
}
