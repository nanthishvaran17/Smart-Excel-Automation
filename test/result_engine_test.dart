import 'package:flutter_test/flutter_test.dart';
import 'package:smart_mark_scan/domain/entities/academic.dart';
import 'package:smart_mark_scan/domain/entities/governance.dart';
import 'package:smart_mark_scan/domain/entities/scanning.dart';
import 'package:smart_mark_scan/domain/services/result_engine.dart';

void main() {
  late ResultEngine engine;

  setUp(() {
    engine = ResultEngine();
  });

  test('computes grace marks, SGPA, CGPA and arrear subjects accurately', () {
    const student = Student(
      id: 'S1',
      registerNumber: '24CS001',
      name: 'Aarav',
      department: 'CSE',
    );
    const subjects = [
      Subject(id: 'SUB1', code: 'CS301', name: 'DSA', credits: 4, maxMarks: 100, passMarks: 40),
      Subject(id: 'SUB2', code: 'CS302', name: 'DBMS', credits: 4, maxMarks: 100, passMarks: 40),
      Subject(id: 'SUB3', code: 'MA301', name: 'Maths', credits: 3, maxMarks: 100, passMarks: 40),
    ];
    const graceRule = GraceRule(
      id: 'G1',
      name: 'College Rule',
      passMark: 40,
      maxGracePerSubject: 5,
      maxTotalGracePerSemester: 10,
    );

    final summary = engine.computeStudentResult(
      student: student,
      subjects: subjects,
      rawMarksBySubjectId: {
        'SUB1': 92, // O (10)
        'SUB2': 37, // +3 grace -> 40 -> C (5)
        'SUB3': 28, // deficit 12 > 5 -> RA (0)
      },
      absentSubjectIds: const {},
      graceRule: graceRule,
      priorSemesterSgpas: const [8.0],
    );

    expect(summary.subjects[0].gradeLetter, 'O');
    expect(summary.subjects[1].graceApplied, 3);
    expect(summary.subjects[1].finalMark, 40);
    expect(summary.subjects[2].isArrear, isTrue);
    expect(summary.arrearSubjects, ['MA301 - Maths']);
    // Weighted points = (10*4 + 5*4 + 0*3) / 11 = 60 / 11 = 5.45
    expect(summary.sgpa, 5.45);
    expect(summary.cgpa, closeTo(6.725, 0.01));
  });

  test('computes class analytics pass/fail, topper and buckets', () {
    final now = DateTime.now();
    ScanResult mk(String reg, String val, MarkSpecialStatus status) =>
        ScanResult(
          id: reg,
          sessionId: 'S1',
          registerNumber: reg,
          studentName: 'Name $reg',
          rawOcrText: val,
          confirmedValue: val,
          valueType: ColumnValueType.number,
          specialStatus: status,
          digitConfidences: const [],
          overallConfidence: 0.95,
          croppedImagePath: '',
          targetColumn: 'C',
          scannedAt: now,
        );

    final analytics = engine.computeClassAnalytics(
      results: [
        mk('24CS001', '90', MarkSpecialStatus.normal),
        mk('24CS002', '35', MarkSpecialStatus.normal),
        mk('24CS003', 'AB', MarkSpecialStatus.absent),
      ],
      maxMarks: 100,
      passMarks: 40,
    );

    expect(analytics.totalStudents, 3);
    expect(analytics.appearedCount, 2);
    expect(analytics.passCount, 1);
    expect(analytics.failCount, 1);
    expect(analytics.absentCount, 1);
    expect(analytics.highestMark, 90);
    expect(analytics.topperRegisterNumber, '24CS001');
    expect(analytics.classAverage, 62.5);
  });
}
