import '../entities/academic.dart';
import '../entities/governance.dart';
import '../entities/reports.dart';
import '../entities/scanning.dart';

/// Pure business logic for grace marks, moderation, grade points,
/// SGPA/CGPA computation, arrear detection, and class analytics.
class ResultEngine {
  /// Converts percentage (0..100) to grade letter & grade point (10-point CBCS scale).
  (String letter, int point) gradeForPercentage({
    required double percentage,
    required double passPercent,
    bool isAbsent = false,
  }) {
    if (isAbsent || percentage < passPercent) {
      return ('RA', 0);
    }
    if (percentage >= 90) return ('O', 10);
    if (percentage >= 80) return ('A+', 9);
    if (percentage >= 70) return ('A', 8);
    if (percentage >= 60) return ('B', 7);
    if (percentage >= 50) return ('C', 6);
    if (percentage >= passPercent) return ('C', 5);
    return ('RA', 0);
  }

  /// Processes a single student's marks across subjects applying [GraceRule].
  StudentResultSummary computeStudentResult({
    required Student student,
    required List<Subject> subjects,
    required Map<String, double?> rawMarksBySubjectId,
    required Set<String> absentSubjectIds,
    required GraceRule graceRule,
    List<double> priorSemesterSgpas = const [],
  }) {
    var remainingSemesterGrace = graceRule.maxTotalGracePerSemester;

    // First pass: apply moderation boost (if configured)
    final moderatedMarks = <String, double>{};
    for (final subject in subjects) {
      final raw = rawMarksBySubjectId[subject.id] ?? 0.0;
      if (absentSubjectIds.contains(subject.id)) {
        moderatedMarks[subject.id] = 0.0;
        continue;
      }
      final boost = subject.maxMarks * (graceRule.moderationBoostPercent / 100);
      moderatedMarks[subject.id] = (raw + boost).clamp(0.0, subject.maxMarks);
    }

    // Check if grace can clear all failing subjects when strict rule is enabled
    final canApplyGrace = !graceRule.applyOnlyIfPassingAllSubjects ||
        _wouldPassAllWithGrace(
          subjects: subjects,
          moderatedMarks: moderatedMarks,
          absentSubjectIds: absentSubjectIds,
          graceRule: graceRule,
        );

    final outcomes = <SubjectGradeOutcome>[];
    final arrears = <String>[];
    var totalWeightedPoints = 0.0;
    var totalCredits = 0;

    for (final subject in subjects) {
      final isAbsent = absentSubjectIds.contains(subject.id);
      final raw = rawMarksBySubjectId[subject.id] ?? 0.0;
      var finalMark = moderatedMarks[subject.id] ?? 0.0;
      var graceApplied = 0.0;

      final passThreshold = subject.passMarks > 0
          ? subject.passMarks
          : (subject.maxMarks * (graceRule.passMark / 100.0));

      if (!isAbsent && canApplyGrace && finalMark < passThreshold) {
        final deficit = passThreshold - finalMark;
        if (deficit <= graceRule.maxGracePerSubject &&
            deficit <= remainingSemesterGrace) {
          graceApplied = deficit;
          finalMark += deficit;
          remainingSemesterGrace -= deficit;
        }
      }

      final pct = subject.maxMarks <= 0
          ? 0.0
          : (finalMark / subject.maxMarks) * 100.0;
      final passPct = subject.maxMarks <= 0
          ? graceRule.passMark
          : (passThreshold / subject.maxMarks) * 100.0;

      final (letter, point) = gradeForPercentage(
        percentage: pct,
        passPercent: passPct,
        isAbsent: isAbsent,
      );

      final isArrear = letter == 'RA';
      if (isArrear) {
        arrears.add('${subject.code} - ${subject.name}');
      }

      totalWeightedPoints += point * subject.credits;
      totalCredits += subject.credits;

      outcomes.add(
        SubjectGradeOutcome(
          subjectCode: subject.code,
          subjectName: subject.name,
          credits: subject.credits,
          rawMark: raw,
          graceApplied: graceApplied,
          finalMark: finalMark,
          maxMarks: subject.maxMarks,
          gradeLetter: letter,
          gradePoint: point,
          isArrear: isArrear,
          isAbsent: isAbsent,
        ),
      );
    }

    final sgpa = totalCredits == 0
        ? 0.0
        : double.parse((totalWeightedPoints / totalCredits).toStringAsFixed(2));
    final allSgpas = [...priorSemesterSgpas, sgpa];
    final cgpa = allSgpas.isEmpty
        ? sgpa
        : double.parse(
            (allSgpas.reduce((a, b) => a + b) / allSgpas.length)
                .toStringAsFixed(2),
          );

    return StudentResultSummary(
      registerNumber: student.registerNumber,
      studentName: student.name,
      subjects: outcomes,
      sgpa: sgpa,
      cgpa: cgpa,
      arrearSubjects: arrears,
    );
  }

