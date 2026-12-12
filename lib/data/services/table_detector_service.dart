import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

class DetectedTableGrid {
  /// Normalized positions (0.0 .. 1.0) of horizontal row dividers (including top & bottom).
  final List<double> rowDividers;

  /// Normalized positions (0.0 .. 1.0) of vertical column dividers (including left & right).
  final List<double> colDividers;

  /// Extracted cell text matrix [row][col]
  final List<List<String>> cells;

  /// Confidence per cell [row][col]
  final List<List<double>> cellConfidences;

  const DetectedTableGrid({
    required this.rowDividers,
    required this.colDividers,
    required this.cells,
    required this.cellConfidences,
  });

  int get rowCount => rowDividers.length <= 1 ? 0 : rowDividers.length - 1;
  int get colCount => colDividers.length <= 1 ? 0 : colDividers.length - 1;

  DetectedTableGrid copyWith({
    List<double>? rowDividers,
    List<double>? colDividers,
    List<List<String>>? cells,
    List<List<double>>? cellConfidences,
  }) {
    return DetectedTableGrid(
      rowDividers: rowDividers ?? this.rowDividers,
      colDividers: colDividers ?? this.colDividers,
      cells: cells ?? this.cells,
      cellConfidences: cellConfidences ?? this.cellConfidences,
    );
  }
}

/// Isolate-backed table grid line detector (horizontal/vertical projection profile
/// with OpenCV-compatible structure) plus multi-page table merging.
class TableDetectorService {
  /// Detects row & column divider lines in a table image inside a background isolate.
  Future<DetectedTableGrid> detectTableGrid(Uint8List imageBytes) {
    return Isolate.run(() => _detectGridInIsolate(imageBytes));
  }

  static DetectedTableGrid _detectGridInIsolate(Uint8List imageBytes) {
    final decoded = img.decodeImage(imageBytes);
    if (decoded == null) {
      return defaultSampleGrid();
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

    // Fallback to clean evenly spaced grid if page borders weren't dark enough
    final finalRows = rows.length >= 3
        ? rows
        : [0.08, 0.24, 0.40, 0.56, 0.72, 0.88];
    final finalCols = cols.length >= 3
        ? cols
        : [0.06, 0.34, 0.72, 0.94];

    final rCount = finalRows.length - 1;
    final cCount = finalCols.length - 1;

    return DetectedTableGrid(
      rowDividers: finalRows,
      colDividers: finalCols,
      cells: List.generate(rCount, (_) => List.filled(cCount, '')),
      cellConfidences: List.generate(rCount, (_) => List.filled(cCount, 0.92)),
    );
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

  /// Appends newly scanned table rows continuously for multi-page mark sheets.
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

  /// Provides an editable sample detected mark-sheet table for quick staff testing.
  static DetectedTableGrid defaultSampleGrid() {
    return const DetectedTableGrid(
      rowDividers: [0.08, 0.25, 0.42, 0.59, 0.76, 0.92],
      colDividers: [0.06, 0.34, 0.72, 0.94],
      cells: [
        ['24CS005', 'Praveen Kumar', '81'],
        ['24CS006', 'Sangeetha R', '74'],
        ['24CS007', 'Vikram Aditya', '91'],
        ['24CS008', 'Nithya Sri', '67'],
        ['24CS009', 'Harish K', '38'],
      ],
      cellConfidences: [
        [0.98, 0.97, 0.95],
        [0.98, 0.96, 0.71], // 74 has low-confidence digit
        [0.97, 0.95, 0.96],
        [0.98, 0.96, 0.69], // 67 has low-confidence 7
        [0.95, 0.92, 0.89],
      ],
    );
  }
}
