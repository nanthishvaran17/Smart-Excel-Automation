import '../entities/academic.dart';
import '../entities/reports.dart';

/// Modular extension hooks designed for Section 10 Future Scope:
/// - 2027: Objective answer auto-evaluation, student performance predictor AI,
///   multi-college tenancy
/// - 2035: Full evaluation & result publishing automation

class PerformancePrediction {
  final String registerNumber;
  final double predictedNextScore;
  final String riskBand; // Low, Moderate, High Arrear Risk
  final String recommendation;

  const PerformancePrediction({
    required this.registerNumber,
    required this.predictedNextScore,
    required this.riskBand,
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

/// Default offline heuristic implementation ready for ML model plug-in.
class HeuristicPerformancePredictor implements PerformancePredictorHook {
  @override
  Future<List<PerformancePrediction>> predictCohortRisk({
    required List<StudentResultSummary> historicalSummaries,
  }) async {
    return historicalSummaries.map((summary) {
      final avg = summary.subjects.isEmpty
          ? 0.0
          : summary.subjects
                  .map((s) => s.maxMarks <= 0 ? 0.0 : (s.finalMark / s.maxMarks) * 100)
                  .reduce((a, b) => a + b) /
              summary.subjects.length;
      final risk = summary.arrearSubjects.length >= 2 || avg < 45
          ? 'High Arrear Risk'
          : (summary.hasArrears || avg < 60 ? 'Moderate Risk' : 'On Track');
      final rec = risk == 'High Arrear Risk'
          ? 'Schedule remedial coaching before next internal assessment.'
          : (risk == 'Moderate Risk'
              ? 'Focus on borderline subjects and question-bank practice.'
              : 'Consistent progress; eligible for honors track.');
      return PerformancePrediction(
        registerNumber: summary.registerNumber,
        predictedNextScore: double.parse(avg.clamp(0, 100).toStringAsFixed(1)),
        riskBand: risk,
        recommendation: rec,
      );
    }).toList();
  }
}