  bool _wouldPassAllWithGrace({
    required List<Subject> subjects,
    required Map<String, double> moderatedMarks,
    required Set<String> absentSubjectIds,
    required GraceRule graceRule,
  }) {
    var neededTotal = 0.0;
    for (final subject in subjects) {
      if (absentSubjectIds.contains(subject.id)) return false;
      final mark = moderatedMarks[subject.id] ?? 0.0;
      final passThreshold = subject.passMarks > 0
          ? subject.passMarks
          : (subject.maxMarks * (graceRule.passMark / 100.0));
      if (mark < passThreshold) {
        final deficit = passThreshold - mark;
        if (deficit > graceRule.maxGracePerSubject) return false;
        neededTotal += deficit;
      }
    }
    return neededTotal <= graceRule.maxTotalGracePerSemester;
  }

  /// Computes class-level analytics for a list of [ScanResult]s.
  ClassAnalytics computeClassAnalytics({
    required List<ScanResult> results,
    required double maxMarks,
    required double passMarks,
  }) {
    var absent = 0;
    var malpractice = 0;
    var withheld = 0;
    var pass = 0;
    var fail = 0;
    var sum = 0.0;
    var appeared = 0;
    var highest = -1.0;
    var topperName = '-';
    var topperReg = '-';

    final grades = <String, int>{
      'O': 0,
      'A+': 0,
      'A': 0,
      'B': 0,
      'C': 0,
      'RA': 0,
    };
    final buckets = List<int>.filled(5, 0);

    for (final r in results) {
      if (r.specialStatus == MarkSpecialStatus.absent ||
          r.confirmedValue.toUpperCase() == 'AB') {
        absent++;
        grades['RA'] = (grades['RA'] ?? 0) + 1;
        continue;
      }
      if (r.specialStatus == MarkSpecialStatus.malpractice ||
          r.confirmedValue.toUpperCase() == 'MP') {
        malpractice++;
        grades['RA'] = (grades['RA'] ?? 0) + 1;
        continue;
      }
      if (r.specialStatus == MarkSpecialStatus.withheld ||
          r.confirmedValue.toUpperCase() == 'WH') {
        withheld++;
        continue;
      }

      final mark = r.numericMark;
      if (mark == null) continue;

      appeared++;
      sum += mark;
      if (mark > highest) {
        highest = mark;
        topperName = r.studentName;
        topperReg = r.registerNumber;
      }

      final pct = maxMarks <= 0 ? 0.0 : (mark / maxMarks) * 100.0;
      final passPct = maxMarks <= 0 ? 40.0 : (passMarks / maxMarks) * 100.0;
      final (letter, _) = gradeForPercentage(
        percentage: pct,
        passPercent: passPct,
      );
      grades[letter] = (grades[letter] ?? 0) + 1;

      if (mark >= passMarks) {
        pass++;
      } else {
        fail++;
      }

      final bucketIndex = ((pct - 0.001) / 20.0).floor().clamp(0, 4);
      buckets[bucketIndex]++;
    }

    return ClassAnalytics(
      totalStudents: results.length,
      appearedCount: appeared,
      absentCount: absent,
      passCount: pass,
      failCount: fail,
      malpracticeCount: malpractice,
      withheldCount: withheld,
      classAverage: appeared == 0
          ? 0.0
          : double.parse((sum / appeared).toStringAsFixed(2)),
      highestMark: highest < 0 ? 0.0 : highest,
      topperName: topperName,
      topperRegisterNumber: topperReg,
      gradeDistribution: grades,
      scoreBuckets: buckets,
    );
  }
}
