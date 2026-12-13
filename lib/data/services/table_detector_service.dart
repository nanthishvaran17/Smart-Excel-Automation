import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../../domain/entities/scanning.dart';
import 'ocr_service.dart';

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

  /// Detects table lines AND maps recognized OCR elements into rows & columns.
  /// Works for both bordered tables and borderless printed/handwritten lists.
  Future<DetectedTableGrid> detectTableGridWithOcr(
    Uint8List imageBytes, {
    required List<OcrPositionedElement> ocrElements,
  }) async {
    final (rowDivs, colDivs, hasRowLines, hasColLines) =
        await Isolate.run(() => _detectDividersInIsolate(imageBytes));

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

    final resolvedRows = hasDetectedRowLines
        ? rowDividers
        : _inferRowDividersFromOcr(ocrElements);
    final resolvedCols = hasDetectedColLines
        ? colDividers
        : _inferColDividersFromOcr(ocrElements);

    final rCount = math.max(1, resolvedRows.length - 1);
    final cCount = math.max(1, resolvedCols.length - 1);

    final buckets = List.generate(
      rCount,
      (_) => List.generate(cCount, (_) => <OcrPositionedElement>[]),
    );

    for (final el in ocrElements) {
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
        if (items.isEmpty) {
          rowText.add('');
          rowConf.add(0.90);
        } else {
          hasNonEmpty = true;
          rowText.add(items.map((e) => e.text).join(' ').trim());
          final avg = items.map((e) => e.confidence).reduce((a, b) => a + b) /
              items.length;
          rowConf.add(double.parse(avg.toStringAsFixed(2)));
        }
      }
      if (hasNonEmpty) {
        cells.add(rowText);
        confidences.add(rowConf);
      }
    }

    List<String> headers = const [];
    if (cells.length > 1 && _looksLikeTableHeaderRow(cells.first)) {
      headers = cells.removeAt(0);
      confidences.removeAt(0);
    }

    return DetectedTableGrid(
      rowDividers: resolvedRows,
      colDividers: resolvedCols,
      cells: cells.isEmpty ? [List.filled(cCount, '')] : cells,
      cellConfidences:
          confidences.isEmpty ? [List.filled(cCount, 0.0)] : confidences,
      detectedHeaders: headers,
    );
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
    final decoded = img.decodeImage(imageBytes);
    if (decoded == null) {
      return (
        const [0.08, 0.50, 0.90],
        const [0.06, 0.34, 0.72, 0.94],
        false,
        false,
      );
    }

    final gray = img.grayscale(decoded);
    final w = gray.width;
    final h = gray.height;

    final rowDarkRatio = List<double>.filled(h, 0.0);
    final colDarkRatio = List<double>.filled(w, 0.0);

    for (var y = 0; y < h; y++) {
      var dark = 0;
      for (var x = 0; x < w; x++) {
        if (gray.getPixel(x, y).r < 128) dark++;
      }
      rowDarkRatio[y] = dark / w;
    }

    for (var x = 0; x < w; x++) {
      var dark = 0;
      for (var y = 0; y < h; y++) {
        if (gray.getPixel(x, y).r < 128) dark++;
      }
      colDarkRatio[x] = dark / h;
    }

    final rows = _extractLinePeaks(rowDarkRatio, threshold: 0.45, minGap: h ~/ 18);
    final cols = _extractLinePeaks(colDarkRatio, threshold: 0.45, minGap: w ~/ 12);

    final hasRows = rows.length >= 3;
    final hasCols = cols.length >= 3;

    final finalRows = hasRows ? rows : [0.08, 0.24, 0.40, 0.56, 0.72, 0.88];
    final finalCols = hasCols ? cols : [0.06, 0.34, 0.72, 0.94];

    return (finalRows, finalCols, hasRows, hasCols);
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

  static List<double> _inferRowDividersFromOcr(List<OcrPositionedElement> items) {
    final sorted = [...items]..sort((a, b) => a.centerY.compareTo(b.centerY));
    final avgHeight = sorted
            .map((e) => (e.bottom - e.top).abs())
            .reduce((a, b) => a + b) /
        sorted.length;
    final rowGapThreshold = math.max(0.018, avgHeight * 0.65);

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
    final sorted = [...items]..sort((a, b) => a.left.compareTo(b.left));
    final colClusters = <({double minX, double maxX})>[];

    for (final el in sorted) {
      var placed = false;
      for (var i = 0; i < colClusters.length; i++) {
        final cl = colClusters[i];
        final overlaps = el.left <= cl.maxX + 0.025 && el.right >= cl.minX - 0.025;
        if (overlaps) {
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
    if (colClusters.length <= 1) {
      return const [0.02, 0.34, 0.70, 0.98];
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

  static bool _looksLikeTableHeaderRow(List<String> row) {
    final joined = row.join(' ').toLowerCase();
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
        joined.contains('s.no') ||
        joined.contains('sl.no');
    final hasCodeValue = row.any(
      (c) => RegExp(r'\d{2,4}[A-Z]{1,5}\d{2,5}', caseSensitive: false)
          .hasMatch(c.trim()),
    );
    final hasMostlyNumbers = row.where((c) => double.tryParse(c.trim()) != null).length >=
        math.max(1, row.length ~/ 2);
    return hasHeaderKeyword && !hasCodeValue && !hasMostlyNumbers;
  }

  static List<double> _extractLinePeaks(
    List<double> ratios, {
    required double threshold,
    required int minGap,
  }) {
    final peaks = <double>[];
    var lastIdx = -minGap;
    for (var i = 0; i < ratios.length; i++) {
      if (ratios[i] >= threshold && (i - lastIdx) >= minGap) {
        peaks.add(double.parse((i / ratios.length).toStringAsFixed(3)));
        lastIdx = i;
      }
    }
    return peaks;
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
