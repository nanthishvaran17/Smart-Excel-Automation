import '../entities/academic.dart';
import '../entities/reports.dart';

/// Modular extension hooks designed for Section 10 Future Scope:
/// - 2027: Objective answer auto-evaluation, student performance predictor AI,
///   multi-college tenancy
/// - 2035: Full evaluation & result publishing automation

class PerformancePrediction {
  final String registerNumber;
  final String studentName;
  final double predictedNextScore;
  final double riskScore; // 0..100 (higher = greater arrear risk)
  final double confidence; // 0..1
  final String riskBand; // On Track, Moderate Risk, High Arrear Risk
  final List<String> factors;
  final String recommendation;

  const PerformancePrediction({
    required this.registerNumber,
    this.studentName = '',
    required this.predictedNextScore,
    this.riskScore = 0.0,
    this.confidence = 0.8,
    required this.riskBand,
    this.factors = const [],
    required this.recommendation,
  });
}

abstract class ObjectiveAutoGraderHook {
  /// Evaluates OMR / MCQ bubbles from a cropped answer sheet image.
  Future<Map<int, String>> detectObjectiveResponses(String imagePath);
  double scoreResponses({
    required Map<int, String> detected,
    required Map<int, String> answerKey,
    double marksPerCorrect = 1.0,
    double negativePenalty = 0.0,
  });
}

abstract class PerformancePredictorHook {
  /// Predicts performance trends and flags early arrear risk.
  Future<List<PerformancePrediction>> predictCohortRisk({
    required List<StudentResultSummary> historicalSummaries,
  });
}

abstract class MultiInstitutionAdapter {
  Future<List<InstitutionConfig>> listInstitutions();
  Future<void> switchInstitution(String institutionId);
}

/// Multi-factor offline performance & arrear-risk predictor.
/// Evaluates weighted subject averages, borderline failures, arrear counts,
/// and SGPA trajectory to flag early arrear risk without network connectivity.
class WeightedTrendPerformancePredictor implements PerformancePredictorHook {
  @override
  Future<List<PerformancePrediction>> predictCohortRisk({
    required List<StudentResultSummary> historicalSummaries,
    Map<String, List<double>> priorSgpasByRegister = const {},
  }) async {
    return historicalSummaries.map((summary) {
      if (summary.subjects.isEmpty) {
        return PerformancePrediction(
          registerNumber: summary.registerNumber,
          studentName: summary.studentName,
          predictedNextScore: 0.0,
          riskScore: 50.0,
          confidence: 0.35,
          riskBand: 'Moderate Risk',
          factors: const ['Insufficient subject history'],
          recommendation: 'Collect baseline internal assessment marks.',
        );
      }

      final percentages = summary.subjects
          .map((s) => s.maxMarks <= 0 ? 0.0 : (s.finalMark / s.maxMarks) * 100)
          .toList();
      final avg = percentages.reduce((a, b) => a + b) / percentages.length;
      final minPct = percentages.reduce((a, b) => a < b ? a : b);
      final borderlineCount = summary.subjects
          .where((s) => !s.isArrear && s.finalMark < (s.maxMarks * 0.40) + 8)
          .length;

      final priorSgpas = priorSgpasByRegister[summary.registerNumber] ?? const [];
      var trendDelta = 0.0;
      if (priorSgpas.isNotEmpty) {
        trendDelta = summary.sgpa - priorSgpas.last;
      }

      var riskScore = 0.0;
      final factors = <String>[];

      if (summary.arrearSubjects.isNotEmpty) {
        riskScore += summary.arrearSubjects.length * 24.0;
        factors.add('${summary.arrearSubjects.length} active arrear(s)');
      }
      if (avg < 50) {
        riskScore += (50 - avg) * 1.1;
        factors.add('Low average (${avg.toStringAsFixed(1)}%)');
      } else if (avg < 62) {
        riskScore += 14.0;
        factors.add('Below 62% target');
      }
      if (borderlineCount > 0) {
        riskScore += borderlineCount * 10.0;
        factors.add('$borderlineCount borderline subject(s)');
      }
      if (trendDelta < -0.5) {
        riskScore += 15.0;
        factors.add('SGPA dropped by ${trendDelta.abs().toStringAsFixed(2)}');
      } else if (trendDelta > 0.4) {
        riskScore -= 8.0;
        factors.add('Positive SGPA momentum');
      }
      if (minPct < 35) {
        riskScore += 12.0;
      }

      final clampedRisk = riskScore.clamp(0.0, 100.0);
      final predictedNext = (avg + (trendDelta * 4.5)).clamp(0.0, 100.0);
      final confidence =
          (0.62 + (summary.subjects.length * 0.06) + (priorSgpas.isNotEmpty ? 0.1 : 0.0))
              .clamp(0.5, 0.96);

      final riskBand = clampedRisk >= 50 || summary.arrearSubjects.length >= 2 || avg < 45
          ? 'High Arrear Risk'
          : (clampedRisk >= 22 || summary.hasArrears || avg < 60
              ? 'Moderate Risk'
              : 'On Track');

      final rec = riskBand == 'High Arrear Risk'
          ? 'Schedule remedial coaching & parent-mentor review before next CIA.'
          : (riskBand == 'Moderate Risk'
              ? 'Focus on borderline topics and past-paper question bank drills.'
              : 'Consistent progress; eligible for honors & placement readiness.');

      if (factors.isEmpty) {
        factors.add('Strong marks across ${summary.subjects.length} subjects');
      }

      return PerformancePrediction(
        registerNumber: summary.registerNumber,
        studentName: summary.studentName,
        predictedNextScore: double.parse(predictedNext.toStringAsFixed(1)),
        riskScore: double.parse(clampedRisk.toStringAsFixed(1)),
        confidence: double.parse(confidence.toStringAsFixed(2)),
        riskBand: riskBand,
        factors: factors,
        recommendation: rec,
      );
    }).toList()
      ..sort((a, b) => b.riskScore.compareTo(a.riskScore));
  }
}

/// Default offline heuristic implementation delegating to [WeightedTrendPerformancePredictor].
class HeuristicPerformancePredictor extends WeightedTrendPerformancePredictor {}
