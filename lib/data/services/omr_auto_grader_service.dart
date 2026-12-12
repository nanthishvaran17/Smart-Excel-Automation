import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../../domain/entities/scanning.dart';
import '../../domain/services/future_hooks.dart';

class OmrEvaluationResult {
  final Map<int, String> detectedResponses;
  final double totalScore;
  final int correctCount;
  final int wrongCount;
  final int unansweredCount;
  final Map<int, double> questionConfidences;

  const OmrEvaluationResult({
    required this.detectedResponses,
    required this.totalScore,
    required this.correctCount,
    required this.wrongCount,
    required this.unansweredCount,
    required this.questionConfidences,
  });
}

/// Offline isolate-backed OMR / MCQ Bubble Auto-Grader implementing
/// [ObjectiveAutoGraderHook]. Evaluates shaded A/B/C/D bubbles inside a grid
/// region and computes total score with optional negative marking.
class OmrAutoGraderService implements ObjectiveAutoGraderHook {
  static const List<String> defaultOptionLabels = ['A', 'B', 'C', 'D'];

  @override
  Future<Map<int, String>> detectObjectiveResponses(String imagePath) async {
    final bytes = await File(imagePath).readAsBytes();
    return detectObjectiveResponsesFromBytes(bytes);
  }

  Future<Map<int, String>> detectObjectiveResponsesFromBytes(
    Uint8List imageBytes, {
    int questionCount = 10,
    int optionsPerQuestion = 4,
    NormalizedRect? region,
  }) async {
    final res = await evaluateFromBytes(
      imageBytes: imageBytes,
      answerKey: const {},
      questionCount: questionCount,
      optionsPerQuestion: optionsPerQuestion,
      region: region,
    );
    return res.detectedResponses;
  }

  Future<OmrEvaluationResult> evaluateFromBytes({
    required Uint8List imageBytes,
    required Map<int, String> answerKey,
    int questionCount = 10,
    int optionsPerQuestion = 4,
    double marksPerCorrect = 1.0,
    double negativePenalty = 0.0,
    NormalizedRect? region,
  }) async {
    final (detected, confidences) = await Isolate.run(
      () => _detectBubblesInIsolate(
        imageBytes: imageBytes,
        questionCount: questionCount,
        optionsPerQuestion: optionsPerQuestion,
        region: region,
      ),
    );

    final score = scoreResponses(
      detected: detected,
      answerKey: answerKey,
      marksPerCorrect: marksPerCorrect,
      negativePenalty: negativePenalty,
    );

    var correct = 0;
    var wrong = 0;
    var unanswered = 0;
    for (var q = 1; q <= questionCount; q++) {
      final ans = detected[q];
      if (ans == null || ans.isEmpty) {
        unanswered++;
        continue;
      }
      final expected = answerKey[q]?.trim().toUpperCase();
      if (expected != null && expected.isNotEmpty) {
        if (ans.toUpperCase() == expected) {
          correct++;
        } else {
          wrong++;
        }
      }
    }

    return OmrEvaluationResult(
      detectedResponses: detected,
      totalScore: score,
      correctCount: correct,
      wrongCount: wrong,
      unansweredCount: unanswered,
      questionConfidences: confidences,
    );
  }

  @override
  double scoreResponses({
    required Map<int, String> detected,
    required Map<int, String> answerKey,
    double marksPerCorrect = 1.0,
    double negativePenalty = 0.0,
  }) {
    var total = 0.0;
    for (final entry in answerKey.entries) {
      final qNo = entry.key;
      final expected = entry.value.trim().toUpperCase();
      if (expected.isEmpty) continue;
      final given = detected[qNo]?.trim().toUpperCase();
      if (given == null || given.isEmpty) continue;
      if (given == expected) {
        total += marksPerCorrect;
      } else {
        total -= negativePenalty;
      }
    }
    return total < 0 ? 0.0 : double.parse(total.toStringAsFixed(2));
  }

  /// Parses comma-separated answer key syntax like "1:A, 2:C, 3:B, 4:D"
  /// or shorthand "A,C,B,D" into `{1: 'A', 2: 'C', ...}`.
  static Map<int, String> parseAnswerKey(String raw) {
    final result = <int, String>{};
    final parts = raw
        .split(RegExp(r'[,;\n]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    for (var i = 0; i < parts.length; i++) {
      final item = parts[i];
      if (item.contains(':')) {
        final kv = item.split(':');
        final q = int.tryParse(kv.first.trim());
        final opt = kv.last.trim().toUpperCase();
        if (q != null && opt.isNotEmpty) {
          result[q] = opt;
        }
      } else {
        result[i + 1] = item.toUpperCase();
      }
    }
    return result;
  }

  /// Generates a clean synthetic OMR bubble grid image for offline demos & tests.
  static Uint8List generateSampleOmrSheetBytes({
    Map<int, String> shadedAnswers = const {
      1: 'A',
      2: 'C',
      3: 'B',
      4: 'D',
      5: 'A',
      6: 'B',
      7: 'C',
      8: 'D',
      9: 'A',
      10: 'B',
    },
    int questionCount = 10,
    int optionsPerQuestion = 4,
  }) {
    const width = 480;
    const height = 640;
    final canvas = img.Image(width: width, height: height);
    img.fill(canvas, color: img.ColorRgb8(255, 255, 255));

    final rowHeight = height / questionCount;
    final colWidth = width / optionsPerQuestion;
    final radius = (colWidth < rowHeight ? colWidth : rowHeight) * 0.28;

    for (var r = 0; r < questionCount; r++) {
      final qNo = r + 1;
      final selectedOpt = shadedAnswers[qNo]?.toUpperCase();
      final cy = (r * rowHeight + rowHeight / 2).round();
      for (var c = 0; c < optionsPerQuestion; c++) {
        final opt = defaultOptionLabels[c % defaultOptionLabels.length];
        final cx = (c * colWidth + colWidth / 2).round();
        img.drawCircle(
          canvas,
          x: cx,
          y: cy,
          radius: radius.round(),
          color: img.ColorRgb8(60, 60, 60),
        );
        if (selectedOpt == opt) {
          img.fillCircle(
            canvas,
            x: cx,
            y: cy,
            radius: (radius * 0.85).round(),
            color: img.ColorRgb8(18, 18, 18),
          );
        }
      }
    }

    return Uint8List.fromList(img.encodeJpg(canvas, quality: 92));
  }

  static (Map<int, String>, Map<int, double>) _detectBubblesInIsolate({
    required Uint8List imageBytes,
    required int questionCount,
    required int optionsPerQuestion,
    NormalizedRect? region,
  }) {
    final decoded = img.decodeImage(imageBytes);
    if (decoded == null) {
      throw ArgumentError('Unable to decode OMR image bytes.');
    }

    final working = region == null
        ? decoded
        : img.copyCrop(
            decoded,
            x: (region.left * decoded.width).round().clamp(0, decoded.width - 2),
            y: (region.top * decoded.height).round().clamp(0, decoded.height - 2),
            width: (region.width * decoded.width).round().clamp(2, decoded.width),
            height:
                (region.height * decoded.height).round().clamp(2, decoded.height),
          );

    final rowH = working.height / questionCount;
    final colW = working.width / optionsPerQuestion;

    final detected = <int, String>{};
    final confidences = <int, double>{};

    for (var r = 0; r < questionCount; r++) {
      final yStart = (r * rowH + rowH * 0.15).round().clamp(0, working.height - 1);
      final yEnd = ((r + 1) * rowH - rowH * 0.15).round().clamp(yStart + 1, working.height);

      final fillRatios = <double>[];
      for (var c = 0; c < optionsPerQuestion; c++) {
        final xStart =
            (c * colW + colW * 0.15).round().clamp(0, working.width - 1);
        final xEnd =
            ((c + 1) * colW - colW * 0.15).round().clamp(xStart + 1, working.width);

        var darkPixels = 0;
        var totalPixels = 0;
        for (var y = yStart; y < yEnd; y += 2) {
          for (var x = xStart; x < xEnd; x += 2) {
            final lum = working.getPixel(x, y).luminanceNormalized;
            if (lum < 0.55) {
              darkPixels++;
            }
            totalPixels++;
          }
        }
        fillRatios.add(totalPixels == 0 ? 0.0 : darkPixels / totalPixels);
      }

      var bestIdx = 0;
      var bestRatio = -1.0;
      var secondRatio = -1.0;
      for (var c = 0; c < fillRatios.length; c++) {
        final ratio = fillRatios[c];
        if (ratio > bestRatio) {
          secondRatio = bestRatio;
          bestRatio = ratio;
          bestIdx = c;
        } else if (ratio > secondRatio) {
          secondRatio = ratio;
        }
      }

      final qNo = r + 1;
      // Require meaningful fill contrast over unshaded options.
      if (bestRatio >= 0.18 && (bestRatio - secondRatio) >= 0.06) {
        detected[qNo] = defaultOptionLabels[bestIdx % defaultOptionLabels.length];
        final margin = ((bestRatio - secondRatio) / (bestRatio + 0.01)).clamp(0.5, 0.99);
        confidences[qNo] = double.parse(margin.toStringAsFixed(2));
      } else {
        confidences[qNo] = 0.0;
      }
    }

    return (detected, confidences);
  }
}
